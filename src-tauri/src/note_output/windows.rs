//! Native editor scenes; every frontend owns an independent note save queue.
use serde::Serialize;
use serde_json::json;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

use crate::routing::Store;
use super::quick_note::{self, Opening};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct NoteWindowResult {
    id: String,
    label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    owner_request_id: Option<String>,
}

#[derive(Clone, Copy)]
enum Scene {
    Detached,
    Quick { opening: Opening, local: bool },
}

impl Scene {
    fn label(self, id: &str) -> String {
        match self {
            Self::Detached => format!("note-{id}"),
            Self::Quick { .. } => "quick-note".to_owned(),
        }
    }

    fn route(self, id: &str) -> String {
        let key = match self {
            Self::Detached => "noteWindow",
            Self::Quick { .. } => "quickNote",
        };
        format!("index.html?{key}={}", urlencoding::encode(id))
    }

    fn size(self) -> ((f64, f64), (f64, f64)) {
        match self {
            Self::Detached => ((580.0, 640.0), (420.0, 380.0)),
            Self::Quick { .. } => ((440.0, 520.0), (360.0, 340.0)),
        }
    }
}

pub(super) async fn open(app: AppHandle, id: String) -> Result<NoteWindowResult, String> {
    open_scene(app, id, Scene::Detached).await
}

pub(super) async fn open_quick(
    app: AppHandle,
    caller: String,
    id: String,
) -> Result<NoteWindowResult, String> {
    if !crate::lifecycle::is_editor_window(&caller) {
        return Err("Only an editor window can open the quick-note scene.".to_owned());
    }
    let scene = Scene::Quick { opening: quick_note::begin(&app)?, local: caller == "quick-note" };
    open_scene(app, id, scene).await
}

async fn open_scene(
    app: AppHandle,
    id: String,
    scene: Scene,
) -> Result<NoteWindowResult, String> {
    super::interactive_allowed(&app)?;
    available(&app)?;
    let workspace = app.state::<Store>().snapshot();
    let store = workspace.clone();
    let english = crate::menu::is_english(&app);
    let (id, title) = tauri::async_runtime::spawn_blocking(move || {
        let note = store.execute_core("note.get", json!({ "id": id }))?;
        let id = note["id"].as_str().filter(|value| valid_note_id(value))
            .ok_or_else(|| "The note has no valid window identifier.".to_owned())?.to_ascii_lowercase();
        let title = match scene {
            Scene::Quick { .. } => {
                // AppState does not reuse encrypted notes, even with an active session.
                if !quick_note::is_eligible(&note) {
                    return Err("Choose an unlocked, nondeleted quick note.".to_owned());
                }
                if english { "Quick Note" } else { "快速笔记" }.to_owned()
            }
            Scene::Detached if note["isRedacted"].as_bool() == Some(true) => {
                if english { "Locked Note" } else { "已锁定笔记" }.to_owned()
            }
            Scene::Detached => super::document::title_localized(&note, english),
        };
        Ok::<_, String>((id, title))
    }).await.map_err(|error| format!("Could not prepare the note window: {error}"))??;
    available(&app)?;
    workspace.require_current()?;
    if let Scene::Quick { opening, .. } = scene {
        // A replacement may have both started and finished during note.get.
        quick_note::ensure_current(&app, opening)?;
    }
    let label = scene.label(&id);
    if let Some(window) = app.get_webview_window(&label) {
        let owner_request_id = reuse(&app, &window, scene, &id, &title).await?;
        return Ok(NoteWindowResult { id, label, owner_request_id });
    }
    if matches!(scene, Scene::Quick { local: true, .. }) {
        return Err("The quick-note editor was closed before it could switch notes.".to_owned());
    }
    let ((width, height), (minimum_width, minimum_height)) = scene.size();
    let window = match WebviewWindowBuilder::new(&app, &label, WebviewUrl::App(scene.route(&id).into()))
        .title(&title)
        .theme(crate::menu::current_theme(&app))
        .background_color(crate::menu::window_background_color(&app))
        .inner_size(width, height)
        .min_inner_size(minimum_width, minimum_height)
        .decorations(true)
        .disable_drag_drop_handler()
        .center()
        .visible(false)
        .focused(false)
        .build()
    {
        Ok(window) => {
            #[cfg(not(target_os = "macos"))]
            let _ = window.remove_menu();
            window
        }
        Err(error) => {
            let message = format!("Could not open the note window: {error}");
            drop(error);
            // Another open command may have created this singleton on the UI
            // thread while this command was preparing its native window.
            if let Some(window) = app.get_webview_window(&label) {
                let owner_request_id = reuse(&app, &window, scene, &id, &title).await?;
                return Ok(NoteWindowResult { id, label, owner_request_id });
            }
            return Err(message);
        }
    };
    // A global barrier, store replacement or teardown can race the UI build.
    let ready = available(&app).and_then(|()| workspace.require_current()).and_then(|()| match scene {
        Scene::Quick { opening, .. } => quick_note::created(&app, opening, id.clone()),
        Scene::Detached => Ok(()),
    });
    if let Err(error) = ready {
        let _ = window.destroy();
        return Err(error);
    }
    let _ = window.show();
    let _ = window.set_focus();
    Ok(NoteWindowResult { id, label, owner_request_id: None })
}

async fn reuse(
    app: &AppHandle,
    window: &WebviewWindow,
    scene: Scene,
    id: &str,
    title: &str,
) -> Result<Option<String>, String> {
    available(app)?;
    window.set_title(title).and_then(|()| window.unminimize())
        .and_then(|()| window.show()).and_then(|()| window.set_focus())
        .map_err(|error| error.to_string())?;
    if let Scene::Quick { opening, local } = scene {
        if local {
            // The caller adopts this id inside its current barrier, then ACKs
            // the private ticket. Do not wait on the editor's own barrier.
            return quick_note::local_open(app, opening, id.to_owned()).map(Some);
        }
        quick_note::request_open(app, window, opening, id.to_owned()).await?;
    }
    Ok(None)
}

pub(super) fn available(app: &AppHandle) -> Result<(), String> {
    if crate::lifecycle::is_global_barrier_pending(app) {
        return Err("Wait for the workspace save or lock operation before opening another note window.".to_owned());
    }
    Ok(())
}

fn valid_note_id(value: &str) -> bool {
    value.len() == 36 && value.bytes().enumerate().all(|(index, byte)| {
        if matches!(index, 8 | 13 | 18 | 23) { byte == b'-' } else { byte.is_ascii_hexdigit() }
    })
}
