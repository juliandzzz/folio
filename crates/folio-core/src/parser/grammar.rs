use std::collections::HashMap;
use super::types::{BibErrorPayload, BibItemPayload, BibParseResult};
use crate::transcoder::tex_to_unicode;
use memchr::{memchr2, memchr3};

/// Streaming zero-copy parser for BibTeX files.
pub struct BibParser<'a> {
    input: &'a str,
    bytes: &'a [u8],
    pos: usize,
    len: usize,
}

impl<'a> BibParser<'a> {
    pub fn new(input: &'a str) -> Self {
        let bytes = input.as_bytes();
        Self {
            input,
            bytes,
            pos: 0,
            len: bytes.len(),
        }
    }

    #[inline]
    fn current_byte(&self) -> Option<u8> {
        if self.pos < self.len {
            Some(self.bytes[self.pos])
        } else {
            None
        }
    }

    fn skip_whitespace_and_comments(&mut self, result: &mut BibParseResult) {
        while self.pos < self.len {
            let b = self.bytes[self.pos];
            if b.is_ascii_whitespace() {
                self.pos += 1;
            } else if b == b'%' {
                // TeX comment: runs until newline
                let start = self.pos;
                while self.pos < self.len && self.bytes[self.pos] != b'\n' && self.bytes[self.pos] != b'\r' {
                    self.pos += 1;
                }
                let comment = &self.input[start..self.pos];
                result.comments.push(comment.to_string());
            } else {
                break;
            }
        }
    }

    #[inline]
    fn skip_whitespace_only(&mut self) {
        while self.pos < self.len && self.bytes[self.pos].is_ascii_whitespace() {
            self.pos += 1;
        }
    }

    fn current_line(&self) -> usize {
        let mut line = 1;
        for &b in &self.bytes[..self.pos] {
            if b == b'\n' {
                line += 1;
            }
        }
        line
    }

    pub fn parse(mut self) -> BibParseResult {
        let mut result = BibParseResult::default();

        while self.pos < self.len {
            self.skip_whitespace_and_comments(&mut result);
            if self.pos >= self.len {
                break;
            }

            if self.bytes[self.pos] != b'@' {
                // Any character outside of an entry is treated as a comment or front matter
                let start = self.pos;
                while self.pos < self.len && self.bytes[self.pos] != b'@' {
                    self.pos += 1;
                }
                let comment = self.input[start..self.pos].trim();
                if !comment.is_empty() {
                    result.comments.push(comment.to_string());
                }
                continue;
            }

            // Consume '@'
            self.pos += 1;

            // Read entry type
            let type_start = self.pos;
            while self.pos < self.len && (self.bytes[self.pos].is_ascii_alphanumeric() || self.bytes[self.pos] == b'_' || self.bytes[self.pos] == b'-') {
                self.pos += 1;
            }
            let entry_type = &self.input[type_start..self.pos];
            if entry_type.is_empty() {
                result.errors.push(BibErrorPayload {
                    line: self.current_line(),
                    message: "Expected entry type after '@'".to_string(),
                });
                continue;
            }

            self.skip_whitespace_only();

            // Delimiter must be '{' or '('
            let open_delim = match self.current_byte() {
                Some(b'{') => b'{',
                Some(b'(') => b'(',
                _ => {
                    result.errors.push(BibErrorPayload {
                        line: self.current_line(),
                        message: format!("Expected '{{' or '(' after entry type '@{}'", entry_type),
                    });
                    continue;
                }
            };
            let close_delim = if open_delim == b'{' { b'}' } else { b')' };
            self.pos += 1; // Consume open delim

            let entry_type_lower = entry_type.to_ascii_lowercase();

            match entry_type_lower.as_str() {
                "comment" => {
                    let content = self.scan_enclosed_content(open_delim, close_delim);
                    result.comments.push(content.to_string());
                }
                "preamble" => {
                    let content = self.scan_enclosed_content(open_delim, close_delim);
                    result.preambles.push(content.to_string());
                }
                "string" => {
                    self.parse_string_macro(&mut result, close_delim);
                }
                _ => {
                    self.parse_regular_entry(&mut result, entry_type, close_delim);
                }
            }
        }

        result
    }

    fn scan_enclosed_content(&mut self, open_delim: u8, close_delim: u8) -> &'a str {
        let start = self.pos;
        let mut depth = 1;

        while self.pos < self.len {
            let rel = memchr2(open_delim, close_delim, &self.bytes[self.pos..]);
            let Some(rel) = rel else { self.pos = self.len; break; };
            self.pos += rel;
            if self.bytes[self.pos] == open_delim {
                depth += 1;
                self.pos += 1;
            } else {
                depth -= 1;
                if depth == 0 {
                    let content = &self.input[start..self.pos];
                    self.pos += 1;
                    return content;
                }
                self.pos += 1;
            }
        }

        &self.input[start..self.pos]
    }

    fn parse_string_macro(&mut self, result: &mut BibParseResult, close_delim: u8) {
        self.skip_whitespace_only();
        let name_start = self.pos;
        while self.pos < self.len && (self.bytes[self.pos].is_ascii_alphanumeric() || self.bytes[self.pos] == b'_' || self.bytes[self.pos] == b'-') {
            self.pos += 1;
        }
        let name = &self.input[name_start..self.pos];

        self.skip_whitespace_only();
        if self.current_byte() == Some(b'=') {
            self.pos += 1;
        } else {
            result.errors.push(BibErrorPayload {
                line: self.current_line(),
                message: format!("Expected '=' in @string definition for '{}'", name),
            });
            self.scan_enclosed_content(if close_delim == b'}' { b'{' } else { b'(' }, close_delim);
            return;
        }

        self.skip_whitespace_only();
        let value = self.parse_field_value(&result.macros);

        self.skip_whitespace_only();
        if self.current_byte() == Some(close_delim) {
            self.pos += 1;
        }

        if !name.is_empty() {
            result.macros.insert(name.to_string(), value);
        }
    }

    fn parse_regular_entry(&mut self, result: &mut BibParseResult, entry_type: &str, close_delim: u8) {
        self.skip_whitespace_only();

        // Parse cite key up to ',' or close_delim
        let key_start = self.pos;
        if let Some(rel) = memchr2(b',', close_delim, &self.bytes[self.pos..]) {
            self.pos += rel;
        } else {
            self.pos = self.len;
        }
        let cite_key = self.input[key_start..self.pos].trim().to_string();

        if self.current_byte() == Some(b',') {
            self.pos += 1;
        }

        let mut fields = HashMap::with_capacity(16);
        let mut raw_fields = HashMap::new();

        loop {
            self.skip_whitespace_and_comments_in_entry();
            if self.pos >= self.len {
                break;
            }

            if self.bytes[self.pos] == close_delim {
                self.pos += 1; // Consume close_delim
                break;
            }

            // Field name
            let f_start = self.pos;
            while self.pos < self.len {
                let b = self.bytes[self.pos];
                if b.is_ascii_alphanumeric() || b == b'_' || b == b'-' || b == b':' || b == b'.' {
                    self.pos += 1;
                } else {
                    break;
                }
            }
            let field_name_raw = &self.input[f_start..self.pos];
            if field_name_raw.is_empty() {
                if self.bytes[self.pos] == close_delim {
                    self.pos += 1;
                    break;
                }
                self.pos += 1;
                continue;
            }

            let field_name = field_name_raw.to_ascii_lowercase();

            self.skip_whitespace_only();
            if self.current_byte() == Some(b'=') {
                self.pos += 1;
            } else {
                result.errors.push(BibErrorPayload {
                    line: self.current_line(),
                    message: format!("Expected '=' after field name '{}'", field_name),
                });
                break;
            }

            self.skip_whitespace_only();
            let raw_val = self.parse_field_value(&result.macros);
            let is_verbatim_field = matches!(field_name.as_str(), "file" | "local-url" | "pdf" | "url" | "doi")
                || field_name.starts_with("bdsk-file-")
                || field_name.starts_with("bdsk-url-");
            let detexed_val = if !is_verbatim_field && (raw_val.contains('\\') || raw_val.contains('{')) {
                tex_to_unicode(&raw_val).into_owned()
            } else {
                raw_val.clone()
            };

            raw_fields.insert(field_name.clone(), raw_val);
            fields.insert(field_name, detexed_val);

            self.skip_whitespace_only();
            if self.current_byte() == Some(b',') {
                self.pos += 1;
            } else if self.current_byte() == Some(close_delim) {
                self.pos += 1;
                break;
            }
        }

        if entry_type.eq_ignore_ascii_case("bibdesk_info") {
            result.document_info = Some(fields);
        } else {
            result.items.push(BibItemPayload::new(
                entry_type.to_string(),
                cite_key,
                fields,
                raw_fields,
            ));
        }
    }

    #[inline]
    fn skip_whitespace_and_comments_in_entry(&mut self) {
        while self.pos < self.len {
            let b = self.bytes[self.pos];
            if b.is_ascii_whitespace() {
                self.pos += 1;
            } else if b == b'%' {
                while self.pos < self.len && self.bytes[self.pos] != b'\n' && self.bytes[self.pos] != b'\r' {
                    self.pos += 1;
                }
            } else {
                break;
            }
        }
    }

    fn parse_field_value(&mut self, macros: &HashMap<String, String>) -> String {
        let mut parts = Vec::new();

        loop {
            self.skip_whitespace_only();
            if self.pos >= self.len {
                break;
            }

            let b = self.bytes[self.pos];

            if b == b'{' {
                // Braced value
                self.pos += 1;
                let start = self.pos;
                let mut depth = 1;
                while self.pos < self.len {
                    let Some(rel) = memchr2(b'{', b'}', &self.bytes[self.pos..]) else {
                        self.pos = self.len;
                        break;
                    };
                    self.pos += rel;
                    if self.bytes[self.pos] == b'{' {
                        depth += 1;
                        self.pos += 1;
                    } else {
                        depth -= 1;
                        if depth == 0 {
                            parts.push(self.input[start..self.pos].to_string());
                            self.pos += 1;
                            break;
                        }
                        self.pos += 1;
                    }
                }
                if depth > 0 {
                    parts.push(self.input[start..self.pos].to_string());
                }
            } else if b == b'"' {
                // Quoted value
                self.pos += 1;
                let start = self.pos;
                let mut brace_depth = 0;
                while self.pos < self.len {
                    let Some(rel) = memchr3(b'{', b'}', b'"', &self.bytes[self.pos..]) else {
                        self.pos = self.len;
                        break;
                    };
                    self.pos += rel;
                    let c = self.bytes[self.pos];
                    if c == b'{' {
                        brace_depth += 1;
                        self.pos += 1;
                    } else if c == b'}' {
                        if brace_depth > 0 { brace_depth -= 1; }
                        self.pos += 1;
                    } else if brace_depth > 0 {
                        self.pos += 1;
                    } else if self.pos > start && self.bytes[self.pos - 1] == b'\\' {
                        self.pos += 1;
                    } else {
                        parts.push(self.input[start..self.pos].to_string());
                        self.pos += 1;
                        break;
                    }
                }
            } else if b.is_ascii_digit() {
                // Number
                let start = self.pos;
                while self.pos < self.len && self.bytes[self.pos].is_ascii_digit() {
                    self.pos += 1;
                }
                parts.push(self.input[start..self.pos].to_string());
            } else if b.is_ascii_alphanumeric() || b == b'_' || b == b'-' {
                // Identifier / Macro name
                let start = self.pos;
                while self.pos < self.len && (self.bytes[self.pos].is_ascii_alphanumeric() || self.bytes[self.pos] == b'_' || self.bytes[self.pos] == b'-') {
                    self.pos += 1;
                }
                let id = &self.input[start..self.pos];
                if let Some(macro_val) = macros.get(id) {
                    parts.push(macro_val.clone());
                } else {
                    parts.push(id.to_string());
                }
            } else {
                break;
            }

            self.skip_whitespace_only();
            if self.current_byte() == Some(b'#') {
                self.pos += 1; // Consume '#' concatenation
            } else {
                break;
            }
        }

        parts.join("")
    }
}
