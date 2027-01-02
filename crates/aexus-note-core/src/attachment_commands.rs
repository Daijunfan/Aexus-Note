//! Attachment operations that also modify their owning document.
use std::collections::HashSet;

use rusqlite::Connection;
use serde_json::{json, Value};

use crate::{asset_files, assets, audio_duration, crypto, document, notes, studios, util, Error, Result};

fn owner(conn: &Connection, sessions: &mut crypto::SessionState, id: &str) -> Result<(Value, &'static str)> {
    if conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1)", [id], |row| row.get::<_, bool>(0))? {
        return Ok((crypto::note_get(conn, sessions, id)?, "note.update"));
    }
    for (table, prefix) in [("drawio_detached_notes", "canvas.detached"), ("topology_detached_notes", "topology.detached")] {
        let exists: bool = conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE id=?1)"), [id], |row| row.get(0))?;
        if exists {
            let value = studios::execute(conn, &format!("{prefix}.get"), &json!({"id":id}))?;
            return Ok((value, if prefix == "canvas.detached" { "canvas.detached.update" } else { "topology.detached.update" }));
        }
    }
    Err(util::not_found("Attachment owner", id))
}

fn save_owner(conn: &Connection, sessions: &mut crypto::SessionState, operation: &str, note: &Value, doc: Value, payload: &Value) -> Result<()> {
    let id = util::required_str(note, "id")?;
    let mut update = json!({"id":id,"document":doc});
    if let Some(expected) = payload.get("expectedUpdatedAt") { update["expectedUpdatedAt"] = expected.clone(); }
    if operation == "note.update" {
        if note["isLocked"].as_bool().unwrap_or(false) { crypto::save_locked(conn, sessions, &update)?; }
        else { notes::execute(conn, operation, &update)?; }
    } else { studios::execute(conn, operation, &update)?; }
    Ok(())
}

fn editable_document(note: &Value) -> Result<Value> {
    let value = note.get("document").filter(|value| value.is_object())
        .ok_or_else(|| Error::Message("Unlock the attachment owner before editing its document".into()))?;
    document::validate(value)?;
    Ok(value.clone())
}

fn import(conn: &Connection, sessions: &mut crypto::SessionState, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    let record = assets::execute(conn, "attachment.import", payload, unlocked)?;
    let native_audio = match payload.get("nativeAudio") {
        None => false, Some(value) => value.as_bool().ok_or_else(|| Error::Message("nativeAudio must be a boolean".into()))?,
    };
    let transcript = match payload.get("transcript") {
        None | Some(Value::Null) => None,
        Some(value) => Some(value.as_str().ok_or_else(|| Error::Message("transcript must be text".into()))?),
    };
    let append = match payload.get("appendToDocument") {
        None => false, Some(value) => value.as_bool().ok_or_else(|| Error::Message("appendToDocument must be a boolean".into()))?,
    };
    if !append && !native_audio && transcript.is_none() { return Ok(record); }
    let (note, operation) = owner(conn, sessions, util::required_str(&record, "noteId")?)?;
    let mut doc = editable_document(&note)?;
    let attachment_id = util::required_str(&record, "id")?;
    let segment = if native_audio || transcript.is_some() {
        if record["kind"].as_str() != Some("audio") {
            return Err(Error::Message("nativeAudio and transcript require an audio file".into()));
        }
        // Imported paths always use decoded sample duration. Capture clients may
        // provide their measured duration with in-memory bytes (e.g. WebM/Opus).
        let duration = if payload.get("path").is_none() {
            match payload.get("duration") {
                Some(value) => value.as_f64().filter(|value| value.is_finite() && *value > 0.0)
                    .ok_or_else(|| Error::Message("duration must be a finite positive number".into()))?,
                None => audio_duration::read(&asset_files::resolved(conn, util::required_str(&record, "relativePath")?)?)?,
            }
        } else { audio_duration::read(&asset_files::resolved(conn, util::required_str(&record, "relativePath")?)?)? };
        json!({"audio":{"id":util::new_id(),"attachmentId":attachment_id,"duration":duration,"transcript":transcript}})
    } else { json!({"attachment":{"id":util::new_id(),"attachmentId":attachment_id,"displaySize":"large"}}) };
    doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Document segments must be an array".into()))?.push(segment);
    save_owner(conn, sessions, operation, &note, doc, payload)?;
    Ok(record)
}

fn attachment_segment<'a>(doc: &'a Value, id: &str) -> Option<&'a Value> {
    doc["segments"].as_array()?.iter().find_map(|segment| {
        for key in ["attachment", "audio"] {
            if segment[key]["attachmentId"].as_str() == Some(id) { return segment.get(key); }
        }
        if segment["sketch"]["sketchData"]["previewAttachmentId"].as_str() == Some(id) { return segment.get("sketch"); }
        None
    })
}

fn query_value(text: &str) -> String {
    let mut encoded = String::new();
    // Foundation URLQueryItem permits query punctuation except separators.
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~!$'()*+,:;@/?".contains(&byte) { encoded.push(char::from(byte)); }
        else { use std::fmt::Write; let _ = write!(encoded, "%{byte:02X}"); }
    }
    encoded
}

fn source(conn: &Connection, sessions: &mut crypto::SessionState, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    let record = assets::execute(conn, "attachment.get", payload, unlocked)?;
    let id = util::required_str(&record, "id")?;
    let note_id = util::required_str(&record, "noteId")?;
    let (note, _) = owner(conn, sessions, note_id)?;
    if !util::bool_or(payload, "anchor", false) { return Ok(note); }
    let segment_id = attachment_segment(&note["document"], id).and_then(|segment| segment["id"].as_str());
    let mut query = Vec::new();
    if let Some(segment_id) = segment_id { query.push(format!("sub={}", query_value(segment_id))); }
    let title = note["title"].as_str().unwrap_or("").trim();
    if !title.is_empty() { query.push(format!("title={}", query_value(&document::prefix(title, 180)))); }
    let uri = if query.is_empty() { format!("aexus://note/{note_id}") } else { format!("aexus://note/{note_id}?{}", query.join("&")) };
    Ok(json!({"noteId":note_id,"attachmentId":id,"segmentId":segment_id,"uri":uri}))
}

fn delete(conn: &Connection, sessions: &mut crypto::SessionState, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    let record = assets::execute(conn, "attachment.get", payload, unlocked)?;
    let id = util::required_str(&record, "id")?;
    let (note, operation) = owner(conn, sessions, util::required_str(&record, "noteId")?)?;
    let mut doc = editable_document(&note)?;
    let segments = doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Document segments must be an array".into()))?;
    segments.retain_mut(|segment| {
        if ["attachment", "audio"].iter().any(|key| segment[*key]["attachmentId"].as_str() == Some(id)) { return false; }
        if let Some(sketch) = segment.get_mut("sketch").and_then(|value| value.get_mut("sketchData")).and_then(Value::as_object_mut) {
            if sketch.get("previewAttachmentId").and_then(Value::as_str) == Some(id) { sketch.remove("previewAttachmentId"); }
        }
        true
    });
    // Delete the attachment row first so save_owner computes accurate has_attachments
    // and thumbnail_attachment_id from the post-delete table state (same SQLite tx rolls back on error).
    assets::execute(conn, "attachment.delete", payload, unlocked)?;
    save_owner(conn, sessions, operation, &note, doc, payload)?;
    Ok(record)
}

pub(crate) fn execute(conn: &Connection, sessions: &mut crypto::SessionState, operation: &str, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    match operation {
        "attachment.import" => import(conn, sessions, payload, unlocked),
        "attachment.source" => source(conn, sessions, payload, unlocked),
        "attachment.delete" => delete(conn, sessions, payload, unlocked),
        _ => assets::execute(conn, operation, payload, unlocked),
    }
}
