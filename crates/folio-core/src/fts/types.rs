use serde::{Deserialize, Serialize};

/// Represents a single search result match from the FTS engine.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct FtsHit {
    pub identifier: String,
    pub path: String,
    pub title: String,
    pub score: f64,
    pub snippet: String,
}
