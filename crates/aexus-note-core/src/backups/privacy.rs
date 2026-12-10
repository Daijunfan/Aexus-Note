//! A portable snapshot never contains plaintext projections of a locked note.
use rusqlite::{params, Connection};
use serde_json::Value;

use crate::{document, notes, studios, Error, Result};

struct LockedNote {
    id: String,
    payload: Option<Vec<u8>>,
    salt: Option<Vec<u8>>,
}

pub(super) fn scrub(connection: &Connection) -> Result<()> {
    let mut statement = connection.prepare("SELECT id, encrypted_payload, salt FROM notes WHERE is_locked = 1;")?;
    let rows = statement.query_map([], |row| Ok(LockedNote {
        id: row.get(0)?, payload: row.get(1)?, salt: row.get(2)?,
    }))?;
    let locked = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for note in locked {
        let payload = note.payload.ok_or_else(|| Error::Message(format!(
            "Locked note {} has no encrypted payload", note.id,
        )))?;
        if payload.len() < 44 {
            return Err(Error::Message(format!("Locked note {} has a truncated encrypted payload", note.id)));
        }
        if note.salt.as_deref().is_some_and(|salt| salt != &payload[..16]) {
            return Err(Error::Message(format!("Locked note {} has inconsistent encryption salt", note.id)));
        }
        connection.execute(
            "UPDATE notes SET document_json = NULL, plain_text = '', snippet = '', tags_json = '[]',
             has_checklist = 0, has_attachments = 0, has_tables = 0, has_sketches = 0,
             has_links = 0, has_math = 0, word_count = 0, character_count = 0,
             thumbnail_attachment_id = NULL, salt = ?1 WHERE id = ?2;",
            params![&payload[..16], note.id],
        )?;
        connection.execute("DELETE FROM note_versions WHERE note_id = ?1;", [&note.id])?;
        connection.execute("UPDATE attachments SET ocr_text = NULL WHERE note_id = ?1;", [&note.id])?;
        notes::refresh_indexes(connection, &note.id)?;
        studios::redact_note(connection, &note.id)?;
    }
    let mut statement = connection.prepare("SELECT id, CAST(document_json AS BLOB) FROM notes WHERE is_locked = 0;")?;
    let mut cursor = statement.query([])?;
    while let Some(row) = cursor.next()? {
        let id: String = row.get(0)?;
        let bytes: Option<Vec<u8>> = row.get(1)?;
        let bytes = bytes.ok_or_else(|| Error::Message(format!("Note {id} has no document data")))?;
        let document: Value = serde_json::from_slice(&bytes)?;
        document::analyze(&document)?;
    }
    Ok(())
}
