//! The public canvas CLI indexes XML without editing ordinary Note bodies.
//! Workspace saves preserve legacy XML without auto-binding nodes or syncing edges to Notes.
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
fn workspace_pad_creates_notes_only_when_requested() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("pad.sqlite"))?;
    let blank = store.execute("canvas.create", json!({}))?;
    assert_eq!(blank["autoBindNewNodes"], false);
    let template = store.execute("canvas.template.create", json!({"name":"scientificPipeline"}))?;
    assert_eq!(template["autoBindNewNodes"], false);
    assert_eq!(template["createdNoteIds"], json!([]));
    assert_eq!(template["bindings"], json!([]));
    assert_eq!(store.execute("note.list", json!({}))?, json!([]));

    let (first, _) = notes(&mut store)?;
    let outline = store.execute("note.compileToCanvas", json!({"id":first["id"]}))?;
    assert_eq!(outline["autoBindNewNodes"], false);
    assert_eq!(outline["bindings"][0]["noteId"], first["id"]);

    let opted_in = store.execute("canvas.create", json!({
        "autoBindNewNodes":true, "syncEdgesToNoteLinks":true,
    }))?;
    assert_eq!(opted_in["autoBindNewNodes"], false);
    assert_eq!(opted_in["syncEdgesToNoteLinks"], false);
    let cells = store.execute("canvas.cells.list", json!({"diagramId":template["id"]}))?;
    let cell = cells.as_array().unwrap().first().expect("template has a bindable cell");
    let binding = json!({"diagramId":template["id"],"pageId":cell["pageId"],
        "cellId":cell["cellId"],"noteId":first["id"]});
    for op in ["canvas.binding.set", "canvas.binding.create", "canvas.binding.update"] {
        let err = store.execute(op, binding.clone()).unwrap_err();
        assert!(err.to_string().starts_with("PAD_WHOLE_NOTE_BINDING_FORBIDDEN:"), "{err}");
    }
    assert_eq!(store.execute("canvas.binding.list", json!({"diagramId":template["id"]}))?, json!([]));
    let linked = store.execute("canvas.template.create", json!({"name":"scientificPipeline","createLinkedNotes":true}))?;
    assert!(!linked["createdNoteIds"].as_array().unwrap().is_empty());
    assert_eq!(linked["autoBindNewNodes"], false);
    Ok(())
}

#[test]
fn workspace_indexes_legacy_edges_without_synchronizing_note_links() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("studio.sqlite"))?;
    let (first, second) = notes(&mut store)?;
    let created = store.execute("canvas.create", json!({
        "title":"Flow", "xmlContent":drawio(&first, &second), "indexBindings":false,
    }))?;
    assert_bindings(&created, &first, &second);
    assert_eq!(created["autoBindNewNodes"], false);
    assert_eq!(created["syncEdgesToNoteLinks"], false);
    assert_cli_notes_unchanged(&mut store, &first, &second)?;

    let reversed = store.execute("canvas.update", json!({
        "id":created["id"], "expectedUpdatedAt":created["updatedAt"],
        "xmlContent":drawio(&second, &first), "indexBindings":false,
        "autoBindNewNodes":true, "syncEdgesToNoteLinks":true,
    }))?;
    assert_bindings(&reversed, &second, &first);
    assert_eq!(reversed["autoBindNewNodes"], false);
    assert_eq!(reversed["syncEdgesToNoteLinks"], false);
    assert_cli_notes_unchanged(&mut store, &first, &second)
}

#[test]
fn nested_workspace_cards_reopen_with_links_and_local_geometry() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let path = temp.path().join("nested.sqlite");
    let mut store = AexusStore::open(&path)?;
    let parent = store.execute("canvas.create", json!({"title":"Stored diagram"}))?;
    let id = parent["id"].clone();
    let first = store.execute("canvas.create", json!({"title":"Detail","parentDiagramId":id}))?;
    let second = store.execute("canvas.create", json!({
        "title":"Sequence","parentDiagramId":id,"padKind":"code","diagramType":"sequence"
    }))?;
    let xml = drawio(&first, &second)
        .replace("aexusNoteId=", "aexusLinkTarget=")
        .replace(r#"id="n1" parent="1""#, r#"id="n1" parent="1" style="rounded=1;container=1;fontStyle=1;""#)
        .replace(r#"width="160" height="60""#, r#"width="420" height="220""#)
        .replace(r#"id="n2" parent="1""#, r#"id="n2" parent="n1""#)
        .replace(r#"x="320" y="60" width="420" height="220""#, r#"x="31" y="48" width="160" height="60""#);
    let created = store.execute("canvas.update", json!({
        "id":id, "expectedUpdatedAt":parent["updatedAt"], "xmlContent":xml
    }))?;
    assert_eq!(created["bindings"], json!([]));
    let source = store.execute("canvas.export", json!({"id":id,"format":"dsl"}))?;
    let code = source["content"].as_str().unwrap();
    assert!(code.contains("node n1 "));
    assert!(code.contains(r#"title: "Stored diagram""#));
    let changed = aexus_note_canvas::execute("canvas.dsl.compile", json!({
        "existingXml": xml, "source":code.replace("x:31,", "x:59,")
    })).unwrap();
    let saved = store.execute("canvas.update", json!({
        "id":id, "expectedUpdatedAt":created["updatedAt"], "xmlContent":changed["xml"],
        "bindings":[], "directedEdges":[],
    }))?;
    drop(store);

    let mut reopened = AexusStore::open(&path)?;
    let result = reopened.execute("canvas.get", json!({"id":id}))?;
    assert_eq!(result["xmlContent"],saved["xmlContent"]);
    assert_eq!(result["bindings"],json!([]));
    assert_eq!(result["directedEdges"],json!([]));
    assert_counts(&result, 2, 1, 1);
    let doc = aexus_note_canvas::execute("canvas.xml.decode", json!({"xml":result["xmlContent"]})).unwrap();
    assert_eq!(doc["nodes"][1]["parentId"],"n1");
    assert_eq!(doc["nodes"][1]["frame"]["x"],59.0);
    assert_eq!(doc["nodes"][1]["frame"]["y"],48.0);
    let cells = reopened.execute("canvas.cells.list", json!({"diagramId":id}))?;
    for (cell_id, target) in [("n1", &first), ("n2", &second)] {
        let cell = cells.as_array().unwrap().iter().find(|c| c["cellId"] == cell_id).unwrap();
        assert_eq!(cell["subDiagramId"], target["id"]);
        assert_eq!(cell["subDiagramKind"], target["padKind"]);
        assert_eq!(cell["subDiagramTitle"], target["title"]);
    }
    assert_eq!(reopened.execute("note.list", json!({}))?, json!([]));
    Ok(())
}

#[test]
fn nested_private_binding_hides_stale_snapshot_preview_and_title() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut store = AexusStore::open(temp.path().join("private-pad.sqlite"))?;
    let (first, second) = notes(&mut store)?;
    let xml = drawio(&first, &second).replace(r#"id="n2" parent="1""#, r#"id="n2" parent="n1""#);
    let password = Uuid::new_v4().to_string();
    store.execute("security.setPassword", json!({"password":password}))?;
    store.execute("note.lock",json!({"id":first["id"],"password":password}))?;
    let created = store.execute("canvas.create", json!({
        "xmlContent":xml, "syncEdgesToNoteLinks":false, "bindings":[], "directedEdges":[],
        "svgPreview":"<svg><text>Left</text></svg>"
    }))?;
    assert!(created["svgPreview"].is_null());
    assert!(!created["xmlContent"].as_str().unwrap().contains("Left"));
    assert_eq!(created["bindings"].as_array().unwrap().len(), 2);
    let dsl = store.execute("canvas.export", json!({"id":created["id"],"format":"dsl"}))?;
    let code = dsl["content"].as_str().unwrap();
    assert!(code.contains("Locked Note") && code.contains("Right") && !code.contains("Left"));
    Ok(())
}
