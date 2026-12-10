//! The public attachment CLI is scoped to active, unlocked ordinary notes.
//! A note-scoped core list also supports trash and detached editors, so apply
//! CLI filters only after obtaining the global list, as UtilityCommands does.
use std::collections::HashSet;

use crate::args::{validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::platform::{Mode, Query};
use crate::{output::Output, session::Session};
use serde_json::{json, Value};

fn visible(session: &mut Session) -> Result<Vec<Value>> {
    match session.request("attachment.list", json!({}))? {
        Value::Array(records) => Ok(records),
        _ => Err(CliError::runtime("Expected attachments.")),
    }
}

pub(super) fn visible_id(session: &mut Session, requested: &str) -> Result<String> {
    visible(session)?.into_iter().find_map(|record| {
        record["id"].as_str().filter(|id| id.eq_ignore_ascii_case(requested)).map(str::to_owned)
    }).ok_or_else(|| CliError::not_found(format!("Attachment {requested} not found.")))
}

pub(super) fn kind(value: &str) -> Result<&'static str> {
    const KINDS: [&str; 5] = ["image", "pdf", "audio", "sketch", "file"];
    KINDS.into_iter().find(|kind| kind.eq_ignore_ascii_case(value))
        .ok_or_else(|| CliError::usage(format!("Invalid kind '{value}'. Use {}.", KINDS.join(", "))))
}

fn matching_titles(session: &mut Session, query: &Query) -> Result<HashSet<String>> {
    if query.is_empty() {
        return Ok(HashSet::new());
    }
    let notes = session.request("note.list", json!({"isLocked":false}))?;
    let notes = notes.as_array().ok_or_else(|| CliError::runtime("Expected note summaries."))?;
    Ok(notes.iter().filter(|note| {
        note["isLocked"].as_bool() == Some(false)
            && note["isDeleted"].as_bool() == Some(false)
            && note["title"].as_str().is_some_and(|title| query.contains(title))
    }).filter_map(|note| note["id"].as_str().map(str::to_owned)).collect())
}

pub(super) fn list(session: &mut Session, options: &Options) -> Result<Output> {
    let requested_kind = options.value("kind").map(kind).transpose()?;
    let owner = options.value("note").map(|value| validate_uuid(value, "note")).transpose()?;
    let query = Query::new(options.value("query").unwrap_or(""), Mode::CaseInsensitive);
    let titles = matching_titles(session, &query)?;
    let mut records = visible(session)?;
    records.retain(|record| {
        let Some(note_id) = record["noteId"].as_str() else { return false };
        requested_kind.is_none_or(|kind| record["kind"].as_str() == Some(kind))
            && owner.as_deref().is_none_or(|id| note_id.eq_ignore_ascii_case(id))
            && (query.is_empty() || titles.contains(note_id)
                || ["filename", "mimeType", "ocrText"].iter()
                    .filter_map(|key| record[*key].as_str()).any(|text| query.contains(text)))
    });
    let text = records.iter().map(|record| format!("{}\t{}\t{}",
        record["id"].as_str().unwrap_or(""), record["kind"].as_str().unwrap_or(""),
        record["filename"].as_str().unwrap_or(""))).collect::<Vec<_>>().join("\n");
    let data = Value::Array(records.into_iter().map(super::public_attachment).collect());
    Ok(Output::raw(data, text))
}
