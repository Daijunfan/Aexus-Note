use aexus_note_core::{AexusStore, Result};
use serde_json::{json, Value};

#[cfg(unix)]
struct RestorePermissions {
    paths: Vec<(std::path::PathBuf, u32)>,
}

#[cfg(unix)]
impl Drop for RestorePermissions {
    fn drop(&mut self) {
        use std::os::unix::fs::PermissionsExt;
        for (path, mode) in self.paths.iter().rev() {
            let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(*mode));
        }
    }
}

#[test]
fn open_readonly_supports_utf8_chinese_readonly_dir_and_rpc_ops() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let cn_dir = temp.path().join("中文沙箱目录_测试#1?ok");
    std::fs::create_dir_all(&cn_dir)?;
    let db_path = cn_dir.join("笔记库.sqlite");

    let (note_id, diagram_id, db_id) = {
        let mut store = AexusStore::open(&db_path)?;
        let note = store.execute("note.create", json!({ "text": "Title\nParagraph one" }))?;
        let note_id = note["id"].as_str().unwrap().to_owned();
        let diagram = store.execute("canvas.template.create", json!({ "name": "scientificPipeline" }))?;
        let diagram_id = diagram["id"].as_str().unwrap().to_owned();
        let _map = store.execute("topology.create", json!({ "title": "RO Map" }))?;
        let db = store.execute("workspace.database.create", json!({ "title": "RO DB" }))?;
        let db_id = db["id"].as_str().unwrap().to_owned();
        (note_id, diagram_id, db_id)
    };

    #[cfg(unix)]
    let _restore = {
        use std::os::unix::fs::PermissionsExt;
        let mut tracked = Vec::new();
        for entry in std::fs::read_dir(&cn_dir)? {
            let path = entry?.path();
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o444))?;
            tracked.push((path, 0o644));
        }
        std::fs::set_permissions(&cn_dir, std::fs::Permissions::from_mode(0o555))?;
        tracked.push((cn_dir.clone(), 0o755));
        RestorePermissions { paths: tracked }
    };

    let mut ro = AexusStore::open_readonly(&db_path)?;
    let elements = ro.execute("note.elements.list", json!({ "noteId": note_id }))?;
    assert!(elements.as_array().is_some_and(|arr| !arr.is_empty()));

    let cells = ro.execute("canvas.cells.list", json!({ "diagramId": diagram_id }))?;
    assert!(cells.as_array().is_some_and(|arr| !arr.is_empty()));

    let bindings = ro.execute("topology.bindingsByNote", json!({ "noteId": note_id }))?;
    assert!(bindings.is_array());

    let found = ro.execute("topology.findByNote", json!({ "noteId": note_id }))?;
    assert!(found.is_null() || found.is_object() || found.is_array());

    let queried = ro.execute("workspace.query", json!({ "databaseId": db_id }))?;
    assert!(queried.is_object() || queried.is_array());

    // Write operations must be rejected on a read-only store.
    let err = ro.execute("note.create", json!({ "text": "denied" })).unwrap_err();
    assert!(err.to_string().to_lowercase().contains("read-only"), "unexpected error: {err}");
    Ok(())
}

#[test]
fn default_settings_language_is_system() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("settings.sqlite"))?;
    let settings = store.execute("settings.get", json!({}))?;
    assert_eq!(settings["language"], "system");
    Ok(())
}

#[test]
fn simple_table_markdown_export_escapes_newlines_and_pipes() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("pages.sqlite"))?;
    let page = store.execute("pages.create", json!({ "title": "Table Export" }))?;
    let page_id = page["id"].as_str().unwrap().to_owned();
    let updated_at = page["updatedAt"].clone();

    let table_rows = json!([
        ["Col | One", "Col\nTwo"],
        ["Val A | B", "Line 1\nLine 2\r\nLine 3"]
    ]);
    let block = json!({
        "id": uuid::Uuid::new_v4().to_string().to_uppercase(),
        "type": "simpleTable",
        "text": "",
        "metadata": {
            "tableRowsJSON": serde_json::to_string(&table_rows)?
        }
    });
    store.execute(
        "pages.update",
        json!({
            "id": page_id,
            "expectedUpdatedAt": updated_at,
            "blocks": [block]
        }),
    )?;

    let exported = store.execute(
        "pages.export",
        json!({ "id": page_id, "format": "markdown" }),
    )?;
    let md = exported["content"].as_str().unwrap();
    assert!(md.contains("| Col \\| One | Col<br>Two |"), "header row not escaped: {md}");
    assert!(
        md.contains("| Val A \\| B | Line 1<br>Line 2<br>Line 3 |"),
        "body row not escaped: {md}"
    );
    Ok(())
}

#[test]
fn canvas_template_create_linked_note_pairs_and_binds_elements() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("template.sqlite"))?;
    let created = store.execute(
        "canvas.template.create",
        json!({ "name": "scientificPipeline", "createLinkedNotes": true }),
    )?;
    let diagram_id = created["id"].as_str().unwrap().to_owned();
    let created_notes = created["createdNoteIds"].as_array().unwrap();
    assert_eq!(created_notes.len(), 1, "expected 1 companion multi-section note");
    let paired_note_id = created_notes[0].as_str().unwrap().to_owned();
    assert_eq!(created["pairedNoteId"], json!(paired_note_id));
    assert_eq!(created["bindings"], json!([]), "legacy whole-note bindings should be empty");

    let by_note = store.execute("canvas.pair.getByNote", json!({ "noteId": paired_note_id }))?;
    assert_eq!(by_note["id"], json!(diagram_id));

    let element_bindings = store.execute(
        "canvas.elementBinding.list",
        json!({ "diagramId": diagram_id }),
    )?;
    let arr = element_bindings.as_array().unwrap();
    assert!(!arr.is_empty(), "expected pad_element_bindings for template modules");
    for binding in arr {
        assert_eq!(binding["noteId"], json!(paired_note_id));
        assert_eq!(binding["elementKind"], json!("text"));
        assert_eq!(binding["elementExists"], json!(true));
        assert!(
            binding["elementLabel"].as_str().is_some_and(|s| !s.is_empty()),
            "expected non-empty elementLabel: {binding}"
        );
    }

    // Companion note should contain all module headings.
    let note = store.execute("note.get", json!({ "id": paired_note_id }))?;
    let paragraphs = note["document"]["segments"][0]["richText"]["paragraphs"]
        .as_array()
        .unwrap();
    let headings: Vec<&Value> = paragraphs
        .iter()
        .filter(|p| p["style"] == "heading")
        .collect();
    assert_eq!(headings.len(), arr.len());
    Ok(())
}

#[test]
fn upgrade_to_read_write_preserves_unlocked_session_state() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let db_path = temp.path().join("upgrade.sqlite");
    let note_id = {
        let mut store = AexusStore::open(&db_path)?;
        store.execute(
            "security.setPassword",
            json!({ "password": "core-pass-456", "hint": "core" }),
        )?;
        let note = store.execute("note.create", json!({ "text": "Locked\nBefore upgrade" }))?;
        let id = note["id"].as_str().unwrap().to_owned();
        store.execute("note.lock", json!({ "id": id }))?;
        id
    };

    let mut store = AexusStore::open_readonly(&db_path)?;
    let unlocked = store.execute(
        "note.unlock",
        json!({ "id": note_id, "password": "core-pass-456" }),
    )?;
    assert_eq!(unlocked["isUnlocked"], json!(true));
    assert!(store.has_active_sessions());

    store.upgrade_to_read_write()?;
    assert!(store.has_active_sessions());

    let updated = store.execute(
        "note.update",
        json!({
            "id": note_id,
            "expectedUpdatedAt": unlocked["updatedAt"],
            "text": "Locked\nAfter upgrade"
        }),
    )?;
    assert_eq!(updated["isUnlocked"], json!(true));
    assert_eq!(
        updated["document"]["segments"][0]["richText"]["paragraphs"][1]["runs"][0]["text"],
        json!("After upgrade")
    );
    Ok(())
}
