//! Preserve the original operation error when rollback also needs attention.
use serde_json::{json, Value};

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("conflict: {entity} {id} changed (expected {expected}, actual {actual})")]
    Conflict { entity: String, id: String, expected: f64, actual: f64 },
    #[error("{0}")]
    Message(String),
    #[error("Database error: {0}")]
    Database(#[from] rusqlite::Error),
    #[error("Document encoding error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("Filesystem error: {0}")]
    Io(#[from] std::io::Error),
    #[error("{source}; recovery warnings: {}", .warnings.join(" | "))]
    Recovery {
        #[source]
        source: Box<Error>,
        warnings: Vec<String>,
    },
}

impl Error {
    pub(crate) fn nesting(reason: &str) -> Self {
        Self::Message(format!("NESTING_FORBIDDEN_RIGHT_CONTAINS_LEFT: {reason}"))
    }

    pub fn code(&self) -> &'static str {
        match self {
            Self::Conflict { .. } => "conflict",
            Self::Recovery { source, .. } => source.code(),
            _ => "runtime",
        }
    }

    /// Diagnostics from a failed operation, including preserved recovery paths.
    /// Successful post-commit cleanup is reported separately by status/doctor.
    pub fn recovery_warnings(&self) -> &[String] {
        match self {
            Self::Recovery { warnings, .. } => warnings,
            _ => &[],
        }
    }

    pub(crate) fn with_recovery_warnings(self, extra: Vec<String>) -> Self {
        if extra.is_empty() { return self; }
        match self {
            Self::Recovery { source, mut warnings } => {
                warnings.extend(extra);
                Self::Recovery { source, warnings }
            }
            source => Self::Recovery { source: Box::new(source), warnings: extra },
        }
    }

    pub fn details(&self) -> Value {
        match self {
            Self::Conflict { entity, id, expected, actual } => json!({
                "code": self.code(), "message": self.to_string(), "entity": entity,
                "id": id, "expectedUpdatedAt": expected, "actualUpdatedAt": actual,
            }),
            Self::Recovery { source, warnings } => {
                let mut details = source.details();
                details["message"] = json!(self.to_string());
                details["recoveryWarnings"] = json!(warnings);
                details
            }
            _ => json!({"code": self.code(), "message": self.to_string()}),
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;
