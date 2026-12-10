use std::sync::{atomic::{AtomicBool, AtomicUsize, Ordering}, Arc, Mutex};

use tauri::{AppHandle, Emitter, Manager};

use crate::routing::Store;
use super::{
    contracts::{SpeechError, SpeechTarget, SpeechUpdate, MAX_JOBS},
    target::{self, AttachmentIdentity},
    upload::Upload,
};

/// Reserve capacity before probing a container. Cancelled workers keep their
/// slot until they release the decoder, temporary files and platform session.
pub(super) struct Slot(Arc<AtomicUsize>);

impl Slot {
    pub(super) fn reserve(active: &Arc<AtomicUsize>) -> Result<Self, SpeechError> {
        active.try_update(Ordering::AcqRel, Ordering::Acquire, |count| {
            (count < MAX_JOBS).then_some(count + 1)
        }).map_err(|_| SpeechError::new("busy", "Too many transcription tasks are active."))?;
        Ok(Self(Arc::clone(active)))
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Default)]
struct Emission {
    sequence: u64,
    terminal: bool,
}

pub(super) struct Job {
    pub(super) id: String,
    pub(super) target: SpeechTarget,
    pub(super) owner: String,
    pub(super) locale: Option<String>,
    pub(super) identity: AttachmentIdentity,
    pub(super) upload: Mutex<Option<Upload>>,
    pub(super) app: AppHandle,
    cancelled: AtomicBool,
    emission: Mutex<Emission>,
    _slot: Slot,
}

impl Job {
    pub(super) fn new(
        app: AppHandle, owner: String, target: SpeechTarget, locale: Option<String>,
        identity: AttachmentIdentity, upload: Upload, slot: Slot,
    ) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(), target, owner, locale, identity,
            upload: Mutex::new(Some(upload)), app,
            cancelled: AtomicBool::new(false), emission: Mutex::new(Emission::default()),
            _slot: slot,
        }
    }

    pub(super) fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }

    pub(super) fn cancel(&self, code: &'static str, message: &str) {
        // Serializes cancellation with delivery; no subsequent text may be emitted.
        self.cancelled.store(true, Ordering::Release);
        let _ = self.emit("cancelled", None, Some(SpeechError::new(code, message)));
        if let Ok(mut upload) = self.upload.lock() {
            upload.take();
        }
    }

    pub(super) fn emit(
        &self, phase: &'static str, text: Option<String>, error: Option<SpeechError>,
    ) -> Result<(), SpeechError> {
        let mut emission = self.emission.lock().map_err(|_| unavailable())?;
        if emission.terminal {
            return Err(SpeechError::cancelled());
        }
        if text.is_some() && self.is_cancelled() {
            return Err(SpeechError::cancelled());
        }
        emission.sequence += 1;
        let update = SpeechUpdate {
            job_id: self.id.clone(), target: self.target.clone(), seq: emission.sequence,
            phase, text, code: error.as_ref().map(|error| error.code),
            message: error.map(|error| error.message),
        };
        emission.terminal = phase != "partial";
        self.app.emit_to(self.owner.as_str(), "aexus://speech-update", update)
            .map_err(|_| SpeechError::new("windowUnavailable", "The audio editor is no longer available."))
    }
}

#[derive(Clone)]
pub(super) struct Worker {
    pub(super) job: Arc<Job>,
    pub(super) store: Store,
}

impl Worker {
    pub(super) fn check(&self) -> Result<(), SpeechError> {
        if self.job.is_cancelled() || self.job.app.get_webview_window(&self.job.owner).is_none() {
            return Err(SpeechError::cancelled());
        }
        Ok(())
    }

    /// Use before recognition and after staging. No lock survives the call.
    pub(super) fn revalidate(&self) -> Result<(), SpeechError> {
        self.check()?;
        let mut store = self.store.0.lock().map_err(|_| unavailable())?;
        self.validate_target(&mut store)
    }

    fn validate_target(&self, store: &mut aexus_note_core::AexusStore) -> Result<(), SpeechError> {
        let identity = target::validate(store, &self.job.target)?;
        if identity != self.job.identity {
            return Err(SpeechError::new("targetUnavailable", "The audio attachment changed during transcription."));
        }
        self.check()
    }

    pub(super) fn text(&self, text: String, final_result: bool) -> Result<(), SpeechError> {
        self.check()?;
        // Bound payloads even if a third-party platform engine misbehaves.
        if text.len() > 512 * 1024 {
            return Err(SpeechError::new("resultTooLarge", "The speech result exceeds the text limit."));
        }
        let mut store = self.store.0.lock().map_err(|_| unavailable())?;
        self.validate_target(&mut store)?;
        // Keep the authorization mutex until the event is queued. Lock/delete cannot
        // interleave between this projection check and publication of the text.
        self.job.emit(if final_result { "final" } else { "partial" }, Some(text), None)
    }

    pub(super) fn finish(&self, result: Result<String, SpeechError>) {
        let result = result.and_then(|text| self.text(text, true));
        if let Err(error) = result {
            let cancelled = self.job.is_cancelled()
                || matches!(error.code, "cancelled" | "targetUnavailable" | "windowUnavailable");
            let _ = self.job.emit(if cancelled { "cancelled" } else { "error" }, None, Some(error));
        }
    }
}

pub(super) fn unavailable() -> SpeechError {
    SpeechError::new("serviceUnavailable", "The transcription service is unavailable after a failed operation.")
}
