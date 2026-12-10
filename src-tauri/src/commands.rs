use serde_json::Value;
use tauri::{AppHandle, Manager, State, WebviewWindow};

use crate::{events, lifecycle, ocr_queue, routing};

#[tauri::command]
pub(crate) async fn request(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, routing::Store>,
    operation: String,
    payload: Value,
) -> Result<Value, String> {
    let store = state.snapshot();
    let settings_snapshot = window.label() == crate::settings_window::LABEL
        && matches!(operation.as_str(), "backup.create" | "note.exportAll");
    let permit: Option<lifecycle::WorkspaceWritePermit> = match operation.as_str() {
        "backup.restore" | "database.import" => {
            Some(lifecycle::prepare_store_replacement(&app, window.label()).await?)
        }
        "note.close" | "note.lock" | "security.changePassword" => {
            Some(lifecycle::prepare_session_close(&app, window.label()).await?)
        }
        _ if settings_snapshot => Some(lifecycle::prepare_workspace_snapshot(&app, window.label()).await?),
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
        if permit.is_some() && !settings_snapshot {
            app.state::<crate::speech::SpeechState>().cancel_all();
        }
        let outcome = store.execute(&operation, payload);
        drop(auth);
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
                events::changed(&app, &operation, id);
            } else {
                // A rejected lock or password change is not a committed transition.
                // Preserve the projection refresh without falsely announcing success.
                events::changed(&app, "session.refresh", None);
            }
        } else {
            // A refresh can revoke access before returning an error or bumping a revision.
            events::pending_revocations(&app);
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
