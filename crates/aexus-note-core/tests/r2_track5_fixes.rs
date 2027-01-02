//! Regression tests for R2 Track 5 fixes:
//! - Atomic `topology.detached.promoteToNote` (attachment migration, real title retention, zero orphans)
//! - `omni.rs` Pad `pad_folder_id` & Map `topology_folders` filtering
//! - Read-only CLI sandbox open (`AexusStore::open_cli_readonly`)
//! - Core P1 cleanup (`trash.restore` nesting invariant, `pages.purge`/`note.purge`, workspace delete, attachment delete order, reorder `updatedAt` stability)
use aexus_note_core::{AexusStore, Result};
use rusqlite::Connection;
use serde_json::json;
use std::fs;
use tempfile::TempDir;

#[test]
fn promote_detached_to_note_atomically_migrates_attachments_preserves_node_title_and_leaves_zero_orphans() -> Result<()> {
    let dir = TempDir::new()?;
    let db_path = dir.path().join("promote.sqlite");
    let mut store = AexusStore::open(&db_path)?;

    let map = store.execute("topology.create", json!({"title": "Architecture Map"}))?;
    let map_id = map["id"].as_str().unwrap().to_owned();

    // Create a detached note with placeholder title "新节点", then bind it to a node renamed to "核心架构备忘录".
    let detached = store.execute("topology.detached.create", json!({
        "mapId": map_id,
        "title": "新节点",
        "initialBody": "关键架构决策内容"
    }))?;
    let detached_id = detached["id"].as_str().unwrap().to_owned();

    // Attach a real PNG payload to the detached note.
    let att = store.execute("attachment.import", json!({
        "noteId": detached_id,
        "kind": "image",
        "filename": "arch.png",
        "mimeType": "image/png",
        "dataBase64": "iVBORw0KGgo=",
        "appendToDocument": true
    }))?;
    let att_id = att["id"].as_str().unwrap().to_owned();
    let old_rel = att["relativePath"].as_str().unwrap().to_owned();
    let old_disk_path = dir.path().join(&old_rel);
    assert!(old_disk_path.is_file(), "expected detached attachment file on disk");

    // Bind the renamed node on the map to the detached note.
    store.execute("topology.update", json!({
        "id": map_id,
        "nodes": [{
            "id": "node-arch",
            "title": "核心架构备忘录",
            "x": 0,
            "y": 0,
            "noteBinding": {"kind": "detachedMapNote", "mapNoteId": detached_id}
        }],
        "edges": []
    }))?;

    // Atomically promote detached note into formal Notes library.
    let promoted = store.execute("topology.detached.promoteToNote", json!({
        "mapId": map_id,
        "nodeId": "node-arch",
        "detachedId": detached_id
    }))?;

    let formal_note = &promoted["note"];
    let updated_map = &promoted["map"];
    let formal_note_id = formal_note["id"].as_str().unwrap();

    // 1. Real node title is preserved (not overwritten back to placeholder "新节点") and body retained.
    assert_eq!(formal_note["title"], "核心架构备忘录");
    assert!(formal_note["plainText"].as_str().unwrap().contains("关键架构决策内容"));
    assert_eq!(formal_note["hasAttachments"], true);
    assert_eq!(formal_note["thumbnailAttachmentId"], att_id);

    // 2. Attachment migrated to formal `attachments` table with SAME attachment_id & intact bytes on disk!
    let fetched_att = store.execute("attachment.get", json!({"id": att_id, "includeData": true}))?;
    assert_eq!(fetched_att["noteId"], formal_note_id);
    assert_eq!(fetched_att["dataBase64"], "iVBORw0KGgo=");
    let new_disk_path = dir.path().join(fetched_att["relativePath"].as_str().unwrap());
    assert!(new_disk_path.is_file(), "migrated attachment file must exist");

    // 3. Map node binding switched to linkedNote with formal_note_id.
    assert_eq!(updated_map["nodes"][0]["noteBinding"]["kind"], "linkedNote");
    assert_eq!(updated_map["nodes"][0]["noteBinding"]["noteId"], formal_note_id);

    // 4. Zero orphans: detached note row, detached_attachment metadata, and old file are all cleaned up!
    assert!(store.execute("topology.detached.get", json!({"id": detached_id})).is_err());
    let db = Connection::open(&db_path)?;
    let orphan_meta: i64 = db.query_row(
        "SELECT count(*) FROM metadata WHERE key GLOB 'detached_attachment:*'",
        [],
        |r| r.get(0),
    )?;
    assert_eq!(orphan_meta, 0, "no orphan detached_attachment metadata should remain");
    assert!(!old_disk_path.exists(), "old detached attachment file should be retired after commit");
    Ok(())
}

#[test]
fn omni_filters_pad_by_pad_folder_id_and_map_by_topology_folders_without_notes_folder_pollution() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let note_folder = store.execute("folder.create", json!({"name": "NotesFolder"}))?;
    let pad_folder = store.execute("canvas.folder.create", json!({"name": "PadFolder"}))?;
    let map_folder = store.execute("topology.folder.create", json!({"name": "MapFolder"}))?;

    let note = store.execute("note.create", json!({"title": "Alpha Note", "folderId": note_folder["id"]}))?;
    let pad_in = store.execute("canvas.create", json!({"title": "Alpha Pad In", "padFolderId": pad_folder["id"]}))?;
    let _pad_out = store.execute("canvas.create", json!({"title": "Alpha Pad Out"}))?;
    let map_in = store.execute("topology.create", json!({"title": "Alpha Map In", "folderId": map_folder["id"]}))?;
    let _map_out = store.execute("topology.create", json!({"title": "Alpha Map Out"}))?;

    // Pad category filtered by pad_folder_id matches only pad_in.
    let pad_hits = store.execute("search", json!({"mode": "omni", "category": "pad", "query": "Alpha", "folderId": pad_folder["id"]}))?;
    assert_eq!(pad_hits["total"], 1);
    assert_eq!(pad_hits["results"][0]["id"], pad_in["id"]);

    // Map category filtered by topology_folders ID matches only map_in.
    let map_hits = store.execute("search", json!({"mode": "omni", "category": "map", "query": "Alpha", "folderId": map_folder["id"]}))?;
    assert_eq!(map_hits["total"], 1);
    assert_eq!(map_hits["results"][0]["id"], map_in["id"]);

    // All category with Notes folderId must NOT wrongly filter out Pads & Maps via Notes folderId!
    let all_with_note_folder = store.execute("search", json!({"mode": "omni", "category": "all", "query": "Alpha", "folderId": note_folder["id"]}))?;
    let ids: Vec<&str> = all_with_note_folder["results"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|r| r["id"].as_str())
        .collect();
    assert!(ids.contains(&note["id"].as_str().unwrap()));
    assert!(ids.contains(&pad_in["id"].as_str().unwrap()));
    assert!(ids.contains(&map_in["id"].as_str().unwrap()));
    Ok(())
}

#[cfg(unix)]
#[test]
fn open_cli_readonly_works_in_readonly_directory_without_writes() -> Result<()> {
    use std::os::unix::fs::PermissionsExt;

    let dir = TempDir::new()?;
    let sub = dir.path().join("ro-sandbox");
    fs::create_dir_all(&sub)?;
    let db_path = sub.join("notes.sqlite");

    {
        let mut rw = AexusStore::open(&db_path)?;
        rw.execute("note.create", json!({"title": "Readonly Check", "text": "Hello sandbox"}))?;
        rw.execute("topology.create", json!({"title": "Sandbox Map"}))?;
    }

    // Make directory and database file strictly read-only.
    fs::set_permissions(&db_path, fs::Permissions::from_mode(0o444))?;
    fs::set_permissions(&sub, fs::Permissions::from_mode(0o555))?;

    let ro_result = (|| -> Result<()> {
        let mut ro = AexusStore::open_cli_readonly(&db_path)?;
        let notes = ro.execute("note.list", json!({}))?;
        assert_eq!(notes.as_array().unwrap().len(), 1);
        let search = ro.execute("search", json!({"query": "Sandbox"}))?;
        assert!(search["results"].as_array().unwrap().len() >= 2);
        let tree = ro.execute("tree.list", json!({}))?;
        assert_eq!(tree.as_array().unwrap().len(), 1);
        // Write operations must fail cleanly on a read-only store.
        assert!(ro.execute("note.create", json!({"title": "Blocked"})).is_err());
        Ok(())
    })();

    // Restore permissions so TempDir cleans up.
    let _ = fs::set_permissions(&sub, fs::Permissions::from_mode(0o755));
    let _ = fs::set_permissions(&db_path, fs::Permissions::from_mode(0o644));
    ro_result
}

#[test]
fn core_p1_cleanup_restore_nesting_purge_workspace_delete_attachment_delete_and_reorder() -> Result<()> {
    let dir = TempDir::new()?;
    let db_path = dir.path().join("p1.sqlite");
    let mut store = AexusStore::open(&db_path)?;

    // 1. attachment.delete updates hasAttachments & thumbnailAttachmentId cleanly.
    let note = store.execute("note.create", json!({"title": "With Photo", "text": "Body"}))?;
    let photo = store.execute("attachment.import", json!({
        "noteId": note["id"],
        "kind": "image",
        "filename": "pic.png",
        "mimeType": "image/png",
        "dataBase64": "iVBORw0KGgo=",
        "appendToDocument": true
    }))?;
    let before = store.execute("note.get", json!({"id": note["id"]}))?;
    assert_eq!(before["hasAttachments"], true);
    assert_eq!(before["thumbnailAttachmentId"], photo["id"]);
    store.execute("attachment.delete", json!({"id": photo["id"]}))?;
    let after = store.execute("note.get", json!({"id": note["id"]}))?;
    assert_eq!(after["hasAttachments"], false);
    assert!(after["thumbnailAttachmentId"].is_null());

    // 2. trash.restore enforces "Right cannot contain Left" for legacy trashed Note under a Page.
    let page = store.execute("pages.create", json!({"title": "Container Page"}))?;
    let child_note = store.execute("note.create", json!({"title": "Legacy Nested Note"}))?;
    store.execute("note.delete", json!({"id": child_note["id"]}))?;
    {
        let db = Connection::open(&db_path)?;
        db.execute(
            "UPDATE notes SET parent_page_id=?1 WHERE id=?2",
            rusqlite::params![page["id"].as_str().unwrap(), child_note["id"].as_str().unwrap()],
        )?;
    }
    let restored = store.execute("trash.restore", json!({"kind": "notes", "id": child_note["id"]}))?;
    assert!(restored["parentPageId"].is_null(), "Restored Note must be detached from Page ancestor");

    // 3. page purge cleans up cover file, workspace_databases.parent_page_id, cross-links, and orphan _syncedSource.
    let covers_dir = dir.path().join("Attachments/Covers");
    fs::create_dir_all(&covers_dir)?;
    let cover_rel = "Attachments/Covers/TEST-COVER.png";
    fs::write(dir.path().join(cover_rel), b"pngbytes")?;
    let p_with_cover = store.execute("pages.create", json!({
        "title": "Cover Page",
        "coverStyle": cover_rel
    }))?;
    let p_blocks = store.execute("pages.get", json!({"id": p_with_cover["id"]}))?["blocks"].clone();
    let first_block_id = p_blocks[0]["id"].as_str().unwrap().to_owned();
    let synced = store.execute("blocks.synced.create", json!({
        "pageId": p_with_cover["id"],
        "blockIds": [first_block_id]
    }))?;
    let source_id = synced["sourcePage"]["id"].as_str().unwrap().to_owned();
    let embedded_db = store.execute("pages.embedDatabase", json!({"pageId": p_with_cover["id"], "title": "Child DB"}))?;
    store.execute("pages.purge", json!({"id": p_with_cover["id"]}))?;
    assert!(!dir.path().join(cover_rel).exists(), "Unreferenced cover file must be removed on purge");
    let db_after = store.execute("workspace.database.get", json!({"id": embedded_db["id"]}))?;
    assert!(db_after["parentPageId"].is_null(), "workspace_databases.parent_page_id must be cleared");
    assert!(store.execute("pages.get", json!({"id": source_id})).is_err(), "Zero-ref _syncedSource must be GC'd");

    // 4. workspace.item.delete & workspace.database.delete clean up cross-links & reverse itemRelationsByKey.
    let db_a = store.execute("workspace.database.create", json!({"title": "DB A"}))?;
    let db_b = store.execute("workspace.database.create", json!({"title": "DB B"}))?;
    let item_a = store.execute("workspace.item.create", json!({"databaseId": db_a["id"], "title": "Item A", "linkedNoteId": note["id"]}))?;
    let item_b = store.execute("workspace.item.create", json!({"databaseId": db_b["id"], "title": "Item B"}))?;
    let rel_id = uuid::Uuid::new_v4().to_string().to_uppercase();
    store.execute("workspace.config.update", json!({
        "databaseId": db_a["id"],
        "relations": [{"id": rel_id, "name": "Rel", "targetDatabaseId": db_b["id"], "allowMultiple": true}],
        "itemRelationsByKey": {
            item_a["id"].as_str().unwrap(): { &rel_id: [item_b["id"]] }
        }
    }))?;
    store.execute("cross-link.create", json!({
        "sourceKind": "workspaceItem",
        "sourceId": item_b["id"],
        "targetKind": "note",
        "targetId": note["id"]
    }))?;
    store.execute("workspace.item.delete", json!({"id": item_b["id"]}))?;
    let cfg_a = store.execute("workspace.config.get", json!({"databaseId": db_a["id"]}))?;
    assert_eq!(cfg_a["itemRelationsByKey"][item_a["id"].as_str().unwrap()][&rel_id], json!([]));
    let links_b = store.execute("cross-link.list", json!({"kind": "workspaceItem", "id": item_b["id"]}))?;
    assert_eq!(links_b, json!([]));

    // workspace.database.delete cleans up database cross-links & reverse relations in other databases.
    store.execute("cross-link.create", json!({
        "sourceKind": "workspaceDatabase",
        "sourceId": db_b["id"],
        "targetKind": "note",
        "targetId": note["id"]
    }))?;
    store.execute("workspace.database.delete", json!({"id": db_b["id"]}))?;
    let links_db_b = store.execute("cross-link.list", json!({"kind": "workspaceDatabase", "id": db_b["id"]}))?;
    assert_eq!(links_db_b, json!([]));
    let cfg_a_after_db = store.execute("workspace.config.get", json!({"databaseId": db_a["id"]}))?;
    assert_eq!(cfg_a_after_db["relations"], json!([]));

    // note.purge clears workspace_items.linked_note_id.
    store.execute("note.purge", json!({"id": note["id"]}))?;
    let item_a_after = store.execute("workspace.item.get", json!({"id": item_a["id"]}))?;
    assert!(item_a_after["linkedNoteId"].is_null());

    // 5. canvas.reorder & topology.reorder preserve updatedAt on reordered siblings.
    let pad1 = store.execute("canvas.create", json!({"title": "Pad 1"}))?;
    let pad2 = store.execute("canvas.create", json!({"title": "Pad 2"}))?;
    let pad1_upd = pad1["updatedAt"].as_f64().unwrap();
    let pad2_upd = pad2["updatedAt"].as_f64().unwrap();
    store.execute("canvas.reorder", json!({"orderedIds": [pad2["id"], pad1["id"]]}))?;
    assert_eq!(store.execute("canvas.get", json!({"id": pad1["id"]}))?["updatedAt"].as_f64().unwrap(), pad1_upd);
    assert_eq!(store.execute("canvas.get", json!({"id": pad2["id"]}))?["updatedAt"].as_f64().unwrap(), pad2_upd);

    let map1 = store.execute("topology.create", json!({"title": "Map 1"}))?;
    let map2 = store.execute("topology.create", json!({"title": "Map 2"}))?;
    let map1_upd = map1["updatedAt"].as_f64().unwrap();
    let map2_upd = map2["updatedAt"].as_f64().unwrap();
    store.execute("topology.reorder", json!({"orderedIds": [map2["id"], map1["id"]]}))?;
    assert_eq!(store.execute("topology.get", json!({"id": map1["id"]}))?["updatedAt"].as_f64().unwrap(), map1_upd);
    assert_eq!(store.execute("topology.get", json!({"id": map2["id"]}))?["updatedAt"].as_f64().unwrap(), map2_upd);
    Ok(())
}
