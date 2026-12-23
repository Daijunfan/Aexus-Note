use aexus_note_core::{AexusStore, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};

fn forbidden(result: Result<Value>) {
    let msg = result.unwrap_err().to_string();
    assert!(
        msg.starts_with("NESTING_FORBIDDEN_RIGHT_CONTAINS_LEFT:"),
        "{msg}"
    );
}

#[test]
fn page_rejects_notes_including_legacy_descendants() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("tree.sqlite");
    let mut db = AexusStore::open(&path)?;
    let root = db.execute("note.create", json!({"text":"root"}))?;
    let child = db.execute("note.create", json!({"parentNoteId":root["id"]}))?;
    let a = db.execute("pages.create", json!({"parentNoteId":root["id"]}))?;
    let b = db.execute("pages.create", json!({"parentPageId":a["id"]}))?;
    let target = db.execute(
        "pages.create",
        json!({"title":"target","properties":{"aexusStudioKind":"html"}}),
    )?;
    let parent = json!({"kind":"page","id":target["id"]});
    forbidden(db.execute("note.create", json!({"parentPageId":target["id"]})));
    forbidden(db.execute("tree.create", json!({"kind":"note","parent":parent})));
    forbidden(db.execute(
        "tree.move",
        json!({"id":child["id"],"kind":"notes","parent":parent}),
    ));
    let conn = Connection::open(&path)?;
    assert_eq!(
        conn.query_row("SELECT count(*) FROM notes", [], |r| r.get::<_, i64>(0))?,
        2
    );
    conn.execute(
        "UPDATE notes SET parent_note_id=NULL,parent_page_id=?1 WHERE id=?2",
        params![b["id"].as_str(), child["id"].as_str()],
    )?;
    forbidden(db.execute(
        "tree.move",
        json!({"id":a["id"],"kind":"notion","parent":parent}),
    ));
    assert_eq!(
        db.execute("pages.get", json!({"id":a["id"]}))?["parentNoteId"],
        root["id"]
    );
    db.execute(
        "tree.move",
        json!({"id":child["id"],"kind":"notes","parentNoteId":root["id"]}),
    )?;
    db.execute(
        "tree.move",
        json!({"id":a["id"],"kind":"notion","parent":parent}),
    )?;
    Ok(())
}

#[test]
fn studio_nesting_handles_subtrees_and_kind_conversion() -> Result<()> {
    for (op, kind, left, right, parent, table, col) in [
        (
            "canvas",
            "padKind",
            "drawio",
            "code",
            "parentDiagramId",
            "drawio_diagrams",
            "parent_diagram_id",
        ),
        (
            "topology",
            "mapKind",
            "topology",
            "mindmap",
            "parentMapId",
            "topology_maps",
            "parent_map_id",
        ),
    ] {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("studio.sqlite");
        let mut db = AexusStore::open(&path)?;
        let create = &format!("{op}.create");
        let outer = db.execute(create, json!({kind:left}))?;
        let inner = db.execute(create, json!({kind:left,parent:outer["id"]}))?;
        let a = db.execute(create, json!({kind:right,parent:outer["id"]}))?;
        let b = db.execute(create, json!({kind:right,parent:a["id"]}))?;
        let target = db.execute(create, json!({kind:right}))?;
        if op == "canvas" {
            let detail = db.execute("canvas.get", json!({"id":outer["id"]}))?;
            assert!(detail["childDiagramIds"]
                .as_array()
                .unwrap()
                .contains(&a["id"]));
            let list = db.execute("canvas.list", json!({}))?;
            let entry = list
                .as_array()
                .unwrap()
                .iter()
                .find(|e| e["id"] == a["id"])
                .unwrap();
            assert_eq!(entry["parentDiagramId"], outer["id"]);
            assert_eq!(entry["childDiagramIds"], json!([b["id"]]));
        }
        forbidden(db.execute(create, json!({kind:left,parent:target["id"]})));
        forbidden(db.execute(
            &format!("{op}.move"),
            json!({"id":inner["id"],parent:target["id"]}),
        ));
        forbidden(db.execute(
            &format!("{op}.update"),
            json!({"id":outer["id"],kind:right}),
        ));
        let conn = Connection::open(&path)?;
        conn.execute(
            &format!("UPDATE {table} SET {col}=?1 WHERE id=?2"),
            params![b["id"].as_str(), inner["id"].as_str()],
        )?;
        forbidden(db.execute(
            &format!("{op}.move"),
            json!({"id":a["id"],parent:target["id"]}),
        ));
        let original = db.execute(&format!("{op}.get"), json!({"id":a["id"]}))?;
        assert_eq!(original[parent], outer["id"]);
    }
    Ok(())
}

#[test]
fn binding_transfer_unbind_gc_and_asset_rollback() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("map.sqlite");
    let mut db = AexusStore::open(&path)?;
    let note = db.execute("note.create", json!({"text":"keep me"}))?;
    let map = db.execute("topology.create", json!({}))?;
    let id = &map["id"];
    let detached = db.execute("topology.detached.create", json!({"mapId":id}))?;
    let d = &detached["id"];
    let file = db.execute(
        "attachment.import",
        json!({"noteId":d,"filename":"proof.txt","dataBase64":"YWJj"}),
    )?;
    let asset = dir.path().join(file["relativePath"].as_str().unwrap());
    assert!(asset.is_file());
    let link = json!({"kind":"note","noteId":note["id"]});
    let local = json!({"kind":"detachedMapNote","mapNoteId":d});
    db.execute(
        "topology.update",
        json!({"id":id,"nodes":[{"id":"x","noteBinding":link},{"id":"y","noteBinding":local}]}),
    )?;
    let saved=db.execute("topology.update",json!({"id":id,"nodes":[
        {"id":"z","noteBinding":local},{"id":"w","noteBinding":{"kind":"linkedNote","noteId":note["id"]}},
        {"id":"x","noteBinding":link},{"id":"y","noteBinding":local}]}))?;
    for i in [2, 3] {
        assert_eq!(saved["nodes"][i]["noteBinding"]["kind"], "none");
    }
    assert_eq!(saved["prunedDetachedNoteIds"], json!([]));
    assert!(asset.exists());
    let conn = Connection::open(&path)?;
    conn.execute_batch("CREATE TRIGGER fail_gc BEFORE DELETE ON topology_detached_notes BEGIN SELECT RAISE(ABORT,'gc failure'); END;")?;
    let replace = json!({"id":id,"nodes":[{"id":"z","noteBinding":link}]});
    assert!(db
        .execute("topology.update", replace.clone())
        .unwrap_err()
        .to_string()
        .contains("gc failure"));
    assert_eq!(
        db.execute("topology.get", json!({"id":id}))?["nodes"][0]["noteBinding"],
        local
    );
    db.execute("attachment.get", json!({"id":file["id"]}))?;
    assert!(asset.exists());
    conn.execute_batch("DROP TRIGGER fail_gc")?;
    let updated = db.execute("topology.update", replace)?;
    assert_eq!(updated["prunedDetachedNoteIds"], json!([d]));
    assert!(!asset.exists());
    assert!(db
        .execute("attachment.get", json!({"id":file["id"]}))
        .is_err());
    assert!(db
        .execute("topology.detached.get", json!({"id":d}))
        .is_err());
    db.execute("topology.update", json!({"id":id,"nodes":[]}))?;
    assert_eq!(
        db.execute("note.get", json!({"id":note["id"]}))?["title"],
        "keep me"
    );
    db.execute(
        "topology.update",
        json!({"id":id,"nodes":[{"id":"n","noteBinding":link}]}),
    )?;
    db.execute("topology.delete", json!({"id":id}))?;
    db.execute("note.get", json!({"id":note["id"]}))?;
    Ok(())
}

#[test]
fn shared_map_notes_survive_until_last_topic_or_node_is_removed() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let a = db.execute("topology.create", json!({}))?;
    let d = db.execute("topology.detached.create", json!({"mapId":a["id"]}))?;
    let binding = json!({"kind":"detachedMapNote","mapNoteId":d["id"]});
    db.execute(
        "topology.update",
        json!({"id":a["id"],"nodes":[{"id":"n","noteBinding":binding}]}),
    )?;
    let b=db.execute("topology.create",json!({"mapKind":"mindmap","mindmap":{"root":{},"floating":[{"children":[{"extras":{"noteBinding":binding}}]}]}}))?;
    db.execute("topology.delete", json!({"id":a["id"]}))?;
    assert_eq!(
        db.execute("topology.detached.get", json!({"id":d["id"]}))?["mapId"],
        b["id"]
    );
    let result = db.execute(
        "topology.update",
        json!({"id":b["id"],"mindmap":{"root":{}}}),
    )?;
    assert_eq!(result["prunedDetachedNoteIds"], json!([d["id"]]));
    let own = db.execute("topology.detached.create", json!({"mapId":b["id"]}))?;
    let result = db.execute("topology.delete", json!({"id":b["id"]}))?;
    assert_eq!(result["prunedDetachedNoteIds"], json!([own["id"]]));
    Ok(())
}

#[test]
fn inline_database_legacy_upgrade_and_extension_roundtrip() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("notes.sqlite");
    let mut db = AexusStore::open(&path)?;
    let old = db.execute("workspace.database.create", json!({"title":"Legacy"}))?;
    drop(db);
    Connection::open(&path)?
        .execute_batch("ALTER TABLE workspace_databases DROP COLUMN parent_note_id")?;
    let mut db = AexusStore::open(&path)?;
    assert_eq!(
        db.execute("workspace.database.get", json!({"id":old["id"]}))?["title"],
        "Legacy"
    );
    let note = db.execute("note.create", json!({"text":"Parent"}))?;
    let id = &note["id"];
    let database = db.execute(
        "workspace.database.create",
        json!({"parentNoteId":id,"database":{"title":"Roadmap"}}),
    )?;
    assert_eq!(database["parentNoteId"], *id);
    let dbid = &database["id"];
    let doc = json!({"schemaVersion":1,"segments":[
        {"type":"toggle","id":"a","title":"Research","collapsed":true,"children":[{"text":"InsideToggle"}]},
        {"type":"callout","id":"b","text":"LatencyBudget","color":"gold"},
        {"type":"columns","id":"c","columns":[{"blocks":[{"text":"QueueDepth"}]}]},
        {"type":"bookmark","id":"d","url":"https://example.org","title":"Reference"},
        {"type":"toc","id":"e","depth":3},
        {"type":"database","id":"f","databaseId":dbid,"height":347,"viewType":"timeline","extra":{"keep":true}},
        {"type":"visualLink","id":"g","targetKind":"note","targetId":id,"displayMode":"preview","title":"Circuit","subtitle":"Bridge"},
        {"callout":{"text":"LegacyCallout"}},
        {"noteBlocks":{"id":"sync","blocks":[
            {"type":"codeBlock","text":"DecoderBudget"},
            {"type":"syncedBlock","children":[{"richRuns":[{"text":"Queue"},{"text":"Pulse"}]}]}
        ]}}
    ]});
    db.execute("note.update", json!({"id":id,"document":doc}))?;
    db.execute(
        "workspace.database.update",
        json!({"id":dbid,"title":"Renamed"}),
    )?;
    drop(db);
    let mut db = AexusStore::open(&path)?;
    let read = db.execute("note.get", json!({"id":id}))?;
    assert_eq!(read["document"], doc);
    for word in [
        "InsideToggle",
        "LatencyBudget",
        "QueueDepth",
        "Reference",
        "Circuit",
        "Bridge",
        "LegacyCallout",
    ] {
        assert!(read["plainText"].as_str().unwrap().contains(word), "{word}");
    }
    for query in ["QueueDepth", "DecoderBudget", "QueuePulse"] {
        let hits = db.execute("search", json!({"scope":"notes","query":query}))?;
        assert_eq!(hits["results"][0]["id"], *id, "{query}");
    }
    let list = db.execute("workspace.database.list", json!({"parentNoteId":id}))?;
    assert_eq!(list.as_array().unwrap().len(), 1);
    assert_eq!(list[0]["id"], *dbid);
    assert_eq!(list[0]["title"], "Renamed");
    let copy = db.execute("tree.duplicate", json!({"id":id,"kind":"notes"}))?;
    let copies = db.execute(
        "workspace.database.list",
        json!({"parentNoteId":copy["id"]}),
    )?;
    assert_eq!(copies.as_array().unwrap().len(), 1);
    assert_ne!(copies[0]["id"], *dbid);
    let copied = db.execute("note.get", json!({"id":copy["id"]}))?;
    assert!(copied["document"]["segments"]
        .as_array()
        .unwrap()
        .iter()
        .any(|s| s["databaseId"] == copies[0]["id"]));
    db.execute("workspace.database.delete", json!({"id":dbid}))?;
    assert!(db
        .execute("workspace.database.get", json!({"id":dbid}))
        .is_err());
    assert_eq!(db.execute("note.get", json!({"id":id}))?["document"], doc);
    Ok(())
}

#[test]
fn batch_is_read_only_ordered_and_redacted() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let note = db.execute("note.create", json!({"text":"Title\nBody"}))?;
    let page = db.execute(
        "pages.create",
        json!({"title":"Studio","properties":{"aexusStudioKind":"html"}}),
    )?;
    let pad = db.execute("canvas.create", json!({}))?;
    let diagram = db.execute(
        "canvas.create",
        json!({"padKind":"code","diagramType":"sequence"}),
    )?;
    let map = db.execute("topology.create", json!({}))?;
    let mind = db.execute(
        "topology.create",
        json!({"mapKind":"mindmap","mindmap":{"skeleton":"fishboneRight","root":{}}}),
    )?;
    let items = json!([
        {"kind":"note","id":note["id"]},{"kind":"page","id":page["id"]},
        {"kind":"pad","id":pad["id"]},{"kind":"diagram","id":diagram["id"]},
        {"kind":"map","id":map["id"]},{"kind":"mindmap","id":mind["id"]},
        {"kind":"note","id":"missing"},{"kind":"note","id":note["id"]}
    ]);
    let rev = db.projection_revision();
    let result = db.execute("entity.preview.batch", json!({"items":items}))?;
    assert_eq!(db.projection_revision(), rev);
    let rows = &result["items"];
    assert_eq!(rows.as_array().unwrap().len(), 8);
    assert_eq!(rows[0], rows[7]);
    assert_eq!(rows[0]["subtitle"], "Body");
    assert_eq!(rows[1]["pageKind"], "html");
    assert_eq!(rows[2]["padKind"], "drawio");
    assert_eq!(rows[3]["padKind"], "code");
    assert_eq!(rows[4]["mapKind"], "topology");
    assert_eq!(rows[5]["skeletonKey"], "fishboneRight");
    assert_eq!(rows[6]["deleted"], true);
    db.execute("note.delete", json!({"id":note["id"]}))?;
    let result = db.execute("entity.preview.batch", json!({"items":items}))?;
    assert_eq!(result["items"][0]["deleted"], true);
    assert_eq!(result["items"][0]["subtitle"], "");
    assert!(db
        .execute(
            "entity.preview.batch",
            json!({"items":[{"kind":"other","id":"x"}]})
        )
        .is_err());
    Ok(())
}

#[test]
fn undo_keeps_assets_until_rebound_or_pruned() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let mut db = AexusStore::open(dir.path().join("undo.sqlite"))?;
    let map = db.execute("topology.create", json!({}))?;
    let id = &map["id"];
    let detached = db.execute("topology.detached.create", json!({"mapId":id}))?;
    let d = &detached["id"];
    let file = db.execute(
        "attachment.import",
        json!({"noteId":d,"filename":"proof.txt","dataBase64":"YWJj","appendToDocument":true}),
    )?;
    let path = dir.path().join(file["relativePath"].as_str().unwrap());
    let original = db.execute("topology.detached.get", json!({"id":d}))?;
    let bind = json!({"id":id,"nodes":[{"id":"a","noteBinding":{"kind":"detachedMapNote","mapNoteId":d}}]});
    let remove = json!({"id":id,"nodes":[],"retainDetachedIds":[d]});
    let prune = json!({"mapId":id,"ids":[d]});
    db.execute("topology.update", bind.clone())?;
    for _ in 0..2 {
        assert_eq!(
            db.execute("topology.update", remove.clone())?["prunedDetachedNoteIds"],
            json!([])
        );
    }
    assert_eq!(
        db.execute(
            "topology.detached.delete",
            json!({"id":d,"ifUnreferenced":true})
        )?["deleted"],
        false
    );
    assert_eq!(
        db.execute("topology.detached.restore", json!({"id":d}))?,
        original
    );
    db.execute("topology.update", bind)?;
    assert_eq!(
        db.execute("topology.detached.prune", prune.clone())?["prunedDetachedNoteIds"],
        json!([])
    );
    db.execute("attachment.get", json!({"id":file["id"]}))?;
    assert_eq!(std::fs::read(&path).unwrap(), b"abc");
    db.execute("topology.update", remove)?;
    assert_eq!(
        db.execute("topology.detached.prune", prune)?["prunedDetachedNoteIds"],
        json!([d])
    );
    assert!(!path.exists());
    assert!(db
        .execute("topology.detached.restore", json!({"id":d}))
        .is_err());
    assert!(db
        .execute("attachment.get", json!({"id":file["id"]}))
        .is_err());
    Ok(())
}

#[test]
fn pending_undo_released_on_save_or_map_close_without_sweeping_drafts() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    for action in [
        "topology.update",
        "topology.detached.prune",
        "topology.delete",
    ] {
        let map = db.execute("topology.create", json!({}))?;
        let id = &map["id"];
        let note = db.execute("topology.detached.create", json!({"mapId":id}))?;
        let d = &note["id"];
        db.execute("topology.update",json!({"id":id,"nodes":[{"id":"n","noteBinding":{"kind":"detachedMapNote","mapNoteId":d}}]}))?;
        db.execute(
            "topology.update",
            json!({"id":id,"nodes":[],"retainDetachedIds":[d]}),
        )?;
        if action == "topology.update" {
            db.execute("topology.detached.create", json!({"mapId":id}))?;
        }
        let result = db.execute(action, json!({"id":id,"mapId":id}))?;
        assert_eq!(result["prunedDetachedNoteIds"], json!([d]));
        assert!(db
            .execute("topology.detached.get", json!({"id":d}))
            .is_err());
    }
    Ok(())
}

#[test]
fn shared_note_moves_to_remaining_undo_owner_before_map_cascade() -> Result<()> {
    let mut db = AexusStore::open(":memory:")?;
    let a = db.execute("topology.create", json!({}))?;
    let b = db.execute("topology.create", json!({}))?;
    let note = db.execute("topology.detached.create", json!({"mapId":a["id"]}))?;
    let d = &note["id"];
    for map in [&a, &b] {
        db.execute("topology.update",json!({"id":map["id"],"nodes":[{"id":"n","noteBinding":{"kind":"detachedMapNote","mapNoteId":d}}]}))?;
    }
    db.execute(
        "topology.update",
        json!({"id":b["id"],"nodes":[],"retainDetachedIds":[d]}),
    )?;
    db.execute("topology.delete", json!({"id":a["id"]}))?;
    assert_eq!(
        db.execute("topology.detached.restore", json!({"id":d}))?["mapId"],
        b["id"]
    );
    let result = db.execute("topology.detached.prune", json!({"mapId":b["id"]}))?;
    assert_eq!(result["prunedDetachedNoteIds"], json!([d]));
    Ok(())
}
