//! A direct Apple Speech request uses a private snapshot of the authorized
//! attachment. No path, container choice, or duration comes from the IPC caller.

use std::{
    fs::{File, Metadata, OpenOptions, Permissions},
    io::{Read, Seek, SeekFrom, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
};

use super::{contracts::SpeechError, job::Worker};

pub(super) const FORMATS: &[&str] = &["m4a", "mp4", "aac", "wav", "caf", "aiff", "aifc", "mp3"];

#[derive(Clone, PartialEq)]
pub(super) struct FileIdentity {
    path: PathBuf,
    device: u64,
    inode: u64,
    change_seconds: i64,
    change_nanoseconds: i64,
    length: u64,
}

fn changed() -> SpeechError {
    SpeechError::new("targetUnavailable", "The saved recording changed during transcription.")
}

impl FileIdentity {
    pub(super) fn new(path: &Path, metadata: &Metadata) -> Self {
        Self {
            path: path.to_owned(),
            device: metadata.dev(),
            inode: metadata.ino(),
            change_seconds: metadata.ctime(),
            change_nanoseconds: metadata.ctime_nsec(),
            length: metadata.len(),
        }
    }

    fn verify(&self, file: &File) -> Result<(), SpeechError> {
        let metadata = file.metadata().map_err(|_| changed())?;
        if !metadata.is_file() || Self::new(&self.path, &metadata) != *self {
            return Err(changed());
        }
        Ok(())
    }

    /// Inspect only a short prefix outside the Store lock. WebM/Ogg and
    /// unrecognized containers use the existing PCM decoder in the WebView.
    pub(super) fn open(&self) -> Result<Original, SpeechError> {
        let mut file = File::open(&self.path).map_err(|_| changed())?;
        self.verify(&file)?;
        let mut header = [0_u8; 12];
        let count = self.length.min(header.len() as u64) as usize;
        file.read_exact(&mut header[..count]).map_err(|_| changed())?;
        file.seek(SeekFrom::Start(0)).map_err(|_| changed())?;
        let extension = container(&header[..count], &self.path).ok_or_else(|| SpeechError::new(
            "savedFileUnsupported", "This audio container requires normalized PCM input.",
        ))?;
        Ok(Original { file, extension })
    }
}

fn container(header: &[u8], path: &Path) -> Option<&'static str> {
    let suffix = path.extension().and_then(|value| value.to_str()).unwrap_or_default();
    let brand = header.get(8..12);
    if header.get(4..8) == Some(b"ftyp") {
        return Some(if suffix.eq_ignore_ascii_case("mp4") { "mp4" } else { "m4a" });
    }
    if header.starts_with(b"RIFF") && brand == Some(b"WAVE") { return Some("wav"); }
    if header.starts_with(b"caff") { return Some("caf"); }
    if header.starts_with(b"FORM") {
        if brand == Some(b"AIFF") { return Some("aiff"); }
        if brand == Some(b"AIFC") { return Some("aifc"); }
    }
    if header.starts_with(b"ID3") {
        return Some(if suffix.eq_ignore_ascii_case("aac") { "aac" } else { "mp3" });
    }
    if header.len() >= 2 && header[0] == 0xff {
        if header[1] & 0xf6 == 0xf0 { return Some("aac"); }
        if header[1] & 0xe6 == 0xe2 { return Some("mp3"); }
    }
    None
}

pub(super) struct Original {
    file: File,
    pub(super) extension: &'static str,
}

impl Original {
    /// The handle was pinned at begin. Copy only after the UI has received its
    /// job ID, so it can cancel staging before any authorization prompt.
    pub(super) fn stage(mut self, worker: &Worker, path: &Path) -> Result<(), SpeechError> {
        let identity = &worker.job.identity.original;
        identity.verify(&self.file)?;
        let mut output = OpenOptions::new().create_new(true).write(true).mode(0o600)
            .open(path).map_err(SpeechError::io)?;
        let mut buffer = vec![0_u8; 64 * 1024];
        let mut remaining = identity.length;
        while remaining > 0 {
            if worker.job.is_cancelled() { return Err(SpeechError::cancelled()); }
            let count = remaining.min(buffer.len() as u64) as usize;
            self.file.read_exact(&mut buffer[..count]).map_err(|_| changed())?;
            output.write_all(&buffer[..count]).map_err(SpeechError::io)?;
            remaining -= count as u64;
        }
        identity.verify(&self.file)?;
        output.flush().map_err(SpeechError::io)?;
        output.set_permissions(Permissions::from_mode(0o400)).map_err(SpeechError::io)?;
        drop(output);
        worker.revalidate()
    }
}
