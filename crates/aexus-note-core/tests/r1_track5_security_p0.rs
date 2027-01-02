//! Regression tests for R1-Track5 Rust Core encryption, privacy, orphan cleanup, and read-only tree list P0 fixes.
use aexus_note_core::{AexusStore, Result};
use rusqlite::Connection;
use serde_json::json;
use tempfile::TempDir;

#[test]
fn soft_delete_revokes_unlocked_session_and_blocks_trashed_unlock_and_read() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    store.execute("security.setPassword", json!({"password": "pw"}))?;

    // 1. note.delete revokes unlocked session immediately.
    let n1 = store.execute("note.create", json!({"title": "Secret 1", "text": "Classified body 1"}))?;
    store.execute("note.lock", json!({"id": n1["id"], "password": "pw"}))?;
    let unlocked = store.execute("note.unlock", json!({"id": n1["id"], "password": "pw"}))?;
    assert_eq!(unlocked["isUnlocked"], true);
    store.execute("note.delete", json!({"id": n1["id"]}))?;
    assert!(!store.take_revoked_note_ids().is_empty());
    let trashed_get = store.execute("note.get", json!({"id": n1["id"]}))?;
    assert_eq!(trashed_get["isUnlocked"], false);
    assert_eq!(trashed_get["isRedacted"], true);
    assert!(trashed_get["document"].is_null());
    assert!(store.execute("note.unlock", json!({"id": n1["id"], "password": "pw"})).is_err());

    // 2. tree.delete revokes unlocked descendant session.
    let parent = store.execute("note.create", json!({"title": "Parent"}))?;
    let child = store.execute("note.create", json!({"title": "Secret Child", "text": "Nested secret", "parentNoteId": parent["id"]}))?;
    store.execute("note.lock", json!({"id": child["id"], "password": "pw"}))?;
    store.execute("note.unlock", json!({"id": child["id"], "password": "pw"}))?;
    store.execute("tree.delete", json!({"kind": "notes", "id": parent["id"]}))?;
    assert!(!store.take_revoked_note_ids().is_empty());
    let child_get = store.execute("note.get", json!({"id": child["id"]}))?;
    assert_eq!(child_get["isUnlocked"], false);
    assert!(child_get["document"].is_null());

    // 3. folder.delete revokes unlocked note session inside that folder.
    let folder = store.execute("folder.create", json!({"name": "Vault"}))?;
    let n3 = store.execute("note.create", json!({"title": "Vault Note", "text": "Vault secret", "folderId": folder["id"]}))?;
    store.execute("note.lock", json!({"id": n3["id"], "password": "pw"}))?;
    store.execute("note.unlock", json!({"id": n3["id"], "password": "pw"}))?;
    store.execute("folder.delete", json!({"id": folder["id"]}))?;
    assert!(!store.take_revoked_note_ids().is_empty());
    let n3_get = store.execute("note.get", json!({"id": n3["id"]}))?;
    assert_eq!(n3_get["isUnlocked"], false);
    assert!(n3_get["document"].is_null());
    assert!(store.execute("note.unlock", json!({"id": n3["id"], "password": "pw"})).is_err());
    Ok(())
}

#[test]
fn lock_and_restore_redact_all_subpage_links_and_case_insensitive_pad_labels() -> Result<()> {
    let dir = TempDir::new()?;
    let db_path = dir.path().join("privacy.sqlite");
    let mut store = AexusStore::open(&db_path)?;
    store.execute("security.setPassword", json!({"password": "pw"}))?;

    let parent = store.execute("note.create", json!({"title": "Parent Note"}))?;
    let unrelated = store.execute("note.create", json!({"title": "Unrelated Referencer"}))?;
    let secret = store.execute("note.create", json!({
        "title": "Top Secret Blueprint",
        "text": "Sensitive content",
        "parentNoteId": parent["id"]
    }))?;
    // Insert subpageKind link in BOTH parent and an unrelated note (not parentNoteId!).
    store.execute("tree.insertSubpageLink", json!({"parentNoteId": parent["id"], "childKind": "notes", "childId": secret["id"]}))?;
    let mut unrelated_doc = store.execute("note.get", json!({"id": unrelated["id"]}))?["document"].take();
    unrelated_doc["segments"][0]["richText"]["paragraphs"].as_array_mut().unwrap().push(json!({
        "id": uuid::Uuid::new_v4().to_string().to_uppercase(),
        "style": "body",
        "runs": [{
            "text": "Top Secret Blueprint",
            "subpageKind": "notes",
            "link": {"note": {"noteId": secret["id"]}}
        }]
    }));
    store.execute("note.update", json!({"id": unrelated["id"], "document": unrelated_doc}))?;

    // Delete secret note first, then lock while deleted: ALL referencing notes must still be redacted!
    store.execute("note.delete", json!({"id": secret["id"]}))?;
    store.execute("note.lock", json!({"id": secret["id"], "password": "pw"}))?;

    for ref_id in [parent["id"].as_str().unwrap(), unrelated["id"].as_str().unwrap()] {
        let fetched = store.execute("note.get", json!({"id": ref_id}))?;
        let text = fetched["document"].to_string();
        assert!(!text.contains("Top Secret Blueprint"), "leaked title in {ref_id}: {text}");
        assert!(text.contains("Locked Note"), "expected redacted label in {ref_id}: {text}");
    }

    // Simulate stale plaintext in unrelated referencer + pad_element_bindings (legacy mixed-case note_id),
    // then verify note.restore (called with opposite UUID casing) redacts both!
    let pad = store.execute("canvas.create", json!({"title": "Pad"}))?;
    let db = Connection::open(&db_path)?;
    let lower_secret = secret["id"].as_str().unwrap().to_ascii_lowercase();
    db.execute_batch("PRAGMA foreign_keys = OFF;")?;
    db.execute(
        "INSERT INTO pad_element_bindings(id,diagram_id,page_id,cell_id,cell_label,note_id,element_kind,element_id,element_label,created_at,updated_at)
         VALUES('B1',?1,'page-1','c1','lbl',?2,'text','e1','Leaked Paragraph Excerpt',1,1)",
        rusqlite::params![pad["id"].as_str().unwrap(), lower_secret],
    )?;
    // Re-inject stale title in unrelated note directly in SQLite to test restore redaction.
    let raw_doc: Vec<u8> = db.query_row("SELECT document_json FROM notes WHERE id=?1", [unrelated["id"].as_str().unwrap()], |r| r.get(0))?;
    let mutated = String::from_utf8(raw_doc).unwrap().replace("Locked Note", "Leaked On Restore");
    db.execute("UPDATE notes SET document_json=?1 WHERE id=?2", rusqlite::params![mutated.as_bytes(), unrelated["id"].as_str().unwrap()])?;
    drop(db);

    store.execute("note.restore", json!({"id": lower_secret}))?;

    let unrelated_after = store.execute("note.get", json!({"id": unrelated["id"]}))?;
    assert!(!unrelated_after["document"].to_string().contains("Leaked On Restore"));

    let db = Connection::open(&db_path)?;
    let elem_label: String = db.query_row("SELECT element_label FROM pad_element_bindings WHERE id='B1'", [], |r| r.get(0))?;
    assert_eq!(elem_label, "", "element_label must be cleared case-insensitively");
    Ok(())
}

#[test]
fn privacy_redacts_label_subtitle_description_on_maps() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    store.execute("security.setPassword", json!({"password": "pw"}))?;
    let note = store.execute("note.create", json!({"title": "Classified", "text": "Body"}))?;
    let map = store.execute("topology.create", json!({
        "title": "System Map",
        "nodes": [{
            "id": "n1",
            "title": "Classified",
            "label": "Secret Label",
            "subtitle": "Secret Subtitle",
            "description": "Secret Description",
            "noteBinding": {"kind": "linkedNote", "noteId": note["id"]}
        }],
        "edges": []
    }))?;
    store.execute("note.lock", json!({"id": note["id"], "password": "pw"}))?;
    let fetched = store.execute("topology.get", json!({"id": map["id"]}))?;
    let node = &fetched["nodes"][0];
    assert_eq!(node["title"], "Locked Note");
    assert_eq!(node["label"], "");
    assert_eq!(node["subtitle"], "");
    assert_eq!(node["description"], "");
    Ok(())
}

#[test]
fn block_page_linked_to_locked_note_cannot_be_read_listed_or_exported() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    store.execute("security.setPassword", json!({"password": "pw"}))?;
    let note = store.execute("note.create", json!({"title": "Private Spec", "text": "Confidential Formula X=42"}))?;
    let page = store.execute("pages.fromNote", json!({"noteId": note["id"]}))?;

    // Before locking: readable and exportable.
    let exported = store.execute("pages.export", json!({"id": page["id"], "format": "markdown"}))?;
    assert!(exported["content"].as_str().unwrap().contains("Confidential Formula"));

    // After locking linked note: pages.get, pages.export, pages.list all refuse plaintext access.
    store.execute("note.lock", json!({"id": note["id"], "password": "pw"}))?;
    assert!(store.execute("pages.get", json!({"id": page["id"]})).is_err());
    assert!(store.execute("pages.export", json!({"id": page["id"], "format": "markdown"})).is_err());
    let listed = store.execute("pages.list", json!({}))?;
    assert!(listed.as_array().unwrap().iter().all(|p| p["id"] != page["id"]));

    // After removing lock: accessible again.
    store.execute("note.removeLock", json!({"id": note["id"], "password": "pw"}))?;
    let restored = store.execute("pages.get", json!({"id": page["id"]}))?;
    assert_eq!(restored["id"], page["id"]);
    Ok(())
}

#[test]
fn canvas_save_prunes_unreferenced_detached_notes_and_code_conversion_cleans_bindings() -> Result<()> {
    let dir = TempDir::new()?;
    let db_path = dir.path().join("canvas.sqlite");
    let mut store = AexusStore::open(&db_path)?;

    let note = store.execute("note.create", json!({"title": "Bound Note", "text": "Hello"}))?;
    let pad = store.execute("canvas.create", json!({"title": "Architecture"}))?;
    let detached = store.execute("canvas.detached.create", json!({
        "diagramId": pad["id"],
        "title": "Detached Node Note",
        "text": "Detached Node Note\nBody"
    }))?;
    let xml_with_detached = format!(
        r#"<mxfile><diagram id="page-1" name="Page-1"><mxGraphModel><root>
            <mxCell id="0"/><mxCell id="1" parent="0"/>
            <UserObject id="c1" label="Node 1" aexusNoteId="{}">
                <mxCell parent="1" vertex="1"><mxGeometry x="0" y="0" width="80" height="40" as="geometry"/></mxCell>
            </UserObject>
            <UserObject id="c2" label="Node 2" aexusNoteId="{}">
                <mxCell parent="1" vertex="1"><mxGeometry x="100" y="0" width="80" height="40" as="geometry"/></mxCell>
            </UserObject>
        </root></mxGraphModel></diagram></mxfile>"#,
        detached["id"].as_str().unwrap(),
        note["id"].as_str().unwrap()
    );
    store.execute("canvas.update", json!({"id": pad["id"], "xmlContent": xml_with_detached}))?;

    // Removing the shape referencing the detached note prunes it in the same transaction.
    let xml_without_detached = format!(
        r#"<mxfile><diagram id="page-1" name="Page-1"><mxGraphModel><root>
            <mxCell id="0"/><mxCell id="1" parent="0"/>
            <UserObject id="c2" label="Node 2" aexusNoteId="{}">
                <mxCell parent="1" vertex="1"><mxGeometry x="100" y="0" width="80" height="40" as="geometry"/></mxCell>
            </UserObject>
        </root></mxGraphModel></diagram></mxfile>"#,
        note["id"].as_str().unwrap()
    );
    store.execute("canvas.update", json!({"id": pad["id"], "xmlContent": xml_without_detached}))?;
    assert!(store.execute("canvas.detached.get", json!({"id": detached["id"]})).is_err());

    // Insert a pad_element_binding and convert padKind -> "code"; both binding tables must be cleared!
    {
        let db = Connection::open(&db_path)?;
        let node_bindings: i64 = db.query_row(
            "SELECT count(*) FROM drawio_node_bindings WHERE diagram_id=?1",
            [pad["id"].as_str().unwrap()],
            |r| r.get(0),
        )?;
        assert_eq!(node_bindings, 1);
        db.execute(
            "INSERT INTO pad_element_bindings(id,diagram_id,page_id,cell_id,cell_label,note_id,element_kind,element_id,element_label,created_at,updated_at)
             VALUES('PEB1',?1,'page-1','c2','Node 2',?2,'text','p1','Hello',1,1)",
            rusqlite::params![pad["id"].as_str().unwrap(), note["id"].as_str().unwrap()],
        )?;
    }
    store.execute("canvas.update", json!({
        "id": pad["id"],
        "padKind": "code",
        "diagramType": "mermaid",
        "codeSource": "graph TD; A-->B;"
    }))?;
    let db = Connection::open(&db_path)?;
    let node_bindings: i64 = db.query_row(
        "SELECT count(*) FROM drawio_node_bindings WHERE diagram_id=?1",
        [pad["id"].as_str().unwrap()],
        |r| r.get(0),
    )?;
    let elem_bindings: i64 = db.query_row(
        "SELECT count(*) FROM pad_element_bindings WHERE diagram_id=?1",
        [pad["id"].as_str().unwrap()],
        |r| r.get(0),
    )?;
    assert_eq!(node_bindings, 0);
    assert_eq!(elem_bindings, 0);
    Ok(())
}

#[test]
fn tree_list_and_trash_list_are_pure_readonly_without_implicit_folder_writes() -> Result<()> {
    let dir = TempDir::new()?;
    let db_path = dir.path().join("readonly_tree.sqlite");
    // Open via open_cli so no default Notes folder is created during open.
    let mut store = AexusStore::open_cli(&db_path)?;
    let tree = store.execute("tree.list", json!({}))?;
    let trash = store.execute("trash.list", json!({}))?;
    assert_eq!(tree, json!([]));
    assert_eq!(trash, json!([]));

    // Verify neither tree.list nor trash.list implicitly wrote a folder or metadata row!
    let db = Connection::open(&db_path)?;
    let folder_count: i64 = db.query_row("SELECT count(*) FROM folders", [], |r| r.get(0))?;
    let meta_count: i64 = db.query_row(
        "SELECT count(*) FROM metadata WHERE key='default_notes_folder_id'",
        [],
        |r| r.get(0),
    )?;
    assert_eq!(folder_count, 0, "tree.list/trash.list must not implicitly create folders");
    assert_eq!(meta_count, 0, "tree.list/trash.list must not implicitly write metadata");
    Ok(())
}
