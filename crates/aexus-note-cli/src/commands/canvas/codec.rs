use crate::args::validate_uuid;
use crate::error::{CliError, Result};
use crate::{input, session::Session};
use serde_json::{json, Value};

pub struct Loaded {
    pub entity: Value,
    pub document: Value,
    pub xml: Option<String>,
    pub kind: &'static str,
}

pub(super) fn diagnostics_error(diagnostics: Value) -> CliError {
    let message = diagnostics.as_array().into_iter().flatten().map(|diagnostic| {
        format!("line {}:{} [{}] {}", diagnostic["line"], diagnostic["column"],
            diagnostic["severity"].as_str().unwrap_or("error"),
            diagnostic["message"].as_str().unwrap_or("Invalid DSL"))
    }).collect::<Vec<_>>().join("\n");
    CliError { code: "dsl_validation_error", message, exit_code: 2, details: Some(diagnostics) }
}

pub fn parse(source: &str, session: &mut Session) -> Result<Value> {
    let response = session.request("canvas.dsl.parse", json!({ "source": source }))?;
    if response["valid"].as_bool() == Some(false) {
        return Err(diagnostics_error(response.get("diagnostics").cloned().unwrap_or_else(|| json!([]))));
    }
    response.get("document").cloned().filter(|doc| !doc.is_null())
        .ok_or_else(|| CliError::runtime("DSL parser returned no document."))
}

/// Metadata (notably the privacy-filtered binding list) is still available
/// when the stored diagram cannot be decoded as a DSL document.
pub(super) fn load_entity(raw: &str, session: &mut Session) -> Result<(&'static str, Value)> {
    let id = validate_uuid(raw, "canvas")?;
    match session.request("mindmap.get", json!({ "id": id })) {
        Ok(entity) => Ok(("mindmap", entity)),
        Err(error) if error.exit_code == 3 => {
            let mut entity = session.request("canvas.get", json!({ "id": id })).map_err(|error| {
                if error.exit_code == 3 { CliError::not_found(format!("Canvas not found: {id}")) } else { error }
            })?;
            if !entity["bindings"].is_array() {
                entity["bindings"] = session.request("canvas.binding.list", json!({ "diagramId": id }))?;
            }
            Ok(("diagram", entity))
        }
        Err(error) => Err(error),
    }
}

pub fn load_stored(raw: &str, session: &mut Session) -> Result<Loaded> {
    let (kind, entity) = load_entity(raw, session)?;
    if kind == "mindmap" {
        let document = session.request("canvas.mindmap.decode", json!({ "mindmap": entity }))?;
        return Ok(Loaded { entity, document, xml: None, kind });
    }
    if entity["padKind"].as_str() == Some("code") {
        let document = json!({
            "version": 1,
            "kind": "diagram",
            "title": entity["title"],
            "padKind": "code",
            "diagramType": entity["diagramType"],
            "codeSource": entity["codeSource"],
            "nodes": [],
            "groups": [],
            "edges": [],
            "pages": [],
        });
        return Ok(Loaded { entity, document, xml: None, kind });
    }
    let xml = entity["xmlContent"].as_str()
        .ok_or_else(|| CliError::runtime("Stored diagram has no XML content."))?.to_owned();
    let mut document = session.request("canvas.xml.decode", json!({ "xml": xml, "noteBindings": entity["bindings"] }))?;
    document["title"] = entity["title"].clone();
    Ok(Loaded { entity, document, xml: Some(xml), kind })
}

pub fn resolve(raw: &str, session: &mut Session) -> Result<Value> {
    if validate_uuid(raw, "canvas").is_ok() { return Ok(load_stored(raw, session)?.document); }
    from_text(&input::read_text(raw)?, session)
}

pub(super) fn is_xml(text: &str) -> bool {
    let trimmed = text.trim_start_matches('\u{feff}').trim_start();
    ["<mxfile", "<?xml", "<mxGraphModel"].iter().any(|prefix| trimmed.starts_with(prefix))
}

pub(super) fn parse_xml(text: &str, session: &mut Session) -> Result<Value> {
    session.request("canvas.xml.decode", json!({ "xml": text }))
        .map_err(|error| CliError::usage(format!("Invalid or corrupt Aexus Pad XML: {}", error.message)))
}

pub fn from_text(text: &str, session: &mut Session) -> Result<Value> {
    let trimmed = text.trim_start_matches('\u{feff}').trim_start();
    if is_xml(text) { return parse_xml(text, session); }
    if trimmed.starts_with('{') {
        let raw: Value = serde_json::from_str(trimmed).map_err(|error| CliError::runtime(error.to_string()))?;
        validate_mindmap_json(&raw)?;
        return session.request("canvas.mindmap.decode", json!({ "mindmap": raw }))
            .map_err(|error| CliError::runtime(error.message));
    }
    parse(text, session)
}

fn validate_mindmap_json(value: &Value) -> Result<()> {
    let invalid = |key: &str| CliError::runtime(format!("Invalid MindMap JSON field '{key}'."));
    for key in ["title", "icon", "structureRaw", "themeId"] {
        if !value[key].is_string() { return Err(invalid(key)); }
    }
    for key in ["id", "rootNodeId"] {
        let id = value[key].as_str().ok_or_else(|| invalid(key))?;
        validate_uuid(id, key).map_err(|_| invalid(key))?;
    }
    for key in ["folderId", "linkedStudyDocId", "linkedNoteId"] {
        if let Some(field) = value.get(key).filter(|field| !field.is_null()) {
            let id = field.as_str().ok_or_else(|| invalid(key))?;
            validate_uuid(id, key).map_err(|_| invalid(key))?;
        }
    }
    let nodes = value["nodes"].as_array().ok_or_else(|| invalid("nodes"))?;
    if !nodes.iter().all(Value::is_object) { return Err(invalid("nodes")); }
    if !value["annotations"].is_object() { return Err(invalid("annotations")); }
    if !value["isFavorite"].is_boolean() { return Err(invalid("isFavorite")); }
    if !value["nodeCount"].as_f64().is_some_and(|number| number.is_finite() && number.fract() == 0.0) {
        return Err(invalid("nodeCount"));
    }
    for key in ["createdAt", "updatedAt"] {
        if value.get(key).is_none() { return Err(invalid(key)); }
    }
    Ok(())
}

pub fn format(document: &Value, session: &mut Session) -> Result<String> {
    super::super::content_string(&session.request("canvas.dsl.format", json!({ "document": document }))?)
}

pub(super) fn convert(document: &Value, kind: &str, session: &mut Session) -> Result<Value> {
    let result = session.request("canvas.dsl.convert", json!({ "document": document, "kind": kind }))?;
    result.get("document").cloned().filter(Value::is_object)
        .ok_or_else(|| CliError::runtime("Canvas conversion returned no document."))
}

pub fn export(document: &Value, format: &str, xml: Option<&str>, session: &mut Session) -> Result<String> {
    match format {
        "dsl" => self::format(document, session),
        "drawio" | "xml" => match xml {
            Some(xml) => Ok(xml.to_owned()),
            None => super::super::content_string(&session.request("canvas.xml.encode", json!({ "document": document }))?),
        },
        "json" => serde_json::to_string_pretty(document).map_err(|error| CliError::runtime(error.to_string())),
        "svg" => super::super::content_string(&session.request("canvas.dsl.svg", json!({ "document": document }))?),
        "md" | "markdown" => Ok(markdown_outline(document)),
        _ => Err(CliError::usage(format!("Unsupported text export format '{format}'. Expected: dsl, drawio, json, svg, md."))),
    }
}

pub fn markdown_outline(document: &Value) -> String {
    let mut lines = vec![format!("# {}", document["title"].as_str().unwrap_or("Untitled Canvas")), String::new()];
    fn walk(nodes: &[Value], depth: usize, lines: &mut Vec<String>) {
        for node in nodes {
            lines.push(format!("{}- {}", "  ".repeat(depth), node["title"].as_str().unwrap_or("")));
            if let Some(note) = node["noteText"].as_str().filter(|text| !text.is_empty()) {
                lines.push(format!("{}  > {}", "  ".repeat(depth), note.replace('\n', " ")));
            }
            if let Some(children) = node["children"].as_array() { walk(children, depth + 1, lines); }
        }
    }
    if document["kind"] == "mindmap" {
        if let Some(nodes) = document["nodes"].as_array() { walk(nodes, 0, &mut lines); }
    } else {
        for group in document["groups"].as_array().into_iter().flatten() {
            lines.push(format!("## Group: {}", group["label"].as_str().unwrap_or("")));
        }
        for node in document["nodes"].as_array().into_iter().flatten() {
            lines.push(format!("- **{}** (`{}`)", node["title"].as_str().unwrap_or(""), node["id"].as_str().unwrap_or("")));
        }
        for edge in document["edges"].as_array().into_iter().flatten() {
            let label = edge["label"].as_str().unwrap_or("");
            let suffix = if label.is_empty() { String::new() } else { format!(" ({label})") };
            lines.push(format!("- {} -> {}{suffix}", edge["sourceId"].as_str().unwrap_or(""), edge["targetId"].as_str().unwrap_or("")));
        }
    }
    lines.join("\n") + "\n"
}

pub fn count_nodes(document: &Value) -> usize {
    fn count(nodes: &[Value]) -> usize {
        nodes.iter().map(|node| 1 + node["children"].as_array().map_or(0, |children| count(children))).sum()
    }
    document["nodes"].as_array().map_or(0, |nodes| count(nodes))
}

pub fn kind(raw: &str) -> Result<&'static str> {
    match raw.trim().to_lowercase().as_str() {
        "mindmap" | "mind_map" | "xmind" => Ok("mindmap"),
        "diagram" | "drawio" | "flowchart" => Ok("diagram"),
        _ => Err(CliError::usage(format!("Invalid canvas kind '{raw}'. Expected mindmap or diagram."))),
    }
}

pub(super) fn structure(raw: &str) -> Result<&'static str> {
    const STRUCTURES: [&str; 7] = ["mindMap", "logicChart", "braceMap", "orgChart", "treeChart", "timeline", "fishbone"];
    STRUCTURES.into_iter().find(|value| value.eq_ignore_ascii_case(raw)).ok_or_else(|| {
        CliError::usage(format!("Unknown mind map structure '{raw}'. Choose {}.", STRUCTURES.join(", ")))
    })
}
