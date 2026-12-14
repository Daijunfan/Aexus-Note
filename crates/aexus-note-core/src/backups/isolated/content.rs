//! Validate persisted payloads before exposing the new workspace to a client.
use rusqlite::Connection;
use serde_json::Value;

use crate::{document, settings, Error, Result};

pub(super) fn validate(conn: &Connection) -> Result<()> {
    if let Some(bytes) = settings::metadata(conn, "app_settings_json")? {
        let value: Value = serde_json::from_slice(&bytes)?;
        if !value.is_object() {
            return Err(Error::Message("Imported settings must be a JSON object".into()));
        }
    }
    for table in ["templates", "note_versions", "drawio_detached_notes", "topology_detached_notes"] {
        let sql = format!("SELECT CAST(document_json AS BLOB) FROM {table}");
        let mut statement = conn.prepare(&sql)?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            let bytes: Vec<u8> = row.get(0)?;
            let content: Value = serde_json::from_slice(&bytes)?;
            if table == "templates" {
                if content.get("attachments").is_some_and(|value| !value.is_null() && !value.is_array()) {
                    return Err(Error::Message("Template attachments must be an array".into()));
                }
                document::validate(content.get("document").unwrap_or(&content))?;
            } else {
                document::validate(&content)?;
            }
        }
    }
    for (table, fields) in [
        ("notes", "tags_json"),
        ("smart_folders", "rules_json"),
        ("workspace_databases", "columns_json,properties_json,views_json,advanced_config_json"),
        ("workspace_items", "tags_json,subtasks_json,property_values_json"),
        ("block_pages", "blocks_json,properties_json"),
        ("mindmap_documents", "nodes_json,annotations_json"),
        ("topology_maps", "nodes_json,edges_json"),
    ] {
        let sql = format!("SELECT {fields} FROM {table}");
        let mut statement = conn.prepare(&sql)?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            for (index, field) in fields.split(',').enumerate() {
                let value: Value = serde_json::from_slice(row.get_ref(index)?.as_bytes()
                    .map_err(|_| Error::Message(format!("Expected JSON in {table}.{field}")))?)?;
                if !value.is_object() && !value.is_array() {
                    return Err(Error::Message(format!("Invalid document shape in {table}.{field}")));
                }
            }
        }
    }
    let has_mindmap_col: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pragma_table_info('topology_maps') WHERE name='mindmap_json')",
        [],
        |r| r.get(0),
    )?;
    if has_mindmap_col {
        let mut stmt = conn.prepare("SELECT mindmap_json FROM topology_maps WHERE mindmap_json IS NOT NULL")?;
        let mut rows = stmt.query([])?;
        while let Some(row) = rows.next()? {
            let value: Value = serde_json::from_slice(
                row.get_ref(0)?.as_bytes().map_err(|_| Error::Message("Expected JSON in topology_maps.mindmap_json".into()))?,
            )?;
            if !value.is_object() {
                return Err(Error::Message("Invalid document shape in topology_maps.mindmap_json".into()));
            }
        }
    }
    Ok(())
}
