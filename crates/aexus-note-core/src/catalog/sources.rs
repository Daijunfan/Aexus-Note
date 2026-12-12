//! Build transient searchable text while excluding private note projections.
mod pages_workspace;
mod studios;

use super::index::{insert, SearchDocument};
use crate::util::required_str;
use crate::Result;
use rusqlite::{params, Connection};
use serde_json::Value;
use std::collections::HashMap;

pub(super) struct Visibility {
    private_notes: Vec<String>,
    readable_notes: HashMap<String,(String,String)>,
}

impl Visibility {
    fn linked_note(&self, id: Option<&str>) -> bool {
        id.is_none_or(|id| self.readable_notes.contains_key(&id.to_ascii_uppercase()))
    }
}

pub(super) fn populate(conn: &Connection) -> Result<()> {
    // In notes-only libraries there are no cross-studio links to resolve.
    // Avoid copying every note preview to populate an empty catalog.
    let has_sources: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM block_pages)
             OR EXISTS(SELECT 1 FROM workspace_databases)
             OR EXISTS(SELECT 1 FROM drawio_diagrams)
             OR EXISTS(SELECT 1 FROM mindmap_documents)
             OR EXISTS(SELECT 1 FROM topology_maps)", [], |row| row.get(0),
    )?;
    if !has_sources { return Ok(()); }
    let visibility = {
        let mut statement = conn.prepare("SELECT id,is_locked,is_deleted,title,snippet FROM notes")?;
        let rows = statement.query_map([],|row| Ok((row.get::<_,String>(0)?,row.get::<_,bool>(1)?,row.get::<_,bool>(2)?,row.get::<_,String>(3)?,row.get::<_,String>(4)?)))?;
        let mut private_notes = Vec::new();
        let mut readable_notes = HashMap::new();
        for row in rows {
            let (id,locked,deleted,title,snippet) = row?;
            if locked || deleted { private_notes.push(id); } else {
                readable_notes.insert(id.to_ascii_uppercase(),(title,snippet));
            }
        }
        Visibility {private_notes,readable_notes}
    };
    pages_workspace::populate(conn,&visibility)?;
    studios::populate(conn,&visibility)
}

fn add(conn: &Connection, kind: &'static str, mut metadata: Value, mut body: String) -> Result<()> {
    let id = required_str(&metadata,"id")?.to_owned();
    let title = metadata["title"].as_str().unwrap_or("").to_owned();
    let folder_id = metadata["folderId"].as_str().map(str::to_owned);
    metadata["snippet"] = Value::String(crate::document::prefix(body.trim(),240));
    let mut anchored_text = Vec::new();
    named_strings(&metadata["_searchLocations"],&["title","text","details"],&mut anchored_text,0);
    for text in anchored_text { body.push('\n');body.push_str(&text); }
    if kind=="page" {
        if let Some(properties)=metadata["properties"].as_object() {
            for (key,value) in properties.iter().filter(|(key,_)|!key.starts_with('_')) {
                if let Some(value)=value.as_str() {body.push('\n');body.push_str(key);body.push(' ');body.push_str(value);}
            }
        }
    }
    insert(conn,SearchDocument {kind,id,title,body,folder_id,metadata})
}

fn warning(conn: &Connection, kind: &str, id: &str, error: &str) -> Result<()> {
    conn.execute("INSERT INTO temp.aexus_search_warnings(kind,entity_id,error) VALUES(?,?,?)",params![kind,id,error])?;
    Ok(())
}

fn named_strings(value: &Value, keys: &[&str], output: &mut Vec<String>, depth: usize) {
    if depth>128 { return; }
    match value {
        Value::Array(values) => for value in values { named_strings(value,keys,output,depth+1); },
        Value::Object(object) => for (key,value) in object {
            if keys.contains(&key.as_str()) {
                if let Some(text) = value.as_str().filter(|text| !text.trim().is_empty()) { output.push(text.to_owned()); }
                else if let Some(values) = value.as_array() {
                    output.extend(values.iter().filter_map(Value::as_str).map(str::to_owned));
                }
            }
            if value.is_array() || value.is_object() { named_strings(value,keys,output,depth+1); }
        },
        _ => {}
    }
}

fn value_strings(value: &Value, output: &mut Vec<String>) {
    match value {
        Value::String(text) => output.push(text.to_owned()),
        Value::Array(values) => for value in values { value_strings(value,output); },
        Value::Object(object) => for value in object.values() { value_strings(value,output); },
        Value::Number(number) => output.push(number.to_string()),
        _ => {}
    }
}
