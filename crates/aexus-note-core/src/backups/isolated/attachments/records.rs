//! Per-record relocation: document segments refer to attachment IDs, not paths.
use std::collections::HashSet;

use rusqlite::{params, Connection};
use serde_json::Value;

use super::Copies;
use crate::{detached_assets, util, Error, Result};

pub(super) fn copy(conn: &Connection, copies: &mut Copies<'_>) -> Result<()> {
    let mut statement = conn.prepare(
        "SELECT id,relative_path,filename,byte_size FROM attachments ORDER BY id",
    )?;
    let rows = statement.query_map([], |row| Ok((
        row.get::<_, String>(0)?, row.get::<_, String>(1)?,
        row.get::<_, String>(2)?, row.get::<_, i64>(3)?,
    )))?.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for (id, relative, filename, size) in rows {
        if let Some(path) = copies.place(&relative, &filename, size)? {
            conn.execute("UPDATE attachments SET relative_path=?1 WHERE id=?2", params![path, id])?;
        }
    }
    for record in detached_assets::all(conn)? {
        if let Some(path) = place_record(copies, &record)? {
            detached_assets::set_relative_path(conn, util::required_str(&record, "id")?, &path)?;
        }
    }
    templates(conn, copies)?;
    page_covers(conn, copies)
}

fn place_record(copies: &mut Copies<'_>, record: &Value) -> Result<Option<String>> {
    let size = record["byteSize"].as_i64()
        .ok_or_else(|| Error::Message("Invalid attachment byteSize".into()))?;
    copies.place(util::required_str(record, "relativePath")?, util::required_str(record, "filename")?, size)
}

fn templates(conn: &Connection, copies: &mut Copies<'_>) -> Result<()> {
    let mut statement = conn.prepare("SELECT id FROM templates ORDER BY id")?;
    let ids = statement.query_map([], |row| row.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for id in ids {
        let bytes: Vec<u8> = conn.query_row(
            "SELECT CAST(document_json AS BLOB) FROM templates WHERE id=?1", [&id], |row| row.get(0),
        )?;
        let mut content: Value = serde_json::from_slice(&bytes)?;
        let Some(records) = content.get_mut("attachments").and_then(Value::as_array_mut) else { continue };
        let mut seen = HashSet::new();
        let mut changed = false;
        for record in records {
            let attachment_id = util::required_str(record, "id")?;
            let owner = util::required_str(record, "noteId")?;
            if !owner.eq_ignore_ascii_case(&id) || !seen.insert(attachment_id.to_ascii_uppercase()) {
                return Err(Error::Message(format!("Ambiguous attachment ownership in template {id}")));
            }
            if let Some(path) = place_record(copies, record)? {
                record["relativePath"] = Value::String(path);
                changed = true;
            }
        }
        if changed {
            conn.execute("UPDATE templates SET document_json=?1 WHERE id=?2",
                params![serde_json::to_vec(&content)?, id])?;
        }
    }
    Ok(())
}

fn page_covers(conn: &Connection, copies: &mut Copies<'_>) -> Result<()> {
    let files_mod = super::super::super::files::has_table(conn, "block_pages")?;
    if !files_mod {
        return Ok(());
    }
    let mut statement = conn.prepare(
        "SELECT id,cover_style FROM block_pages WHERE cover_style IS NOT NULL ORDER BY id",
    )?;
    let rows = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for (id, cover) in rows {
        let Some((_, ext)) = super::super::super::files::managed_cover_leaf(&cover)? else {
            continue;
        };
        if let Some(path) = copies.place_cover(&cover, &ext)? {
            conn.execute("UPDATE block_pages SET cover_style=?1 WHERE id=?2", params![path, id])?;
        }
    }
    Ok(())
}
