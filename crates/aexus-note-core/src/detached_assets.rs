//! Attachments owned by Pad and Map notes without changing the native v7 schema.
//!
//! Native attachments.note_id references only ordinary notes. Detached records use
//! a reserved namespace in the existing metadata table and the same binary layout.
//! Callers own the surrounding SQLite transaction and asset_files::FileTransaction.
use std::collections::HashMap;

use rusqlite::{params, Connection};
use serde_json::{json, Value};

use crate::{asset_files, settings, util, Error, Result};

#[path = "detached_assets/record.rs"]
mod record;

const PREFIX: &str = "detached_attachment:";

fn key(id: &str) -> String { format!("{PREFIX}{id}") }

/// A live detached owner must belong to exactly one extant Pad or Map.
pub(crate) fn owner_exists(conn: &Connection, id: &str) -> Result<bool> {
    let (ordinary, detached): (bool, i64) = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1),
            (SELECT COUNT(*) FROM drawio_detached_notes n
                JOIN drawio_diagrams d ON d.id=n.diagram_id WHERE n.id=?1)
            + (SELECT COUNT(*) FROM topology_detached_notes n
                JOIN topology_maps m ON m.id=n.map_id WHERE n.id=?1)",
        [id], |row| Ok((row.get(0)?, row.get(1)?)),
    )?;
    if detached > 1 || (ordinary && detached != 0) {
        return Err(Error::Message(format!("Attachment owner {id} is ambiguous")));
    }
    Ok(detached == 1)
}

fn require_owner(conn: &Connection, id: &str) -> Result<()> {
    if !owner_exists(conn, id)? { return Err(util::not_found("Detached attachment owner", id)); }
    Ok(())
}

fn checked_record(conn: &Connection, value: &Value) -> Result<Value> {
    let value = record::canonical(value)?;
    require_owner(conn, util::required_str(&value, "noteId")?)?;
    let id = util::required_str(&value, "id")?;
    let ordinary: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM attachments WHERE id=?1)", [id], |row| row.get(0),
    )?;
    if ordinary { return Err(Error::Message(format!("Attachment identifier {id} is already in use"))); }
    Ok(value)
}

/// Returns None only when the record does not exist; malformed records are errors.
pub(crate) fn raw_get(conn: &Connection, id: &str) -> Result<Option<Value>> {
    let Some(bytes) = settings::metadata(conn, &key(id))? else { return Ok(None); };
    let value = checked_record(conn, &serde_json::from_slice::<Value>(&bytes)?)?;
    if value["id"].as_str() != Some(id) {
        return Err(Error::Message("Detached attachment metadata key does not match its identifier".into()));
    }
    Ok(Some(value))
}

fn decode_rows(conn: &Connection, rows: Vec<(String, Vec<u8>)>) -> Result<Vec<Value>> {
    let mut records = Vec::with_capacity(rows.len());
    for (stored_key, bytes) in rows {
        let value = checked_record(conn, &serde_json::from_slice::<Value>(&bytes)?)?;
        if stored_key != key(util::required_str(&value, "id")?) {
            return Err(Error::Message("Detached attachment metadata key does not match its identifier".into()));
        }
        records.push(value);
    }
    records.sort_by(|a, b| {
        a["createdAt"].as_f64().unwrap_or(0.0).total_cmp(&b["createdAt"].as_f64().unwrap_or(0.0))
            .then_with(|| a["id"].as_str().cmp(&b["id"].as_str()))
    });
    Ok(records)
}

pub(crate) fn all(conn: &Connection) -> Result<Vec<Value>> {
    let mut statement = conn.prepare_cached(
        "SELECT key, CAST(value AS BLOB) FROM metadata WHERE key GLOB ?1 ORDER BY key",
    )?;
    let rows = statement.query_map([format!("{PREFIX}*")], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, Vec<u8>>(1)?))
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    decode_rows(conn, rows)
}

pub(crate) fn records_for_note(conn: &Connection, note_id: &str) -> Result<Vec<Value>> {
    require_owner(conn, note_id)?;
    let mut statement = conn.prepare_cached(
        "SELECT key, CAST(value AS BLOB) FROM metadata
         WHERE key GLOB ?1 AND json_valid(CAST(value AS TEXT))
           AND json_extract(CAST(value AS TEXT), '$.noteId') = ?2
         ORDER BY key",
    )?;
    let rows = statement.query_map(params![format!("{PREFIX}*"), note_id], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, Vec<u8>>(1)?))
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    decode_rows(conn, rows)
}

pub(crate) fn insert_record(conn: &Connection, value: &Value) -> Result<()> {
    let value = checked_record(conn, value)?;
    conn.execute(
        "INSERT INTO metadata(key,value) VALUES(?1,?2)",
        params![key(util::required_str(&value, "id")?), serde_json::to_vec(&value)?],
    )?;
    Ok(())
}

fn replace_record(conn: &Connection, value: &Value) -> Result<()> {
    let value = checked_record(conn, value)?;
    let changed = conn.execute(
        "UPDATE metadata SET value=?1 WHERE key=?2",
        params![serde_json::to_vec(&value)?, key(util::required_str(&value, "id")?)],
    )?;
    if changed != 1 {
        return Err(util::not_found("Detached attachment", util::required_str(&value, "id")?));
    }
    Ok(())
}

/// Removes metadata only; shared attachment operations schedule the binary removal.
pub(crate) fn delete_record(conn: &Connection, id: &str) -> Result<Value> {
    let value = raw_get(conn, id)?.ok_or_else(|| util::not_found("Detached attachment", id))?;
    conn.execute("DELETE FROM metadata WHERE key=?1", [key(id)])?;
    Ok(value)
}

pub(crate) fn update_ocr(conn: &Connection, id: &str, text: Option<&str>) -> Result<Value> {
    let mut value = raw_get(conn, id)?.ok_or_else(|| util::not_found("Detached attachment", id))?;
    value["ocrText"] = json!(text);
    replace_record(conn, &value)?;
    Ok(value)
}

/// Used only by staged backup restoration; file publication belongs to that caller.
pub(crate) fn set_relative_path(conn: &Connection, id: &str, path: &str) -> Result<()> {
    let mut value = raw_get(conn, id)?.ok_or_else(|| util::not_found("Detached attachment", id))?;
    value["relativePath"] = json!(path);
    replace_record(conn, &value)
}

/// Call before removing the detached note or its containing Pad/Map.
pub(crate) fn remove_for_owner(conn: &Connection, note_id: &str) -> Result<()> {
    for value in records_for_note(conn, note_id)? {
        asset_files::defer_delete(asset_files::resolved(conn, util::required_str(&value, "relativePath")?)?)?;
        delete_record(conn, util::required_str(&value, "id")?)?;
    }
    Ok(())
}

/// The target note must already exist. New files and metadata roll back with the caller.
pub(crate) fn clone_for_owner(
    conn: &Connection, source_id: &str, target_id: &str, document: &mut Value,
) -> Result<()> {
    if source_id == target_id {
        return Err(Error::Message("Detached attachment copies require a different owner".into()));
    }
    require_owner(conn, target_id)?;
    let records = records_for_note(conn, source_id)?;
    let mut replacements = HashMap::with_capacity(records.len());
    for mut value in records {
        let old_id = util::required_str(&value, "id")?.to_owned();
        let id = util::new_id();
        let filename = asset_files::sanitize_filename(util::required_str(&value, "filename")?);
        let relative = format!("Attachments/{target_id}/{id}-{filename}");
        let source = asset_files::resolved(conn, util::required_str(&value, "relativePath")?)?;
        asset_files::copy_new(conn, &source, &relative)?;
        value["id"] = json!(id);
        value["noteId"] = json!(target_id);
        value["filename"] = json!(filename);
        value["relativePath"] = json!(relative);
        insert_record(conn, &value)?;
        replacements.insert(old_id, id);
    }
    asset_files::remap_ids(document, &replacements);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn records_for_note_filters_in_sql_without_touching_sibling_owners() -> Result<()> {
        let conn = Connection::open_in_memory()?;
        conn.execute_batch(
            "CREATE TABLE metadata(key TEXT PRIMARY KEY, value BLOB);
             CREATE TABLE notes(id TEXT PRIMARY KEY);
             CREATE TABLE attachments(id TEXT PRIMARY KEY);
             CREATE TABLE drawio_diagrams(id TEXT PRIMARY KEY);
             CREATE TABLE drawio_detached_notes(id TEXT PRIMARY KEY, diagram_id TEXT NOT NULL);
             CREATE TABLE topology_maps(id TEXT PRIMARY KEY);
             CREATE TABLE topology_detached_notes(id TEXT PRIMARY KEY, map_id TEXT NOT NULL);
             INSERT INTO drawio_diagrams VALUES('PAD-1');
             INSERT INTO drawio_detached_notes VALUES('DN-A', 'PAD-1'), ('DN-B', 'PAD-1');",
        )?;
        let make = |id: &str, owner: &str, created: f64| {
            json!({
                "id": id,
                "noteId": owner,
                "kind": "image",
                "filename": format!("{id}.png"),
                "mimeType": "image/png",
                "byteSize": 12,
                "relativePath": format!("Attachments/{owner}/{id}.png"),
                "createdAt": created
            })
        };
        insert_record(&conn, &make("ATT-2", "DN-A", 20.0))?;
        insert_record(&conn, &make("ATT-1", "DN-A", 10.0))?;
        insert_record(&conn, &make("ATT-B", "DN-B", 5.0))?;
        // Insert an unrelated detached row referencing an orphan owner:
        // SQL filtering by noteId must not deserialize or validate unrelated owners.
        conn.execute(
            "INSERT INTO metadata(key, value) VALUES(?1, ?2)",
            params![
                key("ATT-ORPHAN"),
                serde_json::to_vec(&make("ATT-ORPHAN", "DN-MISSING", 1.0))?
            ],
        )?;

        let for_a = records_for_note(&conn, "DN-A")?;
        let ids_a: Vec<&str> = for_a.iter().filter_map(|v| v["id"].as_str()).collect();
        assert_eq!(ids_a, vec!["ATT-1", "ATT-2"]);

        let for_b = records_for_note(&conn, "DN-B")?;
        let ids_b: Vec<&str> = for_b.iter().filter_map(|v| v["id"].as_str()).collect();
        assert_eq!(ids_b, vec!["ATT-B"]);

        // Sibling records remain completely untouched when deleting DN-A's records.
        for rec in for_a {
            delete_record(&conn, rec["id"].as_str().unwrap())?;
        }
        assert!(records_for_note(&conn, "DN-A")?.is_empty());
        assert_eq!(records_for_note(&conn, "DN-B")?.len(), 1);
        Ok(())
    }
}
