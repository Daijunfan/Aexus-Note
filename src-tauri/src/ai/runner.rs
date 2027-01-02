use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Read, Write},
    path::PathBuf,
    process::{Child, Command, ExitStatus, Stdio},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex,
    },
    thread,
    time::Duration,
};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};
use uuid::Uuid;

use crate::{
    ai::{
        cli_guard::CliGuardSession,
        engines::{resolve_aexus_bin, resolve_context_window, AiEngineInfo},
        permissions::{
            evaluate_context_gate_with_store, ContextGateOutcome, PermissionMode,
            ResolvedPermissionPolicy,
        },
        sessions::{
            acquire_session_run_lock, format_rolling_transcript, format_rolling_transcript_with_count,
            mutate_session, now_iso, remove_active_run_marker, write_active_run_marker,
            AiContext, AiMessage, AiSessionDetail, AiSessionUsage, AiToolCallEntry,
            SessionRunLock, ROLLING_TRANSCRIPT_MAX_CHARS, ROLLING_TRANSCRIPT_MAX_TURNS,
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
    pub kind: String, // "delta" | "thinking" | "tool" | "status" | "done" | "cancelled" | "error"
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_input: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_status: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub external_session_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub usage: Option<AiSessionUsage>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiContextPreview {
    pub allowed: bool,
    pub blocked_reason: Option<String>,
    pub page_title: Option<String>,
    pub page_kind: Option<String>,
    pub page_content_preview: String,
    pub page_chars: usize,
    pub page_tokens: u64,
    pub selection_preview: String,
    pub selection_chars: usize,
    pub selection_tokens: u64,
    pub history_messages: usize,
    pub history_tokens: u64,
    pub total_estimated_tokens: u64,
    pub context_window: u64,
    pub reported_usage: Option<AiSessionUsage>,
}

#[derive(Clone)]
struct ActiveRun {
    run_id: u64,
    permission_profile_id: String,
    policy_rule_revision: u64,
    child: Arc<Mutex<Option<Child>>>,
    cancelled: Arc<AtomicBool>,
}

/// Generation-owned handle returned by `RunTracker::begin_run_with_profile` BEFORE spawning a worker.
#[derive(Clone)]
pub struct RunHandle {
    pub run_id: u64,
    pub child: Arc<Mutex<Option<Child>>>,
    pub cancelled: Arc<AtomicBool>,
}

#[derive(Default)]
pub struct RunTracker {
    next_run_id: AtomicU64,
    runs: Mutex<HashMap<String, ActiveRun>>,
}

impl RunTracker {
    /// Atomically allocate a monotonic `run_id`, cancel any superseded run for `session_id`,
    /// and register the new run (tagged with `permission_profile_id` and `policy_rule_revision`)
    /// BEFORE spawning its subprocess so pre-spawn cancel AND revision-aware profile cancellation
    /// always find it even if `sessions/` is unreadable.
    pub fn begin_run_with_profile(
        &self,
        session_id: &str,
        permission_profile_id: &str,
        policy_rule_revision: u64,
    ) -> RunHandle {
        let run_id = self.next_run_id.fetch_add(1, Ordering::SeqCst) + 1;
        let child = Arc::new(Mutex::new(None));
        let cancelled = Arc::new(AtomicBool::new(false));
        let new_entry = ActiveRun {
            run_id,
            permission_profile_id: permission_profile_id.to_owned(),
            policy_rule_revision,
            child: child.clone(),
            cancelled: cancelled.clone(),
        };
        let previous = self
            .runs
            .lock()
            .ok()
            .and_then(|mut map| map.insert(session_id.to_owned(), new_entry));
        if let Some(prev) = previous {
            prev.cancelled.store(true, Ordering::SeqCst);
            kill_child(&prev.child);
        }
        RunHandle {
            run_id,
            child,
            cancelled,
        }
    }

    #[cfg(test)]
    pub fn begin_run(&self, session_id: &str) -> RunHandle {
        self.begin_run_with_profile(session_id, "", 0)
    }

    /// Attach a spawned `Child` to a pre-registered `RunHandle`.
    /// If the run was already cancelled or superseded before spawn completed,
    /// immediately kills the entire process group and reaps `child`, returning `false`.
    pub fn attach_child(&self, handle: &RunHandle, mut child: Child) -> bool {
        if handle.cancelled.load(Ordering::SeqCst) {
            kill_child_process_group(&mut child);
            return false;
        }
        if let Ok(mut guard) = handle.child.lock() {
            if handle.cancelled.load(Ordering::SeqCst) {
                drop(guard);
                kill_child_process_group(&mut child);
                return false;
            }
            *guard = Some(child);
            return true;
        }
        kill_child_process_group(&mut child);
        false
    }

    /// Legacy test helper: register an already-spawned child under a fresh run_id.
    #[cfg(test)]
    pub fn register(
        &self,
        session_id: &str,
        child: Arc<Mutex<Option<Child>>>,
        cancelled: Arc<AtomicBool>,
    ) -> u64 {
        let run_id = self.next_run_id.fetch_add(1, Ordering::SeqCst) + 1;
        if let Ok(mut map) = self.runs.lock() {
            map.insert(
                session_id.to_owned(),
                ActiveRun {
                    run_id,
                    permission_profile_id: String::new(),
                    policy_rule_revision: 0,
                    child,
                    cancelled,
                },
            );
        }
        run_id
    }

    /// Only remove the active run entry if it still belongs to `run_id`
    /// (prevents an exiting older worker from unregistering a replacement run).
    pub fn unregister_if_matches(&self, session_id: &str, run_id: u64) {
        if let Ok(mut map) = self.runs.lock() {
            if map.get(session_id).is_some_and(|e| e.run_id == run_id) {
                map.remove(session_id);
            }
        }
    }

    /// Returns true if `run_id` is still the current owner for `session_id`.
    pub fn is_active_run(&self, session_id: &str, run_id: u64) -> bool {
        self.runs
            .lock()
            .ok()
            .and_then(|map| map.get(session_id).map(|e| e.run_id == run_id))
            .unwrap_or(false)
    }

    /// Returns true if any active run is currently registered for `session_id`.
    pub fn has_active_run(&self, session_id: &str) -> bool {
        self.runs
            .lock()
            .ok()
            .is_some_and(|map| map.contains_key(session_id))
    }

    /// Cancel and kill EVERY active run executing under `profile_id` with `policy_rule_revision < min_revision`
    /// directly from in-memory tracker state (works even when the `sessions/` directory on disk is unreadable,
    /// and never falsely cancels a brand-new run that already resolved `min_revision`!).
    pub fn cancel_runs_for_profile_below_revision(
        &self,
        profile_id: &str,
        min_revision: u64,
    ) -> usize {
        let target = profile_id.trim();
        if target.is_empty() {
            return 0;
        }
        let victims: Vec<ActiveRun> = self
            .runs
            .lock()
            .ok()
            .map(|mut map| {
                let keys: Vec<String> = map
                    .iter()
                    .filter(|(_, v)| {
                        v.permission_profile_id == target && v.policy_rule_revision < min_revision
                    })
                    .map(|(k, _)| k.clone())
                    .collect();
                keys.into_iter().filter_map(|k| map.remove(&k)).collect()
            })
            .unwrap_or_default();
        let count = victims.len();
        for active in victims {
            active.cancelled.store(true, Ordering::SeqCst);
            kill_child(&active.child);
        }
        count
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

/// RAII drop guard guaranteeing `unregister_if_matches`, kernel OS `flock` release,
/// and cross-process marker cleanup run on EVERY exit, error, or panic path.
pub struct RunLease {
    tracker: Arc<RunTracker>,
    data_root: PathBuf,
    session_id: String,
    run_id: u64,
    _session_lock: Option<SessionRunLock>,
}

impl RunLease {
    pub fn new(tracker: Arc<RunTracker>, data_root: PathBuf, session_id: String, run_id: u64) -> Self {
        let session_lock = acquire_session_run_lock(&data_root, &session_id).ok();
        write_active_run_marker(&data_root, &session_id, run_id);
        Self {
            tracker,
            data_root,
            session_id,
            run_id,
            _session_lock: session_lock,
        }
    }
}

impl Drop for RunLease {
    fn drop(&mut self) {
        self.tracker.unregister_if_matches(&self.session_id, self.run_id);
        remove_active_run_marker(&self.data_root, &self.session_id, self.run_id);
    }
}

/// Kill the spawned CLI and its entire Unix process group (all subshells / tool children) so
/// cancelling or retrying a turn NEVER leaves orphaned background processes behind.
fn kill_child_process_group(child: &mut Child) {
    #[cfg(unix)]
    {
        extern "C" {
            fn kill(pid: i32, sig: i32) -> i32;
        }
        let pid = child.id() as i32;
        if pid > 0 {
            unsafe {
                let _ = kill(-pid, 9); // SIGKILL to entire process group
            }
        }
    }
    let _ = child.kill();
    let _ = child.wait();
}

/// Take the `Child` out of `child_arc`, RELEASE the mutex immediately, and THEN kill & reap it
/// so no caller ever blocks waiting on `child.wait()` while holding a mutex.
fn kill_child(child_arc: &Arc<Mutex<Option<Child>>>) {
    let taken = child_arc.lock().ok().and_then(|mut guard| guard.take());
    if let Some(mut child) = taken {
        kill_child_process_group(&mut child);
    }
}

/// Wait for child exit WITHOUT holding the `child_arc` mutex across blocking I/O,
/// so `cancel()` can always acquire the mutex and take/kill the subprocess immediately.
fn wait_child_interruptibly(
    child_arc: &Arc<Mutex<Option<Child>>>,
    cancelled: &Arc<AtomicBool>,
) -> Option<ExitStatus> {
    loop {
        if cancelled.load(Ordering::SeqCst) {
            kill_child(child_arc);
            return None;
        }
        let poll = {
            let Ok(mut guard) = child_arc.lock() else {
                return None;
            };
            let Some(child) = guard.as_mut() else {
                return None;
            };
            let res = child.try_wait();
            if matches!(res, Ok(Some(_))) {
                // Take the reaped Child out under the SAME lock to eliminate any
                // double-lock race where another thread could signal a reaped PID.
                let _ = guard.take();
            }
            res
        };
        match poll {
            Ok(Some(status)) => return Some(status),
            Ok(None) => thread::sleep(Duration::from_millis(15)),
            Err(_) => return None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StreamFormat {
    CodexJsonl,
    ClaudeStreamJson,
    AgyStreamJson,
    PiJson,
    KiloJson,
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

fn clean_model_arg(model: Option<&str>) -> Option<&str> {
    let trimmed = model
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("default"))?;
    // Prevent CLI flag injection or malformed args via custom model IDs.
    if trimmed.starts_with('-')
        || trimmed.chars().any(|c| c.is_whitespace() || c.is_control())
    {
        return None;
    }
    Some(trimmed)
}

fn clean_effort_arg(effort: Option<&str>) -> Option<String> {
    let raw = effort.map(str::trim).filter(|s| !s.is_empty())?;
    let sanitized: String = raw
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
        .collect();
    if sanitized.is_empty() {
        None
    } else {
        Some(sanitized.to_ascii_lowercase())
    }
}

fn clamp_agy_effort_for_model(base_model: Option<&str>, effort: &str) -> String {
    let lower_eff = effort.trim().to_ascii_lowercase();
    let max_is_high_only = base_model.is_some_and(|m| {
        let low = m.to_ascii_lowercase();
        low.contains("carbon") || low.starts_with("claude-")
    });
    match lower_eff.as_str() {
        "max" => {
            if max_is_high_only {
                "high".to_owned()
            } else {
                "xhigh".to_owned()
            }
        }
        "xhigh" if max_is_high_only => "high".to_owned(),
        "minimal" => "low".to_owned(),
        "off" => "none".to_owned(),
        _ => lower_eff,
    }
}

/// Resolve `(model, effort)` flags for `agy` so `--model` and `--effort` NEVER conflict:
/// - `orchestrator` models reject `--effort` -> drop `--effort`.
/// - Effort-suffixed models (e.g. `gemini-4-neon-high`) conflict with a different `--effort` ->
///   strip suffix when explicit effort is provided, and clamp unsupported levels (`max`, or `xhigh` on carbon/claude).
pub(crate) fn resolve_agy_model_and_effort(
    model: Option<&str>,
    effort: Option<&str>,
) -> (Option<String>, Option<String>) {
    let Some(m) = model else {
        return (
            None,
            effort.map(|e| clamp_agy_effort_for_model(None, e)),
        );
    };
    let lower_m = m.to_ascii_lowercase();
    if lower_m.contains("orchestrator") {
        return (Some(m.to_owned()), None);
    }

    let stripped_base = ["-xhigh", "-medium", "-high", "-low", "-max", "-none"]
        .iter()
        .find_map(|suffix| m.strip_suffix(suffix).filter(|b| !b.is_empty()));

    match (stripped_base, effort) {
        (Some(base), Some(eff)) => (
            Some(base.to_owned()),
            Some(clamp_agy_effort_for_model(Some(base), eff)),
        ),
        (Some(_), None) => (Some(m.to_owned()), None),
        (None, Some(eff)) => (
            Some(m.to_owned()),
            Some(clamp_agy_effort_for_model(Some(m), eff)),
        ),
        (None, None) => (Some(m.to_owned()), None),
    }
}

/// Construct the exact CLI command & flags for each supported engine.
/// Flags are verified against real installed macOS CLIs (`codex`, `claude`, `agy`, `pi`, `kilocode`/`kilo`).
#[cfg(test)]
pub fn build_cli_command(
    engine: &AiEngineInfo,
    prompt: &str,
    external_session_id: Option<&str>,
    aexus_session_id: &str,
    model: Option<&str>,
    effort: Option<&str>,
) -> CliCommandPlan {
    build_cli_command_with_policy(
        engine,
        prompt,
        external_session_id,
        aexus_session_id,
        model,
        effort,
        false,
    )
}

/// Policy-aware CLI command builder: tightens external CLI tool/sandbox flags when `read_only_cli` is true
/// (e.g. `codex exec --sandbox read-only`, `claude --disallowedTools Edit,Write,NotebookEdit`, `pi --tools read,grep,find,ls`).
pub fn build_cli_command_with_policy(
    engine: &AiEngineInfo,
    prompt: &str,
    external_session_id: Option<&str>,
    aexus_session_id: &str,
    model: Option<&str>,
    effort: Option<&str>,
    read_only_cli: bool,
) -> CliCommandPlan {
    let program = engine
        .resolved_path
        .clone()
        .unwrap_or_else(|| engine.command.clone());
    let extra = engine.extra_args.clone().unwrap_or_default();
    let model_opt = clean_model_arg(model);
    let effort_opt = clean_effort_arg(effort);

    match engine.id.as_str() {
        "codex" => {
            let mut args = vec!["exec".to_owned()];
            // CRITICAL: `codex exec resume` does not accept `--sandbox read-only`.
            // When `read_only_cli` is true, ALWAYS run a fresh `codex exec --sandbox read-only`
            // (with compliant rolling transcript) on EVERY turn — never drop sandbox on Turn 2+!
            if !read_only_cli {
                if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                    // `codex exec resume [OPTIONS] [SESSION_ID] [PROMPT]`
                    args.push("resume".to_owned());
                    args.push("--dangerously-bypass-approvals-and-sandbox".to_owned());
                    args.push("--skip-git-repo-check".to_owned());
                    args.push("--json".to_owned());
                    if let Some(m) = model_opt {
                        args.push("-m".to_owned());
                        args.push(m.to_owned());
                    }
                    if let Some(ref eff) = effort_opt {
                        args.push("-c".to_owned());
                        args.push(format!("model_reasoning_effort=\"{eff}\""));
                    }
                    args.extend(extra);
                    args.push(ext_id.to_owned());
                    args.push("-".to_owned());
                    return CliCommandPlan {
                        program,
                        args,
                        stdin_prompt: Some(prompt.to_owned()),
                        stream_format: StreamFormat::CodexJsonl,
                        predefined_external_session_id: None,
                    };
                }
            }
            if read_only_cli {
                args.push("--sandbox".to_owned());
                args.push("read-only".to_owned());
            } else {
                args.push("--dangerously-bypass-approvals-and-sandbox".to_owned());
            }
            args.push("--skip-git-repo-check".to_owned());
            args.push("--color".to_owned());
            args.push("never".to_owned());
            args.push("--json".to_owned());
            if let Some(m) = model_opt {
                args.push("-m".to_owned());
                args.push(m.to_owned());
            }
            if let Some(ref eff) = effort_opt {
                args.push("-c".to_owned());
                args.push(format!("model_reasoning_effort=\"{eff}\""));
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
            if read_only_cli {
                args.push("--disallowedTools".to_owned());
                args.push("Edit,Write,NotebookEdit".to_owned());
            }
            if let Some(m) = model_opt {
                args.push("--model".to_owned());
                args.push(m.to_owned());
            }
            if let Some(ref eff) = effort_opt {
                args.push("--effort".to_owned());
                args.push(eff.clone());
            }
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
            // CRITICAL: `agy`'s `-p`/`--print` takes a string value (`--print=<prompt>`),
            // NOT a boolean flag! Always attach prompt to `--print=<prompt>` AFTER options.
            // Also normalize `(model, effort)` so suffixed models & orchestrator never conflict with `--effort`.
            let (agy_model, agy_effort) =
                resolve_agy_model_and_effort(model_opt, effort_opt.as_deref());
            let mut args = if read_only_cli {
                vec![
                    "--mode".to_owned(),
                    "plan".to_owned(),
                    "--sandbox".to_owned(),
                    "--output-format".to_owned(),
                    "stream-json".to_owned(),
                ]
            } else {
                vec![
                    "--dangerously-skip-permissions".to_owned(),
                    "--output-format".to_owned(),
                    "stream-json".to_owned(),
                ]
            };
            if let Some(m) = agy_model {
                args.push("--model".to_owned());
                args.push(m);
            }
            if let Some(eff) = agy_effort {
                args.push("--effort".to_owned());
                args.push(eff);
            }
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("--resume".to_owned());
                args.push(ext_id.to_owned());
            }
            args.extend(extra);
            args.push(format!("--print={prompt}"));
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::AgyStreamJson,
                predefined_external_session_id: None,
            }
        }
        "pi" => {
            // CRITICAL: NEVER fall back to fixed `aexus_session_id`! When `external_session_id`
            // is absent (first run OR cleared after a permission boundary change), mint a fresh UUID
            // so Pi CANNOT resume a pre-tightening native session on disk.
            let _ = aexus_session_id;
            let sid = external_session_id
                .filter(|s| !s.trim().is_empty())
                .map(str::to_owned)
                .unwrap_or_else(|| Uuid::new_v4().to_string());
            let mut args = vec![
                "--mode".to_owned(),
                "json".to_owned(),
                "--approve".to_owned(),
            ];
            if read_only_cli {
                args.push("--tools".to_owned());
                args.push("read,grep,find,ls".to_owned());
            }
            if let Some(m) = model_opt {
                args.push("--model".to_owned());
                args.push(m.to_owned());
            }
            if let Some(ref eff) = effort_opt {
                args.push("--thinking".to_owned());
                args.push(eff.clone());
            }
            args.push("--session-id".to_owned());
            args.push(sid.clone());
            args.push("-p".to_owned());
            args.extend(extra);
            args.push("--".to_owned());
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::PiJson,
                predefined_external_session_id: Some(sid),
            }
        }
        "kilocode" => {
            let mut args = vec![
                "run".to_owned(),
                "--auto".to_owned(),
                "--format".to_owned(),
                "json".to_owned(),
            ];
            if let Some(m) = model_opt {
                args.push("--model".to_owned());
                args.push(m.to_owned());
            }
            if let Some(ref eff) = effort_opt {
                args.push("--variant".to_owned());
                args.push(eff.clone());
            }
            if let Some(ext_id) = external_session_id.filter(|s| !s.trim().is_empty()) {
                args.push("--session".to_owned());
                args.push(ext_id.to_owned());
            }
            args.extend(extra);
            args.push("--".to_owned());
            args.push(prompt.to_owned());
            CliCommandPlan {
                program,
                args,
                stdin_prompt: None,
                stream_format: StreamFormat::KiloJson,
                predefined_external_session_id: None,
            }
        }
        "cline" => {
            let mut args = vec!["-y".to_owned()];
            if let Some(m) = model_opt {
                args.push("--model".to_owned());
                args.push(m.to_owned());
            }
            args.extend(extra);
            args.push("--".to_owned());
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
            if let Some(m) = model_opt {
                args.push("--model".to_owned());
                args.push(m.to_owned());
            }
            if let Some(ref eff) = effort_opt {
                args.push("--effort".to_owned());
                args.push(eff.clone());
            }
            args.extend(extra);
            args.push("--".to_owned());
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
            // Custom engine: substitute `{prompt}`, `{model}`, `{effort}` placeholders if present in extraArgs,
            // otherwise pass `--` + prompt as the final argument to prevent leading `-` flag injection.
            let mut args = Vec::new();
            let mut substituted = false;
            for item in extra {
                let mut replaced = item;
                if replaced.contains("{model}") {
                    replaced = replaced.replace("{model}", model_opt.unwrap_or(""));
                }
                if replaced.contains("{effort}") {
                    replaced = replaced.replace("{effort}", effort_opt.as_deref().unwrap_or(""));
                }
                if replaced.contains("{prompt}") {
                    replaced = replaced.replace("{prompt}", prompt);
                    substituted = true;
                }
                if !replaced.is_empty() {
                    args.push(replaced);
                }
            }
            if !substituted {
                args.push("--".to_owned());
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
    pub thinking: String,
    pub tool_calls: Vec<AiToolCallEntry>,
    pub active_tool_id: Option<String>,
    pub active_tool_name: Option<String>,
    pub active_tool_input_json: String,
    pub need_paragraph_break: bool,
    pub last_error: Option<String>,
    pub usage: Option<AiSessionUsage>,
    pub has_step_usage: bool,
    pub context_window_hint: u64,
}

impl StreamParseState {
    pub fn record_tool_start(&mut self, id: &str, name: &str, input: Option<String>) {
        if let Some(existing) = self.tool_calls.iter_mut().find(|t| t.id == id) {
            existing.name = name.to_owned();
            if input.is_some() {
                existing.input = input;
            }
            existing.status = "running".to_owned();
        } else {
            self.tool_calls.push(AiToolCallEntry {
                id: id.to_owned(),
                name: name.to_owned(),
                input,
                status: "running".to_owned(),
            });
        }
    }

    pub fn record_tool_update(
        &mut self,
        id: &str,
        name: Option<&str>,
        input: Option<String>,
        status: &str,
    ) {
        if let Some(existing) = self.tool_calls.iter_mut().find(|t| t.id == id) {
            if let Some(n) = name {
                existing.name = n.to_owned();
            }
            if input.is_some() {
                existing.input = input;
            }
            existing.status = status.to_owned();
        } else if let Some(n) = name {
            self.tool_calls.push(AiToolCallEntry {
                id: id.to_owned(),
                name: n.to_owned(),
                input,
                status: status.to_owned(),
            });
        }
    }

    pub fn finalize_open_tools(&mut self, failed: bool) {
        for tool in &mut self.tool_calls {
            if tool.status == "running" {
                tool.status = if failed { "error".to_owned() } else { "done".to_owned() };
            }
        }
    }
}

fn summarize_tool_input_json(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let val = serde_json::from_str::<Value>(trimmed).ok()?;
    let obj = val.as_object()?;
    for key in ["command", "cmd", "file_path", "path", "pattern", "query", "url", "description"] {
        if let Some(s) = obj.get(key).and_then(Value::as_str).map(str::trim).filter(|s| !s.is_empty()) {
            let compact: String = s.split_whitespace().collect::<Vec<_>>().join(" ");
            let truncated: String = compact.chars().take(120).collect();
            return Some(if compact.chars().count() > 120 {
                format!("{truncated}…")
            } else {
                truncated
            });
        }
    }
    None
}

#[derive(Debug, PartialEq, Eq)]
pub enum ParsedLineAction {
    Delta(String),
    Thinking(String),
    ToolStart {
        id: String,
        name: String,
        input: Option<String>,
    },
    ToolUpdate {
        id: String,
        name: Option<String>,
        input: Option<String>,
        status: String,
    },
    Status(String),
    Error(String),
    Batch(Vec<ParsedLineAction>),
    None,
}

const MAX_STDOUT_LINE_BYTES: usize = 2 * 1024 * 1024;
const MAX_STDERR_BYTES: usize = 512 * 1024;

/// Read a single newline-delimited line from a byte stream using `read_until(b'\n')` + `from_utf8_lossy`
/// so arbitrary non-UTF-8 bytes NEVER abort the stream. Caps retained memory per line at `max_bytes`
/// while draining any overflow up to the next `\n` (or EOF).
pub(crate) fn read_line_lossy_bounded<R: BufRead>(
    reader: &mut R,
    buf: &mut Vec<u8>,
    max_bytes: usize,
) -> std::io::Result<Option<String>> {
    buf.clear();
    let mut total_read = 0usize;
    loop {
        let available = match reader.fill_buf() {
            Ok(slice) => slice,
            Err(err) if err.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(err) => return Err(err),
        };
        if available.is_empty() {
            if total_read == 0 {
                return Ok(None);
            }
            break;
        }
        let (consume, found_newline) = match available.iter().position(|&b| b == b'\n') {
            Some(idx) => (idx + 1, true),
            None => (available.len(), false),
        };
        if buf.len() < max_bytes {
            let remaining = max_bytes - buf.len();
            let take = consume.min(remaining);
            buf.extend_from_slice(&available[..take]);
        }
        reader.consume(consume);
        total_read += consume;
        if found_newline {
            break;
        }
    }
    while buf.last().is_some_and(|&b| b == b'\n' || b == b'\r') {
        buf.pop();
    }
    Ok(Some(String::from_utf8_lossy(buf).into_owned()))
}

fn json_u64(val: &Value, keys: &[&str]) -> u64 {
    for k in keys {
        if let Some(n) = val.get(*k).and_then(Value::as_u64) {
            return n;
        }
    }
    0
}

fn parse_usage_object(
    obj: &Value,
    fallback_ctx_window: u64,
    explicit_ctx_window: Option<u64>,
) -> Option<AiSessionUsage> {
    if !obj.is_object() {
        return None;
    }
    let input_tokens = json_u64(obj, &["input_tokens", "inputTokens", "input"]);
    let output_tokens = json_u64(obj, &["output_tokens", "outputTokens", "output"]);
    let cache_read_tokens = json_u64(
        obj,
        &[
            "cache_read_input_tokens",
            "cacheReadInputTokens",
            "cache_read_tokens",
            "cached_input_tokens",
            "cacheRead",
        ],
    );
    let cache_write_tokens = json_u64(
        obj,
        &[
            "cache_creation_input_tokens",
            "cacheCreationInputTokens",
            "cache_write_input_tokens",
            "cache_write_tokens",
            "cacheWrite",
        ],
    );
    let reported_total = json_u64(obj, &["total_tokens", "totalTokens", "total"]);
    // OpenAI/Codex reports `cached_input_tokens` as a SUBSET of `input_tokens`,
    // whereas Anthropic/Claude reports `cache_read_input_tokens` & `cache_creation_input_tokens`
    // as ADDITIVE to `input_tokens`. Only add cache tokens for additive schemas.
    let has_openai_subset_cache = obj.get("cached_input_tokens").is_some();
    let computed_total = if has_openai_subset_cache {
        input_tokens.saturating_add(output_tokens)
    } else {
        input_tokens
            .saturating_add(output_tokens)
            .saturating_add(cache_read_tokens)
            .saturating_add(cache_write_tokens)
    };
    let total_tokens = if reported_total > 0 {
        reported_total
    } else {
        computed_total
    };
    if input_tokens == 0
        && output_tokens == 0
        && cache_read_tokens == 0
        && cache_write_tokens == 0
        && total_tokens == 0
    {
        return None;
    }
    let ctx_win = explicit_ctx_window
        .filter(|&w| w > 0)
        .or_else(|| obj.get("contextWindow").or_else(|| obj.get("context_window")).and_then(Value::as_u64).filter(|&w| w > 0))
        .unwrap_or(fallback_ctx_window);

    Some(AiSessionUsage {
        input_tokens,
        output_tokens,
        cache_read_tokens,
        cache_write_tokens,
        total_tokens,
        context_window: ctx_win,
        estimated: false,
        model: None,
    })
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
        // Fallback: non-JSON stdout noise line is surfaced as text delta,
        // but MUST NOT set `emitted_any_delta = true` so subsequent structured
        // `assistant` / `result` payloads are never suppressed by startup warnings.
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
                        let item_id = item
                            .get("id")
                            .and_then(Value::as_str)
                            .unwrap_or("codex-cmd")
                            .to_owned();
                        if matches!(
                            itype,
                            "command_execution" | "file_change" | "mcp_tool_call" | "web_search"
                        ) {
                            let (tool_name, summary) = match itype {
                                "command_execution" => (
                                    "Shell",
                                    item.get("command")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                "file_change" => (
                                    "FileChange",
                                    item.get("path")
                                        .or_else(|| item.get("file_path"))
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                "mcp_tool_call" => (
                                    item.get("tool")
                                        .or_else(|| item.get("name"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("MCP"),
                                    item.get("server")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                _ => (
                                    "WebSearch",
                                    item.get("query")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                            };
                            state.record_tool_start(&item_id, tool_name, summary.clone());
                            state.need_paragraph_break = true;
                            return ParsedLineAction::ToolStart {
                                id: item_id,
                                name: tool_name.to_owned(),
                                input: summary,
                            };
                        }
                    }
                    ParsedLineAction::None
                }
                "item.completed" => {
                    if let Some(item) = val.get("item") {
                        let itype = item.get("type").and_then(Value::as_str).unwrap_or("");
                        let item_id = item
                            .get("id")
                            .and_then(Value::as_str)
                            .unwrap_or("codex-cmd")
                            .to_owned();
                        if itype == "reasoning" {
                            if let Some(text) = item.get("text").and_then(Value::as_str).filter(|s| !s.is_empty()) {
                                let chunk = if state.thinking.is_empty() {
                                    text.to_owned()
                                } else {
                                    format!("\n{text}")
                                };
                                state.thinking.push_str(&chunk);
                                return ParsedLineAction::Thinking(chunk);
                            }
                        } else if matches!(
                            itype,
                            "command_execution" | "file_change" | "mcp_tool_call" | "web_search"
                        ) {
                            let (tool_name, summary) = match itype {
                                "command_execution" => (
                                    "Shell",
                                    item.get("command")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                "file_change" => (
                                    "FileChange",
                                    item.get("path")
                                        .or_else(|| item.get("file_path"))
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                "mcp_tool_call" => (
                                    item.get("tool")
                                        .or_else(|| item.get("name"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("MCP"),
                                    item.get("server")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                                _ => (
                                    "WebSearch",
                                    item.get("query")
                                        .and_then(Value::as_str)
                                        .map(|s| s.chars().take(120).collect::<String>()),
                                ),
                            };
                            let failed = item
                                .get("exit_code")
                                .and_then(Value::as_i64)
                                .is_some_and(|c| c != 0)
                                || item
                                    .get("status")
                                    .and_then(Value::as_str)
                                    .is_some_and(|s| matches!(s, "failed" | "error"));
                            let status = if failed { "error" } else { "done" }.to_owned();
                            state.record_tool_update(&item_id, Some(tool_name), summary.clone(), &status);
                            return ParsedLineAction::ToolUpdate {
                                id: item_id,
                                name: Some(tool_name.to_owned()),
                                input: summary,
                                status,
                            };
                        } else if itype == "agent_message" || itype == "message" {
                            if let Some(text) = item.get("text").and_then(Value::as_str) {
                                if !text.is_empty() {
                                    // Clear any transient reconnect error once Codex recovers and produces assistant output.
                                    state.last_error = None;
                                    let chunk = if state.accumulated.is_empty() {
                                        text.to_owned()
                                    } else {
                                        format!("\n\n{text}")
                                    };
                                    state.emitted_any_delta = true;
                                    state.need_paragraph_break = false;
                                    state.accumulated.push_str(&chunk);
                                    return ParsedLineAction::Delta(chunk);
                                }
                            }
                        }
                    }
                    ParsedLineAction::None
                }
                "turn.completed" => {
                    // Turn completed cleanly — clear any stale transient error from earlier retries.
                    state.last_error = None;
                    if let Some(usage_val) = val.get("usage") {
                        if let Some(u) = parse_usage_object(usage_val, state.context_window_hint, None) {
                            state.usage = Some(u);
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
                "system" => {
                    let subtype = val.get("subtype").and_then(Value::as_str).unwrap_or("");
                    if subtype == "init" {
                        ParsedLineAction::Status("Claude Code connected".to_owned())
                    } else {
                        ParsedLineAction::None
                    }
                }
                "stream_event" => {
                    // Capture incremental usage from message_start or message_delta
                    if let Some(u_obj) = val
                        .pointer("/event/usage")
                        .or_else(|| val.pointer("/event/message/usage"))
                    {
                        if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                            state.usage = Some(u);
                        }
                    }
                    let ev_type = val
                        .pointer("/event/type")
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    match ev_type {
                        "content_block_start" => {
                            let cb_type = val
                                .pointer("/event/content_block/type")
                                .and_then(Value::as_str)
                                .unwrap_or("");
                            if cb_type == "tool_use" {
                                let tool_id = val
                                    .pointer("/event/content_block/id")
                                    .and_then(Value::as_str)
                                    .map(str::to_owned)
                                    .unwrap_or_else(|| format!("tool-{}", state.tool_calls.len() + 1));
                                let tool_name = val
                                    .pointer("/event/content_block/name")
                                    .and_then(Value::as_str)
                                    .unwrap_or("Tool")
                                    .to_owned();
                                state.active_tool_id = Some(tool_id.clone());
                                state.active_tool_name = Some(tool_name.clone());
                                state.active_tool_input_json.clear();
                                state.need_paragraph_break = true;
                                state.record_tool_start(&tool_id, &tool_name, None);
                                return ParsedLineAction::ToolStart {
                                    id: tool_id,
                                    name: tool_name,
                                    input: None,
                                };
                            }
                        }
                        "content_block_delta" => {
                            if let Some(thinking) = val
                                .pointer("/event/delta/thinking")
                                .and_then(Value::as_str)
                            {
                                if !thinking.is_empty() {
                                    state.thinking.push_str(thinking);
                                    return ParsedLineAction::Thinking(thinking.to_owned());
                                }
                            }
                            if let Some(partial) = val
                                .pointer("/event/delta/partial_json")
                                .and_then(Value::as_str)
                            {
                                if state.active_tool_id.is_some()
                                    && state.active_tool_input_json.len() < 4096
                                {
                                    state.active_tool_input_json.push_str(partial);
                                }
                                return ParsedLineAction::None;
                            }
                            if let Some(text) = val
                                .pointer("/event/delta/text")
                                .and_then(Value::as_str)
                            {
                                if !text.is_empty() {
                                    let chunk = if state.need_paragraph_break
                                        && !state.accumulated.is_empty()
                                        && !state.accumulated.ends_with('\n')
                                    {
                                        format!("\n\n{text}")
                                    } else {
                                        text.to_owned()
                                    };
                                    state.need_paragraph_break = false;
                                    state.emitted_any_delta = true;
                                    state.accumulated.push_str(&chunk);
                                    return ParsedLineAction::Delta(chunk);
                                }
                            }
                        }
                        "content_block_stop" => {
                            if let Some(tool_id) = state.active_tool_id.take() {
                                let tool_name = state.active_tool_name.take();
                                let summary = summarize_tool_input_json(&state.active_tool_input_json);
                                state.active_tool_input_json.clear();
                                if summary.is_some() {
                                    state.record_tool_update(
                                        &tool_id,
                                        tool_name.as_deref(),
                                        summary.clone(),
                                        "running",
                                    );
                                    return ParsedLineAction::ToolUpdate {
                                        id: tool_id,
                                        name: tool_name,
                                        input: summary,
                                        status: "running".to_owned(),
                                    };
                                }
                            }
                        }
                        _ => {
                            // Backwards-compatible fallback when event.type is omitted in synthetic tests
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
                        }
                    }
                    ParsedLineAction::None
                }
                "user" => {
                    // Claude Code emits `type: "user"` carrying one or more `tool_result` blocks when tools finish.
                    let mut updates = Vec::new();
                    if let Some(blocks) = val.pointer("/message/content").and_then(Value::as_array) {
                        for b in blocks {
                            if b.get("type").and_then(Value::as_str) == Some("tool_result") {
                                if let Some(tid) = b.get("tool_use_id").and_then(Value::as_str) {
                                    let is_err = b.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                                    let status = if is_err { "error" } else { "done" }.to_owned();
                                    state.record_tool_update(tid, None, None, &status);
                                    updates.push(ParsedLineAction::ToolUpdate {
                                        id: tid.to_owned(),
                                        name: None,
                                        input: None,
                                        status,
                                    });
                                }
                            }
                        }
                    }
                    match updates.len() {
                        0 => ParsedLineAction::None,
                        1 => updates.into_iter().next().unwrap(),
                        _ => ParsedLineAction::Batch(updates),
                    }
                }
                "assistant" => {
                    if let Some(u_obj) = val.pointer("/message/usage") {
                        if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                            state.usage = Some(u);
                        }
                    }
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
                    // Extract exact contextWindow & usage from modelUsage (selecting the primary model
                    // entry with the largest token footprint rather than lexicographically first).
                    let mut parsed_from_model_usage = false;
                    if let Some(mu_map) = val.get("modelUsage").and_then(Value::as_object) {
                        let best = mu_map
                            .iter()
                            .filter_map(|(model_key, entry)| {
                                let ctx_win = entry
                                    .get("contextWindow")
                                    .and_then(Value::as_u64)
                                    .filter(|&w| w > 0);
                                parse_usage_object(entry, state.context_window_hint, ctx_win).map(
                                    |mut u| {
                                        if u.model.is_none() && !model_key.trim().is_empty() {
                                            u.model = Some(model_key.clone());
                                        }
                                        u
                                    },
                                )
                            })
                            .max_by_key(|u| u.total_tokens);
                        if let Some(u) = best {
                            state.usage = Some(u);
                            parsed_from_model_usage = true;
                        }
                    }
                    if !parsed_from_model_usage {
                        if let Some(u_obj) = val.get("usage") {
                            if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                                state.usage = Some(u);
                            }
                        }
                    }

                    let is_err = val.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                    if is_err {
                        let err_msg = val
                            .get("result")
                            .and_then(Value::as_str)
                            .filter(|s| !s.trim().is_empty())
                            .map(str::to_owned)
                            .or_else(|| {
                                val.get("errors").and_then(Value::as_array).and_then(|arr| {
                                    let joined: Vec<&str> = arr
                                        .iter()
                                        .filter_map(|e| {
                                            e.as_str().or_else(|| e.get("message").and_then(Value::as_str))
                                        })
                                        .collect();
                                    (!joined.is_empty()).then(|| joined.join("; "))
                                })
                            })
                            .unwrap_or_else(|| "Claude Code execution failed".to_owned());
                        state.last_error = Some(err_msg.clone());
                        return ParsedLineAction::Error(err_msg);
                    }
                    if let Some(res_text) = val.get("result").and_then(Value::as_str) {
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
                .or_else(|| val.pointer("/step_update/conversation_id"))
                .or_else(|| val.pointer("/result/conversation_id"))
                .or_else(|| val.get("session_id"))
                .or_else(|| val.get("conversationId"))
                .and_then(Value::as_str)
            {
                state.external_session_id = Some(sid.to_owned());
            }

            let event_name = val.get("event").and_then(Value::as_str).unwrap_or("");
            match event_name {
                "init" => {
                    return ParsedLineAction::Status("Antigravity connected".to_owned());
                }
                "step_update" => {
                    if let Some(su) = val.get("step_update") {
                        if let Some(u_obj) = su.get("usage") {
                            if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                                state.usage = Some(u);
                                state.has_step_usage = true;
                            }
                        }
                        if let Some(err) = su
                            .get("error")
                            .and_then(|e| {
                                e.as_str()
                                    .or_else(|| e.get("message").and_then(Value::as_str))
                            })
                            .filter(|s| !s.trim().is_empty())
                        {
                            state.last_error = Some(err.to_owned());
                            return ParsedLineAction::Error(err.to_owned());
                        }
                        if let Some(thought) = su
                            .get("thought_delta")
                            .or_else(|| su.get("thinking_delta"))
                            .and_then(Value::as_str)
                        {
                            if !thought.is_empty() {
                                state.thinking.push_str(thought);
                                return ParsedLineAction::Thinking(thought.to_owned());
                            }
                        }
                        if let Some(delta) = su.get("text_delta").and_then(Value::as_str) {
                            if !delta.is_empty() {
                                state.emitted_any_delta = true;
                                state.accumulated.push_str(delta);
                                return ParsedLineAction::Delta(delta.to_owned());
                            }
                        }
                        let step_type = su.get("step_type").and_then(Value::as_str).unwrap_or("");
                        if !step_type.is_empty()
                            && !matches!(step_type, "user_input" | "agent_response" | "system_message")
                        {
                            if let Some(tool) = su
                                .get("tool_name")
                                .or_else(|| su.get("name"))
                                .and_then(Value::as_str)
                            {
                                let tid = su
                                    .get("step_id")
                                    .or_else(|| su.get("id"))
                                    .and_then(Value::as_str)
                                    .map(str::to_owned)
                                    .unwrap_or_else(|| format!("agy-{}", state.tool_calls.len() + 1));
                                let status_str = su
                                    .get("status")
                                    .and_then(Value::as_str)
                                    .unwrap_or("")
                                    .to_ascii_lowercase();
                                if matches!(status_str.as_str(), "done" | "completed" | "success") {
                                    state.record_tool_update(&tid, Some(tool), None, "done");
                                    return ParsedLineAction::ToolUpdate {
                                        id: tid,
                                        name: Some(tool.to_owned()),
                                        input: None,
                                        status: "done".to_owned(),
                                    };
                                }
                                if matches!(status_str.as_str(), "error" | "failed" | "cancelled" | "canceled")
                                    || su.get("is_error").and_then(Value::as_bool) == Some(true)
                                {
                                    state.record_tool_update(&tid, Some(tool), None, "error");
                                    return ParsedLineAction::ToolUpdate {
                                        id: tid,
                                        name: Some(tool.to_owned()),
                                        input: None,
                                        status: "error".to_owned(),
                                    };
                                }
                                state.record_tool_start(&tid, tool, None);
                                return ParsedLineAction::ToolStart {
                                    id: tid,
                                    name: tool.to_owned(),
                                    input: None,
                                };
                            }
                        }
                    }
                    return ParsedLineAction::None;
                }
                "result" => {
                    if let Some(res_obj) = val.get("result").filter(|r| r.is_object()) {
                        // Prefer per-step context usage if already recorded (result.usage sums across turns),
                        // otherwise fall back to result.usage.
                        if !state.has_step_usage {
                            if let Some(u_obj) = res_obj.get("usage") {
                                if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                                    state.usage = Some(u);
                                }
                            }
                        }
                        let status = res_obj.get("status").and_then(Value::as_str).unwrap_or("");
                        if let Some(err) = res_obj
                            .get("error")
                            .and_then(Value::as_str)
                            .filter(|s| !s.trim().is_empty())
                        {
                            state.last_error = Some(err.to_owned());
                            return ParsedLineAction::Error(err.to_owned());
                        }
                        if status.eq_ignore_ascii_case("error") || status.eq_ignore_ascii_case("failed") {
                            let msg = res_obj
                                .get("response")
                                .or_else(|| res_obj.get("message"))
                                .and_then(Value::as_str)
                                .unwrap_or("Antigravity execution failed")
                                .to_owned();
                            state.last_error = Some(msg.clone());
                            return ParsedLineAction::Error(msg);
                        }
                        if let Some(response) = res_obj.get("response").and_then(Value::as_str) {
                            if !state.emitted_any_delta && !response.is_empty() {
                                state.emitted_any_delta = true;
                                state.accumulated.push_str(response);
                                return ParsedLineAction::Delta(response.to_owned());
                            }
                        }
                        return ParsedLineAction::None;
                    }
                }
                _ => {}
            }

            // Legacy / generic Agy stream-json fallback fields
            if let Some(err) = val.get("error").and_then(Value::as_str) {
                state.last_error = Some(err.to_owned());
                return ParsedLineAction::Error(err.to_owned());
            }
            if let Some(u_obj) = val.get("usage") {
                if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                    state.usage = Some(u);
                }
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
        StreamFormat::PiJson => {
            let event_type = val.get("type").and_then(Value::as_str).unwrap_or("");
            match event_type {
                "session" => {
                    if let Some(sid) = val.get("id").and_then(Value::as_str) {
                        state.external_session_id = Some(sid.to_owned());
                    }
                    ParsedLineAction::Status("Pi session connected".to_owned())
                }
                "agent_start" => ParsedLineAction::Status("Pi agent running".to_owned()),
                "message_update" => {
                    if let Some(u_obj) = val.get("usage") {
                        if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                            state.usage = Some(u);
                        }
                    }
                    if let Some(ame) = val.get("assistantMessageEvent") {
                        let ame_type = ame.get("type").and_then(Value::as_str).unwrap_or("");
                        if ame_type == "thinking_delta" {
                            if let Some(delta) = ame.get("delta").and_then(Value::as_str) {
                                if !delta.is_empty() {
                                    state.thinking.push_str(delta);
                                    return ParsedLineAction::Thinking(delta.to_owned());
                                }
                            }
                        } else if ame_type == "text_delta" {
                            if let Some(delta) = ame.get("delta").and_then(Value::as_str) {
                                if !delta.is_empty() {
                                    state.last_error = None;
                                    state.emitted_any_delta = true;
                                    state.accumulated.push_str(delta);
                                    return ParsedLineAction::Delta(delta.to_owned());
                                }
                            }
                        } else if ame_type == "toolcall_start" {
                            return ParsedLineAction::Status("Pi calling tool...".to_owned());
                        }
                    }
                    ParsedLineAction::None
                }
                "message_end" | "turn_end" => {
                    if let Some(msg) = val.get("message") {
                        let role = msg.get("role").and_then(Value::as_str).unwrap_or("");
                        if role == "assistant" {
                            if let Some(u_obj) = msg.get("usage") {
                                if let Some(u) = parse_usage_object(u_obj, state.context_window_hint, None) {
                                    state.usage = Some(u);
                                }
                            }
                            if msg.get("stopReason").and_then(Value::as_str) == Some("error") {
                                if let Some(err) = msg.get("errorMessage").and_then(Value::as_str) {
                                    state.last_error = Some(err.to_owned());
                                }
                            }
                            if !state.emitted_any_delta {
                                if let Some(blocks) = msg.get("content").and_then(Value::as_array) {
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
                        }
                    }
                    ParsedLineAction::None
                }
                "tool_execution_start" => {
                    let tid = val
                        .get("toolCallId")
                        .or_else(|| val.get("id"))
                        .and_then(Value::as_str)
                        .map(str::to_owned)
                        .unwrap_or_else(|| format!("pi-tool-{}", state.tool_calls.len() + 1));
                    let name = val
                        .get("toolName")
                        .or_else(|| val.get("name"))
                        .and_then(Value::as_str)
                        .unwrap_or("tool")
                        .to_owned();
                    let input = val
                        .get("args")
                        .or_else(|| val.get("input"))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .and_then(|s| summarize_tool_input_json(&s));
                    state.record_tool_start(&tid, &name, input.clone());
                    ParsedLineAction::ToolStart {
                        id: tid,
                        name,
                        input,
                    }
                }
                "tool_execution_end" => {
                    let tid = val
                        .get("toolCallId")
                        .or_else(|| val.get("id"))
                        .and_then(Value::as_str)
                        .map(str::to_owned)
                        .or_else(|| state.tool_calls.last().map(|t| t.id.clone()))
                        .unwrap_or_else(|| "pi-tool".to_owned());
                    let name = val
                        .get("toolName")
                        .or_else(|| val.get("name"))
                        .and_then(Value::as_str)
                        .map(str::to_owned);
                    let is_err = val.get("isError").and_then(Value::as_bool).unwrap_or(false);
                    let status = if is_err { "error" } else { "done" }.to_owned();
                    state.record_tool_update(&tid, name.as_deref(), None, &status);
                    ParsedLineAction::ToolUpdate {
                        id: tid,
                        name,
                        input: None,
                        status,
                    }
                }
                "auto_retry_start" => {
                    let attempt = val.get("attempt").and_then(Value::as_u64).unwrap_or(1);
                    ParsedLineAction::Status(format!("Retrying request (attempt {attempt})..."))
                }
                "auto_retry_end" => {
                    if val.get("success").and_then(Value::as_bool) == Some(true) {
                        state.last_error = None;
                        return ParsedLineAction::None;
                    }
                    if val.get("success").and_then(Value::as_bool) == Some(false) {
                        let msg = val
                            .get("finalError")
                            .and_then(Value::as_str)
                            .unwrap_or("Pi request failed after retries")
                            .to_owned();
                        state.last_error = Some(msg.clone());
                        return ParsedLineAction::Error(msg);
                    }
                    ParsedLineAction::None
                }
                "error" => {
                    let msg = val
                        .get("errorMessage")
                        .or_else(|| val.get("message"))
                        .and_then(Value::as_str)
                        .unwrap_or("Pi execution failed")
                        .to_owned();
                    state.last_error = Some(msg.clone());
                    ParsedLineAction::Error(msg)
                }
                _ => ParsedLineAction::None,
            }
        }
        StreamFormat::KiloJson => {
            if let Some(sid) = val
                .get("sessionID")
                .or_else(|| val.pointer("/part/sessionID"))
                .or_else(|| val.get("sessionId"))
                .and_then(Value::as_str)
            {
                state.external_session_id = Some(sid.to_owned());
            }
            let event_type = val.get("type").and_then(Value::as_str).unwrap_or("");
            match event_type {
                "step_start" => ParsedLineAction::Status("Kilo Code working...".to_owned()),
                "text" => {
                    if let Some(text) = val
                        .pointer("/part/text")
                        .or_else(|| val.get("text"))
                        .and_then(Value::as_str)
                    {
                        if !text.is_empty() {
                            state.emitted_any_delta = true;
                            state.accumulated.push_str(text);
                            return ParsedLineAction::Delta(text.to_owned());
                        }
                    }
                    ParsedLineAction::None
                }
                "tool_use" | "tool" => {
                    let tid = val
                        .pointer("/part/callID")
                        .or_else(|| val.pointer("/part/callId"))
                        .or_else(|| val.pointer("/part/id"))
                        .or_else(|| val.get("id"))
                        .and_then(Value::as_str)
                        .map(str::to_owned)
                        .unwrap_or_else(|| format!("kilo-tool-{}", state.tool_calls.len() + 1));
                    let tool = val
                        .pointer("/part/tool")
                        .or_else(|| val.pointer("/part/name"))
                        .or_else(|| val.get("tool"))
                        .and_then(Value::as_str)
                        .unwrap_or("tool")
                        .to_owned();
                    let input = val
                        .pointer("/part/state/input")
                        .or_else(|| val.pointer("/part/input"))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .and_then(|s| summarize_tool_input_json(&s));
                    let status_str = val
                        .pointer("/part/state/status")
                        .or_else(|| val.pointer("/part/status"))
                        .or_else(|| val.get("status"))
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_ascii_lowercase();
                    if matches!(status_str.as_str(), "completed" | "done" | "success") {
                        state.record_tool_update(&tid, Some(&tool), input.clone(), "done");
                        ParsedLineAction::ToolUpdate {
                            id: tid,
                            name: Some(tool),
                            input,
                            status: "done".to_owned(),
                        }
                    } else if matches!(status_str.as_str(), "error" | "failed" | "cancelled") {
                        state.record_tool_update(&tid, Some(&tool), input.clone(), "error");
                        ParsedLineAction::ToolUpdate {
                            id: tid,
                            name: Some(tool),
                            input,
                            status: "error".to_owned(),
                        }
                    } else {
                        state.record_tool_start(&tid, &tool, input.clone());
                        ParsedLineAction::ToolStart {
                            id: tid,
                            name: tool,
                            input,
                        }
                    }
                }
                "step_finish" => {
                    if let Some(tokens) = val.pointer("/part/tokens") {
                        let input = json_u64(tokens, &["input"]);
                        let output = json_u64(tokens, &["output"]);
                        let reasoning = json_u64(tokens, &["reasoning"]);
                        let cache_read = tokens
                            .pointer("/cache/read")
                            .and_then(Value::as_u64)
                            .unwrap_or(0);
                        let cache_write = tokens
                            .pointer("/cache/write")
                            .and_then(Value::as_u64)
                            .unwrap_or(0);
                        let total = json_u64(tokens, &["total"]);
                        let out_total = output.saturating_add(reasoning);
                        let computed_total = if total > 0 {
                            total
                        } else {
                            input
                                .saturating_add(out_total)
                                .saturating_add(cache_read)
                                .saturating_add(cache_write)
                        };
                        if computed_total > 0 {
                            state.usage = Some(AiSessionUsage {
                                input_tokens: input,
                                output_tokens: out_total,
                                cache_read_tokens: cache_read,
                                cache_write_tokens: cache_write,
                                total_tokens: computed_total,
                                context_window: state.context_window_hint,
                                estimated: false,
                                model: None,
                            });
                        }
                    }
                    ParsedLineAction::None
                }
                "error" => {
                    let msg = val
                        .pointer("/error/message")
                        .or_else(|| val.get("message"))
                        .or_else(|| val.get("error"))
                        .and_then(Value::as_str)
                        .unwrap_or("Kilo Code execution failed")
                        .to_owned();
                    state.last_error = Some(msg.clone());
                    ParsedLineAction::Error(msg)
                }
                _ => ParsedLineAction::None,
            }
        }
        StreamFormat::PlainText => unreachable!(),
    }
}

fn is_cjk_char(ch: char) -> bool {
    matches!(
        ch as u32,
        0x2E80..=0x9FFF
            | 0xAC00..=0xD7AF
            | 0xF900..=0xFAFF
            | 0xFE30..=0xFE4F
            | 0xFF00..=0xFFEF
            | 0x20000..=0x2FA1F
    )
}

/// Accurate CJK + ASCII/code token estimator used for context preview and fallback usage.
pub fn estimate_tokens(text: &str) -> u64 {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return 0;
    }
    let mut cjk_chars: u64 = 0;
    let mut other_chars: u64 = 0;
    for ch in trimmed.chars() {
        if is_cjk_char(ch) {
            cjk_chars += 1;
        } else {
            other_chars += 1;
        }
    }
    let est = ((cjk_chars as f64) * 0.75 + (other_chars as f64) / 3.8).ceil() as u64;
    est.max(1)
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

pub(crate) fn format_note_snapshot(v: &Value) -> Option<String> {
    let body = v
        .get("markdown")
        .or_else(|| v.get("codeSource"))
        .or_else(|| v.get("code"))
        .or_else(|| v.get("body"))
        .or_else(|| v.get("plainText"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())?;
    Some(body.to_owned())
}

pub(crate) struct LoadedPageSnapshot {
    pub title: Option<String>,
    pub kind: Option<String>,
    pub content: String,
}

/// Fetch a compact, safe snapshot of the currently open page from `routing::Store`
/// (only invoked AFTER Layer-1 Context Gate has verified permission!).
pub(crate) fn fetch_page_snapshot_with_meta(store: &Store, ctx: &AiContext) -> Option<LoadedPageSnapshot> {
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

    let payload = json!({ "id": item_id });

    let extract_title = |v: &Value| -> Option<String> {
        v.get("title")
            .or_else(|| v.get("name"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
    };

    let try_note = |s: &Store| -> Option<(Option<String>, &'static str, String)> {
        let v = s.execute_core("note.get", payload.clone()).ok()?;
        let title = extract_title(&v);
        if v.get("isLocked").and_then(Value::as_bool) == Some(true)
            && v.get("isUnlocked").and_then(Value::as_bool) != Some(true)
        {
            return None;
        }
        let exported = s
            .execute_core("note.export", json!({ "id": item_id, "format": "markdown" }))
            .ok()
            .and_then(|res| {
                res.get("content")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
            });
        let body = exported.or_else(|| format_note_snapshot(&v))?;
        Some((title, "note", body))
    };
    let try_page = |s: &Store| -> Option<(Option<String>, &'static str, String)> {
        let v = s.execute_core("pages.get", payload.clone()).ok()?;
        let title = extract_title(&v);
        let exported = s
            .execute_core("pages.export", json!({ "id": item_id, "format": "markdown" }))
            .ok()
            .and_then(|res| {
                res.get("content")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
            });
        let body = exported.or_else(|| format_note_snapshot(&v))?;
        Some((title, "page", body))
    };
    let try_canvas = |s: &Store| -> Option<(Option<String>, &'static str, String)> {
        let v = s.execute_core("canvas.get", payload.clone()).ok()?;
        let body = format_canvas_snapshot(&v)?;
        Some((extract_title(&v), "pad", body))
    };
    let try_map = |s: &Store| -> Option<(Option<String>, &'static str, String)> {
        let v = s
            .execute_core("topology.get", payload.clone())
            .or_else(|_| s.execute_core("mindmap.get", payload.clone()))
            .ok()?;
        let body = format_map_snapshot(&v)?;
        Some((extract_title(&v), "map", body))
    };

    let found = if kind_hint.contains("pad") || kind_hint.contains("canvas") || kind_hint.contains("diagram") {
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

    let (fetched_title, fetched_kind, body) = found?;
    let trimmed = body.trim();
    if trimmed.is_empty() {
        return None;
    }

    const MAX_CHARS: usize = 16_000;
    let mut extracted = String::new();
    if trimmed.chars().count() > MAX_CHARS {
        extracted.extend(trimmed.chars().take(MAX_CHARS));
        extracted.push_str("\n...[truncated]...");
    } else {
        extracted.push_str(trimmed);
    }

    Some(LoadedPageSnapshot {
        title: ctx
            .item_title
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .or(fetched_title),
        kind: ctx
            .item_kind
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .or_else(|| Some(fetched_kind.to_owned())),
        content: extracted,
    })
}

pub(crate) fn fetch_page_snapshot(store: &Store, ctx: &AiContext) -> Option<String> {
    fetch_page_snapshot_with_meta(store, ctx).map(|loaded| loaded.content)
}

fn truncate_preview(text: &str, max_chars: usize) -> String {
    let trimmed = text.trim();
    if trimmed.chars().count() <= max_chars {
        return trimmed.to_owned();
    }
    let mut out: String = trimmed.chars().take(max_chars).collect();
    out.push_str("\n...[truncated]...");
    out
}

/// Build an exact live context preview matching what `spawn_ai_turn` will send to the AI,
/// strictly gated by the active permission profile AND note lock state.
pub fn build_context_preview(
    store: &Store,
    policy: &ResolvedPermissionPolicy,
    session: Option<&AiSessionDetail>,
    engine_id: &str,
    model: Option<&str>,
    context: Option<AiContext>,
) -> AiContextPreview {
    let gate = evaluate_context_gate_with_store(policy, store, context.clone());

    let read_only_cli =
        policy.mode == PermissionMode::Readonly || !policy.allow_cli_write;

    let (history_messages, history_tokens) = if let Some(sess) = session {
        // Defense in depth: if the profile's rule_revision advanced past the session's synced
        // policy_rule_revision (e.g. partial disk failure during in-place edit), treat prior
        // history as isolated so stale context is NEVER counted or resumed.
        let behind_rule_revision = sess.permission_profile_id == policy.id
            && sess.policy_rule_revision < policy.rule_revision;
        if behind_rule_revision {
            (0, 0)
        } else {
            let eligible = sess.eligible_history_messages(0);
            let has_native_resume = sess
                .external_session_id
                .as_deref()
                .is_some_and(|s| !s.trim().is_empty())
                && sess.engine_id == engine_id
                && !(engine_id == "codex" && read_only_cli)
                && matches!(
                    engine_id,
                    "codex" | "claude-code" | "antigravity" | "pi" | "kilocode"
                );
            if has_native_resume {
                let completed: Vec<&AiMessage> = eligible
                    .iter()
                    .filter(|m| !m.content.trim().is_empty() && m.status.as_deref() != Some("streaming"))
                    .collect();
                let tokens: u64 = completed.iter().map(|m| estimate_tokens(&m.content)).sum();
                (completed.len(), tokens)
            } else {
                let (transcript, count) = format_rolling_transcript_with_count(
                    eligible,
                    ROLLING_TRANSCRIPT_MAX_TURNS,
                    ROLLING_TRANSCRIPT_MAX_CHARS,
                );
                let tokens = transcript.as_deref().map(estimate_tokens).unwrap_or(0);
                (count, tokens)
            }
        }
    } else {
        (0, 0)
    };

    let reported_usage = session.and_then(|s| s.usage.clone());
    let resolved_ctx_window = resolve_context_window(engine_id, model);
    // ONLY reuse reported `usage.context_window` when `usage.model` is PRESENT and matches
    // the active resolved model on the same engine — NEVER reuse when `usage.model` is None!
    let can_reuse_reported_window = session.is_some_and(|sess| {
        if sess.engine_id != engine_id {
            return false;
        }
        let Some(usage_model) = reported_usage
            .as_ref()
            .and_then(|u| u.model.as_deref())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            return false;
        };
        let active_model = model
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .or_else(|| sess.model.as_deref().map(str::trim).filter(|s| !s.is_empty()));
        active_model.is_some_and(|am| am.eq_ignore_ascii_case(usage_model))
    });
    let context_window = if can_reuse_reported_window {
        reported_usage
            .as_ref()
            .map(|u| u.context_window)
            .filter(|&w| w > 0)
            .unwrap_or(resolved_ctx_window)
    } else {
        resolved_ctx_window
    };

    let raw_title = context
        .as_ref()
        .and_then(|c| c.item_title.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let raw_kind = context
        .as_ref()
        .and_then(|c| c.item_kind.as_deref().or(c.section.as_deref()))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    if gate.blocked {
        return AiContextPreview {
            allowed: false,
            blocked_reason: gate.block_notice,
            page_title: None,
            page_kind: raw_kind,
            page_content_preview: String::new(),
            page_chars: 0,
            page_tokens: 0,
            selection_preview: String::new(),
            selection_chars: 0,
            selection_tokens: 0,
            history_messages,
            history_tokens,
            total_estimated_tokens: history_tokens,
            context_window,
            reported_usage,
        };
    }

    let (page_title, page_kind, page_content_preview, page_chars, page_tokens, attach_page) =
        if let Some(ref ctx) = context {
            let loaded = fetch_page_snapshot_with_meta(store, ctx);
            match loaded {
                Some(snap) => {
                    let chars = snap.content.chars().count();
                    let tokens = estimate_tokens(&snap.content);
                    let preview = truncate_preview(&snap.content, 6_000);
                    (
                        snap.title.or(raw_title),
                        snap.kind.or(raw_kind),
                        preview,
                        chars,
                        tokens,
                        ctx.attach_page,
                    )
                }
                None => (raw_title, raw_kind, String::new(), 0, 0, ctx.attach_page),
            }
        } else {
            (None, None, String::new(), 0, 0, false)
        };

    let (selection_preview, selection_chars, selection_tokens, attach_selection) =
        if let Some(ref ctx) = context {
            if let Some(sel) = ctx
                .selected_text
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                let chars = sel.chars().count();
                let tokens = estimate_tokens(sel);
                let preview = truncate_preview(sel, 3_000);
                (preview, chars, tokens, ctx.attach_selection)
            } else {
                (String::new(), 0, 0, ctx.attach_selection)
            }
        } else {
            (String::new(), 0, 0, false)
        };

    let included_page_tokens = if attach_page { page_tokens } else { 0 };
    let included_selection_tokens = if attach_selection { selection_tokens } else { 0 };
    let total_estimated_tokens = history_tokens
        .saturating_add(included_page_tokens)
        .saturating_add(included_selection_tokens);

    AiContextPreview {
        allowed: true,
        blocked_reason: None,
        page_title,
        page_kind,
        page_content_preview,
        page_chars,
        page_tokens,
        selection_preview,
        selection_chars,
        selection_tokens,
        history_messages,
        history_tokens,
        total_estimated_tokens,
        context_window,
        reported_usage,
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
    let can_write = policy.mode != PermissionMode::Readonly && policy.allow_cli_write;

    // 1. Permission policy summary (with Allowlist overview when applicable)
    let perm_summary = match policy.mode {
        PermissionMode::Full => format!(
            "Active Permission Profile: \"{}\" (mode: full — FULL ACCESS). You may inspect, search, create, update, and organize Notes, Pads, Maps, Databases, and Folders via the `aexus` CLI.",
            policy.name
        ),
        PermissionMode::Readonly => format!(
            "Active Permission Profile: \"{}\" (mode: readonly — READ-ONLY). All write/mutating `aexus` CLI commands are enforced-blocked by the CLI permission guard. Only use read/inspect/search commands.",
            policy.name
        ),
        PermissionMode::Allowlist => {
            let preview_limit = 20usize;
            let sample: Vec<&str> = policy
                .allowed_ids
                .iter()
                .take(preview_limit)
                .map(String::as_str)
                .collect();
            let overview = if sample.is_empty() {
                "Allowed IDs overview: (none)".to_owned()
            } else if policy.allowed_ids.len() > preview_limit {
                format!(
                    "Allowed IDs overview ({} total, showing first {}): {}, ... (+{} more)",
                    policy.allowed_ids.len(),
                    preview_limit,
                    sample.join(", "),
                    policy.allowed_ids.len() - preview_limit
                )
            } else {
                format!(
                    "Allowed IDs overview ({} total): {}",
                    policy.allowed_ids.len(),
                    sample.join(", ")
                )
            };
            format!(
                "Active Permission Profile: \"{}\" (mode: allowlist, allowCliWrite: {}). You may ONLY access permitted items; all other items are blocked and stripped by the CLI permission guard.\n{}",
                policy.name, policy.allow_cli_write, overview
            )
        }
        PermissionMode::Denylist => format!(
            "Active Permission Profile: \"{}\" (mode: denylist, allowCliWrite: {}). Restricted items ({} IDs denied) are blocked and stripped by the CLI permission guard.",
            policy.name,
            policy.allow_cli_write,
            policy.denied_ids.len()
        ),
    };

    // 2. Four-part Three-View Architecture Manual + CLI recipes (Readonly-aware)
    let read_recipes = "\
- **Inspect & Search (Read-Only)**: `aexus status --json`, `aexus search <query> --json`, `aexus note list --json`, `aexus note get <UUID> --format json|md`, `aexus rpc --operation note.elements.list --payload '{\"noteId\":\"<NOTE_UUID>\"}'`, `aexus attachment list --note <UUID> --json`, `aexus attachment preview <ATT_UUID> --out <PATH>`, `aexus canvas list --json`, `aexus canvas get <PAD_UUID> --json`, `aexus rpc --operation canvas.cells.list --payload '{\"diagramId\":\"<PAD_UUID>\"}'`, `aexus topology list --json`, `aexus rpc --operation topology.bindingsByNote --payload '{\"noteId\":\"<NOTE_UUID>\"}'`, `aexus rpc --operation topology.findByNote --payload '{\"noteId\":\"<NOTE_UUID>\"}'`, `aexus workspace db-list --json`, `aexus rpc --operation workspace.query --payload '{...}'`.";

    let three_view_manual = if can_write {
        format!(
            "[Aexus-Note Assistant Context — Three-View Architecture & Full CLI-Complete Workspace]\n\
             You are assisting the user inside Aexus-Note. Aexus-Note is 100% CLI-complete via `\"$AEXUS_BIN\"` (pointing to `{aexus_bin_hint}`) or `aexus` (targeting active workspace `$AEXUS_DB_PATH`). NEVER invoke the desktop GUI binary `Aexus-Note`.\n\
             {perm_summary}\n\n\
             ### Three-View Architecture Manual\n\
             1. **View 1 · Note (Single Source of Truth / Primary Content)**\n\
                - Notes (`note`) and Workspace Pages (`pages`) are the authoritative source of truth for prose, specs, tables, math, attachments, and embedded databases.\n\
                - Read full structured JSON via `aexus note get <UUID> --format json` -> edit `document.segments` -> save via `aexus note update <UUID> --document -` (stdin JSON).\n\
                - **Rich Text Run Schema (`richText` segment `paragraphs[].runs[]`)**: set `text` and exact boolean/style fields `isBold`, `isItalic`, `isUnderline`, `isStrikethrough`, `isInlineCode`, `textColorHex` (e.g. `\"#D93025\"`), `highlight`, `highlightHex` (e.g. `\"#FFF3B0\"`), `fontSizeDelta` (integer).\n\
                - **Embedded Image Resize (`attachment` segment)**: edit `displayWidth` (integer px, e.g. `280`..`1000`) and `displaySize` (`\"small\"` or `\"large\"`).\n\
                - **Structured Extension Segments (flat top-level `type` + `id`)**:\n\
                  * Embedded Database: `{{\"type\":\"database\",\"id\":\"<UUID>\",\"databaseId\":\"<DB_UUID>\"}}`\n\
                  * Visual Link Card/Preview/Inline: `{{\"type\":\"visualLink\",\"id\":\"<UUID>\",\"targetKind\":\"note\"|\"page\"|\"pad\"|\"diagram\"|\"map\"|\"mindmap\",\"targetId\":\"<UUID>\",\"displayMode\":\"preview\"|\"card\"|\"inline\"}}`\n\
                  * Other segments: `richText`, `table`, `latex`, `toggle`, `callout`, `columns`, `bookmark`, `toc`, `noteBlocks`.\n\
                - **Databases**: `aexus workspace db-list|db-create|db-update|db-items|db-item-add|db-item-update|db-item-move|db-item-delete|db-subtask|db-view`, then embed into any Note using the flat `database` segment above.\n\
             2. **View 2 · Pad (Single-Note Internal Structural Diagram)**\n\
                - **drawio Pad (`--pad-kind drawio`)**: 1:1 paired with a single Note to illustrate its internal structure and bind Note elements to diagram cells.\n\
                  * Create: `aexus canvas create --kind diagram --pad-kind drawio --title \"...\"`\n\
                  * 1:1 Pair with Note: `aexus rpc --operation canvas.pair.set --payload '{{\"diagramId\":\"<PAD_UUID>\",\"noteId\":\"<NOTE_UUID>\"}}'`\n\
                  * Discover Note elements & Pad cells: `aexus rpc --operation note.elements.list --payload '{{\"noteId\":\"<NOTE_UUID>\"}}'` and `aexus rpc --operation canvas.cells.list --payload '{{\"diagramId\":\"<PAD_UUID>\"}}'`\n\
                  * Bind Note image (`elementKind\":\"image\"`) or text paragraph (`elementKind\":\"text\"`) to a Pad cell: `aexus rpc --operation canvas.elementBinding.set --payload '{{\"diagramId\":\"<PAD_UUID>\",\"noteId\":\"<NOTE_UUID>\",\"elementKind\":\"image\",\"elementId\":\"<SEGMENT_ID>\",\"elementLabel\":\"...\",\"pageId\":\"...\",\"cellId\":\"...\"}}'`\n\
                - **code Diagram (`--pad-kind code`)**: standalone code-rendered diagram (supporting `sequence|architecture|dfd|mindmap|flowchart|class|er|state|c4|plantuml|graphviz|d2|markdown|svg|usecase`).\n\
                  * Create/update: `aexus canvas create --kind diagram --pad-kind code --diagram-type <TYPE> --title \"...\" --code \"...\"` and `aexus canvas update <PAD_UUID> --code \"...\"|--xml <PATH>|--dsl <PATH>`.\n\
                  * **Constraint (`CODE_DIAGRAM_CANNOT_PAIR`)**: ONLY Draw.io Pads (`--pad-kind drawio`) can 1:1 pair with a Note via `canvas.pair.set`. Code diagrams CANNOT be 1:1 paired with a Note (`canvas.pair.set` returns `CODE_DIAGRAM_CANNOT_PAIR`) — they are standalone diagrams or Pad sub-pages/elements, never a Note's primary paired Pad.\n\
             3. **View 3 · Map (Multi-Note External Topology & Mind Map / XMind)**\n\
                - Both **Topology Maps** and **Mind Maps / XMind** are stored uniformly in `topology_maps` distinguished by `mapKind` (`topology` vs `mindmap`). NEVER call deprecated `mindmap.*` RPCs.\n\
                - Create Topology Map or Mind Map: `aexus topology create --map-kind topology|mindmap --title \"...\"`.\n\
                - Parse/build Mind Map livecode: `aexus topology mind livecode-parse` (and inspect Note bindings via `topology.bindingsByNote`, `topology.findByNote`).\n\
                - Studio Block Pages: `aexus pages create notion --studio <STUDIO> --title \"...\"`.\n\
             4. **Three-View Nesting Iron Law (「右不包左」 / Right Button Must NOT Nest Left Button — `NESTING_FORBIDDEN_RIGHT_CONTAINS_LEFT`)**\n\
                - Within each of the three views, the right-side creation type is strictly forbidden from nesting/containing the left-side type:\n\
                  * **Notes View**: `Page ⊅ Note` (a Workspace/Block Page cannot contain/nest a Note).\n\
                  * **Pad View**: `Diagram ⊅ Pad` (a code Diagram cannot contain/nest a Draw.io Pad).\n\
                  * **Map View**: `Mind Map / XMind ⊅ Map` (a Mind Map / XMind cannot contain/nest a Topology Map).\n\n\
             ### CLI Recipes (always prefer `--json`, run `\"$AEXUS_BIN\" <cmd> --help` for full flags)\n\
             {read_recipes}\n\
             - **Folders, Tags, Links & Raw RPC**: `aexus folder`, `aexus tag`, `aexus link`, `aexus pages`, `aexus rpc --operation <OP> --payload <JSON>`."
        )
    } else {
        format!(
            "[Aexus-Note Assistant Context — Three-View Architecture (Read-Only Mode)]\n\
             You are assisting the user inside Aexus-Note via `\"$AEXUS_BIN\"` (pointing to `{aexus_bin_hint}`) or `aexus` (targeting active workspace `$AEXUS_DB_PATH`). NEVER invoke the desktop GUI binary `Aexus-Note`.\n\
             {perm_summary}\n\n\
             ### Three-View Architecture Manual (Read-Only Reference)\n\
             1. **View 1 · Note (Single Source of Truth / Primary Content)**: Notes (`note`) and Workspace Pages (`pages`) store authoritative rich text (`paragraphs[].runs[]` with `isBold`, `isItalic`, `isUnderline`, `isStrikethrough`, `isInlineCode`, `textColorHex`, `highlight`, `highlightHex`, `fontSizeDelta`), attachments, tables, flat `database` segments, and flat `visualLink` segments (`targetKind`: `note|page|pad|diagram|map|mindmap`, `displayMode`: `preview|card|inline`).\n\
             2. **View 2 · Pad (Single-Note Internal Structural Diagram)**: Draw.io Pads 1:1 paired with a Note (`note.elements.list`, `canvas.cells.list`, `canvas.elementBinding.list`) vs standalone code Diagrams (`CODE_DIAGRAM_CANNOT_PAIR`: only Draw.io Pads can pair 1:1 with a Note).\n\
             3. **View 3 · Map (Multi-Note External Topology & Mind Map / XMind)**: Both Topology Maps and Mind Maps live in `topology_maps` (`mapKind: topology|mindmap`, inspected via `aexus topology list`, `topology.bindingsByNote`, `topology.findByNote`; never use deprecated `mindmap.*`).\n\
             4. **Three-View Nesting Iron Law (「右不包左」 / `NESTING_FORBIDDEN_RIGHT_CONTAINS_LEFT`)**: `Page ⊅ Note` (Notes view), `Diagram ⊅ Pad` (Pad view), `Mind Map / XMind ⊅ Map` (Map view).\n\n\
             ### Available Read-Only CLI Commands (always prefer `--json`)\n\
             {read_recipes}\n\
             - Write/mutation commands are disabled by the active permission policy. Do not attempt to create, update, delete, or move workspace items."
        )
    };

    parts.push(three_view_manual);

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
                let trimmed = sel.trim();
                if !trimmed.is_empty() {
                    const MAX_SELECTION_CHARS: usize = 12_000;
                    let safe_sel = trimmed.replace("</user_selection>", "<\\/user_selection>");
                    let bounded = if safe_sel.chars().count() > MAX_SELECTION_CHARS {
                        let mut cut: String = safe_sel.chars().take(MAX_SELECTION_CHARS).collect();
                        cut.push_str("\n…[selection truncated]");
                        cut
                    } else {
                        safe_sel
                    };
                    ctx_lines.push(format!("\n<user_selection>\n{bounded}\n</user_selection>"));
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
    pub run_handle: RunHandle,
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
        let run_handle = args.run_handle;
        let run_id = run_handle.run_id;
        let cancelled = run_handle.cancelled.clone();
        let child_arc = run_handle.child.clone();

        // RAII guard ensures `unregister_if_matches` and cross-process `.active` marker cleanup run on EVERY exit/panic path.
        let _run_lease = RunLease::new(
            args.tracker.clone(),
            args.data_root.clone(),
            session_id.clone(),
            run_id,
        );

        let finalize_ctx = FinalizeOwnerCheck {
            tracker: args.tracker.clone(),
            run_id,
            expected_engine_id: args.session_snapshot.engine_id.clone(),
            expected_permission_profile_id: args.session_snapshot.permission_profile_id.clone(),
            expected_policy_generation: args.session_snapshot.policy_generation,
        };

        if cancelled.load(Ordering::SeqCst) {
            emit_early_cancel(&args.app, &args.data_root, &session_id, &message_id, &finalize_ctx);
            return;
        }

        emit_stream(
            &args.app,
            AiStreamEvent {
                session_id: session_id.clone(),
                message_id: message_id.clone(),
                kind: "status".to_owned(),
                text: Some(format!("Starting {}...", args.engine.name)),
                error: None,
                tool_id: None,
                tool_name: None,
                tool_input: None,
                tool_status: None,
                external_session_id: None,
                usage: None,
            },
        );

        if !args.engine.available {
            let err = format!(
                "AI engine '{}' ({}) was not found on this machine. Open Engine Settings to configure its binary path.",
                args.engine.name, args.engine.command
            );
            emit_early_error(&args.app, &args.data_root, &session_id, &message_id, err, &finalize_ctx);
            return;
        }

        // Layer-1 Context Gate + Live Lock State Check (re-verified right before launch to catch relock-before-send)
        let gate = evaluate_context_gate_with_store(&args.policy, &args.store, args.context.clone());
        let page_snapshot = if !gate.blocked {
            gate.sanitized_context
                .as_ref()
                .filter(|c| c.attach_page)
                .and_then(|c| fetch_page_snapshot(&args.store, c))
        } else {
            None
        };

        // Build rolling transcript ONLY from messages after any permission-change boundary
        // (exclude the newly appended user + streaming assistant pair)
        let eligible_history = args.session_snapshot.eligible_history_messages(2);
        let rolling = format_rolling_transcript(
            eligible_history,
            ROLLING_TRANSCRIPT_MAX_TURNS,
            ROLLING_TRANSCRIPT_MAX_CHARS,
        );

        // Layer-2 Real CLI Guard Wrapper
        let (db_path, att_path) = read_workspace_paths(&args.store);
        let mut last_seen_version = read_data_version(&args.store);
        let real_aexus = resolve_aexus_bin();

        let guard = match CliGuardSession::create(&args.policy, real_aexus, db_path, att_path) {
            Ok(g) => g,
            Err(err) => {
                emit_early_error(&args.app, &args.data_root, &session_id, &message_id, err, &finalize_ctx);
                return;
            }
        };

        let read_only_cli =
            args.policy.mode == PermissionMode::Readonly || !args.policy.allow_cli_write;

        let has_native_resume = args
            .session_snapshot
            .external_session_id
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty())
            && !(args.engine.id == "codex" && read_only_cli)
            && matches!(
                args.engine.id.as_str(),
                "codex" | "claude-code" | "antigravity" | "pi" | "kilocode"
            );

        let mut full_prompt = build_full_prompt(
            &args.user_prompt,
            &args.policy,
            &gate,
            page_snapshot.as_deref(),
            rolling.as_deref(),
            &guard.shim_path.to_string_lossy(),
            has_native_resume,
        );
        if args.session_snapshot.transcript_start_index.is_some_and(|idx| idx > 0) && !has_native_resume {
            full_prompt = format!(
                "[PERMISSION TRANSITION NOTICE] Earlier turns from a previous permission profile were withheld to prevent context leakage under \"{}\".\n\n{full_prompt}",
                args.policy.name
            );
        }

        let context_window_hint = resolve_context_window(
            &args.engine.id,
            args.session_snapshot.model.as_deref(),
        );

        let plan = build_cli_command_with_policy(
            &args.engine,
            &full_prompt,
            args.session_snapshot.external_session_id.as_deref(),
            &session_id,
            args.session_snapshot.model.as_deref(),
            args.session_snapshot.effort.as_deref(),
            read_only_cli,
        );

        if cancelled.load(Ordering::SeqCst) {
            drop(guard);
            emit_early_cancel(&args.app, &args.data_root, &session_id, &message_id, &finalize_ctx);
            return;
        }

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

        #[cfg(unix)]
        {
            use std::os::unix::process::CommandExt;
            // Spawn CLI in its own process group so cancelling/retrying kills the CLI AND all tool subshells.
            cmd.process_group(0);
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
                emit_early_error(&args.app, &args.data_root, &session_id, &message_id, err, &finalize_ctx);
                return;
            }
        };

        let mut stdin_pipe = child.stdin.take();
        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        // Register spawned child immediately BEFORE writing stdin so cancel kills it cleanly.
        if !args.tracker.attach_child(&run_handle, child) {
            drop(stdin_pipe);
            drop(guard);
            emit_early_cancel(&args.app, &args.data_root, &session_id, &message_id, &finalize_ctx);
            return;
        }

        // Write prompt to stdin if required, then close stdin so the CLI proceeds immediately
        if let Some(ref stdin_text) = plan.stdin_prompt {
            if let Some(mut stdin) = stdin_pipe.take() {
                let _ = stdin.write_all(stdin_text.as_bytes());
                let _ = stdin.flush();
            }
        }

        // Drain stderr on a helper thread with a safe byte cap while draining any excess
        // to `io::sink()` so large stderr never OOMs or deadlocks/SIGPIPEs the child process.
        let stderr_handle = thread::spawn(move || {
            let mut buf = Vec::new();
            if let Some(mut err_pipe) = stderr {
                let mut limited = err_pipe.by_ref().take(MAX_STDERR_BYTES as u64);
                let _ = limited.read_to_end(&mut buf);
                let _ = std::io::copy(&mut err_pipe, &mut std::io::sink());
            }
            String::from_utf8_lossy(&buf).into_owned()
        });

        let mut parse_state = StreamParseState {
            external_session_id: plan
                .predefined_external_session_id
                .clone()
                .or_else(|| args.session_snapshot.external_session_id.clone()),
            context_window_hint,
            ..Default::default()
        };

        let dispatch_action = |action: ParsedLineAction,
                               parse_state: &mut StreamParseState,
                               last_seen_version: &mut Option<i64>| {
            let actions = match action {
                ParsedLineAction::Batch(list) => list,
                single => vec![single],
            };
            for act in actions {
                match act {
                    ParsedLineAction::Delta(text) => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "delta".to_owned(),
                                text: Some(text),
                                error: None,
                                tool_id: None,
                                tool_name: None,
                                tool_input: None,
                                tool_status: None,
                                external_session_id: parse_state.external_session_id.clone(),
                                usage: parse_state.usage.clone(),
                            },
                        );
                    }
                    ParsedLineAction::Thinking(thinking_text) => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "thinking".to_owned(),
                                text: Some(thinking_text),
                                error: None,
                                tool_id: None,
                                tool_name: None,
                                tool_input: None,
                                tool_status: None,
                                external_session_id: parse_state.external_session_id.clone(),
                                usage: parse_state.usage.clone(),
                            },
                        );
                    }
                    ParsedLineAction::ToolStart { id, name, input } => {
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "tool".to_owned(),
                                text: Some(match &input {
                                    Some(inp) => format!("{name}: {inp}"),
                                    None => format!("Using {name}…"),
                                }),
                                error: None,
                                tool_id: Some(id),
                                tool_name: Some(name),
                                tool_input: input,
                                tool_status: Some("running".to_owned()),
                                external_session_id: parse_state.external_session_id.clone(),
                                usage: parse_state.usage.clone(),
                            },
                        );
                    }
                    ParsedLineAction::ToolUpdate {
                        id,
                        name,
                        input,
                        status,
                    } => {
                        let completed_tool = status == "done";
                        emit_stream(
                            &args.app,
                            AiStreamEvent {
                                session_id: session_id.clone(),
                                message_id: message_id.clone(),
                                kind: "tool".to_owned(),
                                text: input.clone(),
                                error: None,
                                tool_id: Some(id),
                                tool_name: name,
                                tool_input: input,
                                tool_status: Some(status),
                                external_session_id: parse_state.external_session_id.clone(),
                                usage: parse_state.usage.clone(),
                            },
                        );
                        // Live workspace sync mid-turn: immediately refresh open Notes/Databases/Pads
                        // as soon as a CLI tool call mutates the SQLite store!
                        if completed_tool
                            && args.policy.allow_cli_write
                            && args.policy.mode != PermissionMode::Readonly
                        {
                            let after_ver = read_data_version(&args.store);
                            if after_ver.is_some() && after_ver != *last_seen_version {
                                *last_seen_version = after_ver;
                                events::changed(&args.app, "ai.session.sync", None);
                            }
                        }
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
                                tool_id: None,
                                tool_name: None,
                                tool_input: None,
                                tool_status: None,
                                external_session_id: parse_state.external_session_id.clone(),
                                usage: None,
                            },
                        );
                    }
                    ParsedLineAction::Error(err_text) => {
                        // Record authoritative error and emit ONCE after child exit
                        // so the frontend never receives duplicate error events.
                        parse_state.last_error = Some(err_text);
                    }
                    ParsedLineAction::Batch(_) | ParsedLineAction::None => {}
                }
            }
        };

        if let Some(out_pipe) = stdout {
            let mut reader = BufReader::new(out_pipe);
            let mut line_buf = Vec::new();
            while !cancelled.load(Ordering::SeqCst) {
                match read_line_lossy_bounded(&mut reader, &mut line_buf, MAX_STDOUT_LINE_BYTES) {
                    Ok(Some(line)) => {
                        let action = parse_stream_line(plan.stream_format, &line, &mut parse_state);
                        dispatch_action(action, &mut parse_state, &mut last_seen_version);
                    }
                    Ok(None) | Err(_) => break,
                }
            }
        }

        let exit_status = wait_child_interruptibly(&child_arc, &cancelled);
        let stderr_text = stderr_handle.join().unwrap_or_default();

        // Keep guard alive until child has completely exited, then drop cleanly
        drop(guard);

        let was_cancelled = cancelled.load(Ordering::SeqCst);
        let final_content = parse_state.accumulated.trim_end().to_owned();

        // Notify frontend if the AI CLI mutated the underlying SQLite workspace
        if args.policy.allow_cli_write && args.policy.mode != PermissionMode::Readonly {
            let after_version = read_data_version(&args.store);
            if after_version.is_some() && after_version != last_seen_version {
                events::changed(&args.app, "ai.session.sync", None);
            }
        }

        let active_model_owned = args.session_snapshot.model.clone();
        let parsed_usage_snapshot = parse_state.usage.clone();
        let build_final_usage = |output_text: &str| -> AiSessionUsage {
            if let Some(mut u) = parsed_usage_snapshot.clone() {
                if u.context_window == 0 {
                    u.context_window = context_window_hint;
                }
                if u.total_tokens == 0 {
                    u.total_tokens = u.input_tokens.saturating_add(u.output_tokens);
                }
                if u.model.is_none() {
                    u.model = active_model_owned.clone();
                }
                u
            } else {
                let in_toks = estimate_tokens(&full_prompt);
                let out_toks = estimate_tokens(output_text);
                AiSessionUsage {
                    input_tokens: in_toks,
                    output_tokens: out_toks,
                    cache_read_tokens: 0,
                    cache_write_tokens: 0,
                    total_tokens: in_toks.saturating_add(out_toks),
                    context_window: context_window_hint,
                    estimated: true,
                    model: active_model_owned.clone(),
                }
            }
        };

        let persisted_thinking = {
            let trimmed = parse_state.thinking.trim();
            if trimmed.is_empty() {
                None
            } else {
                Some(trimmed.to_owned())
            }
        };

        if was_cancelled {
            parse_state.finalize_open_tools(true);
            let persisted_tools = (!parse_state.tool_calls.is_empty()).then(|| parse_state.tool_calls.clone());
            let content = if final_content.is_empty() {
                "*(已停止生成)*".to_owned()
            } else {
                final_content
            };
            let usage = build_final_usage(&content);
            match finalize_session_message_with_trace(
                &args.data_root,
                &session_id,
                &message_id,
                &content,
                "cancelled",
                persisted_thinking,
                persisted_tools,
                parse_state.external_session_id.clone(),
                Some(usage.clone()),
                &finalize_ctx,
            ) {
                Ok(wrote_meta) => emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "cancelled".to_owned(),
                        text: Some(content),
                        error: None,
                        tool_id: None,
                        tool_name: None,
                        tool_input: None,
                        tool_status: None,
                        external_session_id: if wrote_meta { parse_state.external_session_id } else { None },
                        usage: if wrote_meta { Some(usage) } else { None },
                    },
                ),
                Err(persist_err) => emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "error".to_owned(),
                        text: None,
                        error: Some(format!("Failed to persist cancelled AI turn: {persist_err}")),
                        tool_id: None,
                        tool_name: None,
                        tool_input: None,
                        tool_status: None,
                        external_session_id: None,
                        usage: None,
                    },
                ),
            }
            return;
        }

        let succeeded = exit_status.is_some_and(|s| s.success());
        if !succeeded || parse_state.last_error.is_some() {
            parse_state.finalize_open_tools(true);
            let persisted_tools = (!parse_state.tool_calls.is_empty()).then(|| parse_state.tool_calls.clone());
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

            let persisted_content = if final_content.is_empty() {
                err_msg.clone()
            } else if final_content.contains(err_msg.trim()) {
                final_content.clone()
            } else {
                format!("{final_content}\n\n{err_msg}")
            };
            let usage = if !final_content.is_empty() || parse_state.usage.is_some() {
                Some(build_final_usage(&final_content))
            } else {
                None
            };

            match finalize_session_message_with_trace(
                &args.data_root,
                &session_id,
                &message_id,
                &persisted_content,
                "error",
                persisted_thinking,
                persisted_tools,
                parse_state.external_session_id.clone(),
                usage.clone(),
                &finalize_ctx,
            ) {
                Ok(wrote_meta) => emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "error".to_owned(),
                        text: None,
                        error: Some(err_msg),
                        tool_id: None,
                        tool_name: None,
                        tool_input: None,
                        tool_status: None,
                        external_session_id: if wrote_meta { parse_state.external_session_id } else { None },
                        usage: if wrote_meta { usage } else { None },
                    },
                ),
                Err(persist_err) => emit_stream(
                    &args.app,
                    AiStreamEvent {
                        session_id,
                        message_id,
                        kind: "error".to_owned(),
                        text: None,
                        error: Some(format!("{err_msg}\n\n(Also failed to persist session: {persist_err})")),
                        tool_id: None,
                        tool_name: None,
                        tool_input: None,
                        tool_status: None,
                        external_session_id: None,
                        usage: None,
                    },
                ),
            }
            return;
        }

        parse_state.finalize_open_tools(false);
        let persisted_tools = (!parse_state.tool_calls.is_empty()).then(|| parse_state.tool_calls.clone());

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

        let final_usage = build_final_usage(&persisted_text);

        match finalize_session_message_with_trace(
            &args.data_root,
            &session_id,
            &message_id,
            &persisted_text,
            "done",
            persisted_thinking,
            persisted_tools,
            parse_state.external_session_id.clone(),
            Some(final_usage.clone()),
            &finalize_ctx,
        ) {
            Ok(wrote_meta) => emit_stream(
                &args.app,
                AiStreamEvent {
                    session_id,
                    message_id,
                    kind: "done".to_owned(),
                    text: Some(persisted_text),
                    error: None,
                    tool_id: None,
                    tool_name: None,
                    tool_input: None,
                    tool_status: None,
                    external_session_id: if wrote_meta { parse_state.external_session_id } else { None },
                    usage: if wrote_meta { Some(final_usage) } else { None },
                },
            ),
            Err(persist_err) => emit_stream(
                &args.app,
                AiStreamEvent {
                    session_id,
                    message_id,
                    kind: "error".to_owned(),
                    text: None,
                    error: Some(format!("Failed to persist AI turn to disk: {persist_err}")),
                    tool_id: None,
                    tool_name: None,
                    tool_input: None,
                    tool_status: None,
                    external_session_id: None,
                    usage: None,
                },
            ),
        }
    });
}

fn emit_early_cancel(
    app: &AppHandle,
    data_root: &PathBuf,
    session_id: &str,
    message_id: &str,
    owner_check: &FinalizeOwnerCheck,
) {
    match finalize_session_message(
        data_root,
        session_id,
        message_id,
        "*(已停止生成)*",
        "cancelled",
        None,
        None,
        owner_check,
    ) {
        Ok(_) => emit_stream(
            app,
            AiStreamEvent {
                session_id: session_id.to_owned(),
                message_id: message_id.to_owned(),
                kind: "cancelled".to_owned(),
                text: Some("*(已停止生成)*".to_owned()),
                error: None,
                tool_id: None,
                tool_name: None,
                tool_input: None,
                tool_status: None,
                external_session_id: None,
                usage: None,
            },
        ),
        Err(persist_err) => emit_stream(
            app,
            AiStreamEvent {
                session_id: session_id.to_owned(),
                message_id: message_id.to_owned(),
                kind: "error".to_owned(),
                text: None,
                error: Some(format!("Failed to persist cancelled AI turn: {persist_err}")),
                tool_id: None,
                tool_name: None,
                tool_input: None,
                tool_status: None,
                external_session_id: None,
                usage: None,
            },
        ),
    }
}

fn emit_early_error(
    app: &AppHandle,
    data_root: &PathBuf,
    session_id: &str,
    message_id: &str,
    err: String,
    owner_check: &FinalizeOwnerCheck,
) {
    let final_err = match finalize_session_message(
        data_root,
        session_id,
        message_id,
        &err,
        "error",
        None,
        None,
        owner_check,
    ) {
        Ok(_) => err,
        Err(persist_err) => format!("{err}\n\n(Also failed to persist session: {persist_err})"),
    };
    emit_stream(
        app,
        AiStreamEvent {
            session_id: session_id.to_owned(),
            message_id: message_id.to_owned(),
            kind: "error".to_owned(),
            text: None,
            error: Some(final_err),
            tool_id: None,
            tool_name: None,
            tool_input: None,
            tool_status: None,
            external_session_id: None,
            usage: None,
        },
    );
}

pub(crate) struct FinalizeOwnerCheck {
    pub tracker: Arc<RunTracker>,
    pub run_id: u64,
    pub expected_engine_id: String,
    pub expected_permission_profile_id: String,
    pub expected_policy_generation: u64,
}

/// Atomically persist final assistant message content & status inside `mutate_session`,
/// checking `(run_id, engine_id, permission_profile_id, policy_generation)` WHILE holding the
/// session I/O lock (eliminating the check-then-write TOCTOU window!).
/// Returns `Ok(true)` ONLY AFTER disk persistence (`atomic_write`) succeeds and this run owned the session;
/// returns `Err(...)` if disk persistence failed so callers never report false success.
pub(crate) fn finalize_session_message(
    root: &PathBuf,
    session_id: &str,
    message_id: &str,
    content: &str,
    status: &str,
    external_session_id: Option<String>,
    usage: Option<AiSessionUsage>,
    owner_check: &FinalizeOwnerCheck,
) -> Result<bool, String> {
    finalize_session_message_with_trace(
        root,
        session_id,
        message_id,
        content,
        status,
        None,
        None,
        external_session_id,
        usage,
        owner_check,
    )
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn finalize_session_message_with_trace(
    root: &PathBuf,
    session_id: &str,
    message_id: &str,
    content: &str,
    status: &str,
    thinking: Option<String>,
    tool_calls: Option<Vec<AiToolCallEntry>>,
    external_session_id: Option<String>,
    usage: Option<AiSessionUsage>,
    owner_check: &FinalizeOwnerCheck,
) -> Result<bool, String> {
    let mut candidate_wrote_metadata = false;
    mutate_session(root, session_id, |session| {
        let same_owner = owner_check.tracker.is_active_run(session_id, owner_check.run_id)
            && session.engine_id == owner_check.expected_engine_id
            && session.permission_profile_id == owner_check.expected_permission_profile_id
            && session.policy_generation == owner_check.expected_policy_generation;

        if same_owner {
            if let Some(ext) = external_session_id.filter(|s| !s.trim().is_empty()) {
                session.external_session_id = Some(ext);
            }
            if let Some(u) = usage {
                session.usage = Some(u);
            }
            candidate_wrote_metadata = true;
        }
        if let Some(msg) = session.messages.iter_mut().find(|m| m.id == message_id) {
            msg.content = content.to_owned();
            msg.status = Some(status.to_owned());
            if thinking.is_some() {
                msg.thinking = thinking;
            }
            if tool_calls.is_some() {
                msg.tool_calls = tool_calls;
            }
        } else {
            session.messages.push(AiMessage {
                id: message_id.to_owned(),
                role: "assistant".to_owned(),
                content: content.to_owned(),
                thinking,
                tool_calls,
                engine_id: Some(session.engine_id.clone()),
                model: session.model.clone(),
                effort: session.effort.clone(),
                context: None,
                status: Some(status.to_owned()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            });
        }
        session.updated_at = now_iso();
    })?;
    Ok(candidate_wrote_metadata)
}
