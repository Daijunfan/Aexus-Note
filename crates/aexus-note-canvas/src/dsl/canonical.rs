use super::canonical_attrs as attrs;
use super::model::{self, Document, Group, Node};
use super::syntax::{escape, identifier, number};
use std::collections::{HashMap, HashSet};

pub(super) fn format(document: &Document) -> String {
    let mut lines = vec![
        "aexus-canvas v1".into(), format!("kind: {}", document.kind),
        format!("title: \"{}\"", escape(&document.title)),
        format!("direction: {}", document.direction),
    ];
    if document.kind == "mindmap" {
        if document.structure != "mindMap" { lines.push(format!("structure: {}", document.structure)); }
        for (key, value, default) in [
            ("theme", &document.theme_id, "classicPaper"),
            ("lineStyle", &document.line_style_raw, "tapered"),
            ("branchColor", &document.branch_color_mode_raw, "rainbow"),
            ("numbering", &document.numbering_style_raw, "none"),
        ] {
            if !value.is_empty() && value != default { lines.push(format!("{key}: {value}")); }
        }
        lines.push(String::new());
        mindmap(document, &mut lines);
    } else {
        if !document.theme_id.is_empty() && document.theme_id != "classicPaper" {
            lines.push(format!("theme: {}", document.theme_id));
        }
        lines.push(String::new());
        diagram(document, &mut lines);
    }
    format!("{}\n", lines.join("\n").trim_matches('\n'))
}

fn emit_branch(
    node: &Node, children: &HashMap<&str, Vec<&Node>>, depth: usize, floating: bool,
    lines: &mut Vec<String>, active: &mut HashSet<String>,
) {
    if !active.insert(node.id.clone()) { return; }
    let indent = "  ".repeat(depth);
    let keyword = if floating { "floating" } else { "-" };
    lines.push(format!("{indent}{keyword} \"{}\"{}", escape(&node.title), attrs::suffix(&attrs::node(node, true))));
    if !node.note_text.trim().is_empty() {
        for line in node.note_text.split('\n') { lines.push(format!("{}> {line}", "  ".repeat(depth + 1))); }
    }
    if let Some(quote) = node.quote_text.as_ref().filter(|quote| !quote.is_empty()) {
        let page = node.source_page_index.map(|page| format!(" [page:{page}]")).unwrap_or_default();
        lines.push(format!("{}>> \"{}\"{page}", "  ".repeat(depth + 1), escape(quote)));
    }
    if let Some(branch) = children.get(node.id.as_str()) {
        for child in branch { emit_branch(child, children, depth + 1, false, lines, active); }
    }
    active.remove(&node.id);
}

fn mindmap(document: &Document, lines: &mut Vec<String>) {
    let flat = model::flatten(&document.nodes);
    let mut children: HashMap<&str, Vec<&Node>> = HashMap::new();
    for node in &flat {
        if let Some(parent) = node.parent_id.as_deref() { children.entry(parent).or_default().push(node); }
    }
    let roots: Vec<&Node> = flat.iter().filter(|node| node.parent_id.is_none() && !node.is_floating).collect();
    let floating: Vec<&Node> = flat.iter().filter(|node| node.parent_id.is_none() && node.is_floating).collect();
    if roots.is_empty() {
        if let Some(first) = flat.first() { emit_branch(first, &children, 0, false, lines, &mut HashSet::new()); }
    } else {
        for root in roots { emit_branch(root, &children, 0, false, lines, &mut HashSet::new()); }
    }
    if !floating.is_empty() {
        lines.push(String::new());
        for node in floating { emit_branch(node, &children, 0, true, lines, &mut HashSet::new()); }
    }
    if document.boundaries.is_empty() && document.summaries.is_empty() && document.edges.is_empty() { return; }
    lines.push(String::new());
    for boundary in &document.boundaries {
        let mut attributes = vec![format!("color:{}", boundary.color_hex), format!("dashed:{}", boundary.is_dashed)];
        if !boundary.root_node_id.is_empty() { attributes.insert(0, format!("root:{}", boundary.root_node_id)); }
        lines.push(format!("boundary {} \"{}\" nodes:[{}] [{}]", boundary.id, escape(&boundary.title), boundary.node_ids.join(", "), attributes.join(", ")));
    }
    for summary in &document.summaries {
        lines.push(format!("summary {} \"{}\" parent:{} nodes:[{}] [color:{}]",
            summary.id, escape(&summary.title), summary.parent_node_id, summary.target_node_ids.join(", "), summary.color_hex));
    }
    for edge in &document.edges {
        let mut attributes = Vec::new();
        if !edge.id.is_empty() { attributes.push(format!("id:{}", edge.id)); }
        if let Some(color) = edge.color_hex.as_ref().filter(|value| !value.is_empty()) { attributes.push(format!("color:{color}")); }
        attributes.push(format!("dashed:{}", edge.is_dashed));
        if let Some(x) = edge.bend_x { attributes.push(format!("bendX:{}", number(x))); }
        if let Some(y) = edge.bend_y { attributes.push(format!("bendY:{}", number(y))); }
        let label = if edge.label.is_empty() { String::new() } else { format!(" : \"{}\"", escape(&edge.label)) };
        lines.push(format!("link {} -> {}{label}{}", edge.source_id, edge.target_id, attrs::suffix(&attributes.join(", "))));
    }
}

fn diagram_node(node: &Node, depth: usize, lines: &mut Vec<String>) {
    lines.push(format!("{}node {} \"{}\"{}", "  ".repeat(depth), node.id, escape(&node.title), attrs::suffix(&attrs::node(node, false))));
}

fn emit_group(
    group: &Group, groups: &HashMap<&str, Vec<&Group>>, nodes: &HashMap<&str, Vec<&Node>>,
    depth: usize, lines: &mut Vec<String>, active: &mut HashSet<String>,
) {
    if !active.insert(group.id.clone()) { return; }
    let indent = "  ".repeat(depth);
    lines.push(format!("{indent}group {} \"{}\"{} {{", group.id, escape(&group.label), attrs::suffix(&attrs::group(group))));
    if let Some(children) = groups.get(group.id.as_str()) {
        for child in children { emit_group(child, groups, nodes, depth + 1, lines, active); }
    }
    if let Some(children) = nodes.get(group.id.as_str()) {
        for child in children { diagram_node(child, depth + 1, lines); }
    }
    lines.push(format!("{indent}}}"));
    active.remove(&group.id);
}

fn diagram_page(document: &Document, flat: &[Node], page: &str, depth: usize, lines: &mut Vec<String>) {
    let fallback = document.pages.first().map(|page| page.id.as_str()).unwrap_or("page-1");
    let groups: Vec<&Group> = document.groups.iter().filter(|group| group.page_id.as_deref().unwrap_or(fallback) == page).collect();
    let nodes: Vec<&Node> = flat.iter().filter(|node| node.page_id.as_deref().unwrap_or(fallback) == page).collect();
    let ids: HashSet<&str> = groups.iter().map(|group| group.id.as_str()).collect();
    let mut child_groups: HashMap<&str, Vec<&Group>> = HashMap::new();
    let mut child_nodes: HashMap<&str, Vec<&Node>> = HashMap::new();
    for group in &groups {
        if let Some(parent) = group.parent_group_id.as_deref() { child_groups.entry(parent).or_default().push(group); }
    }
    for node in &nodes {
        if let Some(parent) = node.parent_id.as_deref() { child_nodes.entry(parent).or_default().push(node); }
    }
    for group in groups.iter().filter(|group| group.parent_group_id.as_deref().is_none_or(|parent| !ids.contains(parent))) {
        emit_group(group, &child_groups, &child_nodes, depth, lines, &mut HashSet::new());
    }
    for node in nodes.iter().filter(|node| node.parent_id.as_deref().is_none_or(|parent| !ids.contains(parent))) {
        diagram_node(node, depth, lines);
    }
    for edge in document.edges.iter().filter(|edge| edge.page_id.as_deref().unwrap_or(fallback) == page) {
        let mut attributes = Vec::new();
        if !edge.id.is_empty() { attributes.push(format!("id:{}", edge.id)); }
        if let Some(cell) = &edge.cell_id { attributes.push(format!("cellId:\"{}\"", escape(cell))); }
        if let Some(arrow) = edge.arrow.as_ref().filter(|value| !value.is_empty()) { attributes.push(format!("arrow:{arrow}")); }
        if let Some(color) = edge.color_hex.as_ref().filter(|value| !value.is_empty()) { attributes.push(format!("color:{color}")); }
        if edge.is_dashed { attributes.push("dashed:true".into()); }
        if let Some(style) = edge.style_raw.as_ref().filter(|value| !value.is_empty()) {
            attributes.push(format!("style:\"{}\"", escape(style)));
        }
        let label = if edge.label.is_empty() { String::new() } else { format!(" : \"{}\"", escape(&edge.label)) };
        lines.push(format!("{}edge {} -> {}{label}{}", "  ".repeat(depth), edge.source_id, edge.target_id, attrs::suffix(&attributes.join(", "))));
    }
}

fn diagram(document: &Document, lines: &mut Vec<String>) {
    let flat = model::flatten(&document.nodes);
    let pages = &document.pages;
    let show_pages = pages.len() > 1 || pages.first().is_some_and(|page| page.id != "page-1" || page.name != "Page-1");
    if show_pages {
        for page in pages {
            let token = if identifier(&page.id) == page.id { page.id.clone() } else { format!("\"{}\"", escape(&page.id)) };
            lines.push(format!("page {token} \"{}\" {{", escape(&page.name)));
            diagram_page(document, &flat, &page.id, 1, lines);
            lines.push("}".into());
        }
    } else {
        diagram_page(document, &flat, pages.first().map(|page| page.id.as_str()).unwrap_or("page-1"), 0, lines);
    }
}
