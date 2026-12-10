//! Native regional formatting and string comparison for CLI text.
#[cfg(target_os = "macos")]
pub(crate) mod macos;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
use macos::Matcher;
#[cfg(windows)]
use windows::Matcher;

pub(crate) enum Mode {
    Standard,
    CaseInsensitive,
}

/// Retain one native search key for the command. Only fall back to the
/// previous lowercase comparison if the platform cannot perform a search.
pub(crate) struct Query {
    fallback: String,
    #[cfg(any(target_os = "macos", windows))]
    matcher: Option<Matcher>,
}

impl Query {
    pub(crate) fn new(text: &str, mode: Mode) -> Self {
        let needle = text.trim();
        #[cfg(not(any(target_os = "macos", windows)))]
        let _ = mode;
        Self {
            fallback: needle.to_lowercase(),
            #[cfg(any(target_os = "macos", windows))]
            matcher: if needle.is_empty() { None } else { Matcher::new(needle, mode) },
        }
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.fallback.is_empty()
    }

    pub(crate) fn contains(&self, value: &str) -> bool {
        if self.is_empty() || value.is_empty() {
            return self.is_empty();
        }
        #[cfg(any(target_os = "macos", windows))]
        if let Some(found) = self.matcher.as_ref().and_then(|matcher| matcher.contains(value)) {
            return found;
        }
        value.to_lowercase().contains(&self.fallback)
    }
}
