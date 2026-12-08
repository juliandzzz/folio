use std::ffi::{c_char, c_double, c_int, c_void, CStr, CString};
use std::ptr;

pub(crate) type Sqlite3 = c_void;
pub(crate) type Sqlite3Stmt = c_void;

pub(crate) const SQLITE_OK: c_int = 0;
pub(crate) const SQLITE_ROW: c_int = 100;
pub(crate) const SQLITE_DONE: c_int = 101;
const SQLITE_OPEN_READWRITE: c_int = 0x00000002;
const SQLITE_OPEN_CREATE: c_int = 0x00000004;
const SQLITE_OPEN_MEMORY: c_int = 0x00000080;
const SQLITE_TRANSIENT: *mut c_void = -1isize as *mut c_void;

extern "C" {
    fn sqlite3_open_v2(
        filename: *const c_char,
        pp_db: *mut *mut Sqlite3,
        flags: c_int,
        z_vfs: *const c_char,
    ) -> c_int;
    fn sqlite3_close_v2(db: *mut Sqlite3) -> c_int;
    fn sqlite3_errmsg(db: *mut Sqlite3) -> *const c_char;
    fn sqlite3_exec(
        db: *mut Sqlite3,
        sql: *const c_char,
        callback: Option<extern "C" fn(*mut c_void, c_int, *mut *mut c_char, *mut *mut c_char) -> c_int>,
        arg: *mut c_void,
        errmsg: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_prepare_v2(
        db: *mut Sqlite3,
        z_sql: *const c_char,
        n_byte: c_int,
        pp_stmt: *mut *mut Sqlite3Stmt,
        pz_tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_step(stmt: *mut Sqlite3Stmt) -> c_int;
    fn sqlite3_finalize(stmt: *mut Sqlite3Stmt) -> c_int;
    fn sqlite3_bind_text(
        stmt: *mut Sqlite3Stmt,
        idx: c_int,
        text: *const c_char,
        len: c_int,
        destructor: *mut c_void,
    ) -> c_int;
    fn sqlite3_bind_int(stmt: *mut Sqlite3Stmt, idx: c_int, val: c_int) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut Sqlite3Stmt, idx: c_int, val: i64) -> c_int;
    fn sqlite3_column_text(stmt: *mut Sqlite3Stmt, i_col: c_int) -> *const c_char;
    fn sqlite3_column_double(stmt: *mut Sqlite3Stmt, i_col: c_int) -> c_double;
    fn sqlite3_column_int64(stmt: *mut Sqlite3Stmt, i_col: c_int) -> i64;
    fn sqlite3_reset(stmt: *mut Sqlite3Stmt) -> c_int;
    fn sqlite3_clear_bindings(stmt: *mut Sqlite3Stmt) -> c_int;
    fn sqlite3_free(ptr: *mut c_void);
}

pub(crate) unsafe fn step_stmt(stmt: *mut Sqlite3Stmt) -> c_int {
    sqlite3_step(stmt)
}

pub(crate) unsafe fn reset_stmt(stmt: *mut Sqlite3Stmt) -> c_int {
    sqlite3_reset(stmt)
}

pub(crate) unsafe fn clear_bindings(stmt: *mut Sqlite3Stmt) -> c_int {
    sqlite3_clear_bindings(stmt)
}

pub(crate) unsafe fn finalize_stmt(stmt: *mut Sqlite3Stmt) -> c_int {
    sqlite3_finalize(stmt)
}

pub(crate) unsafe fn close_db(db: *mut Sqlite3) -> c_int {
    sqlite3_close_v2(db)
}

pub(crate) fn last_error(db: *mut Sqlite3) -> String {
    if db.is_null() {
        return "Null database pointer".to_string();
    }
    unsafe {
        let msg = sqlite3_errmsg(db);
        if msg.is_null() {
            "Unknown SQLite error".to_string()
        } else {
            CStr::from_ptr(msg).to_string_lossy().into_owned()
        }
    }
}

pub(crate) fn set_memory_limits(
    db: *mut Sqlite3,
    cache_size_kib: i32,
    mmap_size_bytes: i64,
) -> Result<(), String> {
    let cache_kib = if cache_size_kib <= 0 { 16384 } else { cache_size_kib };
    exec_sql(db, &format!("PRAGMA cache_size = -{};", cache_kib))?;
    if mmap_size_bytes > 0 {
        exec_sql(db, &format!("PRAGMA mmap_size = {};", mmap_size_bytes))?;
    }
    Ok(())
}

pub(crate) fn open_sqlite_with_options(
    path_opt: Option<&str>,
    cache_size_kib: i32,
    mmap_size_bytes: i64,
) -> Result<*mut Sqlite3, String> {
    let mut db: *mut Sqlite3 = ptr::null_mut();
    let is_memory = match path_opt {
        None => true,
        Some(s) if s.is_empty() || s == ":memory:" => true,
        Some(_) => false,
    };

    let flags = if is_memory {
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_MEMORY
    } else {
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
    };

    let path_c = if is_memory {
        CString::new(":memory:").unwrap()
    } else {
        CString::new(path_opt.unwrap()).map_err(|e| format!("Invalid path: {}", e))?
    };

    let rc = unsafe { sqlite3_open_v2(path_c.as_ptr(), &mut db, flags, ptr::null()) };
    if rc != SQLITE_OK {
        let err = last_error(db);
        if !db.is_null() {
            unsafe { sqlite3_close_v2(db) };
        }
        return Err(format!("Failed to open SQLite database: {}", err));
    }

    let cache_kib = if cache_size_kib <= 0 { 16384 } else { cache_size_kib };
    let mmap_bytes = if mmap_size_bytes <= 0 { 67108864 } else { mmap_size_bytes };

    let init_result = (|| -> Result<(), String> {
        exec_sql(db, "PRAGMA busy_timeout = 5000;")?;
        if !is_memory {
            exec_sql(db, "PRAGMA journal_mode = WAL;")?;
            exec_sql(db, &format!("PRAGMA mmap_size = {};", mmap_bytes))?;
        }
        exec_sql(db, "PRAGMA synchronous = NORMAL;")?;
        exec_sql(db, "PRAGMA temp_store = MEMORY;")?;
        exec_sql(db, &format!("PRAGMA cache_size = -{};", cache_kib))?;

        // Create FTS5 virtual table using unicode61 tokenizer with diacritics stripping
        let create_table_sql = "CREATE VIRTUAL TABLE IF NOT EXISTS fts_documents USING fts5(\
            identifier UNINDEXED, \
            path UNINDEXED, \
            title, \
            content, \
            tokenize = 'unicode61 remove_diacritics 2'\
        );";
        exec_sql(db, create_table_sql)?;
        exec_sql(db, "CREATE TABLE IF NOT EXISTS fts_meta (key TEXT PRIMARY KEY, value TEXT);")?;
        exec_sql(db, "CREATE TABLE IF NOT EXISTS fts_doc_meta (identifier TEXT PRIMARY KEY, hash INTEGER);")?;
        Ok(())
    })();

    if let Err(e) = init_result {
        unsafe { sqlite3_close_v2(db) };
        return Err(e);
    }

    Ok(db)
}

pub(crate) fn exec_sql(db: *mut Sqlite3, sql: &str) -> Result<(), String> {
    let sql_c = CString::new(sql).map_err(|e| format!("Invalid SQL string: {}", e))?;
    let mut err_msg: *mut c_char = ptr::null_mut();
    let rc = unsafe { sqlite3_exec(db, sql_c.as_ptr(), None, ptr::null_mut(), &mut err_msg) };
    if rc != SQLITE_OK {
        let err_str = if !err_msg.is_null() {
            let s = unsafe { CStr::from_ptr(err_msg) }.to_string_lossy().into_owned();
            unsafe { sqlite3_free(err_msg as *mut c_void) };
            s
        } else {
            last_error(db)
        };
        return Err(format!("SQL exec error: {}", err_str));
    }
    Ok(())
}

pub(crate) fn prepare_stmt(db: *mut Sqlite3, sql: &str) -> Result<*mut Sqlite3Stmt, String> {
    let sql_c = CString::new(sql).map_err(|e| format!("Invalid SQL string: {}", e))?;
    let mut stmt: *mut Sqlite3Stmt = ptr::null_mut();
    let rc = unsafe {
        sqlite3_prepare_v2(
            db,
            sql_c.as_ptr(),
            sql_c.as_bytes_with_nul().len() as c_int,
            &mut stmt,
            ptr::null_mut(),
        )
    };
    if rc != SQLITE_OK {
        return Err(format!("Failed to prepare SQL statement: {}", last_error(db)));
    }
    Ok(stmt)
}

pub(crate) fn bind_text(stmt: *mut Sqlite3Stmt, idx: i32, text: &str) -> Result<(), String> {
    let text_c = CString::new(text).map_err(|e| format!("Invalid string for bind: {}", e))?;
    let rc = unsafe {
        sqlite3_bind_text(
            stmt,
            idx as c_int,
            text_c.as_ptr(),
            text_c.as_bytes().len() as c_int,
            SQLITE_TRANSIENT,
        )
    };
    if rc != SQLITE_OK {
        return Err("Failed to bind text".to_string());
    }
    Ok(())
}

pub(crate) fn bind_int(stmt: *mut Sqlite3Stmt, idx: i32, val: i32) -> Result<(), String> {
    let rc = unsafe { sqlite3_bind_int(stmt, idx as c_int, val as c_int) };
    if rc != SQLITE_OK {
        return Err("Failed to bind int".to_string());
    }
    Ok(())
}

pub(crate) fn bind_int64(stmt: *mut Sqlite3Stmt, idx: i32, val: i64) -> Result<(), String> {
    let rc = unsafe { sqlite3_bind_int64(stmt, idx as c_int, val) };
    if rc != SQLITE_OK {
        return Err("Failed to bind int64".to_string());
    }
    Ok(())
}

pub(crate) fn column_text(stmt: *mut Sqlite3Stmt, col: i32) -> String {
    unsafe {
        let ptr = sqlite3_column_text(stmt, col as c_int);
        if ptr.is_null() {
            String::new()
        } else {
            CStr::from_ptr(ptr).to_string_lossy().into_owned()
        }
    }
}

pub(crate) fn column_double(stmt: *mut Sqlite3Stmt, col: i32) -> f64 {
    unsafe { sqlite3_column_double(stmt, col as c_int) }
}

pub(crate) fn column_int64(stmt: *mut Sqlite3Stmt, col: i32) -> i64 {
    unsafe { sqlite3_column_int64(stmt, col as c_int) }
}
