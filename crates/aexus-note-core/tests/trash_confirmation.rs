//! Confirm the same visible, versioned selection that a user reviewed.
use aexus_note_core::{AexusStore, Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use uuid::Uuid;

fn id() -> String {
    Uuid::new_v4().to_string().to_uppercase()
}

fn deleted_note(store: &mut AexusStore) -> Result<String> {
    let id = id();
    store.execute("note.create", json!({"id":id,"text":"Note"}))?;
    store.execute("note.delete", json!({"id":id}))?;
    Ok(id)
}

fn deleted_page(store: &mut AexusStore, mut fields: Value) -> Result<String> {
    let id = fields["id"].as_str().map(str::to_owned).unwrap_or_else(id);
    fields["id"] = json!(id);
    fields["title"] = json!("Page");
    store.execute("pages.create", fields)?;
    store.execute("pages.delete", json!({"id":id}))?;
    Ok(id)
}

fn snapshot(store: &mut AexusStore, scope: Option<&str>) -> Result<Value> {
    let rows = store.execute("trash.list", json!({}))?;
    let mut tokens = json!({});
    for row in rows.as_array().expect("trash.list must return entries") {
        let kind = row["kind"].as_str().expect("missing kind");
        if scope.is_some_and(|scope| scope != kind) {
            continue;
        }
        let id = row["id"].as_str().expect("missing ID");
        tokens[format!("{kind}:{id}")] = row["updatedAt"].clone();
    }
    let mut request = json!({"expectedUpdatedAts":tokens});
    if let Some(kind) = scope {
        request["kind"] = json!(kind);
    }
    Ok(request)
}

fn rejected(store: &mut AexusStore, request: &Value) -> Result<Error> {
    let before = store.execute("trash.list", json!({}))?;
    let error = store.execute("trash.empty", request.clone()).expect_err("stale confirmation accepted");
    assert_eq!(store.execute("trash.list", json!({}))?, before);
    Ok(error)
}

#[test]
fn two_writers_cannot_expand_shrink_swap_or_recycle_a_confirmation() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("trash.sqlite");
    let mut window = AexusStore::open(&path)?;
    let mut peer = AexusStore::open(&path)?;
    let first = deleted_note(&mut window)?;
    let original = snapshot(&mut window, Some("notes"))?;
    let second = deleted_note(&mut peer)?;
    rejected(&mut window, &original)?;

    let both = snapshot(&mut window, Some("notes"))?;
    peer.execute("note.restore", json!({"id":first}))?;
    rejected(&mut window, &both)?;
    rejected(&mut window, &original)?;
    assert_eq!(window.execute("note.get", json!({"id":first}))?["isDeleted"], false);

    // The original UUID has returned to the same one-row selection, but
    // a restore followed by a fresh delete is a different deletion version.
    peer.execute("note.restore", json!({"id":second}))?;
    peer.execute("note.delete", json!({"id":first}))?;
    let conflict = rejected(&mut window, &original)?;
    assert_eq!(conflict.code(), "conflict");
    assert_eq!(conflict.details()["id"], first);
    let fresh = snapshot(&mut window, Some("notes"))?;
    assert_eq!(window.execute("trash.empty", fresh)?["purgedNoteIds"], json!([first]));
    assert_eq!(peer.execute("note.get", json!({"id":second}))?["isDeleted"], false);
    Ok(())
}

#[test]
fn aliases_cannot_rebind_one_timestamp_to_two_targets() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("aliases.sqlite");
    let mut store = AexusStore::open(&path)?;
    let shared = deleted_note(&mut store)?;
    deleted_page(&mut store, json!({"id":shared}))?;

    // Deliberately equalize timestamps, so a rejection cannot be explained
    // by a version difference between the two tables.
    let db = Connection::open(&path)?;
    db.execute("UPDATE notes SET updated_at=123 WHERE id=?1", [&shared])?;
    db.execute("UPDATE block_pages SET updated_at=123 WHERE id=?1", [&shared])?;
    drop(db);
    let typed = snapshot(&mut store, None)?;
    assert_eq!(typed["expectedUpdatedAts"].as_object().unwrap().len(), 2);
    let bare = json!({(shared.clone()):123});
    let mut rebound = bare.clone();
    rebound[id()] = json!(123);
    rejected(&mut store, &json!({"expectedUpdatedAts":rebound}))?;
    let mut duplicate = bare;
    duplicate[format!("notes:{shared}")] = json!(123);
    rejected(&mut store, &json!({"expectedUpdatedAts":duplicate}))?;
    let mut invalid = typed.clone();
    invalid["expectedUpdatedAts"][format!("notion:{shared}")] = json!("123");
    rejected(&mut store, &invalid)?;
    let result = store.execute("trash.empty", typed)?;
    assert_eq!(result["count"], 2);
    assert_eq!(result["purgedNoteIds"], json!([shared]));
    assert!(store.execute("pages.get", json!({"id":shared})).is_err());
    Ok(())
}

#[test]
fn scoped_confirmation_skips_hidden_pages_and_ignores_unrelated_changes() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("scope.sqlite");
    let mut window = AexusStore::open(&path)?;
    let mut peer = AexusStore::open(&path)?;
    let visible = deleted_page(&mut window, json!({}))?;
    let template = deleted_page(&mut window, json!({"isTemplate":true}))?;
    let source = deleted_page(&mut window, json!({"properties":{"_syncedSource":"true"}}))?;
    let pages = snapshot(&mut window, Some("notion"))?;
    assert_eq!(pages["expectedUpdatedAts"].as_object().unwrap().len(), 1);

    let note = deleted_note(&mut peer)?;
    let mut wrong_scope = pages.clone();
    wrong_scope["kind"] = json!("notes");
    rejected(&mut window, &wrong_scope)?;
    rejected(&mut window, &json!({"kind":"notes","expectedUpdatedAts":{}}))?;
    assert_eq!(window.execute("trash.empty", pages)?["count"], 1);
    assert!(window.execute("pages.get", json!({"id":visible})).is_err());
    assert_eq!(window.execute("note.get", json!({"id":note}))?["isDeleted"], true);
    for hidden in [&template, &source] {
        assert_eq!(window.execute("pages.get", json!({"id":hidden}))?["isDeleted"], true);
    }

    // A unique bare UUID remains valid within a scope. A missing version
    // map retains the legacy batch command for callers without a dialog.
    let notes = snapshot(&mut window, Some("notes"))?;
    let version = &notes["expectedUpdatedAts"][format!("notes:{note}")];
    let bare = json!({"kind":"notes","expectedUpdatedAts":{(note.clone()):version}});
    assert_eq!(window.execute("trash.empty", bare)?["purgedNoteIds"], json!([note]));
    let legacy = deleted_note(&mut peer)?;
    let result = window.execute("trash.empty", json!({"kind":"notes"}))?;
    assert_eq!(result["purgedNoteIds"], json!([legacy]));
    assert_eq!(result["count"], 1);
    Ok(())
}
