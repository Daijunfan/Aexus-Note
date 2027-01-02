//! Native authentication orchestration. Passwords never leave Rust in an IPC response.
use std::sync::{Mutex, MutexGuard, TryLockError};

use serde::Serialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};
use zeroize::Zeroizing;

use crate::{auth::{AuthStatus, NativeAuth}, events, routing::Store};

/// Switching a database and switching its credential account must be one
/// publication. Acquire this guard before the Store, never the other way round.
pub(crate) struct AuthScope(Mutex<NativeAuth>);

impl AuthScope {
    pub(crate) fn new(auth: NativeAuth) -> Self {
        Self(Mutex::new(auth))
    }

    pub(crate) fn acquire(&self) -> Result<MutexGuard<'_, NativeAuth>, String> {
        self.0.try_lock().map_err(|error| match error {
            TryLockError::WouldBlock => "Finish the current authentication or workspace switch first.".to_owned(),
            TryLockError::Poisoned(_) => "The workspace credential service is unavailable.".to_owned(),
        })
    }
}

fn enabled(store: &Store) -> Result<bool, String> {
    Ok(store.execute_core("settings.get", json!({}))?["useBiometricsForLockedNotes"]
        .as_bool().unwrap_or(false))
}

fn status(app: &AppHandle, store: &Store) -> Result<AuthStatus, String> {
    let scope = app.state::<AuthScope>();
    // Each editor refreshes on replacement. Serialize these read-only probes
    // on their blocking workers; concurrent readers are not an auth error.
    let auth = scope.0.lock()
        .map_err(|_| "The workspace credential service is unavailable.".to_owned())?;
    store.require_current()?;
    let mut status = auth.status()?;
    status.enabled &= enabled(store)?;
    Ok(status)
}

fn interactive_allowed(_app: &AppHandle) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(_app) {
        return Err("Credential changes and authentication prompts are disabled during native audit.".to_owned());
    }
    if crate::lifecycle::is_global_barrier_pending(_app) {
        return Err("Wait for the workspace save barrier before changing authentication.".to_owned());
    }
    Ok(())
}

#[tauri::command]
pub(crate) async fn native_auth_status(app: AppHandle) -> Result<AuthStatus, String> {
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || status(&app, &store))
        .await.map_err(|error| error.to_string())?
}

#[tauri::command]
pub(crate) async fn enable_native_auth(
    app: AppHandle,
    password: String,
) -> Result<AuthStatus, String> {
    let password = Zeroizing::new(password);
    interactive_allowed(&app)?;
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        let scope = app.state::<AuthScope>();
        let auth = scope.acquire()?;
        interactive_allowed(&app)?;
        store.require_current()?;
        let valid = store.execute_core("security.verifyPassword", json!({
            "password": password.as_str(),
        }))?["valid"].as_bool() == Some(true);
        if !valid {
            return Err("The master password is incorrect.".to_owned());
        }
        let mut enrolled = auth.status()?;
        auth.store_verified(password.as_str())?;
        if let Err(error) = store.execute_core("settings.update", json!({
            "useBiometricsForLockedNotes": true,
        })) {
            if let Err(cleanup_error) = auth.delete() {
                events::native_error(&app, "native.auth.disable", None, &cleanup_error);
            }
            return Err(error);
        }
        events::changed(&app, "settings.update", None);
        events::changed(&app, "native.auth.changed", None);
        // Both durable steps succeeded. A later availability probe must not undo that result.
        enrolled.enabled = true;
        Ok(enrolled)
    })
    .await.map_err(|error| error.to_string())?
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct DisableNativeAuthResult {
    enabled: bool,
    credential_removed: bool,
}

#[tauri::command]
pub(crate) async fn disable_native_auth(app: AppHandle) -> Result<DisableNativeAuthResult, String> {
    interactive_allowed(&app)?;
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        let scope = app.state::<AuthScope>();
        let auth = scope.acquire()?;
        interactive_allowed(&app)?;
        store.require_current()?;
        // Disable the policy first, so a failed OS deletion cannot leave unlock enabled.
        store.execute_core("settings.update", json!({
            "useBiometricsForLockedNotes": false,
        }))?;
        events::changed(&app, "settings.update", None);
        let credential_removed = match auth.delete() {
            Ok(()) => true,
            Err(error) => {
                events::native_error(&app, "native.auth.disable", None, &error);
                false
            }
        };
        events::changed(&app, "native.auth.changed", None);
        Ok(DisableNativeAuthResult { enabled: false, credential_removed })
    })
    .await.map_err(|error| error.to_string())?
}

#[cfg(target_os = "windows")]
fn window_handle(window: &WebviewWindow) -> Result<Option<isize>, String> {
    Ok(Some(window.hwnd().map_err(|error| error.to_string())?.0 as isize))
}

#[cfg(not(target_os = "windows"))]
fn window_handle(_window: &WebviewWindow) -> Result<Option<isize>, String> {
    Ok(None)
}

#[tauri::command]
pub(crate) async fn unlock_note_native(
    app: AppHandle,
    window: WebviewWindow,
    id: String,
    reason: String,
) -> Result<Value, String> {
    interactive_allowed(&app)?;
    if id.trim().is_empty() || reason.trim().is_empty() {
        return Err("A note identifier and authentication reason are required.".to_owned());
    }
    let handle = window_handle(&window)?;
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        let scope = app.state::<AuthScope>();
        let auth = scope.acquire()?;
        interactive_allowed(&app)?;
        store.require_current()?;
        if !enabled(&store)? {
            return Err("Native authentication is disabled for locked notes.".to_owned());
        }
        // No database mutex is held while the OS asks the user to authenticate.
        let secret = auth.authenticate(&reason, handle)?;
        // A native prompt may outlive a lock, quit, or database replacement request.
        interactive_allowed(&app)?;
        // The user can disable this preference while the native prompt is open.
        if !enabled(&store)? {
            return Err("Native authentication was disabled before unlocking completed.".to_owned());
        }
        let result = store.execute_core("note.unlock", json!({
            "id": id,
            "password": secret.expose(),
        }))?;
        events::changed(&app, "note.unlock", Some(&id));
        if let Err(error) = crate::session_monitor::record_activity(&app) {
            events::native_error(&app, "session.activity", Some(&id), &error);
        }
        Ok(result)
    })
    .await.map_err(|error| error.to_string())?
}
