use std::collections::HashMap;
use crate::parser::types::BibItemPayload;

fn medline_type_to_bibtex(types: &[String]) -> &'static str {
    for pt in types {
        let lower = pt.to_ascii_lowercase();
        if lower.contains("book") {
            return "book";
        }
        if lower.contains("review") || lower.contains("journal article") || lower.contains("clinical trial") {
            return "article";
        }
    }
    "article"
}

pub fn parse_medline(input: &str) -> Vec<BibItemPayload> {
    let mut items = Vec::new();
    let mut current_tag = String::new();
    let mut current_val = String::new();
    
    let mut raw_tags: Vec<(String, String)> = Vec::new();
    let mut in_record = false;

    let flush_record = |items: &mut Vec<BibItemPayload>, raw_tags: &mut Vec<(String, String)>| {
        if raw_tags.is_empty() {
            return;
        }

        let mut fields: HashMap<String, String> = HashMap::new();
        let mut full_authors: Vec<String> = Vec::new();
        let mut short_authors: Vec<String> = Vec::new();
        let mut pub_types: Vec<String> = Vec::new();
        let mut keywords: Vec<String> = Vec::new();
        let mut pmid = String::new();

        for (tag, val) in raw_tags.drain(..) {
            match tag.as_str() {
                "PMID" => {
                    pmid = val.clone();
                    fields.insert("Pmid".to_string(), val);
                }
                "TI" => {
                    fields.insert("Title".to_string(), val);
                }
                "AB" => {
                    fields.insert("Abstract".to_string(), val);
                }
                "FAU" => {
                    full_authors.push(val);
                }
                "AU" => {
                    // Convert "Last FM" to "Last, F. M." if needed
                    let formatted = if !val.contains(',') && val.contains(' ') {
                        let parts: Vec<&str> = val.splitn(2, ' ').collect();
                        let initials = parts[1].chars().map(|c| format!("{c}. ")).collect::<String>();
                        format!("{}, {}", parts[0], initials.trim())
                    } else {
                        val
                    };
                    short_authors.push(formatted);
                }
                "JT" | "TA" => {
                    if !fields.contains_key("Journal") {
                        fields.insert("Journal".to_string(), val);
                    }
                }
                "DP" => {
                    if let Some(year) = val.split_whitespace().find(|w| w.len() == 4 && w.chars().all(|c| c.is_ascii_digit())) {
                        fields.insert("Year".to_string(), year.to_string());
                    }
                    if let Some(month) = val.split_whitespace().nth(1) {
                        if !month.chars().all(|c| c.is_ascii_digit()) {
                            fields.insert("Month".to_string(), month.to_string());
                        }
                    }
                }
                "VI" => {
                    fields.insert("Volume".to_string(), val);
                }
                "IP" => {
                    fields.insert("Number".to_string(), val);
                }
                "PG" => {
                    fields.insert("Pages".to_string(), val.replace('-', "--").replace("----", "--"));
                }
                "PT" => {
                    pub_types.push(val);
                }
                "OT" | "MH" => {
                    keywords.push(val);
                }
                "IS" => {
                    fields.insert("Issn".to_string(), val);
                }
                "AID" | "LID" => {
                    if val.contains("[doi]") {
                        let doi = val.replace("[doi]", "").trim().to_string();
                        fields.insert("Doi".to_string(), doi);
                    }
                }
                _ => {}
            }
        }

        let authors = if !full_authors.is_empty() {
            full_authors
        } else {
            short_authors
        };

        if !authors.is_empty() {
            fields.insert("Author".to_string(), authors.join(" and "));
        }
        if !keywords.is_empty() {
            fields.insert("Keywords".to_string(), keywords.join(", "));
        }

        let entry_type = medline_type_to_bibtex(&pub_types).to_string();
        let cite_key = if !pmid.is_empty() {
            let first_author = authors.first().map(|a| {
                a.split(',').next().unwrap_or(a).trim().replace(' ', "")
            }).unwrap_or_else(|| "PMID".to_string());
            let year = fields.get("Year").cloned().unwrap_or_default();
            format!("{first_author}:{year}:{pmid}")
        } else {
            "pubmed_entry".to_string()
        };

        items.push(BibItemPayload::new(
            entry_type,
            cite_key,
            fields,
            HashMap::new(),
        ));
    };

    for line in input.lines() {
        if line.is_empty() {
            continue;
        }

        // Medline line format: "TAG   - value" or "TAG - value" or continuation "      value"
        if line.len() >= 6 && line[4..].starts_with("- ") {
            let tag = line[..4].trim().to_string();
            let val = line[6..].trim().to_string();

            if tag == "PMID" && in_record {
                if !current_tag.is_empty() {
                    raw_tags.push((std::mem::take(&mut current_tag), std::mem::take(&mut current_val)));
                }
                flush_record(&mut items, &mut raw_tags);
            }

            if !current_tag.is_empty() {
                raw_tags.push((std::mem::take(&mut current_tag), std::mem::take(&mut current_val)));
            }

            in_record = true;
            current_tag = tag;
            current_val = val;
        } else if (line.starts_with("      ") || line.starts_with('\t')) && !current_tag.is_empty() {
            // Continuation line
            let continuation = line.trim();
            if !current_val.is_empty() {
                current_val.push(' ');
            }
            current_val.push_str(continuation);
        }
    }

    if !current_tag.is_empty() {
        raw_tags.push((current_tag, current_val));
    }
    if in_record {
        flush_record(&mut items, &mut raw_tags);
    }

    items
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_medline() {
        let input = r#"
PMID- 12345678
TI  - Genomic analysis of CRISPR loci
AB  - A comprehensive analysis of bacterial immunity.
FAU - Doudna, Jennifer A
AU  - Doudna JA
FAU - Charpentier, Emmanuelle
AU  - Charpentier E
JT  - Science (New York, N.Y.)
DP  - 2012 Aug 17
VI  - 337
IP  - 6096
PG  - 816-21
AID - 10.1126/science.1225829 [doi]
PT  - Journal Article
"#;
        let items = parse_medline(input);
        assert_eq!(items.len(), 1);
        let it = &items[0];
        assert_eq!(it.entry_type, "article");
        assert_eq!(it.fields.get("Title").unwrap(), "Genomic analysis of CRISPR loci");
        assert_eq!(it.fields.get("Author").unwrap(), "Doudna, Jennifer A and Charpentier, Emmanuelle");
        assert_eq!(it.fields.get("Journal").unwrap(), "Science (New York, N.Y.)");
        assert_eq!(it.fields.get("Year").unwrap(), "2012");
        assert_eq!(it.fields.get("Month").unwrap(), "Aug");
        assert_eq!(it.fields.get("Volume").unwrap(), "337");
        assert_eq!(it.fields.get("Number").unwrap(), "6096");
        assert_eq!(it.fields.get("Pages").unwrap(), "816--21");
        assert_eq!(it.fields.get("Doi").unwrap(), "10.1126/science.1225829");
    }
}
