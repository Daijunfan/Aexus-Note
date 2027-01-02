use std::path::{Component, Path, PathBuf};

use tauri::{
    http::{header, HeaderValue, Method, Request, Response, StatusCode},
    AppHandle, Manager, Runtime,
};

const TRANSPORT: &str = include_str!("../../src/api/drawio-transport.js");
const TRANSPORT_PATH: &str = "__aexus_cross_transport.js";
pub(crate) const DRAWIO_ORIGIN: &str = if cfg!(target_os = "windows") {
    "http://aexus-drawio.localhost"
} else {
    "aexus-drawio://localhost"
};
const OFFLINE_CSP: &str = "default-src 'self' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; style-src 'self' 'unsafe-inline' data: blob:; img-src 'self' data: blob:; font-src 'self' data: blob:; worker-src 'self' blob:; connect-src 'self' data: blob:; frame-src 'self' about: blob:; object-src 'none'; frame-ancestors 'self' tauri://localhost http://tauri.localhost https://tauri.localhost http://localhost:1420 http://127.0.0.1:1420";

#[derive(Clone)]
pub(crate) struct DrawioResources {
    webapp: Option<PathBuf>,
    bridge: Option<PathBuf>,
}

impl DrawioResources {
    pub(crate) fn discover<R: Runtime>(app: &AppHandle<R>) -> Self {
        let packaged = app.path().resource_dir().ok();
        let explicit = std::env::var_os("AEXUS_DRAWIO_WEBAPP_DIR").map(PathBuf::from);
        let development = if cfg!(debug_assertions) {
            Path::new(env!("CARGO_MANIFEST_DIR"))
                .parent()
                .map(|root| root.join("Resources"))
        } else {
            None
        };
        let webapp = packaged
            .as_ref()
            .map(|root| root.join("drawio-webapp"))
            .into_iter()
            .chain(explicit)
            .chain(development.map(|root| root.join("drawio-webapp")))
            .find(|root| root.join("index.html").is_file())
            .and_then(|root| root.canonicalize().ok());
        let bridge = webapp
            .as_ref()
            .and_then(|root| root.parent())
            .map(|root| root.join("drawio-bridge"))
            .filter(|root| root.join("PostConfig.js").is_file())
            .and_then(|root| root.canonicalize().ok());
        Self { webapp, bridge }
    }

    pub(crate) fn respond(&self, request: Request<Vec<u8>>) -> Response<Vec<u8>> {
        let is_head = request.method() == Method::HEAD;
        if request.method() == Method::OPTIONS {
            return response(StatusCode::NO_CONTENT, "text/plain", Vec::new(), false, false);
        }
        if request.method() != Method::GET && !is_head {
            return response(
                StatusCode::METHOD_NOT_ALLOWED,
                "text/plain; charset=utf-8",
                b"Only GET and HEAD are supported.".to_vec(),
                is_head,
                false,
            );
        }
        let Some(relative) = safe_relative_path(request.uri().path()) else {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain; charset=utf-8",
                b"Invalid resource path.".to_vec(),
                is_head,
                false,
            );
        };
        if relative == Path::new(TRANSPORT_PATH) {
            return response(
                StatusCode::OK,
                "text/javascript; charset=utf-8",
                TRANSPORT.as_bytes().to_vec(),
                is_head,
                false,
            );
        }
        let Some(webapp) = &self.webapp else {
            return response(
                StatusCode::SERVICE_UNAVAILABLE,
                "text/plain; charset=utf-8",
                b"The bundled Aexus Pad engine is unavailable.".to_vec(),
                is_head,
                false,
            );
        };
        let relative_text = relative.to_string_lossy().replace('\\', "/");
        let overlay = match relative_text.as_str() {
            "index.html" => Some("index.html"),
            "js/PreConfig.js" => Some("PreConfig.js"),
            "js/PostConfig.js" => Some("PostConfig.js"),
            "js/bootstrap.js" => Some("bootstrap.js"),
            _ => None,
        };
        let target = overlay
            .and_then(|name| self.bridge.as_ref().and_then(|root| contained_file(root, Path::new(name))))
            .or_else(|| contained_file(webapp, &relative));
        let Some(target) = target else {
            return response(
                StatusCode::NOT_FOUND,
                "text/plain; charset=utf-8",
                b"Resource not found.".to_vec(),
                is_head,
                false,
            );
        };
        let etag = if overlay.is_none() {
            file_etag(&target)
        } else {
            None
        };
        if let Some(ref tag) = etag {
            if request
                .headers()
                .get(header::IF_NONE_MATCH)
                .and_then(|v| v.to_str().ok())
                .is_some_and(|raw| if_none_match_matches(raw, tag))
            {
                return response_with_etag(StatusCode::NOT_MODIFIED, &content_type(&target), Vec::new(), true, false, Some(tag));
            }
        }
        let Ok(mut bytes) = std::fs::read(&target) else {
            return response(
                StatusCode::NOT_FOUND,
                "text/plain; charset=utf-8",
                b"Resource not found.".to_vec(),
                is_head,
                false,
            );
        };
        let is_html = matches!(
            target.extension().and_then(|extension| extension.to_str()),
            Some("html" | "htm")
        );
        if overlay.is_some() {
            bytes = adapt_bridge_resource(bytes, relative_text == "index.html");
        }
        let mime = content_type(&target);
        response_with_etag(StatusCode::OK, &mime, bytes, is_head, is_html, etag.as_deref())
    }
}

fn adapt_bridge_resource(bytes: Vec<u8>, is_entry: bool) -> Vec<u8> {
    let text = match String::from_utf8(bytes) {
        Ok(text) => text,
        Err(error) => return error.into_bytes(),
    };
    let mut adapted = text
        .replace("aexus-drawio://app", DRAWIO_ORIGIN)
        .replace(
            "window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.aexusDrawio",
            "window.__AEXUS_CROSS_NATIVE__",
        );
    if is_entry {
        adapted = adapted.replacen(
            "<head>",
            "<head><script src=\"__aexus_cross_transport.js\"></script>",
            1,
        );
    }
    adapted.into_bytes()
}

fn safe_relative_path(raw: &str) -> Option<PathBuf> {
    let decoded = urlencoding::decode(raw).ok()?;
    if decoded.contains(['\\', '\0', ':']) {
        return None;
    }
    let trimmed = decoded.trim_start_matches('/');
    if trimmed.is_empty() {
        return Some(PathBuf::from("index.html"));
    }
    let mut path = PathBuf::new();
    for component in Path::new(trimmed).components() {
        match component {
            Component::Normal(segment) => path.push(segment),
            _ => return None,
        }
    }
    Some(if path.as_os_str().is_empty() {
        PathBuf::from("index.html")
    } else {
        path
    })
}

fn contained_file(root: &Path, relative: &Path) -> Option<PathBuf> {
    let mut candidate = root.to_path_buf();
    for component in relative.components() {
        match component {
            Component::Normal(segment) => candidate.push(segment),
            _ => return None,
        }
    }
    let file = candidate.canonicalize().ok()?;
    (file.starts_with(root) && file.is_file()).then_some(file)
}

fn content_type(path: &Path) -> String {
    match path.extension().and_then(|extension| extension.to_str()) {
        Some("js" | "mjs" | "cjs") => "text/javascript; charset=utf-8".to_owned(),
        Some("html" | "htm") => "text/html; charset=utf-8".to_owned(),
        Some("css") => "text/css; charset=utf-8".to_owned(),
        Some("properties" | "txt") => "text/plain; charset=utf-8".to_owned(),
        Some("xml" | "drawio") => "application/xml; charset=utf-8".to_owned(),
        _ => mime_guess::from_path(path).first_or_octet_stream().to_string(),
    }
}

fn file_etag(path: &Path) -> Option<String> {
    let meta = std::fs::metadata(path).ok()?;
    let modified = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    Some(format!("\"{}-{}-{}\"", env!("CARGO_PKG_VERSION"), meta.len(), modified))
}

fn if_none_match_matches(header_value: &str, etag: &str) -> bool {
    let target = etag.trim().strip_prefix("W/").unwrap_or(etag.trim());
    header_value.split(',').any(|candidate| {
        let trimmed = candidate.trim();
        trimmed == "*" || trimmed.strip_prefix("W/").unwrap_or(trimmed) == target
    })
}

fn response(
    status: StatusCode,
    mime: &str,
    data: Vec<u8>,
    head: bool,
    html: bool,
) -> Response<Vec<u8>> {
    response_with_etag(status, mime, data, head, html, None)
}

fn response_with_etag(
    status: StatusCode,
    mime: &str,
    data: Vec<u8>,
    head: bool,
    html: bool,
    etag: Option<&str>,
) -> Response<Vec<u8>> {
    let length = data.len();
    let mut response = Response::new(if head { Vec::new() } else { data });
    *response.status_mut() = status;
    let headers = response.headers_mut();
    if let Ok(value) = HeaderValue::from_str(mime) {
        headers.insert(header::CONTENT_TYPE, value);
    }
    if status != StatusCode::NOT_MODIFIED {
        if let Ok(value) = HeaderValue::from_str(&length.to_string()) {
            headers.insert(header::CONTENT_LENGTH, value);
        }
    }
    headers.insert(
        header::ACCESS_CONTROL_ALLOW_METHODS,
        HeaderValue::from_static("GET, HEAD, OPTIONS"),
    );
    headers.insert(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-cache"));
    if let Some(tag) = etag {
        if let Ok(value) = HeaderValue::from_str(tag) {
            headers.insert(header::ETAG, value);
        }
    }
    if html {
        headers.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static(OFFLINE_CSP));
    }
    response
}
