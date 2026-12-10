//! Read-only native conversion and authorized RTF export.
use std::path::PathBuf;

use base64::{engine::general_purpose::STANDARD, Engine as _};
use serde_json::{json, Value};
use tauri::State;

use crate::{rich_text, routing::Store};

fn selected_path(path: String) -> Result<PathBuf, String> {
    let path = PathBuf::from(path);
    if !path.is_absolute() {
        return Err("Select an absolute source path for native rich-text conversion.".to_owned());
    }
    Ok(path)
}

#[tauri::command]
pub(crate) async fn native_import_rich_text(path: String) -> Result<Value, String> {
    let path = selected_path(path)?;
    tauri::async_runtime::spawn_blocking(move || rich_text::import_file(&path))
        .await.map_err(|error| format!("Rich-text import could not finish: {error}"))?
}

#[tauri::command]
pub(crate) async fn native_convert_rich_text_folder(path: String) -> Result<Value, String> {
    let path = selected_path(path)?;
    tauri::async_runtime::spawn_blocking(move || rich_text::convert_directory(&path))
        .await.map_err(|error| format!("Rich-text folder conversion could not finish: {error}"))?
}

#[tauri::command]
pub(crate) async fn native_export_rich_text(
    state: State<'_, Store>,
    note_id: String,
) -> Result<Value, String> {
    let store = state.snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        // note.get enforces the current store session; export_spans additionally
        // rejects deleted/redacted notes before native framework conversion.
        let note = store.execute_core("note.get", json!({ "id": note_id }))?;
        let data = rich_text::export_rtf(&note)?;
        store.require_current()?;
        let title = note.get("title").and_then(Value::as_str).unwrap_or("Untitled");
        let filename = suggested_filename(title);
        Ok(json!({
            "id": note["id"],
            "filename": filename,
            "format": "rtf",
            "mimeType": "application/rtf",
            "isBase64": true,
            "data": STANDARD.encode(data),
        }))
    })
    .await.map_err(|error| format!("Rich-text export could not finish: {error}"))?
}

fn suggested_filename(title: &str) -> String {
    let title: String = title.chars().map(|character| {
        if character.is_control() || matches!(character, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*') {
            '_'
        } else {
            character
        }
    }).collect();
    let title = title.trim().trim_end_matches(['.', ' ']);
    let title = if title.is_empty() { "Untitled" } else { title };
    format!("{title}.rtf")
}
