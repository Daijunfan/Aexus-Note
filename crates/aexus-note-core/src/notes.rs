//! Notes repository. Transactions are owned by AexusStore, never nested here.
mod import_export;
mod import_folder;
mod indexes;
mod edit;
mod connections;
mod task_categories;
pub(crate) use connections::set_with_session as set_note_connection;
pub(crate) use edit::updated_document;
pub(crate) use import_export::export_authorized;
pub(crate) use indexes::{delete_fts as delete_note_fts, invalidate_fts_cache};

use crate::document;
use crate::util::{bool_or, new_id, next_timestamp, now, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::types::{Value as SqlValue, ValueRef};
use rusqlite::{params, params_from_iter, Connection, OptionalExtension, Row};
use serde_json::{json, Value};

pub(crate) const SUMMARY_COLUMNS: &str = "n.id,n.folder_id,n.title,n.snippet,n.is_pinned,n.is_locked,n.is_quick_note,n.is_deleted,n.deleted_at,n.created_at,n.updated_at,n.tags_json,n.has_checklist,n.has_attachments,n.has_tables,n.has_sketches,n.has_links,n.has_math,n.word_count,n.character_count,n.thumbnail_attachment_id,n.sort_order,n.parent_note_id,n.parent_page_id,n.page_trash_root_id";

pub fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "note.list" => list(conn, p),
        "note.get" => get(conn, required_str(p, "id")?),
        "note.create" => create(conn, p),
        "note.update" => update(conn, p),
        "note.pin" => pin(conn, p),
        "note.link.list" => indexes::all_links(conn),
        "note.connection.set" => connections::set(conn,p),
        "note.tags" => crate::tags::set_note_tags(conn, p),
        "note.links" | "note.outgoingLinks" => {
            let id = required_str(p, "id")?;
            let _ = summary(conn, id)?;
            links(conn, id, false)
        }
        "note.backlinks" => {
            let id = required_str(p, "id")?;
            let _ = summary(conn, id)?;
            links(conn, id, true)
        }
        "note.history" | "note.history.get" | "note.history.snapshot" |
        "note.history.restore" | "note.history.diff" => crate::history::execute(conn, op, p),
        "note.import" | "note.export" | "note.exportAll" => import_export::execute(conn, op, p),
        "note.importFolder" => import_folder::execute(conn,p),
        "folder.list" | "folder.get" | "folder.create" | "folder.update" |
        "folder.move" | "folder.delete" => crate::folders::execute(conn, op, p),
        "tag.list" | "tag.notes" | "tag.rename" | "tag.delete" => crate::tags::execute(conn, op, p),
        "smart-folder.list" | "smart-folder.get" | "smart-folder.create" | "smart-folder.update" |
        "smart-folder.delete" | "smart-folder.evaluate" => crate::smart_folders::execute(conn, op, p),
        "search" => crate::search::execute(conn, p),
        _ if op.starts_with("task.") => task_categories::execute(conn,op,p),
        _ => Err(Error::Message(format!("Unknown note operation: {op}"))),
    }
}

pub fn default_folder(conn: &Connection) -> Result<String> {
    crate::folders::default_folder(conn)
}

pub fn default_folder_if_exists(conn: &Connection) -> Result<Option<String>> {
    crate::folders::default_folder_if_exists(conn)
}

pub(crate) fn blob_column(row: &Row<'_>, index: usize) -> rusqlite::Result<Option<Vec<u8>>> {
    match row.get_ref(index)? {
        ValueRef::Null => Ok(None),
        ValueRef::Blob(bytes) | ValueRef::Text(bytes) => Ok(Some(bytes.to_vec())),
        other => Err(rusqlite::Error::InvalidColumnType(index, "document_json".into(), other.data_type())),
    }
}

pub(crate) fn summary_from_row(row: &Row<'_>) -> rusqlite::Result<Value> {
    let locked: bool = row.get(5)?;
    let tags_json: String = row.get(11)?;
    let tags: Value = if locked { json!([]) } else {
        serde_json::from_str::<Value>(&tags_json).ok().filter(Value::is_array).unwrap_or_else(|| json!([]))
    };
    Ok(json!({
        "id":row.get::<_,String>(0)?,"folderId":row.get::<_,String>(1)?,
        "title":row.get::<_,String>(2)?,"snippet":if locked {String::new()} else {row.get::<_,String>(3)?},
        "isPinned":row.get::<_,bool>(4)?,"isLocked":locked,
        "isQuickNote":row.get::<_,bool>(6)?,"isDeleted":row.get::<_,bool>(7)?,
        "deletedAt":row.get::<_,Option<f64>>(8)?,"createdAt":row.get::<_,f64>(9)?,
        "updatedAt":row.get::<_,f64>(10)?,"tags":tags,
        "hasChecklist":!locked && row.get::<_,bool>(12)?,
        "hasAttachments":!locked && row.get::<_,bool>(13)?,
        "hasTables":!locked && row.get::<_,bool>(14)?,
        "hasSketches":!locked && row.get::<_,bool>(15)?,
        "hasLinks":!locked && row.get::<_,bool>(16)?,
        "hasMath":!locked && row.get::<_,bool>(17)?,
        "wordCount":if locked {0} else {row.get::<_,i64>(18)?},
        "characterCount":if locked {0} else {row.get::<_,i64>(19)?},
        "thumbnailAttachmentId":if locked {None::<String>} else {row.get::<_,Option<String>>(20)?},
        "sortOrder":row.get::<_,i64>(21)?,
        "parentNoteId":row.get::<_,Option<String>>(22)?,
        "parentPageId":row.get::<_,Option<String>>(23)?,
        "pageTrashRootId":row.get::<_,Option<String>>(24)?
    }))
}

pub(crate) fn summary(conn: &Connection, id: &str) -> Result<Value> {
    conn.prepare_cached(&format!("SELECT {SUMMARY_COLUMNS} FROM notes n WHERE n.id=?"))?
        .query_row([id], summary_from_row)
        .optional()?.ok_or_else(|| Error::Message(format!("Note not found: {id}")))
}

const CONTENT_COLUMNS: &str = ",n.document_json,n.plain_text";

pub(crate) fn load(conn: &Connection, id: &str) -> Result<Value> {
    let mut statement = conn.prepare_cached(
        &format!("SELECT {SUMMARY_COLUMNS}{CONTENT_COLUMNS} FROM notes n WHERE n.id=?")
    )?;
    let mut rows = statement.query([id])?;
    let row = rows.next()?.ok_or_else(|| Error::Message(format!("Note not found: {id}")))?;
    with_content(row, summary_from_row(row)?)
}

fn with_content(row: &Row<'_>, mut note: Value) -> Result<Value> {
    if note["isLocked"].as_bool() == Some(true) {
        note["document"] = json!({"schemaVersion":1,"segments":[]});
        note["plainText"] = json!("");
        note["isUnlocked"] = json!(false);
    } else {
        let id = note["id"].as_str().unwrap_or_default();
        let doc = match blob_column(row, 25)? {
            Some(data) if !data.is_empty() => serde_json::from_slice::<Value>(&data)
                .map_err(|e| Error::Message(format!("Corrupted document for note {id}: {e}")))?,
            _ => document::from_text(""),
        };
        document::validate(&doc)?;
        note["document"] = doc;
        note["plainText"] = Value::String(row.get(26)?);
    }
    Ok(note)
}

pub fn get(conn: &Connection, id: &str) -> Result<Value> {
    let mut note = load(conn, id)?;
    note["outgoingLinks"] = links(conn, id, false)?;
    note["backlinks"] = links(conn, id, true)?;
    Ok(note)
}

const SIDEBAR_COLUMNS: &str = "n.id,n.folder_id,n.title,n.snippet,n.is_pinned,n.is_locked,n.is_quick_note,n.is_deleted,n.tags_json";

fn sidebar_from_row(row: &Row<'_>) -> rusqlite::Result<Value> {
    let locked: bool = row.get(5)?;
    let tags = if locked {
        Value::Array(Vec::new())
    } else {
        let raw: String = row.get(8)?;
        serde_json::from_str::<Value>(&raw).ok().filter(Value::is_array).unwrap_or_else(|| json!([]))
    };
    Ok(json!({
        "id": row.get::<_,String>(0)?, "folderId": row.get::<_,String>(1)?,
        "title": row.get::<_,String>(2)?, "snippet": if locked { String::new() } else { row.get::<_,String>(3)? },
        "isPinned": row.get::<_,bool>(4)?, "isLocked": locked,
        "isQuickNote": row.get::<_,bool>(6)?, "isDeleted": row.get::<_,bool>(7)?, "tags": tags
    }))
}

pub(crate) fn list(conn: &Connection, p: &Value) -> Result<Value> {
    list_rows(conn, p, false)
}

pub(crate) fn list_rows(conn: &Connection, p: &Value, cli: bool) -> Result<Value> {
    let mut clauses = Vec::new();
    let mut values = Vec::<SqlValue>::new();
    if bool_or(p, "deletedOnly", false) {
        clauses.push("n.is_deleted=1");
    } else if !bool_or(p, "includeDeleted", false) {
        clauses.push("n.is_deleted=0");
    }
    if let Some(folder) = optional_str(p, "folderId") {
        clauses.push("n.folder_id=?");
        values.push(folder.to_owned().into());
    }
    if let Some(id) = optional_str(p, "matchingId") {
        clauses.push("UPPER(n.id)=UPPER(?)");
        values.push(id.to_owned().into());
    }
    if let Some(ids) = p.get("matchingIds").and_then(Value::as_array) {
        clauses.push("UPPER(n.id) IN (SELECT UPPER(value) FROM json_each(?))");
        values.push(serde_json::to_string(ids)?.into());
    }
    for (key, column) in [("isPinned", "n.is_pinned=?"), ("isQuickNote", "n.is_quick_note=?"), ("isLocked", "n.is_locked=?")] {
        if let Some(flag) = p.get(key).and_then(Value::as_bool) {
            clauses.push(column);
            values.push(i64::from(flag).into());
        }
    }
    let sort = optional_str(p, "sort").unwrap_or("dateEdited");
    let ascending = optional_str(p, "direction").map(|d| d == "ascending" || d == "asc").unwrap_or(sort == "title");
    let direction = if ascending { "ASC" } else { "DESC" };
    let order = if bool_or(p, "deletedOnly", false) {
        "n.deleted_at DESC,n.updated_at DESC,n.id".to_owned()
    } else {
        match sort {
            "manual" => "n.sort_order ASC,n.updated_at DESC,n.id".to_owned(),
            "dateCreated" | "createdAt" => format!("n.is_pinned DESC,n.created_at {direction},n.id"),
            "dateEdited" | "updatedAt" => format!("n.is_pinned DESC,n.updated_at {direction},n.id"),
            // Stable title sorting below retains newest-first ties, then id.
            "title" => "n.is_pinned DESC,n.updated_at DESC,n.id".to_owned(),
            _ => return Err(Error::Message(format!("Unsupported note sort: {sort}"))),
        }
    };
    let predicate = if clauses.is_empty() { "1".into() } else { clauses.join(" AND ") };
    let offset = p.get("offset").map(|v| v.as_u64().ok_or_else(|| Error::Message("offset must be nonnegative.".into()))).transpose()?.unwrap_or(0);
    let limit = p.get("limit").map(|v| v.as_u64().ok_or_else(|| Error::Message("limit must be nonnegative.".into()))).transpose()?.unwrap_or(u64::MAX);
    let title_sort = sort == "title" && !bool_or(p, "deletedOnly", false);
    let sidebar = optional_str(p,"projection") == Some("sidebar");
    let columns = if sidebar { SIDEBAR_COLUMNS } else { SUMMARY_COLUMNS };
    // The public CLI exports whole documents, but never the editor's link or
    // unlock state. Keep RPC and desktop list projections summary-only.
    let documents = cli && p["projection"] == "documents";
    let content = if documents { CONTENT_COLUMNS } else { "" };
    let tag = if cli { optional_str(p,"exactTag") } else { None };
    let mut sql = format!("SELECT {columns}{content} FROM notes n WHERE {predicate} ORDER BY {order}");
    if !title_sort && tag.is_none() && (limit != u64::MAX || offset != 0) {
        // All filtering is in SQL. SQLite uses a negative LIMIT for no cap.
        sql.push_str(" LIMIT ? OFFSET ?");
        values.push(SqlValue::Integer(i64::try_from(limit).unwrap_or(-1)));
        values.push(SqlValue::Integer(i64::try_from(offset).unwrap_or(i64::MAX)));
    }
    let mut statement = conn.prepare_cached(&sql)?;
    let mut rows = statement.query(params_from_iter(values))?;
    let mut notes = Vec::new();
    while let Some(row) = rows.next()? {
        let note = if sidebar { sidebar_from_row(row)? } else { summary_from_row(row)? };
        if let Some(tag) = tag {
            if !note["tags"].as_array().into_iter().flatten().any(|t|t.as_str().is_some_and(|t|t.eq_ignore_ascii_case(tag))) {
                continue;
            }
        }
        notes.push(if documents { with_content(row, note)? } else { note });
    }
    if !title_sort && tag.is_none() { return Ok(Value::Array(notes)); }

    // SQLite NOCASE does not implement our Unicode folding. Fold once per
    // row and apply pagination after the stable, pinned-first title sort.
    let unpinned = |note: &Value| note["isPinned"].as_bool() != Some(true);
    let title = |note: &Value| crate::search::fold(note["title"].as_str().unwrap_or(""));
    if title_sort {
        if ascending {
            notes.sort_by_cached_key(|note| (unpinned(note), title(note)));
        } else {
            notes.sort_by_cached_key(|note| (unpinned(note), std::cmp::Reverse(title(note))));
        }
    }
    let offset = usize::try_from(offset).unwrap_or(usize::MAX);
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    Ok(Value::Array(notes.into_iter().skip(offset).take(limit).collect()))
}

fn initial_document(p: &Value) -> Result<Value> {
    if let Some(doc) = p.get("document") {
        document::validate(doc)?;
        return Ok(doc.clone());
    }
    let title = p.get("title").map(|value|value.as_str().ok_or_else(||Error::Message("title must be a string.".into()))).transpose()?.unwrap_or("");
    let mut doc = if let Some(markdown) = p.get("markdown") {
        let markdown = markdown.as_str().ok_or_else(||Error::Message("markdown must be a string.".into()))?;
        let input = if title.is_empty() || markdown.trim().starts_with("# ") {markdown.to_owned()}
            else if markdown.is_empty() {format!("# {title}")} else {format!("# {title}\n\n{markdown}")};
        document::from_markdown(&input)
    } else if let Some(text) = p.get("text") {
        let text = text.as_str().ok_or_else(||Error::Message("text must be a string.".into()))?;
        document::from_text(&if title.is_empty() { text.to_owned() } else { format!("{title}\n{text}") })
    } else {
        document::from_text(title)
    };
    if !title.is_empty() && p.get("markdown").is_none() {
        if let Some(paragraph) = doc["segments"][0]["richText"]["paragraphs"].as_array_mut().and_then(|paragraphs| paragraphs.first_mut()) {
            paragraph["style"] = json!("title");
        }
    }
    Ok(doc)
}

fn create(conn: &Connection, p: &Value) -> Result<Value> {
    create_with_options(conn, p, false)
}

pub(super) fn create_with_options(conn: &Connection, p: &Value, defer_links: bool) -> Result<Value> {
    let id = optional_str(p, "id").map(str::to_owned).unwrap_or_else(new_id);
    uuid::Uuid::parse_str(&id).map_err(|_| Error::Message("Note id must be a UUID.".into()))?;
    let folder = optional_str(p, "folderId").map(str::to_owned).map(Ok).unwrap_or_else(|| default_folder(conn))?;
    let _ = crate::folders::get(conn, &folder)?;
    let mut doc = initial_document(p)?;
    crate::page_tree::redact_locked_subpage_links(conn, &mut doc)?;
    let metrics = document::analyze(&doc)?;
    let title = metrics["title"].as_str().unwrap_or("New Note");
    let timestamp = now();
    let order: i64 = conn.query_row("SELECT COALESCE(MAX(sort_order),-1)+1 FROM notes WHERE folder_id=? AND is_deleted=0", [&folder], |row| row.get(0))?;
    conn.execute(
        "INSERT INTO notes(id,folder_id,title,snippet,document_json,plain_text,tags_json,has_checklist,has_attachments,has_tables,has_sketches,has_links,has_math,word_count,character_count,thumbnail_attachment_id,created_at,updated_at,is_pinned,is_quick_note,sort_order) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        params![
            id,
            folder,
            title,
            metrics["snippet"].as_str().unwrap_or(""),
            serde_json::to_vec(&doc)?,
            metrics["plainText"].as_str().unwrap_or(""),
            serde_json::to_string(&metrics["tags"])?,
            metrics["hasChecklist"].as_bool().unwrap_or(false),
            metrics["hasAttachments"].as_bool().unwrap_or(false),
            metrics["hasTables"].as_bool().unwrap_or(false),
            metrics["hasSketches"].as_bool().unwrap_or(false),
            metrics["hasLinks"].as_bool().unwrap_or(false),
            metrics["hasMath"].as_bool().unwrap_or(false),
            metrics["wordCount"].as_i64().unwrap_or(0),
            metrics["characterCount"].as_i64().unwrap_or(0),
            metrics["thumbnailAttachmentId"].as_str(),
            timestamp,
            timestamp,
            bool_or(p,"isPinned",false),
            bool_or(p,"isQuickNote",false),
            order,
        ],
    )?;
    indexes::refresh_content(conn, &id, &doc, &metrics, false, true, defer_links)?;
    if !defer_links && title != "New Note" {
        indexes::refresh_incoming(conn, &id, None, Some(title))?;
    }
    if p.get("parentNoteId").is_some() || p.get("parentPageId").is_some() || p.get("parent").is_some() {
        move_explicit(conn, &id, p)?;
    }
    if p.get("tags").is_some() {
        crate::tags::set_note_tags(conn, &json!({"id":id,"tags":p["tags"]}))?;
    }
    get(conn, &id)
}

fn update(conn: &Connection, p: &Value) -> Result<Value> {
    let id = required_str(p, "id")?;
    let before = summary(conn, id)?;
    crate::util::check_expected(p,"note",id,before["updatedAt"].as_f64().unwrap_or(0.0))?;
    if edit::CONTENT_FIELDS.iter().any(|key| p.get(*key).is_some()) {
        if before["isLocked"].as_bool() == Some(true) {
            return Err(Error::Message("A password is required to edit a locked note.".into()));
        }
        let doc = updated_document(p,load(conn,id)?["document"].take())?;
        write_content(conn,id,&doc,false)?;
    }
    for (key, sql) in [
        ("isPinned", "UPDATE notes SET is_pinned=?,updated_at=? WHERE id=?"),
        ("isQuickNote", "UPDATE notes SET is_quick_note=?,updated_at=? WHERE id=?"),
    ] {
        if let Some(value) = p.get(key) {
            let flag = value.as_bool().ok_or_else(|| Error::Message(format!("{key} must be a boolean.")))?;
            conn.execute(sql, params![flag,next_note_timestamp(conn,id)?,id])?;
        }
    }
    let placement = ["folderId","parentNoteId","parentPageId","parent"].iter().any(|key|p.get(*key).is_some());
    if placement {
        move_explicit(conn,id,p)?;
    } else if let Some(order) = p.get("sortOrder") {
        let order = order.as_i64().ok_or_else(|| Error::Message("sortOrder must be an integer.".into()))?;
        conn.execute("UPDATE notes SET sort_order=?,updated_at=? WHERE id=?",params![order,next_note_timestamp(conn,id)?,id])?;
    }
    get(conn,id)
}

fn move_explicit(conn: &Connection, id: &str, p: &Value) -> Result<()> {
    let mut placement = p.clone();
    if let Some(object)=placement.as_object_mut() { object.remove("expectedUpdatedAt"); }
    placement["id"] = json!(id);
    placement["kind"] = json!("notes");
    crate::page_tree::execute(conn, "tree.move", &placement)?;
    Ok(())
}

fn pin(conn: &Connection, p: &Value) -> Result<Value> {
    let id = required_str(p, "id")?;
    let note = summary(conn, id)?;
    crate::util::check_expected(p,"note",id,note["updatedAt"].as_f64().unwrap_or(0.0))?;
    let pinned = match p.get("isPinned") {
        Some(value) => value.as_bool().ok_or_else(||Error::Message("isPinned must be a boolean.".into()))?,
        None => note["isPinned"].as_bool()!=Some(true),
    };
    conn.execute("UPDATE notes SET is_pinned=?,updated_at=? WHERE id=?", params![pinned,next_timestamp(note["updatedAt"].as_f64().unwrap_or(0.0))?,id])?;
    get(conn, id)
}

fn next_note_timestamp(conn: &Connection, id: &str) -> Result<f64> {
    let previous: f64 = conn.query_row("SELECT updated_at FROM notes WHERE id=?", [id], |row| row.get(0))?;
    next_timestamp(previous)
}

pub fn save_document(conn: &Connection, id: &str, document: &Value) -> Result<Value> {
    write_content(conn, id, document, false)?;
    get(conn, id)
}

pub(crate) fn write_content(conn: &Connection, id: &str, doc: &Value, allow_deleted: bool) -> Result<()> {
    let current = summary(conn, id)?;
    if current["isLocked"].as_bool() == Some(true) {
        return Err(Error::Message("A password is required to edit a locked note.".into()));
    }
    if !allow_deleted && current["isDeleted"].as_bool() == Some(true) {
        return Err(Error::Message("Cannot edit a deleted note.".into()));
    }
    let mut redacted;
    let doc = if crate::page_tree::has_note_subpage_link(doc) {
        redacted = doc.clone();
        crate::page_tree::redact_locked_subpage_links(conn, &mut redacted)?;
        &redacted
    } else {
        doc
    };
    let mut metrics = document::analyze(doc)?;
    let (attachment_count, thumbnail): (i64, Option<String>) = conn.query_row(
        "SELECT COUNT(*),(SELECT id FROM attachments WHERE note_id=? AND kind IN('image','sketch') ORDER BY created_at LIMIT 1) FROM attachments WHERE note_id=?",
        params![id,id], |row| Ok((row.get(0)?,row.get(1)?)),
    )?;
    if attachment_count > 0 { metrics["hasAttachments"] = json!(true); }
    let existing_thumb = current["thumbnailAttachmentId"]
        .as_str()
        .filter(|tid| {
            conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM attachments WHERE id=?1 AND note_id=?2)",
                params![tid, id],
                |row| row.get::<_, bool>(0),
            )
            .unwrap_or(false)
        })
        .map(str::to_owned);
    let thumbnail = existing_thumb
        .or(thumbnail)
        .or_else(|| metrics["thumbnailAttachmentId"].as_str().map(str::to_owned));
    let empty_body = metrics["plainText"].as_str().unwrap_or("").trim().is_empty()
        && !["hasAttachments","hasTables","hasSketches"].iter().any(|key| metrics[*key].as_bool() == Some(true));
    if empty_body {
        let old = conn.query_row("SELECT document_json FROM notes WHERE id=?", [id], |row| blob_column(row,0))?;
        if old.as_ref().is_some_and(|bytes| !bytes.is_empty() && serde_json::from_slice::<Value>(bytes).ok().is_none_or(|value| document::validate(&value).is_err())) {
            return Err(Error::Message(format!("Refused to overwrite corrupted document data for note {id}.")));
        }
    }
    let written = conn.execute(
        "UPDATE notes SET title=?,snippet=?,document_json=?,plain_text=?,tags_json=?,has_checklist=?,has_attachments=?,has_tables=?,has_sketches=?,has_links=?,has_math=?,word_count=?,character_count=?,thumbnail_attachment_id=?,updated_at=? WHERE id=? AND is_locked=0",
        params![
            metrics["title"].as_str().unwrap_or("New Note"),metrics["snippet"].as_str().unwrap_or(""),
            serde_json::to_vec(doc)?,metrics["plainText"].as_str().unwrap_or(""),serde_json::to_string(&metrics["tags"])?,
            metrics["hasChecklist"].as_bool().unwrap_or(false),metrics["hasAttachments"].as_bool().unwrap_or(false),
            metrics["hasTables"].as_bool().unwrap_or(false),metrics["hasSketches"].as_bool().unwrap_or(false),
            metrics["hasLinks"].as_bool().unwrap_or(false),metrics["hasMath"].as_bool().unwrap_or(false),
            metrics["wordCount"].as_i64().unwrap_or(0),metrics["characterCount"].as_i64().unwrap_or(0),
            thumbnail,next_timestamp(current["updatedAt"].as_f64().unwrap_or(0.0))?,id
        ],
    )?;
    if written != 1 {
        return Err(Error::Message(format!("Could not update unlocked note {id}.")));
    }
    let deleted = current["isDeleted"].as_bool() == Some(true);
    indexes::refresh_content(conn, id, doc, &metrics, deleted, false, false)?;
    if !deleted && current["title"] != metrics["title"] {
        indexes::refresh_incoming(conn, id, current["title"].as_str(), metrics["title"].as_str())?;
        crate::page_tree::sync_subpage_link_title(
            conn,
            "notes",
            id,
            current["parentNoteId"].as_str(),
            metrics["title"].as_str().unwrap_or("New Note"),
            false,
        )?;
    }
    Ok(())
}

pub fn refresh_indexes(conn: &Connection, id: &str) -> Result<()> {
    indexes::refresh(conn, id)
}

pub(crate) fn links(conn: &Connection, id: &str, incoming: bool) -> Result<Value> {
    indexes::links(conn, id, incoming)
}

/// The caller supplies the session-aware projection, never encrypted document bytes.
pub(crate) fn elements(conn: &Connection, note: &Value) -> Result<Value> {
    if note["isDeleted"] == true || (note["isLocked"] == true && note["isUnlocked"] != true) {
        return Ok(json!([]));
    }
    let mut images = conn.prepare_cached(
        "SELECT id,filename,mime_type FROM attachments WHERE note_id=?1 AND (kind='image' OR mime_type LIKE 'image/%')"
    )?;
    let images = images.query_map([required_str(note, "id")?], |r| {
        Ok((r.get::<_,String>(0)?.to_ascii_uppercase(), (r.get::<_,String>(1)?,r.get::<_,String>(2)?)))
    })?.collect::<rusqlite::Result<std::collections::HashMap<_,_>>>()?;
    let mut result = Vec::new();
    for segment in note["document"]["segments"].as_array().into_iter().flatten() {
        for paragraph in segment["richText"]["paragraphs"].as_array().into_iter().flatten() {
            let Some(id) = optional_str(paragraph, "id").filter(|s| !s.is_empty()) else { continue };
            let text = document::paragraph_text(paragraph);
            let text = text.trim();
            if text.is_empty() { continue; }
            result.push(json!({"elementKind":"text","elementId":id,"style":paragraph["style"],
                "label":document::prefix(text,64),"preview":document::prefix(text,120)}));
        }
        let Some(image) = segment.get("attachment").or_else(|| segment.get("image")) else { continue };
        let Some(id) = optional_str(image, "id") else { continue };
        let metadata = image.get("attachment").unwrap_or(image);
        let Some(asset) = optional_str(image, "attachmentId").or_else(|| optional_str(metadata, "id")) else { continue };
        let stored = images.get(&asset.to_ascii_uppercase());
        let mime = stored.map(|(_,mime)| mime.as_str()).or_else(|| optional_str(metadata,"mimeType"));
        if stored.is_none() && segment.get("image").is_none() && metadata["kind"] != "image"
            && !mime.is_some_and(|m| m.starts_with("image/")) { continue; }
        let name = stored.map(|(name,_)| name.as_str()).or_else(|| optional_str(metadata,"filename"))
            .filter(|name| !name.trim().is_empty()).unwrap_or("Image");
        result.push(json!({"elementKind":"image","elementId":id,"attachmentId":asset,
            "label":name,"mimeType":mime,"preview":mime.unwrap_or("image")}));
    }
    Ok(Value::Array(result))
}
