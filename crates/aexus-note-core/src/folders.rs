//! User folders, including the protected default folder and mixed-tree deletion.
use crate::util::{new_id, now, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};
use std::collections::HashSet;

const COLUMNS: &str = "id,name,parent_id,icon,color_hex,sort_order,sort_preference,created_at,updated_at";
const DEFAULT_KEY: &str = "default_notes_folder_id";

pub fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "folder.list" => list(conn),
        "folder.get" => get(conn, required_str(p, "id")?),
        "folder.create" => create(conn, p),
        "folder.update" | "folder.move" => update(conn, p),
        "folder.delete" => delete(conn, p),
        _ => Err(Error::Message(format!("Unknown folder operation: {op}"))),
    }
}

fn map(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({
        "id":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?,
        "parentId":row.get::<_,Option<String>>(2)?,"icon":row.get::<_,String>(3)?,
        "colorHex":row.get::<_,Option<String>>(4)?,"sortOrder":row.get::<_,i64>(5)?,
        "sortPreference":row.get::<_,Option<String>>(6)?,
        "createdAt":row.get::<_,f64>(7)?,"updatedAt":row.get::<_,f64>(8)?
    }))
}

pub fn get(conn: &Connection, id: &str) -> Result<Value> {
    conn.query_row(&format!("SELECT {COLUMNS} FROM folders WHERE id=?"), [id], map)
        .optional()?.ok_or_else(|| Error::Message(format!("Folder not found: {id}")))
}

pub(crate) fn list(conn: &Connection) -> Result<Value> {
    let mut statement = conn.prepare(&format!("SELECT {COLUMNS} FROM folders ORDER BY sort_order,created_at,id"))?;
    let rows = statement.query_map([], map)?;
    Ok(Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?))
}

/// Pure read-only lookup for the default Notes folder ID.
/// Never inserts rows or metadata, making it safe inside `BEGIN DEFERRED` read transactions.
pub(crate) fn default_folder_if_exists(conn: &Connection) -> Result<Option<String>> {
    let stored = conn
        .query_row("SELECT value FROM metadata WHERE key=?", [DEFAULT_KEY], |row| crate::notes::blob_column(row, 0))
        .optional()?
        .flatten();
    if let Some(id) = stored.and_then(|data| String::from_utf8(data).ok()) {
        let exists: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM folders WHERE id=?)", [&id], |row| row.get(0))?;
        if exists {
            return Ok(Some(id));
        }
    }
    conn.query_row(
        "SELECT id FROM folders WHERE name='Notes' AND parent_id IS NULL ORDER BY sort_order,created_at LIMIT 1",
        [],
        |row| row.get(0),
    )
    .optional()
    .map_err(Into::into)
}

pub(crate) fn default_folder(conn: &Connection) -> Result<String> {
    let stored = conn.query_row("SELECT value FROM metadata WHERE key=?", [DEFAULT_KEY], |row| crate::notes::blob_column(row,0)).optional()?.flatten();
    if let Some(id) = stored.and_then(|data| String::from_utf8(data).ok()) {
        let exists: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM folders WHERE id=?)", [&id], |row| row.get(0))?;
        if exists { return Ok(id); }
    }
    let existing: Option<String> = conn.query_row(
        "SELECT id FROM folders WHERE name='Notes' AND parent_id IS NULL ORDER BY sort_order,created_at LIMIT 1",
        [], |row| row.get(0),
    ).optional()?;
    let id = if let Some(id) = existing { id } else {
        let id = new_id();
        let order: i64 = conn.query_row("SELECT COALESCE(MAX(sort_order),-1)+1 FROM folders", [], |row| row.get(0))?;
        let timestamp = now();
        conn.execute("INSERT INTO folders(id,name,sort_order,created_at,updated_at) VALUES(?,'Notes',?,?,?)", params![id,order,timestamp,timestamp])?;
        id
    };
    conn.execute("INSERT INTO metadata(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", params![DEFAULT_KEY,id.as_bytes()])?;
    Ok(id)
}

fn create(conn: &Connection, p: &Value) -> Result<Value> {
    let name = p.get("name").and_then(Value::as_str).ok_or_else(|| Error::Message("Folder name must be a string.".into()))?.trim();
    let parent = optional_str(p, "parentId");
    if let Some(parent) = parent { let _ = get(conn, parent)?; }
    let id = optional_str(p, "id").map(str::to_owned).unwrap_or_else(new_id);
    uuid::Uuid::parse_str(&id).map_err(|_| Error::Message("Folder id must be a UUID.".into()))?;
    let order: i64 = if let Some(order) = p.get("sortOrder") {
        order.as_i64().ok_or_else(|| Error::Message("sortOrder must be an integer.".into()))?
    } else {
        conn.query_row("SELECT COALESCE(MAX(sort_order),-1)+1 FROM folders", [], |row| row.get(0))?
    };
    let preference = sort_preference(p.get("sortPreference"))?;
    let timestamp = now();
    conn.execute(
        "INSERT INTO folders(id,name,parent_id,icon,color_hex,sort_order,sort_preference,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
        params![id,if name.is_empty() {"New Folder"} else {name},parent,optional_str(p,"icon").unwrap_or("folder"),optional_str(p,"colorHex"),order,preference,timestamp,timestamp],
    )?;
    get(conn, &id)
}

fn sort_preference(value: Option<&Value>) -> Result<Option<&str>> {
    match value {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(raw)) if ["manual","dateEdited","dateCreated","title"].contains(&raw.as_str()) => Ok(Some(raw)),
        _ => Err(Error::Message("Invalid folder sortPreference.".into())),
    }
}

fn validate_parent(conn: &Connection, id: &str, parent: Option<&str>) -> Result<()> {
    let mut cursor = parent.map(str::to_owned);
    let mut seen = HashSet::from([id.to_owned()]);
    while let Some(candidate) = cursor {
        if !seen.insert(candidate.clone()) { return Err(Error::Message("Moving this folder would create a parent cycle.".into())); }
        let folder = get(conn, &candidate)?;
        cursor = folder["parentId"].as_str().map(str::to_owned);
    }
    Ok(())
}

fn update(conn: &Connection, p: &Value) -> Result<Value> {
    let id = required_str(p, "id")?;
    let mut folder = get(conn, id)?;
    let previous = folder["updatedAt"].as_f64().unwrap_or(0.0);
    crate::util::check_expected(p,"folder",id,previous)?;
    for key in ["name", "parentId", "icon", "colorHex", "sortOrder", "sortPreference"] {
        if let Some(value) = p.get(key) { folder[key] = value.clone(); }
    }
    let name = folder["name"].as_str().ok_or_else(|| Error::Message("Folder name must be a string.".into()))?.trim();
    if name.is_empty() {
        return Err(Error::Message("Folder name cannot be empty.".into()));
    }
    let icon = folder["icon"].as_str().ok_or_else(|| Error::Message("Folder icon must be a string.".into()))?;
    let parent = nullable_string(&folder, "parentId")?;
    let color = nullable_string(&folder, "colorHex")?;
    let order = folder["sortOrder"].as_i64().ok_or_else(|| Error::Message("sortOrder must be an integer.".into()))?;
    let preference = sort_preference(folder.get("sortPreference"))?;
    validate_parent(conn, id, parent)?;
    conn.execute(
        "UPDATE folders SET name=?,parent_id=?,icon=?,color_hex=?,sort_order=?,sort_preference=?,updated_at=? WHERE id=?",
        params![name,parent,icon,color,order,preference,crate::util::next_timestamp(previous)?,id],
    )?;
    get(conn, id)
}

fn nullable_string<'a>(p: &'a Value, key: &str) -> Result<Option<&'a str>> {
    match p.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s)),
        _ => Err(Error::Message(format!("{key} must be a string or null."))),
    }
}

fn delete(conn: &Connection, payload: &Value) -> Result<Value> {
    let id = required_str(payload,"id")?;
    let target = get(conn, id)?;
    crate::util::check_expected(payload,"folder",id,target["updatedAt"].as_f64().unwrap_or(0.0))?;
    let default = default_folder(conn)?;
    if id == default { return Err(Error::Message("The default Notes folder cannot be deleted.".into())); }
    let timestamp = now();
    let latest_child: Option<f64> = conn.query_row("SELECT MAX(updated_at) FROM folders WHERE parent_id=?",[id],|row|row.get(0))?;
    if let Some(previous) = latest_child {
        conn.execute("UPDATE folders SET parent_id=?,updated_at=? WHERE parent_id=?",
            params![target["parentId"].as_str(),crate::util::next_timestamp(previous)?,id])?;
    }
    let descendants = {
        let mut statement = conn.prepare(
            "WITH RECURSIVE descendants(kind,id) AS(
                SELECT 'notes',id FROM notes WHERE folder_id=?1
                UNION SELECT 'notion',id FROM block_pages WHERE folder_id=?1 AND is_template=0
                UNION SELECT 'notes',n.id FROM descendants d JOIN notes n ON n.parent_note_id=d.id WHERE d.kind='notes'
                UNION SELECT 'notion',p.id FROM descendants d JOIN block_pages p ON p.parent_note_id=d.id WHERE d.kind='notes' AND p.is_template=0
                UNION SELECT 'notes',n.id FROM descendants d JOIN notes n ON n.parent_page_id=d.id WHERE d.kind='notion' AND n.parent_note_id IS NULL
                UNION SELECT 'notion',p.id FROM descendants d JOIN block_pages p ON p.parent_page_id=d.id WHERE d.kind='notion' AND p.parent_note_id IS NULL AND p.is_template=0
            ) SELECT kind,id FROM descendants"
        )?;
        let rows = statement.query_map([id], |row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?)))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    for (kind, child) in &descendants {
        let table = if kind == "notes" {"notes"} else {"block_pages"};
        let previous: f64 = conn.query_row(&format!("SELECT updated_at FROM {table} WHERE id=?"),[child],|row|row.get(0))?;
        let updated_at = crate::util::next_timestamp(previous)?;
        if kind == "notes" {
            conn.execute(
                "UPDATE notes SET folder_id=?,page_trash_root_id=CASE WHEN is_deleted=0 THEN ? ELSE page_trash_root_id END,is_deleted=1,deleted_at=COALESCE(deleted_at,?),is_pinned=0,updated_at=? WHERE id=?",
                params![default,id,timestamp,updated_at,child],
            )?;
            crate::notes::refresh_indexes(conn, child)?;
        } else {
            conn.execute(
                "UPDATE block_pages SET folder_id=?,page_trash_root_id=CASE WHEN is_deleted=0 THEN ? ELSE page_trash_root_id END,is_deleted=1,updated_at=? WHERE id=? AND is_template=0",
                params![default,id,updated_at,child],
            )?;
        }
    }
    conn.execute("UPDATE block_pages SET folder_id=NULL WHERE folder_id=?", [id])?;
    conn.execute("DELETE FROM folders WHERE id=?", [id])?;
    Ok(json!({"deleted":true,"id":id,"trashedCount":descendants.len()}))
}
