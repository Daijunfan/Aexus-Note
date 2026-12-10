//! Stage sources without letting SQLite create files beside a closed original.
use std::{fs, io::{Read, Seek, Write}, path::Path, time::SystemTime};

use same_file::Handle;
use sha2::{Digest, Sha256};

use super::{guard, sqlite};
use crate::{Error, ImportFileId, Result};

mod review;
pub(super) use review::ReviewedSource;

pub(super) fn snapshot(source: &Path, destination: &Path) -> Result<()> {
    match layout(source)? {
        Layout::Closed => copy_closed(source, destination, None),
        Layout::Wal => {
            let connection = sqlite::source(source)?;
            super::copy_to_file(&connection, destination)
        }
    }
}

enum Layout { Closed, Wal }

fn layout(source: &Path) -> Result<Layout> {
    let mut present = [false; 3];
    for (index, suffix) in ["-wal", "-shm", "-journal"].iter().enumerate() {
        present[index] = match fs::symlink_metadata(guard::sidecar(source, suffix)) {
            // A dangling symlink is present, not permission to ignore a sidecar.
            Ok(_) => true,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
            Err(error) => return Err(error.into()),
        };
    }
    match present {
        [false, false, false] => Ok(Layout::Closed),
        [true, true, false] => Ok(Layout::Wal),
        _ => Err(Error::Message("SQLite source has incomplete coordination files; use a standalone backup or retry after the source has closed cleanly".into())),
    }
}

fn require_closed(source: &Path) -> Result<()> {
    match layout(source)? {
        Layout::Closed => Ok(()),
        Layout::Wal => Err(changed()),
    }
}

#[derive(PartialEq, Eq)]
struct FileState {
    length: u64,
    modified: SystemTime,
    #[cfg(unix)]
    identity: (u64, u64),
    #[cfg(unix)]
    changed: (i64, i64),
}

impl FileState {
    fn read(metadata: &fs::Metadata) -> Result<Self> {
        if !metadata.is_file() {
            return Err(Error::Message("Database import source must be a regular SQLite file".into()));
        }
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;
        Ok(Self {
            length: metadata.len(), modified: metadata.modified()?,
            #[cfg(unix)]
            identity: (metadata.dev(), metadata.ino()),
            #[cfg(unix)]
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        })
    }
}

fn unchanged(
    source: &Handle, path: &Path, state: &FileState, expected: Option<&ImportFileId>,
) -> Result<()> {
    require_closed(path)?;
    // fstat the handle being read and stat the name. Unix must not open a
    // second descriptor to compare identities, even for a closed candidate.
    if FileState::read(&source.as_file().metadata()?)? != *state
        || FileState::read(&fs::metadata(path)?)? != *state {
        return Err(changed());
    }
    if let Some(expected) = expected {
        if &ImportFileId::from_file(source.as_file())? != expected
            || &ImportFileId::read(path)? != expected {
            return Err(changed());
        }
    }
    #[cfg(not(unix))]
    if expected.is_none() && source != &Handle::from_path(path)? { return Err(changed()); }
    Ok(())
}

fn changed() -> Error {
    Error::Message("SQLite source changed while preparing its private snapshot; close the source and retry".into())
}

fn copy_closed(path: &Path, destination: &Path, expected: Option<&ImportFileId>) -> Result<()> {
    require_closed(path)?;
    // Keep an explicitly readable File while obtaining the portable identity
    // from that same handle on both Windows and Unix.
    let mut source = Handle::from_file(fs::File::open(path)?)?;
    let state = FileState::read(&source.as_file().metadata()?)?;
    unchanged(&source, path, &state, expected)?;
    let mut header = [0_u8; 100];
    source.as_file_mut().read_exact(&mut header)?;
    if &header[..16] != b"SQLite format 3\0" {
        return Err(Error::Message("Database import source is not a SQLite database".into()));
    }
    // Three matching streams plus identity/time checks detect changing closed-file
    // candidates. This is not an atomic SQLite snapshot proof for arbitrary active
    // writers; any observed sidecar or source change aborts before target mutation.
    let before = stream(source.as_file_mut(), &mut std::io::sink(), path)?;
    unchanged(&source, path, &state, expected)?;
    let mut target = fs::OpenOptions::new().write(true).create_new(true).open(destination)?;
    let copied = stream(source.as_file_mut(), &mut target, path)?;
    target.sync_all()?;
    drop(target);
    unchanged(&source, path, &state, expected)?;
    let after = stream(source.as_file_mut(), &mut std::io::sink(), path)?;
    unchanged(&source, path, &state, expected)?;
    if before != copied || copied != after { return Err(changed()); }
    // The caller opens only this independent private file with SQLite. Its staging
    // directory outlives that connection, so Windows handles close before cleanup.
    Ok(())
}

fn stream(source: &mut fs::File, destination: &mut impl Write, path: &Path) -> Result<[u8; 32]> {
    source.rewind()?;
    require_closed(path)?;
    let mut hash = Sha256::new();
    let mut buffer = [0_u8; 65_536];
    let mut chunks = 0_u8;
    loop {
        let count = source.read(&mut buffer)?;
        if count == 0 { break; }
        destination.write_all(&buffer[..count])?;
        hash.update(&buffer[..count]);
        chunks = chunks.wrapping_add(1);
        if chunks == 0 { require_closed(path)?; }
    }
    require_closed(path)?;
    Ok(hash.finalize().into())
}
