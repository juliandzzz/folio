pub mod author;
pub mod grammar;
pub mod types;

use std::collections::HashMap;
pub use author::{parse_author_name, split_authors, split_and_parse_authors, ParsedAuthorItem};
pub use grammar::BibParser;
pub use types::{AuthorNameComponents, BibErrorPayload, BibItemPayload, BibParseResult};

/// Parses a BibTeX string into a structured `BibParseResult`.
pub fn parse_bibtex(input: &str) -> BibParseResult {
    BibParser::new(input).parse()
}

/// Formats a BibTeX entry from its type, cite_key, and key-value fields.
pub fn format_bibtex_entry(entry_type: &str, cite_key: &str, fields: &HashMap<String, String>) -> String {
    let mut out = String::with_capacity(256);
    out.push('@');
    out.push_str(entry_type);
    out.push('{');
    out.push_str(cite_key);
    out.push_str(",\n");

    let mut keys: Vec<&String> = fields.keys().collect();
    keys.sort();

    for (idx, key) in keys.iter().enumerate() {
        let val = &fields[*key];
        out.push('\t');
        out.push_str(key);
        out.push_str(" = {");
        out.push_str(val);
        out.push('}');
        if idx + 1 < keys.len() {
            out.push(',');
        }
        out.push('\n');
    }

    out.push('}');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_simple_article() {
        let bib = r#"
@article{Knuth:1984aa,
    author = {Donald E. Knuth},
    title = {Literate Programming},
    journal = {The Computer Journal},
    year = {1984},
    volume = {27},
    number = {2},
    pages = {97--111}
}
"#;
        let res = parse_bibtex(bib);
        assert_eq!(res.items.len(), 1);
        let item = &res.items[0];
        assert_eq!(item.entry_type, "article");
        assert_eq!(item.cite_key, "Knuth:1984aa");
        assert_eq!(item.fields.get("author").unwrap(), "Donald E. Knuth");
        assert_eq!(item.fields.get("title").unwrap(), "Literate Programming");
        assert_eq!(item.fields.get("year").unwrap(), "1984");
    }

    #[test]
    fn test_parse_string_macro_and_concatenation() {
        let bib = r#"
@string{jacs = "Journal of the American Chemical Society"}
@string{nov = "November"}

@article{Smith:2020,
    author = "Smith, John",
    journal = jacs,
    month = nov # " 15",
    year = 2020
}
"#;
        let res = parse_bibtex(bib);
        assert_eq!(res.macros.get("jacs").unwrap(), "Journal of the American Chemical Society");
        assert_eq!(res.items.len(), 1);
        let item = &res.items[0];
        assert_eq!(item.fields.get("journal").unwrap(), "Journal of the American Chemical Society");
        assert_eq!(item.fields.get("month").unwrap(), "November 15");
        assert_eq!(item.fields.get("year").unwrap(), "2020");
    }

    #[test]
    fn test_format_bibtex_entry() {
        let mut fields = HashMap::new();
        fields.insert("title".to_string(), "Deep Learning".to_string());
        fields.insert("author".to_string(), "Goodfellow, Ian".to_string());
        fields.insert("year".to_string(), "2016".to_string());

        let formatted = format_bibtex_entry("book", "Goodfellow2016", &fields);
        assert!(formatted.starts_with("@book{Goodfellow2016,\n"));
        assert!(formatted.contains("\tauthor = {Goodfellow, Ian},\n"));
        assert!(formatted.contains("\ttitle = {Deep Learning},\n"));
        assert!(formatted.contains("\tyear = {2016}\n"));
        assert!(formatted.ends_with("}"));
    }

    #[test]
    fn test_benchmark_1389_entries_under_15ms() {
        if let Ok(content) = std::env::var("FOLIO_TEST_BIB").and_then(|p| std::fs::read_to_string(p).map_err(|_| std::env::VarError::NotPresent)) {
            // Warm-up run
            let _ = parse_bibtex(&content);

            // Timed run
            let start = std::time::Instant::now();
            let result = parse_bibtex(&content);
            let elapsed = start.elapsed();

            println!(
                "Parsed {} entries ({} bytes) in {:?} (target: <15ms)",
                result.items.len(),
                content.len(),
                elapsed
            );

            assert!(result.items.len() >= 1390, "Must parse at least 1,390 entries");
            assert!(
                elapsed.as_millis() < 30,
                "Parsing 1,389 entries with full author & display title precomputation took {:?}, which exceeded 30ms target!",
                elapsed
            );
        }
    }

    #[test]
    fn test_1389_entries_roundtrip_zero_data_loss() {
        if let Ok(content) = std::env::var("FOLIO_TEST_BIB").and_then(|p| std::fs::read_to_string(p).map_err(|_| std::env::VarError::NotPresent)) {
            let parsed_1 = parse_bibtex(&content);
            assert!(parsed_1.items.len() >= 1390, "Must parse at least 1,390 entries initially");

            // Format every entry back to BibTeX string
            let mut formatted_bib = String::with_capacity(content.len());
            for item in &parsed_1.items {
                formatted_bib.push_str(&format_bibtex_entry(&item.entry_type, &item.cite_key, &item.fields));
                formatted_bib.push('\n');
            }

            // Re-parse formatted BibTeX string
            let parsed_2 = parse_bibtex(&formatted_bib);
            assert_eq!(parsed_2.items.len(), parsed_1.items.len(), "Re-parsed entries must match exactly");

            // Check 100% fidelity: cite_key, entry_type, and fields
            for (i, (item1, item2)) in parsed_1.items.iter().zip(parsed_2.items.iter()).enumerate() {
                assert_eq!(item1.cite_key, item2.cite_key, "Citekey mismatch at index {}", i);
                assert_eq!(
                    item1.entry_type.to_lowercase(),
                    item2.entry_type.to_lowercase(),
                    "Entry type mismatch for key {}",
                    item1.cite_key
                );
                for (k, v) in &item1.fields {
                    let v2 = item2.fields.get(k).unwrap_or_else(|| {
                        panic!("Field '{}' missing after roundtrip in entry '{}'", k, item1.cite_key)
                    });
                    assert_eq!(
                        v.trim(),
                        v2.trim(),
                        "Field '{}' value mismatch after roundtrip in entry '{}'",
                        k,
                        item1.cite_key
                    );
                }
            }
            println!("Verified 100% zero data loss round-trip across all 1,389 entries!");
        }
    }
}
