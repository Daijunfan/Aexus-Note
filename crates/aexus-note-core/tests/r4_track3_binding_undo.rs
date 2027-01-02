use aexus_note_core::{AexusStore, Result};
use rusqlite::Connection;
use serde_json::json;

fn xml_with_cells(include_cell_1: bool) -> String {
    let cell_1 = if include_cell_1 {
        r#"<mxCell id="cell_1" value="Architecture Node" style="rounded=1;" vertex="1" parent="1"><mxGeometry x="40" y="40" width="160" height="60" as="geometry" /></mxCell>"#
    } else {
        ""
    };
    format!(
        r#"<mxfile host="AexusNotes" version="32.7.4" type="device">
  <diagram id="page-1" name="Page-1">
    <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10">
      <root>
        <mxCell id="0" />
        <mxCell id="1" parent="0" />
        {cell_1}
        <mxCell id="cell_2" value="Companion Node" style="rounded=1;" vertex="1" parent="1"><mxGeometry x="260" y="40" width="160" height="60" as="geometry" /></mxCell>
      </root>
    </mxGraphModel>
  </diagram>
</mxfile>"#
    )
}

#[test]
fn pad_element_binding_survives_autosave_delete_and_restores_on_undo() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let db_path = temp.path().join("undo_bindings.sqlite");
    let mut store = AexusStore::open(&db_path)?;

    let note = store.execute("note.create", json!({ "text": "Spec\nArchitecture Section" }))?;
    let note_id = note["id"].as_str().unwrap().to_owned();
    let element_id = note["document"]["segments"][0]["richText"]["paragraphs"][1]["id"]
        .as_str()
        .unwrap()
        .to_owned();

    let diagram = store.execute(
        "canvas.create",
        json!({ "title": "System Pad", "xmlContent": xml_with_cells(true) }),
    )?;
    let diagram_id = diagram["id"].as_str().unwrap().to_owned();

    store.execute(
        "canvas.pair.set",
        json!({ "diagramId": diagram_id, "noteId": note_id }),
    )?;

    let bound = store.execute(
        "canvas.elementBinding.set",
        json!({
            "diagramId": diagram_id,
            "pageId": "page-1",
            "cellId": "cell_1",
            "cellLabel": "Architecture Node",
            "noteId": note_id,
            "elementKind": "text",
            "elementId": element_id,
            "elementLabel": "Architecture Section"
        }),
    )?;
    let binding_id = bound["id"].as_str().unwrap().to_owned();

    // 1. Autosave persists XML without cell_1 (user deleted cell_1).
    let latest = store.execute("canvas.get", json!({ "id": diagram_id }))?;
    let after_delete = store.execute(
        "canvas.update",
        json!({
            "id": diagram_id,
            "expectedUpdatedAt": latest["updatedAt"],
            "xmlContent": xml_with_cells(false)
        }),
    )?;

    // Active queries must return 0 bindings while the row stays in the soft-delete buffer.
    let listed_after_delete = store.execute(
        "canvas.elementBinding.list",
        json!({ "diagramId": diagram_id }),
    )?;
    assert_eq!(listed_after_delete, json!([]));

    {
        let raw = Connection::open(&db_path)?;
        let (count, deleted_at): (i64, Option<f64>) = raw.query_row(
            "SELECT count(*), max(deleted_at) FROM pad_element_bindings WHERE id=?1",
            [&binding_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        assert_eq!(count, 1, "soft-deleted binding row should remain buffered");
        assert!(deleted_at.is_some(), "deleted_at should be stamped on soft-delete");
    }

    // 2. Cmd+Z restores cell_1 in Draw.io and autosave saves XML containing cell_1 again.
    store.execute(
        "canvas.update",
        json!({
            "id": diagram_id,
            "expectedUpdatedAt": after_delete["updatedAt"],
            "xmlContent": xml_with_cells(true)
        }),
    )?;

    // Binding is automatically revived intact!
    let restored = store.execute(
        "canvas.elementBinding.list",
        json!({ "diagramId": diagram_id }),
    )?;
    let items = restored.as_array().unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["id"], json!(binding_id));
    assert_eq!(items[0]["cellId"], json!("cell_1"));
    assert_eq!(items[0]["noteId"], json!(note_id));
    assert_eq!(items[0]["elementKind"], json!("text"));
    assert_eq!(items[0]["elementId"], json!(element_id));
    assert_eq!(items[0]["elementLabel"], json!("Architecture Section"));

    let cells = store.execute("canvas.cells.list", json!({ "diagramId": diagram_id }))?;
    let cell_1 = cells
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["cellId"] == "cell_1")
        .expect("cell_1 should exist");
    assert_eq!(cell_1["boundElementId"], json!(element_id));
    Ok(())
}

#[test]
fn explicit_unbind_and_unpair_physically_delete_soft_deleted_bindings() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let db_path = temp.path().join("explicit_delete.sqlite");
    let mut store = AexusStore::open(&db_path)?;

    let note1 = store.execute("note.create", json!({ "text": "Note One\nBody 1" }))?;
    let note1_id = note1["id"].as_str().unwrap().to_owned();
    let elem1_id = note1["document"]["segments"][0]["richText"]["paragraphs"][1]["id"]
        .as_str()
        .unwrap()
        .to_owned();
    let note2 = store.execute("note.create", json!({ "text": "Note Two\nBody 2" }))?;
    let note2_id = note2["id"].as_str().unwrap().to_owned();

    let diagram = store.execute(
        "canvas.create",
        json!({ "title": "Pad", "xmlContent": xml_with_cells(true) }),
    )?;
    let diagram_id = diagram["id"].as_str().unwrap().to_owned();
    store.execute(
        "canvas.pair.set",
        json!({ "diagramId": diagram_id, "noteId": note1_id }),
    )?;

    // Explicit unbind physically deletes immediately and never revives on XML edit.
    store.execute(
        "canvas.elementBinding.set",
        json!({
            "diagramId": diagram_id, "pageId": "page-1", "cellId": "cell_1",
            "noteId": note1_id, "elementKind": "text", "elementId": elem1_id, "elementLabel": "Body 1"
        }),
    )?;
    store.execute(
        "canvas.elementBinding.delete",
        json!({ "diagramId": diagram_id, "pageId": "page-1", "cellId": "cell_1" }),
    )?;
    {
        let raw = Connection::open(&db_path)?;
        let count: i64 = raw.query_row(
            "SELECT count(*) FROM pad_element_bindings WHERE diagram_id=?1",
            [&diagram_id],
            |r| r.get(0),
        )?;
        assert_eq!(count, 0, "explicit unbind must physically delete immediately");
    }

    // Re-bind cell_1, soft-delete it via XML edit, then unpair WITHOUT clearBindings:
    // Soft-deleted row must NOT block unpairing and must be purged before re-pairing to note2.
    store.execute(
        "canvas.elementBinding.set",
        json!({
            "diagramId": diagram_id, "pageId": "page-1", "cellId": "cell_1",
            "noteId": note1_id, "elementKind": "text", "elementId": elem1_id, "elementLabel": "Body 1"
        }),
    )?;
    let latest = store.execute("canvas.get", json!({ "id": diagram_id }))?;
    let after_del = store.execute(
        "canvas.update",
        json!({
            "id": diagram_id,
            "expectedUpdatedAt": latest["updatedAt"],
            "xmlContent": xml_with_cells(false)
        }),
    )?;
    store.execute(
        "canvas.pair.set",
        json!({ "diagramId": diagram_id, "noteId": note2_id }),
    )?;
    // Restoring cell_1 after switching paired note must NOT revive note1's old binding.
    let latest2 = store.execute("canvas.get", json!({ "id": diagram_id }))?;
    let _ = after_del;
    store.execute(
        "canvas.update",
        json!({
            "id": diagram_id,
            "expectedUpdatedAt": latest2["updatedAt"],
            "xmlContent": xml_with_cells(true)
        }),
    )?;
    assert_eq!(
        store.execute("canvas.elementBinding.list", json!({ "diagramId": diagram_id }))?,
        json!([])
    );
    Ok(())
}

#[test]
fn legacy_v7_db_without_deleted_at_column_migrates_seamlessly() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let db_path = temp.path().join("legacy_v7.sqlite");
    {
        let _store = AexusStore::open(&db_path)?;
    }
    {
        let raw = Connection::open(&db_path)?;
        raw.execute_batch("ALTER TABLE pad_element_bindings DROP COLUMN deleted_at;")?;
    }
    let mut store = AexusStore::open(&db_path)?;
    assert_eq!(store.execute("canvas.elementBinding.list", json!({}))?, json!([]));
    Ok(())
}
