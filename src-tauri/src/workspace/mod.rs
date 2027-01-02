//! Host-only Settings flow. A verified candidate becomes active only after
//! selector publication. No renderer-controlled destination ever enters it.
mod picker;
pub(crate) mod retention;
mod selector;
pub(crate) mod storage;

use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};

use crate::{auth::NativeAuth, auth_service::AuthScope, events, lifecycle, note_output, speech::SpeechState};

pub(crate) use picker::{Picker, Selection};
pub(crate) use selector::Selector;
pub(crate) use storage::StoragePicker;

const OPERATION: &str = "workspace.importCopy";

#[tauri::command]
pub(crate) fn workspace_import_availability(app: AppHandle, window: WebviewWindow) -> Value {
    match picker::permitted(&app, &window) {
        Ok(()) => json!({ "available": true }),
        Err(reason) => json!({ "available": false, "reason": reason }),
    }
}

#[tauri::command]
pub(crate) async fn pick_workspace_database(
    app: AppHandle, window: WebviewWindow,
) -> Result<Option<Selection>, String> {
    picker::pick(app, window).await
}

#[tauri::command]
pub(crate) async fn import_workspace_copy(
    app: AppHandle, window: WebviewWindow, token: String,
) -> Result<Value, String> {
    picker::permitted(&app, &window)?;
    let source = app.state::<Picker>().consume(&token)?;
    source.store.require_current()?;
    let permit = lifecycle::prepare_store_replacement(&app, window.label()).await?;
    // The worker owns the barrier even if the requesting WebView disconnects.
    tauri::async_runtime::spawn_blocking(move || {
        let summary = activate(&app, source)?;
        events::changed(&app, OPERATION, None);
        if let Err(error) = permit.finish() {
            // Do not turn a committed import into a retryable command failure.
            events::native_error(&app, "workspace.barrier.finish", None, &error);
        }
        Ok(summary)
    }).await.map_err(|error| format!("The database import worker failed: {error}"))?
}

fn activate(app: &AppHandle, source: picker::Source) -> Result<Value, String> {
    let selector = app.state::<Selector>();
    let scope = app.state::<AuthScope>();
    let mut auth = scope.acquire()?;
    let mut current = source.store.0.lock()
        .map_err(|_| "The workspace store is unavailable.".to_owned())?;
    source.store.require_current()?;
    let pending = current.import_isolated(source.verified_path()?, selector.managed_root()?)
        .map_err(|error| error.details().to_string())?;
    let next_auth = NativeAuth::new(pending.store().path())?;
    source.verify_snapshot(pending.source_id())?;

    // Last fallible step. Prior errors drop the candidate with its private files.
    selector.persist(pending.store().path())?;
    // Delivery also takes the Store mutex. Cancel old jobs while it is held,
    // only after the replacement is certain to commit.
    app.state::<SpeechState>().cancel_all();
    app.state::<crate::ai::AiState>().cancel_all();
    let (mut next, summary) = pending.commit();
    next.set_host_managed_session_expiry(true);
    *current = next;
    *auth = next_auth;
    source.store.advance_generation();
    drop(auth);

    // Queue retirement before the monitor or any other window can observe the
    // new database. Neither notification below requests the Store mutex.
    if let Err(error) = note_output::reset_quick_note_owner(app) {
        events::native_error(app, "quickNote.reset", None, &error);
    }
    events::store_replaced(app, OPERATION);
    Ok(summary)
}
