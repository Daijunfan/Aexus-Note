//! Host-only ownership boundary for automatic retention, isolated imports,
//! and custom data storage directory migration.
//! Ordinary CLI paths never gain ownership just by resembling a managed path.
pub(crate) mod identity;

use std::{
    env, fs,
    io::{ErrorKind, Write},
    path::{Component, Path, PathBuf},
    time::Duration,
};
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use serde_json::{json, Value};
use crate::{backups, database, util, AexusStore, Error, PendingImport, Result};

pub const MANAGED_DATABASE_FILENAME: &str = "aexus_notes.sqlite";
const LEGACY_DATABASE_FILENAME: &str = "AexusNotes.sqlite";

pub(crate) struct Ownership {
    database: PathBuf,
    id: identity::FileId,
}

/// Summary of inspecting a candidate user-selected storage directory.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StorageDirInspection {
    pub directory: PathBuf,
    pub database_path: PathBuf,
    pub has_existing_database: bool,
    pub existing_note_count: Option<u64>,
    pub existing_database_bytes: Option<u64>,
    pub existing_attachment_files: u64,
    pub has_other_files: bool,
    pub writable: bool,
}

/// Current storage directory footprint statistics.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StorageStats {
    pub database_bytes: u64,
    pub attachment_files: u64,
}

/// Staged migration into a user-selected directory. Dropping before `commit()`
/// rolls back only the files created by this migration and leaves the target
/// directory untouched.
pub struct PendingStorageMigration {
    store: Option<AexusStore>,
    target_dir: PathBuf,
    target_db: PathBuf,
    attachments_dir: PathBuf,
    created_db: bool,
    copied_attachments: Vec<PathBuf>,
    created_attachment_dirs: Vec<PathBuf>,
    note_count: u64,
    attachment_files: u64,
    committed: bool,
}

impl PendingStorageMigration {
    pub fn store(&self) -> &AexusStore {
        self.store.as_ref().expect("pending storage migration store")
    }

    pub fn note_count(&self) -> u64 {
        self.note_count
    }

    pub fn attachment_files(&self) -> u64 {
        self.attachment_files
    }

    pub fn commit(mut self) -> (AexusStore, Value) {
        self.committed = true;
        let store = self.store.take().expect("pending storage migration store");
        let summary = json!({
            "migrated": true,
            "directory": self.target_dir,
            "databasePath": self.target_db,
            "attachmentsPath": self.attachments_dir,
            "schemaVersion": database::SCHEMA_VERSION,
            "noteCount": self.note_count,
            "attachmentFiles": self.attachment_files,
        });
        (store, summary)
    }
}

impl Drop for PendingStorageMigration {
    fn drop(&mut self) {
        if self.committed {
            return;
        }
        // Release SQLite handles first so Windows file deletion succeeds.
        drop(self.store.take());
        if self.created_db {
            remove_db_and_sidecars(&self.target_db);
        }
        for file in self.copied_attachments.iter().rev() {
            let _ = fs::remove_file(file);
        }
        for dir in self.created_attachment_dirs.iter().rev() {
            let _ = fs::remove_dir(dir);
        }
    }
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
    pub fn from_file(file: &fs::File) -> Result<Self> {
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

fn is_linked(meta: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        meta.file_attributes() & 0x0000_0400 != 0
    }
    #[cfg(not(windows))]
    {
        meta.file_type().is_symlink()
    }
}

fn check_directory(path: &Path, optional: bool) -> Result<()> {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(error) if optional && error.kind() == ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error.into()),
    };
    if !meta.is_dir() || is_linked(&meta) {
        return Err(Error::Message(format!("Expected a private workspace directory: {}", path.display())));
    }
    Ok(())
}

fn resolve_custom_dir_database(dir: &Path) -> PathBuf {
    let primary = dir.join(MANAGED_DATABASE_FILENAME);
    if fs::symlink_metadata(&primary).is_ok() {
        return primary;
    }
    let legacy = dir.join(LEGACY_DATABASE_FILENAME);
    if fs::symlink_metadata(&legacy).is_ok() {
        return legacy;
    }
    primary
}

fn remove_db_and_sidecars(db_path: &Path) {
    let _ = fs::remove_file(db_path);
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut name = db_path.as_os_str().to_os_string();
        name.push(suffix);
        let _ = fs::remove_file(PathBuf::from(name));
    }
}

fn db_footprint_bytes(db_path: &Path) -> u64 {
    let mut total = fs::symlink_metadata(db_path).map(|m| m.len()).unwrap_or(0);
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut name = db_path.as_os_str().to_os_string();
        name.push(suffix);
        total = total.saturating_add(fs::symlink_metadata(PathBuf::from(name)).map(|m| m.len()).unwrap_or(0));
    }
    total
}

fn count_attachment_files(dir: &Path) -> u64 {
    let Ok(meta) = fs::symlink_metadata(dir) else { return 0; };
    if !meta.is_dir() || is_linked(&meta) {
        return 0;
    }
    let mut count = 0u64;
    let Ok(entries) = fs::read_dir(dir) else { return 0; };
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(entry_meta) = fs::symlink_metadata(&path) else { continue; };
        if is_linked(&entry_meta) {
            continue;
        }
        if entry_meta.is_dir() {
            count = count.saturating_add(count_attachment_files(&path));
        } else if entry_meta.is_file() {
            count = count.saturating_add(1);
        }
    }
    count
}

fn probe_writable(dir: &Path) -> bool {
    let probe = dir.join(format!(".aexus-write-probe-{}", util::new_id()));
    let result = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
        .and_then(|mut file| file.write_all(b"1"));
    let _ = fs::remove_file(&probe);
    result.is_ok()
}

fn inspect_existing_database(db_path: &Path) -> Result<(u64, u64)> {
    check_layout(db_path, true)?;
    let bytes = db_footprint_bytes(db_path);
    let read_counts = |conn: &Connection| -> Result<u64> {
        let version: i32 = conn.query_row("PRAGMA user_version;", [], |row| row.get(0))?;
        if version > database::SCHEMA_VERSION {
            return Err(Error::Message(format!(
                "Database schema version {version} is newer than supported version {}",
                database::SCHEMA_VERSION
            )));
        }
        let has_notes: i64 = conn.query_row(
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'notes';",
            [],
            |row| row.get(0),
        )?;
        if has_notes == 0 {
            return Err(Error::Message(
                "The existing SQLite file in this directory is not a compatible Aexus-Note database.".into(),
            ));
        }
        let note_count: i64 = conn.query_row("SELECT COUNT(*) FROM notes;", [], |row| row.get(0))?;
        Ok(note_count.max(0) as u64)
    };
    let readonly = Connection::open_with_flags(
        db_path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    );
    let note_count = match readonly.and_then(|conn| {
        let _ = conn.busy_timeout(Duration::from_millis(3_000));
        match read_counts(&conn) {
            Ok(count) => Ok(Ok(count)),
            Err(Error::Database(err)) => Err(err),
            Err(other) => Ok(Err(other)),
        }
    }) {
        Ok(result) => result?,
        Err(_) => {
            // WAL databases without an active -shm may require read-write open to inspect.
            let conn = Connection::open_with_flags(
                db_path,
                OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
            )?;
            conn.busy_timeout(Duration::from_millis(3_000))?;
            read_counts(&conn)?
        }
    };
    Ok((note_count, bytes))
}

fn copy_attachments_tree(
    src: &Path,
    dst: &Path,
    copied_files: &mut Vec<PathBuf>,
    created_dirs: &mut Vec<PathBuf>,
) -> Result<u64> {
    let src_meta = match fs::symlink_metadata(src) {
        Ok(meta) => meta,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(0),
        Err(error) => return Err(error.into()),
    };
    if !src_meta.is_dir() || is_linked(&src_meta) {
        return Err(Error::Message(format!(
            "Source Attachments path is not a regular directory: {}",
            src.display()
        )));
    }
    match fs::symlink_metadata(dst) {
        Ok(dst_meta) => {
            if !dst_meta.is_dir() || is_linked(&dst_meta) {
                return Err(Error::Message(format!(
                    "Target Attachments path exists and is not a regular directory: {}",
                    dst.display()
                )));
            }
        }
        Err(error) if error.kind() == ErrorKind::NotFound => {
            fs::create_dir(dst)?;
            created_dirs.push(dst.to_path_buf());
        }
        Err(error) => return Err(error.into()),
    }
    let mut copied_count = 0u64;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let src_path = entry.path();
        let meta = fs::symlink_metadata(&src_path)?;
        if is_linked(&meta) {
            return Err(Error::Message(format!(
                "Refusing to migrate symbolic link inside Attachments: {}",
                src_path.display()
            )));
        }
        let dst_path = dst.join(entry.file_name());
        if meta.is_dir() {
            copied_count = copied_count.saturating_add(copy_attachments_tree(
                &src_path,
                &dst_path,
                copied_files,
                created_dirs,
            )?);
        } else if meta.is_file() {
            if fs::symlink_metadata(&dst_path).is_ok() {
                return Err(Error::Message(format!(
                    "Target Attachments already contains a conflicting file: {}",
                    dst_path.display()
                )));
            }
            let staging = dst.join(format!(".aexus-att-{}", util::new_id()));
            let copy_res = (|| -> Result<()> {
                let mut reader = fs::File::open(&src_path)?;
                let mut writer = fs::OpenOptions::new().write(true).create_new(true).open(&staging)?;
                std::io::copy(&mut reader, &mut writer)?;
                writer.sync_all()?;
                drop(writer);
                fs::rename(&staging, &dst_path)?;
                Ok(())
            })();
            if let Err(err) = copy_res {
                let _ = fs::remove_file(&staging);
                return Err(err);
            }
            copied_files.push(dst_path);
            copied_count = copied_count.saturating_add(1);
        }
    }
    Ok(copied_count)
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
        let parent = dirs.data_local_dir().join("AexusNotes");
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

    /// Reopen a user-selected custom storage directory (`<dir>/aexus_notes.sqlite`
    /// or a legacy `<dir>/AexusNotes.sqlite` if already present).
    pub fn open_managed_custom_dir(dir: &Path) -> Result<Self> {
        require_private_attachments()?;
        let root = checked_root(dir)?;
        let db_path = resolve_custom_dir_database(&root);
        Self::open_owned(db_path, false)
    }

    /// Inspect a candidate user-selected storage directory without modifying it.
    pub fn inspect_storage_dir(dir: &Path) -> Result<StorageDirInspection> {
        require_private_attachments()?;
        let root = checked_root(dir)?;
        let writable = probe_writable(&root);
        if !writable {
            return Err(Error::Message(format!(
                "The selected directory is not writable: {}",
                root.display()
            )));
        }
        let database_path = resolve_custom_dir_database(&root);
        let has_existing_database = fs::symlink_metadata(&database_path).is_ok();
        let (existing_note_count, existing_database_bytes) = if has_existing_database {
            let (count, bytes) = inspect_existing_database(&database_path)?;
            (Some(count), Some(bytes))
        } else {
            // Reject orphaned SQLite sidecars even when the main file is absent.
            let _ = check_layout(&database_path, false)?;
            (None, None)
        };
        let attachments_dir = root.join("Attachments");
        check_directory(&attachments_dir, true)?;
        let existing_attachment_files = count_attachment_files(&attachments_dir);
        let has_other_files = fs::read_dir(&root)
            .map(|entries| {
                entries.flatten().any(|entry| {
                    let name = entry.file_name();
                    let s = name.to_string_lossy();
                    !(s == MANAGED_DATABASE_FILENAME
                        || s == LEGACY_DATABASE_FILENAME
                        || s == "Attachments"
                        || s.starts_with("aexus_notes.sqlite-")
                        || s.starts_with("AexusNotes.sqlite-")
                        || s == ".DS_Store")
                })
            })
            .unwrap_or(false);
        Ok(StorageDirInspection {
            directory: root,
            database_path,
            has_existing_database,
            existing_note_count,
            existing_database_bytes,
            existing_attachment_files,
            has_other_files,
            writable,
        })
    }

    /// Return current SQLite footprint and attachment file count for this store.
    pub fn storage_stats(&self) -> StorageStats {
        let database_bytes = db_footprint_bytes(&self.path);
        let attachment_files = self
            .path
            .parent()
            .map(|parent| count_attachment_files(&parent.join("Attachments")))
            .unwrap_or(0);
        StorageStats {
            database_bytes,
            attachment_files,
        }
    }

    /// Atomically stage a live migration of this store's SQLite database and
    /// `Attachments/` directory into `target_dir`.
    /// Never overwrites an existing database in `target_dir`.
    pub fn prepare_storage_migration(&self, target_dir: &Path) -> Result<PendingStorageMigration> {
        require_private_attachments()?;
        let current_parent = self
            .path
            .parent()
            .ok_or_else(|| Error::Message("Current workspace has no parent directory".into()))?;
        let current_dir = checked_root(current_parent)?;
        let target_dir = checked_root(target_dir)?;

        if target_dir == current_dir {
            return Err(Error::Message(
                "The selected directory is already the active storage directory.".into(),
            ));
        }
        let source_attachments = current_dir.join("Attachments");
        let target_attachments = target_dir.join("Attachments");
        if target_dir.starts_with(&source_attachments) || current_dir.starts_with(&target_attachments) {
            return Err(Error::Message(
                "The target directory overlaps with the Attachments directory.".into(),
            ));
        }
        if !probe_writable(&target_dir) {
            return Err(Error::Message(format!(
                "The selected directory is not writable: {}",
                target_dir.display()
            )));
        }

        let target_db = target_dir.join(MANAGED_DATABASE_FILENAME);
        let legacy_db = target_dir.join(LEGACY_DATABASE_FILENAME);
        if fs::symlink_metadata(&target_db).is_ok() || fs::symlink_metadata(&legacy_db).is_ok() {
            return Err(Error::Message(
                "The target directory already contains a database. Switch to it instead of overwriting.".into(),
            ));
        }
        // Reject orphaned sidecar files in target_dir.
        let _ = check_layout(&target_db, false)?;
        check_directory(&target_dir.join("Attachments"), true)?;

        // Flush WAL so the online backup sees the freshest consistent snapshot.
        let _ = self
            .conn
            .query_row("PRAGMA wal_checkpoint(TRUNCATE);", [], |row| row.get::<_, i64>(0));

        let staging_db = target_dir.join(format!(".aexus-migrate-{}.sqlite", util::new_id()));
        let stage_result = (|| -> Result<()> {
            // Reserve exclusive file path before opening with SQLite.
            drop(fs::OpenOptions::new().write(true).create_new(true).open(&staging_db)?);
            let mut dest = Connection::open(&staging_db)?;
            dest.busy_timeout(Duration::from_millis(5_000))?;
            {
                let backup = rusqlite::backup::Backup::new(&self.conn, &mut dest)?;
                backup.run_to_completion(256, Duration::from_millis(10), None)?;
            }
            let integrity: String = dest.query_row("PRAGMA integrity_check;", [], |row| row.get(0))?;
            if !integrity.eq_ignore_ascii_case("ok") {
                return Err(Error::Message(format!(
                    "Migrated database failed integrity check: {integrity}"
                )));
            }
            let _ = dest.query_row("PRAGMA journal_mode = DELETE;", [], |row| row.get::<_, String>(0));
            drop(dest);
            fs::rename(&staging_db, &target_db)?;
            Ok(())
        })();
        if let Err(err) = stage_result {
            remove_db_and_sidecars(&staging_db);
            return Err(err);
        }

        let mut pending = PendingStorageMigration {
            store: None,
            target_dir: target_dir.clone(),
            target_db: target_db.clone(),
            attachments_dir: target_attachments.clone(),
            created_db: true,
            copied_attachments: Vec::new(),
            created_attachment_dirs: Vec::new(),
            note_count: 0,
            attachment_files: 0,
            committed: false,
        };

        let copied = copy_attachments_tree(
            &source_attachments,
            &target_attachments,
            &mut pending.copied_attachments,
            &mut pending.created_attachment_dirs,
        )?;
        pending.attachment_files = copied;

        let candidate = Self::open_owned(target_db, true)?;
        let note_count: i64 = candidate.conn.query_row("SELECT COUNT(*) FROM notes;", [], |row| row.get(0))?;
        pending.note_count = note_count.max(0) as u64;
        pending.store = Some(candidate);
        Ok(pending)
    }

    /// Clean up only the migrated database + `Attachments/` from a retired source
    /// directory after the old `AexusStore` handle has been dropped. Never removes
    /// the directory itself, bootstrap pointers, or unrelated user files.
    pub fn cleanup_migrated_source(previous_db: &Path) -> Result<()> {
        let Some(parent) = previous_db.parent() else {
            return Ok(());
        };
        let db_name = previous_db.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if db_name != MANAGED_DATABASE_FILENAME && db_name != LEGACY_DATABASE_FILENAME {
            return Err(Error::Message("Refusing to clean unrecognized source database path.".into()));
        }
        for candidate in [
            previous_db.to_path_buf(),
            PathBuf::from(format!("{}-wal", previous_db.display())),
            PathBuf::from(format!("{}-shm", previous_db.display())),
            PathBuf::from(format!("{}-journal", previous_db.display())),
        ] {
            match fs::symlink_metadata(&candidate) {
                Ok(meta) if meta.is_file() && !is_linked(&meta) => {
                    fs::remove_file(&candidate)?;
                }
                Ok(_) => {}
                Err(error) if error.kind() == ErrorKind::NotFound => {}
                Err(error) => return Err(error.into()),
            }
        }
        let attachments = parent.join("Attachments");
        match fs::symlink_metadata(&attachments) {
            Ok(meta) if meta.is_dir() && !is_linked(&meta) => {
                fs::remove_dir_all(&attachments)?;
            }
            Ok(_) => {}
            Err(error) if error.kind() == ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
        Ok(())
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
