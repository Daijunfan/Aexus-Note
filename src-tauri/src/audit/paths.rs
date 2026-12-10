//! Audit input and output must belong to one pre-existing Manager directory.
use std::{
    ffi::OsString,
    fs,
    io::ErrorKind,
    path::{Component, Path, PathBuf},
};

const ROOT_PREFIX: &str = "aexus-cross-manager-";

pub(super) struct IsolatedFile {
    pub(super) path: PathBuf,
    pub(super) root: PathBuf,
}

#[cfg(not(target_os = "windows"))]
fn temporary_base(path: &Path, purpose: &str) -> Result<PathBuf, String> {
    if path.starts_with("/tmp") {
        Ok(PathBuf::from("/tmp"))
    } else if cfg!(target_os = "macos") && path.starts_with("/private/tmp") {
        Ok(PathBuf::from("/private/tmp"))
    } else {
        Err(format!("{purpose} must be under /tmp/{ROOT_PREFIX}*."))
    }
}

#[cfg(target_os = "windows")]
fn temporary_base(path: &Path, purpose: &str) -> Result<PathBuf, String> {
    let temporary = std::env::temp_dir();
    if !temporary.is_absolute() {
        return Err("The Windows temporary directory must be absolute.".to_owned());
    }
    // write_report revalidates a canonical path, which can have a verbatim
    // drive prefix even when the original environment value did not.
    // Verbatim paths treat '/' as data; joining a leaf containing it may
    // reinterpret it as a separator. Inspect the original components first.
    if path.components().any(|part| {
        matches!(part, Component::Normal(name) if name.to_string_lossy().contains('/'))
    }) {
        return Err(format!("{purpose} contains a verbatim separator."));
    }
    let canonical = temporary.canonicalize().map_err(|error| error.to_string())?;
    for base in [&temporary, &canonical] {
        if let Ok(relative) = path.strip_prefix(base) {
            for component in relative.components() {
                let Component::Normal(name) = component else {
                    return Err(format!("{purpose} has an invalid Windows path component."));
                };
                let name = name.to_str().ok_or_else(|| format!("{purpose} is not valid Unicode."))?;
                if name.contains(':') || name.ends_with(['.', ' ']) {
                    return Err(format!("{purpose} cannot name a stream or ambiguous Windows path."));
                }
            }
            return Ok(base.clone());
        }
    }
    Err(format!("{purpose} must be in a {ROOT_PREFIX}* directory under Windows Temp."))
}

#[cfg(target_os = "windows")]
fn is_link(metadata: &fs::Metadata) -> bool {
    use std::os::windows::fs::MetadataExt;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
    metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
}

#[cfg(not(target_os = "windows"))]
fn is_link(metadata: &fs::Metadata) -> bool {
    metadata.file_type().is_symlink()
}

pub(super) fn isolated_file(raw: OsString, purpose: &str) -> Result<IsolatedFile, String> {
    let path = PathBuf::from(raw);
    if !path.is_absolute() || path.components().any(|component| {
        matches!(component, Component::ParentDir | Component::CurDir)
    }) {
        return Err(format!("{purpose} must be an absolute isolated path without traversal."));
    }
    let temporary = temporary_base(&path, purpose)?;
    let relative = path.strip_prefix(&temporary).map_err(|error| error.to_string())?;
    let mut components = relative.components();
    let Some(Component::Normal(directory)) = components.next() else {
        return Err(format!("{purpose} has no isolated manager directory."));
    };
    let directory_name = directory.to_str().unwrap_or_default();
    if !directory_name.starts_with(ROOT_PREFIX) || directory_name.len() <= ROOT_PREFIX.len()
        || components.next().is_none()
    {
        return Err(format!("{purpose} must name a file in a {ROOT_PREFIX}* directory."));
    }
    let lexical_root = temporary.join(directory);
    let root_metadata = fs::symlink_metadata(&lexical_root)
        .map_err(|error| format!("The isolated manager directory must already exist: {error}"))?;
    if !root_metadata.is_dir() || is_link(&root_metadata) {
        return Err("The isolated manager root must be a real directory.".to_owned());
    }
    let temporary = temporary.canonicalize().map_err(|error| error.to_string())?;
    let root = lexical_root.canonicalize().map_err(|error| error.to_string())?;
    if root.parent() != Some(temporary.as_path()) {
        return Err("The isolated manager directory escaped the temporary root.".to_owned());
    }
    let parent = path.parent().ok_or_else(|| format!("{purpose} has no parent."))?;
    let mut cursor = lexical_root.clone();
    for part in parent.strip_prefix(&lexical_root).map_err(|error| error.to_string())?.components() {
        let Component::Normal(name) = part else {
            return Err(format!("{purpose} has an invalid parent directory."));
        };
        cursor.push(name);
        let metadata = fs::symlink_metadata(&cursor)
            .map_err(|error| format!("{purpose} directory must already exist: {error}"))?;
        if !metadata.is_dir() || is_link(&metadata) {
            return Err(format!("{purpose} cannot traverse a link or reparse directory."));
        }
    }
    let parent = parent.canonicalize()
        .map_err(|error| format!("{purpose} parent must already exist: {error}"))?;
    if !parent.starts_with(&root) {
        return Err(format!("{purpose} escaped its isolated manager directory."));
    }
    let filename = path.file_name().ok_or_else(|| format!("{purpose} has no filename."))?;
    let path = parent.join(filename);
    if path.parent() != Some(parent.as_path()) || path.file_name() != Some(filename) {
        return Err(format!("{purpose} has an ambiguous filename."));
    }
    match fs::symlink_metadata(&path) {
        Ok(metadata) if !metadata.is_file() || is_link(&metadata) => {
            return Err(format!("{purpose} must be a regular file, never a link."));
        }
        Ok(_) => {}
        Err(error) if error.kind() == ErrorKind::NotFound => {}
        Err(error) => return Err(format!("Cannot inspect {purpose}: {error}")),
    }
    Ok(IsolatedFile { path, root })
}
