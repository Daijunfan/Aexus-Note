//! Pure note-binding inspection and projection edits shared by storage and UI.
mod edit;
mod inspect;

pub(super) use inspect::countable;
pub(crate) use inspect::plain_label;

use super::{decode::{self, Page}, dom::{self, Element, Node}};
use serde_json::Value;

pub(crate) fn execute(operation: &str, payload: &Value) -> Result<Value, String> {
    let xml = required(payload, "xml")?;
    match operation {
        "canvas.xml.inspect" => inspect::inspect(xml),
        "canvas.xml.redact" => edit::redact(xml, payload),
        "canvas.xml.bind" => edit::bind(xml, payload),
        _ => Err(format!("Unknown XML projection operation: {operation}")),
    }
}

fn required<'a>(payload: &'a Value, name: &str) -> Result<&'a str, String> {
    payload.get(name).and_then(Value::as_str).ok_or_else(|| format!("XML operation requires '{name}'"))
}

fn attr<'a>(element: &'a Element, key: &str) -> Option<&'a str> {
    element.attrs.iter().find(|(name, _)| name.eq_ignore_ascii_case(key)).map(|(_, value)| value.as_str())
}

fn canonical_note_id(raw: &str) -> Option<String> {
    uuid::Uuid::parse_str(raw.trim()).ok().map(|id| id.to_string().to_uppercase())
}

fn replace_model(page: &Page, model: Element) -> Element {
    if page.element.name == "mxGraphModel" {
        return model;
    }
    let mut updated = page.element.clone();
    let mut inserted = false;
    let mut children = Vec::new();
    for child in &page.element.children {
        if child.element().is_some_and(|element| element.name == "mxGraphModel") && !inserted {
            children.push(Node::Element(model.clone()));
            inserted = true;
        } else if page.element.child("mxGraphModel").is_none() && matches!(child, Node::Text { .. }) {
            // A changed compressed page must not retain its old private payload.
        } else {
            children.push(child.clone());
        }
    }
    if !inserted {
        children.push(Node::Element(model));
    }
    updated.set_children(children);
    updated
}

fn transform_pages(
    xml: &str,
    mut transform: impl FnMut(&Page) -> Result<Option<Element>, String>,
) -> Result<(String, bool), String> {
    let mut document = dom::parse(xml)?;
    let mut root = document.root()?.clone();
    let pages = decode::pages(&root)?;
    if root.name == "mxGraphModel" {
        let page = pages.first().ok_or("Drawio graph has no page")?;
        if let Some(replacement) = transform(page)?.filter(|replacement| replacement.xml() != root.xml()) {
            document.replace_root(replacement);
            return Ok((document.xml(), true));
        }
        return Ok((xml.to_owned(), false));
    }
    let mut changed = false;
    let mut ordinal = 0;
    let mut children = Vec::new();
    for child in &root.children {
        if child.element().is_some_and(|element| element.name == "diagram") {
            let page = pages.get(ordinal).ok_or("Drawio page index is inconsistent")?;
            ordinal += 1;
            match transform(page)? {
                Some(replacement) if replacement.xml() != page.element.xml() => {
                    children.push(Node::Element(replacement));
                    changed = true;
                }
                _ => children.push(child.clone()),
            }
        } else {
            children.push(child.clone());
        }
    }
    if changed {
        root.set_children(children);
        document.replace_root(root);
        Ok((document.xml(), true))
    } else {
        Ok((xml.to_owned(), false))
    }
}

/// Resolve wrapper cells once while also visiting unusual nested XML containers.
fn collect_cells<'a>(element: &'a Element, output: &mut Vec<(&'a Element, &'a Element)>) {
    if element.name == "mxCell" {
        output.push((element, element));
        return;
    }
    let wrapper_cell = if matches!(element.name.as_str(), "root" | "mxGraphModel" | "mxfile" | "diagram") {
        None
    } else {
        element.child("mxCell")
    };
    if let Some(cell) = wrapper_cell {
        output.push((element, cell));
        for child in element.children.iter().filter_map(Node::element).filter(|child| child.name != "mxCell") {
            collect_cells(child, output);
        }
    } else {
        for child in element.children.iter().filter_map(Node::element) {
            collect_cells(child, output);
        }
    }
}
