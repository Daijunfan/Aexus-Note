use super::model::{self, Boundary, Document, Edge, Group, Node, Page};
use super::syntax::identifier;
use serde_json::Value;
use std::collections::{HashMap, HashSet, VecDeque};

pub(super) fn convert(document: Document, target: &str) -> Result<Document, String> {
    if !matches!(target, "mindmap" | "diagram") {
        return Err(format!("Invalid canvas kind '{target}'. Expected mindmap or diagram."));
    }
    if document.kind == target { return Ok(document); }
    if target == "diagram" { diagram(document) } else { Ok(mindmap(document)) }
}

fn node_style(node: &Node) -> String {
    let shape = match node.shape.as_deref().unwrap_or("").to_lowercase().as_str() {
        "rect" | "rectangle" => "rounded=0;",
        "capsule" => "rounded=1;arcSize=50;",
        "ellipse" => "ellipse;",
        "diamond" => "rhombus;",
        "hexagon" => "shape=hexagon;perimeter=hexagonPerimeter2;",
        "cylinder" => "shape=cylinder3;boundedLbl=1;backgroundOutline=1;size=14;",
        "parallelogram" => "shape=parallelogram;perimeter=parallelogramPerimeter;",
        "cloud" => "ellipse;shape=cloud;",
        "actor" => "shape=umlActor;verticalLabelPosition=bottom;verticalAlign=top;",
        "text" => "text;strokeColor=none;fillColor=none;",
        "note" => "shape=note;size=15;",
        _ => "rounded=1;arcSize=14;",
    };
    format!("{shape}whiteSpace=wrap;html=1;fillColor={};strokeColor={};fontColor={};strokeWidth=2;fontSize=15;fontFamily=PingFang SC;spacing=8;",
        node.fill_hex.as_deref().unwrap_or("#EFF6FF"), node.stroke_hex.as_deref().unwrap_or("#2563EB"),
        node.font_color_hex.as_deref().unwrap_or("#0F172A"))
}

fn diagram(document: Document) -> Result<Document, String> {
    let terminals = match document.direction.as_str() {
        "RL" => "exitX=0;exitY=0.5;entryX=1;entryY=0.5;",
        "TB" => "exitX=0.5;exitY=1;entryX=0.5;entryY=0;",
        "BT" => "exitX=0.5;exitY=0;entryX=0.5;entryY=1;",
        _ => "exitX=1;exitY=0.5;entryX=0;entryY=0.5;",
    };
    let mut nodes = Vec::new();
    let mut edges = Vec::new();
    for mut node in model::flatten(&document.nodes) {
        let parent = node.parent_id.take();
        node.children.clear();
        node.frame = None;
        if node.shape.is_none() { node.shape = Some("roundedRect".into()); }
        if node.fill_hex.is_none() {
            if let Some(color) = &node.color_hex {
                node.fill_hex = Some("#F8FAFC".into());
                node.stroke_hex = Some(color.clone());
            }
        }
        if node.style_raw.is_none() { node.style_raw = Some(node_style(&node)); }
        node.page_id = Some("page-1".into());
        if let Some(parent) = parent {
            let color = node.stroke_hex.clone().or_else(|| node.color_hex.clone());
            let style = format!("edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor={};strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;{terminals}",
                color.as_deref().unwrap_or("#475569"));
            edges.push(Edge {
                id: format!("tree_e{}", edges.len() + 1), source_id: parent, target_id: node.id.clone(),
                color_hex: color, arrow: Some("block".into()), page_id: Some("page-1".into()),
                style_raw: Some(style), ..Edge::default()
            });
        }
        nodes.push(node);
    }
    let rank_edges: Vec<String> = edges.iter().map(|edge| edge.id.clone()).collect();
    edges.extend(document.edges.iter().cloned().map(|mut edge| { edge.page_id = Some("page-1".into()); edge }));
    let mut group_by_node = HashMap::new();
    let groups = document.boundaries.iter().map(|boundary| {
        let id = format!("grp_{}", boundary.id);
        for node in &boundary.node_ids { group_by_node.entry(node.clone()).or_insert_with(|| id.clone()); }
        Group {
            id, label: boundary.title.clone(), fill_hex: Some("#F8FAFC".into()),
            stroke_hex: Some(boundary.color_hex.clone()), page_id: Some("page-1".into()),
            ..Group::default()
        }
    }).collect();
    for node in &mut nodes {
        if let Some(group) = group_by_node.get(&node.id) { node.parent_id = Some(group.clone()); }
    }
    let output = Document {
        kind: "diagram".into(), title: document.title.clone(), direction: document.direction,
        structure: document.structure, theme_id: document.theme_id, nodes, groups, edges,
        pages: vec![Page { id: "page-1".into(), name: document.title, index: 0 }],
        linked_note_id: document.linked_note_id, linked_study_doc_id: document.linked_study_doc_id,
        ..Document::default()
    };
    let mut value = serde_json::to_value(output).map_err(|error| error.to_string())?;
    value["rankEdges"] = serde_json::to_value(rank_edges).map_err(|error| error.to_string())?;
    let mut laid_out = crate::diagram_layout::resolve(&value)?;
    if let Value::Object(object) = &mut laid_out { object.remove("rankEdges"); }
    model::decode(&laid_out)
}

fn traverse(
    start: &str, outgoing: &HashMap<String, Vec<&Edge>>, parents: &mut HashMap<String, String>,
    visited: &mut HashSet<String>, used: &mut HashSet<String>,
) {
    let mut pending = VecDeque::from([start.to_owned()]);
    while let Some(current) = pending.pop_front() {
        if let Some(edges) = outgoing.get(&current) {
            for edge in edges {
                if visited.insert(edge.target_id.clone()) {
                    parents.insert(edge.target_id.clone(), current.clone());
                    used.insert(edge.id.clone());
                    pending.push_back(edge.target_id.clone());
                }
            }
        }
    }
}

fn mindmap(document: Document) -> Document {
    let flat = model::flatten(&document.nodes);
    let Some(first) = flat.first() else {
        return Document {
            kind: "mindmap".into(), title: document.title.clone(),
            nodes: vec![Node { id: "root".into(), title: document.title, ..Node::default() }],
            ..Document::default()
        };
    };
    let node_ids: HashSet<&str> = flat.iter().map(|node| node.id.as_str()).collect();
    let mut indegree: HashMap<&str, usize> = flat.iter().map(|node| (node.id.as_str(), 0)).collect();
    let mut outgoing: HashMap<String, Vec<&Edge>> = HashMap::new();
    for edge in &document.edges {
        if !edge.is_dashed && node_ids.contains(edge.source_id.as_str()) && node_ids.contains(edge.target_id.as_str()) && edge.source_id != edge.target_id {
            outgoing.entry(edge.source_id.clone()).or_default().push(edge);
            *indegree.entry(&edge.target_id).or_default() += 1;
        }
    }
    let root = flat.iter().find(|node| indegree.get(node.id.as_str()).copied().unwrap_or(0) == 0).unwrap_or(first);
    let mut parents = HashMap::new();
    let mut used = HashSet::new();
    let mut visited = HashSet::from([root.id.clone()]);
    traverse(&root.id, &outgoing, &mut parents, &mut visited, &mut used);
    for node in &flat {
        if node.id != root.id && !parents.contains_key(&node.id) {
            parents.insert(node.id.clone(), root.id.clone());
            visited.insert(node.id.clone());
            traverse(&node.id, &outgoing, &mut parents, &mut visited, &mut used);
        }
    }
    let nodes: Vec<Node> = flat.iter().cloned().map(|mut node| {
        if node.title.is_empty() { node.title.clone_from(&node.id); }
        node.parent_id = if node.id == root.id { None } else { parents.get(&node.id).cloned() };
        node.frame = None;
        node.style_raw = None;
        node.page_id = None;
        node.cell_id = None;
        node.color_hex = node.stroke_hex.clone().or_else(|| node.color_hex.clone()).or_else(|| node.fill_hex.clone());
        node.children.clear();
        node
    }).collect();
    let edges = document.edges.iter().filter(|edge| {
        !used.contains(&edge.id) && node_ids.contains(edge.source_id.as_str())
            && node_ids.contains(edge.target_id.as_str()) && edge.source_id != edge.target_id
    }).cloned().map(|mut edge| {
        edge.is_dashed = true;
        edge.page_id = None;
        edge.parent_id = None;
        edge.cell_id = None;
        edge
    }).collect();
    let group_parents: HashMap<&str, Option<&str>> = document.groups.iter()
        .map(|group| (group.id.as_str(), group.parent_group_id.as_deref()))
        .chain(flat.iter().map(|node| (node.id.as_str(), node.parent_id.as_deref()))).collect();
    let mut boundary_ids = HashSet::new();
    let mut boundaries = Vec::new();
    for group in &document.groups {
        let members: Vec<String> = flat.iter().filter(|node| {
            let mut current = node.parent_id.as_deref();
            let mut seen = HashSet::new();
            while let Some(parent) = current {
                if !seen.insert(parent) { break; }
                if parent == group.id { return true; }
                current = group_parents.get(parent).copied().flatten();
            }
            false
        }).map(|node| node.id.clone()).collect();
        if let Some(root) = members.first() {
            let mut id = format!("b_{}", identifier(&group.id));
            while !boundary_ids.insert(id.clone()) { id.push_str("_1"); }
            boundaries.push(Boundary {
                id, root_node_id: root.clone(), node_ids: members, title: group.label.clone(),
                color_hex: group.stroke_hex.clone().or_else(|| group.fill_hex.clone()).unwrap_or_else(|| "#3B82F6".into()),
                is_dashed: true,
            });
        }
    }
    Document {
        kind: "mindmap".into(), title: document.title.clone(), direction: document.direction,
        structure: document.structure, theme_id: document.theme_id, nodes: model::build_tree(&nodes),
        edges, boundaries, pages: vec![Page { id: "page-1".into(), name: document.title, index: 0 }],
        linked_note_id: document.linked_note_id, linked_study_doc_id: document.linked_study_doc_id,
        ..Document::default()
    }
}
