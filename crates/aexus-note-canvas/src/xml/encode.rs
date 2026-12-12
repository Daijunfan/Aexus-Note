use super::{dom::{Element, Node, escape_text}, style};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

fn text<'a>(value: &'a Value, key: &str, fallback: &'a str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or(fallback)
}

// Swift emits literal attribute whitespace; XML readers normalize CRLF, CR, LF and TAB.
// Apply that semantic rule only to generated attributes, never to the preserving DOM.
fn generated_attribute(value: &str) -> String {
    value.replace("\r\n", "\n").chars().map(|character| match character {
        '\r' | '\n' | '\t' => ' ',
        _ => character,
    }).collect()
}

pub(super) fn element(name: &str, attrs: &[(&str, String)], children: Vec<Node>) -> Element {
    let mut element = Element::new(name);
    for (key, value) in attrs { element.set_attr(key, &generated_attribute(value)); }
    element.set_children(children);
    element
}

fn geometry(value: Option<&Value>, defaults: [f64; 4], nested: bool) -> Element {
    let relative = value.is_some_and(|frame| frame["relative"] == true);
    let keys = ["x", "y", "width", "height"];
    let mut attrs: Vec<(&str, String)> = keys.iter().zip(defaults).map(|(&key, fallback)| {
        let number = value.and_then(|value| value.get(key)).and_then(Value::as_f64).filter(|number| number.is_finite()).unwrap_or(fallback);
        let number = if !relative && matches!(key, "width" | "height") && number <= 0.0 { fallback } else { number };
        let rounded = if relative || nested { number } else { number.round() };
        (key, if rounded == 0.0 { "0".to_owned() } else { rounded.to_string() })
    }).collect();
    attrs.push(("as", "geometry".to_owned()));
    let mut children = Vec::new();
    if let Some(frame) = value.filter(|_| relative) {
        attrs.push(("relative", "1".to_owned()));
        let mut offset = Vec::new();
        for (key, field) in [("x","offsetX"),("y","offsetY")] {
            if let Some(number) = frame[field].as_f64() { offset.push((key,number.to_string())); }
        }
        if !offset.is_empty() {
            offset.push(("as", "offset".to_owned()));
            children.push(Node::Element(element("mxPoint",&offset,Vec::new())));
        }
    }
    element("mxGeometry", &attrs, children)
}

pub(crate) fn flattened_nodes(document: &Value) -> Vec<Value> {
    fn visit(nodes: &[Value], seen: &mut BTreeSet<String>, out: &mut Vec<Value>) {
        for node in nodes {
            let id = text(node, "id", "");
            if !seen.insert(id.to_owned()) { continue; }
            out.push(node.clone());
            if let Some(children) = node.get("children").and_then(Value::as_array) { visit(children, seen, out); }
        }
    }
    let mut output = Vec::new();
    visit(document.get("nodes").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]), &mut BTreeSet::new(), &mut output);
    output
}

fn append_cell(cells: &mut Vec<Node>, used: &mut BTreeSet<String>, cell: Element) -> Result<(), String> {
    let id = super::dom::cell(&cell).map(|(_, id)| id).ok_or_else(|| "Generated cell is missing an id.".to_owned())?;
    if id.is_empty() || id == "0" || id == "1" || !used.insert(id.to_owned()) {
        return Err(format!("Duplicate or reserved Drawio cell ID '{id}'."));
    }
    cells.push(Node::Element(cell));
    Ok(())
}

pub(crate) fn encode(document: &Value) -> Result<String, String> {
    let diagram = if text(document, "kind", "diagram") == "diagram" { document.clone() } else { crate::dsl::convert(document, "diagram")? };
    // Relative ports do not turn a shape into a card container.
    let mut parents = BTreeMap::new();
    for (field,key) in [("nodes","parentId"),("groups","parentGroupId")] {
        for child in diagram[field].as_array().into_iter().flatten() {
            if child["frame"]["relative"] == true { continue; }
            if let Some(parent) = child[key].as_str() {
                *parents.entry(parent).or_insert(false) |= !child["frame"].is_object();
            }
        }
    }
    let document = crate::diagram_layout::resolve(&diagram)?;
    let pages = document.get("pages").and_then(Value::as_array).cloned().filter(|pages| !pages.is_empty()).unwrap_or_else(|| vec![json!({"id":"page-1","name":text(&document,"title","Untitled Canvas"),"index":0})]);
    let first_page = text(&pages[0], "id", "page-1");
    let empty = Vec::new();
    let all_edges = document.get("edges").and_then(Value::as_array).unwrap_or(&empty);
    let mut page_ids = BTreeSet::new();
    let mut diagrams = Vec::new();
    for page in &pages {
        let page_id = text(page, "id", "page-1");
        if !page_ids.insert(page_id.to_owned()) { return Err(format!("Duplicate Drawio page ID '{page_id}'.")); }
        let vertices = crate::diagram_layout::vertices(&document, page_id, first_page);
        let vertex_ids: BTreeMap<_, _> = vertices.iter().map(|item| (item.id,text(item.raw,"cellId",item.id))).collect();
        let parent_id = |parent: Option<&str>| parent.and_then(|id| vertex_ids.get(id).copied()).unwrap_or("1").to_owned();
        let edges = all_edges.iter().filter(|edge| text(edge, "pageId", first_page) == page_id);
        let mut cells = vec![
            Node::Element(element("mxCell",&[("id","0".to_owned())],Vec::new())),
            Node::Element(element("mxCell",&[("id","1".to_owned()),("parent","0".to_owned())],Vec::new())),
        ];
        let mut used = BTreeSet::new();
        for item in vertices {
            let node = item.raw;
            let id = text(node, "cellId", item.id).to_owned();
            let (label, style, defaults) = if item.group {
                let style = node.get("styleRaw").and_then(Value::as_str).map(str::to_owned).unwrap_or_else(|| format!("swimlane;whiteSpace=wrap;html=1;rounded=1;arcSize=10;fillColor={};strokeColor={};fontStyle=1;startSize=28;",text(node,"fillHex","#F8FAFC"),text(node,"strokeHex","#64748B")));
                (escape_text(text(node,"label","")), style, [40.0,40.0,360.0,220.0])
            } else {
                let mut style = style::node_style(node);
                if parents.get(item.id).is_some_and(|auto| *auto || node["styleRaw"].is_null()) {
                    for (key,default) in [("container","1"),("verticalAlign","top")] {
                        if style::value(key,&style).is_none() {
                            if !style.ends_with(';') { style.push(';'); }
                            style.push_str(&format!("{key}={default};"));
                        }
                    }
                }
                (style::node_label(node), style, [80.0,80.0,180.0,64.0])
            };
            let mut attrs = vec![("style",style),("vertex","1".to_owned()),("parent",parent_id(item.parent))];
            let children = vec![Node::Element(geometry(node.get("frame"),defaults,item.parent.is_some()))];
            let cell = if let Some(note_id) = node.get("linkedNoteId").and_then(Value::as_str) {
                let note_id = uuid::Uuid::parse_str(note_id).map_err(|error|format!("Invalid linked note id: {error}"))?.to_string().to_uppercase();
                let mut wrapper = vec![("label",label),("aexusNoteId",note_id),("id",id)];
                if let Some(title) = node.get("linkedNoteTitle").and_then(Value::as_str).filter(|title|!title.is_empty() && *title!=text(node,if item.group {"label"} else {"title"},"")) {
                    wrapper.push(("aexusNoteTitle",title.to_owned()));
                }
                element("UserObject",&wrapper,vec![Node::Element(element("mxCell",&attrs,children))])
            } else {
                attrs.push(("id",id)); attrs.push(("value",label));
                element("mxCell",&attrs,children)
            };
            append_cell(&mut cells,&mut used,cell)?;
        }
        for edge in edges {
            let source_id = text(edge,"sourceId","");
            let target_id = text(edge,"targetId","");
            let source = vertex_ids.get(source_id).ok_or_else(||format!("Unknown edge source '{source_id}' on page '{page_id}'."))?;
            let target = vertex_ids.get(target_id).ok_or_else(||format!("Unknown edge target '{target_id}' on page '{page_id}'."))?;
            let cell = element("mxCell",&[
                ("id",text(edge,"cellId",text(edge,"id","")).to_owned()),("value",escape_text(text(edge,"label",""))),
                ("style",style::edge_style(edge)),("edge","1".to_owned()),("parent",parent_id(edge["parentId"].as_str())),("source",(*source).to_owned()),("target",(*target).to_owned()),
            ],vec![Node::Element(element("mxGeometry",&[("relative","1".to_owned()),("as","geometry".to_owned())],Vec::new()))]);
            append_cell(&mut cells,&mut used,cell)?;
        }
        let attrs: Vec<_> = [("dx","1420"),("dy","860"),("grid","1"),("gridSize","10"),("guides","1"),("tooltips","1"),("connect","1"),("arrows","1"),("fold","1"),("page","0"),("pageScale","1"),("pageWidth","1800"),("pageHeight","1100"),("math","1"),("shadow","0")].into_iter().map(|(key,value)|(key,value.to_owned())).collect();
        let model = element("mxGraphModel",&attrs,vec![Node::Element(element("root",&[],cells))]);
        diagrams.push(Node::Element(element("diagram",&[("id",page_id.to_owned()),("name",text(page,"name","Page-1").to_owned())],vec![Node::Element(model)])));
    }
    Ok(element("mxfile",&[("host","AexusNotes".to_owned()),("version","32.7.4".to_owned()),("type","device".to_owned())],diagrams).xml())
}
