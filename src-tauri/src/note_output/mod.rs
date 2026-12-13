//! Authorized note output and independent editor windows. No frontend HTML is accepted.
mod document;
mod quick_note;
#[cfg(target_os = "windows")]
mod renderer;
mod windows;
#[cfg(target_os = "macos")]
mod macos_pdf;

#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(target_os = "windows")]
#[path = "win32.rs"]
mod platform;
#[cfg(not(any(target_os = "macos", target_os = "windows")))]
#[path = "unsupported.rs"]
mod platform;

use base64::Engine;
use serde::Serialize;
use tauri::{AppHandle, Manager, WebviewWindow};

use crate::routing::Store;

pub(crate) use quick_note::{QuickNoteOpen, QuickNoteWindowState};
pub(crate) use windows::NoteWindowResult;

#[tauri::command]
pub(crate) async fn open_note_window(app: AppHandle, id: String) -> Result<NoteWindowResult, String> {
    windows::open(app, id).await
}

#[tauri::command]
pub(crate) async fn open_quick_note_window(
    app: AppHandle,
    window: WebviewWindow,
    id: String,
) -> Result<NoteWindowResult, String> {
    windows::open_quick(app, window.label().to_owned(), id).await
}

#[tauri::command]
pub(crate) fn pending_quick_note_opens(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<Vec<QuickNoteOpen>, String> {
    quick_note::pending_opens(&app, &window)
}

#[tauri::command]
pub(crate) async fn complete_quick_note_open(
    app: AppHandle,
    window: WebviewWindow,
    request_id: String,
    error: Option<String>,
) -> Result<(), String> {
    quick_note::complete_open(&app, &window, &request_id, error).await
}

#[tauri::command]
pub(crate) async fn current_quick_note_owner(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<Option<String>, String> {
    if !crate::lifecycle::is_editor_window(window.label()) {
        return Err("Only an editor window can read the quick-note owner.".to_owned());
    }
    quick_note::current_owner(&app).await
}

pub(crate) fn reset_quick_note_owner(app: &AppHandle) -> Result<(), String> {
    quick_note::reset_owner(app)
}

pub(crate) fn on_window_destroyed(app: &AppHandle, label: &str) {
    quick_note::window_destroyed(app, label);
}

pub(crate) fn cancel_pending_quick_note_opens(app: &AppHandle, reason: &str) -> Result<(), String> {
    quick_note::cancel_pending(app, reason)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct NotePdfFile {
    id: String,
    filename: String,
    format: &'static str,
    mime_type: &'static str,
    is_base64: bool,
    data: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct NotePrintResult {
    id: String,
    dialog_opened: bool,
    window_label: Option<String>,
}

/// Output windows must never appear during the background native audit.
fn interactive_allowed(_app: &AppHandle) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(_app) {
        return Err("Printing and additional note windows are disabled during native audit.".to_owned());
    }
    Ok(())
}

async fn prepare(app: &AppHandle, store: &Store, id: String) -> Result<document::NoteOutput, String> {
    let reader = store.clone();
    let english = crate::menu::is_english(app);
    let note = tauri::async_runtime::spawn_blocking(move || document::prepare(&reader, &id, english))
        .await.map_err(|error| format!("The note output task failed: {error}"))??;
    store.require_current()?;
    Ok(note)
}

#[tauri::command]
pub(crate) async fn export_note_pdf(app: AppHandle, id: String) -> Result<NotePdfFile, String> {
    let store = app.state::<Store>().snapshot();
    let english = crate::menu::is_english(&app);
    let note = prepare(&app, &store, id).await?;
    let filename = document::pdf_filename(&note.title, english);
    let bytes = platform::export_pdf(&app, note.spans, note.title).await?;
    store.require_current()?;
    Ok(NotePdfFile {
        id: note.id,
        filename,
        format: "pdf",
        mime_type: "application/pdf",
        is_base64: true,
        data: base64::engine::general_purpose::STANDARD.encode(bytes),
    })
}

#[tauri::command]
pub(crate) async fn print_note(app: AppHandle, id: String) -> Result<NotePrintResult, String> {
    interactive_allowed(&app)?;
    let store = app.state::<Store>().snapshot();
    let note = prepare(&app, &store, id).await?;
    let window_label = platform::print(&app, note.spans, note.title).await?;
    // This acknowledges the native dialog request only, never a printed or saved document.
    Ok(NotePrintResult { id: note.id, dialog_opened: true, window_label })
}
