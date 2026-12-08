pub mod medline;
pub mod pubmed_xml;
pub mod refer;
pub mod ris;
pub mod web;

use super::parser::types::BibItemPayload;

/// Parses a RIS format string into a list of `BibItemPayload`.
pub fn parse_ris(input: &str) -> Vec<BibItemPayload> {
    ris::parse_ris(input)
}

/// Parses a Refer / EndNote format string into a list of `BibItemPayload`.
pub fn parse_refer(input: &str) -> Vec<BibItemPayload> {
    refer::parse_refer(input)
}

/// Parses a Medline/PubMed tagged format string into a list of `BibItemPayload`.
pub fn parse_medline(input: &str) -> Vec<BibItemPayload> {
    medline::parse_medline(input)
}

/// Parses a PubMed XML format string into a list of `BibItemPayload`.
pub fn parse_pubmed_xml(xml: &str) -> Vec<BibItemPayload> {
    pubmed_xml::parse_pubmed_xml(xml)
}

/// Parses tagged records.
pub fn parse_tagged(input: &str, format: &str) -> Vec<BibItemPayload> { web::parse_tagged(input, format) }
pub fn parse_xml(input: &str, format: &str) -> Vec<BibItemPayload> { web::parse_xml(input, format) }
pub fn parse_doi(input: &str) -> Vec<BibItemPayload> { web::parse_doi(input) }
pub fn extract_html_metadata(html: &str) -> Vec<BibItemPayload> { web::extract_html_metadata(html) }

