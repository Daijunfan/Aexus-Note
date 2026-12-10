//! Native RTF conversion matching ImportExportService.swift's plain-text import
//! and paragraph-based RTF export. These helpers never access the note database.

pub(crate) mod document;
#[cfg(target_os = "macos")]
pub(crate) mod macos;
#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "windows")]
mod windows_control;
#[cfg(target_os = "windows")]
mod windows_stream;

#[cfg(target_os = "macos")]
use macos as platform;
#[cfg(target_os = "windows")]
use windows as platform;

use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::fs;
use std::path::Path;

/// Decode a selected RTF / RTFD source without changing the source or database.
/// The caller passes both fields to the existing note.create transaction.
pub(crate) fn import_file(path: &Path) -> Result<Value, String> {
    let extension = extension(path);
    if extension != "rtf" && extension != "rtfd" {
        return Err("Native rich-text import requires an RTF file or RTFD package.".into());
    }
    let text = platform::read_text(path, &extension)?;
    let document = document::from_plain_text(&text);
    let derived_title = text
        .split('\n')
        .map(str::trim)
        .find(|line| !line.is_empty())
        .unwrap_or("New Note");
    let title = if derived_title == "New Note" {
        path.file_stem()
            .map(|name| name.to_string_lossy().into_owned())
            .unwrap_or_else(|| "New Note".into())
    } else {
        derived_title.to_owned()
    };
    Ok(json!({"title": title, "document": document}))
}

/// Preconvert all rich-text members before note.importFolder opens its one
/// transaction. Keys deliberately match core notes/import_folder.rs.
pub(crate) fn convert_directory(root: &Path) -> Result<Value, String> {
    if !root.is_dir() {
        return Err("Import folder path must name a directory.".into());
    }
    let mut converted = Map::new();
    let mut visited = HashSet::from([
        root.canonicalize().map_err(|error| error.to_string())?,
    ]);
    let mut stack = vec![sorted_entries(root)?.into_iter()];
    while let Some(frame) = stack.last_mut() {
        let Some(entry) = frame.next() else {
            stack.pop();
            continue;
        };
        if entry.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        let path = entry.path();
        let file_type = entry.file_type().map_err(|error| error.to_string())?;
        if file_type.is_symlink() && path.is_dir() {
            continue;
        }
        let extension = extension(&path);
        if file_type.is_dir() && extension != "rtfd" {
            let canonical = path.canonicalize().map_err(|error| error.to_string())?;
            if !visited.insert(canonical) {
                return Err("Import folder contains a directory cycle.".into());
            }
            stack.push(sorted_entries(&path)?.into_iter());
        } else if extension == "rtf" || extension == "rtfd" {
            let relative = path
                .strip_prefix(root)
                .map_err(|_| "Import path leaves its selected directory.".to_owned())?
                .to_string_lossy()
                .replace('\\', "/");
            let document = import_file(&path)
                .map_err(|error| format!("Cannot convert {relative}: {error}"))?;
            converted.insert(relative, document);
        }
    }
    Ok(Value::Object(converted))
}

/// Export a fresh note projection obtained through the store's live authorization
/// checks. Client-supplied document objects are not an authorization mechanism.
pub(crate) fn export_rtf(authorized_note: &Value) -> Result<Vec<u8>, String> {
    let spans = document::export_spans(authorized_note)?;
    platform::write_rtf(&spans)
}

fn extension(path: &Path) -> String {
    path.extension()
        .and_then(|value| value.to_str())
        .unwrap_or("")
        .to_ascii_lowercase()
}

fn sorted_entries(path: &Path) -> Result<Vec<fs::DirEntry>, String> {
    let mut entries = fs::read_dir(path)
        .map_err(|error| error.to_string())?
        .collect::<std::io::Result<Vec<_>>>()
        .map_err(|error| error.to_string())?;
    entries.sort_by_key(|entry| entry.file_name());
    Ok(entries)
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
mod platform {
    use super::document::ExportSpan;
    use std::path::Path;

    pub(super) fn read_text(_path: &Path, _extension: &str) -> Result<String, String> {
        Err("Native RTF conversion requires macOS or Windows.".into())
    }

    pub(super) fn write_rtf(_spans: &[ExportSpan]) -> Result<Vec<u8>, String> {
        Err("Native RTF conversion requires macOS or Windows.".into())
    }
}
