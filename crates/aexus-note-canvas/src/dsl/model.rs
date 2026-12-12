use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub relative: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub offset_x: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub offset_y: Option<f64>,
}

impl Default for Rect {
    fn default() -> Self {
        Self { x: 0.0, y: 0.0, width: 180.0, height: 64.0, relative: None, offset_x: None, offset_y: None }
    }
}

impl Rect {
    pub fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x: if x.is_finite() { x } else { 0.0 },
            y: if y.is_finite() { y } else { 0.0 },
            width: if width.is_finite() && width > 0.0 { width } else { 180.0 },
            height: if height.is_finite() && height > 0.0 { height } else { 64.0 },
            ..Self::default()
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Schedule {
    #[serde(rename = "startDateISO", skip_serializing_if = "Option::is_none")]
    pub start_date_iso: Option<String>,
    #[serde(rename = "endDateISO", skip_serializing_if = "Option::is_none")]
    pub end_date_iso: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub progress: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub assignee: Option<String>,
    pub is_milestone: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Node {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cell_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub parent_id: Option<String>,
    pub title: String,
    pub note_text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub quote_text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_page_index: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub shape: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fill_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stroke_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub font_color_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub marker: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sticker_raw: Option<String>,
    pub labels: Vec<String>,
    #[serde(rename = "hyperlinkURL", skip_serializing_if = "Option::is_none")]
    pub hyperlink_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub equation_latex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub callout_text: Option<String>,
    pub is_collapsed: bool,
    pub is_floating: bool,
    pub preferred_side: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub schedule: Option<Schedule>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub frame: Option<Rect>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub style_raw: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_note_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_note_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_study_document_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_study_excerpt_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_block_page_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_id: Option<String>,
    pub children: Vec<Node>,
}

impl Default for Node {
    fn default() -> Self {
        Self {
            id: String::new(), cell_id: None, parent_id: None, title: String::new(),
            note_text: String::new(), quote_text: None, source_page_index: None,
            shape: None, color_hex: None, fill_hex: None, stroke_hex: None,
            font_color_hex: None, marker: None, sticker_raw: None, labels: Vec::new(),
            hyperlink_url: None, equation_latex: None, callout_text: None,
            is_collapsed: false, is_floating: false, preferred_side: "auto".into(),
            schedule: None, frame: None, style_raw: None, linked_note_id: None,
            linked_note_title: None, linked_study_document_id: None,
            linked_study_excerpt_id: None, linked_block_page_id: None,
            page_id: None, children: Vec::new(),
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Group {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cell_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub parent_group_id: Option<String>,
    pub label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_note_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_note_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub frame: Option<Rect>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fill_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stroke_hex: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub style_raw: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_id: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Edge {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cell_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub parent_id: Option<String>,
    pub source_id: String,
    pub target_id: String,
    pub label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color_hex: Option<String>,
    pub is_dashed: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub arrow: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bend_x: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bend_y: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub style_raw: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_id: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Boundary {
    pub id: String,
    pub root_node_id: String,
    pub node_ids: Vec<String>,
    pub title: String,
    pub color_hex: String,
    pub is_dashed: bool,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Summary {
    pub id: String,
    pub parent_node_id: String,
    pub target_node_ids: Vec<String>,
    pub title: String,
    pub color_hex: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Page {
    pub id: String,
    pub name: String,
    pub index: usize,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct Document {
    pub version: u32,
    pub kind: String,
    pub title: String,
    pub direction: String,
    pub structure: String,
    pub theme_id: String,
    pub line_style_raw: String,
    pub branch_color_mode_raw: String,
    pub numbering_style_raw: String,
    pub nodes: Vec<Node>,
    pub groups: Vec<Group>,
    pub edges: Vec<Edge>,
    pub boundaries: Vec<Boundary>,
    pub summaries: Vec<Summary>,
    pub pages: Vec<Page>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_note_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub linked_study_doc_id: Option<String>,
}

impl Default for Document {
    fn default() -> Self {
        Self {
            version: 1, kind: "diagram".into(), title: "Untitled Canvas".into(),
            direction: "LR".into(), structure: "mindMap".into(), theme_id: "classicPaper".into(),
            line_style_raw: "tapered".into(), branch_color_mode_raw: "rainbow".into(),
            numbering_style_raw: "none".into(), nodes: Vec::new(), groups: Vec::new(),
            edges: Vec::new(), boundaries: Vec::new(), summaries: Vec::new(),
            pages: vec![Page { id: "page-1".into(), name: "Page-1".into(), index: 0 }],
            linked_note_id: None, linked_study_doc_id: None,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub(super) struct Diagnostic {
    pub line: usize,
    pub column: usize,
    pub severity: String,
    pub message: String,
}

impl Diagnostic {
    pub fn new(line: usize, column: usize, message: impl Into<String>) -> Self {
        Self { line: line.max(1), column: column.max(1), severity: "error".into(), message: message.into() }
    }
}

pub(super) fn flatten(nodes: &[Node]) -> Vec<Node> {
    let mut result = Vec::new();
    let mut seen = HashSet::new();
    let mut pending: Vec<&Node> = nodes.iter().rev().collect();
    while let Some(node) = pending.pop() {
        if seen.insert(node.id.clone()) {
            let mut copy = node.clone();
            copy.children.clear();
            result.push(copy);
        }
        pending.extend(node.children.iter().rev());
    }
    result
}

pub(super) fn build_tree(nodes: &[Node]) -> Vec<Node> {
    let mut children: HashMap<&str, Vec<&Node>> = HashMap::new();
    for node in nodes {
        if let Some(parent) = node.parent_id.as_deref() {
            children.entry(parent).or_default().push(node);
        }
    }
    fn attach(node: &Node, children: &HashMap<&str, Vec<&Node>>, ancestors: &mut HashSet<String>) -> Node {
        let mut copy = node.clone();
        copy.children.clear();
        if ancestors.insert(node.id.clone()) {
            if let Some(branch) = children.get(node.id.as_str()) {
                copy.children = branch.iter().map(|child| attach(child, children, ancestors)).collect();
            }
            ancestors.remove(&node.id);
        }
        copy
    }
    nodes.iter().filter(|node| node.parent_id.is_none())
        .map(|node| attach(node, &children, &mut HashSet::new())).collect()
}

pub(super) fn structure(raw: &str) -> String {
    match raw.trim().to_lowercase().as_str() {
        "mindmap" | "balanced" | "flowmindmap" | "org.xmind.ui.map.unbalanced" | "org.xmind.ui.map.clockwise" => "mindMap",
        "logic" | "logicchart" | "lefttoright" | "flowlefttoright" | "org.xmind.ui.logic.right" => "logicChart",
        "brace" | "bracemap" | "flowbracemap" | "org.xmind.ui.brace.right" => "braceMap",
        "org" | "orgchart" | "toptobottom" | "flowtoptobottom" | "org.xmind.ui.org-chart.down" => "orgChart",
        "tree" | "treechart" | "flowtreechart" | "org.xmind.ui.tree.right" => "treeChart",
        "timeline" | "flowtimeline" | "org.xmind.ui.timeline.horizontal" => "timeline",
        "fishbone" | "ishikawa" | "flowfishbone" | "org.xmind.ui.fishbone.leftheaded" => "fishbone",
        _ => "mindMap",
    }.into()
}

pub(super) fn decode(value: &serde_json::Value) -> Result<Document, String> {
    if !value.is_object() { return Err("Canvas document must be a JSON object.".into()); }
    let document: Document = serde_json::from_value(value.clone()).map_err(|error| error.to_string())?;
    if !matches!(document.kind.as_str(), "mindmap" | "diagram") {
        return Err(format!("Invalid canvas kind '{}'.", document.kind));
    }
    if !matches!(document.direction.as_str(), "LR" | "RL" | "TB" | "BT") {
        return Err(format!("Invalid canvas direction '{}'.", document.direction));
    }
    let diagnostics = super::validation::check(&document);
    if !diagnostics.is_empty() {
        return Err(serde_json::to_string(&diagnostics).unwrap_or_else(|error| error.to_string()));
    }
    Ok(document)
}
