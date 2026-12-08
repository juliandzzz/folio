pub mod c_abi;
pub mod fts;
pub mod parser;
pub mod parsers;
pub mod transcoder;

pub use c_abi::*;

use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};
use std::panic::catch_unwind;

/// Returns the version string of bib_core.
#[no_mangle]
pub extern "C" fn bib_core_version() -> *const c_char {
    static VERSION: &str = concat!(env!("CARGO_PKG_VERSION"), "\0");
    VERSION.as_ptr() as *const c_char
}

/// Transcodes a TeX-encoded string into Unicode.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_tex_to_unicode(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let converted = transcoder::tex_to_unicode(s);
                CString::new(converted.as_bytes()).ok()
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Transcodes a Unicode string into TeX escaped sequences.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_unicode_to_tex(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let converted = transcoder::unicode_to_tex(s);
                CString::new(converted.as_bytes()).ok()
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses a BibTeX string and returns a JSON serialized representation:
/// {
///   "items": [
///     { "entry_type": "article", "cite_key": "key1", "fields": { "title": "..." } }
///   ],
///   "macros": { "jacs": "..." },
///   "document_info": { ... },
///   "comments": [ ... ],
///   "preambles": [ ... ],
///   "errors": [ ... ]
/// }
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_string(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parser::parse_bibtex(s);
                serde_json::to_string(&parsed).ok().and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses a RIS format string into a JSON array of `BibItemPayload`.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_ris(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parsers::parse_ris(s);
                serde_json::to_string(&parsed).ok().and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses a Refer / EndNote format string into a JSON array of `BibItemPayload`.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_refer(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parsers::parse_refer(s);
                serde_json::to_string(&parsed).ok().and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses a Medline / PubMed tagged format string into a JSON array of `BibItemPayload`.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_medline(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parsers::parse_medline(s);
                serde_json::to_string(&parsed).ok().and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses a PubMed XML string into a JSON array of `BibItemPayload`.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_pubmed_xml(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parsers::parse_pubmed_xml(s);
                serde_json::to_string(&parsed).ok().and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Parses tagged literature exports and returns JSON BibItemPayloads.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_tagged(input: *const c_char, format: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    let result = catch_unwind(|| {
        let text = CStr::from_ptr(input).to_str().ok()?;
        let fmt = if format.is_null() { "tagged" } else { CStr::from_ptr(format).to_str().unwrap_or("tagged") };
        let json = serde_json::to_string(&parsers::parse_tagged(text, fmt)).ok()?;
        CString::new(json).ok()
    });
    match result { Ok(Some(s)) => s.into_raw(), _ => std::ptr::null_mut() }
}

/// Parses MODS, Dublin Core or PRISM XML metadata and returns JSON BibItemPayloads.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_metadata_xml(input: *const c_char, format: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    let result = catch_unwind(|| {
        let text = CStr::from_ptr(input).to_str().ok()?;
        let fmt = if format.is_null() { "xml" } else { CStr::from_ptr(format).to_str().unwrap_or("xml") };
        let json = serde_json::to_string(&parsers::parse_xml(text, fmt)).ok()?;
        CString::new(json).ok()
    });
    match result { Ok(Some(s)) => s.into_raw(), _ => std::ptr::null_mut() }
}

/// Parses a DOI or DOI URL and returns JSON BibItemPayloads.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_doi(input: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    let result = catch_unwind(|| {
        let text = CStr::from_ptr(input).to_str().ok()?;
        let json = serde_json::to_string(&parsers::parse_doi(text)).ok()?;
        CString::new(json).ok()
    });
    match result { Ok(Some(s)) => s.into_raw(), _ => std::ptr::null_mut() }
}

/// Formats a BibTeX entry from its entry type, cite key, and a JSON object string of fields.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_format_entry(
    entry_type: *const c_char,
    cite_key: *const c_char,
    fields_json: *const c_char,
) -> *mut c_char {
    if entry_type.is_null() || cite_key.is_null() || fields_json.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let e_type = CStr::from_ptr(entry_type).to_str().ok()?;
        let key = CStr::from_ptr(cite_key).to_str().ok()?;
        let json_str = CStr::from_ptr(fields_json).to_str().ok()?;

        let fields: HashMap<String, String> = serde_json::from_str(json_str).ok()?;
        let formatted = parser::format_bibtex_entry(e_type, key, &fields);
        CString::new(formatted.as_bytes()).ok()
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Splits a BibTeX author name according to Oren Patashnik's rules into JSON:
/// { "first": "...", "von": "...", "last": "...", "jr": "..." }
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_split_author_name(name: *const c_char) -> *mut c_char {
    if name.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let name_str = CStr::from_ptr(name).to_str().ok()?;
        let components = parser::parse_author_name(name_str);
        serde_json::to_string(&components).ok().and_then(|json| CString::new(json).ok())
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Splits an author string on top-level "and" (respecting braces) and parses each author into components.
/// Returns a JSON array of parsed authors:
/// [ { "original": "...", "first": "...", "von": "...", "last": "...", "jr": "..." }, ... ]
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_split_authors(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let input_str = CStr::from_ptr(input).to_str().ok()?;
        let authors = parser::split_and_parse_authors(input_str);
        serde_json::to_string(&authors).ok().and_then(|json| CString::new(json).ok())
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Calculates the normalized Damerau-Levenshtein similarity between two strings (0.0 to 1.0).
#[no_mangle]
pub unsafe extern "C" fn bib_string_similarity(a: *const c_char, b: *const c_char) -> f64 {
    if a.is_null() || b.is_null() {
        return 0.0;
    }
    let result = catch_unwind(|| {
        let s_a = CStr::from_ptr(a).to_str().ok()?;
        let s_b = CStr::from_ptr(b).to_str().ok()?;
        Some(strsim::normalized_damerau_levenshtein(s_a, s_b))
    });

    match result {
        Ok(Some(score)) => score,
        _ => 0.0,
    }
}

/// Frees a string allocated by `bib_core`.
#[no_mangle]
pub unsafe extern "C" fn bib_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

/// Opaque handle to an FTS5 index instance.
pub struct BibFtsIndex {
    inner: fts::FtsIndex,
}

/// Creates or opens a Full-Text Search index.
/// If db_path is NULL or ":memory:", creates an in-memory database.
/// Returns NULL on error.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_open(db_path: *const c_char) -> *mut BibFtsIndex {
    let result = catch_unwind(|| {
        let path_opt = if db_path.is_null() {
            None
        } else {
            CStr::from_ptr(db_path).to_str().ok()
        };
        fts::FtsIndex::open(path_opt).ok().map(|idx| {
            Box::into_raw(Box::new(BibFtsIndex { inner: idx }))
        })
    });

    match result {
        Ok(Some(ptr)) => ptr,
        _ => std::ptr::null_mut(),
    }
}

/// Creates or opens a Full-Text Search index with custom cache and mmap limits.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_open_with_options(
    db_path: *const c_char,
    cache_size_kib: c_int,
    mmap_size_bytes: i64,
) -> *mut BibFtsIndex {
    let result = catch_unwind(|| {
        let path_opt = if db_path.is_null() {
            None
        } else {
            CStr::from_ptr(db_path).to_str().ok()
        };
        fts::FtsIndex::open_with_options(path_opt, cache_size_kib as i32, mmap_size_bytes)
            .ok()
            .map(|idx| Box::into_raw(Box::new(BibFtsIndex { inner: idx })))
    });

    match result {
        Ok(Some(ptr)) => ptr,
        _ => std::ptr::null_mut(),
    }
}

/// Dynamically updates memory limits (PRAGMA cache_size & mmap_size) on the live index.
/// Returns 0 on success, -1 on error or NULL index.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_set_memory_limits(
    index: *mut BibFtsIndex,
    cache_size_kib: c_int,
    mmap_size_bytes: i64,
) -> c_int {
    if index.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let idx = &*index;
        if idx.inner.set_memory_limits(cache_size_kib as i32, mmap_size_bytes).is_ok() {
            0
        } else {
            -1
        }
    });

    result.unwrap_or(-1)
}

/// Closes the index and frees all associated SQLite and memory resources.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_close(index: *mut BibFtsIndex) {
    if !index.is_null() {
        let _ = catch_unwind(|| {
            drop(Box::from_raw(index));
        });
    }
}

/// Indexes or updates a document in the FTS engine.
/// - identifier: Unique string (e.g. publication citeKey or identifierURL)
/// - path: Path to local PDF/file (can be empty string or NULL)
/// - title: Title of publication (given 10x weight in BM25 ranking)
/// - content: Extracted full text from the PDF
/// Returns 0 on success, non-zero on failure.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_index_document(
    index: *mut BibFtsIndex,
    identifier: *const c_char,
    path: *const c_char,
    title: *const c_char,
    content: *const c_char,
) -> i32 {
    if index.is_null() || identifier.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let idx = &(*index).inner;
        let id = CStr::from_ptr(identifier).to_str().ok()?;
        let p = if path.is_null() {
            ""
        } else {
            CStr::from_ptr(path).to_str().unwrap_or("")
        };
        let t = if title.is_null() {
            ""
        } else {
            CStr::from_ptr(title).to_str().unwrap_or("")
        };
        let c = if content.is_null() {
            ""
        } else {
            CStr::from_ptr(content).to_str().unwrap_or("")
        };

        if idx.index_document(id, p, t, c).is_ok() {
            Some(0)
        } else {
            Some(-1)
        }
    });

    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Indexes or updates an array of documents encoded as JSON tuples:
/// `[[identifier, path, title, content], ...]`.
/// Returns 0 on success, non-zero on invalid input or database failure.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_batch_index(
    index: *mut BibFtsIndex,
    docs_json: *const c_char,
) -> c_int {
    if index.is_null() || docs_json.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let json = CStr::from_ptr(docs_json).to_str().ok()?;
        let docs: Vec<[String; 4]> = serde_json::from_str(json).ok()?;
        let refs: Vec<(&str, &str, &str, &str)> = docs.iter()
            .map(|doc| (doc[0].as_str(), doc[1].as_str(), doc[2].as_str(), doc[3].as_str()))
            .collect();
        Some(if (*index).inner.batch_index_documents(&refs).is_ok() { 0 } else { -1 })
    });
    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Execution statistics from incremental FTS indexing.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BibIncrementalStats {
    pub added: u32,
    pub updated: u32,
    pub deleted: u32,
    pub unchanged: u32,
}

/// Incrementally updates the index from a JSON array of documents:
/// `[[identifier, path, title, content], ...]`.
/// Unchanged documents are skipped using persisted FNV-1a hashes.
/// Output statistics are written to `out_stats` if not NULL.
/// Returns 0 on success, non-zero on error.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_batch_index_incremental(
    index: *mut BibFtsIndex,
    docs_json: *const c_char,
    out_stats: *mut BibIncrementalStats,
) -> c_int {
    if index.is_null() || docs_json.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let json = CStr::from_ptr(docs_json).to_str().ok()?;
        let docs: Vec<[String; 4]> = serde_json::from_str(json).ok()?;
        let refs: Vec<(&str, &str, &str, &str)> = docs
            .iter()
            .map(|doc| (doc[0].as_str(), doc[1].as_str(), doc[2].as_str(), doc[3].as_str()))
            .collect();
        let stats = (*index).inner.index_incremental(&refs).ok()?;
        if !out_stats.is_null() {
            *out_stats = BibIncrementalStats {
                added: stats.added as u32,
                updated: stats.updated as u32,
                deleted: stats.deleted as u32,
                unchanged: stats.unchanged as u32,
            };
        }
        Some(0)
    });
    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Removes a document from the FTS index by its identifier.
/// Returns 0 on success, non-zero on failure.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_remove_document(
    index: *mut BibFtsIndex,
    identifier: *const c_char,
) -> i32 {
    if index.is_null() || identifier.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let idx = &(*index).inner;
        let id = CStr::from_ptr(identifier).to_str().ok()?;
        if idx.remove_document(id).is_ok() {
            Some(0)
        } else {
            Some(-1)
        }
    });

    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Clears all documents from the index.
/// Returns 0 on success, non-zero on failure.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_clear(index: *mut BibFtsIndex) -> i32 {
    if index.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let idx = &(*index).inner;
        if idx.clear().is_ok() {
            Some(0)
        } else {
            Some(-1)
        }
    });

    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Sets a key-value pair in the metadata table of the FTS database.
/// Returns 0 on success, non-zero on error.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_set_meta(
    index: *mut BibFtsIndex,
    key: *const c_char,
    value: *const c_char,
) -> c_int {
    if index.is_null() || key.is_null() || value.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let k = CStr::from_ptr(key).to_str().ok()?;
        let v = CStr::from_ptr(value).to_str().ok()?;
        Some(if (*index).inner.set_meta(k, v).is_ok() { 0 } else { -1 })
    });
    result.unwrap_or(Some(-1)).unwrap_or(-1)
}

/// Gets a metadata string by key from the FTS database.
/// The returned string must be freed with bib_string_free, or NULL if not found / error.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_get_meta(
    index: *mut BibFtsIndex,
    key: *const c_char,
) -> *mut c_char {
    if index.is_null() || key.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let k = CStr::from_ptr(key).to_str().ok()?;
        let val_opt = (*index).inner.get_meta(k).ok()?;
        val_opt.and_then(|val| CString::new(val).ok()).map(|cs| cs.into_raw())
    });
    result.unwrap_or(None).unwrap_or(std::ptr::null_mut())
}

/// Performs a BM25 ranked full-text search against the index.
/// Returns a JSON array of hits, or NULL if query fails.
/// Caller must free the returned string with `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_fts_search(
    index: *mut BibFtsIndex,
    query: *const c_char,
    max_results: u32,
) -> *mut c_char {
    if index.is_null() || query.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let idx = &(*index).inner;
        let q = CStr::from_ptr(query).to_str().ok()?;
        let limit = if max_results == 0 { 50 } else { max_results as usize };
        let hits = idx.search(q, limit).ok()?;
        let json = serde_json::to_string(&hits).ok()?;
        CString::new(json).ok()
    });

    match result {
        Ok(Some(c_str)) => c_str.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

/// Indexes or updates a document in the FTS engine (alias).
#[no_mangle]
pub unsafe extern "C" fn bib_index_document(
    index: *mut BibFtsIndex,
    identifier: *const c_char,
    path: *const c_char,
    title: *const c_char,
    content: *const c_char,
) -> i32 {
    bib_fts_index_document(index, identifier, path, title, content)
}

/// Performs a BM25 ranked full-text search against the index (alias).
#[no_mangle]
pub unsafe extern "C" fn bib_search_documents(
    index: *mut BibFtsIndex,
    query: *const c_char,
    max_results: u32,
) -> *mut c_char {
    bib_fts_search(index, query, max_results)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_version() {
        let ver_ptr = bib_core_version();
        assert!(!ver_ptr.is_null());
        let ver_str = unsafe { CStr::from_ptr(ver_ptr) }.to_str().unwrap();
        assert_eq!(ver_str, "0.1.0");
    }

    #[test]
    fn test_c_abi_tex_to_unicode() {
        let input = CString::new("Schr{\\\"o}dinger").unwrap();
        let ptr = unsafe { bib_tex_to_unicode(input.as_ptr()) };
        assert!(!ptr.is_null());
        let output = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert_eq!(output, "Schrödinger");
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_unicode_to_tex() {
        let input = CString::new("Schrödinger").unwrap();
        let ptr = unsafe { bib_unicode_to_tex(input.as_ptr()) };
        assert!(!ptr.is_null());
        let output = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert_eq!(output, "Schr{\\\"o}dinger");
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_null_handling() {
        let ptr = unsafe { bib_tex_to_unicode(std::ptr::null()) };
        assert!(ptr.is_null());

        let ptr = unsafe { bib_unicode_to_tex(std::ptr::null()) };
        assert!(ptr.is_null());

        let ptr = unsafe { bib_parse_string(std::ptr::null()) };
        assert!(ptr.is_null());

        let ptr = unsafe { bib_format_entry(std::ptr::null(), std::ptr::null(), std::ptr::null()) };
        assert!(ptr.is_null());

        let ptr = unsafe { bib_split_author_name(std::ptr::null()) };
        assert!(ptr.is_null());

        let ptr = unsafe { bib_split_authors(std::ptr::null()) };
        assert!(ptr.is_null());

        let score = unsafe { bib_string_similarity(std::ptr::null(), std::ptr::null()) };
        assert_eq!(score, 0.0);

        // Freeing null pointer should be safe and no-op
        unsafe { bib_string_free(std::ptr::null_mut()) };
    }

    #[test]
    fn test_c_abi_parse_string() {
        let input = CString::new("@article{test1, title = {Hello World}, author = {Doe, John}}").unwrap();
        let ptr = unsafe { bib_parse_string(input.as_ptr()) };
        assert!(!ptr.is_null());
        let output = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(output.contains("\"cite_key\":\"test1\""));
        assert!(output.contains("\"title\":\"Hello World\""));
        assert!(output.contains("\"author\":\"Doe, John\""));
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_format_entry() {
        let entry_type = CString::new("article").unwrap();
        let cite_key = CString::new("Knuth1984").unwrap();
        let fields_json = CString::new(r#"{"author":"Knuth, Donald E.","title":"Literate Programming"}"#).unwrap();

        let ptr = unsafe { bib_format_entry(entry_type.as_ptr(), cite_key.as_ptr(), fields_json.as_ptr()) };
        assert!(!ptr.is_null());
        let formatted = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(formatted.starts_with("@article{Knuth1984,\n"));
        assert!(formatted.contains("\tauthor = {Knuth, Donald E.},\n"));
        assert!(formatted.contains("\ttitle = {Literate Programming}\n"));
        assert!(formatted.ends_with("}"));
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_split_author_name() {
        let input = CString::new("Ludwig van Beethoven").unwrap();
        let ptr = unsafe { bib_split_author_name(input.as_ptr()) };
        assert!(!ptr.is_null());
        let json_str = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(json_str.contains("\"first\":\"Ludwig\""));
        assert!(json_str.contains("\"von\":\"van\""));
        assert!(json_str.contains("\"last\":\"Beethoven\""));
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_split_authors() {
        let input = CString::new("Knuth, Donald E. and {US Department of Agriculture} and van Beethoven, Ludwig").unwrap();
        let ptr = unsafe { bib_split_authors(input.as_ptr()) };
        assert!(!ptr.is_null());
        let json_str = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(json_str.contains("\"last\":\"Knuth\""));
        assert!(json_str.contains("\"original\":\"{US Department of Agriculture}\""));
        assert!(json_str.contains("\"von\":\"van\""));
        unsafe { bib_string_free(ptr) };
    }

    #[test]
    fn test_c_abi_string_similarity() {
        let a = CString::new("kitten").unwrap();
        let b = CString::new("sitting").unwrap();
        let score = unsafe { bib_string_similarity(a.as_ptr(), b.as_ptr()) };
        assert!(score > 0.5 && score < 0.8);

        let identical = unsafe { bib_string_similarity(a.as_ptr(), a.as_ptr()) };
        assert_eq!(identical, 1.0);
    }

    #[test]
    fn test_c_abi_fts_lifecycle_and_leak_free() {
        let index = unsafe { bib_fts_open(std::ptr::null()) };
        assert!(!index.is_null());

        let id = CString::new("Einstein1905").unwrap();
        let path = CString::new("/tmp/Papers/einstein1905.pdf").unwrap();
        let title = CString::new("Zur Elektrodynamik bewegter Körper").unwrap();
        let content = CString::new(
            "Die Einführung eines Lichtäthers wird sich insofern als überflüssig erweisen...",
        )
        .unwrap();

        let rc = unsafe {
            bib_fts_index_document(
                index,
                id.as_ptr(),
                path.as_ptr(),
                title.as_ptr(),
                content.as_ptr(),
            )
        };
        assert_eq!(rc, 0);

        // Search with prefix
        let q = CString::new("Lichtäther*").unwrap();
        let res_ptr = unsafe { bib_fts_search(index, q.as_ptr(), 10) };
        assert!(!res_ptr.is_null());

        let res_str = unsafe { CStr::from_ptr(res_ptr) }.to_str().unwrap();
        assert!(res_str.contains("\"identifier\":\"Einstein1905\""));
        assert!(res_str.contains("\"path\":\"/tmp/Papers/einstein1905.pdf\""));
        assert!(res_str.contains("\"title\":\"Zur Elektrodynamik bewegter Körper\""));
        assert!(res_str.contains("\"score\""));
        assert!(res_str.contains("<b>Lichtäthers</b>"));

        // Free C string safely
        unsafe { bib_string_free(res_ptr) };

        // Test alias functions
        let alias_q = CString::new("Elektrodynamik").unwrap();
        let alias_res = unsafe { bib_search_documents(index, alias_q.as_ptr(), 5) };
        assert!(!alias_res.is_null());
        let alias_str = unsafe { CStr::from_ptr(alias_res) }.to_str().unwrap();
        assert!(alias_str.contains("\"identifier\":\"Einstein1905\""));
        unsafe { bib_string_free(alias_res) };

        // Remove document
        let rem_rc = unsafe { bib_fts_remove_document(index, id.as_ptr()) };
        assert_eq!(rem_rc, 0);

        let empty_res = unsafe { bib_fts_search(index, q.as_ptr(), 10) };
        assert!(!empty_res.is_null());
        let empty_str = unsafe { CStr::from_ptr(empty_res) }.to_str().unwrap();
        assert_eq!(empty_str, "[]");
        unsafe { bib_string_free(empty_res) };

        // Clear
        assert_eq!(unsafe { bib_fts_clear(index) }, 0);

        // Close index
        unsafe { bib_fts_close(index) };
    }

    #[test]
    fn test_c_abi_fts_batch_index() {
        let index = unsafe { bib_fts_open(std::ptr::null()) };
        let docs = CString::new(r#"[["id1","/a","First","alpha content"],["id2","/b","Second","beta content"]]"#).unwrap();
        assert_eq!(unsafe { bib_fts_batch_index(index, docs.as_ptr()) }, 0);
        let query = CString::new("alpha").unwrap();
        let result = unsafe { bib_fts_search(index, query.as_ptr(), 10) };
        assert!(!result.is_null());
        assert!(unsafe { CStr::from_ptr(result) }.to_str().unwrap().contains("id1"));
        unsafe { bib_string_free(result); bib_fts_close(index); }
    }

    #[test]
    fn test_c_abi_fts_custom_options_and_memory_limits() {
        unsafe {
            // Open with custom 8MB cache and 32MB mmap
            let index = bib_fts_open_with_options(std::ptr::null(), 8192, 33554432);
            assert!(!index.is_null());

            // Dynamically change memory limits on live database
            let rc = bib_fts_set_memory_limits(index, 16384, 67108864);
            assert_eq!(rc, 0);

            // Verify operations still work cleanly
            let id = CString::new("doc1").unwrap();
            let title = CString::new("Dynamic Memory Test").unwrap();
            let content = CString::new("Testing live PRAGMA tuning").unwrap();
            let empty = CString::new("").unwrap();
            let idx_rc = bib_fts_index_document(index, id.as_ptr(), empty.as_ptr(), title.as_ptr(), content.as_ptr());
            assert_eq!(idx_rc, 0);

            let q = CString::new("tuning").unwrap();
            let res = bib_fts_search(index, q.as_ptr(), 5);
            assert!(!res.is_null());
            assert!(CStr::from_ptr(res).to_str().unwrap().contains("doc1"));
            bib_string_free(res);

            bib_fts_close(index);
        }
    }

    #[test]
    fn test_c_abi_fts_null_safety() {
        unsafe {
            // Null pointer safety checks
            bib_fts_close(std::ptr::null_mut());
            assert_eq!(
                bib_fts_index_document(
                    std::ptr::null_mut(),
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null()
                ),
                -1
            );
            assert_eq!(
                bib_fts_remove_document(std::ptr::null_mut(), std::ptr::null()),
                -1
            );
            assert_eq!(bib_fts_clear(std::ptr::null_mut()), -1);
            assert_eq!(bib_fts_batch_index(std::ptr::null_mut(), std::ptr::null()), -1);
            assert!(bib_fts_search(std::ptr::null_mut(), std::ptr::null(), 10).is_null());
            assert_eq!(
                bib_index_document(
                    std::ptr::null_mut(),
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null()
                ),
                -1
            );
            assert!(bib_search_documents(std::ptr::null_mut(), std::ptr::null(), 10).is_null());
        }
    }
}
