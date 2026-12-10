use super::model::{self, Document};
use serde_json::{json, Value};
use std::collections::BTreeMap;

struct Changes {
    added: Vec<String>,
    removed: Vec<String>,
    modified: Vec<String>,
}

fn compare<'a, T: PartialEq + 'a>(
    left: impl IntoIterator<Item = (&'a str, &'a T)>,
    right: impl IntoIterator<Item = (&'a str, &'a T)>,
) -> Changes {
    let mut lhs = BTreeMap::new();
    let mut rhs = BTreeMap::new();
    for (id, value) in left { lhs.entry(id).or_insert(value); }
    for (id, value) in right { rhs.entry(id).or_insert(value); }
    let mut changes = Changes { added: Vec::new(), removed: Vec::new(), modified: Vec::new() };
    for &id in rhs.keys() {
        if !lhs.contains_key(id) { changes.added.push(id.to_owned()); }
    }
    for (&id, &value) in &lhs {
        match rhs.get(id) {
            None => changes.removed.push(id.to_owned()),
            Some(&other) if value != other => changes.modified.push(id.to_owned()),
            Some(_) => {}
        }
    }
    changes
}

pub(super) fn diff(left: &Document, right: &Document) -> Value {
    let mut headers = Vec::new();
    if left.kind != right.kind { headers.push(format!("kind: {} -> {}", left.kind, right.kind)); }
    if left.title != right.title { headers.push(format!("title: \"{}\" -> \"{}\"", left.title, right.title)); }
    for (key, lhs, rhs) in [
        ("direction", &left.direction, &right.direction),
        ("structure", &left.structure, &right.structure),
        ("theme", &left.theme_id, &right.theme_id),
        ("lineStyle", &left.line_style_raw, &right.line_style_raw),
        ("branchColor", &left.branch_color_mode_raw, &right.branch_color_mode_raw),
        ("numbering", &left.numbering_style_raw, &right.numbering_style_raw),
    ] {
        if lhs != rhs { headers.push(format!("{key}: {lhs} -> {rhs}")); }
    }
    let normalize = |document: &Document| {
        model::flatten(&document.nodes).into_iter().map(|mut node| {
            node.labels.sort();
            node
        }).collect::<Vec<_>>()
    };
    let left_nodes = normalize(left);
    let right_nodes = normalize(right);
    let nodes = compare(left_nodes.iter().map(|node| (node.id.as_str(), node)), right_nodes.iter().map(|node| (node.id.as_str(), node)));
    let groups = compare(left.groups.iter().map(|group| (group.id.as_str(), group)), right.groups.iter().map(|group| (group.id.as_str(), group)));
    let edges = compare(left.edges.iter().map(|edge| (edge.id.as_str(), edge)), right.edges.iter().map(|edge| (edge.id.as_str(), edge)));
    let boundaries = compare(left.boundaries.iter().map(|boundary| (boundary.id.as_str(), boundary)), right.boundaries.iter().map(|boundary| (boundary.id.as_str(), boundary)));
    let summaries = compare(left.summaries.iter().map(|summary| (summary.id.as_str(), summary)), right.summaries.iter().map(|summary| (summary.id.as_str(), summary)));
    let mut annotations = Vec::new();
    for (kind, changes) in [("boundary", boundaries), ("summary", summaries)] {
        for (symbol, ids) in [("+", changes.added), ("-", changes.removed), ("~", changes.modified)] {
            annotations.extend(ids.into_iter().map(|id| format!("{symbol} {kind} {id}")));
        }
    }
    json!({
        "headerChanges": headers,
        "addedNodeIds": nodes.added, "removedNodeIds": nodes.removed, "modifiedNodeIds": nodes.modified,
        "addedGroupIds": groups.added, "removedGroupIds": groups.removed, "modifiedGroupIds": groups.modified,
        "addedEdgeIds": edges.added, "removedEdgeIds": edges.removed, "modifiedEdgeIds": edges.modified,
        "annotationChanges": annotations,
    })
}
