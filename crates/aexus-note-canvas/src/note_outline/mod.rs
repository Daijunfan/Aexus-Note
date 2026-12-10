//! Pure port of DrawioCompilerEngine.compileSingleNoteStructureToXML.
//! Reads the original Swift NoteDocument representation without rewriting it.

mod casefold_data;
mod caseless;
mod outline;
mod render;

use serde_json::{json, Value};
use std::collections::HashMap;
use uuid::Uuid;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Direction { LeftToRight, TopToBottom }

impl Direction {
    fn decode(value: Option<&Value>) -> Result<Self, String> {
        let Some(value) = value.filter(|value| !value.is_null()) else { return Ok(Self::LeftToRight); };
        let raw = value.as_str().ok_or("Note outline direction must be a string.")?;
        match raw.trim() {
            "LR" | "leftToRight" | "lr" => Ok(Self::LeftToRight),
            "TB" | "topToBottom" | "tb" => Ok(Self::TopToBottom),
            _ => Err(format!("Invalid DrawioFlowDirection value: {raw}")),
        }
    }
}

fn uuid(value: &Value, field: &str) -> Result<Uuid, String> {
    let value = value.as_str().ok_or_else(|| format!("{field} must be a UUID string."))?;
    Uuid::parse_str(value).map_err(|_| format!("Invalid {field} UUID: {value}"))
}

pub(crate) fn compile(payload: &Value) -> Result<Value, String> {
    let note = payload.get("note").filter(|note| note.is_object()).ok_or("Note outline requires a note object.")?;
    let note_id = uuid(&note["id"], "note.id")?;
    let title = note["title"].as_str().ok_or("Note outline requires note.title.")?.trim();
    let title = if title.is_empty() { "Untitled Note" } else { title };
    let direction = Direction::decode(payload.get("direction"))?;
    let mut child_ids = HashMap::new();
    if let Some(children) = payload.get("childNoteIdsByParagraphId").filter(|children| !children.is_null()) {
        let children = children.as_object().ok_or("childNoteIdsByParagraphId must be an object of UUID strings.")?;
        for (paragraph, note) in children {
            let paragraph_id = Uuid::parse_str(paragraph)
                .map_err(|_| format!("Invalid paragraph UUID: {paragraph}"))?;
            let note_id = uuid(note, "child note")?;
            if child_ids.insert(paragraph_id, note_id).is_some() {
                return Err(format!("Duplicate paragraph UUID: {paragraph}"));
            }
        }
    }
    let root = outline::build(&note["document"], title)?;
    let rendered = render::render(&root, note_id, &child_ids, direction);
    Ok(json!({ "xml": rendered.xml, "bindings": rendered.bindings, "edgeCount": rendered.edge_count,
        "nodeCount": rendered.node_count, "pageName": title }))
}
