use super::{decode::{self, Page}, dom::{self, Element, Node}, encode, style};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

fn replace_child(parent: &mut Element, name: &str, replacement: Element) {
    let mut children = std::mem::take(&mut parent.children);
    if let Some(child) = children.iter_mut().find(|child| child.element().is_some_and(|e| e.name == name)) {
        *child = Node::Element(replacement);
    } else {
        children.push(Node::Element(replacement));
    }
    parent.set_children(children);
}

fn patch_attributes(original: &mut Element, before: &Element, after: &Element) {
    let keys: BTreeSet<_> = before.attrs.iter().chain(&after.attrs).map(|(key, _)| key.as_str()).collect();
    for key in keys {
        if before.attr(key) != after.attr(key) {
            if let Some(value) = after.attr(key) { original.set_attr(key, value); }
            else { original.remove_attr(key); }
        }
    }
}

/// Three-way patching retains attributes and geometry children not represented by the DSL.
fn patch_element(original: &Element, before: &Element, after: &Element) -> Element {
    let mut output = original.clone();
    patch_attributes(&mut output, before, after);
    for previous in before.children.iter().filter_map(Node::element) {
        let desired = after.child(&previous.name);
        let existing = output.child(&previous.name).cloned();
        if let (Some(desired), Some(existing)) = (desired, existing) {
            if previous.xml() != desired.xml() {
                replace_child(&mut output, &previous.name, patch_element(&existing, previous, desired));
            }
        } else if desired.is_none() {
            let children = output.children.iter().filter(|child| child.element().is_none_or(|element| element.name != previous.name)).cloned().collect();
            output.set_children(children);
        } else if let Some(desired) = desired {
            let mut children = output.children.clone();
            children.push(Node::Element(desired.clone()));
            output.set_children(children);
        }
    }
    for desired in after.children.iter().filter_map(Node::element) {
        if before.child(&desired.name).is_none() {
            let mut children = output.children.clone();
            children.push(Node::Element(desired.clone()));
            output.set_children(children);
        }
    }
    output
}

fn clear_binding(element: &mut Element) {
    for key in ["aexusNoteId", "aexusNoteTitle", "aexusLinkedNoteTitle", "data-aexus-note-title"] {
        element.remove_attr(key);
    }
}

fn sync_latex(element: &mut Element, before: &str, after: &str) {
    // Explicit legacy metadata takes precedence over the rendered equation on decode.
    if before == after || element.attr("aexusLatex").is_none() { return; }
    let latex = super::style::latex(after);
    if super::style::latex(before) != latex {
        if let Some(value) = latex { element.set_attr("aexusLatex", &value); }
        else { element.remove_attr("aexusLatex"); }
    }
}

fn patch_cell(original: &Element, before: &Element, after: &Element) -> Element {
    if before.xml() == after.xml() { return original.clone(); }
    // Decode accepts bindings directly on mxCell and on custom wrappers. The
    // generated baseline always uses UserObject for links, so match inner cells
    // independently of the shape of the imported object.
    let Some((original_cell, _)) = dom::cell(original) else { return after.clone(); };
    let Some((before_cell, _)) = dom::cell(before) else { return after.clone(); };
    let Some((after_cell, id)) = dom::cell(after) else { return after.clone(); };
    let old = before.attr("label").or_else(|| before_cell.attr("value")).unwrap_or("");
    let new = after.attr("label").or_else(|| after_cell.attr("value")).unwrap_or("");
    let label = if old == new {
        original.attr("label").or_else(|| original_cell.attr("value")).unwrap_or(new)
    } else { new };
    let mut cell = patch_element(original_cell, before_cell, after_cell);
    sync_latex(&mut cell, old, new);
    let linked = before.name != "mxCell" || after.name != "mxCell";
    if linked { clear_binding(&mut cell); }
    if original.name == "mxCell" && after.name == "mxCell" {
        if before.name != "mxCell" || old != new {
            cell.set_attr("value", label);
            if cell.attr("label").is_some() { cell.set_attr("label", label); }
        }
        return cell;
    }
    let mut wrapper = if original.name == "mxCell" { Element::new(&after.name) } else { original.clone() };
    sync_latex(&mut wrapper, old, new);
    if linked {
        clear_binding(&mut wrapper);
        for key in ["aexusNoteId", "aexusNoteTitle"] {
            if let Some(value) = after.attr(key) { wrapper.set_attr(key, value); }
        }
    }
    wrapper.set_attr("id", id);
    wrapper.set_attr("label", label);
    cell.remove_attr("id");
    cell.remove_attr("value");
    replace_child(&mut wrapper, "mxCell", cell);
    wrapper
}

fn index_cells(root: &Element) -> Result<BTreeMap<&str, &Element>, String> {
    let mut result = BTreeMap::new();
    for element in root.children.iter().filter_map(Node::element) {
        if let Some((_, id)) = dom::cell(element) {
            if result.insert(id, element).is_some() {
                return Err(format!("Duplicate Aexus Pad cell ID '{id}' on the same page."));
            }
        }
    }
    Ok(result)
}

fn merge_page(original: &Page, before: &Page, after: &Page) -> Result<Element,String> {
    if before.element.xml() == after.element.xml() { return Ok(original.element.clone()); }
    let before_model = dom::graph_model(&before.element)?;
    let after_model = dom::graph_model(&after.element)?;
    let mut model = match dom::graph_model(&original.element) {
        Ok(model) => model,
        Err(_) if original.element.text().trim().is_empty() => return Ok(after.element.clone()),
        Err(error) => return Err(error),
    };
    let Some(old_root) = model.child("root").cloned() else { return Ok(after.element.clone()); };
    let previous_root = before_model.child("root").ok_or_else(||"Baseline graph has no root.".to_owned())?;
    let desired_root = after_model.child("root").ok_or_else(||"Desired graph has no root.".to_owned())?;
    let previous = index_cells(previous_root)?;
    let desired = index_cells(desired_root)?;
    let original_cells = index_cells(&old_root)?;
    for &id in desired.keys() {
        if original_cells.contains_key(id) && !previous.contains_key(id) {
            return Err(format!("Aexus Pad cell ID '{id}' already exists on page '{}'.",after.id));
        }
    }
    let mut children = Vec::new();
    for child in &old_root.children {
        if let Some(element) = child.element() {
            if let Some((_, id)) = dom::cell(element) {
                if let Some(&previous) = previous.get(id) {
                    if let Some(&desired) = desired.get(id) {
                        children.push(Node::Element(patch_cell(element, previous, desired)));
                    }
                    continue;
                }
            }
        }
        children.push(child.clone());
    }
    for child in &desired_root.children {
        if let Some(element) = child.element() {
            if let Some((_, id)) = dom::cell(element) {
                if !original_cells.contains_key(id) { children.push(child.clone()); }
            }
        }
    }
    let mut root = old_root;
    root.set_children(children);
    replace_child(&mut model,"root",root);
    if original.element.name == "mxGraphModel" { return Ok(model); }
    let mut page = original.element.clone();
    if before.name != after.name { page.set_attr("name",&after.name); }
    if page.child("mxGraphModel").is_some() {
        replace_child(&mut page,"mxGraphModel",model);
    } else {
        let mut children: Vec<_> = page.children.iter().filter(|child| !matches!(child,Node::Text{..})).cloned().collect();
        children.push(Node::Element(model));
        page.set_children(children);
    }
    Ok(page)
}

fn reconcile_cells(updated: &mut Value, existing: &Value) {
    let first = existing["pages"].as_array().and_then(|pages|pages.first()).and_then(|page|page["id"].as_str()).unwrap_or("page-1");
    for field in ["nodes","groups","edges"] {
        let prior: BTreeMap<_,_> = existing[field].as_array().into_iter().flatten().enumerate().filter_map(|(index,value)| Some((
            value["id"].as_str()?,
            (index,value),
        ))).collect();
        if let Some(values) = updated[field].as_array_mut() {
            let previous = |value: &Value| prior.get(value["id"].as_str().unwrap_or(""))
                .filter(|row|row.1["pageId"].as_str().unwrap_or(first) == value["pageId"].as_str().unwrap_or(first));
            // DSL blocks regroup children and internal edges. Keep the original
            // order for layout and byte-identical no-op updates, including compressed pages.
            values.sort_by_key(|value| previous(value).map_or(usize::MAX, |row| row.0));
            for value in values {
                let Some((_,old)) = previous(value) else { continue; };
                if value["cellId"].as_str().is_none() {
                    if let Some(id) = old["cellId"].as_str() { value["cellId"] = json!(id); }
                }
                style::merge_edits(old,value,field=="edges");
            }
        }
    }
}

pub(crate) fn apply(document: &Value, xml: &str) -> Result<String,String> {
    let existing = decode::decode(xml,&[])?;
    let mut updated = if document["kind"].as_str()==Some("diagram") { document.clone() } else { crate::dsl::convert(document,"diagram")? };
    let old_pages = existing["pages"].as_array().cloned().unwrap_or_default();
    let new_pages = updated["pages"].as_array().cloned().unwrap_or_default();
    if old_pages.len()==1 && new_pages.len()==1 && new_pages[0]["id"]=="page-1" && new_pages[0]["name"]=="Page-1" {
        updated["pages"] = json!(old_pages);
        let id = old_pages[0]["id"].clone();
        for field in ["nodes","groups","edges"] {
            if let Some(values) = updated[field].as_array_mut() {
                for value in values { value["pageId"] = id.clone(); }
            }
        }
    }
    reconcile_cells(&mut updated,&existing);
    let before_xml = encode::encode(&existing)?;
    let after_xml = encode::encode(&updated)?;
    if before_xml==after_xml { return Ok(xml.to_owned()); }
    let mut original_file = dom::parse(xml)?;
    let before_file = dom::parse(&before_xml)?;
    let after_file = dom::parse(&after_xml)?;
    let original_root = original_file.root()?.clone();
    let originals: BTreeMap<_,_> = decode::pages(&original_root)?.into_iter().map(|page|(page.id.clone(),page)).collect();
    let previous: BTreeMap<_,_> = decode::pages(before_file.root()?)?.into_iter().map(|page|(page.id.clone(),page)).collect();
    let desired = decode::pages(after_file.root()?)?;
    let mut merged = Vec::new();
    for page in &desired {
        let element = if let (Some(original),Some(before)) = (originals.get(&page.id),previous.get(&page.id)) {
            merge_page(original,before,page)?
        } else { page.element.clone() };
        if element.name=="mxGraphModel" && desired.len()==1 && previous.get(&page.id).is_some_and(|before|before.name==page.name) {
            original_file.replace_root(element);
            return Ok(original_file.xml());
        }
        if element.name=="mxGraphModel" {
            let mut wrapper = page.element.clone();
            wrapper.set_children(vec![Node::Element(element)]);
            merged.push(Node::Element(wrapper));
        } else { merged.push(Node::Element(element)); }
    }
    let mut container = if original_root.name=="mxfile" { original_root } else { after_file.root()?.clone() };
    let mut children = Vec::new();
    let mut inserted = false;
    for child in &container.children {
        if child.element().is_some_and(|element|element.name=="diagram") {
            if !inserted { children.extend(merged.clone()); inserted=true; }
        } else { children.push(child.clone()); }
    }
    if !inserted { children.extend(merged); }
    container.set_children(children);
    original_file.replace_root(container);
    Ok(original_file.xml())
}
