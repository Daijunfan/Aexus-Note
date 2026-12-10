//! The public canvas CLI indexes XML without editing ordinary Note bodies.
//! Workspace saves use the Studio edge synchronizer, independent of JSON flags.
use aexus_note_core::{AexusStore, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use uuid::Uuid;

fn notes(store: &mut AexusStore) -> Result<(Value, Value)> {
    let first = store.execute("note.create", json!({"text":"Alpha\nFirst body"}))?;
    let second = store.execute("note.create", json!({"text":"Beta\nSecond body"}))?;
    Ok((first, second))
}

fn drawio(source: &Value, target: &Value) -> String {
    let left = source["id"].as_str().unwrap();
    let right = target["id"].as_str().unwrap();
    format!(r#"<mxfile host="AexusNotes" version="32.7.4" type="device">
  <diagram id="page-1" name="Flow">
    <mxGraphModel grid="1" gridSize="10">
      <root>
        <mxCell id="0"/>
        <mxCell id="1" parent="0"/>
        <mxCell id="n1" parent="1" vertex="1" value="Left" aexusNoteId="{left}">
          <mxGeometry x="40" y="60" width="160" height="60" as="geometry"/>
        </mxCell>
        <mxCell id="n2" parent="1" vertex="1" value="Right" aexusNoteId="{right}">
          <mxGeometry x="320" y="60" width="160" height="60" as="geometry"/>
        </mxCell>
        <mxCell id="e1" parent="1" edge="1" source="n1" target="n2" value="Next">
          <mxGeometry relative="1" as="geometry"/>
        </mxCell>
      </root>
    </mxGraphModel>
  </diagram>
</mxfile>"#)
}

fn assert_bindings(diagram: &Value, source: &Value, target: &Value) {
    let bindings = diagram["bindings"].as_array().unwrap();
    assert_eq!(bindings.len(), 2);
    for (cell, label, note) in [("n1", "Left", source), ("n2", "Right", target)] {
        let row = bindings.iter().find(|row| row["cellId"] == cell).unwrap();
        assert_eq!(row["diagramId"], diagram["id"]);
        assert_eq!(row["pageId"], "page-1");
        assert_eq!(row["pageName"], "Flow");
        assert_eq!(row["cellLabel"], label);
        assert_eq!(row["noteId"], note["id"]);
    }
    assert_eq!(diagram["directedEdges"], json!([{
        "sourceNoteId":source["id"], "targetNoteId":target["id"], "label":"Next",
    }]));
}

fn assert_cli_notes_unchanged(store: &mut AexusStore, first: &Value, second: &Value) -> Result<()> {
    for original in [first, second] {
        let saved = store.execute("note.get", json!({"id":original["id"]}))?;
        assert_eq!(&saved, original);
    }
    assert_eq!(store.execute("note.link.list", json!({}))?, json!([]));
    Ok(())
}

fn assert_counts(diagram: &Value, nodes: i64, edges: i64, pages: i64) {
    assert_eq!(diagram["nodeCount"], nodes);
    assert_eq!(diagram["edgeCount"], edges);
    assert_eq!(diagram["pageCount"], pages);
}

#[test]
fn cli_import_and_explicit_rebinding_leave_both_notes_unchanged() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open_cli(temp.path().join("import.sqlite"))?;
    let (first, second) = notes(&mut store)?;
    let missing = Uuid::new_v4().to_string();
    let created = store.execute("canvas.create", json!({
        "title":"  Flow  ", "folderId":missing, "xmlContent":drawio(&first, &second),
    }))?;
    assert_eq!(created["title"], "Flow");
    assert_eq!(created.get("folderId"), Some(&Value::Null));
    assert_eq!(created["autoBindNewNodes"], false);
    assert_eq!(created["syncEdgesToNoteLinks"], true);
    assert_bindings(&created, &first, &second);
    assert_counts(&created, 2, 1, 1);
    assert_cli_notes_unchanged(&mut store, &first, &second)?;

    let reversed = store.execute("canvas.update", json!({
        "id":created["id"], "expectedUpdatedAt":created["updatedAt"],
        "xmlContent":drawio(&second, &first), "indexBindings":true, "folderId":missing,
    }))?;
    assert_eq!(reversed.get("folderId"), Some(&Value::Null));
    assert_eq!(reversed["autoBindNewNodes"], false);
    assert_eq!(reversed["syncEdgesToNoteLinks"], true);
    assert_bindings(&reversed, &second, &first);
    assert_cli_notes_unchanged(&mut store, &first, &second)
}

#[test]
fn cli_metadata_preserves_cached_rows_but_identical_explicit_xml_reindexes() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open_cli(temp.path().join("cache.sqlite"))?;
    let (first, second) = notes(&mut store)?;
    let xml = drawio(&first, &second);
    let created = store.execute("canvas.create", json!({"title":"Flow", "xmlContent":xml}))?;
    let id = created["id"].as_str().unwrap();
    // Model an imported library with pre-existing caches. Distinct timestamps
    // detect row replacement without sleeping or relying on clock precision.
    let db = Connection::open(store.path())?;
    assert_eq!(db.execute(
        "UPDATE drawio_node_bindings SET updated_at=1 WHERE diagram_id=?1", [id],
    )?, 2);
    assert_eq!(db.execute(
        "UPDATE drawio_diagrams SET node_count=7,edge_count=4,page_count=3 WHERE id=?1", [id],
    )?, 1);
    drop(db);

    let metadata = store.execute("canvas.update", json!({
        "id":id, "expectedUpdatedAt":created["updatedAt"], "title":"Renamed",
        "isPinned":true, "indexBindings":false,
    }))?;
    assert_eq!(metadata["title"], "Renamed");
    assert_eq!(metadata["isPinned"], true);
    let identical_dsl = store.execute("canvas.update", json!({
        "id":id, "expectedUpdatedAt":metadata["updatedAt"],
        "xmlContent":xml, "indexBindings":false,
    }))?;
    for diagram in [&metadata, &identical_dsl] {
        assert_eq!(diagram["xmlContent"], xml);
        assert_bindings(diagram, &first, &second);
        assert_counts(diagram, 7, 4, 3);
        for row in diagram["bindings"].as_array().unwrap() {
            assert_eq!(row["updatedAt"], json!(1.0));
        }
    }

    let explicit = store.execute("canvas.update", json!({
        "id":id, "expectedUpdatedAt":identical_dsl["updatedAt"],
        "xmlContent":xml, "indexBindings":true,
    }))?;
    assert_bindings(&explicit, &first, &second);
    assert_counts(&explicit, 2, 1, 1);
    for row in explicit["bindings"].as_array().unwrap() {
        assert!(row["updatedAt"].as_f64().unwrap() > 1.0);
    }
    assert_cli_notes_unchanged(&mut store, &first, &second)
}

#[test]
fn workspace_ignores_cli_index_flag_and_synchronizes_edge_changes() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("studio.sqlite"))?;
    let (first, second) = notes(&mut store)?;
    let created = store.execute("canvas.create", json!({
        "title":"Flow", "xmlContent":drawio(&first, &second), "indexBindings":false,
    }))?;
    assert_bindings(&created, &first, &second);
    assert_eq!(created["syncEdgesToNoteLinks"], true);
    let linked = store.execute("note.get", json!({"id":first["id"]}))?;
    assert_eq!(linked["plainText"], "Alpha\nFirst body\n→ Beta");
    assert_eq!(linked["outgoingLinks"][0]["targetNoteId"], second["id"]);

    let reversed = store.execute("canvas.update", json!({
        "id":created["id"], "expectedUpdatedAt":created["updatedAt"],
        "xmlContent":drawio(&second, &first), "indexBindings":false,
    }))?;
    assert_bindings(&reversed, &second, &first);
    let left = store.execute("note.get", json!({"id":first["id"]}))?;
    let right = store.execute("note.get", json!({"id":second["id"]}))?;
    assert_eq!(left["document"], first["document"]);
    assert_eq!(left["outgoingLinks"], json!([]));
    assert_eq!(right["plainText"], "Beta\nSecond body\n→ Alpha");
    assert_eq!(right["outgoingLinks"][0]["targetNoteId"], first["id"]);
    Ok(())
}
