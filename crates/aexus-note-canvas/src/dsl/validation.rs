//! Structural checks for callers that supply an AST without passing through the parser.
use super::model::{Diagnostic, Document, Node};
use std::collections::{BTreeMap, HashMap, HashSet};

fn diagnostic(diagnostics: &mut Vec<Diagnostic>, message: impl Into<String>) {
    diagnostics.push(Diagnostic::new(1, 1, message));
}

fn nodes(document: &Document) -> Vec<&Node> {
    let mut result = Vec::new();
    let mut pending: Vec<&Node> = document.nodes.iter().rev().collect();
    while let Some(node) = pending.pop() {
        result.push(node);
        pending.extend(node.children.iter().rev());
    }
    result
}

fn cycles(parents: &BTreeMap<&str, Option<&str>>, kind: &str, diagnostics: &mut Vec<Diagnostic>) {
    let mut complete = HashSet::new();
    for &start in parents.keys() {
        if complete.contains(start) { continue; }
        let mut active = HashSet::new();
        let mut path = Vec::new();
        let mut current = Some(start);
        while let Some(id) = current {
            if complete.contains(id) { break; }
            if !active.insert(id) {
                diagnostic(diagnostics, format!("Cyclic {kind} parent chain includes '{id}'."));
                break;
            }
            path.push(id);
            current = parents.get(id).copied().flatten();
        }
        complete.extend(path);
    }
}

fn cell(
    cells: &mut HashSet<(String, String)>, page: &str, id: &str,
    diagnostics: &mut Vec<Diagnostic>,
) {
    if id.is_empty() || matches!(id, "0" | "1") || !cells.insert((page.to_owned(), id.to_owned())) {
        diagnostic(diagnostics, format!("Invalid or duplicate Aexus Pad cell ID '{id}' on page '{page}'."));
    }
}

fn unique(ids: &mut HashSet<String>, id: &str, kind: &str, diagnostics: &mut Vec<Diagnostic>) {
    if id.trim().is_empty() {
        diagnostic(diagnostics, format!("{kind} identifier cannot be empty."));
    } else if !ids.insert(id.to_owned()) {
        diagnostic(diagnostics, format!("Duplicate {kind} identifier '{id}'."));
    }
}

pub(super) fn check(document: &Document) -> Vec<Diagnostic> {
    let mut diagnostics = Vec::new();
    if document.version != 1 {
        diagnostic(&mut diagnostics, format!("Unsupported canvas version '{}'. Expected 1.", document.version));
    }
    if !matches!(document.structure.as_str(), "mindMap" | "logicChart" | "braceMap" | "orgChart" | "treeChart" | "timeline" | "fishbone") {
        diagnostic(&mut diagnostics, format!("Invalid mindmap structure '{}'.", document.structure));
    }
    let flat = nodes(document);
    let mindmap = document.kind == "mindmap";
    let fallback = document.pages.first().map(|page| page.id.as_str()).unwrap_or("page-1");
    let mut pages = HashSet::new();
    for page in &document.pages { unique(&mut pages, &page.id, "page", &mut diagnostics); }
    if document.pages.is_empty() { pages.insert("page-1".to_owned()); }
    let mut vertex_ids = HashSet::new();
    let mut node_ids = HashSet::new();
    let mut vertex_pages = HashMap::new();
    let mut group_parents = BTreeMap::new();
    let mut node_parents = BTreeMap::new();
    let mut cells = HashSet::new();
    for group in &document.groups {
        unique(&mut vertex_ids, &group.id, "node/group", &mut diagnostics);
        let page = group.page_id.as_deref().unwrap_or(fallback);
        vertex_pages.entry(group.id.as_str()).or_insert(page);
        group_parents.entry(group.id.as_str()).or_insert(group.parent_group_id.as_deref());
        if !pages.contains(page) {
            diagnostic(&mut diagnostics, format!("Group '{}' references unknown page '{page}'.", group.id));
        }
        if !mindmap { cell(&mut cells, page, group.cell_id.as_deref().unwrap_or(&group.id), &mut diagnostics); }
    }
    for node in &flat {
        unique(&mut vertex_ids, &node.id, "node/group", &mut diagnostics);
        node_ids.insert(node.id.as_str());
        node_parents.entry(node.id.as_str()).or_insert(node.parent_id.as_deref());
        let page = node.page_id.as_deref().unwrap_or(fallback);
        vertex_pages.entry(node.id.as_str()).or_insert(page);
        if !mindmap {
            if !pages.contains(page) {
                diagnostic(&mut diagnostics, format!("Node '{}' references unknown page '{page}'.", node.id));
            }
            cell(&mut cells, page, node.cell_id.as_deref().unwrap_or(&node.id), &mut diagnostics);
        }
        if !matches!(node.preferred_side.as_str(), "auto" | "left" | "right") {
            diagnostic(&mut diagnostics, format!("Node '{}' has invalid preferredSide '{}'.", node.id, node.preferred_side));
        }
    }
    for group in &document.groups {
        if let Some(parent) = group.parent_group_id.as_deref() {
            let page = group.page_id.as_deref().unwrap_or(fallback);
            if vertex_pages.get(parent).copied() != Some(page) {
                diagnostic(&mut diagnostics, format!("Group '{}' references unknown parent group '{parent}' on page '{page}'.", group.id));
            }
        }
    }
    for node in &flat {
        if let Some(parent) = node.parent_id.as_deref() {
            let exists = if mindmap {
                node_ids.contains(parent)
            } else {
                vertex_pages.get(parent).copied() == Some(node.page_id.as_deref().unwrap_or(fallback))
            };
            if !exists {
                diagnostic(&mut diagnostics, format!("Node '{}' references unknown parent '{parent}'.", node.id));
            }
        }
    }
    if mindmap { cycles(&node_parents, "node", &mut diagnostics); }
    else { group_parents.extend(node_parents); }
    cycles(&group_parents, "group/node", &mut diagnostics);
    let mut edge_ids = HashSet::new();
    for edge in &document.edges {
        unique(&mut edge_ids, &edge.id, if mindmap { "link" } else { "edge" }, &mut diagnostics);
        let page = edge.page_id.as_deref().unwrap_or(fallback);
        if !mindmap {
            if !pages.contains(page) {
                diagnostic(&mut diagnostics, format!("Edge '{}' references unknown page '{page}'.", edge.id));
            }
            cell(&mut cells, page, edge.cell_id.as_deref().unwrap_or(&edge.id), &mut diagnostics);
            if let Some(parent) = &edge.parent_id {
                if vertex_pages.get(parent.as_str()).copied() != Some(page) {
                    diagnostic(&mut diagnostics, format!("Edge '{}' references unknown parent '{parent}'.", edge.id));
                }
            }
        }
        for (name, id) in [("source", &edge.source_id), ("target", &edge.target_id)] {
            let exists = if mindmap { node_ids.contains(id.as_str()) } else { vertex_pages.get(id.as_str()).copied() == Some(page) };
            if !exists {
                diagnostic(&mut diagnostics, format!("Dangling edge/link {name} '{id}' does not match any declared node or group."));
            }
        }
    }
    let mut boundary_ids = HashSet::new();
    for boundary in &document.boundaries {
        unique(&mut boundary_ids, &boundary.id, "boundary", &mut diagnostics);
        if !boundary.root_node_id.is_empty() && !node_ids.contains(boundary.root_node_id.as_str()) {
            diagnostic(&mut diagnostics, format!("Boundary root node '{}' does not exist.", boundary.root_node_id));
        }
        for id in &boundary.node_ids {
            if !node_ids.contains(id.as_str()) { diagnostic(&mut diagnostics, format!("Boundary references unknown node '{id}'.")); }
        }
    }
    let mut summary_ids = HashSet::new();
    for summary in &document.summaries {
        unique(&mut summary_ids, &summary.id, "summary", &mut diagnostics);
        if !summary.parent_node_id.is_empty() && !node_ids.contains(summary.parent_node_id.as_str()) {
            diagnostic(&mut diagnostics, format!("Summary parent node '{}' does not exist.", summary.parent_node_id));
        }
        for id in &summary.target_node_ids {
            if !node_ids.contains(id.as_str()) { diagnostic(&mut diagnostics, format!("Summary references unknown target node '{id}'.")); }
        }
    }
    diagnostics
}
