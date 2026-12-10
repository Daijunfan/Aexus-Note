//! Fixed-clock regressions for the manager's isolated core test run.
use crate::{asset_files, util::new_id, AexusStore, Result};
use rusqlite::params;
use serde_json::json;
use std::fs;
use tempfile::TempDir;

const NOW: f64 = 1_700_000_000.0;
const CUTOFF: f64 = NOW - 30.0 * 86_400.0;

fn isolated(dir: &TempDir) -> Result<AexusStore> {
    assert!(
        std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none_or(|raw| raw.is_empty()),
        "The retention fixture must run without an attachment override",
    );
    let store = AexusStore::open(dir.path().join("aexus_notes.sqlite"))?;
    let assets = asset_files::root(&store.conn)?;
    assert_eq!(assets.parent().and_then(|p| p.canonicalize().ok()), Some(dir.path().canonicalize()?));
    fs::create_dir_all(&assets)?;
    Ok(store)
}

fn note(store: &mut AexusStore, title: &str) -> Result<String> {
    let id = new_id();
    store.execute("note.create", json!({"id":id,"text":title}))?;
    Ok(id)
}

fn trashed(store: &mut AexusStore, title: &str, when: Option<f64>) -> Result<String> {
    let id = note(store, title)?;
    store.execute("note.delete", json!({"id":id}))?;
    store.conn.execute("UPDATE notes SET deleted_at=?1 WHERE id=?2", params![when,id])?;
    Ok(id)
}

fn attachment(store: &AexusStore, owner: &str, path: &str) -> Result<()> {
    store.conn.execute(
        "INSERT INTO attachments(id,note_id,kind,filename,mime_type,byte_size,relative_path,created_at)
         VALUES(?1,?2,'file',?3,'application/octet-stream',4,?3,?4)",
        params![new_id(), owner, path, NOW],
    )?;
    Ok(())
}

fn count(store: &AexusStore, sql: &str, id: &str) -> Result<i64> {
    Ok(store.conn.query_row(sql, [id], |row| row.get(0))?)
}

const NOTE: &str = "SELECT COUNT(*) FROM notes WHERE id=?1";
const FTS: &str = "SELECT COUNT(*) FROM notes_fts WHERE note_id=?1";
const ASSETS: &str = "SELECT COUNT(*) FROM attachments WHERE note_id=?1";

fn stale_indexes(store: &AexusStore, id: &str) -> Result<()> {
    store.conn.execute(
        "INSERT INTO notes_fts(note_id,title,plain_text,tags,ocr_text) VALUES(?1,'stale','','','')",
        [id],
    )?;
    store.conn.execute(
        "INSERT INTO note_tasks_index(note_id,paragraph_id,title) VALUES(?1,?2,'stale task')",
        params![id, new_id()],
    )?;
    Ok(())
}

#[test]
fn strict_boundary_mixed_tree_and_read_only_routes() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let mut store = isolated(&dir)?;
    let expired = trashed(&mut store, "expired", Some(CUTOFF - 1.0))?;
    let boundary = trashed(&mut store, "exactly thirty days", Some(CUTOFF))?;
    let younger = trashed(&mut store, "not yet", Some(CUTOFF + 1.0))?;
    let unknown = trashed(&mut store, "unknown date", None)?;
    let restored = trashed(&mut store, "restored", Some(CUTOFF - 2.0))?;
    store.execute("note.restore", json!({"id":restored}))?;
    let active = note(&mut store, "active with a legacy stale timestamp")?;
    store.conn.execute("UPDATE notes SET deleted_at=?1 WHERE id=?2", params![CUTOFF-2.0, active])?;

    // A deleted mixed tree is not a unit of permanent removal. The surviving
    // page and younger child detach by FK even if the old group ID matches.
    let page = new_id();
    store.conn.execute(
        "INSERT INTO block_pages(id,title,is_deleted,parent_note_id,page_trash_root_id,created_at,updated_at)
         VALUES(?1,'page',1,?2,?2,?3,?3)",
        params![page, expired, CUTOFF-5.0],
    )?;
    store.conn.execute(
        "UPDATE notes SET parent_note_id=?1,page_trash_root_id=?1 WHERE id=?2",
        params![expired, younger],
    )?;
    assert!(store.execute("trash.expireNotes", json!({"now":NOW+100.0})).is_err());
    assert!(super::expire_notes(&store.conn, NOW).is_err());
    assert!(store.expire_deleted_notes_at(f64::NAN).is_err());
    for op in ["status", "doctor"] {
        assert_eq!(store.execute(op, json!({}))?["counts"]["deletedNotes"], 4);
    }
    let before = store.projection_revision();
    let result = store.expire_deleted_notes_at(NOW)?;
    assert_eq!(result["purgedNoteIds"], json!([expired]));
    assert_eq!(result["count"], 1);
    assert!(store.projection_revision() > before);
    assert_eq!(count(&store, NOTE, &expired)?, 0);
    for id in [&boundary, &younger, &unknown] {
        assert_eq!(count(&store, "SELECT COUNT(*) FROM notes WHERE id=?1
            AND is_deleted=1 AND parent_note_id IS NULL", id)?, 1);
    }
    for id in [&restored, &active] {
        assert_eq!(count(&store, "SELECT COUNT(*) FROM notes WHERE id=?1 AND is_deleted=0", id)?, 1);
        assert_eq!(count(&store, FTS, id)?, 1);
    }
    assert_eq!(count(&store, "SELECT COUNT(*) FROM block_pages WHERE id=?1
        AND is_deleted=1 AND parent_note_id IS NULL", &page)?, 1);
    let committed = store.projection_revision();
    assert_eq!(store.expire_deleted_notes_at(NOW)?["count"], 0);
    assert_eq!(store.projection_revision(), committed);
    assert_eq!(store.expire_deleted_notes_at(NOW + 1.0)?["purgedNoteIds"], json!([boundary]));
    assert_eq!(count(&store, NOTE, &younger)?, 1);
    Ok(())
}

#[test]
fn shared_attachments_survive_and_stale_indexes_are_retired() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let mut store = isolated(&dir)?;
    let expired = trashed(&mut store, "owner", Some(CUTOFF - 1.0))?;
    let survivor = note(&mut store, "survivor")?;
    let root = asset_files::root(&store.conn)?;
    let shared = ["shared.bin", "template.bin", "detached.bin"];
    for path in shared.into_iter().chain(["unique.bin"]) {
        fs::write(root.join(path), b"data")?;
        attachment(&store, &expired, path)?;
    }
    attachment(&store, &survivor, "Attachments/shared.bin")?;
    let template = json!({"attachments":[{"relativePath":"template.bin"}]});
    store.conn.execute(
        "INSERT INTO templates(id,name,icon,description,document_json) VALUES(?1,'test','','',?2)",
        params![new_id(), serde_json::to_vec(&template)?],
    )?;
    store.conn.execute(
        "INSERT INTO metadata(key,value) VALUES(?1,?2)",
        params![format!("detached_attachment:{}", new_id()),
            serde_json::to_vec(&json!({"relativePath":"detached.bin"}))?],
    )?;
    stale_indexes(&store, &expired)?;
    assert_eq!(count(&store, FTS, &expired)?, 1);
    assert_eq!(store.expire_deleted_notes_at(NOW)?["count"], 1);
    assert_eq!(count(&store, FTS, &expired)?, 0);
    assert_eq!(count(&store, "SELECT COUNT(*) FROM note_tasks_index WHERE note_id=?1", &expired)?, 0);
    assert_eq!(count(&store, ASSETS, &expired)?, 0);
    assert_eq!(count(&store, ASSETS, &survivor)?, 1);
    assert_eq!(count(&store, FTS, &survivor)?, 1);
    assert!(!root.join("unique.bin").try_exists()?);
    for path in shared {
        assert_eq!(fs::read(root.join(path))?, b"data");
    }
    Ok(())
}

#[test]
fn invalid_attachment_aborts_the_whole_batch_before_file_cleanup() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let mut store = isolated(&dir)?;
    let first = trashed(&mut store, "first", Some(CUTOFF - 2.0))?;
    let second = trashed(&mut store, "second", Some(CUTOFF - 1.0))?;
    let file = asset_files::root(&store.conn)?.join("retained.bin");
    fs::write(&file, b"data")?;
    attachment(&store, &first, "retained.bin")?;
    attachment(&store, &second, "../invalid.bin")?;
    stale_indexes(&store, &first)?;
    let before = store.projection_revision();
    assert!(store.expire_deleted_notes_at(NOW).is_err());
    assert!(store.conn.is_autocommit());
    assert_eq!(store.projection_revision(), before);
    for id in [&first, &second] {
        assert_eq!(count(&store, NOTE, id)?, 1);
        assert_eq!(count(&store, ASSETS, id)?, 1);
    }
    assert_eq!(count(&store, FTS, &first)?, 1);
    assert_eq!(fs::read(file)?, b"data");
    Ok(())
}
