use serde::{Deserialize, Serialize};

pub(super) const SAMPLE_RATE: u32 = 16_000;
pub(super) const MAX_DURATION_SECONDS: u32 = 900;
pub(super) const MAX_AUDIO_BYTES: u64 = SAMPLE_RATE as u64 * 2 * MAX_DURATION_SECONDS as u64 + 44;
pub(super) const CHUNK_BYTES: usize = 65_536;
pub(super) const MAX_JOBS: usize = 4;
pub(super) const UPLOAD_IDLE_SECONDS: u64 = 300;

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(crate) struct SpeechTarget {
    pub(crate) note_id: String,
    pub(crate) segment_id: String,
    pub(crate) attachment_id: String,
}

impl SpeechTarget {
    pub(super) fn validate(&self) -> Result<(), SpeechError> {
        for id in [&self.note_id, &self.segment_id, &self.attachment_id] {
            uuid::Uuid::parse_str(id).map_err(|_| SpeechError::new(
                "invalidTarget", "Speech requires a saved note, audio segment, and attachment.",
            ))?;
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SpeechError {
    pub(crate) code: &'static str,
    pub(crate) message: String,
}

impl SpeechError {
    pub(super) fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self { code, message: message.into() }
    }

    pub(super) fn cancelled() -> Self {
        Self::new("cancelled", "The transcription was cancelled.")
    }

    pub(super) fn io(error: impl std::fmt::Display) -> Self {
        Self::new("stagingFailed", format!("The transcription audio could not be staged: {error}"))
    }
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SpeechCapabilities {
    pub(crate) session_generation: String,
    pub(crate) backend: &'static str,
    pub(crate) supported: bool,
    pub(crate) available: bool,
    pub(crate) authorization: &'static str,
    pub(crate) can_request_authorization: bool,
    pub(crate) availability: &'static str,
    pub(crate) locale: Option<String>,
    pub(crate) locales: Vec<String>,
    pub(crate) on_device_available: Option<bool>,
    pub(crate) network_policy: &'static str,
    /// Direct file submissions bypass the PCM transport and its duration/size limits.
    pub(crate) saved_file_formats: &'static [&'static str],
    pub(crate) input_format: &'static str,
    pub(crate) max_duration_seconds: u32,
    pub(crate) max_audio_bytes: u64,
    pub(crate) chunk_bytes: usize,
    pub(crate) max_concurrent_jobs: usize,
    pub(crate) upload_idle_seconds: u64,
}

impl SpeechCapabilities {
    pub(super) fn new(backend: &'static str) -> Self {
        Self {
            session_generation: String::new(),
            backend,
            supported: backend != "unavailable",
            available: false,
            authorization: "unavailable",
            can_request_authorization: false,
            availability: "unavailable",
            locale: None,
            locales: Vec::new(),
            on_device_available: None,
            network_policy: "unavailable",
            saved_file_formats: &[],
            input_format: "wavPcm16Mono16000",
            max_duration_seconds: MAX_DURATION_SECONDS,
            max_audio_bytes: MAX_AUDIO_BYTES,
            chunk_bytes: CHUNK_BYTES,
            max_concurrent_jobs: MAX_JOBS,
            upload_idle_seconds: UPLOAD_IDLE_SECONDS,
        }
    }
}

pub(super) struct UploadRequest {
    pub(super) target: SpeechTarget,
    pub(super) total_bytes: Option<u64>,
    pub(super) locale: Option<String>,
    pub(super) session_generation: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SpeechUpload {
    pub(crate) job_id: String,
    pub(crate) chunk_bytes: usize,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SpeechAppend {
    pub(crate) accepted_bytes: u64,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SpeechUpdate {
    pub(super) job_id: String,
    pub(super) target: SpeechTarget,
    pub(super) seq: u64,
    pub(super) phase: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) code: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) message: Option<String>,
}

pub(super) fn normalize_locale(locale: Option<String>) -> Result<Option<String>, SpeechError> {
    match locale {
        None => Ok(None),
        Some(locale) if !locale.is_empty() && locale.len() <= 64
            && locale.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_') =>
        {
            Ok(Some(locale.replace('_', "-")))
        }
        Some(_) => Err(SpeechError::new("unsupportedLocale", "The speech locale is invalid.")),
    }
}
