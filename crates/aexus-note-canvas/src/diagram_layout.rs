//! Parent-relative diagram geometry equivalent to AexusCanvasDSL+DiagramLayout.
mod page;

use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use unicode_segmentation::UnicodeSegmentation;

#[derive(Clone, Copy, Debug, PartialEq)]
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
        if let Some(frame) = self.frame.filter(|frame| Rect::read(&self.raw["frame"]) != Some(*frame)) {
            self.raw["frame"] = frame.json();
        }
        self.raw
    }

    fn width(&self) -> f64 {
        (text(&self.raw, "title").unwrap_or("").graphemes(true).count() as f64 * 9.0 + 48.0).clamp(140.0, 260.0)
    }

    // The pure Rust compiler has no browser font metrics. Estimate the wrapped
    // card label in ems, keeping the existing inset for a normal single line.
    fn title_inset(&self, width: f64) -> f64 {
        let Some(title) = text(&self.raw,"title").filter(|s| !s.is_empty()) else { return 44.0; };
        let style = text(&self.raw,"styleRaw").unwrap_or("");
        let metric = |key: &str, fallback| style.split(';').find_map(|part| part.strip_prefix(key)?.parse::<f64>().ok()).unwrap_or(fallback);
        let font = metric("fontSize=",13.0).max(1.0);
        let spacing = metric("spacing=",8.0);
        let capacity = ((width - 2.0 * spacing) / font).max(1.0);
        let mut lines = 1.0;
        let mut used = 0.0;
        for word in title.split_whitespace() {
            let length: f64 = word.graphemes(true).map(|ch| if ch.is_ascii() { 0.56 } else { 1.0 }).sum();
            if used > 0.0 && used + length > capacity { lines += 1.0; used = 0.0; }
            let extra = (length / capacity).ceil() - 1.0;
            lines += extra;
            used += length - extra * capacity + 0.3;
        }
        (lines * font * 1.3 + spacing + 12.0).ceil().max(44.0)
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

/// Parent references in Draw.io may point forward in the flat cell list.
pub(crate) fn parent_order<'a>(items: impl Iterator<Item = (&'a str, Option<&'a str>)>) -> Vec<usize> {
    let items: Vec<_> = items.collect();
    let indices: HashMap<_,_> = items.iter().enumerate().map(|(index, (id, _))| (*id, index)).collect();
    let mut visited = vec![false; items.len()];
    let mut result = Vec::with_capacity(items.len());
    for index in 0..items.len() {
        let start = result.len();
        let mut next = Some(index);
        while let Some(i) = next {
            if visited[i] { break; }
            visited[i] = true;
            result.push(i);
            next = items[i].1.and_then(|parent| indices.get(parent).copied());
        }
        result[start..].reverse();
    }
    result
}

#[derive(Clone, Copy)]
pub(crate) struct Vertex<'a> {
    pub raw: &'a Value,
    pub id: &'a str,
    pub parent: Option<&'a str>,
    pub group: bool,
}

pub(crate) fn vertices<'a>(document: &'a Value, page: &str, first: &str) -> Vec<Vertex<'a>> {
    let mut items = Vec::new();
    for (field, parent, group) in [("groups", "parentGroupId", true), ("nodes", "parentId", false)] {
        for raw in document[field].as_array().into_iter().flatten() {
            if text(raw, "pageId").unwrap_or(first) == page {
                items.push(Vertex { raw, id: text(raw,"id").unwrap_or(""), parent: text(raw,parent), group });
            }
        }
    }
    parent_order(items.iter().map(|item| (item.id, item.parent))).into_iter().map(|i| items[i]).collect()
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
