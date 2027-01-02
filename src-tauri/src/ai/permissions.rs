use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::ai::{engines::atomic_write, sessions::AiContext};
use crate::routing::Store;

pub const FULL_ACCESS_PROFILE_ID: &str = "full-access";

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum PermissionMode {
    Full,
    Allowlist,
    Denylist,
    Readonly,
}

impl PermissionMode {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Full => "full",
            Self::Allowlist => "allowlist",
            Self::Denylist => "denylist",
            Self::Readonly => "readonly",
        }
    }
}

fn default_true() -> bool {
    true
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AiPermissionProfile {
    pub id: String,
    pub name: String,
    pub mode: PermissionMode,
    #[serde(default)]
    pub allowed_ids: Vec<String>,
    #[serde(default)]
    pub denied_ids: Vec<String>,
    #[serde(default = "default_true")]
    pub allow_cli_write: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub is_default: Option<bool>,
}

impl AiPermissionProfile {
    pub fn full_access_default() -> Self {
        Self {
            id: FULL_ACCESS_PROFILE_ID.to_owned(),
            name: "最高权限 (Full Access)".to_owned(),
            mode: PermissionMode::Full,
            allowed_ids: Vec::new(),
            denied_ids: Vec::new(),
            allow_cli_write: true,
            is_default: Some(true),
        }
    }

    pub fn effective_allow_cli_write(&self) -> bool {
        match self.mode {
            PermissionMode::Full => true,
            PermissionMode::Readonly => false,
            PermissionMode::Allowlist | PermissionMode::Denylist => self.allow_cli_write,
        }
    }
}

/// Normalized ID for permission comparisons.
/// Strips prefixes like `notes:`, `notion:`, `note:`, `drawio:`, `canvas:`, `folder:`, `map:`, `pad:`
/// and lowercases UUID/ASCII identifiers so comparisons are consistent across CLI/UI formats.
pub fn normalize_entity_id(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = trimmed
        .split_once(':')
        .map(|(prefix, rest)| {
            if matches!(
                prefix.to_ascii_lowercase().as_str(),
                "notes" | "notion" | "note" | "page" | "drawio" | "canvas" | "mindmap" | "topology" | "map" | "pad" | "folder"
            ) {
                rest.trim()
            } else {
                trimmed
            }
        })
        .unwrap_or(trimmed);
    stripped.to_ascii_lowercase()
}

fn clean_id_list(ids: Vec<String>) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for raw in ids {
        let trimmed = raw.trim().to_owned();
        if trimmed.is_empty() {
            continue;
        }
        let key = normalize_entity_id(&trimmed);
        if seen.insert(key) {
            out.push(trimmed);
        }
    }
    out
}

fn permissions_path(root: &Path) -> PathBuf {
    root.join("permissions.json")
}

pub fn list_profiles(root: &Path) -> Vec<AiPermissionProfile> {
    let path = permissions_path(root);
    let mut profiles: Vec<AiPermissionProfile> = fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<AiPermissionProfile>>(&raw).ok())
        .unwrap_or_default();

    // Ensure full-access default profile is always present and positioned first.
    if let Some(pos) = profiles.iter().position(|p| p.id == FULL_ACCESS_PROFILE_ID) {
        let mut default_prof = profiles.remove(pos);
        default_prof.mode = PermissionMode::Full;
        default_prof.allow_cli_write = true;
        default_prof.is_default = Some(true);
        profiles.insert(0, default_prof);
    } else {
        profiles.insert(0, AiPermissionProfile::full_access_default());
    }

    profiles
}

pub fn get_profile(root: &Path, id: &str) -> AiPermissionProfile {
    let profiles = list_profiles(root);
    profiles
        .into_iter()
        .find(|p| p.id == id)
        .unwrap_or_else(AiPermissionProfile::full_access_default)
}

pub fn save_profile(root: &Path, mut profile: AiPermissionProfile) -> Result<Vec<AiPermissionProfile>, String> {
    if profile.id.trim().is_empty() {
        profile.id = format!("perm-{}", &uuid::Uuid::new_v4().simple().to_string()[..12]);
    } else {
        profile.id = profile.id.trim().to_owned();
    }
    if profile.name.trim().is_empty() {
        return Err("Permission profile name is required.".to_owned());
    }
    profile.name = profile.name.trim().to_owned();
    profile.allowed_ids = clean_id_list(profile.allowed_ids);
    profile.denied_ids = clean_id_list(profile.denied_ids);

    if profile.id == FULL_ACCESS_PROFILE_ID {
        profile.mode = PermissionMode::Full;
        profile.allowed_ids.clear();
        profile.denied_ids.clear();
        profile.allow_cli_write = true;
        profile.is_default = Some(true);
    } else {
        profile.is_default = None;
        if profile.mode == PermissionMode::Readonly {
            profile.allow_cli_write = false;
        }
    }

    let mut profiles = list_profiles(root);
    if let Some(existing) = profiles.iter_mut().find(|p| p.id == profile.id) {
        *existing = profile;
    } else {
        profiles.push(profile);
    }

    persist_profiles(root, &profiles)?;
    Ok(profiles)
}

pub fn delete_profile(root: &Path, id: &str) -> Result<Vec<AiPermissionProfile>, String> {
    let trimmed = id.trim();
    if trimmed == FULL_ACCESS_PROFILE_ID {
        return Err("Cannot delete the default Full Access permission profile.".to_owned());
    }
    let mut profiles = list_profiles(root);
    let before = profiles.len();
    profiles.retain(|p| p.id != trimmed);
    if profiles.len() == before {
        return Err(format!("Permission profile '{trimmed}' not found."));
    }
    persist_profiles(root, &profiles)?;
    Ok(profiles)
}

fn persist_profiles(root: &Path, profiles: &[AiPermissionProfile]) -> Result<(), String> {
    fs::create_dir_all(root)
        .map_err(|e| format!("Failed to create AI config directory: {e}"))?;
    let data = serde_json::to_string_pretty(profiles)
        .map_err(|e| format!("Failed to serialize permission profiles: {e}"))?;
    atomic_write(&permissions_path(root), data.as_bytes())
}

/// Resolved effective policy with folder-descendant expansion so selecting a Folder
/// in `allowedIds` or `deniedIds` automatically covers every Note/Page/Subfolder inside it.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResolvedPermissionPolicy {
    pub id: String,
    pub name: String,
    pub mode: PermissionMode,
    pub allowed_ids: Vec<String>,
    pub denied_ids: Vec<String>,
    pub allow_cli_write: bool,
}

impl ResolvedPermissionPolicy {
    pub fn from_profile(profile: &AiPermissionProfile) -> Self {
        Self {
            id: profile.id.clone(),
            name: profile.name.clone(),
            mode: profile.mode,
            allowed_ids: profile.allowed_ids.iter().map(|s| normalize_entity_id(s)).collect(),
            denied_ids: profile.denied_ids.iter().map(|s| normalize_entity_id(s)).collect(),
            allow_cli_write: profile.effective_allow_cli_write(),
        }
    }

    /// Expand folder IDs using live workspace store metadata so folder permissions cascade
    /// recursively to child folders, notes, workspace pages, canvases, and maps.
    pub fn from_profile_with_store(profile: &AiPermissionProfile, store: &Store) -> Self {
        let mut policy = Self::from_profile(profile);
        if !matches!(policy.mode, PermissionMode::Allowlist | PermissionMode::Denylist) {
            return policy;
        }
        let hierarchy = collect_workspace_hierarchy(store);
        if policy.mode == PermissionMode::Allowlist {
            policy.allowed_ids = expand_with_descendants(&policy.allowed_ids, &hierarchy);
        } else if policy.mode == PermissionMode::Denylist {
            policy.denied_ids = expand_with_descendants(&policy.denied_ids, &hierarchy);
        }
        policy
    }

    pub fn is_item_allowed(&self, item_id: &str) -> bool {
        let norm = normalize_entity_id(item_id);
        if norm.is_empty() {
            return true;
        }
        match self.mode {
            PermissionMode::Full | PermissionMode::Readonly => true,
            PermissionMode::Allowlist => self.allowed_ids.iter().any(|id| id == &norm),
            PermissionMode::Denylist => !self.denied_ids.iter().any(|id| id == &norm),
        }
    }
}

fn collect_workspace_hierarchy(store: &Store) -> HashMap<String, Vec<String>> {
    let mut children_by_parent: HashMap<String, Vec<String>> = HashMap::new();

    let mut link = |parent: Option<&str>, child: Option<&str>| {
        if let (Some(p), Some(c)) = (parent, child) {
            let pn = normalize_entity_id(p);
            let cn = normalize_entity_id(c);
            if !pn.is_empty() && !cn.is_empty() && pn != cn {
                children_by_parent.entry(pn).or_default().push(cn);
            }
        }
    };

    // Folders (Notes/Pages folders, Pad folders, and Map/Topology folders)
    for op in ["folder.list", "canvas.folder.list", "topology.folder.list"] {
        if let Ok(Value::Array(folders)) = store.execute_core(op, json!({})) {
            for f in folders {
                link(f.get("parentId").and_then(Value::as_str), f.get("id").and_then(Value::as_str));
            }
        }
    }
    // Notes
    if let Ok(Value::Array(notes)) = store.execute_core("note.list", json!({})) {
        for n in notes {
            link(n.get("folderId").and_then(Value::as_str), n.get("id").and_then(Value::as_str));
        }
    }
    // Workspace pages
    if let Ok(Value::Array(pages)) = store.execute_core("pages.list", json!({})) {
        for p in pages {
            link(p.get("folderId").and_then(Value::as_str), p.get("id").and_then(Value::as_str));
            link(p.get("parentId").and_then(Value::as_str), p.get("id").and_then(Value::as_str));
        }
    }
    // Canvases / Pads (cover folderId, padFolderId, parentDiagramId, parentId)
    if let Ok(Value::Array(canvases)) = store.execute_core("canvas.list", json!({})) {
        for c in canvases {
            let id = c.get("id").and_then(Value::as_str);
            link(c.get("folderId").and_then(Value::as_str), id);
            link(c.get("padFolderId").and_then(Value::as_str), id);
            link(c.get("parentDiagramId").and_then(Value::as_str), id);
            link(c.get("parentId").and_then(Value::as_str), id);
        }
    }
    // Topology Maps & Mindmaps (cover topology.list + mindmap.list, folderId, parentMapId, parentId)
    for op in ["topology.list", "mindmap.list"] {
        if let Ok(Value::Array(maps)) = store.execute_core(op, json!({})) {
            for m in maps {
                let id = m.get("id").and_then(Value::as_str);
                link(m.get("folderId").and_then(Value::as_str), id);
                link(m.get("parentMapId").and_then(Value::as_str), id);
                link(m.get("parentId").and_then(Value::as_str), id);
            }
        }
    }

    children_by_parent
}

pub(crate) fn expand_with_descendants(
    seed_ids: &[String],
    children_by_parent: &HashMap<String, Vec<String>>,
) -> Vec<String> {
    let mut visited: HashSet<String> = HashSet::new();
    let mut stack: Vec<String> = Vec::new();
    for id in seed_ids {
        let norm = normalize_entity_id(id);
        if visited.insert(norm.clone()) {
            stack.push(norm);
        }
    }
    while let Some(current) = stack.pop() {
        if let Some(children) = children_by_parent.get(&current) {
            for child in children {
                if visited.insert(child.clone()) {
                    stack.push(child.clone());
                }
            }
        }
    }
    let mut out: Vec<String> = visited.into_iter().collect();
    out.sort();
    out
}

#[derive(Clone, Debug)]
pub struct ContextGateOutcome {
    pub sanitized_context: Option<AiContext>,
    pub blocked: bool,
    pub block_notice: Option<String>,
}

/// Layer-1 Permission Enforcement: Context Gate.
/// Strictly verifies whether `context.item_id` is permitted by `policy`.
/// If blocked, strips all page/selection text and emits a mandatory policy notice.
pub fn evaluate_context_gate(
    policy: &ResolvedPermissionPolicy,
    context: Option<AiContext>,
) -> ContextGateOutcome {
    let Some(mut ctx) = context else {
        return ContextGateOutcome {
            sanitized_context: None,
            blocked: false,
            block_notice: None,
        };
    };

    if let Some(ref item_id) = ctx.item_id {
        if !item_id.trim().is_empty() && !policy.is_item_allowed(item_id) {
            let blocked_id = item_id.clone();
            ctx.selected_text = None;
            ctx.selected_summary = None;
            ctx.attach_page = false;
            ctx.attach_selection = false;
            let notice = format!(
                "[PERMISSION POLICY NOTICE] Access to the currently open page (itemId: {blocked_id}) is RESTRICTED by the active permission profile \"{}\" (mode: {}). Page content and text selection have been withheld. Do NOT attempt to read or modify this item.",
                policy.name,
                policy.mode.as_str()
            );
            return ContextGateOutcome {
                sanitized_context: Some(ctx),
                blocked: true,
                block_notice: Some(notice),
            };
        }
    }

    // Even when allowed, respect explicit user toggles for attachPage / attachSelection.
    if !ctx.attach_selection {
        ctx.selected_text = None;
        ctx.selected_summary = None;
    }

    ContextGateOutcome {
        sanitized_context: Some(ctx),
        blocked: false,
        block_notice: None,
    }
}
