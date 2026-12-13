//! Filesystem effects are scoped to one synchronous store transaction.
//!
//! New files are uniquely named and removed on rollback. Deletions are deferred
//! until SQLite has committed, so a failed SQL mutation cannot destroy assets.
use std::cell::RefCell;
use std::collections::HashSet;
use std::fs;
use std::path::{Component, Path, PathBuf};
use std::rc::{Rc, Weak};

use rusqlite::Connection;

use crate::{util, Error, Result};

mod cleanup;
use cleanup::Cleanup;

#[derive(Default)]
struct Effects {
    created: Vec<Cleanup>,
    deleted: Vec<Cleanup>,
    exports: Vec<ExportPublication>,
}

/// Each export keeps its predecessor adjacent until the SQL transaction commits.
struct ExportPublication {
    destination: PathBuf,
    directory: PathBuf,
    previous: PathBuf,
    previous_moved: bool,
    published: bool,
    published_stamp: Option<ExportFileStamp>,
}

struct ExportFileStamp {
    length: u64,
    modified: Option<std::time::SystemTime>,
    #[cfg(unix)]
    identity: (u64, u64),
}

impl ExportFileStamp {
    fn new(metadata: &fs::Metadata) -> Self {
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;
        Self {
            length: metadata.len(), modified: metadata.modified().ok(),
            #[cfg(unix)]
            identity: (metadata.dev(), metadata.ino()),
        }
    }

    fn matches(&self, metadata: &fs::Metadata) -> bool {
        let same = metadata.is_file() && metadata.len() == self.length
            && metadata.modified().ok() == self.modified;
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;
            same && self.identity == (metadata.dev(), metadata.ino())
        }
        #[cfg(not(unix))]
        { same }
    }
}

impl ExportPublication {
    fn rollback(&mut self) -> std::io::Result<()> {
        if self.published {
            match fs::symlink_metadata(&self.destination) {
                Ok(metadata) if self.published_stamp.as_ref().is_some_and(|stamp| stamp.matches(&metadata)) => {},
                Ok(_) => return Err(std::io::Error::new(std::io::ErrorKind::AlreadyExists,
                    "Export destination changed after publication; its predecessor is preserved")),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
                Err(error) => return Err(error),
            }
            match fs::remove_file(&self.destination) {
                Ok(()) => {},
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
                Err(error) => return Err(error),
            }
            self.published = false;
        }
        if self.previous_moved {
            // A failed publication must not overwrite a separately created file.
            match fs::symlink_metadata(&self.destination) {
                Ok(_) => return Err(std::io::Error::new(std::io::ErrorKind::AlreadyExists,
                    "Export destination changed before rollback; its predecessor is preserved")),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
                Err(error) => return Err(error),
            }
            fs::rename(&self.previous, &self.destination)?;
            self.previous_moved = false;
        }
        remove_path(&self.directory)
    }
}

thread_local! {
    static ACTIVE: RefCell<Option<Weak<RefCell<Effects>>>> = const { RefCell::new(None) };
}

pub(crate) struct FileTransaction {
    effects: Rc<RefCell<Effects>>,
    committed: bool,
}

impl FileTransaction {
    pub(crate) fn begin() -> Result<Self> {
        ACTIVE.with(|active| {
            let mut active = active.borrow_mut();
            if active.as_ref().and_then(Weak::upgrade).is_some() {
                return Err(Error::Message("Nested attachment transaction".into()));
            }
            let effects = Rc::new(RefCell::new(Effects::default()));
            *active = Some(Rc::downgrade(&effects));
            Ok(Self { effects, committed: false })
        })
    }

    /// Restore files before releasing the caller's SQLite writer lock.
    pub(crate) fn rollback(mut self) -> Vec<String> {
        let warnings = self.rollback_files();
        self.committed = true;
        warnings
    }

    fn rollback_files(&mut self) -> Vec<String> {
        let mut warnings = Vec::new();
        let mut blocked = HashSet::new();
        let mut effects = self.effects.borrow_mut();
        for export in effects.exports.iter_mut().rev() {
            if blocked.contains(&export.destination) {
                warnings.push(format!("Export predecessor preserved at {} after a later restore failed", export.previous.display()));
                continue;
            }
            if let Err(error) = export.rollback() {
                blocked.insert(export.destination.clone());
                warnings.push(format!("Export rollback failed for {}; recovery files remain at {}: {error}",
                    export.destination.display(), export.directory.display()));
            }
        }
        for entry in effects.created.iter().rev() {
            if blocked.contains(&entry.path) { continue; }
            if let Err(error) = entry.remove() {
                warnings.push(format!("Attachment rollback failed for {}: {error}", entry.path.display()));
            }
        }
        warnings
    }

    /// SQL is already durable here; cleanup failures are maintenance diagnostics.
    pub(crate) fn commit(mut self) -> Vec<String> {
        self.committed = true;
        let mut warnings = Vec::new();
        let effects = self.effects.borrow();
        for entry in &effects.deleted {
            if let Err(error) = entry.remove() {
                warnings.push(format!("Deferred cleanup failed for {}: {error}", entry.path.display()));
            }
        }
        for export in &effects.exports {
            if let Err(error) = remove_path(&export.directory) {
                warnings.push(format!("Export backup cleanup failed for {}: {error}", export.directory.display()));
            }
        }
        warnings
    }
}

impl Drop for FileTransaction {
    fn drop(&mut self) {
        if !self.committed { let _ = self.rollback_files(); }
        ACTIVE.with(|active| *active.borrow_mut() = None);
    }
}

fn active_effects() -> Result<Rc<RefCell<Effects>>> {
    ACTIVE.with(|active| active.borrow().as_ref().and_then(Weak::upgrade)
        .ok_or_else(|| Error::Message("Attachment writes require a store transaction".into())))
}

fn create_tracked(path: &Path) -> Result<fs::File> {
    let effects = active_effects()?;
    let file = fs::OpenOptions::new().write(true).create_new(true).open(path)?;
    let entry = Cleanup::created(path.to_path_buf(), &file).map_err(|error| {
        error.with_recovery_warnings(vec![format!(
            "Unable to verify newly created attachment for rollback; inspect {}", path.display(),
        )])
    })?;
    effects.borrow_mut().created.push(entry);
    Ok(file)
}

pub(crate) fn defer_delete(path: PathBuf) -> Result<()> {
    let effects = active_effects()?;
    if let Some(entry) = Cleanup::retired(path)? {
        effects.borrow_mut().deleted.push(entry);
    }
    Ok(())
}

pub(crate) fn defer_previous_backup(path: PathBuf) -> Result<()> {
    let effects = active_effects()?;
    effects.borrow_mut().deleted.push(Cleanup::previous_backup(path)?);
    Ok(())
}

fn remove_path(path: &Path) -> std::io::Result<()> {
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.is_dir() && !metadata.file_type().is_symlink() => fs::remove_dir_all(path),
        Ok(_) => fs::remove_file(path),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

pub(crate) fn root(conn: &Connection) -> Result<PathBuf> {
    if let Some(raw) = std::env::var_os("AEXUS_ATTACHMENTS_DIR").filter(|s| !s.is_empty()) {
        return util::expanded_path(
            raw.to_str().ok_or_else(|| Error::Message("Attachment directory is not valid UTF-8".into()))?,
        );
    }
    let path = conn.path().filter(|p| !p.is_empty() && *p != ":memory:")
        .ok_or_else(|| Error::Message("An explicit attachment directory is required for an in-memory store".into()))?;
    Ok(Path::new(path).parent().unwrap_or_else(|| Path::new(".")).join("Attachments"))
}

pub(crate) fn resolved(conn: &Connection, relative: &str) -> Result<PathBuf> {
    let normalized = relative.trim().replace('\\', "/");
    if normalized.is_empty() || normalized.contains('\0') || (normalized.starts_with('/') || normalized.starts_with('~')) {
        return Err(Error::Message("Invalid attachment path".into()));
    }
    let normalized = normalized.strip_prefix("Attachments/").unwrap_or(&normalized);
    if normalized.split('/').any(|part| part.is_empty() || part == "." || part == ".." || part.contains(':')) {
        return Err(Error::Message("Attachment path cannot escape its root".into()));
    }
    let relative = Path::new(normalized);
    if relative.components().any(|part| !matches!(part, Component::Normal(_))) {
        return Err(Error::Message("Invalid attachment path components".into()));
    }
    let root = root(conn)?;
    let absolute_root = if root.is_absolute() { root } else { std::env::current_dir()?.join(root) };
    let canonical_root = canonical_existing_prefix(&absolute_root)?;
    let mut candidate = canonical_root.clone();
    for part in relative.components() {
        if let Component::Normal(segment) = part {
            candidate.push(segment);
        }
    }
    if !canonical_existing_prefix(&candidate)?.starts_with(&canonical_root) {
        return Err(Error::Message("Attachment symlink leaves its root".into()));
    }
    Ok(candidate)
}

fn canonical_existing_prefix(path: &Path) -> Result<PathBuf> {
    if fs::symlink_metadata(path).is_ok() {
        return Ok(path.canonicalize()?);
    }
    let parent = path.parent().ok_or_else(|| Error::Message("Invalid filesystem root".into()))?;
    let leaf = path.file_name().ok_or_else(|| Error::Message("Invalid filesystem name".into()))?;
    Ok(canonical_existing_prefix(parent)?.join(leaf))
}

pub(crate) fn sanitize_filename(raw: &str) -> String {
    let leaf = raw.rsplit(['/', '\\']).next().unwrap_or(raw);
    let cleaned: String = leaf.chars().filter(|ch| *ch != '\0')
        .map(|ch| if "<>:\"|?*".contains(ch) || ch.is_control() { '_' } else { ch })
        .collect();
    let cleaned = cleaned.trim().trim_end_matches(['.', ' ']);
    let cleaned = if cleaned.is_empty() { "attachment.bin" } else { cleaned };
    let stem = cleaned.split('.').next().unwrap_or(cleaned).to_ascii_uppercase();
    if ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"].contains(&stem.as_str()) {
        format!("_{cleaned}")
    } else {
        cleaned.to_owned()
    }
}

pub(crate) fn write_new(conn: &Connection, relative: &str, bytes: &[u8]) -> Result<PathBuf> {
    use std::io::Write;
    let path = resolved(conn, relative)?;
    let parent = path.parent().ok_or_else(|| Error::Message("Attachment has no parent directory".into()))?;
    fs::create_dir_all(parent)?;
    // Check again after creating ancestors, including platform-specific symlinks.
    let checked = resolved(conn, relative)?;
    let mut file = create_tracked(&checked)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(checked)
}

pub(crate) fn copy_new(conn: &Connection, source: &Path, relative: &str) -> Result<PathBuf> {
    let path = resolved(conn, relative)?;
    let parent = path.parent().ok_or_else(|| Error::Message("Attachment has no parent directory".into()))?;
    fs::create_dir_all(parent)?;
    let checked = resolved(conn, relative)?;
    let mut target = create_tracked(&checked)?;
    let mut source = fs::File::open(source)?;
    std::io::copy(&mut source, &mut target)?;
    target.sync_all()?;
    Ok(checked)
}

pub(crate) fn remap_ids(value: &mut serde_json::Value, replacements: &std::collections::HashMap<String, String>) {
    use std::collections::HashMap;
    // Swift decodes these fields as UUID: letter case must not retain the old owner.
    let typed: HashMap<uuid::Uuid, &String> = replacements.iter().filter_map(|(id, replacement)| {
        uuid::Uuid::parse_str(id).ok().map(|id| (id, replacement))
    }).collect();
    fn visit(value: &mut serde_json::Value, replacements: &HashMap<String, String>, typed: &HashMap<uuid::Uuid, &String>) {
        match value {
            serde_json::Value::Array(values) => {
                for value in values { visit(value, replacements, typed); }
            }
            serde_json::Value::Object(values) => {
                for (key, value) in values.iter_mut() {
                    if ["attachmentId", "previewAttachmentId", "thumbnailAttachmentId"].contains(&key.as_str()) {
                        let replacement = value.as_str().and_then(|id| replacements.get(id).or_else(|| {
                            uuid::Uuid::parse_str(id).ok().and_then(|id| typed.get(&id).copied())
                        }));
                        if let Some(replacement) = replacement {
                            *value = serde_json::Value::String(replacement.clone());
                        }
                    } else {
                        visit(value, replacements, typed);
                    }
                }
            }
            _ => {}
        }
    }
    visit(value, replacements, &typed);
}


/// Publish explicit bytes atomically, preserving the predecessor until SQL commit.
pub(crate) fn export_bytes(destination: &Path, bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    export_with(destination, None, true, |staged| {
        staged.write_all(bytes)?;
        Ok(())
    })
}

/// Publish a new export without overwriting a concurrently created destination.
pub(crate) fn export_bytes_new(destination: &Path, bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    export_with(destination, None, false, |staged| {
        staged.write_all(bytes)?;
        Ok(())
    })
}

/// Stream an explicit export, preserving atomic overwrite semantics and rollback.
pub(crate) fn export_copy(source: &Path, destination: &Path) -> Result<()> {
    let source_path = source.canonicalize()?;
    let source = fs::File::open(&source_path)?;
    if !source.metadata()?.is_file() {
        return Err(Error::Message("Export source must be a regular file".into()));
    }
    export_with(destination, Some(&source_path), true, move |staged| {
        let mut source = source;
        std::io::copy(&mut source, staged)?;
        // The source handle closes here, before Windows publication renames.
        Ok(())
    })
}

fn export_with(
    destination: &Path, source: Option<&Path>, replace: bool,
    writer: impl FnOnce(&mut fs::File) -> Result<()>,
) -> Result<()> {
    let effects = active_effects()?;
    let destination = if destination.is_absolute() {
        destination.to_path_buf()
    } else { std::env::current_dir()?.join(destination) };
    let parent = destination.parent().ok_or_else(|| Error::Message("Export destination has no parent".into()))?;
    let filename = destination.file_name().ok_or_else(|| Error::Message("Export destination has no filename".into()))?;
    fs::create_dir_all(parent)?;
    let parent = parent.canonicalize()?;
    let destination = parent.join(filename);
    if source.is_some_and(|source| destination.canonicalize().is_ok_and(|path| path.as_path() == source)) {
        return Err(Error::Message("Export destination is the attachment source".into()));
    }
    match fs::symlink_metadata(&destination) {
        Ok(_) if !replace => return Err(Error::Message("Export destination already exists".into())),
        Ok(metadata) if metadata.is_file() || metadata.file_type().is_symlink() => {},
        Ok(_) => return Err(Error::Message("Export destination must be a file".into())),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
        Err(error) => return Err(error.into()),
    }
    // The private directory reserves both staging and backup names on this volume.
    let directory = parent.join(format!(".aexus-export-{}", util::new_id()));
    fs::create_dir(&directory)?;
    let staging = directory.join("staged");
    let previous = directory.join("previous");
    let index = {
        let mut effects = effects.borrow_mut();
        let index = effects.exports.len();
        effects.exports.push(ExportPublication {
            destination: destination.clone(), directory, previous: previous.clone(),
            previous_moved: false, published: false, published_stamp: None,
        });
        index
    };
    let mut staged = fs::OpenOptions::new().write(true).create_new(true).open(&staging)?;
    writer(&mut staged)?;
    staged.sync_all()?;
    effects.borrow_mut().exports[index].published_stamp = Some(ExportFileStamp::new(&staged.metadata()?));
    drop(staged);
    // Recheck after the potentially long write before moving the existing entry.
    match fs::symlink_metadata(&destination) {
        Ok(_) if !replace => return Err(Error::Message("Export destination already exists".into())),
        Ok(metadata) if metadata.is_file() || metadata.file_type().is_symlink() => {
            fs::rename(&destination, &previous)?;
            effects.borrow_mut().exports[index].previous_moved = true;
        },
        Ok(_) => return Err(Error::Message("Export destination became a non-file entry".into())),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {},
        Err(error) => return Err(error.into()),
    }
    // Creating a hard link is atomic and refuses an existing filename, unlike
    // Unix rename. Fall back to an exclusive O_CREAT|O_EXCL copy on volumes
    // that do not support hard links (e.g., FAT32/exFAT/SMB).
    let publication = if replace {
        fs::rename(&staging, &destination)
    } else {
        match fs::hard_link(&staging, &destination) {
            Ok(()) => Ok(()),
            Err(error) if is_hard_link_unsupported(&error) => {
                publish_exclusive_copy(&staging, &destination, &effects, index)
            }
            Err(error) => Err(error),
        }
    };
    if let Err(error) = publication {
        let mut effects = effects.borrow_mut();
        if let Err(rollback) = effects.exports[index].rollback() {
            return Err(Error::Message(format!(
                "Export publication failed: {error}; its prior file is preserved at {}: {rollback}",
                previous.display(),
            )));
        }
        return Err(error.into());
    }
    effects.borrow_mut().exports[index].published = true;
    Ok(())
}

fn is_hard_link_unsupported(error: &std::io::Error) -> bool {
    if matches!(error.kind(), std::io::ErrorKind::Unsupported | std::io::ErrorKind::PermissionDenied) {
        return true;
    }
    #[cfg(unix)]
    {
        // ENOTSUP (45 macOS), EOPNOTSUPP (95 Linux / 102 macOS), EXDEV (18)
        matches!(error.raw_os_error(), Some(18 | 45 | 95 | 102))
    }
    #[cfg(windows)]
    {
        // ERROR_INVALID_FUNCTION (1), ERROR_NOT_SAME_DEVICE (17), ERROR_NOT_SUPPORTED (50)
        matches!(error.raw_os_error(), Some(1 | 17 | 50))
    }
    #[cfg(not(any(unix, windows)))]
    {
        false
    }
}

fn publish_exclusive_copy(
    staging: &Path,
    destination: &Path,
    effects: &Rc<RefCell<Effects>>,
    index: usize,
) -> std::io::Result<()> {
    let mut src = fs::File::open(staging)?;
    let mut dst = fs::OpenOptions::new().write(true).create_new(true).open(destination)?;
    let stamp = match std::io::copy(&mut src, &mut dst)
        .and_then(|_| dst.sync_all())
        .and_then(|_| dst.metadata())
    {
        Ok(meta) => ExportFileStamp::new(&meta),
        Err(error) => {
            drop(dst);
            let _ = fs::remove_file(destination);
            return Err(error);
        }
    };
    drop(dst);
    effects.borrow_mut().exports[index].published_stamp = Some(stamp);
    Ok(())
}
