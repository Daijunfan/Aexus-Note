//! Native Pad gallery templates, separate from the Canvas DSL examples.
//! Language is an explicit host input; unresolved/system language falls back to English.
mod data;
mod metadata;
mod render;

use std::collections::BTreeMap;

use metadata::Kind;
use serde_json::{json, Value};
use uuid::Uuid;

pub(crate) fn list(payload: &Value) -> Result<Value, String> {
    let english = metadata::is_english(payload)?;
    Ok(Value::Array(Kind::ALL.into_iter().map(|kind| kind.metadata(english)).collect()))
}

pub(crate) fn build(payload: &Value) -> Result<Value, String> {
    let english = metadata::is_english(payload)?;
    let name = payload.get("name").and_then(Value::as_str)
        .ok_or("canvas.template.build requires a template name.")?;
    let kind = Kind::parse(name)?;
    let is_dark = match payload.get("isDark") {
        None | Some(Value::Null) => false,
        Some(Value::Bool(value)) => *value,
        Some(_) => return Err("isDark must be a boolean.".into()),
    };
    let spec = data::specification(kind);
    let note_ids = note_ids(payload, &spec)?;
    let title = kind.build_title(english);
    let xml = render::xml(&spec, &note_ids);
    let preview = crate::xml::preview(&json!({ "xml": xml, "isDark": is_dark }))?;
    let modules: Vec<Value> = spec.modules.iter().map(|module| json!({
        "cellId": module.cell_id, "title": module.title, "body": module.body
    })).collect();
    // The native Store uses the long template title for binding metadata even
    // though buildTemplateXML names its diagram page with the shorter spec name.
    let bindings: Vec<Value> = spec.modules.iter().filter_map(|module| {
        note_ids.get(module.cell_id).map(|note_id| json!({
            "cellId": module.cell_id, "label": module.title, "noteId": note_id,
            "pageId": "page-1", "pageName": title
        }))
    }).collect();
    Ok(json!({
        "title": title, "xml": xml, "modules": modules,
        "svg": preview.get("svg").cloned().unwrap_or(Value::Null),
        "icon": kind.build_icon(), "accentHex": kind.accent_hex(),
        "pageName": spec.page_name, "bindingPageName": title,
        "bindings": bindings, "edgeCount": spec.edges.len(), "nodeCount": spec.modules.len()
    }))
}

fn note_ids(payload: &Value, spec: &data::Specification) -> Result<BTreeMap<String, String>, String> {
    let Some(value) = payload.get("noteIdsByCellId").filter(|value| !value.is_null()) else {
        return Ok(BTreeMap::new());
    };
    let entries = value.as_object().ok_or("noteIdsByCellId must be an object of UUID strings.")?;
    let mut result = BTreeMap::new();
    for (cell_id, value) in entries {
        if !spec.modules.iter().any(|module| module.cell_id == cell_id) {
            return Err(format!("Unknown template module cell ID: {cell_id}"));
        }
        let raw = value.as_str().ok_or_else(|| format!("Note ID for {cell_id} must be a UUID string."))?;
        let note_id = Uuid::parse_str(raw).map_err(|_| format!("Invalid note UUID for {cell_id}: {raw}"))?;
        result.insert(cell_id.clone(), note_id.hyphenated().to_string().to_uppercase());
    }
    Ok(result)
}
