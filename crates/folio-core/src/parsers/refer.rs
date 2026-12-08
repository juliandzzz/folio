use std::collections::HashMap;
use crate::parser::types::BibItemPayload;

fn refer_type_to_bibtex(refer_type: &str) -> &'static str {
    let lower = refer_type.to_ascii_lowercase();
    if lower.contains("journal") || lower.contains("article") {
        "article"
    } else if lower.contains("book section") || lower.contains("chapter") {
        "incollection"
    } else if lower.contains("conference") || lower.contains("proceeding") {
        "inproceedings"
    } else if lower.contains("book") {
        "book"
    } else if lower.contains("thesis") || lower.contains("dissertation") {
        "phdthesis"
    } else if lower.contains("report") {
        "techreport"
    } else {
        "misc"
    }
}

pub fn parse_refer(input: &str) -> Vec<BibItemPayload> {
    let mut items = Vec::new();
    let mut current_type = String::new();
    let mut current_key = String::new();
    let mut fields: HashMap<String, String> = HashMap::new();
    let mut authors: Vec<String> = Vec::new();
    let mut editors: Vec<String> = Vec::new();
    let mut keywords: Vec<String> = Vec::new();
    let mut in_record = false;

    let flush_record = |items: &mut Vec<BibItemPayload>,
                        current_type: &mut String,
                        current_key: &mut String,
                        fields: &mut HashMap<String, String>,
                        authors: &mut Vec<String>,
                        editors: &mut Vec<String>,
                        keywords: &mut Vec<String>| {
        if current_type.is_empty() && fields.is_empty() && authors.is_empty() {
            return;
        }

        let entry_type = if !current_type.is_empty() {
            refer_type_to_bibtex(current_type).to_string()
        } else {
            "misc".to_string()
        };

        if !authors.is_empty() {
            fields.insert("Author".to_string(), authors.join(" and "));
        }
        if !editors.is_empty() {
            fields.insert("Editor".to_string(), editors.join(" and "));
        }
        if !keywords.is_empty() {
            fields.insert("Keywords".to_string(), keywords.join(", "));
        }

        let cite_key = if !current_key.is_empty() {
            current_key.clone()
        } else {
            let author_part = authors.first().map(|a| {
                a.split(',').next().unwrap_or(a).trim().replace(' ', "")
            }).unwrap_or_else(|| "Item".to_string());
            let year_part = fields.get("Year").cloned().unwrap_or_default();
            format!("{author_part}:{year_part}")
        };

        items.push(BibItemPayload::new(
            entry_type,
            cite_key,
            std::mem::take(fields),
            HashMap::new(),
        ));

        current_type.clear();
        current_key.clear();
        authors.clear();
        editors.clear();
        keywords.clear();
    };

    for line in input.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            // A blank line in Refer/EndNote often separates records
            if in_record {
                flush_record(
                    &mut items,
                    &mut current_type,
                    &mut current_key,
                    &mut fields,
                    &mut authors,
                    &mut editors,
                    &mut keywords,
                );
                in_record = false;
            }
            continue;
        }

        if trimmed.starts_with('%') && trimmed.len() >= 2 {
            let tag_char = trimmed.chars().nth(1).unwrap_or(' ');
            let val = trimmed[2..].trim();

            match tag_char {
                '0' => {
                    if in_record {
                        flush_record(
                            &mut items,
                            &mut current_type,
                            &mut current_key,
                            &mut fields,
                            &mut authors,
                            &mut editors,
                            &mut keywords,
                        );
                    }
                    in_record = true;
                    current_type = val.to_string();
                }
                'A' => {
                    in_record = true;
                    if !val.is_empty() {
                        authors.push(val.to_string());
                    }
                }
                'E' => {
                    in_record = true;
                    if !val.is_empty() {
                        editors.push(val.to_string());
                    }
                }
                'T' => {
                    in_record = true;
                    fields.insert("Title".to_string(), val.to_string());
                }
                'J' => {
                    in_record = true;
                    fields.insert("Journal".to_string(), val.to_string());
                }
                'B' => {
                    in_record = true;
                    fields.insert("Booktitle".to_string(), val.to_string());
                }
                'D' => {
                    in_record = true;
                    // Extract 4-digit year if present
                    if let Some(year_token) = val.split_whitespace().find(|w| w.len() == 4 && w.chars().all(|c| c.is_ascii_digit())) {
                        fields.insert("Year".to_string(), year_token.to_string());
                    } else {
                        let year = val.split(&['-', '/', '.'][..]).next().unwrap_or(val).trim();
                        fields.insert("Year".to_string(), year.to_string());
                    }
                }
                'V' => {
                    in_record = true;
                    fields.insert("Volume".to_string(), val.to_string());
                }
                'N' => {
                    in_record = true;
                    fields.insert("Number".to_string(), val.to_string());
                }
                'P' => {
                    in_record = true;
                    fields.insert("Pages".to_string(), val.replace('-', "--").replace("----", "--"));
                }
                'F' => {
                    in_record = true;
                    current_key = val.to_string();
                }
                'X' => {
                    in_record = true;
                    fields.insert("Abstract".to_string(), val.to_string());
                }
                'U' => {
                    in_record = true;
                    let clean_url = if let Some(stripped) = val.strip_prefix("[URL-Abstract]") {
                        stripped.trim()
                    } else {
                        val
                    };
                    fields.insert("Url".to_string(), clean_url.to_string());
                }
                'K' => {
                    in_record = true;
                    if !val.is_empty() {
                        keywords.push(val.to_string());
                    }
                }
                'I' => {
                    in_record = true;
                    fields.insert("Publisher".to_string(), val.to_string());
                }
                'C' => {
                    in_record = true;
                    fields.insert("Address".to_string(), val.to_string());
                }
                '3' | 'R' | 'M' => {
                    in_record = true;
                    let doi = val.strip_prefix("doi:").unwrap_or(val).trim();
                    fields.insert("Doi".to_string(), doi.to_string());
                }
                '@' => {
                    in_record = true;
                    if val.len() <= 9 {
                        fields.insert("Issn".to_string(), val.to_string());
                    } else {
                        fields.insert("Isbn".to_string(), val.to_string());
                    }
                }
                _ => {}
            }
        }
    }

    if in_record {
        flush_record(
            &mut items,
            &mut current_type,
            &mut current_key,
            &mut fields,
            &mut authors,
            &mut editors,
            &mut keywords,
        );
    }

    items
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_refer_endnote() {
        let input = r#"
%0 Journal Article
%A B. Chen
%A Y. Song
%D 2005-09-27
%T Modeling near-field dispersion
%J J. Geophys. Res.
%V 110
%N C9
%P 1-13
%F 2004JC002567
%3 doi:10.1029/2004JC002567
"#;
        let items = parse_refer(input);
        assert_eq!(items.len(), 1);
        let it = &items[0];
        assert_eq!(it.entry_type, "article");
        assert_eq!(it.cite_key, "2004JC002567");
        assert_eq!(it.fields.get("Title").unwrap(), "Modeling near-field dispersion");
        assert_eq!(it.fields.get("Author").unwrap(), "B. Chen and Y. Song");
        assert_eq!(it.fields.get("Journal").unwrap(), "J. Geophys. Res.");
        assert_eq!(it.fields.get("Year").unwrap(), "2005");
        assert_eq!(it.fields.get("Volume").unwrap(), "110");
        assert_eq!(it.fields.get("Number").unwrap(), "C9");
        assert_eq!(it.fields.get("Pages").unwrap(), "1--13");
        assert_eq!(it.fields.get("Doi").unwrap(), "10.1029/2004JC002567");
    }
}
