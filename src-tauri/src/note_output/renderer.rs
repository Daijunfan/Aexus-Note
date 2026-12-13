//! Windows WebView2 output shares the script-free protocol outside editor lifecycles.
use std::sync::{atomic::{AtomicBool, AtomicU64, Ordering}, mpsc};
use std::time::Duration;

use tauri::{webview::PageLoadEvent, AppHandle, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};

use crate::pdf::{PdfExportState, EXPORT_ORIGIN};

use super::platform;

const LOAD_TIMEOUT: Duration = Duration::from_secs(45);
static NEXT_NOTE_OUTPUT: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Mode { Pdf, Print }

pub(super) enum Output { Loaded, Pdf(Vec<u8>), PrintDialogRequested }
pub(super) type Completion = mpsc::Sender<Result<Output, String>>;

struct OutputJob {
    state: PdfExportState,
    key: String,
    window: Option<WebviewWindow>,
    detached: bool,
}

impl Drop for OutputJob {
    fn drop(&mut self) {
        if self.detached { return; }
        self.state.remove(&self.key);
        if let Some(window) = &self.window { let _ = window.destroy(); }
    }
}

pub(super) async fn export_pdf(
    app: &AppHandle,
    state: PdfExportState,
    html: String,
    title: String,
) -> Result<Vec<u8>, String> {
    let (result, _) = run(app, state, html, title, Mode::Pdf).await?;
    match result {
        Output::Pdf(bytes) if bytes.starts_with(b"%PDF-") => Ok(bytes),
        _ => Err("The native note renderer did not return a valid PDF document.".to_owned()),
    }
}

pub(super) async fn print(
    app: &AppHandle,
    state: PdfExportState,
    html: String,
    title: String,
) -> Result<Option<String>, String> {
    let (result, label) = run(app, state, html, title, Mode::Print).await?;
    match result {
        Output::PrintDialogRequested => Ok(label),
        _ => Err("The native print dialog could not be requested.".to_owned()),
    }
}

async fn run(
    app: &AppHandle,
    state: PdfExportState,
    mut html: String,
    title: String,
    mode: Mode,
) -> Result<(Output, Option<String>), String> {
    let keep_print_window = mode == Mode::Print;
    if keep_print_window {
        // ShowPrintUI has no print-settings parameter. The native system dialog can
        // override these document margins; they match the reference note print geometry.
        html = html.replacen("</head>", "<style>@page{margin:48pt 54pt}</style></head>", 1);
    }
    let sequence = NEXT_NOTE_OUTPUT.fetch_add(1, Ordering::Relaxed);
    let key = format!("note-output-{sequence}");
    let label = format!("{}-note-{sequence}", if mode == Mode::Pdf { "pdf" } else { "print" });
    let url = format!("{EXPORT_ORIGIN}/{key}").parse::<tauri::Url>()
        .map_err(|error| format!("Could not create the native note output URL: {error}"))?;
    state.insert(key.clone(), html)?;
    let mut job = OutputJob { state: state.clone(), key: key.clone(), window: None, detached: false };
    let (completion, receiver) = mpsc::channel();
    let closed = completion.clone();
    let started = AtomicBool::new(false);
    let allowed_url = url.clone();
    let page_url = url.clone();
    let english = crate::menu::is_english(app);
    let caption = if mode == Mode::Print {
        if english { format!("Print — {title}") } else { format!("打印 — {title}") }
    } else if english {
        "Aexus Note PDF Export".to_owned()
    } else {
        "Aexus Note PDF 导出".to_owned()
    };
    let window = WebviewWindowBuilder::new(app, &label, WebviewUrl::External(url))
        .title(caption)
        .visible(false)
        .focused(false)
        .skip_taskbar(!keep_print_window)
        .decorations(keep_print_window)
        .inner_size(816.0, 1056.0)
        .on_navigation(move |destination| *destination == allowed_url)
        .on_page_load(move |window, event| {
            if event.event() != PageLoadEvent::Finished || event.url() != &page_url
                || started.swap(true, Ordering::AcqRel) { return; }
            let _ = completion.send(Ok(Output::Loaded));
            let presentation = if keep_print_window {
                window.show().and_then(|()| window.set_focus())
            } else { Ok(()) };
            if let Err(error) = presentation {
                let _ = completion.send(Err(error.to_string()));
                return;
            }
            let callback = completion.clone();
            let native_title = title.clone();
            if let Err(error) = window.with_webview(move |native| {
                if let Err(error) = platform::perform(native, mode, &native_title, callback.clone()) {
                    let _ = callback.send(Err(error));
                }
            }) {
                let _ = completion.send(Err(error.to_string()));
            }
        })
        .build().map_err(|error| format!("Could not create the native note renderer: {error}"))?;
    #[cfg(not(target_os = "macos"))]
    let _ = window.remove_menu();
    let cleanup_state = state;
    window.on_window_event(move |event| {
        if matches!(event, WindowEvent::Destroyed) {
            cleanup_state.remove(&key);
            let _ = closed.send(Err("The native note output window was closed.".to_owned()));
        }
    });
    job.window = Some(window);
    let result = tauri::async_runtime::spawn_blocking(move || {
        let loaded = receiver.recv_timeout(LOAD_TIMEOUT)
            .map_err(|_| "The native note renderer did not load within 45 seconds.".to_owned())??;
        if !matches!(loaded, Output::Loaded) { return Ok(loaded); }
        if mode == Mode::Print {
            // A user may leave the native print panel open. Never time out and destroy it.
            receiver.recv().map_err(|_| "The native print session ended unexpectedly.".to_owned())?
        } else {
            receiver.recv_timeout(LOAD_TIMEOUT)
                .map_err(|_| "The native note PDF did not complete within 45 seconds.".to_owned())?
        }
    }).await.map_err(|error| format!("The native note renderer task failed: {error}"))??;
    if keep_print_window && matches!(result, Output::PrintDialogRequested) {
        // WebView2 ShowPrintUI offers no completion callback. Retain the read-only
        // output window until the user closes it; its destruction owns resource cleanup.
        job.detached = true;
        return Ok((result, Some(label)));
    }
    Ok((result, None))
}
