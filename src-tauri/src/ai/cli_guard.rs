use std::{
    collections::HashSet,
    fs,
    path::PathBuf,
};

use regex::Regex;
use serde_json::Value;
use tempfile::TempDir;

use crate::ai::{
    engines::{augmented_path_env, resolve_binary},
    permissions::{normalize_entity_id, PermissionMode, ResolvedPermissionPolicy},
};

#[allow(dead_code)]
pub const PERMISSION_DENIED_EXIT_CODE: i32 = 43;

#[allow(dead_code)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GuardDecision {
    Allow { filter_output: bool },
    Deny { reason: String },
}

#[allow(dead_code)]
#[derive(Clone, Debug)]
struct ParsedCliInvocation {
    command: String,
    subcommand: Option<String>,
    rest_args: Vec<String>,
    has_help_or_version: bool,
    rpc_operation: Option<String>,
    rpc_payload: Option<String>,
}

#[allow(dead_code)]
fn parse_invocation(args: &[String]) -> ParsedCliInvocation {
    let mut i = 0usize;
    let mut positional: Vec<String> = Vec::new();
    let mut has_help_or_version = false;
    let mut rpc_operation: Option<String> = None;
    let mut rpc_payload: Option<String> = None;

    // Strip leading global options
    while i < args.len() {
        let arg = &args[i];
        match arg.as_str() {
            "--db" | "--attachments" | "--format" => {
                i += 2;
                continue;
            }
            "--json" | "--quiet" | "-q" => {
                i += 1;
                continue;
            }
            "--help" | "-h" | "--version" | "-V" => {
                has_help_or_version = true;
                i += 1;
                continue;
            }
            _ if arg.starts_with("--db=")
                || arg.starts_with("--attachments=")
                || arg.starts_with("--format=") =>
            {
                i += 1;
                continue;
            }
            _ => break,
        }
    }

    let mut rest_args = Vec::new();
    let mut j = i;
    while j < args.len() {
        let arg = &args[j];
        if matches!(arg.as_str(), "--help" | "-h" | "--version" | "-V") {
            has_help_or_version = true;
        }
        if arg == "--operation" && j + 1 < args.len() {
            rpc_operation = Some(args[j + 1].clone());
        } else if let Some(val) = arg.strip_prefix("--operation=") {
            rpc_operation = Some(val.to_owned());
        }
        if arg == "--payload" && j + 1 < args.len() {
            rpc_payload = Some(args[j + 1].clone());
        } else if let Some(val) = arg.strip_prefix("--payload=") {
            rpc_payload = Some(val.to_owned());
        }
        rest_args.push(arg.clone());
        if !arg.starts_with('-') && positional.len() < 2 {
            positional.push(arg.to_ascii_lowercase());
        }
        j += 1;
    }

    let command = positional.first().cloned().unwrap_or_default();
    let subcommand = positional.get(1).cloned();

    ParsedCliInvocation {
        command,
        subcommand,
        rest_args,
        has_help_or_version,
        rpc_operation,
        rpc_payload,
    }
}

#[allow(dead_code)]
pub fn is_mutating_rpc_operation(op: &str) -> bool {
    let lower = op.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return true;
    }
    let readonly_exact = [
        "status",
        "doctor",
        "search",
        "catalog.snapshot",
        "settings.get",
        "settings.resolvedlanguage",
        "entity.preview.batch",
    ];
    if readonly_exact.contains(&lower.as_str()) {
        return false;
    }
    let readonly_suffixes = [
        ".list",
        ".get",
        ".tree",
        ".preview",
        ".history",
        ".versions",
        ".bindings",
        ".backlinks",
        ".graph",
        ".export",
        ".render",
        ".validate",
        ".diff",
        ".todos",
        ".search",
        ".getbynote",
        ".bindingsbynote",
    ];
    !readonly_suffixes.iter().any(|s| lower.ends_with(s))
}

#[allow(dead_code)]
pub fn is_mutating_command(args: &[String]) -> bool {
    let parsed = parse_invocation(args);
    if parsed.has_help_or_version {
        return false;
    }
    let cmd = parsed.command.as_str();
    let sub = parsed.subcommand.as_deref().unwrap_or("");

    if cmd == "rpc-stdio" {
        return true;
    }
    if cmd == "rpc" {
        return parsed
            .rpc_operation
            .as_deref()
            .map(is_mutating_rpc_operation)
            .unwrap_or(true);
    }
    if cmd == "doctor" {
        return parsed.rest_args.iter().any(|a| a == "--prune-links");
    }
    if cmd == "database" {
        return sub == "import";
    }
    if cmd == "backup" {
        return matches!(sub, "create" | "restore");
    }
    if cmd == "note" && sub == "versions" {
        return parsed
            .rest_args
            .iter()
            .any(|a| a == "--snapshot" || a.starts_with("--snapshot="));
    }
    if cmd == "canvas" && sub == "convert" {
        return parsed.rest_args.iter().any(|a| a == "--save");
    }
    if cmd == "canvas" && (sub == "template" || sub == "dsl") {
        return parsed.rest_args.iter().any(|a| a == "--create");
    }

    matches!(
        sub,
        "create"
            | "update"
            | "delete"
            | "move"
            | "rename"
            | "lock"
            | "unlock"
            | "import"
            | "restore"
            | "purge"
            | "set"
            | "add"
            | "remove"
            | "duplicate"
            | "pin"
            | "tag"
            | "reorder"
            | "empty"
            | "save"
            | "use"
            | "bind"
            | "unbind"
            | "create-linked-note"
            | "compile-to-note"
            | "reindex"
            | "restore-version"
            | "close"
            | "trash"
            | "sort"
            | "page-create"
            | "page-update"
            | "page-delete"
            | "page-duplicate"
            | "page-to-note"
            | "page-from-note"
            | "page-to-mindmap"
            | "page-embed-db"
            | "template-apply"
            | "db-create"
            | "db-update"
            | "db-delete"
            | "db-item-add"
            | "db-item-update"
            | "db-item-move"
            | "db-item-delete"
            | "db-subtask"
    )
}

#[allow(dead_code)]
pub fn is_bulk_dump_command(args: &[String]) -> bool {
    let parsed = parse_invocation(args);
    let cmd = parsed.command.as_str();
    let sub = parsed.subcommand.as_deref().unwrap_or("");
    matches!(
        (cmd, sub),
        ("note", "export-all")
            | ("backup", "create")
            | ("backup", "restore")
            | ("database", "import")
            | ("rpc-stdio", _)
    )
}

#[allow(dead_code)]
pub fn is_list_or_search_command(args: &[String]) -> bool {
    let parsed = parse_invocation(args);
    let cmd = parsed.command.as_str();
    let sub = parsed.subcommand.as_deref().unwrap_or("");

    if cmd == "search" {
        return true;
    }
    if cmd == "rpc" {
        if let Some(op) = parsed.rpc_operation.as_deref() {
            let lower = op.to_ascii_lowercase();
            return lower == "search"
                || lower == "catalog.snapshot"
                || lower.ends_with(".list")
                || lower.ends_with(".tree")
                || lower.ends_with(".graph");
        }
        return false;
    }
    matches!(
        sub,
        "list" | "tree" | "pages" | "notes" | "graph" | "db-list" | "db-items" | "db-view-items" | "bindings" | "backlinks"
    )
}

#[allow(dead_code)]
fn is_sentinel_target(val: &str) -> bool {
    let lower = val.trim().to_ascii_lowercase();
    lower.is_empty()
        || matches!(
            lower.as_str(),
            "root" | "none" | "-" | "all" | "notes" | "notion" | "diagram" | "mindmap" | "topology" | "drawio" | "code"
        )
}

#[allow(dead_code)]
fn is_item_targeted_command(cmd: &str, sub: &str) -> bool {
    matches!(
        (cmd, sub),
        (
            "note",
            "get"
                | "update"
                | "delete"
                | "restore"
                | "move"
                | "pin"
                | "tag"
                | "lock"
                | "unlock"
                | "close"
                | "versions"
                | "duplicate"
                | "export"
        ) | ("pages", "update" | "duplicate" | "move" | "trash" | "restore" | "get" | "delete")
            | ("folder", "rename" | "move" | "delete" | "sort")
            | ("smart-folder", "notes" | "update" | "delete")
            | ("attachment", "preview" | "source" | "add" | "reindex" | "delete")
            | ("trash", "restore" | "delete")
            | (
                "canvas",
                "get"
                    | "update"
                    | "delete"
                    | "duplicate"
                    | "export"
                    | "bindings"
                    | "backlinks"
                    | "bind"
                    | "unbind"
                    | "create-linked-note"
                    | "compile-to-note"
            )
            | ("topology", "get" | "update" | "duplicate" | "delete")
            | (
                "workspace",
                "page-get"
                    | "page-update"
                    | "page-delete"
                    | "page-duplicate"
                    | "page-to-note"
                    | "page-from-note"
                    | "page-to-mindmap"
                    | "page-embed-db"
                    | "db-update"
                    | "db-delete"
                    | "db-views"
                    | "db-view"
                    | "db-view-items"
                    | "db-items"
                    | "db-item-add"
                    | "db-item-update"
                    | "db-item-move"
                    | "db-item-delete"
                    | "export"
            )
            | ("gui", "open")
    )
}

#[allow(dead_code)]
pub fn extract_referenced_ids(args: &[String]) -> Vec<String> {
    let parsed = parse_invocation(args);
    let mut ids: Vec<String> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    let mut record = |raw: &str| {
        let trimmed = raw.trim();
        if is_sentinel_target(trimmed) {
            return;
        }
        let norm = normalize_entity_id(trimmed);
        if !norm.is_empty() && seen.insert(norm.clone()) {
            ids.push(norm);
        }
    };

    let uuid_re = Regex::new(
        r"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    )
    .expect("valid uuid regex");
    let prefixed_re = Regex::new(
        r"(?i)\b(?:notes|notion|note|page|drawio|canvas|mindmap|topology|map|pad|folder):([A-Za-z0-9._-]+)",
    )
    .expect("valid prefixed ref regex");

    // 1. Scan all args for UUIDs and prefixed refs
    for arg in &parsed.rest_args {
        for m in uuid_re.find_iter(arg) {
            record(m.as_str());
        }
        for caps in prefixed_re.captures_iter(arg) {
            if let Some(m) = caps.get(1) {
                record(m.as_str());
            }
        }
        if let Some(after_scheme) = arg.strip_prefix("aexus://") {
            if let Some(last) = after_scheme.rsplit('/').next() {
                record(last);
            }
        }
    }

    // 2. Scan ID-carrying flags
    let id_flags = [
        "--id",
        "--folder",
        "--parent",
        "--note",
        "--from",
        "--to",
        "--before",
        "--after",
        "--focus",
        "--database",
        "--item",
        "--page",
    ];
    let mut i = 0usize;
    while i < parsed.rest_args.len() {
        let arg = &parsed.rest_args[i];
        if id_flags.contains(&arg.as_str()) && i + 1 < parsed.rest_args.len() {
            record(&parsed.rest_args[i + 1]);
            i += 2;
            continue;
        }
        for flag in &id_flags {
            let prefix = format!("{flag}=");
            if let Some(val) = arg.strip_prefix(&prefix) {
                record(val);
            }
        }
        i += 1;
    }

    // 3. Scan positional target ID for item-targeted commands (handles custom non-UUID IDs too!)
    if let Some(sub) = parsed.subcommand.as_deref() {
        if is_item_targeted_command(&parsed.command, sub) {
            let mut pos_count = 0usize;
            let mut skip_next = false;
            for arg in &parsed.rest_args {
                if skip_next {
                    skip_next = false;
                    continue;
                }
                if arg.starts_with('-') {
                    if matches!(
                        arg.as_str(),
                        "--format"
                            | "--title"
                            | "--body"
                            | "--file"
                            | "--append"
                            | "--folder"
                            | "--parent"
                            | "--password"
                            | "--out"
                            | "--kind"
                            | "--studio"
                            | "--code"
                            | "--code-file"
                            | "--property"
                            | "--remove-property"
                            | "--id"
                            | "--note"
                            | "--column"
                            | "--view"
                            | "--priority"
                            | "--due-date"
                            | "--diagram-type"
                            | "--dsl"
                            | "--xml"
                            | "--structure"
                            | "--topic"
                            | "--page"
                            | "--cell"
                    ) {
                        skip_next = true;
                    }
                    continue;
                }
                pos_count += 1;
                // Position 1 is command, position 2 is subcommand, position 3+ is target ID
                if pos_count == 3 {
                    record(arg);
                    break;
                }
            }
        }
    }

    // 4. Inspect RPC JSON payload for ID fields
    if let Some(raw_payload) = parsed.rpc_payload.as_deref() {
        if let Ok(val) = serde_json::from_str::<Value>(raw_payload) {
            collect_json_payload_ids(&val, &mut record);
        }
    }

    ids
}

#[allow(dead_code)]
fn collect_json_payload_ids(val: &Value, record: &mut impl FnMut(&str)) {
    const ID_KEYS: &[&str] = &[
        "id",
        "noteId",
        "pageId",
        "folderId",
        "parentId",
        "canvasId",
        "mindmapId",
        "topologyId",
        "databaseId",
        "itemId",
        "sourceId",
        "targetId",
        "entityId",
    ];
    match val {
        Value::Object(map) => {
            for (k, v) in map {
                if ID_KEYS.contains(&k.as_str()) {
                    if let Some(s) = v.as_str() {
                        record(s);
                    }
                } else {
                    collect_json_payload_ids(v, record);
                }
            }
        }
        Value::Array(arr) => {
            for item in arr {
                collect_json_payload_ids(item, record);
            }
        }
        _ => {}
    }
}

/// Pure Rust policy inspector (mirrors the generated executable shim 100%).
#[allow(dead_code)]
pub fn inspect_command(policy: &ResolvedPermissionPolicy, args: &[String]) -> GuardDecision {
    if policy.mode == PermissionMode::Full {
        return GuardDecision::Allow {
            filter_output: false,
        };
    }

    let parsed = parse_invocation(args);
    if parsed.has_help_or_version {
        return GuardDecision::Allow {
            filter_output: false,
        };
    }

    // 1. Check write/mutation permissions
    if (policy.mode == PermissionMode::Readonly || !policy.allow_cli_write)
        && is_mutating_command(args)
    {
        let label = match parsed.subcommand.as_deref() {
            Some(sub) => format!("{} {}", parsed.command, sub),
            None => parsed.command.clone(),
        };
        return GuardDecision::Deny {
            reason: format!(
                "[Aexus AI Permission Denied] Command '{}' is blocked by permission profile '{}' (mode: {}, allowCliWrite: {}).",
                label,
                policy.name,
                policy.mode.as_str(),
                policy.allow_cli_write
            ),
        };
    }

    // 2. Check bulk dump & ID-level access for allowlist / denylist
    if matches!(policy.mode, PermissionMode::Allowlist | PermissionMode::Denylist) {
        if is_bulk_dump_command(args) {
            let label = match parsed.subcommand.as_deref() {
                Some(sub) => format!("{} {}", parsed.command, sub),
                None => parsed.command.clone(),
            };
            return GuardDecision::Deny {
                reason: format!(
                    "[Aexus AI Permission Denied] Bulk command '{}' is blocked under restricted profile '{}' (mode: {}).",
                    label,
                    policy.name,
                    policy.mode.as_str()
                ),
            };
        }

        let referenced = extract_referenced_ids(args);
        for id in referenced {
            if !policy.is_item_allowed(&id) {
                return GuardDecision::Deny {
                    reason: format!(
                        "[Aexus AI Permission Denied] Access to item '{}' is blocked by permission profile '{}' (mode: {}).",
                        id,
                        policy.name,
                        policy.mode.as_str()
                    ),
                };
            }
        }

        return GuardDecision::Allow {
            filter_output: is_list_or_search_command(args),
        };
    }

    GuardDecision::Allow {
        filter_output: false,
    }
}

#[allow(dead_code)]
fn object_entity_ids(obj: &serde_json::Map<String, Value>) -> Vec<String> {
    const SELF_KEYS: &[&str] = &["id", "noteId", "pageId", "entityId", "itemId", "canvasId"];
    let mut out = Vec::new();
    for key in SELF_KEYS {
        if let Some(s) = obj.get(*key).and_then(Value::as_str) {
            let norm = normalize_entity_id(s);
            if !norm.is_empty() {
                out.push(norm);
            }
        }
    }
    out
}

#[allow(dead_code)]
fn object_parent_ids(obj: &serde_json::Map<String, Value>) -> Vec<String> {
    const PARENT_KEYS: &[&str] = &["folderId", "parentId", "padFolderId", "parentDiagramId", "parentMapId"];
    let mut out = Vec::new();
    for key in PARENT_KEYS {
        if let Some(s) = obj.get(*key).and_then(Value::as_str) {
            let norm = normalize_entity_id(s);
            if !norm.is_empty() {
                out.push(norm);
            }
        }
    }
    out
}

#[allow(dead_code)]
fn filter_json_value(value: Value, policy: &ResolvedPermissionPolicy) -> Value {
    if !matches!(policy.mode, PermissionMode::Allowlist | PermissionMode::Denylist) {
        return value;
    }

    match value {
        Value::Array(items) => {
            let mut filtered = Vec::new();
            for item in items {
                match item {
                    Value::Object(mut obj) => {
                        let self_ids = object_entity_ids(&obj);
                        let parent_ids = object_parent_ids(&obj);

                        if self_ids.is_empty() && parent_ids.is_empty() {
                            // Recursively filter nested containers
                            for v in obj.values_mut() {
                                let owned = std::mem::replace(v, Value::Null);
                                *v = filter_json_value(owned, policy);
                            }
                            filtered.push(Value::Object(obj));
                            continue;
                        }

                        if policy.mode == PermissionMode::Denylist {
                            let denied = self_ids.iter().any(|id| !policy.is_item_allowed(id))
                                || parent_ids.iter().any(|id| !policy.is_item_allowed(id));
                            if denied {
                                continue;
                            }
                            for v in obj.values_mut() {
                                let owned = std::mem::replace(v, Value::Null);
                                *v = filter_json_value(owned, policy);
                            }
                            filtered.push(Value::Object(obj));
                        } else {
                            // Allowlist
                            let mut has_nested_children = false;
                            for (k, v) in obj.iter_mut() {
                                let owned = std::mem::replace(v, Value::Null);
                                let next = filter_json_value(owned, policy);
                                if matches!(
                                    k.as_str(),
                                    "children" | "items" | "notes" | "pages" | "folders" | "nodes"
                                ) {
                                    if next.as_array().is_some_and(|a| !a.is_empty()) {
                                        has_nested_children = true;
                                    }
                                }
                                *v = next;
                            }
                            let directly_allowed = self_ids.iter().any(|id| policy.is_item_allowed(id))
                                || parent_ids.iter().any(|id| policy.is_item_allowed(id));
                            if directly_allowed || has_nested_children {
                                filtered.push(Value::Object(obj));
                            }
                        }
                    }
                    other => filtered.push(filter_json_value(other, policy)),
                }
            }
            Value::Array(filtered)
        }
        Value::Object(mut obj) => {
            for v in obj.values_mut() {
                let owned = std::mem::replace(v, Value::Null);
                *v = filter_json_value(owned, policy);
            }
            Value::Object(obj)
        }
        primitive => primitive,
    }
}

#[allow(dead_code)]
pub fn filter_json_output(raw: &str, policy: &ResolvedPermissionPolicy) -> Option<String> {
    let parsed: Value = serde_json::from_str(raw).ok()?;
    let filtered = filter_json_value(parsed, policy);
    serde_json::to_string_pretty(&filtered).ok()
}

#[allow(dead_code)]
pub fn filter_text_output(raw: &str, policy: &ResolvedPermissionPolicy) -> String {
    if !matches!(policy.mode, PermissionMode::Allowlist | PermissionMode::Denylist) {
        return raw.to_owned();
    }
    let uuid_re = Regex::new(
        r"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    )
    .expect("valid uuid regex");

    let mut out_lines = Vec::new();
    for line in raw.lines() {
        let lower = line.to_ascii_lowercase();
        match policy.mode {
            PermissionMode::Denylist => {
                if policy.denied_ids.iter().any(|id| !id.is_empty() && lower.contains(id)) {
                    continue;
                }
                out_lines.push(line);
            }
            PermissionMode::Allowlist => {
                let uuids: Vec<String> = uuid_re
                    .find_iter(line)
                    .map(|m| m.as_str().to_ascii_lowercase())
                    .collect();
                if !uuids.is_empty() && !uuids.iter().any(|u| policy.is_item_allowed(u)) {
                    continue;
                }
                out_lines.push(line);
            }
            _ => out_lines.push(line),
        }
    }
    let mut joined = out_lines.join("\n");
    if raw.ends_with('\n') && !joined.is_empty() {
        joined.push('\n');
    }
    joined
}

/// Active per-run temporary CLI guard directory holding the executable `aexus` shim
/// and policy JSON file. Dropping this struct automatically removes the temp directory.
pub struct CliGuardSession {
    _temp_dir: TempDir,
    pub bin_dir: PathBuf,
    pub shim_path: PathBuf,
    pub policy_file: PathBuf,
    pub policy_json: String,
    pub real_aexus_bin: Option<PathBuf>,
    pub database_path: Option<String>,
    pub attachments_path: Option<String>,
}

impl CliGuardSession {
    pub fn create(
        policy: &ResolvedPermissionPolicy,
        real_aexus_bin: Option<PathBuf>,
        database_path: Option<String>,
        attachments_path: Option<String>,
    ) -> Result<Self, String> {
        let temp_dir = tempfile::Builder::new()
            .prefix("aexus-ai-guard-")
            .tempdir()
            .map_err(|e| format!("Failed to create CLI guard temp dir: {e}"))?;
        let bin_dir = temp_dir.path().to_path_buf();
        let policy_file = bin_dir.join("policy.json");
        let policy_json = serde_json::to_string(policy)
            .map_err(|e| format!("Failed to serialize AI CLI guard policy: {e}"))?;
        fs::write(&policy_file, &policy_json)
            .map_err(|e| format!("Failed to write AI CLI guard policy file: {e}"))?;

        #[cfg(not(target_os = "windows"))]
        let shim_path = {
            let path = bin_dir.join("aexus");
            let python_path = resolve_binary("python3")
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_else(|| "/usr/bin/env python3".to_owned());
            let shebang = if python_path.contains(' ') {
                "#!/usr/bin/env python3".to_owned()
            } else {
                format!("#!{python_path}")
            };
            let script = format!("{shebang}\n{PYTHON_GUARD_SCRIPT}");
            fs::write(&path, script)
                .map_err(|e| format!("Failed to write CLI guard shim: {e}"))?;
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o755))
                .map_err(|e| format!("Failed to chmod CLI guard shim: {e}"))?;
            path
        };

        #[cfg(target_os = "windows")]
        let shim_path = {
            let py_script = bin_dir.join("aexus_guard.py");
            fs::write(&py_script, PYTHON_GUARD_SCRIPT)
                .map_err(|e| format!("Failed to write Windows CLI guard script: {e}"))?;
            let cmd_path = bin_dir.join("aexus.cmd");
            let cmd_body = format!(
                "@echo off\r\npython \"%~dp0aexus_guard.py\" %*\r\nexit /b %ERRORLEVEL%\r\n"
            );
            fs::write(&cmd_path, cmd_body)
                .map_err(|e| format!("Failed to write Windows CLI guard shim: {e}"))?;
            cmd_path
        };

        Ok(Self {
            _temp_dir: temp_dir,
            bin_dir,
            shim_path,
            policy_file,
            policy_json,
            real_aexus_bin,
            database_path,
            attachments_path,
        })
    }

    /// Build environment variables to attach to the spawned AI CLI child process.
    pub fn build_env(&self) -> Vec<(String, String)> {
        let mut envs = Vec::new();
        let path_val = augmented_path_env(&[self.bin_dir.clone()]);
        envs.push(("PATH".to_owned(), path_val));
        envs.push(("AEXUS_BIN".to_owned(), self.shim_path.to_string_lossy().into_owned()));
        envs.push(("AEXUS_AI_POLICY_JSON".to_owned(), self.policy_json.clone()));
        envs.push((
            "AEXUS_AI_POLICY_FILE".to_owned(),
            self.policy_file.to_string_lossy().into_owned(),
        ));
        if let Some(ref real_bin) = self.real_aexus_bin {
            envs.push((
                "AEXUS_REAL_BIN".to_owned(),
                real_bin.to_string_lossy().into_owned(),
            ));
        }
        if let Some(ref db) = self.database_path {
            if !db.trim().is_empty() && db != ":memory:" {
                envs.push(("AEXUS_DB_PATH".to_owned(), db.clone()));
            }
        }
        if let Some(ref att) = self.attachments_path {
            if !att.trim().is_empty() {
                envs.push(("AEXUS_ATTACHMENTS_DIR".to_owned(), att.clone()));
            }
        }
        envs
    }
}

const PYTHON_GUARD_SCRIPT: &str = r#"
import json
import os
import re
import subprocess
import sys

EXIT_DENIED = 43
PREFIXES = {"notes", "notion", "note", "page", "drawio", "canvas", "mindmap", "topology", "map", "pad", "folder"}
SENTINELS = {"", "root", "none", "-", "all", "notes", "notion", "diagram", "mindmap", "topology", "drawio", "code"}
MUTATING_SUBS = {
    "create", "update", "delete", "move", "rename", "lock", "unlock", "import",
    "restore", "purge", "set", "add", "remove", "duplicate", "pin", "tag",
    "reorder", "empty", "save", "use", "bind", "unbind", "create-linked-note",
    "compile-to-note", "reindex", "restore-version", "close", "trash", "sort",
    "page-create", "page-update", "page-delete", "page-duplicate", "page-to-note",
    "page-from-note", "page-to-mindmap", "page-embed-db", "template-apply",
    "db-create", "db-update", "db-delete", "db-item-add", "db-item-update",
    "db-item-move", "db-item-delete", "db-subtask",
}
LIST_SUBS = {
    "list", "tree", "pages", "notes", "graph", "db-list", "db-items",
    "db-view-items", "bindings", "backlinks",
}
ITEM_TARGETED = {
    ("note", "get"), ("note", "update"), ("note", "delete"), ("note", "restore"),
    ("note", "move"), ("note", "pin"), ("note", "tag"), ("note", "lock"),
    ("note", "unlock"), ("note", "close"), ("note", "versions"), ("note", "duplicate"),
    ("note", "export"), ("pages", "update"), ("pages", "duplicate"), ("pages", "move"),
    ("pages", "trash"), ("pages", "restore"), ("pages", "get"), ("pages", "delete"),
    ("folder", "rename"), ("folder", "move"), ("folder", "delete"), ("folder", "sort"),
    ("smart-folder", "notes"), ("smart-folder", "update"), ("smart-folder", "delete"),
    ("attachment", "preview"), ("attachment", "source"), ("attachment", "add"),
    ("attachment", "reindex"), ("attachment", "delete"), ("trash", "restore"),
    ("trash", "delete"), ("canvas", "get"), ("canvas", "update"), ("canvas", "delete"),
    ("canvas", "duplicate"), ("canvas", "export"), ("canvas", "bindings"),
    ("canvas", "backlinks"), ("canvas", "bind"), ("canvas", "unbind"),
    ("canvas", "create-linked-note"), ("canvas", "compile-to-note"),
    ("topology", "get"), ("topology", "update"), ("topology", "duplicate"),
    ("topology", "delete"), ("workspace", "page-get"), ("workspace", "page-update"),
    ("workspace", "page-delete"), ("workspace", "page-duplicate"),
    ("workspace", "page-to-note"), ("workspace", "page-from-note"),
    ("workspace", "page-to-mindmap"), ("workspace", "page-embed-db"),
    ("workspace", "db-update"), ("workspace", "db-delete"), ("workspace", "db-views"),
    ("workspace", "db-view"), ("workspace", "db-view-items"), ("workspace", "db-items"),
    ("workspace", "db-item-add"), ("workspace", "db-item-update"),
    ("workspace", "db-item-move"), ("workspace", "db-item-delete"),
    ("workspace", "export"), ("gui", "open"),
}
ID_FLAGS = {
    "--id", "--folder", "--parent", "--note", "--from", "--to",
    "--before", "--after", "--focus", "--database", "--item", "--page",
}
VALUE_FLAGS = ID_FLAGS | {
    "--format", "--title", "--body", "--file", "--append", "--password", "--out",
    "--kind", "--studio", "--code", "--code-file", "--property", "--remove-property",
    "--column", "--view", "--priority", "--due-date", "--diagram-type", "--dsl",
    "--xml", "--structure", "--topic", "--cell",
}
ID_JSON_KEYS = {
    "id", "noteId", "pageId", "folderId", "parentId", "canvasId", "mindmapId",
    "topologyId", "databaseId", "itemId", "sourceId", "targetId", "entityId",
}
SELF_KEYS = ("id", "noteId", "pageId", "entityId", "itemId", "canvasId")
PARENT_KEYS = ("folderId", "parentId", "padFolderId", "parentDiagramId", "parentMapId")
UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")
PREFIX_RE = re.compile(r"\b(?:notes|notion|note|page|drawio|canvas|mindmap|topology|map|pad|folder):([A-Za-z0-9._-]+)", re.I)


def norm_id(raw):
    s = (raw or "").strip()
    if ":" in s:
        pref, rest = s.split(":", 1)
        if pref.lower() in PREFIXES:
            s = rest.strip()
    return s.lower()


def load_policy():
    raw = os.environ.get("AEXUS_AI_POLICY_JSON", "").strip()
    if not raw:
        pfile = os.environ.get("AEXUS_AI_POLICY_FILE", "").strip()
        if pfile and os.path.exists(pfile):
            with open(pfile, "r", encoding="utf-8") as fh:
                raw = fh.read()
    if not raw:
        return {"id": "full-access", "name": "Full Access", "mode": "full", "allowedIds": [], "deniedIds": [], "allowCliWrite": True}
    return json.loads(raw)


def parse_args(argv):
    i = 0
    has_help = False
    while i < len(argv):
        a = argv[i]
        if a in ("--db", "--attachments", "--format"):
            i += 2
            continue
        if a in ("--json", "--quiet", "-q"):
            i += 1
            continue
        if a in ("--help", "-h", "--version", "-V"):
            has_help = True
            i += 1
            continue
        if a.startswith("--db=") or a.startswith("--attachments=") or a.startswith("--format="):
            i += 1
            continue
        break

    rest = argv[i:]
    positional = []
    rpc_op = None
    rpc_payload = None
    for idx, a in enumerate(rest):
        if a in ("--help", "-h", "--version", "-V"):
            has_help = True
        if a == "--operation" and idx + 1 < len(rest):
            rpc_op = rest[idx + 1]
        elif a.startswith("--operation="):
            rpc_op = a.split("=", 1)[1]
        if a == "--payload" and idx + 1 < len(rest):
            rpc_payload = rest[idx + 1]
        elif a.startswith("--payload="):
            rpc_payload = a.split("=", 1)[1]
        if not a.startswith("-") and len(positional) < 2:
            positional.append(a.lower())

    cmd = positional[0] if positional else ""
    sub = positional[1] if len(positional) > 1 else ""
    return cmd, sub, rest, has_help, rpc_op, rpc_payload


def is_mutating_rpc(op):
    low = (op or "").strip().lower()
    if not low:
        return True
    if low in ("status", "doctor", "search", "catalog.snapshot", "settings.get", "settings.resolvedlanguage", "entity.preview.batch"):
        return False
    return not any(low.endswith(s) for s in (".list", ".get", ".tree", ".preview", ".history", ".versions", ".bindings", ".backlinks", ".graph", ".export", ".render", ".validate", ".diff", ".todos", ".search", ".getbynote", ".bindingsbynote"))


def is_mutating(cmd, sub, rest, rpc_op):
    if cmd == "rpc-stdio":
        return True
    if cmd == "rpc":
        return is_mutating_rpc(rpc_op)
    if cmd == "doctor":
        return "--prune-links" in rest
    if cmd == "database":
        return sub == "import"
    if cmd == "backup":
        return sub in ("create", "restore")
    if cmd == "note" and sub == "versions":
        return any(a == "--snapshot" or a.startswith("--snapshot=") for a in rest)
    if cmd == "canvas" and sub == "convert":
        return "--save" in rest
    if cmd == "canvas" and sub in ("template", "dsl"):
        return "--create" in rest
    return sub in MUTATING_SUBS


def is_bulk(cmd, sub):
    return (cmd, sub) in (("note", "export-all"), ("backup", "create"), ("backup", "restore"), ("database", "import")) or cmd == "rpc-stdio"


def is_list_cmd(cmd, sub, rpc_op):
    if cmd == "search":
        return True
    if cmd == "rpc" and rpc_op:
        low = rpc_op.lower()
        return low in ("search", "catalog.snapshot") or low.endswith(".list") or low.endswith(".tree") or low.endswith(".graph")
    return sub in LIST_SUBS


def collect_json_ids(obj, record):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ID_JSON_KEYS and isinstance(v, str):
                record(v)
            else:
                collect_json_ids(v, record)
    elif isinstance(obj, list):
        for item in obj:
            collect_json_ids(item, record)


def extract_ids(cmd, sub, rest, rpc_payload):
    found = []
    seen = set()

    def record(raw):
        t = (raw or "").strip()
        if t.lower() in SENTINELS:
            return
        n = norm_id(t)
        if n and n not in seen:
            seen.add(n)
            found.append(n)

    for a in rest:
        for m in UUID_RE.findall(a):
            record(m)
        for m in PREFIX_RE.findall(a):
            record(m)
        if a.startswith("aexus://"):
            record(a.rsplit("/", 1)[-1])

    i = 0
    while i < len(rest):
        a = rest[i]
        if a in ID_FLAGS and i + 1 < len(rest):
            record(rest[i + 1])
            i += 2
            continue
        for f in ID_FLAGS:
            if a.startswith(f + "="):
                record(a.split("=", 1)[1])
        i += 1

    if (cmd, sub) in ITEM_TARGETED:
        pos = 0
        skip = False
        for a in rest:
            if skip:
                skip = False
                continue
            if a.startswith("-"):
                if a in VALUE_FLAGS:
                    skip = True
                continue
            pos += 1
            if pos == 3:
                record(a)
                break

    if rpc_payload:
        try:
            collect_json_ids(json.loads(rpc_payload), record)
        except Exception:
            pass

    return found


def is_allowed(item_id, mode, allowed_set, denied_set):
    n = norm_id(item_id)
    if not n:
        return True
    if mode == "allowlist":
        return n in allowed_set
    if mode == "denylist":
        return n not in denied_set
    return True


def filter_json(val, mode, allowed_set, denied_set):
    if isinstance(val, list):
        out = []
        for item in val:
            if isinstance(item, dict):
                self_ids = [norm_id(item[k]) for k in SELF_KEYS if isinstance(item.get(k), str) and item.get(k).strip()]
                parent_ids = [norm_id(item[k]) for k in PARENT_KEYS if isinstance(item.get(k), str) and item.get(k).strip()]
                if not self_ids and not parent_ids:
                    out.append({k: filter_json(v, mode, allowed_set, denied_set) for k, v in item.items()})
                    continue
                if mode == "denylist":
                    if any(i in denied_set for i in self_ids) or any(p in denied_set for p in parent_ids):
                        continue
                    out.append({k: filter_json(v, mode, allowed_set, denied_set) for k, v in item.items()})
                elif mode == "allowlist":
                    new_obj = {}
                    has_children = False
                    for k, v in item.items():
                        fv = filter_json(v, mode, allowed_set, denied_set)
                        if k in ("children", "items", "notes", "pages", "folders", "nodes") and isinstance(fv, list) and len(fv) > 0:
                            has_children = True
                        new_obj[k] = fv
                    if any(i in allowed_set for i in self_ids) or any(p in allowed_set for p in parent_ids) or has_children:
                        out.append(new_obj)
                else:
                    out.append(item)
            else:
                out.append(filter_json(item, mode, allowed_set, denied_set))
        return out
    if isinstance(val, dict):
        return {k: filter_json(v, mode, allowed_set, denied_set) for k, v in val.items()}
    return val


def filter_text(raw, mode, allowed_set, denied_set):
    lines = []
    for line in raw.splitlines():
        low = line.lower()
        if mode == "denylist":
            if any(d and d in low for d in denied_set):
                continue
            lines.append(line)
        elif mode == "allowlist":
            uuids = [u.lower() for u in UUID_RE.findall(line)]
            if uuids and not any(u in allowed_set for u in uuids):
                continue
            lines.append(line)
        else:
            lines.append(line)
    res = "\n".join(lines)
    if raw.endswith("\n") and res:
        res += "\n"
    return res


def main():
    policy = load_policy()
    mode = (policy.get("mode") or "full").lower()
    name = policy.get("name") or policy.get("id") or mode
    allow_write = bool(policy.get("allowCliWrite", True))
    if mode == "readonly":
        allow_write = False
    allowed_set = {norm_id(x) for x in policy.get("allowedIds") or [] if norm_id(x)}
    denied_set = {norm_id(x) for x in policy.get("deniedIds") or [] if norm_id(x)}

    real_bin = os.environ.get("AEXUS_REAL_BIN", "").strip()
    if not real_bin or not os.path.exists(real_bin):
        sys.stderr.write("[Aexus AI CLI Guard] Real aexus binary not found (AEXUS_REAL_BIN is unset or missing).\n")
        sys.exit(127)
    base_lower = os.path.basename(real_bin).lower()
    if base_lower in ("aexus-note", "aexus-note.exe"):
        sys.stderr.write("[Aexus AI CLI Guard] Refusing to execute GUI binary Aexus-Note as CLI.\n")
        sys.exit(126)

    argv = sys.argv[1:]
    if mode == "full":
        os.execv(real_bin, [real_bin] + argv)

    cmd, sub, rest, has_help, rpc_op, rpc_payload = parse_args(argv)
    if has_help:
        os.execv(real_bin, [real_bin] + argv)

    if (mode == "readonly" or not allow_write) and is_mutating(cmd, sub, rest, rpc_op):
        label = f"{cmd} {sub}".strip()
        sys.stderr.write(
            f"[Aexus AI Permission Denied] Command '{label}' is blocked by permission profile '{name}' (mode: {mode}, allowCliWrite: {str(allow_write).lower()}).\n"
        )
        sys.exit(EXIT_DENIED)

    if mode in ("allowlist", "denylist"):
        if is_bulk(cmd, sub):
            label = f"{cmd} {sub}".strip()
            sys.stderr.write(
                f"[Aexus AI Permission Denied] Bulk command '{label}' is blocked under restricted profile '{name}' (mode: {mode}).\n"
            )
            sys.exit(EXIT_DENIED)
        for item_id in extract_ids(cmd, sub, rest, rpc_payload):
            if not is_allowed(item_id, mode, allowed_set, denied_set):
                sys.stderr.write(
                    f"[Aexus AI Permission Denied] Access to item '{item_id}' is blocked by permission profile '{name}' (mode: {mode}).\n"
                )
                sys.exit(EXIT_DENIED)

    should_filter = mode in ("allowlist", "denylist") and is_list_cmd(cmd, sub, rpc_op)
    if not should_filter:
        os.execv(real_bin, [real_bin] + argv)

    proc = subprocess.run([real_bin] + argv, capture_output=True, text=True)
    if proc.stderr:
        sys.stderr.write(proc.stderr)
    if proc.returncode != 0:
        if proc.stdout:
            sys.stdout.write(proc.stdout)
        sys.exit(proc.returncode)

    stdout = proc.stdout or ""
    stripped = stdout.strip()
    if stripped.startswith("{") or stripped.startswith("["):
        try:
            parsed = json.loads(stdout)
            filtered = filter_json(parsed, mode, allowed_set, denied_set)
            sys.stdout.write(json.dumps(filtered, ensure_ascii=False, indent=2) + "\n")
            sys.exit(0)
        except Exception:
            pass

    sys.stdout.write(filter_text(stdout, mode, allowed_set, denied_set))
    sys.exit(0)


if __name__ == "__main__":
    main()
"#;
