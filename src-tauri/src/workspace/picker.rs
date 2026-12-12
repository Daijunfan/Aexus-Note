//! The renderer receives only display text and a single-use selection key.
use std::{path::{Path, PathBuf}, sync::Mutex};

use aexus_note_core::ImportFileId;
use serde::Serialize;
use tauri::{AppHandle, Manager, WebviewWindow};
use tauri_plugin_dialog::DialogExt;

use crate::routing::Store;
use super::Selector;

pub(super) struct Source {
    token: String,
    original: PathBuf,
    path: PathBuf,
    identity: ImportFileId,
    pub(super) store: Store,
}

impl Source {
    fn capture(original: PathBuf, store: Store) -> Result<Self, String> {
        // Inspect the chosen leaf before resolving its parent. Canonicalizing
        // first would accidentally accept a redirected database or hard link.
        let identity = ImportFileId::read(&original).map_err(|error| error.to_string())?;
        let path = original.canonicalize().map_err(|error| error.to_string())?;
        let source = Self { token: uuid::Uuid::new_v4().to_string(), original, path, identity, store };
        source.verified_path()?;
        Ok(source)
    }

    pub(super) fn verify_snapshot(&self, captured: &ImportFileId) -> Result<(), String> {
        // The source might have been swapped during staging and then restored.
        // Compare the actual snapshot's identity, not just two pathname probes.
        if captured != &self.identity {
            return Err("The imported file differs from your selection. Select the database again.".to_owned());
        }
        self.verified_path()?;
        Ok(())
    }

    pub(super) fn verified_path(&self) -> Result<&Path, String> {
        let changed = || "The selected database changed. Select it again before importing.".to_owned();
        if self.original.canonicalize().map_err(|_| changed())? != self.path
            || ImportFileId::read(&self.original).map_err(|_| changed())? != self.identity
            || ImportFileId::read(&self.path).map_err(|_| changed())? != self.identity
        {
            return Err(changed());
        }
        Ok(&self.path)
    }
}

#[derive(Default)]
pub(crate) struct Picker(Mutex<Option<Source>>);

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Selection {
    token: String,
    source_path: String,
}

pub(super) fn permitted(app: &AppHandle, window: &WebviewWindow) -> Result<(), String> {
    if window.label() != "main" && window.label() != crate::settings_window::LABEL {
        return Err("Import a workspace from Settings.".to_owned());
    }
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) {
        return Err("Workspace selection is disabled during native audit.".to_owned());
    }
    if !app.state::<Selector>().is_managed() {
        return Err("Restart without a database or attachment path override to select a managed workspace.".to_owned());
    }
    Ok(())
}

fn idle(app: &AppHandle) -> Result<(), String> {
    if crate::lifecycle::is_global_barrier_pending(app) {
        return Err("Wait until the current workspace operation finishes.".to_owned());
    }
    Ok(())
}

impl Picker {
    fn replace(&self, source: Option<Source>) -> Result<(), String> {
        *self.0.lock().map_err(|_| "The database picker is unavailable.".to_owned())? = source;
        Ok(())
    }

    pub(super) fn consume(&self, token: &str) -> Result<Source, String> {
        let mut source = self.0.lock().map_err(|_| "The database picker is unavailable.".to_owned())?;
        source.take_if(|value| value.token == token)
            .ok_or_else(|| "Select the source database again before importing.".to_owned())
    }
}

pub(super) async fn pick(app: AppHandle, window: WebviewWindow) -> Result<Option<Selection>, String> {
    permitted(&app, &window)?;
    idle(&app)?;
    let picker = app.state::<Picker>();
    picker.replace(None)?;
    let store = app.state::<Store>().snapshot();
    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.dialog().file().set_parent(&window)
        .add_filter("SQLite", &["sqlite", "sqlite3", "db", "db3"])
        .pick_file(move |choice| { let _ = sender.try_send(choice); });
    let choice = receiver.recv().await
        .ok_or_else(|| "The system file picker closed unexpectedly.".to_owned())?;
    let Some(choice) = choice else { return Ok(None); };
    let path = choice.into_path().map_err(|error| error.to_string())?;
    if !path.is_absolute() {
        return Err("Select an absolute SQLite source path.".to_owned());
    }
    let source = tauri::async_runtime::spawn_blocking(move || Source::capture(path, store))
        .await.map_err(|error| format!("Cannot inspect the selected database: {error}"))??;
    idle(&app)?;
    source.store.require_current()?;
    let selection = Selection {
        token: source.token.clone(),
        source_path: source.path.to_str().ok_or_else(|| "Invalid SQLite source path.".to_owned())?.to_owned(),
    };
    picker.replace(Some(source))?;
    Ok(Some(selection))
}
