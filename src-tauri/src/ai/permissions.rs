use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::ai::{engines::atomic_write, sessions::AiContext};
use crate::routing::Store;

pub const FULL_ACCESS_PROFILE_ID: &str = "full-access";

/// Process-wide mutex serializing permission profile rule mutations (`save_profile`, `delete_profile`)
/// with session send policy resolution + `RunTracker` registration so concurrent saves always produce
/// strictly monotonic `rule_revision` values and concurrent sends can NEVER slip past cancellation.
pub(crate) fn policy_lock() -> &'static Mutex<()> {
    static LOCK: OnceLock<Mutex<()>> = OnceLock::new();
    LOCK.get_or_init(|| Mutex::new(()))
}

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
    /// Monotonic revision incremented every time effective rules change so partial/failed
    /// session isolations are ALWAYS retried and never skipped on repeat saves or sends.
    #[serde(default)]
    pub rule_revision: u64,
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
            rule_revision: 0,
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

/// Strip known entity prefixes (`notes:`, `notion:`, `note:`, `page:`, `drawio:`, `canvas:`,
/// `mindmap:`, `topology:`, `map:`, `pad:`, `folder:`) while preserving original case for store lookups.
pub fn strip_entity_prefix(raw: &str) -> &str {
    let trimmed = raw.trim();
    trimmed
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
        .unwrap_or(trimmed)
}

/// Normalized ID for permission comparisons.
/// Strips prefixes like `notes:`, `notion:`, `note:`, `drawio:`, `canvas:`, `folder:`, `map:`, `pad:`
/// and lowercases UUID/ASCII identifiers so comparisons are consistent across CLI/UI formats.
pub fn normalize_entity_id(raw: &str) -> String {
    strip_entity_prefix(raw).to_ascii_lowercase()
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
        rule_revision: 0,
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

pub struct ProfileSaveOutcome {
    pub profile_id: String,
    pub rule_revision: u64,
    pub profiles: Vec<AiPermissionProfile>,
    #[cfg_attr(not(test), allow(dead_code))]
    pub affected_sessions: Vec<String>,
    pub isolation_errors: Vec<String>,
}

#[cfg(test)]
pub fn save_profile(root: &Path, profile: AiPermissionProfile) -> Result<Vec<AiPermissionProfile>, String> {
    let outcome = save_profile_with_affected_sessions(root, profile)?;
    if !outcome.isolation_errors.is_empty() {
        return Err(outcome.isolation_errors.join("; "));
    }
    Ok(outcome.profiles)
}

/// Persist a permission profile with a monotonic `rule_revision` whenever effective rules change,
/// and converge ALL referencing sessions whose `policy_rule_revision < rule_revision`.
/// Serialized under `policy_lock()` so concurrent saves strictly increment `rule_revision` and
/// cannot race with `handle_session_send` run registration.
pub fn save_profile_with_affected_sessions(
    root: &Path,
    mut profile: AiPermissionProfile,
) -> Result<ProfileSaveOutcome, String> {
    let _policy_guard = policy_lock().lock().unwrap_or_else(|e| e.into_inner());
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
    let target_revision = if let Some(existing) = profiles.iter_mut().find(|p| p.id == profile.id) {
        let next_rev = if effective_rules_changed(existing, &profile) {
            existing.rule_revision.saturating_add(1)
        } else {
            existing.rule_revision
        };
        profile.rule_revision = next_rev;
        *existing = profile;
        next_rev
    } else {
        profile.rule_revision = 0;
        profiles.push(profile);
        0
    };

    persist_profiles(root, &profiles)?;
    let (affected_sessions, isolation_errors) = if target_revision > 0 {
        crate::ai::sessions::isolate_sessions_for_profile_revision(root, &profile_id, target_revision)
    } else {
        (Vec::new(), Vec::new())
    };
    Ok(ProfileSaveOutcome {
        profile_id,
        rule_revision: target_revision,
        profiles,
        affected_sessions,
        isolation_errors,
    })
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
    let _policy_guard = policy_lock().lock().unwrap_or_else(|e| e.into_inner());
    let trimmed = id.trim();
    if trimmed == FULL_ACCESS_PROFILE_ID {
        return Err("Cannot delete the default Full Access permission profile.".to_owned());
    }
    let mut profiles = load_profiles_strict(root)?;
    let exists = profiles.iter().any(|p| p.id == trimmed);
    if !exists {
        return Err(format!("Permission profile '{trimmed}' not found."));
    }

    // Strict enumeration: never silently ignore unreadable session files during deletion.
    let referencing: Vec<String> = crate::ai::sessions::list_session_details_strict(root)?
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
        let repl_revision = profiles
            .iter()
            .find(|p| p.id == repl)
            .map(|p| p.rule_revision)
            .ok_or_else(|| format!("Replacement permission profile '{repl}' not found."))?;
        // Propagate every session reassignment failure so deletion aborts before removing the profile!
        for sid in referencing {
            crate::ai::sessions::update_session_with_revision(
                root,
                &sid,
                None,
                None,
                Some(repl.to_owned()),
                Some(repl_revision),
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
    #[serde(default)]
    pub rule_revision: u64,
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
            rule_revision: profile.rule_revision,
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
    // Notes (folderId + nested parentNoteId / parentPageId; includeDeleted so trashed items in denied folders cascade)
    if let Ok(Value::Array(notes)) = store.execute_core("note.list", json!({ "includeDeleted": true })) {
        for n in notes {
            let id = n.get("id").and_then(Value::as_str);
            link(n.get("folderId").and_then(Value::as_str), id);
            link(n.get("parentNoteId").and_then(Value::as_str), id);
            link(n.get("parentPageId").and_then(Value::as_str), id);
        }
    }
    // Workspace pages (folderId + parentId + parentPageId + parentNoteId + linkedNoteId; includeDeleted)
    if let Ok(Value::Array(pages)) = store.execute_core("pages.list", json!({ "includeDeleted": true })) {
        for p in pages {
            let id = p.get("id").and_then(Value::as_str);
            link(p.get("folderId").and_then(Value::as_str), id);
            link(p.get("parentId").and_then(Value::as_str), id);
            link(p.get("parentPageId").and_then(Value::as_str), id);
            link(p.get("parentNoteId").and_then(Value::as_str), id);
            link(p.get("linkedNoteId").and_then(Value::as_str), id);
        }
    }
    // Canvases / Pads (folderId, padFolderId, parentDiagramId, parentId, pairedNoteId, linkedNoteId)
    if let Ok(Value::Array(canvases)) = store.execute_core("canvas.list", json!({})) {
        for c in canvases {
            let id = c.get("id").and_then(Value::as_str);
            link(c.get("folderId").and_then(Value::as_str), id);
            link(c.get("padFolderId").and_then(Value::as_str), id);
            link(c.get("parentDiagramId").and_then(Value::as_str), id);
            link(c.get("parentId").and_then(Value::as_str), id);
            link(c.get("pairedNoteId").and_then(Value::as_str), id);
            link(c.get("linkedNoteId").and_then(Value::as_str), id);
            // Also link paired/linked note back under the pad if pad is granted/denied
            link(id, c.get("subDiagramId").and_then(Value::as_str));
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
    // Attachments (noteId / pageId -> attachment id)
    if let Ok(Value::Array(attachments)) = store.execute_core("attachment.list", json!({})) {
        for att in attachments {
            let id = att.get("id").and_then(Value::as_str);
            link(att.get("noteId").and_then(Value::as_str), id);
            link(att.get("pageId").and_then(Value::as_str), id);
            link(att.get("folderId").and_then(Value::as_str), id);
        }
    }
    // Workspace databases & items (folderId / pageId / parentNoteId / noteId -> databaseId -> itemId)
    if let Ok(Value::Array(databases)) = store.execute_core("workspace.database.list", json!({ "includeDeleted": true })) {
        for db in databases {
            let db_id = db.get("id").and_then(Value::as_str);
            link(db.get("folderId").and_then(Value::as_str), db_id);
            link(db.get("pageId").and_then(Value::as_str), db_id);
            link(db.get("parentNoteId").and_then(Value::as_str), db_id);
            link(db.get("noteId").and_then(Value::as_str), db_id);
            link(db.get("parentPageId").and_then(Value::as_str), db_id);
            if let Some(did) = db_id {
                if let Ok(Value::Array(items)) =
                    store.execute_core("workspace.item.list", json!({ "databaseId": did }))
                {
                    for item in items {
                        let iid = item.get("id").and_then(Value::as_str);
                        link(Some(did), iid);
                        link(item.get("noteId").and_then(Value::as_str), iid);
                        link(item.get("pageId").and_then(Value::as_str), iid);
                    }
                }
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SourceResolution {
    VerifiedUnlocked,
    Locked,
    Unresolved,
}

fn execute_get_by_normalized_id(store: &Store, op: &str, raw_id: &str) -> Option<Value> {
    let stripped = strip_entity_prefix(raw_id);
    if stripped.is_empty() {
        return None;
    }
    if let Ok(val) = store.execute_core(op, json!({ "id": stripped })) {
        return Some(val);
    }
    let upper = stripped.to_ascii_uppercase();
    if upper != stripped {
        if let Ok(val) = store.execute_core(op, json!({ "id": upper })) {
            return Some(val);
        }
    }
    let lower = normalize_entity_id(raw_id);
    if lower != stripped && lower != upper {
        if let Ok(val) = store.execute_core(op, json!({ "id": lower })) {
            return Some(val);
        }
    }
    None
}

fn check_note_resolution(store: &Store, item_id: &str) -> Option<SourceResolution> {
    let note = execute_get_by_normalized_id(store, "note.get", item_id)?;
    if note.get("isDeleted").and_then(Value::as_bool) == Some(true) {
        return Some(SourceResolution::Unresolved);
    }
    if note.get("isLocked").and_then(Value::as_bool) == Some(true)
        && note.get("isUnlocked").and_then(Value::as_bool) != Some(true)
    {
        return Some(SourceResolution::Locked);
    }
    Some(SourceResolution::VerifiedUnlocked)
}

fn check_page_resolution(store: &Store, item_id: &str) -> Option<SourceResolution> {
    let page = execute_get_by_normalized_id(store, "pages.get", item_id)?;
    if page.get("isDeleted").and_then(Value::as_bool) == Some(true) {
        return Some(SourceResolution::Unresolved);
    }
    if page.pointer("/properties/isLocked").and_then(Value::as_str) == Some("1") {
        return Some(SourceResolution::Locked);
    }
    if let Some(linked_note_id) = page
        .get("linkedNoteId")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        if matches!(
            check_note_resolution(store, linked_note_id),
            Some(SourceResolution::Locked)
        ) {
            return Some(SourceResolution::Locked);
        }
    }
    Some(SourceResolution::VerifiedUnlocked)
}

fn check_canvas_resolution(store: &Store, item_id: &str) -> Option<SourceResolution> {
    let canvas = execute_get_by_normalized_id(store, "canvas.get", item_id)?;
    if canvas.get("isDeleted").and_then(Value::as_bool) == Some(true) {
        return Some(SourceResolution::Unresolved);
    }
    if canvas.get("isLocked").and_then(Value::as_bool) == Some(true)
        && canvas.get("isUnlocked").and_then(Value::as_bool) != Some(true)
    {
        return Some(SourceResolution::Locked);
    }
    Some(SourceResolution::VerifiedUnlocked)
}

fn check_map_resolution(store: &Store, item_id: &str) -> Option<SourceResolution> {
    let map = execute_get_by_normalized_id(store, "topology.get", item_id)
        .or_else(|| execute_get_by_normalized_id(store, "mindmap.get", item_id))?;
    if map.get("isDeleted").and_then(Value::as_bool) == Some(true) {
        return Some(SourceResolution::Unresolved);
    }
    if map.get("isLocked").and_then(Value::as_bool) == Some(true)
        && map.get("isUnlocked").and_then(Value::as_bool) != Some(true)
    {
        return Some(SourceResolution::Locked);
    }
    Some(SourceResolution::VerifiedUnlocked)
}

/// Strictly verify that `item_id` resolves to an existing, non-deleted, unlocked record
/// appropriate to `item_kind` / `section` before accepting attached selection text or summaries.
pub fn verify_selection_source(
    store: &Store,
    item_id: &str,
    item_kind: Option<&str>,
    section: Option<&str>,
) -> SourceResolution {
    let norm = normalize_entity_id(item_id);
    if norm.is_empty() {
        return SourceResolution::Unresolved;
    }
    let stripped = strip_entity_prefix(item_id);
    let hint = item_kind
        .or(section)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    let resolved = if hint.contains("pad") || hint.contains("canvas") || hint.contains("diagram") {
        check_canvas_resolution(store, stripped)
    } else if hint.contains("map") || hint.contains("mindmap") || hint.contains("topology") {
        check_map_resolution(store, stripped)
    } else if hint.contains("notion") || hint.contains("workspace") || hint.contains("page") {
        check_page_resolution(store, stripped).or_else(|| check_note_resolution(store, stripped))
    } else if hint.contains("note") {
        check_note_resolution(store, stripped).or_else(|| check_page_resolution(store, stripped))
    } else {
        check_note_resolution(store, stripped)
            .or_else(|| check_page_resolution(store, stripped))
            .or_else(|| check_canvas_resolution(store, stripped))
            .or_else(|| check_map_resolution(store, stripped))
    };

    resolved.unwrap_or(SourceResolution::Unresolved)
}

/// Check live store lock state for a note or workspace page.
/// Strips entity prefixes (e.g. `notes:`, `note:`, `notion:`, `page:`) so prefixed IDs
/// can NEVER bypass lock enforcement.
/// Returns `true` if the item is currently locked and NOT unlocked in this session.
pub fn is_item_locked(store: &Store, item_id: &str) -> bool {
    let norm = normalize_entity_id(item_id);
    if norm.is_empty() {
        return false;
    }
    let stripped = strip_entity_prefix(item_id);
    matches!(
        check_note_resolution(store, stripped),
        Some(SourceResolution::Locked)
    ) || matches!(
        check_page_resolution(store, stripped),
        Some(SourceResolution::Locked)
    )
}

/// Layer-1 Permission + Lock State + Source Resolution Enforcement: Context Gate with live Store check.
/// Blocks locked notes/pages AND unverifiable/nonexistent/deleted selection sources BEFORE accepting
/// either page content OR previously captured selection text / summaries.
pub fn evaluate_context_gate_with_store(
    policy: &ResolvedPermissionPolicy,
    store: &Store,
    context: Option<AiContext>,
) -> ContextGateOutcome {
    if let Some(mut ctx) = context.clone() {
        let has_selection_payload = ctx.attach_selection
            && (ctx
                .selected_text
                .as_deref()
                .is_some_and(|s| !s.trim().is_empty())
                || ctx
                    .selected_summary
                    .as_deref()
                    .is_some_and(|s| !s.trim().is_empty()));
        let item_id_clean = ctx
            .item_id
            .as_deref()
            .map(strip_entity_prefix)
            .filter(|s| !s.is_empty());

        if let Some(item_id) = item_id_clean {
            if is_item_locked(store, item_id) {
                let locked_id = item_id.to_owned();
                ctx.item_title = None;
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
            if has_selection_payload {
                match verify_selection_source(
                    store,
                    item_id,
                    ctx.item_kind.as_deref(),
                    ctx.section.as_deref(),
                ) {
                    SourceResolution::VerifiedUnlocked => {}
                    SourceResolution::Locked => {
                        let locked_id = item_id.to_owned();
                        ctx.item_title = None;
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
                    SourceResolution::Unresolved => {
                        let unresolved_id = item_id.to_owned();
                        ctx.item_title = None;
                        ctx.selected_text = None;
                        ctx.selected_summary = None;
                        ctx.attach_selection = false;
                        ctx.attach_page = false;
                        let notice = format!(
                            "[UNVERIFIED SELECTION NOTICE] Attached text selection was withheld because its source item (itemId: {unresolved_id}) could not be resolved or verified in the active workspace."
                        );
                        return ContextGateOutcome {
                            sanitized_context: Some(ctx),
                            blocked: true,
                            block_notice: Some(notice),
                        };
                    }
                }
            }
        } else if has_selection_payload {
            // Selection without a verifiable source itemId cannot be validated against
            // lock state or allowlist/denylist policies — fail closed and strip selection.
            ctx.item_title = None;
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
/// If blocked, strips all page/selection text AND item_title and emits a mandatory policy notice.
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
            ctx.item_title = None;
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
