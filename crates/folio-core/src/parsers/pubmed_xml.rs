use std::collections::HashMap;
use quick_xml::events::Event;
use quick_xml::reader::Reader;
use crate::parser::types::BibItemPayload;

pub fn parse_pubmed_xml(xml: &str) -> Vec<BibItemPayload> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(true);

    let mut items = Vec::new();
    let mut buf = Vec::new();

    let mut in_article = false;
    let mut in_author = false;
    let mut in_journal = false;
    let mut in_pubdate = false;
    let mut tag_stack: Vec<String> = Vec::new();

    let mut current_pmid = String::new();
    let mut current_title = String::new();
    let mut current_journal = String::new();
    let mut current_volume = String::new();
    let mut current_issue = String::new();
    let mut current_pages = String::new();
    let mut current_year = String::new();
    let mut current_month = String::new();
    let mut current_doi = String::new();
    let mut current_abstract = String::new();

    let mut authors: Vec<String> = Vec::new();
    let mut cur_last_name = String::new();
    let mut cur_fore_name = String::new();

    let mut current_id_type = String::new();

    let flush_article = |items: &mut Vec<BibItemPayload>,
                         pmid: &mut String,
                         title: &mut String,
                         journal: &mut String,
                         volume: &mut String,
                         issue: &mut String,
                         pages: &mut String,
                         year: &mut String,
                         month: &mut String,
                         doi: &mut String,
                         abstract_text: &mut String,
                         authors: &mut Vec<String>| {
        if pmid.is_empty() && title.is_empty() {
            return;
        }

        let mut fields = HashMap::new();
        if !pmid.is_empty() {
            fields.insert("Pmid".to_string(), std::mem::take(pmid));
        }
        if !title.is_empty() {
            fields.insert("Title".to_string(), std::mem::take(title));
        }
        if !journal.is_empty() {
            fields.insert("Journal".to_string(), std::mem::take(journal));
        }
        if !volume.is_empty() {
            fields.insert("Volume".to_string(), std::mem::take(volume));
        }
        if !issue.is_empty() {
            fields.insert("Number".to_string(), std::mem::take(issue));
        }
        if !pages.is_empty() {
            fields.insert("Pages".to_string(), std::mem::take(pages).replace('-', "--").replace("----", "--"));
        }
        if !year.is_empty() {
            fields.insert("Year".to_string(), std::mem::take(year));
        }
        if !month.is_empty() {
            fields.insert("Month".to_string(), std::mem::take(month));
        }
        if !doi.is_empty() {
            fields.insert("Doi".to_string(), std::mem::take(doi));
        }
        if !abstract_text.is_empty() {
            fields.insert("Abstract".to_string(), std::mem::take(abstract_text));
        }
        if !authors.is_empty() {
            fields.insert("Author".to_string(), authors.join(" and "));
        }

        let first_author = authors.first().map(|a| {
            a.split(',').next().unwrap_or(a).trim().replace(' ', "")
        }).unwrap_or_else(|| "PubMed".to_string());
        let yr = fields.get("Year").cloned().unwrap_or_default();
        let cite_key = format!("{first_author}:{yr}");

        items.push(BibItemPayload::new(
            "article".to_string(),
            cite_key,
            fields,
            HashMap::new(),
        ));

        authors.clear();
    };

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(ref e)) => {
                let name = String::from_utf8_lossy(e.name().as_ref()).to_string();
                if name == "PubmedArticle" || name == "PubmedBookArticle" {
                    in_article = true;
                } else if name == "Author" {
                    in_author = true;
                    cur_last_name.clear();
                    cur_fore_name.clear();
                } else if name == "Journal" {
                    in_journal = true;
                } else if name == "PubDate" {
                    in_pubdate = true;
                } else if name == "ArticleId" {
                    current_id_type.clear();
                    for attr in e.attributes().flatten() {
                        if attr.key.as_ref() == b"IdType" {
                            current_id_type = String::from_utf8_lossy(&attr.value).to_string();
                        }
                    }
                }
                tag_stack.push(name);
            }
            Ok(Event::End(ref e)) => {
                let name = String::from_utf8_lossy(e.name().as_ref()).to_string();
                if name == "PubmedArticle" || name == "PubmedBookArticle" {
                    flush_article(
                        &mut items,
                        &mut current_pmid,
                        &mut current_title,
                        &mut current_journal,
                        &mut current_volume,
                        &mut current_issue,
                        &mut current_pages,
                        &mut current_year,
                        &mut current_month,
                        &mut current_doi,
                        &mut current_abstract,
                        &mut authors,
                    );
                    in_article = false;
                } else if name == "Author" {
                    if !cur_last_name.is_empty() {
                        if !cur_fore_name.is_empty() {
                            authors.push(format!("{cur_last_name}, {cur_fore_name}"));
                        } else {
                            authors.push(cur_last_name.clone());
                        }
                    }
                    in_author = false;
                } else if name == "Journal" {
                    in_journal = false;
                } else if name == "PubDate" {
                    in_pubdate = false;
                }
                tag_stack.pop();
            }
            Ok(Event::Text(ref e)) => {
                let text = String::from_utf8_lossy(e.as_ref()).to_string();
                if let Some(parent_tag) = tag_stack.last() {
                    match parent_tag.as_str() {
                        "PMID" => {
                            if current_pmid.is_empty() {
                                current_pmid = text;
                            }
                        }
                        "ArticleTitle" => {
                            current_title.push_str(&text);
                        }
                        "Title" if in_journal => {
                            current_journal = text;
                        }
                        "Volume" => {
                            current_volume = text;
                        }
                        "Issue" => {
                            current_issue = text;
                        }
                        "MedlinePgn" => {
                            current_pages = text;
                        }
                        "Year" => {
                            current_year = text;
                        }
                        "Month" if in_pubdate => {
                            current_month = text;
                        }
                        "LastName" if in_author => {
                            cur_last_name = text;
                        }
                        "ForeName" if in_author => {
                            cur_fore_name = text;
                        }
                        "AbstractText" => {
                            if !current_abstract.is_empty() {
                                current_abstract.push(' ');
                            }
                            current_abstract.push_str(&text);
                        }
                        "ArticleId" if current_id_type == "doi" => {
                            current_doi = text;
                        }
                        _ => {}
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
        buf.clear();
    }

    if in_article {
        flush_article(
            &mut items,
            &mut current_pmid,
            &mut current_title,
            &mut current_journal,
            &mut current_volume,
            &mut current_issue,
            &mut current_pages,
            &mut current_year,
            &mut current_month,
            &mut current_doi,
            &mut current_abstract,
            &mut authors,
        );
    }

    items
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_pubmed_xml() {
        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE PubmedArticleSet PUBLIC "-//NLM//DTD PubMedArticle, 1st January 2024//EN" "https://dtd.nlm.nih.gov/ncbi/pubmed/out/pubmed_240101.dtd">
<PubmedArticleSet>
  <PubmedArticle>
    <MedlineCitation Status="MEDLINE">
      <PMID>35000000</PMID>
      <Article PubModel="Print">
        <Journal>
          <Title>Nature</Title>
          <JournalIssue CitedMedium="Internet">
            <Volume>601</Volume>
            <Issue>7891</Issue>
            <PubDate>
              <Year>2022</Year>
              <Month>Jan</Month>
            </PubDate>
          </JournalIssue>
        </Journal>
        <ArticleTitle>Structure of the RNA polymerase complex</ArticleTitle>
        <Pagination>
          <MedlinePgn>100-110</MedlinePgn>
        </Pagination>
        <Abstract>
          <AbstractText>We present cryo-EM structures of RNA polymerase.</AbstractText>
        </Abstract>
        <AuthorList CompleteYN="Y">
          <Author ValidYN="Y">
            <LastName>Watson</LastName>
            <ForeName>James D</ForeName>
            <Initials>JD</Initials>
          </Author>
          <Author ValidYN="Y">
            <LastName>Crick</LastName>
            <ForeName>Francis</ForeName>
            <Initials>F</Initials>
          </Author>
        </AuthorList>
      </Article>
    </MedlineCitation>
    <PubmedData>
      <ArticleIdList>
        <ArticleId IdType="pubmed">35000000</ArticleId>
        <ArticleId IdType="doi">10.1038/s41586-021-00000-0</ArticleId>
      </ArticleIdList>
    </PubmedData>
  </PubmedArticle>
</PubmedArticleSet>
"#;
        let items = parse_pubmed_xml(xml);
        assert_eq!(items.len(), 1);
        let it = &items[0];
        assert_eq!(it.fields.get("Pmid").unwrap(), "35000000");
        assert_eq!(it.fields.get("Title").unwrap(), "Structure of the RNA polymerase complex");
        assert_eq!(it.fields.get("Journal").unwrap(), "Nature");
        assert_eq!(it.fields.get("Year").unwrap(), "2022");
        assert_eq!(it.fields.get("Month").unwrap(), "Jan");
        assert_eq!(it.fields.get("Volume").unwrap(), "601");
        assert_eq!(it.fields.get("Number").unwrap(), "7891");
        assert_eq!(it.fields.get("Pages").unwrap(), "100--110");
        assert_eq!(it.fields.get("Author").unwrap(), "Watson, James D and Crick, Francis");
        assert_eq!(it.fields.get("Doi").unwrap(), "10.1038/s41586-021-00000-0");
        assert_eq!(it.fields.get("Abstract").unwrap(), "We present cryo-EM structures of RNA polymerase.");
    }
}
