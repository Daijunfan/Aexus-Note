//! Metadata snapshots, diagnostics, and transient multi-entity search.
mod diagnostics;
mod index;
mod locations;
mod sources;

use crate::util::bool_or;
use crate::{Error, Result};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};
use std::path::Path;

pub(crate) fn status(conn: &Connection, path: &Path, doctor: bool, warnings: &[String]) -> Result<Value> {
    let schema: i64 = conn.query_row("PRAGMA user_version",[],|row| row.get(0))?;
    let journal: String = conn.query_row("PRAGMA journal_mode",[],|row| row.get(0))?;
    let data_version: i64 = conn.query_row("PRAGMA data_version",[],|row| row.get(0))?;
    let attachments = if path == Path::new(":memory:") && std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none() {
        None
    } else { Some(crate::asset_files::root(conn)?.to_string_lossy().into_owned()) };
    let mut value = json!({"schemaVersion":schema,"databasePath":path.to_string_lossy(),"attachmentsPath":attachments,
        "journalMode":journal,"dataVersion":data_version,"counts":counts(conn)?,"warnings":warnings});
    if doctor { diagnostics::append(conn,path,&mut value)?; }
    Ok(value)
}

pub(crate) fn snapshot(conn: &Connection, p: &Value, revision: u64) -> Result<Value> {
    let default_id = conn.query_row("SELECT value FROM metadata WHERE key='default_notes_folder_id'",[],|row| crate::notes::blob_column(row,0)).optional()?.flatten()
        .map(|bytes| String::from_utf8(bytes).map_err(|_| Error::Message("Default folder metadata is not UTF-8.".into()))).transpose()?;
    let folders = crate::folders::list(conn)?;
    if p["projection"].as_str() == Some("sidebar") {
        let options = json!({
            "projection":"sidebar", "includeDeleted":bool_or(p,"includeDeleted",false),
            "sort":p["sort"], "direction":p["direction"]
        });
        let mut result = json!({"defaultFolderId":default_id});
        result["folders"] = folders;
        result["notes"] = crate::notes::list(conn,&options)?;
        return Ok(result);
    }
    let notes = crate::notes::list(conn,&json!({"includeDeleted":bool_or(p,"includeDeleted",false)}))?;
    let pages = page_summaries(conn,bool_or(p,"includeDeleted",false))?;
    Ok(json!({"folders":folders,"notes":notes,"pages":pages,"defaultFolderId":default_id,
        "smartFolders":crate::smart_folders::list(conn)?,"tags":crate::tags::list(conn)?,
        "counts":counts(conn)?,"revision":revision}))
}

pub(crate) fn invalidate_search(conn: &Connection) -> Result<()> {
    index::invalidate(conn)
}

pub(crate) fn complete_search(
    conn: &Connection, p: &Value, result: &mut Value, client: crate::Client,
) -> Result<()> {
    // CLI CoreCommands applies --folder only to the Notes and attachment
    // phase. Its later Page, item, MindMap and Pad scans span all folders.
    if client == crate::Client::PublicCli && p.get("folderId").is_some() {
        let mut catalog_options = p.clone();
        catalog_options["folderId"] = Value::Null;
        return index::complete(conn, &catalog_options, result);
    }
    index::complete(conn, p, result)
}

pub(super) const VISIBLE_PAGE: &str = "p.is_template=0 AND CASE WHEN json_valid(p.properties_json) THEN COALESCE(json_extract(p.properties_json,'$._syncedSource'),'') ELSE '' END<>'true'";

pub(super) fn page_summaries(conn: &Connection, include_deleted: bool) -> Result<Vec<Value>> {
    let active = if include_deleted {""} else {" AND p.is_deleted=0"};
    let sql = format!("SELECT p.id,p.parent_page_id,p.parent_note_id,p.folder_id,p.title,p.icon,p.cover_style,
        p.is_favorite,p.is_template,p.is_full_width,p.is_deleted,p.properties_json,p.linked_note_id,
        p.sort_order,p.created_at,p.updated_at,p.page_trash_root_id
        FROM block_pages p WHERE {VISIBLE_PAGE}{active}
        AND (p.linked_note_id IS NULL OR EXISTS(SELECT 1 FROM notes n WHERE n.id=p.linked_note_id AND n.is_locked=0 AND n.is_deleted=0))
        ORDER BY p.sort_order,p.created_at,p.id");
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map([],|row| {
        let properties: String = row.get(11)?;
        let properties: Value = serde_json::from_str(&properties).map_err(|error| rusqlite::Error::FromSqlConversionFailure(11,rusqlite::types::Type::Text,Box::new(error)))?;
        Ok(json!({"id":row.get::<_,String>(0)?,"parentPageId":row.get::<_,Option<String>>(1)?,
            "parentNoteId":row.get::<_,Option<String>>(2)?,"folderId":row.get::<_,Option<String>>(3)?,
            "title":row.get::<_,String>(4)?,"icon":row.get::<_,String>(5)?,"coverStyle":row.get::<_,Option<String>>(6)?,
            "isFavorite":row.get::<_,bool>(7)?,"isTemplate":row.get::<_,bool>(8)?,
            "isFullWidth":row.get::<_,bool>(9)?,"isDeleted":row.get::<_,bool>(10)?,"properties":properties,
            "linkedNoteId":row.get::<_,Option<String>>(12)?,"sortOrder":row.get::<_,i64>(13)?,
            "createdAt":row.get::<_,f64>(14)?,"updatedAt":row.get::<_,f64>(15)?,
            "pageTrashRootId":row.get::<_,Option<String>>(16)?}))
    })?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

fn counts(conn: &Connection) -> Result<Value> {
    let mut result = json!({});
    for (key,table,predicate) in [
        ("notes","notes","is_deleted=0"),("deletedNotes","notes","is_deleted=1"),
        ("lockedNotes","notes","is_deleted=0 AND is_locked=1"),("pinnedNotes","notes","is_deleted=0 AND is_pinned=1"),
        ("folders","folders","1"),("attachments","attachments","1"),("noteLinks","note_links","1"),
        ("workspaceDatabases","workspace_databases","1"),("workspaceItems","workspace_items","1"),
        ("mindMaps","mindmap_documents","1"),("drawioDiagrams","drawio_diagrams","1"),
        ("topology","topology_maps","1"),("crossLinks","entity_cross_links","1"),
    ] {
        let count: i64 = conn.query_row(&format!("SELECT COUNT(*) FROM {table} WHERE {predicate}"),[],|row| row.get(0))?;
        result[key] = json!(count);
    }
    let pages: i64 = conn.query_row(&format!("SELECT COUNT(*) FROM block_pages p WHERE {VISIBLE_PAGE} AND p.is_deleted=0"),[],|row| row.get(0))?;
    result["blockPages"] = json!(pages);
    result["pages"] = json!(pages);
    result["canvases"] = result["drawioDiagrams"].clone();
    result["tags"] = json!(crate::tags::list(conn)?.as_array().map(Vec::len).unwrap_or(0));
    Ok(result)
}

/// The caller treats doctor with pruneLinks=true as a mutating request.
pub(crate) fn doctor(conn: &Connection, path: &Path, payload: &Value, warnings: &[String]) -> Result<Value> {
    let prune = match payload.get("pruneLinks") {
        None => false,
        Some(Value::Bool(value)) => *value,
        Some(_) => return Err(Error::Message("pruneLinks must be a boolean.".into())),
    };
    let removed = if prune { diagnostics::prune(conn)? } else { Vec::new() };
    let mut result = status(conn,path,true,warnings)?;
    if prune {
        result["prunedCrossLinks"] = json!(removed.len());
        result["brokenCrossLinks"] = json!(removed);
    }
    Ok(result)
}
