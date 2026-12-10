use super::{outline::Node, Direction};
use serde_json::{json, Value};
use std::collections::HashMap;
use uuid::Uuid;

const EDGE_STYLE: &str = "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;";
const ROOT_STYLE: &str = "rounded=1;arcSize=16;whiteSpace=wrap;html=1;fillColor=#1E293B;strokeColor=#0F172A;fontColor=#FFFFFF;fontStyle=1;fontSize=15;fontFamily=PingFang SC;strokeWidth=2;";
const PALETTE: [(&str, &str, &str); 6] = [
    ("#EFF6FF", "#2563EB", "#1E3A8A"), ("#F5F3FF", "#7C3AED", "#4C1D95"),
    ("#ECFDF5", "#059669", "#064E3B"), ("#FFF7ED", "#EA580C", "#7C2D12"),
    ("#FDF2F8", "#DB2777", "#831843"), ("#F0FDFA", "#0D9488", "#134E4A"),
];

pub(super) struct Rendered {
    pub xml: String,
    pub bindings: Vec<Value>,
    pub edge_count: usize,
    pub node_count: usize,
}

struct Renderer<'a> {
    direction: Direction,
    root_note: Uuid,
    child_notes: &'a HashMap<Uuid, Uuid>,
    leaf_cursor: f64,
    nodes: Vec<String>,
    edges: Vec<String>,
    bindings: Vec<Value>,
}

// This compiler writes Swift's literal attribute text. The DOM writer has a
// different job: retaining numeric character references during XML round trips.
fn attribute(value: &str) -> String {
    crate::xml::escape_text(value).replace('"', "&quot;")
}

impl Renderer<'_> {
    fn place(&mut self, node: &Node, depth: usize) -> f64 {
        let horizontal = self.direction == Direction::LeftToRight;
        let sibling_step = if horizontal { 96.0 } else { 240.0 };
        let center = if node.children.is_empty() {
            let center = 80.0 + self.leaf_cursor * sibling_step;
            self.leaf_cursor += 1.0;
            center
        } else {
            let mut first = None;
            let mut last = 80.0;
            for child in &node.children {
                let center = self.place(child, depth + 1);
                first.get_or_insert(center);
                last = center;
                self.edge(node, child);
            }
            (first.unwrap_or(80.0) + last) * 0.5
        };
        let width = match depth { 0 => 230.0, 1 => 210.0, _ => 196.0 };
        let height = if node.is_math { 74.0 } else if depth == 0 { 78.0 } else { 62.0 };
        let x = if horizontal { 80.0 + depth as f64 * 300.0 } else { center - width * 0.5 };
        let y = if horizontal { center - height * 0.5 } else { 80.0 + depth as f64 * 160.0 };
        let style = if depth == 0 { ROOT_STYLE.to_owned() } else {
            let (fill, stroke, text) = PALETTE[depth % PALETTE.len()];
            let font_style = usize::from(depth == 1);
            format!("rounded=1;arcSize=12;whiteSpace=wrap;html=1;fillColor={fill};strokeColor={stroke};fontColor={text};fontStyle={font_style};fontSize=13;fontFamily=PingFang SC;strokeWidth=1.75;")
        };
        let bound = if depth == 0 { Some(self.root_note) }
            else { node.paragraph_id.and_then(|id| self.child_notes.get(&id).copied()) };
        let label = if node.is_math { node.label.clone() } else { crate::xml::escape_text(&node.label) };
        let geometry = format!("<mxGeometry x=\"{}\" y=\"{}\" width=\"{}\" height=\"{}\" as=\"geometry\" />",
            x.round() as i64, y.max(40.0).round() as i64, width.round() as i64, height.round() as i64);
        let cell_id = attribute(&node.id);
        let label = attribute(&label);
        let style = attribute(&style);
        let xml = if let Some(note_id) = bound {
            let note_id = note_id.to_string().to_uppercase();
            self.bindings.push(json!({ "cellId": node.id, "label": crate::xml::plain_label(&node.label), "noteId": note_id }));
            format!("        <UserObject label=\"{label}\" aexusNoteId=\"{note_id}\" id=\"{cell_id}\">\n          <mxCell style=\"{style}\" vertex=\"1\" parent=\"1\">\n            {geometry}\n          </mxCell>\n        </UserObject>")
        } else {
            format!("        <mxCell id=\"{cell_id}\" value=\"{label}\" style=\"{style}\" vertex=\"1\" parent=\"1\">\n          {geometry}\n        </mxCell>")
        };
        self.nodes.push(xml);
        center
    }

    fn edge(&mut self, parent: &Node, child: &Node) {
        let exit_entry = if self.direction == Direction::LeftToRight {
            "exitX=1;exitY=0.5;entryX=0;entryY=0.5;"
        } else { "exitX=0.5;exitY=1;entryX=0.5;entryY=0;" };
        let id = attribute(&format!("e_{}_{}", parent.id, child.id));
        let source = attribute(&parent.id);
        let target = attribute(&child.id);
        let style = attribute(&format!("{EDGE_STYLE}{exit_entry}"));
        self.edges.push(format!("        <mxCell id=\"{id}\" value=\"\" style=\"{style}\" edge=\"1\" parent=\"1\" source=\"{source}\" target=\"{target}\">\n          <mxGeometry relative=\"1\" as=\"geometry\" />\n        </mxCell>"));
    }
}

pub(super) fn render(root: &Node, note_id: Uuid, child_notes: &HashMap<Uuid, Uuid>, direction: Direction) -> Rendered {
    let mut renderer = Renderer {
        direction, root_note: note_id, child_notes, leaf_cursor: 0.0,
        nodes: Vec::new(), edges: Vec::new(), bindings: Vec::new(),
    };
    renderer.place(root, 0);
    let node_count = renderer.nodes.len();
    let edge_count = renderer.edges.len();
    let page_name = attribute(&root.label);
    let mut lines = vec!["        <mxCell id=\"0\" />".to_owned(), "        <mxCell id=\"1\" parent=\"0\" />".to_owned()];
    lines.extend(renderer.nodes);
    lines.extend(renderer.edges);
    let cells = lines.join("\n");
    let xml = format!("<mxfile host=\"AexusNotes\" version=\"32.7.4\" type=\"device\">\n  <diagram id=\"page-1\" name=\"{page_name}\">\n    <mxGraphModel dx=\"1420\" dy=\"860\" grid=\"1\" gridSize=\"10\" guides=\"1\" tooltips=\"1\" connect=\"1\" arrows=\"1\" fold=\"1\" page=\"0\" pageScale=\"1\" pageWidth=\"1800\" pageHeight=\"1100\" math=\"1\" shadow=\"0\">\n      <root>\n{cells}\n      </root>\n    </mxGraphModel>\n  </diagram>\n</mxfile>");
    Rendered { xml, bindings: renderer.bindings, edge_count, node_count }
}
