//! Persistence for Pad, Map, MindMap, and cross-module links.
//! Parsing, XML preservation, DSL conversion and layout live in the pure canvas crate.
use rusqlite::Connection;
use serde_json::Value;

use crate::{crypto::SessionState, Error, Result};

mod canvas;
mod canvas_bindings;
mod pad_element_bindings;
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

pub(crate) use privacy::{redact_note, remove_note_references, restore_unlocked_note_titles};
pub(crate) use links::delete_entity as delete_entity_links;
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
pub(crate) fn cli_canvas(conn: &Connection, sessions: &mut SessionState, operation: &str, payload: &Value) -> Result<Value> {
    use crate::Client::PublicCli;
    match operation {
        "canvas.create" => canvas::save_for(conn, payload, true, PublicCli),
        "canvas.update" | "canvas.move" | "canvas.rename" => canvas::save_for(conn, payload, false, PublicCli),
        "canvas.import" => canvas_conversion::import(conn, payload, PublicCli),
        "canvas.createLinkedNote" => canvas_notes::create_linked(conn, payload, PublicCli),
        op if op.starts_with("canvas.binding.") => canvas_bindings::execute_for(conn, op, payload, PublicCli),
        _ => execute_with_session(conn, sessions, operation, payload),
    }
}

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    execute_with_session(conn, &mut SessionState::default(), operation, payload)
}

pub(crate) fn execute_with_session(conn: &Connection, sessions: &mut SessionState, operation: &str, payload: &Value) -> Result<Value> {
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
    if operation.starts_with("canvas.") { return canvas::execute(conn,sessions,operation,payload); }
    if operation.starts_with("topology.") { return topology::execute(conn,sessions,operation,payload); }
    if operation.starts_with("mindmap.") { return mindmap::execute(conn,sessions,operation,payload); }
    if operation.starts_with("cross-link.") || operation.starts_with("crosslink.") { return links::execute(conn,operation,payload); }
    Err(Error::Message(format!("Unknown studio operation: {operation}")))
}

fn parse_json(row: &rusqlite::Row<'_>, index: usize) -> rusqlite::Result<Value> {
    let text: String = row.get(index)?;
    serde_json::from_str(&text).map_err(|error|
        rusqlite::Error::FromSqlConversionFailure(index,rusqlite::types::Type::Text,Box::new(error)))
}

// Table and column names come exclusively from the two studio schemas.
#[derive(Clone, Copy)]
enum Hierarchy { Pad, Map }

impl Hierarchy {
    fn placement(self, conn: &Connection, id: &str, parent: Option<&str>, right: bool, converted: bool) -> Result<Option<String>> {
        use rusqlite::OptionalExtension;
        let (table, parent_col, folder_col, kind_col, right_kind, reason) = match self {
            Self::Pad => ("drawio_diagrams", "parent_diagram_id", "pad_folder_id", "pad_kind", "code", "A Diagram cannot contain a Pad"),
            Self::Map => ("topology_maps", "parent_map_id", "folder_id", "map_kind", "mindmap", "A MindMap cannot contain a Map"),
        };
        let mut folder = None;
        let mut under_right = false;
        let mut cursor = parent.map(str::to_owned);
        let mut seen = std::collections::HashSet::from([id.to_owned()]);
        let mut lookup = conn.prepare_cached(&format!(
            "SELECT {parent_col}, {folder_col}, coalesce({kind_col}, '') FROM {table} WHERE id=?1"
        ))?;
        while let Some(curr) = cursor {
            if !seen.insert(curr.clone()) {
                return Err(Error::Message("Cannot nest an item inside itself or a descendant".into()));
            }
            let (next, inherited, kind): (Option<String>, Option<String>, String) = lookup
                .query_row([&curr], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
                .optional()?.ok_or_else(|| crate::util::not_found("Parent", &curr))?;
            if Some(curr.as_str()) == parent { folder = inherited; }
            under_right |= kind == right_kind;
            cursor = next;
        }
        if under_right && !right { return Err(Error::nesting(reason)); }
        // Also guard in-place kind conversions and historical mixed subtrees.
        if right && (under_right || converted) {
            let invalid: bool = conn.query_row(&format!(
                "WITH RECURSIVE children(id,kind) AS (
                    SELECT id,{kind_col} FROM {table} WHERE {parent_col}=?1
                    UNION SELECT t.id,t.{kind_col} FROM {table} t JOIN children c ON t.{parent_col}=c.id
                ) SELECT EXISTS(SELECT 1 FROM children WHERE coalesce(kind, '')<>?2)"
            ), [id, right_kind], |r| r.get(0))?;
            if invalid { return Err(Error::nesting(reason)); }
        }
        Ok(folder)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn legacy_null_kinds_are_left_parents_and_left_descendants() {
        for (tree, table, parent, folder, kind, right) in [
            (Hierarchy::Pad, "drawio_diagrams", "parent_diagram_id", "pad_folder_id", "pad_kind", "code"),
            (Hierarchy::Map, "topology_maps", "parent_map_id", "folder_id", "map_kind", "mindmap"),
        ] {
            let db = Connection::open_in_memory().unwrap();
            db.execute_batch(&format!(
                "CREATE TABLE {table}(id TEXT PRIMARY KEY, {parent} TEXT, {folder} TEXT, {kind} TEXT);
                 INSERT INTO {table} VALUES
                 ('legacy',NULL,'folder',NULL), ('target',NULL,NULL,'{right}'),
                 ('source',NULL,NULL,'{right}'), ('middle','source',NULL,'{right}'),
                 ('legacy-leaf','middle',NULL,NULL);"
            )).unwrap();
            let folder = tree.placement(&db, "child", Some("legacy"), false, false).unwrap();
            assert_eq!(folder.as_deref(), Some("folder"));
            for (target, converting) in [(Some("target"), false), (None, true)] {
                let err = tree.placement(&db, "source", target, true, converting).unwrap_err();
                assert!(err.to_string().starts_with("NESTING_FORBIDDEN_RIGHT_CONTAINS_LEFT:"));
            }
        }
    }
}
