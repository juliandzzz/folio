use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use super::author::ParsedAuthorItem;

/// Representation of a parsed BibTeX item (e.g. @article, @book, @misc, @bibdesk_info)
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BibItemPayload {
    pub entry_type: String,
    pub cite_key: String,
    pub fields: HashMap<String, String>,
    #[serde(skip_serializing_if = "HashMap::is_empty", default)]
    pub raw_fields: HashMap<String, String>,
    #[serde(default)]
    pub display_title: String,
    #[serde(default)]
    pub author_summary: String,
    #[serde(default)]
    pub sortable_author: String,
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub parsed_authors: Vec<ParsedAuthorItem>,
}

impl BibItemPayload {
    pub fn new(
        entry_type: String,
        cite_key: String,
        fields: HashMap<String, String>,
        raw_fields: HashMap<String, String>,
    ) -> Self {
        // Pre-compute display_title: strip outer braces and TeX commands
        let raw_title = fields
            .get("Title")
            .or_else(|| fields.get("title"))
            .map(|s| s.as_str())
            .unwrap_or("");
        let display_title = clean_tex_string(raw_title);

        // Pre-compute authors: parse once in Rust, format summary and sort key
        let raw_authors = fields
            .get("Author")
            .or_else(|| fields.get("author"))
            .map(|s| s.as_str())
            .unwrap_or("");
            
        let (author_summary, sortable_author, parsed_authors) = if !raw_authors.trim().is_empty() {
            let parsed = super::author::split_and_parse_authors(raw_authors);
            let summary = parsed
                .iter()
                .map(|a| a.display_name.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            let sortable = parsed
                .first()
                .map(|a| a.sortable_name.clone())
                .unwrap_or_default();
            (summary, sortable, parsed)
        } else {
            (String::new(), String::new(), Vec::new())
        };

        Self {
            entry_type,
            cite_key,
            fields,
            raw_fields,
            display_title,
            author_summary,
            sortable_author,
            parsed_authors,
        }
    }
}

#[inline]
fn clean_tex_string(s: &str) -> String {
    let bytes = s.as_bytes();
    // Fast path: if string contains no braces or backslashes, return trimmed directly
    if !bytes.iter().any(|&b| b == b'{' || b == b'}' || b == b'\\') {
        return s.trim().to_string();
    }

    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '{' || c == '}' {
            continue;
        }
        if c == '\\' {
            if let Some(&next) = chars.peek() {
                if next == '{' || next == '}' || next == '%' || next == '&' || next == '$' || next == '#' || next == '_' {
                    out.push(next);
                    chars.next();
                    continue;
                }
            }
        }
        out.push(c);
    }
    out.trim().to_string()
}

/// An error encountered during parsing
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BibErrorPayload {
    pub line: usize,
    pub message: String,
}

/// Result of parsing an entire BibTeX document or string
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BibParseResult {
    pub items: Vec<BibItemPayload>,
    pub macros: HashMap<String, String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub document_info: Option<HashMap<String, String>>,
    pub comments: Vec<String>,
    pub preambles: Vec<String>,
    pub errors: Vec<BibErrorPayload>,
}

/// Components of an author name (Patashnik BibTeX algorithm: First, von, Last, Jr)
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthorNameComponents {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub first: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub von: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub jr: Option<String>,
}
