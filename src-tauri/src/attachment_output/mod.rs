//! The WebView supplies an attachment ID only. Native UI and PDF rendering
//! receive paths from the active core session, never a caller-supplied URL.
#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(target_os = "windows")]
#[path = "windows.rs"]
mod platform;

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
mod platform {
    use std::path::PathBuf;
    use tauri::AppHandle;

    pub(super) async fn reveal(_: &AppHandle, _: super::Reveal) -> Result<(), String> {
        Err("Revealing attachments requires macOS or Windows.".into())
    }

    pub(super) async fn start_drag(_: &AppHandle, _: tauri::WebviewWindow, _: super::Reveal) -> Result<(), String> {
        Err("Dragging attachments to other apps requires macOS or Windows.".into())
    }

    pub(super) async fn file_icon(_: &AppHandle, _: PathBuf) -> Result<Vec<u8>, String> {
        Err("Native file icons require macOS or Windows.".into())
    }
}

use std::{fs, path::PathBuf, time::SystemTime};

use aexus_note_core::ImportFileId;
use base64::Engine;
use serde::Serialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};

use crate::{events, lifecycle, routing::Store};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AttachmentArtwork {
    id: String,
    data_url: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AttachmentPdfPreview {
    #[serde(flatten)]
    artwork: AttachmentArtwork,
    page_count: u32,
}

#[derive(PartialEq)]
enum Owner {
    Note { locked: bool },
    Pad(String),
    Map(String),
}

// Bind the output to the same file, record and owner across asynchronous work.
// Do not retain note content, OCR text or the credential used to authorize it.
#[derive(PartialEq)]
struct Source {
    owner: Owner,
    owner_id: String,
    owner_created: f64,
    created: f64,
    kind: String,
    path: PathBuf,
    file_id: ImportFileId,
    size: u64,
    modified: SystemTime,
}

fn unavailable() -> String {
    "The saved attachment is unavailable in the current note session.".to_owned()
}

fn text(value: &Value) -> Result<&str, String> {
    value.as_str().filter(|s| !s.trim().is_empty()).ok_or_else(unavailable)
}

fn owner(note: &Value) -> Result<Owner, String> {
    if !note["document"]["segments"].is_array()
        || !note["pageTrashRootId"].is_null()
        || ["isDeleted", "isRedacted", "isLockedRedacted"].iter()
            .any(|key| note.get(*key).is_some_and(|flag| flag.as_bool() != Some(false)))
    {
        return Err(unavailable());
    }
    // A detached source has exactly one live container, checked by core.
    // Ordinary notes must expressly report both deletion and lock state.
    match (note.get("diagramId"), note.get("mapId"), note.get("isLocked")) {
        (Some(id), None, None) => Ok(Owner::Pad(text(id)?.to_owned())),
        (None, Some(id), None) => Ok(Owner::Map(text(id)?.to_owned())),
        (None, None, Some(lock)) if note["isDeleted"].as_bool() == Some(false) => {
            let locked = lock.as_bool().ok_or_else(unavailable)?;
            if locked && note["isUnlocked"].as_bool() != Some(true) {
                return Err(unavailable());
            }
            Ok(Owner::Note { locked })
        }
        _ => Err(unavailable()),
    }
}

fn resolve(store: &Store, id: &str) -> Result<(Source, u64), String> {
    let (record, note, revision) = {
        let mut core = store.0.lock().map_err(|_| unavailable())?;
        store.require_current()?;
        let record = core.execute("attachment.get", json!({ "id": id }))
            .map_err(|_| unavailable())?;
        let revision = core.projection_revision();
        let note = core.execute("attachment.source", json!({ "id": id }))
            .map_err(|_| unavailable())?;
        // The second read may have discovered external edits or revoked access.
        if core.projection_revision() != revision {
            return Err(unavailable());
        }
        (record, note, revision)
    };

    let owner_id = text(&record["noteId"])?;
    if !text(&record["id"])?.eq_ignore_ascii_case(id)
        || text(&note["id"])? != owner_id
    {
        return Err(unavailable());
    }
    let owner = owner(&note)?;
    let path = PathBuf::from(text(&record["path"])?);
    // The core confines paths to its attachment root. Disallow redirected
    // entries within that root too, including hard links to another owner.
    // Compare the directory only. The identity check rejects leaf redirects
    // without requiring a Unicode filename to have a particular normalization.
    let parent = path.parent().filter(|dir| dir.is_absolute()).ok_or_else(unavailable)?;
    if parent.canonicalize().map_err(|_| unavailable())? != parent {
        return Err(unavailable());
    }
    let file_id = ImportFileId::read(&path).map_err(|_| unavailable())?;
    let metadata = fs::symlink_metadata(&path).map_err(|_| unavailable())?;
    let size = record["byteSize"].as_u64().ok_or_else(unavailable)?;
    if !metadata.is_file() || metadata.len() != size {
        return Err(unavailable());
    }
    let source = Source {
        owner,
        owner_id: owner_id.to_owned(),
        owner_created: note["createdAt"].as_f64().ok_or_else(unavailable)?,
        created: record["createdAt"].as_f64().ok_or_else(unavailable)?,
        kind: text(&record["kind"])?.to_owned(),
        path,
        file_id,
        size,
        modified: metadata.modified().map_err(|_| unavailable())?,
    };
    Ok((source, revision))
}

async fn authorized_source(app: &AppHandle, store: &Store, id: &str) -> Result<(Source, u64), String> {
    let handle = app.clone();
    let session = store.clone();
    let key = id.to_owned();
    let source = tauri::async_runtime::spawn_blocking(move || {
        let read = || {
            let result = resolve(&session, &key);
            // A read may invalidate a previously unlocked session even on error.
            events::pending_revocations(&handle);
            result
        };
        let (source, revision) = read()?;
        // File metadata and revocation delivery run without the Store mutex.
        // If a write raced them, require a fresh, stable authorization.
        if session.projection_revision() != Some(revision) {
            let (current, revision) = read()?;
            if current != source || session.projection_revision() != Some(revision) {
                return Err(unavailable());
            }
            return Ok((current, revision));
        }
        Ok((source, revision))
    }).await.map_err(|_| unavailable())??;
    store.require_current()?;
    Ok(source)
}

fn session(app: &AppHandle, window: &WebviewWindow, id: &str) -> Result<Store, String> {
    if !lifecycle::is_editor_window(window.label()) || id.trim().is_empty() {
        return Err(unavailable());
    }
    Ok(app.state::<Store>().snapshot())
}

async fn artwork(
    app: &AppHandle, store: &Store, id: String, original: Source, png: Vec<u8>,
) -> Result<AttachmentArtwork, String> {
    if !png.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err("The attachment renderer returned invalid artwork.".into());
    }
    let mut data_url = String::from("data:image/png;base64,");
    base64::engine::general_purpose::STANDARD.encode_string(png, &mut data_url);
    // Never publish a thumbnail after its file changed, its owner was hidden
    // or the workspace switched while native rendering was in progress.
    if authorized_source(app, store, &id).await?.0 != original {
        return Err(unavailable());
    }
    Ok(AttachmentArtwork { id, data_url })
}

// Keep the original authorization across dispatch. Taking a fresh snapshot
// inside the OS adapter would allow a queued path to outlive its workspace.
struct Reveal {
    store: Store,
    revision: u64,
    path: PathBuf,
    file_id: ImportFileId,
}

impl Reveal {
    fn check(&self, app: &AppHandle, native_path: &std::path::Path) -> Result<(), String> {
        if ImportFileId::read(&self.path).map_err(|_| unavailable())? != self.file_id
            || (native_path != self.path.as_path()
                && ImportFileId::read(native_path).map_err(|_| unavailable())? != self.file_id)
            || lifecycle::is_global_barrier_pending(app)
        {
            return Err(unavailable());
        }
        // Do not wait on the main thread or retain the mutex across system UI.
        let core = self.store.0.try_lock().map_err(|_| unavailable())?;
        self.store.require_current()?;
        if core.projection_revision() != self.revision {
            return Err(unavailable());
        }
        Ok(())
    }
}

#[tauri::command]
pub(crate) async fn reveal_attachment(
    app: AppHandle, window: WebviewWindow, id: String,
) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(&app) {
        return Err("Revealing files is disabled during native audit.".into());
    }
    let store = session(&app, &window, &id)?;
    let (source, revision) = authorized_source(&app, &store, &id).await?;
    if lifecycle::is_global_barrier_pending(&app) {
        return Err(unavailable());
    }
    let selection = Reveal { store, revision, path: source.path, file_id: source.file_id };
    platform::reveal(&app, selection).await
}

#[tauri::command]
pub(crate) async fn start_attachment_drag(
    app: AppHandle, window: WebviewWindow, id: String,
) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(&app) {
        return Err("Dragging files is disabled during native audit.".into());
    }
    let store = session(&app, &window, &id)?;
    let (source, revision) = authorized_source(&app, &store, &id).await?;
    if lifecycle::is_global_barrier_pending(&app) {
        return Err(unavailable());
    }
    let selection = Reveal { store, revision, path: source.path, file_id: source.file_id };
    platform::start_drag(&app, window, selection).await
}

#[tauri::command]
pub(crate) async fn get_attachment_file_icon(
    app: AppHandle, window: WebviewWindow, id: String,
) -> Result<AttachmentArtwork, String> {
    let store = session(&app, &window, &id)?;
    let (source, _) = authorized_source(&app, &store, &id).await?;
    let png = platform::file_icon(&app, source.path.clone()).await?;
    artwork(&app, &store, id, source, png).await
}

#[tauri::command]
pub(crate) async fn get_attachment_pdf_preview(
    app: AppHandle, window: WebviewWindow, id: String,
) -> Result<AttachmentPdfPreview, String> {
    let store = session(&app, &window, &id)?;
    let (source, _) = authorized_source(&app, &store, &id).await?;
    if source.kind != "pdf" {
        return Err("Select a PDF attachment to preview its first page.".into());
    }
    let path = source.path.clone();
    let (png, page_count) = tauri::async_runtime::spawn_blocking(move || {
        aexus_note_native_text::pdf_preview(&path)
    }).await.map_err(|_| "The native PDF preview task failed.".to_owned())??;
    if page_count == 0 {
        return Err("The PDF has no pages to preview.".into());
    }
    let artwork = artwork(&app, &store, id, source, png).await?;
    Ok(AttachmentPdfPreview { artwork, page_count })
}
