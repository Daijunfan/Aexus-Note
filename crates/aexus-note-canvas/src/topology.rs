//! Topology Code parsing and export, independent of persistence and UI state.
pub(crate) mod layout;
mod model;
mod syntax;

use model::{Binding, Draft, Edge, EdgeDraft, Node};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

pub(crate) fn execute(operation: &str, payload: &Value) -> Result<Value, String> {
    match operation {
        "topology.dsl.parse" => parse(payload),
        "topology.dsl.serialize" => serialize(payload),
        _ => Err(format!("Unknown topology operation: {operation}")),
    }
}

fn new_id() -> String {
    Uuid::new_v4().to_string().to_uppercase()
}

fn source(payload: &Value) -> Result<&str, String> {
    payload.as_str().or_else(|| {
        ["source", "code", "text", "dsl"]
            .iter()
            .find_map(|key| payload.get(key).and_then(Value::as_str))
    }).ok_or_else(|| "Topology code requires a source string".to_owned())
}

fn ensure_node(order: &mut Vec<String>, drafts: &mut HashMap<String, Draft>, code: String, title: Option<String>) {
    if let Some(draft) = drafts.get_mut(&code) {
        if let Some(title) = title.filter(|title| !title.is_empty() && draft.title == draft.code) {
            draft.title = title;
        }
    } else {
        order.push(code.clone());
        drafts.insert(code.clone(), Draft {
            title: title.filter(|title| !title.is_empty()).unwrap_or_else(|| code.clone()),
            code,
            ..Draft::default()
        });
    }
}

fn parse(payload: &Value) -> Result<Value, String> {
    let text = source(payload)?.replace("\r\n", "\n").replace('\r', "\n");
    let mut title = None;
    let mut order = Vec::new();
    let mut drafts = HashMap::new();
    let mut edge_drafts = Vec::new();
    let mut diagnostics = Vec::new();
    for (index, raw) in text.lines().enumerate() {
        let line = syntax::strip_comment(raw).trim();
        if line.is_empty() {
            continue;
        }
        let (head, rest) = line.split_once(' ').unwrap_or((line, ""));
        let keyword = if syntax::starts_edge(rest) { "" } else { head };
        if !rest.is_empty() && (keyword.eq_ignore_ascii_case("graph") || keyword.eq_ignore_ascii_case("flowchart")) {
            continue;
        }
        if keyword.eq_ignore_ascii_case("map") {
            let rest = rest.trim();
            if let Some(value) = syntax::quoted(rest).or_else(|| (!rest.is_empty()).then(|| rest.to_owned())) {
                title = Some(value);
            }
            continue;
        }
        if keyword.eq_ignore_ascii_case("node") && !rest.is_empty() {
            if let Some(draft) = syntax::node_declaration(rest) {
                if !drafts.contains_key(&draft.code) {
                    order.push(draft.code.clone());
                }
                drafts.insert(draft.code.clone(), draft);
            } else {
                diagnostics.push(json!({"line":index + 1,"message":format!("Invalid node declaration: {line}")}));
            }
            continue;
        }
        if let Some((offset, length, style, arrow)) = syntax::connector(line) {
            let (target, label) = syntax::target_and_label(line[offset + length..].trim());
            match (syntax::endpoint(&line[..offset]), syntax::endpoint(target)) {
                (Some((source, source_title)), Some((target, target_title))) => {
                    ensure_node(&mut order, &mut drafts, source.clone(), source_title);
                    ensure_node(&mut order, &mut drafts, target.clone(), target_title);
                    edge_drafts.push(EdgeDraft { source, target, label, style, arrow });
                }
                _ => diagnostics.push(json!({"line":index + 1,"message":format!("Invalid edge syntax: {line}")})),
            }
        } else {
            diagnostics.push(json!({"line":index + 1,"message":format!("Unrecognized statement: {line}")}));
        }
    }
    if diagnostics.is_empty() && order.is_empty() {
        diagnostics.push(json!({"line":1,"message":"No nodes found in code. Add at least one node or edge (e.g. A -> B)."}));
    }
    if !diagnostics.is_empty() {
        return Err(json!({"diagnostics":diagnostics}).to_string());
    }
    let existing_nodes: Vec<Node> = match payload.get("existingMap").and_then(|map| map.get("nodes")) {
        Some(value) => serde::Deserialize::deserialize(value).map_err(|error| format!("Invalid existing topology nodes: {error}"))?,
        None => Vec::new(),
    };
    // Reserve exact names before the case-insensitive fallback. A and a must
    // never inherit the same UUID or detached note, even if declared in reverse.
    let mut exact = HashMap::new();
    let mut folded = HashMap::new();
    for node in &existing_nodes {
        if drafts.contains_key(&node.code) {
            exact.insert(node.code.as_str(), node);
        } else {
            folded.entry(node.code.to_lowercase()).and_modify(|slot| *slot = None).or_insert(Some(node));
        }
    }
    let mut nodes = Vec::with_capacity(order.len());
    let mut indices = HashMap::with_capacity(order.len());
    let mut missing_positions = Vec::new();
    let mut detached_ids = Vec::new();
    for code in order {
        let Some(draft) = drafts.remove(&code) else { continue };
        let previous = exact.get(code.as_str()).copied()
            .or_else(|| folded.remove(&code.to_lowercase()).flatten());
        let id = previous.map_or_else(new_id, |node| node.id.clone());
        let binding = resolve_binding(&draft, previous, payload, &id, &mut detached_ids);
        if draft.x.is_none() || draft.y.is_none() {
            missing_positions.push(nodes.len());
        }
        indices.insert(code, nodes.len());
        nodes.push(Node {
            id, code: draft.code, title: draft.title,
            x: draft.x.unwrap_or(0.0), y: draft.y.unwrap_or(0.0),
            color_hex: draft.color.or_else(|| previous.and_then(|node| node.color_hex.clone())),
            note_binding: binding,
        });
    }
    // Edge colors have no syntax in Topology Code. Preserve the metadata of
    // unchanged edges when applying source to an existing map.
    let prior: HashMap<_, _> = payload.get("existingMap").and_then(|map| map.get("edges"))
        .and_then(Value::as_array).into_iter().flatten().filter_map(|edge| {
            let source = edge.get("sourceNodeId")?.as_str()?;
            let target = edge.get("targetNodeId")?.as_str()?;
            let label = edge.get("label").and_then(Value::as_str).unwrap_or("").trim();
            Some(((source, target, label), edge))
        }).collect();
    let mut edges = Vec::with_capacity(edge_drafts.len());
    let mut endpoints = Vec::new();
    let mut seen = HashSet::new();
    for edge in edge_drafts {
        let (Some(&from), Some(&to)) = (indices.get(&edge.source), indices.get(&edge.target)) else { continue };
        if from == to || !seen.insert((from, to, edge.label.clone())) {
            continue;
        }
        if !missing_positions.is_empty() { endpoints.push((from, to)); }
        let source = &nodes[from].id;
        let target = &nodes[to].id;
        let previous = prior.get(&(source.as_str(), target.as_str(), edge.label.as_str())).copied();
        let id = previous.and_then(|value| value.get("id")?.as_str()).map_or_else(new_id, str::to_owned);
        let color_hex = previous.and_then(|value| value.get("colorHex")?.as_str()).map(str::to_owned);
        edges.push(Edge {
            id, source_node_id: source.clone(), target_node_id: target.clone(),
            label: edge.label, style: edge.style.to_owned(), arrow_style: edge.arrow.to_owned(),
            color_hex,
        });
    }
    if !missing_positions.is_empty() {
        let positions = layout::positions(nodes.len(), endpoints);
        for index in missing_positions {
            let (x, y) = positions[index];
            nodes[index].x = x;
            nodes[index].y = y;
        }
    }
    Ok(json!({"title":title,"nodes":nodes,"edges":edges,"nodeIdsNeedingDetachedNote":detached_ids}))
}

fn resolve_binding(draft: &Draft, previous: Option<&Node>, payload: &Value, id: &str, detached: &mut Vec<String>) -> Binding {
    if let Some(note_id) = &draft.note_id {
        return Binding::LinkedNote { note_id: note_id.clone() };
    }
    if let Some(title) = &draft.note_title {
        let resolved = payload.get("noteIdsByTitle").and_then(|map| map.get(title))
            .and_then(Value::as_str).and_then(|id| Uuid::parse_str(id).ok());
        return match resolved {
            Some(id) => Binding::LinkedNote { note_id: id.to_string().to_uppercase() },
            None => previous.map(|node| &node.note_binding)
                .filter(|binding| matches!(binding, Binding::LinkedNote { .. })).cloned().unwrap_or_default(),
        };
    }
    if draft.detached {
        if let Some(Binding::DetachedMapNote { map_note_id }) = previous.map(|node| &node.note_binding) {
            return Binding::DetachedMapNote { map_note_id: map_note_id.clone() };
        }
        detached.push(id.to_owned());
        return Binding::None;
    }
    previous.map(|node| node.note_binding.clone()).unwrap_or_default()
}

fn serialize(payload: &Value) -> Result<Value, String> {
    let map = payload.get("map").or_else(|| payload.get("document")).unwrap_or(payload);
    let title = map.get("title").and_then(Value::as_str).unwrap_or("");
    let nodes: Vec<Node> = map.get("nodes").map(serde::Deserialize::deserialize).transpose()
        .map_err(|error| format!("Invalid topology nodes: {error}"))?.unwrap_or_default();
    let edges: Vec<Edge> = map.get("edges").map(serde::Deserialize::deserialize).transpose()
        .map_err(|error| format!("Invalid topology edges: {error}"))?.unwrap_or_default();
    // The inverse resolver is keyed by exact title and cannot distinguish
    // duplicates. Use the existing note-id syntax for ambiguous references.
    let titles = payload.get("noteTitlesById").and_then(Value::as_object);
    let mut title_counts = HashMap::new();
    if let Some(titles) = titles {
        for node in &nodes {
            if let Binding::LinkedNote { note_id } = &node.note_binding {
                if let Some(title) = titles.get(note_id).and_then(Value::as_str) {
                    title_counts.insert(title, 0usize);
                }
            }
        }
        if !title_counts.is_empty() {
            for title in titles.values().filter_map(Value::as_str) {
                if let Some(count) = title_counts.get_mut(title) { *count += 1; }
            }
        }
    }
    let mut lines = vec![format!("map \"{}\"", syntax::escape(title))];
    let mut codes = HashMap::new();
    let mut used = HashSet::new();
    if !nodes.is_empty() {
        lines.push(String::new());
    }
    for (index, node) in nodes.iter().enumerate() {
        let mut code = syntax::identifier(&node.code);
        if code.is_empty() || used.contains(&code) {
            let mut next = index + 1;
            loop {
                code = format!("n{next}");
                next += 1;
                if !used.contains(&code) { break; }
            }
        }
        used.insert(code.clone());
        codes.insert(node.id.as_str(), code.clone());
        let mut attributes = Vec::new();
        if let Some(color) = node.color_hex.as_deref().map(str::trim).filter(|color| !color.is_empty()) {
            attributes.push(format!("color: {color}"));
        }
        match &node.note_binding {
            Binding::None => {}
            Binding::LinkedNote { note_id } => {
                let title = titles.and_then(|map| map.get(note_id)).and_then(Value::as_str)
                    .filter(|&title| !title.is_empty() && title.trim() == title
                        && !title.contains(['\r', '\n']) && title_counts.get(title) == Some(&1));
                attributes.push(match title {
                    Some(title) => format!("note: \"{}\"", syntax::escape(title)),
                    None => format!("note-id: {note_id}"),
                });
            }
            Binding::DetachedMapNote { .. } => attributes.push("map-note".to_owned()),
        }
        let suffix = if attributes.is_empty() { String::new() } else { format!(" [{}]", attributes.join(", ")) };
        let x = if node.x.round() == 0.0 { 0.0 } else { node.x.round() };
        let y = if node.y.round() == 0.0 { 0.0 } else { node.y.round() };
        lines.push(format!("node {code} \"{}\" @ ({x:.0}, {y:.0}){suffix}", syntax::escape(&node.title)));
    }
    if !nodes.is_empty() && !edges.is_empty() {
        lines.push(String::new());
        for edge in edges {
            let (Some(source), Some(target)) = (codes.get(edge.source_node_id.as_str()), codes.get(edge.target_node_id.as_str())) else { continue };
            let connector = match (edge.style.as_str(), edge.arrow_style.as_str()) {
                ("dashed", "bidirectional") => "<-.->",
                ("dashed", "undirected") => "-.-",
                ("dashed", _) => "-.->",
                (_, "bidirectional") => "<->",
                (_, "undirected") => "--",
                _ => "->",
            };
            let label = edge.label.trim();
            let suffix = if label.is_empty() { String::new() } else { format!(" : \"{}\"", syntax::escape(label)) };
            lines.push(format!("{source} {connector} {target}{suffix}"));
        }
    }
    Ok(json!({"code":lines.join("\n")}))
}
