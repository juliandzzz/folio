use std::collections::HashMap;
use crate::parser::types::BibItemPayload;

fn item(fields: HashMap<String, String>, kind: &str) -> BibItemPayload {
    let key = fields
        .get("Doi")
        .or_else(|| fields.get("Eprint"))
        .or_else(|| fields.get("Title"))
        .cloned()
        .unwrap_or_else(|| "item".into());
    let cite_key: String = key
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    let cite_key = if cite_key.is_empty() {
        "item".to_string()
    } else {
        cite_key
    };
    BibItemPayload::new(kind.into(), cite_key, fields, HashMap::new())
}

fn clean(s: &str) -> String {
    let unescaped = html_escape_decode(s);
    unescaped.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn html_escape_decode(s: &str) -> String {
    let result = s
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'");

    // Handle numeric hex and decimal character references &#...;
    let mut out = String::with_capacity(result.len());
    let mut rest = result.as_str();
    while let Some(pos) = rest.find("&#") {
        out.push_str(&rest[..pos]);
        let after = &rest[pos + 2..];
        if let Some(end) = after.find(';') {
            let entity = &after[..end];
            let decoded_char = if (entity.starts_with('x') || entity.starts_with('X')) && entity.len() > 1 {
                u32::from_str_radix(&entity[1..], 16).ok().and_then(char::from_u32)
            } else {
                entity.parse::<u32>().ok().and_then(char::from_u32)
            };

            if let Some(ch) = decoded_char {
                out.push(ch);
                rest = &after[end + 1..];
                continue;
            }
        }
        out.push_str("&#");
        rest = after;
    }
    out.push_str(rest);
    out
}

/// Parse common tagged literature exports (MARC, SciFinder, Web of Science and Reference Miner).
pub fn parse_tagged(input: &str, format: &str) -> Vec<BibItemPayload> {
    let mut out = Vec::new();
    let mut fields = HashMap::new();
    let mut authors = Vec::new();
    let flush = |out: &mut Vec<BibItemPayload>,
                 fields: &mut HashMap<String, String>,
                 authors: &mut Vec<String>| {
        if !fields.is_empty() || !authors.is_empty() {
            if !authors.is_empty() {
                fields.insert("Author".into(), authors.join(" and "));
            }
            out.push(item(std::mem::take(fields), "article"));
            authors.clear();
        }
    };
    for line in input.lines() {
        let l = line.trim();
        if l.is_empty() {
            continue;
        }
        let (tag, val) = if l.starts_with("% ") || l.starts_with("%") {
            let p = l.trim_start_matches('%').trim_start();
            (
                p.split_whitespace().next().unwrap_or(""),
                p.split_once(char::is_whitespace)
                    .map(|(_, v)| v.trim())
                    .unwrap_or(""),
            )
        } else if l.len() > 3 && l.as_bytes()[0].is_ascii_digit() && l.as_bytes()[3] == b' ' {
            (&l[..3], l[4..].trim())
        } else if l.len() >= 7
            && l.as_bytes()[2].is_ascii_whitespace()
            && l.as_bytes()[3].is_ascii_whitespace()
            && l.as_bytes()[4] == b'-'
        {
            (&l[..2], l[6..].trim())
        } else if l.starts_with("FN ") || l.starts_with("PT ") {
            (&l[..2], l[3..].trim())
        } else {
            ("", "")
        };
        if tag.is_empty() {
            continue;
        }
        match tag {
            "TY" | "PT" => {
                flush(&mut out, &mut fields, &mut authors);
                fields.insert("Type".into(), clean(val));
            }
            "TI" | "T1" | "245" => {
                fields.insert("Title".into(), clean(val));
            }
            "AU" | "A1" | "AF" | "A2" | "100" | "700" => authors.push(clean(val)),
            "AB" | "N2" | "ABSTRACT" => {
                fields.insert("Abstract".into(), clean(val));
            }
            "DO" | "DI" | "D2" | "024" => {
                fields.insert(
                    "Doi".into(),
                    clean(val).trim_start_matches("doi:").trim().into(),
                );
            }
            "PY" | "Y1" | "260" => {
                fields.insert("Year".into(), clean(val));
            }
            "JO" | "JF" | "T2" | "773" => {
                fields.insert("Journal".into(), clean(val));
            }
            "VL" | "VOL" => {
                fields.insert("Volume".into(), clean(val));
            }
            "IS" | "CP" => {
                fields.insert("Number".into(), clean(val));
            }
            "SP" | "EP" | "PP" => {
                fields.insert("Pages".into(), clean(val));
            }
            "UR" | "L1" | "856" => {
                fields.insert("Url".into(), clean(val));
            }
            "KW" => {
                fields
                    .entry("Keywords".into())
                    .and_modify(|x| {
                        x.push_str(", ");
                        x.push_str(val);
                    })
                    .or_insert(clean(val));
            }
            _ => {}
        }
    }
    flush(&mut out, &mut fields, &mut authors);
    let _ = format;
    out
}

/// Extract Dublin Core/MODS/PRISM metadata from XML-like input without making Swift parse XML.
pub fn parse_xml(input: &str, format: &str) -> Vec<BibItemPayload> {
    let mut f = HashMap::new();
    let mapping = [
        ("title", "Title"),
        ("creator", "Author"),
        ("contributor", "Author"),
        ("description", "Abstract"),
        ("abstract", "Abstract"),
        ("subject", "Keywords"),
        ("date", "Year"),
        ("issued", "Year"),
        ("publisher", "Publisher"),
        ("identifier", "Doi"),
        ("doi", "Doi"),
        ("journal", "Journal"),
        ("volume", "Volume"),
        ("issue", "Number"),
        ("pages", "Pages"),
        ("url", "Url"),
        ("link", "Url"),
    ];
    for (tag, key) in mapping {
        let mut start = 0;
        let open = format!("<{}", tag);
        let ns_open = format!(":{}", tag);
        let close = format!("</{}>", tag);
        while let Some(i) = input[start..]
            .find(&open)
            .or_else(|| input[start..].find(&ns_open))
        {
            let abs = start + i;
            let Some(gt) = input[abs..].find('>') else { break };
            let body = abs + gt + 1;
            let Some(end) = input[body..]
                .find(&close)
                .or_else(|| input[body..].find(&format!("</dc:{}>", tag)))
                .or_else(|| {
                    input[body..]
                        .find(&format!("</{}", tag))
                        .and_then(|i| input[body + i..].find('>').map(|_| i))
                }) else {
                break;
            };
            let value = clean(&input[body..body + end]);
            if !value.is_empty() {
                f.entry(key.into())
                    .and_modify(|x: &mut String| {
                        if key == "Author" {
                            x.push_str(" and ");
                            x.push_str(&value);
                        } else {
                            x.push_str("; ");
                            x.push_str(&value);
                        }
                    })
                    .or_insert(value);
            }
            start = body + end + close.len();
        }
    }
    if f.is_empty() {
        Vec::new()
    } else {
        vec![item(f, if format == "mods" { "book" } else { "article" })]
    }
}

pub fn parse_doi(input: &str) -> Vec<BibItemPayload> {
    let mut f = HashMap::new();
    let s = input.trim();
    let doi = s
        .strip_prefix("https://doi.org/")
        .or_else(|| s.strip_prefix("http://doi.org/"))
        .unwrap_or(s)
        .trim();
    if doi.is_empty() {
        return vec![];
    };
    f.insert("Doi".into(), doi.into());
    vec![item(f, "article")]
}

/// Helper function to parse HTML attributes inside a tag into key-value pairs (lowercase keys).
fn parse_tag_attributes(tag_content: &str) -> HashMap<String, String> {
    let mut attrs = HashMap::new();
    let bytes = tag_content.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    // Skip tag name
    while i < len && !bytes[i].is_ascii_whitespace() {
        i += 1;
    }

    while i < len {
        // Skip whitespace
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= len {
            break;
        }

        // Parse attr name
        let name_start = i;
        while i < len && bytes[i] != b'=' && !bytes[i].is_ascii_whitespace() && bytes[i] != b'>' && bytes[i] != b'/' {
            i += 1;
        }
        let attr_name = tag_content[name_start..i].trim().to_lowercase();
        if attr_name.is_empty() {
            i += 1;
            continue;
        }

        // Skip whitespace around '='
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }

        if i < len && bytes[i] == b'=' {
            i += 1; // skip '='
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i >= len {
                attrs.insert(attr_name, String::new());
                break;
            }

            let quote = bytes[i];
            if quote == b'"' || quote == b'\'' {
                i += 1; // skip opening quote
                let val_start = i;
                while i < len && bytes[i] != quote {
                    i += 1;
                }
                let val = &tag_content[val_start..i];
                attrs.insert(attr_name, val.to_string());
                if i < len && bytes[i] == quote {
                    i += 1;
                }
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'>' && bytes[i] != b'/' {
                    i += 1;
                }
                let val = &tag_content[val_start..i];
                attrs.insert(attr_name, val.to_string());
            }
        } else {
            attrs.insert(attr_name, String::new());
        }
    }

    attrs
}

/// Extract metadata from HTML content, inspecting:
/// - Highwire / Google Scholar tags: <meta name="citation_title" content="...">, citation_author, etc.
/// - Dublin Core tags: <meta name="DC.title" ...>, <meta name="dc.creator" ...>, etc.
/// - PRISM tags: <meta name="prism.title" ...>, <meta name="prism.doi" ...>, etc.
/// - JSON-LD scripts: <script type="application/ld+json">
pub fn extract_html_metadata(html: &str) -> Vec<BibItemPayload> {
    let mut fields: HashMap<String, String> = HashMap::new();
    let mut authors: Vec<String> = Vec::new();
    let mut first_page = String::new();
    let mut last_page = String::new();

    // 1. Scan <meta ...> tags
    let mut cursor = 0;
    let html_len = html.len();

    while cursor < html_len {
        let rest = &html[cursor..];
        let Some(meta_idx) = rest.find("<meta") else {
            break;
        };
        let tag_start = cursor + meta_idx;
        let Some(tag_end_rel) = html[tag_start..].find('>') else {
            break;
        };
        let tag_end = tag_start + tag_end_rel;
        let tag_content = &html[tag_start + 5..tag_end];
        cursor = tag_end + 1;

        let attrs = parse_tag_attributes(tag_content);
        let name = attrs
            .get("name")
            .or_else(|| attrs.get("property"))
            .map(|s| s.trim().to_lowercase());
        let content = attrs.get("content").map(|s| clean(s));

        if let (Some(name), Some(content)) = (name, content) {
            if content.is_empty() {
                continue;
            }

            match name.as_str() {
                // Highwire / Google Scholar
                "citation_title" => {
                    fields.entry("Title".into()).or_insert(content);
                }
                "citation_author" => {
                    authors.push(content);
                }
                "citation_doi" => {
                    let doi = content.strip_prefix("https://doi.org/").or_else(|| content.strip_prefix("http://doi.org/")).unwrap_or(&content).trim().to_string();
                    fields.entry("Doi".into()).or_insert(doi);
                }
                "citation_date" | "citation_publication_date" | "citation_online_date" => {
                    let year = content.split(|c: char| c == '-' || c == '/' || c == ' ').next().unwrap_or(&content).to_string();
                    fields.entry("Year".into()).or_insert(year);
                    fields.entry("Date".into()).or_insert(content);
                }
                "citation_journal_title" | "citation_journal_abbrev" => {
                    fields.entry("Journal".into()).or_insert(content);
                }
                "citation_volume" => {
                    fields.entry("Volume".into()).or_insert(content);
                }
                "citation_issue" => {
                    fields.entry("Number".into()).or_insert(content);
                }
                "citation_firstpage" => {
                    first_page = content;
                }
                "citation_lastpage" => {
                    last_page = content;
                }
                "citation_publisher" => {
                    fields.entry("Publisher".into()).or_insert(content);
                }
                "citation_abstract" | "citation_abstract_html_url" => {
                    if name == "citation_abstract" {
                        fields.entry("Abstract".into()).or_insert(content);
                    }
                }
                "citation_pdf_url" => {
                    fields.entry("Pdf_Url".into()).or_insert(content);
                }
                "citation_isbn" => {
                    fields.entry("Isbn".into()).or_insert(content);
                }
                "citation_issn" => {
                    fields.entry("Issn".into()).or_insert(content);
                }

                // Dublin Core
                "dc.title" => {
                    fields.entry("Title".into()).or_insert(content);
                }
                "dc.creator" | "dc.contributor" => {
                    authors.push(content);
                }
                "dc.date" | "dc.issued" | "dc.date.issued" => {
                    let year = content.split(|c: char| c == '-' || c == '/' || c == ' ').next().unwrap_or(&content).to_string();
                    fields.entry("Year".into()).or_insert(year);
                }
                "dc.description" | "dc.description.abstract" => {
                    fields.entry("Abstract".into()).or_insert(content);
                }
                "dc.publisher" => {
                    fields.entry("Publisher".into()).or_insert(content);
                }
                "dc.identifier" => {
                    let doi = content.strip_prefix("doi:").or_else(|| content.strip_prefix("https://doi.org/")).unwrap_or(&content).trim().to_string();
                    if doi.starts_with("10.") {
                        fields.entry("Doi".into()).or_insert(doi);
                    } else {
                        fields.entry("Identifier".into()).or_insert(content);
                    }
                }
                "dc.source" => {
                    fields.entry("Journal".into()).or_insert(content);
                }

                // PRISM
                "prism.title" => {
                    fields.entry("Title".into()).or_insert(content);
                }
                "prism.creator" => {
                    authors.push(content);
                }
                "prism.publicationname" => {
                    fields.entry("Journal".into()).or_insert(content);
                }
                "prism.issn" => {
                    fields.entry("Issn".into()).or_insert(content);
                }
                "prism.volume" => {
                    fields.entry("Volume".into()).or_insert(content);
                }
                "prism.number" => {
                    fields.entry("Number".into()).or_insert(content);
                }
                "prism.startingpage" => {
                    first_page = content;
                }
                "prism.endingpage" => {
                    last_page = content;
                }
                "prism.publicationdate" | "prism.coverdate" => {
                    let year = content.split(|c: char| c == '-' || c == '/' || c == ' ').next().unwrap_or(&content).to_string();
                    fields.entry("Year".into()).or_insert(year);
                }
                "prism.doi" => {
                    let doi = content.strip_prefix("doi:").or_else(|| content.strip_prefix("https://doi.org/")).unwrap_or(&content).trim().to_string();
                    fields.entry("Doi".into()).or_insert(doi);
                }
                "prism.url" => {
                    fields.entry("Url".into()).or_insert(content);
                }
                _ => {}
            }
        }
    }

    // Combine pages if first_page or last_page exists
    if !first_page.is_empty() && !last_page.is_empty() {
        fields.insert("Pages".into(), format!("{first_page}--{last_page}"));
    } else if !first_page.is_empty() {
        fields.insert("Pages".into(), first_page);
    } else if !last_page.is_empty() {
        fields.insert("Pages".into(), last_page);
    }

    // 2. Scan JSON-LD <script type="application/ld+json">...</script>
    let mut json_ld_cursor = 0;
    while json_ld_cursor < html_len {
        let rest = &html[json_ld_cursor..];
        let Some(script_idx) = rest.find("<script") else {
            break;
        };
        let tag_start = json_ld_cursor + script_idx;
        let Some(tag_end_rel) = html[tag_start..].find('>') else {
            break;
        };
        let tag_end = tag_start + tag_end_rel;
        let tag_content = &html[tag_start..tag_end];

        let Some(close_idx_rel) = html[tag_end + 1..].find("</script>") else {
            break;
        };
        let script_body_start = tag_end + 1;
        let script_body_end = script_body_start + close_idx_rel;
        let body = &html[script_body_start..script_body_end];
        json_ld_cursor = script_body_end + "</script>".len();

        let lower_tag = tag_content.to_lowercase();
        if lower_tag.contains("application/ld+json") {
            let trimmed = body.trim();
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(trimmed) {
                parse_json_ld_value(&v, &mut fields, &mut authors);
            }
        }
    }

    if !authors.is_empty() && !fields.contains_key("Author") {
        fields.insert("Author".into(), authors.join(" and "));
    }

    if fields.is_empty() {
        Vec::new()
    } else {
        let entry_type = if fields.contains_key("Journal") {
            "article"
        } else if fields.contains_key("Booktitle") {
            "inproceedings"
        } else {
            "misc"
        };
        vec![item(fields, entry_type)]
    }
}

fn parse_json_ld_value(
    val: &serde_json::Value,
    fields: &mut HashMap<String, String>,
    authors: &mut Vec<String>,
) {
    match val {
        serde_json::Value::Object(map) => {
            if let Some(graph) = map.get("@graph").and_then(|g| g.as_array()) {
                for item in graph {
                    parse_json_ld_value(item, fields, authors);
                }
            }

            let type_str = map
                .get("@type")
                .and_then(|t| t.as_str())
                .unwrap_or("");

            // Process scholarly / article / book types or general objects with headline/name/author
            if type_str == "ScholarlyArticle"
                || type_str == "MedicalScholarlyArticle"
                || type_str == "Article"
                || type_str == "NewsArticle"
                || type_str == "TechArticle"
                || type_str == "BlogPosting"
                || type_str == "Book"
                || map.contains_key("headline")
                || map.contains_key("name")
                || map.contains_key("author")
            {
                if let Some(headline) = map.get("headline").and_then(|h| h.as_str()) {
                    fields.entry("Title".into()).or_insert(clean(headline));
                } else if let Some(name) = map.get("name").and_then(|n| n.as_str()) {
                    fields.entry("Title".into()).or_insert(clean(name));
                }

                if let Some(author_val) = map.get("author") {
                    extract_json_ld_authors(author_val, authors);
                }

                if let Some(date_published) = map.get("datePublished").and_then(|d| d.as_str()) {
                    let year = date_published.split(|c: char| c == '-' || c == '/' || c == ' ').next().unwrap_or(date_published);
                    fields.entry("Year".into()).or_insert(year.to_string());
                    fields.entry("Date".into()).or_insert(date_published.to_string());
                }

                if let Some(desc) = map.get("description").and_then(|d| d.as_str()) {
                    fields.entry("Abstract".into()).or_insert(clean(desc));
                }

                if let Some(publisher) = map.get("publisher") {
                    if let Some(pub_name) = publisher.get("name").and_then(|n| n.as_str()) {
                        fields.entry("Publisher".into()).or_insert(clean(pub_name));
                    } else if let Some(pub_str) = publisher.as_str() {
                        fields.entry("Publisher".into()).or_insert(clean(pub_str));
                    }
                }

                if let Some(is_part_of) = map.get("isPartOf") {
                    if let Some(jname) = is_part_of.get("name").and_then(|n| n.as_str()) {
                        fields.entry("Journal".into()).or_insert(clean(jname));
                    }
                }

                if let Some(pagination) = map.get("pagination").and_then(|p| p.as_str()) {
                    fields.entry("Pages".into()).or_insert(clean(pagination));
                }

                if let Some(volume) = map.get("volumeNumber").and_then(|v| v.as_str()) {
                    fields.entry("Volume".into()).or_insert(clean(volume));
                }

                if let Some(issue) = map.get("issueNumber").and_then(|i| i.as_str()) {
                    fields.entry("Number".into()).or_insert(clean(issue));
                }

                if let Some(identifier) = map.get("identifier") {
                    if let Some(id_str) = identifier.as_str() {
                        let doi = id_str.strip_prefix("doi:").or_else(|| id_str.strip_prefix("https://doi.org/")).unwrap_or(id_str).trim();
                        if doi.starts_with("10.") {
                            fields.entry("Doi".into()).or_insert(doi.to_string());
                        }
                    } else if let Some(id_arr) = identifier.as_array() {
                        for id_item in id_arr {
                            if let Some(val) = id_item.get("value").and_then(|v| v.as_str()) {
                                let doi = val.strip_prefix("doi:").or_else(|| val.strip_prefix("https://doi.org/")).unwrap_or(val).trim();
                                if doi.starts_with("10.") {
                                    fields.entry("Doi".into()).or_insert(doi.to_string());
                                }
                            }
                        }
                    }
                }
            }
        }
        serde_json::Value::Array(arr) => {
            for v in arr {
                parse_json_ld_value(v, fields, authors);
            }
        }
        _ => {}
    }
}

fn extract_json_ld_authors(val: &serde_json::Value, authors: &mut Vec<String>) {
    match val {
        serde_json::Value::Object(obj) => {
            if let Some(name) = obj.get("name").and_then(|n| n.as_str()) {
                authors.push(clean(name));
            } else if let Some(given) = obj.get("givenName").and_then(|g| g.as_str()) {
                let family = obj.get("familyName").and_then(|f| f.as_str()).unwrap_or("");
                let full = if family.is_empty() {
                    given.to_string()
                } else {
                    format!("{family}, {given}")
                };
                authors.push(clean(&full));
            }
        }
        serde_json::Value::Array(arr) => {
            for item in arr {
                extract_json_ld_authors(item, authors);
            }
        }
        serde_json::Value::String(s) => {
            authors.push(clean(s));
        }
        _ => {}
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tagged() {
        let x = parse_tagged(
            "TY  - JOUR\nTI  - Rust\nAU  - Doe, Jane\nDO  - 10/a\n",
            "ris",
        );
        assert_eq!(x[0].fields["Title"], "Rust");
    }

    #[test]
    fn xml() {
        assert_eq!(
            parse_xml("<dc:title>Hello</dc:title>", "dublin")[0].fields["Title"],
            "Hello"
        );
    }

    #[test]
    fn doi() {
        assert_eq!(parse_doi("https://doi.org/10/x")[0].fields["Doi"], "10/x");
    }

    #[test]
    fn test_extract_html_citation_meta() {
        let html = r#"
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="citation_title" content="Attention Is All You Need">
            <meta name="citation_author" content="Vaswani, Ashish">
            <meta name="citation_author" content="Shazeer, Noam">
            <meta name="citation_doi" content="10.48550/arXiv.1706.03762">
            <meta name="citation_date" content="2017/06/12">
            <meta name="citation_journal_title" content="Advances in Neural Information Processing Systems">
            <meta name="citation_volume" content="30">
            <meta name="citation_firstpage" content="5998">
            <meta name="citation_lastpage" content="6008">
            <meta name="citation_publisher" content="Curran Associates, Inc.">
            <meta name="citation_abstract" content="The dominant sequence transduction models are based on complex recurrent or convolutional neural networks.">
        </head>
        <body>
        </body>
        </html>
        "#;

        let items = extract_html_metadata(html);
        assert_eq!(items.len(), 1);
        let item = &items[0];
        assert_eq!(item.fields["Title"], "Attention Is All You Need");
        assert_eq!(item.fields["Author"], "Vaswani, Ashish and Shazeer, Noam");
        assert_eq!(item.fields["Doi"], "10.48550/arXiv.1706.03762");
        assert_eq!(item.fields["Year"], "2017");
        assert_eq!(item.fields["Journal"], "Advances in Neural Information Processing Systems");
        assert_eq!(item.fields["Volume"], "30");
        assert_eq!(item.fields["Pages"], "5998--6008");
        assert_eq!(item.fields["Publisher"], "Curran Associates, Inc.");
        assert!(item.fields["Abstract"].starts_with("The dominant sequence"));
    }

    #[test]
    fn test_extract_html_dublin_core_and_prism() {
        let html = r#"
        <html>
        <head>
            <meta name="DC.title" content="Quantum Computation &amp; Information">
            <meta name="DC.creator" content="Nielsen, Michael A.">
            <meta name="prism.doi" content="doi:10.1017/CBO9780511976667">
            <meta name="prism.publicationDate" content="2010-12-09">
            <meta name="prism.startingPage" content="1">
            <meta name="prism.endingPage" content="676">
        </head>
        </html>
        "#;

        let items = extract_html_metadata(html);
        assert_eq!(items.len(), 1);
        let item = &items[0];
        assert_eq!(item.fields["Title"], "Quantum Computation & Information");
        assert_eq!(item.fields["Author"], "Nielsen, Michael A.");
        assert_eq!(item.fields["Doi"], "10.1017/CBO9780511976667");
        assert_eq!(item.fields["Year"], "2010");
        assert_eq!(item.fields["Pages"], "1--676");
    }

    #[test]
    fn test_extract_html_json_ld() {
        let html = r#"
        <!DOCTYPE html>
        <html>
        <head>
            <script type="application/ld+json">
            {
                "@context": "https://schema.org",
                "@type": "ScholarlyArticle",
                "headline": "Deep Residual Learning for Image Recognition",
                "author": [
                    { "@type": "Person", "name": "Kaiming He" },
                    { "@type": "Person", "name": "Xiangyu Zhang" }
                ],
                "datePublished": "2016-06-27",
                "description": "Deeper neural networks are more difficult to train.",
                "publisher": {
                    "@type": "Organization",
                    "name": "IEEE"
                },
                "identifier": "10.1109/CVPR.2016.90"
            }
            </script>
        </head>
        </html>
        "#;

        let items = extract_html_metadata(html);
        assert_eq!(items.len(), 1);
        let item = &items[0];
        assert_eq!(item.fields["Title"], "Deep Residual Learning for Image Recognition");
        assert_eq!(item.fields["Author"], "Kaiming He and Xiangyu Zhang");
        assert_eq!(item.fields["Year"], "2016");
        assert_eq!(item.fields["Doi"], "10.1109/CVPR.2016.90");
        assert_eq!(item.fields["Publisher"], "IEEE");
        assert_eq!(item.fields["Abstract"], "Deeper neural networks are more difficult to train.");
    }
}
