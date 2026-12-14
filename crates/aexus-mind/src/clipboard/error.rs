use std::fmt;

/// Stable graph identity failures during XMind archive preparation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ClipboardError {
    AmbiguousIdentity { kind: &'static str, id: String },
}

impl fmt::Display for ClipboardError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::AmbiguousIdentity { kind, id } => {
                write!(f, "ambiguous archive {kind} identity {id}")
            }
        }
    }
}

impl std::error::Error for ClipboardError {}
