//! Stateless JSON entry point for the native graph layout strategies.
mod force;
mod model;
mod targets;

use model::{number, Bounds, Node, Options};
use serde_json::{json, Value};
use std::collections::HashSet;

pub(crate) fn layout(payload: &Value) -> Result<Value, String> {
    let graph = payload.get("graph").unwrap_or(payload);
    if !graph.is_object() {
        return Err("Graph layout requires an object".to_owned());
    }
    let mode = payload.get("mode").or_else(|| payload.get("algorithm")).and_then(Value::as_str).unwrap_or("forceGraph");
    if mode == "diagram" {
        return super::diagram_layout::resolve(payload.get("document").unwrap_or(graph));
    }
    let raw_nodes = graph.get("nodes").and_then(Value::as_array).cloned().unwrap_or_default();
    let mut nodes: Vec<_> = raw_nodes.into_iter().map(Node::read).collect::<Result<_, _>>()?;
    let raw_edges = graph.get("edges").and_then(Value::as_array).cloned().unwrap_or_default();
    let edges = model::edges(&raw_edges, &mut nodes);
    if mode == "topology" || mode == "layered" {
        let ids: Vec<_> = nodes.iter().map(|node| node.id.clone()).collect();
        let endpoints: Vec<_> = raw_edges.iter().filter_map(model::edge_endpoints)
            .map(|(source, target)| (source.to_owned(), target.to_owned())).collect();
        let only: Option<HashSet<usize>> = payload.get("onlyIndices").and_then(Value::as_array)
            .map(|values| values.iter().filter_map(Value::as_u64).filter_map(|value| usize::try_from(value).ok()).collect());
        for (index, (node, (x, y))) in nodes.iter_mut().zip(super::topology::layout::positions(&ids, &endpoints)).enumerate() {
            if !node.fixed && only.as_ref().is_none_or(|indices| indices.contains(&index)) {
                node.position = model::Point { x, y };
                node.velocity = model::Point::default();
            }
        }
        let mut output = graph.clone();
        output["nodes"] = Value::Array(nodes.into_iter().map(Node::output).collect());
        output["edges"] = Value::Array(raw_edges);
        output["mode"] = json!("topology");
        output["alpha"] = json!(0.0);
        output["energy"] = json!(0.0);
        output["settled"] = json!(true);
        return Ok(output);
    }
    let size = payload.get("bounds").or_else(|| payload.get("size")).unwrap_or(payload);
    let width = number(size, "width", 800.0);
    let height = number(size, "height", 600.0);
    let bounds = Bounds { width: if width > 40.0 { width } else { 800.0 }, height: if height > 40.0 { height } else { 600.0 } };
    let iterations = match payload.get("iterations") {
        None => 300,
        Some(value) if value.as_i64().is_some_and(|count| count <= 0) => 0,
        Some(value) => value.as_u64().and_then(|count| usize::try_from(count).ok()).ok_or("Graph iterations must be a non-negative integer")?,
    };
    let prepare = payload.get("prepare").and_then(Value::as_bool).unwrap_or(true);
    let options = Options {
        bounds, iterations, prepare,
        alpha: if prepare { 1.0 } else { number(payload, "alpha", 1.0).clamp(0.0, 1.0) },
        preserve: payload.get("preserveExistingPositions").and_then(Value::as_bool).unwrap_or(false),
        center_id: ["centerNoteId", "centerId", "focusId"].iter().find_map(|key| payload.get(key).and_then(Value::as_str)).map(str::to_owned),
    };
    let (canonical_mode, outcome) = match mode {
        "forceGraph" | "force" => ("forceGraph", force::run(&mut nodes, &edges, &options, payload)?),
        "radialLocal" | "radial" => ("radialLocal", targets::run(&mut nodes, &edges, &options, payload, false)),
        "mindmapReady" | "mindmap" | "tree" => ("mindmapReady", targets::run(&mut nodes, &edges, &options, payload, true)),
        _ => return Err(format!("Unknown graph layout mode: {mode}")),
    };
    let mut output = graph.clone();
    output["nodes"] = Value::Array(nodes.into_iter().map(Node::output).collect());
    output["edges"] = Value::Array(raw_edges);
    output["mode"] = json!(canonical_mode);
    output["alpha"] = json!(outcome.alpha);
    output["energy"] = json!(outcome.energy);
    output["settled"] = json!(outcome.settled);
    output["parentByNodeId"] = json!(outcome.parents);
    Ok(output)
}
