//! Native selection for the GUI's independent workspace. Supports the default
//! app-data directory, isolated imported workspace copies, and user-selected
//! custom storage directories. External CLI/env overrides never consult these files.
use std::{
    env, fs,
    io::{ErrorKind, Read, Write},
    path::{Component, Path, PathBuf},
    sync::{Arc, Mutex},
};

use aexus_note_core::{default_database_path, AexusStore};
use tempfile::NamedTempFile;
use uuid::Uuid;

const SELECTION_FILE: &str = "workspace-selection-v1";
const STORAGE_DIR_FILE: &str = "storage-directory-v1";
const IMPORTS: &str = "ImportedWorkspaces";
const DATABASE: &str = "AexusNotes.sqlite";
const PREFIX: &str = "Imported-";
const LABEL_BYTES: usize = PREFIX.len() + 36;
const MAX_STORAGE_DIR_BYTES: u64 = 4096;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum StorageSelection {
    Default,
    Imported(String),
    Custom(PathBuf),
}

#[derive(Clone)]
pub(crate) struct Selector(Option<Arc<Managed>>);

struct Managed {
    data: PathBuf,
    root: PathBuf,
    selected: Mutex<StorageSelection>,
}

impl Selector {
    pub(crate) fn open(explicit: Option<PathBuf>) -> Result<(Self, AexusStore), String> {
        if let Some(path) = explicit {
            return Self::external(path);
        }

        // Let the core expand the override exactly as it does for the CLI.
        let default = default_database_path();
        if env::var_os("AEXUS_DB_PATH").is_some_and(|value| !value.is_empty()) {
            return Self::external(default);
        }
        if !default.is_absolute() || default.components().any(|part| matches!(part, Component::ParentDir)) {
            return Err("The independent application data directory is unavailable.".to_owned());
        }
        if env::var_os("AEXUS_ATTACHMENTS_DIR").is_some_and(|value| !value.is_empty()) {
            return Self::external(default);
        }

        let parent = default.parent().ok_or_else(|| "The default workspace has no parent.".to_owned())?;
        fs::create_dir_all(parent).map_err(|error| format!("Cannot prepare application data: {error}"))?;
        let data = canonical_directory(parent)?;
        let root = data.join(IMPORTS);

        let selection = read_active_selection(&data)?;
        // A malformed selector or missing custom/imported workspace is an error.
        // Never silently fall back to the default database as a recovery side effect.
        let store = match &selection {
            StorageSelection::Custom(dir) => AexusStore::open_managed_custom_dir(dir),
            StorageSelection::Imported(label) => {
                require_unchanged_directory(&root)?;
                AexusStore::open_managed_import(&root.join(label).join(DATABASE), &root)
            }
            StorageSelection::Default => AexusStore::open_managed_default(),
        }.map_err(|error| format!("Cannot open the selected workspace: {error}"))?;
        let managed = Managed { data, root, selected: Mutex::new(selection) };
        Ok((Self(Some(Arc::new(managed))), store))
    }

    fn external(path: PathBuf) -> Result<(Self, AexusStore), String> {
        let store = AexusStore::open(path).map_err(|error| error.to_string())?;
        Ok((Self(None), store))
    }

    fn managed(&self) -> Result<&Managed, String> {
        self.0.as_deref().ok_or_else(|| {
            "Workspace switching is unavailable with an explicit database or attachment directory.".to_owned()
        })
    }

    pub(crate) fn is_managed(&self) -> bool {
        self.0.is_some()
    }

    pub(crate) fn default_dir(&self) -> Result<&Path, String> {
        let managed = self.managed()?;
        require_unchanged_directory(&managed.data)?;
        Ok(&managed.data)
    }

    pub(crate) fn current_selection(&self) -> Result<StorageSelection, String> {
        let managed = self.managed()?;
        managed
            .selected
            .lock()
            .map(|guard| guard.clone())
            .map_err(|_| "Workspace selection is unavailable after a failed operation.".to_owned())
    }

    pub(crate) fn managed_root(&self) -> Result<&Path, String> {
        let managed = self.managed()?;
        require_unchanged_directory(&managed.data)?;
        // The core allocates this directory on the first isolated import.
        match fs::symlink_metadata(&managed.root) {
            Ok(_) => require_unchanged_directory(&managed.root)?,
            Err(error) if error.kind() == ErrorKind::NotFound => {}
            Err(error) => return Err(format!("Cannot inspect the managed workspace root: {error}")),
        }
        Ok(&managed.root)
    }

    /// Call with pending.store().path() while holding the shared Store lock.
    /// Once this returns Ok, commit and swap the candidate without another
    /// fallible step. A failure leaves the previous selection in place.
    pub(crate) fn persist(&self, db_path: &Path) -> Result<(), String> {
        let managed = self.managed()?;
        let root = self.managed_root()?;
        require_unchanged_directory(root)?;
        let directory = db_path.parent().ok_or_else(invalid_selection)?;
        let label = directory.file_name().and_then(|name| name.to_str()).ok_or_else(invalid_selection)?;
        validate_label(label)?;
        let expected = root.join(label).join(DATABASE);
        if db_path.as_os_str() != expected.as_os_str() {
            return Err(invalid_selection());
        }
        require_unchanged_directory(directory)?;
        let metadata = fs::symlink_metadata(db_path)
            .map_err(|error| format!("Cannot inspect the imported database: {error}"))?;
        require_regular(&metadata)?;

        let mut selected = managed.selected.lock()
            .map_err(|_| "Workspace selection is unavailable after a failed operation.".to_owned())?;
        if read_active_selection(&managed.data)? != *selected {
            return Err("The workspace selection changed elsewhere. Reopen the application before importing.".to_owned());
        }
        let destination = managed.data.join(SELECTION_FILE);
        let next = label.to_owned();
        write_atomic_file(&managed.data, &destination, next.as_bytes())
            .map_err(|error| format!("Cannot activate the imported workspace: {error}"))?;
        remove_if_exists(&managed.data.join(STORAGE_DIR_FILE))
            .map_err(|error| format!("Cannot clear previous custom storage pointer: {error}"))?;
        *selected = StorageSelection::Imported(next);
        Ok(())
    }

    /// Persist a user-selected custom storage directory atomically.
    /// If `target_dir` resolves to the default app-data directory, resets cleanly to Default.
    pub(crate) fn persist_custom_dir(&self, target_dir: &Path) -> Result<(), String> {
        let managed = self.managed()?;
        require_unchanged_directory(&managed.data)?;
        let canonical = canonical_directory(target_dir)?;
        if canonical == managed.data {
            return self.reset_to_default();
        }
        let raw = canonical
            .to_str()
            .ok_or_else(|| "Custom storage directory path must be valid UTF-8.".to_owned())?;
        if raw.is_empty() || raw.len() as u64 > MAX_STORAGE_DIR_BYTES {
            return Err("Custom storage directory path is too long or empty.".to_owned());
        }

        let mut selected = managed.selected.lock()
            .map_err(|_| "Workspace selection is unavailable after a failed operation.".to_owned())?;
        if read_active_selection(&managed.data)? != *selected {
            return Err("The workspace selection changed elsewhere. Reopen the application before changing storage.".to_owned());
        }
        let destination = managed.data.join(STORAGE_DIR_FILE);
        write_atomic_file(&managed.data, &destination, raw.as_bytes())
            .map_err(|error| format!("Cannot save the custom storage directory: {error}"))?;
        remove_if_exists(&managed.data.join(SELECTION_FILE))
            .map_err(|error| format!("Cannot clear previous imported workspace pointer: {error}"))?;
        *selected = StorageSelection::Custom(canonical);
        Ok(())
    }

    /// Reset storage selection back to the default application data directory.
    pub(crate) fn reset_to_default(&self) -> Result<(), String> {
        let managed = self.managed()?;
        require_unchanged_directory(&managed.data)?;
        let mut selected = managed.selected.lock()
            .map_err(|_| "Workspace selection is unavailable after a failed operation.".to_owned())?;
        if read_active_selection(&managed.data)? != *selected {
            return Err("The workspace selection changed elsewhere. Reopen the application before resetting storage.".to_owned());
        }
        remove_if_exists(&managed.data.join(STORAGE_DIR_FILE))
            .map_err(|error| format!("Cannot remove custom storage pointer: {error}"))?;
        remove_if_exists(&managed.data.join(SELECTION_FILE))
            .map_err(|error| format!("Cannot remove imported workspace pointer: {error}"))?;
        *selected = StorageSelection::Default;
        Ok(())
    }
}

fn write_atomic_file(parent: &Path, destination: &Path, bytes: &[u8]) -> Result<(), String> {
    let mut staged = NamedTempFile::new_in(parent)
        .map_err(|error| format!("Cannot stage selection file: {error}"))?;
    staged
        .write_all(bytes)
        .and_then(|()| staged.as_file().sync_all())
        .map_err(|error| format!("Cannot write selection file: {error}"))?;
    staged
        .persist(destination)
        .map_err(|error| format!("Cannot publish selection file: {error}"))?;
    Ok(())
}

fn remove_if_exists(path: &Path) -> std::io::Result<()> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

fn read_active_selection(data_dir: &Path) -> Result<StorageSelection, String> {
    if let Some(custom_dir) = read_storage_dir(&data_dir.join(STORAGE_DIR_FILE))? {
        return Ok(StorageSelection::Custom(custom_dir));
    }
    if let Some(label) = read_selection(&data_dir.join(SELECTION_FILE))? {
        return Ok(StorageSelection::Imported(label));
    }
    Ok(StorageSelection::Default)
}

fn read_storage_dir(path: &Path) -> Result<Option<PathBuf>, String> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("Cannot inspect the saved custom storage directory: {error}")),
    };
    require_regular(&metadata)?;
    if metadata.len() == 0 || metadata.len() > MAX_STORAGE_DIR_BYTES {
        return Err("The saved custom storage directory pointer is invalid.".to_owned());
    }
    let mut raw = String::new();
    fs::File::open(path)
        .and_then(|file| file.take(MAX_STORAGE_DIR_BYTES + 1).read_to_string(&mut raw))
        .map_err(|error| format!("Cannot read the saved custom storage directory: {error}"))?;
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("The saved custom storage directory pointer is empty.".to_owned());
    }
    let dir = PathBuf::from(trimmed);
    if !dir.is_absolute() || dir.components().any(|part| matches!(part, Component::ParentDir)) {
        return Err("The saved custom storage directory must be an absolute path.".to_owned());
    }
    Ok(Some(canonical_directory(&dir)?))
}

fn read_selection(path: &Path) -> Result<Option<String>, String> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("Cannot inspect the saved workspace selection: {error}")),
    };
    require_regular(&metadata)?;
    if metadata.len() != LABEL_BYTES as u64 {
        return Err(invalid_selection());
    }
    let mut label = String::with_capacity(LABEL_BYTES);
    fs::File::open(path)
        .and_then(|file| file.take((LABEL_BYTES + 1) as u64).read_to_string(&mut label))
        .map_err(|error| format!("Cannot read the saved workspace selection: {error}"))?;
    validate_label(&label)?;
    Ok(Some(label))
}

fn validate_label(label: &str) -> Result<(), String> {
    let id = label.strip_prefix(PREFIX).and_then(|value| Uuid::parse_str(value).ok())
        .ok_or_else(invalid_selection)?;
    if label != format!("{PREFIX}{}", id.hyphenated().to_string().to_ascii_uppercase()) {
        return Err(invalid_selection());
    }
    Ok(())
}

fn invalid_selection() -> String {
    "The saved workspace selection does not identify a valid managed import.".to_owned()
}

pub(super) fn canonical_directory(path: &Path) -> Result<PathBuf, String> {
    let metadata = fs::symlink_metadata(path)
        .map_err(|error| format!("Cannot inspect workspace directory {}: {error}", path.display()))?;
    if !metadata.is_dir() || is_link(&metadata) {
        return Err(format!("Expected a private workspace directory at {}.", path.display()));
    }
    path.canonicalize().map_err(|error| format!("Cannot resolve workspace directory: {error}"))
}

fn require_unchanged_directory(path: &Path) -> Result<(), String> {
    if canonical_directory(path)? != path {
        return Err("The managed workspace directory changed.".to_owned());
    }
    Ok(())
}

fn require_regular(metadata: &fs::Metadata) -> Result<(), String> {
    if !metadata.is_file() || is_link(metadata) {
        return Err(invalid_selection());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if metadata.nlink() != 1 {
            return Err(invalid_selection());
        }
    }
    Ok(())
}

#[cfg(windows)]
fn is_link(metadata: &fs::Metadata) -> bool {
    use std::os::windows::fs::MetadataExt;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0400;
    metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
}

#[cfg(not(windows))]
fn is_link(metadata: &fs::Metadata) -> bool {
    metadata.file_type().is_symlink()
}
