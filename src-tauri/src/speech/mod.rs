//! Saved-file speech recognition. No microphone input and no transcript persistence.
#[cfg(target_os = "macos")]
mod apple_file;
mod contracts;
mod job;
mod state;
mod target;
mod upload;
mod wav;
#[cfg(target_os = "windows")]
mod windows_file;

#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(target_os = "windows")]
#[path = "windows.rs"]
mod platform;
#[cfg(not(any(target_os = "macos", target_os = "windows")))]
#[path = "unsupported.rs"]
mod platform;

use tauri::{AppHandle, Manager, WebviewWindow};

use crate::routing::Store;
pub(crate) use contracts::{SpeechAppend, SpeechCapabilities, SpeechError, SpeechTarget, SpeechUpload};
pub(crate) use state::SpeechState;

fn interactive_allowed(app: &AppHandle) -> Result<(), SpeechError> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) {
        return Err(SpeechError::new("auditDisabled", "Speech recognition is disabled during native audit."));
    }
    if crate::lifecycle::is_global_barrier_pending(app) {
        return Err(SpeechError::new("workspaceBusy", "The workspace is closing or locking its note sessions."));
    }
    Ok(())
}

fn editor_owner(window: &WebviewWindow) -> Result<String, SpeechError> {
    let label = window.label();
    if label == "main" || label == "quick-note" || label.strip_prefix("note-").is_some_and(|id| uuid::Uuid::parse_str(id).is_ok()) {
        Ok(label.to_owned())
    } else {
        Err(SpeechError::new("invalidWindow", "Transcription requires an editable note window."))
    }
}

#[tauri::command]
pub(crate) async fn native_speech_capabilities(app: AppHandle, locale: Option<String>) -> Result<SpeechCapabilities, SpeechError> {
    let locale = contracts::normalize_locale(locale)?;
    let generation = app.state::<SpeechState>().generation();
    tauri::async_runtime::spawn_blocking(move || {
        let mut capability = platform::capabilities(locale.as_deref())?;
        capability.session_generation = generation;
        Ok(capability)
    })
        .await.map_err(|error| SpeechError::new("serviceUnavailable", error.to_string()))?
}

#[tauri::command]
pub(crate) async fn speech_begin_upload(
    app: AppHandle, window: WebviewWindow, target: SpeechTarget, total_bytes: Option<u64>,
    locale: Option<String>, session_generation: String,
) -> Result<SpeechUpload, SpeechError> {
    interactive_allowed(&app)?;
    let owner = editor_owner(&window)?;
    let locale = contracts::normalize_locale(locale)?;
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<SpeechState>().begin(&app, &app.state::<Store>(), owner, contracts::UploadRequest {
            target, total_bytes, locale, session_generation,
        })
    }).await.map_err(|error| SpeechError::new("serviceUnavailable", error.to_string()))?
}

#[tauri::command]
pub(crate) async fn speech_append_audio(
    app: AppHandle, window: WebviewWindow, job_id: String, offset: u64, data_base64: String,
) -> Result<SpeechAppend, SpeechError> {
    interactive_allowed(&app)?;
    let owner = editor_owner(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<SpeechState>().append(&owner, &job_id, offset, &data_base64)
    }).await.map_err(|error| SpeechError::new("serviceUnavailable", error.to_string()))?
}

#[tauri::command]
pub(crate) async fn speech_start(app: AppHandle, window: WebviewWindow, job_id: String) -> Result<(), SpeechError> {
    interactive_allowed(&app)?;
    let owner = editor_owner(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<SpeechState>().start(app.state::<Store>().inner().clone(), &owner, &job_id)
    }).await.map_err(|error| SpeechError::new("serviceUnavailable", error.to_string()))?
}

#[tauri::command]
pub(crate) async fn speech_cancel(app: AppHandle, window: WebviewWindow, job_id: String) -> Result<(), SpeechError> {
    let owner = editor_owner(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<SpeechState>().cancel(&owner, &job_id)
    }).await.map_err(|error| SpeechError::new("serviceUnavailable", error.to_string()))?
}
