//! Native task category storage and the derived checklist index.
use crate::{document, util, Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

const COLUMNS: &str = "id,name,icon,color_hex,sort_order,created_at,updated_at";

pub(super) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    match operation {
        "task.category.list" => list(conn),
        "task.category.get" => get(conn,util::required_str(payload,"id")?),
        "task.category.create" => save(conn,payload,true),
        "task.category.update" => save(conn,payload,false),
        "task.category.reorder" => reorder(conn,payload),
        "task.category.delete" => delete(conn,payload),
        "task.list" | "task.indexed.list" => indexed(conn,payload),
        _ => Err(Error::Message(format!("Unknown task operation: {operation}"))),
    }
}

fn row(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({"id":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?,
        "icon":row.get::<_,String>(2)?,"colorHex":row.get::<_,String>(3)?,
        "sortOrder":row.get::<_,i64>(4)?,"createdAt":row.get::<_,f64>(5)?,"updatedAt":row.get::<_,f64>(6)?}))
}

fn get(conn: &Connection, id: &str) -> Result<Value> {
    conn.query_row(&format!("SELECT {COLUMNS} FROM task_categories WHERE UPPER(id)=UPPER(?)"),[id],row)
        .optional()?.ok_or_else(||util::not_found("Task category",id))
}

fn list(conn: &Connection) -> Result<Value> {
    let mut statement = conn.prepare_cached(&format!("SELECT {COLUMNS} FROM task_categories ORDER BY sort_order,created_at,id"))?;
    let rows = statement.query_map([],row)?;
    Ok(Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?))
}

fn save(conn: &Connection, payload: &Value, creating: bool) -> Result<Value> {
    let timestamp = util::now();
    let mut category = if creating {
        let name = payload.get("name").and_then(Value::as_str)
            .ok_or_else(||Error::Message("Category name must be a string.".into()))?.trim();
        let order: i64 = conn.query_row("SELECT COALESCE(MAX(sort_order),-1)+1 FROM task_categories",[],|row|row.get(0))?;
        json!({"id":util::new_id(),"name":if name.is_empty() {"Category"}else{name},
            "icon":"folder.badge.gearshape","colorHex":"#007AFF","sortOrder":order,"createdAt":timestamp,"updatedAt":timestamp})
    } else {
        let category = get(conn,util::required_str(payload,"id")?)?;
        util::check_expected(payload,"taskCategory",util::required_str(&category,"id")?,category["updatedAt"].as_f64().unwrap_or(0.0))?;
        category
    };
    for key in ["name","icon","colorHex"] {
        if let Some(value) = payload.get(key) {
            let text = value.as_str().ok_or_else(||Error::Message(format!("{key} must be a string.")))?;
            let text = if key=="name" && !text.trim().is_empty() {text.trim()} else {text};
            if creating && text.trim().is_empty() {
                if key=="name" {category[key]=json!("Category");}
                else if text.is_empty() {continue;}
                else {category[key]=json!(text);}
            } else {category[key]=json!(text);}
        }
    }
    if let Some(order) = payload.get("sortOrder") {
        category["sortOrder"]=json!(order.as_i64().ok_or_else(||Error::Message("sortOrder must be an integer.".into()))?);
    }
    let id = util::required_str(&category,"id")?;
    let timestamp = if creating { timestamp } else { util::next_timestamp(category["updatedAt"].as_f64().unwrap_or(0.0))? };
    conn.execute("INSERT INTO task_categories(id,name,icon,color_hex,sort_order,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,icon=excluded.icon,
        color_hex=excluded.color_hex,sort_order=excluded.sort_order,updated_at=excluded.updated_at",
        params![id,category["name"].as_str(),category["icon"].as_str(),category["colorHex"].as_str(),
            category["sortOrder"].as_i64(),category["createdAt"].as_f64(),timestamp])?;
    get(conn,id)
}

fn reorder(conn: &Connection, payload: &Value) -> Result<Value> {
    let ids = payload.get("orderedIds").or_else(||payload.get("ids")).and_then(Value::as_array)
        .ok_or_else(||Error::Message("orderedIds must be an array of category identifiers.".into()))?;
    let existing = list(conn)?;
    let existing: Vec<String> = existing.as_array().into_iter().flatten().filter_map(|value|value["id"].as_str().map(str::to_owned)).collect();
    let canonical: HashMap<String,&str> = existing.iter().map(|id|(id.to_ascii_uppercase(),id.as_str())).collect();
    let mut seen = HashSet::new();
    let mut ordered = Vec::new();
    for id in ids {
        let id = id.as_str().ok_or_else(||Error::Message("Each category identifier must be a string.".into()))?;
        if let Some(id) = canonical.get(&id.to_ascii_uppercase()) {
            if seen.insert(*id) {ordered.push(*id);}
        }
    }
    for id in &existing {if seen.insert(id.as_str()) {ordered.push(id.as_str());}}
    let latest: f64 = conn.query_row("SELECT COALESCE(MAX(updated_at),0) FROM task_categories",[],|row|row.get(0))?;
    let timestamp = util::next_timestamp(latest)?;
    for (index,id) in ordered.into_iter().enumerate() {
        conn.execute("UPDATE task_categories SET sort_order=?,updated_at=? WHERE id=?",params![util::checked_count(index)?,timestamp,id])?;
    }
    list(conn)
}

fn delete(conn: &Connection, payload: &Value) -> Result<Value> {
    let category = get(conn,util::required_str(payload,"id")?)?;
    let id = util::required_str(&category,"id")?;
    util::check_expected(payload,"taskCategory",id,category["updatedAt"].as_f64().unwrap_or(0.0))?;
    let candidates = {
        let mut statement = conn.prepare("SELECT id,document_json FROM notes WHERE is_locked=0 AND has_checklist=1 AND document_json IS NOT NULL")?;
        let rows = statement.query_map([],|row|Ok((row.get::<_,String>(0)?,super::blob_column(row,1)?)))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    let needle = id.to_ascii_lowercase();
    let mut rewritten = 0_i64;
    for (note_id,bytes) in candidates {
        let Some(bytes) = bytes else {continue};
        if !String::from_utf8_lossy(&bytes).to_ascii_lowercase().contains(&needle) {continue;}
        let Ok(mut doc) = serde_json::from_slice::<Value>(&bytes) else {continue};
        if document::validate(&doc).is_err() {continue;}
        let mut changed = false;
        for segment in doc["segments"].as_array_mut().into_iter().flatten() {
            let paragraphs = segment.get_mut("richText").and_then(|rich|rich.get_mut("paragraphs")).and_then(Value::as_array_mut);
            for paragraph in paragraphs.into_iter().flatten() {
                if paragraph["taskMeta"]["categoryId"].as_str().is_some_and(|candidate|candidate.eq_ignore_ascii_case(id)) {
                    if let Some(metadata)=paragraph.get_mut("taskMeta").and_then(Value::as_object_mut) {
                        metadata.remove("categoryId");changed=true;
                    }
                }
            }
        }
        if changed {
            // Native category deletion edits only this metadata and preserves note timestamps.
            conn.execute("UPDATE notes SET document_json=? WHERE id=?",params![serde_json::to_vec(&doc)?,note_id])?;
            rewritten+=1;
        }
    }
    // The schema's ON DELETE SET NULL clears category_id on existing index rows.
    conn.execute("DELETE FROM task_categories WHERE id=?",[id])?;
    Ok(json!({"deleted":true,"id":id,"updatedNotes":rewritten}))
}

fn indexed(conn: &Connection, payload: &Value) -> Result<Value> {
    let include_completed = match payload.get("includeCompleted") {
        Some(value) => value.as_bool().ok_or_else(||Error::Message("includeCompleted must be a boolean.".into()))?,
        None => true,
    };
    let mut statement = conn.prepare_cached("SELECT t.note_id,n.folder_id,n.title,t.paragraph_id,t.title,t.indent_level,t.is_checked,
        t.completed_at,t.due_date,t.has_time,t.priority,t.is_flagged,t.category_id,t.sort_order
        FROM note_tasks_index t JOIN notes n ON n.id=t.note_id
        WHERE n.is_deleted=0 AND n.is_locked=0
          AND (?1 IS NULL OR UPPER(t.category_id)=UPPER(?1)) AND (?2 IS NULL OR UPPER(n.folder_id)=UPPER(?2))
          AND (?3 OR t.is_checked=0)
        ORDER BY t.is_checked,CASE WHEN t.due_date IS NULL THEN 1 ELSE 0 END,t.due_date,
          t.priority DESC,n.is_pinned DESC,n.updated_at DESC,t.sort_order")?;
    let rows = statement.query_map(params![util::optional_str(payload,"categoryId"),util::optional_str(payload,"folderId"),include_completed],|row|{
        let note_id: String=row.get(0)?;let paragraph_id: String=row.get(3)?;
        Ok(json!({"id":format!("{note_id}:{paragraph_id}"),"noteId":note_id,"folderId":row.get::<_,Option<String>>(1)?,
            "noteTitle":row.get::<_,String>(2)?,"paragraphId":paragraph_id,"title":row.get::<_,String>(4)?,
            "indentLevel":row.get::<_,i64>(5)?,"isChecked":row.get::<_,bool>(6)?,"completedAt":row.get::<_,Option<f64>>(7)?,
            "dueDate":row.get::<_,Option<f64>>(8)?,"hasTime":row.get::<_,bool>(9)?,"priority":row.get::<_,i64>(10)?,
            "isFlagged":row.get::<_,bool>(11)?,"categoryId":row.get::<_,Option<String>>(12)?,"sortOrder":row.get::<_,i64>(13)?}))
    })?;
    Ok(Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?))
}
