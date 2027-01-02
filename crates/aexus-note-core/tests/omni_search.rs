//! The toolbar searches visible summaries. Full text search remains a separate API.
use aexus_note_core::{AexusStore, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use tempfile::TempDir;

fn search(store: &mut AexusStore, mut input: Value) -> Result<Vec<Value>> {
    input["mode"] = json!("omni");
    let mut response = store.execute("search", input)?;
    let Value::Array(rows) = response["results"].take() else {
        panic!("Omni search did not return an array");
    };
    assert!(response["query"].is_string());
    assert_eq!(response["total"], rows.len());
    for row in &rows {
        assert!(row["id"].is_string() && row["kind"].is_string());
        assert!(row["title"].is_string() && row["snippet"].is_string());
    }
    Ok(rows)
}

#[test]
fn sidebar_ids_follow_full_ranking_and_preserve_total_before_limit() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    for i in 0..6 {
        store.execute("note.create", json!({
            "title":format!("Entry {i}"), "text":format!("Rocket <{i}> 项目规划"),
            "isPinned": i == 0, "tags": ["work/plan"]
        }))?;
    }
    store.execute("note.create", json!({"title":"Rocket 项目规划"}))?;
    for query in ["Rock", "目规", "Rocket 项目", "<", "missing"] {
        let mut options = json!({"scope":"notes", "query":query, "tags":["work"], "limit":3});
        let full = store.execute("search", options.clone())?;
        options["projection"] = json!("ids");
        let compact = store.execute("search", options)?;
        let ids: Vec<_> = full["results"].as_array().unwrap().iter()
            .map(|hit| json!({"id":hit["id"]})).collect();
        assert_eq!(full["total"], if query == "missing" {0} else {6}, "{query}");
        assert_eq!(compact["total"], full["total"]);
        assert_eq!(compact["results"], Value::Array(ids));
        assert_eq!(compact["notes"], json!([]));
        if query == "Rock" {
            assert_eq!(full["results"][0]["title"], "Entry 0");
            for hit in full["results"].as_array().unwrap() {
                let title = hit["title"].as_str().unwrap();
                let index = title.strip_prefix("Entry ").unwrap();
                let snippet = hit["snippet"].as_str().unwrap();
                assert!(snippet.contains(&format!("<mark>Rocket</mark> &lt;{index}&gt;")), "{snippet}");
            }
        }
    }
    Ok(())
}

#[test]
fn omni_searches_full_body_tags_pages_pads_code_diagrams_and_maps() -> Result<()> {
    let dir = TempDir::new()?;
    let mut store = AexusStore::open(dir.path().join("scope.sqlite"))?;
    let note = store.execute("note.create", json!({"title":"登录指南","text":"先完成认证"}))?;
    let long_note = store.execute("note.create", json!({
        "title":"附录","text":format!("{}认证", "a".repeat(300)), "tags":["security/oauth"]
    }))?;
    let page = store.execute("pages.create", json!({"title":"手册","markdown":"认证步骤"}))?;
    let xml = r#"<mxfile><diagram id="main" name="Page-1"><mxGraphModel><root>
        <mxCell id="0"/><mxCell id="1" parent="0"/>
        <mxCell id="2" parent="1" vertex="1" value="认证">
          <mxGeometry x="10" y="10" width="120" height="60" as="geometry"/>
        </mxCell></root></mxGraphModel></diagram></mxfile>"#;
    let pad = store.execute("canvas.create", json!({"title":"流程","xmlContent":xml}))?;
    let code_pad = store.execute("canvas.create", json!({
        "title":"架构图",
        "padKind":"code",
        "diagramType":"mermaid",
        "codeSource":"sequenceDiagram\n  Client->>AuthServer: 认证请求"
    }))?;
    let map = store.execute("topology.create", json!({
        "title":"Login Flow",
        "nodes":[{"id":"source","title":"认证","x":0,"y":0},
                 {"id":"target","title":"欢迎","x":100,"y":0}],
        "edges":[{"id":"link","sourceNodeId":"source","targetNodeId":"target"}]
    }))?;
    let mindmap = store.execute("topology.create", json!({
        "title":"Auth MindMap",
        "mapKind":"mindmap",
        "mindmap":{"root":{"id":"r1","title":"根主题","children":[{"id":"c1","title":"分支","notes":"认证细节"}]}}
    }))?;

    let deep = store.execute("search", json!({"query":"认证"}))?;
    assert!(deep["results"].as_array().expect("deep results").iter().any(|row| {
        row["kind"] == "topology" && row["id"] == map["id"]
    }));
    let rows = search(&mut store, json!({"query":"  认证  "}))?;
    let ids: Vec<&str> = rows.iter().filter_map(|r| r["id"].as_str()).collect();
    assert!(ids.contains(&note["id"].as_str().unwrap()));
    assert!(ids.contains(&long_note["id"].as_str().unwrap()));
    assert!(ids.contains(&page["id"].as_str().unwrap()));
    assert!(ids.contains(&pad["id"].as_str().unwrap()));
    assert!(ids.contains(&code_pad["id"].as_str().unwrap()));
    assert!(ids.contains(&map["id"].as_str().unwrap()));
    assert!(ids.contains(&mindmap["id"].as_str().unwrap()));

    let code_hit = rows.iter().find(|r| r["id"] == code_pad["id"]).expect("code pad hit");
    assert_eq!(code_hit["kind"], "canvas");
    assert_eq!(code_hit["padKind"], "code");
    assert_eq!(code_hit["diagramType"], "mermaid");

    let drawio_hit = rows.iter().find(|r| r["id"] == pad["id"]).expect("drawio pad hit");
    assert_eq!(drawio_hit["padKind"], "drawio");

    // Tag search works in Omni.
    let tag_hits = search(&mut store, json!({"query":"oauth"}))?;
    assert_eq!(tag_hits.len(), 1);
    assert_eq!(tag_hits[0]["id"], long_note["id"]);

    let maps = search(&mut store, json!({"query":"oGiN fL", "category":"canvas"}))?;
    assert_eq!(maps.len(), 1);
    assert_eq!(maps[0]["id"], map["id"]);
    assert_eq!(maps[0]["kind"], "topology");
    assert_eq!(maps[0]["nodeCount"], 2);
    assert_eq!(maps[0]["edgeCount"], 1);
    assert!(search(&mut store, json!({"query":"Login  Flow"}))?.is_empty());
    Ok(())
}

#[test]
fn each_group_filters_before_taking_its_own_catalog_prefix() -> Result<()> {
    let dir = TempDir::new()?;
    let mut store = AexusStore::open(dir.path().join("groups.sqlite"))?;
    // Front-of-list distractors must not consume one of the matching slots.
    store.execute("note.create", json!({"title":"Unrelated","isPinned":true}))?;
    for op in ["pages.create", "canvas.create", "topology.create"] {
        store.execute(op, json!({"title":"Unrelated"}))?;
    }
    for (op, count) in [
        ("note.create", 13), ("pages.create", 9), ("canvas.create", 7), ("topology.create", 7),
    ] {
        for index in 0..count {
            store.execute(op, json!({"title":format!("Project {index}")}))?;
        }
    }
    let rows = search(&mut store, json!({"query":"pROjeCt"}))?;
    assert_eq!(rows.len(), 32);
    let catalog = store.execute("catalog.snapshot", json!({}))?;
    let pads = store.execute("canvas.list", json!({}))?;
    let maps = store.execute("topology.list", json!({}))?;
    for (kind, range, source) in [
        ("note", 0..12, &catalog["notes"]),
        ("page", 12..20, &catalog["pages"]),
        ("canvas", 20..26, &pads),
        ("topology", 26..32, &maps),
    ] {
        let expected = source.as_array().expect("catalog list").iter()
            .filter(|item| item["title"] != "Unrelated")
            .take(range.len()).map(|item| &item["id"]).collect::<Vec<_>>();
        let group = &rows[range];
        assert!(group.iter().all(|row| row["kind"] == kind));
        assert_eq!(group.iter().map(|row| &row["id"]).collect::<Vec<_>>(), expected);
    }
    for (category, range) in [
        ("all", 0..32), ("notes", 0..20), ("workspace", 12..20),
        ("canvas", 20..32), ("pad", 20..26), ("map", 26..32),
    ] {
        let subset = search(&mut store, json!({"query":"Project", "category":category}))?;
        assert_eq!(subset.as_slice(), &rows[range], "{category}");
    }
    let preview = search(&mut store, json!({}))?;
    assert_eq!(preview.len(), 32);
    for start in [0_usize, 12, 20, 26] {
        assert_eq!(preview[start]["title"], "Unrelated");
    }
    Ok(())
}

#[test]
fn locked_notes_never_match_queries_and_deleted_notes_stay_hidden() -> Result<()> {
    let dir = TempDir::new()?;
    let path = dir.path().join("visibility.sqlite");
    let mut store = AexusStore::open(&path)?;
    let folder = store.execute("folder.create", json!({"name":"Private"}))?;
    let locked = store.execute("note.create", json!({
        "title":"Visible label","text":"stale preview","folderId":folder["id"]
    }))?;
    let removed = store.execute("note.create", json!({"title":"Visible removed"}))?;
    store.execute("note.delete", json!({"id":removed["id"]}))?;
    let public = store.execute("note.create", json!({"title":"Visible elsewhere"}))?;
    // Simulate legacy metadata with an uncleared snippet, even after locking.
    let db = Connection::open(&path)?;
    assert_eq!(db.execute(
        "UPDATE notes SET is_locked=1 WHERE id=?1 AND snippet='stale preview'",
        [locked["id"].as_str().expect("note ID")],
    )?, 1);
    drop(db);
    assert!(search(&mut store, json!({"query":"stale preview"}))?.is_empty());
    let visible_hits = search(&mut store, json!({"query":"visible"}))?;
    assert_eq!(visible_hits.len(), 1);
    assert_eq!(visible_hits[0]["id"], public["id"]);
    // Locked note must NOT match by plaintext title inside its folder either (aligned with search.rs).
    let rows = search(&mut store, json!({
        "category":"notes","query":"visible","folderId":folder["id"]
    }))?;
    assert!(rows.is_empty());
    // Empty preview still lists locked note with scrubbed snippet.
    let preview = search(&mut store, json!({"category":"notes","folderId":folder["id"]}))?;
    assert_eq!(preview.len(), 1);
    assert_eq!(preview[0]["id"], locked["id"]);
    assert_eq!(preview[0]["isLocked"], true);
    assert_eq!(preview[0]["snippet"], "");
    assert!(!preview[0].to_string().contains("stale preview"));
    Ok(())
}

#[test]
fn attachments_are_included_in_all_and_match_filename_or_ocr() -> Result<()> {
    assert!(
        std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none_or(|value| value.is_empty()),
        "Run the private attachment fixture without an attachment override",
    );
    let dir = TempDir::new()?;
    let mut store = AexusStore::open(dir.path().join("files.sqlite"))?;
    let note = store.execute("note.create", json!({"title":"Documents"}))?;
    for index in 0..17 {
        store.execute("attachment.import", json!({
            "noteId":note["id"], "kind":"file", "dataBase64":"ZGF0YQ==",
            "filename":format!("File-{index:02}.bin"), "mimeType":"application/octet-stream",
            "ocrText":if index == 0 { "扫描文字" } else { "" }, "appendToDocument":true
        }))?;
    }
    let all_ocr = search(&mut store, json!({"query":"扫描文字"}))?;
    assert_eq!(all_ocr.len(), 1);
    assert_eq!(all_ocr[0]["kind"], "attachment");
    assert_eq!(all_ocr[0]["title"], "File-00.bin");
    let files = search(&mut store, json!({"category":"attachments","query":"FILE-"}))?;
    assert_eq!(files.len(), 16);
    for row in files {
        assert_eq!(row["kind"], "attachment");
        assert_eq!(row["attachmentKind"], "file");
        assert_eq!(row["noteId"], note["id"]);
    }
    let ocr = search(&mut store, json!({"category":"attachments","query":"扫描"}))?;
    assert_eq!(ocr.len(), 1);
    assert_eq!(ocr[0]["title"], "File-00.bin");
    assert_eq!(ocr[0]["snippet"], "扫描文字");
    let owner = store.execute("note.get", json!({"id":note["id"]}))?;
    let segment = owner["document"]["segments"].as_array().expect("note segments").iter()
        .find(|segment| segment["attachment"]["attachmentId"] == ocr[0]["id"])
        .expect("imported file in the owner document");
    assert!(ocr[0]["segmentId"].is_string());
    assert_eq!(ocr[0]["segmentId"], segment["attachment"]["id"]);
    let by_name = search(&mut store, json!({"category":"attachments","query":"File-00.bin"}))?;
    assert_eq!(by_name, ocr);
    store.execute("attachment.import", json!({
        "noteId":note["id"], "kind":"file", "dataBase64":"ZGF0YQ==",
        "filename":"unplaced.bin", "mimeType":"application/octet-stream", "appendToDocument":false
    }))?;
    let unplaced = search(&mut store, json!({"category":"attachments","query":"unplaced.bin"}))?;
    assert_eq!(unplaced.len(), 1);
    assert_eq!(unplaced[0]["noteId"], note["id"]);
    assert_eq!(unplaced[0].get("segmentId"), Some(&Value::Null));
    assert!(search(&mut store, json!({"category":"attachments","query":"octet-stream"}))?.is_empty());
    store.execute("note.delete", json!({"id":note["id"]}))?;
    assert!(search(&mut store, json!({"category":"attachments"}))?.is_empty());
    Ok(())
}

#[test]
fn locked_or_trashed_note_embedded_database_never_leaks_into_search() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let note = store.execute("note.create", json!({"title": "Secret Project", "text": "Overview"}))?;
    let db = store.execute(
        "workspace.database.create",
        json!({
            "title": "ClassifiedRoadmapDB",
            "parentNoteId": note["id"]
        }),
    )?;
    store.execute(
        "workspace.item.create",
        json!({
            "databaseId": db["id"],
            "title": "LaunchQuantumRocket",
            "notes": "TopSecretPayloadToken",
            "tags": ["stealth-tag"]
        }),
    )?;

    // Active & unlocked: database matches default search, item matches default/"all"/"workspace".
    let db_hits = store.execute("search", json!({"query": "ClassifiedRoadmapDB"}))?;
    assert!(
        db_hits["results"].as_array().unwrap().iter().any(|r| r["kind"] == "database" && r["id"] == db["id"]),
        "expected database hit before lock"
    );
    for query in ["LaunchQuantumRocket", "TopSecretPayloadToken"] {
        for payload in [
            json!({"query": query}),
            json!({"scope": "all", "query": query}),
            json!({"scope": "workspace", "query": query}),
        ] {
            let hits = store.execute("search", payload)?;
            assert!(
                !hits["results"].as_array().unwrap().is_empty(),
                "expected item hit before lock for {query}"
            );
        }
    }

    // Lock the owning Note: 0 hits across default, "all", and "workspace" scopes.
    store.execute("security.setPassword", json!({"password": "pw"}))?;
    store.execute("note.lock", json!({"id": note["id"], "password": "pw"}))?;
    for query in ["ClassifiedRoadmapDB", "LaunchQuantumRocket", "TopSecretPayloadToken"] {
        for payload in [
            json!({"query": query}),
            json!({"scope": "all", "query": query}),
            json!({"scope": "workspace", "query": query}),
        ] {
            let hits = store.execute("search", payload)?;
            assert_eq!(
                hits["results"],
                json!([]),
                "leaked locked note database for query={query}"
            );
        }
    }

    // Permanently unlock: hits return.
    store.execute("note.removeLock", json!({"id": note["id"], "password": "pw"}))?;
    let restored = store.execute("search", json!({"scope": "workspace", "query": "LaunchQuantumRocket"}))?;
    assert!(!restored["results"].as_array().unwrap().is_empty());

    // Trash the owning Note: 0 hits again.
    store.execute("note.delete", json!({"id": note["id"]}))?;
    for query in ["ClassifiedRoadmapDB", "LaunchQuantumRocket", "TopSecretPayloadToken"] {
        for payload in [
            json!({"query": query}),
            json!({"scope": "all", "query": query}),
            json!({"scope": "workspace", "query": query}),
        ] {
            let hits = store.execute("search", payload)?;
            assert_eq!(
                hits["results"],
                json!([]),
                "leaked trashed note database for query={query}"
            );
        }
    }

    // Restore the owning Note: hits return cleanly.
    store.execute("note.restore", json!({"id": note["id"]}))?;
    let restored_after_trash = store.execute("search", json!({"query": "ClassifiedRoadmapDB"}))?;
    assert!(restored_after_trash["results"]
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["kind"] == "database" && r["id"] == db["id"]));
    Ok(())
}
