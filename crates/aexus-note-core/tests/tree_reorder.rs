use aexus_note_core::{AexusStore, Result};
use serde_json::{json,Value};

fn tree(store: &mut AexusStore) -> Result<Value> {
    store.execute("tree.list",json!({"projection":"sidebar"}))
}

fn row<'a>(tree: &'a Value, entity: &Value) -> &'a Value {
    tree.as_array().unwrap().iter().find(|row|row["id"]==entity["id"]).unwrap()
}

fn drag(tree: &Value, source: &Value, sibling: &Value, position: &str) -> Value {
    json!({"source":row(tree,source),"sibling":row(tree,sibling),"position":position})
}

fn ids(tree:&Value) -> Vec<Value> {
    tree.as_array().unwrap().iter().map(|row|row["id"].clone()).collect()
}

#[test]
fn adjacent_move_preserves_concurrent_edits_and_rejects_stale_positions() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let path = temp.path().join("tree.sqlite");
    let mut store = AexusStore::open(&path)?;
    let first = store.execute("note.create",json!({"text":"First"}))?;
    let second = store.execute("note.create",json!({"text":"Second"}))?;
    let last = store.execute("note.create",json!({"text":"Last"}))?;
    let original = tree(&mut store)?;
    let mut other = AexusStore::open(&path)?;
    let edited = other.execute("note.update", json!({"id":first["id"],"text":"Concurrent text","expectedUpdatedAt":first["updatedAt"]}))?;
    let added = other.execute("note.create",json!({"text":"Added meanwhile"}))?;
    let stale = drag(&original,&first,&last,"after");
    store.execute("tree.reorder",drag(&original,&last,&first,"before"))?;
    let after = tree(&mut store)?;
    assert_eq!(ids(&after), vec![last["id"].clone(),first["id"].clone(),second["id"].clone(),added["id"].clone()]);
    let shifted = other.execute("note.get",json!({"id":first["id"]}))?;
    assert_eq!(shifted["document"],edited["document"]);
    assert_eq!(shifted["updatedAt"],edited["updatedAt"]);
    assert_eq!(shifted["sortOrder"],1);
    assert_eq!(other.execute("note.get",json!({"id":second["id"]}))?["updatedAt"],second["updatedAt"]);
    assert!(other.execute("tree.reorder",stale).is_err());
    assert_eq!(tree(&mut store)?,after);
    store.execute("tree.reorder",drag(&after,&last,&second,"after"))?;
    assert_eq!(ids(&tree(&mut store)?),vec![first["id"].clone(),second["id"].clone(),last["id"].clone(),added["id"].clone()]);
    let snapshot=tree(&mut store)?;
    other.execute("tree.move",json!({"id":second["id"],"parent":{"kind":"notes","id":added["id"]}}))?;
    store.execute("tree.reorder",drag(&snapshot,&first,&last,"after"))?;
    let current=tree(&mut store)?;
    assert_eq!(row(&current,&second)["parent"]["id"],added["id"]);
    assert!(store.execute("tree.reorder",drag(&snapshot,&second,&last,"after")).is_err());
    Ok(())
}

#[test]
fn cross_folder_drag_preserves_descendants_and_rejects_cycles_and_deleted_targets() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let source=store.execute("note.create",json!({"text":"Source\nBody"}))?;
    let child=store.execute("pages.create",json!({"title":"Child","parentNoteId":source["id"]}))?;
    let folder=store.execute("folder.create",json!({"name":"Elsewhere"}))?;
    let parent=store.execute("note.create",json!({"folderId":folder["id"],"text":"Target parent"}))?;
    let target=store.execute("pages.create",json!({"title":"Target","parentNoteId":parent["id"]}))?;
    let snapshot=tree(&mut store)?;
    assert!(store.execute("tree.reorder",drag(&snapshot,&source,&child,"after")).is_err());
    assert_eq!(tree(&mut store)?,snapshot);
    store.execute("tree.reorder",drag(&snapshot,&source,&target,"before"))?;
    let after=tree(&mut store)?;
    assert_eq!(row(&after,&source)["parent"]["id"],parent["id"]);
    assert_eq!(row(&after,&source)["sortOrder"],0);
    assert_eq!(row(&after,&target)["sortOrder"],1);
    assert_eq!(row(&after,&child)["parent"]["id"],source["id"]);
    assert_eq!(store.execute("pages.get",json!({"id":child["id"]}))?["folderId"],folder["id"]);
    assert_eq!(store.execute("note.get",json!({"id":source["id"]}))?["document"],source["document"]);
    let stale=drag(&after,&source,&target,"after");
    store.execute("tree.delete",json!({"kind":"notion","id":target["id"]}))?;
    let active=tree(&mut store)?;
    assert!(store.execute("tree.reorder",stale).is_err());
    assert_eq!(tree(&mut store)?,active);
    Ok(())
}

#[test]
fn legacy_batch_reorder_keeps_versions_for_unchanged_rows_and_checks_tokens() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let first=store.execute("note.create",json!({"text":"First"}))?;
    let second=store.execute("note.create",json!({"text":"Second"}))?;
    let no_op=store.execute("tree.reorder",json!({"ids":[first["id"],second["id"]]}))?;
    assert_eq!(no_op,json!([first,second]));
    let tokens=json!({(first["id"].as_str().unwrap()):first["updatedAt"],
        (format!("notes:{}",second["id"].as_str().unwrap())):second["updatedAt"]});
    let req=json!({"nodes":[{"kind":"notes","id":second["id"]},{"kind":"notes","id":first["id"]}],
        "expectedUpdatedAts":tokens,"parent":null,"folderId":first["folderId"]});
    let sorted=store.execute("tree.reorder",req.clone())?;
    assert_eq!(sorted[0]["document"],second["document"]);
    assert_eq!(sorted[1]["sortOrder"],1);
    assert!(store.execute("tree.reorder",req).is_err());
    let before=tree(&mut store)?;
    assert!(store.execute("tree.reorder",json!({"ids":[first["id"],"missing"]})).is_err());
    assert_eq!(tree(&mut store)?,before);
    Ok(())
}
