use std::{
    fs,
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
};

use chrono::Utc;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::ai::engines::atomic_write;

fn session_io_lock() -> &'static Mutex<()> {
    static LOCK: OnceLock<Mutex<()>> = OnceLock::new();
    LOCK.get_or_init(|| Mutex::new(()))
}

#[derive(Clone, Debug, Serialize, Deserialize, Default, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiSessionUsage {
    pub input_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
    pub total_tokens: u64,
    pub context_window: u64,
    pub estimated: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, Default, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiContext {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub section: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub item_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub item_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub item_kind: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub selected_text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub selected_summary: Option<String>,
    #[serde(default)]
    pub attach_page: bool,
    #[serde(default)]
    pub attach_selection: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiToolCallEntry {
    pub id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub input: Option<String>,
    pub status: String, // "running" | "done" | "error"
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiMessage {
    pub id: String,
    pub role: String, // "user" | "assistant" | "system"
    pub content: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub thinking: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tool_calls: Option<Vec<AiToolCallEntry>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub engine_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context: Option<AiContext>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub status: Option<String>, // "streaming" | "done" | "error" | "cancelled"
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub retry_of_message_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub retried_by_message_id: Option<String>,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiSessionSummary {
    pub id: String,
    pub title: String,
    pub engine_id: String,
    pub permission_profile_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub usage: Option<AiSessionUsage>,
    pub updated_at: String,
    pub created_at: String,
    pub message_count: usize,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiSessionDetail {
    pub id: String,
    pub title: String,
    pub engine_id: String,
    pub permission_profile_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub usage: Option<AiSessionUsage>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub external_session_id: Option<String>,
    /// Index into `messages` marking the permission-change boundary.
    /// Messages before this index remain visible in UI history but are NEVER replayed
    /// to the AI after a permission profile change.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub transcript_start_index: Option<usize>,
    /// Monotonic counter incremented whenever this session's effective permission policy changes
    /// (either via profile switch OR in-place profile rule edit), preventing stale in-flight
    /// workers from restoring outdated `external_session_id` or `usage`.
    #[serde(default)]
    pub policy_generation: u64,
    /// Last synced `rule_revision` of `permission_profile_id`. If the active profile's
    /// `rule_revision` exceeds this value (e.g. after a partial disk failure during in-place edit),
    /// any retry, preview, or send will isolate prior turns immediately and converge.
    #[serde(default)]
    pub policy_rule_revision: u64,
    pub created_at: String,
    pub updated_at: String,
    pub messages: Vec<AiMessage>,
}

impl AiSessionDetail {
    pub fn summary(&self) -> AiSessionSummary {
        AiSessionSummary {
            id: self.id.clone(),
            title: self.title.clone(),
            engine_id: self.engine_id.clone(),
            permission_profile_id: self.permission_profile_id.clone(),
            model: self.model.clone(),
            effort: self.effort.clone(),
            usage: self.usage.clone(),
            updated_at: self.updated_at.clone(),
            created_at: self.created_at.clone(),
            message_count: self.messages.len(),
        }
    }

    /// Return the slice of messages eligible for AI transcript replay,
    /// respecting `transcript_start_index` (permission isolation boundary)
    /// and excluding `exclude_tail` newly appended messages.
    pub fn eligible_history_messages(&self, exclude_tail: usize) -> &[AiMessage] {
        let end = self.messages.len().saturating_sub(exclude_tail);
        let start = self.transcript_start_index.unwrap_or(0).min(end);
        &self.messages[start..end]
    }
}

pub fn now_iso() -> String {
    Utc::now().to_rfc3339()
}

fn sessions_dir(root: &Path) -> PathBuf {
    root.join("sessions")
}

fn validate_session_id(id: &str) -> Result<&str, String> {
    let trimmed = id.trim();
    if trimmed.is_empty()
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
        || trimmed.contains('\0')
    {
        return Err("Invalid session identifier.".to_owned());
    }
    Ok(trimmed)
}

fn session_file_path(root: &Path, id: &str) -> Result<PathBuf, String> {
    let safe_id = validate_session_id(id)?;
    Ok(sessions_dir(root).join(format!("{safe_id}.json")))
}

fn active_run_marker_path(root: &Path, id: &str) -> Result<PathBuf, String> {
    let safe_id = validate_session_id(id)?;
    Ok(sessions_dir(root).join(format!("{safe_id}.active")))
}

fn session_lock_path(root: &Path, id: &str) -> Result<PathBuf, String> {
    let safe_id = validate_session_id(id)?;
    Ok(sessions_dir(root).join(format!("{safe_id}.lock")))
}

#[cfg(unix)]
const FLOCK_LOCK_EX: i32 = 2;
#[cfg(unix)]
const FLOCK_LOCK_NB: i32 = 4;
#[cfg(unix)]
const FLOCK_LOCK_UN: i32 = 8;

#[cfg(unix)]
extern "C" {
    fn flock(fd: i32, operation: i32) -> i32;
}

/// Kernel-managed exclusive non-blocking OS file lock bound to `<session_id>.lock`.
/// Automatically released by the OS kernel on drop or abrupt process termination,
/// eliminating stale `.active` PID markers, TOCTOU deletion races, and PID reuse deadlocks.
pub struct SessionRunLock {
    #[cfg(unix)]
    file: fs::File,
    #[cfg(not(unix))]
    _file: fs::File,
}

#[cfg(unix)]
impl Drop for SessionRunLock {
    fn drop(&mut self) {
        use std::os::unix::io::AsRawFd;
        unsafe {
            let _ = flock(self.file.as_raw_fd(), FLOCK_LOCK_UN);
        }
    }
}

/// Acquire an exclusive non-blocking OS `flock` on `<session_id>.lock`.
pub fn acquire_session_run_lock(root: &Path, session_id: &str) -> Result<SessionRunLock, String> {
    let path = session_lock_path(root, session_id)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Failed to create sessions lock directory: {e}"))?;
    }
    let file = fs::OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .open(&path)
        .map_err(|e| format!("Failed to open session lock '{}': {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::io::AsRawFd;
        let rc = unsafe { flock(file.as_raw_fd(), FLOCK_LOCK_EX | FLOCK_LOCK_NB) };
        if rc != 0 {
            return Err(format!(
                "AI session '{session_id}' is currently locked by another active run."
            ));
        }
        Ok(SessionRunLock { file })
    }
    #[cfg(not(unix))]
    {
        Ok(SessionRunLock { _file: file })
    }
}

/// Probe whether `<session_id>.lock` is currently held by a live exclusive OS file lock.
pub fn is_session_lock_held(root: &Path, session_id: &str) -> bool {
    let Ok(path) = session_lock_path(root, session_id) else {
        return false;
    };
    if !path.exists() {
        return false;
    }
    let Ok(file) = fs::OpenOptions::new().read(true).write(true).open(&path) else {
        return false;
    };
    #[cfg(unix)]
    {
        use std::os::unix::io::AsRawFd;
        let rc = unsafe { flock(file.as_raw_fd(), FLOCK_LOCK_EX | FLOCK_LOCK_NB) };
        if rc == 0 {
            unsafe {
                let _ = flock(file.as_raw_fd(), FLOCK_LOCK_UN);
            }
            false
        } else {
            true
        }
    }
    #[cfg(not(unix))]
    {
        let _ = file;
        false
    }
}

#[derive(Serialize, Deserialize)]
struct ActiveRunMarker {
    pid: u32,
    run_id: u64,
}

#[cfg(unix)]
fn is_process_alive(pid: u32) -> bool {
    if pid == 0 {
        return false;
    }
    extern "C" {
        fn kill(pid: i32, sig: i32) -> i32;
    }
    // `kill(pid, 0)` returns 0 if process exists and is signalable, or -1 with EPERM if owned by another user.
    let rc = unsafe { kill(pid as i32, 0) };
    if rc == 0 {
        return true;
    }
    std::io::Error::last_os_error().raw_os_error() == Some(1) // EPERM
}

#[cfg(not(unix))]
fn is_process_alive(pid: u32) -> bool {
    pid == std::process::id()
}

pub fn write_active_run_marker(root: &Path, session_id: &str, run_id: u64) {
    let Ok(path) = active_run_marker_path(root, session_id) else {
        return;
    };
    let marker = ActiveRunMarker {
        pid: std::process::id(),
        run_id,
    };
    if let Ok(bytes) = serde_json::to_vec(&marker) {
        let _ = atomic_write(&path, &bytes);
    }
}

pub fn remove_active_run_marker(root: &Path, session_id: &str, run_id: u64) {
    let Ok(path) = active_run_marker_path(root, session_id) else {
        return;
    };
    let matches_owner = fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<ActiveRunMarker>(&raw).ok())
        .is_some_and(|m| m.pid == std::process::id() && m.run_id == run_id);
    if matches_owner {
        let _ = fs::remove_file(&path);
    }
}

/// Returns true if another still-alive Aexus-Note process currently owns an active run for `session_id`.
/// Primary mechanism: non-blocking OS `flock` probe on `<session_id>.lock` (immune to PID reuse & TOCTOU).
/// Fallback: cleans up any legacy `.active` markers left by older versions.
pub fn has_live_external_run_marker(root: &Path, session_id: &str) -> bool {
    if is_session_lock_held(root, session_id) {
        return true;
    }
    let Ok(path) = active_run_marker_path(root, session_id) else {
        return false;
    };
    let Ok(raw) = fs::read_to_string(&path) else {
        return false;
    };
    let Ok(marker) = serde_json::from_str::<ActiveRunMarker>(&raw) else {
        let _ = fs::remove_file(&path);
        return false;
    };
    if marker.pid == std::process::id() {
        return false;
    }
    if is_process_alive(marker.pid) {
        true
    } else {
        let _ = fs::remove_file(&path);
        false
    }
}

pub fn list_sessions(root: &Path) -> Vec<AiSessionSummary> {
    let dir = sessions_dir(root);
    let Ok(entries) = fs::read_dir(&dir) else {
        return Vec::new();
    };
    let mut summaries = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        if let Ok(raw) = fs::read_to_string(&path) {
            if let Ok(detail) = serde_json::from_str::<AiSessionDetail>(&raw) {
                summaries.push(detail.summary());
            }
        }
    }
    summaries.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
    summaries
}

pub fn get_session(root: &Path, id: &str) -> Result<AiSessionDetail, String> {
    let path = session_file_path(root, id)?;
    let raw = fs::read_to_string(&path)
        .map_err(|_| format!("AI session '{id}' not found."))?;
    serde_json::from_str::<AiSessionDetail>(&raw)
        .map_err(|e| format!("Failed to parse AI session '{id}': {e}"))
}

pub fn save_session(root: &Path, session: &AiSessionDetail) -> Result<(), String> {
    let _guard = session_io_lock().lock().ok();
    save_session_unlocked(root, session)
}

fn save_session_unlocked(root: &Path, session: &AiSessionDetail) -> Result<(), String> {
    let path = session_file_path(root, &session.id)?;
    let data = serde_json::to_string_pretty(session)
        .map_err(|e| format!("Failed to serialize AI session: {e}"))?;
    atomic_write(&path, data.as_bytes())
}

/// Atomically load, mutate, and persist an AI session under the session I/O lock
/// to prevent concurrent read-modify-write races between active turn workers and UI updates.
pub fn mutate_session<F>(root: &Path, id: &str, f: F) -> Result<AiSessionDetail, String>
where
    F: FnOnce(&mut AiSessionDetail),
{
    let _guard = session_io_lock().lock().ok();
    let mut session = get_session(root, id)?;
    f(&mut session);
    save_session_unlocked(root, &session)?;
    Ok(session)
}

/// Atomically inspect and conditionally mutate/persist an AI session under `session_io_lock()`.
/// If `f` returns `false`, the latest on-disk session is returned without rewriting disk.
/// If `f` returns `true` and persisting fails (e.g. read-only filesystem), the mutated in-memory
/// session is still returned via `Ok((session, Some(persist_err)))` so callers can handle degraded I/O
/// without ever returning a stale snapshot.
pub fn reconcile_session_atomic<F>(
    root: &Path,
    id: &str,
    f: F,
) -> Result<(AiSessionDetail, Option<String>), String>
where
    F: FnOnce(&mut AiSessionDetail) -> bool,
{
    let _guard = session_io_lock().lock().ok();
    let mut session = get_session(root, id)?;
    if f(&mut session) {
        let persist_err = save_session_unlocked(root, &session).err();
        return Ok((session, persist_err));
    }
    Ok((session, None))
}

#[cfg(test)]
pub fn create_session(
    root: &Path,
    title: Option<String>,
    engine_id: String,
    permission_profile_id: String,
    model: Option<String>,
    effort: Option<String>,
) -> Result<AiSessionDetail, String> {
    create_session_with_revision(
        root,
        title,
        engine_id,
        permission_profile_id,
        0,
        model,
        effort,
    )
}

pub fn create_session_with_revision(
    root: &Path,
    title: Option<String>,
    engine_id: String,
    permission_profile_id: String,
    policy_rule_revision: u64,
    model: Option<String>,
    effort: Option<String>,
) -> Result<AiSessionDetail, String> {
    let now = now_iso();
    let title = title
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "新会话".to_owned());
    let detail = AiSessionDetail {
        id: Uuid::new_v4().to_string(),
        title,
        engine_id,
        permission_profile_id,
        model: model.map(|s| s.trim().to_owned()).filter(|s| !s.is_empty()),
        effort: effort.map(|s| s.trim().to_owned()).filter(|s| !s.is_empty()),
        usage: None,
        external_session_id: None,
        transcript_start_index: None,
        policy_generation: 0,
        policy_rule_revision,
        created_at: now.clone(),
        updated_at: now,
        messages: Vec::new(),
    };
    save_session(root, &detail)?;
    Ok(detail)
}

#[cfg(test)]
pub fn update_session(
    root: &Path,
    id: &str,
    title: Option<String>,
    engine_id: Option<String>,
    permission_profile_id: Option<String>,
    model: Option<Option<String>>,
    effort: Option<Option<String>>,
) -> Result<AiSessionDetail, String> {
    update_session_with_revision(
        root,
        id,
        title,
        engine_id,
        permission_profile_id,
        None,
        model,
        effort,
    )
}

pub fn update_session_with_revision(
    root: &Path,
    id: &str,
    title: Option<String>,
    engine_id: Option<String>,
    permission_profile_id: Option<String>,
    permission_rule_revision: Option<u64>,
    model: Option<Option<String>>,
    effort: Option<Option<String>>,
) -> Result<AiSessionDetail, String> {
    mutate_session(root, id, |session| {
        if let Some(t) = title {
            let trimmed = t.trim();
            if !trimmed.is_empty() {
                session.title = trimmed.to_owned();
            }
        }
        let mut engine_changed = false;
        if let Some(next_engine) = engine_id {
            let trimmed = next_engine.trim();
            if !trimmed.is_empty() && trimmed != session.engine_id {
                session.engine_id = trimmed.to_owned();
                // Reset external session id when switching CLI engines to avoid cross-engine resume errors.
                session.external_session_id = None;
                engine_changed = true;
            }
        }
        if let Some(next_perm) = permission_profile_id {
            let trimmed = next_perm.trim();
            if !trimmed.is_empty() && trimmed != session.permission_profile_id {
                session.permission_profile_id = trimmed.to_owned();
                // Isolate prior conversation context when permission profile changes:
                // clear external CLI resume ID, advance transcript boundary, and bump policy_generation.
                session.external_session_id = None;
                session.policy_generation = session.policy_generation.saturating_add(1);
                session.policy_rule_revision = permission_rule_revision.unwrap_or(0);
                if !session.messages.is_empty() {
                    session.transcript_start_index = Some(session.messages.len());
                }
            }
        }
        if let Some(next_model) = model {
            session.model = next_model
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty());
        } else if engine_changed {
            // Clear stale model ID from previous engine unless explicitly provided in this update.
            session.model = None;
        }
        if let Some(next_effort) = effort {
            session.effort = next_effort
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty());
        } else if engine_changed {
            session.effort = None;
        }
        session.updated_at = now_iso();
    })
}

pub fn delete_session(root: &Path, id: &str) -> Result<(), String> {
    let path = session_file_path(root, id)?;
    if path.exists() {
        fs::remove_file(&path)
            .map_err(|e| format!("Failed to delete AI session '{id}': {e}"))?;
    }
    Ok(())
}

pub fn is_default_title(title: &str) -> bool {
    matches!(
        title.trim(),
        "" | "新会话" | "新对话" | "默认会话" | "New Session" | "New Chat" | "Untitled" | "Untitled Session"
    )
}

pub fn derive_title_from_prompt(prompt: &str) -> String {
    let first_line = prompt
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .unwrap_or("新会话");
    let mut title = String::new();
    for (idx, ch) in first_line.chars().enumerate() {
        if idx >= 28 {
            title.push('…');
            break;
        }
        title.push(ch);
    }
    title
}

/// Strictly enumerate all saved session JSON files without silently skipping unreadable files.
pub fn list_session_details_strict(root: &Path) -> Result<Vec<AiSessionDetail>, String> {
    let dir = sessions_dir(root);
    if !dir.exists() {
        return Ok(Vec::new());
    }
    let entries = fs::read_dir(&dir)
        .map_err(|e| format!("Failed to read sessions directory '{}': {e}", dir.display()))?;
    let mut details = Vec::new();
    for entry_res in entries {
        let entry = entry_res
            .map_err(|e| format!("Failed to read entry in sessions directory: {e}"))?;
        let path = entry.path();
        if path.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        let raw = fs::read_to_string(&path)
            .map_err(|e| format!("Failed to read session file '{}': {e}", path.display()))?;
        let detail = serde_json::from_str::<AiSessionDetail>(&raw)
            .map_err(|e| format!("Corrupted session file '{}': {e}", path.display()))?;
        details.push(detail);
    }
    Ok(details)
}

/// Isolate all saved sessions referencing `profile_id` whose `policy_rule_revision < target_revision`:
/// clears `external_session_id`, advances `transcript_start_index`, bumps `policy_generation`,
/// and updates `policy_rule_revision = target_revision`.
/// Uses strict session enumeration (never silently skips unreadable files), collects ALL affected
/// session IDs so callers can cancel active runs even on partial write failure, and returns
/// `(affected_session_ids, errors)`.
pub fn isolate_sessions_for_profile_revision(
    root: &Path,
    profile_id: &str,
    target_revision: u64,
) -> (Vec<String>, Vec<String>) {
    let target = profile_id.trim();
    if target.is_empty() {
        return (Vec::new(), Vec::new());
    }
    let dir = sessions_dir(root);
    if !dir.exists() {
        return (Vec::new(), Vec::new());
    }
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(err) => {
            return (
                Vec::new(),
                vec![format!("Failed to read sessions directory '{}': {err}", dir.display())],
            );
        }
    };

    let mut affected_ids = Vec::new();
    let mut errors = Vec::new();

    for entry_res in entries {
        let entry = match entry_res {
            Ok(e) => e,
            Err(err) => {
                errors.push(format!("Failed to read sessions directory entry: {err}"));
                continue;
            }
        };
        let path = entry.path();
        if path.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        let stem_id = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_owned();
        let raw = match fs::read_to_string(&path) {
            Ok(r) => r,
            Err(err) => {
                if !stem_id.is_empty() {
                    affected_ids.push(stem_id);
                }
                errors.push(format!("Failed to read session file '{}': {err}", path.display()));
                continue;
            }
        };
        let detail = match serde_json::from_str::<AiSessionDetail>(&raw) {
            Ok(d) => d,
            Err(err) => {
                if !stem_id.is_empty() {
                    affected_ids.push(stem_id);
                }
                errors.push(format!("Corrupted session file '{}': {err}", path.display()));
                continue;
            }
        };
        if detail.permission_profile_id == target && detail.policy_rule_revision < target_revision {
            affected_ids.push(detail.id.clone());
            if let Err(err) = mutate_session(root, &detail.id, |session| {
                if session.permission_profile_id == target
                    && session.policy_rule_revision < target_revision
                {
                    session.external_session_id = None;
                    session.policy_generation = session.policy_generation.saturating_add(1);
                    session.policy_rule_revision = target_revision;
                    if !session.messages.is_empty() {
                        session.transcript_start_index = Some(session.messages.len());
                    }
                    session.updated_at = now_iso();
                }
            }) {
                errors.push(format!(
                    "Failed to isolate session '{}' for policy revision {target_revision}: {err}",
                    detail.id
                ));
            }
        }
    }

    (affected_ids, errors)
}

pub const ROLLING_TRANSCRIPT_MAX_TURNS: usize = 12;
pub const ROLLING_TRANSCRIPT_MAX_CHARS: usize = 14_000;

/// Build a compact rolling transcript of recent conversation turns for stateless CLIs
/// or when continuing a session after switching engines.
pub fn format_rolling_transcript(messages: &[AiMessage], max_turns: usize, max_chars: usize) -> Option<String> {
    format_rolling_transcript_with_count(messages, max_turns, max_chars).0
}

/// Same as `format_rolling_transcript`, also returning the exact number of included messages
/// so `ai.context.preview` matches the outbound runner prompt 1:1.
/// Measures strictly in Unicode scalar characters (never UTF-8 bytes) and retains NEWEST
/// turns first, then restores chronological order while strictly guaranteeing `chars().count() <= max_chars`.
pub fn format_rolling_transcript_with_count(
    messages: &[AiMessage],
    max_turns: usize,
    max_chars: usize,
) -> (Option<String>, usize) {
    if max_turns == 0 || max_chars == 0 {
        return (None, 0);
    }
    let completed: Vec<&AiMessage> = messages
        .iter()
        .filter(|m| !m.content.trim().is_empty() && m.status.as_deref() != Some("streaming"))
        .collect();
    if completed.is_empty() {
        return (None, 0);
    }
    let start = completed.len().saturating_sub(max_turns);
    let window = &completed[start..];

    let mut kept_rev: Vec<String> = Vec::new();
    let mut used_chars = 0usize;
    const SEP_CHARS: usize = 2; // "\n\n"

    for msg in window.iter().rev() {
        let speaker = match msg.role.as_str() {
            "user" => "User",
            "assistant" => "Assistant",
            _ => "System",
        };
        let chunk = format!("{speaker}: {}", msg.content.trim());
        let chunk_chars = chunk.chars().count();
        let sep_cost = if kept_rev.is_empty() { 0 } else { SEP_CHARS };

        if used_chars + sep_cost + chunk_chars <= max_chars {
            kept_rev.push(chunk);
            used_chars += sep_cost + chunk_chars;
        } else {
            let budget = max_chars.saturating_sub(used_chars + sep_cost);
            // Always try to retain at least a truncated prefix of the newest message,
            // or an older message if meaningful budget (> 32 chars) remains.
            if budget >= 2 && (kept_rev.is_empty() || budget > 32) {
                let mut truncated: String = chunk.chars().take(budget.saturating_sub(1)).collect();
                truncated.push('…');
                kept_rev.push(truncated);
            }
            break;
        }
    }

    if kept_rev.is_empty() {
        return (None, 0);
    }
    kept_rev.reverse();
    let count = kept_rev.len();
    let joined = kept_rev.join("\n\n");
    if joined.trim().is_empty() {
        (None, 0)
    } else {
        (Some(joined), count)
    }
}
