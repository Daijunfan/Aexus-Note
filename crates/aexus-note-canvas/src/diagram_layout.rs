//! Parent-relative diagram geometry equivalent to AexusCanvasDSL+DiagramLayout.
mod page;

use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use unicode_segmentation::UnicodeSegmentation;

#[derive(Clone, Copy, Debug)]
pub(super) struct Rect {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

impl Rect {
    fn read(value: &Value) -> Option<Self> {
        value.as_object()?;
        Some(Self {
            x: number(value, "x", 0.0),
            y: number(value, "y", 0.0),
            width: positive(value, "width", 180.0),
            height: positive(value, "height", 64.0),
        })
    }

    fn json(self) -> Value {
        json!({"x":self.x,"y":self.y,"width":self.width,"height":self.height})
    }

    fn offset(self, x: f64, y: f64) -> Self {
        Self { x: self.x + x, y: self.y + y, ..self }
    }
}

pub(super) fn number(value: &Value, key: &str, fallback: f64) -> f64 {
    value.get(key).and_then(Value::as_f64).filter(|value| value.is_finite()).unwrap_or(fallback)
}

fn positive(value: &Value, key: &str, fallback: f64) -> f64 {
    let number = number(value, key, fallback);
    if number > 0.0 { number } else { fallback }
}

pub(super) fn text<'a>(value: &'a Value, key: &str) -> Option<&'a str> {
    value.get(key).and_then(Value::as_str)
}

#[derive(Clone)]
pub(super) struct Item {
    raw: Value,
    id: String,
    parent: Option<String>,
    frame: Option<Rect>,
}

impl Item {
    fn read(raw: Value, group: bool) -> Result<Self, String> {
        let id = text(&raw, "id").ok_or("Diagram nodes and groups require an id")?.to_owned();
        let parent = text(&raw, if group { "parentGroupId" } else { "parentId" }).map(str::to_owned);
        let frame = raw.get("frame").and_then(Rect::read);
        Ok(Self { raw, id, parent, frame })
    }

    fn output(mut self) -> Value {
        if let Some(frame) = self.frame {
            self.raw["frame"] = frame.json();
        }
        self.raw
    }

    fn width(&self) -> f64 {
        (text(&self.raw, "title").unwrap_or("").graphemes(true).count() as f64 * 9.0 + 48.0).clamp(140.0, 260.0)
    }

    fn diamond(&self) -> bool {
        text(&self.raw, "shape") == Some("diamond")
    }
}

fn flattened(nodes: &[Value]) -> Result<Vec<Value>, String> {
    let mut output = Vec::new();
    let mut seen = HashSet::new();
    let mut pending: Vec<&Value> = nodes.iter().rev().collect();
    while let Some(node) = pending.pop() {
        let id = text(node, "id").ok_or("Diagram nodes require string ids")?;
        if let Some(children) = node.get("children").and_then(Value::as_array) {
            pending.extend(children.iter().rev());
        }
        if seen.insert(id.to_owned()) {
            let mut flat = node.clone();
            flat["children"] = json!([]);
            output.push(flat);
        }
    }
    Ok(output)
}

pub(super) fn ordered_groups(groups: &[Item]) -> Vec<usize> {
    let mut by_id = HashMap::new();
    for (index, group) in groups.iter().enumerate() {
        by_id.entry(group.id.as_str()).or_insert(index);
    }
    let mut visited = HashSet::new();
    let mut result = Vec::new();
    for index in 0..groups.len() {
        let mut path = Vec::new();
        let mut active = HashSet::new();
        let mut next = Some(index);
        while let Some(index) = next {
            let id = groups[index].id.as_str();
            if visited.contains(id) || !active.insert(id) {
                break;
            }
            path.push(index);
            next = groups[index].parent.as_deref().and_then(|parent| by_id.get(parent).copied());
        }
        for index in path.into_iter().rev() {
            if visited.insert(groups[index].id.as_str()) {
                result.push(index);
            }
        }
    }
    result
}

pub(crate) fn resolve(document: &Value) -> Result<Value, String> {
    let mut output = document.clone();
    if !output.is_object() {
        return Err("Diagram document must be an object".to_owned());
    }
    let source_nodes = document.get("nodes").and_then(Value::as_array).cloned().unwrap_or_default();
    let flat = flattened(&source_nodes)?;
    let groups = document.get("groups").and_then(Value::as_array).cloned().unwrap_or_default();
    let edges = document.get("edges").and_then(Value::as_array).cloned().unwrap_or_default();
    let mut pages = document.get("pages").and_then(Value::as_array).cloned().unwrap_or_default();
    if pages.is_empty() {
        pages.push(json!({"id":"page-1","name":text(document,"title").unwrap_or(""),"index":0}));
    }
    let default_page = pages.first().and_then(|page| text(page, "id")).unwrap_or("page-1");
    let direction = text(document, "direction").unwrap_or("LR");
    let rank_edges: Option<HashSet<String>> = document.get("rankEdges").and_then(Value::as_array)
        .map(|values| values.iter().filter_map(Value::as_str).map(str::to_owned).collect());
    let mut result_nodes = Vec::new();
    let mut result_groups = Vec::new();
    for page in &pages {
        let page_id = text(page, "id").unwrap_or(default_page);
        let in_page = |item: &&Value| text(item, "pageId").unwrap_or(default_page) == page_id;
        let mut page_nodes: Vec<_> = flat.iter().filter(in_page).cloned().map(|node| Item::read(node, false)).collect::<Result<_, _>>()?;
        let mut page_groups: Vec<_> = groups.iter().filter(in_page).cloned().map(|group| Item::read(group, true)).collect::<Result<_, _>>()?;
        let page_edges: Vec<_> = edges.iter().filter(in_page).collect();
        page::resolve_page(&mut page_nodes, &mut page_groups, &page_edges, direction, rank_edges.as_ref());
        result_nodes.extend(page_nodes.into_iter().map(Item::output));
        result_groups.extend(page_groups.into_iter().map(Item::output));
    }
    output["nodes"] = Value::Array(result_nodes);
    output["groups"] = Value::Array(result_groups);
    Ok(output)
}
