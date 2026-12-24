use aexus_note_core::{operation_changes_projection, AexusStore, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};

fn xml(target: &str) -> String {
    format!(
        r#"<mxfile>
    <diagram id="page-1" name="Overview"><mxGraphModel><root>
      <mxCell id="0"/><mxCell id="1" parent="0"/>
      <UserObject id="same" label="API" aexusLinkTarget="{target}"><mxCell vertex="1" parent="1"/></UserObject>
      <mxCell id="other" vertex="1" parent="1" value="DB" link="AEXUS-LINK:{target}"/>
    </root></mxGraphModel></diagram>
    <diagram id="page-2" name="Detail"><mxGraphModel><root>
      <mxCell id="0"/><mxCell id="1" parent="0"/>
      <object id="same" label="Cache"><mxCell vertex="1" parent="1" aexusLinkTarget="{target}"/></object>
    </root></mxGraphModel></diagram></mxfile>"#
    )
}

#[test]
fn operations_and_workspace_policy() -> Result<()> {
    for op in [
        "topology.bindingsByNote",
        "canvas.pair.getByNote",
        "note.elements.list",
        "canvas.cells.list",
        "canvas.elementBinding.list",
    ] {
        assert!(!operation_changes_projection(op), "{op}");
    }
    for op in [
        "canvas.pair.set",
        "canvas.elementBinding.set",
        "canvas.elementBinding.delete",
        "tree.insertSubpageLink",
    ] {
        assert!(operation_changes_projection(op), "{op}");
    }
    let mut db = AexusStore::open(":memory:")?;
    let pad = db.execute(
        "canvas.create",
        json!({"autoBindNewNodes":true,"syncEdgesToNoteLinks":true}),
    )?;
    assert_eq!(pad["autoBindNewNodes"], false);
    let updated = db.execute(
        "canvas.update",
        json!({"id":pad["id"],"autoBindNewNodes":true,"syncEdgesToNoteLinks":true}),
    )?;
    assert_eq!(updated["autoBindNewNodes"], false);
    assert_eq!(updated["syncEdgesToNoteLinks"], false);
    for suffix in ["create", "set", "update"] {
        let e = db
            .execute(&format!("canvas.binding.{suffix}"), json!({}))
            .unwrap_err();
        assert!(e.to_string().starts_with("PAD_WHOLE_NOTE_BINDING_FORBIDDEN:"));
    }
    Ok(())
}

#[test]
fn legacy_cli_can_still_set_and_remove_a_whole_note_binding() -> Result<()> {
    let mut db = AexusStore::open_cli(":memory:")?;
    let note = db.execute("note.create", json!({"text":"Source\nBody"}))?;
    let pad = db.execute("canvas.create", json!({"xmlContent":xml("child")}))?;
    let cell = json!({"diagramId":pad["id"],"pageId":"page-1","cellId":"other","noteId":note["id"]});
    let saved = db.execute("canvas.binding.set", cell.clone())?;
    assert_eq!(saved["noteId"], note["id"]);
    assert_eq!(db.execute("canvas.binding.delete", cell)?["deleted"], true);
    assert_eq!(db.execute("canvas.binding.list", json!({}))?, json!([]));
    assert_eq!(
        db.execute("note.get", json!({"id":note["id"]}))?["document"],
        note["document"]
    );
    Ok(())
}

#[test]
fn pairing_conflicts_compare_and_swap_and_atomic_clear() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let note = db.execute("note.create", json!({"text":"Research\nFindings"}))?;
    let other = db.execute("note.create", json!({"text":"Other"}))?;
    let pad = db.execute("canvas.create", json!({"title":"Lab"}))?;
    let second = db.execute("canvas.create", json!({}))?;
    let code = db.execute(
        "canvas.create",
        json!({"parentDiagramId":pad["id"],"padKind":"code"}),
    )?;
    let note_id = note["id"].as_str().unwrap().to_lowercase();
    let pair = db.execute(
        "canvas.pair.set",
        json!({"diagramId":pad["id"],"noteId":note_id,"expectedUpdatedAt":pad["updatedAt"]}),
    )?;
    assert_eq!(pair["diagram"]["pairedNoteTitle"], "Research");
    assert_eq!(pair["diagram"]["pairedNoteId"], note["id"]);
    let reverse = db.execute("canvas.pair.getByNote", json!({"noteId":note_id}))?;
    assert_eq!(reverse["id"], pad["id"]);
    assert_eq!(reverse["subDiagramCount"], 1);
    for (owner, error) in [
        (&second, "PAD_NOTE_PAIR_CONFLICT: Lab"),
        (&code, "CODE_DIAGRAM_CANNOT_PAIR"),
    ] {
        assert_eq!(
            db.execute(
                "canvas.pair.set",
                json!({"diagramId":owner["id"],"noteId":note_id})
            )
            .unwrap_err()
            .to_string(),
            error
        );
    }
    assert!(db
        .execute("canvas.update", json!({"id":pad["id"],"padKind":"code"}))
        .is_err());
    let mut link =
        json!({"diagramId":pad["id"],"noteId":other["id"],"cellId":"n","elementId":"p","elementKind":"text"});
    assert_eq!(
        db.execute("canvas.elementBinding.set", link.clone())
            .unwrap_err()
            .to_string(),
        "PAD_NOT_PAIRED_WITH_NOTE"
    );
    link["noteId"] = note["id"].clone();
    for invalid in [
        json!({"subDiagramId":"missing"}),
        json!({"elementKind":"audio"}),
        json!({"elementId":" "}),
    ] {
        let mut bad = link.clone();
        bad.as_object_mut()
            .unwrap()
            .extend(invalid.as_object().unwrap().clone());
        assert!(db.execute("canvas.elementBinding.set", bad).is_err());
    }
    db.execute("canvas.elementBinding.set", link)?;
    assert!(db.execute("canvas.pair.set",json!({"diagramId":pad["id"],"noteId":null,"expectedUpdatedAt":pad["updatedAt"],"clearBindings":true})).is_err());
    for target in [Value::Null, other["id"].clone()] {
        assert_eq!(
            db.execute("canvas.pair.set", json!({"diagramId":pad["id"],"noteId":target}))
                .unwrap_err()
                .to_string(),
            "PAD_PAIR_HAS_BINDINGS:1"
        );
    }
    assert_eq!(
        db.execute(
            "canvas.pair.set",
            json!({"diagramId":pad["id"],"noteId":note_id,"clearBindings":true})
        )?["clearedBindingsCount"],
        0
    );
    let changed = db.execute(
        "canvas.pair.set",
        json!({"diagramId":pad["id"],"noteId":other["id"],"clearBindings":true}),
    )?;
    assert_eq!(changed["clearedBindingsCount"], 1);
    assert_eq!(db.execute("canvas.elementBinding.list", json!({}))?, json!([]));
    assert!(db
        .execute("canvas.pair.getByNote", json!({"noteId":note_id}))?
        .is_null());
    let unpaired = db.execute("canvas.pair.set", json!({"diagramId":pad["id"],"noteId":null}))?;
    assert!(unpaired["diagram"]["pairedNoteId"].is_null());
    Ok(())
}

#[test]
fn text_image_cells_live_existence_and_multi_page_pruning() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let mut db = AexusStore::open(temp.path().join("links.sqlite"))?;
    let text = "测".repeat(150);
    let note=db.execute("note.create",json!({"document":{"schemaVersion":1,"segments":[
        {"richText":{"id":"r","paragraphs":[{"id":"p","style":"heading","runs":[{"text":format!(" {text} ")}]},
            {"id":"empty","runs":[{"text":" "}]}]}},
        {"attachment":{"id":"img","attachmentId":"asset"}}
    ]}}))?;
    let sql = Connection::open(db.path())?;
    sql.execute(
        "INSERT INTO attachments(id,note_id,kind,filename,mime_type,byte_size,relative_path,created_at)
        VALUES('asset',?1,'image','graph.png','image/png',22,'graph.png',0)",
        [note["id"].as_str()],
    )?;
    let elements = db.execute("note.elements.list", json!({"noteId":note["id"]}))?;
    assert_eq!(elements.as_array().unwrap().len(), 2);
    assert_eq!(elements[0]["label"], "测".repeat(64));
    assert_eq!(elements[0]["preview"], "测".repeat(120));
    assert_eq!(elements[0]["style"], "heading");
    assert_eq!(
        elements[1],
        json!({"elementKind":"image","elementId":"img","attachmentId":"asset","label":"graph.png","mimeType":"image/png","preview":"image/png"})
    );
    let sub = db.execute(
        "canvas.create",
        json!({"padKind":"code","diagramType":"sequence","title":"Request"}),
    )?;
    let source = xml(sub["id"].as_str().unwrap());
    let pad = db.execute("canvas.create", json!({"xmlContent":source}))?;
    let query = json!({"diagramId":pad["id"]});
    db.execute(
        "canvas.pair.set",
        json!({"diagramId":pad["id"],"noteId":note["id"]}),
    )?;
    let mut binding = json!({"diagramId":pad["id"],"cellId":"same","cellLabel":"API","noteId":note["id"],
        "elementKind":"text","elementId":"p","elementLabel":"Section","subDiagramId":sub["id"]});
    let saved = db.execute("canvas.elementBinding.set", binding.clone())?;
    assert_eq!(saved["elementExists"], true);
    assert_eq!(saved["subDiagramType"], "sequence");
    binding["elementLabel"] = json!("Updated");
    let revised = db.execute("canvas.elementBinding.set", binding.clone())?;
    assert_eq!(saved["id"], revised["id"]);
    assert!(saved["updatedAt"].as_f64() < revised["updatedAt"].as_f64());
    binding["pageId"] = json!("page-2");
    binding["elementId"] = json!("img");
    binding["elementKind"] = json!("image");
    let image = db.execute("canvas.elementBinding.set", binding.clone())?;
    assert_eq!(image["elementExists"], true);
    let cells = db.execute("canvas.cells.list", query.clone())?;
    assert_eq!(cells.as_array().unwrap().len(), 3);
    for cell in cells.as_array().unwrap() {
        assert_eq!(cell["subDiagramTitle"], "Request");
        assert_eq!(cell["subDiagramKind"], "code");
    }
    assert_eq!(cells[0]["boundElementLabel"], "Updated");
    assert_eq!(cells[2]["boundElementKind"], "image");
    db.execute("note.update", json!({"id":note["id"],"text":"Replaced"}))?;
    let missing = db.execute(
        "canvas.elementBinding.list",
        json!({"noteId":note["id"],"elementId":"p"}),
    )?;
    assert_eq!(missing.as_array().unwrap().len(), 1);
    assert_eq!(missing[0]["elementExists"], false);
    db.execute(
        "canvas.update",
        json!({"id":pad["id"],"xmlContent":source.replacen("id=\"same\"","id=\"changed\"",1)}),
    )?;
    let remaining = db.execute("canvas.elementBinding.list", query)?;
    assert_eq!(remaining.as_array().unwrap().len(), 1);
    assert_eq!(remaining[0]["id"], image["id"]);
    assert_eq!(
        db.execute("canvas.elementBinding.delete", binding.clone())?["deleted"],
        true
    );
    let saved = db.execute("canvas.elementBinding.set", binding)?;
    assert_eq!(
        db.execute("canvas.elementBinding.delete", json!({"id":saved["id"]}))?["deleted"],
        true
    );
    Ok(())
}

#[test]
fn map_reverse_lookup_and_pad_privacy_follow_note_state() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let a = db.execute("note.create", json!({"text":"Private\nSecret excerpt"}))?;
    let b = db.execute("note.create", json!({"text":"Public"}))?;
    let id = a["id"].as_str().unwrap();
    let query = json!({"noteId":id.to_lowercase()});
    db.execute(
        "topology.create",
        json!({"title":"Graph","nodes":[
            {"id":"a","title":"Alpha","noteBinding":{"kind":"linkedNote","noteId":id.to_lowercase()}},
            {"id":"b","title":"Beta","noteBinding":{"kind":"note","noteId":b["id"]}}
        ]}),
    )?;
    db.execute(
        "topology.create",
        json!({"title":"Mind","mapKind":"mindmap","mindmap":{
            "root":{"id":"root","title":"Root","extras":{"noteBinding":{"kind":"note","noteId":b["id"]}}},
            "floating":[{"id":"float","children":[{"id":"leaf","title":"Leaf",
                "extras":{"noteBinding":{"kind":"linkedNote","noteId":id}}}]}]
        }}),
    )?;
    let all = db.execute("topology.bindingsByNote", json!({}))?;
    let refs = db.execute("topology.bindingsByNote", query.clone())?;
    assert_eq!(all["byNoteId"][id], refs);
    assert_eq!(refs.as_array().unwrap().len(), 2);
    assert_eq!(
        all["byNoteId"][b["id"].as_str().unwrap()]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    assert!(refs
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["mapKind"] == "mindmap" && r["nodeId"] == "leaf" && r["nodeLabel"] == "Leaf"));
    let pad = db.execute("canvas.create", json!({"xmlContent":xml("child")}))?;
    db.execute("canvas.pair.set", json!({"diagramId":pad["id"],"noteId":id}))?;
    let binding = json!({"diagramId":pad["id"],"noteId":id,"cellId":"same",
        "elementKind":"text","elementId":a["document"]["segments"][0]["richText"]["paragraphs"][1]["id"],
        "elementLabel":"Secret excerpt"});
    db.execute("canvas.elementBinding.set", binding.clone())?;
    let credentials = json!({"id":id,"password":"test-password"});
    db.execute("security.setPassword", json!({"password":"test-password"}))?;
    db.execute("note.lock", credentials.clone())?;
    let locked = db.execute("topology.bindingsByNote", json!({}))?;
    assert_eq!(locked["byNoteId"][id].as_array().unwrap().len(), 2);
    assert!(locked["byNoteId"][id]
        .as_array()
        .unwrap()
        .iter()
        .all(|r| r["nodeLabel"] == "Locked Note"));
    assert_eq!(
        db.execute("canvas.list", json!({}))?[0]["pairedNoteTitle"],
        "Locked Note"
    );
    assert_eq!(
        db.execute("canvas.get", json!({"id":pad["id"]}))?["pairedNoteTitle"],
        "Locked Note"
    );
    assert_eq!(db.execute("note.elements.list", query.clone())?, json!([]));
    let bindings = db.execute("canvas.elementBinding.list", query.clone())?;
    assert_eq!(bindings[0]["noteLocked"], true);
    assert_eq!(bindings[0]["elementExists"], true);
    assert_eq!(bindings[0]["elementLabel"], "Locked Note");
    assert_eq!(
        db.execute("canvas.pair.getByNote", query.clone())?["pairedNoteTitle"],
        "Locked Note"
    );
    assert_eq!(
        db.execute("canvas.cells.list", json!({"diagramId":pad["id"]}))?[0]["boundElementLabel"],
        "Locked Note"
    );
    db.execute(
        "tree.create",
        json!({"kind":"notion","title":"New child","parentNoteId":id}),
    )?;
    let unlocked = db.execute("note.unlock", credentials)?;
    let visible = db.execute("note.elements.list", query.clone())?;
    assert_eq!(visible.as_array().unwrap().len(), 2);
    assert_eq!(visible[1]["label"], "Secret excerpt");
    let links = db.execute("canvas.elementBinding.list", query.clone())?;
    assert_eq!(links[0]["noteLocked"], false);
    assert_eq!(links[0]["elementExists"], true);
    assert_eq!(links[0]["elementLabel"], "Secret excerpt");
    assert_eq!(
        db.execute("canvas.get", json!({"id":pad["id"]}))?["pairedNoteTitle"],
        "Private"
    );
    let mut doc = unlocked["document"].clone();
    doc["segments"][0]["richText"]["paragraphs"][0]["runs"][0]["text"] = json!("Changed title");
    doc["segments"][0]["richText"]["paragraphs"][1]["runs"][0]["text"] = json!("Edited in session");
    db.execute("note.update", json!({"id":id,"document":doc}))?;
    let saved = db.execute("canvas.elementBinding.set", binding)?;
    assert_eq!(saved["elementLabel"], "Edited in session");
    assert_eq!(saved["noteLocked"], false);
    assert_eq!(saved["elementExists"], true);
    assert_eq!(
        db.execute("canvas.cells.list", json!({"diagramId":pad["id"]}))?[0]["boundElementLabel"],
        "Edited in session"
    );
    assert_eq!(
        db.execute("canvas.get", json!({"id":pad["id"]}))?["pairedNoteTitle"],
        "Changed title"
    );
    assert_eq!(
        db.execute("canvas.list", json!({}))?[0]["pairedNoteTitle"],
        "Changed title"
    );
    assert_eq!(
        db.execute("canvas.pair.getByNote", query.clone())?["pairedNoteTitle"],
        "Changed title"
    );
    doc["segments"][0]["richText"]["paragraphs"]
        .as_array_mut()
        .unwrap()
        .pop();
    db.execute("note.update", json!({"id":id,"document":doc}))?;
    let missing = db.execute("canvas.elementBinding.list", query.clone())?;
    assert_eq!(missing[0]["noteLocked"], false);
    assert_eq!(missing[0]["elementExists"], false);
    db.execute("note.close", json!({"id":id}))?;
    let hidden = db.execute("canvas.elementBinding.list", query.clone())?;
    assert_eq!(hidden[0]["noteLocked"], true);
    assert_eq!(hidden[0]["elementExists"], true);
    assert_eq!(hidden[0]["elementLabel"], "Locked Note");
    assert_eq!(
        db.execute("canvas.get", json!({"id":pad["id"]}))?["pairedNoteTitle"],
        "Locked Note"
    );
    db.execute("note.delete", json!({"id":id}))?;
    assert_eq!(db.execute("topology.bindingsByNote", query.clone())?, json!([]));
    assert!(db.execute("topology.bindingsByNote", json!({}))?["byNoteId"]
        .get(id)
        .is_none());
    assert!(db.execute("canvas.pair.getByNote", query.clone())?.is_null());
    assert!(db.execute("canvas.list", json!({}))?[0]["pairedNoteTitle"].is_null());
    assert_eq!(db.execute("note.elements.list", query)?, json!([]));
    Ok(())
}

#[test]
fn child_links_are_editable_idempotent_and_optional() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let parent = db.execute("note.create", json!({"text":"Parent\nKeep this"}))?;
    let get = json!({"id":parent["id"]});
    let child = db.execute(
        "tree.create",
        json!({"kind":"notes","title":"Child","parent":{"kind":"notes","id":parent["id"]}}),
    )?;
    let note = db.execute("note.get", get.clone())?;
    assert!(note["updatedAt"].as_f64() > parent["updatedAt"].as_f64());
    let paragraphs = &note["document"]["segments"][0]["richText"]["paragraphs"];
    assert_eq!(paragraphs[1]["style"], "body");
    assert_eq!(paragraphs[1]["runs"][0]["subpageKind"], "notes");
    assert_eq!(paragraphs[1]["runs"][0]["link"]["note"]["noteId"], child["id"]);
    assert_eq!(note["outgoingLinks"][0]["targetNoteId"], child["id"]);
    assert_eq!(note["plainText"], "Parent\nChild\nKeep this");
    let page = db.execute(
        "tree.create",
        json!({"kind":"notion","title":"Slides","parentNoteId":parent["id"]}),
    )?;
    let mut doc = db.execute("note.get", get.clone())?["document"].take();
    let paragraphs = doc["segments"][0]["richText"]["paragraphs"]
        .as_array_mut()
        .unwrap();
    let run = &paragraphs[1]["runs"][0];
    assert_eq!(run["subpageKind"], "notion");
    assert_eq!(
        run["link"]["url"]["_0"],
        format!("aexus://page/{}", page["id"].as_str().unwrap())
    );
    paragraphs.swap(1, 3);
    db.execute("note.update", json!({"id":parent["id"],"document":doc}))?;
    let request = json!({"parentNoteId":parent["id"],"childKind":"page","childId":page["id"]});
    assert_eq!(
        db.execute("tree.insertSubpageLink", request.clone())?["inserted"],
        false
    );
    assert_eq!(db.execute("note.get", get.clone())?["document"], doc);
    doc["segments"][0]["richText"]["paragraphs"]
        .as_array_mut()
        .unwrap()
        .pop();
    db.execute("note.update", json!({"id":parent["id"],"document":doc}))?;
    assert_eq!(db.execute("tree.insertSubpageLink", request)?["inserted"], true);
    let before = db.execute("note.get", get.clone())?;
    db.execute(
        "tree.create",
        json!({"kind":"notes","parentNoteId":parent["id"],"insertSubpageLink":false}),
    )?;
    assert_eq!(db.execute("note.get", get)?["document"], before["document"]);
    Ok(())
}

#[test]
fn existing_v7_migrates_once_and_foreign_keys_hold() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let path = tmp.path().join("legacy.sqlite");
    let mut db = AexusStore::open(&path)?;
    let parent = db.execute("note.create", json!({"text":"Parent\nOriginal"}))?;
    let get = json!({"id":parent["id"]});
    db.execute(
        "tree.create",
        json!({"parentNoteId":parent["id"],"title":"Existing"}),
    )?;
    db.execute(
        "tree.create",
        json!({"parentNoteId":parent["id"],"kind":"page","title":"Missing","insertSubpageLink":false}),
    )?;
    let before = db.execute("note.get", get.clone())?;
    drop(db);
    let sql = Connection::open(&path)?;
    sql.execute_batch(
        "DROP TABLE pad_element_bindings;
        DROP INDEX idx_drawio_diagrams_paired_note_unique;
        ALTER TABLE drawio_diagrams DROP COLUMN paired_note_id;
        DELETE FROM metadata WHERE key='subpage_inline_links_migrated_v1';",
    )?;
    let mut db = AexusStore::open(&path)?;
    assert_eq!(
        sql.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))?,
        7
    );
    assert_eq!(
        db.execute("note.get", get.clone())?["plainText"],
        "Parent\nMissing\nExisting\nOriginal"
    );
    db.execute(
        "note.update",
        json!({"id":parent["id"],"document":before["document"]}),
    )?;
    let pad = db.execute("canvas.create", json!({}))?;
    db.execute(
        "canvas.pair.set",
        json!({"diagramId":pad["id"],"noteId":parent["id"]}),
    )?;
    db.execute("canvas.elementBinding.set",json!({"diagramId":pad["id"],"noteId":parent["id"],"cellId":"cell","elementKind":"text","elementId":"missing"}))?;
    let second = db.execute("canvas.create", json!({}))?;
    assert!(sql
        .execute(
            "UPDATE drawio_diagrams SET paired_note_id=?1 WHERE id=?2",
            params![parent["id"].as_str(), second["id"].as_str()]
        )
        .is_err());
    drop(db);
    let mut db = AexusStore::open(&path)?;
    assert_eq!(db.execute("note.get", get)?["document"], before["document"]);
    sql.execute_batch("PRAGMA foreign_keys=ON")?;
    sql.execute("DELETE FROM notes WHERE id=?1", [parent["id"].as_str()])?;
    assert_eq!(db.execute("canvas.elementBinding.list", json!({}))?, json!([]));
    assert!(db.execute("canvas.get", json!({"id":pad["id"]}))?["pairedNoteId"].is_null());
    Ok(())
}

#[test]
fn trash_hides_pair_until_restore_or_explicit_replacement() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let old = db.execute("note.create", json!({"text":"Original"}))?;
    let new = db.execute("note.create", json!({"text":"Replacement"}))?;
    let pad = db.execute("canvas.create", json!({}))?;
    let get = json!({"id":pad["id"]});
    let owner = json!({"id":old["id"]});
    let pair = json!({"diagramId":pad["id"],"noteId":old["id"]});
    db.execute("canvas.pair.set", pair.clone())?;
    db.execute(
        "canvas.elementBinding.set",
        json!({
            "diagramId":pad["id"],"noteId":old["id"],"cellId":"a","elementKind":"text",
            "elementId":old["document"]["segments"][0]["richText"]["paragraphs"][0]["id"]
        }),
    )?;
    db.execute("note.delete", owner.clone())?;
    let hidden = db.execute("canvas.get", get.clone())?;
    let list = db.execute("canvas.list", json!({}))?;
    for item in [&hidden, &list[0]] {
        assert_eq!(item.get("pairedNoteId"), Some(&Value::Null));
        assert_eq!(item.get("pairedNoteTitle"), Some(&Value::Null));
    }
    assert!(db
        .execute("canvas.pair.getByNote", json!({"noteId":old["id"]}))?
        .is_null());
    assert!(db.execute("canvas.pair.set", pair).is_err());
    assert!(db
        .execute("canvas.update", json!({"id":pad["id"],"padKind":"code"}))
        .is_err());
    db.execute("note.restore", owner.clone())?;
    let restored = db.execute("canvas.get", get.clone())?;
    assert_eq!(restored["pairedNoteId"], old["id"]);
    assert_eq!(restored["pairedNoteTitle"], "Original");
    assert_eq!(
        db.execute("canvas.elementBinding.list", json!({}))?[0]["elementExists"],
        true
    );
    db.execute("note.delete", owner.clone())?;
    let replaced = db.execute(
        "canvas.pair.set",
        json!({"diagramId":pad["id"],"noteId":new["id"]}),
    )?;
    assert_eq!(replaced["clearedBindingsCount"], 1);
    db.execute("note.restore", owner)?;
    assert_eq!(db.execute("canvas.get", get)?["pairedNoteId"], new["id"]);
    assert_eq!(db.execute("canvas.elementBinding.list", json!({}))?, json!([]));
    Ok(())
}

#[test]
fn tagged_union_visual_link_prevents_duplicate_inline_subpage() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let parent = db.execute("note.create", json!({"text":"Parent"}))?;
    let child = db.execute(
        "tree.create",
        json!({
            "parentNoteId":parent["id"],"kind":"page","title":"Plan","insertSubpageLink":false
        }),
    )?;
    let mut doc = parent["document"].clone();
    doc["segments"].as_array_mut().unwrap().push(json!({
        "visualLink":{"id":"old","targetKind":"page","targetId":child["id"],"title":"Plan"}
    }));
    db.execute("note.update", json!({"id":parent["id"],"document":doc}))?;
    let result = db.execute(
        "tree.insertSubpageLink",
        json!({
            "parentNoteId":parent["id"],"childKind":"page","childId":child["id"]
        }),
    )?;
    assert_eq!(result["inserted"], false);
    assert_eq!(
        db.execute("note.get", json!({"id":parent["id"]}))?["document"],
        doc
    );
    Ok(())
}

#[test]
fn encrypted_image_labels_stay_local_to_the_unlocked_session() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let path = temp.path().join("sessions.sqlite");
    let mut db = AexusStore::open(&path)?;
    let note = db.execute("note.create",json!({"document":{"schemaVersion":1,"segments":[
        {"richText":{"id":"r","paragraphs":[{"id":"p","runs":[{"text":"Private figures"}]}]}},
        {"attachment":{"id":"figure","attachmentId":"asset","filename":"Live figure.png","mimeType":"image/png"}}
    ]}}))?;
    let pad = db.execute("canvas.create", json!({"xmlContent":xml("child")}))?;
    let pair = json!({"diagramId":pad["id"],"noteId":note["id"]});
    let credentials = json!({"id":note["id"],"password":"test-password"});
    db.execute("security.setPassword", json!({"password":"test-password"}))?;
    db.execute("note.lock", credentials.clone())?;
    db.execute("note.unlock", credentials)?;
    let paired = db.execute("canvas.pair.set", pair.clone())?;
    assert_eq!(paired["diagram"]["pairedNoteTitle"], "Private figures");
    let saved = db.execute(
        "canvas.elementBinding.set",
        json!({
            "diagramId":pad["id"],"cellId":"same","noteId":note["id"],"elementKind":"image",
            "elementId":"figure","elementLabel":"Stale filename"
        }),
    )?;
    assert_eq!(saved["elementLabel"], "Live figure.png");
    assert_eq!(saved["elementExists"], true);
    assert_eq!(saved["noteLocked"], false);
    let mut peer = AexusStore::open(&path)?;
    assert_eq!(
        peer.execute("canvas.list", json!({}))?[0]["pairedNoteTitle"],
        "Locked Note"
    );
    let hidden = peer.execute("canvas.elementBinding.list", pair.clone())?;
    assert_eq!(hidden[0]["noteLocked"], true);
    assert_eq!(hidden[0]["elementLabel"], "Locked Note");
    assert_eq!(
        db.execute("canvas.cells.list", pair)?[0]["boundElementLabel"],
        "Live figure.png"
    );
    let sql = Connection::open(path)?;
    assert_eq!(
        sql.query_row("SELECT element_label FROM pad_element_bindings", [], |r| r
            .get::<_, String>(0))?,
        ""
    );
    Ok(())
}

const RAW_TITLE: &str = r"x_1 = e_1, \quad x_2 = e_2, \quad x_3 = e_3, \quad x_4 = e_4";
const DISPLAY_TITLE: &str = "x₁ = e₁, x₂ = e₂, x₃ = e₃, x₄ = e₄";

#[test]
fn subpage_labels_format_math_without_changing_the_child_or_plain_text() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let parent = db.execute("note.create", json!({"title":"Algebra"}))?;
    let chinese = "如果两个线性变换对每个基向量的作用都相同，那么这两个线性变换就相等。";
    for (title, expected) in [
        (RAW_TITLE, DISPLAY_TITLE),
        (chinese, chinese),
        ("复习题1.", "复习题1."),
        ("New Note", "New Note"),
        ("snake_case_identifier_v2", "snake_case_identifier_v2"),
        ("x_1_label", "x_1_label"),
        ("Budget is $10 and $20 total", "Budget is $10 and $20 total"),
        ("Budget $5–$10", "Budget $5–$10"),
        ("$10 and x_1", "$10 and x₁"),
        (r"$a_{ij} \in \mathbb{R}$", "aᵢⱼ ∈ ℝ"),
        (
            r"$$\alpha^2 \leq \frac{a}{b} \Rightarrow \sqrt{x}$$",
            "α² ≤ a/b ⇒ √x",
        ),
        (r"70711x_1 \to y^T70711", "x₁ → yᵀ"),
        (
            r"\mathbf{A}^T \, , \qquad \mathrm{B}^{-1}\!\text{test}",
            "Aᵀ, B⁻¹ test",
        ),
    ] {
        let child = db.execute(
            "tree.create",
            json!({
                "kind":"notes","parentNoteId":parent["id"],"title":title
            }),
        )?;
        assert_eq!(child["title"], title);
        let stored = db.execute("note.get", json!({"id":parent["id"]}))?;
        let run = &stored["document"]["segments"][0]["richText"]["paragraphs"][1]["runs"][0];
        assert_eq!(run["text"], expected, "{title}");
        assert_eq!(run["link"]["note"]["noteId"], child["id"]);
        assert_eq!(run["subpageKind"], "notes");
    }
    Ok(())
}

#[test]
fn math_label_migration_repairs_v1_once_without_rewriting_other_runs() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let path = tmp.path().join("v1.sqlite");
    let mut db = AexusStore::open(&path)?;
    let parent = db.execute("note.create", json!({"text":"Algebra\nx_1"}))?;
    let get = json!({"id":parent["id"]});
    db.execute(
        "tree.create",
        json!({"parentNoteId":parent["id"],"title":RAW_TITLE}),
    )?;
    db.execute(
        "tree.create",
        json!({"kind":"notion","parentNoteId":parent["id"],"title":"A^T"}),
    )?;
    let mut old = db.execute("note.get", get.clone())?["document"].take();
    let ps = &mut old["segments"][0]["richText"]["paragraphs"];
    ps[1]["runs"][0]["text"] = json!("A^T");
    ps[2]["runs"][0]["text"] = json!(RAW_TITLE);
    ps[2]["runs"][0]["isBold"] = json!(true);
    let before = db.execute("note.update", json!({"id":parent["id"],"document":old}))?;

    let plain = db.execute("note.create", json!({"title":"Other"}))?;
    db.execute(
        "tree.create",
        json!({"parentNoteId":plain["id"],"title":"复习题1."}),
    )?;
    let other = json!({"id":plain["id"]});
    let original = db.execute("note.get", other.clone())?;
    drop(db);

    let sql = Connection::open(&path)?;
    assert_eq!(
        sql.query_row(
            "SELECT count(*) FROM metadata WHERE key='subpage_inline_links_migrated_v1'",
            [],
            |row| row.get::<_, i64>(0)
        )?,
        1
    );
    let marker = "subpage_inline_links_math_format_v2";
    assert_eq!(sql.execute("DELETE FROM metadata WHERE key=?1", [marker])?, 1);
    let mut db = AexusStore::open(&path)?;
    let repaired = db.execute("note.get", get.clone())?;
    let mut expected = old.clone();
    expected["segments"][0]["richText"]["paragraphs"][1]["runs"][0]["text"] = json!("Aᵀ");
    expected["segments"][0]["richText"]["paragraphs"][2]["runs"][0]["text"] = json!(DISPLAY_TITLE);
    assert_eq!(repaired["document"], expected);
    assert_eq!(
        repaired["plainText"],
        format!("Algebra\nAᵀ\n{DISPLAY_TITLE}\nx_1")
    );
    assert!(repaired["updatedAt"].as_f64() > before["updatedAt"].as_f64());
    assert_eq!(db.execute("note.get", other)?, original);
    assert_eq!(
        sql.query_row("SELECT count(*) FROM metadata WHERE key=?1", [marker], |row| row
            .get::<_, i64>(
            0
        ))?,
        1
    );

    // A later manual edit must survive future opens, even if it looks like LaTeX.
    let edited = db.execute("note.update", json!({"id":parent["id"],"document":old}))?;
    drop(db);
    let mut db = AexusStore::open(&path)?;
    assert_eq!(db.execute("note.get", get)?, edited);
    Ok(())
}
