use std::{
    fs::{File, OpenOptions},
    io::Write,
    path::PathBuf,
    time::Instant,
};

use tempfile::TempDir;

#[cfg(target_os = "macos")]
use super::apple_file::Original;
#[cfg(target_os = "windows")]
use super::windows_file::Original;

use super::{
    contracts::{SpeechAppend, SpeechError, MAX_AUDIO_BYTES, UPLOAD_IDLE_SECONDS},
    job::{unavailable, Worker},
    platform, target::AttachmentIdentity, wav,
};

fn directory() -> Result<TempDir, SpeechError> {
    let mut builder = tempfile::Builder::new();
    builder.prefix("AexusNoteCrossSpeech-");
    #[cfg(target_os = "macos")]
    {
        use std::os::unix::fs::PermissionsExt;
        builder.permissions(std::fs::Permissions::from_mode(0o700));
    }
    builder.tempdir().map_err(SpeechError::io)
}

struct Wave {
    // Close the file before removing its directory, including on Windows.
    file: File,
    directory: TempDir,
    path: PathBuf,
    total_bytes: u64,
    written: u64,
}

impl Wave {
    fn new(total_bytes: u64) -> Result<Self, SpeechError> {
        if total_bytes > MAX_AUDIO_BYTES {
            return Err(SpeechError::new("audioTooLong", "Normalized PCM supports up to 15 minutes per task."));
        }
        if total_bytes < 46 || !(total_bytes - 44).is_multiple_of(2) {
            return Err(SpeechError::new("invalidAudio", "The normalized audio length is invalid."));
        }
        let directory = directory()?;
        let path = directory.path().join("input.wav");
        let file = OpenOptions::new().read(true).write(true).create_new(true)
            .open(&path).map_err(SpeechError::io)?;
        Ok(Self { file, directory, path, total_bytes, written: 0 })
    }
}

enum Input {
    Wave(Wave),
    #[cfg(any(target_os = "macos", target_os = "windows"))]
    Saved(Original),
}

pub(super) struct Upload {
    input: Input,
    last_activity: Instant,
}

impl Upload {
    pub(super) fn new(total_bytes: Option<u64>, identity: &AttachmentIdentity) -> Result<Self, SpeechError> {
        let input = match total_bytes {
            Some(size) => Input::Wave(Wave::new(size)?),
            #[cfg(any(target_os = "macos", target_os = "windows"))]
            None => Input::Saved(identity.original.open()?),
            #[cfg(not(any(target_os = "macos", target_os = "windows")))]
            None => {
                let _ = identity;
                return Err(SpeechError::new("savedFileUnsupported", "This backend requires normalized PCM input."));
            }
        };
        Ok(Self { input, last_activity: Instant::now() })
    }

    pub(super) fn expired(&self) -> bool {
        self.last_activity.elapsed().as_secs() >= UPLOAD_IDLE_SECONDS
    }

    fn require_active(&self) -> Result<(), SpeechError> {
        if self.expired() {
            return Err(SpeechError::new("uploadExpired", "The audio upload expired."));
        }
        Ok(())
    }

    pub(super) fn append(&mut self, offset: u64, bytes: &[u8]) -> Result<SpeechAppend, SpeechError> {
        self.require_active()?;
        let wave = match &mut self.input {
            Input::Wave(wave) if offset == wave.written
                && bytes.len() as u64 <= wave.total_bytes.saturating_sub(offset) => wave,
            _ => return Err(SpeechError::new("invalidChunk", "This job cannot accept the supplied audio chunk.")),
        };
        wave.file.write_all(bytes).map_err(SpeechError::io)?;
        wave.written += bytes.len() as u64;
        self.last_activity = Instant::now();
        Ok(SpeechAppend { accepted_bytes: wave.written })
    }

    /// Take ownership only after a PCM upload is complete. A premature start
    /// can be retried without discarding the bytes the client already sent.
    pub(super) fn prepare(slot: &mut Option<Self>) -> Result<Prepared, SpeechError> {
        let upload = slot.as_ref().ok_or_else(|| SpeechError::new("alreadyStarted", "The transcription has already started."))?;
        upload.require_active()?;
        if matches!(&upload.input, Input::Wave(wave) if wave.written != wave.total_bytes) {
            return Err(SpeechError::new("incompleteUpload", "The normalized audio upload is incomplete."));
        }
        let input = slot.take().ok_or_else(unavailable)?.input;
        match input {
            Input::Wave(mut wave) => {
                let duration = wav::validate(&mut wave.file, wave.total_bytes)?;
                drop(wave.file);
                Ok(Prepared {
                    directory: wave.directory, path: wave.path, duration,
                    #[cfg(any(target_os = "macos", target_os = "windows"))]
                    original: None,
                })
            }
            #[cfg(any(target_os = "macos", target_os = "windows"))]
            Input::Saved(original) => {
                let directory = directory()?;
                #[cfg(target_os = "macos")]
                let path = directory.path().join(format!("input.{}", original.extension));
                #[cfg(target_os = "windows")]
                let path = directory.path().join("input.wav");
                Ok(Prepared { directory, path, duration: 0.0, original: Some(original) })
            }
        }
    }
}

pub(super) struct Prepared {
    directory: TempDir,
    path: PathBuf,
    duration: f64,
    #[cfg(any(target_os = "macos", target_os = "windows"))]
    original: Option<Original>,
}

impl Prepared {
    pub(super) fn transcribe(self, worker: &Worker) -> Result<String, SpeechError> {
        #[cfg(target_os = "macos")]
        if let Some(original) = self.original {
            original.stage(worker, &self.path)?;
        }
        #[cfg(target_os = "windows")]
        let duration = match self.original {
            Some(original) => original.stage(worker, &self.path)?,
            None => self.duration,
        };
        #[cfg(not(target_os = "windows"))]
        let duration = self.duration;
        let result = platform::transcribe(worker, &self.path, duration, worker.job.locale.as_deref());
        drop(self.directory);
        result
    }
}
