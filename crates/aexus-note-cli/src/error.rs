use serde_json::{json, Value};
use std::fmt;

#[derive(Debug)]
pub struct CliError {
    pub code: &'static str,
    pub message: String,
    pub exit_code: u8,
    pub details: Option<Value>,
}

impl CliError {
    pub fn usage(message: impl Into<String>) -> Self {
        Self { code: "usage_error", message: message.into(), exit_code: 2, details: None }
    }

    pub fn runtime(message: impl Into<String>) -> Self {
        Self { code: "runtime_error", message: message.into(), exit_code: 1, details: None }
    }

    pub fn not_found(message: impl Into<String>) -> Self {
        Self { code: "not_found", message: message.into(), exit_code: 3, details: None }
    }

    pub fn locked(message: impl Into<String>) -> Self {
        Self { code: "note_locked", message: message.into(), exit_code: 2, details: None }
    }

    pub fn core(error: aexus_note_core::Error) -> Self {
        // Recovery paths may contain words such as "not found" or "password".
        // Classify from typed metadata before any ordinary Message heuristics.
        let conflict = error.code() == "conflict";
        if conflict || !error.recovery_warnings().is_empty() {
            return Self {
                code: if conflict { "conflict" } else { "runtime_error" },
                message: error.to_string(),
                exit_code: 1,
                details: Some(error.details()),
            };
        }
        match error {
            aexus_note_core::Error::Message(message) => Self::backend(message),
            error => Self::runtime(error.to_string()),
        }
    }

    pub fn backend(error: impl fmt::Display) -> Self {
        let message = error.to_string();
        let lower = message.to_lowercase();
        if lower.contains("not found") || lower.contains("not_found") || lower.contains("does not exist") {
            Self::not_found(message)
        } else if lower.contains("note_locked") || lower.contains("note is locked")
            || lower.contains("locked note") || lower.contains("note remains locked") {
            Self::locked(message)
        } else if lower.starts_with("invalid") || lower.starts_with("unsupported")
            || lower.starts_with("unknown operation") || lower.starts_with("unknown ")
            || lower.contains("password") || lower.contains("cycle")
            || lower.contains("required") || lower.starts_with("cannot ")
            || lower.contains("must be") || lower.contains("missing ")
        {
            Self::usage(message)
        } else {
            Self::runtime(message)
        }
    }

    pub fn envelope(&self) -> Value {
        json!({"ok":false,"data":null,"error":{"code":self.code,"message":self.message,"details":self.details}})
    }
}

impl fmt::Display for CliError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "error [{}]: {}", self.code, self.message)
    }
}

impl std::error::Error for CliError {}

pub type Result<T> = std::result::Result<T, CliError>;

#[cfg(test)]
mod tests {
    use super::CliError;
    use serde_json::json;

    #[test]
    fn core_conflict_keeps_the_rpc_precondition_details() {
        let error = CliError::core(aexus_note_core::Error::Conflict {
            entity:"note".into(), id:"ABC".into(), expected:12.5, actual:13.0,
        });
        assert_eq!(error.exit_code,1);
        let envelope = error.envelope();
        assert_eq!(envelope["ok"],false);
        assert!(envelope["data"].is_null());
        assert_eq!(envelope["error"]["code"],"conflict");
        let details = &envelope["error"]["details"];
        assert_eq!(details["entity"],"note");
        assert_eq!(details["id"],"ABC");
        assert_eq!(details["expectedUpdatedAt"],json!(12.5));
        assert_eq!(details["actualUpdatedAt"],json!(13.0));
        assert_eq!(details["message"],envelope["error"]["message"]);
    }

    #[test]
    fn rollback_warnings_do_not_replace_conflict_preconditions() {
        use aexus_note_core::Error;
        let warning = "kept copy: /recovery/not found/snapshot";
        let wrapped = Error::Recovery {
            source: Box::new(Error::Conflict {
                entity: "canvas".into(), id: "ABC".into(), expected: 12.5, actual: 13.0,
            }),
            warnings: vec![warning.into()],
        };
        let original = wrapped.details();
        let error = CliError::core(wrapped);
        assert_eq!(error.exit_code, 1);
        assert_eq!(error.code, "conflict");
        assert!(error.message.contains(warning));
        assert_eq!(error.envelope()["error"]["details"], original);
        assert_eq!(original["entity"], "canvas");
        assert_eq!(original["id"], "ABC");
        assert_eq!(original["expectedUpdatedAt"], 12.5);
        assert_eq!(original["actualUpdatedAt"], 13.0);
        assert_eq!(original["recoveryWarnings"], json!([warning]));
    }

    #[test]
    fn recovery_paths_are_not_parsed_as_usage_lock_or_lookup_errors() {
        use aexus_note_core::Error;
        let warning = "restore failed: /not found/locked note/password";
        let error = CliError::core(Error::Recovery {
            source: Box::new(Error::Message("write failed".into())),
            warnings: vec![warning.into()],
        });
        assert_eq!(error.exit_code, 1);
        assert_eq!(error.code, "runtime_error");
        assert!(error.to_string().contains(warning));
        let details = error.details.expect("recovery context");
        assert_eq!(details["code"], "runtime");
        assert_eq!(details["recoveryWarnings"], json!([warning]));
        assert_eq!(details["message"], error.message);
    }
}
