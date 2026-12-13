mod platform;

#[cfg(target_os = "windows")]
pub(crate) use platform::read_pdf_stream;

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc, Arc, Mutex,
    },
    time::Duration,
};

use base64::Engine;
use serde::{Deserialize, Serialize};
use tauri::{
    http::{header, Method, Request, Response, StatusCode},
    webview::PageLoadEvent,
    AppHandle, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
};

const MAX_SVG_BYTES: usize = 32 * 1024 * 1024;
const MAX_PAGE_POINTS: f64 = 14_400.0;
const EXPORT_TIMEOUT: Duration = Duration::from_secs(45);
static NEXT_EXPORT: AtomicU64 = AtomicU64::new(1);

pub(crate) const EXPORT_ORIGIN: &str = if cfg!(target_os = "windows") {
    "http://aexus-export.localhost"
} else {
    "aexus-export://localhost"
};

#[derive(Clone, Default)]
pub(crate) struct PdfExportState(Arc<Mutex<HashMap<String, Arc<str>>>>);

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PdfExportRequest {
    svg_markup: String,
    width: f64,
    height: f64,
    filename: Option<String>,
    diagram_id: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PdfExportFile {
    diagram_id: Option<String>,
    filename: String,
    format: &'static str,
    mime_type: &'static str,
    is_base64: bool,
    data: String,
}

impl PdfExportState {
    pub(crate) fn respond(&self, request: Request<Vec<u8>>) -> Response<Vec<u8>> {
        let head = request.method() == Method::HEAD;
        let (status, content) = if request.method() != Method::GET && !head {
            (StatusCode::METHOD_NOT_ALLOWED, None)
        } else {
            let html = self.0.lock().ok().and_then(|jobs| {
                jobs.get(request.uri().path().trim_start_matches('/')).cloned()
            });
            (if html.is_some() { StatusCode::OK } else { StatusCode::NOT_FOUND }, html)
        };
        let bytes = content.map_or_else(Vec::new, |html| html.as_bytes().to_vec());
        let length = bytes.len();
        let mut response = Response::new(if head { Vec::new() } else { bytes });
        *response.status_mut() = status;
        let headers = response.headers_mut();
        headers.insert(header::CONTENT_TYPE, "text/html; charset=utf-8".parse().expect("static MIME"));
        headers.insert(header::CACHE_CONTROL, "no-store".parse().expect("static cache policy"));
        headers.insert(header::X_CONTENT_TYPE_OPTIONS, "nosniff".parse().expect("static content policy"));
        if let Ok(value) = length.to_string().parse() {
            headers.insert(header::CONTENT_LENGTH, value);
        }
        let csp = format!(
            "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data: blob: {}; font-src data: {}; base-uri {}; frame-src 'none'; object-src 'none'",
            crate::protocol::DRAWIO_ORIGIN,
            crate::protocol::DRAWIO_ORIGIN,
            crate::protocol::DRAWIO_ORIGIN,
        );
        if let Ok(value) = csp.parse() {
            headers.insert(header::CONTENT_SECURITY_POLICY, value);
        }
        response
    }

    pub(crate) fn insert(&self, key: String, html: String) -> Result<(), String> {
        self.0.lock()
            .map_err(|_| "The PDF export session is unavailable.".to_owned())?
            .insert(key, Arc::from(html));
        Ok(())
    }

    pub(crate) fn remove(&self, key: &str) {
        if let Ok(mut jobs) = self.0.lock() {
            jobs.remove(key);
        }
    }
}

struct ExportJob {
    state: PdfExportState,
    key: String,
    window: Option<WebviewWindow>,
}

impl Drop for ExportJob {
    fn drop(&mut self) {
        self.state.remove(&self.key);
        if let Some(window) = &self.window {
            let _ = window.destroy();
        }
    }
}

fn page_dimensions(request: &PdfExportRequest) -> Result<(f64, f64), String> {
    if request.svg_markup.trim().is_empty() || request.svg_markup.len() > MAX_SVG_BYTES {
        return Err("The PDF export requires a nonempty SVG smaller than 32 MiB.".to_owned());
    }
    if !request.width.is_finite() || !request.height.is_finite()
        || request.width <= 0.0 || request.height <= 0.0
    {
        return Err("The PDF page dimensions must be positive finite numbers.".to_owned());
    }
    let width = request.width.ceil().max(240.0);
    let height = request.height.ceil().max(180.0);
    if width > MAX_PAGE_POINTS || height > MAX_PAGE_POINTS {
        return Err("This export supports pages up to 14,400 points (200 inches). Export a smaller selection.".to_owned());
    }
    Ok((width, height))
}

fn export_html(svg: &str, width: f64, height: f64) -> String {
    format!(
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><base href=\"{}/\"><style>@page{{margin:0;size:{width}pt {height}pt;}}html,body{{margin:0;padding:0;width:{width}px;height:{height}px;background:#fff;overflow:hidden;}}svg{{display:block;width:{width}px;height:{height}px;}}</style></head><body>{svg}</body></html>",
        crate::protocol::DRAWIO_ORIGIN,
    )
}

#[tauri::command]
pub(crate) async fn export_vector_pdf(
    app: AppHandle,
    exports: State<'_, PdfExportState>,
    request: PdfExportRequest,
) -> Result<PdfExportFile, String> {
    let (width, height) = page_dimensions(&request)?;
    let key = format!("job-{}", NEXT_EXPORT.fetch_add(1, Ordering::Relaxed));
    let url = format!("{EXPORT_ORIGIN}/{key}")
        .parse::<tauri::Url>()
        .map_err(|error| error.to_string())?;
    let state = exports.inner().clone();
    state.insert(key.clone(), export_html(&request.svg_markup, width, height))?;
    let mut job = ExportJob { state, key: key.clone(), window: None };
    let (sender, receiver) = mpsc::channel::<Result<Vec<u8>, String>>();
    let destroyed_sender = sender.clone();
    let started = AtomicBool::new(false);
    let allowed_url = url.clone();
    let page_url = url.clone();
    let window = WebviewWindowBuilder::new(&app, format!("pdf-{key}"), WebviewUrl::External(url))
        .title("Aexus PDF Export")
        .visible(false)
        .focused(false)
        .skip_taskbar(true)
        .decorations(false)
        .inner_size(width, height)
        .on_navigation(move |destination| *destination == allowed_url)
        .on_page_load(move |window, event| {
            if event.event() != PageLoadEvent::Finished
                || event.url() != &page_url
                || started.swap(true, Ordering::AcqRel)
            {
                return;
            }
            let failed = sender.clone();
            let completion = sender.clone();
            if let Err(error) = window.with_webview(move |native| {
                if let Err(error) = platform::capture(native, width, height, completion.clone()) {
                    let _ = completion.send(Err(error));
                }
            }) {
                let _ = failed.send(Err(error.to_string()));
            }
        })
        .build()
        .map_err(|error| format!("Could not create the hidden PDF renderer: {error}"))?;
    #[cfg(not(target_os = "macos"))]
    let _ = window.remove_menu();
    window.on_window_event(move |event| {
        if matches!(event, tauri::WindowEvent::Destroyed) {
            let _ = destroyed_sender.send(Err("The hidden PDF renderer closed before export completed.".to_owned()));
        }
    });
    job.window = Some(window);
    let bytes = tauri::async_runtime::spawn_blocking(move || {
        receiver.recv_timeout(EXPORT_TIMEOUT)
            .map_err(|_| "The native PDF renderer did not complete within 45 seconds.".to_owned())?
    })
    .await
    .map_err(|error| format!("The native PDF export task failed: {error}"))??;
    if !bytes.starts_with(b"%PDF-") {
        return Err("The native PDF renderer returned an invalid document.".to_owned());
    }
    Ok(PdfExportFile {
        diagram_id: request.diagram_id,
        filename: request.filename.filter(|name| !name.trim().is_empty())
            .unwrap_or_else(|| "diagram.pdf".to_owned()),
        format: "pdf",
        mime_type: "application/pdf",
        is_base64: true,
        data: base64::engine::general_purpose::STANDARD.encode(bytes),
    })
}
