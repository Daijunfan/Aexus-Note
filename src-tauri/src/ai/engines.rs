use std::{
    collections::HashSet,
    env,
    fs,
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use serde_json::Value;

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

pub fn resolve_aexus_bin() -> Option<PathBuf> {
    if let Ok(explicit) = env::var("AEXUS_REAL_BIN").or_else(|_| env::var("AEXUS_BIN")) {
        let path = expand_tilde(&explicit);
        if is_executable_file(&path) {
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
            if is_executable_file(&sibling) {
                return Some(sibling);
            }
            // In macOS .app bundle: Contents/MacOS/aexus or Contents/Resources/aexus
            if let Some(contents) = dir.parent() {
                let resources = contents.join("Resources").join(bin_name);
                if is_executable_file(&resources) {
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
            if is_executable_file(&candidate) {
                return Some(candidate);
            }
        }
    }

    resolve_binary("aexus")
}
