use std::{path::Path, sync::Mutex};

use tauri::{AppHandle, Emitter, Manager, Url, WebviewWindow};

#[derive(Default)]
pub(crate) struct Pending(Mutex<Vec<OpenTarget>>);

#[derive(serde::Serialize)]
#[serde(untagged)]
pub(crate) enum OpenTarget {
    Link(String),
    File { path: String },
}

fn file_target(path: &Path) -> Option<OpenTarget> {
    let extension = path.extension()?.to_str()?;
    if !["drawio", "md", "markdown", "txt", "rtf"]
        .iter()
        .any(|accepted| extension.eq_ignore_ascii_case(accepted))
        || !path.is_file()
    {
        return None;
    }
    Some(OpenTarget::File { path: path.to_str()?.to_owned() })
}

fn open_target(value: &str) -> Option<OpenTarget> {
    let path = Path::new(value);
    if path.is_absolute() {
        return file_target(path);
    }
    let url = Url::parse(value).ok()?;
    match url.scheme() {
        "file" => file_target(&url.to_file_path().ok()?),
        "aexus-cross" | "aexus-notes" | "aexus" if url.host_str().is_some() => {
            Some(OpenTarget::Link(url.into()))
        }
        _ => None,
    }
}

pub(crate) fn accept(app: &AppHandle, value: &str) {
    let Some(target) = open_target(value) else { return };
    if let Ok(mut pending) = app.state::<Pending>().0.lock() {
        pending.push(target);
    }
    // The queue also covers URLs arriving before the renderer has subscribed.
    if let Err(error) = app.emit_to("main", "aexus://gui-open-pending", ()) {
        eprintln!("Unable to notify the workspace of an external link: {error}");
    }
}

#[cfg(target_os = "windows")]
pub(crate) fn forwarded(app: &AppHandle, args: Vec<String>, _: String) {
    if args.len() > 1 {
        for target in args.iter().skip(1) {
            accept(app, target);
        }
    } else if let Some(window) = app.get_webview_window("main") {
        if let Err(error) = show_main_workspace(window) {
            eprintln!("Unable to focus the workspace: {error}");
        }
    }
}

#[tauri::command]
pub(crate) fn show_main_workspace(window: WebviewWindow) -> Result<(), String> {
    if window.label() != "main" {
        return Err("Only the main window can be raised for an external link.".to_owned());
    }
    #[cfg(debug_assertions)]
    if crate::audit::is_active(window.app_handle()) {
        return Ok(());
    }
    window.unminimize().and_then(|()| window.show()).and_then(|()| window.set_focus())
        .map_err(|error| error.to_string())
}

#[tauri::command]
pub(crate) fn pending_gui_links(window: WebviewWindow) -> Result<Vec<OpenTarget>, String> {
    if window.label() != "main" {
        return Err("External links can only be opened in the main window.".to_owned());
    }
    let state = window.state::<Pending>();
    let mut pending = state.0.lock().map_err(|_| "The external link queue is unavailable.")?;
    Ok(std::mem::take(&mut *pending))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn handles_associated_files_and_legacy_links() {
        let fixture = tempfile::tempdir().unwrap();
        for name in ["测试图.DRAWIO", "A note.md", "A note.markdown", "Note.txt", "Rich Note.rtf"] {
            let path = fixture.path().join(name);
            std::fs::File::create(&path).unwrap();
            assert!(matches!(open_target(path.to_str().unwrap()), Some(OpenTarget::File { .. })));
            let url = Url::from_file_path(&path).unwrap();
            let Some(OpenTarget::File { path: received }) = open_target(url.as_str()) else {
                panic!("Associated file URL did not open: {url}");
            };
            assert_eq!(Path::new(&received), path);
        }
        let unsupported = fixture.path().join("foreign.html");
        std::fs::File::create(&unsupported).unwrap();
        assert!(open_target(unsupported.to_str().unwrap()).is_none());
        let folder = fixture.path().join("not-a-file.md");
        std::fs::create_dir(&folder).unwrap();
        assert!(open_target(folder.to_str().unwrap()).is_none());
        assert!(matches!(open_target("aexus-notes://new"), Some(OpenTarget::Link(_))));
        assert!(open_target("https://example.com/not-a-local-note.md").is_none());
    }
}
