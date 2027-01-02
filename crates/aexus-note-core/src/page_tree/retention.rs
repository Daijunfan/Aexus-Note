//! Notes-only retention. The native host supplies time through a Rust call,
//! never an operation payload. The store owns the write and file transactions.
use super::{check_versions, prepare_purge, Kind, Reference};
use crate::{Error, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};

#[cfg(test)]
mod tests;

const DAY_SECONDS: f64 = 86_400.0;
const RETENTION_DAYS: f64 = 30.0;

pub(crate) fn expire_notes(conn: &Connection, now: f64) -> Result<Value> {
    if !now.is_finite() {
        return Err(Error::Message("Invalid retention clock".into()));
    }
    purge_before(conn, now - RETENTION_DAYS * DAY_SECONDS, None)
}

// Preserve the explicit batch command, including its optional per-note CAS.
// Its clock always comes from the system, regardless of untrusted input.
pub(super) fn purge_old_notes(conn: &Connection, payload: &Value) -> Result<Value> {
    let days = payload.get("olderThanDays").and_then(Value::as_f64)
        .unwrap_or(RETENTION_DAYS).max(0.0);
    purge_before(conn, crate::util::now() - days * DAY_SECONDS, Some(payload))
}

struct Candidate {
    note: Reference,
    updated: f64,
    deleted: f64,
}

fn candidates(conn: &Connection, cutoff: f64) -> Result<Vec<Candidate>> {
    // Swift uses a strict cutoff. Pages have no deleted_at; do not infer an
    // expiry from updated_at or from the trash group of a mixed subtree.
    let mut query = conn.prepare(
        "SELECT id,updated_at,deleted_at FROM notes
         WHERE is_deleted=1 AND deleted_at IS NOT NULL AND deleted_at < ?1
         ORDER BY deleted_at,id",
    )?;
    let rows = query.query_map([cutoff], |row| Ok(Candidate {
        note: Reference { kind: Kind::Note, id: row.get(0)? },
        updated: row.get(1)?,
        deleted: row.get(2)?,
    }))?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

fn purge_before(conn: &Connection, cutoff: f64, manual: Option<&Value>) -> Result<Value> {
    if conn.is_autocommit() || !cutoff.is_finite() {
        return Err(Error::Message("Retention requires a transaction and a finite cutoff".into()));
    }
    let targets = candidates(conn, cutoff)?;
    if let Some(payload) = manual {
        let refs = targets.iter().map(|target| target.note.clone()).collect::<Vec<_>>();
        check_versions(conn, payload, &refs)?;
    }
    let mut ids = Vec::with_capacity(targets.len());
    let mut paths = Vec::new();
    for target in targets {
        if !target.updated.is_finite() || !target.deleted.is_finite() {
            return Err(Error::Message("Invalid version or deletion timestamp in trash".into()));
        }
        paths.extend(prepare_purge(conn, &target.note)?.0);
        // Recheck both the observed version and eligibility at deletion. On a
        // mismatch the store rolls back this whole batch, including its indexes.
        // FK SET NULL detaches surviving children; they are never walked here.
        let deleted = conn.execute(
            "DELETE FROM notes WHERE id=?1 AND updated_at=?2 AND is_deleted=1
             AND deleted_at=?3 AND deleted_at < ?4",
            params![target.note.id, target.updated, target.deleted, cutoff],
        )?;
        if deleted != 1 {
            return Err(Error::Message(format!("Trash entry changed: {}", target.note.id)));
        }
        ids.push(target.note.id);
    }
    Ok(json!({"deleted":true,"count":ids.len(),"purgedNoteIds":ids,"purgedAttachmentPaths":paths}))
}
