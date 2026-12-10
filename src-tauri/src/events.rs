use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager};

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DataChanged<'a> {
    operation: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<&'a str>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    revoked_note_ids: Vec<String>,
}

#[derive(Clone, Serialize)]
struct NativeServiceError<'a> {
    operation: &'a str,
    id: Option<&'a str>,
    error: &'a str,
}

/// The core queue records only actual loss of a readable protected session.
/// Never hold its database guard across speech callbacks or Tauri event delivery.
fn take_revocations(app: &AppHandle) -> Vec<String> {
    let Some(store) = app.try_state::<crate::routing::Store>() else { return Vec::new(); };
    let Ok(mut core) = store.inner().0.lock() else { return Vec::new(); };
    core.take_revoked_note_ids()
}

fn emit_change(app: &AppHandle, change: DataChanged<'_>) {
    if let Err(error) = app.emit("aexus://data-changed", change) {
        // Persistence has already committed. Never turn notification failure into a retryable write.
        eprintln!("Unable to deliver workspace invalidation: {error}");
    }
    if let (Some(speech), Some(store)) = (
        app.try_state::<crate::speech::SpeechState>(),
        app.try_state::<crate::routing::Store>(),
    ) {
        speech.cancel_invalid(&store);
    }
}

pub(crate) fn changed(app: &AppHandle, operation: &str, id: Option<&str>) {
    emit_change(app, DataChanged { operation, id, revoked_note_ids: take_revocations(app) });
}

/// Cover requests that failed before a revision bump and native services that
/// use the shared store directly. An empty drain never schedules a UI refresh.
pub(crate) fn pending_revocations(app: &AppHandle) {
    let revoked_note_ids = take_revocations(app);
    if !revoked_note_ids.is_empty() {
        emit_change(app, DataChanged { operation: "session.refresh", id: None, revoked_note_ids });
    }
}

pub(crate) fn store_replaced(app: &AppHandle, operation: &str) {
    let change = DataChanged { operation, id: None, revoked_note_ids: Vec::new() };
    if let Err(error) = app.emit("aexus://store-replaced", change) {
        eprintln!("Unable to deliver workspace replacement: {error}");
    }
}

pub(crate) fn native_error(app: &AppHandle, operation: &str, id: Option<&str>, error: &str) {
    if let Err(delivery_error) = app.emit(
        "aexus://native-service-error",
        NativeServiceError { operation, id, error },
    ) {
        eprintln!("Unable to deliver native service failure: {delivery_error}");
    }
}
