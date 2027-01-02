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
    has_db_or_attachments_override: bool,
    rpc_operation: Option<String>,
    rpc_payload: Option<String>,
    rpc_file: Option<String>,
}

const VALUE_TAKING_FLAGS: &[&str] = &[
    "--db",
    "--attachments",
    "--format",
    "-f",
    "--operation",
    "--payload",
    "--file",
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
    "--title",
    "--body",
    "--append",
    "--password",
    "--out",
    "--kind",
    "--studio",
    "--code",
    "--code-file",
    "--property",
    "--remove-property",
    "--column",
    "--view",
    "--priority",
    "--due-date",
    "--diagram-type",
    "--dsl",
    "--xml",
    "--structure",
    "--topic",
    "--cell",
    "--document",
    "--pad-kind",
    "--snapshot",
];

#[allow(dead_code)]
fn parse_invocation(args: &[String]) -> ParsedCliInvocation {
    let mut positional: Vec<String> = Vec::new();
    let mut rest_args: Vec<String> = Vec::new();
    let mut has_help_or_version = false;
    let mut has_db_or_attachments_override = false;
    let mut rpc_operation: Option<String> = None;
    let mut rpc_payload: Option<String> = None;
    let mut rpc_file: Option<String> = None;

    let mut i = 0usize;
    let mut after_double_dash = false;
    let mut seen_command = false;

    while i < args.len() {
        let arg = &args[i];

        if after_double_dash {
            rest_args.push(arg.clone());
            if positional.len() < 2 {
                positional.push(arg.to_ascii_lowercase());
            }
            seen_command = true;
            i += 1;
            continue;
        }

        if arg == "--" {
            after_double_dash = true;
            rest_args.push(arg.clone());
            i += 1;
            continue;
        }

        // Global flags accepted anywhere before `--`
        if matches!(arg.as_str(), "--db" | "--attachments") {
            has_db_or_attachments_override = true;
            i += 2;
            continue;
        }
        if arg.starts_with("--db=") || arg.starts_with("--attachments=") {
            has_db_or_attachments_override = true;
            i += 1;
            continue;
        }
        // Leading `-f` / `--format` before the command
        if !seen_command && matches!(arg.as_str(), "--format" | "-f") {
            i += 2;
            continue;
        }
        if !seen_command && (arg.starts_with("--format=") || arg.starts_with("-f=")) {
            i += 1;
            continue;
        }
        if matches!(arg.as_str(), "--json" | "--quiet" | "-q") {
            if seen_command {
                rest_args.push(arg.clone());
            }
            i += 1;
            continue;
        }
        if matches!(arg.as_str(), "--help" | "-h" | "--version" | "-V") {
            has_help_or_version = true;
            if seen_command {
                rest_args.push(arg.clone());
            }
            i += 1;
            continue;
        }

        // RPC payload / operation / file extraction
        if arg == "--operation" && i + 1 < args.len() {
            rpc_operation = Some(args[i + 1].clone());
            rest_args.push(arg.clone());
            rest_args.push(args[i + 1].clone());
            i += 2;
            continue;
        } else if let Some(val) = arg.strip_prefix("--operation=") {
            rpc_operation = Some(val.to_owned());
            rest_args.push(arg.clone());
            i += 1;
            continue;
        }
        if arg == "--payload" && i + 1 < args.len() {
            rpc_payload = Some(args[i + 1].clone());
            rest_args.push(arg.clone());
            rest_args.push(args[i + 1].clone());
            i += 2;
            continue;
        } else if let Some(val) = arg.strip_prefix("--payload=") {
            rpc_payload = Some(val.to_owned());
            rest_args.push(arg.clone());
            i += 1;
            continue;
        }
        if arg == "--file" && i + 1 < args.len() {
            rpc_file = Some(args[i + 1].clone());
            rest_args.push(arg.clone());
            rest_args.push(args[i + 1].clone());
            i += 2;
            continue;
        } else if let Some(val) = arg.strip_prefix("--file=") {
            rpc_file = Some(val.to_owned());
            rest_args.push(arg.clone());
            i += 1;
            continue;
        }

        // Other value-taking flags: consume both flag and value so value is never treated as command or -h/-V
        if VALUE_TAKING_FLAGS.contains(&arg.as_str()) {
            rest_args.push(arg.clone());
            if i + 1 < args.len() {
                rest_args.push(args[i + 1].clone());
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }

        rest_args.push(arg.clone());
        if !arg.starts_with('-') && positional.len() < 2 {
            positional.push(arg.to_ascii_lowercase());
            seen_command = true;
        }
        i += 1;
    }

    let command = positional.first().cloned().unwrap_or_default();
    let subcommand = positional.get(1).cloned();

    ParsedCliInvocation {
        command,
        subcommand,
        rest_args,
        has_help_or_version,
        has_db_or_attachments_override,
        rpc_operation,
        rpc_payload,
        rpc_file,
    }
}

#[allow(dead_code)]
fn rpc_doctor_prunes_links(payload: Option<&str>, file_path: Option<&str>) -> bool {
    let check_val = |v: &Value| -> bool {
        v.get("pruneLinks")
            .and_then(|pv| {
                pv.as_bool().or_else(|| {
                    pv.as_str()
                        .map(|s| matches!(s.trim().to_ascii_lowercase().as_str(), "1" | "true" | "yes" | "on"))
                })
            })
            .unwrap_or(false)
    };
    if let Some(raw) = payload {
        if let Ok(v) = serde_json::from_str::<Value>(raw) {
            if check_val(&v) {
                return true;
            }
        }
    }
    if let Some(fp) = file_path {
        if fp == "-" {
            return true; // fail-closed: cannot inspect stdin for pruneLinks
        }
        match fs::read_to_string(fp)
            .ok()
            .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
        {
            Some(v) => {
                if check_val(&v) {
                    return true;
                }
            }
            None => return true, // fail-closed on unreadable/invalid JSON file
        }
    }
    false
}

#[allow(dead_code)]
pub fn is_mutating_rpc_operation(op: &str) -> bool {
    let lower = op.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return true;
    }
    // Explicit dangerous / mutating operations checked FIRST (override any suffix match)
    if lower == "note.exportall"
        || lower.starts_with("backup.")
        || lower == "database.import"
        || lower == "note.removelock"
        || lower == "template.apply"
        || lower.starts_with("gui.")
    {
        return true;
    }

    // Pure read-only DSL namespace
    if lower.starts_with("canvas.dsl.") {
        return false;
    }

    let readonly_exact = [
        "status",
        "doctor",
        "search",
        "search.omni",
        "catalog.snapshot",
        "settings.get",
        "settings.resolvedlanguage",
        "security.status",
        "entity.preview.batch",
        "folder.list",
        "tag.list",
        "smartfolder.list",
        "smart-folder.list",
        "note.list",
        "canvas.list",
        "topology.list",
        "workspace.database.list",
        "attachment.list",
        "links.list",
        "note.elements.list",
        "note.history",
        "note.history.diff",
        "note.links",
        "note.outgoinglinks",
        "note.backlinks",
        "note.export",
        "canvas.pair.getbynote",
        "canvas.elementbinding.list",
        "canvas.cells.list",
        "canvas.xml.encode",
        "canvas.xml.decode",
        "canvas.xml.cachedmetrics",
        "canvas.template.build",
        "canvas.mindmap.encode",
        "canvas.mindmap.decode",
        "topology.bindingsbynote",
        "topology.findbynote",
        "topology.dsl.serialize",
        "topology.dsl.parse",
        "topology.dsl.format",
        "mind.catalog",
        "mind.layout",
        "mind.livecode.serialize",
        "mind.livecode.parse",
        "mind.xmind.import",
        "graph.layout",
        "workspace.query",
        "workspace.summary",
        "workspace.formula.evaluate",
        "workspace.export",
        "workspace.export.csv",
        "workspace.export.markdown",
        "pages.todos",
        "blocks.synced.references",
        "smart-folder.evaluate",
        "tag.notes",
        "attachment.source",
        "attachment.export",
        "template.preview",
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
        ".findbynote",
        ".outline",
        ".stats",
        ".summary",
        ".inspect",
        ".decode",
        ".encode",
        ".format",
        ".parse",
        ".serialize",
        ".svg",
        ".evaluate",
        ".notes",
        ".source",
        ".references",
        ".links",
        ".outgoinglinks",
        ".query",
        ".cells",
        ".elements",
        ".catalog",
        ".layout",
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

    if cmd == "rpc-stdio" || cmd == "backup" || cmd == "gui" {
        return true;
    }
    if cmd == "rpc" {
        if let Some(op) = parsed.rpc_operation.as_deref() {
            if op.trim().eq_ignore_ascii_case("doctor")
                && rpc_doctor_prunes_links(parsed.rpc_payload.as_deref(), parsed.rpc_file.as_deref())
            {
                return true;
            }
            return is_mutating_rpc_operation(op);
        }
        return true;
    }
    if cmd == "doctor" {
        return parsed.rest_args.iter().any(|a| a == "--prune-links");
    }
    if cmd == "database" {
        return sub == "import";
    }
    if cmd == "note" && matches!(sub, "export-all" | "remove-lock") {
        return true;
    }
    if cmd == "template" && sub == "apply" {
        return true;
    }
    if cmd == "note" && matches!(sub, "versions" | "history") {
        return parsed
            .rest_args
            .iter()
            .any(|a| a == "--snapshot" || a.starts_with("--snapshot="));
    }
    if cmd == "workspace" && sub == "db-view" {
        return parsed
            .rest_args
            .iter()
            .any(|a| a == "--file" || a.starts_with("--file="));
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
            | "remove-lock"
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
            | "apply"
            | "export-all"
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
    if cmd == "rpc" {
        if let Some(op) = parsed.rpc_operation.as_deref() {
            let lower = op.trim().to_ascii_lowercase();
            if lower == "note.exportall"
                || lower.starts_with("backup.")
                || lower == "database.import"
                || lower.starts_with("gui.")
            {
                return true;
            }
        }
    }
    matches!(
        (cmd, sub),
        ("note", "export-all")
            | ("backup", _)
            | ("database", "import")
            | ("rpc-stdio", _)
            | ("gui", _)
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
            let lower = op.trim().to_ascii_lowercase();
            return matches!(
                lower.as_str(),
                "search"
                    | "catalog.snapshot"
                    | "entity.preview.batch"
                    | "topology.bindingsbynote"
                    | "topology.findbynote"
                    | "smart-folder.evaluate"
                    | "tag.notes"
                    | "note.backlinks"
                    | "note.links"
                    | "note.outgoinglinks"
                    | "note.elements.list"
                    | "workspace.query"
                    | "workspace.summary"
                    | "pages.todos"
                    | "canvas.pair.getbynote"
                    | "canvas.cells.list"
                    | "canvas.elementbinding.list"
            ) || lower.ends_with(".list")
                || lower.ends_with(".tree")
                || lower.ends_with(".graph")
                || lower.ends_with(".search")
                || lower.ends_with(".bindings")
                || lower.ends_with(".backlinks")
                || lower.ends_with(".bindingsbynote")
                || lower.ends_with(".findbynote")
                || lower.ends_with(".notes")
                || lower.ends_with(".todos")
                || lower.ends_with(".evaluate");
        }
        return false;
    }
    matches!(
        sub,
        "list"
            | "tree"
            | "pages"
            | "notes"
            | "graph"
            | "db-list"
            | "db-items"
            | "db-view-items"
            | "bindings"
            | "backlinks"
            | "links"
            | "evaluate"
            | "todos"
            | "elements"
            | "cells"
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

    // 4. Inspect RPC JSON payload (inline --payload or --file <PATH>) for ID fields
    if let Some(raw_payload) = parsed.rpc_payload.as_deref() {
        if let Ok(val) = serde_json::from_str::<Value>(raw_payload) {
            collect_json_payload_ids(&val, &mut record);
        }
    }
    if let Some(file_path) = parsed.rpc_file.as_deref() {
        if file_path != "-" {
            if let Ok(raw) = fs::read_to_string(file_path) {
                if let Ok(val) = serde_json::from_str::<Value>(&raw) {
                    collect_json_payload_ids(&val, &mut record);
                }
            }
        }
    }

    ids
}

#[allow(dead_code)]
fn collect_json_payload_ids(val: &Value, record: &mut impl FnMut(&str)) {
    const ID_KEYS: &[&str] = &[
        "id",
        "noteId",
        "sourceNoteId",
        "targetNoteId",
        "pageId",
        "folderId",
        "parentId",
        "parentNoteId",
        "parentPageId",
        "padFolderId",
        "parentDiagramId",
        "parentMapId",
        "canvasId",
        "diagramId",
        "mapId",
        "mindmapId",
        "topologyId",
        "databaseId",
        "itemId",
        "sourceId",
        "targetId",
        "entityId",
        "linkedNoteId",
        "pairedNoteId",
        "subDiagramId",
        "attachmentId",
    ];
    const ID_ARRAY_KEYS: &[&str] = &[
        "ids",
        "orderedIds",
        "noteIds",
        "pageIds",
        "folderIds",
        "canvasIds",
        "diagramIds",
        "mapIds",
        "mindmapIds",
        "topologyIds",
        "databaseIds",
        "itemIds",
        "entityIds",
        "attachmentIds",
        "sourceIds",
        "targetIds",
    ];
    let uuid_re = Regex::new(
        r"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    )
    .expect("valid uuid regex");
    let prefixed_re = Regex::new(
        r"(?i)\b(?:notes|notion|note|page|drawio|canvas|mindmap|topology|map|pad|folder):([A-Za-z0-9._-]+)",
    )
    .expect("valid prefixed ref regex");

    fn walk(
        val: &Value,
        id_keys: &[&str],
        id_array_keys: &[&str],
        uuid_re: &Regex,
        prefixed_re: &Regex,
        record: &mut impl FnMut(&str),
    ) {
        match val {
            Value::Object(map) => {
                for (k, v) in map {
                    if id_keys.contains(&k.as_str()) {
                        match v {
                            Value::String(s) => record(s),
                            Value::Array(arr) => {
                                for item in arr {
                                    if let Some(s) = item.as_str() {
                                        record(s);
                                    } else {
                                        walk(item, id_keys, id_array_keys, uuid_re, prefixed_re, record);
                                    }
                                }
                            }
                            _ => walk(v, id_keys, id_array_keys, uuid_re, prefixed_re, record),
                        }
                    } else if id_array_keys.contains(&k.as_str()) {
                        if let Value::Array(arr) = v {
                            for item in arr {
                                if let Some(s) = item.as_str() {
                                    record(s);
                                } else {
                                    walk(item, id_keys, id_array_keys, uuid_re, prefixed_re, record);
                                }
                            }
                        } else {
                            walk(v, id_keys, id_array_keys, uuid_re, prefixed_re, record);
                        }
                    } else {
                        walk(v, id_keys, id_array_keys, uuid_re, prefixed_re, record);
                    }
                }
            }
            Value::Array(arr) => {
                for item in arr {
                    walk(item, id_keys, id_array_keys, uuid_re, prefixed_re, record);
                }
            }
            Value::String(s) => {
                for m in uuid_re.find_iter(s) {
                    record(m.as_str());
                }
                for caps in prefixed_re.captures_iter(s) {
                    if let Some(m) = caps.get(1) {
                        record(m.as_str());
                    }
                }
            }
            _ => {}
        }
    }

    walk(val, ID_KEYS, ID_ARRAY_KEYS, &uuid_re, &prefixed_re, record);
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

    // 0. Block --db / --attachments database/storage redirection under ANY restricted profile
    if parsed.has_db_or_attachments_override {
        return GuardDecision::Deny {
            reason: format!(
                "[Aexus AI Permission Denied] Passing '--db' or '--attachments' is blocked under restricted permission profile '{}' (mode: {}).",
                policy.name,
                policy.mode.as_str()
            ),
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

    // 2. Check bulk dump, `rpc --file`, & ID-level access for allowlist / denylist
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

        if parsed.command == "rpc" {
            if let Some(file_path) = parsed.rpc_file.as_deref() {
                if file_path == "-" {
                    return GuardDecision::Deny {
                        reason: format!(
                            "[Aexus AI Permission Denied] 'rpc --file -' (stdin payload) is blocked under restricted profile '{}' (mode: {}).",
                            policy.name,
                            policy.mode.as_str()
                        ),
                    };
                }
                match fs::read_to_string(file_path)
                    .ok()
                    .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
                {
                    Some(_) => {}
                    None => {
                        return GuardDecision::Deny {
                            reason: format!(
                                "[Aexus AI Permission Denied] 'rpc --file {}' could not be read or parsed as JSON under restricted profile '{}' (mode: {}).",
                                file_path,
                                policy.name,
                                policy.mode.as_str()
                            ),
                        };
                    }
                }
            }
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
    const SELF_KEYS: &[&str] = &[
        "id",
        "noteId",
        "sourceNoteId",
        "targetNoteId",
        "pageId",
        "entityId",
        "itemId",
        "canvasId",
        "diagramId",
        "mapId",
        "mindmapId",
        "topologyId",
        "databaseId",
        "linkedNoteId",
        "pairedNoteId",
        "subDiagramId",
        "targetId",
        "sourceId",
        "attachmentId",
    ];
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
    const PARENT_KEYS: &[&str] = &[
        "folderId",
        "parentId",
        "parentNoteId",
        "parentPageId",
        "padFolderId",
        "parentDiagramId",
        "parentMapId",
    ];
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
        Value::Object(obj) => {
            let uuid_key_re = Regex::new(
                r"(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
            )
            .expect("valid uuid regex");
            let mut next_map = serde_json::Map::with_capacity(obj.len());
            for (k, v) in obj {
                if k == "byNoteId" {
                    if let Value::Object(by_note) = v {
                        let mut filtered_by_note = serde_json::Map::new();
                        for (nk, nv) in by_note {
                            if policy.is_item_allowed(&nk) {
                                filtered_by_note.insert(nk, filter_json_value(nv, policy));
                            }
                        }
                        next_map.insert(k, Value::Object(filtered_by_note));
                        continue;
                    }
                }
                if uuid_key_re.is_match(k.trim()) && !policy.is_item_allowed(&k) {
                    continue;
                }
                next_map.insert(k, filter_json_value(v, policy));
            }
            Value::Object(next_map)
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
    #[allow(dead_code)]
    pub policy_file: PathBuf,
    #[allow(dead_code)]
    pub policy_json: String,
    #[allow(dead_code)]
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
        let real_bin_str = real_aexus_bin
            .as_ref()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default();
        let embedded_policy_literal = serde_json::to_string(&policy_json)
            .map_err(|e| format!("Failed to encode embedded guard policy literal: {e}"))?;
        let embedded_real_bin_literal = serde_json::to_string(&real_bin_str)
            .map_err(|e| format!("Failed to encode embedded real bin literal: {e}"))?;
        let guard_body = PYTHON_GUARD_SCRIPT
            .replace("__EMBEDDED_POLICY_JSON__", &embedded_policy_literal)
            .replace("__EMBEDDED_REAL_BIN__", &embedded_real_bin_literal);

        #[cfg(not(target_os = "windows"))]
        let shim_path = {
            use std::os::unix::fs::PermissionsExt;
            let _ = fs::set_permissions(&bin_dir, fs::Permissions::from_mode(0o700));
            let path = bin_dir.join("aexus");
            let python_path = resolve_binary("python3")
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_else(|| "/usr/bin/env python3".to_owned());
            let shebang = if python_path.contains(' ') {
                "#!/usr/bin/env python3".to_owned()
            } else {
                format!("#!{python_path}")
            };
            let script = format!("{shebang}\n{guard_body}");
            fs::write(&path, script)
                .map_err(|e| format!("Failed to write CLI guard shim: {e}"))?;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o700))
                .map_err(|e| format!("Failed to chmod CLI guard shim: {e}"))?;
            path
        };

        #[cfg(target_os = "windows")]
        let shim_path = {
            let py_script = bin_dir.join("aexus_guard.py");
            fs::write(&py_script, &guard_body)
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
    /// Policy JSON and real `aexus` binary path are embedded directly inside the `0700` shim
    /// and are NEVER passed via untrusted environment variables.
    pub fn build_env(&self) -> Vec<(String, String)> {
        let mut envs = Vec::new();
        let path_val = augmented_path_env(&[self.bin_dir.clone()]);
        envs.push(("PATH".to_owned(), path_val));
        envs.push(("AEXUS_BIN".to_owned(), self.shim_path.to_string_lossy().into_owned()));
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
EMBEDDED_POLICY_JSON = __EMBEDDED_POLICY_JSON__
EMBEDDED_REAL_BIN = __EMBEDDED_REAL_BIN__

PREFIXES = {"notes", "notion", "note", "page", "drawio", "canvas", "mindmap", "topology", "map", "pad", "folder"}
SENTINELS = {"", "root", "none", "-", "all", "notes", "notion", "diagram", "mindmap", "topology", "drawio", "code"}
MUTATING_SUBS = {
    "create", "update", "delete", "move", "rename", "lock", "unlock", "remove-lock",
    "import", "restore", "purge", "set", "add", "remove", "duplicate", "pin", "tag",
    "reorder", "empty", "save", "use", "bind", "unbind", "create-linked-note",
    "compile-to-note", "reindex", "restore-version", "close", "trash", "sort",
    "apply", "export-all",
    "page-create", "page-update", "page-delete", "page-duplicate", "page-to-note",
    "page-from-note", "page-to-mindmap", "page-embed-db", "template-apply",
    "db-create", "db-update", "db-delete", "db-item-add", "db-item-update",
    "db-item-move", "db-item-delete", "db-subtask",
}
LIST_SUBS = {
    "list", "tree", "pages", "notes", "graph", "db-list", "db-items",
    "db-view-items", "bindings", "backlinks", "links", "evaluate", "todos",
    "elements", "cells",
}
ITEM_TARGETED = {
    ("note", "get"), ("note", "update"), ("note", "delete"), ("note", "restore"),
    ("note", "move"), ("note", "pin"), ("note", "tag"), ("note", "lock"),
    ("note", "unlock"), ("note", "remove-lock"), ("note", "close"), ("note", "versions"),
    ("note", "duplicate"), ("note", "export"), ("pages", "update"), ("pages", "duplicate"),
    ("pages", "move"), ("pages", "trash"), ("pages", "restore"), ("pages", "get"),
    ("pages", "delete"), ("folder", "rename"), ("folder", "move"), ("folder", "delete"),
    ("folder", "sort"), ("smart-folder", "notes"), ("smart-folder", "evaluate"),
    ("smart-folder", "update"), ("smart-folder", "delete"), ("attachment", "preview"),
    ("attachment", "source"), ("attachment", "add"), ("attachment", "reindex"),
    ("attachment", "delete"), ("trash", "restore"), ("trash", "delete"),
    ("canvas", "get"), ("canvas", "update"), ("canvas", "delete"), ("canvas", "duplicate"),
    ("canvas", "export"), ("canvas", "bindings"), ("canvas", "backlinks"),
    ("canvas", "bind"), ("canvas", "unbind"), ("canvas", "create-linked-note"),
    ("canvas", "compile-to-note"), ("topology", "get"), ("topology", "update"),
    ("topology", "duplicate"), ("topology", "delete"), ("workspace", "page-get"),
    ("workspace", "page-update"), ("workspace", "page-delete"), ("workspace", "page-duplicate"),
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
    "--db", "--attachments", "--format", "-f", "--operation", "--payload", "--file",
    "--title", "--body", "--append", "--password", "--out", "--kind", "--studio",
    "--code", "--code-file", "--property", "--remove-property", "--column", "--view",
    "--priority", "--due-date", "--diagram-type", "--dsl", "--xml", "--structure",
    "--topic", "--cell", "--document", "--pad-kind", "--snapshot",
}
SELF_KEYS = (
    "id", "noteId", "sourceNoteId", "targetNoteId", "pageId", "entityId", "itemId", "canvasId",
    "diagramId", "mapId", "mindmapId", "topologyId", "databaseId",
    "linkedNoteId", "pairedNoteId", "subDiagramId", "targetId", "sourceId",
    "attachmentId",
)
PARENT_KEYS = (
    "folderId", "parentId", "parentNoteId", "parentPageId",
    "padFolderId", "parentDiagramId", "parentMapId",
)
ID_JSON_KEYS = set(SELF_KEYS) | set(PARENT_KEYS)
ID_ARRAY_KEYS = {
    "ids", "orderedIds", "noteIds", "pageIds", "folderIds", "canvasIds",
    "diagramIds", "mapIds", "mindmapIds", "topologyIds", "databaseIds",
    "itemIds", "entityIds", "attachmentIds", "sourceIds", "targetIds",
}
READONLY_RPC_EXACT = {
    "status", "doctor", "search", "search.omni", "catalog.snapshot",
    "settings.get", "settings.resolvedlanguage", "security.status",
    "entity.preview.batch",
    "folder.list", "tag.list", "smartfolder.list", "smart-folder.list",
    "note.list", "canvas.list", "topology.list", "workspace.database.list",
    "attachment.list", "links.list",
    "note.elements.list", "note.history", "note.history.diff",
    "note.links", "note.outgoinglinks", "note.backlinks", "note.export",
    "canvas.pair.getbynote", "canvas.elementbinding.list", "canvas.cells.list",
    "canvas.xml.encode", "canvas.xml.decode", "canvas.xml.cachedmetrics",
    "canvas.template.build", "canvas.mindmap.encode", "canvas.mindmap.decode",
    "topology.bindingsbynote", "topology.findbynote",
    "topology.dsl.serialize", "topology.dsl.parse", "topology.dsl.format",
    "mind.catalog", "mind.layout", "mind.livecode.serialize", "mind.livecode.parse",
    "mind.xmind.import", "graph.layout",
    "workspace.query", "workspace.summary", "workspace.formula.evaluate",
    "workspace.export", "workspace.export.csv", "workspace.export.markdown",
    "pages.todos", "blocks.synced.references",
    "smart-folder.evaluate", "tag.notes",
    "attachment.source", "attachment.export", "template.preview",
}
READONLY_RPC_SUFFIXES = (
    ".list", ".get", ".tree", ".preview", ".history", ".versions", ".bindings",
    ".backlinks", ".graph", ".export", ".render", ".validate", ".diff", ".todos",
    ".search", ".getbynote", ".bindingsbynote", ".findbynote", ".outline",
    ".stats", ".summary", ".inspect", ".decode", ".encode", ".format", ".parse",
    ".serialize", ".svg", ".evaluate", ".notes", ".source", ".references",
    ".links", ".outgoinglinks", ".query", ".cells", ".elements", ".catalog",
    ".layout",
)
LIST_RPC_EXACT = {
    "search", "catalog.snapshot", "entity.preview.batch",
    "topology.bindingsbynote", "topology.findbynote",
    "smart-folder.evaluate", "tag.notes",
    "note.backlinks", "note.links", "note.outgoinglinks", "note.elements.list",
    "workspace.query", "workspace.summary", "pages.todos",
    "canvas.pair.getbynote", "canvas.cells.list", "canvas.elementbinding.list",
}
LIST_RPC_SUFFIXES = (
    ".list", ".tree", ".graph", ".search", ".bindings", ".backlinks",
    ".bindingsbynote", ".findbynote", ".notes", ".todos", ".evaluate",
)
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
    raw = (EMBEDDED_POLICY_JSON or "").strip()
    if not raw:
        sys.stderr.write("[Aexus AI Permission Denied] Embedded CLI guard policy is missing (fail-closed).\n")
        sys.exit(EXIT_DENIED)
    try:
        parsed = json.loads(raw)
    except Exception as exc:
        sys.stderr.write(f"[Aexus AI Permission Denied] Embedded CLI guard policy is corrupted (fail-closed): {exc}\n")
        sys.exit(EXIT_DENIED)
    if not isinstance(parsed, dict):
        sys.stderr.write("[Aexus AI Permission Denied] Embedded CLI guard policy is invalid (fail-closed).\n")
        sys.exit(EXIT_DENIED)
    mode = (parsed.get("mode") or "").strip().lower()
    if mode not in ("full", "readonly", "allowlist", "denylist"):
        sys.stderr.write(f"[Aexus AI Permission Denied] Unknown or missing CLI guard policy mode '{mode}' (fail-closed).\n")
        sys.exit(EXIT_DENIED)
    return parsed


def parse_args(argv):
    positional = []
    rest = []
    has_help = False
    has_db_override = False
    rpc_op = None
    rpc_payload = None
    rpc_file = None

    i = 0
    after_dd = False
    seen_cmd = False
    while i < len(argv):
        a = argv[i]
        if after_dd:
            rest.append(a)
            if len(positional) < 2:
                positional.append(a.lower())
            seen_cmd = True
            i += 1
            continue

        if a == "--":
            after_dd = True
            rest.append(a)
            i += 1
            continue

        if a in ("--db", "--attachments"):
            has_db_override = True
            i += 2
            continue
        if a.startswith("--db=") or a.startswith("--attachments="):
            has_db_override = True
            i += 1
            continue
        if not seen_cmd and a in ("--format", "-f"):
            i += 2
            continue
        if not seen_cmd and (a.startswith("--format=") or a.startswith("-f=")):
            i += 1
            continue
        if a in ("--json", "--quiet", "-q"):
            if seen_cmd:
                rest.append(a)
            i += 1
            continue
        if a in ("--help", "-h", "--version", "-V"):
            has_help = True
            if seen_cmd:
                rest.append(a)
            i += 1
            continue

        if a == "--operation" and i + 1 < len(argv):
            rpc_op = argv[i + 1]
            rest.append(a)
            rest.append(argv[i + 1])
            i += 2
            continue
        elif a.startswith("--operation="):
            rpc_op = a.split("=", 1)[1]
            rest.append(a)
            i += 1
            continue
        if a == "--payload" and i + 1 < len(argv):
            rpc_payload = argv[i + 1]
            rest.append(a)
            rest.append(argv[i + 1])
            i += 2
            continue
        elif a.startswith("--payload="):
            rpc_payload = a.split("=", 1)[1]
            rest.append(a)
            i += 1
            continue
        if a == "--file" and i + 1 < len(argv):
            rpc_file = argv[i + 1]
            rest.append(a)
            rest.append(argv[i + 1])
            i += 2
            continue
        elif a.startswith("--file="):
            rpc_file = a.split("=", 1)[1]
            rest.append(a)
            i += 1
            continue

        if a in VALUE_FLAGS:
            rest.append(a)
            if i + 1 < len(argv):
                rest.append(argv[i + 1])
                i += 2
            else:
                i += 1
            continue

        rest.append(a)
        if not a.startswith("-") and len(positional) < 2:
            positional.append(a.lower())
            seen_cmd = True
        i += 1

    cmd = positional[0] if positional else ""
    sub = positional[1] if len(positional) > 1 else ""
    return cmd, sub, rest, has_help, has_db_override, rpc_op, rpc_payload, rpc_file


def rpc_doctor_prunes_links(rpc_payload, rpc_file):
    def check_val(v):
        if not isinstance(v, dict):
            return False
        pv = v.get("pruneLinks")
        if isinstance(pv, bool):
            return pv
        if isinstance(pv, str):
            return pv.strip().lower() in ("1", "true", "yes", "on")
        return False

    if rpc_payload:
        try:
            if check_val(json.loads(rpc_payload)):
                return True
        except Exception:
            pass
    if rpc_file is not None:
        if rpc_file == "-":
            return True
        try:
            with open(rpc_file, "r", encoding="utf-8") as fh:
                if check_val(json.load(fh)):
                    return True
        except Exception:
            return True
    return False


def is_mutating_rpc(op):
    low = (op or "").strip().lower()
    if not low:
        return True
    if (
        low == "note.exportall"
        or low.startswith("backup.")
        or low == "database.import"
        or low == "note.removelock"
        or low == "template.apply"
        or low.startswith("gui.")
    ):
        return True
    if low.startswith("canvas.dsl."):
        return False
    if low in READONLY_RPC_EXACT:
        return False
    return not any(low.endswith(s) for s in READONLY_RPC_SUFFIXES)


def is_mutating(cmd, sub, rest, rpc_op, rpc_payload=None, rpc_file=None):
    if cmd in ("rpc-stdio", "backup", "gui"):
        return True
    if cmd == "rpc":
        if (rpc_op or "").strip().lower() == "doctor" and rpc_doctor_prunes_links(rpc_payload, rpc_file):
            return True
        return is_mutating_rpc(rpc_op)
    if cmd == "doctor":
        return "--prune-links" in rest
    if cmd == "database":
        return sub == "import"
    if cmd == "note" and sub in ("export-all", "remove-lock"):
        return True
    if cmd == "template" and sub == "apply":
        return True
    if cmd == "note" and sub in ("versions", "history"):
        return any(a == "--snapshot" or a.startswith("--snapshot=") for a in rest)
    if cmd == "workspace" and sub == "db-view":
        return any(a == "--file" or a.startswith("--file=") for a in rest)
    if cmd == "canvas" and sub == "convert":
        return "--save" in rest
    if cmd == "canvas" and sub in ("template", "dsl"):
        return "--create" in rest
    return sub in MUTATING_SUBS


def is_bulk(cmd, sub, rpc_op):
    if cmd == "rpc" and rpc_op:
        low = rpc_op.strip().lower()
        if low == "note.exportall" or low.startswith("backup.") or low == "database.import" or low.startswith("gui."):
            return True
    return (
        (cmd, sub) in (("note", "export-all"), ("database", "import"))
        or cmd in ("backup", "rpc-stdio", "gui")
    )


def is_list_cmd(cmd, sub, rpc_op):
    if cmd == "search":
        return True
    if cmd == "rpc" and rpc_op:
        low = rpc_op.strip().lower()
        return low in LIST_RPC_EXACT or any(low.endswith(s) for s in LIST_RPC_SUFFIXES)
    return sub in LIST_SUBS


def collect_json_ids(obj, record):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ID_JSON_KEYS:
                if isinstance(v, str):
                    record(v)
                elif isinstance(v, list):
                    for item in v:
                        if isinstance(item, str):
                            record(item)
                        else:
                            collect_json_ids(item, record)
                else:
                    collect_json_ids(v, record)
            elif k in ID_ARRAY_KEYS and isinstance(v, list):
                for item in v:
                    if isinstance(item, str):
                        record(item)
                    else:
                        collect_json_ids(item, record)
            else:
                collect_json_ids(v, record)
    elif isinstance(obj, list):
        for item in obj:
            collect_json_ids(item, record)
    elif isinstance(obj, str):
        for m in UUID_RE.findall(obj):
            record(m)
        for m in PREFIX_RE.findall(obj):
            record(m)


def extract_ids(cmd, sub, rest, rpc_payload, rpc_file_obj=None):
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
        after_dd = False
        for a in rest:
            if skip:
                skip = False
                continue
            if not after_dd and a == "--":
                after_dd = True
                continue
            if not after_dd and a.startswith("-"):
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

    if rpc_file_obj is not None:
        collect_json_ids(rpc_file_obj, record)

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
        out_dict = {}
        for k, v in val.items():
            if k == "byNoteId" and isinstance(v, dict):
                out_dict[k] = {
                    nk: filter_json(nv, mode, allowed_set, denied_set)
                    for nk, nv in v.items()
                    if is_allowed(nk, mode, allowed_set, denied_set)
                }
                continue
            if UUID_RE.fullmatch(k.strip()) and not is_allowed(k, mode, allowed_set, denied_set):
                continue
            out_dict[k] = filter_json(v, mode, allowed_set, denied_set)
        return out_dict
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
    mode = (policy.get("mode") or "").strip().lower()
    name = policy.get("name") or policy.get("id") or mode
    allow_write = bool(policy.get("allowCliWrite", True))
    if mode == "readonly":
        allow_write = False
    allowed_set = {norm_id(x) for x in policy.get("allowedIds") or [] if norm_id(x)}
    denied_set = {norm_id(x) for x in policy.get("deniedIds") or [] if norm_id(x)}

    real_bin = (EMBEDDED_REAL_BIN or "").strip()
    if not real_bin or not os.path.exists(real_bin):
        sys.stderr.write("[Aexus AI CLI Guard] Real aexus binary not found (embedded binary path is unset or missing).\n")
        sys.exit(127)
    base_lower = os.path.basename(real_bin).lower()
    if base_lower in ("aexus-note", "aexus-note.exe"):
        sys.stderr.write("[Aexus AI CLI Guard] Refusing to execute GUI binary Aexus-Note as CLI.\n")
        sys.exit(126)

    argv = sys.argv[1:]
    if mode == "full":
        os.execv(real_bin, [real_bin] + argv)

    cmd, sub, rest, has_help, has_db_override, rpc_op, rpc_payload, rpc_file = parse_args(argv)
    if has_help:
        os.execv(real_bin, [real_bin] + argv)

    if has_db_override:
        sys.stderr.write(
            f"[Aexus AI Permission Denied] Passing '--db' or '--attachments' is blocked under restricted permission profile '{name}' (mode: {mode}).\n"
        )
        sys.exit(EXIT_DENIED)

    if (mode == "readonly" or not allow_write) and is_mutating(cmd, sub, rest, rpc_op, rpc_payload, rpc_file):
        label = f"{cmd} {sub}".strip()
        sys.stderr.write(
            f"[Aexus AI Permission Denied] Command '{label}' is blocked by permission profile '{name}' (mode: {mode}, allowCliWrite: {str(allow_write).lower()}).\n"
        )
        sys.exit(EXIT_DENIED)

    if mode in ("allowlist", "denylist"):
        if is_bulk(cmd, sub, rpc_op):
            label = f"{cmd} {sub}".strip()
            sys.stderr.write(
                f"[Aexus AI Permission Denied] Bulk command '{label}' is blocked under restricted profile '{name}' (mode: {mode}).\n"
            )
            sys.exit(EXIT_DENIED)

        rpc_file_obj = None
        if cmd == "rpc" and rpc_file is not None:
            if rpc_file == "-":
                sys.stderr.write(
                    f"[Aexus AI Permission Denied] 'rpc --file -' (stdin payload) is blocked under restricted profile '{name}' (mode: {mode}).\n"
                )
                sys.exit(EXIT_DENIED)
            try:
                with open(rpc_file, "r", encoding="utf-8") as fh:
                    rpc_file_obj = json.load(fh)
            except Exception as exc:
                sys.stderr.write(
                    f"[Aexus AI Permission Denied] 'rpc --file {rpc_file}' could not be read or parsed under restricted profile '{name}' (mode: {mode}): {exc}\n"
                )
                sys.exit(EXIT_DENIED)

        for item_id in extract_ids(cmd, sub, rest, rpc_payload, rpc_file_obj):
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
