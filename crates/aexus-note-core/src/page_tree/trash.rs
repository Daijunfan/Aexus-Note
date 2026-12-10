//! A confirmation covers exactly the entries shown by trash.list. Validate
//! the entire snapshot before touching links, attachments, or Page parents.
use super::{array, purge, records, string, Kind, Record};
use crate::{util::check_expected, Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashSet;

fn changed() -> Error {
    Error::Message("Trash contents changed. Review the current selection before emptying it.".into())
}

fn check_confirmation(versions: &Value, affected: &[Record]) -> Result<()> {
    let tokens = versions.as_object()
        .ok_or_else(|| Error::Message("expectedUpdatedAts must be an object".into()))?;
    if tokens.len() != affected.len() {
        return Err(changed());
    }
    let mut used = HashSet::with_capacity(tokens.len());
    for record in affected {
        let reference = &record.reference;
        let typed = format!("{}:{}", reference.kind.name(), reference.id);
        // A bare UUID is accepted only if it identifies a single affected row.
        // Two kinds can share one UUID; never let an alias stand for another row.
        let (key, token) = match (tokens.get(&typed), tokens.get(&reference.id)) {
            (Some(value), None) => (typed, value),
            (None, Some(value)) => (reference.id.clone(), value),
            _ => return Err(changed()),
        };
        if !used.insert(key) {
            return Err(changed());
        }
        let entity = if reference.kind == Kind::Note { "note" } else { "page" };
        check_expected(&json!({"expectedUpdatedAt": token}), entity, &reference.id, record.updated)?;
    }
    Ok(())
}

pub(super) fn empty(conn: &Connection, payload: &Value) -> Result<Value> {
    let kind = string(payload, "kind").map(Kind::parse).transpose()?;
    let versions = payload.get("expectedUpdatedAts");
    let affected: Vec<_> = records(conn)?.into_iter().filter(|row| {
        row.deleted && kind.is_none_or(|scope| row.reference.kind == scope)
            && (versions.is_none() || row.visible)
    }).collect();
    if let Some(tokens) = versions {
        check_confirmation(tokens, &affected)?;
    }

    let mut notes = Vec::new();
    let mut paths = Vec::new();
    for row in &affected {
        let result = purge(conn, &row.reference)?;
        notes.extend(array(&result, "purgedNoteIds"));
        paths.extend(array(&result, "purgedAttachmentPaths"));
    }
    Ok(json!({"deleted":true, "count":affected.len(),
              "purgedNoteIds":notes, "purgedAttachmentPaths":paths}))
}
