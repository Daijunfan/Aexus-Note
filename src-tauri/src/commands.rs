use std::{fs, io::Read, path::{Component, Path, PathBuf}};
use serde_json::Value;
use tauri::{AppHandle, Manager, State, WebviewWindow};
use tauri_plugin_dialog::DialogExt;
use tempfile::NamedTempFile;
use uuid::Uuid;

use crate::{events, lifecycle, ocr_queue, routing};

#[tauri::command]
pub(crate) async fn request(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, routing::Store>,
    operation: String,
    payload: Value,
) -> Result<Value, String> {
    if operation.starts_with("ai.") {
        return crate::ai::handle_request(app, state.snapshot(), &operation, payload).await;
    }
    let store = state.snapshot();
    let is_snapshot = matches!(operation.as_str(), "backup.create" | "note.exportAll");
    let permit: Option<lifecycle::WorkspaceWritePermit> = match operation.as_str() {
        "backup.restore" | "database.import" => {
            Some(lifecycle::prepare_store_replacement(&app, window.label()).await?)
        }
        "note.close" | "note.lock" | "security.changePassword" => {
            Some(lifecycle::prepare_session_close(&app, window.label()).await?)
        }
        _ if is_snapshot => Some(lifecycle::prepare_workspace_snapshot(&app, window.label()).await?),
        _ => None,
    };
    let requested_id = payload.get("id")
        .or_else(|| payload.get("noteId").filter(|_| operation.starts_with("note.")))
        .and_then(Value::as_str).map(str::to_owned);

    // The worker owns the permit through commit and notification. Cancelling the
    // awaiting IPC future cannot release other editors while this write continues.
    tauri::async_runtime::spawn_blocking(move || {
        // Interactive enrollment may have verified the previous password.
        // Do not let it update OS credentials across a credential or store change.
        let scope = app.state::<crate::auth_service::AuthScope>();
        let auth = match operation.as_str() {
            "backup.restore" | "database.import" | "security.changePassword" => Some(scope.acquire()?),
            _ => None,
        };
        let new_master_password = if operation == "security.changePassword" {
            payload
                .get("newPassword")
                .and_then(Value::as_str)
                .filter(|value| !value.is_empty())
                .map(|value| zeroize::Zeroizing::new(value.to_owned()))
        } else {
            None
        };
        if permit.is_some() && !is_snapshot {
            app.state::<crate::speech::SpeechState>().cancel_all();
            app.state::<crate::ai::AiState>().cancel_all();
        }
        let outcome = store.execute(&operation, payload);
        // Atomically sync enabled OS Keychain/biometric credential while still holding AuthScope.
        let mut auth_sync_changed = false;
        let mut auth_settings_disabled = false;
        if operation == "security.changePassword" && outcome.result.is_ok() {
            if let Some(auth_guard) = auth.as_ref() {
                let biometrics_enabled = store
                    .execute_core("settings.get", serde_json::json!({}))
                    .ok()
                    .and_then(|s| s["useBiometricsForLockedNotes"].as_bool())
                    .unwrap_or(false);
                if biometrics_enabled {
                    let sync_result = match new_master_password.as_ref() {
                        Some(secret) => auth_guard.store_verified(secret.as_str()),
                        None => Err("New master password was unavailable for credential sync.".to_owned()),
                    };
                    if let Err(error) = sync_result {
                        events::native_error(&app, "native.auth.sync", None, &error);
                        if let Err(delete_error) = auth_guard.delete() {
                            events::native_error(&app, "native.auth.disable", None, &delete_error);
                        }
                        if let Err(settings_error) = store.execute_core(
                            "settings.update",
                            serde_json::json!({"useBiometricsForLockedNotes": false}),
                        ) {
                            events::native_error(&app, "settings.update", None, &settings_error);
                        } else {
                            auth_settings_disabled = true;
                        }
                    }
                    auth_sync_changed = true;
                }
            }
        }
        drop(new_master_password);
        drop(auth);
        if auth_settings_disabled {
            events::changed(&app, "settings.update", None);
        }
        if auth_sync_changed {
            events::changed(&app, "native.auth.changed", None);
        }
        if outcome.result.is_ok()
            && matches!(operation.as_str(), "backup.restore" | "database.import")
        {
            // Retire old editor owners before requesting any projection reload.
            if let Err(error) = crate::note_output::reset_quick_note_owner(&app) {
                events::native_error(&app, "quickNote.reset", None, &error);
            }
            events::store_replaced(&app, &operation);
        }
        // Invalid credentials or external ciphertext can change visibility even
        // on a failed request; publish that before propagating the original error.
        if outcome.projection_changed {
            if let Ok(value) = &outcome.result {
                let id = value.get("id").and_then(Value::as_str).or(requested_id.as_deref());
                let purged = events::purged_note_ids(&operation, value);
                events::local_change(
                    &app,
                    &operation,
                    id,
                    window.label(),
                    outcome.revoked_note_ids,
                    purged,
                    outcome.published,
                );
            } else {
                // A rejected lock or password change is not a committed transition.
                // Preserve the projection refresh without falsely announcing success.
                events::emit_change_with_revocations(&app, "session.refresh", None, outcome.revoked_note_ids);
            }
        } else if !outcome.revoked_note_ids.is_empty() {
            events::emit_revocations(&app, outcome.revoked_note_ids);
        }
        let result = outcome.result?;
        if operation == "note.unlock" {
            if let Err(error) = crate::session_monitor::record_activity(&app) {
                events::native_error(&app, "session.activity", requested_id.as_deref(), &error);
            }
        }
        if let Some(permit) = permit {
            if let Err(error) = permit.finish() {
                // The write committed. A coordination failure must not invite a retry.
                events::native_error(&app, "workspace.barrier.finish", None, &error);
            }
        }
        if operation == "attachment.import"
            && matches!(result["kind"].as_str(), Some("image" | "sketch" | "pdf"))
            && result["ocrText"].as_str().is_none_or(|text| text.trim().is_empty())
        {
            if let Some(id) = result["id"].as_str() {
                if let Err(error) = ocr_queue::schedule(app.clone(), store, id.to_owned()) {
                    events::native_error(&app, "attachment.ocr.index", Some(id), &error);
                }
            }
        }
        Ok(result)
    })
    .await
    .map_err(|error| format!("Workspace operation could not finish: {error}"))?
}

const MAX_PAGE_COVER_BYTES: u64 = 32 * 1024 * 1024;
const ALLOWED_COVER_EXTENSIONS: &[&str] = &["png", "jpg", "jpeg", "webp", "gif", "heic"];

fn cover_extension(path: &Path) -> Option<String> {
    path.extension()
        .and_then(|value| value.to_str())
        .map(|value| value.to_ascii_lowercase())
        .filter(|value| ALLOWED_COVER_EXTENSIONS.contains(&value.as_str()))
}

fn is_symlink_or_reparse(meta: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const REPARSE_POINT: u32 = 0x0000_0400;
        meta.file_attributes() & REPARSE_POINT != 0
    }
    #[cfg(not(windows))]
    {
        meta.file_type().is_symlink()
    }
}

fn copy_cover_into_attachments(
    source: &Path,
    ext: &str,
    attachments_raw: &str,
    require_single_link: bool,
    deterministic: bool,
) -> Result<String, String> {
    let source_meta = fs::symlink_metadata(source)
        .map_err(|error| format!("Cannot inspect the selected cover image: {error}"))?;
    if is_symlink_or_reparse(&source_meta) || !source_meta.is_file() {
        return Err("Select a regular image file for the page cover.".to_owned());
    }
    let expected_id = if require_single_link {
        Some(aexus_note_core::ImportFileId::read(source)
            .map_err(|error| format!("Cover image failed identity validation: {error}"))?)
    } else {
        None
    };
    let mut reader = fs::File::open(source)
        .map_err(|error| format!("Cannot open the selected cover image: {error}"))?;
    let open_meta = reader
        .metadata()
        .map_err(|error| format!("Cannot verify the selected cover image: {error}"))?;
    if !open_meta.is_file() {
        return Err("Select a regular image file for the page cover.".to_owned());
    }
    if let Some(expected_id) = expected_id {
        let opened_id = aexus_note_core::ImportFileId::from_file(&reader)
            .map_err(|error| format!("Cover image failed handle validation: {error}"))?;
        if opened_id != expected_id {
            return Err("Cover image changed while reading.".to_owned());
        }
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if source_meta.dev() != open_meta.dev() || source_meta.ino() != open_meta.ino() {
            return Err("Cover image changed while reading.".to_owned());
        }
    }
    let mut bytes = Vec::new();
    reader
        .by_ref()
        .take(MAX_PAGE_COVER_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| format!("Cannot read the selected cover image: {error}"))?;
    if bytes.len() as u64 > MAX_PAGE_COVER_BYTES {
        return Err("Cover image exceeds the 32 MB limit.".to_owned());
    }
    let attachments_dir = PathBuf::from(attachments_raw);
    if fs::symlink_metadata(&attachments_dir).is_ok_and(|meta| is_symlink_or_reparse(&meta)) {
        return Err("Managed attachments directory cannot be a symlink.".to_owned());
    }
    fs::create_dir_all(&attachments_dir)
        .map_err(|error| format!("Cannot prepare attachments directory: {error}"))?;
    let covers_dir = attachments_dir.join("Covers");
    if fs::symlink_metadata(&covers_dir).is_ok_and(|meta| is_symlink_or_reparse(&meta)) {
        return Err("Managed covers directory cannot be a symlink.".to_owned());
    }
    fs::create_dir_all(&covers_dir)
        .map_err(|error| format!("Cannot prepare covers directory: {error}"))?;
    let filename = if deterministic {
        use sha2::Digest;
        let digest = sha2::Sha256::digest(&bytes);
        let hex: String = digest.iter().map(|byte| format!("{byte:02X}")).collect();
        format!("LEGACY-{hex}.{ext}")
    } else {
        format!("{}.{ext}", Uuid::new_v4().hyphenated().to_string().to_uppercase())
    };
    let destination = covers_dir.join(&filename);
    if deterministic && fs::symlink_metadata(&destination).is_ok_and(|meta| !is_symlink_or_reparse(&meta) && meta.is_file()) {
        return Ok(format!("Attachments/Covers/{filename}"));
    }
    let mut temp = NamedTempFile::new_in(&covers_dir)
        .map_err(|error| format!("Cannot stage cover image: {error}"))?;
    std::io::Write::write_all(&mut temp, &bytes)
        .map_err(|error| format!("Cannot write cover image: {error}"))?;
    match temp.persist_noclobber(&destination) {
        Ok(_) => Ok(format!("Attachments/Covers/{filename}")),
        Err(error) if deterministic && error.error.kind() == std::io::ErrorKind::AlreadyExists
            && fs::symlink_metadata(&destination).is_ok_and(|meta| !is_symlink_or_reparse(&meta) && meta.is_file()) => {
            Ok(format!("Attachments/Covers/{filename}"))
        }
        Err(error) => Err(format!("Cannot save cover image: {}", error.error)),
    }
}

fn existing_managed_cover_ref(verified: &Path, attachments_dir: &Path) -> Option<String> {
    let covers_dir = attachments_dir.join("Covers");
    let covers_meta = fs::symlink_metadata(&covers_dir).ok()?;
    if is_symlink_or_reparse(&covers_meta) || !covers_meta.is_dir() {
        return None;
    }
    let canonical_covers = covers_dir.canonicalize().ok()?;
    if verified.parent()? != canonical_covers.as_path() {
        return None;
    }
    let leaf = verified.file_name()?.to_str()?;
    if leaf.is_empty() || leaf.starts_with('.') || matches!(leaf, "." | "..") || leaf.contains(['/', '\\', '\0', ':']) {
        return None;
    }
    let expected_id = aexus_note_core::ImportFileId::read(verified).ok()?;
    let file = fs::File::open(verified).ok()?;
    if aexus_note_core::ImportFileId::from_file(&file).ok()? != expected_id {
        return None;
    }
    if file.metadata().ok()?.len() > MAX_PAGE_COVER_BYTES {
        return None;
    }
    Some(format!("Attachments/Covers/{leaf}"))
}

fn parse_local_cover_path(raw: &str) -> Option<PathBuf> {
    if raw.is_empty() || raw.trim() != raw {
        return None;
    }
    let path = if raw.get(..7).is_some_and(|prefix| prefix.eq_ignore_ascii_case("file://")) {
        tauri::Url::parse(raw).ok()?.to_file_path().ok()?
    } else {
        PathBuf::from(raw)
    };
    if !path.is_absolute()
        || path.components().any(|part| matches!(part, Component::ParentDir | Component::CurDir))
    {
        return None;
    }
    Some(path)
}

fn is_imported_workspace_path(path: &Path) -> bool {
    let has_marker = |candidate: &Path| {
        candidate.components().any(|part| {
            matches!(part, Component::Normal(segment) if segment.to_string_lossy().eq_ignore_ascii_case("ImportedWorkspaces"))
        })
    };
    has_marker(path) || path.parent().and_then(|parent| parent.canonicalize().ok()).is_some_and(|canon| has_marker(&canon))
}

fn verified_legacy_cover_path(
    candidate: &Path,
    allowed_roots: &[PathBuf],
    active_attachments: &Path,
    in_imported_workspace: bool,
) -> Option<PathBuf> {
    let canonical_attachments = active_attachments.canonicalize().ok();
    for root in allowed_roots {
        let Ok(root_meta) = fs::symlink_metadata(root) else {
            continue;
        };
        if is_symlink_or_reparse(&root_meta) || !root_meta.is_dir() {
            continue;
        }
        let Ok(canonical_root) = root.canonicalize() else {
            continue;
        };
        let relative = candidate
            .strip_prefix(root)
            .ok()
            .or_else(|| candidate.strip_prefix(&canonical_root).ok());
        let Some(relative) = relative else {
            continue;
        };
        let parts: Vec<_> = relative.components().collect();
        if parts.is_empty() {
            continue;
        }
        let mut current = canonical_root.clone();
        let mut crosses_imported = false;
        let mut valid = true;
        for (index, part) in parts.iter().enumerate() {
            let Component::Normal(segment) = part else {
                valid = false;
                break;
            };
            let text = segment.to_string_lossy();
            if text.to_ascii_lowercase().ends_with(".aexusbackup") {
                valid = false;
                break;
            }
            if text.eq_ignore_ascii_case("ImportedWorkspaces") {
                crosses_imported = true;
            }
            current.push(segment);
            let expect_dir = index + 1 < parts.len();
            let Ok(meta) = fs::symlink_metadata(&current) else {
                valid = false;
                break;
            };
            if is_symlink_or_reparse(&meta) || (expect_dir && !meta.is_dir()) || (!expect_dir && !meta.is_file()) {
                valid = false;
                break;
            }
        }
        if !valid {
            continue;
        }
        if crosses_imported && (!in_imported_workspace || !canonical_attachments.as_ref().is_some_and(|dir| current.starts_with(dir))) {
            continue;
        }
        if current.starts_with(&canonical_root) {
            return Some(current);
        }
    }
    None
}

#[tauri::command]
pub(crate) async fn pick_page_cover(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, routing::Store>,
) -> Result<Option<String>, String> {
    let store = state.snapshot();
    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.dialog()
        .file()
        .set_parent(&window)
        .add_filter("Images", ALLOWED_COVER_EXTENSIONS)
        .pick_file(move |choice| {
            let _ = sender.try_send(choice);
        });
    let choice = receiver
        .recv()
        .await
        .ok_or_else(|| "The system image picker closed unexpectedly.".to_owned())?;
    let Some(choice) = choice else {
        return Ok(None);
    };
    let source = choice.into_path().map_err(|error| error.to_string())?;
    if !source.is_absolute() || source.components().any(|part| matches!(part, Component::ParentDir)) {
        return Err("Select an absolute image path.".to_owned());
    }
    let ext = cover_extension(&source)
        .ok_or_else(|| "Unsupported cover image format.".to_owned())?;
    tauri::async_runtime::spawn_blocking(move || {
        store.require_current()?;
        let status = store.execute_core("status", serde_json::json!({}))?;
        let attachments_raw = status
            .get("attachmentsPath")
            .and_then(Value::as_str)
            .filter(|value| !value.is_empty())
            .ok_or_else(|| "Managed attachments directory is unavailable.".to_owned())?;
        copy_cover_into_attachments(&source, &ext, attachments_raw, false, false).map(Some)
    })
    .await
    .map_err(|error| format!("Cover import worker failed: {error}"))?
}

#[tauri::command]
pub(crate) async fn migrate_legacy_page_cover(
    app: AppHandle,
    state: State<'_, routing::Store>,
    page_id: String,
) -> Result<Option<String>, String> {
    if page_id.trim().is_empty() {
        return Ok(None);
    }
    let store = state.snapshot();
    let mut allowed_roots = Vec::new();
    if let Ok(dir) = app.path().app_data_dir() {
        allowed_roots.push(dir);
    }
    if let Ok(dir) = app.path().app_local_data_dir() {
        if !allowed_roots.contains(&dir) {
            allowed_roots.push(dir);
        }
    }
    tauri::async_runtime::spawn_blocking(move || {
        store.require_current()?;
        let Ok(page) = store.execute_core("pages.get", serde_json::json!({ "id": page_id })) else {
            return Ok(None);
        };
        if page.get("isDeleted").and_then(Value::as_bool) == Some(true) {
            return Ok(None);
        }
        let is_locked = page.pointer("/properties/isLocked").and_then(Value::as_str) == Some("1");
        let Some(raw_cover) = page.get("coverStyle").and_then(Value::as_str) else {
            return Ok(None);
        };
        if raw_cover.starts_with("Attachments/Covers/") {
            return Ok(None);
        }
        let Some(source) = parse_local_cover_path(raw_cover) else {
            return Ok(None);
        };
        let Some(ext) = cover_extension(&source) else {
            return Ok(None);
        };
        let status = store.execute_core("status", serde_json::json!({}))?;
        let Some(attachments_raw) = status
            .get("attachmentsPath")
            .and_then(Value::as_str)
            .filter(|value| !value.is_empty())
        else {
            return Ok(None);
        };
        let attachments_dir = PathBuf::from(attachments_raw);
        let in_imported_workspace = is_imported_workspace_path(&attachments_dir);
        let scoped_roots = if in_imported_workspace {
            // Isolated imported workspaces may only migrate covers already inside their own Attachments root.
            vec![attachments_dir.clone()]
        } else {
            if !allowed_roots.contains(&attachments_dir) {
                allowed_roots.push(attachments_dir.clone());
            }
            allowed_roots
        };
        let Some(verified) = verified_legacy_cover_path(&source, &scoped_roots, &attachments_dir, in_imported_workspace) else {
            return Ok(None);
        };
        if let Some(existing_ref) = existing_managed_cover_ref(&verified, &attachments_dir) {
            return Ok(Some(existing_ref));
        }
        Ok(copy_cover_into_attachments(&verified, &ext, attachments_raw, true, is_locked).ok())
    })
    .await
    .map_err(|error| format!("Cover migration worker failed: {error}"))?
}
