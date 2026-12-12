//! Derived note indexes, maintained on the caller's writer transaction.
use crate::document;
use crate::util::new_id;
use crate::Result;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

fn clear(conn: &Connection, id: &str) -> Result<()> {
    conn.execute("DELETE FROM notes_fts WHERE note_id=?", [id])?;
    conn.execute("DELETE FROM note_tasks_index WHERE note_id=?", [id])?;
    conn.execute("DELETE FROM note_links WHERE source_note_id=?", [id])?;
    Ok(())
}

pub(super) fn refresh(conn: &Connection, id: &str) -> Result<()> {
    let metadata = super::summary(conn, id)?;
    clear(conn, id)?;
    if metadata["isLocked"].as_bool() == Some(true) || metadata["isDeleted"].as_bool() == Some(true) {
        return Ok(());
    }
    // A repair or attachment update can involve legacy flags. Derive the
    // task and link entries from the document even when those flags are stale.
    let note = super::load(conn, id)?;
    insert(conn, id, &note["document"], &note, false)
}

/// Called only by write_content after its unlocked UPDATE, in the same transaction.
pub(super) fn refresh_content(
    conn: &Connection, id: &str, doc: &Value, metrics: &Value, deleted: bool,
) -> Result<()> {
    clear(conn, id)?;
    if deleted { return Ok(()); }
    insert(conn, id, doc, metrics, true)
}

fn insert(conn: &Connection, id: &str, doc: &Value, note: &Value, fresh: bool) -> Result<()> {
    let ocr = {
        let mut statement = conn.prepare("SELECT ocr_text FROM attachments WHERE note_id=? AND ocr_text IS NOT NULL ORDER BY created_at")?;
        let rows = statement.query_map([id], |row| row.get::<_,String>(0))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?.join("\n")
    };
    let tags = note["tags"].as_array().map(|tags| tags.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(" ")).unwrap_or_default();
    conn.execute(
        "INSERT INTO notes_fts(note_id,title,plain_text,tags,ocr_text) VALUES(?,?,?,?,?)",
        params![id,note["title"].as_str().unwrap_or(""),note["plainText"].as_str().unwrap_or(""),tags,ocr],
    )?;
    if !fresh || note["hasChecklist"].as_bool() == Some(true) {
        write_tasks(conn, id, doc)?;
    }
    if !fresh || note["hasLinks"].as_bool() == Some(true) {
        let references = document::references(doc);
        if !references.is_empty() {
            insert_links(conn, id, references, &targets(conn)?)?;
        }
    }
    Ok(())
}

fn write_tasks(conn: &Connection, id: &str, doc: &Value) -> Result<()> {
    let categories = {
        let mut statement = conn.prepare("SELECT id FROM task_categories")?;
        let rows = statement.query_map([], |row| row.get::<_,String>(0))?;
        rows.collect::<rusqlite::Result<HashSet<_>>>()?
    };
    let mut order = 0_i64;
    if let Some(segments) = doc["segments"].as_array() {
        for segment in segments {
            if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                for paragraph in paragraphs.iter().filter(|p| p["style"].as_str() == Some("checklist")) {
                    let paragraph_id = paragraph["id"].as_str().map(str::to_owned).unwrap_or_else(new_id);
                    let meta = &paragraph["taskMeta"];
                    let category = meta["categoryId"].as_str().filter(|candidate| categories.contains(*candidate));
                    let date = |key: &str| meta[key].as_f64().filter(|number| number.is_finite());
                    conn.execute(
                        "INSERT OR REPLACE INTO note_tasks_index(note_id,paragraph_id,title,indent_level,is_checked,completed_at,due_date,has_time,priority,is_flagged,category_id,sort_order) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                        params![
                            id,paragraph_id,document::paragraph_text(paragraph),
                            paragraph["indentLevel"].as_i64().unwrap_or(0),
                            paragraph["isChecked"].as_bool().unwrap_or(false),date("completedAt"),date("dueDate"),
                            meta["hasTime"].as_bool().unwrap_or(false),meta["priority"].as_i64().unwrap_or(0),
                            meta["isFlagged"].as_bool().unwrap_or(false),category,order
                        ],
                    )?;
                    order += 1;
                }
            }
        }
    }
    Ok(())
}

struct Targets {
    by_id: HashMap<String, (String, String)>,
    by_title: HashMap<String, (String, String)>,
}

fn targets(conn: &Connection) -> Result<Targets> {
    let mut statement = conn.prepare("SELECT id,title FROM notes WHERE is_deleted=0 ORDER BY rowid")?;
    let rows = statement.query_map([], |row| Ok((row.get::<_,String>(0)?, row.get::<_,String>(1)?)))?;
    let mut by_id = HashMap::new();
    let mut by_title = HashMap::new();
    for row in rows {
        let (id, title) = row?;
        let key = crate::search::fold(title.trim());
        if !key.is_empty() { by_title.entry(key).or_insert_with(|| (id.clone(), title.clone())); }
        by_id.insert(id.to_ascii_uppercase(), (id,title));
    }
    Ok(Targets { by_id, by_title })
}

fn insert_links(conn: &Connection, id: &str, references: Vec<document::Reference>, targets: &Targets) -> Result<()> {
    let mut seen = HashSet::new();
    for reference in references {
        let resolved = if let Some(target) = reference.target_id {
            // UUID identity is case-insensitive; preserve the stored identifier spelling.
            if let Some(note) = targets.by_id.get(&target.to_ascii_uppercase()) {
                Some(note.clone())
            } else {
                conn.query_row("SELECT id,title FROM notes WHERE UPPER(id)=UPPER(?)", [&target],
                    |row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?))).optional()?
            }
        } else {
            targets.by_title.get(&crate::search::fold(reference.title.trim())).cloned()
        };
        if let Some((target, title)) = resolved {
            if target.eq_ignore_ascii_case(id) || !seen.insert(target.to_ascii_uppercase()) { continue; }
            conn.execute(
                "INSERT INTO note_links(source_note_id,target_note_id,target_title,context_snippet) VALUES(?,?,?,?) ON CONFLICT(source_note_id,target_note_id) DO UPDATE SET target_title=excluded.target_title,context_snippet=excluded.context_snippet",
                params![id,target,title,reference.context],
            )?;
        }
    }
    Ok(())
}

pub(super) fn refresh_incoming(conn: &Connection, changed_id: &str) -> Result<()> {
    let ids = {
        let mut statement = conn.prepare("SELECT id FROM notes WHERE is_deleted=0 AND is_locked=0 AND has_links=1 AND id<>? ORDER BY id")?;
        let rows = statement.query_map([changed_id], |row| row.get::<_,String>(0))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    if ids.is_empty() { return Ok(()); }
    let catalogue = targets(conn)?;
    for id in ids {
        let note = super::load(conn, &id)?;
        conn.execute("DELETE FROM note_links WHERE source_note_id=?", [&id])?;
        insert_links(conn, &id, document::references(&note["document"]), &catalogue)?;
    }
    Ok(())
}

pub(super) fn links(conn: &Connection, id: &str, incoming: bool) -> Result<Value> {
    query_links(conn,Some(id),incoming)
}

pub(super) fn all_links(conn: &Connection) -> Result<Value> {
    query_links(conn,None,false)
}

fn query_links(conn: &Connection, id: Option<&str>, incoming: bool) -> Result<Value> {
    // Authored edges use the exact foreign keys. Imported cross-links may use
    // another UUID casing. Filter both branches before looking up either note.
    let (authored, cross) = match (id, incoming) {
        (Some(_), true) => ("WHERE target_note_id=?1", "AND UPPER(c.target_id)=UPPER(?1)"),
        (Some(_), false) => ("WHERE source_note_id=?1", "AND UPPER(c.source_id)=UPPER(?1)"),
        (None, _) => ("", ""),
    };
    let neighbor = if incoming { "src" } else { "dst" };
    let sql = format!(
        "SELECT l.source_note_id,l.target_note_id,l.target_title,l.context_snippet,
                {neighbor}.title,{neighbor}.folder_id
         FROM (
           SELECT source_note_id,target_note_id,target_title,context_snippet FROM note_links {authored}
           UNION ALL
           SELECT source.id,target.id,target.title,''
           FROM entity_cross_links c
            JOIN notes source ON UPPER(source.id)=UPPER(c.source_id)
            JOIN notes target ON UPPER(target.id)=UPPER(c.target_id)
           WHERE c.source_kind='note' AND c.target_kind='note' AND c.relation_type='reference' {cross}
             AND c.source_sub_id IS NULL AND c.target_sub_id IS NULL
             AND c.source_id COLLATE NOCASE<>c.target_id
             AND NOT EXISTS(SELECT 1 FROM note_links a WHERE a.source_note_id=source.id AND a.target_note_id=target.id)
         ) l
         CROSS JOIN notes src ON src.id=l.source_note_id AND src.is_deleted=0 AND src.is_locked=0
         CROSS JOIN notes dst ON dst.id=l.target_note_id AND dst.is_deleted=0 AND dst.is_locked=0
         ORDER BY l.target_title COLLATE NOCASE,l.target_note_id"
    );
    let mut statement = conn.prepare_cached(&sql)?;
    let rows = statement.query_map(rusqlite::params_from_iter(id), |row| {
        let mut link = json!({
            "sourceNoteId":row.get::<_,String>(0)?,"targetNoteId":row.get::<_,String>(1)?,
            "targetTitle":row.get::<_,String>(2)?,"contextSnippet":row.get::<_,String>(3)?
        });
        if id.is_some() {
            link["relatedTitle"] = Value::String(row.get(4)?);
            link["relatedFolderId"] = Value::String(row.get(5)?);
        }
        Ok(link)
    })?;
    Ok(Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?))
}
