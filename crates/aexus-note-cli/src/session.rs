use crate::args::GlobalArgs;
use crate::error::{CliError, Result};
use crate::input::resolve_path;
use aexus_note_core::AexusStore;
use serde_json::Value;
use std::path::PathBuf;

/// Only the top-level argument dispatcher chooses the opening policy.
/// Neither an operation name nor a caller-controlled payload can switch it.
pub enum Client {
    Command,
    Rpc,
}

/// One lazy store per CLI process; JSON-lines requests share its unlock session.
pub struct Session {
    path: PathBuf,
    client: Client,
    store: Option<AexusStore>,
    store_readonly: bool,
}

impl Session {
    pub fn new(arguments: &GlobalArgs, client: Client) -> Self {
        let explicit = arguments.db.clone().or_else(|| std::env::var("AEXUS_DB_PATH").ok());
        let path = explicit.as_deref().filter(|p| !p.trim().is_empty())
            .map(resolve_path).unwrap_or_else(aexus_note_core::default_database_path);
        Self { path, client, store: None, store_readonly: false }
    }

    pub fn db_path(&self) -> &std::path::Path {
        &self.path
    }

    /// Draining the host notification queue must never open or refresh a store.
    pub fn take_revoked_note_ids(&mut self) -> Vec<String> {
        self.store.as_mut().map_or_else(Vec::new, AexusStore::take_revoked_note_ids)
    }

    pub fn request(&mut self, operation: &str, payload: Value) -> Result<Value> {
        if aexus_note_canvas::is_pure_operation(operation) {
            return aexus_note_canvas::execute(operation, payload).map_err(CliError::backend);
        }
        let wants_readonly = aexus_note_core::is_read_only_operation(operation, &payload)
            && self.path.is_file();
        if let Some(store) = self.store.as_mut() {
            if self.store_readonly && !wants_readonly {
                // Upgrade from read-only to read-write in place so unlocked SessionState
                // (e.g. after `note.unlock` in an `rpc-stdio` session) is preserved losslessly.
                store.upgrade_to_read_write().map_err(CliError::core)?;
                self.store_readonly = false;
            }
        } else {
            let (store, ro) = if wants_readonly {
                let opened = match self.client {
                    Client::Command => AexusStore::open_cli_readonly(&self.path),
                    Client::Rpc => AexusStore::open_readonly(&self.path),
                };
                (opened, true)
            } else {
                let opened = match self.client {
                    Client::Command => AexusStore::open_cli(&self.path),
                    Client::Rpc => AexusStore::open(&self.path),
                };
                (opened, false)
            };
            self.store = Some(store.map_err(CliError::core)?);
            self.store_readonly = ro;
        }
        self.store.as_mut().ok_or_else(|| CliError::runtime("Database session could not be opened."))?
            .execute(operation, payload).map_err(CliError::core)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands;
    use serde_json::json;

    #[cfg(unix)]
    struct RestorePerms(Vec<(PathBuf, u32)>);

    #[cfg(unix)]
    impl Drop for RestorePerms {
        fn drop(&mut self) {
            use std::os::unix::fs::PermissionsExt;
            for (path, mode) in self.0.iter().rev() {
                let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(*mode));
            }
        }
    }

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "aexus-cli-r3-{name}-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn rpc_session_opens_readonly_for_read_ops_in_readonly_dir() {
        let root = temp_dir("rpc-ro");
        let cn_dir = root.join("中文只读目录");
        std::fs::create_dir_all(&cn_dir).unwrap();
        let db = cn_dir.join("test.sqlite");
        let note_id = {
            let mut store = AexusStore::open(&db).unwrap();
            let note = store.execute("note.create", json!({ "text": "Hello\nWorld" })).unwrap();
            note["id"].as_str().unwrap().to_owned()
        };

        #[cfg(unix)]
        let _restore = {
            use std::os::unix::fs::PermissionsExt;
            let mut tracked = Vec::new();
            for entry in std::fs::read_dir(&cn_dir).unwrap() {
                let p = entry.unwrap().path();
                std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o444)).unwrap();
                tracked.push((p, 0o644));
            }
            std::fs::set_permissions(&cn_dir, std::fs::Permissions::from_mode(0o555)).unwrap();
            tracked.push((cn_dir.clone(), 0o755));
            RestorePerms(tracked)
        };

        let mut args = GlobalArgs::default();
        args.db = Some(db.to_string_lossy().into_owned());
        let mut session = Session::new(&args, Client::Rpc);
        let elements = session
            .request("note.elements.list", json!({ "noteId": note_id }))
            .expect("read-only RPC note.elements.list should succeed in read-only dir");
        assert!(session.store_readonly, "Client::Rpc read op should open read-only handle");
        assert!(elements.as_array().is_some_and(|a| !a.is_empty()));

        let bindings = session
            .request("topology.bindingsByNote", json!({ "noteId": note_id }))
            .expect("topology.bindingsByNote should succeed in read-only dir");
        assert!(bindings.is_array());

        drop(_restore);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn canvas_cli_preserves_metadata_and_handles_code_pad_export() {
        let root = temp_dir("canvas-code");
        let db = root.join("canvas.sqlite");
        let (code_id, code_no_svg_id, parent_id, child_id, paired_note_id, pad_folder_id) = {
            let mut store = AexusStore::open(&db).unwrap();
            let note = store.execute("note.create", json!({ "text": "Paired Note" })).unwrap();
            let note_id = note["id"].as_str().unwrap().to_owned();
            let pf = store.execute("canvas.folder.create", json!({ "name": "Arch" })).unwrap();
            let pf_id = pf["id"].as_str().unwrap().to_owned();
            let parent = store
                .execute(
                    "canvas.create",
                    json!({ "title": "Parent Pad", "padFolderId": pf_id }),
                )
                .unwrap();
            let parent_id = parent["id"].as_str().unwrap().to_owned();
            store
                .execute(
                    "canvas.pair.set",
                    json!({ "diagramId": parent_id, "noteId": note_id }),
                )
                .unwrap();
            let child = store
                .execute(
                    "canvas.create",
                    json!({
                        "title": "Code With SVG",
                        "parentDiagramId": parent_id,
                        "padKind": "code",
                        "diagramType": "mermaid",
                        "codeSource": "graph TD; A-->B;",
                        "svgPreview": "<svg xmlns=\"http://www.w3.org/2000/svg\"><text>OK</text></svg>"
                    }),
                )
                .unwrap();
            let code_id = child["id"].as_str().unwrap().to_owned();
            let no_svg = store
                .execute(
                    "canvas.create",
                    json!({
                        "title": "Code Without SVG",
                        "padKind": "code",
                        "diagramType": "sequence",
                        "codeSource": "A->B: hi"
                    }),
                )
                .unwrap();
            let no_svg_id = no_svg["id"].as_str().unwrap().to_owned();
            (code_id.clone(), no_svg_id, parent_id, code_id, note_id, pf_id)
        };

        let mut args = GlobalArgs::default();
        args.db = Some(db.to_string_lossy().into_owned());
        args.json = true;
        args.tokens = vec!["canvas".into(), "list".into()];
        let mut session = Session::new(&args, Client::Command);
        let listed = commands::dispatch(&args, &mut session).unwrap();
        let items = listed.data.as_array().unwrap();
        let parent_item = items.iter().find(|i| i["id"] == parent_id).unwrap();
        assert_eq!(parent_item["pairedNoteId"], json!(paired_note_id));
        assert_eq!(parent_item["padFolderId"], json!(pad_folder_id));
        assert_eq!(parent_item["childDiagramIds"], json!([child_id]));

        // Code diagram export --format svg returns stored svgPreview
        let mut export_args = GlobalArgs::default();
        export_args.db = Some(db.to_string_lossy().into_owned());
        export_args.tokens = vec![
            "canvas".into(),
            "export".into(),
            code_id,
            "--format".into(),
            "svg".into(),
        ];
        let exported = commands::dispatch(&export_args, &mut session).unwrap();
        let svg_text = exported.text.as_deref().unwrap_or("");
        assert!(svg_text.contains("<svg") && svg_text.contains("OK"));

        // Code diagram without svgPreview returns clear error instead of blank drawio SVG
        export_args.tokens = vec![
            "canvas".into(),
            "export".into(),
            code_no_svg_id,
            "--format".into(),
            "svg".into(),
        ];
        let err = commands::dispatch(&export_args, &mut session)
            .err()
            .expect("expected error for code diagram without svgPreview");
        assert!(
            err.message.contains("no rendered SVG preview"),
            "unexpected error: {}",
            err.message
        );

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn rpc_session_preserves_unlocked_state_across_readonly_to_readwrite_upgrade() {
        let root = temp_dir("rpc-unlock-upgrade");
        let db = root.join("locked.sqlite");
        let note_id = {
            let mut store = AexusStore::open(&db).unwrap();
            store
                .execute(
                    "security.setPassword",
                    json!({ "password": "secret-pass-123", "hint": "test" }),
                )
                .unwrap();
            let note = store
                .execute("note.create", json!({ "text": "Secret Title\nInitial secret body" }))
                .unwrap();
            let id = note["id"].as_str().unwrap().to_owned();
            store.execute("note.lock", json!({ "id": id })).unwrap();
            id
        };

        let mut args = GlobalArgs::default();
        args.db = Some(db.to_string_lossy().into_owned());
        let mut session = Session::new(&args, Client::Rpc);

        // 1. `note.unlock` is read-only and opens the store with a read-only handle.
        let unlocked = session
            .request(
                "note.unlock",
                json!({ "id": note_id, "password": "secret-pass-123" }),
            )
            .expect("note.unlock should succeed on initial RO RPC handle");
        assert!(session.store_readonly, "note.unlock should initially use RO handle");
        assert_eq!(unlocked["isUnlocked"], json!(true));

        // 2. Subsequent `note.update` upgrades RO -> RW in place without dropping SessionState.
        let updated = session
            .request(
                "note.update",
                json!({
                    "id": note_id,
                    "expectedUpdatedAt": unlocked["updatedAt"],
                    "text": "Secret Title\nUpdated after RO->RW upgrade"
                }),
            )
            .expect("note.update after note.unlock must preserve unlocked session across RO->RW upgrade");
        assert!(!session.store_readonly, "session should be upgraded to RW after write");
        assert_eq!(updated["isUnlocked"], json!(true));

        // 3. Re-reading in a fresh store after unlocking verifies encrypted persistence succeeded.
        let mut verify = AexusStore::open(&db).unwrap();
        let reopened = verify
            .execute(
                "note.unlock",
                json!({ "id": note_id, "password": "secret-pass-123" }),
            )
            .unwrap();
        let text = reopened["document"]["segments"][0]["richText"]["paragraphs"][1]["runs"][0]["text"]
            .as_str()
            .unwrap_or("");
        assert_eq!(text, "Updated after RO->RW upgrade");

        let _ = std::fs::remove_dir_all(&root);
    }
}
