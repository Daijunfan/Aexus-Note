//! Native paint evidence from the isolated, hidden main window only.
#[cfg(target_os = "macos")]
#[path = "snapshot_macos.rs"]
mod platform;
#[cfg(target_os = "windows")]
#[path = "snapshot_windows.rs"]
mod platform;

use std::{sync::mpsc, time::Duration};

use serde_json::{json, Value};
use tauri::{ipc::Response, WebviewWindow};

type Capture = Result<Vec<u8>, Value>;

fn failure(stage: &str, message: impl ToString) -> Value {
    json!({ "stage": stage, "message": message.to_string() })
}

pub(super) async fn snapshot(window: WebviewWindow) -> Result<Response, Value> {
    let (sender, receiver) = mpsc::channel();
    window.with_webview(move |native| platform::capture(native, sender))
        .map_err(|error| failure("snapshot-dispatch", error))?;
    let bytes = tauri::async_runtime::spawn_blocking(move || {
        receiver.recv_timeout(Duration::from_secs(12))
            .map_err(|error| failure("snapshot-completion", error))?
    }).await.map_err(|error| failure("snapshot-task", error))??;
    if !bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err(failure("snapshot-png", "The snapshot has no valid PNG signature."));
    }
    Ok(Response::new(bytes))
}
