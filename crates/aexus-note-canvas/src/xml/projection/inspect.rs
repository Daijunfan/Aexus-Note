use super::{attr, canonical_note_id, collect_cells};
use super::super::{decode, dom::{self, Element}, style};
use regex::Regex;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::LazyLock;

static BLOCK_BREAK: LazyLock<Option<Regex>> = LazyLock::new(|| {
    Regex::new(r"(?i)<\s*(br\s*/?|hr\b[^>]*/?|/div|/p|/li|/tr|/h[1-6])\s*>").ok()
});
static ANY_TAG: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r"<[^>]+>").ok());

pub(crate) fn plain_label(raw: &str) -> String {
    let mut value = raw.to_owned();
    if let Some(regex) = BLOCK_BREAK.as_ref() {
        value = regex.replace_all(&value, " ").into_owned();
    }
    if let Some(regex) = ANY_TAG.as_ref() {
        value = regex.replace_all(&value, "").into_owned();
    }
    style::decode_entities(&value).split_whitespace().collect::<Vec<_>>().join(" ")
}

pub(in crate::xml) fn countable(
    cell: &Element, id: &str, bound: bool, layers: &BTreeSet<String>,
) -> bool {
    if cell.attr("vertex") != Some("1") {
        return false;
    }
    let parent = cell.attr("parent").unwrap_or("");
    if matches!(id, "0" | "1" | "__figure_title__") || parent == "0"
        || cell.child("mxGeometry").is_some_and(|geometry| geometry.attr("relative") == Some("1"))
    {
        return false;
    }
    let style = cell.attr("style").unwrap_or("");
    if ["part=1", "childLayout=", "portConstraint=", "shape=line", "shape=partialRectangle"]
        .iter().any(|token| style.contains(token))
    {
        return false;
    }
    if bound {
        return true;
    }
    let caption = (style.starts_with("text;") || style.contains(";text;") || style.contains("text=1"))
        && style.contains("strokeColor=none") && style.contains("fillColor=none");
    !caption || parent.is_empty() || parent == "1" || layers.contains(parent)
}

pub(super) fn inspect(xml: &str) -> Result<Value, String> {
    let document = dom::parse(xml)?;
    let pages = decode::pages(document.root()?)?;
    let mut bindings = Vec::new();
    let mut shapes = Vec::new();
    let mut directed_edges = Vec::new();
    let mut seen_edges = BTreeSet::new();
    let mut node_count = 0usize;
    let mut edge_count = 0usize;
    for page in &pages {
        if page.element.name != "mxGraphModel" && page.element.child("mxGraphModel").is_none()
            && page.element.text().trim().is_empty()
        {
            continue;
        }
        let model = dom::graph_model(&page.element)?;
        let Some(root) = model.child("root") else { continue };
        let mut cells = Vec::new();
        collect_cells(root, &mut cells);
        let mut layers = BTreeSet::from(["1".to_owned()]);
        for (_, cell) in &cells {
            if let Some(id) = cell.attr("id").filter(|id| {
                cell.attr("parent") == Some("0") && !id.is_empty() && *id != "0"
            }) {
                layers.insert(id.to_owned());
            }
        }
        let mut seen_cells = BTreeSet::new();
        let mut note_by_cell = BTreeMap::new();
        let mut raw_edges = Vec::new();
        for (wrapper, cell) in cells {
            let id = cell.attr("id").or_else(|| wrapper.attr("id")).unwrap_or("");
            if !id.is_empty() && !seen_cells.insert(id.to_owned()) {
                return Err(format!("Duplicate Drawio cell ID '{id}' on page '{}'", page.id));
            }
            let note_id = attr(wrapper, "aexusNoteId").or_else(|| attr(cell, "aexusNoteId"))
                .and_then(canonical_note_id);
            let label = wrapper.attr("label").or_else(|| cell.attr("value")).unwrap_or("");
            if cell.attr("vertex") == Some("1") {
                if !matches!(id, "" | "0" | "1") {
                    let mut shape = json!({
                        "pageId":page.id,"pageName":page.name,"cellId":id,
                        "cellLabel":style::label(label,true),
                    });
                    if let Some(note_id) = &note_id { shape["noteId"] = json!(note_id); }
                    let target = [wrapper, cell].into_iter()
                        .filter_map(|e| attr(e, "aexusLinkTarget")).find(|id| !id.trim().is_empty())
                        .or_else(|| [wrapper, cell].into_iter().find_map(|e| {
                            ["link", "aexusNoteId"].into_iter()
                                .find_map(|key| attr(e, key)?.strip_prefix("AEXUS-LINK:"))
                        }));
                    if let Some(target) = target { shape["subDiagramId"] = json!(target.trim()); }
                    shapes.push(shape);
                }
                if countable(cell, id, note_id.is_some(), &layers) {
                    node_count += 1;
                }
                if let Some(note_id) = note_id.filter(|_| !id.is_empty() && id != "0" && id != "1") {
                    note_by_cell.insert(id.to_owned(), note_id.clone());
                    bindings.push(json!({
                        "pageId":page.id,"pageName":page.name,"cellId":id,
                        "cellLabel":style::label(label,true),"noteId":note_id,
                    }));
                }
            } else if cell.attr("edge") == Some("1") {
                edge_count += 1;
                if let (Some(source), Some(target)) = (cell.attr("source"), cell.attr("target")) {
                    raw_edges.push((source.to_owned(), target.to_owned(), plain_label(label)));
                }
            }
        }
        for (source, target, label) in raw_edges {
            let (Some(source), Some(target)) = (note_by_cell.get(&source), note_by_cell.get(&target)) else { continue };
            if source != target && seen_edges.insert((source.clone(), target.clone(), label.clone())) {
                directed_edges.push(json!({"sourceNoteId":source,"targetNoteId":target,"label":label}));
            }
        }
    }
    Ok(json!({
        "bindings":bindings,"shapes":shapes,"directedEdges":directed_edges,
        "nodeCount":node_count,"edgeCount":edge_count,"pageCount":pages.len().max(1),
    }))
}
