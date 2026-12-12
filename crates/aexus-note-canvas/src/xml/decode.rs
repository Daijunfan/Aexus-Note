use super::{dom::{self, Element, Node}, style};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use uuid::Uuid;

#[derive(Clone)]
pub(super) struct Page {
    pub id: String,
    pub name: String,
    pub element: Element,
}

pub(super) fn pages(root: &Element) -> Result<Vec<Page>, String> {
    if root.name == "mxGraphModel" {
        return Ok(vec![Page { id: "page-1".to_owned(), name: "Page-1".to_owned(), element: root.clone() }]);
    }
    if !root.name.eq_ignore_ascii_case("mxfile") {
        return Err(format!("Invalid Aexus Pad XML root '<{}>': expected <mxfile> or <mxGraphModel>.", root.name));
    }
    let mut used = BTreeSet::new();
    let mut pages = Vec::new();
    for element in root.children.iter().filter_map(Node::element).filter(|element| element.name == "diagram") {
        let number = pages.len() + 1;
        let mut id = element.attr("id").filter(|id| !id.is_empty()).map(str::to_owned).unwrap_or_else(|| format!("page-{number}"));
        while !used.insert(id.clone()) { id.push_str(&format!("_{number}")); }
        pages.push(Page {
            id,
            name: element.attr("name").filter(|name| !name.is_empty()).map(str::to_owned).unwrap_or_else(|| format!("Page-{number}")),
            element: element.clone(),
        });
    }
    Ok(pages)
}

struct RawCell {
    page: String,
    id: String,
    parent: String,
    label: String,
    style: String,
    frame: Option<Value>,
    note_id: Option<String>,
    note_title: Option<String>,
    latex: Option<String>,
    source: Option<String>,
    target: Option<String>,
}

fn nonempty(value: Option<&str>) -> Option<String> {
    value.filter(|value| !value.trim().is_empty()).map(str::to_owned)
}

fn raw_cell(element: &Element, page: &str) -> Option<(bool, RawCell)> {
    let (cell, id) = dom::cell(element)?;
    if id.is_empty() || id == "0" || id == "1" { return None; }
    let vertex = cell.attr("vertex") == Some("1");
    if !vertex && cell.attr("edge") != Some("1") { return None; }
    let attr = |key| element.attr(key).or_else(|| cell.attr(key));
    let frame = cell.child("mxGeometry").filter(|_| vertex).map(|geometry| {
        let number = |key, fallback: f64| geometry.attr(key).and_then(|value| value.parse::<f64>().ok()).filter(|number| number.is_finite()).unwrap_or(fallback);
        let mut frame = json!({"x":number("x",0.0),"y":number("y",0.0),"width":number("width",180.0),"height":number("height",64.0)});
        if geometry.attr("relative") == Some("1") {
            frame["relative"] = json!(true);
            frame["width"] = json!(number("width",0.0));
            frame["height"] = json!(number("height",0.0));
            if let Some(offset) = geometry.child("mxPoint").filter(|point| point.attr("as") == Some("offset")) {
                for (key, field) in [("x","offsetX"),("y","offsetY")] {
                    optional(&mut frame,field,offset.attr(key).and_then(|s| s.parse::<f64>().ok()));
                }
            }
        }
        frame
    });
    Some((vertex, RawCell {
        page: page.to_owned(), id: id.to_owned(), parent: cell.attr("parent").unwrap_or("1").to_owned(),
        label: element.attr("label").or_else(|| cell.attr("value")).unwrap_or("").to_owned(),
        style: cell.attr("style").unwrap_or("").to_owned(), frame,
        note_id: attr("aexusNoteId").and_then(|id| Uuid::parse_str(id.trim()).ok()).map(|id| id.to_string().to_uppercase()),
        note_title: nonempty(attr("aexusNoteTitle").or_else(|| attr("aexusLinkedNoteTitle")).or_else(|| attr("data-aexus-note-title"))),
        latex: nonempty(attr("aexusLatex")),
        source: nonempty(cell.attr("source")), target: nonempty(cell.attr("target")),
    }))
}

fn optional(target: &mut Value, key: &str, value: Option<impl Into<Value>>) {
    if let Some(value) = value { target[key] = value.into(); }
}

pub(crate) fn decode(xml: &str, bindings: &[Value]) -> Result<Value, String> {
    let file = dom::parse(xml)?;
    let pages = pages(file.root()?)?;
    let mut vertices = Vec::new();
    let mut edges = Vec::new();
    for page in &pages {
        if page.element.child("mxGraphModel").is_none() && page.element.name != "mxGraphModel" && page.element.text().trim().is_empty() {
            continue;
        }
        let model = dom::graph_model(&page.element)?;
        let Some(root) = model.child("root") else { continue; };
        let mut seen = BTreeSet::new();
        for element in root.children.iter().filter_map(Node::element) {
            if let Some((vertex, cell)) = raw_cell(element, &page.id) {
                if !seen.insert(cell.id.clone()) { return Err(format!("Duplicate Aexus Pad cell ID '{}' on page '{}'.", cell.id, page.id)); }
                if vertex { vertices.push(cell); } else { edges.push(cell); }
            }
        }
    }
    let mut used = BTreeSet::new();
    let mut ids = BTreeMap::new();
    let mut resolved = Vec::new();
    for vertex in &vertices {
        let base = style::identifier(&vertex.id);
        let mut candidate = base.clone();
        if !used.insert(candidate.clone()) {
            candidate = format!("{base}_{}", style::identifier(&vertex.page));
            let mut counter = 2;
            while !used.insert(candidate.clone()) { candidate = format!("{base}_{counter}"); counter += 1; }
        }
        ids.insert((vertex.page.clone(), vertex.id.clone()), candidate.clone());
        resolved.push(candidate);
    }
    let bindings: BTreeMap<_, _> = bindings.iter().filter_map(|binding| Some((
        (binding.get("pageId")?.as_str()?.to_owned(), binding.get("cellId")?.as_str()?.to_owned()),
        binding.get("noteId")?.as_str()?.to_owned(),
    ))).collect();
    let mut nodes = Vec::new();
    let mut groups = Vec::new();
    for (vertex, id) in vertices.iter().zip(resolved) {
        // Drawio layers and edge parents are not DSL groups. Their raw parent
        // attributes survive incremental XML merges without a dangling DSL ID.
        let parent = ids.get(&(vertex.page.clone(), vertex.parent.clone())).cloned();
        let title = style::label(&vertex.label, true);
        // A regular shape may own children without losing its style, equation or note.
        let group = vertex.style.split(';').any(|token| matches!(token, "swimlane" | "group" | "shape=swimlane" | "shape=group"));
        let mut value = json!({"id":id,"pageId":vertex.page});
        optional(&mut value,"frame",vertex.frame.clone());
        optional(&mut value,"fillHex",style::value("fillColor",&vertex.style));
        optional(&mut value,"strokeHex",style::value("strokeColor",&vertex.style));
        optional(&mut value,"styleRaw",(!vertex.style.is_empty()).then_some(vertex.style.as_str()));
        optional(&mut value,"cellId",(id != vertex.id).then_some(vertex.id.as_str()));
        let note = vertex.note_id.clone().or_else(|| bindings.get(&(vertex.page.clone(),vertex.id.clone())).cloned());
        optional(&mut value,"linkedNoteTitle",vertex.note_title.clone().or_else(|| note.as_ref().map(|_| title.clone())));
        optional(&mut value,"linkedNoteId",note);
        if group {
            value["label"] = json!(title);
            optional(&mut value,"parentGroupId",parent);
            groups.push(value);
        } else {
            value["title"] = json!(title);
            value["noteText"] = json!("");
            value["labels"] = json!([]);
            value["children"] = json!([]);
            value["isCollapsed"] = json!(false);
            value["isFloating"] = json!(false);
            value["preferredSide"] = json!("auto");
            optional(&mut value,"parentId",parent);
            optional(&mut value,"shape",style::shape(&vertex.style));
            optional(&mut value,"fontColorHex",style::value("fontColor",&vertex.style));
            optional(&mut value,"equationLatex",vertex.latex.clone().or_else(|| style::latex(&vertex.label)));
            nodes.push(value);
        }
    }
    let mut edge_ids = BTreeSet::new();
    let mut output_edges = Vec::new();
    for (index, edge) in edges.iter().enumerate() {
        let Some(source) = edge.source.as_ref().and_then(|id| ids.get(&(edge.page.clone(),id.clone()))) else { continue; };
        let Some(target) = edge.target.as_ref().and_then(|id| ids.get(&(edge.page.clone(),id.clone()))) else { continue; };
        let mut id = style::identifier(&edge.id);
        if !edge_ids.insert(id.clone()) {
            id = format!("e{}",index+1);
            while !edge_ids.insert(id.clone()) { id.push_str("_1"); }
        }
        let mut value = json!({"id":id,"sourceId":source,"targetId":target,"label":style::label(&edge.label,false),"isDashed":style::value("dashed",&edge.style)==Some("1"),"pageId":edge.page});
        optional(&mut value,"parentId",ids.get(&(edge.page.clone(),edge.parent.clone())).cloned());
        optional(&mut value,"colorHex",style::value("strokeColor",&edge.style));
        optional(&mut value,"arrow",style::value("endArrow",&edge.style));
        optional(&mut value,"styleRaw",(!edge.style.is_empty()).then_some(edge.style.as_str()));
        optional(&mut value,"cellId",(id!=edge.id).then_some(edge.id.as_str()));
        output_edges.push(value);
    }
    let page_values: Vec<_> = pages.iter().enumerate().map(|(index,page)| json!({"id":page.id,"name":page.name,"index":index})).collect();
    Ok(json!({
        "version":1,"kind":"diagram","title":pages.first().map(|page|page.name.as_str()).unwrap_or("Untitled Diagram"),
        "direction":"LR","structure":"mindMap","themeId":"classicPaper","lineStyleRaw":"tapered","branchColorModeRaw":"rainbow","numberingStyleRaw":"none",
        "nodes":nodes,"groups":groups,"edges":output_edges,"boundaries":[],"summaries":[],
        "pages":if page_values.is_empty(){vec![json!({"id":"page-1","name":"Page-1","index":0})]}else{page_values}
    }))
}
