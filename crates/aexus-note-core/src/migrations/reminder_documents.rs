//! Lossless edits of existing Swift NoteDocument values during the v5 migration.
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use super::reminders::Reminder;
use crate::{document, notes, util, Error, Result};

pub(super) fn merge(document: &mut Value, item: &Reminder, metadata: &Value) -> Result<()> {
    let segments = document.get_mut("segments").and_then(Value::as_array_mut)
        .ok_or_else(|| Error::Message("Legacy note document is missing its segments".into()))?;
    if let Some(target_id) = &item.linked_checklist_item_id {
        for segment in segments.iter_mut() {
            let Some(paragraphs) = rich_paragraphs(segment) else { continue };
            let Some(index) = paragraphs.iter().position(|paragraph| {
                paragraph.get("id").and_then(Value::as_str)
                    .is_some_and(|id| id.eq_ignore_ascii_case(target_id))
            }) else { continue };
            let target = paragraphs[index].as_object_mut().ok_or_else(|| {
                Error::Message("Legacy checklist paragraph is not an object".into())
            })?;
            let indent = target.get("indentLevel").and_then(Value::as_i64).unwrap_or(0);
            let subtask_indent = indent.checked_add(1)
                .ok_or_else(|| Error::Message("Legacy checklist indentation overflow".into()))?;
            target.insert("style".into(), Value::String("checklist".into()));
            target.insert("isChecked".into(), Value::Bool(item.is_completed));
            target.insert("taskMeta".into(), metadata.clone());
            let children = item.subtasks()?.iter().map(|subtask| {
                paragraph("checklist", &subtask.title, subtask.is_completed, subtask_indent, None)
            }).collect::<Vec<_>>();
            drop(paragraphs.splice(index + 1..index + 1, children));
            return Ok(());
        }
    }
    let appended = reminder_paragraphs(item, metadata)?;
    if let Some(paragraphs) = segments.iter_mut().rev().find_map(rich_paragraphs) {
        paragraphs.extend(appended);
    } else {
        segments.push(json!({"richText": {"id": util::new_id(), "paragraphs": appended}}));
    }
    Ok(())
}

pub(super) fn save(
    connection: &Connection, note_id: &str, document: &Value, timestamp: f64,
) -> Result<()> {
    let metrics = document::analyze(document)?;
    let changed = connection.execute(
        "UPDATE notes SET title = ?1, snippet = ?2, document_json = ?3, plain_text = ?4,
         tags_json = ?5, has_checklist = ?6, has_attachments = ?7, has_tables = ?8,
         has_sketches = ?9, has_links = ?10, has_math = ?11, word_count = ?12,
         character_count = ?13, updated_at = ?14 WHERE id = ?15 AND is_locked = 0;",
        params![
            text_metric(&metrics, "title")?, text_metric(&metrics, "snippet")?,
            serde_json::to_vec(document)?, text_metric(&metrics, "plainText")?,
            serde_json::to_string(&metrics["tags"])?,
            flag_metric(&metrics, "hasChecklist")?, flag_metric(&metrics, "hasAttachments")?,
            flag_metric(&metrics, "hasTables")?, flag_metric(&metrics, "hasSketches")?,
            flag_metric(&metrics, "hasLinks")?, flag_metric(&metrics, "hasMath")?,
            count_metric(&metrics, "wordCount")?, count_metric(&metrics, "characterCount")?,
            timestamp, note_id,
        ],
    )?;
    if changed != 1 {
        return Err(Error::Message(format!("Unable to migrate linked note {note_id}")));
    }
    notes::refresh_indexes(connection, note_id)?;
    Ok(())
}

pub(super) fn create_standalone(
    connection: &Connection, items: &[(Reminder, Value)], timestamp: f64,
) -> Result<()> {
    if items.is_empty() {
        return Ok(());
    }
    let folder_id = resolve_folder(connection, timestamp)?;
    let mut paragraphs = vec![paragraph("body", "待办事项", false, 0, None)];
    for (item, metadata) in items {
        paragraphs.extend(reminder_paragraphs(item, metadata)?);
    }
    let document = json!({
        "schemaVersion": 1,
        "segments": [{"richText": {"id": util::new_id(), "paragraphs": paragraphs}}],
    });
    let note_id = util::new_id();
    let sort_order: i64 = connection.query_row(
        "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM notes WHERE folder_id = ?1 AND is_deleted = 0;",
        [&folder_id], |row| row.get(0),
    )?;
    connection.execute(
        "INSERT INTO notes (id, folder_id, title, snippet, document_json, plain_text,
         is_pinned, created_at, updated_at, sort_order)
         VALUES (?1, ?2, '', '', ?3, '', 1, ?4, ?4, ?5);",
        params![note_id, folder_id, serde_json::to_vec(&document)?, timestamp, sort_order],
    )?;
    save(connection, &note_id, &document, timestamp)
}

fn reminder_paragraphs(item: &Reminder, metadata: &Value) -> Result<Vec<Value>> {
    let mut paragraphs = vec![paragraph(
        "checklist", &item.title, item.is_completed, 0, Some(metadata),
    )];
    if !item.notes.trim().is_empty() {
        paragraphs.push(paragraph("body", &item.notes, false, 1, None));
    }
    for subtask in item.subtasks()? {
        paragraphs.push(paragraph("checklist", &subtask.title, subtask.is_completed, 1, None));
    }
    Ok(paragraphs)
}

fn paragraph(style: &str, text: &str, checked: bool, indent: i64, metadata: Option<&Value>) -> Value {
    let mut paragraph = json!({
        "id": util::new_id(),
        "style": style,
        "runs": [{
            "id": util::new_id(), "text": text, "isBold": false, "isItalic": false,
            "isUnderline": false, "isStrikethrough": false, "isInlineCode": false,
            "fontSizeDelta": 0,
        }],
        "isChecked": checked,
        "indentLevel": indent,
        "isCollapsed": false,
        "alignment": "leading",
    });
    if let Some(metadata) = metadata {
        paragraph["taskMeta"] = metadata.clone();
    }
    paragraph
}

fn rich_paragraphs(segment: &mut Value) -> Option<&mut Vec<Value>> {
    segment.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut()
}

fn resolve_folder(connection: &Connection, timestamp: f64) -> Result<String> {
    if let Some(id) = connection.query_row(
        "SELECT id FROM folders WHERE LOWER(name) = 'work' ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
        [], |row| row.get::<_, String>(0),
    ).optional()? {
        return Ok(id);
    }
    let metadata: Option<Vec<u8>> = connection.query_row(
        "SELECT CAST(value AS BLOB) FROM metadata WHERE key = 'default_notes_folder_id';",
        [], |row| row.get(0),
    ).optional()?;
    if let Some(raw) = metadata.and_then(|bytes| String::from_utf8(bytes).ok()) {
        if let Some(id) = connection.query_row(
            "SELECT id FROM folders WHERE id = ?1;", [raw], |row| row.get::<_, String>(0),
        ).optional()? {
            return Ok(id);
        }
    }
    for sql in [
        "SELECT id FROM folders WHERE LOWER(name) = 'notes' AND parent_id IS NULL ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
        "SELECT id FROM folders ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
    ] {
        if let Some(id) = connection.query_row(sql, [], |row| row.get::<_, String>(0)).optional()? {
            return Ok(id);
        }
    }
    let id = util::new_id();
    connection.execute(
        "INSERT INTO folders (id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at)
         VALUES (?1, 'Notes', NULL, 'folder', NULL, 0, NULL, ?2, ?2);",
        params![id, timestamp],
    )?;
    connection.execute(
        "INSERT INTO metadata (key, value) VALUES ('default_notes_folder_id', ?1)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
        [id.as_bytes()],
    )?;
    Ok(id)
}

fn text_metric<'a>(metrics: &'a Value, key: &str) -> Result<&'a str> {
    metrics.get(key).and_then(Value::as_str)
        .ok_or_else(|| Error::Message(format!("Invalid note metric {key}")))
}

fn flag_metric(metrics: &Value, key: &str) -> Result<bool> {
    metrics.get(key).and_then(Value::as_bool)
        .ok_or_else(|| Error::Message(format!("Invalid note metric {key}")))
}

fn count_metric(metrics: &Value, key: &str) -> Result<i64> {
    metrics.get(key).and_then(Value::as_i64)
        .ok_or_else(|| Error::Message(format!("Invalid note metric {key}")))
}
