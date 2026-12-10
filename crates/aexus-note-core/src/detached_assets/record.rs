//! Validate the shared Attachment wire shape without consulting filesystem state.
use serde_json::{json, Value};

use crate::{util, Error, Result};

fn optional_text<'a>(value: &'a Value, field: &str) -> Result<Option<&'a str>> {
    match value.get(field) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(text)) => Ok(Some(text)),
        Some(_) => Err(Error::Message(format!("Attachment {field} must be text"))),
    }
}

pub(super) fn canonical(value: &Value) -> Result<Value> {
    let id = util::required_str(value, "id")?;
    let note_id = util::required_str(value, "noteId")?;
    if [id, note_id].iter().any(|id| id.contains('\0')) {
        return Err(Error::Message("Attachment identifiers cannot contain NUL".into()));
    }
    let kind = util::required_str(value, "kind")?;
    if !["image", "pdf", "audio", "sketch", "file"].contains(&kind) {
        return Err(Error::Message("Unknown attachment kind".into()));
    }
    let filename = util::required_str(value, "filename")?;
    if filename.contains(['/', '\\', '\0']) {
        return Err(Error::Message("Attachment filename must be a single filename".into()));
    }
    let mime = util::required_str(value, "mimeType")?;
    let relative = util::required_str(value, "relativePath")?;
    let normalized = relative.replace('\\', "/");
    if relative != relative.trim() || normalized.starts_with('/') || normalized.starts_with('~')
        || normalized.contains('\0')
        || normalized.split('/').any(|part| part.is_empty() || part == "." || part == ".." || part.contains(':')) {
        return Err(Error::Message("Detached attachment path cannot escape its root".into()));
    }
    let effective = normalized.strip_prefix("Attachments/").unwrap_or(&normalized);
    if effective.is_empty() || effective == "Attachments" {
        return Err(Error::Message("Detached attachment path must name a file".into()));
    }
    let size = value["byteSize"].as_i64().filter(|size| *size >= 0)
        .ok_or_else(|| Error::Message("Attachment byteSize must be a nonnegative integer".into()))?;
    let created = value["createdAt"].as_f64().filter(|created| created.is_finite())
        .ok_or_else(|| Error::Message("Attachment createdAt must be a finite timestamp".into()))?;
    Ok(json!({
        "id": id, "noteId": note_id, "kind": kind, "filename": filename,
        "mimeType": mime, "utTypeIdentifier": optional_text(value, "utTypeIdentifier")?,
        "byteSize": size, "relativePath": relative, "ocrText": optional_text(value, "ocrText")?,
        "createdAt": created,
    }))
}
