//! Native OCR orchestration; the core remains the sole attachment/FTS writer.
use std::path::Path;

use serde_json::{json, Value};

use crate::routing::Store;

pub(crate) fn index(store: &Store, id: &str) -> Result<Value, String> {
    let record = store.execute_core("attachment.get", json!({ "id": id }))?;
    let note_id = record["noteId"].as_str()
        .ok_or_else(|| "The attachment has no owning note.".to_owned())?;
    let note = store.execute_core("attachment.source", json!({ "id": id }))?;
    let detached = note["diagramId"].is_string() || note["mapId"].is_string();
    if note["id"].as_str() != Some(note_id)
        || note["isLocked"].as_bool().unwrap_or(!detached)
        || note["isDeleted"].as_bool().unwrap_or(!detached)
        || note["isRedacted"].as_bool() == Some(true)
    {
        return Err("OCR is unavailable for an attachment whose note is locked or deleted.".to_owned());
    }
    let path = record["path"].as_str()
        .ok_or_else(|| "The attachment source is unavailable.".to_owned())?;
    let kind = record["kind"].as_str()
        .ok_or_else(|| "The attachment kind is missing.".to_owned())?;
    if !matches!(kind, "image" | "sketch" | "pdf") {
        return Err("OCR supports image, sketch, and PDF attachments.".to_owned());
    }
    // Native work runs without the database mutex. The update rechecks ownership
    // inside the core transaction, including locks/deletion that happen during OCR.
    let text = crate::ocr::extract(Path::new(path), kind)?
        .map(|value| value.trim().to_owned())
        .filter(|value| !value.is_empty());
    // OCRService.indexAttachment leaves a previous index intact when a
    // retry produces no text. Do not publish an empty update in that case.
    let Some(text) = text else {
        store.require_current()?;
        return Ok(json!({ "id": id, "indexed": false }));
    };
    let attachment = store.execute_core("attachment.ocr.update", json!({
        "id": id,
        "ocrText": text,
    }))?;
    Ok(json!({ "id": id, "indexed": true, "attachment": attachment }))
}

pub(crate) fn reindex(store: &Store, payload: Value) -> Result<Value, String> {
    let mut result = store.execute_core("attachment.reindex", payload)?;
    let pending = result["requiresOCR"].as_array().cloned().unwrap_or_default();
    let mut remaining = Vec::new();
    let mut errors = Vec::new();
    let mut processed = 0_usize;
    let mut indexed = 0_usize;
    let mut no_text = 0_usize;
    for attachment in pending {
        store.require_current()?;
        let Some(id) = attachment["id"].as_str() else {
            errors.push(json!({ "error": "An attachment returned by reindex has no identifier." }));
            remaining.push(attachment);
            continue;
        };
        match index(store, id) {
            Ok(value) => {
                processed += 1;
                if value["indexed"].as_bool() == Some(true) {
                    indexed += 1;
                } else {
                    no_text += 1;
                }
            }
            Err(error) => {
                errors.push(json!({ "id": id, "error": error }));
                remaining.push(attachment);
            }
        }
    }
    store.require_current()?;
    result["requiresOCR"] = Value::Array(remaining);
    result["ocrProcessed"] = json!(processed);
    result["ocrIndexed"] = json!(indexed);
    result["ocrWithoutText"] = json!(no_text);
    result["ocrErrors"] = Value::Array(errors);
    Ok(result)
}
