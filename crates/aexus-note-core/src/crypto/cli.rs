//! The Swift command-line client accepts explicit credentials before dispatch.
//! All state checks below share the store's current SQL transaction.
use super::{execute, is_locked, lock_note, required_password, SessionEffect, SessionState, SALT_KEY, VERIFIER_KEY};
use crate::{notes, settings, util, Result};
use rusqlite::Connection;
use serde_json::Value;

/// Only the dedicated CLI entry point can opt into a per-note password.
/// A partial master configuration must fail closed, just like a configured one.
pub(crate) fn lock_cli(conn: &Connection, sessions: &mut SessionState, payload: &Value) -> Result<Value> {
    let password = required_password(payload, "password")?;
    let unconfigured = settings::metadata(conn, VERIFIER_KEY)?.is_none()
        && settings::metadata(conn, SALT_KEY)?.is_none();
    lock_note(conn, sessions, payload, unconfigured.then_some(password))
}

/// Swift unlock returns plaintext as-is. Its --remove variant then saves that
/// same document even when no decryption was needed (NoteRepository:499,536).
pub(crate) fn unlock_cli(
    conn: &Connection,
    sessions: &mut SessionState,
    operation: &str,
    payload: &Value,
) -> Result<Value> {
    let id = util::required_str(payload, "id")?;
    required_password(payload, "password")?;
    if is_locked(conn, id)? {
        return execute(conn, sessions, operation, payload);
    }
    let note = notes::get(conn, id)?;
    if operation == "note.unlock" {
        return Ok(note);
    }
    util::check_expected(payload, "note", id, note["updatedAt"].as_f64().unwrap_or(0.0))?;
    notes::write_content(conn, id, &note["document"], true)?;
    sessions.pending.push(SessionEffect::Plaintext(id.to_owned()));
    notes::get(conn, id)
}
