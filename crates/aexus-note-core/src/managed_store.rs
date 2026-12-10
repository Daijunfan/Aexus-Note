//! Host-only ownership boundary for automatic retention and isolated imports.
//! Ordinary CLI paths never gain ownership just by resembling a managed path.
mod identity;

use std::{env, fs, io::ErrorKind, path::{Component, Path, PathBuf}};
use serde_json::{json, Value};
use crate::{backups, util, AexusStore, Error, PendingImport, Result};

pub(crate) struct Ownership {
    database: PathBuf,
    id: identity::FileId,
}

/// Opaque native picker identity. Keep this with the original and canonical
/// paths in the host; compare again before staging and publishing a selection.
#[derive(PartialEq, Eq)]
pub struct ImportFileId(identity::FileId);

impl ImportFileId {
    /// Reject a final symlink, reparse point, non-file or multiple hard links.
    pub fn read(path: &Path) -> Result<Self> {
        identity::file_id(path).map(Self)
    }

    /// Validate the existing snapshot handle without opening another one.
    pub(crate) fn from_file(file: &fs::File) -> Result<Self> {
        identity::opened_id(file).map(Self)
    }
}

/// A second name for a source DB could hide a live WAL under its original name.
pub(crate) fn check_import_file(path: &Path) -> Result<()> {
    ImportFileId::read(path).map(|_| ())
}

fn override_set(key: &str) -> bool {
    env::var_os(key).is_some_and(|value| !value.is_empty())
}

fn require_private_attachments() -> Result<()> {
    if override_set("AEXUS_ATTACHMENTS_DIR") {
        return Err(Error::Message("A managed workspace cannot use an external attachment directory".into()));
    }
    Ok(())
}

fn check_directory(path: &Path, optional: bool) -> Result<()> {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(error) if optional && error.kind() == ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error.into()),
    };
    #[cfg(windows)]
    let linked = {
        use std::os::windows::fs::MetadataExt;
        meta.file_attributes() & 0x0000_0400 != 0
    };
    #[cfg(not(windows))]
    let linked = meta.file_type().is_symlink();
    if !meta.is_dir() || linked {
        return Err(Error::Message(format!("Expected a private workspace directory: {}", path.display())));
    }
    Ok(())
}

fn checked_root(root: &Path) -> Result<PathBuf> {
    if !root.is_absolute() || root.components().any(|part| matches!(part, Component::ParentDir)) {
        return Err(Error::Message("A managed workspace root must be absolute and traversal-free".into()));
    }
    check_directory(root, false)?;
    Ok(root.canonicalize()?)
}

fn check_layout(path: &Path, require_file: bool) -> Result<Option<identity::FileId>> {
    require_private_attachments()?;
    let parent = path.parent().ok_or_else(|| Error::Message("Workspace has no parent".into()))?;
    check_directory(parent, false)?;
    if parent.canonicalize()? != parent {
        return Err(Error::Message("The managed workspace directory changed".into()));
    }
    check_directory(&parent.join("Attachments"), true)?;
    let id = match fs::symlink_metadata(path) {
        Ok(_) => Some(identity::file_id(path)?),
        Err(error) if !require_file && error.kind() == ErrorKind::NotFound => None,
        Err(error) => return Err(error.into()),
    };
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut name = path.as_os_str().to_os_string();
        name.push(suffix);
        let sidecar = PathBuf::from(name);
        match fs::symlink_metadata(&sidecar) {
            Ok(_) => {
                if id.is_none() {
                    return Err(Error::Message("Refusing an orphaned workspace sidecar".into()));
                }
                identity::file_id(&sidecar)?;
            }
            Err(error) if error.kind() == ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
    }
    Ok(id)
}

impl AexusStore {
    /// Only for the independent application default, never an explicit CLI/environment path.
    pub fn open_managed_default() -> Result<Self> {
        require_private_attachments()?;
        if override_set("AEXUS_DB_PATH") {
            return Err(Error::Message("An explicit database override is not the managed default".into()));
        }
        let dirs = directories::BaseDirs::new()
            .ok_or_else(|| Error::Message("Application data directory is unavailable".into()))?;
        let parent = dirs.data_local_dir().join("Aexus-Note-cross");
        if !parent.is_absolute() {
            return Err(Error::Message("Application data directory must be absolute".into()));
        }
        fs::create_dir_all(&parent)?;
        Self::open_owned(checked_root(&parent)?.join("aexus_notes.sqlite"), false)
    }

    /// Reopen a validated selector, restricted to a direct imported child of a native-owned root.
    pub fn open_managed_import(path: &Path, managed_root: &Path) -> Result<Self> {
        require_private_attachments()?;
        let root = checked_root(managed_root)?;
        if !path.is_absolute() || path.components().any(|part| matches!(part, Component::ParentDir))
            || path.file_name().and_then(|name| name.to_str()) != Some("AexusNotes.sqlite") {
            return Err(Error::Message("Invalid managed database selector".into()));
        }
        let directory = path.parent().ok_or_else(|| Error::Message("Missing import directory".into()))?;
        let label = directory.file_name().and_then(|part| part.to_str()).unwrap_or("");
        let parsed = label.strip_prefix("Imported-").and_then(|s| uuid::Uuid::parse_str(s).ok());
        if parsed.is_none_or(|id| label != format!("Imported-{}", id.hyphenated().to_string().to_uppercase()))
            || checked_root(directory)? != root.join(label) {
            return Err(Error::Message("Database selector is outside its managed import root".into()));
        }
        Self::open_owned(root.join(label).join("AexusNotes.sqlite"), true)
    }

    fn open_owned(path: PathBuf, existing: bool) -> Result<Self> {
        let before = check_layout(&path, existing)?;
        let mut store = Self::open(&path)?;
        let id = identity::file_id(&path)?;
        if before.is_some_and(|old| old != id) {
            return Err(Error::Message("The managed database was replaced while opening".into()));
        }
        store.ownership = Some(Ownership { database: path, id });
        Ok(store)
    }

    /// Build a separate candidate. Dropping it before commit leaves the current workspace selected.
    pub fn import_isolated(&self, source: &Path, managed_root: &Path) -> Result<PendingImport> {
        require_private_attachments()?;
        check_directory(managed_root, true)?;
        backups::import_isolated(&self.conn, source, managed_root)
    }

    /// Called only by the host lifecycle, never during open, inspection, import or ordinary IPC.
    pub fn expire_deleted_notes(&mut self) -> Result<Value> {
        let Some(owner) = &self.ownership else {
            return Ok(json!({"count":0, "skipped":true}));
        };
        let id = check_layout(&owner.database, true)?;
        if id.as_ref() != Some(&owner.id) {
            return Err(Error::Message("Managed database identity changed; automatic cleanup cancelled".into()));
        }
        self.expire_deleted_notes_at(util::now())
    }
}
