use std::{
    collections::HashMap,
    sync::{atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering}, Arc, Mutex},
    time::Duration,
};

use base64::{engine::general_purpose::STANDARD, Engine};
use tauri::AppHandle;

use crate::routing::Store;
use super::{
    contracts::{SpeechAppend, SpeechError, SpeechUpload, UploadRequest, CHUNK_BYTES},
    job::{unavailable, Job, Slot, Worker},
    target, upload::Upload,
};

#[derive(Default)]
struct Inner {
    jobs: Mutex<HashMap<String, Arc<Job>>>,
    active: Arc<AtomicUsize>,
    generation: AtomicU64,
    reaper_started: AtomicBool,
}

/// Only Rust state crosses threads. Native Speech/SAPI objects live on their own worker.
#[derive(Clone, Default)]
pub(crate) struct SpeechState(Arc<Inner>);

impl SpeechState {
    pub(super) fn generation(&self) -> String {
        self.0.generation.load(Ordering::Acquire).to_string()
    }

    pub(crate) fn cancel_all(&self) {
        self.0.generation.fetch_add(1, Ordering::AcqRel);
        let jobs = self.0.jobs.lock().map(|mut jobs| jobs.drain().map(|(_, job)| job).collect::<Vec<_>>())
            .unwrap_or_default();
        for job in jobs {
            job.cancel("cancelled", "The workspace session changed.");
        }
    }

    pub(crate) fn cancel_window(&self, label: &str) {
        self.cancel_matching(|job| job.owner == label, "The audio editor closed.");
    }

    /// Invoke after the mutation releases its Store mutex.
    pub(crate) fn cancel_invalid(&self, store: &Store) {
        let jobs = self.0.jobs.lock().map(|jobs| jobs.values().cloned().collect::<Vec<_>>())
            .unwrap_or_default();
        for job in jobs {
            let valid = store.0.lock().ok().is_some_and(|mut core| {
                target::validate(&mut core, &job.target).is_ok_and(|identity| identity == job.identity)
            });
            if !valid {
                self.remove(&job.id);
                job.cancel("targetUnavailable", "The saved audio is no longer available in this note session.");
            }
        }
    }

    fn cancel_matching(&self, matches: impl Fn(&Job) -> bool, reason: &str) {
        let mut cancelled = Vec::new();
        if let Ok(mut jobs) = self.0.jobs.lock() {
            jobs.retain(|_, job| {
                if matches(job) { cancelled.push(job.clone()); false } else { true }
            });
        }
        for job in cancelled {
            job.cancel("cancelled", reason);
        }
    }

    fn remove(&self, id: &str) {
        if let Ok(mut jobs) = self.0.jobs.lock() {
            jobs.remove(id);
        }
    }

    fn owned(&self, owner: &str, id: &str) -> Result<Arc<Job>, SpeechError> {
        self.0.jobs.lock().map_err(|_| unavailable())?.get(id)
            .filter(|job| job.owner == owner).cloned()
            .ok_or_else(|| SpeechError::new("jobUnavailable", "The transcription task is no longer available."))
    }

    fn start_reaper(&self) -> Result<(), SpeechError> {
        if self.0.reaper_started.swap(true, Ordering::AcqRel) {
            return Ok(());
        }
        let weak = Arc::downgrade(&self.0);
        let spawned = std::thread::Builder::new().name("aexus-speech-cleanup".into()).spawn(move || loop {
            std::thread::sleep(Duration::from_secs(15));
            let Some(inner) = weak.upgrade() else { break };
            let state = Self(inner);
            state.cancel_matching(|job| {
                job.upload.lock().ok().is_some_and(|upload| {
                    upload.as_ref().is_some_and(Upload::expired)
                })
            }, "The audio upload expired.");
        });
        if let Err(error) = spawned {
            self.0.reaper_started.store(false, Ordering::Release);
            return Err(SpeechError::io(error));
        }
        Ok(())
    }

    pub(super) fn begin(
        &self, app: &AppHandle, store: &Store, owner: String, request: UploadRequest,
    ) -> Result<SpeechUpload, SpeechError> {
        let UploadRequest { target, total_bytes, locale, session_generation } = request;
        target.validate()?;
        let generation = session_generation.parse::<u64>().map_err(|_| SpeechError::new(
            "sessionChanged", "The transcription session is no longer current.",
        ))?;
        if generation != self.0.generation.load(Ordering::Acquire) {
            return Err(SpeechError::new("sessionChanged", "The workspace changed while preparing the audio."));
        }
        self.start_reaper()?;
        let slot = Slot::reserve(&self.0.active)?;
        let identity = {
            let mut core = store.0.lock().map_err(|_| unavailable())?;
            target::validate(&mut core, &target)?
        };
        // Probe with neither the Store nor the job registry locked. cancel_all
        // may run under Store and invalidate this generation while we probe.
        let upload = Upload::new(total_bytes, &identity)?;
        let job = Arc::new(Job::new(app.clone(), owner, target, locale, identity, upload, slot));
        let mut jobs = self.0.jobs.lock().map_err(|_| unavailable())?;
        super::interactive_allowed(app)?;
        if generation != self.0.generation.load(Ordering::Acquire) {
            return Err(SpeechError::cancelled());
        }
        let result = SpeechUpload { job_id: job.id.clone(), chunk_bytes: CHUNK_BYTES };
        jobs.insert(job.id.clone(), job);
        Ok(result)
    }

    pub(super) fn append(
        &self, owner: &str, id: &str, offset: u64, encoded: &str,
    ) -> Result<SpeechAppend, SpeechError> {
        if encoded.len() > CHUNK_BYTES.div_ceil(3) * 4 {
            return Err(SpeechError::new("invalidChunk", "The audio upload chunk is too large."));
        }
        let bytes = STANDARD.decode(encoded).map_err(|_| SpeechError::new(
            "invalidChunk", "The audio upload chunk is not valid Base64.",
        ))?;
        if bytes.is_empty() || bytes.len() > CHUNK_BYTES {
            return Err(SpeechError::new("invalidChunk", "The audio upload chunk length is invalid."));
        }
        let job = self.owned(owner, id)?;
        let mut slot = job.upload.lock().map_err(|_| unavailable())?;
        if job.is_cancelled() { return Err(SpeechError::cancelled()); }
        let upload = slot.as_mut().ok_or_else(|| SpeechError::new("alreadyStarted", "The transcription has already started."))?;
        upload.append(offset, &bytes)
    }

    pub(super) fn start(&self, store: Store, owner: &str, id: &str) -> Result<(), SpeechError> {
        let job = self.owned(owner, id)?;
        let prepared = (|| {
            super::interactive_allowed(&job.app)?;
            let mut slot = job.upload.lock().map_err(|_| unavailable())?;
            if job.is_cancelled() { return Err(SpeechError::cancelled()); }
            Upload::prepare(&mut slot)
        })();
        let audio = match prepared {
            Ok(prepared) => prepared,
            Err(error) => {
                // Incomplete input may still be appended; duplicate start must not cancel a running job.
                if !matches!(error.code, "incompleteUpload" | "alreadyStarted") {
                    self.remove(id);
                    job.cancel(error.code, &error.message);
                }
                return Err(error);
            }
        };
        let worker = Worker { job: job.clone(), store };
        // Validate again after the potentially long frontend decode/upload.
        if let Err(error) = worker.revalidate() {
            self.remove(id);
            job.cancel(error.code, &error.message);
            return Err(error);
        }
        let state = self.clone();
        let spawned = std::thread::Builder::new().name("aexus-file-speech".into()).spawn(move || {
            let result = audio.transcribe(&worker);
            worker.finish(result);
            state.remove(&worker.job.id);
        });
        if let Err(error) = spawned {
            self.remove(id);
            let error = SpeechError::io(error);
            job.cancel(error.code, &error.message);
            return Err(error);
        }
        Ok(())
    }

    pub(super) fn cancel(&self, owner: &str, id: &str) -> Result<(), SpeechError> {
        // A repeated cancellation of an already-finished job is harmless.
        let job = match self.owned(owner, id) {
            Ok(job) => job,
            Err(error) if error.code == "jobUnavailable" => return Ok(()),
            Err(error) => return Err(error),
        };
        self.remove(id);
        job.cancel("cancelled", "The transcription was cancelled.");
        Ok(())
    }
}
