use super::codec;
use crate::output::Output;
use serde_json::{json, Value};

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

pub(super) fn summary(entity: &Value, document: &Value, kind: &str) -> Value {
    let nodes = entity["nodeCount"].as_u64().unwrap_or_else(|| codec::count_nodes(document) as u64);
    let edges = if kind == "mindmap" {
        entity["annotations"]["relationships"].as_array().map(|items| items.len() as u64)
    } else {
        entity["edgeCount"].as_u64()
    }.unwrap_or_else(|| document["edges"].as_array().map_or(0, |items| items.len() as u64));
    let mut out = json!({ "id": entity["id"], "kind": kind, "title": entity["title"],
        "nodeCount": nodes, "edgeCount": edges, "updatedAt": entity["updatedAt"] });
    for field in [
        "padKind",
        "diagramType",
        "parentDiagramId",
        "sortOrder",
        "pairedNoteId",
        "padFolderId",
        "childDiagramIds",
    ] {
        if let Some(val) = entity.get(field).filter(|v| !v.is_null()) {
            out[field] = val.clone();
        }
    }
    out
}

/// MindMap's synthesized Encodable omits absent optional struct properties.
pub(super) fn mindmap(value: &Value) -> Value {
    fn omit_absent(value: &mut Value) {
        match value {
            Value::Object(object) => {
                object.retain(|_, field| !field.is_null());
                object.values_mut().for_each(omit_absent);
            }
            Value::Array(items) => items.iter_mut().for_each(omit_absent),
            _ => {}
        }
    }
    let mut value = value.clone();
    omit_absent(&mut value);
    value
}

pub(super) fn saved(summary: Value, prefix: &str) -> Output {
    let line = format!("{prefix}[{}] {}\t{}", text(&summary, "kind"), text(&summary, "id"), text(&summary, "title"));
    Output::raw(summary, line)
}

pub(super) fn listed(items: Vec<Value>) -> Output {
    let line = if items.is_empty() {
        "No canvases.".to_owned()
    } else {
        items.iter().map(|item| format!("[{}] {}\t{}\t(nodes:{}, edges:{})",
            text(item, "kind"), text(item, "id"), text(item, "title"),
            item["nodeCount"].as_u64().unwrap_or(0), item["edgeCount"].as_u64().unwrap_or(0)))
            .collect::<Vec<_>>().join("\n")
    };
    Output::raw(json!(items), line)
}

pub(super) fn diff(value: Value) -> Output {
    let mut lines = Vec::new();
    for (key, prefix) in [
        ("headerChanges", "~ header: "),
        ("addedNodeIds", "+ node: "), ("removedNodeIds", "- node: "), ("modifiedNodeIds", "~ node: "),
        ("addedGroupIds", "+ group: "), ("removedGroupIds", "- group: "), ("modifiedGroupIds", "~ group: "),
        ("addedEdgeIds", "+ edge: "), ("removedEdgeIds", "- edge: "), ("modifiedEdgeIds", "~ edge: "),
        ("annotationChanges", "~ annotation: "),
    ] {
        lines.extend(value[key].as_array().into_iter().flatten().filter_map(Value::as_str)
            .map(|entry| format!("{prefix}{entry}")));
    }
    let line = if lines.is_empty() { "No structural differences.".to_owned() } else { lines.join("\n") };
    Output::raw(value, line)
}

pub(super) fn bindings(value: Value) -> Output {
    let items: Vec<Value> = value.as_array().into_iter().flatten().map(|binding| {
        let mut item = json!({
            "canvasId": binding.get("canvasId").unwrap_or(&binding["diagramId"]),
            "canvasTitle": binding.get("canvasTitle").unwrap_or(&binding["diagramTitle"]),
            "kind": binding.get("kind").and_then(Value::as_str).unwrap_or("diagram"),
            "itemTitle": binding.get("itemTitle").unwrap_or(&binding["cellLabel"]),
            "noteId": binding["noteId"],
        });
        for key in ["topicId", "pageId", "cellId"] {
            if let Some(value) = binding.get(key).filter(|value| !value.is_null()) { item[key] = value.clone(); }
        }
        item
    }).collect();
    let line = items.iter().map(|item| {
        let location = item["topicId"].as_str().map(str::to_owned)
            .unwrap_or_else(|| format!("{} / {}", text(item, "pageId"), text(item, "cellId")));
        format!("{} {}\t{location}\t{}\t{}", text(item, "kind"), text(item, "canvasId"),
            text(item, "itemTitle"), text(item, "noteId"))
    }).collect::<Vec<_>>().join("\n");
    Output::raw(json!(items), line)
}
