//! Platform-independent Canvas DSL, Drawio XML, SVG and graph operations.
//! All functions are pure: persistence and note-session ownership belong to aexus-note-core.
mod api;
mod diagram_layout;
mod dsl;
mod graph;
mod mind;
mod note_outline;
mod seed_templates;
mod svg;
mod topology;
mod xml;

use serde_json::Value;

/// Match exact pure operations; persistent canvas.* commands belong to AexusStore.
pub fn is_pure_operation(operation: &str) -> bool {
    matches!(operation,
        "canvas.dsl.parse" | "canvas.dsl.format" | "canvas.dsl.validate" |
        "canvas.dsl.compile" | "canvas.dsl.convert" | "canvas.dsl.diff" |
        "canvas.dsl.template" | "canvas.dsl.svg" |
        "canvas.template.list" | "canvas.template.build" |
        "canvas.xml.decode" | "canvas.xml.encode" | "canvas.xml.cachedMetrics" |
        "canvas.xml.inspect" | "canvas.xml.redact" | "canvas.xml.bind" | "canvas.xml.preview" |
        "canvas.mindmap.decode" | "canvas.mindmap.encode" | "canvas.noteOutline.compile" |
        "graph.layout" | "topology.dsl.parse" | "topology.dsl.serialize" |
        "mind.layout" | "mind.catalog" | "mind.svg" |
        "mind.xmind.import" | "mind.xmind.export" |
        "mind.livecode.parse" | "mind.livecode.serialize"
    )
}

/// Stable IPC/CLI boundary. JSON field names follow the original Swift Codable models.
pub fn execute(operation: &str, payload: Value) -> Result<Value, String> {
    match operation {
        "canvas.dsl.parse" | "canvas.dsl.format" | "canvas.dsl.validate" |
        "canvas.dsl.diff" | "canvas.dsl.template" => dsl::execute(operation, &payload),
        "canvas.dsl.compile" => api::compile(&payload),
        "canvas.dsl.convert" => api::convert(&payload),
        "canvas.dsl.svg" => api::render(&payload),
        "canvas.template.list" => seed_templates::list(&payload),
        "canvas.template.build" => seed_templates::build(&payload),
        "canvas.xml.decode" => api::decode_xml(&payload),
        "canvas.xml.encode" => api::encode_xml(&payload),
        "canvas.xml.inspect" | "canvas.xml.redact" | "canvas.xml.bind" => xml::project(operation, &payload),
        "canvas.xml.preview" => xml::preview(&payload),
        "canvas.xml.cachedMetrics" => xml::cached_metrics(&payload),
        "canvas.mindmap.decode" => api::decode_mindmap(&payload),
        "canvas.mindmap.encode" => api::encode_mindmap(&payload),
        "canvas.noteOutline.compile" => note_outline::compile(&payload),
        "graph.layout" => graph::layout(payload),
        "topology.dsl.parse" | "topology.dsl.serialize" => topology::execute(operation, &payload),
        op if op.starts_with("mind.") => mind::execute(op, payload),
        _ => Err(format!("Unknown pure canvas operation: {operation}")),
    }
}
