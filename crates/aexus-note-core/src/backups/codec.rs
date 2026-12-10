//! SQL-to-manifest codecs preserve Swift camelCase fields and JSON/Data distinctions.
use base64::{engine::general_purpose::STANDARD, Engine};
use rusqlite::{params_from_iter, types::{Value as SqlValue, ValueRef}, Connection};
use serde_json::{Map, Value};

use crate::{Error, Result};

pub(super) const ENTITIES: &[(&str, &str)] = &[
    ("folders", "folders"),
    ("smartFolders", "smart_folders"),
    ("attachments", "attachments"),
    ("versions", "note_versions"),
    ("templates", "templates"),
    ("workspaceDatabases", "workspace_databases"),
    ("workspaceItems", "workspace_items"),
    ("drawioDiagrams", "drawio_diagrams"),
    ("drawioNodeBindings", "drawio_node_bindings"),
    ("taskCategories", "task_categories"),
    ("blockPages", "block_pages"),
    ("mindMapDocuments", "mindmap_documents"),
    ("entityCrossLinks", "entity_cross_links"),
    // Additive keys are ignored by Swift's v2 decoder and preserve newer Pad/Map state.
    ("drawioFolders", "drawio_folders"),
    ("topologyFolders", "topology_folders"),
    ("topologyMaps", "topology_maps"),
    ("topologyDetachedNotes", "topology_detached_notes"),
    ("drawioDetachedNotes", "drawio_detached_notes"),
];

pub(super) fn rows(connection: &Connection, table: &str) -> Result<Vec<Value>> {
    let predicate = if table == "note_versions" {
        " WHERE note_id IN (SELECT id FROM notes WHERE is_locked = 0)"
    } else { "" };
    let mut statement = connection.prepare(&format!("SELECT * FROM {table}{predicate} ORDER BY rowid;"))?;
    let columns = statement.column_names().map(str::to_owned).collect::<Vec<_>>();
    let mut cursor = statement.query([])?;
    let mut result = Vec::new();
    while let Some(row) = cursor.next()? {
        let mut object = Map::new();
        for (index, column) in columns.iter().enumerate() {
            object.insert(key(table, column), from_sql(table, column, row.get_ref(index)?)?);
        }
        let mut value = Value::Object(object);
        if table == "templates" {
            let content = value["document"].clone();
            if let Some(document) = content.get("document") {
                value["document"] = document.clone();
                if let Some(attachments) = content.get("attachments") {
                    value["attachments"] = attachments.clone();
                }
            }
        }
        result.push(value);
    }
    Ok(result)
}

pub(super) fn insert_rows(connection: &Connection, table: &str, records: &[Value]) -> Result<()> {
    let mut information = connection.prepare("SELECT name FROM pragma_table_info(?1) ORDER BY cid;")?;
    let columns = information.query_map([table], |row| row.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    for record in records {
        let object = record.as_object().ok_or_else(|| Error::Message(format!(
            "Backup entity for {table} must be an object",
        )))?;
        let mut selected = Vec::new();
        let mut values = Vec::new();
        for column in &columns {
            let field = key(table, column);
            if let Some(value) = object.get(&field) {
                selected.push(column.as_str());
                values.push(to_sql(table, column, value, record)?);
            }
        }
        if selected.is_empty() {
            return Err(Error::Message(format!("Backup entity for {table} has no persisted fields")));
        }
        let placeholders = vec!["?"; selected.len()].join(",");
        let sql = format!("INSERT INTO {table} ({}) VALUES ({placeholders});", selected.join(","));
        connection.execute(&sql, params_from_iter(values.iter()))?;
    }
    Ok(())
}

pub(super) fn decode_data(value: &Value, label: &str) -> Result<Option<Vec<u8>>> {
    if value.is_null() {
        return Ok(None);
    }
    let encoded = value.as_str().ok_or_else(|| Error::Message(format!("{label} must be base64 data")))?;
    STANDARD.decode(encoded).map(Some)
        .map_err(|_| Error::Message(format!("Invalid base64 data in {label}")))
}

pub(super) fn dictionary(value: &Value) -> Result<Vec<(String, Value)>> {
    match value {
        Value::Null => Ok(Vec::new()),
        Value::Object(object) => Ok(object.iter().map(|(key, value)| (key.clone(), value.clone())).collect()),
        Value::Array(items) if items.as_chunks::<2>().1.is_empty() => {
            items.as_chunks::<2>().0.iter().map(|pair| {
                pair[0].as_str().map(|key| (key.to_owned(), pair[1].clone()))
                    .ok_or_else(|| Error::Message("Invalid UUID dictionary key in backup".into()))
            }).collect()
        }
        _ => Err(Error::Message("Invalid UUID dictionary in backup".into())),
    }
}

pub(super) fn swift_dictionary(entries: impl IntoIterator<Item = (String, Value)>) -> Value {
    Value::Array(entries.into_iter().flat_map(|(key, value)| [Value::String(key), value]).collect())
}

fn key(table: &str, column: &str) -> String {
    match (table, column) {
        ("note_versions", "document_json") => "documentJSON".into(),
        ("drawio_diagrams", "sync_edges_to_links") => "syncEdgesToNoteLinks".into(),
        _ => camel_case(column.strip_suffix("_json").unwrap_or(column)),
    }
}

fn camel_case(column: &str) -> String {
    let mut result = String::with_capacity(column.len());
    let mut uppercase = false;
    for character in column.chars() {
        if character == '_' {
            uppercase = true;
        } else if uppercase {
            result.extend(character.to_uppercase());
            uppercase = false;
        } else {
            result.push(character);
        }
    }
    result
}

fn is_boolean(column: &str) -> bool {
    column.starts_with("is_") || column.starts_with("has_")
        || matches!(column, "auto_bind_new_nodes" | "sync_edges_to_links")
}

fn json_column(table: &str, column: &str) -> bool {
    column.ends_with("_json") && !(table == "note_versions" && column == "document_json")
}

fn from_sql(table: &str, column: &str, value: ValueRef<'_>) -> Result<Value> {
    if matches!(value, ValueRef::Null) {
        return Ok(Value::Null);
    }
    if json_column(table, column) {
        let bytes = match value {
            ValueRef::Text(bytes) | ValueRef::Blob(bytes) => bytes,
            _ => return Err(Error::Message(format!("Invalid JSON storage in {table}.{column}"))),
        };
        return Ok(serde_json::from_slice(bytes)?);
    }
    Ok(match value {
        ValueRef::Null => Value::Null,
        ValueRef::Integer(number) if is_boolean(column) => Value::Bool(number != 0),
        ValueRef::Integer(number) => Value::from(number),
        ValueRef::Real(number) if number.is_finite() => Value::from(number),
        ValueRef::Real(_) => return Err(Error::Message(format!("Non-finite number in {table}.{column}"))),
        ValueRef::Text(bytes) => Value::String(std::str::from_utf8(bytes)
            .map_err(|_| Error::Message(format!("Invalid UTF-8 in {table}.{column}")))?.to_owned()),
        ValueRef::Blob(bytes) => Value::String(STANDARD.encode(bytes)),
    })
}

fn to_sql(table: &str, column: &str, value: &Value, record: &Value) -> Result<SqlValue> {
    if value.is_null() {
        return Ok(SqlValue::Null);
    }
    if column == "document_json" && matches!(table, "notes" | "templates") {
        let content = if table == "templates" && record["attachments"].as_array().is_some_and(|items| !items.is_empty()) {
            serde_json::json!({"document": value, "attachments": record["attachments"]})
        } else { value.clone() };
        return Ok(SqlValue::Blob(serde_json::to_vec(&content)?));
    }
    if json_column(table, column) {
        return Ok(SqlValue::Text(serde_json::to_string(value)?));
    }
    if matches!(column, "encrypted_payload" | "salt") || (table == "note_versions" && column == "document_json") {
        return Ok(match decode_data(value, column)? {
            Some(bytes) => SqlValue::Blob(bytes),
            None => SqlValue::Null,
        });
    }
    Ok(match value {
        Value::Null => SqlValue::Null,
        Value::Bool(flag) => SqlValue::Integer(i64::from(*flag)),
        Value::Number(number) => match number.as_i64() {
            Some(integer) => SqlValue::Integer(integer),
            None => SqlValue::Real(number.as_f64().ok_or_else(|| Error::Message("Invalid backup number".into()))?),
        },
        Value::String(text) => SqlValue::Text(text.clone()),
        _ => return Err(Error::Message(format!("Invalid scalar value for {table}.{column}"))),
    })
}
