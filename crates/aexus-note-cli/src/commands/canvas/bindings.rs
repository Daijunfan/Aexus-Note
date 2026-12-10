use super::{codec, presentation};
use crate::args::{validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::{output::{self, Output}, session::Session};
use serde_json::json;

pub fn run(verb: &str, rest: &[String], session: &mut Session) -> Result<Output> {
    let value_options: &[&str] = match verb {
        "create-linked-note" => &["topic", "page", "cell", "title", "body"],
        "bind" | "unbind" => &["topic", "page", "cell"],
        _ => &[],
    };
    let options = Options::parse(rest, value_options, &[], &[])?;
    if matches!(verb, "bind" | "unbind") && options.positionals.len() != if verb == "bind" { 2 } else { 1 } {
        let note = if verb == "bind" { " <note-id>" } else { "" };
        return Err(CliError::usage(format!("Usage: aexus canvas {verb} <canvas-id>{note} (--topic <id> | --page <id> --cell <id>)")));
    }
    let entity_id = validate_uuid(options.required(0, "canvas or note ID")?, "entity")?;
    match verb {
        "backlinks" => {
            let bindings = session.request("canvas.backlinks", json!({ "noteId": entity_id }))?;
            Ok(presentation::bindings(bindings))
        }
        "bindings" => {
            let loaded = codec::load_stored(&entity_id, session)?;
            if loaded.kind == "diagram" {
                let mut bindings = session.request("canvas.binding.list", json!({ "diagramId": entity_id }))?;
                if let Some(items) = bindings.as_array_mut() {
                    for binding in items {
                        binding["canvasId"] = json!(entity_id);
                        binding["canvasTitle"] = loaded.entity["title"].clone();
                        binding["kind"] = json!("diagram");
                        binding["itemTitle"] = binding["cellLabel"].clone();
                    }
                }
                Ok(presentation::bindings(bindings))
            } else {
                let bindings: Vec<_> = loaded.entity["nodes"].as_array().into_iter().flatten().filter_map(|node| {
                    node["linkedNoteId"].as_str().map(|note_id| {
                        let title = node["title"].as_str().unwrap_or("").trim();
                        json!({ "canvasId": entity_id, "canvasTitle": loaded.entity["title"], "kind": "mindmap",
                            "itemTitle": if title.is_empty() { "Untitled Topic" } else { title },
                            "noteId": note_id, "topicId": node["id"] })
                    })
                }).collect();
                Ok(presentation::bindings(json!(bindings)))
            }
        }
        "bind" | "unbind" => bind(verb, &options, &entity_id, session),
        "create-linked-note" => {
            let mut data = super::super::payload(&options, &[
                ("title", "title"), ("body", "markdown"), ("topic", "topicId"), ("page", "pageId"), ("cell", "cellId")
            ]);
            data["canvasId"] = json!(entity_id);
            let result = session.request("canvas.createLinkedNote", data)?;
            let note_id = result.get("noteId").or_else(|| result.get("id"))
                .and_then(serde_json::Value::as_str).ok_or_else(|| CliError::runtime("Linked note response has no note ID."))?;
            let reused = result["didCreate"].as_bool() == Some(false) || result["reused"].as_bool() == Some(true);
            let prefix = if reused { "Linked note" } else { "Created linked note" };
            Ok(Output::raw(json!({ "noteId": note_id, "canvasId": entity_id }), format!("{prefix} {note_id}")))
        }
        "compile-to-note" => {
            let note = output::note(session.request("canvas.compileToNote", json!({ "mindmapId": entity_id }))?);
            let text = format!("Created note {}\t{}", note["id"].as_str().unwrap_or(""), note["title"].as_str().unwrap_or(""));
            Ok(Output::raw(note, text))
        }
        _ => Err(CliError::usage(format!("Unknown canvas binding action '{verb}'."))),
    }
}

fn bind(verb: &str, options: &Options, entity_id: &str, session: &mut Session) -> Result<Output> {
    let note_id = if verb == "bind" {
        let id = validate_uuid(options.required(1, "note ID")?, "note")?;
        let note = session.request("note.get", json!({ "id": id }))?;
        if note["isDeleted"].as_bool() == Some(true) { return Err(CliError::not_found(format!("Note not found: {id}"))); }
        Some(id)
    } else { None };
    let loaded = codec::load_stored(entity_id, session)?;
    if loaded.kind == "mindmap" {
        let topic = validate_uuid(options.required_value("topic")?, "topic")?;
        let mut nodes = loaded.entity["nodes"].as_array().cloned().ok_or_else(|| CliError::runtime("Mind map has no nodes."))?;
        let node = nodes.iter_mut().find(|node| node["id"].as_str().is_some_and(|id| id.eq_ignore_ascii_case(&topic)))
            .ok_or_else(|| CliError::not_found(format!("Topic not found: {topic}")))?;
        node["linkedNoteId"] = json!(note_id);
        session.request("mindmap.update", json!({
            "id": entity_id, "nodes": nodes, "expectedUpdatedAt": loaded.entity["updatedAt"]
        }))?;
    } else {
        // The loaded diagram's token owns binding mutations, not a binding row's updatedAt.
        let mut data = json!({
            "diagramId": entity_id, "pageId": options.required_value("page")?,
            "cellId": options.required_value("cell")?, "expectedUpdatedAt": loaded.entity["updatedAt"]
        });
        if let Some(note_id) = note_id { data["noteId"] = json!(note_id); }
        session.request(if verb == "bind" { "canvas.binding.set" } else { "canvas.binding.delete" }, data)?;
    }
    Ok(Output::raw(json!({ "canvasId": entity_id, "action": verb }), if verb == "bind" { "Linked note" } else { "Unlinked note" }))
}
