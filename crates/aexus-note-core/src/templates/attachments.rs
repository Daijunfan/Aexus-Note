//! Resolve only the media references understood by Swift NoteDocument.
use std::collections::{HashMap, HashSet};
use std::fs;

use rusqlite::{Connection, Row};
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{asset_files, util, Error, Result};

pub(super) fn parse_id(raw: &str) -> Result<Uuid> {
    Uuid::parse_str(raw).map_err(|_| Error::Message(format!("Invalid template attachment or owner UUID: {raw}")))
}

fn references(document: &Value) -> Result<Vec<Uuid>> {
    let segments = document["segments"].as_array()
        .ok_or_else(|| Error::Message("A note document requires a segments array".into()))?;
    let mut seen = HashSet::new();
    let mut references = Vec::new();
    for segment in segments {
        let reference = if let Some(media) = segment.get("attachment").or_else(|| segment.get("audio")) {
            Some(util::required_str(media, "attachmentId")?)
        } else if let Some(sketch) = segment.get("sketch") {
            let data = sketch.get("sketchData").and_then(Value::as_object)
                .ok_or_else(|| Error::Message("A sketch segment requires sketchData".into()))?;
            match data.get("previewAttachmentId") {
                None | Some(Value::Null) => None,
                Some(Value::String(id)) => Some(id.as_str()),
                Some(_) => return Err(Error::Message("Sketch previewAttachmentId must be a UUID or null".into())),
            }
        } else {
            None
        };
        if let Some(reference) = reference {
            let id = parse_id(reference)?;
            if seen.insert(id) { references.push(id); }
        }
    }
    Ok(references)
}

/// Only the already persisted template contributes owned records. Request
/// payloads cannot supply an attachment envelope to bypass source permissions.
pub(super) fn owned_records(template: &Value) -> Result<HashMap<Uuid, Value>> {
    let values = match template.get("attachments") {
        None | Some(Value::Null) => return Ok(HashMap::new()),
        Some(Value::Array(values)) => values,
        Some(_) => return Err(Error::Message("Template attachments must be an array".into())),
    };
    let mut records = HashMap::new();
    for record in values {
        let id = parse_id(util::required_str(record, "id")?)?;
        if records.insert(id, record.clone()).is_some() {
            return Err(Error::Message(format!("Duplicate template attachment: {id}")));
        }
    }
    Ok(records)
}

fn row_record(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({
        "id":row.get::<_, String>(0)?, "noteId":row.get::<_, String>(1)?,
        "kind":row.get::<_, String>(2)?, "filename":row.get::<_, String>(3)?,
        "mimeType":row.get::<_, String>(4)?, "utTypeIdentifier":row.get::<_, Option<String>>(5)?,
        "byteSize":row.get::<_, i64>(6)?, "relativePath":row.get::<_, String>(7)?,
        "ocrText":row.get::<_, Option<String>>(8)?, "createdAt":row.get::<_, f64>(9)?
    }))
}

/// Match NoteRepository.attachmentSources: ordinary note assets only, excluding
/// locked owners. Trashed unlocked owners remain eligible in the original.
fn ordinary_source(conn: &Connection, id: Uuid) -> Result<Value> {
    let mut statement = conn.prepare_cached(
        "SELECT a.id,a.note_id,a.kind,a.filename,a.mime_type,a.ut_type_identifier,
                a.byte_size,a.relative_path,a.ocr_text,a.created_at
         FROM attachments a JOIN notes n ON a.note_id=n.id
         WHERE a.id=?1 COLLATE NOCASE AND n.is_locked=0"
    )?;
    let mut rows = statement.query([id.to_string()])?;
    let source = rows.next()?.map(row_record).transpose()?
        .ok_or_else(|| Error::Message(format!("Template attachment is unavailable ({id})")))?;
    if rows.next()?.is_some() {
        return Err(Error::Message(format!("Ambiguous template attachment UUID: {id}")));
    }
    Ok(source)
}

pub(super) fn sources(conn: &Connection, template: &Value) -> Result<Vec<Value>> {
    let ids = references(&template["document"])?;
    let owned = owned_records(template)?;
    let mut sources = Vec::with_capacity(ids.len());
    for id in ids {
        let record = match owned.get(&id) {
            Some(record) => record.clone(),
            None => ordinary_source(conn, id)?,
        };
        let path = asset_files::resolved(conn, util::required_str(&record, "relativePath")?)?;
        if !fs::metadata(&path)?.is_file() {
            return Err(Error::Message(format!("Template attachment is not a regular file ({id})")));
        }
        sources.push(record);
    }
    Ok(sources)
}

pub(super) fn copy_for_owner(conn: &Connection, source: &Value, owner: &str, is_template: bool) -> Result<Value> {
    parse_id(owner)?;
    let attachment_id = util::new_id();
    let filename = asset_files::sanitize_filename(util::required_str(source, "filename")?);
    let relative = if is_template {
        format!("Attachments/Templates/{owner}/{attachment_id}-{filename}")
    } else {
        format!("Attachments/{owner}/{attachment_id}-{filename}")
    };
    let source_path = asset_files::resolved(conn, util::required_str(source, "relativePath")?)?;
    asset_files::copy_new(conn, &source_path, &relative)?;
    let mut copy = source.clone();
    copy["id"] = json!(attachment_id);
    copy["noteId"] = json!(owner);
    copy["relativePath"] = json!(relative);
    Ok(copy)
}
