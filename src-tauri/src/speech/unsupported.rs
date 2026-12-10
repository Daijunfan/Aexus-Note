use std::path::Path;
use super::{contracts::{SpeechCapabilities, SpeechError}, job::Worker};

pub(super) fn capabilities(_locale: Option<&str>) -> Result<SpeechCapabilities, SpeechError> {
    Ok(SpeechCapabilities::new("unavailable"))
}

pub(super) fn transcribe(
    _worker: &Worker, _path: &Path, _duration: f64, _locale: Option<&str>,
) -> Result<String, SpeechError> {
    Err(SpeechError::new("unavailable", "Saved-file speech recognition is unavailable on this platform."))
}
