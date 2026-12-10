//! Persistence for Pad, Map, MindMap, and cross-module links.
//! Parsing, XML preservation, DSL conversion and layout live in the pure canvas crate.
use rusqlite::Connection;
use serde_json::Value;

use crate::{Error, Result};

mod canvas;
mod canvas_bindings;
mod canvas_conversion;
mod canvas_copy;
mod canvas_notes;
mod canvas_synthesis;
mod canvas_templates;
mod note_projection;
mod note_outline;
mod detached;
mod folders;
mod links;
mod mindmap;
mod mindmap_tree;
mod privacy;
mod topology;
mod topology_copy;

pub(crate) use privacy::{redact_note, remove_note_references};
pub(crate) use note_projection::edit_explicit_connection;
pub(crate) use note_outline::compile as compile_note;

pub(crate) fn compile_canvas(conn:&Connection,payload:&Value,readable:&std::collections::HashMap<String,Value>)->Result<Value>{
    if payload.get("mindmapId").is_some(){canvas_notes::compile_mindmap(conn,payload)}
    else{canvas_synthesis::compile(conn,payload,readable)}
}

fn pure(operation: &str, payload: Value) -> Result<Value> {
    aexus_note_canvas::execute(operation,payload).map_err(Error::Message)
}

/// Public command-line writes index the diagram without editing bound Notes.
/// Select this path directly from the Store opener, never from JSON flags.
pub(crate) fn cli_canvas(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    use crate::Client::PublicCli;
    match operation {
        "canvas.create" => canvas::save_for(conn, payload, true, PublicCli),
        "canvas.update" | "canvas.move" | "canvas.rename" => canvas::save_for(conn, payload, false, PublicCli),
        "canvas.import" => canvas_conversion::import(conn, payload, PublicCli),
        "canvas.createLinkedNote" => canvas_notes::create_linked(conn, payload, PublicCli),
        op if op.starts_with("canvas.binding.") => canvas_bindings::execute_for(conn, op, payload, PublicCli),
        _ => execute(conn, operation, payload),
    }
}

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    if operation=="mindmap.compileToNote"{return canvas_notes::compile_mindmap(conn,payload);}
    if operation.starts_with("canvas.folder.") {
        return folders::execute(conn,false,operation.rsplit('.').next().unwrap_or(""),payload);
    }
    if operation.starts_with("topology.folder.") {
        return folders::execute(conn,true,operation.rsplit('.').next().unwrap_or(""),payload);
    }
    if operation.starts_with("canvas.detached.") {
        return detached::execute(conn,false,operation.rsplit('.').next().unwrap_or(""),payload);
    }
    if operation.starts_with("topology.detached.") {
        return detached::execute(conn,true,operation.rsplit('.').next().unwrap_or(""),payload);
    }
    if operation.starts_with("canvas.") { return canvas::execute(conn,operation,payload); }
    if operation.starts_with("topology.") { return topology::execute(conn,operation,payload); }
    if operation.starts_with("mindmap.") { return mindmap::execute(conn,operation,payload); }
    if operation.starts_with("cross-link.") || operation.starts_with("crosslink.") { return links::execute(conn,operation,payload); }
    Err(Error::Message(format!("Unknown studio operation: {operation}")))
}

fn parse_json(row: &rusqlite::Row<'_>, index: usize) -> rusqlite::Result<Value> {
    let text: String = row.get(index)?;
    serde_json::from_str(&text).map_err(|error|
        rusqlite::Error::FromSqlConversionFailure(index,rusqlite::types::Type::Text,Box::new(error)))
}
