//! Reject source/target aliases and destructive layouts before opening SQLite.
use std::path::{Path, PathBuf};

use rusqlite::Connection;

use super::files;
use crate::{Error, Result};

pub(super) fn import(connection: &Connection, source: &Path, attachments: &Path) -> Result<()> {
    database_identity(connection, source)?;
    let cleanup = cleanup_root(connection)?;
    if let Some(root) = &cleanup {
        protect_database(root, source, "Import source")?;
        attachment_roots(root, attachments)?;
    }
    Ok(())
}

pub(super) fn restore(connection: &Connection, bundle: &Path) -> Result<()> {
    let bundle = bundle.canonicalize()?;
    if !bundle.is_dir() {
        return Err(Error::Message("Backup source must be a directory".into()));
    }
    if let Some(current) = current_database(connection)? {
        if current.starts_with(&bundle) {
            return Err(Error::Message("A backup source cannot contain the open target database".into()));
        }
    }
    let snapshot = bundle.join(super::manifest::SNAPSHOT_FILE);
    match std::fs::metadata(&snapshot) {
        Ok(_) => database_identity(connection, &snapshot)?,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
        Err(error) => return Err(error.into()),
    }
    if let Some(root) = cleanup_root(connection)? {
        protect_path(&root, &bundle, "Backup source")?;
        protect_database(&root, &snapshot, "Backup snapshot")?;
        attachment_roots(&root, &bundle.join("Attachments"))?;
    }
    Ok(())
}

/// Compare filesystem identities, not only names: canonicalization preserves hard links.
fn database_identity(connection: &Connection, source: &Path) -> Result<()> {
    if !std::fs::metadata(source)?.is_file() {
        return Err(Error::Message("Database import source must be a regular SQLite file".into()));
    }
    if let Some(current) = current_database(connection)? {
        if same_database_file(source, &current)? {
            return Err(Error::Message("Database import source is already the open target (including filesystem aliases)".into()));
        }
    }
    Ok(())
}

/// Opening and closing a second descriptor for an active SQLite file can
/// release every POSIX lock held on that inode by this process.
pub(crate) fn same_database_file(left: &Path, right: &Path) -> Result<bool> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let left = std::fs::metadata(left)?;
        let right = std::fs::metadata(right)?;
        Ok((left.dev(), left.ino()) == (right.dev(), right.ino()))
    }
    #[cfg(not(unix))]
    { Ok(same_file::is_same_file(left, right)?) }
}

fn current_database(connection: &Connection) -> Result<Option<PathBuf>> {
    connection.path().filter(|path| !path.is_empty() && *path != ":memory:")
        .map(|path| files::absolute(Path::new(path))).transpose()
}

fn cleanup_root(connection: &Connection) -> Result<Option<PathBuf>> {
    let root = files::attachment_root(connection)?.map(|path| files::absolute(&path)).transpose()?;
    if let (Some(root), Some(current)) = (&root, current_database(connection)?) {
        protect_database(root, &current, "Open target database")?;
    }
    Ok(root)
}

fn attachment_roots(destination: &Path, source: &Path) -> Result<()> {
    let source = files::absolute(source)?;
    if source != destination && (source.starts_with(destination) || destination.starts_with(&source)) {
        return Err(Error::Message("Source and destination attachment directories must not contain one another".into()));
    }
    Ok(())
}

fn protect_database(cleanup: &Path, database: &Path, label: &str) -> Result<()> {
    protect_path(cleanup, database, label)?;
    for suffix in ["-wal", "-shm", "-journal"] {
        protect_path(cleanup, &sidecar(database, suffix), label)?;
    }
    Ok(())
}

fn protect_path(cleanup: &Path, protected: &Path, label: &str) -> Result<()> {
    let protected = files::absolute(protected)?;
    if protected.starts_with(cleanup) {
        return Err(Error::Message(format!(
            "{label} must be outside the destination attachment cleanup directory: {}", protected.display(),
        )));
    }
    Ok(())
}

pub(super) fn sidecar(database: &Path, suffix: &str) -> PathBuf {
    let mut name = database.as_os_str().to_os_string();
    name.push(suffix);
    PathBuf::from(name)
}
