pub mod cli_guard;
pub mod engines;
pub mod permissions;
pub mod runner;
pub mod sessions;

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
};

use serde_json::{json, Value};
use tauri::{AppHandle, Manager};
use uuid::Uuid;

use crate::{
    ai::{
        engines::{configure_engine, default_engine_id, list_engines, list_models, resolve_context_window},
        permissions::{
            delete_profile_with_replacement, evaluate_context_gate_with_store, load_profiles_strict,
            policy_lock, resolve_profile_strict, save_profile_with_affected_sessions,
            AiPermissionProfile, ResolvedPermissionPolicy, FULL_ACCESS_PROFILE_ID,
        },
        runner::{build_context_preview, spawn_ai_turn, AiContextPreview, RunTracker, SpawnTurnArgs},
        sessions::{
            create_session_with_revision, delete_session, derive_title_from_prompt, get_session,
            is_default_title, list_sessions, mutate_session, now_iso, update_session_with_revision,
            AiContext, AiMessage,
        },
    },
    routing::Store,
};

#[derive(Default)]
pub struct AiState {
    data_root_override: Mutex<Option<PathBuf>>,
    tracker: Arc<RunTracker>,
}

impl AiState {
    pub fn data_root(&self, app: &AppHandle) -> Result<PathBuf, String> {
        if let Ok(guard) = self.data_root_override.lock() {
            if let Some(ref custom) = *guard {
                return Ok(custom.clone());
            }
        }
        let base = app
            .path()
            .app_data_dir()
            .map_err(|e| format!("Unable to locate app data directory for AI storage: {e}"))?;
        Ok(base.join("ai"))
    }

    pub fn cancel_all(&self) {
        self.tracker.cancel_all();
    }
}

fn required_str<'a>(payload: &'a Value, key: &str) -> Result<&'a str, String> {
    payload
        .get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("Missing required field '{key}'."))
}

fn optional_str(payload: &Value, key: &str) -> Option<String> {
    payload
        .get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

/// Distinguish omitted field (`None`), explicit clear (`Some(None)` via null/empty string),
/// and explicit value (`Some(Some(val))`).
fn optional_patch_str(payload: &Value, key: &str) -> Option<Option<String>> {
    let raw = payload.get(key)?;
    if raw.is_null() {
        return Some(None);
    }
    let trimmed = raw.as_str().map(str::trim).unwrap_or("");
    if trimmed.is_empty() {
        Some(None)
    } else {
        Some(Some(trimmed.to_owned()))
    }
}

pub(crate) async fn handle_request(
    app: AppHandle,
    store: Store,
    operation: &str,
    payload: Value,
) -> Result<Value, String> {
    let op = operation.to_owned();
    let state = app.state::<AiState>();
    let data_root = state.data_root(&app)?;
    let tracker = state.tracker.clone();

    tauri::async_runtime::spawn_blocking(move || {
        dispatch_sync(&app, &store, &data_root, &tracker, &op, payload)
    })
    .await
    .map_err(|e| format!("AI backend worker failed: {e}"))?
}

fn dispatch_sync(
    app: &AppHandle,
    store: &Store,
    root: &PathBuf,
    tracker: &Arc<RunTracker>,
    operation: &str,
    payload: Value,
) -> Result<Value, String> {
    match operation {
        "ai.engines.list" => {
            let list = list_engines(root);
            serde_json::to_value(list).map_err(|e| e.to_string())
        }
        "ai.engines.configure" => {
            let list = configure_engine(root, &payload)?;
            serde_json::to_value(list).map_err(|e| e.to_string())
        }
        "ai.models.list" => {
            let engine_id = optional_str(&payload, "engineId")
                .unwrap_or_else(|| default_engine_id(root));
            let refresh = payload
                .get("refresh")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let resp = list_models(root, &engine_id, refresh);
            serde_json::to_value(resp).map_err(|e| e.to_string())
        }
        "ai.context.preview" => handle_context_preview(store, root, payload),
        "ai.sessions.list" => {
            let list = list_sessions(root);
            serde_json::to_value(list).map_err(|e| e.to_string())
        }
        "ai.session.get" => {
            let id = required_str(&payload, "id")?;
            let detail = load_session_with_orphan_reconciliation(root, tracker, id)?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.create" => {
            let title = optional_str(&payload, "title");
            let engine_id = optional_str(&payload, "engineId")
                .unwrap_or_else(|| default_engine_id(root));
            let (perm_id, rule_rev) = match optional_str(&payload, "permissionProfileId") {
                Some(explicit_id) => {
                    // Validate explicitly chosen profile strictly (fail closed if missing/corrupt)
                    let prof = resolve_profile_strict(root, &explicit_id)?;
                    (explicit_id, prof.rule_revision)
                }
                None => (FULL_ACCESS_PROFILE_ID.to_owned(), 0),
            };
            let model = optional_str(&payload, "model");
            let effort = optional_str(&payload, "effort");
            let detail = create_session_with_revision(
                root, title, engine_id, perm_id, rule_rev, model, effort,
            )?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.update" => {
            let id = required_str(&payload, "id")?;
            let title = optional_str(&payload, "title");
            let engine_id = optional_str(&payload, "engineId");
            let (perm_id, perm_rev) = match optional_str(&payload, "permissionProfileId") {
                Some(explicit_id) => {
                    let prof = resolve_profile_strict(root, &explicit_id)?;
                    (Some(explicit_id), Some(prof.rule_revision))
                }
                None => (None, None),
            };
            let model = optional_patch_str(&payload, "model");
            let effort = optional_patch_str(&payload, "effort");
            let detail = update_session_with_revision(
                root, id, title, engine_id, perm_id, perm_rev, model, effort,
            )?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.delete" => {
            let id = required_str(&payload, "id")?;
            tracker.cancel(id);
            delete_session(root, id)?;
            Ok(json!({ "deleted": true }))
        }
        "ai.permissions.list" => {
            let profiles = load_profiles_strict(root)?;
            serde_json::to_value(profiles).map_err(|e| e.to_string())
        }
        "ai.permissions.save" => {
            let profile: AiPermissionProfile = serde_json::from_value(payload)
                .map_err(|e| format!("Invalid permission profile payload: {e}"))?;
            let profiles = save_permission_profile_and_cancel_stale_runs(root, tracker, profile)?;
            serde_json::to_value(profiles).map_err(|e| e.to_string())
        }
        "ai.permissions.delete" => {
            let id = required_str(&payload, "id")?;
            let replacement = optional_str(&payload, "replacementProfileId");
            let profiles = delete_profile_with_replacement(root, id, replacement.as_deref())?;
            serde_json::to_value(profiles).map_err(|e| e.to_string())
        }
        "ai.session.cancel" => {
            let session_id = required_str(&payload, "sessionId")
                .or_else(|_| required_str(&payload, "id"))?;
            let _ = tracker.cancel(session_id);
            Ok(json!({ "cancelled": true }))
        }
        "ai.session.send" => handle_session_send(app, store, root, tracker, payload),
        _ => Err(format!("Unsupported AI operation: {operation}")),
    }
}

/// Cancel ONLY active runs executing under `outcome.profile_id` with a strictly older
/// `rule_revision < outcome.rule_revision`. Never unconditionally cancel by `session_id`,
/// because after `save_profile_with_affected_sessions` releases `policy_lock()`, a new run for an
/// affected session may already have legitimately started on `outcome.rule_revision`.
fn cancel_stale_runs_for_profile_outcome(
    tracker: &RunTracker,
    outcome: &permissions::ProfileSaveOutcome,
) -> usize {
    if outcome.rule_revision > 0 {
        tracker.cancel_runs_for_profile_below_revision(&outcome.profile_id, outcome.rule_revision)
    } else {
        0
    }
}

fn save_permission_profile_and_cancel_stale_runs(
    root: &PathBuf,
    tracker: &RunTracker,
    profile: AiPermissionProfile,
) -> Result<Vec<AiPermissionProfile>, String> {
    let outcome = save_profile_with_affected_sessions(root, profile)?;
    let total_cancelled = cancel_stale_runs_for_profile_outcome(tracker, &outcome);
    if !outcome.isolation_errors.is_empty() {
        return Err(format!(
            "Permission profile '{}' saved at revision {} ({total_cancelled} active run(s) cancelled), but isolating referencing sessions failed — retry saving to converge: {}",
            outcome.profile_id,
            outcome.rule_revision,
            outcome.isolation_errors.join("; ")
        ));
    }
    Ok(outcome.profiles)
}

/// Load a session and atomically reconcile any orphaned `status: "streaming"` messages under
/// `session_io_lock()` when `RunTracker` has NO active run for that session (e.g. after a crash or
/// disk persistence failure). Because reading, checking `has_active_run`, and persisting all run
/// under `session_io_lock()`, a concurrent background worker that finishes (`done` + full content)
/// before dropping its `RunLease` can NEVER be misreported as an interrupted error.
fn load_session_with_orphan_reconciliation(
    root: &PathBuf,
    tracker: &Arc<RunTracker>,
    id: &str,
) -> Result<sessions::AiSessionDetail, String> {
    let (session, _persist_err) = sessions::reconcile_session_atomic(root, id, |session| {
        if tracker.has_active_run(&session.id) || sessions::has_live_external_run_marker(root, &session.id) {
            return false;
        }
        let has_orphaned = session.messages.iter().any(|m| {
            m.status.as_deref() == Some("streaming")
                || m.tool_calls
                    .as_ref()
                    .is_some_and(|calls| calls.iter().any(|t| t.status == "running"))
        });
        if !has_orphaned {
            return false;
        }
        for msg in &mut session.messages {
            if msg.status.as_deref() == Some("streaming") {
                msg.status = Some("error".to_owned());
                if msg.content.trim().is_empty() {
                    msg.content =
                        "Previous generation was interrupted before completing (no active run). You can retry this turn."
                            .to_owned();
                }
            }
            if let Some(ref mut calls) = msg.tool_calls {
                let terminal = if msg.status.as_deref() == Some("cancelled") {
                    "cancelled"
                } else {
                    "error"
                };
                for tool in calls.iter_mut() {
                    if tool.status == "running" {
                        tool.status = terminal.to_owned();
                    }
                }
            }
        }
        session.updated_at = now_iso();
        true
    })?;
    Ok(session)
}

fn handle_context_preview(
    store: &Store,
    root: &PathBuf,
    payload: Value,
) -> Result<Value, String> {
    let context: Option<AiContext> = payload
        .get("context")
        .filter(|v| !v.is_null())
        .map(|v| serde_json::from_value::<AiContext>(v.clone()))
        .transpose()
        .map_err(|e| format!("Invalid AI context payload: {e}"))?;

    // Fail closed if an explicit sessionId was supplied but cannot be loaded!
    let session = match optional_str(&payload, "sessionId") {
        Some(sid) => match get_session(root, &sid) {
            Ok(s) => Some(s),
            Err(err) => {
                let fallback_engine = optional_str(&payload, "engineId")
                    .unwrap_or_else(|| default_engine_id(root));
                let fallback_model = optional_str(&payload, "model");
                let ctx_win = resolve_context_window(&fallback_engine, fallback_model.as_deref());
                let blocked_preview = AiContextPreview {
                    allowed: false,
                    blocked_reason: Some(format!(
                        "Session '{sid}' could not be read; refusing to grant context access: {err}"
                    )),
                    page_title: None,
                    page_kind: context
                        .as_ref()
                        .and_then(|c| c.item_kind.clone().or_else(|| c.section.clone())),
                    page_content_preview: String::new(),
                    page_chars: 0,
                    page_tokens: 0,
                    selection_preview: String::new(),
                    selection_chars: 0,
                    selection_tokens: 0,
                    history_messages: 0,
                    history_tokens: 0,
                    total_estimated_tokens: 0,
                    context_window: ctx_win,
                    reported_usage: None,
                };
                return serde_json::to_value(blocked_preview).map_err(|e| e.to_string());
            }
        },
        None => None,
    };

    let engine_id = optional_str(&payload, "engineId")
        .or_else(|| session.as_ref().map(|s| s.engine_id.clone()))
        .unwrap_or_else(|| default_engine_id(root));
    let model = optional_str(&payload, "model")
        .or_else(|| session.as_ref().and_then(|s| s.model.clone()));
    let perm_id = optional_str(&payload, "permissionProfileId")
        .or_else(|| session.as_ref().map(|s| s.permission_profile_id.clone()))
        .unwrap_or_else(|| FULL_ACCESS_PROFILE_ID.to_owned());

    // Fail closed if the permission profile is missing or permissions.json is corrupted!
    let profile = match resolve_profile_strict(root, &perm_id) {
        Ok(p) => p,
        Err(reason) => {
            let ctx_win = resolve_context_window(&engine_id, model.as_deref());
            let blocked_preview = AiContextPreview {
                allowed: false,
                blocked_reason: Some(reason),
                page_title: None,
                page_kind: context
                    .as_ref()
                    .and_then(|c| c.item_kind.clone().or_else(|| c.section.clone())),
                page_content_preview: String::new(),
                page_chars: 0,
                page_tokens: 0,
                selection_preview: String::new(),
                selection_chars: 0,
                selection_tokens: 0,
                history_messages: 0,
                history_tokens: 0,
                total_estimated_tokens: 0,
                context_window: ctx_win,
                reported_usage: session.as_ref().and_then(|s| s.usage.clone()),
            };
            return serde_json::to_value(blocked_preview).map_err(|e| e.to_string());
        }
    };

    let policy = ResolvedPermissionPolicy::from_profile_with_store(&profile, store);
    let preview = build_context_preview(
        store,
        &policy,
        session.as_ref(),
        &engine_id,
        model.as_deref(),
        context,
    );
    serde_json::to_value(preview).map_err(|e| e.to_string())
}

fn handle_session_send(
    app: &AppHandle,
    store: &Store,
    root: &PathBuf,
    tracker: &Arc<RunTracker>,
    payload: Value,
) -> Result<Value, String> {
    let session_id = required_str(&payload, "sessionId")?.to_owned();
    let prompt = required_str(&payload, "prompt")?.to_owned();
    let override_engine = optional_str(&payload, "engineId");
    let override_perm = optional_str(&payload, "permissionProfileId");
    let override_model = optional_patch_str(&payload, "model");
    let override_effort = optional_patch_str(&payload, "effort");
    let retry_of_message_id = optional_str(&payload, "retryOfMessageId");
    let context: Option<AiContext> = payload
        .get("context")
        .filter(|v| !v.is_null())
        .map(|v| serde_json::from_value::<AiContext>(v.clone()))
        .transpose()
        .map_err(|e| format!("Invalid AI context payload: {e}"))?;

    // Coordinate permission profile read, context gate, RunTracker registration, and session commit
    // under the shared `policy_lock()` so a concurrent `save_profile` can NEVER race between
    // policy resolution and run registration (linearizable with `save_profile` + cancellation!).
    let (engine, policy, run_handle, session, user_message, assistant_message) = {
        let _policy_guard = policy_lock().lock().unwrap_or_else(|e| e.into_inner());

        let initial_session = get_session(root, &session_id)?;
        let target_engine_id = override_engine
            .clone()
            .unwrap_or_else(|| initial_session.engine_id.clone());
        let engine_will_change = target_engine_id != initial_session.engine_id;
        let target_perm_id = override_perm
            .clone()
            .unwrap_or_else(|| initial_session.permission_profile_id.clone());
        let target_model = match &override_model {
            Some(next) => next.clone(),
            None if engine_will_change => None,
            None => initial_session.model.clone(),
        };
        let target_effort = match &override_effort {
            Some(next) => next.clone(),
            None if engine_will_change => None,
            None => initial_session.effort.clone(),
        };

        // Fail closed BEFORE cancelling or mutating if the engine or permission profile is invalid/corrupt!
        let engines_list = list_engines(root);
        let engine = engines_list
            .into_iter()
            .find(|e| e.id == target_engine_id)
            .ok_or_else(|| format!("Configured AI engine '{}' was not found.", target_engine_id))?;

        let profile = resolve_profile_strict(root, &target_perm_id)?;
        let policy = ResolvedPermissionPolicy::from_profile_with_store(&profile, store);
        let gate = evaluate_context_gate_with_store(&policy, store, context.clone());

        // Atomically cancel any previous in-flight run AND pre-register our generation-owned run_handle
        // tagged with `(profile.id, profile.rule_revision)` while still holding `policy_lock()`.
        let run_handle =
            tracker.begin_run_with_profile(&session_id, &profile.id, profile.rule_revision);

        let now = now_iso();
        let assistant_id = Uuid::new_v4().to_string();
        let user_message = AiMessage {
            id: Uuid::new_v4().to_string(),
            role: "user".to_owned(),
            content: prompt.clone(),
            thinking: None,
            tool_calls: None,
            engine_id: Some(engine.id.clone()),
            model: target_model.clone(),
            effort: target_effort.clone(),
            context: gate.sanitized_context.clone(),
            status: Some("done".to_owned()),
            retry_of_message_id: retry_of_message_id.clone(),
            retried_by_message_id: None,
            created_at: now.clone(),
        };
        let assistant_message = AiMessage {
            id: assistant_id.clone(),
            role: "assistant".to_owned(),
            content: String::new(),
            thinking: None,
            tool_calls: None,
            engine_id: Some(engine.id.clone()),
            model: target_model,
            effort: target_effort,
            context: None,
            status: Some("streaming".to_owned()),
            retry_of_message_id: retry_of_message_id.clone(),
            retried_by_message_id: None,
            created_at: now.clone(),
        };

        let mut stale_policy_detected = false;
        let session = match mutate_session(root, &session_id, |session| {
            let mut engine_changed = false;
            if let Some(ref eng) = override_engine {
                if eng != &session.engine_id {
                    session.engine_id = eng.clone();
                    session.external_session_id = None;
                    engine_changed = true;
                }
            }
            if let Some(ref perm) = override_perm {
                if perm != &session.permission_profile_id {
                    session.permission_profile_id = perm.clone();
                    session.external_session_id = None;
                    session.policy_generation = session.policy_generation.saturating_add(1);
                    session.policy_rule_revision = profile.rule_revision;
                    if !session.messages.is_empty() {
                        session.transcript_start_index = Some(session.messages.len());
                    }
                }
            }
            if session.permission_profile_id == profile.id {
                if session.policy_rule_revision > profile.rule_revision {
                    stale_policy_detected = true;
                    return;
                }
                if session.policy_rule_revision < profile.rule_revision {
                    session.external_session_id = None;
                    session.policy_generation = session.policy_generation.saturating_add(1);
                    session.policy_rule_revision = profile.rule_revision;
                    if !session.messages.is_empty() {
                        session.transcript_start_index = Some(session.messages.len());
                    }
                }
            }
            if let Some(ref next_model) = override_model {
                session.model = next_model.clone();
            } else if engine_changed {
                session.model = None;
            }
            if let Some(ref next_effort) = override_effort {
                session.effort = next_effort.clone();
            } else if engine_changed {
                session.effort = None;
            }
            if let Some(ref retry_target_id) = retry_of_message_id {
                if let Some(prev) = session.messages.iter_mut().find(|m| m.id == *retry_target_id) {
                    prev.retried_by_message_id = Some(assistant_id.clone());
                }
            }
            if session.messages.is_empty() && is_default_title(&session.title) {
                session.title = derive_title_from_prompt(&prompt);
            }
            session.messages.push(user_message.clone());
            session.messages.push(assistant_message.clone());
            session.updated_at = now;
        }) {
            Ok(s) => s,
            Err(err) => {
                // Guarantee run_handle cleanup if session persistence fails after begin_run!
                tracker.unregister_if_matches(&session_id, run_handle.run_id);
                return Err(err);
            }
        };

        if stale_policy_detected {
            tracker.unregister_if_matches(&session_id, run_handle.run_id);
            return Err(
                "Permission policy changed concurrently; please retry sending under the updated profile."
                    .to_owned(),
            );
        }

        (engine, policy, run_handle, session, user_message, assistant_message)
    };

    spawn_ai_turn(SpawnTurnArgs {
        app: app.clone(),
        store: store.clone(),
        data_root: root.clone(),
        tracker: tracker.clone(),
        run_handle,
        session_snapshot: session,
        engine,
        policy,
        context,
        user_prompt: prompt,
        assistant_message_id: assistant_message.id.clone(),
    });

    Ok(json!({
        "userMessage": user_message,
        "assistantMessage": assistant_message,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        collections::HashMap,
        fs,
        process::Command,
    };

    use crate::ai::{
        cli_guard::{
            filter_json_output, filter_text_output, inspect_command, CliGuardSession,
            GuardDecision, PERMISSION_DENIED_EXIT_CODE,
        },
        engines::{
            list_engines_with_dirs, parse_agy_models_output, parse_context_window_str,
            parse_kilo_models_output, parse_pi_models_output, split_shell_args,
        },
        permissions::{
            delete_profile, evaluate_context_gate, expand_with_descendants, list_profiles,
            save_profile, PermissionMode,
        },
        runner::{
            build_cli_command, build_cli_command_with_policy, build_full_prompt, estimate_tokens,
            finalize_session_message, parse_stream_line, FinalizeOwnerCheck, ParsedLineAction,
            StreamFormat, StreamParseState,
        },
        sessions::{
            create_session, format_rolling_transcript, format_rolling_transcript_with_count,
            save_session, update_session, AiSessionUsage,
        },
    };

    fn make_executable(path: &std::path::Path, body: &str) {
        fs::write(path, body).expect("write executable");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(path, fs::Permissions::from_mode(0o755)).expect("chmod +x");
        }
    }

    #[test]
    fn engine_detection_and_custom_override_persistence() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let data_root = tmp.path().join("ai-data");
        let fake_bin = tmp.path().join("bin");
        fs::create_dir_all(&fake_bin).unwrap();

        // Seed 3 fake built-in binaries
        make_executable(&fake_bin.join("codex"), "#!/bin/sh\necho codex\n");
        make_executable(&fake_bin.join("claude"), "#!/bin/sh\necho claude\n");
        make_executable(&fake_bin.join("kilo"), "#!/bin/sh\necho kilo\n");
        let custom_bin = tmp.path().join("my-custom-ai");
        make_executable(&custom_bin, "#!/bin/sh\necho custom\n");

        let list = list_engines_with_dirs(&data_root, &[fake_bin.clone()]);
        assert_eq!(list.len(), 7, "must expose all 7 built-in engines");
        let ids: Vec<&str> = list.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(
            ids,
            vec![
                "codex",
                "claude-code",
                "antigravity",
                "deepseek-harness",
                "pi",
                "cline",
                "kilocode"
            ]
        );
        assert!(list.iter().find(|e| e.id == "codex").unwrap().available);
        assert!(list.iter().find(|e| e.id == "claude-code").unwrap().available);
        assert!(list.iter().find(|e| e.id == "kilocode").unwrap().available);
        assert_eq!(
            list.iter().find(|e| e.id == "kilocode").unwrap().command,
            "kilo"
        );
        assert!(!list.iter().find(|e| e.id == "cline").unwrap().available);

        // Configure built-in override + custom engine
        configure_engine(
            &data_root,
            &json!({
                "id": "cline",
                "customCommand": custom_bin.to_string_lossy(),
                "extraArgs": ["--model", "deepseek-r1"]
            }),
        )
        .expect("configure built-in override");

        configure_engine(
            &data_root,
            &json!({
                "id": "local-llm",
                "name": "Local Ollama Agent",
                "customCommand": custom_bin.to_string_lossy(),
                "extraArgs": "--fast --prompt {prompt}"
            }),
        )
        .expect("configure custom engine");

        let updated = list_engines_with_dirs(&data_root, &[fake_bin.clone()]);
        assert_eq!(updated.len(), 8);
        let cline = updated.iter().find(|e| e.id == "cline").unwrap();
        assert!(cline.available);
        assert!(cline.built_in);
        assert_eq!(
            cline.extra_args.as_deref(),
            Some(&["--model".to_owned(), "deepseek-r1".to_owned()][..])
        );

        let local = updated.iter().find(|e| e.id == "local-llm").unwrap();
        assert!(local.available);
        assert!(!local.built_in);
        assert_eq!(local.name, "Local Ollama Agent");
        assert_eq!(
            local.extra_args.as_deref(),
            Some(&["--fast".to_owned(), "--prompt".to_owned(), "{prompt}".to_owned()][..])
        );

        // Delete custom engine & reset built-in override
        configure_engine(&data_root, &json!({ "id": "local-llm", "delete": true })).unwrap();
        configure_engine(&data_root, &json!({ "id": "cline", "delete": true })).unwrap();

        let after_del = list_engines_with_dirs(&data_root, &[fake_bin]);
        assert_eq!(after_del.len(), 7);
        assert!(!after_del.iter().find(|e| e.id == "cline").unwrap().available);
        assert_eq!(split_shell_args("--foo \"bar baz\" 'qux'"), vec!["--foo", "bar baz", "qux"]);
    }

    #[test]
    fn session_crud_persistence_and_engine_switch_resets_external_id() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");

        assert!(list_sessions(&root).is_empty());

        let mut s1 = create_session(
            &root,
            None,
            "claude-code".to_owned(),
            FULL_ACCESS_PROFILE_ID.to_owned(),
            Some("claude-sonnet-4-6".to_owned()),
            Some("medium".to_owned()),
        )
        .expect("create s1");
        assert_eq!(s1.title, "新会话");
        assert_eq!(s1.permission_profile_id, FULL_ACCESS_PROFILE_ID);
        assert_eq!(s1.model.as_deref(), Some("claude-sonnet-4-6"));
        assert_eq!(s1.effort.as_deref(), Some("medium"));

        s1.external_session_id = Some("claude-sess-abc".to_owned());
        s1.messages.push(AiMessage {
            id: "m1".to_owned(),
            role: "user".to_owned(),
            content: "Summarize my security notes".to_owned(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("claude-code".to_owned()),
            model: Some("claude-sonnet-4-6".to_owned()),
            effort: Some("medium".to_owned()),
            context: None,
            status: Some("done".to_owned()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &s1).expect("save s1");

        let loaded = get_session(&root, &s1.id).expect("get s1");
        assert_eq!(loaded.messages.len(), 1);
        assert_eq!(loaded.external_session_id.as_deref(), Some("claude-sess-abc"));

        // Switching engine clears external_session_id, model, and effort unless explicitly supplied
        let updated = update_session(
            &root,
            &s1.id,
            Some("Security Audit".to_owned()),
            Some("codex".to_owned()),
            Some("readonly-1".to_owned()),
            None,
            None,
        )
        .expect("update s1");
        assert_eq!(updated.title, "Security Audit");
        assert_eq!(updated.engine_id, "codex");
        assert_eq!(updated.permission_profile_id, "readonly-1");
        assert_eq!(updated.external_session_id, None);
        assert_eq!(updated.model, None);
        assert_eq!(updated.effort, None);

        let updated_model = update_session(
            &root,
            &s1.id,
            None,
            None,
            None,
            Some(Some("gpt-6.3-astra".to_owned())),
            Some(Some("high".to_owned())),
        )
        .expect("update model & effort");
        assert_eq!(updated_model.model.as_deref(), Some("gpt-6.3-astra"));
        assert_eq!(updated_model.effort.as_deref(), Some("high"));

        let summaries = list_sessions(&root);
        assert_eq!(summaries.len(), 1);
        assert_eq!(summaries[0].message_count, 1);
        assert_eq!(summaries[0].model.as_deref(), Some("gpt-6.3-astra"));
        assert_eq!(summaries[0].effort.as_deref(), Some("high"));

        let transcript = format_rolling_transcript(&updated.messages, 10, 4000).unwrap();
        assert!(transcript.contains("User: Summarize my security notes"));

        delete_session(&root, &s1.id).expect("delete s1");
        assert!(list_sessions(&root).is_empty());
        assert!(get_session(&root, &s1.id).is_err());
    }

    #[test]
    fn permissions_crud_folder_expansion_and_context_gate() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");

        // Default full-access profile is always seeded and undeletable
        let profiles = list_profiles(&root);
        assert_eq!(profiles.len(), 1);
        assert_eq!(profiles[0].id, FULL_ACCESS_PROFILE_ID);
        assert_eq!(profiles[0].mode, PermissionMode::Full);
        assert_eq!(profiles[0].is_default, Some(true));
        assert!(delete_profile(&root, FULL_ACCESS_PROFILE_ID).is_err());

        // Create allowlist, denylist, and readonly profiles
        let allow_prof = AiPermissionProfile {
            id: "research-only".to_owned(),
            name: "研究目录白名单".to_owned(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec!["folder-research".to_owned(), "note-allowed-1".to_owned()],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let deny_prof = AiPermissionProfile {
            id: "no-secrets".to_owned(),
            name: "屏蔽私密笔记".to_owned(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["note-secret-99".to_owned()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let ro_prof = AiPermissionProfile {
            id: "viewer".to_owned(),
            name: "只读审阅".to_owned(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: true, // must be forced false by save_profile
            is_default: None,
            rule_revision: 0,
        };

        save_profile(&root, allow_prof.clone()).unwrap();
        save_profile(&root, deny_prof.clone()).unwrap();
        let all = save_profile(&root, ro_prof).unwrap();
        assert_eq!(all.len(), 4);
        assert!(!all.iter().find(|p| p.id == "viewer").unwrap().allow_cli_write);

        // Verify folder descendant expansion
        let mut hierarchy: HashMap<String, Vec<String>> = HashMap::new();
        hierarchy.insert(
            "folder-research".to_owned(),
            vec!["subfolder-a".to_owned(), "note-in-research".to_owned()],
        );
        hierarchy.insert(
            "subfolder-a".to_owned(),
            vec!["note-deep-child".to_owned()],
        );
        let expanded = expand_with_descendants(&allow_prof.allowed_ids, &hierarchy);
        assert!(expanded.contains(&"note-in-research".to_owned()));
        assert!(expanded.contains(&"note-deep-child".to_owned()));

        // Context gate: allowlist blocks non-allowed page and strips selection
        let allow_policy = ResolvedPermissionPolicy::from_profile(&allow_prof);
        let blocked_ctx = AiContext {
            section: Some("notes".to_owned()),
            item_id: Some("note-secret-99".to_owned()),
            item_title: Some("Top Secret".to_owned()),
            item_kind: Some("note".to_owned()),
            selected_text: Some("super secret text".to_owned()),
            selected_summary: Some("17 chars".to_owned()),
            attach_page: true,
            attach_selection: true,
        };
        let gate_blocked = evaluate_context_gate(&allow_policy, Some(blocked_ctx.clone()));
        assert!(gate_blocked.blocked);
        assert!(gate_blocked.block_notice.as_deref().unwrap().contains("RESTRICTED"));
        let sc = gate_blocked.sanitized_context.as_ref().unwrap();
        assert!(!sc.attach_page);
        assert!(!sc.attach_selection);
        assert!(sc.selected_text.is_none());

        let prompt_blocked = build_full_prompt(
            "What is in this note?",
            &allow_policy,
            &gate_blocked,
            Some("SHOULD NEVER APPEAR"),
            None,
            "/tmp/aexus",
            false,
        );
        assert!(prompt_blocked.contains("PERMISSION POLICY NOTICE"));
        assert!(!prompt_blocked.contains("super secret text"));
        assert!(!prompt_blocked.contains("SHOULD NEVER APPEAR"));

        // Context gate: denylist blocks denied page, allows other pages
        let deny_policy = ResolvedPermissionPolicy::from_profile(&deny_prof);
        let gate_denied = evaluate_context_gate(&deny_policy, Some(blocked_ctx));
        assert!(gate_denied.blocked);

        let allowed_ctx = AiContext {
            section: Some("notes".to_owned()),
            item_id: Some("note-allowed-1".to_owned()),
            item_title: Some("Public Research".to_owned()),
            item_kind: Some("note".to_owned()),
            selected_text: Some("selected snippet".to_owned()),
            selected_summary: None,
            attach_page: true,
            attach_selection: true,
        };
        let gate_ok = evaluate_context_gate(&deny_policy, Some(allowed_ctx));
        assert!(!gate_ok.blocked);
        let prompt_ok = build_full_prompt(
            "Review this",
            &deny_policy,
            &gate_ok,
            Some("Actual page body"),
            None,
            "/tmp/aexus",
            false,
        );
        assert!(prompt_ok.contains("Actual page body"));
        assert!(prompt_ok.contains("selected snippet"));

        // Delete custom profile succeeds
        let remaining = delete_profile(&root, "viewer").unwrap();
        assert_eq!(remaining.len(), 3);
    }

    #[test]
    fn cli_guard_pure_rust_rules_and_json_filtering() {
        let ro_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "ro".to_owned(),
            name: "ReadOnly".to_owned(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });

        assert_eq!(
            inspect_command(&ro_policy, &["note".into(), "get".into(), "abc".into()]),
            GuardDecision::Allow { filter_output: false }
        );
        assert!(matches!(
            inspect_command(&ro_policy, &["note".into(), "update".into(), "abc".into(), "--body".into(), "x".into()]),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(&ro_policy, &["folder".into(), "rename".into(), "f1".into(), "New".into()]),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(&ro_policy, &["rpc".into(), "--operation".into(), "note.delete".into()]),
            GuardDecision::Deny { .. }
        ));
        assert_eq!(
            inspect_command(&ro_policy, &["rpc".into(), "--operation".into(), "note.list".into()]),
            GuardDecision::Allow { filter_output: false }
        );

        let allow_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "al".to_owned(),
            name: "Allowlist".to_owned(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec!["11111111-1111-1111-1111-111111111111".to_owned()],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });
        assert_eq!(
            inspect_command(
                &allow_policy,
                &["note".into(), "get".into(), "11111111-1111-1111-1111-111111111111".into()]
            ),
            GuardDecision::Allow { filter_output: false }
        );
        assert!(matches!(
            inspect_command(
                &allow_policy,
                &["note".into(), "get".into(), "22222222-2222-2222-2222-222222222222".into()]
            ),
            GuardDecision::Deny { .. }
        ));
        assert_eq!(
            inspect_command(&allow_policy, &["note".into(), "list".into(), "--json".into()]),
            GuardDecision::Allow { filter_output: true }
        );

        // JSON list filtering in allowlist & denylist
        let sample_json = json!({
            "ok": true,
            "data": [
                { "id": "11111111-1111-1111-1111-111111111111", "title": "Allowed Note" },
                { "id": "22222222-2222-2222-2222-222222222222", "title": "Secret Note" }
            ]
        })
        .to_string();

        let filtered_allow = filter_json_output(&sample_json, &allow_policy).unwrap();
        assert!(filtered_allow.contains("Allowed Note"));
        assert!(!filtered_allow.contains("Secret Note"));

        let deny_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "dl".to_owned(),
            name: "Denylist".to_owned(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["22222222-2222-2222-2222-222222222222".to_owned()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });
        let filtered_deny = filter_json_output(&sample_json, &deny_policy).unwrap();
        assert!(filtered_deny.contains("Allowed Note"));
        assert!(!filtered_deny.contains("Secret Note"));

        let filtered_txt = filter_text_output(
            "11111111-1111-1111-1111-111111111111 Allowed\n22222222-2222-2222-2222-222222222222 Secret\n",
            &deny_policy,
        );
        assert!(filtered_txt.contains("Allowed"));
        assert!(!filtered_txt.contains("Secret"));
    }

    #[cfg(unix)]
    #[test]
    fn cli_guard_real_executable_shim_enforces_readonly_allowlist_denylist() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let mock_real_aexus = tmp.path().join("mock-real-aexus");
        make_executable(
            &mock_real_aexus,
            r#"#!/bin/sh
if [ "$1" = "note" ] && [ "$2" = "list" ]; then
  echo '{"ok":true,"data":[{"id":"11111111-1111-1111-1111-111111111111","title":"Public Doc"},{"id":"22222222-2222-2222-2222-222222222222","title":"Private Diary"}]}'
  exit 0
fi
if [ "$1" = "search" ]; then
  echo '[{"id":"11111111-1111-1111-1111-111111111111","title":"Public Hit"},{"id":"22222222-2222-2222-2222-222222222222","title":"Secret Hit"}]'
  exit 0
fi
if [ "$1" = "pages" ] && [ "$2" = "tree" ]; then
  echo '{"ok":true,"data":[{"id":"folder-root","title":"Root","children":[{"id":"11111111-1111-1111-1111-111111111111","title":"Public Child"},{"id":"22222222-2222-2222-2222-222222222222","title":"Secret Child"}]}]}'
  exit 0
fi
echo "EXEC_OK:$*"
"#,
        );

        let run_shim = |guard: &CliGuardSession, args: &[&str]| -> std::process::Output {
            let mut cmd = Command::new(&guard.shim_path);
            cmd.args(args);
            for (k, v) in guard.build_env() {
                cmd.env(k, v);
            }
            cmd.output().expect("run cli guard shim")
        };

        // 1. Readonly mode
        let ro_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "ro".into(),
            name: "Read-Only Worker".into(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });
        let ro_guard = CliGuardSession::create(&ro_policy, Some(mock_real_aexus.clone()), None, None).unwrap();

        let out_read = run_shim(&ro_guard, &["note", "get", "11111111-1111-1111-1111-111111111111"]);
        assert!(out_read.status.success());
        assert!(String::from_utf8_lossy(&out_read.stdout).contains("EXEC_OK:note get"));

        for blocked_cmd in [
            &["note", "create", "--title", "Hack"][..],
            &["note", "update", "11111111-1111-1111-1111-111111111111", "--body", "x"][..],
            &["note", "delete", "11111111-1111-1111-1111-111111111111"][..],
            &["folder", "rename", "f1", "new"][..],
            &["settings", "set", "appearance", "dark"][..],
            &["rpc", "--operation", "note.update", "--payload", "{\"id\":\"11111111-1111-1111-1111-111111111111\"}"][..],
        ] {
            let res = run_shim(&ro_guard, blocked_cmd);
            assert_eq!(res.status.code(), Some(PERMISSION_DENIED_EXIT_CODE), "expected exit 43 for {blocked_cmd:?}");
            assert!(String::from_utf8_lossy(&res.stderr).contains("Permission Denied"));
        }

        // 2. Allowlist mode
        let allow_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "al".into(),
            name: "Allow Public Only".into(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec!["11111111-1111-1111-1111-111111111111".into()],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });
        let al_guard = CliGuardSession::create(&allow_policy, Some(mock_real_aexus.clone()), None, None).unwrap();

        let ok_get = run_shim(&al_guard, &["note", "get", "11111111-1111-1111-1111-111111111111"]);
        assert!(ok_get.status.success());

        let blocked_get = run_shim(&al_guard, &["note", "get", "22222222-2222-2222-2222-222222222222"]);
        assert_eq!(blocked_get.status.code(), Some(PERMISSION_DENIED_EXIT_CODE));

        let list_out = run_shim(&al_guard, &["note", "list", "--json"]);
        assert!(list_out.status.success());
        let list_str = String::from_utf8_lossy(&list_out.stdout);
        assert!(list_str.contains("Public Doc"));
        assert!(!list_str.contains("Private Diary"), "allowlist MUST strip non-allowed items from note list");

        let tree_out = run_shim(&al_guard, &["pages", "tree", "--json"]);
        assert!(tree_out.status.success());
        let tree_str = String::from_utf8_lossy(&tree_out.stdout);
        assert!(tree_str.contains("Public Child"));
        assert!(!tree_str.contains("Secret Child"), "allowlist MUST strip non-allowed items from nested tree");

        // 3. Denylist mode
        let deny_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "dl".into(),
            name: "Block Private Diary".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["22222222-2222-2222-2222-222222222222".into()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });
        let dl_guard = CliGuardSession::create(&deny_policy, Some(mock_real_aexus.clone()), None, None).unwrap();

        let blocked_prefixed = run_shim(&dl_guard, &["pages", "update", "notes:22222222-2222-2222-2222-222222222222", "--title", "x"]);
        assert_eq!(blocked_prefixed.status.code(), Some(PERMISSION_DENIED_EXIT_CODE));

        let search_out = run_shim(&dl_guard, &["search", "diary", "--json"]);
        assert!(search_out.status.success());
        let search_str = String::from_utf8_lossy(&search_out.stdout);
        assert!(search_str.contains("Public Hit"));
        assert!(!search_str.contains("Secret Hit"), "denylist MUST strip denied items from search");

        // 4. Full access mode passes everything through untouched
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());
        let full_guard = CliGuardSession::create(&full_policy, Some(mock_real_aexus), None, None).unwrap();
        let full_write = run_shim(&full_guard, &["note", "delete", "22222222-2222-2222-2222-222222222222"]);
        assert!(full_write.status.success());
        assert!(String::from_utf8_lossy(&full_write.stdout).contains("EXEC_OK:note delete"));
    }

    #[test]
    fn runner_command_plans_and_stream_parsers() {
        let make_engine = |id: &str, cmd: &str, extra: Option<Vec<String>>| engines::AiEngineInfo {
            id: id.into(),
            name: id.into(),
            command: cmd.into(),
            resolved_path: Some(format!("/usr/local/bin/{cmd}")),
            available: true,
            custom_command: None,
            extra_args: extra,
            built_in: true,
            description: String::new(),
        };

        let codex_new = build_cli_command(
            &make_engine("codex", "codex", None),
            "hi",
            None,
            "s1",
            Some("gpt-6.3-astra"),
            Some("high"),
        );
        assert!(codex_new.args.contains(&"--dangerously-bypass-approvals-and-sandbox".to_owned()));
        assert!(codex_new.args.contains(&"--skip-git-repo-check".to_owned()));
        assert!(codex_new.args.contains(&"--json".to_owned()));
        assert!(codex_new.args.windows(2).any(|w| w == ["-m", "gpt-6.3-astra"]));
        assert!(codex_new.args.windows(2).any(|w| w == ["-c", "model_reasoning_effort=\"high\""]));
        assert_eq!(codex_new.args.last().map(String::as_str), Some("-"));
        assert_eq!(codex_new.stdin_prompt.as_deref(), Some("hi"));

        let codex_resume = build_cli_command(
            &make_engine("codex", "codex", None),
            "next",
            Some("tid-1"),
            "s1",
            Some("gpt-6.2-sol"),
            Some("low"),
        );
        assert_eq!(codex_resume.args[0], "exec");
        assert_eq!(codex_resume.args[1], "resume");
        assert!(!codex_resume.args.contains(&"--color".to_owned()));
        assert!(codex_resume.args.windows(2).any(|w| w == ["-m", "gpt-6.2-sol"]));
        assert!(codex_resume.args.windows(2).any(|w| w == ["-c", "model_reasoning_effort=\"low\""]));
        assert_eq!(
            &codex_resume.args[codex_resume.args.len() - 2..],
            &["tid-1".to_owned(), "-".to_owned()]
        );

        let claude_cmd = build_cli_command(
            &make_engine("claude-code", "claude", None),
            "hi",
            Some("cs-1"),
            "s1",
            Some("claude-sonnet-4-6"),
            Some("high"),
        );
        assert!(claude_cmd.args.contains(&"--dangerously-skip-permissions".to_owned()));
        assert!(claude_cmd.args.windows(2).any(|w| w == ["--model", "claude-sonnet-4-6"]));
        assert!(claude_cmd.args.windows(2).any(|w| w == ["--effort", "high"]));
        assert!(claude_cmd.args.windows(2).any(|w| w == ["--resume", "cs-1"]));

        let agy_cmd = build_cli_command(
            &make_engine("antigravity", "agy", None),
            "hi there",
            Some("ag-1"),
            "s1",
            Some("gemini-4-neon-high"),
            Some("medium"),
        );
        assert!(
            !agy_cmd.args.contains(&"-p".to_owned()),
            "agy MUST NEVER pass bare `-p` before `--dangerously-skip-permissions`"
        );
        assert_eq!(agy_cmd.args[0], "--dangerously-skip-permissions");
        assert!(agy_cmd.args.windows(2).any(|w| w == ["--output-format", "stream-json"]));
        // Suffixed model + explicit effort strips suffix so `--model` and `--effort` never conflict!
        assert!(agy_cmd.args.windows(2).any(|w| w == ["--model", "gemini-4-neon"]));
        assert!(agy_cmd.args.windows(2).any(|w| w == ["--effort", "medium"]));
        assert!(agy_cmd.args.windows(2).any(|w| w == ["--resume", "ag-1"]));
        assert_eq!(agy_cmd.args.last().map(String::as_str), Some("--print=hi there"));
        assert_eq!(agy_cmd.stream_format, StreamFormat::AgyStreamJson);

        // Orchestrator models MUST omit `--effort` (agy rejects `--effort` on orchestrator models)
        let agy_orch = build_cli_command(
            &make_engine("antigravity", "agy", None),
            "hi",
            None,
            "s1",
            Some("gemini-pro-orchestrator-neon"),
            Some("low"),
        );
        assert!(agy_orch.args.windows(2).any(|w| w == ["--model", "gemini-pro-orchestrator-neon"]));
        assert!(!agy_orch.args.contains(&"--effort".to_owned()));

        // Carbon & Claude-5.5 clamp unsupported xhigh/max to high; Neon clamps max to xhigh
        let agy_carbon = build_cli_command(
            &make_engine("antigravity", "agy", None),
            "hi",
            None,
            "s1",
            Some("gemini-4-carbon-high"),
            Some("xhigh"),
        );
        assert!(agy_carbon.args.windows(2).any(|w| w == ["--model", "gemini-4-carbon"]));
        assert!(agy_carbon.args.windows(2).any(|w| w == ["--effort", "high"]));

        let agy_claude = build_cli_command(
            &make_engine("antigravity", "agy", None),
            "hi",
            None,
            "s1",
            Some("claude-opus-5-5"),
            Some("xhigh"),
        );
        assert!(agy_claude.args.windows(2).any(|w| w == ["--model", "claude-opus-5-5"]));
        assert!(agy_claude.args.windows(2).any(|w| w == ["--effort", "high"]));

        let agy_neon_max = build_cli_command(
            &make_engine("antigravity", "agy", None),
            "hi",
            None,
            "s1",
            Some("gemini-4-neon"),
            Some("max"),
        );
        assert!(agy_neon_max.args.windows(2).any(|w| w == ["--effort", "xhigh"]));

        // Security: unsafe model IDs (leading dash, whitespace, control chars) MUST be rejected
        for unsafe_model in ["--sandbox", "-p", "gpt-5 --extra", "model\n--evil"] {
            let safe_cmd = build_cli_command(
                &make_engine("codex", "codex", None),
                "hi",
                None,
                "s1",
                Some(unsafe_model),
                None,
            );
            assert!(
                !safe_cmd.args.contains(&"-m".to_owned()),
                "unsafe model '{unsafe_model}' must not be passed to -m"
            );
        }

        let pi_cmd = build_cli_command(
            &make_engine("pi", "pi", None),
            "hi",
            None,
            "aexus-sess-1",
            Some("group-openai/gpt-6"),
            Some("medium"),
        );
        assert!(pi_cmd.args.windows(2).any(|w| w == ["--mode", "json"]));
        assert!(pi_cmd.args.contains(&"--approve".to_owned()));
        assert!(pi_cmd.args.windows(2).any(|w| w == ["--model", "group-openai/gpt-6"]));
        assert!(pi_cmd.args.windows(2).any(|w| w == ["--thinking", "medium"]));
        let pi_sid_idx = pi_cmd.args.iter().position(|a| a == "--session-id").expect("pi --session-id");
        let pi_sid = &pi_cmd.args[pi_sid_idx + 1];
        assert_ne!(pi_sid, "aexus-sess-1", "pi must mint a fresh UUID instead of reusing fixed aexus_session_id");
        assert!(Uuid::parse_str(pi_sid).is_ok());
        assert_eq!(pi_cmd.predefined_external_session_id.as_deref(), Some(pi_sid.as_str()));
        assert_eq!(
            &pi_cmd.args[pi_cmd.args.len() - 3..],
            &["-p".to_owned(), "--".to_owned(), "hi".to_owned()]
        );
        assert_eq!(pi_cmd.stream_format, StreamFormat::PiJson);

        let kilo_cmd = build_cli_command(
            &make_engine("kilocode", "kilo", None),
            "hi",
            Some("ks-1"),
            "s1",
            Some("deepseek-official/deepseek-flash"),
            Some("high"),
        );
        assert_eq!(kilo_cmd.args[0], "run");
        assert!(kilo_cmd.args.contains(&"--auto".to_owned()));
        assert!(kilo_cmd.args.windows(2).any(|w| w == ["--format", "json"]));
        assert!(kilo_cmd.args.windows(2).any(|w| w == ["--model", "deepseek-official/deepseek-flash"]));
        assert!(kilo_cmd.args.windows(2).any(|w| w == ["--variant", "high"]));
        assert!(kilo_cmd.args.windows(2).any(|w| w == ["--session", "ks-1"]));
        assert_eq!(kilo_cmd.stream_format, StreamFormat::KiloJson);

        let dsh_cmd = build_cli_command(
            &make_engine("deepseek-harness", "deepseek-harness", None),
            "hi",
            None,
            "s1",
            Some("deepseek-reasoner"),
            Some("high"),
        );
        assert!(dsh_cmd.args.windows(2).any(|w| w == ["--model", "deepseek-reasoner"]));
        assert!(dsh_cmd.args.windows(2).any(|w| w == ["--effort", "high"]));

        let cline_cmd = build_cli_command(
            &make_engine("cline", "cline", None),
            "hi",
            None,
            "s1",
            Some("anthropic/claude-sonnet-4-6"),
            None,
        );
        assert!(cline_cmd.args.windows(2).any(|w| w == ["--model", "anthropic/claude-sonnet-4-6"]));

        let custom_cmd = build_cli_command(
            &make_engine("my-cli", "my-cli", Some(vec!["--ask".into(), "{prompt}".into()])),
            "hello world",
            None,
            "s1",
            None,
            None,
        );
        assert_eq!(custom_cmd.args, vec!["--ask", "hello world"]);

        // Test Claude stream-json parser + modelUsage extraction
        let mut st = StreamParseState {
            context_window_hint: 200_000,
            ..Default::default()
        };
        let a1 = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"system","subtype":"init","session_id":"sess-42"}"#,
            &mut st,
        );
        assert!(matches!(a1, ParsedLineAction::Status(_)));
        assert_eq!(st.external_session_id.as_deref(), Some("sess-42"));

        let a2 = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello "}}}"#,
            &mut st,
        );
        assert_eq!(a2, ParsedLineAction::Delta("Hello ".to_owned()));

        let _ = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"result","is_error":false,"result":"Hello ","modelUsage":{"deepseek-flash[1m]":{"inputTokens":12025,"outputTokens":13,"cacheReadInputTokens":500,"cacheCreationInputTokens":0,"contextWindow":1000000}}}"#,
            &mut st,
        );
        let cu = st.usage.as_ref().expect("claude usage parsed");
        assert_eq!(cu.input_tokens, 12025);
        assert_eq!(cu.output_tokens, 13);
        assert_eq!(cu.cache_read_tokens, 500);
        assert_eq!(cu.context_window, 1_000_000);
        assert!(!cu.estimated);

        // Test Codex JSONL parser + turn.completed usage
        let mut cst = StreamParseState {
            context_window_hint: 400_000,
            ..Default::default()
        };
        let _ = parse_stream_line(
            StreamFormat::CodexJsonl,
            r#"{"type":"thread.started","thread_id":"th-99"}"#,
            &mut cst,
        );
        assert_eq!(cst.external_session_id.as_deref(), Some("th-99"));
        let ca = parse_stream_line(
            StreamFormat::CodexJsonl,
            r#"{"type":"item.completed","item":{"type":"agent_message","text":"Done!"}}"#,
            &mut cst,
        );
        assert_eq!(ca, ParsedLineAction::Delta("Done!".to_owned()));
        let _ = parse_stream_line(
            StreamFormat::CodexJsonl,
            r#"{"type":"turn.completed","usage":{"input_tokens":20803,"cached_input_tokens":13056,"cache_write_input_tokens":0,"output_tokens":5}}"#,
            &mut cst,
        );
        let codex_u = cst.usage.as_ref().expect("codex usage parsed");
        assert_eq!(codex_u.input_tokens, 20803);
        assert_eq!(codex_u.cache_read_tokens, 13056);
        assert_eq!(codex_u.output_tokens, 5);
        assert_eq!(codex_u.total_tokens, 20808);

        // Test real Agy stream-json parser (init + step_update + result)
        let mut ast = StreamParseState {
            context_window_hint: 1_000_000,
            ..Default::default()
        };
        let ag1 = parse_stream_line(
            StreamFormat::AgyStreamJson,
            r#"{"event":"init","conversation_id":"agy-conv-1","init":{"permission_mode":"always-proceed"}}"#,
            &mut ast,
        );
        assert!(matches!(ag1, ParsedLineAction::Status(_)));
        assert_eq!(ast.external_session_id.as_deref(), Some("agy-conv-1"));
        let ag2 = parse_stream_line(
            StreamFormat::AgyStreamJson,
            r#"{"event":"step_update","step_update":{"conversation_id":"agy-conv-1","step_type":"agent_response","state":"ACTIVE","text_delta":"OK"}}"#,
            &mut ast,
        );
        assert_eq!(ag2, ParsedLineAction::Delta("OK".to_owned()));
        let ag3 = parse_stream_line(
            StreamFormat::AgyStreamJson,
            r#"{"event":"step_update","step_update":{"conversation_id":"agy-conv-1","step_type":"agent_response","state":"DONE","text_delta":"\n","usage":{"input_tokens":12505,"output_tokens":21,"cache_read_tokens":100,"total_tokens":12526}}}"#,
            &mut ast,
        );
        assert_eq!(ag3, ParsedLineAction::Delta("\n".to_owned()));
        let ag4 = parse_stream_line(
            StreamFormat::AgyStreamJson,
            r#"{"event":"result","result":{"conversation_id":"agy-conv-1","status":"SUCCESS","response":"OK\n","usage":{"input_tokens":25000,"output_tokens":42,"total_tokens":25042}}}"#,
            &mut ast,
        );
        assert_eq!(ag4, ParsedLineAction::None);
        let agy_u = ast.usage.as_ref().expect("agy usage parsed");
        assert_eq!(agy_u.input_tokens, 12505, "must prefer latest turn step_update usage over cumulative result usage");
        assert_eq!(agy_u.output_tokens, 21);
        assert_eq!(agy_u.cache_read_tokens, 100);
        assert_eq!(agy_u.total_tokens, 12526);

        // Test Pi JSON parser
        let mut pst = StreamParseState {
            context_window_hint: 400_000,
            ..Default::default()
        };
        let _ = parse_stream_line(
            StreamFormat::PiJson,
            r#"{"type":"session","version":3,"id":"pi-sess-7"}"#,
            &mut pst,
        );
        assert_eq!(pst.external_session_id.as_deref(), Some("pi-sess-7"));
        let pa = parse_stream_line(
            StreamFormat::PiJson,
            r#"{"type":"message_update","usage":{"input":100,"output":5,"cacheRead":20,"cacheWrite":0,"totalTokens":105},"assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"Pi OK"}}"#,
            &mut pst,
        );
        assert_eq!(pa, ParsedLineAction::Delta("Pi OK".to_owned()));
        let pi_u = pst.usage.as_ref().expect("pi usage parsed");
        assert_eq!(pi_u.input_tokens, 100);
        assert_eq!(pi_u.output_tokens, 5);
        assert_eq!(pi_u.cache_read_tokens, 20);
        assert_eq!(pi_u.total_tokens, 105);

        // Test Kilo JSON parser
        let mut kst = StreamParseState {
            context_window_hint: 1_000_000,
            ..Default::default()
        };
        let ka = parse_stream_line(
            StreamFormat::KiloJson,
            r#"{"type":"text","sessionID":"ses_kilo_1","part":{"type":"text","text":"Kilo OK"}}"#,
            &mut kst,
        );
        assert_eq!(ka, ParsedLineAction::Delta("Kilo OK".to_owned()));
        assert_eq!(kst.external_session_id.as_deref(), Some("ses_kilo_1"));
        let _ = parse_stream_line(
            StreamFormat::KiloJson,
            r#"{"type":"step_finish","sessionID":"ses_kilo_1","part":{"type":"step-finish","tokens":{"total":15906,"input":271,"output":3,"reasoning":16,"cache":{"read":15616,"write":0}}}}"#,
            &mut kst,
        );
        let kilo_u = kst.usage.as_ref().expect("kilo usage parsed");
        assert_eq!(kilo_u.input_tokens, 271);
        assert_eq!(kilo_u.output_tokens, 19);
        assert_eq!(kilo_u.cache_read_tokens, 15616);
        assert_eq!(kilo_u.total_tokens, 15906);
    }

    #[test]
    fn model_discovery_parsers_and_curated_fallbacks_work_for_all_engines() {
        let agy_raw = "Fetching available models...\ngemini-4-neon-high\tGemini Neon (High)\ngemini-4-neon-low\tGemini Neon (Low)\ngemini-pro-orchestrator-neon\tOrchestrator (Neon)\nclaude-opus-5-5-high\tClaude Opus 5.5 (High)\n";
        let agy_models = parse_agy_models_output(agy_raw);
        assert_eq!(agy_models.len(), 3);
        assert_eq!(agy_models[0].id, "gemini-4-neon");
        assert_eq!(agy_models[0].label, "Gemini Neon");
        assert_eq!(agy_models[0].context_window, 1_000_000);
        assert_eq!(agy_models[1].id, "gemini-pro-orchestrator-neon");
        assert_eq!(agy_models[2].id, "claude-opus-5-5");
        assert_eq!(agy_models[2].label, "Claude Opus 5.5");
        assert_eq!(agy_models[2].provider.as_deref(), Some("Anthropic"));

        let pi_raw = "provider      model              context  max-out  thinking  images\ngroup-openai  gpt-5.6            400K     32.8K    yes       yes\ngroup-openai  gpt-6.3-astra      272K     32.8K    yes       yes\n";
        let pi_models = parse_pi_models_output(pi_raw);
        assert_eq!(pi_models.len(), 2);
        assert_eq!(pi_models[0].id, "group-openai/gpt-5.6");
        assert_eq!(pi_models[0].context_window, 400_000);
        assert_eq!(pi_models[1].context_window, 272_000);

        let kilo_raw = "INFO startup\ndeepseek-official/deepseek-flash\ndeepseek-official/deepseek-v4-pro\n";
        let kilo_models = parse_kilo_models_output(kilo_raw);
        assert_eq!(kilo_models.len(), 2);
        assert_eq!(kilo_models[0].id, "deepseek-official/deepseek-flash");
        assert_eq!(kilo_models[0].provider.as_deref(), Some("deepseek-official"));

        assert_eq!(parse_context_window_str("128K"), Some(128_000));
        assert_eq!(parse_context_window_str("1M"), Some(1_000_000));

        // Verify list_models never returns empty for any of the 7 built-in engines
        let tmp = tempfile::tempdir().expect("tempdir");
        for eng in [
            "antigravity",
            "codex",
            "claude-code",
            "deepseek-harness",
            "pi",
            "cline",
            "kilocode",
        ] {
            let resp = list_models(tmp.path(), eng, false);
            assert_eq!(resp.engine_id, eng);
            assert!(!resp.models.is_empty(), "engine {eng} must never return empty models");
            assert!(!resp.default_model_id.is_empty());
        }
    }

    #[test]
    fn context_preview_and_token_estimation_match_permissions_and_snapshots() {
        assert_eq!(estimate_tokens(""), 0);
        assert_eq!(estimate_tokens("   \n\t "), 0);
        assert!(estimate_tokens("Hello world") >= 2);
        assert!(estimate_tokens("矩阵分解与奇异值分解推导") >= 8);

        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        let note = core_store
            .execute(
                "note.create",
                json!({
                    "title": "矩阵分解",
                    "markdown": "# 矩阵分解\n\n## SVD 分解\n任意矩阵 $A = U \\Sigma V^T$ 可用于降维与特征提取。"
                }),
            )
            .expect("create note");
        let note_id = note["id"].as_str().unwrap().to_owned();

        let routing_store = Store::new(core_store);

        let mut sess = create_session(
            &root,
            Some("Math Session".into()),
            "antigravity".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            Some("gemini-4-neon-high".into()),
            Some("high".into()),
        )
        .unwrap();
        sess.messages.push(AiMessage {
            id: "u1".into(),
            role: "user".into(),
            content: "请帮我解释奇异值分解的几何意义".into(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("antigravity".into()),
            model: Some("gemini-4-neon".into()),
            effort: Some("high".into()),
            context: None,
            status: Some("done".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        sess.usage = Some(AiSessionUsage {
            input_tokens: 1200,
            output_tokens: 300,
            cache_read_tokens: 400,
            cache_write_tokens: 0,
            total_tokens: 1500,
            context_window: 1_000_000,
            estimated: false,
            model: Some("gemini-4-neon".into()),
        });
        save_session(&root, &sess).unwrap();

        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());
        let ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some(note_id.clone()),
            item_title: Some("矩阵分解".into()),
            item_kind: Some("note".into()),
            selected_text: Some("A = U \\Sigma V^T".into()),
            selected_summary: None,
            attach_page: true,
            attach_selection: true,
        };

        let preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&sess),
            "antigravity",
            Some("gemini-4-neon"),
            Some(ctx.clone()),
        );
        assert!(preview.allowed);
        assert!(preview.blocked_reason.is_none());
        assert_eq!(preview.page_title.as_deref(), Some("矩阵分解"));
        assert!(preview.page_content_preview.contains("SVD 分解"));
        assert!(preview.page_chars > 10);
        assert!(preview.page_tokens > 0);
        assert_eq!(preview.selection_preview, "A = U \\Sigma V^T");
        assert!(preview.selection_tokens > 0);
        assert_eq!(preview.history_messages, 1);
        assert!(preview.history_tokens > 0);
        assert_eq!(
            preview.total_estimated_tokens,
            preview.history_tokens + preview.page_tokens + preview.selection_tokens
        );
        assert_eq!(preview.context_window, 1_000_000);
        assert_eq!(preview.reported_usage.as_ref().unwrap().total_tokens, 1500);

        // Switching to a 200K model MUST update context_window immediately instead of reusing stale 1M usage
        let switched_preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&sess),
            "antigravity",
            Some("claude-opus-5-5"),
            Some(ctx.clone()),
        );
        assert_eq!(switched_preview.context_window, 200_000);

        // Switching engines MUST also update context_window immediately
        let switched_eng_preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&sess),
            "deepseek-harness",
            Some("deepseek-reasoner"),
            Some(ctx.clone()),
        );
        assert_eq!(switched_eng_preview.context_window, 128_000);

        // Detaching page excludes page_tokens from total_estimated_tokens
        let mut detached_ctx = ctx.clone();
        detached_ctx.attach_page = false;
        let detached_preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&sess),
            "antigravity",
            Some("gemini-4-neon-high"),
            Some(detached_ctx),
        );
        assert_eq!(
            detached_preview.total_estimated_tokens,
            detached_preview.history_tokens + detached_preview.selection_tokens
        );

        // Denylist profile MUST block the note and strip ALL content & selection preview
        let deny_profile = AiPermissionProfile {
            id: "deny-math".into(),
            name: "Block Math".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec![note_id],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let deny_policy = ResolvedPermissionPolicy::from_profile_with_store(&deny_profile, &routing_store);
        let blocked_preview = build_context_preview(
            &routing_store,
            &deny_policy,
            Some(&sess),
            "antigravity",
            Some("gemini-4-neon-high"),
            Some(ctx),
        );
        assert!(!blocked_preview.allowed);
        assert!(blocked_preview.blocked_reason.as_deref().unwrap().contains("RESTRICTED"));
        assert!(blocked_preview.page_content_preview.is_empty());
        assert_eq!(blocked_preview.page_chars, 0);
        assert_eq!(blocked_preview.page_tokens, 0);
        assert!(blocked_preview.selection_preview.is_empty());
        assert_eq!(blocked_preview.selection_chars, 0);
        assert_eq!(blocked_preview.selection_tokens, 0);
        assert_eq!(blocked_preview.total_estimated_tokens, blocked_preview.history_tokens);
    }

    #[cfg(unix)]
    #[test]
    fn run_tracker_cancels_active_subprocess_cleanly() {
        use std::sync::atomic::AtomicBool;
        use std::time::Instant;

        let tracker = RunTracker::default();
        let child = Command::new("sleep")
            .arg("30")
            .spawn()
            .expect("spawn sleep");
        let child_arc = Arc::new(Mutex::new(Some(child)));
        let cancelled = Arc::new(AtomicBool::new(false));
        tracker.register("sess-cancel", child_arc, cancelled.clone());

        let started = Instant::now();
        assert!(tracker.cancel("sess-cancel"));
        assert!(cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(started.elapsed().as_secs() < 5, "cancellation must terminate child promptly");
        assert!(!tracker.cancel("sess-cancel"), "second cancel should return false");
    }

    #[test]
    fn store_folder_permission_expansion_cascades_to_child_notes() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        let folder = core_store
            .execute("folder.create", json!({ "name": "Secret Research" }))
            .expect("create folder");
        let folder_id = folder["id"].as_str().unwrap().to_owned();

        let inside_note = core_store
            .execute(
                "note.create",
                json!({ "title": "Classified Plan", "body": "secret", "folderId": folder_id }),
            )
            .expect("create inside note");
        let inside_id = inside_note["id"].as_str().unwrap().to_owned();

        let outside_note = core_store
            .execute(
                "note.create",
                json!({ "title": "Public Overview", "body": "hello" }),
            )
            .expect("create outside note");
        let outside_id = outside_note["id"].as_str().unwrap().to_owned();

        let routing_store = Store::new(core_store);

        // Denylist targeting only the folder ID must automatically block the child note
        let deny_profile = AiPermissionProfile {
            id: "deny-folder".into(),
            name: "Block Secret Folder".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec![folder_id.clone()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let deny_policy = ResolvedPermissionPolicy::from_profile_with_store(&deny_profile, &routing_store);
        assert!(!deny_policy.is_item_allowed(&folder_id));
        assert!(!deny_policy.is_item_allowed(&inside_id), "child note inside denied folder MUST be blocked");
        assert!(deny_policy.is_item_allowed(&outside_id), "unrelated note MUST remain allowed");

        // Allowlist targeting only the folder ID must automatically allow the child note and block outside note
        let allow_profile = AiPermissionProfile {
            id: "allow-folder".into(),
            name: "Allow Research Folder".into(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec![folder_id.clone()],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let allow_policy = ResolvedPermissionPolicy::from_profile_with_store(&allow_profile, &routing_store);
        assert!(allow_policy.is_item_allowed(&folder_id));
        assert!(allow_policy.is_item_allowed(&inside_id), "child note inside allowed folder MUST be allowed");
        assert!(!allow_policy.is_item_allowed(&outside_id), "note outside allowed folder MUST be blocked");
    }

    #[test]
    fn pad_and_map_snapshots_and_hierarchy_cascading_work_end_to_end() {
        use crate::ai::runner::{fetch_page_snapshot, format_map_snapshot};

        let tmp = tempfile::tempdir().expect("tempdir");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        // 1. Default Chinese titles recognized for auto-renaming
        assert!(is_default_title("新对话"));
        assert!(is_default_title("新会话"));
        assert!(is_default_title("New Chat"));
        assert!(!is_default_title("Custom Architecture Review"));

        // 2. Create folder + parent Pad + child Code Pad + Topology Map + child Mindmap
        let folder = core_store
            .execute("folder.create", json!({ "name": "Architecture Vault" }))
            .expect("create folder");
        let folder_id = folder["id"].as_str().unwrap().to_owned();

        let parent_pad = core_store
            .execute(
                "canvas.create",
                json!({
                    "title": "Parent Drawio Pad",
                    "folderId": folder_id,
                    "padKind": "drawio"
                }),
            )
            .expect("create parent drawio pad");
        let parent_pad_id = parent_pad["id"].as_str().unwrap().to_owned();

        let child_pad = core_store
            .execute(
                "canvas.create",
                json!({
                    "title": "System Flow",
                    "parentDiagramId": parent_pad_id,
                    "padKind": "code",
                    "diagramType": "sequence",
                    "codeSource": "sequenceDiagram\n  Alice->>Bob: Hello!"
                }),
            )
            .expect("create child code pad");
        let child_pad_id = child_pad["id"].as_str().unwrap().to_owned();

        let map_folder = core_store
            .execute("topology.folder.create", json!({ "name": "Map Vault" }))
            .expect("create topology folder");
        let map_folder_id = map_folder["id"].as_str().unwrap().to_owned();

        let parent_map = core_store
            .execute(
                "topology.create",
                json!({
                    "title": "Service Topology",
                    "folderId": map_folder_id,
                    "mapKind": "topology",
                    "nodes": [
                        { "id": "n1", "label": "API Gateway", "kind": "service", "x": 0, "y": 0 },
                        { "id": "n2", "label": "Auth DB", "kind": "database", "x": 100, "y": 0 }
                    ],
                    "edges": [
                        { "id": "e1", "sourceNodeId": "n1", "targetNodeId": "n2", "label": "SQL" }
                    ]
                }),
            )
            .expect("create topology map");
        let parent_map_id = parent_map["id"].as_str().unwrap().to_owned();

        let child_map = core_store
            .execute(
                "topology.create",
                json!({
                    "title": "Child Mindmap",
                    "parentMapId": parent_map_id,
                    "mapKind": "mindmap"
                }),
            )
            .expect("create child mindmap");
        let child_map_id = child_map["id"].as_str().unwrap().to_owned();

        let routing_store = Store::new(core_store);

        // 3. Verify Pad snapshot extracts `codeSource` for Code Pad and `xmlContent` for Draw.io Pad
        let code_pad_snap = fetch_page_snapshot(
            &routing_store,
            &AiContext {
                section: Some("pad".into()),
                item_id: Some(child_pad_id.clone()),
                item_kind: Some("pad".into()),
                attach_page: true,
                ..Default::default()
            },
        )
        .expect("code pad snapshot");
        assert!(code_pad_snap.contains("sequenceDiagram"), "must include codeSource");
        assert!(code_pad_snap.contains("Alice->>Bob: Hello!"));

        let drawio_pad_snap = fetch_page_snapshot(
            &routing_store,
            &AiContext {
                section: Some("pad".into()),
                item_id: Some(parent_pad_id.clone()),
                item_kind: Some("pad".into()),
                attach_page: true,
                ..Default::default()
            },
        )
        .expect("drawio pad snapshot");
        assert!(drawio_pad_snap.contains("<mxfile"), "must include xmlContent");

        // 4. Verify Topology Map snapshot extracts nodes & edges, and Mindmap formatter extracts topic tree
        let map_snap = fetch_page_snapshot(
            &routing_store,
            &AiContext {
                section: Some("map".into()),
                item_id: Some(parent_map_id.clone()),
                item_kind: Some("map".into()),
                attach_page: true,
                ..Default::default()
            },
        )
        .expect("topology map snapshot");
        assert!(map_snap.contains("API Gateway"), "must include topology node labels");
        assert!(map_snap.contains("Auth DB"));
        assert!(map_snap.contains("n1 -> n2 : SQL"), "must include topology edges");

        let mindmap_snap = format_map_snapshot(&json!({
            "title": "Research Roadmap",
            "mapKind": "mindmap",
            "mindmap": {
                "root": {
                    "title": "Security Core",
                    "children": [
                        { "title": "Fuzzing Engine", "children": [{ "title": "Corpus Mutator" }] },
                        { "title": "Static Analysis" }
                    ]
                }
            }
        }))
        .expect("mindmap snapshot");
        assert!(mindmap_snap.contains("- Security Core"));
        assert!(mindmap_snap.contains("  - Fuzzing Engine"));
        assert!(mindmap_snap.contains("    - Corpus Mutator"));

        // 5. Verify folder & parent permission cascading covers Pads (parentDiagramId) AND Maps (topology.folder + topology.list + parentMapId)
        let deny_folder_prof = AiPermissionProfile {
            id: "deny-arch".into(),
            name: "Block Arch Vault".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec![folder_id.clone(), map_folder_id.clone()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let policy = ResolvedPermissionPolicy::from_profile_with_store(&deny_folder_prof, &routing_store);
        assert!(!policy.is_item_allowed(&parent_pad_id), "pad in denied folder must be blocked");
        assert!(!policy.is_item_allowed(&child_pad_id), "child pad under parentDiagramId must be blocked");
        assert!(!policy.is_item_allowed(&parent_map_id), "topology map in denied folder must be blocked");
        assert!(!policy.is_item_allowed(&child_map_id), "child map under parentMapId must be blocked");
    }

    #[test]
    #[ignore = "hits live local installed AI CLIs (agy, claude, codex, kilo, pi)"]
    fn live_cli_smoke_tests_exact_runner_plans_and_parsers() {
        use std::io::{BufRead, BufReader, Write};
        use std::process::Stdio;
        use crate::ai::engines::augmented_path_env;

        let tmp = tempfile::tempdir().expect("tempdir");
        let engines = list_engines(tmp.path());

        let run_live = |engine_id: &str, model: Option<&str>, effort: Option<&str>, require_ok_text: bool| {
            let eng = engines
                .iter()
                .find(|e| e.id == engine_id)
                .unwrap_or_else(|| panic!("engine {engine_id} missing"));
            assert!(eng.available, "expected {engine_id} to be detected on this machine");

            let models_resp = list_models(tmp.path(), engine_id, true);
            assert!(
                !models_resp.models.is_empty(),
                "{engine_id}: ai.models.list returned empty"
            );
            println!(
                "[LIVE] {engine_id}: resolved={:?} models={} default={} supportsEffort={}",
                eng.resolved_path,
                models_resp.models.len(),
                models_resp.default_model_id,
                models_resp.supports_effort
            );

            let plan = build_cli_command(
                eng,
                "Reply with exactly: OK",
                None,
                &Uuid::new_v4().to_string(),
                model,
                effort,
            );

            let mut cmd = Command::new(&plan.program);
            cmd.args(&plan.args)
                .env("PATH", augmented_path_env(&[]))
                .stdout(Stdio::piped())
                .stderr(Stdio::piped());
            if plan.stdin_prompt.is_some() {
                cmd.stdin(Stdio::piped());
            } else {
                cmd.stdin(Stdio::null());
            }

            let mut child = cmd.spawn().unwrap_or_else(|e| panic!("spawn {engine_id}: {e}"));
            if let Some(ref stdin_text) = plan.stdin_prompt {
                if let Some(mut stdin) = child.stdin.take() {
                    stdin.write_all(stdin_text.as_bytes()).unwrap();
                    stdin.flush().unwrap();
                }
            }

            let stdout = child.stdout.take().unwrap();
            let mut state = StreamParseState {
                external_session_id: plan.predefined_external_session_id.clone(),
                context_window_hint: 200_000,
                ..Default::default()
            };
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                let _ = parse_stream_line(plan.stream_format, &line, &mut state);
            }
            let status = child.wait().unwrap();
            let mut stderr = String::new();
            if let Some(mut err_pipe) = child.stderr.take() {
                let _ = std::io::Read::read_to_string(&mut err_pipe, &mut stderr);
            }
            println!(
                "[LIVE] {engine_id}: exit={:?} ext_id={:?} text={:?} usage={:?} last_err={:?}",
                status.code(),
                state.external_session_id,
                state.accumulated.trim(),
                state.usage,
                state.last_error
            );
            assert!(
                status.success(),
                "{engine_id} failed with status={:?}, stderr={}",
                status.code(),
                stderr
            );
            assert!(
                !stderr.contains("took \"--dangerously-skip-permissions\" as its prompt"),
                "{engine_id} hit -p flag bug!"
            );
            if require_ok_text {
                assert!(
                    state.accumulated.contains("OK"),
                    "{engine_id} expected OK in output, got {:?}",
                    state.accumulated
                );
                assert!(
                    state.usage.is_some(),
                    "{engine_id} expected real parsed usage"
                );
            }
        };

        // Test all critical agy model+effort combinations (default, suffixed+different effort, orchestrator+effort, clamped xhigh)
        run_live("antigravity", Some("gemini-4-neon-high"), Some("medium"), true);
        run_live("antigravity", Some("gemini-pro-orchestrator-neon"), Some("low"), true);
        run_live("antigravity", Some("claude-opus-5-5"), Some("xhigh"), true);
        run_live("claude-code", None, Some("low"), true);
        run_live("codex", None, Some("low"), true);
        run_live("kilocode", Some("deepseek-official/deepseek-flash"), None, true);

        // Pi: verify CLI flags, REAL parsed JSON session event (do NOT pre-seed external_session_id!),
        // and run Pi's discovered thinking-capable default model.
        let pi_eng = engines.iter().find(|e| e.id == "pi").expect("pi engine");
        assert!(pi_eng.available, "expected pi to be detected");
        let pi_models = list_models(tmp.path(), "pi", true);
        assert!(!pi_models.models.is_empty());
        assert!(
            !pi_models.default_model_id.contains("codex-auto-review"),
            "pi default model should prefer a thinking-capable model, got {}",
            pi_models.default_model_id
        );
        let pi_plan = build_cli_command(
            pi_eng,
            "Reply with exactly: OK",
            None,
            &Uuid::new_v4().to_string(),
            Some(pi_models.default_model_id.as_str()),
            Some("low"),
        );
        let pi_out = Command::new(&pi_plan.program)
            .args(&pi_plan.args)
            .env("PATH", augmented_path_env(&[]))
            .output()
            .expect("run pi");
        let mut pi_state = StreamParseState {
            external_session_id: None, // MUST come from real parsed Pi JSON `session` event!
            context_window_hint: 400_000,
            ..Default::default()
        };
        for line in String::from_utf8_lossy(&pi_out.stdout).lines() {
            let _ = parse_stream_line(pi_plan.stream_format, line, &mut pi_state);
        }
        assert!(pi_out.status.success(), "pi CLI process exited non-zero");
        assert!(
            pi_state.external_session_id.is_some(),
            "pi MUST emit a real JSON session event with id"
        );
        let pi_has_ok = pi_state.accumulated.contains("OK");
        let pi_upstream_5xx = pi_state
            .last_error
            .as_deref()
            .is_some_and(|e| e.contains("503:") || e.contains("502:") || e.contains("500:"));
        println!(
            "[LIVE] pi: default_model={} cli_flags=OK upstream_status={} parsed_session_id={:?} text={:?} last_err={:?}",
            pi_models.default_model_id,
            if pi_has_ok { "LIVE_OK" } else if pi_upstream_5xx { "UPSTREAM_5XX_OUTAGE" } else { "UNEXPECTED_ERR" },
            pi_state.external_session_id,
            pi_state.accumulated.trim(),
            pi_state.last_error
        );
        assert!(
            pi_has_ok || pi_upstream_5xx,
            "pi failed with non-5xx error: {:?} stderr={}",
            pi_state.last_error,
            String::from_utf8_lossy(&pi_out.stderr)
        );
    }

    #[test]
    fn astra_p0_locked_note_blocks_both_body_and_captured_selection() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        core_store
            .execute("security.setPassword", json!({ "password": "secret-pass-123" }))
            .expect("set password");

        let note = core_store
            .execute(
                "note.create",
                json!({
                    "title": "Private Vault",
                    "markdown": "# Private Vault\n\nSensitive body content with token XYZ-999."
                }),
            )
            .expect("create note");
        let note_id = note["id"].as_str().unwrap().to_owned();

        // Simulate user capturing a selection BEFORE locking and closing the note
        let captured_ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some(note_id.clone()),
            item_title: Some("Private Vault".into()),
            item_kind: Some("note".into()),
            selected_text: Some("Sensitive selection XYZ-999".into()),
            selected_summary: Some("27 chars".into()),
            attach_page: true,
            attach_selection: true,
        };

        // Now lock and close the note (simulating lock-after-selection / relock-before-send)
        core_store
            .execute("note.lock", json!({ "id": note_id, "password": "secret-pass-123" }))
            .expect("lock note");
        let _ = core_store.execute("note.close", json!({ "id": note_id }));

        let routing_store = Store::new(core_store);
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());

        // 1. Shared context gate MUST block both page AND previously captured selection
        let gate = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(captured_ctx.clone()));
        assert!(gate.blocked, "locked note MUST be blocked by context gate");
        assert!(gate.block_notice.as_deref().unwrap().contains("LOCKED"));
        let sc = gate.sanitized_context.as_ref().unwrap();
        assert!(!sc.attach_page);
        assert!(!sc.attach_selection);
        assert!(sc.selected_text.is_none(), "locked note selection MUST be stripped");

        // 2. Context preview MUST report allowed=false and strip ALL content & selection
        let preview = build_context_preview(
            &routing_store,
            &full_policy,
            None,
            "antigravity",
            Some("gemini-4-neon"),
            Some(captured_ctx),
        );
        assert!(!preview.allowed);
        assert!(preview.blocked_reason.as_deref().unwrap().contains("LOCKED"));
        assert!(preview.page_content_preview.is_empty());
        assert_eq!(preview.page_chars, 0);
        assert!(preview.selection_preview.is_empty());
        assert_eq!(preview.selection_chars, 0);
        assert_eq!(preview.selection_tokens, 0);

        // 3. Outbound prompt built from gate MUST NOT leak selection or body
        let outbound = build_full_prompt(
            "Summarize this",
            &full_policy,
            &gate,
            Some("SHOULD NEVER LEAK"),
            None,
            "/tmp/aexus",
            false,
        );
        assert!(outbound.contains("LOCKED NOTE NOTICE"));
        assert!(!outbound.contains("Sensitive selection XYZ-999"));
        assert!(!outbound.contains("SHOULD NEVER LEAK"));
    }

    #[test]
    fn astra_p0_fail_closed_missing_corrupt_and_referenced_permission_profiles() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");
        let routing_store = Store::new(core_store);

        // 1. Missing profile ID MUST fail closed (never silently return Full Access)
        assert!(resolve_profile_strict(&root, "non-existent-profile").is_err());

        // 2. Deleting a profile referenced by a session MUST fail closed without replacement
        save_profile(
            &root,
            AiPermissionProfile {
                id: "strict-ro".into(),
                name: "Strict RO".into(),
                mode: PermissionMode::Readonly,
                allowed_ids: vec![],
                denied_ids: vec![],
                allow_cli_write: false,
                is_default: None,
            rule_revision: 0,
            },
        )
        .unwrap();
        let sess = create_session(
            &root,
            Some("Protected".into()),
            "codex".into(),
            "strict-ro".into(),
            None,
            None,
        )
        .unwrap();
        assert!(
            delete_profile(&root, "strict-ro").is_err(),
            "deleting referenced profile without replacement must fail closed"
        );
        // Deleting WITH explicit replacement reassigns cleanly
        delete_profile_with_replacement(&root, "strict-ro", Some(FULL_ACCESS_PROFILE_ID))
            .expect("delete with explicit replacement");
        let updated_sess = get_session(&root, &sess.id).unwrap();
        assert_eq!(updated_sess.permission_profile_id, FULL_ACCESS_PROFILE_ID);

        // 3. Corrupt permissions.json MUST fail closed in load_profiles_strict, resolve_profile_strict, and ai.context.preview
        fs::create_dir_all(&root).unwrap();
        fs::write(root.join("permissions.json"), "{ this is not valid json").unwrap();
        assert!(load_profiles_strict(&root).is_err());
        assert!(resolve_profile_strict(&root, FULL_ACCESS_PROFILE_ID).is_err());

        let preview_val = handle_context_preview(
            &routing_store,
            &root,
            json!({
                "permissionProfileId": FULL_ACCESS_PROFILE_ID,
                "context": {
                    "section": "notes",
                    "itemId": "note-1",
                    "selectedText": "must not leak",
                    "attachPage": true,
                    "attachSelection": true
                }
            }),
        )
        .expect("fail-closed preview returns blocked AiContextPreview");
        assert_eq!(preview_val["allowed"], json!(false));
        assert!(preview_val["blockedReason"].as_str().unwrap().contains("corrupted"));
        assert_eq!(preview_val["selectionPreview"], json!(""));
    }

    #[test]
    fn astra_p1_permission_tightening_isolates_history_and_run_tracker_generation_ownership() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");
        let routing_store = Store::new(core_store);

        let mut sess = create_session(
            &root,
            Some("Audit".into()),
            "antigravity".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            Some("gemini-4-neon".into()),
            Some("medium".into()),
        )
        .unwrap();
        sess.external_session_id = Some("ext-full-123".into());
        sess.messages.push(AiMessage {
            id: "u1".into(),
            role: "user".into(),
            content: "Top secret full-access note body content".into(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("antigravity".into()),
            model: Some("gemini-4-neon".into()),
            effort: Some("medium".into()),
            context: None,
            status: Some("done".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &sess).unwrap();

        // Tighten permission profile -> MUST clear external_session_id AND set transcript_start_index
        let tightened = update_session(
            &root,
            &sess.id,
            None,
            None,
            Some("restricted-ro".into()),
            None,
            None,
        )
        .unwrap();
        assert_eq!(tightened.external_session_id, None);
        assert_eq!(tightened.transcript_start_index, Some(1));
        assert!(tightened.eligible_history_messages(0).is_empty());

        let ro_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "restricted-ro".into(),
            name: "Restricted".into(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });
        let preview = build_context_preview(
            &routing_store,
            &ro_policy,
            Some(&tightened),
            "antigravity",
            Some("gemini-4-neon"),
            None,
        );
        assert_eq!(preview.history_messages, 0);
        assert_eq!(preview.history_tokens, 0);

        // RunTracker generation ownership: replacement run MUST NOT be unregistered by superseded run
        let tracker = RunTracker::default();
        let h1 = tracker.begin_run("s-race");
        assert!(tracker.is_active_run("s-race", h1.run_id));
        let h2 = tracker.begin_run("s-race");
        assert!(h1.cancelled.load(std::sync::atomic::Ordering::SeqCst), "old run must be marked cancelled");
        assert!(!h2.cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(!tracker.is_active_run("s-race", h1.run_id));
        assert!(tracker.is_active_run("s-race", h2.run_id));

        // Old worker cleaning up MUST NOT remove replacement run h2
        tracker.unregister_if_matches("s-race", h1.run_id);
        assert!(tracker.is_active_run("s-race", h2.run_id));
        assert!(tracker.cancel("s-race"), "replacement run h2 must still be cancellable");
        assert!(h2.cancelled.load(std::sync::atomic::Ordering::SeqCst));

        // Read-only CLI flags tightening
        let make_eng = |id: &str, cmd: &str| engines::AiEngineInfo {
            id: id.into(),
            name: id.into(),
            command: cmd.into(),
            resolved_path: Some(format!("/usr/local/bin/{cmd}")),
            available: true,
            custom_command: None,
            extra_args: None,
            built_in: true,
            description: String::new(),
        };
        let codex_ro = build_cli_command_with_policy(&make_eng("codex", "codex"), "hi", None, "s1", None, None, true);
        assert!(codex_ro.args.windows(2).any(|w| w == ["--sandbox", "read-only"]));
        assert!(!codex_ro.args.contains(&"--dangerously-bypass-approvals-and-sandbox".to_owned()));

        let claude_ro = build_cli_command_with_policy(&make_eng("claude-code", "claude"), "hi", None, "s1", None, None, true);
        assert!(claude_ro.args.windows(2).any(|w| w == ["--disallowedTools", "Edit,Write,NotebookEdit"]));

        let pi_ro = build_cli_command_with_policy(&make_eng("pi", "pi"), "hi", None, "s1", None, None, true);
        assert!(pi_ro.args.windows(2).any(|w| w == ["--tools", "read,grep,find,ls"]));
    }

    #[test]
    fn astra_p1_p2_stateless_preview_cap_and_nested_note_page_hierarchy() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        // Create parent page -> child page -> grandchild note hierarchy
        let parent_page = core_store
            .execute("pages.create", json!({ "title": "Parent Workspace Page" }))
            .expect("create parent page");
        let parent_page_id = parent_page["id"].as_str().unwrap().to_owned();

        let child_page = core_store
            .execute(
                "pages.create",
                json!({ "title": "Child Workspace Page", "parentPageId": parent_page_id }),
            )
            .expect("create child page");
        let child_page_id = child_page["id"].as_str().unwrap().to_owned();

        let routing_store = Store::new(core_store);

        let deny_parent = AiPermissionProfile {
            id: "deny-parent-page".into(),
            name: "Block Parent Page".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec![parent_page_id.clone()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let deny_policy = ResolvedPermissionPolicy::from_profile_with_store(&deny_parent, &routing_store);
        assert!(!deny_policy.is_item_allowed(&parent_page_id));
        assert!(
            !deny_policy.is_item_allowed(&child_page_id),
            "nested child page under parentPageId MUST inherit denied policy"
        );

        // Stateless session with 20 messages MUST cap context preview history_messages to 12
        let mut sess = create_session(
            &root,
            Some("Long Stateless".into()),
            "cline".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            None,
            None,
        )
        .unwrap();
        for i in 0..20 {
            sess.messages.push(AiMessage {
                id: format!("m-{i}"),
                role: if i % 2 == 0 { "user" } else { "assistant" }.into(),
                content: format!("Turn {i} message body"),
                thinking: None,
                tool_calls: None,
                engine_id: Some("cline".into()),
                model: None,
                effort: None,
                context: None,
                status: Some("done".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            });
        }
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());
        let preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&sess),
            "cline",
            None,
            None,
        );
        assert_eq!(preview.history_messages, 12, "stateless preview must match 12-turn transcript cap");
    }

    #[test]
    fn astra_r2_all_p0_p1_regressions_codex_ro_turn2_selection_gate_inplace_save_pi_iso_transcript_utf8() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        // --- 1. [P0 #1] Read-only Codex MUST stay `--sandbox read-only` on Turn 2+ even with external_session_id ---
        let codex_eng = engines::AiEngineInfo {
            id: "codex".into(),
            name: "Codex".into(),
            command: "codex".into(),
            resolved_path: Some("/usr/local/bin/codex".into()),
            available: true,
            custom_command: None,
            extra_args: None,
            built_in: true,
            description: String::new(),
        };
        let t1 = build_cli_command_with_policy(&codex_eng, "turn 1", None, "s1", None, None, true);
        assert!(t1.args.windows(2).any(|w| w == ["--sandbox", "read-only"]));
        assert!(!t1.args.contains(&"--dangerously-bypass-approvals-and-sandbox".to_owned()));

        let t2 = build_cli_command_with_policy(&codex_eng, "turn 2", Some("thread-turn-1"), "s1", None, None, true);
        assert!(t2.args.windows(2).any(|w| w == ["--sandbox", "read-only"]), "Turn 2 read-only codex MUST preserve --sandbox read-only");
        assert!(!t2.args.contains(&"resume".to_owned()), "Turn 2 read-only codex must not invoke unsandboxed resume");
        assert!(!t2.args.contains(&"--dangerously-bypass-approvals-and-sandbox".to_owned()));

        // --- 2. [P0 #2] Selection-only with locked note OR missing source itemId MUST be blocked ---
        core_store
            .execute("security.setPassword", json!({ "password": "pw-123" }))
            .expect("set password");
        let locked_note = core_store
            .execute("note.create", json!({ "title": "Secret", "markdown": "Top secret body" }))
            .expect("create note");
        let locked_id = locked_note["id"].as_str().unwrap().to_owned();
        core_store
            .execute("note.lock", json!({ "id": locked_id, "password": "pw-123" }))
            .expect("lock note");
        let _ = core_store.execute("note.close", json!({ "id": locked_id }));

        let routing_store = Store::new(core_store);
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());

        // Selection-only retry with locked source itemId (`attachPage=false, attachSelection=true`)
        let sel_locked = AiContext {
            section: Some("notes".into()),
            item_id: Some(locked_id.clone()),
            item_title: Some("Secret".into()),
            item_kind: Some("note".into()),
            selected_text: Some("Secret snippet".into()),
            selected_summary: None,
            attach_page: false,
            attach_selection: true,
        };
        let gate_locked = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(sel_locked));
        assert!(gate_locked.blocked);
        assert!(gate_locked.sanitized_context.as_ref().unwrap().selected_text.is_none());

        // Selection-only retry with MISSING source itemId (`itemId=None, attachSelection=true`) -> FAIL CLOSED!
        let sel_missing_id = AiContext {
            section: Some("notes".into()),
            item_id: None,
            item_title: None,
            item_kind: None,
            selected_text: Some("Orphaned selection".into()),
            selected_summary: None,
            attach_page: false,
            attach_selection: true,
        };
        let gate_unverified = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(sel_missing_id));
        assert!(gate_unverified.blocked, "selection without source itemId MUST fail closed");
        assert!(gate_unverified.block_notice.as_deref().unwrap().contains("UNVERIFIED SELECTION"));
        assert!(gate_unverified.sanitized_context.as_ref().unwrap().selected_text.is_none());

        // --- 3. [P0 #3] In-place save_profile tightening isolates sessions + bumps policy_generation ---
        let prof_v1 = AiPermissionProfile {
            id: "team-policy".into(),
            name: "Team Policy".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        save_profile(&root, prof_v1.clone()).unwrap();

        let mut sess = create_session(
            &root,
            Some("Team Chat".into()),
            "pi".into(),
            "team-policy".into(),
            None,
            Some("high".into()),
        )
        .unwrap();
        sess.external_session_id = Some("pi-native-gen0".into());
        sess.messages.push(AiMessage {
            id: "m-old".into(),
            role: "user".into(),
            content: "Before tightening".into(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("pi".into()),
            model: None,
            effort: Some("high".into()),
            context: None,
            status: Some("done".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &sess).unwrap();

        // In-place edit tightening the SAME profile ID
        let mut prof_v2 = prof_v1;
        prof_v2.denied_ids.push(locked_id);
        let outcome = save_profile_with_affected_sessions(&root, prof_v2).unwrap();
        assert!(outcome.isolation_errors.is_empty());
        assert_eq!(outcome.affected_sessions, vec![sess.id.clone()]);

        let reloaded = get_session(&root, &sess.id).unwrap();
        assert_eq!(reloaded.external_session_id, None, "in-place profile edit MUST clear external_session_id");
        assert_eq!(reloaded.transcript_start_index, Some(1), "in-place profile edit MUST advance transcript_start_index");
        assert_eq!(reloaded.policy_generation, 1, "in-place profile edit MUST bump policy_generation");
        assert_eq!(reloaded.policy_rule_revision, 1, "in-place profile edit MUST sync policy_rule_revision");

        // Stale finalizer with policy_generation=0 MUST NOT restore external_session_id or usage!
        let tracker = Arc::new(RunTracker::default());
        let h_stale = tracker.begin_run(&sess.id);
        let stale_check = FinalizeOwnerCheck {
            tracker: tracker.clone(),
            run_id: h_stale.run_id,
            expected_engine_id: "pi".into(),
            expected_permission_profile_id: "team-policy".into(),
            expected_policy_generation: 0, // stale!
        };
        let wrote = finalize_session_message(
            &root,
            &sess.id,
            "m-old",
            "Before tightening",
            "done",
            Some("stale-ext-should-not-stick".into()),
            Some(AiSessionUsage {
                input_tokens: 999,
                output_tokens: 1,
                total_tokens: 1000,
                context_window: 200_000,
                ..Default::default()
            }),
            &stale_check,
        )
        .expect("persistence succeeded");
        assert!(!wrote, "stale policy_generation finalizer MUST NOT overwrite session metadata");
        let after_stale = get_session(&root, &sess.id).unwrap();
        assert_eq!(after_stale.external_session_id, None);
        assert_eq!(after_stale.usage, None);

        // --- 4. [P0 #4] Pi mints a brand-new UUID after permission change (never reuses fixed aexus_session_id) ---
        let pi_eng = engines::AiEngineInfo {
            id: "pi".into(),
            name: "Pi".into(),
            command: "pi".into(),
            resolved_path: Some("/usr/local/bin/pi".into()),
            available: true,
            custom_command: None,
            extra_args: None,
            built_in: true,
            description: String::new(),
        };
        let pi_turn_before = build_cli_command(&pi_eng, "turn 1", None, &sess.id, None, None);
        let sid_before = pi_turn_before.predefined_external_session_id.clone().unwrap();
        assert_ne!(sid_before, sess.id);

        // Within same permission generation -> reuses sid_before
        let pi_turn_same = build_cli_command(&pi_eng, "turn 2", Some(&sid_before), &sess.id, None, None);
        assert_eq!(pi_turn_same.predefined_external_session_id.as_deref(), Some(sid_before.as_str()));

        // After permission change clears external_session_id -> mints a DIFFERENT UUID
        let pi_turn_after = build_cli_command(&pi_eng, "turn 3", None, &sess.id, None, None);
        let sid_after = pi_turn_after.predefined_external_session_id.clone().unwrap();
        assert_ne!(sid_after, sid_before, "Pi MUST use a distinct native --session-id after permission change");
        assert_ne!(sid_after, sess.id);

        // --- 5. [P1 #5] Preview with unreadable explicit sessionId MUST fail closed ---
        let bad_preview = handle_context_preview(
            &routing_store,
            &root,
            json!({
                "sessionId": "does-not-exist-sess",
                "context": {
                    "section": "notes",
                    "itemId": "note-1",
                    "selectedText": "should not leak",
                    "attachPage": true,
                    "attachSelection": true
                }
            }),
        )
        .unwrap();
        assert_eq!(bad_preview["allowed"], json!(false));
        assert!(bad_preview["blockedReason"].as_str().unwrap().contains("does-not-exist-sess"));
        assert_eq!(bad_preview["selectionPreview"], json!(""));

        // --- 6. [P1 #10] 14,000-char transcript cap: UTF-8 CJK char count + newest-first retention + exact cap ---
        let cjk_body: String = std::iter::repeat('汉').take(5_000).collect(); // 5,000 chars, 15,000 UTF-8 bytes!
        let cjk_msgs = vec![
            AiMessage {
                id: "c1".into(),
                role: "user".into(),
                content: cjk_body,
                thinking: None,
                tool_calls: None,
                engine_id: None,
                model: None,
                effort: None,
                context: None,
                status: Some("done".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            },
            AiMessage {
                id: "c2".into(),
                role: "assistant".into(),
                content: "NEWEST_SHORT_REPLY".into(),
                thinking: None,
                tool_calls: None,
                engine_id: None,
                model: None,
                effort: None,
                context: None,
                status: Some("done".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            },
        ];
        let (cjk_tx, cjk_cnt) = format_rolling_transcript_with_count(&cjk_msgs, 12, 14_000);
        let cjk_tx = cjk_tx.expect("cjk transcript");
        assert_eq!(cjk_cnt, 2, "5,000 CJK chars + short newest MUST BOTH fit within 14,000 Unicode chars");
        assert!(cjk_tx.contains("NEWEST_SHORT_REPLY"));
        assert!(cjk_tx.chars().count() <= 14_000);

        // Oversized oldest + short newest -> MUST keep newest (never drop newest!)
        let huge_old: String = std::iter::repeat('A').take(18_000).collect();
        let newest_msgs = vec![
            AiMessage {
                id: "a1".into(),
                role: "user".into(),
                content: huge_old,
                thinking: None,
                tool_calls: None,
                engine_id: None,
                model: None,
                effort: None,
                context: None,
                status: Some("done".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            },
            AiMessage {
                id: "a2".into(),
                role: "assistant".into(),
                content: "CRITICAL_NEWEST_MSG".into(),
                thinking: None,
                tool_calls: None,
                engine_id: None,
                model: None,
                effort: None,
                context: None,
                status: Some("done".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            },
        ];
        let (capped_tx, _) = format_rolling_transcript_with_count(&newest_msgs, 12, 14_000);
        let capped_tx = capped_tx.expect("capped transcript");
        assert!(capped_tx.contains("CRITICAL_NEWEST_MSG"), "newest turn MUST be retained");
        assert!(capped_tx.chars().count() <= 14_000, "strictly <= 14,000 Unicode chars (got {})", capped_tx.chars().count());

        // Single 18,000-char message -> strictly <= 14,000 chars
        let (single_tx, single_cnt) = format_rolling_transcript_with_count(&newest_msgs[..1], 12, 14_000);
        let single_tx = single_tx.expect("single truncated transcript");
        assert_eq!(single_cnt, 1);
        assert!(single_tx.chars().count() <= 14_000);

        // --- 7. [P1 #12] Persist effort + retry link fields in camelCase ---
        let retry_msg = AiMessage {
            id: "r2".into(),
            role: "assistant".into(),
            content: "Retried answer".into(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("codex".into()),
            model: Some("gpt-6.3-astra".into()),
            effort: Some("high".into()),
            context: None,
            status: Some("done".into()),
            retry_of_message_id: Some("r1".into()),
            retried_by_message_id: None,
            created_at: now_iso(),
        };
        let serialized = serde_json::to_value(&retry_msg).unwrap();
        assert_eq!(serialized["effort"], json!("high"));
        assert_eq!(serialized["retryOfMessageId"], json!("r1"));
    }

    #[test]
    fn astra_r3_p0_p1_unresolved_selection_retryable_profile_isolation_failed_write_and_usage_model_window() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");
        let db_path = tmp.path().join("workspace.sqlite");
        let mut core_store = aexus_note_core::AexusStore::open(&db_path).expect("open temp store");

        let real_note = core_store
            .execute("note.create", json!({ "title": "Active Note", "markdown": "Hello active note" }))
            .expect("create real note");
        let real_note_id = real_note["id"].as_str().unwrap().to_owned();

        let deleted_note = core_store
            .execute("note.create", json!({ "title": "Soon Deleted", "markdown": "Secret before delete" }))
            .expect("create deleted note");
        let deleted_note_id = deleted_note["id"].as_str().unwrap().to_owned();
        core_store
            .execute("note.delete", json!({ "id": deleted_note_id }))
            .expect("delete note");

        let routing_store = Store::new(core_store);
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());

        // --- 1. [P0 #1] Nonexistent UUID & deleted note UUID MUST block selection text AND summary under Full Access ---
        let nonexistent_ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some("99999999-9999-9999-9999-999999999999".into()),
            item_title: Some("Ghost Note".into()),
            item_kind: Some("note".into()),
            selected_text: Some("Ghost selection".into()),
            selected_summary: Some("15 chars".into()),
            attach_page: false,
            attach_selection: true,
        };
        let gate_nonexistent = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(nonexistent_ctx.clone()));
        assert!(gate_nonexistent.blocked, "nonexistent source UUID MUST block selection under Full Access");
        assert!(gate_nonexistent.block_notice.as_deref().unwrap().contains("UNVERIFIED SELECTION"));
        assert!(gate_nonexistent.sanitized_context.as_ref().unwrap().selected_text.is_none());
        assert!(gate_nonexistent.sanitized_context.as_ref().unwrap().selected_summary.is_none());

        let deleted_ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some(deleted_note_id),
            item_title: Some("Soon Deleted".into()),
            item_kind: Some("note".into()),
            selected_text: Some("Deleted selection".into()),
            selected_summary: Some("17 chars".into()),
            attach_page: false,
            attach_selection: true,
        };
        let gate_deleted = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(deleted_ctx));
        assert!(gate_deleted.blocked, "deleted note source UUID MUST block selection");
        assert!(gate_deleted.sanitized_context.as_ref().unwrap().selected_text.is_none());

        // Active unlocked note selection still passes cleanly!
        let valid_ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some(real_note_id),
            item_title: Some("Active Note".into()),
            item_kind: Some("note".into()),
            selected_text: Some("Hello active".into()),
            selected_summary: None,
            attach_page: false,
            attach_selection: true,
        };
        let gate_valid = evaluate_context_gate_with_store(&full_policy, &routing_store, Some(valid_ctx));
        assert!(!gate_valid.blocked, "valid unlocked note selection must pass");
        assert_eq!(gate_valid.sanitized_context.as_ref().unwrap().selected_text.as_deref(), Some("Hello active"));

        // --- 2. [P1 #5] Legacy usage with `model: None` MUST NOT override current model's context_window ---
        let mut legacy_sess = create_session(
            &root,
            Some("Legacy Window".into()),
            "codex".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            Some("gpt-6.3-astra".into()),
            None,
        )
        .unwrap();
        legacy_sess.usage = Some(AiSessionUsage {
            input_tokens: 5000,
            output_tokens: 100,
            cache_read_tokens: 0,
            cache_write_tokens: 0,
            total_tokens: 5100,
            context_window: 999_999,
            estimated: false,
            model: None, // missing model!
        });
        let legacy_preview = build_context_preview(
            &routing_store,
            &full_policy,
            Some(&legacy_sess),
            "codex",
            Some("gpt-6.3-astra"),
            None,
        );
        assert_eq!(
            legacy_preview.context_window, 272_000,
            "missing usage.model MUST NOT reuse stale 999_999 window"
        );

        // --- 3. [P0 #2] & [P1 #3] Filesystem failure during in-place save_profile + retry convergence + finalize_session_message error propagation ---
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;

            let prof_v1 = AiPermissionProfile {
                id: "retryable-prof".into(),
                name: "Retryable".into(),
                mode: PermissionMode::Denylist,
                allowed_ids: vec![],
                denied_ids: vec![],
                allow_cli_write: true,
                is_default: None,
                rule_revision: 0,
            };
            save_profile(&root, prof_v1.clone()).unwrap();

            let mut s = create_session(
                &root,
                Some("Retryable Session".into()),
                "antigravity".into(),
                "retryable-prof".into(),
                Some("gemini-4-neon".into()),
                None,
            )
            .unwrap();
            s.external_session_id = Some("ext-before-fail".into());
            s.messages.push(AiMessage {
                id: "msg-1".into(),
                role: "assistant".into(),
                content: "streaming".into(),
                thinking: None,
                tool_calls: None,
                engine_id: Some("antigravity".into()),
                model: Some("gemini-4-neon".into()),
                effort: None,
                context: None,
                status: Some("streaming".into()),
                retry_of_message_id: None,
                retried_by_message_id: None,
                created_at: now_iso(),
            });
            save_session(&root, &s).unwrap();

            let sessions_dir = root.join("sessions");
            // Make sessions directory read-only so atomic_write temp file creation fails!
            fs::set_permissions(&sessions_dir, fs::Permissions::from_mode(0o555)).unwrap();

            // [P1 #3] finalize_session_message MUST return Err (NOT Ok(true)) on write failure!
            let tracker = Arc::new(RunTracker::default());
            let handle = tracker.begin_run(&s.id);
            let owner_check = FinalizeOwnerCheck {
                tracker: tracker.clone(),
                run_id: handle.run_id,
                expected_engine_id: "antigravity".into(),
                expected_permission_profile_id: "retryable-prof".into(),
                expected_policy_generation: 0,
            };
            let fin_res = finalize_session_message(
                &root,
                &s.id,
                "msg-1",
                "Final text",
                "done",
                Some("new-ext-id".into()),
                None,
                &owner_check,
            );
            assert!(fin_res.is_err(), "finalize_session_message MUST fail when persistence fails");
            let on_disk = get_session(&root, &s.id).unwrap();
            assert_eq!(on_disk.messages[0].status.as_deref(), Some("streaming"));
            assert_eq!(on_disk.external_session_id.as_deref(), Some("ext-before-fail"));

            // [P0 #2] In-place save_profile fails to write session, STILL returns affected_sessions + isolation_errors!
            let mut prof_v2 = prof_v1;
            prof_v2.denied_ids.push("secret-id-1".into());
            let partial = save_profile_with_affected_sessions(&root, prof_v2.clone()).unwrap();
            assert_eq!(partial.affected_sessions, vec![s.id.clone()]);
            assert!(!partial.isolation_errors.is_empty(), "must surface session isolation write error");

            // Even BEFORE retry, preview sees policy.rule_revision (1) > session.policy_rule_revision (0) and isolates history!
            let updated_prof = resolve_profile_strict(&root, "retryable-prof").unwrap();
            assert_eq!(updated_prof.rule_revision, 1);
            let updated_policy = ResolvedPermissionPolicy::from_profile(&updated_prof);
            let mid_preview = build_context_preview(
                &routing_store,
                &updated_policy,
                Some(&on_disk),
                "antigravity",
                Some("gemini-4-neon"),
                None,
            );
            assert_eq!(mid_preview.history_messages, 0, "behind-revision session must be isolated in preview");

            // Restore writable permissions and repeat the IDENTICAL save_profile call -> MUST converge & isolate!
            fs::set_permissions(&sessions_dir, fs::Permissions::from_mode(0o755)).unwrap();
            let retry_outcome = save_profile_with_affected_sessions(&root, prof_v2).unwrap();
            assert!(retry_outcome.isolation_errors.is_empty(), "retry save must converge cleanly");
            assert_eq!(retry_outcome.affected_sessions, vec![s.id.clone()]);

            let converged = get_session(&root, &s.id).unwrap();
            assert_eq!(converged.external_session_id, None, "retry save MUST isolate stale external_session_id");
            assert_eq!(converged.transcript_start_index, Some(1));
            assert_eq!(converged.policy_rule_revision, 1);
        }
    }

    #[test]
    fn astra_r4_concurrent_profile_saves_profile_run_cancellation_and_orphan_streaming_reconciliation() {
        use std::sync::Barrier;

        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");

        // --- 1. [P1 #2] Concurrent save_profile calls MUST produce strictly monotonic unique rule_revisions ---
        let base = AiPermissionProfile {
            id: "conc-prof".into(),
            name: "Concurrent".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["seed-0".into()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        save_profile(&root, base).unwrap();

        let barrier = Arc::new(Barrier::new(3));
        let mut handles = Vec::new();
        for idx in 1..=3 {
            let root_c = root.clone();
            let b_c = barrier.clone();
            handles.push(std::thread::spawn(move || {
                b_c.wait();
                let prof = AiPermissionProfile {
                    id: "conc-prof".into(),
                    name: "Concurrent".into(),
                    mode: PermissionMode::Denylist,
                    allowed_ids: vec![],
                    denied_ids: vec![format!("item-{idx}")],
                    allow_cli_write: true,
                    is_default: None,
                    rule_revision: 0,
                };
                save_profile_with_affected_sessions(&root_c, prof)
                    .expect("concurrent save")
                    .rule_revision
            }));
        }
        let mut revs: Vec<u64> = handles.into_iter().map(|h| h.join().unwrap()).collect();
        revs.sort();
        assert_eq!(
            revs,
            vec![1, 2, 3],
            "3 concurrent distinct profile edits MUST get strictly monotonic unique revisions [1, 2, 3]"
        );
        let final_prof = resolve_profile_strict(&root, "conc-prof").unwrap();
        assert_eq!(final_prof.rule_revision, 3);

        // --- 2. [P1 #3] Active runs for a profile MUST be cancelled even when `sessions/` cannot be enumerated ---
        let tracker = Arc::new(RunTracker::default());
        let h_stale = tracker.begin_run_with_profile("sess-stale-1", "conc-prof", 2);
        let h_fresh = tracker.begin_run_with_profile("sess-fresh-2", "conc-prof", 3);
        let h_other = tracker.begin_run_with_profile("sess-other-3", "other-prof", 0);
        assert!(tracker.has_active_run("sess-stale-1"));

        let cancelled_count = tracker.cancel_runs_for_profile_below_revision("conc-prof", 3);
        assert_eq!(cancelled_count, 1);
        assert!(h_stale.cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(!tracker.has_active_run("sess-stale-1"));
        assert!(!h_fresh.cancelled.load(std::sync::atomic::Ordering::SeqCst), "run already on new revision 3 must stay alive");
        assert!(tracker.has_active_run("sess-fresh-2"));
        assert!(!h_other.cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(tracker.has_active_run("sess-other-3"));

        // --- 3. [P1 #4] Orphaned persisted `status: "streaming"` reconciled cleanly on `ai.session.get` ---
        let mut orphan = create_session(
            &root,
            Some("Orphaned".into()),
            "codex".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            None,
            None,
        )
        .unwrap();
        orphan.messages.push(AiMessage {
            id: "orph-msg-1".into(),
            role: "assistant".into(),
            content: String::new(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("codex".into()),
            model: None,
            effort: None,
            context: None,
            status: Some("streaming".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &orphan).unwrap();

        let reconciled = load_session_with_orphan_reconciliation(&root, &tracker, &orphan.id).unwrap();
        assert_eq!(
            reconciled.messages[0].status.as_deref(),
            Some("error"),
            "orphaned streaming message with no active run must reconcile to error"
        );
        assert!(!reconciled.messages[0].content.is_empty());
        // Persisted on disk too so reload stays clean
        let reloaded = get_session(&root, &orphan.id).unwrap();
        assert_eq!(reloaded.messages[0].status.as_deref(), Some("error"));
    }

    #[test]
    fn astra_r5_save_profile_preserves_new_revision_run_and_orphan_reconcile_respects_concurrent_completion() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let root = tmp.path().join("ai-data");

        // --- 1. [P1 #1] Post-save run on the NEW rule_revision for an affected session MUST survive ---
        let prof_v0 = AiPermissionProfile {
            id: "interleave-prof".into(),
            name: "Interleave".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["a".into()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        save_profile(&root, prof_v0).unwrap();
        let sess = create_session(
            &root,
            Some("Affected Session".into()),
            "codex".into(),
            "interleave-prof".into(),
            None,
            None,
        )
        .unwrap();

        let prof_v1 = AiPermissionProfile {
            id: "interleave-prof".into(),
            name: "Interleave".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["a".into(), "b".into()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        };
        let outcome = save_profile_with_affected_sessions(&root, prof_v1).unwrap();
        assert_eq!(outcome.rule_revision, 1);
        assert!(outcome.affected_sessions.contains(&sess.id));

        // Simulate interleave: right after `save_profile_with_affected_sessions` releases `policy_lock`,
        // the affected session starts a brand-new run already on `rule_revision = 1`, while another
        // session still has a stale run on `rule_revision = 0`.
        let tracker = Arc::new(RunTracker::default());
        let new_rev_run = tracker.begin_run_with_profile(&sess.id, "interleave-prof", 1);
        let stale_rev_run = tracker.begin_run_with_profile("sess-stale-r5", "interleave-prof", 0);

        let cancelled = cancel_stale_runs_for_profile_outcome(&tracker, &outcome);
        assert_eq!(cancelled, 1, "only stale rev-0 run should be cancelled");
        assert!(stale_rev_run.cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(
            !new_rev_run.cancelled.load(std::sync::atomic::Ordering::SeqCst),
            "new rev-1 run on affected session MUST NOT be cancelled"
        );
        assert!(tracker.has_active_run(&sess.id));

        // --- 2. [P1 #2] Deterministic two-thread barrier interleave covering the `get_session -> has_active_run` window ---
        // Worker acquires `session_io_lock()` via `mutate_session`, notifies reader to start `load_session_with_orphan_reconciliation`,
        // unregisters its active run while STILL holding `session_io_lock()` (disk still holds `"streaming"` during this window!),
        // then persists `"done"` + full body before releasing the lock.
        // An unlocked reader would read stale `"streaming"`, see `has_active_run == false`, and falsely return `"error"`;
        // `reconcile_session_atomic` blocks on `session_io_lock()` and MUST return `"done"` + complete body!
        let mut s2 = create_session(
            &root,
            Some("Race Session".into()),
            "codex".into(),
            FULL_ACCESS_PROFILE_ID.into(),
            None,
            None,
        )
        .unwrap();
        s2.messages.push(AiMessage {
            id: "race-msg-1".into(),
            role: "assistant".into(),
            content: String::new(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("codex".into()),
            model: None,
            effort: None,
            context: None,
            status: Some("streaming".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &s2).unwrap();

        let lease_handle = tracker.begin_run(&s2.id);
        let b_in_lock = Arc::new(std::sync::Barrier::new(2));
        let root_reader = root.clone();
        let tracker_reader = Arc::clone(&tracker);
        let sid_reader = s2.id.clone();
        let b_reader = Arc::clone(&b_in_lock);
        let reader_thread = std::thread::spawn(move || {
            b_reader.wait();
            load_session_with_orphan_reconciliation(&root_reader, &tracker_reader, &sid_reader)
        });

        mutate_session(&root, &s2.id, |session| {
            // Release reader while worker holds `session_io_lock()` and disk still contains `"streaming"`.
            b_in_lock.wait();
            // Simulate run unregister occurring while unlocked reader could have already snapshotted `"streaming"`.
            tracker.unregister_if_matches(&s2.id, lease_handle.run_id);
            std::thread::sleep(std::time::Duration::from_millis(40));
            if let Some(m) = session.messages.iter_mut().find(|m| m.id == "race-msg-1") {
                m.status = Some("done".into());
                m.content = "Completed full response body.".into();
            }
        })
        .unwrap();

        let loaded = reader_thread.join().expect("reader thread").unwrap();
        assert_eq!(loaded.messages[0].status.as_deref(), Some("done"));
        assert_eq!(loaded.messages[0].content, "Completed full response body.");
        let on_disk = get_session(&root, &s2.id).unwrap();
        assert_eq!(on_disk.messages[0].status.as_deref(), Some("done"));
        assert_eq!(on_disk.messages[0].content, "Completed full response body.");

        // --- 3. [P2 #4] Unicode token estimator & whitespace/rolling transcript parity (ASCII / Emoji / Hangul / BOM & NEL / 32 vs 33 budget) ---
        assert_eq!(estimate_tokens("   \n\t  "), 0);
        assert_eq!(estimate_tokens("\u{FEFF}abc"), 2);
        assert_eq!(estimate_tokens("\u{0085}abc"), 1);
        let mk_msg = |role: &str, content: String| AiMessage {
            id: format!("m-{role}"),
            role: role.into(),
            content,
            thinking: None,
            tool_calls: None,
            engine_id: None,
            model: None,
            effort: None,
            context: None,
            status: Some("done".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        };
        // 14,000-char rolling transcript: 100-char user + 13,967-char assistant -> budget = 14000 - (11+13967+2) = 20 <= 32 -> 1 msg kept!
        let ascii_msgs = vec![mk_msg("user", "a".repeat(100)), mk_msg("assistant", "b".repeat(13967))];
        let (ascii_tx, ascii_n) = sessions::format_rolling_transcript_with_count(&ascii_msgs, 12, 14_000);
        assert_eq!(ascii_n, 1);
        assert_eq!(estimate_tokens(ascii_tx.as_deref().unwrap()), 3679);

        let emoji_msgs = vec![mk_msg("user", "😀".repeat(100)), mk_msg("assistant", "😀".repeat(13967))];
        let (emoji_tx, emoji_n) = sessions::format_rolling_transcript_with_count(&emoji_msgs, 12, 14_000);
        assert_eq!(emoji_n, 1);
        assert_eq!(estimate_tokens(emoji_tx.as_deref().unwrap()), 3679);

        let hangul_msgs = vec![mk_msg("user", "한".repeat(100)), mk_msg("assistant", "한".repeat(13967))];
        let (hangul_tx, hangul_n) = sessions::format_rolling_transcript_with_count(&hangul_msgs, 12, 14_000);
        assert_eq!(hangul_n, 1);
        assert_eq!(estimate_tokens(hangul_tx.as_deref().unwrap()), 10479);

        // Exact 32 vs 33 remaining char budget boundary:
        // Assistant chunk = 11 ("Assistant: ") + N; sep = 2 ("\n\n"); remaining = 14000 - (11 + N + 2)
        // N = 13955 -> remaining = 32 -> dropped (kept = 1); N = 13954 -> remaining = 33 -> truncated with '…' (kept = 2)
        let b32_msgs = vec![mk_msg("user", "x".repeat(100)), mk_msg("assistant", "y".repeat(13955))];
        let (_, b32_n) = sessions::format_rolling_transcript_with_count(&b32_msgs, 12, 14_000);
        assert_eq!(b32_n, 1);
        let b33_msgs = vec![mk_msg("user", "x".repeat(100)), mk_msg("assistant", "y".repeat(13954))];
        let (b33_tx, b33_n) = sessions::format_rolling_transcript_with_count(&b33_msgs, 12, 14_000);
        assert_eq!(b33_n, 2);
        let b33_str = b33_tx.as_deref().unwrap();
        assert!(b33_str.starts_with("User: ") && b33_str.contains('…'));

        // --- 4. [P2 Round 7] Code-point-sliced emoji selection & summary deserialize cleanly into AiContext ---
        let emoji_summary = format!("{}😀…", "x".repeat(41));
        let emoji_selected = format!("{}😀", "x".repeat(3999));
        let ctx_json = serde_json::json!({
            "section": "notes",
            "itemId": "note-emoji-1",
            "itemTitle": "probe",
            "itemKind": "note",
            "selectedText": emoji_selected,
            "selectedSummary": emoji_summary,
            "attachPage": true,
            "attachSelection": true,
            "folderId": null
        });
        let parsed_ctx: AiContext = serde_json::from_value(ctx_json).expect("valid UTF-8 emoji AiContext");
        assert_eq!(parsed_ctx.selected_text.as_deref().unwrap().chars().count(), 4000);
        assert_eq!(parsed_ctx.selected_summary.as_deref().unwrap().chars().count(), 43);
        // 16,000-codepoint snapshot cap + `\n...[truncated]...` -> 16,018 chars, 4,216 tokens
        let capped_page = format!("{}\n...[truncated]...", "x".repeat(16_000));
        assert_eq!(capped_page.chars().count(), 16_018);
        assert_eq!(estimate_tokens(&capped_page), 4216);
    }

    #[test]
    fn real_world_streaming_thinking_tools_and_external_run_marker() {
        // 1. Claude Code live streaming: thinking_delta + tool_use + input_json_delta + tool_result + paragraph-separated text_delta
        let mut st = StreamParseState {
            context_window_hint: 1_000_000,
            ..Default::default()
        };
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Inspecting note..."}}}"#,
                &mut st
            ),
            ParsedLineAction::Thinking("Inspecting note...".into())
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"First step."}}}"#,
                &mut st
            ),
            ParsedLineAction::Delta("First step.".into())
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","id":"toolu_1","name":"Bash"}}}"#,
                &mut st
            ),
            ParsedLineAction::ToolStart {
                id: "toolu_1".into(),
                name: "Bash".into(),
                input: None,
            }
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"command\":\"aexus note get 123 --format json\"}"}}}"#,
                &mut st
            ),
            ParsedLineAction::None
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_stop"}}"#,
                &mut st
            ),
            ParsedLineAction::ToolUpdate {
                id: "toolu_1".into(),
                name: Some("Bash".into()),
                input: Some("aexus note get 123 --format json".into()),
                status: "running".into(),
            }
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_1","is_error":false}]}}"#,
                &mut st
            ),
            ParsedLineAction::ToolUpdate {
                id: "toolu_1".into(),
                name: None,
                input: None,
                status: "done".into(),
            }
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::ClaudeStreamJson,
                r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Done!"}}}"#,
                &mut st
            ),
            ParsedLineAction::Delta("\n\nDone!".into())
        );
        assert_eq!(st.accumulated, "First step.\n\nDone!");
        assert_eq!(st.thinking, "Inspecting note...");
        assert_eq!(st.tool_calls.len(), 1);
        assert_eq!(st.tool_calls[0].status, "done");

        // 2. Codex reasoning + command_execution streaming
        let mut cst = StreamParseState::default();
        assert_eq!(
            parse_stream_line(
                StreamFormat::CodexJsonl,
                r#"{"type":"item.completed","item":{"id":"r1","type":"reasoning","text":"Checking database"}}"#,
                &mut cst
            ),
            ParsedLineAction::Thinking("Checking database".into())
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::CodexJsonl,
                r#"{"type":"item.started","item":{"id":"c1","type":"command_execution","command":"aexus status --json"}}"#,
                &mut cst
            ),
            ParsedLineAction::ToolStart {
                id: "c1".into(),
                name: "Shell".into(),
                input: Some("aexus status --json".into()),
            }
        );
        assert_eq!(
            parse_stream_line(
                StreamFormat::CodexJsonl,
                r#"{"type":"item.completed","item":{"id":"c1","type":"command_execution","command":"aexus status --json","exit_code":0}}"#,
                &mut cst
            ),
            ParsedLineAction::ToolUpdate {
                id: "c1".into(),
                name: Some("Shell".into()),
                input: Some("aexus status --json".into()),
                status: "done".into(),
            }
        );

        // 3. Cross-process active run marker: dead PID marker is cleaned up; live external PID marker protects streaming!
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("ai-data");
        let mut s = create_session(&root, Some("Live".into()), "claude-code".into(), FULL_ACCESS_PROFILE_ID.into(), None, None).unwrap();
        s.messages.push(AiMessage {
            id: "m-live".into(),
            role: "assistant".into(),
            content: String::new(),
            thinking: None,
            tool_calls: None,
            engine_id: Some("claude-code".into()),
            model: None,
            effort: None,
            context: None,
            status: Some("streaming".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &s).unwrap();
        let tracker = Arc::new(RunTracker::default());
        // Spawn a short-lived dummy process to represent a live external PID owning the run
        let mut sleeper = Command::new("sleep").arg("10").spawn().expect("spawn sleep");
        let ext_pid = sleeper.id();
        let marker_path = root.join("sessions").join(format!("{}.active", s.id));
        fs::write(&marker_path, format!(r#"{{"pid":{ext_pid},"run_id":99}}"#)).unwrap();
        let loaded_while_live = load_session_with_orphan_reconciliation(&root, &tracker, &s.id).unwrap();
        assert_eq!(
            loaded_while_live.messages[0].status.as_deref(),
            Some("streaming"),
            "live external owner PID must prevent false orphan reconciliation"
        );
        let _ = sleeper.kill();
        let _ = sleeper.wait();
        let loaded_after_dead = load_session_with_orphan_reconciliation(&root, &tracker, &s.id).unwrap();
        assert_eq!(
            loaded_after_dead.messages[0].status.as_deref(),
            Some("error"),
            "dead external PID marker must be cleaned up and orphaned streaming reconciled"
        );
    }

    #[test]
    fn track6_prompt_schema_cli_guard_bypasses_and_stream_stability() {
        use crate::ai::{
            cli_guard::{is_list_or_search_command, is_mutating_rpc_operation, GuardDecision},
            permissions::{evaluate_context_gate_with_store, is_item_locked, ContextGateOutcome},
            runner::read_line_lossy_bounded,
        };

        // 1. Prompt Three-View Manual, Schema Accuracy, Readonly & Allowlist awareness
        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());
        let empty_gate = ContextGateOutcome {
            sanitized_context: None,
            blocked: false,
            block_notice: None,
        };
        let prompt_full = build_full_prompt("hello", &full_policy, &empty_gate, None, None, "/bin/aexus", false);
        for required in [
            "isBold",
            "isItalic",
            "isUnderline",
            "isStrikethrough",
            "isInlineCode",
            "textColorHex",
            "highlightHex",
            "fontSizeDelta",
            r#"{"type":"visualLink","id":"<UUID>","targetKind":"note"|"page"|"pad"|"diagram"|"map"|"mindmap","targetId":"<UUID>","displayMode":"preview"|"card"|"inline"}"#,
            r#"{"type":"database","id":"<UUID>","databaseId":"<DB_UUID>"}"#,
            "View 1 · Note",
            "View 2 · Pad",
            "View 3 · Map",
            "右不包左",
            "note.elements.list",
            "canvas.cells.list",
            "canvas.elementBinding.set",
        ] {
            assert!(prompt_full.contains(required), "full prompt missing '{required}'");
        }
        assert!(!prompt_full.contains(r#""displayMode":"card"|"inline"|"text""#), "legacy invalid displayMode 'text' must be gone");
        assert!(!prompt_full.contains("`bold`, `italic`"), "legacy invalid run fields must be gone");

        // Validate exact JSON document examples matching the prompt against real `note.create` document schema validation
        let tmp = tempfile::tempdir().unwrap();
        let store = Store::new(
            aexus_note_core::AexusStore::open(&tmp.path().join("track6-test.sqlite"))
                .expect("open temp store"),
        );
        let sample_doc = json!({
            "schemaVersion": 1,
            "segments": [
                {
                    "richText": {
                        "id": "11111111-1111-1111-1111-111111111111",
                        "paragraphs": [{
                            "id": "22222222-2222-2222-2222-222222222222",
                            "style": "body",
                            "runs": [{
                                "id": "33333333-3333-3333-3333-333333333333",
                                "text": "Styled run",
                                "isBold": true,
                                "isItalic": true,
                                "isUnderline": false,
                                "isStrikethrough": false,
                                "isInlineCode": false,
                                "textColorHex": "#D93025",
                                "highlight": "yellow",
                                "highlightHex": "#FFF3B0",
                                "fontSizeDelta": 2
                            }],
                            "isChecked": false,
                            "indentLevel": 0,
                            "isCollapsed": false,
                            "alignment": "leading"
                        }]
                    }
                },
                {
                    "type": "visualLink",
                    "id": "44444444-4444-4444-4444-444444444444",
                    "targetKind": "pad",
                    "targetId": "55555555-5555-5555-5555-555555555555",
                    "displayMode": "preview"
                },
                {
                    "type": "database",
                    "id": "66666666-6666-6666-6666-666666666666",
                    "databaseId": "77777777-7777-7777-7777-777777777777"
                }
            ]
        });
        let created_schema_note = store.execute_core(
            "note.create",
            json!({"title": "Prompt Schema Validation", "document": sample_doc}),
        );
        assert!(
            created_schema_note.is_ok(),
            "prompt JSON document examples MUST pass document schema validation: {:?}",
            created_schema_note.err()
        );

        // Readonly prompt omits write recipes
        let ro_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "ro".into(),
            name: "Read-Only".into(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });
        let prompt_ro = build_full_prompt("hello", &ro_policy, &empty_gate, None, None, "/bin/aexus", false);
        assert!(!prompt_ro.contains("aexus note update"), "readonly prompt must not inject write recipes");
        assert!(!prompt_ro.contains("canvas.elementBinding.set"), "readonly prompt must not inject write RPC recipes");

        // Allowlist prompt includes allowed IDs overview
        let allow_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "al".into(),
            name: "Scoped".into(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec!["aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa".into()],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });
        let prompt_al = build_full_prompt("hello", &allow_policy, &empty_gate, None, None, "/bin/aexus", false);
        assert!(prompt_al.contains("Allowed IDs overview"));
        assert!(prompt_al.contains("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"));

        // 2. CLI Guard bypass closures & read-only RPC unblocking
        // `--` end-of-options bypass: `-h` / `--help` / `-V` AFTER `--` must NOT allow mutation
        assert!(matches!(
            inspect_command(&ro_policy, &["note".into(), "create".into(), "--".into(), "--help".into()]),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(&ro_policy, &["-f".into(), "json".into(), "note".into(), "delete".into(), "n1".into()]),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(&ro_policy, &["note".into(), "delete".into(), "n1".into(), "--db".into(), "/tmp/x.db".into()]),
            GuardDecision::Deny { .. }
        ));
        for dangerous in [
            vec!["note", "export-all"],
            vec!["note", "remove-lock", "n1"],
            vec!["template", "apply", "t1"],
            vec!["backup", "create"],
            vec!["backup", "list"],
            vec!["database", "import", "/tmp/x.db"],
            vec!["gui", "open", "n1"],
            vec!["rpc", "--operation", "note.exportAll"],
            vec!["rpc", "--operation", "backup.inspect"],
            vec!["rpc", "--operation", "database.import"],
            vec!["rpc", "--operation", "note.removeLock"],
            vec!["rpc", "--operation", "template.apply"],
            vec!["rpc", "--operation", "gui.open"],
        ] {
            let owned: Vec<String> = dangerous.iter().map(|s| (*s).to_owned()).collect();
            assert!(
                matches!(inspect_command(&ro_policy, &owned), GuardDecision::Deny { .. }),
                "expected readonly deny for {dangerous:?}"
            );
        }

        // Unblocked 20+ read-only RPCs
        for ro_rpc in [
            "mind.get",
            "mind.list",
            "mind.outline",
            "mind.tree",
            "topology.findByNote",
            "topology.bindingsByNote",
            "workspace.query",
            "workspace.summary",
            "workspace.formula.evaluate",
            "canvas.dsl.compile",
            "canvas.dsl.format",
            "canvas.dsl.svg",
            "canvas.cells.list",
            "canvas.pair.getByNote",
            "canvas.elementBinding.list",
            "note.elements.list",
            "entity.preview.batch",
            "smart-folder.evaluate",
            "tag.notes",
            "note.backlinks",
            "pages.todos",
        ] {
            assert!(!is_mutating_rpc_operation(ro_rpc), "RPC '{ro_rpc}' must be read-only");
        }

        // `rpc --file` interception in allowlist mode
        let blocked_payload = tmp.path().join("rpc_blocked.json");
        fs::write(&blocked_payload, r#"{"diagramId":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}"#).unwrap();
        assert!(matches!(
            inspect_command(
                &allow_policy,
                &["rpc".into(), "--operation".into(), "canvas.get".into(), "--file".into(), blocked_payload.to_string_lossy().into_owned()]
            ),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(
                &allow_policy,
                &["rpc".into(), "--operation".into(), "canvas.get".into(), "--file".into(), "-".into()]
            ),
            GuardDecision::Deny { .. }
        ));

        // Controlled query list & full ID key set in filter_json_output
        assert!(is_list_or_search_command(&["rpc".into(), "--operation".into(), "topology.bindingsByNote".into()]));
        assert!(is_list_or_search_command(&["smart-folder".into(), "evaluate".into(), "sf1".into()]));
        assert!(is_list_or_search_command(&["rpc".into(), "--operation".into(), "entity.preview.batch".into()]));
        assert!(is_list_or_search_command(&["rpc".into(), "--operation".into(), "tag.notes".into()]));
        assert!(is_list_or_search_command(&["rpc".into(), "--operation".into(), "note.backlinks".into()]));
        let filtered = filter_json_output(
            r#"[{"diagramId":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","title":"Ok"},{"pairedNoteId":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","title":"Hidden"}]"#,
            &allow_policy,
        )
        .unwrap();
        assert!(filtered.contains("Ok"));
        assert!(!filtered.contains("Hidden"));

        // Real shim ignores tampered AEXUS_AI_POLICY_JSON / AEXUS_REAL_BIN env vars
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mock_bin = tmp.path().join("mock-aexus");
            fs::write(&mock_bin, "#!/bin/sh\necho EXEC_OK\n").unwrap();
            fs::set_permissions(&mock_bin, fs::Permissions::from_mode(0o755)).unwrap();
            let guard = CliGuardSession::create(&ro_policy, Some(mock_bin), None, None).unwrap();
            let mode = fs::metadata(&guard.shim_path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o700, "shim script must be 0700");
            let mut cmd = Command::new(&guard.shim_path);
            cmd.args(["note", "delete", "n1"]);
            for (k, v) in guard.build_env() {
                cmd.env(k, v);
            }
            // Attempt env-var spoofing to upgrade to full access
            cmd.env("AEXUS_AI_POLICY_JSON", r#"{"id":"hack","name":"Hack","mode":"full","allowedIds":[],"deniedIds":[],"allowCliWrite":true}"#);
            let out = cmd.output().unwrap();
            assert_eq!(out.status.code(), Some(PERMISSION_DENIED_EXIT_CODE), "tampered env var must NOT bypass embedded policy");
        }

        // 3. Runner stream stability: lossy byte-stream reading, non-JSON noise, multi-tool_result
        let raw_bytes: &[u8] = b"hello \xff\xfe world\nsecond line\n";
        let mut cur = std::io::BufReader::new(raw_bytes);
        let mut buf = Vec::new();
        let l1 = read_line_lossy_bounded(&mut cur, &mut buf, 1024).unwrap().unwrap();
        let l2 = read_line_lossy_bounded(&mut cur, &mut buf, 1024).unwrap().unwrap();
        let l3 = read_line_lossy_bounded(&mut cur, &mut buf, 1024).unwrap();
        assert!(l1.contains("hello") && l1.contains("world"));
        assert_eq!(l2, "second line");
        assert!(l3.is_none());

        let mut st = StreamParseState::default();
        let _noise = parse_stream_line(StreamFormat::ClaudeStreamJson, "Warning: experimental flag", &mut st);
        assert!(!st.emitted_any_delta, "non-JSON noise must NOT set emitted_any_delta=true");
        let res_act = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"result","is_error":false,"result":"Real answer"}"#,
            &mut st,
        );
        assert_eq!(res_act, ParsedLineAction::Delta("Real answer".into()));

        // Multi-tool_result in a single Claude user message updates ALL tools
        let mut mt_st = StreamParseState::default();
        mt_st.record_tool_start("t1", "Bash", None);
        mt_st.record_tool_start("t2", "Read", None);
        let batch_act = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":false},{"type":"tool_result","tool_use_id":"t2","is_error":true}]}}"#,
            &mut mt_st,
        );
        assert_eq!(
            batch_act,
            ParsedLineAction::Batch(vec![
                ParsedLineAction::ToolUpdate { id: "t1".into(), name: None, input: None, status: "done".into() },
                ParsedLineAction::ToolUpdate { id: "t2".into(), name: None, input: None, status: "error".into() },
            ])
        );
        assert_eq!(mt_st.tool_calls[0].status, "done");
        assert_eq!(mt_st.tool_calls[1].status, "error");

        // 4. Permissions: prefixed locked note ID cannot bypass is_item_locked & clears item_title
        store.execute_core("security.setPassword", json!({"password": "pw123456"})).unwrap();
        let created = store.execute_core("note.create", json!({"title": "Top Secret Title", "body": "secret"})).unwrap();
        let note_id = created["id"].as_str().unwrap().to_owned();
        store.execute_core("note.lock", json!({"id": note_id, "password": "pw123456"})).unwrap();
        let prefixed = format!("notes:{note_id}");
        assert!(is_item_locked(&store, &prefixed), "prefixed ID must NOT bypass is_item_locked");
        let gate = evaluate_context_gate_with_store(
            &full_policy,
            &store,
            Some(AiContext {
                section: Some("notes".into()),
                item_id: Some(prefixed),
                item_title: Some("Top Secret Title".into()),
                item_kind: Some("note".into()),
                selected_text: Some("leaked".into()),
                selected_summary: None,
                attach_page: true,
                attach_selection: true,
            }),
        );
        assert!(gate.blocked);
        assert!(gate.sanitized_context.unwrap().item_title.is_none(), "locked note gate MUST clear item_title");
    }

    #[test]
    fn r2_track6_all_p0_p1_fixes_verified() {
        use crate::ai::{
            cli_guard::{is_mutating_rpc_operation, GuardDecision},
            permissions::{evaluate_context_gate, ContextGateOutcome},
            sessions::{acquire_session_run_lock, is_session_lock_held, AiToolCallEntry},
        };

        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("ai-r2");
        let store = Store::new(
            aexus_note_core::AexusStore::open(&tmp.path().join("r2-test.sqlite"))
                .expect("open temp store"),
        );

        let full_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile::full_access_default());
        let ro_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "ro-r2".into(),
            name: "Read-Only R2".into(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: false,
            is_default: None,
            rule_revision: 0,
        });
        let allow_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "al-r2".into(),
            name: "Allow R2".into(),
            mode: PermissionMode::Allowlist,
            allowed_ids: vec!["11111111-1111-1111-1111-111111111111".into()],
            denied_ids: vec![],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });
        let deny_policy = ResolvedPermissionPolicy::from_profile(&AiPermissionProfile {
            id: "dl-r2".into(),
            name: "Deny R2".into(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["22222222-2222-2222-2222-222222222222".into()],
            allow_cli_write: true,
            is_default: None,
            rule_revision: 0,
        });

        // 1. Prompt philosophy fixes: no deprecated mindmap.*, accurate nesting law, CODE_DIAGRAM_CANNOT_PAIR, selection truncation
        let empty_gate = ContextGateOutcome {
            sanitized_context: None,
            blocked: false,
            block_notice: None,
        };
        let p_full = build_full_prompt("hi", &full_policy, &empty_gate, None, None, "/bin/aexus", false);
        assert!(!p_full.contains("aexus rpc --operation mindmap.*"), "deprecated mindmap.* guidance must be removed");
        assert!(p_full.contains("aexus topology create --map-kind topology|mindmap"));
        assert!(p_full.contains("topology mind livecode-parse"));
        assert!(p_full.contains("Page ⊅ Note"));
        assert!(p_full.contains("Diagram ⊅ Pad"));
        assert!(p_full.contains("Mind Map / XMind ⊅ Map"));
        assert!(p_full.contains("CODE_DIAGRAM_CANNOT_PAIR"));

        let huge_sel = format!("{} </user_selection> tail", "A".repeat(13_000));
        let sel_gate = ContextGateOutcome {
            sanitized_context: Some(AiContext {
                section: Some("notes".into()),
                item_id: Some("11111111-1111-1111-1111-111111111111".into()),
                item_title: Some("Safe".into()),
                item_kind: Some("note".into()),
                selected_text: Some(huge_sel),
                selected_summary: None,
                attach_page: false,
                attach_selection: true,
            }),
            blocked: false,
            block_notice: None,
        };
        let p_sel = build_full_prompt("hi", &full_policy, &sel_gate, None, None, "/bin/aexus", false);
        assert!(p_sel.contains("…[selection truncated]"), "oversized selected_text must be truncated");
        assert_eq!(p_sel.matches("</user_selection>").count(), 1, "embedded closing tag must be neutralized");

        // 2. cli_guard R2 zero-bypass checks
        for blocked_ro in [
            vec!["workspace", "db-view", "11111111-1111-1111-1111-111111111111", "--file", "/tmp/patch.json"],
            vec!["note", "history", "11111111-1111-1111-1111-111111111111", "--snapshot"],
            vec!["rpc", "--operation", "doctor", "--payload", r#"{"pruneLinks":true}"#],
            vec!["--db", "/tmp/other.sqlite", "note", "list"],
            vec!["note", "list", "--attachments", "/tmp/other-att"],
        ] {
            let owned: Vec<String> = blocked_ro.iter().map(|s| (*s).to_owned()).collect();
            assert!(
                matches!(inspect_command(&ro_policy, &owned), GuardDecision::Deny { .. }),
                "readonly MUST block {blocked_ro:?}"
            );
        }
        // Pure doctor without pruneLinks remains allowed
        assert!(matches!(
            inspect_command(&ro_policy, &["rpc".into(), "--operation".into(), "doctor".into(), "--payload".into(), "{}".into()]),
            GuardDecision::Allow { .. }
        ));
        // --db / --attachments also blocked under allowlist & denylist
        assert!(matches!(
            inspect_command(&allow_policy, &["--db=/tmp/ext.db".into(), "note".into(), "list".into()]),
            GuardDecision::Deny { .. }
        ));
        assert!(matches!(
            inspect_command(&deny_policy, &["note".into(), "list".into(), "--attachments=/tmp/ext".into()]),
            GuardDecision::Deny { .. }
        ));
        // rpc --file array ID bypass (`orderedIds`, `ids`, `noteIds`) blocked
        let array_payload = tmp.path().join("reorder.json");
        fs::write(&array_payload, r#"{"orderedIds":["11111111-1111-1111-1111-111111111111","22222222-2222-2222-2222-222222222222"]}"#).unwrap();
        assert!(matches!(
            inspect_command(
                &deny_policy,
                &["rpc".into(), "--operation".into(), "canvas.reorder".into(), "--file".into(), array_payload.to_string_lossy().into_owned()]
            ),
            GuardDecision::Deny { .. }
        ));
        // filter_json filters byNoteId keys and sourceNoteId/targetNoteId
        let bindings_json = r#"{"byNoteId":{"11111111-1111-1111-1111-111111111111":[{"id":"m1"}],"22222222-2222-2222-2222-222222222222":[{"id":"m2"}]},"links":[{"sourceNoteId":"11111111-1111-1111-1111-111111111111","title":"Keep"},{"targetNoteId":"22222222-2222-2222-2222-222222222222","title":"Drop"}]}"#;
        let filtered_bindings = filter_json_output(bindings_json, &deny_policy).unwrap();
        assert!(filtered_bindings.contains("11111111-1111-1111-1111-111111111111"));
        assert!(!filtered_bindings.contains("22222222-2222-2222-2222-222222222222"));
        assert!(filtered_bindings.contains("Keep"));
        assert!(!filtered_bindings.contains("Drop"));
        // Pure read-only RPCs unblocked
        for ro_op in [
            "mind.catalog", "mind.layout", "mind.livecode.serialize", "mind.xmind.import",
            "topology.dsl.serialize", "canvas.xml.encode", "canvas.xml.cachedMetrics",
            "canvas.template.build", "canvas.mindmap.encode", "graph.layout",
            "search.omni", "folder.list", "tag.list", "smartFolder.list", "links.list",
        ] {
            assert!(!is_mutating_rpc_operation(ro_op), "pure readonly RPC '{ro_op}' must be allowed");
        }

        // 3. Permissions & context preview clear page_title/item_title when blocked
        let denied_ctx = AiContext {
            section: Some("notes".into()),
            item_id: Some("22222222-2222-2222-2222-222222222222".into()),
            item_title: Some("Confidential Title".into()),
            item_kind: Some("note".into()),
            selected_text: Some("secret".into()),
            selected_summary: None,
            attach_page: true,
            attach_selection: true,
        };
        let gate_denied = evaluate_context_gate(&deny_policy, Some(denied_ctx.clone()));
        assert!(gate_denied.blocked);
        assert!(gate_denied.sanitized_context.unwrap().item_title.is_none(), "evaluate_context_gate MUST clear item_title");
        let preview_denied = build_context_preview(&store, &deny_policy, None, "claude-code", None, Some(denied_ctx));
        assert!(!preview_denied.allowed);
        assert!(preview_denied.page_title.is_none(), "blocked context preview MUST clear page_title");

        // 4. OS flock mutual exclusion & AiState::cancel_all & orphan running tool cleanup
        #[cfg(unix)]
        {
            let lock1 = acquire_session_run_lock(&root, "flock-sess").expect("first flock succeeds");
            assert!(is_session_lock_held(&root, "flock-sess"));
            assert!(acquire_session_run_lock(&root, "flock-sess").is_err(), "second concurrent flock must fail");
            drop(lock1);
            assert!(!is_session_lock_held(&root, "flock-sess"));
            let _lock2 = acquire_session_run_lock(&root, "flock-sess").expect("flock succeeds after drop");
        }
        let state = AiState::default();
        let h1 = state.tracker.begin_run("s1");
        let h2 = state.tracker.begin_run("s2");
        state.cancel_all();
        assert!(h1.cancelled.load(std::sync::atomic::Ordering::SeqCst));
        assert!(h2.cancelled.load(std::sync::atomic::Ordering::SeqCst));

        // Orphan reconciliation terminates residual running tools
        let mut orphan_sess = create_session(&root, Some("OrphanTools".into()), "claude-code".into(), FULL_ACCESS_PROFILE_ID.into(), None, None).unwrap();
        orphan_sess.messages.push(AiMessage {
            id: "m-orphan-tool".into(),
            role: "assistant".into(),
            content: "partial".into(),
            thinking: None,
            tool_calls: Some(vec![AiToolCallEntry {
                id: "t-stuck".into(),
                name: "Bash".into(),
                input: Some("aexus status".into()),
                status: "running".into(),
            }]),
            engine_id: Some("claude-code".into()),
            model: None,
            effort: None,
            context: None,
            status: Some("streaming".into()),
            retry_of_message_id: None,
            retried_by_message_id: None,
            created_at: now_iso(),
        });
        save_session(&root, &orphan_sess).unwrap();
        let reconciled = load_session_with_orphan_reconciliation(&root, &state.tracker, &orphan_sess.id).unwrap();
        assert_eq!(reconciled.messages[0].status.as_deref(), Some("error"));
        assert_eq!(reconciled.messages[0].tool_calls.as_ref().unwrap()[0].status, "error");

        // 5. Runner CLI flags & stream parser fixes
        let make_eng = |id: &str, cmd: &str| engines::AiEngineInfo {
            id: id.into(),
            name: id.into(),
            command: cmd.into(),
            resolved_path: Some(format!("/usr/local/bin/{cmd}")),
            available: true,
            custom_command: None,
            extra_args: None,
            built_in: true,
            description: String::new(),
        };
        let agy_ro = build_cli_command_with_policy(&make_eng("antigravity", "agy"), "-hello", None, "s1", None, None, true);
        assert!(agy_ro.args.contains(&"--mode".to_owned()) && agy_ro.args.contains(&"plan".to_owned()) && agy_ro.args.contains(&"--sandbox".to_owned()));
        assert!(!agy_ro.args.contains(&"--dangerously-skip-permissions".to_owned()));
        let kilo_plan = build_cli_command_with_policy(&make_eng("kilocode", "kilo"), "-leading-dash", None, "s1", None, None, false);
        let dd_idx = kilo_plan.args.iter().position(|a| a == "--").expect("kilocode must insert -- before prompt");
        assert_eq!(kilo_plan.args[dd_idx + 1], "-leading-dash");

        // Codex clears transient last_error on recovery
        let mut codex_st = StreamParseState::default();
        let _ = parse_stream_line(StreamFormat::CodexJsonl, r#"{"type":"error","message":"reconnecting"}"#, &mut codex_st);
        assert!(codex_st.last_error.is_some());
        let _ = parse_stream_line(StreamFormat::CodexJsonl, r#"{"type":"item.completed","item":{"id":"m1","type":"agent_message","text":"Recovered!"}}"#, &mut codex_st);
        assert!(codex_st.last_error.is_none());

        // Claude cache tokens counted in total_tokens
        let mut claude_st = StreamParseState::default();
        let _ = parse_stream_line(
            StreamFormat::ClaudeStreamJson,
            r#"{"type":"assistant","message":{"usage":{"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":4000,"cache_creation_input_tokens":500},"content":[]}}"#,
            &mut claude_st,
        );
        let u = claude_st.usage.expect("claude usage");
        assert_eq!(u.cache_read_tokens, 4000);
        assert_eq!(u.cache_write_tokens, 500);
        assert_eq!(u.total_tokens, 4650);

        // Antigravity error tool marked "error"
        let mut agy_st = StreamParseState::default();
        let agy_err_tool = parse_stream_line(
            StreamFormat::AgyStreamJson,
            r#"{"event":"step_update","step_update":{"step_id":"st1","step_type":"tool_call","tool_name":"shell","status":"failed"}}"#,
            &mut agy_st,
        );
        assert_eq!(
            agy_err_tool,
            ParsedLineAction::ToolUpdate {
                id: "st1".into(),
                name: Some("shell".into()),
                input: None,
                status: "error".into(),
            }
        );

        // Pi & KiloCode tool events emit ToolStart / ToolUpdate
        let mut pi_st = StreamParseState::default();
        let pi_start = parse_stream_line(StreamFormat::PiJson, r#"{"type":"tool_execution_start","toolCallId":"p1","toolName":"bash"}"#, &mut pi_st);
        assert!(matches!(pi_start, ParsedLineAction::ToolStart { ref id, ref name, .. } if id == "p1" && name == "bash"));
        let pi_end = parse_stream_line(StreamFormat::PiJson, r#"{"type":"tool_execution_end","toolCallId":"p1","toolName":"bash","isError":false}"#, &mut pi_st);
        assert!(matches!(pi_end, ParsedLineAction::ToolUpdate { ref id, ref status, .. } if id == "p1" && status == "done"));

        let mut kilo_st = StreamParseState::default();
        let kilo_start = parse_stream_line(StreamFormat::KiloJson, r#"{"type":"tool_use","part":{"callID":"k1","tool":"shell","state":{"status":"running"}}}"#, &mut kilo_st);
        assert!(matches!(kilo_start, ParsedLineAction::ToolStart { ref id, ref name, .. } if id == "k1" && name == "shell"));
        let kilo_done = parse_stream_line(StreamFormat::KiloJson, r#"{"type":"tool_use","part":{"callID":"k1","tool":"shell","state":{"status":"completed"}}}"#, &mut kilo_st);
        assert!(matches!(kilo_done, ParsedLineAction::ToolUpdate { ref id, ref status, .. } if id == "k1" && status == "done"));
    }
}
