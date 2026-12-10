//! Authored note connections and the compatible legacy topology projection.
use crate::crypto::{self, SessionState};
use crate::util::{check_expected, required_str};
use crate::{document, search, studios, Error, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

pub(super) fn set(conn: &Connection, payload: &Value) -> Result<Value> {
    apply(conn, None, payload)
}

pub(crate) fn set_with_session(
    conn: &Connection,
    sessions: &mut SessionState,
    payload: &Value,
) -> Result<Value> {
    apply(conn, Some(sessions), payload)
}

fn apply(conn: &Connection, mut sessions: Option<&mut SessionState>, p: &Value) -> Result<Value> {
    let source = required_str(p, "sourceId")?;
    let target = required_str(p, "targetId")?;
    let connected = p["connected"].as_bool()
        .ok_or_else(|| Error::Message("connected must be a boolean.".into()))?;
    let before = match sessions.as_deref_mut() {
        Some(session) => crypto::note_get(conn, session, source)?,
        None => super::get(conn, source)?,
    };
    if before["isDeleted"].as_bool() == Some(true) {
        return Err(Error::Message(format!("Note not found: {source}")));
    }
    let locked = before["isLocked"].as_bool() == Some(true);
    if locked && before["isUnlocked"].as_bool() != Some(true) {
        return Err(Error::Message("Unlock this note before editing its links.".into()));
    }
    check_expected(p, "note", source, before["updatedAt"].as_f64().unwrap_or(0.0))?;
    if source.eq_ignore_ascii_case(target) {
        return Err(Error::Message("A note cannot link to itself.".into()));
    }

    let body = &before["document"];
    let existing = before["outgoingLinks"].as_array().into_iter().flatten().find(|link| {
        link["targetNoteId"].as_str().is_some_and(|id| id.eq_ignore_ascii_case(target))
    });
    // A plaintext disconnect may remove only the title resolved by its
    // published edge. A structured UUID can still refer to an orphan.
    let title = if !connected && !locked {
        existing.and_then(|link| link["targetTitle"].as_str()).unwrap_or("").to_owned()
    } else {
        target_title(conn, target, connected)?
    };
    let references = document::references(body);
    let explicit = references.iter().any(|reference| {
        reference.target_id.as_deref().is_some_and(|id| id.eq_ignore_ascii_case(target))
    });
    // On plaintext connect, a missing projection requires an explicit link
    // even if a currently matching wiki marker exists in the document.
    let textual = (locked || !connected) && text_points_to(conn, &references, target, &title)?;
    let edit = if connected {
        existing.is_none() && !explicit && !textual
    } else {
        explicit || textual
    };
    let mut doc = body.clone();
    if edit {
        // Never remove a same-title reference that belongs to a different note.
        let label = if connected || textual { title.as_str() } else { "" };
        studios::edit_explicit_connection(&mut doc, target, label, connected)?;
    }

    let removed = if connected { 0 } else {
        conn.execute(
            "DELETE FROM entity_cross_links WHERE source_kind='note' AND UPPER(source_id)=UPPER(?1)
             AND target_kind='note' AND UPPER(target_id)=UPPER(?2) AND source_sub_id IS NULL
             AND target_sub_id IS NULL AND relation_type='reference'",
            params![source, target],
        )?
    };
    let changed = doc != *body;
    let saved = if changed && locked {
        let session = sessions.ok_or_else(|| Error::Message("Unlock this note before editing its links.".into()))?;
        // Build a fresh patch. Caller-controlled content, metadata and credentials
        // never become part of the authorized encrypted write.
        let update = json!({"id":source, "document":doc, "expectedUpdatedAt":before["updatedAt"]});
        crypto::save_locked(conn, session, &update)?
    } else if changed {
        super::save_document(conn, source, &doc)?
    } else if removed > 0 && !locked {
        super::get(conn, source)?
    } else {
        before
    };
    Ok(json!({"sourceId":source,"targetId":target,"connected":connected,
        "changed":changed || removed > 0,"note":saved}))
}

fn target_title(conn: &Connection, target: &str, connected: bool) -> Result<String> {
    if connected {
        let note = super::summary(conn, target)?;
        if note["isDeleted"].as_bool() == Some(true) {
            return Err(Error::Message(format!("Note not found: {target}")));
        }
        if note["isLocked"].as_bool() == Some(true) {
            return Err(Error::Message("A password is required to link a locked note.".into()));
        }
        return Ok(note["title"].as_str().unwrap_or("").to_owned());
    }
    // An orphaned structured reference can be removed by UUID alone.
    Ok(conn.query_row(
        "SELECT title FROM notes WHERE id=?1 AND is_locked=0 AND is_deleted=0",
        [target], |row| row.get::<_, String>(0),
    ).optional()?.unwrap_or_default())
}

/// Encrypted sources have no outgoing-link index. Mirror indexes::targets'
/// first active row per folded title, without writing a plaintext projection.
fn text_points_to(
    conn: &Connection,
    references: &[document::Reference],
    target: &str,
    title: &str,
) -> Result<bool> {
    let folded = search::fold(title.trim());
    if folded.is_empty() || !references.iter().any(|reference| {
        reference.target_id.is_none() && search::fold(reference.title.trim()) == folded
    }) {
        return Ok(false);
    }
    let mut statement = conn.prepare("SELECT id,title FROM notes WHERE is_deleted=0 ORDER BY rowid")?;
    let mut rows = statement.query([])?;
    while let Some(row) = rows.next()? {
        if search::fold(row.get::<_, String>(1)?.trim()) == folded {
            return Ok(row.get::<_, String>(0)?.eq_ignore_ascii_case(target));
        }
    }
    Ok(false)
}
