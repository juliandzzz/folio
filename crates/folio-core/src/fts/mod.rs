pub mod db;
pub mod types;

use std::sync::Mutex;
pub use types::FtsHit;

/// 64-bit FNV-1a hash function for ultra-fast, deterministic content change detection.
pub fn fnv1a_hash(parts: &[&str]) -> i64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    for part in parts {
        for &byte in part.as_bytes() {
            hash ^= byte as u64;
            hash = hash.wrapping_mul(0x100000001b3);
        }
        hash ^= 0xff;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash as i64
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct IncrementalStats {
    pub added: usize,
    pub updated: usize,
    pub deleted: usize,
    pub unchanged: usize,
}

/// Thread-safe Full-Text Search index backed by SQLite FTS5.
pub struct FtsIndex {
    db: Mutex<*mut db::Sqlite3>,
}

unsafe impl Send for FtsIndex {}
unsafe impl Sync for FtsIndex {}

impl FtsIndex {
    /// Opens an in-memory or on-disk FTS5 index with default memory limits (16MB cache, 64MB mmap).
    pub fn open(path_opt: Option<&str>) -> Result<Self, String> {
        Self::open_with_options(path_opt, 16384, 67108864)
    }

    /// Opens an in-memory or on-disk FTS5 index with custom cache and mmap limits.
    pub fn open_with_options(
        path_opt: Option<&str>,
        cache_size_kib: i32,
        mmap_size_bytes: i64,
    ) -> Result<Self, String> {
        let db_ptr = db::open_sqlite_with_options(path_opt, cache_size_kib, mmap_size_bytes)?;
        Ok(Self {
            db: Mutex::new(db_ptr),
        })
    }

    /// Dynamically updates memory limits (PRAGMA cache_size & mmap_size) on the live database.
    pub fn set_memory_limits(&self, cache_size_kib: i32, mmap_size_bytes: i64) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        db::set_memory_limits(*db_guard, cache_size_kib, mmap_size_bytes)
    }

    /// Indexes or updates a document with identifier, file path, title, and full-text content.
    pub fn index_document(
        &self,
        identifier: &str,
        path: &str,
        title: &str,
        content: &str,
    ) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;

        // 1. Remove existing document with the same identifier if present
        let del_sql = "DELETE FROM fts_documents WHERE identifier = ?1;";
        let del_stmt = db::prepare_stmt(db, del_sql)?;
        let del_res = (|| {
            db::bind_text(del_stmt, 1, identifier)?;
            let rc = unsafe { db::step_stmt(del_stmt) };
            if rc != db::SQLITE_DONE {
                return Err(format!("Delete error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(del_stmt) };
        del_res?;

        // 2. Insert new document
        let ins_sql =
            "INSERT INTO fts_documents (identifier, path, title, content) VALUES (?1, ?2, ?3, ?4);";
        let ins_stmt = db::prepare_stmt(db, ins_sql)?;
        let ins_res = (|| {
            db::bind_text(ins_stmt, 1, identifier)?;
            db::bind_text(ins_stmt, 2, path)?;
            db::bind_text(ins_stmt, 3, title)?;
            db::bind_text(ins_stmt, 4, content)?;
            let rc = unsafe { db::step_stmt(ins_stmt) };
            if rc != db::SQLITE_DONE {
                return Err(format!("Insert error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(ins_stmt) };
        ins_res?;

        // 3. Update document metadata hash
        let meta_sql = "INSERT OR REPLACE INTO fts_doc_meta (identifier, hash) VALUES (?1, ?2);";
        let meta_stmt = db::prepare_stmt(db, meta_sql)?;
        let hash = fnv1a_hash(&[path, title, content]);
        let meta_res = (|| {
            db::bind_text(meta_stmt, 1, identifier)?;
            db::bind_int64(meta_stmt, 2, hash)?;
            let rc = unsafe { db::step_stmt(meta_stmt) };
            if rc != db::SQLITE_DONE {
                return Err(format!("Insert meta error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(meta_stmt) };
        meta_res?;

        Ok(())
    }

    /// Indexes or updates multiple documents in one transaction.
    pub fn batch_index_documents(
        &self,
        docs: &[(&str, &str, &str, &str)],
    ) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;
        db::exec_sql(db, "BEGIN IMMEDIATE TRANSACTION;")?;

        let result = (|| {
            let del_stmt = db::prepare_stmt(db, "DELETE FROM fts_documents WHERE identifier = ?1;")?;
            let ins_stmt = db::prepare_stmt(
                db,
                "INSERT INTO fts_documents (identifier, path, title, content) VALUES (?1, ?2, ?3, ?4);",
            )?;
            let ins_meta_stmt = db::prepare_stmt(
                db,
                "INSERT OR REPLACE INTO fts_doc_meta (identifier, hash) VALUES (?1, ?2);",
            )?;
            let result = (|| {
                for &(identifier, path, title, content) in docs {
                    unsafe { db::reset_stmt(del_stmt); db::clear_bindings(del_stmt); }
                    db::bind_text(del_stmt, 1, identifier)?;
                    if unsafe { db::step_stmt(del_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Delete error: {}", db::last_error(db)));
                    }
                    unsafe { db::reset_stmt(ins_stmt); db::clear_bindings(ins_stmt); }
                    for (idx, value) in [identifier, path, title, content].iter().enumerate() {
                        db::bind_text(ins_stmt, (idx + 1) as i32, value)?;
                    }
                    if unsafe { db::step_stmt(ins_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Insert error: {}", db::last_error(db)));
                    }
                    unsafe { db::reset_stmt(ins_meta_stmt); db::clear_bindings(ins_meta_stmt); }
                    db::bind_text(ins_meta_stmt, 1, identifier)?;
                    db::bind_int64(ins_meta_stmt, 2, fnv1a_hash(&[path, title, content]))?;
                    if unsafe { db::step_stmt(ins_meta_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Insert meta error: {}", db::last_error(db)));
                    }
                }
                Ok(())
            })();
            unsafe {
                db::finalize_stmt(del_stmt);
                db::finalize_stmt(ins_stmt);
                db::finalize_stmt(ins_meta_stmt);
            }
            result
        })();

        match result {
            Ok(()) => db::exec_sql(db, "COMMIT;").map_err(|e| {
                let _ = db::exec_sql(db, "ROLLBACK;");
                e
            }),
            Err(e) => {
                let _ = db::exec_sql(db, "ROLLBACK;");
                Err(e)
            }
        }
    }

    /// Incrementally updates the FTS index comparing against persisted document hashes.
    /// Only new or modified entries are indexed into SQLite FTS5; deleted entries are pruned.
    /// Unchanged entries are skipped with zero SQLite disk writes.
    pub fn index_incremental(
        &self,
        docs: &[(&str, &str, &str, &str)],
    ) -> Result<IncrementalStats, String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;

        // 1. Read existing metadata (identifier -> hash)
        let mut existing_map: std::collections::HashMap<String, i64> =
            std::collections::HashMap::with_capacity(docs.len());
        let meta_query = "SELECT identifier, hash FROM fts_doc_meta;";
        let stmt = db::prepare_stmt(db, meta_query)?;
        let query_res = (|| {
            while unsafe { db::step_stmt(stmt) } == db::SQLITE_ROW {
                let id = db::column_text(stmt, 0);
                let hash = db::column_int64(stmt, 1);
                existing_map.insert(id, hash);
            }
            Ok::<(), String>(())
        })();
        unsafe { db::finalize_stmt(stmt) };
        query_res?;

        // 2. Classify incoming docs
        let mut current_ids = std::collections::HashSet::with_capacity(docs.len());
        let mut to_add = Vec::new();
        let mut to_update = Vec::new();
        let mut unchanged_count = 0;

        for &(id, path, title, content) in docs {
            current_ids.insert(id);
            let new_hash = fnv1a_hash(&[path, title, content]);
            match existing_map.get(id) {
                None => to_add.push((id, path, title, content, new_hash)),
                Some(&old_hash) if old_hash != new_hash => {
                    to_update.push((id, path, title, content, new_hash))
                }
                Some(_) => unchanged_count += 1,
            }
        }

        // 3. Classify docs to delete
        let mut to_delete = Vec::new();
        for id in existing_map.keys() {
            if !current_ids.contains(id.as_str()) {
                to_delete.push(id.clone());
            }
        }

        // Fast path: absolutely nothing changed!
        if to_add.is_empty() && to_update.is_empty() && to_delete.is_empty() {
            return Ok(IncrementalStats {
                added: 0,
                updated: 0,
                deleted: 0,
                unchanged: unchanged_count,
            });
        }

        // 4. Execute incremental batch inside a single transaction
        db::exec_sql(db, "BEGIN IMMEDIATE TRANSACTION;")?;

        let tx_res = (|| {
            let del_doc_stmt =
                db::prepare_stmt(db, "DELETE FROM fts_documents WHERE identifier = ?1;")?;
            let del_meta_stmt =
                db::prepare_stmt(db, "DELETE FROM fts_doc_meta WHERE identifier = ?1;")?;
            let ins_doc_stmt = db::prepare_stmt(
                db,
                "INSERT INTO fts_documents (identifier, path, title, content) VALUES (?1, ?2, ?3, ?4);",
            )?;
            let ins_meta_stmt = db::prepare_stmt(
                db,
                "INSERT OR REPLACE INTO fts_doc_meta (identifier, hash) VALUES (?1, ?2);",
            )?;

            let inner_res = (|| {
                // Delete removed docs
                for id in &to_delete {
                    unsafe {
                        db::reset_stmt(del_doc_stmt);
                        db::clear_bindings(del_doc_stmt);
                    }
                    db::bind_text(del_doc_stmt, 1, id)?;
                    if unsafe { db::step_stmt(del_doc_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Delete error: {}", db::last_error(db)));
                    }

                    unsafe {
                        db::reset_stmt(del_meta_stmt);
                        db::clear_bindings(del_meta_stmt);
                    }
                    db::bind_text(del_meta_stmt, 1, id)?;
                    if unsafe { db::step_stmt(del_meta_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Delete meta error: {}", db::last_error(db)));
                    }
                }

                // Delete old versions of docs to update or add to guarantee idempotency and avoid duplicates
                for &(id, _, _, _, _) in to_update.iter().chain(to_add.iter()) {
                    unsafe {
                        db::reset_stmt(del_doc_stmt);
                        db::clear_bindings(del_doc_stmt);
                    }
                    db::bind_text(del_doc_stmt, 1, id)?;
                    if unsafe { db::step_stmt(del_doc_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Delete error: {}", db::last_error(db)));
                    }
                }

                // Insert new and updated docs
                for &(id, path, title, content, hash) in to_add.iter().chain(to_update.iter()) {
                    unsafe {
                        db::reset_stmt(ins_doc_stmt);
                        db::clear_bindings(ins_doc_stmt);
                    }
                    for (idx, val) in [id, path, title, content].iter().enumerate() {
                        db::bind_text(ins_doc_stmt, (idx + 1) as i32, val)?;
                    }
                    if unsafe { db::step_stmt(ins_doc_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Insert doc error: {}", db::last_error(db)));
                    }

                    unsafe {
                        db::reset_stmt(ins_meta_stmt);
                        db::clear_bindings(ins_meta_stmt);
                    }
                    db::bind_text(ins_meta_stmt, 1, id)?;
                    db::bind_int64(ins_meta_stmt, 2, hash)?;
                    if unsafe { db::step_stmt(ins_meta_stmt) } != db::SQLITE_DONE {
                        return Err(format!("Insert meta error: {}", db::last_error(db)));
                    }
                }

                Ok(())
            })();

            unsafe {
                db::finalize_stmt(del_doc_stmt);
                db::finalize_stmt(del_meta_stmt);
                db::finalize_stmt(ins_doc_stmt);
                db::finalize_stmt(ins_meta_stmt);
            }
            inner_res
        })();

        match tx_res {
            Ok(()) => db::exec_sql(db, "COMMIT;").map_err(|e| {
                let _ = db::exec_sql(db, "ROLLBACK;");
                e
            })?,
            Err(e) => {
                let _ = db::exec_sql(db, "ROLLBACK;");
                return Err(e);
            }
        }

        Ok(IncrementalStats {
            added: to_add.len(),
            updated: to_update.len(),
            deleted: to_delete.len(),
            unchanged: unchanged_count,
        })
    }

    /// Removes a document from the index by its identifier.
    pub fn remove_document(&self, identifier: &str) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;

        let del_sql = "DELETE FROM fts_documents WHERE identifier = ?1;";
        let del_stmt = db::prepare_stmt(db, del_sql)?;
        let del_res = (|| {
            db::bind_text(del_stmt, 1, identifier)?;
            let rc = unsafe { db::step_stmt(del_stmt) };
            if rc != db::SQLITE_DONE {
                return Err(format!("Delete error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(del_stmt) };
        del_res?;

        let del_meta_sql = "DELETE FROM fts_doc_meta WHERE identifier = ?1;";
        let del_meta_stmt = db::prepare_stmt(db, del_meta_sql)?;
        let del_meta_res = (|| {
            db::bind_text(del_meta_stmt, 1, identifier)?;
            let rc = unsafe { db::step_stmt(del_meta_stmt) };
            if rc != db::SQLITE_DONE {
                return Err(format!("Delete meta error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(del_meta_stmt) };
        del_meta_res
    }

    /// Clears all indexed documents.
    pub fn clear(&self) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;
        db::exec_sql(db, "DELETE FROM fts_documents;")?;
        db::exec_sql(db, "DELETE FROM fts_doc_meta;")
    }

    /// Sets a key-value pair in the metadata table.
    pub fn set_meta(&self, key: &str, value: &str) -> Result<(), String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;
        let sql = "INSERT OR REPLACE INTO fts_meta (key, value) VALUES (?1, ?2);";
        let stmt = db::prepare_stmt(db, sql)?;
        let res = (|| {
            db::bind_text(stmt, 1, key)?;
            db::bind_text(stmt, 2, value)?;
            if unsafe { db::step_stmt(stmt) } != db::SQLITE_DONE {
                return Err(format!("Set meta error: {}", db::last_error(db)));
            }
            Ok(())
        })();
        unsafe { db::finalize_stmt(stmt); }
        res
    }

    /// Gets a metadata value by key.
    pub fn get_meta(&self, key: &str) -> Result<Option<String>, String> {
        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;
        let sql = "SELECT value FROM fts_meta WHERE key = ?1;";
        let stmt = db::prepare_stmt(db, sql)?;
        let res = (|| {
            db::bind_text(stmt, 1, key)?;
            if unsafe { db::step_stmt(stmt) } == db::SQLITE_ROW {
                let text = db::column_text(stmt, 0);
                return Ok(Some(text));
            }
            Ok(None)
        })();
        unsafe { db::finalize_stmt(stmt); }
        res
    }

    /// Performs a BM25 ranked full-text search against the index.
    pub fn search(&self, query: &str, limit: usize) -> Result<Vec<FtsHit>, String> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let db_guard = self.db.lock().map_err(|e| e.to_string())?;
        let db = *db_guard;

        // Try user query directly first
        match execute_fts_query(db, trimmed, limit) {
            Ok(hits) => Ok(hits),
            Err(_) => {
                // Fallback to token sanitization if user query contains invalid FTS syntax
                let sanitized = sanitize_query(trimmed);
                if !sanitized.is_empty() && sanitized != trimmed {
                    execute_fts_query(db, &sanitized, limit).or(Ok(Vec::new()))
                } else {
                    Ok(Vec::new())
                }
            }
        }
    }
}

impl Drop for FtsIndex {
    fn drop(&mut self) {
        if let Ok(guard) = self.db.lock() {
            let db = *guard;
            if !db.is_null() {
                unsafe { db::close_db(db) };
            }
        }
    }
}

fn execute_fts_query(
    db: *mut db::Sqlite3,
    query_str: &str,
    limit: usize,
) -> Result<Vec<FtsHit>, String> {
    let sql = "SELECT identifier, path, title, bm25(fts_documents, 0.0, 0.0, 10.0, 1.0) AS score, \
               snippet(fts_documents, -1, '<b>', '</b>', '...', 24) AS snippet \
               FROM fts_documents \
               WHERE fts_documents MATCH ?1 \
               ORDER BY score ASC \
               LIMIT ?2;";
    let stmt = db::prepare_stmt(db, sql)?;
    let res = (|| {
        db::bind_text(stmt, 1, query_str)?;
        db::bind_int(stmt, 2, limit as i32)?;
        let mut hits = Vec::new();
        loop {
            let rc = unsafe { db::step_stmt(stmt) };
            if rc == db::SQLITE_ROW {
                let identifier = db::column_text(stmt, 0);
                let path = db::column_text(stmt, 1);
                let title = db::column_text(stmt, 2);
                let score = db::column_double(stmt, 3);
                let snippet = db::column_text(stmt, 4);
                hits.push(FtsHit {
                    identifier,
                    path,
                    title,
                    score,
                    snippet,
                });
            } else if rc == db::SQLITE_DONE {
                break;
            } else {
                return Err(format!("Step error: {}", db::last_error(db)));
            }
        }
        Ok(hits)
    })();
    unsafe { db::finalize_stmt(stmt) };
    res
}

fn sanitize_query(raw: &str) -> String {
    let mut tokens = Vec::new();
    for word in raw.split_whitespace() {
        let is_prefix = word.ends_with('*');
        let clean: String = word
            .chars()
            .filter(|c| c.is_alphanumeric() || *c == '_' || *c == '-')
            .collect();
        if !clean.is_empty() {
            if is_prefix {
                tokens.push(format!("\"{}\"*", clean));
            } else {
                tokens.push(format!("\"{}\"", clean));
            }
        }
    }
    tokens.join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_batch_index_documents() {
        let index = FtsIndex::open(None).unwrap();
        let docs = [("a", "/a", "Alpha", "first document"), ("b", "/b", "Beta", "second document")];
        index.batch_index_documents(&docs).unwrap();
        assert_eq!(index.search("first", 10).unwrap().len(), 1);
        let replacement = [("a", "/a2", "Updated", "replacement text")];
        index.batch_index_documents(&replacement).unwrap();
        let hits = index.search("replacement", 10).unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].path, "/a2");
    }

    #[test]
    fn test_incremental_indexing() {
        let index = FtsIndex::open(None).unwrap();
        let initial_docs = [
            ("doc1", "/path/1.pdf", "Title 1", "Content 1"),
            ("doc2", "/path/2.pdf", "Title 2", "Content 2"),
            ("doc3", "/path/3.pdf", "Title 3", "Content 3"),
        ];
        // 1. Initial indexing
        let stats1 = index.index_incremental(&initial_docs).unwrap();
        assert_eq!(stats1.added, 3);
        assert_eq!(stats1.updated, 0);
        assert_eq!(stats1.deleted, 0);
        assert_eq!(stats1.unchanged, 0);

        // 2. Incremental with identical docs: 100% unchanged, 0 additions/updates/deletions
        let stats2 = index.index_incremental(&initial_docs).unwrap();
        assert_eq!(stats2.added, 0);
        assert_eq!(stats2.updated, 0);
        assert_eq!(stats2.deleted, 0);
        assert_eq!(stats2.unchanged, 3);

        // 3. Incremental: 1 added, 1 modified, 1 deleted
        let modified_docs = [
            ("doc1", "/path/1.pdf", "Title 1", "Content 1"), // unchanged
            ("doc2", "/path/2.pdf", "Title 2 Modified", "Content 2 Modified"), // updated
            ("doc4", "/path/4.pdf", "Title 4", "Content 4"), // added
            // doc3 deleted
        ];
        let stats3 = index.index_incremental(&modified_docs).unwrap();
        assert_eq!(stats3.added, 1);
        assert_eq!(stats3.updated, 1);
        assert_eq!(stats3.deleted, 1);
        assert_eq!(stats3.unchanged, 1);

        // Verify search reflects the changes accurately
        assert_eq!(index.search("Modified", 10).unwrap().len(), 1);
        assert_eq!(index.search("Content 4", 10).unwrap().len(), 1);
        assert_eq!(index.search("Content 3", 10).unwrap().len(), 0);
    }

    #[test]
    fn test_open_memory_and_clear() {
        let index = FtsIndex::open(None).unwrap();
        index
            .index_document(
                "p1",
                "/path/p1.pdf",
                "Quantum Gravity",
                "Text content here",
            )
            .unwrap();
        let hits = index.search("quantum", 10).unwrap();
        assert_eq!(hits.len(), 1);
        index.clear().unwrap();
        let hits_after = index.search("quantum", 10).unwrap();
        assert_eq!(hits_after.len(), 0);
    }

    #[test]
    fn test_indexing_10_scientific_papers() {
        let index = FtsIndex::open(None).unwrap();
        let papers = [
            (
                "einstein1905a",
                "/papers/photoelectric.pdf",
                "Über einen die Erzeugung und Verwandlung des Lichtes betreffenden heuristischen Gesichtspunkt",
                "Author: Albert Einstein. Photoelectric effect and light quanta hypothesis",
            ),
            (
                "einstein1905b",
                "/papers/brownian.pdf",
                "Über die von der molekularkinetischen Theorie der Wärme geforderte Bewegung von in ruhenden Flüssigkeiten suspendierten Teilchen",
                "Author: Albert Einstein. Brownian motion and molecular kinetic theory",
            ),
            (
                "einstein1905c",
                "/papers/relativity.pdf",
                "Zur Elektrodynamik bewegter Körper",
                "Author: Albert Einstein. Special relativity and the electrodynamics of moving bodies",
            ),
            (
                "einstein1905d",
                "/papers/mass_energy.pdf",
                "Ist die Trägheit eines Körpers von seinem Energieinhalt abhängig?",
                "Author: Albert Einstein. Mass-energy equivalence E=mc^2",
            ),
            (
                "bohr1913",
                "/papers/bohr_atom.pdf",
                "On the Constitution of Atoms and Molecules",
                "Author: Niels Bohr. Quantum model of hydrogen atom with discrete energy levels",
            ),
            (
                "heisenberg1925",
                "/papers/matrix_mechanics.pdf",
                "Über quantentheoretische Umdeutung kinematischer und mechanischer Beziehungen",
                "Author: Werner Heisenberg. Matrix formulation of quantum mechanics",
            ),
            (
                "schrodinger1926",
                "/papers/wave_equation.pdf",
                "Quantisierung als Eigenwertproblem",
                "Author: Erwin Schrödinger. Wave mechanics and the Schrödinger equation for quantum systems",
            ),
            (
                "dirac1928",
                "/papers/relativistic_electron.pdf",
                "The Quantum Theory of the Electron",
                "Author: Paul Dirac. Relativistic quantum mechanics and prediction of antimatter positron",
            ),
            (
                "feynman1948",
                "/papers/path_integral.pdf",
                "Space-Time Approach to Non-Relativistic Quantum Mechanics",
                "Author: Richard Feynman. Path integral formulation and quantum electrodynamics",
            ),
            (
                "bell1964",
                "/papers/bell_theorem.pdf",
                "On the Einstein Podolsky Rosen Paradox",
                "Author: John Stewart Bell. Bell's theorem and quantum entanglement nonlocal correlations",
            ),
            (
                "higgs1964",
                "/papers/higgs_mechanism.pdf",
                "Broken Symmetries and the Masses of Gauge Bosons",
                "Author: Peter Higgs. Spontaneous symmetry breaking and massive scalar bosons",
            ),
        ];

        for (id, path, title, content) in papers {
            index.index_document(id, path, title, content).unwrap();
        }

        // Exact match
        let hits_quantum = index.search("quantum", 10).unwrap();
        assert!(hits_quantum.len() >= 5);

        // Prefix match
        let hits_prefix = index.search("einstein*", 10).unwrap();
        assert_eq!(hits_prefix.len(), 5);

        // Phrase query
        let hits_phrase = index.search("\"Brownian motion\"", 5).unwrap();
        assert_eq!(hits_phrase.len(), 1);
        assert_eq!(hits_phrase[0].identifier, "einstein1905b");

        // Snippet test
        assert!(hits_phrase[0].snippet.contains("<b>Brownian motion</b>"));
    }

    #[test]
    fn test_bm25_title_higher_relevance_than_content() {
        let index = FtsIndex::open(None).unwrap();
        // Paper A has the query keyword in the title
        index
            .index_document(
                "title_match",
                "/path/a.pdf",
                "Superconductivity in Layered Materials",
                "Experimental measurements of electrical resistivity at low temperatures.",
            )
            .unwrap();
        // Paper B has the query keyword only in the content body
        index
            .index_document(
                "content_match",
                "/path/b.pdf",
                "Condensed Matter Physics Principles",
                "This volume discusses superconductivity in great mathematical detail.",
            )
            .unwrap();

        let hits = index.search("superconductivity", 10).unwrap();
        assert_eq!(hits.len(), 2);
        // SQLite FTS5 BM25: more negative score = higher relevance
        assert_eq!(hits[0].identifier, "title_match");
        assert_eq!(hits[1].identifier, "content_match");
        assert!(
            hits[0].score < hits[1].score,
            "Title match score ({}) should be more negative than content match score ({})",
            hits[0].score,
            hits[1].score
        );
    }

    #[test]
    fn test_remove_document() {
        let index = FtsIndex::open(None).unwrap();
        index
            .index_document("doc1", "/path/1", "Title 1", "Body 1")
            .unwrap();
        index
            .index_document("doc2", "/path/2", "Title 2", "Body 2")
            .unwrap();

        let hits = index.search("Title*", 10).unwrap();
        assert_eq!(hits.len(), 2);

        index.remove_document("doc1").unwrap();
        let hits_after = index.search("Title*", 10).unwrap();
        assert_eq!(hits_after.len(), 1);
        assert_eq!(hits_after[0].identifier, "doc2");
    }

    #[test]
    fn test_update_document_replaces_old_entry() {
        let index = FtsIndex::open(None).unwrap();
        index
            .index_document("doc1", "/path/1", "Old Title", "Alpha text")
            .unwrap();
        index
            .index_document("doc1", "/path/1_v2", "New Title", "Beta text")
            .unwrap();

        let old_hits = index.search("Alpha", 10).unwrap();
        assert_eq!(old_hits.len(), 0);

        let new_hits = index.search("Beta", 10).unwrap();
        assert_eq!(new_hits.len(), 1);
        assert_eq!(new_hits[0].identifier, "doc1");
        assert_eq!(new_hits[0].title, "New Title");
    }

    #[test]
    fn test_benchmark_1000_documents_search_latency() {
        let index = FtsIndex::open(None).unwrap();
        for i in 0..1000 {
            let id = format!("paper_{}", i);
            let path = format!("/papers/{}.pdf", i);
            let title = format!("Quantum Electrodynamics investigation part {}", i);
            let body = format!(
                "Abstract: Study of positron electron scattering in regime {} with fine structure constant.",
                i
            );
            index.index_document(&id, &path, &title, &body).unwrap();
        }

        let start = std::time::Instant::now();
        let hits = index.search("positron electron", 20).unwrap();
        let elapsed = start.elapsed();

        assert!(!hits.is_empty());
        println!("1,000 document search elapsed: {:?}", elapsed);
        assert!(
            elapsed.as_millis() < 10,
            "Search in 1,000 documents must take < 10ms, took {:?}",
            elapsed
        );
    }

    #[test]
    fn test_search_real_world_1389_entries_bibliography() {
        if let Ok(content) = std::env::var("FOLIO_TEST_BIB").and_then(|p| std::fs::read_to_string(p).map_err(|_| std::env::VarError::NotPresent)) {
            let parsed = crate::parser::parse_bibtex(&content);
            assert!(parsed.items.len() >= 1390, "Must parse at least 1,390 entries");

            let index = FtsIndex::open(None).unwrap();
            let index_start = std::time::Instant::now();
            for item in &parsed.items {
                let id = &item.cite_key;
                let title = item.fields.get("title").map(|s| s.as_str()).unwrap_or("");
                let author = item.fields.get("author").map(|s| s.as_str()).unwrap_or("");
                let abstract_text = item.fields.get("abstract").map(|s| s.as_str()).unwrap_or("");
                let body = format!("{} {}", author, abstract_text);
                index.index_document(id, "", title, &body).unwrap();
            }
            let index_elapsed = index_start.elapsed();
            println!("Indexed 1,389 entries in {:?}", index_elapsed);

            // Search queries
            let search_start = std::time::Instant::now();
            let hits = index.search("quantum", 20).unwrap();
            let search_elapsed = search_start.elapsed();
            println!("Query 'quantum' found {} hits in {:?}", hits.len(), search_elapsed);
            assert!(search_elapsed.as_millis() < 5, "Instant search query on 1,389 entries took {:?}", search_elapsed);
            assert!(!hits.is_empty(), "Expected results for query 'quantum'");

            let hits2 = index.search("learning", 20).unwrap();
            assert!(!hits2.is_empty(), "Expected results for query 'learning'");
        }
    }
}
