//! Host-only custom data storage directory management.
//! Allows users to inspect the active storage directory, open it in Finder/Explorer,
//! migrate their live database + Attachments to a custom directory, switch to an
//! existing compatible database in another directory, or reset to the default directory.
use std::{
    path::{Path, PathBuf},
    sync::Mutex,
};

use aexus_note_core::{default_database_path, AexusStore, StorageDirInspection};
use serde::Serialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};
use tauri_plugin_dialog::DialogExt;

use crate::{
    auth::NativeAuth,
    auth_service::AuthScope,
    events, lifecycle, note_output,
    routing::Store,
    speech::SpeechState,
};

use super::{picker, selector::StorageSelection, Selector};

const OPERATION: &str = "workspace.storageChange";

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct StorageInfo {
    available: bool,
    reason: Option<String>,
    mode: &'static str,
    current_dir: String,
    default_dir: String,
    database_path: String,
    attachments_path: String,
    database_bytes: u64,
    attachment_files: u64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct StorageDirectoryPick {
    token: String,
    directory: String,
    database_path: String,
    has_existing_database: bool,
    existing_note_count: Option<u64>,
    existing_database_bytes: Option<u64>,
    existing_attachment_files: u64,
    has_other_files: bool,
    is_default_dir: bool,
}

struct PickedTarget {
    token: String,
    target_dir: PathBuf,
    has_existing_database: bool,
    is_default_dir: bool,
    store: Store,
}

#[derive(Default)]
pub(crate) struct StoragePicker(Mutex<Option<PickedTarget>>);

impl StoragePicker {
    fn replace(&self, target: Option<PickedTarget>) -> Result<(), String> {
        *self
            .0
            .lock()
            .map_err(|_| "The storage directory picker is unavailable.".to_owned())? = target;
        Ok(())
    }

    fn consume(&self, token: &str) -> Result<PickedTarget, String> {
        let mut slot = self
            .0
            .lock()
            .map_err(|_| "The storage directory picker is unavailable.".to_owned())?;
        slot.take_if(|value| value.token == token)
            .ok_or_else(|| "Select the target storage directory again before applying.".to_owned())
    }
}

fn path_to_display(path: &Path) -> String {
    #[cfg(windows)]
    {
        let raw = path.to_string_lossy();
        if let Some(unc) = raw.strip_prefix(r"\\?\UNC\") {
            return format!(r"\\{unc}");
        }
        if let Some(local) = raw.strip_prefix(r"\\?\") {
            return local.to_owned();
        }
        raw.into_owned()
    }
    #[cfg(not(windows))]
    {
        path.to_string_lossy().into_owned()
    }
}

fn idle(app: &AppHandle) -> Result<(), String> {
    if lifecycle::is_global_barrier_pending(app) {
        return Err("Wait until the current workspace operation finishes.".to_owned());
    }
    Ok(())
}

fn current_store_dir(store: &Store) -> Result<PathBuf, String> {
    let guard = store
        .0
        .lock()
        .map_err(|_| "The workspace store is unavailable.".to_owned())?;
    let parent = guard
        .path()
        .parent()
        .ok_or_else(|| "The active database has no parent directory.".to_owned())?;
    super::selector::canonical_directory(parent)
}

fn build_pick(
    inspection: StorageDirInspection,
    default_dir: &Path,
    store: Store,
) -> Result<(PickedTarget, StorageDirectoryPick), String> {
    let token = uuid::Uuid::new_v4().to_string();
    let is_default_dir = inspection.directory == default_dir;
    let payload = StorageDirectoryPick {
        token: token.clone(),
        directory: path_to_display(&inspection.directory),
        database_path: path_to_display(&inspection.database_path),
        has_existing_database: inspection.has_existing_database,
        existing_note_count: inspection.existing_note_count,
        existing_database_bytes: inspection.existing_database_bytes,
        existing_attachment_files: inspection.existing_attachment_files,
        has_other_files: inspection.has_other_files,
        is_default_dir,
    };
    let target = PickedTarget {
        token,
        target_dir: inspection.directory,
        has_existing_database: inspection.has_existing_database,
        is_default_dir,
        store,
    };
    Ok((target, payload))
}

fn validate_candidate_against_current(current_dir: &Path, target_dir: &Path) -> Result<(), String> {
    if target_dir == current_dir {
        return Err("The selected directory is already the active storage directory.".to_owned());
    }
    let current_attachments = current_dir.join("Attachments");
    let target_attachments = target_dir.join("Attachments");
    if target_dir.starts_with(&current_attachments) || current_dir.starts_with(&target_attachments) {
        return Err("The target directory cannot overlap with the Attachments directory.".to_owned());
    }
    Ok(())
}

#[tauri::command]
pub(crate) async fn workspace_storage_info(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<StorageInfo, String> {
    let permitted = picker::permitted(&app, &window);
    let selector = app.state::<Selector>().inner().clone();
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        let (db_path, stats) = {
            let guard = store
                .0
                .lock()
                .map_err(|_| "The workspace store is unavailable.".to_owned())?;
            (guard.path().to_path_buf(), guard.storage_stats())
        };
        let current_dir = db_path
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_else(|| PathBuf::from("."));
        let attachments_path = current_dir.join("Attachments");
        let (mode, default_dir) = if selector.is_managed() {
            let mode = match selector.current_selection()? {
                StorageSelection::Default => "default",
                StorageSelection::Custom(_) => "custom",
                StorageSelection::Imported(_) => "imported",
            };
            let def = selector.default_dir()?.to_path_buf();
            (mode, def)
        } else {
            let def = default_database_path()
                .parent()
                .map(Path::to_path_buf)
                .unwrap_or_else(|| current_dir.clone());
            ("external", def)
        };
        let (available, reason) = match permitted {
            Ok(()) => (true, None),
            Err(r) => (false, Some(r)),
        };
        Ok(StorageInfo {
            available,
            reason,
            mode,
            current_dir: path_to_display(&current_dir),
            default_dir: path_to_display(&default_dir),
            database_path: path_to_display(&db_path),
            attachments_path: path_to_display(&attachments_path),
            database_bytes: stats.database_bytes,
            attachment_files: stats.attachment_files,
        })
    })
    .await
    .map_err(|error| format!("Cannot inspect workspace storage: {error}"))?
}

#[tauri::command]
pub(crate) async fn pick_storage_directory(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<Option<StorageDirectoryPick>, String> {
    picker::permitted(&app, &window)?;
    idle(&app)?;
    let storage_picker = app.state::<StoragePicker>();
    storage_picker.replace(None)?;
    let store = app.state::<Store>().snapshot();
    let default_dir = app.state::<Selector>().default_dir()?.to_path_buf();

    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.dialog()
        .file()
        .set_parent(&window)
        .pick_folder(move |choice| {
            let _ = sender.try_send(choice);
        });
    let choice = receiver
        .recv()
        .await
        .ok_or_else(|| "The system folder picker closed unexpectedly.".to_owned())?;
    let Some(choice) = choice else {
        return Ok(None);
    };
    let path = choice.into_path().map_err(|error| error.to_string())?;
    if !path.is_absolute() {
        return Err("Select an absolute directory path.".to_owned());
    }

    let store_for_check = store.clone();
    let default_for_check = default_dir.clone();
    let (target, pick) = tauri::async_runtime::spawn_blocking(move || {
        let current_dir = current_store_dir(&store_for_check)?;
        let inspection = AexusStore::inspect_storage_dir(&path)
            .map_err(|error| error.to_string())?;
        validate_candidate_against_current(&current_dir, &inspection.directory)?;
        build_pick(inspection, &default_for_check, store_for_check)
    })
    .await
    .map_err(|error| format!("Cannot inspect the selected directory: {error}"))??;

    idle(&app)?;
    target.store.require_current()?;
    storage_picker.replace(Some(target))?;
    Ok(Some(pick))
}

#[tauri::command]
pub(crate) async fn prepare_reset_storage_directory(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<StorageDirectoryPick, String> {
    picker::permitted(&app, &window)?;
    idle(&app)?;
    let storage_picker = app.state::<StoragePicker>();
    storage_picker.replace(None)?;
    let store = app.state::<Store>().snapshot();
    let default_dir = app.state::<Selector>().default_dir()?.to_path_buf();

    let store_for_check = store.clone();
    let default_for_check = default_dir.clone();
    let (target, pick) = tauri::async_runtime::spawn_blocking(move || {
        let current_dir = current_store_dir(&store_for_check)?;
        let inspection = AexusStore::inspect_storage_dir(&default_for_check)
            .map_err(|error| error.to_string())?;
        validate_candidate_against_current(&current_dir, &inspection.directory)?;
        build_pick(inspection, &default_for_check, store_for_check)
    })
    .await
    .map_err(|error| format!("Cannot inspect the default storage directory: {error}"))??;

    idle(&app)?;
    target.store.require_current()?;
    storage_picker.replace(Some(target))?;
    Ok(pick)
}

#[tauri::command]
pub(crate) async fn apply_storage_directory(
    app: AppHandle,
    window: WebviewWindow,
    token: String,
    mode: String,
    cleanup_source: bool,
) -> Result<Value, String> {
    picker::permitted(&app, &window)?;
    if mode != "migrate" && mode != "switch" {
        return Err("Invalid storage transition mode.".to_owned());
    }
    let picked = app.state::<StoragePicker>().consume(&token)?;
    picked.store.require_current()?;
    if mode == "migrate" && picked.has_existing_database {
        return Err("Target directory already contains a database. Choose switch mode instead.".to_owned());
    }
    if mode == "switch" && !picked.has_existing_database {
        return Err("No existing compatible database was found in the selected directory.".to_owned());
    }

    let permit = lifecycle::prepare_store_replacement(&app, window.label()).await?;
    tauri::async_runtime::spawn_blocking(move || {
        let summary = activate_storage(&app, picked, &mode, cleanup_source)?;
        events::changed(&app, OPERATION, None);
        if let Err(error) = permit.finish() {
            events::native_error(&app, "workspace.barrier.finish", None, &error);
        }
        Ok(summary)
    })
    .await
    .map_err(|error| format!("The storage migration worker failed: {error}"))?
}

fn activate_storage(
    app: &AppHandle,
    picked: PickedTarget,
    mode: &str,
    cleanup_source: bool,
) -> Result<Value, String> {
    let selector = app.state::<Selector>();
    let scope = app.state::<AuthScope>();
    let mut auth = scope.acquire()?;
    let mut current = picked
        .store
        .0
        .lock()
        .map_err(|_| "The workspace store is unavailable.".to_owned())?;
    picked.store.require_current()?;
    let previous_db = current.path().to_path_buf();

    let (summary, should_cleanup) = if mode == "migrate" {
        let pending = current
            .prepare_storage_migration(&picked.target_dir)
            .map_err(|error| error.details().to_string())?;
        let next_auth = NativeAuth::new(pending.store().path())?;

        // Last fallible step before committing and swapping.
        if picked.is_default_dir {
            selector.reset_to_default()?;
        } else {
            selector.persist_custom_dir(&picked.target_dir)?;
        }

        app.state::<SpeechState>().cancel_all();
        app.state::<crate::ai::AiState>().cancel_all();
        let (mut next, mut summary) = pending.commit();
        next.set_host_managed_session_expiry(true);
        let next_db = next.path().to_path_buf();
        *current = next;
        *auth = next_auth;
        picked.store.advance_generation();
        summary["mode"] = json!("migrate");
        summary["changed"] = json!(true);
        summary["isDefaultDir"] = json!(picked.is_default_dir);
        summary["directory"] = json!(path_to_display(&picked.target_dir));
        summary["databasePath"] = json!(path_to_display(&next_db));
        summary["attachmentsPath"] = json!(path_to_display(&picked.target_dir.join("Attachments")));
        (summary, cleanup_source)
    } else {
        let inspection = AexusStore::inspect_storage_dir(&picked.target_dir)
            .map_err(|error| error.to_string())?;
        if !inspection.has_existing_database {
            return Err("No existing compatible database was found in the selected directory.".to_owned());
        }
        let mut next = AexusStore::open_managed_custom_dir(&picked.target_dir)
            .map_err(|error| error.details().to_string())?;
        let next_auth = NativeAuth::new(next.path())?;

        if picked.is_default_dir {
            selector.reset_to_default()?;
        } else {
            selector.persist_custom_dir(&picked.target_dir)?;
        }

        app.state::<SpeechState>().cancel_all();
        app.state::<crate::ai::AiState>().cancel_all();
        next.set_host_managed_session_expiry(true);
        let db_path = next.path().to_path_buf();
        let stats = next.storage_stats();
        *current = next;
        *auth = next_auth;
        picked.store.advance_generation();
        let summary = json!({
            "changed": true,
            "mode": "switch",
            "isDefaultDir": picked.is_default_dir,
            "directory": path_to_display(&picked.target_dir),
            "databasePath": path_to_display(&db_path),
            "attachmentsPath": path_to_display(&picked.target_dir.join("Attachments")),
            "noteCount": inspection.existing_note_count.unwrap_or(0),
            "attachmentFiles": stats.attachment_files,
        });
        (summary, false)
    };

    // Release locks before cleaning retired source files or notifying windows.
    // Old `AexusStore` was dropped when `*current = next` executed above.
    drop(current);
    drop(auth);

    let mut summary = summary;
    if should_cleanup {
        match AexusStore::cleanup_migrated_source(&previous_db) {
            Ok(()) => {
                summary["cleanedSource"] = json!(true);
            }
            Err(error) => {
                summary["cleanedSource"] = json!(false);
                summary["cleanupWarning"] = json!(error.to_string());
            }
        }
    } else {
        summary["cleanedSource"] = json!(false);
    }

    if let Err(error) = note_output::reset_quick_note_owner(app) {
        events::native_error(app, "quickNote.reset", None, &error);
    }
    events::store_replaced(app, OPERATION);
    Ok(summary)
}

#[tauri::command]
pub(crate) async fn reveal_storage_directory(
    app: AppHandle,
    window: WebviewWindow,
) -> Result<(), String> {
    if window.label() != "main" && window.label() != crate::settings_window::LABEL {
        return Err("Open the storage directory from Settings.".to_owned());
    }
    #[cfg(debug_assertions)]
    if crate::audit::is_active(&app) {
        return Err("Revealing directories is disabled during native audit.".to_owned());
    }
    let store = app.state::<Store>().snapshot();
    tauri::async_runtime::spawn_blocking(move || {
        let dir = current_store_dir(&store)?;
        open_directory_in_os(&dir)
    })
    .await
    .map_err(|error| format!("Cannot open storage directory: {error}"))?
}

fn open_directory_in_os(dir: &Path) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        let status = std::process::Command::new("open")
            .arg(dir)
            .status()
            .map_err(|error| format!("Cannot open Finder: {error}"))?;
        if !status.success() {
            return Err("Finder could not open the storage directory.".to_owned());
        }
        Ok(())
    }
    #[cfg(target_os = "windows")]
    {
        let display = path_to_display(dir);
        std::process::Command::new("explorer.exe")
            .arg(&display)
            .spawn()
            .map_err(|error| format!("Cannot open Explorer: {error}"))?;
        Ok(())
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let _ = dir;
        Err("Opening the storage directory requires macOS or Windows.".to_owned())
    }
}
