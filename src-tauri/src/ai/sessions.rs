use std::{
    fs,
    path::{Path, PathBuf},
};

use chrono::Utc;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::ai::engines::atomic_write;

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
pub struct AiMessage {
    pub id: String,
    pub role: String, // "user" | "assistant" | "system"
    pub content: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub engine_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context: Option<AiContext>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub status: Option<String>, // "streaming" | "done" | "error" | "cancelled"
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiSessionSummary {
    pub id: String,
    pub title: String,
    pub engine_id: String,
    pub permission_profile_id: String,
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
    #[serde(skip_serializing_if = "Option::is_none")]
    pub external_session_id: Option<String>,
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
            updated_at: self.updated_at.clone(),
            created_at: self.created_at.clone(),
            message_count: self.messages.len(),
        }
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
    let path = session_file_path(root, &session.id)?;
    let data = serde_json::to_string_pretty(session)
        .map_err(|e| format!("Failed to serialize AI session: {e}"))?;
    atomic_write(&path, data.as_bytes())
}

pub fn create_session(
    root: &Path,
    title: Option<String>,
    engine_id: String,
    permission_profile_id: String,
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
        external_session_id: None,
        created_at: now.clone(),
        updated_at: now,
        messages: Vec::new(),
    };
    save_session(root, &detail)?;
    Ok(detail)
}

pub fn update_session(
    root: &Path,
    id: &str,
    title: Option<String>,
    engine_id: Option<String>,
    permission_profile_id: Option<String>,
) -> Result<AiSessionDetail, String> {
    let mut session = get_session(root, id)?;
    if let Some(t) = title {
        let trimmed = t.trim();
        if !trimmed.is_empty() {
            session.title = trimmed.to_owned();
        }
    }
    if let Some(next_engine) = engine_id {
        let trimmed = next_engine.trim();
        if !trimmed.is_empty() && trimmed != session.engine_id {
            session.engine_id = trimmed.to_owned();
            // Reset external session id when switching CLI engines to avoid cross-engine resume errors.
            session.external_session_id = None;
        }
    }
    if let Some(next_perm) = permission_profile_id {
        let trimmed = next_perm.trim();
        if !trimmed.is_empty() {
            session.permission_profile_id = trimmed.to_owned();
        }
    }
    session.updated_at = now_iso();
    save_session(root, &session)?;
    Ok(session)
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

/// Build a compact rolling transcript of recent conversation turns for stateless CLIs
/// or when continuing a session after switching engines.
pub fn format_rolling_transcript(messages: &[AiMessage], max_turns: usize, max_chars: usize) -> Option<String> {
    let completed: Vec<&AiMessage> = messages
        .iter()
        .filter(|m| !m.content.trim().is_empty() && m.status.as_deref() != Some("streaming"))
        .collect();
    if completed.is_empty() {
        return None;
    }
    let start = completed.len().saturating_sub(max_turns);
    let mut buf = String::new();
    for msg in &completed[start..] {
        let speaker = match msg.role.as_str() {
            "user" => "User",
            "assistant" => "Assistant",
            _ => "System",
        };
        let chunk = format!("{speaker}: {}\n\n", msg.content.trim());
        if buf.len() + chunk.len() > max_chars {
            let remaining = max_chars.saturating_sub(buf.len());
            if remaining > 32 {
                let truncated: String = chunk.chars().take(remaining).collect();
                buf.push_str(&truncated);
                buf.push_str("…\n");
            }
            break;
        }
        buf.push_str(&chunk);
    }
    if buf.trim().is_empty() {
        None
    } else {
        Some(buf.trim().to_owned())
    }
}
