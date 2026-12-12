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
        "note.create",
        json!({"text":"Leaf","parentPageId":page["id"]}),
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
        ("notes", leaf, 0),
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
