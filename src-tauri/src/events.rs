use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager};

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DataChanged<'a> {
    operation: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    source_window: Option<&'a str>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    revoked_note_ids: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    purged_note_ids: Option<Vec<String>>,
}

pub(crate) fn is_purge_operation(operation: &str) -> bool {
    matches!(operation, "note.purge" | "tree.purge" | "trash.purge" | "trash.empty" | "trash.expire" | "pages.purge")
}

pub(crate) fn purged_note_ids(operation: &str, value: &serde_json::Value) -> Option<Vec<String>> {
    if !is_purge_operation(operation) {
        return None;
    }
    value.get("purgedNoteIds")
        .and_then(serde_json::Value::as_array)
        .map(|items| items.iter().filter_map(serde_json::Value::as_str).map(str::to_owned).collect())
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

fn emit_change(app: &AppHandle, change: DataChanged<'_>) -> bool {
    let delivery = app.emit("aexus://data-changed", change);
    if let Err(error) = &delivery {
        // Persistence has already committed. Never turn notification failure into a retryable write.
        eprintln!("Unable to deliver workspace invalidation: {error}");
    }
    if let (Some(speech), Some(store)) = (
        app.try_state::<crate::speech::SpeechState>(),
        app.try_state::<crate::routing::Store>(),
    ) {
        speech.cancel_invalid(&store);
    }
    delivery.is_ok()
}

pub(crate) fn local_change(
    app: &AppHandle,
    operation: &str,
    id: Option<&str>,
    source_window: &str,
    revoked_note_ids: Vec<String>,
    purged_note_ids: Option<Vec<String>>,
    published: Option<(u64, crate::routing::Projection)>,
) {
    let isolated = revoked_note_ids.is_empty();
    let purged_note_ids = if is_purge_operation(operation) { purged_note_ids } else { None };
    let delivered = emit_change(app, DataChanged {
        operation, id, source_window: Some(source_window), revoked_note_ids, purged_note_ids,
    });
    if delivered && isolated {
        if let Some((before_revision, projection)) = published {
            app.state::<crate::session_monitor::SessionMonitor>().record_published(before_revision, projection);
        }
    }
}

pub(crate) fn emit_change_with_revocations(
    app: &AppHandle,
    operation: &str,
    id: Option<&str>,
    revoked_note_ids: Vec<String>,
) {
    emit_change(app, DataChanged {
        operation, id, source_window: None, revoked_note_ids, purged_note_ids: None,
    });
}

pub(crate) fn changed(app: &AppHandle, operation: &str, id: Option<&str>) {
    changed_with_purged(app, operation, id, None);
}

pub(crate) fn changed_with_purged(
    app: &AppHandle,
    operation: &str,
    id: Option<&str>,
    purged_note_ids: Option<Vec<String>>,
) {
    let purged_note_ids = if is_purge_operation(operation) { purged_note_ids } else { None };
    emit_change(app, DataChanged {
        operation, id, source_window: None, revoked_note_ids: take_revocations(app), purged_note_ids,
    });
}

pub(crate) fn emit_revocations(app: &AppHandle, revoked_note_ids: Vec<String>) {
    if !revoked_note_ids.is_empty() {
        emit_change(app, DataChanged {
            operation: "session.refresh", id: None, source_window: None, revoked_note_ids, purged_note_ids: None,
        });
    }
}

/// Cover requests that failed before a revision bump and native services that
/// use the shared store directly. An empty drain never schedules a UI refresh.
pub(crate) fn pending_revocations(app: &AppHandle) {
    emit_revocations(app, take_revocations(app));
}

pub(crate) fn store_replaced(app: &AppHandle, operation: &str) {
    let change = DataChanged {
        operation, id: None, source_window: None, revoked_note_ids: Vec::new(), purged_note_ids: None,
    };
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
