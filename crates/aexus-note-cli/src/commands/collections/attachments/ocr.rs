//! Native text extraction for explicit reindex and newly imported attachments.
//! The core owns authorization, attachment paths, writes and FTS refreshes.
use std::path::Path;

use crate::args::{validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::{output::Output, session::Session};
use serde_json::{json, Value};

fn field<'a>(record: &'a Value, key: &str) -> Result<&'a str> {
    record[key].as_str().filter(|value| !value.is_empty())
        .ok_or_else(|| CliError::runtime(format!("Attachment record is missing {key}.")))
}

pub(super) fn require_active_note(session: &mut Session, note_id: &str) -> Result<()> {
    let note = session.request("note.get", json!({"id":note_id}))?;
    if note["id"].as_str() != Some(note_id)
        || note["isLocked"].as_bool() != Some(false)
        || note["isDeleted"].as_bool() != Some(false)
    {
        return Err(CliError::not_found(format!("Active, unlocked note {note_id} not found.")));
    }
    Ok(())
}

fn configure_pdf() -> Result<()> {
    // The shared Windows backend resolves pdfium/pdfium.dll below this
    // executable's installed resource root. It never searches cwd or PATH.
    // The macOS backend needs no external resources.
    let root = std::env::current_exe()
        .map_err(|error| format!("Cannot locate the CLI executable: {error}"))
        .and_then(|executable| executable.parent().map(Path::to_path_buf)
            .ok_or_else(|| "Cannot locate the CLI resource directory.".to_owned()));
    aexus_note_native_text::configure_resources(root).map_err(CliError::runtime)
}

/// Return the committed attachment only when nonempty OCR text was persisted.
fn index(session: &mut Session, candidate: &Value) -> Result<Option<Value>> {
    let id = field(candidate, "id")?;
    let kind = field(candidate, "kind")?;
    match kind {
        "file" | "audio" => return Ok(None),
        "image" | "sketch" | "pdf" => {}
        _ => return Err(CliError::runtime(format!("Unsupported attachment kind: {kind}."))),
    }
    // A list/import result is not a path grant. Resolve a fresh managed path,
    // check its current ordinary owner, and never read the original import path.
    let record = session.request("attachment.get", json!({"id":id}))?;
    let note_id = field(&record, "noteId")?;
    if field(&record, "id")? != id || note_id != field(candidate, "noteId")?
        || field(&record, "kind")? != kind
    {
        return Err(CliError::runtime(format!("Attachment {id} changed before indexing.")));
    }
    require_active_note(session, note_id)?;
    let path = Path::new(field(&record, "path")?);
    if !path.is_absolute() {
        return Err(CliError::runtime("The resolved attachment path is not absolute."));
    }
    if kind == "pdf" {
        configure_pdf()?;
    }
    let extracted = aexus_note_native_text::extract(path, kind)
        .map_err(|error| CliError::runtime(format!("Cannot index attachment {id}: {error}")))?;
    let Some(text) = extracted.as_deref().map(str::trim).filter(|text| !text.is_empty()) else {
        // OCRService.indexAttachment returns nil here. Do not erase prior text
        // when an explicit retry produces no new searchable content.
        return Ok(None);
    };
    let updated = session.request("attachment.ocr.update", json!({"id":id,"ocrText":text}))?;
    if updated["id"].as_str() != Some(id) || updated["noteId"].as_str() != Some(note_id)
        || updated["ocrText"].as_str() != Some(text)
    {
        return Err(CliError::runtime(format!("OCR write for attachment {id} was not confirmed.")));
    }
    Ok(Some(updated))
}

pub(super) fn after_import(session: &mut Session, imported: Value) -> Result<Value> {
    match index(session, &imported) {
        Ok(updated) => Ok(updated.unwrap_or(imported)),
        Err(mut error) => {
            // The import transaction already committed. Retrying the import
            // would duplicate the attachment; report its ID even on failure.
            if let Some(id) = imported["id"].as_str() {
                error.message = format!(
                    "Attachment {id} was imported, but text indexing failed: {} Retry with attachment reindex {id}.",
                    error.message
                );
            }
            Err(error)
        }
    }
}

pub(super) fn reindex(session: &mut Session, options: &Options) -> Result<Output> {
    let (requested, owner) = if options.has("missing") {
        if !options.positionals.is_empty() {
            return Err(CliError::usage("Choose an attachment ID or --missing."));
        }
        (None, options.value("note").map(|value| validate_uuid(value, "note")).transpose()?)
    } else {
        (Some(validate_uuid(options.required(0, "attachment")?, "attachment")?), None)
    };
    // Only the global list selects ordinary, active, unlocked note owners.
    // A note-scoped list can include trash or detached assets. The core's
    // attachment.reindex refreshes owner indexes, not completed OCR results.
    let records = session.request("attachment.list", json!({}))?;
    let items = records.as_array().ok_or_else(|| CliError::runtime("Expected attachments."))?;
    let mut examined = 0_usize;
    let mut indexed = Vec::new();
    for item in items {
        let id = field(item, "id")?;
        if let Some(wanted) = requested.as_deref() {
            if !id.eq_ignore_ascii_case(wanted) {
                continue;
            }
        } else if owner.as_deref().is_some_and(|wanted| {
            item["noteId"].as_str().is_none_or(|id| !id.eq_ignore_ascii_case(wanted))
        }) || item["ocrText"].as_str().is_some_and(|text| !text.is_empty())
            || !matches!(item["kind"].as_str(), Some("image" | "sketch" | "pdf"))
        {
            continue;
        }
        examined += 1;
        if index(session, item)?.is_some() {
            indexed.push(id.to_ascii_uppercase());
        }
        if requested.is_some() {
            break;
        }
    }
    if let Some(id) = requested.filter(|_| examined == 0) {
        return Err(CliError::not_found(format!("Attachment {id} not found.")));
    }
    let text = format!("Indexed text from {} of {examined} attachment(s).", indexed.len());
    Ok(Output::raw(json!({"examined":examined, "indexed":indexed}), text))
}
