//! Explicit, isolated debug startup verification. Never enabled in release builds.

mod paths;
#[cfg(target_os = "macos")]
mod scheduling;
#[cfg(any(target_os = "macos", target_os = "windows"))]
mod snapshot;

use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};

use paths::isolated_file;

use serde_json::{json, Value};
use tauri::{
    webview::{PageLoadEvent, PageLoadPayload},
    AppHandle, Manager, Webview,
};

const DEFAULT_TIMEOUT_MS: u64 = 45_000;
const MAX_TIMEOUT_MS: u64 = 120_000;
const MAX_SCRIPT_BYTES: u64 = 2 * 1024 * 1024;

#[derive(Clone)]
pub(crate) struct AuditConfiguration {
    database: PathBuf,
    result: PathBuf,
    root: PathBuf,
    script: Option<String>,
    timeout: Duration,
}

pub(crate) struct AuditState {
    configuration: Option<AuditConfiguration>,
    reported: AtomicBool,
    script_started: AtomicBool,
}

impl AuditState {
    pub(crate) fn new(configuration: Option<AuditConfiguration>) -> Self {
        Self {
            configuration,
            reported: AtomicBool::new(false),
            script_started: AtomicBool::new(false),
        }
    }
}

impl AuditConfiguration {
    pub(crate) fn from_environment() -> Result<Option<Self>, String> {
        let Some(result) = std::env::var_os("AEXUS_CROSS_AUDIT_RESULT") else {
            return Ok(None);
        };
        let result = isolated_file(result, "AEXUS_CROSS_AUDIT_RESULT")?;
        if result.path.extension().and_then(|value| value.to_str())
            .is_none_or(|value| !value.eq_ignore_ascii_case("json"))
        {
            return Err("AEXUS_CROSS_AUDIT_RESULT must be a JSON file.".to_owned());
        }
        if result.path.try_exists().map_err(|error| error.to_string())? {
            return Err("AEXUS_CROSS_AUDIT_RESULT must name a new file for this audit.".to_owned());
        }
        let database = std::env::var_os("AEXUS_DB_PATH")
            .ok_or_else(|| "Audit mode requires an explicit isolated AEXUS_DB_PATH.".to_owned())?;
        let database = isolated_file(database, "AEXUS_DB_PATH")?;
        if database.root != result.root {
            return Err("Audit database and result must share the same isolated manager root.".to_owned());
        }
        // SQLite may open these adjacent files during startup, before the
        // audit script runs. Require the same containment as for the DB.
        for suffix in ["-wal", "-shm", "-journal"] {
            let mut path = database.path.as_os_str().to_owned();
            path.push(suffix);
            let sidecar = isolated_file(path, "audit database sidecar")?;
            if sidecar.root != database.root {
                return Err("An audit database sidecar escaped its manager root.".to_owned());
            }
        }
        let same_path = database.path == result.path
            || (cfg!(any(target_os = "macos", target_os = "windows"))
                && database.path.to_string_lossy().eq_ignore_ascii_case(&result.path.to_string_lossy()));
        if same_path {
            return Err("Audit result must not replace the isolated database.".to_owned());
        }
        let timeout_ms = match std::env::var("AEXUS_CROSS_AUDIT_TIMEOUT_MS") {
            Ok(raw) => raw.parse::<u64>()
                .map_err(|_| "AEXUS_CROSS_AUDIT_TIMEOUT_MS must be an integer.".to_owned())?,
            Err(std::env::VarError::NotPresent) => DEFAULT_TIMEOUT_MS,
            Err(error) => return Err(error.to_string()),
        };
        if !(1_000..=MAX_TIMEOUT_MS).contains(&timeout_ms) {
            return Err(format!("Audit timeout must be between 1000 and {MAX_TIMEOUT_MS} ms."));
        }
        let script = std::env::var_os("AEXUS_CROSS_AUDIT_SCRIPT")
            .map(|raw| {
                let path = PathBuf::from(raw);
                if !path.is_absolute() {
                    return Err("AEXUS_CROSS_AUDIT_SCRIPT must be an absolute file path.".to_owned());
                }
                let metadata = fs::symlink_metadata(&path).map_err(|error| error.to_string())?;
                if !metadata.is_file() || metadata.file_type().is_symlink()
                    || metadata.len() > MAX_SCRIPT_BYTES
                {
                    return Err("Audit script must be a regular UTF-8 file of at most 2 MiB.".to_owned());
                }
                fs::read_to_string(path).map_err(|error| error.to_string())
            })
            .transpose()?;
        Ok(Some(Self {
            database: database.path,
            result: result.path,
            root: result.root,
            script,
            timeout: Duration::from_millis(timeout_ms),
        }))
    }

    pub(crate) fn database_path(&self) -> &Path {
        &self.database
    }

    pub(crate) fn hide_windows(&self, context: &mut tauri::Context<tauri::Wry>) {
        for window in &mut context.config_mut().app.windows {
            window.visible = false;
            window.focus = false;
            #[cfg(target_os = "macos")]
            if window.label == "main" && scheduling::supported() {
                // Request the policy at construction, then verify the live
                // WKPreferences before running the manager's script.
                window.background_throttling =
                    Some(tauri::utils::config::BackgroundThrottlingPolicy::Disabled);
            }
        }
    }

    fn write_report(&self, result: &Value) -> Result<(), String> {
        let destination = isolated_file(self.result.as_os_str().to_owned(), "audit result")?;
        if destination.root != self.root || destination.path != self.result {
            return Err("The predetermined audit result directory changed.".to_owned());
        }
        let mut bytes = serde_json::to_vec_pretty(result).map_err(|error| error.to_string())?;
        bytes.push(b'\n');
        // Publish a fully written sibling without ever opening an existing
        // destination for writing, including a late hard link to the database.
        let parent = self.result.parent().ok_or_else(|| "Missing audit directory.".to_owned())?;
        let mut file = tempfile::NamedTempFile::new_in(parent).map_err(|error| error.to_string())?;
        file.write_all(&bytes).map_err(|error| error.to_string())?;
        file.as_file().sync_all().map_err(|error| error.to_string())?;
        file.persist_noclobber(&self.result).map_err(|error| error.to_string())?;
        Ok(())
    }

    pub(crate) fn fail_before_runtime(&self, message: &str) -> ! {
        let result = json!({ "ok": false, "stage": "native-startup", "error": message });
        if let Err(error) = self.write_report(&result) {
            eprintln!("Cannot record the native audit startup failure: {error}");
        }
        eprintln!("Native audit startup failed: {message}");
        std::process::exit(1);
    }
}

pub(crate) fn is_active(app: &AppHandle) -> bool {
    app.try_state::<AuditState>()
        .is_some_and(|state| state.configuration.is_some())
}

fn finish(app: &AppHandle, result: Value) -> Result<(), String> {
    let state = app.state::<AuditState>();
    let configuration = state.configuration.as_ref()
        .ok_or_else(|| "Native audit reporting is disabled.".to_owned())?;
    if state.reported.compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire).is_err() {
        return Err("A native audit result has already been reported.".to_owned());
    }
    let passed = result.get("ok").and_then(Value::as_bool) == Some(true);
    let written = configuration.write_report(&result);
    if let Err(error) = &written {
        eprintln!("Cannot write the predetermined native audit result: {error}");
    }
    // Audit exits deliberately bypass the interactive close barrier.
    app.exit(if passed && written.is_ok() { 0 } else { 1 });
    written
}

#[tauri::command]
pub(crate) async fn audit_snapshot(
    app: AppHandle,
    window: tauri::WebviewWindow,
) -> Result<tauri::ipc::Response, Value> {
    let state = app.state::<AuditState>();
    if window.label() != "main" || state.configuration.is_none()
        || state.reported.load(Ordering::Acquire)
    {
        return Err(json!({
            "stage": "snapshot-scope",
            "message": "Snapshot requires an active isolated main-window audit.",
        }));
    }
    let visible = window.is_visible().map_err(|error| json!({
        "stage": "snapshot-visibility", "message": error.to_string(),
    }))?;
    if visible {
        return Err(json!({
            "stage": "snapshot-visibility", "message": "Only a hidden audit window can be captured.",
        }));
    }
    #[cfg(any(target_os = "macos", target_os = "windows"))]
    {
        snapshot::snapshot(window).await
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        Err(json!({
            "stage": "snapshot-platform", "message": "Native snapshots require macOS or Windows.",
        }))
    }
}

#[tauri::command]
pub(crate) fn audit_report(app: AppHandle, result: Value) -> Result<(), String> {
    finish(&app, result)
}

pub(crate) fn start_deadline(app: &AppHandle) -> Result<(), String> {
    let state = app.state::<AuditState>();
    let Some(configuration) = &state.configuration else { return Ok(()); };
    let timeout = configuration.timeout;
    let handle = app.clone();
    let worker = std::thread::Builder::new().name("aexus-native-audit".to_owned())
        .spawn(move || {
            std::thread::sleep(timeout);
            let reported = handle.state::<AuditState>().reported.load(Ordering::Acquire);
            if !reported {
                let result = json!({
                    "ok": false,
                    "stage": "native-timeout",
                    "error": "No audit_report result arrived before the bounded deadline.",
                    "timeoutMs": timeout.as_millis(),
                });
                if let Err(error) = finish(&handle, result) {
                    eprintln!("Native audit deadline reporting failed: {error}");
                }
            }
        }).map_err(|error| error.to_string())?;
    drop(worker);
    Ok(())
}

pub(crate) fn on_page_load(webview: &Webview, payload: &PageLoadPayload<'_>) {
    let label = webview.label();
    if !matches!(label, "main" | crate::settings_window::LABEL)
        || !matches!(payload.event(), PageLoadEvent::Finished)
    {
        return;
    }
    let state = webview.state::<AuditState>();
    let Some(configuration) = &state.configuration else { return; };
    if state.reported.load(Ordering::Acquire)
        || (label == "main" && state.script_started.swap(true, Ordering::AcqRel))
    {
        return;
    }
    let script = configuration.script.clone();
    #[cfg(target_os = "macos")]
    if scheduling::supported() {
        let audit_window = webview.clone();
        // with_webview may dispatch asynchronously. Keep script evaluation in
        // the callback so the first probe observes the verified policy.
        if let Err(error) = webview.with_webview(move |native| {
            if audit_window.state::<AuditState>().reported.load(Ordering::Acquire) {
                return;
            }
            match scheduling::prepare(native) {
                Ok(()) => run_script(&audit_window, script),
                Err(error) => page_failure(&audit_window, "native-scheduling", error),
            }
        }) {
            page_failure(webview, "native-scheduling", error);
        }
        return;
    }
    run_script(webview, script);
}

fn run_script(webview: &Webview, script: Option<String>) {
    let Some(script) = script else { return; };
    if let Err(error) = webview.eval(script) {
        page_failure(webview, "native-script", error);
    }
}

fn page_failure(webview: &Webview, stage: &str, error: impl ToString) {
    let result = json!({ "ok": false, "stage": stage, "error": error.to_string() });
    if let Err(report_error) = finish(webview.app_handle(), result) {
        eprintln!("Native audit reporting failed: {report_error}");
    }
}
