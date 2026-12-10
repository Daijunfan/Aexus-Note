//! The Studio reload counter from DrawioRepository.countXMLVerticesAndEdges.
//! This is intentionally tolerant of repeated IDs, dangling edges and arbitrary
//! containers. The DSL and binding projections have different validity rules.
use super::dom::{self, Element, Node};
use super::projection::countable;
use serde_json::{json, Value};
use std::collections::BTreeSet;

#[derive(Default)]
struct Metrics {
    found_root: bool,
    nodes: usize,
    edges: usize,
}

pub(crate) fn cached_metrics(payload: &Value) -> Result<Value, String> {
    let xml = payload.get("xml").and_then(Value::as_str)
        .ok_or("canvas.xml.cachedMetrics requires an XML string.")?;
    let Ok(document) = dom::parse(xml) else { return Ok(Value::Null) };
    let Ok(document_root) = document.root() else { return Ok(Value::Null) };
    let mut metrics = Metrics::default();
    // XPath .//root ignores the document element itself. Only direct diagram
    // children are candidates for unpackDrawioPagesWithBindings.
    for child in document_root.children.iter().filter_map(Node::element) {
        if let Some(unpacked) = unpack_bound_page(child) {
            metrics.scan(&unpacked);
        } else {
            metrics.scan(child);
        }
    }
    if !metrics.found_root {
        return Ok(Value::Null);
    }
    Ok(json!({ "nodeCount": metrics.nodes, "edgeCount": metrics.edges }))
}

fn unpack_bound_page(page: &Element) -> Option<Element> {
    if page.name != "diagram" || page.child("mxGraphModel").is_some() {
        return None;
    }
    // A damaged or unbound compressed page stays opaque. Native matching
    // checks for this substring anywhere in the decompressed XML, not just
    // an attribute with a parseable UUID.
    let inflated = dom::inflate_page(page).ok()?;
    let marker = b"aexusNoteId";
    if !inflated.as_bytes().windows(marker.len())
        .any(|candidate| candidate.eq_ignore_ascii_case(marker))
    {
        return None;
    }
    dom::parse(&inflated).ok()?.root().ok().cloned()
}

/// Returns each element and its direct parent tag, without cloning the DOM.
fn subtree(element: &Element) -> impl Iterator<Item = (&Element, &str)> {
    let mut pending = vec![(element, "")];
    std::iter::from_fn(move || {
        let (current, parent) = pending.pop()?;
        pending.extend(current.children.iter().filter_map(Node::element)
            .map(|child| (child, current.name.as_str())));
        Some((current, parent))
    })
}

impl Metrics {
    fn scan(&mut self, subtree_root: &Element) {
        for (root, _) in subtree(subtree_root).filter(|(element, _)| element.name == "root") {
            self.found_root = true;
            self.count_root(root);
        }
    }

    fn count_root(&mut self, root: &Element) {
        let mut layers = BTreeSet::from(["1".to_owned()]);
        for (element, _) in subtree(root) {
            if element.name != "mxCell" || element.attr("parent") != Some("0") {
                continue;
            }
            if let Some(id) = element.attr("id").filter(|id| !id.is_empty() && *id != "0") {
                layers.insert(id.to_owned());
            }
        }

        for (element, parent) in subtree(root) {
            let (cell, bound) = match element.name.as_str() {
                "UserObject" | "object" => {
                    let Some(inner) = element.child("mxCell") else { continue };
                    let bound = element.attr("aexusNoteId").is_some_and(|id| !id.trim().is_empty());
                    (inner, bound)
                }
                "mxCell" if !matches!(parent, "UserObject" | "object") => (element, false),
                _ => continue,
            };
            if cell.attr("vertex") == Some("1") {
                // Reserved ID exclusions use the inner cell only. A wrapper's
                // ID and a bare cell's note attribute do not affect this pass.
                if countable(cell, cell.attr("id").unwrap_or(""), bound, &layers) {
                    self.nodes += 1;
                }
            } else if cell.attr("edge") == Some("1") {
                self.edges += 1;
            }
        }
    }
}
