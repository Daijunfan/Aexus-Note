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

pub fn load_profiles_strict(root: &Path) -> Result<Vec<AiPermissionProfile>, String> {
    let path = permissions_path(root);
    let mut profiles: Vec<AiPermissionProfile> = if !path.exists() {
        Vec::new()
    } else {
        let raw = fs::read_to_string(&path).map_err(|e| {
            format!(
                "Permission profiles file '{}' is unreadable; refusing to grant access: {e}",
                path.display()
            )
        })?;
        serde_json::from_str::<Vec<AiPermissionProfile>>(&raw).map_err(|e| {
            format!(
                "Permission profiles file '{}' is corrupted; refusing to fall back to Full Access: {e}",
                path.display()
            )
        })?
    };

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

    Ok(profiles)
}

#[cfg(test)]
pub fn list_profiles(root: &Path) -> Vec<AiPermissionProfile> {
    load_profiles_strict(root).unwrap_or_else(|_| vec![fail_closed_readonly_profile("corrupt-permissions")])
}

#[cfg(test)]
pub fn fail_closed_readonly_profile(reason_id: &str) -> AiPermissionProfile {
    AiPermissionProfile {
        id: reason_id.to_owned(),
        name: "受限只读 (Fail-Closed Readonly)".to_owned(),
        mode: PermissionMode::Readonly,
        allowed_ids: Vec::new(),
        denied_ids: Vec::new(),
        allow_cli_write: false,
        is_default: None,
    }
}

/// Strictly resolve a permission profile by ID. Fails closed on corrupt storage or missing ID
/// so an unresolved profile NEVER silently upgrades to Full Access.
pub fn resolve_profile_strict(root: &Path, id: &str) -> Result<AiPermissionProfile, String> {
    let trimmed = id.trim();
    if trimmed.is_empty() {
        return Err(
            "Permission profile ID is empty; refusing to grant Full Access. Select a valid permission profile."
                .to_owned(),
        );
    }
    let profiles = load_profiles_strict(root)?;
    profiles.into_iter().find(|p| p.id == trimmed).ok_or_else(|| {
        format!(
            "Permission profile '{trimmed}' was not found; refusing to fall back to Full Access. Select a valid permission profile."
        )
    })
}

fn effective_rules_changed(old: &AiPermissionProfile, next: &AiPermissionProfile) -> bool {
    if old.mode != next.mode || old.effective_allow_cli_write() != next.effective_allow_cli_write() {
        return true;
    }
    let norm_set = |ids: &[String]| -> HashSet<String> {
        ids.iter().map(|s| normalize_entity_id(s)).collect()
    };
    norm_set(&old.allowed_ids) != norm_set(&next.allowed_ids)
        || norm_set(&old.denied_ids) != norm_set(&next.denied_ids)
}

#[cfg(test)]
pub fn save_profile(root: &Path, profile: AiPermissionProfile) -> Result<Vec<AiPermissionProfile>, String> {
    save_profile_with_affected_sessions(root, profile).map(|(profiles, _)| profiles)
}

/// Persist a permission profile and, when an existing profile's effective rules change,
/// isolate all sessions referencing that profile (clearing external_session_id, advancing
/// transcript_start_index, and bumping policy_generation). Returns `(profiles, affected_session_ids)`.
pub fn save_profile_with_affected_sessions(
    root: &Path,
    mut profile: AiPermissionProfile,
) -> Result<(Vec<AiPermissionProfile>, Vec<String>), String> {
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

    let profile_id = profile.id.clone();
    let mut profiles = load_profiles_strict(root)?;
    let mut rules_changed = false;
    if let Some(existing) = profiles.iter_mut().find(|p| p.id == profile.id) {
        rules_changed = effective_rules_changed(existing, &profile);
        *existing = profile;
    } else {
        profiles.push(profile);
    }

    persist_profiles(root, &profiles)?;
    let affected = if rules_changed {
        crate::ai::sessions::isolate_sessions_for_profile(root, &profile_id)?
    } else {
        Vec::new()
    };
    Ok((profiles, affected))
}

#[cfg(test)]
pub fn delete_profile(root: &Path, id: &str) -> Result<Vec<AiPermissionProfile>, String> {
    delete_profile_with_replacement(root, id, None)
}

pub fn delete_profile_with_replacement(
    root: &Path,
    id: &str,
    replacement_profile_id: Option<&str>,
) -> Result<Vec<AiPermissionProfile>, String> {
    let trimmed = id.trim();
    if trimmed == FULL_ACCESS_PROFILE_ID {
        return Err("Cannot delete the default Full Access permission profile.".to_owned());
    }
    let mut profiles = load_profiles_strict(root)?;
    let exists = profiles.iter().any(|p| p.id == trimmed);
    if !exists {
        return Err(format!("Permission profile '{trimmed}' not found."));
    }

    // Fail closed if any saved sessions still reference this profile unless an explicit replacement is given.
    let referencing: Vec<String> = crate::ai::sessions::list_sessions(root)
        .into_iter()
        .filter(|s| s.permission_profile_id == trimmed)
        .map(|s| s.id)
        .collect();
    if !referencing.is_empty() {
        let Some(repl) = replacement_profile_id.map(str::trim).filter(|s| !s.is_empty()) else {
            return Err(format!(
                "Permission profile '{trimmed}' is currently assigned to {} session(s). Reassign those sessions or specify replacementProfileId before deleting.",
                referencing.len()
            ));
        };
        if repl == trimmed {
            return Err("replacementProfileId cannot be the profile being deleted.".to_owned());
        }
        if !profiles.iter().any(|p| p.id == repl) {
            return Err(format!("Replacement permission profile '{repl}' not found."));
        }
        // Propagate every session reassignment failure so deletion aborts before removing the profile!
        for sid in referencing {
            crate::ai::sessions::update_session(
                root,
                &sid,
                None,
                None,
                Some(repl.to_owned()),
                None,
                None,
            )
            .map_err(|e| {
                format!(
                    "Failed to reassign session '{sid}' to replacement profile '{repl}'; aborting profile deletion: {e}"
                )
            })?;
        }
    }

    profiles.retain(|p| p.id != trimmed);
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
    // Notes (folderId + nested parentNoteId / parentPageId)
    if let Ok(Value::Array(notes)) = store.execute_core("note.list", json!({})) {
        for n in notes {
            let id = n.get("id").and_then(Value::as_str);
            link(n.get("folderId").and_then(Value::as_str), id);
            link(n.get("parentNoteId").and_then(Value::as_str), id);
            link(n.get("parentPageId").and_then(Value::as_str), id);
        }
    }
    // Workspace pages (folderId + parentId + parentPageId + parentNoteId)
    if let Ok(Value::Array(pages)) = store.execute_core("pages.list", json!({})) {
        for p in pages {
            let id = p.get("id").and_then(Value::as_str);
            link(p.get("folderId").and_then(Value::as_str), id);
            link(p.get("parentId").and_then(Value::as_str), id);
            link(p.get("parentPageId").and_then(Value::as_str), id);
            link(p.get("parentNoteId").and_then(Value::as_str), id);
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

/// Check live store lock state for a note or workspace page.
/// Returns `true` if the item is currently locked and NOT unlocked in this session.
pub fn is_item_locked(store: &Store, item_id: &str) -> bool {
    let trimmed = item_id.trim();
    if trimmed.is_empty() {
        return false;
    }
    if let Ok(note) = store.execute_core("note.get", json!({ "id": trimmed })) {
        if note.get("isLocked").and_then(Value::as_bool) == Some(true)
            && note.get("isUnlocked").and_then(Value::as_bool) != Some(true)
        {
            return true;
        }
    }
    if let Ok(page) = store.execute_core("pages.get", json!({ "id": trimmed })) {
        if page.pointer("/properties/isLocked").and_then(Value::as_str) == Some("1") {
            return true;
        }
        if let Some(linked_note_id) = page
            .get("linkedNoteId")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            if let Ok(note) = store.execute_core("note.get", json!({ "id": linked_note_id })) {
                if note.get("isLocked").and_then(Value::as_bool) == Some(true)
                    && note.get("isUnlocked").and_then(Value::as_bool) != Some(true)
                {
                    return true;
                }
            }
        }
    }
    false
}

/// Layer-1 Permission + Lock State Enforcement: Context Gate with live Store check.
/// Blocks locked notes/pages AND unverifiable selection-only attachments (missing source `itemId`)
/// BEFORE accepting either page content OR previously captured selection text.
pub fn evaluate_context_gate_with_store(
    policy: &ResolvedPermissionPolicy,
    store: &Store,
    context: Option<AiContext>,
) -> ContextGateOutcome {
    if let Some(mut ctx) = context.clone() {
        let has_selection_text = ctx.attach_selection
            && ctx
                .selected_text
                .as_deref()
                .is_some_and(|s| !s.trim().is_empty());
        let item_id_clean = ctx
            .item_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());

        if let Some(item_id) = item_id_clean {
            if is_item_locked(store, item_id) {
                let locked_id = item_id.to_owned();
                ctx.selected_text = None;
                ctx.selected_summary = None;
                ctx.attach_page = false;
                ctx.attach_selection = false;
                let notice = format!(
                    "[LOCKED NOTE NOTICE] Access to the currently open item (itemId: {locked_id}) is BLOCKED because it is LOCKED. Page content and text selection have been withheld. Unlock the note before sharing it with AI."
                );
                return ContextGateOutcome {
                    sanitized_context: Some(ctx),
                    blocked: true,
                    block_notice: Some(notice),
                };
            }
        } else if has_selection_text {
            // Selection without a verifiable source itemId cannot be validated against
            // lock state or allowlist/denylist policies — fail closed and strip selection.
            ctx.selected_text = None;
            ctx.selected_summary = None;
            ctx.attach_selection = false;
            ctx.attach_page = false;
            let notice = "[UNVERIFIED SELECTION NOTICE] Attached text selection was withheld because its source itemId is missing and cannot be verified against note lock state or the active permission profile.".to_owned();
            return ContextGateOutcome {
                sanitized_context: Some(ctx),
                blocked: true,
                block_notice: Some(notice),
            };
        }
    }
    evaluate_context_gate(policy, context)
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
