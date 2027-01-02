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
        engines::{configure_engine, default_engine_id, list_engines},
        permissions::{
            delete_profile, evaluate_context_gate, get_profile, list_profiles, save_profile,
            AiPermissionProfile, ResolvedPermissionPolicy, FULL_ACCESS_PROFILE_ID,
        },
        runner::{spawn_ai_turn, RunTracker, SpawnTurnArgs},
        sessions::{
            create_session, delete_session, derive_title_from_prompt, get_session,
            is_default_title, list_sessions, now_iso, save_session, update_session, AiContext,
            AiMessage,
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
        "ai.sessions.list" => {
            let list = list_sessions(root);
            serde_json::to_value(list).map_err(|e| e.to_string())
        }
        "ai.session.get" => {
            let id = required_str(&payload, "id")?;
            let detail = get_session(root, id)?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.create" => {
            let title = optional_str(&payload, "title");
            let engine_id = optional_str(&payload, "engineId")
                .unwrap_or_else(|| default_engine_id(root));
            let perm_id = optional_str(&payload, "permissionProfileId")
                .unwrap_or_else(|| FULL_ACCESS_PROFILE_ID.to_owned());
            let detail = create_session(root, title, engine_id, perm_id)?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.update" => {
            let id = required_str(&payload, "id")?;
            let title = optional_str(&payload, "title");
            let engine_id = optional_str(&payload, "engineId");
            let perm_id = optional_str(&payload, "permissionProfileId");
            let detail = update_session(root, id, title, engine_id, perm_id)?;
            serde_json::to_value(detail).map_err(|e| e.to_string())
        }
        "ai.session.delete" => {
            let id = required_str(&payload, "id")?;
            tracker.cancel(id);
            delete_session(root, id)?;
            Ok(json!({ "deleted": true }))
        }
        "ai.permissions.list" => {
            let profiles = list_profiles(root);
            serde_json::to_value(profiles).map_err(|e| e.to_string())
        }
        "ai.permissions.save" => {
            let profile: AiPermissionProfile = serde_json::from_value(payload)
                .map_err(|e| format!("Invalid permission profile payload: {e}"))?;
            let profiles = save_profile(root, profile)?;
            serde_json::to_value(profiles).map_err(|e| e.to_string())
        }
        "ai.permissions.delete" => {
            let id = required_str(&payload, "id")?;
            let profiles = delete_profile(root, id)?;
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
    let context: Option<AiContext> = payload
        .get("context")
        .filter(|v| !v.is_null())
        .map(|v| serde_json::from_value::<AiContext>(v.clone()))
        .transpose()
        .map_err(|e| format!("Invalid AI context payload: {e}"))?;

    // Cancel any previous in-flight run on this session before mutating session state.
    tracker.cancel(&session_id);

    let mut session = get_session(root, &session_id)?;
    if let Some(eng) = override_engine {
        if eng != session.engine_id {
            session.engine_id = eng;
            session.external_session_id = None;
        }
    }
    if let Some(perm) = override_perm {
        session.permission_profile_id = perm;
    }

    let engines_list = list_engines(root);
    let engine = engines_list
        .into_iter()
        .find(|e| e.id == session.engine_id)
        .ok_or_else(|| format!("Configured AI engine '{}' was not found.", session.engine_id))?;

    let profile = get_profile(root, &session.permission_profile_id);
    let policy = ResolvedPermissionPolicy::from_profile_with_store(&profile, store);
    let gate = evaluate_context_gate(&policy, context.clone());

    let now = now_iso();
    let user_message = AiMessage {
        id: Uuid::new_v4().to_string(),
        role: "user".to_owned(),
        content: prompt.clone(),
        engine_id: Some(engine.id.clone()),
        context: gate.sanitized_context.clone(),
        status: Some("done".to_owned()),
        created_at: now.clone(),
    };
    let assistant_message = AiMessage {
        id: Uuid::new_v4().to_string(),
        role: "assistant".to_owned(),
        content: String::new(),
        engine_id: Some(engine.id.clone()),
        context: None,
        status: Some("streaming".to_owned()),
        created_at: now.clone(),
    };

    if session.messages.is_empty() && is_default_title(&session.title) {
        session.title = derive_title_from_prompt(&prompt);
    }
    session.messages.push(user_message.clone());
    session.messages.push(assistant_message.clone());
    session.updated_at = now;
    save_session(root, &session)?;

    spawn_ai_turn(SpawnTurnArgs {
        app: app.clone(),
        store: store.clone(),
        data_root: root.clone(),
        tracker: tracker.clone(),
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
        engines::{list_engines_with_dirs, split_shell_args},
        permissions::{expand_with_descendants, PermissionMode},
        runner::{
            build_cli_command, build_full_prompt, parse_stream_line, ParsedLineAction,
            StreamFormat, StreamParseState,
        },
        sessions::format_rolling_transcript,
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
        )
        .expect("create s1");
        assert_eq!(s1.title, "新会话");
        assert_eq!(s1.permission_profile_id, FULL_ACCESS_PROFILE_ID);

        s1.external_session_id = Some("claude-sess-abc".to_owned());
        s1.messages.push(AiMessage {
            id: "m1".to_owned(),
            role: "user".to_owned(),
            content: "Summarize my security notes".to_owned(),
            engine_id: Some("claude-code".to_owned()),
            context: None,
            status: Some("done".to_owned()),
            created_at: now_iso(),
        });
        save_session(&root, &s1).expect("save s1");

        let loaded = get_session(&root, &s1.id).expect("get s1");
        assert_eq!(loaded.messages.len(), 1);
        assert_eq!(loaded.external_session_id.as_deref(), Some("claude-sess-abc"));

        // Switching engine clears external_session_id so Claude ID is never passed to Codex
        let updated = update_session(
            &root,
            &s1.id,
            Some("Security Audit".to_owned()),
            Some("codex".to_owned()),
            Some("readonly-1".to_owned()),
        )
        .expect("update s1");
        assert_eq!(updated.title, "Security Audit");
        assert_eq!(updated.engine_id, "codex");
        assert_eq!(updated.permission_profile_id, "readonly-1");
        assert_eq!(updated.external_session_id, None);

        let summaries = list_sessions(&root);
        assert_eq!(summaries.len(), 1);
        assert_eq!(summaries[0].message_count, 1);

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
        };
        let deny_prof = AiPermissionProfile {
            id: "no-secrets".to_owned(),
            name: "屏蔽私密笔记".to_owned(),
            mode: PermissionMode::Denylist,
            allowed_ids: vec![],
            denied_ids: vec!["note-secret-99".to_owned()],
            allow_cli_write: true,
            is_default: None,
        };
        let ro_prof = AiPermissionProfile {
            id: "viewer".to_owned(),
            name: "只读审阅".to_owned(),
            mode: PermissionMode::Readonly,
            allowed_ids: vec![],
            denied_ids: vec![],
            allow_cli_write: true, // must be forced false by save_profile
            is_default: None,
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

        let codex_new = build_cli_command(&make_engine("codex", "codex", None), "hi", None, "s1");
        assert!(codex_new.args.contains(&"--dangerously-bypass-approvals-and-sandbox".to_owned()));
        assert!(codex_new.args.contains(&"--skip-git-repo-check".to_owned()));
        assert!(codex_new.args.contains(&"--json".to_owned()));
        assert_eq!(codex_new.stdin_prompt.as_deref(), Some("hi"));

        let codex_resume = build_cli_command(&make_engine("codex", "codex", None), "next", Some("tid-1"), "s1");
        assert_eq!(codex_resume.args[0], "exec");
        assert_eq!(codex_resume.args[1], "resume");
        assert_eq!(codex_resume.args[2], "tid-1");
        assert!(!codex_resume.args.contains(&"--color".to_owned()));

        let claude_cmd = build_cli_command(&make_engine("claude-code", "claude", None), "hi", Some("cs-1"), "s1");
        assert!(claude_cmd.args.contains(&"--dangerously-skip-permissions".to_owned()));
        assert!(claude_cmd.args.contains(&"--resume".to_owned()));
        assert!(claude_cmd.args.contains(&"cs-1".to_owned()));

        let agy_cmd = build_cli_command(&make_engine("antigravity", "agy", None), "hi", Some("ag-1"), "s1");
        assert!(agy_cmd.args.contains(&"-p".to_owned()));
        assert!(agy_cmd.args.contains(&"--dangerously-skip-permissions".to_owned()));
        assert!(agy_cmd.args.contains(&"--resume".to_owned()));

        let pi_cmd = build_cli_command(&make_engine("pi", "pi", None), "hi", None, "aexus-sess-1");
        assert!(pi_cmd.args.contains(&"--session-id".to_owned()));
        assert!(pi_cmd.args.contains(&"aexus-sess-1".to_owned()));

        let kilo_cmd = build_cli_command(&make_engine("kilocode", "kilo", None), "hi", Some("ks-1"), "s1");
        assert_eq!(kilo_cmd.args[0], "run");
        assert!(kilo_cmd.args.contains(&"--auto".to_owned()));
        assert!(kilo_cmd.args.contains(&"--session".to_owned()));

        let custom_cmd = build_cli_command(
            &make_engine("my-cli", "my-cli", Some(vec!["--ask".into(), "{prompt}".into()])),
            "hello world",
            None,
            "s1",
        );
        assert_eq!(custom_cmd.args, vec!["--ask", "hello world"]);

        // Test Claude stream-json parser
        let mut st = StreamParseState::default();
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

        // Test Codex JSONL parser
        let mut cst = StreamParseState::default();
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
        };
        let policy = ResolvedPermissionPolicy::from_profile_with_store(&deny_folder_prof, &routing_store);
        assert!(!policy.is_item_allowed(&parent_pad_id), "pad in denied folder must be blocked");
        assert!(!policy.is_item_allowed(&child_pad_id), "child pad under parentDiagramId must be blocked");
        assert!(!policy.is_item_allowed(&parent_map_id), "topology map in denied folder must be blocked");
        assert!(!policy.is_item_allowed(&child_map_id), "child map under parentMapId must be blocked");
    }
}
