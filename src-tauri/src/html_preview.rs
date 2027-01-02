//! Ephemeral documents. The URL contains no HTML or filesystem path.
use std::{
    collections::VecDeque,
    sync::Mutex,
    time::{Duration, Instant},
};
use tauri::{
    http::{Method, Request, Response, StatusCode},
    State, Webview,
};
use uuid::Uuid;

const ORIGIN: &str = if cfg!(target_os = "windows") {
    "http://aexus-preview.localhost"
} else {
    "aexus-preview://localhost"
};
const POLICY: &str = "sandbox allow-scripts; default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; connect-src 'none'; worker-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors tauri://localhost http://tauri.localhost https://tauri.localhost http://localhost:1420 http://127.0.0.1:1420";

// WebView2 / WKWebView may run initialization scripts in subframes. Disable native IPC
// transports in both `aexus-preview:` and `aexus-drawio:` subframes, and block `aexus-drawio`
// bridge access from untrusted `aexus-preview:` documents.
pub(crate) const GUARD: &str = r#";
(function () {
  const isPreview = location.protocol === 'aexus-preview:' || location.hostname === 'aexus-preview.localhost';
  const isDrawio = location.protocol === 'aexus-drawio:' || location.hostname === 'aexus-drawio.localhost';
  if (!isPreview && !isDrawio) return;
  const deny = () => { throw new Error('Subframe has no native bridge'); };
  if (window.chrome?.webview) {
    try { Object.defineProperty(window.chrome.webview, 'postMessage', { value: deny, writable: false, configurable: false }); } catch (_) {}
  }
  for (const key of ['__TAURI_INTERNALS__', '__TAURI__', '__TAURI_IPC__']) {
    if (key in window) {
      try { Object.defineProperty(window, key, { value: undefined, writable: false, configurable: false }); } catch (_) {}
    }
  }
  if (isPreview) {
    try { Object.defineProperty(window, 'fetch', { value: deny, writable: false, configurable: false }); } catch (_) {}
    try { Object.defineProperty(window, '__AEXUS_CROSS_NATIVE__', { value: undefined, writable: false, configurable: false }); } catch (_) {}
    if (window.webkit?.messageHandlers) {
      try { Object.defineProperty(window.webkit, 'messageHandlers', { value: Object.freeze({}), writable: false, configurable: false }); } catch (_) {}
    }
    return;
  }
  // In aexus-drawio subframes, allow same-origin diagram asset fetches while denying Tauri IPC transport.
  if (typeof window.fetch === 'function') {
    const nativeFetch = window.fetch.bind(window);
    const guardedFetch = (input, init) => {
      try {
        const raw = typeof input === 'string' ? input : (input && typeof input.url === 'string' ? input.url : '');
        if (raw) {
          const parsed = new URL(raw, location.href);
          if (parsed.protocol === 'ipc:' || parsed.hostname === 'ipc.localhost' || parsed.protocol === 'tauri:' || parsed.hostname === 'tauri.localhost') {
            return Promise.reject(new Error('Drawio subframe cannot access native IPC'));
          }
        }
      } catch (_) {}
      return nativeFetch(input, init);
    };
    try { Object.defineProperty(window, 'fetch', { value: guardedFetch, writable: false, configurable: false }); } catch (_) {}
  }
  if (window.webkit?.messageHandlers?.ipc) {
    try { Object.defineProperty(window.webkit.messageHandlers, 'ipc', { value: { postMessage: deny }, writable: false, configurable: false }); } catch (_) {}
  }
})();
"#;

struct Job {
    owner: String,
    path: String,
    created: Instant,
    html: String,
}

#[derive(Default)]
pub(crate) struct Previews(Mutex<VecDeque<Job>>);

impl Previews {
    fn issue(&self, owner: &str, html: String) -> Result<String, String> {
        if html.len() > 4 * 1024 * 1024 {
            return Err("HTML preview exceeds 4 MiB".into());
        }
        let path = format!("/{}.html", Uuid::new_v4());
        let url = format!("{ORIGIN}{path}");
        let mut jobs = self.0.lock().map_err(|_| "Preview queue unavailable")?;
        if jobs.len() >= 8 {
            jobs.pop_front();
        }
        jobs.push_back(Job {
            owner: owner.into(),
            path,
            created: Instant::now(),
            html,
        });
        Ok(url)
    }

    fn release(&self, owner: &str, url: &str) {
        if let (Some(path), Ok(mut jobs)) = (url.strip_prefix(ORIGIN), self.0.lock()) {
            jobs.retain(|j| j.owner != owner || j.path != path);
        }
    }

    pub(crate) fn respond(&self, owner: &str, req: Request<Vec<u8>>) -> Response<Vec<u8>> {
        let (status, body) = if req.method() != Method::GET {
            (StatusCode::METHOD_NOT_ALLOWED, Vec::new())
        } else if req
            .headers()
            .get("sec-fetch-dest")
            .is_some_and(|dest| dest != "iframe")
        {
            // WKWebView can omit Fetch Metadata for a custom scheme.
            (StatusCode::FORBIDDEN, Vec::new())
        } else {
            let job = self.0.lock().ok().and_then(|mut jobs| {
                jobs.retain(|j| j.created.elapsed() < Duration::from_secs(30));
                // A refresh can issue another GET for the same mounted iframe.
                jobs.iter()
                    .find(|j| j.owner == owner && j.path == req.uri().path())
                    .map(|j| j.html.as_bytes().to_vec())
            });
            match job {
                Some(body) => (StatusCode::OK, body),
                None => (StatusCode::NOT_FOUND, Vec::new()),
            }
        };
        Response::builder()
            .status(status)
            .header("Content-Type", "text/html; charset=utf-8")
            .header("Content-Security-Policy", POLICY)
            .header("X-Content-Type-Options", "nosniff")
            .header("Cache-Control", "no-store")
            .header("Referrer-Policy", "no-referrer")
            .header(
                "Permissions-Policy",
                "camera=(), microphone=(), geolocation=(), clipboard-read=(), clipboard-write=()",
            )
            .body(body)
            .expect("static preview headers")
    }
}

#[tauri::command]
pub(crate) fn create_html_preview_url(
    webview: Webview,
    state: State<'_, Previews>,
    html: String,
) -> Result<String, String> {
    state.issue(webview.label(), html)
}

#[tauri::command]
pub(crate) fn release_html_preview_url(webview: Webview, state: State<'_, Previews>, url: String) {
    state.release(webview.label(), &url);
}

fn external(url: &str) -> Result<reqwest::Url, String> {
    let parsed = reqwest::Url::parse(url).map_err(|_| "Invalid URL")?;
    if !matches!(parsed.scheme(), "http" | "https")
        || parsed.host_str().is_none()
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || url.chars().any(char::is_control)
    {
        return Err("Only HTTP(S) links without credentials are allowed".into());
    }
    Ok(parsed)
}

#[tauri::command]
pub(crate) fn open_external_url(url: String) -> Result<(), String> {
    crate::updater::open_browser(&external(&url)?)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn isolated_preview_reloads_until_owner_releases_it() {
        let state = Previews::default();
        let html = "<script>document.title='demo'</script>";
        let url = state.issue("main", html.into()).unwrap();
        let request = |method| {
            Request::builder()
                .method(method)
                .uri(&url)
                .body(vec![])
                .unwrap()
        };
        assert_eq!(state.respond("main", request("POST")).status(), 405);
        assert_eq!(state.respond("other", request("GET")).status(), 404);
        let mut top = request("GET");
        top.headers_mut()
            .insert("sec-fetch-dest", "document".parse().unwrap());
        assert_eq!(state.respond("main", top).status(), 403);
        let response = state.respond("main", request("GET"));
        assert_eq!(response.body(), html.as_bytes());
        let policy = response.headers()["content-security-policy"]
            .to_str()
            .unwrap();
        assert!(policy.contains("sandbox allow-scripts;") && policy.contains("connect-src 'none'"));
        assert!(!policy.contains("allow-same-origin"));
        state.release("other", &url);
        assert_eq!(
            state.respond("main", request("GET")).body(),
            html.as_bytes()
        );
        state.release("main", &url);
        assert_eq!(state.respond("main", request("GET")).status(), 404);
        assert!(state
            .issue("main", "x".repeat(4 * 1024 * 1024 + 1))
            .is_err());
    }

    #[test]
    fn expired_preview_is_never_served() {
        let state = Previews::default();
        let url = state.issue("main", "expired".into()).unwrap();
        state.0.lock().unwrap()[0].created -= Duration::from_secs(31);
        let req = Request::builder().uri(url).body(vec![]).unwrap();
        assert_eq!(state.respond("main", req).status(), 404);
    }

    #[test]
    fn only_web_links() {
        assert!(external("https://example.org/").is_ok());
        for bad in [
            "file:///etc/hosts",
            "javascript:alert(1)",
            "https://user@example.com",
            "aexus://note/1",
            "data:text/plain,x",
        ] {
            assert!(external(bad).is_err());
        }
    }
}
