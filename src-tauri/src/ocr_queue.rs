//! One background native worker avoids blocking the UI or saturating the IPC worker pool.
use std::sync::{mpsc, OnceLock};

use tauri::AppHandle;

use crate::{events, ocr_service, routing::Store};

struct Job {
    app: AppHandle,
    store: Store,
    id: String,
}

static QUEUE: OnceLock<Result<mpsc::Sender<Job>, String>> = OnceLock::new();

fn start() -> Result<mpsc::Sender<Job>, String> {
    let (sender, receiver) = mpsc::channel::<Job>();
    let worker = std::thread::Builder::new()
        .name("aexus-attachment-ocr".to_owned())
        .spawn(move || {
            for job in receiver {
                match ocr_service::index(&job.store, &job.id) {
                    Ok(value) if value["indexed"] == true => {
                        events::changed(&job.app, "attachment.ocr.update", Some(&job.id));
                    }
                    Ok(_) => {}
                    // Import is already durable. A note can be locked/deleted while
                    // queued; explicit reindex reports any remaining failures in detail.
                    Err(error) => eprintln!("Attachment OCR incomplete for {}: {error}", job.id),
                }
            }
        })
        .map_err(|error| format!("Could not start attachment OCR: {error}"))?;
    drop(worker);
    Ok(sender)
}

pub(crate) fn schedule(app: AppHandle, store: Store, id: String) -> Result<(), String> {
    QUEUE.get_or_init(start).as_ref().map_err(Clone::clone)?
        .send(Job { app, store, id })
        .map_err(|_| "The attachment OCR worker is unavailable. Reindex the attachment to retry.".to_owned())
}
