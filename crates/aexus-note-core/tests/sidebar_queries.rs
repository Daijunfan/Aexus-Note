//! The sidebar uses smaller payloads, with the same ordering and visibility as full queries.
use aexus_note_core::{AexusStore, Result};
use serde_json::{json, Value};

#[test]
fn direct_children_match_the_mixed_tree_without_grandchildren() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let root = store.execute("note.create", json!({"text":"Root"}))?;
    let child = store.execute(
        "note.create",
        json!({"text":"Child","parentNoteId":root["id"]}),
    )?;
    let page = store.execute(
        "pages.create",
        json!({"title":"Page","parentNoteId":root["id"]}),
    )?;
    let leaf = store.execute(
        "pages.create",
        json!({"title":"Leaf","parentPageId":page["id"]}),
    )?;
    store.execute("note.create", json!({"text":"Unrelated"}))?;

    let tree = store.execute("tree.list", json!({}))?;
    let compact = store.execute("tree.list", json!({"projection":"sidebar"}))?;
    let rows = compact.as_array().unwrap();
    assert_eq!(rows.len(), tree.as_array().unwrap().len());
    for (row, full) in rows.iter().zip(tree.as_array().unwrap()) {
        for key in [
            "id",
            "kind",
            "parent",
            "folderId",
            "title",
            "icon",
            "isDeleted",
            "isLocked",
            "sortOrder",
        ] {
            assert_eq!(row.get(key), full.get(key), "{key}");
        }
        assert!(row.get("snippet").is_none() && row.get("reference").is_none());
    }
    for (kind, item, count) in [
        ("notes", root, 2),
        ("notion", page, 1),
        ("notion", leaf, 0),
        ("notes", child, 0),
    ] {
        let parent = json!({"kind":kind,"id":item["id"]});
        let expected: Vec<_> = tree
            .as_array()
            .unwrap()
            .iter()
            .filter(|row| row["parent"] == parent)
            .cloned()
            .collect();
        assert_eq!(expected.len(), count);
        let id = item["id"].as_str().unwrap().to_ascii_lowercase();
        let actual = store.execute("tree.list", json!({"directParent":{"id":id,"kind":kind}}))?;
        assert_eq!(actual, Value::Array(expected));
    }
    Ok(())
}

#[test]
fn sidebar_and_list_agree_on_unicode_pinned_order_limits_and_locked_previews() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    for label in ["École", "e\u{301}clair", "Alpha", "笔记"] {
        store.execute(
            "note.create",
            json!({"title":label, "isPinned":label=="笔记"}),
        )?;
    }
    let hidden = store.execute(
        "note.create",
        json!({"text":"Locked\nSecret body","tags":["secret"]}),
    )?;
    let password = uuid::Uuid::new_v4().to_string();
    store.execute("security.setPassword", json!({"password":password}))?;
    store.execute("note.lock", json!({"id":hidden["id"], "password":password}))?;
    for sort in ["dateEdited", "dateCreated", "manual", "title"] {
        for direction in ["ascending", "descending"] {
            let opts = json!({"sort":sort,"direction":direction});
            let full = store.execute("note.list", opts.clone())?;
            let mut projection = opts.clone();
            projection["projection"] = json!("sidebar");
            let sidebar = store.execute("catalog.snapshot", projection)?;
            let rows = sidebar["notes"].as_array().unwrap();
            assert_eq!(rows.len(), 5);
            assert!(sidebar["defaultFolderId"].is_string());
            for (a, b) in rows.iter().zip(full.as_array().unwrap()) {
                assert_eq!(a["id"], b["id"]);
                assert!(a.get("document").is_none() && a.get("plainText").is_none());
            }
            let locked = rows.iter().find(|x| x["id"] == hidden["id"]).unwrap();
            assert_eq!(locked["isLocked"], true);
            assert_eq!(locked["snippet"], "");
            assert_eq!(locked["tags"], json!([]));
            let mut page = opts;
            page["offset"] = json!(1);
            page["limit"] = json!(2);
            assert_eq!(
                store.execute("note.list", page.clone())?,
                json!(full.as_array().unwrap()[1..3])
            );
            page["limit"] = json!(0);
            assert_eq!(store.execute("note.list", page)?, json!([]));
        }
    }
    Ok(())
}

#[test]
fn omni_preserves_case_and_composed_matches_in_titles_and_previews() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let item = store.execute(
        "note.create",
        json!({"text":"项目MiXeD笔记\n状态 e\u{301}cole ＡＢＣ"}),
    )?;
    store.execute("note.create", json!({"text":"Other\nNothing here"}))?;
    for query in ["项目mixED", "状态", "École", "ａｂｃ"] {
        let result = store.execute("search", json!({"mode":"omni", "query":query}))?;
        assert_eq!(result["total"], 1, "{query}");
        assert_eq!(result["results"][0]["id"], item["id"]);
    }
    Ok(())
}

#[test]
fn window_lookup_keeps_original_case_and_detects_ambiguous_routes() -> Result<()> {
    let root = tempfile::tempdir().unwrap();
    let db = root.path().join("notes.sqlite");
    let mut store = AexusStore::open(&db)?;
    let id = "abcdef01-2345-4678-9abc-def012345678";
    store.execute("note.create", json!({"text":"Unrelated"}))?;
    // Legacy stores may contain both spellings. New writes normalize UUIDs.
    let conn = rusqlite::Connection::open(db)?;
    conn.execute(
        "INSERT INTO notes(id,folder_id,title,snippet,created_at,updated_at)
         SELECT ?,folder_id,'Legacy','',1,1 FROM notes LIMIT 1",
        [id],
    )?;
    let opts = json!({"matchingId":id.to_uppercase(),"projection":"sidebar","includeDeleted":true,"limit":2});
    let first = store.execute("note.list", opts.clone())?;
    assert_eq!(first.as_array().unwrap().len(), 1);
    assert_eq!(first[0]["id"], id);
    store.execute(
        "note.create",
        json!({"id":id.to_uppercase(),"text":"Other"}),
    )?;
    assert_eq!(
        store.execute("note.list", opts)?.as_array().unwrap().len(),
        2
    );
    Ok(())
}

#[test]
fn canvas_projection_only_reads_the_requested_note_ids() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let a = store.execute("note.create", json!({"text":"One"}))?;
    store.execute("note.create", json!({"text":"Unrelated"}))?;
    let b = store.execute("note.create", json!({"text":"Two"}))?;
    let rows = store.execute(
        "note.list",
        json!({"matchingIds":[
            a["id"].as_str().unwrap().to_lowercase(), b["id"], b["id"]
        ]}),
    )?;
    let ids: Vec<_> = rows.as_array().unwrap().iter().map(|v| &v["id"]).collect();
    assert_eq!(ids.len(), 2);
    assert!(ids.contains(&&a["id"]) && ids.contains(&&b["id"]));
    assert_eq!(
        store.execute("note.list", json!({"matchingIds":[]}))?,
        json!([])
    );
    Ok(())
}

#[test]
fn cli_document_list_reuses_note_content_without_exposing_locked_data_or_link_metadata() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let path = temp.path().join("list.sqlite");
    let mut store = AexusStore::open_cli(&path)?;
    let target = store.execute("note.create",json!({"text":"Destination","tags":["Work/child"]}))?;
    let source = store.execute("note.create",json!({"text":"Source\n[[Destination]]","tags":["Work"],"isPinned":true}))?;
    let hidden = store.execute("note.create",json!({"text":"Hidden\nSecret body","tags":["Work"]}))?;
    store.execute("note.lock",json!({"id":hidden["id"],"password":"fixture-password"}))?;
    let opts = json!({"projection":"documents","sort":"title"});
    let list = store.execute("note.list",opts.clone())?;
    assert_eq!(list.as_array().unwrap().len(),3);
    assert_eq!(list[0]["id"],source["id"]);
    assert_eq!(list[0]["hasLinks"],true);
    for note in list.as_array().unwrap() {
        let saved = store.execute("note.get",json!({"id":note["id"]}))?;
        assert!(note.get("backlinks").is_none() && note.get("outgoingLinks").is_none());
        assert_eq!(note["tags"],saved["tags"]);
        if note["isLocked"]==true {
            assert_eq!(note["document"],json!({"schemaVersion":1,"segments":[]}));
            assert_eq!(note["plainText"],"");
            assert_eq!(note["tags"],json!([]));
        } else {
            assert_eq!(note["document"],saved["document"]);
            assert_eq!(note["plainText"],saved["plainText"]);
        }
    }
    let mut rpc = AexusStore::open(&path)?;
    let summaries = rpc.execute("note.list",opts.clone())?;
    assert!(summaries.as_array().unwrap().iter().all(|row|row.get("document").is_none()));
    // Unmatched documents must never be decoded by a filtered listing.
    rusqlite::Connection::open(path)?.execute("UPDATE notes SET document_json='broken' WHERE id=?1",[target["id"].as_str().unwrap()])?;
    let filtered = store.execute("note.list",json!({"projection":"documents","exactTag":"wORK"}))?;
    assert_eq!(filtered,json!([list[0]]));
    assert!(store.execute("note.list",opts).is_err());
    Ok(())
}

#[test]
fn tree_list_sql_deleted_filter_and_sidebar_projection_match_full_listing() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let active_parent = store.execute("note.create", json!({"text": "Active Parent\nLong snippet body"}))?;
    let active_child = store.execute("note.create", json!({"text": "Active Child\nChild body", "parentNoteId": active_parent["id"]}))?;
    let trashed_note = store.execute("note.create", json!({"text": "Trashed Note\nTrashed body"}))?;
    let trashed_page = store.execute("pages.create", json!({"title": "Trashed Page"}))?;
    store.execute("note.delete", json!({"id": trashed_note["id"]}))?;
    store.execute("pages.delete", json!({"id": trashed_page["id"]}))?;

    let active_full = store.execute("tree.list", json!({}))?;
    let active_sidebar = store.execute("tree.list", json!({"projection": "sidebar"}))?;
    assert_eq!(active_full.as_array().unwrap().len(), 2);
    assert_eq!(active_sidebar.as_array().unwrap().len(), 2);
    for (row, full) in active_sidebar.as_array().unwrap().iter().zip(active_full.as_array().unwrap()) {
        assert_eq!(row["id"], full["id"]);
        assert_eq!(row["parent"], full["parent"]);
        assert_eq!(row["isDeleted"], false);
        assert!(row.get("snippet").is_none());
        assert!(full["snippet"].as_str().is_some_and(|s| !s.is_empty()));
    }

    let trash_only = store.execute("trash.list", json!({}))?;
    assert_eq!(trash_only.as_array().unwrap().len(), 2);
    assert!(trash_only.as_array().unwrap().iter().all(|r| r["isDeleted"] == true));

    let all_rows = store.execute("tree.list", json!({"includeDeleted": true}))?;
    assert_eq!(all_rows.as_array().unwrap().len(), 4);

    let direct_active = store.execute(
        "tree.list",
        json!({"directParent": {"kind": "notes", "id": active_parent["id"]}, "projection": "sidebar"}),
    )?;
    assert_eq!(direct_active.as_array().unwrap().len(), 1);
    assert_eq!(direct_active[0]["id"], active_child["id"]);
    assert!(direct_active[0].get("snippet").is_none());
    Ok(())
}
