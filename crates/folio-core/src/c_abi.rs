use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::catch_unwind;

use crate::parser::types::BibParseResult;
use crate::{parser, parsers};

/// Direct C-ABI borrowed string slice (pointer + length, UTF-8, non-null-terminated).
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct CBibSlice {
    pub ptr: *const u8,
    pub len: usize,
}

impl CBibSlice {
    #[inline]
    pub fn from_str(s: &str) -> Self {
        Self {
            ptr: s.as_ptr(),
            len: s.len(),
        }
    }

    #[inline]
    pub fn empty() -> Self {
        Self {
            ptr: std::ptr::null(),
            len: 0,
        }
    }

    #[inline]
    pub fn from_opt_str(s: Option<&str>) -> Self {
        match s {
            Some(val) if !val.is_empty() => Self::from_str(val),
            _ => Self::empty(),
        }
    }
}

/// Direct C-ABI author item with pre-parsed name components.
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct CBibAuthor {
    pub original: CBibSlice,
    pub first: CBibSlice,
    pub von: CBibSlice,
    pub last: CBibSlice,
    pub jr: CBibSlice,
    pub display_name: CBibSlice,
    pub sortable_name: CBibSlice,
}

/// Key-value pair of string slices.
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct CBibField {
    pub key: CBibSlice,
    pub value: CBibSlice,
}

/// Direct C-ABI representation of a parsed BibTeX/literature entry.
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct CBibItem {
    pub entry_type: CBibSlice,
    pub cite_key: CBibSlice,
    pub display_title: CBibSlice,
    pub author_summary: CBibSlice,
    pub sortable_author: CBibSlice,
    pub field_count: usize,
    pub fields: *const CBibField,
    pub author_count: usize,
    pub authors: *const CBibAuthor,
}

/// Opaque handle holding parsed results and continuous C-ABI structural projections.
#[allow(dead_code)]
pub struct BibParseHandle {
    pub result: BibParseResult,
    c_fields: Vec<Vec<CBibField>>,
    c_authors: Vec<Vec<CBibAuthor>>,
    c_items: Vec<CBibItem>,
    c_macros: Vec<CBibField>,
    c_doc_info: Vec<CBibField>,
    c_comments: Vec<CBibSlice>,
    c_preambles: Vec<CBibSlice>,
}

impl BibParseHandle {
    pub fn new(result: BibParseResult) -> Self {
        let n = result.items.len();
        let mut c_fields = Vec::with_capacity(n);
        let mut c_authors = Vec::with_capacity(n);
        let mut c_items = Vec::with_capacity(n);

        for item in &result.items {
            let mut fields = Vec::with_capacity(item.fields.len());
            for (k, v) in &item.fields {
                fields.push(CBibField {
                    key: CBibSlice::from_str(k),
                    value: CBibSlice::from_str(v),
                });
            }

            let mut authors = Vec::with_capacity(item.parsed_authors.len());
            for a in &item.parsed_authors {
                authors.push(CBibAuthor {
                    original: CBibSlice::from_str(&a.original),
                    first: CBibSlice::from_opt_str(a.first.as_deref()),
                    von: CBibSlice::from_opt_str(a.von.as_deref()),
                    last: CBibSlice::from_str(&a.last),
                    jr: CBibSlice::from_opt_str(a.jr.as_deref()),
                    display_name: CBibSlice::from_str(&a.display_name),
                    sortable_name: CBibSlice::from_str(&a.sortable_name),
                });
            }

            c_items.push(CBibItem {
                entry_type: CBibSlice::from_str(&item.entry_type),
                cite_key: CBibSlice::from_str(&item.cite_key),
                display_title: CBibSlice::from_str(&item.display_title),
                author_summary: CBibSlice::from_str(&item.author_summary),
                sortable_author: CBibSlice::from_str(&item.sortable_author),
                field_count: fields.len(),
                fields: std::ptr::null(), // updated below
                author_count: authors.len(),
                authors: std::ptr::null(), // updated below
            });

            c_fields.push(fields);
            c_authors.push(authors);
        }

        // Pointers are now stable
        for i in 0..c_items.len() {
            c_items[i].fields = c_fields[i].as_ptr();
            c_items[i].authors = c_authors[i].as_ptr();
        }

        let mut c_macros = Vec::with_capacity(result.macros.len());
        for (k, v) in &result.macros {
            c_macros.push(CBibField {
                key: CBibSlice::from_str(k),
                value: CBibSlice::from_str(v),
            });
        }

        let mut c_doc_info = Vec::new();
        if let Some(ref di) = result.document_info {
            c_doc_info.reserve(di.len());
            for (k, v) in di {
                c_doc_info.push(CBibField {
                    key: CBibSlice::from_str(k),
                    value: CBibSlice::from_str(v),
                });
            }
        }

        let c_preambles: Vec<CBibSlice> = result.preambles.iter().map(|p| CBibSlice::from_str(p)).collect();
        let mut c_comments = Vec::with_capacity(result.comments.len());
        for c in &result.comments {
            c_comments.push(CBibSlice::from_str(c));
        }

        Self {
            result,
            c_fields,
            c_authors,
            c_items,
            c_macros,
            c_doc_info,
            c_comments,
            c_preambles,
        }
    }
}

// MARK: - Exported C FFI Functions

/// Parses a BibTeX string and returns an opaque handle with zero JSON serialization.
/// The caller must free the handle using `bib_parse_handle_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_string_handle(input: *const c_char) -> *mut BibParseHandle {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let parsed = parser::parse_bibtex(s);
                Box::into_raw(Box::new(BibParseHandle::new(parsed)))
            }
            Err(_) => std::ptr::null_mut(),
        }
    });
    res.unwrap_or(std::ptr::null_mut())
}

/// Parses a RIS string into a zero-copy handle.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_ris_handle(input: *const c_char) -> *mut BibParseHandle {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let items = parsers::parse_ris(s);
                let parsed = BibParseResult {
                    items,
                    ..Default::default()
                };
                Box::into_raw(Box::new(BibParseHandle::new(parsed)))
            }
            Err(_) => std::ptr::null_mut(),
        }
    });
    res.unwrap_or(std::ptr::null_mut())
}

/// Parses a Refer / EndNote string into a zero-copy handle.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_refer_handle(input: *const c_char) -> *mut BibParseHandle {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let items = parsers::parse_refer(s);
                let parsed = BibParseResult {
                    items,
                    ..Default::default()
                };
                Box::into_raw(Box::new(BibParseHandle::new(parsed)))
            }
            Err(_) => std::ptr::null_mut(),
        }
    });
    res.unwrap_or(std::ptr::null_mut())
}

/// Parses a Medline string into a zero-copy handle.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_medline_handle(input: *const c_char) -> *mut BibParseHandle {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(|| {
        let c_str = CStr::from_ptr(input);
        match c_str.to_str() {
            Ok(s) => {
                let items = parsers::parse_medline(s);
                let parsed = BibParseResult {
                    items,
                    ..Default::default()
                };
                Box::into_raw(Box::new(BibParseHandle::new(parsed)))
            }
            Err(_) => std::ptr::null_mut(),
        }
    });
    res.unwrap_or(std::ptr::null_mut())
}

/// Returns the number of parsed items in the handle.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_item_count(handle: *const BibParseHandle) -> usize {
    if handle.is_null() {
        return 0;
    }
    (*handle).c_items.len()
}

/// Copies item projection at `index` to `out_item`. Returns true if successful.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_get_item(
    handle: *const BibParseHandle,
    index: usize,
    out_item: *mut CBibItem,
) -> bool {
    if handle.is_null() || out_item.is_null() {
        return false;
    }
    let h = &*handle;
    if index >= h.c_items.len() {
        return false;
    }
    *out_item = h.c_items[index];
    true
}

/// Returns the count and pointer to array of macro key-value pairs.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_get_macros(
    handle: *const BibParseHandle,
    out_fields: *mut *const CBibField,
) -> usize {
    if handle.is_null() {
        return 0;
    }
    let h = &*handle;
    if !out_fields.is_null() {
        *out_fields = h.c_macros.as_ptr();
    }
    h.c_macros.len()
}

/// Returns the count and pointer to array of document info key-value pairs.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_get_doc_info(
    handle: *const BibParseHandle,
    out_fields: *mut *const CBibField,
) -> usize {
    if handle.is_null() {
        return 0;
    }
    let h = &*handle;
    if !out_fields.is_null() {
        *out_fields = h.c_doc_info.as_ptr();
    }
    h.c_doc_info.len()
}

/// Returns the count and pointer to array of top-level comments and @comment strings.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_get_comments(
    handle: *const BibParseHandle,
    out_comments: *mut *const CBibSlice,
) -> usize {
    if handle.is_null() {
        return 0;
    }
    let h = &*handle;
    if !out_comments.is_null() {
        *out_comments = h.c_comments.as_ptr();
    }
    h.c_comments.len()
}

/// Returns the count and pointer to array of @preamble strings.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_get_preambles(
    handle: *const BibParseHandle,
    out_preambles: *mut *const CBibSlice,
) -> usize {
    if handle.is_null() {
        return 0;
    }
    let h = &*handle;
    if !out_preambles.is_null() {
        *out_preambles = h.c_preambles.as_ptr();
    }
    h.c_preambles.len()
}

/// Frees the handle and all associated memory allocated by Rust.
#[no_mangle]
pub unsafe extern "C" fn bib_parse_handle_free(handle: *mut BibParseHandle) {
    if !handle.is_null() {
        let _ = Box::from_raw(handle);
    }
}

/// Scrapes bibliographic metadata from raw HTML content and returns a JSON string of `BibItemPayload` array.
/// The caller is responsible for freeing the returned string using `bib_string_free`.
#[no_mangle]
pub unsafe extern "C" fn bib_scrape_html(html: *const c_char) -> *mut c_char {
    if html.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let c_str = CStr::from_ptr(html);
        match c_str.to_str() {
            Ok(s) => {
                let items = parsers::extract_html_metadata(s);
                serde_json::to_string(&items)
                    .ok()
                    .and_then(|json| CString::new(json).ok())
            }
            Err(_) => None,
        }
    });

    match result {
        Ok(Some(c_string)) => c_string.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

#[derive(serde::Deserialize)]
struct FormatDocumentRequest {
    #[serde(default)]
    header_comments: Vec<String>,
    #[serde(default)]
    preambles: Vec<String>,
    #[serde(default)]
    macros: Vec<(String, String)>,
    entries: Vec<FormatEntryRequest>,
    #[serde(default)]
    trailing_comments: Vec<String>,
}

#[derive(serde::Deserialize)]
struct FormatEntryRequest {
    entry_type: String,
    cite_key: String,
    fields: std::collections::HashMap<String, String>,
}

/// Bulk-formats an entire BibTeX document (comments, @string macros, all entries, trailing comments)
/// in one deterministic FFI call. Returns NULL if JSON decoding fails.
#[no_mangle]
pub unsafe extern "C" fn bib_format_document_json(request_json: *const c_char) -> *mut c_char {
    if request_json.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(|| {
        let raw = CStr::from_ptr(request_json).to_str().ok()?;
        let req: FormatDocumentRequest = serde_json::from_str(raw).ok()?;
        let mut out = String::with_capacity(req.entries.len().saturating_mul(512) + 256);
        for comment in &req.header_comments {
            let trimmed = comment.trim_end();
            if !trimmed.is_empty() {
                out.push_str(trimmed);
                out.push_str("\n");
            }
        }
        if !req.header_comments.is_empty() && (!req.macros.is_empty() || !req.entries.is_empty()) {
            out.push_str("\n");
        }
        for preamble in &req.preambles {
            let trimmed = preamble.trim();
            if !trimmed.is_empty() {
                out.push_str(&format!("@preamble{{{trimmed}}}\n"));
            }
        }
        if !req.preambles.is_empty() && (!req.macros.is_empty() || !req.entries.is_empty()) {
            out.push_str("\n");
        }
        for (k, v) in &req.macros {
            out.push_str(&format!("@string{{{k} = {{{v}}}}}
"));
        }
        if !req.macros.is_empty() && !req.entries.is_empty() {
            out.push_str("\n");
        }
        for (idx, entry) in req.entries.iter().enumerate() {
            if idx > 0 {
                out.push_str("\n");
            }
            let formatted = parser::format_bibtex_entry(&entry.entry_type, &entry.cite_key, &entry.fields);
            out.push_str(&formatted);
        }
        for comment in &req.trailing_comments {
            let trimmed = comment.trim();
            if !trimmed.is_empty() {
                out.push_str("\n");
                out.push_str(trimmed);
                out.push_str("\n");
            }
        }
        CString::new(out.as_bytes()).ok()
    });
    match result {
        Ok(Some(c_str)) => c_str.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    #[test]
    fn test_c_abi_handle_parse() {
        let bib = r#"
        @article{knuth1984,
            author = {Knuth, Donald E.},
            title = {{Literate Programming}},
            year = {1984},
            journal = {The Computer Journal}
        }
        "#;
        let c_str = CString::new(bib).unwrap();
        unsafe {
            let handle = bib_parse_string_handle(c_str.as_ptr());
            assert!(!handle.is_null());
            assert_eq!(bib_parse_handle_item_count(handle), 1);

            let mut item = std::mem::zeroed::<CBibItem>();
            assert!(bib_parse_handle_get_item(handle, 0, &mut item));

            let entry_type = std::str::from_utf8(std::slice::from_raw_parts(item.entry_type.ptr, item.entry_type.len)).unwrap();
            let cite_key = std::str::from_utf8(std::slice::from_raw_parts(item.cite_key.ptr, item.cite_key.len)).unwrap();
            let title = std::str::from_utf8(std::slice::from_raw_parts(item.display_title.ptr, item.display_title.len)).unwrap();
            let author_summary = std::str::from_utf8(std::slice::from_raw_parts(item.author_summary.ptr, item.author_summary.len)).unwrap();

            assert_eq!(entry_type, "article");
            assert_eq!(cite_key, "knuth1984");
            assert_eq!(title, "Literate Programming");
            assert_eq!(author_summary, "Donald E. Knuth");

            assert_eq!(item.author_count, 1);
            let author = &*item.authors;
            let orig = std::str::from_utf8(std::slice::from_raw_parts(author.original.ptr, author.original.len)).unwrap();
            let last = std::str::from_utf8(std::slice::from_raw_parts(author.last.ptr, author.last.len)).unwrap();
            assert_eq!(orig, "Knuth, Donald E.");
            assert_eq!(last, "Knuth");

            bib_parse_handle_free(handle);
        }
    }

    #[test]
    fn test_c_abi_scrape_html() {
        let html = r#"
        <html><head>
            <meta name="citation_title" content="Deep Learning">
            <meta name="citation_author" content="LeCun, Yann">
            <meta name="citation_doi" content="10.1038/nature14539">
        </head></html>
        "#;
        let c_html = CString::new(html).unwrap();
        unsafe {
            let json_ptr = bib_scrape_html(c_html.as_ptr());
            assert!(!json_ptr.is_null());
            let json_str = CStr::from_ptr(json_ptr).to_str().unwrap();
            assert!(json_str.contains("Deep Learning"));
            assert!(json_str.contains("10.1038/nature14539"));
            // Free the string
            drop(CString::from_raw(json_ptr));
        }
    }
}
