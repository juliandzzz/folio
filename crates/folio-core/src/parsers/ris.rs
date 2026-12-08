use std::collections::HashMap;
use crate::parser::types::BibItemPayload;

/// Maps a RIS reference type (e.g. "JOUR") to a standard BibTeX entry type ("article").
fn ris_type_to_bibtex(ris_type: &str) -> &'static str {
    match ris_type.to_ascii_uppercase().as_str() {
        "JOUR" | "MGZN" | "NEWS" => "article",
        "BOOK" => "book",
        "CHAP" => "incollection",
        "CONF" | "CPAPER" => "inproceedings",
        "THES" => "phdthesis",
        "RPRT" => "techreport",
        "PAT" => "patent",
        "ELEC" => "misc",
        _ => "misc",
    }
}

/// Parses an entire RIS formatted string into a vector of `BibItemPayload`.
pub fn parse_ris(input: &str) -> Vec<BibItemPayload> {
    let mut items = Vec::new();
    let mut current_type = String::new();
    let mut current_key = String::new();
    let mut fields: HashMap<String, String> = HashMap::new();
    let mut authors: Vec<String> = Vec::new();
    let mut editors: Vec<String> = Vec::new();
    let mut keywords: Vec<String> = Vec::new();
    let mut start_page = String::new();
    let mut end_page = String::new();
    let mut in_record = false;

    let flush_record = |items: &mut Vec<BibItemPayload>,
                        current_type: &mut String,
                        current_key: &mut String,
                        fields: &mut HashMap<String, String>,
                        authors: &mut Vec<String>,
                        editors: &mut Vec<String>,
                        keywords: &mut Vec<String>,
                        start_page: &mut String,
                        end_page: &mut String| {
        if current_type.is_empty() && fields.is_empty() && authors.is_empty() {
            return;
        }

        let entry_type = if !current_type.is_empty() {
            ris_type_to_bibtex(current_type).to_string()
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
        if !start_page.is_empty() {
            if !end_page.is_empty() {
                fields.insert("Pages".to_string(), format!("{start_page}--{end_page}"));
            } else {
                fields.insert("Pages".to_string(), start_page.clone());
            }
        }

        let cite_key = if !current_key.is_empty() {
            current_key.clone()
        } else {
            // Generate a synthetic cite key from first author + year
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
        start_page.clear();
        end_page.clear();
    };

    for line in input.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }

        // RIS tags are structured as "XX  - <value>"
        if trimmed.len() >= 6 && &trimmed[2..6] == "  - " {
            let tag = &trimmed[0..2];
            let val = trimmed[6..].trim();

            match tag {
                "TY" => {
                    if in_record {
                        flush_record(
                            &mut items,
                            &mut current_type,
                            &mut current_key,
                            &mut fields,
                            &mut authors,
                            &mut editors,
                            &mut keywords,
                            &mut start_page,
                            &mut end_page,
                        );
                    }
                    in_record = true;
                    current_type = val.to_string();
                }
                "ID" => {
                    current_key = val.to_string();
                }
                "TI" | "T1" => {
                    fields.insert("Title".to_string(), val.to_string());
                }
                "AU" | "A1" => {
                    if !val.is_empty() {
                        authors.push(val.to_string());
                    }
                }
                "ED" | "A2" => {
                    if !val.is_empty() {
                        editors.push(val.to_string());
                    }
                }
                "JO" | "JF" | "JA" | "J1" | "J2" => {
                    fields.insert("Journal".to_string(), val.to_string());
                }
                "PY" | "Y1" => {
                    // RIS year often formatted as "YYYY/MM/DD" or just "YYYY"
                    let year = val.split(&['/', '-', '.'][..]).next().unwrap_or(val).trim();
                    if !year.is_empty() {
                        fields.insert("Year".to_string(), year.to_string());
                    }
                }
                "VL" => {
                    fields.insert("Volume".to_string(), val.to_string());
                }
                "IS" => {
                    fields.insert("Number".to_string(), val.to_string());
                }
                "SP" => {
                    start_page = val.to_string();
                }
                "EP" => {
                    end_page = val.to_string();
                }
                "SN" => {
                    if val.len() <= 9 {
                        fields.insert("Issn".to_string(), val.to_string());
                    } else {
                        fields.insert("Isbn".to_string(), val.to_string());
                    }
                }
                "AB" | "N2" => {
                    fields.insert("Abstract".to_string(), val.to_string());
                }
                "UR" | "L1" => {
                    fields.insert("Url".to_string(), val.to_string());
                }
                "DO" => {
                    fields.insert("Doi".to_string(), val.to_string());
                }
                "KW" => {
                    if !val.is_empty() {
                        keywords.push(val.to_string());
                    }
                }
                "PB" => {
                    fields.insert("Publisher".to_string(), val.to_string());
                }
                "CY" | "AD" => {
                    fields.insert("Address".to_string(), val.to_string());
                }
                "ER" => {
                    flush_record(
                        &mut items,
                        &mut current_type,
                        &mut current_key,
                        &mut fields,
                        &mut authors,
                        &mut editors,
                        &mut keywords,
                        &mut start_page,
                        &mut end_page,
                    );
                    in_record = false;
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
            &mut start_page,
            &mut end_page,
        );
    }

    items
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_ris_journal() {
        let ris_data = r#"
TY  - JOUR
ID  - Shannon1948
TI  - A Mathematical Theory of Communication
AU  - Shannon, Claude E.
JO  - Bell System Technical Journal
PY  - 1948/07/01
VL  - 27
IS  - 3
SP  - 379
EP  - 423
DO  - 10.1002/j.1538-7305.1948.tb01338.x
ER  - 
"#;
        let items = parse_ris(ris_data);
        assert_eq!(items.len(), 1);
        let item = &items[0];
        assert_eq!(item.entry_type, "article");
        assert_eq!(item.cite_key, "Shannon1948");
        assert_eq!(item.fields.get("Title").unwrap(), "A Mathematical Theory of Communication");
        assert_eq!(item.fields.get("Author").unwrap(), "Shannon, Claude E.");
        assert_eq!(item.fields.get("Journal").unwrap(), "Bell System Technical Journal");
        assert_eq!(item.fields.get("Year").unwrap(), "1948");
        assert_eq!(item.fields.get("Volume").unwrap(), "27");
        assert_eq!(item.fields.get("Number").unwrap(), "3");
        assert_eq!(item.fields.get("Pages").unwrap(), "379--423");
        assert_eq!(item.fields.get("Doi").unwrap(), "10.1002/j.1538-7305.1948.tb01338.x");
    }
}
