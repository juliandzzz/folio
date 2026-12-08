use super::types::AuthorNameComponents;
use serde::{Deserialize, Serialize};

/// Fully parsed author item with original name preserved.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedAuthorItem {
    pub original: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub first: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub von: Option<String>,
    pub last: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub jr: Option<String>,
    #[serde(default)]
    pub display_name: String,
    #[serde(default)]
    pub sortable_name: String,
}

/// Splits an author string on top-level 'and' (respecting braces) and parses each into components.
pub fn split_and_parse_authors(input: &str) -> Vec<ParsedAuthorItem> {
    let author_names = split_authors(input);
    author_names
        .into_iter()
        .map(|orig| {
            let comp = parse_author_name(&orig);
            let last = comp.last.unwrap_or_else(|| orig.clone());
            
            // Format display name: "First [von ]Last[, Jr]"
            let mut disp = String::new();
            if let Some(ref f) = comp.first {
                if !f.is_empty() {
                    disp.push_str(f);
                    disp.push(' ');
                }
            }
            if let Some(ref v) = comp.von {
                if !v.is_empty() {
                    disp.push_str(v);
                    disp.push(' ');
                }
            }
            disp.push_str(&last);
            if let Some(ref j) = comp.jr {
                if !j.is_empty() {
                    disp.push_str(", ");
                    disp.push_str(j);
                }
            }
            let display_name = de_brace(&disp);

            // Format sortable name: "Last First" (stripped braces and punctuation)
            let mut sort = de_brace(&last);
            if let Some(ref f) = comp.first {
                if !f.is_empty() {
                    sort.push(' ');
                    sort.push_str(&de_brace(f));
                }
            }

            ParsedAuthorItem {
                original: orig,
                first: comp.first,
                von: comp.von,
                last,
                jr: comp.jr,
                display_name,
                sortable_name: sort,
            }
        })
        .collect()
}

#[inline]
fn de_brace(s: &str) -> String {
    if !s.bytes().any(|b| b == b'{' || b == b'}') {
        return s.to_string();
    }
    s.chars().filter(|&c| c != '{' && c != '}').collect()
}

/// Splits a BibTeX author/editor string on top-level " and " (case-insensitive),
/// correctly respecting nested braces so corporate authors like `{Foo and Bar, Inc}`
/// are not split.
pub fn split_authors(input: &str) -> Vec<String> {
    let mut authors = Vec::new();
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut brace_depth = 0;
    let mut start = 0;
    let mut i = 0;

    while i < len {
        let b = bytes[i];
        if b == b'{' {
            brace_depth += 1;
            i += 1;
        } else if b == b'}' {
            if brace_depth > 0 {
                brace_depth -= 1;
            }
            i += 1;
        } else if brace_depth == 0
            && (b == b' ' || b == b'\t' || b == b'\n' || b == b'\r')
            && i + 4 <= len
            && bytes[i + 1..i + 4].eq_ignore_ascii_case(b"and")
            && (i + 4 == len || bytes[i + 4].is_ascii_whitespace())
        {
            if let Ok(segment) = std::str::from_utf8(&bytes[start..i]) {
                let trimmed = segment.trim();
                if !trimmed.is_empty() {
                    authors.push(trimmed.to_string());
                }
            }
            i += 4;
            // skip following whitespace
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            start = i;
        } else {
            i += 1;
        }
    }

    if start < len {
        if let Ok(segment) = std::str::from_utf8(&bytes[start..len]) {
            let trimmed = segment.trim();
            if !trimmed.is_empty() {
                authors.push(trimmed.to_string());
            }
        }
    }

    authors
}

/// Tokenizes a name part respecting braces (e.g. `{von Neumann}` is one token).
fn tokenize_name_part(s: &str) -> Vec<String> {
    let mut tokens = Vec::new();
    let mut current = String::new();
    let mut brace_depth = 0;

    for ch in s.chars() {
        if ch == '{' {
            brace_depth += 1;
            current.push(ch);
        } else if ch == '}' {
            if brace_depth > 0 {
                brace_depth -= 1;
            }
            current.push(ch);
        } else if brace_depth == 0 && ch.is_whitespace() {
            if !current.is_empty() {
                tokens.push(std::mem::take(&mut current));
            }
        } else {
            current.push(ch);
        }
    }

    if !current.is_empty() {
        tokens.push(current);
    }

    tokens
}

/// Determines whether a token starts with a lowercase letter (for "von" part detection).
/// If braced, it checks the first character inside, or false if fully protected.
fn is_lowercase_token(token: &str) -> bool {
    let mut chars = token.chars();
    match chars.next() {
        Some('{') => {
            // Check if special TeX accent or uppercase
            for c in chars {
                if c == '\\' || c == '{' || c == '}' {
                    continue;
                }
                if c.is_alphabetic() {
                    return c.is_lowercase();
                }
            }
            false
        }
        Some(c) if c.is_alphabetic() => c.is_lowercase(),
        _ => false,
    }
}

/// Splits a raw BibTeX author name string into (first, von, last, jr)
/// following Oren Patashnik's standard BibTeX algorithm.
pub fn parse_author_name(raw_name: &str) -> AuthorNameComponents {
    let collapsed = collapse_whitespace(raw_name);
    let comma_parts = split_top_level_commas(&collapsed);

    match comma_parts.len() {
        // Form 1: "First von Last" (no commas)
        0 | 1 => {
            let tokens = tokenize_name_part(&collapsed);
            if tokens.is_empty() {
                return AuthorNameComponents::default();
            }
            if tokens.len() == 1 {
                return AuthorNameComponents {
                    last: Some(tokens[0].clone()),
                    ..Default::default()
                };
            }

            let n = tokens.len();
            // Look for first lowercase token from index 0 to n-2
            let mut first_lower = None;
            for (idx, tok) in tokens.iter().enumerate().take(n - 1) {
                if is_lowercase_token(tok) {
                    first_lower = Some(idx);
                    break;
                }
            }

            match first_lower {
                None => {
                    // No lowercase tokens: all but the last are "First", the last is "Last"
                    let first = tokens[..n - 1].join(" ");
                    let last = tokens[n - 1].clone();
                    AuthorNameComponents {
                        first: Some(first),
                        last: Some(last),
                        ..Default::default()
                    }
                }
                Some(idx) => {
                    let first = if idx > 0 {
                        Some(tokens[..idx].join(" "))
                    } else {
                        None
                    };

                    // Find last lowercase token before n-1
                    let mut last_lower = idx;
                    for (i, tok) in tokens.iter().enumerate().take(n - 1).skip(idx + 1) {
                        if is_lowercase_token(tok) {
                            last_lower = i;
                        }
                    }

                    let von = Some(tokens[idx..=last_lower].join(" "));
                    let last = Some(tokens[last_lower + 1..].join(" "));

                    AuthorNameComponents {
                        first,
                        von,
                        last,
                        jr: None,
                    }
                }
            }
        }

        // Form 2: "von Last, First" (1 comma)
        2 => {
            let von_last_tokens = tokenize_name_part(&comma_parts[0]);
            let first_str = comma_parts[1].trim();
            let first = if first_str.is_empty() {
                None
            } else {
                Some(first_str.to_string())
            };

            if von_last_tokens.is_empty() {
                return AuthorNameComponents {
                    first,
                    ..Default::default()
                };
            }

            // In "von Last", any lowercase prefix tokens are "von", remainder is "Last"
            let mut last_start = 0;
            while last_start < von_last_tokens.len() - 1 && is_lowercase_token(&von_last_tokens[last_start]) {
                last_start += 1;
            }

            let (von, last) = if last_start > 0 && is_lowercase_token(&von_last_tokens[0]) {
                (
                    Some(von_last_tokens[..last_start].join(" ")),
                    Some(von_last_tokens[last_start..].join(" ")),
                )
            } else {
                (None, Some(von_last_tokens.join(" ")))
            };

            AuthorNameComponents {
                first,
                von,
                last,
                jr: None,
            }
        }

        // Form 3: "von Last, Jr, First" (2+ commas)
        _ => {
            let von_last_tokens = tokenize_name_part(&comma_parts[0]);
            let jr_str = comma_parts[1].trim();
            let jr = if jr_str.is_empty() {
                None
            } else {
                Some(jr_str.to_string())
            };
            let first_str = comma_parts[2].trim();
            let first = if first_str.is_empty() {
                None
            } else {
                Some(first_str.to_string())
            };

            let mut last_start = 0;
            while last_start < von_last_tokens.len() - 1 && is_lowercase_token(&von_last_tokens[last_start]) {
                last_start += 1;
            }

            let (von, last) = if last_start > 0 && is_lowercase_token(&von_last_tokens[0]) {
                (
                    Some(von_last_tokens[..last_start].join(" ")),
                    Some(von_last_tokens[last_start..].join(" ")),
                )
            } else {
                (None, Some(von_last_tokens.join(" ")))
            };

            AuthorNameComponents {
                first,
                von,
                last,
                jr,
            }
        }
    }
}

fn split_top_level_commas(s: &str) -> Vec<String> {
    let mut parts = Vec::new();
    let mut current = String::new();
    let mut brace_depth = 0;

    for ch in s.chars() {
        if ch == '{' {
            brace_depth += 1;
            current.push(ch);
        } else if ch == '}' {
            if brace_depth > 0 {
                brace_depth -= 1;
            }
            current.push(ch);
        } else if brace_depth == 0 && ch == ',' {
            parts.push(std::mem::take(&mut current).trim().to_string());
        } else {
            current.push(ch);
        }
    }
    parts.push(current.trim().to_string());
    parts
}

fn collapse_whitespace(s: &str) -> String {
    let mut result = String::with_capacity(s.len());
    let mut in_ws = false;
    for ch in s.chars() {
        if ch.is_whitespace() {
            if !in_ws {
                result.push(' ');
                in_ws = true;
            }
        } else {
            result.push(ch);
            in_ws = false;
        }
    }
    result.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_split_authors() {
        let input = "Knuth, Donald E. and Leslie Lamport and {Association for Computing Machinery, Inc}";
        let authors = split_authors(input);
        assert_eq!(authors.len(), 3);
        assert_eq!(authors[0], "Knuth, Donald E.");
        assert_eq!(authors[1], "Leslie Lamport");
        assert_eq!(authors[2], "{Association for Computing Machinery, Inc}");

        let utf8_input = "François Müller and René Descartes and José María Aznar";
        let utf8_authors = split_authors(utf8_input);
        assert_eq!(utf8_authors.len(), 3);
        assert_eq!(utf8_authors[0], "François Müller");
        assert_eq!(utf8_authors[1], "René Descartes");
        assert_eq!(utf8_authors[2], "José María Aznar");
    }

    #[test]
    fn test_patashnik_names() {
        // Form 1: First von Last
        let a1 = parse_author_name("Donald E. Knuth");
        assert_eq!(a1.first.as_deref(), Some("Donald E."));
        assert_eq!(a1.last.as_deref(), Some("Knuth"));
        assert_eq!(a1.von, None);
        assert_eq!(a1.jr, None);

        let a2 = parse_author_name("Ludwig van Beethoven");
        assert_eq!(a2.first.as_deref(), Some("Ludwig"));
        assert_eq!(a2.von.as_deref(), Some("van"));
        assert_eq!(a2.last.as_deref(), Some("Beethoven"));

        // Form 2: von Last, First
        let a3 = parse_author_name("van Beethoven, Ludwig");
        assert_eq!(a3.first.as_deref(), Some("Ludwig"));
        assert_eq!(a3.von.as_deref(), Some("van"));
        assert_eq!(a3.last.as_deref(), Some("Beethoven"));

        // Form 3: von Last, Jr, First
        let a4 = parse_author_name("Ford, Jr., Henry");
        assert_eq!(a4.first.as_deref(), Some("Henry"));
        assert_eq!(a4.jr.as_deref(), Some("Jr."));
        assert_eq!(a4.last.as_deref(), Some("Ford"));

        // Single token
        let a5 = parse_author_name("Madonna");
        assert_eq!(a5.first, None);
        assert_eq!(a5.last.as_deref(), Some("Madonna"));
    }
}
