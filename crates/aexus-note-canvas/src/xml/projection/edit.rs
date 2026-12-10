use super::{attr, canonical_note_id, replace_model, required, transform_pages};
use super::super::dom::{self, Element, Node};
use serde_json::{json, Value};
use std::collections::BTreeSet;

const LOCKED_LABEL: &str = "<b>Locked Note</b>";

fn structural(element: &Element) -> bool {
    matches!(element.name.as_str(), "root" | "mxGraphModel" | "mxfile" | "diagram")
}

fn remove_attributes(element: &mut Element, predicate: impl Fn(&str) -> bool) -> bool {
    let names: Vec<_> = element.attrs.iter().filter(|(name, _)| predicate(name)).map(|(name, _)| name.clone()).collect();
    let changed = !names.is_empty();
    for name in names {
        element.remove_attr(&name);
    }
    changed
}

fn binding_attribute(name: &str) -> bool {
    ["aexusNoteId", "aexusNoteTitle", "aexusLinkedNoteTitle", "data-aexus-note-title"]
        .iter().any(|key| name.eq_ignore_ascii_case(key))
}

fn private_attribute(name: &str, remove_bindings: bool) -> bool {
    if name.eq_ignore_ascii_case("aexusNoteId") {
        return remove_bindings;
    }
    let name = name.to_ascii_lowercase();
    name.starts_with("aexus") || name.starts_with("data-aexus")
        || matches!(name.as_str(),
            "title" | "tooltip" | "description" | "body" | "content" | "html" | "plaintext"
            | "text" | "alt" | "tags" | "tag" | "latex" | "math" | "formula" | "snippet"
            | "summary" | "url" | "href" | "link")
}

fn set_locked_label(element: &mut Element, key: &str, required: bool) -> bool {
    let names: Vec<_> = element.attrs.iter().filter(|(name, _)| name.eq_ignore_ascii_case(key))
        .map(|(name, _)| name.clone()).collect();
    if names.is_empty() {
        if required {
            element.set_attr(key, LOCKED_LABEL);
            return true;
        }
        return false;
    }
    let mut changed = false;
    for name in names {
        if element.attr(&name) != Some(LOCKED_LABEL) {
            element.set_attr(&name, LOCKED_LABEL);
            changed = true;
        }
    }
    changed
}

fn redact_element(element: &mut Element, note_ids: &BTreeSet<String>, inherited: bool, remove_bindings: bool) -> bool {
    let own_note = attr(element, "aexusNoteId").and_then(canonical_note_id);
    let inner_note = if structural(element) { None } else {
        element.child("mxCell").and_then(|cell| attr(cell, "aexusNoteId")).and_then(canonical_note_id)
    };
    let matching = own_note.iter().chain(inner_note.iter()).any(|id| note_ids.contains(id));
    let sensitive = inherited || matching;
    let mut changed = false;
    if sensitive {
        let wrapper = element.name != "mxCell" && element.child("mxCell").is_some() && !structural(element);
        let bound_cell = element.name == "mxCell" && own_note.is_some();
        changed |= set_locked_label(element, "label", wrapper);
        changed |= set_locked_label(element, "value", bound_cell);
        changed |= remove_attributes(element, |name| private_attribute(name, remove_bindings));
    }
    let mut children = Vec::new();
    let mut children_changed = false;
    for child in &element.children {
        match child {
            Node::Element(child) => {
                let mut updated = child.clone();
                let child_changed = redact_element(&mut updated, note_ids, sensitive, remove_bindings);
                children_changed |= child_changed;
                children.push(Node::Element(updated));
            }
            Node::Text { value, .. } if sensitive && !value.trim().is_empty() => {
                children_changed = true;
            }
            Node::Raw(_) if sensitive => {
                children_changed = true;
            }
            _ => children.push(child.clone()),
        }
    }
    if children_changed {
        element.set_children(children);
        changed = true;
    }
    changed
}

pub(super) fn redact(xml: &str, payload: &Value) -> Result<Value, String> {
    let raw_ids = payload.get("noteIds").and_then(Value::as_array).ok_or("XML redaction requires a noteIds array")?;
    let note_ids: BTreeSet<_> = raw_ids.iter().map(|value| {
        value.as_str().and_then(canonical_note_id).ok_or_else(|| "XML redaction requires valid note UUIDs".to_owned())
    }).collect::<Result<_, _>>()?;
    if note_ids.is_empty() {
        return Ok(json!({"xml":xml,"changed":false}));
    }
    let remove_bindings = payload.get("removeBindings").and_then(Value::as_bool).unwrap_or(false);
    let (xml, changed) = transform_pages(xml, |page| {
        if page.element.name != "mxGraphModel" && page.element.child("mxGraphModel").is_none()
            && page.element.text().trim().is_empty()
        {
            return Ok(None);
        }
        let mut model = dom::graph_model(&page.element)?;
        if redact_element(&mut model, &note_ids, false, remove_bindings) {
            Ok(Some(replace_model(page, model)))
        } else {
            Ok(None)
        }
    })?;
    Ok(json!({"xml":xml,"changed":changed}))
}

fn replace_cell(wrapper: &mut Element, replacement: Element) {
    let mut inserted = false;
    let children = wrapper.children.iter().map(|child| {
        if !inserted && child.element().is_some_and(|element| element.name == "mxCell") {
            inserted = true;
            Node::Element(replacement.clone())
        } else {
            child.clone()
        }
    }).collect();
    wrapper.set_children(children);
}

fn bind_element(element: &mut Element, cell_id: &str, note_id: Option<&str>, note_title: Option<&str>) -> Option<bool> {
    let selected = if structural(element) { None } else {
        dom::cell(element).filter(|(cell, id)| *id == cell_id && cell.attr("vertex") == Some("1"))
    };
    if let Some((cell, _)) = selected {
        let before = element.xml();
        let mut cell = cell.clone();
        remove_attributes(&mut cell, binding_attribute);
        if let Some(note_id) = note_id {
            let mut wrapper = if element.name == "mxCell" {
                let mut wrapper = Element::new("UserObject");
                wrapper.set_attr("id", cell_id);
                wrapper.set_attr("label", cell.attr("value").unwrap_or(""));
                cell.remove_attr("id");
                cell.remove_attr("value");
                wrapper.set_children(vec![Node::Element(cell.clone())]);
                wrapper
            } else {
                element.clone()
            };
            remove_attributes(&mut wrapper, binding_attribute);
            wrapper.set_attr("aexusNoteId", note_id);
            if let Some(title) = note_title.filter(|title| !title.is_empty()) {
                wrapper.set_attr("aexusNoteTitle", title);
            }
            replace_cell(&mut wrapper, cell);
            *element = wrapper;
        } else if element.name == "mxCell" {
            *element = cell;
        } else {
            let mut wrapper = element.clone();
            remove_attributes(&mut wrapper, binding_attribute);
            replace_cell(&mut wrapper, cell);
            *element = wrapper;
        }
        return Some(element.xml() != before);
    }
    for index in 0..element.children.len() {
        let Some(child) = element.children[index].element() else { continue };
        let mut updated = child.clone();
        if let Some(changed) = bind_element(&mut updated, cell_id, note_id, note_title) {
            if changed {
                let mut children = element.children.clone();
                children[index] = Node::Element(updated);
                element.set_children(children);
            }
            return Some(changed);
        }
    }
    None
}

pub(super) fn bind(xml: &str, payload: &Value) -> Result<Value, String> {
    let page_id = required(payload, "pageId")?;
    let cell_id = required(payload, "cellId")?;
    let note_id = match payload.get("noteId") {
        None | Some(Value::Null) => None,
        Some(Value::String(id)) => Some(canonical_note_id(id).ok_or("XML note binding requires a valid note UUID")?),
        Some(_) => return Err("XML noteId must be a string or null".to_owned()),
    };
    let title = match payload.get("noteTitle") {
        None | Some(Value::Null) => None,
        Some(Value::String(title)) => Some(title.as_str()),
        Some(_) => return Err("XML noteTitle must be a string".to_owned()),
    };
    let mut found = false;
    let (xml, _) = transform_pages(xml, |page| {
        if page.id != page_id {
            return Ok(None);
        }
        let mut model = dom::graph_model(&page.element)?;
        match bind_element(&mut model, cell_id, note_id.as_deref(), title) {
            Some(changed) => {
                found = true;
                Ok(changed.then(|| replace_model(page, model)))
            }
            None => Ok(None),
        }
    })?;
    if !found {
        return Err(format!("Aexus Pad shape not found on page {page_id}: {cell_id}"));
    }
    Ok(json!({"xml":xml}))
}
