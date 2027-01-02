use std::{
    collections::{HashMap, HashSet},
    env,
    fs,
    io::Read,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{Mutex, OnceLock},
    thread,
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiModelOption {
    pub id: String,
    pub label: String,
    pub context_window: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub provider: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiModelsResponse {
    pub engine_id: String,
    pub models: Vec<AiModelOption>,
    pub default_model_id: String,
    pub supports_effort: bool,
    pub effort_levels: Vec<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiEngineInfo {
    pub id: String,
    pub name: String,
    pub command: String,
    pub resolved_path: Option<String>,
    pub available: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub custom_command: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub extra_args: Option<Vec<String>>,
    pub built_in: bool,
    pub description: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct EngineOverride {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub custom_command: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub extra_args: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
}

#[derive(Clone, Debug)]
struct BuiltInEngineSpec {
    id: &'static str,
    name: &'static str,
    candidates: &'static [&'static str],
    description: &'static str,
}

const BUILT_IN_ENGINES: &[BuiltInEngineSpec] = &[
    BuiltInEngineSpec {
        id: "codex",
        name: "Codex",
        candidates: &["codex"],
        description: "OpenAI Codex CLI coding agent",
    },
    BuiltInEngineSpec {
        id: "claude-code",
        name: "Claude Code",
        candidates: &["claude"],
        description: "Anthropic Claude Code CLI agent",
    },
    BuiltInEngineSpec {
        id: "antigravity",
        name: "Antigravity",
        candidates: &["agy", "antigravity"],
        description: "Google Antigravity CLI agent",
    },
    BuiltInEngineSpec {
        id: "deepseek-harness",
        name: "DeepSeek Harness",
        candidates: &["deepseek-harness", "dsh", "deepseek"],
        description: "DeepSeek Harness CLI coding agent",
    },
    BuiltInEngineSpec {
        id: "pi",
        name: "Pi",
        candidates: &["pi"],
        description: "Pi AI coding assistant CLI",
    },
    BuiltInEngineSpec {
        id: "cline",
        name: "Cline",
        candidates: &["cline"],
        description: "Cline autonomous coding CLI",
    },
    BuiltInEngineSpec {
        id: "kilocode",
        name: "Kilo Code",
        candidates: &["kilocode", "kilo"],
        description: "Kilo Code AI CLI agent",
    },
];

pub fn is_built_in_engine(id: &str) -> bool {
    BUILT_IN_ENGINES.iter().any(|spec| spec.id == id)
}

fn config_path(root: &Path) -> PathBuf {
    root.join("engines.json")
}

pub fn load_overrides(root: &Path) -> Vec<EngineOverride> {
    let path = config_path(root);
    let Ok(raw) = fs::read_to_string(&path) else {
        return Vec::new();
    };
    serde_json::from_str::<Vec<EngineOverride>>(&raw).unwrap_or_default()
}

pub fn save_overrides(root: &Path, overrides: &[EngineOverride]) -> Result<(), String> {
    fs::create_dir_all(root)
        .map_err(|e| format!("Failed to create AI config directory: {e}"))?;
    let path = config_path(root);
    let data = serde_json::to_string_pretty(overrides)
        .map_err(|e| format!("Failed to serialize AI engine configuration: {e}"))?;
    atomic_write(&path, data.as_bytes())
}

pub(crate) fn atomic_write(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let parent = path
        .parent()
        .ok_or_else(|| "Invalid persistence path without parent directory.".to_owned())?;
    fs::create_dir_all(parent)
        .map_err(|e| format!("Failed to prepare directory {}: {e}", parent.display()))?;
    let tmp_name = format!(
        ".{}.{}.tmp",
        path.file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("ai"),
        uuid::Uuid::new_v4().simple()
    );
    let tmp_path = parent.join(tmp_name);
    fs::write(&tmp_path, bytes)
        .map_err(|e| format!("Failed to write temporary file {}: {e}", tmp_path.display()))?;
    fs::rename(&tmp_path, path).map_err(|e| {
        let _ = fs::remove_file(&tmp_path);
        format!("Failed to commit file {}: {e}", path.display())
    })
}

pub fn search_directories() -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = Vec::new();
    let mut seen: HashSet<PathBuf> = HashSet::new();

    let mut push = |dir: PathBuf| {
        if !dir.as_os_str().is_empty() && seen.insert(dir.clone()) {
            dirs.push(dir);
        }
    };

    if let Some(path_var) = env::var_os("PATH") {
        for entry in env::split_paths(&path_var) {
            push(entry);
        }
    }

    #[cfg(not(target_os = "windows"))]
    {
        if let Some(home) = env::var_os("HOME").map(PathBuf::from) {
            for rel in [
                ".local/bin",
                ".npm-global/bin",
                ".local/node-current/bin",
                ".nvm/current/bin",
                ".volta/bin",
                ".bun/bin",
                ".cargo/bin",
                ".pnpm",
                "Library/pnpm",
                "bin",
            ] {
                push(home.join(rel));
            }
        }
        for fixed in [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ] {
            push(PathBuf::from(fixed));
        }
    }

    #[cfg(target_os = "windows")]
    {
        if let Some(profile) = env::var_os("USERPROFILE").map(PathBuf::from) {
            for rel in [
                ".local\\bin",
                ".cargo\\bin",
                ".bun\\bin",
                "scoop\\shims",
                "AppData\\Roaming\\npm",
                "AppData\\Local\\Programs",
            ] {
                push(profile.join(rel));
            }
        }
        if let Some(appdata) = env::var_os("APPDATA").map(PathBuf::from) {
            push(appdata.join("npm"));
        }
        if let Some(local_appdata) = env::var_os("LOCALAPPDATA").map(PathBuf::from) {
            push(local_appdata.join("Programs"));
            push(local_appdata.join("pnpm"));
        }
        if let Some(program_files) = env::var_os("ProgramFiles").map(PathBuf::from) {
            push(program_files.join("nodejs"));
        }
    }

    dirs
}

pub fn augmented_path_env(prepend: &[PathBuf]) -> String {
    let mut dirs: Vec<PathBuf> = Vec::new();
    let mut seen: HashSet<PathBuf> = HashSet::new();
    for dir in prepend {
        if !dir.as_os_str().is_empty() && seen.insert(dir.clone()) {
            dirs.push(dir.clone());
        }
    }
    for dir in search_directories() {
        if seen.insert(dir.clone()) {
            dirs.push(dir);
        }
    }
    env::join_paths(dirs)
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|_| env::var("PATH").unwrap_or_default())
}

fn expand_tilde(raw: &str) -> PathBuf {
    if let Some(rest) = raw.strip_prefix("~/") {
        if let Some(home) = env::var_os("HOME").or_else(|| env::var_os("USERPROFILE")) {
            return PathBuf::from(home).join(rest);
        }
    }
    PathBuf::from(raw)
}

fn is_executable_file(path: &Path) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    if !meta.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        meta.permissions().mode() & 0o111 != 0
    }
    #[cfg(not(unix))]
    {
        true
    }
}

pub fn resolve_binary(candidate: &str) -> Option<PathBuf> {
    resolve_binary_in_dirs(candidate, &search_directories())
}

pub fn resolve_binary_in_dirs(candidate: &str, dirs: &[PathBuf]) -> Option<PathBuf> {
    let trimmed = candidate.trim();
    if trimmed.is_empty() {
        return None;
    }

    // Explicit path (absolute, relative with separator, or ~/...)
    if trimmed.contains('/') || trimmed.contains('\\') || trimmed.starts_with('~') {
        let expanded = expand_tilde(trimmed);
        if is_executable_file(&expanded) {
            return Some(expanded);
        }
        #[cfg(target_os = "windows")]
        for ext in [".exe", ".cmd", ".bat"] {
            let with_ext = PathBuf::from(format!("{}{}", expanded.display(), ext));
            if is_executable_file(&with_ext) {
                return Some(with_ext);
            }
        }
        return None;
    }

    #[cfg(target_os = "windows")]
    let names: Vec<String> = {
        let lower = trimmed.to_ascii_lowercase();
        if lower.ends_with(".exe") || lower.ends_with(".cmd") || lower.ends_with(".bat") {
            vec![trimmed.to_owned()]
        } else {
            vec![
                format!("{trimmed}.exe"),
                format!("{trimmed}.cmd"),
                format!("{trimmed}.bat"),
                trimmed.to_owned(),
            ]
        }
    };
    #[cfg(not(target_os = "windows"))]
    let names: Vec<String> = vec![trimmed.to_owned()];

    for dir in dirs {
        for name in &names {
            let full = dir.join(name);
            if is_executable_file(&full) {
                return Some(full);
            }
        }
    }
    None
}

pub fn list_engines(root: &Path) -> Vec<AiEngineInfo> {
    list_engines_with_dirs(root, &search_directories())
}

pub fn list_engines_with_dirs(root: &Path, dirs: &[PathBuf]) -> Vec<AiEngineInfo> {
    let overrides = load_overrides(root);
    let mut engines = Vec::new();

    for spec in BUILT_IN_ENGINES {
        let ov = overrides.iter().find(|item| item.id == spec.id);
        let custom_command = ov
            .and_then(|o| o.custom_command.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned);
        let extra_args = ov
            .and_then(|o| o.extra_args.clone())
            .filter(|args| !args.is_empty());

        let (effective_cmd, resolved) = if let Some(ref custom) = custom_command {
            (custom.clone(), resolve_binary_in_dirs(custom, dirs))
        } else {
            let mut found: Option<(&str, PathBuf)> = None;
            for cand in spec.candidates {
                if let Some(path) = resolve_binary_in_dirs(cand, dirs) {
                    found = Some((cand, path));
                    break;
                }
            }
            match found {
                Some((cand, path)) => (cand.to_owned(), Some(path)),
                None => (spec.candidates[0].to_owned(), None),
            }
        };

        engines.push(AiEngineInfo {
            id: spec.id.to_owned(),
            name: ov
                .and_then(|o| o.name.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or(spec.name)
                .to_owned(),
            command: effective_cmd,
            available: resolved.is_some(),
            resolved_path: resolved.map(|p| p.to_string_lossy().into_owned()),
            custom_command,
            extra_args,
            built_in: true,
            description: ov
                .and_then(|o| o.description.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or(spec.description)
                .to_owned(),
        });
    }

    // Append user-configured custom engines
    for ov in &overrides {
        if is_built_in_engine(&ov.id) {
            continue;
        }
        let cmd = ov
            .custom_command
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&ov.id)
            .to_owned();
        let resolved = resolve_binary_in_dirs(&cmd, dirs);
        engines.push(AiEngineInfo {
            id: ov.id.clone(),
            name: ov
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or(&ov.id)
                .to_owned(),
            command: cmd.clone(),
            available: resolved.is_some(),
            resolved_path: resolved.map(|p| p.to_string_lossy().into_owned()),
            custom_command: Some(cmd),
            extra_args: ov.extra_args.clone().filter(|args| !args.is_empty()),
            built_in: false,
            description: ov
                .description
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or("Custom CLI AI engine")
                .to_owned(),
        });
    }

    engines
}

fn parse_extra_args(value: Option<&Value>) -> Option<Vec<String>> {
    let val = value?;
    if val.is_null() {
        return None;
    }
    if let Some(arr) = val.as_array() {
        let items: Vec<String> = arr
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .collect();
        return if items.is_empty() { None } else { Some(items) };
    }
    if let Some(text) = val.as_str() {
        let items = split_shell_args(text);
        return if items.is_empty() { None } else { Some(items) };
    }
    None
}

pub(crate) fn split_shell_args(input: &str) -> Vec<String> {
    let mut args = Vec::new();
    let mut current = String::new();
    let mut quote: Option<char> = None;
    let mut escape = false;

    for ch in input.chars() {
        if escape {
            current.push(ch);
            escape = false;
            continue;
        }
        if ch == '\\' && quote != Some('\'') {
            escape = true;
            continue;
        }
        if let Some(q) = quote {
            if ch == q {
                quote = None;
            } else {
                current.push(ch);
            }
        } else if ch == '\'' || ch == '"' {
            quote = Some(ch);
        } else if ch.is_whitespace() {
            if !current.is_empty() {
                args.push(std::mem::take(&mut current));
            }
        } else {
            current.push(ch);
        }
    }
    if !current.is_empty() {
        args.push(current);
    }
    args
}

fn slugify_engine_id(name: &str) -> String {
    let mut out = String::new();
    let mut prev_dash = false;
    for ch in name.chars() {
        if ch.is_ascii_alphanumeric() {
            out.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !prev_dash && !out.is_empty() {
            out.push('-');
            prev_dash = true;
        }
    }
    let trimmed = out.trim_matches('-').to_owned();
    if trimmed.is_empty() {
        format!("custom-{}", &uuid::Uuid::new_v4().simple().to_string()[..8])
    } else {
        trimmed
    }
}

pub fn configure_engine(root: &Path, payload: &Value) -> Result<Vec<AiEngineInfo>, String> {
    let delete = payload
        .get("delete")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let raw_id = payload
        .get("id")
        .and_then(Value::as_str)
        .map(str::trim)
        .unwrap_or("");
    let name = payload
        .get("name")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    let id = if !raw_id.is_empty() {
        raw_id.to_owned()
    } else if let Some(ref n) = name {
        slugify_engine_id(n)
    } else {
        return Err("Engine id or name is required.".to_owned());
    };

    let mut overrides = load_overrides(root);

    if delete {
        overrides.retain(|item| item.id != id);
        save_overrides(root, &overrides)?;
        invalidate_model_cache(&id);
        return Ok(list_engines(root));
    }

    let custom_command = payload
        .get("customCommand")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let extra_args = parse_extra_args(payload.get("extraArgs"));
    let description = payload
        .get("description")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    if !is_built_in_engine(&id) && custom_command.is_none() {
        // If updating an existing custom engine without re-sending customCommand, preserve old one.
        let existing_cmd = overrides
            .iter()
            .find(|o| o.id == id)
            .and_then(|o| o.custom_command.clone());
        if existing_cmd.is_none() {
            return Err("Custom engine requires a command path or binary name (customCommand).".to_owned());
        }
    }

    if let Some(existing) = overrides.iter_mut().find(|o| o.id == id) {
        if payload.get("name").is_some() {
            existing.name = name;
        }
        if payload.get("customCommand").is_some() {
            existing.custom_command = custom_command;
        }
        if payload.get("extraArgs").is_some() {
            existing.extra_args = extra_args;
        }
        if payload.get("description").is_some() {
            existing.description = description;
        }
    } else {
        overrides.push(EngineOverride {
            id: id.clone(),
            name,
            custom_command,
            extra_args,
            description,
        });
    }

    // If a built-in engine override became completely empty, prune it cleanly.
    overrides.retain(|o| {
        !is_built_in_engine(&o.id)
            || o.name.is_some()
            || o.custom_command.is_some()
            || o.extra_args.as_ref().is_some_and(|a| !a.is_empty())
            || o.description.is_some()
    });

    save_overrides(root, &overrides)?;
    invalidate_model_cache(&id);
    Ok(list_engines(root))
}

pub fn default_engine_id(root: &Path) -> String {
    let engines = list_engines(root);
    // Prefer claude-code or codex if available, otherwise first available, otherwise codex.
    for preferred in ["claude-code", "codex", "antigravity", "pi", "kilocode"] {
        if engines.iter().any(|e| e.id == preferred && e.available) {
            return preferred.to_owned();
        }
    }
    engines
        .into_iter()
        .find(|e| e.available)
        .map(|e| e.id)
        .unwrap_or_else(|| "codex".to_owned())
}

fn is_gui_desktop_binary(path: &Path) -> bool {
    path.file_stem()
        .and_then(|s| s.to_str())
        .is_some_and(|stem| stem.eq_ignore_ascii_case("aexus-note"))
}

pub fn resolve_aexus_bin() -> Option<PathBuf> {
    if let Ok(explicit) = env::var("AEXUS_REAL_BIN").or_else(|_| env::var("AEXUS_BIN")) {
        let path = expand_tilde(&explicit);
        if is_executable_file(&path) && !is_gui_desktop_binary(&path) {
            return Some(path);
        }
    }

    // Check alongside current executable and dev target directories
    if let Ok(exe) = env::current_exe() {
        let bin_name = if cfg!(target_os = "windows") {
            "aexus.exe"
        } else {
            "aexus"
        };
        if let Some(dir) = exe.parent() {
            let sibling = dir.join(bin_name);
            if is_executable_file(&sibling) && !is_gui_desktop_binary(&sibling) {
                return Some(sibling);
            }
            // In macOS .app bundle: Contents/MacOS/aexus or Contents/Resources/aexus
            if let Some(contents) = dir.parent() {
                let resources = contents.join("Resources").join(bin_name);
                if is_executable_file(&resources) && !is_gui_desktop_binary(&resources) {
                    return Some(resources);
                }
            }
        }
    }

    // Check workspace target dirs when running in development
    if let Ok(cwd) = env::current_dir() {
        let bin_name = if cfg!(target_os = "windows") {
            "aexus.exe"
        } else {
            "aexus"
        };
        for candidate in [
            cwd.join("target/debug").join(bin_name),
            cwd.join("target/release").join(bin_name),
            cwd.join("../target/debug").join(bin_name),
            cwd.join("../target/release").join(bin_name),
        ] {
            if is_executable_file(&candidate) && !is_gui_desktop_binary(&candidate) {
                return Some(candidate);
            }
        }
    }

    resolve_binary("aexus").filter(|p| !is_gui_desktop_binary(p))
}

// ============================================================================
// Model & Reasoning Effort Discovery (with 5-minute in-memory cache + fallbacks)
// ============================================================================

const MODEL_CACHE_TTL: Duration = Duration::from_secs(300);
const MODEL_PROBE_TIMEOUT: Duration = Duration::from_secs(5);

struct ModelCacheEntry {
    fetched_at: Instant,
    models: Vec<AiModelOption>,
}

fn model_discovery_cache() -> &'static Mutex<HashMap<String, ModelCacheEntry>> {
    static CACHE: OnceLock<Mutex<HashMap<String, ModelCacheEntry>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

pub fn invalidate_model_cache(engine_id: &str) {
    if let Ok(mut map) = model_discovery_cache().lock() {
        map.remove(engine_id.trim());
    }
}

fn kill_probe_process_group(child: &mut std::process::Child) {
    #[cfg(unix)]
    {
        extern "C" {
            fn kill(pid: i32, sig: i32) -> i32;
        }
        let pid = child.id() as i32;
        if pid > 0 {
            unsafe {
                let _ = kill(-pid, 9);
            }
        }
    }
    let _ = child.kill();
    let _ = child.wait();
}

fn run_probe_with_timeout(program: &str, args: &[&str], timeout: Duration) -> Option<String> {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .env("PATH", augmented_path_env(&[]))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        cmd.process_group(0);
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let mut child = cmd.spawn().ok()?;
    let mut stdout = child.stdout.take()?;

    let reader_handle = thread::spawn(move || {
        let mut buf = Vec::new();
        let mut limited = stdout.by_ref().take(256 * 1024);
        let _ = limited.read_to_end(&mut buf);
        // Continue draining any remaining bytes to prevent SIGPIPE from killing the probe CLI
        // and causing a non-zero exit status that discards discovered models.
        let _ = std::io::copy(&mut stdout, &mut std::io::sink());
        String::from_utf8_lossy(&buf).into_owned()
    });

    let deadline = Instant::now() + timeout;
    let exited_ok = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status.success(),
            Ok(None) => {
                if Instant::now() >= deadline {
                    kill_probe_process_group(&mut child);
                    break false;
                }
                thread::sleep(Duration::from_millis(25));
            }
            Err(_) => {
                kill_probe_process_group(&mut child);
                break false;
            }
        }
    };

    let output = reader_handle.join().unwrap_or_default();
    if exited_ok && !output.trim().is_empty() {
        Some(output)
    } else {
        None
    }
}

pub(crate) fn parse_context_window_str(raw: &str) -> Option<u64> {
    let trimmed = raw.trim().to_ascii_uppercase();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(num_str) = trimmed.strip_suffix('M') {
        let n = num_str.trim().parse::<f64>().ok()?;
        if n > 0.0 {
            return Some((n * 1_000_000.0).round() as u64);
        }
    } else if let Some(num_str) = trimmed.strip_suffix('K') {
        let n = num_str.trim().parse::<f64>().ok()?;
        if n > 0.0 {
            return Some((n * 1_000.0).round() as u64);
        }
    } else if let Ok(n) = trimmed.parse::<u64>() {
        if n > 0 {
            return Some(n);
        }
    }
    None
}

pub fn infer_context_window(engine_id: &str, model_id: Option<&str>) -> u64 {
    let m = model_id.unwrap_or("").trim().to_ascii_lowercase();
    if m.contains("[1m]") || m.contains("-1m") {
        return 1_000_000;
    }
    if m.contains("gemini") {
        return 1_000_000;
    }
    if m.contains("gpt-6.2-astra") || m.contains("gpt-6.3-astra") {
        return 272_000;
    }
    if m.contains("gpt-6") || m.contains("gpt-5") {
        return 400_000;
    }
    if m.contains("deepseek-v4") || m.contains("deepseek-flash") {
        return 1_000_000;
    }
    if m.contains("deepseek") {
        return 128_000;
    }
    if m.contains("claude") || m.contains("sonnet") || m.contains("opus") || m.contains("haiku") {
        return 200_000;
    }
    if m.contains("o3") || m.contains("o4") || m.contains("gpt-4") {
        return 200_000;
    }
    match engine_id {
        "antigravity" => 1_000_000,
        "codex" => 400_000,
        "claude-code" => 200_000,
        "deepseek-harness" => 128_000,
        "pi" => 400_000,
        "cline" => 200_000,
        "kilocode" => 200_000,
        _ => 200_000,
    }
}

fn infer_provider_from_model_id(id: &str, fallback: &str) -> String {
    let lower = id.to_ascii_lowercase();
    if let Some((prefix, _)) = id.split_once('/') {
        let p = prefix.trim();
        if !p.is_empty() {
            return p.to_owned();
        }
    }
    if lower.starts_with("gemini") || lower.contains("orchestrator") {
        "Google".to_owned()
    } else if lower.starts_with("claude") || lower.contains("sonnet") || lower.contains("opus") || lower.contains("haiku") {
        "Anthropic".to_owned()
    } else if lower.starts_with("gpt-") || lower.starts_with("o3") || lower.starts_with("o4") || lower.contains("codex") {
        "OpenAI".to_owned()
    } else if lower.contains("deepseek") {
        "DeepSeek".to_owned()
    } else {
        fallback.to_owned()
    }
}

fn format_model_label(id: &str) -> String {
    let short = id.rsplit('/').next().unwrap_or(id).trim();
    if short.is_empty() {
        return id.to_owned();
    }
    short.to_owned()
}

fn strip_agy_effort_suffix(id: &str) -> (&str, Option<&str>) {
    for suffix in ["-xhigh", "-medium", "-high", "-low", "-max", "-none"] {
        if let Some(base) = id.strip_suffix(suffix) {
            if !base.is_empty() && !base.contains("orchestrator") {
                return (base, Some(&suffix[1..]));
            }
        }
    }
    (id, None)
}

fn strip_agy_effort_label(label: &str) -> String {
    let trimmed = label.trim();
    for suffix in ["(XHigh)", "(High)", "(Medium)", "(Low)", "(Max)", "(None)"] {
        if let Some(base) = trimmed.strip_suffix(suffix) {
            let clean = base.trim();
            if !clean.is_empty() {
                return clean.to_owned();
            }
        }
    }
    trimmed.to_owned()
}

/// Parse `agy models` tab-separated output (`<id>\t<label>`).
/// Collapses effort-suffixed variants (e.g. `gemini-4-neon-high/medium/low/xhigh`)
/// into clean base model IDs (`gemini-4-neon`) so they pair cleanly with `--effort`.
pub(crate) fn parse_agy_models_output(raw: &str) -> Vec<AiModelOption> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with("Fetching") {
            continue;
        }
        if let Some((id_raw, label_raw)) = trimmed.split_once('\t') {
            let raw_id = id_raw.trim();
            let raw_label = label_raw.trim();
            if raw_id.is_empty() || raw_id.contains(' ') {
                continue;
            }
            let (base_id, had_effort_suffix) = strip_agy_effort_suffix(raw_id);
            if !seen.insert(base_id.to_owned()) {
                continue;
            }
            let label = if raw_label.is_empty() {
                format_model_label(base_id)
            } else if had_effort_suffix.is_some() {
                strip_agy_effort_label(raw_label)
            } else {
                raw_label.to_owned()
            };
            let description = if base_id.contains("orchestrator") {
                Some("Fixed reasoning profile".to_owned())
            } else {
                None
            };
            out.push(AiModelOption {
                id: base_id.to_owned(),
                label,
                context_window: infer_context_window("antigravity", Some(base_id)),
                provider: Some(infer_provider_from_model_id(base_id, "Antigravity")),
                description,
            });
        }
    }
    out
}

/// Parse `pi --list-models` tabular output (`provider  model  context  max-out  thinking  images`).
pub(crate) fn parse_pi_models_output(raw: &str) -> Vec<AiModelOption> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for line in raw.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 3 {
            continue;
        }
        if cols[0].eq_ignore_ascii_case("provider") && cols[1].eq_ignore_ascii_case("model") {
            continue;
        }
        // Skip separator lines like "----"
        if cols[0].chars().all(|c| c == '-' || c == '=') {
            continue;
        }
        let provider = cols[0].trim();
        let model = cols[1].trim();
        if provider.is_empty() || model.is_empty() {
            continue;
        }
        let full_id = format!("{provider}/{model}");
        if !seen.insert(full_id.clone()) {
            continue;
        }
        let ctx = parse_context_window_str(cols[2])
            .unwrap_or_else(|| infer_context_window("pi", Some(&full_id)));
        let thinking = cols.get(4).copied().unwrap_or("");
        let description = if thinking.eq_ignore_ascii_case("yes") {
            Some("Supports thinking".to_owned())
        } else {
            None
        };
        out.push(AiModelOption {
            id: full_id,
            label: model.to_owned(),
            context_window: ctx,
            provider: Some(provider.to_owned()),
            description,
        });
    }
    out
}

/// Parse `kilo models` / `kilocode models` output (`provider/model` per line).
pub(crate) fn parse_kilo_models_output(raw: &str) -> Vec<AiModelOption> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || trimmed.contains(' ')
            || trimmed.starts_with("INFO")
            || trimmed.starts_with("WARN")
            || trimmed.starts_with("ERROR")
            || trimmed.starts_with("DEBUG")
            || !trimmed.contains('/')
        {
            continue;
        }
        if !trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '/' | '-' | '_' | '.' | ':' | '[' | ']'))
        {
            continue;
        }
        if !seen.insert(trimmed.to_owned()) {
            continue;
        }
        let (provider, short) = trimmed.split_once('/').unwrap_or(("kilocode", trimmed));
        out.push(AiModelOption {
            id: trimmed.to_owned(),
            label: short.to_owned(),
            context_window: infer_context_window("kilocode", Some(trimmed)),
            provider: Some(provider.to_owned()),
            description: None,
        });
    }
    out
}

fn discover_codex_local_models() -> Vec<AiModelOption> {
    let Some(home) = env::var_os("HOME").or_else(|| env::var_os("USERPROFILE")).map(PathBuf::from) else {
        return Vec::new();
    };
    let path = home.join(".codex").join("config.toml");
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let mut configured_model: Option<String> = None;
    let mut configured_ctx: Option<u64> = None;
    for line in raw.lines() {
        let trimmed = line.trim();
        // Stop reading top-level keys once we hit a TOML table header
        if trimmed.starts_with('[') {
            break;
        }
        if let Some(rest) = trimmed.strip_prefix("model") {
            let rest = rest.trim_start();
            if let Some(val) = rest.strip_prefix('=') {
                let clean = val.trim().trim_matches('"').trim_matches('\'').trim();
                if !clean.is_empty() {
                    configured_model = Some(clean.to_owned());
                }
            }
        }
        if let Some(rest) = trimmed.strip_prefix("model_context_window") {
            let rest = rest.trim_start();
            if let Some(val) = rest.strip_prefix('=') {
                if let Ok(n) = val.trim().replace('_', "").parse::<u64>() {
                    if n >= 8_000 {
                        configured_ctx = Some(n);
                    }
                }
            }
        }
    }
    let Some(model_id) = configured_model else {
        return Vec::new();
    };
    let ctx = configured_ctx.unwrap_or_else(|| infer_context_window("codex", Some(&model_id)));
    vec![AiModelOption {
        id: model_id.clone(),
        label: format!("{model_id} (Configured)"),
        context_window: ctx,
        provider: Some(infer_provider_from_model_id(&model_id, "OpenAI")),
        description: Some("Configured default in ~/.codex/config.toml".to_owned()),
    }]
}

fn discover_claude_local_models() -> Vec<AiModelOption> {
    let Some(home) = env::var_os("HOME").or_else(|| env::var_os("USERPROFILE")).map(PathBuf::from) else {
        return Vec::new();
    };
    let path = home.join(".claude").join("settings.json");
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut seen = HashSet::new();

    let mut push_model = |id: &str, desc: Option<&str>| {
        let trimmed = id.trim();
        if trimmed.is_empty() || !seen.insert(trimmed.to_owned()) {
            return;
        }
        out.push(AiModelOption {
            id: trimmed.to_owned(),
            label: format_model_label(trimmed),
            context_window: infer_context_window("claude-code", Some(trimmed)),
            provider: Some(infer_provider_from_model_id(trimmed, "Anthropic")),
            description: desc.map(str::to_owned),
        });
    };

    if let Some(default_m) = val.get("model").and_then(Value::as_str) {
        push_model(default_m, Some("Configured default in ~/.claude/settings.json"));
    }
    if let Some(arr) = val.get("availableModels").and_then(Value::as_array) {
        for item in arr {
            if let Some(m) = item.as_str() {
                push_model(m, None);
            }
        }
    }
    out
}

pub fn curated_models_for_engine(engine_id: &str) -> (Vec<AiModelOption>, bool, Vec<String>) {
    let m = |id: &str, label: &str, ctx: u64, provider: &str, desc: Option<&str>| AiModelOption {
        id: id.to_owned(),
        label: label.to_owned(),
        context_window: ctx,
        provider: Some(provider.to_owned()),
        description: desc.map(str::to_owned),
    };
    let efforts = |items: &[&str]| items.iter().map(|s| (*s).to_owned()).collect::<Vec<_>>();

    match engine_id {
        "antigravity" => (
            vec![
                m("gemini-4-neon", "Gemini Neon", 1_000_000, "Google", Some("Balanced flagship reasoning")),
                m("gemini-4-carbon", "Gemini Carbon", 1_000_000, "Google", Some("Fast everyday coding")),
                m("gemini-helium", "Gemini Helium", 1_000_000, "Google", None),
                m("gemini-4-hydrogen", "Gemini Hydrogen", 1_000_000, "Google", None),
                m("gemini-pro-orchestrator-neon", "Orchestrator (Neon)", 1_000_000, "Google", Some("Fixed reasoning profile")),
                m("gemini-pro-orchestrator", "Orchestrator (Carbon)", 1_000_000, "Google", Some("Fixed reasoning profile")),
                m("claude-opus-5-5", "Claude Opus 5.5", 200_000, "Anthropic", None),
                m("claude-sonnet-5-5", "Claude Sonnet 5.5", 200_000, "Anthropic", None),
            ],
            true,
            efforts(&["low", "medium", "high", "xhigh"]),
        ),
        "codex" => (
            vec![
                m("gpt-6.3-astra", "GPT-6.3 Astra", 272_000, "OpenAI", Some("Flagship agentic coding model")),
                m("gpt-6.2-sol", "GPT-6.2 Sol", 400_000, "OpenAI", Some("Long-context engineering model")),
                m("gpt-5.4", "GPT-5.4", 400_000, "OpenAI", Some("General frontier reasoning")),
                m("gpt-5.3-codex", "GPT-5.3 Codex", 400_000, "OpenAI", Some("Code-specialized Codex model")),
                m("o4-mini", "o4-mini", 200_000, "OpenAI", Some("Fast lightweight reasoning")),
            ],
            true,
            efforts(&["low", "medium", "high", "xhigh"]),
        ),
        "claude-code" => (
            vec![
                m("claude-sonnet-4-6", "Claude Sonnet 4.6", 200_000, "Anthropic", Some("Fast balanced coding model")),
                m("claude-opus-4-6", "Claude Opus 4.6", 200_000, "Anthropic", Some("Deep complex reasoning")),
                m("claude-haiku-4-5", "Claude Haiku 4.5", 200_000, "Anthropic", Some("Ultra-fast lightweight turns")),
                m("sonnet", "Sonnet (Alias)", 200_000, "Anthropic", None),
                m("opus", "Opus (Alias)", 200_000, "Anthropic", None),
            ],
            true,
            efforts(&["low", "medium", "high", "xhigh", "max"]),
        ),
        "deepseek-harness" => (
            vec![
                m("deepseek-reasoner", "DeepSeek Reasoner", 128_000, "DeepSeek", Some("Step-by-step reasoning")),
                m("deepseek-chat", "DeepSeek Chat", 128_000, "DeepSeek", Some("Fast general assistant")),
                m("deepseek-v4-pro", "DeepSeek V4 Pro", 1_000_000, "DeepSeek", Some("Long-context flagship")),
                m("deepseek-flash", "DeepSeek Flash", 1_000_000, "DeepSeek", Some("High-speed 1M context")),
            ],
            true,
            efforts(&["low", "medium", "high"]),
        ),
        "pi" => (
            vec![
                m("group-openai/gpt-6.3-astra", "gpt-6.3-astra", 272_000, "group-openai", Some("Supports thinking")),
                m("group-openai/gpt-6.2-sol", "gpt-6.2-sol", 400_000, "group-openai", Some("Supports thinking")),
                m("group-openai/gpt-6", "gpt-6", 400_000, "group-openai", Some("Supports thinking")),
                m("group-openai/gpt-5.6", "gpt-5.6", 400_000, "group-openai", Some("Supports thinking")),
            ],
            true,
            efforts(&["low", "medium", "high", "xhigh", "max"]),
        ),
        "cline" => (
            vec![
                m("anthropic/claude-sonnet-4-6", "Claude Sonnet 4.6", 200_000, "Anthropic", None),
                m("anthropic/claude-opus-4-6", "Claude Opus 4.6", 200_000, "Anthropic", None),
                m("openai/gpt-5.4", "GPT-5.4", 400_000, "OpenAI", None),
                m("google/gemini-2.5-pro", "Gemini 2.5 Pro", 1_000_000, "Google", None),
                m("deepseek/deepseek-reasoner", "DeepSeek Reasoner", 128_000, "DeepSeek", None),
            ],
            false,
            Vec::new(),
        ),
        "kilocode" => (
            vec![
                m("deepseek-official/deepseek-v4-pro", "deepseek-v4-pro", 1_000_000, "deepseek-official", None),
                m("deepseek-official/deepseek-flash", "deepseek-flash", 1_000_000, "deepseek-official", None),
                m("anthropic/claude-sonnet-4-6", "Claude Sonnet 4.6", 200_000, "Anthropic", None),
                m("openai/gpt-5.4", "GPT-5.4", 400_000, "OpenAI", None),
            ],
            true,
            efforts(&["minimal", "low", "medium", "high", "max"]),
        ),
        _ => (
            vec![m("default", "Default Model", 200_000, "Custom", Some("Use CLI default model"))],
            false,
            Vec::new(),
        ),
    }
}

fn discover_live_models_uncached(root: &Path, engine_id: &str) -> Vec<AiModelOption> {
    let engines = list_engines(root);
    let resolved_cmd = engines
        .into_iter()
        .find(|e| e.id == engine_id)
        .and_then(|e| e.resolved_path.or(if e.available { Some(e.command) } else { None }));

    match engine_id {
        "antigravity" => {
            let Some(bin) = resolved_cmd else {
                return Vec::new();
            };
            run_probe_with_timeout(&bin, &["models"], MODEL_PROBE_TIMEOUT)
                .map(|out| parse_agy_models_output(&out))
                .unwrap_or_default()
        }
        "pi" => {
            let Some(bin) = resolved_cmd else {
                return Vec::new();
            };
            run_probe_with_timeout(&bin, &["--list-models"], MODEL_PROBE_TIMEOUT)
                .map(|out| parse_pi_models_output(&out))
                .unwrap_or_default()
        }
        "kilocode" => {
            let Some(bin) = resolved_cmd else {
                return Vec::new();
            };
            run_probe_with_timeout(&bin, &["models"], MODEL_PROBE_TIMEOUT)
                .map(|out| parse_kilo_models_output(&out))
                .unwrap_or_default()
        }
        "codex" => discover_codex_local_models(),
        "claude-code" => discover_claude_local_models(),
        _ => Vec::new(),
    }
}

fn merge_models(primary: Vec<AiModelOption>, fallback: Vec<AiModelOption>) -> Vec<AiModelOption> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for item in primary.into_iter().chain(fallback.into_iter()) {
        let key = item.id.trim().to_ascii_lowercase();
        if !key.is_empty() && seen.insert(key) {
            out.push(item);
        }
    }
    out
}

/// Discover available models & reasoning effort levels for an engine.
/// Uses a fast 5-minute in-memory cache and always merges with curated defaults
/// so it never returns an empty model list.
pub fn list_models(root: &Path, engine_id: &str, refresh: bool) -> AiModelsResponse {
    let trimmed_id = engine_id.trim();
    let (curated, supports_effort, effort_levels) = curated_models_for_engine(trimmed_id);

    let live_models = if !refresh {
        let cached = model_discovery_cache()
            .lock()
            .ok()
            .and_then(|map| {
                map.get(trimmed_id).and_then(|entry| {
                    if entry.fetched_at.elapsed() < MODEL_CACHE_TTL {
                        Some(entry.models.clone())
                    } else {
                        None
                    }
                })
            });
        match cached {
            Some(models) => models,
            None => {
                let discovered = discover_live_models_uncached(root, trimmed_id);
                if let Ok(mut map) = model_discovery_cache().lock() {
                    map.insert(
                        trimmed_id.to_owned(),
                        ModelCacheEntry {
                            fetched_at: Instant::now(),
                            models: discovered.clone(),
                        },
                    );
                }
                discovered
            }
        }
    } else {
        let discovered = discover_live_models_uncached(root, trimmed_id);
        if let Ok(mut map) = model_discovery_cache().lock() {
            map.insert(
                trimmed_id.to_owned(),
                ModelCacheEntry {
                    fetched_at: Instant::now(),
                    models: discovered.clone(),
                },
            );
        }
        discovered
    };

    let merged = merge_models(live_models, curated);
    let default_model_id = if trimmed_id == "pi" {
        // Prefer an interactive thinking-capable model over utility models like `codex-auto-review` (thinking=no).
        merged
            .iter()
            .find(|m| {
                m.description
                    .as_deref()
                    .is_some_and(|d| d.to_ascii_lowercase().contains("thinking"))
            })
            .or_else(|| merged.first())
            .map(|m| m.id.clone())
            .unwrap_or_else(|| "default".to_owned())
    } else {
        merged
            .first()
            .map(|m| m.id.clone())
            .unwrap_or_else(|| "default".to_owned())
    };

    AiModelsResponse {
        engine_id: trimmed_id.to_owned(),
        models: merged,
        default_model_id,
        supports_effort,
        effort_levels,
    }
}

/// Instant non-blocking context window lookup (checks warm model cache, then curated defaults,
/// then model-name heuristics — never spawns a subprocess).
pub fn resolve_context_window(engine_id: &str, model_id: Option<&str>) -> u64 {
    let target = model_id
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != "default");

    if let Some(m_id) = target {
        let target_lower = m_id.to_ascii_lowercase();
        if let Ok(map) = model_discovery_cache().lock() {
            if let Some(entry) = map.get(engine_id) {
                if let Some(found) = entry
                    .models
                    .iter()
                    .find(|opt| opt.id.eq_ignore_ascii_case(&target_lower))
                {
                    if found.context_window > 0 {
                        return found.context_window;
                    }
                }
            }
        }
        let (curated, _, _) = curated_models_for_engine(engine_id);
        if let Some(found) = curated
            .iter()
            .find(|opt| opt.id.eq_ignore_ascii_case(&target_lower))
        {
            if found.context_window > 0 {
                return found.context_window;
            }
        }
        return infer_context_window(engine_id, Some(m_id));
    }

    // No explicit model selected -> check warm cache first model, then curated first model
    if let Ok(map) = model_discovery_cache().lock() {
        if let Some(entry) = map.get(engine_id) {
            if let Some(first) = entry.models.first() {
                if first.context_window > 0 {
                    return first.context_window;
                }
            }
        }
    }
    let (curated, _, _) = curated_models_for_engine(engine_id);
    curated
        .first()
        .map(|opt| opt.context_window)
        .filter(|&w| w > 0)
        .unwrap_or_else(|| infer_context_window(engine_id, None))
}
