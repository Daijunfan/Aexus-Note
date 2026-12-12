//! Authored links in isolated v7 stores. No default workspace or user files.
use aexus_note_core::{AexusStore, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use uuid::Uuid;

fn create(store: &mut AexusStore, text: &str) -> Result<Value> {
    store.execute("note.create", json!({"text":text}))
}

fn request(source: &Value, target: &Value, connected: bool) -> Value {
    json!({
        "sourceId": source["id"],
        "targetId": target["id"],
        "connected": connected,
        "expectedUpdatedAt": source["updatedAt"],
    })
}

fn set(store: &mut AexusStore, source: &Value, target: &Value, connected: bool) -> Result<Value> {
    store.execute("note.connection.set", request(source, target, connected))
}

#[test]
fn scoped_links_project_the_current_visible_neighbor() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("neighbors.sqlite"))?;
    let target = create(&mut store, "Topic")?;
    let source = create(&mut store, "Source\n[[Topic]]")?;
    let other = create(&mut store, "Another")?;
    let db = Connection::open(store.path())?;
    for note in [&source, &other] {
        db.execute(
            "INSERT INTO entity_cross_links(id,source_kind,source_id,target_kind,target_id,created_at)
             VALUES(?1,'note',lower(?2),'note',lower(?3),0)",
            params![Uuid::new_v4().to_string(), note["id"].as_str(), target["id"].as_str()],
        )?;
    }
    let outgoing = store.execute("note.get", json!({"id": source["id"]}))?;
    assert_eq!(outgoing["outgoingLinks"].as_array().unwrap().len(), 1);
    assert_eq!(outgoing["outgoingLinks"][0]["relatedTitle"], target["title"]);
    assert_eq!(outgoing["outgoingLinks"][0]["relatedFolderId"], target["folderId"]);
    let incoming = store.execute("note.backlinks", json!({"id": target["id"]}))?;
    assert_eq!(incoming.as_array().unwrap().len(), 2);
    db.execute("UPDATE notes SET is_deleted=1 WHERE id=?1", [source["id"].as_str()])?;
    let incoming = store.execute("note.backlinks", json!({"id": target["id"]}))?;
    assert_eq!(incoming.as_array().unwrap().len(), 1);
    assert_eq!(incoming[0]["relatedTitle"], other["title"]);
    assert_eq!(incoming[0]["relatedFolderId"], other["folderId"]);
    Ok(())
}

#[test]
fn missing_projection_preserves_unresolved_text_and_allows_explicit_connect() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("missing.sqlite"))?;
    let target = create(&mut store, "Topic")?;
    let source = create(&mut store, "Source\n[[Topic]]")?;
    assert_eq!(source["outgoingLinks"][0]["targetNoteId"], target["id"]);

    // Model a restored target whose incoming wiki links have not been reindexed.
    let db = Connection::open(store.path())?;
    assert_eq!(db.execute(
        "DELETE FROM note_links WHERE source_note_id=?1 AND target_note_id=?2",
        params![source["id"].as_str().unwrap(), target["id"].as_str().unwrap()],
    )?, 1);
    drop(db);
    let absent = set(&mut store, &source, &target, false)?;
    assert_eq!(absent["changed"], false);
    assert_eq!(absent["note"]["document"], source["document"]);
    assert_eq!(absent["note"]["updatedAt"], source["updatedAt"]);
    assert_eq!(absent["note"]["outgoingLinks"], json!([]));

    let linked = set(&mut store, &absent["note"], &target, true)?;
    assert_eq!(linked["changed"], true);
    let note = &linked["note"];
    assert_eq!(note["outgoingLinks"][0]["targetNoteId"], target["id"]);
    assert_eq!(note["plainText"], "Source\n[[Topic]]\n→ Topic");
    let duplicate = set(&mut store, note, &target, true)?;
    assert_eq!(duplicate["changed"], false);
    assert_eq!(duplicate["note"]["updatedAt"], note["updatedAt"]);
    let removed = set(&mut store, note, &target, false)?;
    assert_eq!(removed["note"]["plainText"], "Source\nTopic");
    assert_eq!(removed["note"]["outgoingLinks"], json!([]));
    Ok(())
}

#[test]
fn same_title_disconnect_preserves_the_other_targets_text_reference() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("duplicates.sqlite"))?;
    let first = create(&mut store, "同名")?;
    let second = create(&mut store, "同名")?;
    let source = create(&mut store, "Source\n[[同名]]")?;
    assert_eq!(source["outgoingLinks"][0]["targetNoteId"], first["id"]);
    let added = set(&mut store, &source, &second, true)?;
    assert_eq!(added["note"]["outgoingLinks"].as_array().unwrap().len(), 2);
    let removed = set(&mut store, &added["note"], &second, false)?;
    assert_eq!(removed["changed"], true);
    assert_eq!(removed["note"]["document"], source["document"]);
    assert_eq!(removed["note"]["outgoingLinks"], source["outgoingLinks"]);
    Ok(())
}

fn ciphertext(db: &Connection, id: &str) -> Result<Vec<u8>> {
    // Read the committed row on an independent connection. No clear body,
    // derived FTS / task / link record or version may escape the encrypted write.
    Ok(db.query_row(
        "SELECT encrypted_payload FROM notes
         WHERE id=?1 AND is_locked=1 AND document_json IS NULL AND plain_text=''
           AND snippet='' AND has_links=0 AND tags_json='[]'
           AND NOT EXISTS(SELECT 1 FROM notes_fts WHERE note_id=?1)
           AND NOT EXISTS(SELECT 1 FROM note_tasks_index WHERE note_id=?1)
           AND NOT EXISTS(SELECT 1 FROM note_links WHERE source_note_id=?1)
           AND NOT EXISTS(SELECT 1 FROM note_versions WHERE note_id=?1)",
        [id], |row| row.get(0),
    )?)
}

#[test]
fn encrypted_source_requires_a_live_session_and_preserves_cas_and_ciphertext() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("private.sqlite"))?;
    let source = create(&mut store, "Source\nPrivate body")?;
    let target = create(&mut store, "Public target")?;
    let id = source["id"].as_str().unwrap();
    let password = Uuid::new_v4().to_string();
    let credentials = json!({"id":id, "password":password});
    store.execute("security.setPassword", json!({"password":password}))?;
    let locked = store.execute("note.lock", credentials.clone())?;
    let db = Connection::open(store.path())?;
    let original = ciphertext(&db, id)?;

    let mut forged = request(&locked, &target, true);
    forged["isUnlocked"] = json!(true);
    forged["password"] = json!(password);
    assert!(store.execute("note.connection.set", forged).is_err());
    assert_eq!(ciphertext(&db, id)?, original);

    let unlocked = store.execute("note.unlock", credentials.clone())?;
    // A source session grants no permission to add links to a locked target.
    assert!(set(&mut store, &target, &unlocked, true).is_err());
    let mut patch = request(&unlocked, &target, true);
    patch["text"] = json!("Unrelated caller-supplied body");
    patch["isPinned"] = json!(true);
    let added = store.execute("note.connection.set", patch)?;
    let saved = &added["note"];
    assert_eq!(added["changed"], true);
    assert_eq!(saved["isLocked"], true);
    assert_eq!(saved["isUnlocked"], true);
    assert_eq!(saved["isPinned"], false);
    assert_eq!(saved["plainText"], "Source\nPrivate body\n→ Public target");
    assert!(saved["updatedAt"].as_f64().unwrap() > unlocked["updatedAt"].as_f64().unwrap());
    let with_link = ciphertext(&db, id)?;
    assert_ne!(with_link, original);

    let stale = set(&mut store, &unlocked, &target, false).unwrap_err();
    assert_eq!(stale.code(), "conflict");
    let duplicate = set(&mut store, saved, &target, true)?;
    assert_eq!(duplicate["changed"], false);
    assert_eq!(duplicate["note"]["updatedAt"], saved["updatedAt"]);
    assert_eq!(ciphertext(&db, id)?, with_link);

    store.execute("note.close", json!({"id":id}))?;
    assert!(set(&mut store, saved, &target, false).is_err());
    let reopened = store.execute("note.unlock", credentials.clone())?;
    assert_eq!(reopened["document"], saved["document"]);
    let removed = set(&mut store, &reopened, &target, false)?;
    assert_eq!(removed["changed"], true);
    assert_eq!(removed["note"]["isLocked"], true);
    assert_ne!(ciphertext(&db, id)?, with_link);
    store.execute("note.close", json!({"id":id}))?;
    let restored = store.execute("note.unlock", credentials)?;
    assert_eq!(restored["document"], source["document"]);
    Ok(())
}
