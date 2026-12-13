//! Bind deferred cleanup to the exact entry observed by the transaction.
//! Only a displaced backup bundle can grant permission to remove a directory.
use std::{fs, io, path::{Path, PathBuf}, time::SystemTime};

use crate::{managed_store::identity, Error, Result};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Kind { CreatedFile, RetiredFile, PreviousBackup }

pub(super) struct Cleanup {
    pub(super) path: PathBuf,
    kind: Kind,
    // Store value-type volume/file identity instead of retaining live OS handles,
    // avoiding descriptor exhaustion on macOS and sharing violations on Windows.
    identity: identity::FileId,
    stamp: Option<Stamp>,
}

#[derive(PartialEq, Eq)]
struct Stamp {
    length: u64,
    modified: SystemTime,
    #[cfg(unix)]
    changed: (i64, i64),
}

impl Stamp {
    fn read(metadata: &fs::Metadata) -> io::Result<Self> {
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;
        Ok(Self {
            length: metadata.len(), modified: metadata.modified()?,
            #[cfg(unix)]
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        })
    }
}

impl Cleanup {
    pub(super) fn created(path: PathBuf, file: &fs::File) -> Result<Self> {
        let identity = identity::opened_entry_id(file)?;
        // Length and timestamps will change as the caller writes this file.
        Ok(Self { path, kind: Kind::CreatedFile, identity, stamp: None })
    }

    pub(super) fn retired(path: PathBuf) -> Result<Option<Self>> {
        Self::capture(path, Kind::RetiredFile)
    }

    pub(super) fn previous_backup(path: PathBuf) -> Result<Self> {
        let valid = path.file_name().and_then(|name| name.to_str())
            .and_then(|name| name.strip_prefix(".aexus-backup-old-"))
            .is_some_and(|id| uuid::Uuid::parse_str(id).is_ok());
        if !valid { return Err(Error::Message("Invalid displaced backup path".into())); }
        Self::capture(path, Kind::PreviousBackup)?
            .ok_or_else(|| Error::Message("Displaced backup is missing".into()))
    }

    fn capture(path: PathBuf, kind: Kind) -> Result<Option<Self>> {
        let Some(metadata) = checked(&path, kind)? else { return Ok(None) };
        #[cfg(unix)]
        let identity = identity::entry_id_from_metadata(&metadata);
        #[cfg(not(unix))]
        let identity = identity::entry_id(&path, kind == Kind::PreviousBackup)?;
        let stamp = Some(Stamp::read(&metadata)?);
        Ok(Some(Self { path, kind, identity, stamp }))
    }

    pub(super) fn remove(&self) -> io::Result<()> {
        let Some(metadata) = checked(&self.path, self.kind)? else { return Ok(()) };
        #[cfg(unix)]
        let identity = identity::entry_id_from_metadata(&metadata);
        #[cfg(not(unix))]
        let identity = identity::entry_id(&self.path, self.kind == Kind::PreviousBackup)?;
        if self.identity != identity || (self.stamp.is_some() && self.stamp.as_ref() != Some(&Stamp::read(&metadata)?)) {
            return Err(io::Error::other("Cleanup target was replaced or modified; preserving it"));
        }
        if self.kind == Kind::PreviousBackup {
            fs::remove_dir_all(&self.path)
        } else {
            fs::remove_file(&self.path)
        }
    }
}

fn checked(path: &Path, kind: Kind) -> io::Result<Option<fs::Metadata>> {
    let entry = match fs::symlink_metadata(path) {
        Ok(entry) => entry,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error),
    };
    #[cfg(windows)]
    let link = {
        use std::os::windows::fs::MetadataExt;
        const REPARSE_POINT: u32 = 0x0000_0400;
        entry.file_attributes() & REPARSE_POINT != 0
    };
    #[cfg(not(windows))]
    let link = entry.file_type().is_symlink();
    let valid = if kind == Kind::PreviousBackup { entry.is_dir() } else { entry.is_file() };
    if link || !valid {
        return Err(io::Error::other(format!("Refusing unsafe cleanup target: {}", path.display())));
    }
    Ok(Some(entry))
}
