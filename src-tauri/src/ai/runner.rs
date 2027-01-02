use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Read, Write},
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread,
};

use serde::Serialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};

use crate::{
    ai::{
        cli_guard::CliGuardSession,
        engines::{resolve_aexus_bin, AiEngineInfo},
        permissions::{
            evaluate_context_gate, ContextGateOutcome, PermissionMode, ResolvedPermissionPolicy,
        },
        sessions::{
            format_rolling_transcript, get_session, now_iso, save_session, AiContext, AiMessage,
            AiSessionDetail,
        },
    },
    events,
    routing::Store,
};

pub const AI_STREAM_EVENT: &str = "aexus:ai-stream";

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AiStreamEvent {
    pub session_id: String,
    pub message_id: String,
    pub kind: String, // "delta" | "status" | "done" | "error"
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub external_session_id: Option<String>,
}

struct ActiveRun {
    child: Arc<Mutex<Option<Child>>>,
    cancelled: Arc<AtomicBool>,
}

#[derive(Default)]
pub struct RunTracker {
    runs: Mutex<HashMap<String, ActiveRun>>,
}

impl RunTracker {
    pub fn register(&self, session_id: &str, child: Arc<Mutex<Option<Child>>>, cancelled: Arc<AtomicBool>) {
        if let Ok(mut map) = self.runs.lock() {
            map.insert(
                session_id.to_owned(),
                ActiveRun { child, cancelled },
            );
        }
    }

    pub fn unregister(&self, session_id: &str) {
        if let Ok(mut map) = self.runs.lock() {
            map.remove(session_id);
        }
    }

    pub fn cancel(&self, session_id: &str) -> bool {
        let entry = self.runs.lock().ok().and_then(|mut m| m.remove(session_id));
        let Some(active) = entry else {
            return false;
        };
        active.cancelled.store(true, Ordering::SeqCst);
        kill_child(&active.child);
        true
    }

    pub fn cancel_all(&self) {
        let entries: Vec<ActiveRun> = self
            .runs
            .lock()
            .ok()
            .map(|mut m| m.drain().map(|(_, v)| v).collect())
            .unwrap_or_default();
        for active in entries {
            active.cancelled.store(true, Ordering::SeqCst);
            kill_child(&active.child);
        }
    }
}

fn kill_child(child_arc: &Arc<Mutex<Option<Child>>>) {
    if let Ok(mut guard) = child_arc.lock() {
        if let Some(child) = guard.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StreamFormat {
    CodexJsonl,
    ClaudeStreamJson,
    AgyStreamJson,
    PlainText,
}

#[derive(Clone, Debug)]
pub struct CliCommandPlan {
    pub program: String,
    pub args: Vec<String>,
    pub stdin_prompt: Option<String>,
    pub stream_format: StreamFormat,
    pub predefined_external_session_id: Option<String>,
}

/// Construct the exact CLI command & flags for each supported engine.
/// Flags are verified against real installed macOS CLIs (`codex`, `claude`, `agy`, `pi`, `kilocode`/`kilo`).
pub fn build_cli_command(
    engine: &AiEngineInfo,
    prompt: &str,
    external_session_id: Option<&str>,
    aexus_session_id: &str,
) -> CliCommandPlan {
    let program = engine
        .resolved_path
        .clone()
        .unwrap_or_else(|| engine.command.clone());
    let extra = engine.extra_args.clone().unwrap_or_default();

    match engine.id.as_str() {
        "codex" => {
            let mut args = vec!["exec".to_owned()];
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("resume".to_owned());
                args.push(ext_id.to_owned());
                args.push("--dangerously-bypass-approvals-and-sandbox".to_owned());
                args.push("--skip-git-repo-check".to_owned());
                args.push("--json".to_owned());
            } else {
                args.push("--dangerously-bypass-approvals-and-sandbox".to_owned());
                args.push("--skip-git-repo-check".to_owned());
                args.push("--color".to_owned());
                args.push("never".to_owned());
                args.push("--json".to_owned());
            }
            args.extend(extra);
            args.push("-".to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: Some(prompt.to_owned()),
                stream_format: StreamFormat::CodexJsonl,
                predefined_external_session_id: None,
            }
        }
        "claude-code" => {
            let mut args = vec![
                "-p".to_owned(),
                "--dangerously-skip-permissions".to_owned(),
                "--output-format".to_owned(),
                "stream-json".to_owned(),
                "--verbose".to_owned(),
                "--include-partial-messages".to_owned(),
            ];
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("--resume".to_owned());
                args.push(ext_id.to_owned());
            }
            args.extend(extra);
            CliCommandPlan {
                program,
                args,
                stdin_prompt: Some(prompt.to_owned()),
                stream_format: StreamFormat::ClaudeStreamJson,
                predefined_external_session_id: None,
            }
        }
        "antigravity" => {
            let mut args = vec![
                "-p".to_owned(),
                "--dangerously-skip-permissions".to_owned(),
                "--output-format".to_owned(),
                "stream-json".to_owned(),
            ];
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("--resume".to_owned());
                args.push(ext_id.to_owned());
            }
            args.extend(extra);
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::AgyStreamJson,
                predefined_external_session_id: None,
            }
        }
        "pi" => {
            let sid = external_session_id
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(aexus_session_id)
                .to_owned();
            let mut args = vec![
                "-p".to_owned(),
                "--approve".to_owned(),
                "--session-id".to_owned(),
                sid.clone(),
            ];
            args.extend(extra);
            args.push("--".to_owned());
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PlainText,
                predefined_external_session_id: Some(sid),
            }
        }
        "kilocode" => {
            let mut args = vec!["run".to_owned(), "--auto".to_owned()];
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("--session".to_owned());
                args.push(ext_id.to_owned());
            }
            args.extend(extra);
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PlainText,
                predefined_external_session_id: None,
            }
        }
        "cline" => {
            let mut args = vec!["-y".to_owned()];
            args.extend(extra);
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PlainText,
                predefined_external_session_id: None,
            }
        }
        "deepseek-harness" => {
            let mut args = vec!["-p".to_owned()];
            args.extend(extra);
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PlainText,
                predefined_external_session_id: None,
            }
        }
        _ => {
            // Custom engine: substitute `{prompt}` placeholder if present in extraArgs,
            // otherwise pass prompt as the final argument.
            let mut args = Vec::new();
            let mut substituted = false;
            for item in extra {
                if item.contains("{prompt}") {
                    args.push(item.replace("{prompt}", prompt));
                    substituted = true;
                } else {
                    args.push(item);
                }
            }
            if !substituted {
                args.push(prompt.to_owned());
            }
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PlainText,
                predefined_external_session_id: None,
            }
        }
    }
}

#[derive(Default)]
pub struct StreamParseState {
    pub external_session_id: Option<String>,
    pub emitted_any_delta: bool,
    pub accumulated: String,
    pub last_error: Option<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ParsedLineAction {
    Delta(String),
    Status(String),
    Error(String),
    None,
}

pub fn parse_stream_line(
    format: StreamFormat,
    line: &str,
    state: &mut StreamParseState,
) -> ParsedLineAction {
    if format == StreamFormat::PlainText {
        state.emitted_any_delta = true;
        state.accumulated.push_str(line);
        state.accumulated.push('\n');
        return ParsedLineAction::Delta(format!("{line}\n"));
    }

    let trimmed = line.trim();
    if trimmed.is_empty() {
        return ParsedLineAction::None;
    }

    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        // Fallback: non-JSON stdout line is surfaced as text delta.
        state.emitted_any_delta = true;
        state.accumulated.push_str(line);
        state.accumulated.push('\n');
        return ParsedLineAction::Delta(format!("{line}\n"));
    };

    match format {
        StreamFormat::CodexJsonl => {
            if let Some(tid) = val.get("thread_id").and_then(Value::as_str) {
                state.external_session_id = Some(tid.to_owned());
            }
            let event_type = val.get("type").and_then(Value::as_str).unwrap_or("");
            match event_type {
                "thread.started" => {
                    return ParsedLineAction::Status("Codex session started".to_owned());
                }
                "item.started" | "item.updated" => {
                    if let Some(item) = val.get("item") {
                        let itype = item.get("type").and_then(Value::as_str).unwrap_or("");
                        if itype == "command_execution" {
                            if let Some(cmd) = item.get("command").and_then(Value::as_str) {
                                return ParsedLineAction::Status(format!("Running: {cmd}"));
                            }
                        }
                    }
                    ParsedLineAction::None
                }
                "item.completed" => {
                    if let Some(item) = val.get("item") {
                        let itype = item.get("type").and_then(Value::as_str).unwrap_or("");
                        if itype == "agent_message" || itype == "message" {
                            if let Some(text) = item.get("text").and_then(Value::as_str) {
                                if !text.is_empty() {
                                    let chunk = if state.accumulated.is_empty() {
                                        text.to_owned()
                                    } else {
                                        format!("\n\n{text}")
                                    };
                                    state.emitted_any_delta = true;
                                    state.accumulated.push_str(&chunk);
                                    return ParsedLineAction::Delta(chunk);
                                }
                            }
                        }
                    }
                    ParsedLineAction::None
                }
                "error" | "turn.failed" => {
                    let msg = val
                        .pointer("/error/message")
                        .or_else(|| val.get("message"))
                        .and_then(Value::as_str)
                        .unwrap_or("Codex execution failed")
                        .to_owned();
                    state.last_error = Some(msg.clone());
                    ParsedLineAction::Error(msg)
                }
                _ => ParsedLineAction::None,
            }
        }
        StreamFormat::ClaudeStreamJson => {
            if let Some(sid) = val.get("session_id").and_then(Value::as_str) {
                state.external_session_id = Some(sid.to_owned());
            }
            let event_type = val.get("type").and_then(Value::as_str).unwrap_or("");
            match event_type {
                "system" => ParsedLineAction::Status("Claude Code connected".to_owned()),
                "stream_event" => {
                    if let Some(text) = val
                        .pointer("/event/delta/text")
                        .and_then(Value::as_str)
                    {
                        if !text.is_empty() {
                            state.emitted_any_delta = true;
                            state.accumulated.push_str(text);
                            return ParsedLineAction::Delta(text.to_owned());
                        }
                    }
                    if let Some(tool_name) = val
                        .pointer("/event/content_block/name")
                        .and_then(Value::as_str)
                    {
                        return ParsedLineAction::Status(format!("Using tool: {tool_name}"));
                    }
                    ParsedLineAction::None
                }
                "assistant" => {
                    if !state.emitted_any_delta {
                        if let Some(blocks) = val.pointer("/message/content").and_then(Value::as_array) {
                            let mut text = String::new();
                            for b in blocks {
                                if b.get("type").and_then(Value::as_str) == Some("text") {
                                    if let Some(t) = b.get("text").and_then(Value::as_str) {
                                        text.push_str(t);
                                    }
                                }
                            }
                            if !text.is_empty() {
                                state.emitted_any_delta = true;
                                state.accumulated.push_str(&text);
                                return ParsedLineAction::Delta(text);
                            }
                        }
                    }
                    ParsedLineAction::None
                }
                "result" => {
                    let is_err = val.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                    if let Some(res_text) = val.get("result").and_then(Value::as_str) {
                        if is_err {
                            state.last_error = Some(res_text.to_owned());
                            return ParsedLineAction::Error(res_text.to_owned());
                        }
                        if !state.emitted_any_delta && !res_text.is_empty() {
                            state.emitted_any_delta = true;
                            state.accumulated.push_str(res_text);
                            return ParsedLineAction::Delta(res_text.to_owned());
                        }
                    }
                    ParsedLineAction::None
                }
                _ => ParsedLineAction::None,
            }
        }
        StreamFormat::AgyStreamJson => {
            if let Some(sid) = val
                .get("conversation_id")
                .or_else(|| val.get("session_id"))
                .or_else(|| val.get("conversationId"))
                .and_then(Value::as_str)
            {
                state.external_session_id = Some(sid.to_owned());
            }
            if let Some(err) = val.get("error").and_then(Value::as_str) {
                state.last_error = Some(err.to_owned());
                return ParsedLineAction::Error(err.to_owned());
            }
            if let Some(delta) = val
                .pointer("/event/delta/text")
                .or_else(|| val.get("delta"))
                .or_else(|| val.get("text"))
                .and_then(Value::as_str)
            {
                if !delta.is_empty() {
                    state.emitted_any_delta = true;
                    state.accumulated.push_str(delta);
                    return ParsedLineAction::Delta(delta.to_owned());
                }
            }
            if let Some(res) = val.get("result").and_then(Value::as_str) {
                if !state.emitted_any_delta && !res.is_empty() {
                    state.emitted_any_delta = true;
                    state.accumulated.push_str(res);
                    return ParsedLineAction::Delta(res.to_owned());
                }
            }
            ParsedLineAction::None
        }
        StreamFormat::PlainText => unreachable!(),
    }
}

fn format_mindmap_topic(topic: &Value, depth: usize, out: &mut String, count: &mut usize) {
    if *count >= 200 {
        return;
    }
    let title = topic
        .get("title")
        .or_else(|| topic.get("text"))
        .or_else(|| topic.get("label"))
        .and_then(Value::as_str)
        .map(str::trim)
        .unwrap_or("");
    if !title.is_empty() {
        *count += 1;
        let indent = "  ".repeat(depth);
        out.push_str(&format!("{indent}- {title}\n"));
        if let Some(note) = topic
            .pointer("/extras/notes")
            .or_else(|| topic.get("note"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            out.push_str(&format!("{indent}  Note: {note}\n"));
        }
    }
    if let Some(children) = topic.get("children").and_then(Value::as_array) {
        for child in children {
            format_mindmap_topic(child, depth + 1, out, count);
        }
    }
}

pub(crate) fn format_map_snapshot(v: &Value) -> Option<String> {
    let mut lines: Vec<String> = Vec::new();
    let title = v.get("title").and_then(Value::as_str).map(str::trim).unwrap_or("");
    let map_kind = v.get("mapKind").and_then(Value::as_str).unwrap_or("topology");
    if !title.is_empty() {
        lines.push(format!("Map Title: {title} ({map_kind})"));
    }

    if let Some(mindmap) = v.get("mindmap").filter(|m| m.is_object()) {
        let mut tree = String::new();
        let mut count = 0usize;
        if let Some(root) = mindmap.get("root") {
            format_mindmap_topic(root, 0, &mut tree, &mut count);
        }
        if let Some(floating) = mindmap.get("floating").and_then(Value::as_array) {
            for item in floating {
                format_mindmap_topic(item, 0, &mut tree, &mut count);
            }
        }
        if !tree.trim().is_empty() {
            lines.push(format!("Mindmap Outline:\n{}", tree.trim_end()));
        }
    }

    if let Some(nodes) = v.get("nodes").and_then(Value::as_array) {
        if !nodes.is_empty() {
            let mut node_lines = Vec::new();
            for n in nodes.iter().take(150) {
                let id = n.get("id").and_then(Value::as_str).unwrap_or("");
                let label = n
                    .get("label")
                    .or_else(|| n.get("title"))
                    .or_else(|| n.get("name"))
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .unwrap_or("");
                let kind = n
                    .get("kind")
                    .or_else(|| n.get("nodeType"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let note_ref = n
                    .get("noteTitle")
                    .and_then(Value::as_str)
                    .map(|t| format!(" (linked note: {t})"))
                    .unwrap_or_default();
                if !label.is_empty() || !id.is_empty() {
                    let kind_tag = if kind.is_empty() {
                        String::new()
                    } else {
                        format!("[{kind}] ")
                    };
                    node_lines.push(format!("- {kind_tag}{label} (id: {id}){note_ref}"));
                }
            }
            if !node_lines.is_empty() {
                lines.push(format!("Topology Nodes ({}):\n{}", nodes.len(), node_lines.join("\n")));
            }
        }
    }

    if let Some(edges) = v.get("edges").and_then(Value::as_array) {
        if !edges.is_empty() {
            let mut edge_lines = Vec::new();
            for e in edges.iter().take(150) {
                let from = e
                    .get("sourceNodeId")
                    .or_else(|| e.get("source"))
                    .or_else(|| e.get("from"))
                    .or_else(|| e.get("sourceId"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let to = e
                    .get("targetNodeId")
                    .or_else(|| e.get("target"))
                    .or_else(|| e.get("to"))
                    .or_else(|| e.get("targetId"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let label = e
                    .get("label")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|l| format!(" : {l}"))
                    .unwrap_or_default();
                if !from.is_empty() && !to.is_empty() {
                    edge_lines.push(format!("- {from} -> {to}{label}"));
                }
            }
            if !edge_lines.is_empty() {
                lines.push(format!("Topology Edges ({}):\n{}", edges.len(), edge_lines.join("\n")));
            }
        }
    }

    if lines.len() <= 1 {
        if let Some(fallback) = v
            .get("dsl")
            .or_else(|| v.get("liveCode"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            lines.push(fallback.to_owned());
        }
    }

    let joined = lines.join("\n\n");
    if joined.trim().is_empty() {
        None
    } else {
        Some(joined)
    }
}

pub(crate) fn format_canvas_snapshot(v: &Value) -> Option<String> {
    let pad_kind = v.get("padKind").and_then(Value::as_str).unwrap_or("drawio");
    let diagram_type = v
        .get("diagramType")
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty());

    if let Some(code) = v
        .get("codeSource")
        .or_else(|| v.get("code"))
        .or_else(|| v.get("dsl"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let header = match diagram_type {
            Some(dt) => format!("Pad Kind: {pad_kind} (diagramType: {dt})\n\n"),
            None => format!("Pad Kind: {pad_kind}\n\n"),
        };
        return Some(format!("{header}{code}"));
    }

    if let Some(xml) = v
        .get("xmlContent")
        .or_else(|| v.get("xml"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return Some(format!("Pad Kind: {pad_kind}\n\n{xml}"));
    }

    None
}

/// Fetch a compact, safe snapshot of the currently open page from `routing::Store`
/// (only invoked AFTER Layer-1 Context Gate has verified permission!).
pub(crate) fn fetch_page_snapshot(store: &Store, ctx: &AiContext) -> Option<String> {
    let item_id = ctx.item_id.as_deref()?.trim();
    if item_id.is_empty() {
        return None;
    }
    let kind_hint = ctx
        .item_kind
        .as_deref()
        .or(ctx.section.as_deref())
        .unwrap_or("")
        .to_ascii_lowercase();

    let mut extracted = String::new();
    let payload = json!({ "id": item_id });

    let try_note = |s: &Store| -> Option<String> {
        let v = s.execute_core("note.get", payload.clone()).ok()?;
        let body = v
            .get("markdown")
            .or_else(|| v.get("body"))
            .or_else(|| v.get("plainText"))
            .and_then(Value::as_str)?;
        Some(body.to_owned())
    };
    let try_page = |s: &Store| -> Option<String> {
        let v = s.execute_core("pages.get", payload.clone()).ok()?;
        let body = v
            .get("markdown")
            .or_else(|| v.get("codeSource"))
            .or_else(|| v.get("code"))
            .or_else(|| v.get("body"))
            .or_else(|| v.get("plainText"))
            .and_then(Value::as_str)?;
        Some(body.to_owned())
    };
    let try_canvas = |s: &Store| -> Option<String> {
        let v = s.execute_core("canvas.get", payload.clone()).ok()?;
        format_canvas_snapshot(&v)
    };
    let try_map = |s: &Store| -> Option<String> {
        let v = s
            .execute_core("topology.get", payload.clone())
            .or_else(|_| s.execute_core("mindmap.get", payload.clone()))
            .ok()?;
        format_map_snapshot(&v)
    };

    let content = if kind_hint.contains("pad") || kind_hint.contains("canvas") || kind_hint.contains("diagram") {
        try_canvas(store).or_else(|| try_note(store)).or_else(|| try_page(store))
    } else if kind_hint.contains("map") || kind_hint.contains("mindmap") || kind_hint.contains("topology") {
        try_map(store).or_else(|| try_canvas(store))
    } else if kind_hint.contains("notion") || kind_hint.contains("workspace") || kind_hint.contains("page") {
        try_page(store).or_else(|| try_note(store))
    } else {
        try_note(store)
            .or_else(|| try_page(store))
            .or_else(|| try_canvas(store))
            .or_else(|| try_map(store))
    };

    if let Some(body) = content {
        let trimmed = body.trim();
        if !trimmed.is_empty() {
            const MAX_CHARS: usize = 16_000;
            if trimmed.chars().count() > MAX_CHARS {
                extracted.extend(trimmed.chars().take(MAX_CHARS));
                extracted.push_str("\n...[truncated]...");
            } else {
                extracted.push_str(trimmed);
            }
        }
    }

    if extracted.is_empty() {
        None
    } else {
        Some(extracted)
    }
}

pub fn build_full_prompt(
    user_prompt: &str,
    policy: &ResolvedPermissionPolicy,
    gate: &ContextGateOutcome,
    page_snapshot: Option<&str>,
    rolling_transcript: Option<&str>,
    aexus_bin_hint: &str,
    has_native_resume: bool,
) -> String {
    let mut parts: Vec<String> = Vec::new();

    // 1. System / Aexus CLI instructions + permission policy summary
    let perm_summary = match policy.mode {
        PermissionMode::Full => format!(
            "Active Permission Profile: \"{}\" (mode: full — FULL ACCESS). You may inspect, search, create, update, and organize notes, folders, diagrams (Pad), and maps using the `aexus` CLI.",
            policy.name
        ),
        PermissionMode::Readonly => format!(
            "Active Permission Profile: \"{}\" (mode: readonly — READ-ONLY). Write/mutating `aexus` CLI commands are enforced-blocked by the CLI permission guard.",
            policy.name
        ),
        PermissionMode::Allowlist => format!(
            "Active Permission Profile: \"{}\" (mode: allowlist, allowCliWrite: {}). You may ONLY access permitted items ({} IDs allowed); all other items are blocked and stripped by the CLI permission guard.",
            policy.name,
            policy.allow_cli_write,
            policy.allowed_ids.len()
        ),
        PermissionMode::Denylist => format!(
            "Active Permission Profile: \"{}\" (mode: denylist, allowCliWrite: {}). Restricted items ({} IDs denied) are blocked and stripped by the CLI permission guard.",
            policy.name,
            policy.allow_cli_write,
            policy.denied_ids.len()
        ),
    };

    parts.push(format!(
        "[Aexus-Note Assistant Context]\n\
         You are assisting the user inside Aexus-Note.\n\
         {perm_summary}\n\
         CLI tool: invoke `\"$AEXUS_BIN\"` (pointing to `{aexus_bin_hint}`) or `aexus` (targeting active workspace `$AEXUS_DB_PATH`).\n\
         Useful commands (always prefer `--json` for structured output): `aexus status --json`, `aexus search <query> --json`, `aexus note list --json`, `aexus note get <UUID> --format md`, `aexus note create --title ... --body ...`, `aexus note update <UUID> --body ...`, `aexus canvas list --json`, `aexus canvas get <UUID> --format code`, `aexus topology list --json`, `aexus pages tree --json`."
    ));

    // 2. Permission block notice (if Layer-1 Context Gate blocked the open page)
    if let Some(ref notice) = gate.block_notice {
        parts.push(notice.clone());
    } else if let Some(ref ctx) = gate.sanitized_context {
        let mut ctx_lines = Vec::new();
        if let Some(ref sec) = ctx.section {
            ctx_lines.push(format!("- Active Section: {sec}"));
        }
        if let Some(ref kind) = ctx.item_kind {
            ctx_lines.push(format!("- Item Kind: {kind}"));
        }
        if let Some(ref title) = ctx.item_title {
            ctx_lines.push(format!("- Current Page Title: {title}"));
        }
        if let Some(ref id) = ctx.item_id {
            ctx_lines.push(format!("- Current Page ID: {id}"));
        }
        if ctx.attach_page {
            if let Some(body) = page_snapshot {
                ctx_lines.push(format!("\n<current_page_content>\n{body}\n</current_page_content>"));
            }
        }
        if ctx.attach_selection {
            if let Some(ref summary) = ctx.selected_summary {
                if !summary.trim().is_empty() {
                    ctx_lines.push(format!("- Selection Summary: {}", summary.trim()));
                }
            }
            if let Some(ref sel) = ctx.selected_text {
                if !sel.trim().is_empty() {
                    ctx_lines.push(format!("\n<user_selection>\n{}\n</user_selection>", sel.trim()));
                }
            }
        }
        if !ctx_lines.is_empty() {
            parts.push(format!("[Current Workspace View]\n{}", ctx_lines.join("\n")));
        }
    }

    // 3. Rolling transcript for stateless CLIs or first turn after engine switch
    if !has_native_resume {
        if let Some(transcript) = rolling_transcript {
            parts.push(format!(
                "[Previous Conversation History]\n{transcript}\n[End of History]"
            ));
        }
    }

    // 4. User message
    parts.push(format!("[User Request]\n{}", user_prompt.trim()));
    parts.join("\n\n")
}

fn emit_stream(app: &AppHandle, event: AiStreamEvent) {
    let _ = app.emit(AI_STREAM_EVENT, event);
}

fn read_data_version(store: &Store) -> Option<i64> {
    store
        .execute_core("status", json!({ "lightweight": true }))
        .ok()
        .and_then(|v| v.get("dataVersion").and_then(Value::as_i64))
}

fn read_workspace_paths(store: &Store) -> (Option<String>, Option<String>) {
    let Ok(status) = store.execute_core("status", json!({})) else {
        return (None, None);
    };
    let db = status
        .get("databasePath")
        .and_then(Value::as_str)
        .map(str::to_owned);
    let att = status
        .get("attachmentsPath")
        .and_then(Value::as_str)
        .map(str::to_owned);
    (db, att)
}

pub struct SpawnTurnArgs {
    pub app: AppHandle,
    pub store: Store,
    pub data_root: PathBuf,
    pub tracker: Arc<RunTracker>,
    pub session_snapshot: AiSessionDetail,
    pub engine: AiEngineInfo,
    pub policy: ResolvedPermissionPolicy,
    pub context: Option<AiContext>,
    pub user_prompt: String,
    pub assistant_message_id: String,
}

pub fn spawn_ai_turn(args: SpawnTurnArgs) {
    thread::spawn(move || {
        let session_id = args.session_snapshot.id.clone();
        let message_id = args.assistant_message_id.clone();

        emit_stream(
            &args.app,
            AiStreamEvent {
                session_id: session_id.clone(),
                message_id: message_id.clone(),
                kind: "status".to_owned(),
                text: Some(format!("Starting {}...", args.engine.name)),
                error: None,
                external_session_id: None,
            },
        );

        if !args.engine.available {
            let err = format!(
                "AI engine '{}' ({}) was not found on this machine. Open Engine Settings to configure its binary path.",
                args.engine.name, args.engine.command
            );
            finalize_session_message(
                &args.data_root,
                &session_id,
                &message_id,
                &err,
                "error",
                None,
            );
            emit_stream(
                &args.app,
                AiStreamEvent {
                    session_id,
                    message_id,
                    kind: "error".to_owned(),
                    text: None,
                    error: Some(err),
                    external_session_id: None,
                },
            );
            return;
        }

        // Layer-1 Context Gate
        let gate = evaluate_context_gate(&args.policy, args.context.clone());
        let page_snapshot = if !gate.blocked {
            gate.sanitized_context
                .as_ref()
                .filter(|c| c.attach_page)
                .and_then(|c| fetch_page_snapshot(&args.store, c))
        } else {
            None
        };

        // Build rolling transcript from prior turns (exclude the newly appended user + streaming assistant pair)
        let prior_count = args.session_snapshot.messages.len().saturating_sub(2);
        let rolling = format_rolling_transcript(
            &args.session_snapshot.messages[..prior_count],
            12,
            14_000,
        );

        // Layer-2 Real CLI Guard Wrapper
        let (db_path, att_path) = read_workspace_paths(&args.store);
        let before_version = read_data_version(&args.store);
        let real_aexus = resolve_aexus_bin();

        let guard = match CliGuardSession::create(&args.policy, real_aexus, db_path, att_path) {
            Ok(g) => g,
            Err(err) => {
                finalize_session_message(
                    &args.data_root,
                    &session_id,
                    &message_id,
                    &err,
                    "error",
                    None,
                );
                emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "error".to_owned(),
                        text: None,
                        error: Some(err),
                        external_session_id: None,
                    },
                );
                return;
            }
        };

        let has_native_resume = args
            .session_snapshot
            .external_session_id
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty())
            && matches!(
                args.engine.id.as_str(),
                "codex" | "claude-code" | "antigravity" | "pi" | "kilocode"
            );

        let full_prompt = build_full_prompt(
            &args.user_prompt,
            &args.policy,
            &gate,
            page_snapshot.as_deref(),
            rolling.as_deref(),
            &guard.shim_path.to_string_lossy(),
            has_native_resume,
        );

        let plan = build_cli_command(
            &args.engine,
            &full_prompt,
            args.session_snapshot.external_session_id.as_deref(),
            &session_id,
        );

        let mut cmd = Command::new(&plan.program);
        cmd.args(&plan.args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        if plan.stdin_prompt.is_some() {
            cmd.stdin(Stdio::piped());
        } else {
            cmd.stdin(Stdio::null());
        }
        for (k, v) in guard.build_env() {
            cmd.env(k, v);
        }

        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }

        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => {
                let err = format!("Failed to launch '{}' ({}): {e}", args.engine.name, plan.program);
                finalize_session_message(
                    &args.data_root,
                    &session_id,
                    &message_id,
                    &err,
                    "error",
                    None,
                );
                emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "error".to_owned(),
                        text: None,
                        error: Some(err),
                        external_session_id: None,
                    },
                );
                return;
            }
        };

        // Write prompt to stdin if required, then close stdin so the CLI proceeds immediately
        if let Some(ref stdin_text) = plan.stdin_prompt {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(stdin_text.as_bytes());
                let _ = stdin.flush();
            }
        }

        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        let child_arc = Arc::new(Mutex::new(Some(child)));
        let cancelled = Arc::new(AtomicBool::new(false));
        args.tracker
            .register(&session_id, child_arc.clone(), cancelled.clone());

        // Drain stderr on a helper thread so large stderr never deadlocks the pipe
        let stderr_handle = thread::spawn(move || {
            let mut buf = String::new();
            if let Some(mut err_pipe) = stderr {
                let _ = err_pipe.read_to_string(&mut buf);
            }
            buf
        });

        let mut parse_state = StreamParseState {
            external_session_id: plan
                .predefined_external_session_id
                .clone()
                .or_else(|| args.session_snapshot.external_session_id.clone()),
            ..Default::default()
        };

        if let Some(out_pipe) = stdout {
            let reader = BufReader::new(out_pipe);
            for line_res in reader.lines() {
                if cancelled.load(Ordering::SeqCst) {
                    break;
                }
                let Ok(line) = line_res else {
                    break;
                };
                match parse_stream_line(plan.stream_format, &line, &mut parse_state) {
                    ParsedLineAction::Delta(text) => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "delta".to_owned(),
                                text: Some(text),
                                error: None,
                                external_session_id: parse_state.external_session_id.clone(),
                            },
                        );
                    }
                    ParsedLineAction::Status(status_text) => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "status".to_owned(),
                                text: Some(status_text),
                                error: None,
                                external_session_id: parse_state.external_session_id.clone(),
                            },
                        );
                    }
                    ParsedLineAction::Error(err_text) => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "error".to_owned(),
                                text: None,
                                error: Some(err_text),
                                external_session_id: parse_state.external_session_id.clone(),
                            },
                        );
                    }
                    ParsedLineAction::None => {}
                }
            }
        }

        let exit_status = child_arc
            .lock()
            .ok()
            .and_then(|mut g| g.as_mut().and_then(|c| c.wait().ok()));
        let stderr_text = stderr_handle.join().unwrap_or_default();

        args.tracker.unregister(&session_id);

        // Keep guard alive until child has completely exited, then drop cleanly
        drop(guard);

        let was_cancelled = cancelled.load(Ordering::SeqCst);
        let final_content = parse_state.accumulated.trim_end().to_owned();

        // Notify frontend if the AI CLI mutated the underlying SQLite workspace
        if args.policy.allow_cli_write && args.policy.mode != PermissionMode::Readonly {
            let after_version = read_data_version(&args.store);
            if before_version.is_some() && after_version != before_version {
                events::changed(&args.app, "ai.session.sync", None);
            }
        }

        if was_cancelled {
            let content = if final_content.is_empty() {
                "*(已停止生成)*".to_owned()
            } else {
                final_content
            };
            finalize_session_message(
                &args.data_root,
                &session_id,
                &message_id,
                &content,
                "cancelled",
                parse_state.external_session_id.clone(),
            );
            emit_stream(
                &args.app,
                AiStreamEvent {
                    session_id,
                    message_id,
                    kind: "done".to_owned(),
                    text: Some(content),
                    error: None,
                    external_session_id: parse_state.external_session_id,
                },
            );
            return;
        }

        let succeeded = exit_status.is_some_and(|s| s.success());
        if !succeeded && final_content.is_empty() {
            let code_str = exit_status
                .and_then(|s| s.code())
                .map(|c| format!("exit code {c}"))
                .unwrap_or_else(|| "terminated".to_owned());
            let err_msg = parse_state
                .last_error
                .filter(|s| !s.trim().is_empty())
                .or_else(|| {
                    let trimmed = stderr_text.trim();
                    if trimmed.is_empty() {
                        None
                    } else {
                        Some(trimmed.chars().take(1200).collect())
                    }
                })
                .unwrap_or_else(|| format!("{} exited with {code_str}.", args.engine.name));

            finalize_session_message(
                &args.data_root,
                &session_id,
                &message_id,
                &err_msg,
                "error",
                parse_state.external_session_id.clone(),
            );
            emit_stream(
                &args.app,
                AiStreamEvent {
                    session_id,
                    message_id,
                    kind: "error".to_owned(),
                    text: None,
                    error: Some(err_msg),
                    external_session_id: parse_state.external_session_id,
                },
            );
            return;
        }

        let persisted_text = if final_content.is_empty() {
            let trimmed_err = stderr_text.trim();
            if !trimmed_err.is_empty() {
                trimmed_err.to_owned()
            } else {
                "(No output returned)".to_owned()
            }
        } else {
            final_content
        };

        finalize_session_message(
            &args.data_root,
            &session_id,
            &message_id,
            &persisted_text,
            "done",
            parse_state.external_session_id.clone(),
        );
        emit_stream(
            &args.app,
            AiStreamEvent {
                session_id,
                message_id,
                kind: "done".to_owned(),
                text: Some(persisted_text),
                error: None,
                external_session_id: parse_state.external_session_id,
            },
        );
    });
}

fn finalize_session_message(
    root: &PathBuf,
    session_id: &str,
    message_id: &str,
    content: &str,
    status: &str,
    external_session_id: Option<String>,
) {
    let Ok(mut session) = get_session(root, session_id) else {
        return;
    };
    if let Some(ext) = external_session_id.filter(|s| !s.trim().is_empty()) {
        session.external_session_id = Some(ext);
    }
    if let Some(msg) = session.messages.iter_mut().find(|m| m.id == message_id) {
        msg.content = content.to_owned();
        msg.status = Some(status.to_owned());
    } else {
        session.messages.push(AiMessage {
            id: message_id.to_owned(),
            role: "assistant".to_owned(),
            content: content.to_owned(),
            engine_id: Some(session.engine_id.clone()),
            context: None,
            status: Some(status.to_owned()),
            created_at: now_iso(),
        });
    }
    session.updated_at = now_iso();
    let _ = save_session(root, &session);
}
