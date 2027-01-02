//! Original Pad gallery persistence: companion paired note and per-cell bindings commit together.
use std::collections::{HashMap, HashSet};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use crate::{document, localization, notes, util, Error, Result};

pub(super) fn create(conn: &Connection, p: &Value) -> Result<Value> {
    let name = util::required_str(p, "name")?;
    let linked = match p.get("createLinkedNotes") {
        None => false,
        Some(value) => value
            .as_bool()
            .ok_or_else(|| Error::Message("createLinkedNotes must be a boolean".into()))?,
    };
    let english = localization::is_english(conn, p)?;
    let language = if english { "en" } else { "zhHans" };
    // Store.saveCompiledDiagram persists the native light preview; theme is a view concern.
    let request = json!({"name": name, "language": language, "isDark": false});
    let compiled = super::pure("canvas.template.build", request)?;
    let modules = compiled["modules"]
        .as_array()
        .ok_or_else(|| Error::Message("Template builder did not return modules".into()))?
        .clone();
    let blank = name == "blankCanvas";
    let folder = match util::optional_str(p, "folderId") {
        Some(id) => Some(id.to_owned()),
        None if !blank => Some(notes::default_folder(conn)?),
        None => None,
    };

    let original_title = util::required_str(&compiled, "title")?;
    let title = util::optional_str(p, "title")
        .filter(|title| !title.trim().is_empty())
        .unwrap_or(original_title);
    let xml = util::required_str(&compiled, "xml")?;
    let inspection = super::canvas_bindings::inspect(xml)?;

    let mut cells = HashSet::new();
    let mut section_links: Vec<(String, String, String)> = Vec::new();
    let mut paragraphs = Vec::new();
    if linked && !modules.is_empty() {
        paragraphs.push(document::paragraph(title, "title"));
    }
    for module in &modules {
        let cell = util::required_str(module, "cellId")?;
        if !cells.insert(cell) {
            return Err(Error::Message("Template has duplicate module cell IDs".into()));
        }
        if !linked {
            continue;
        }
        let mod_title = util::required_str(module, "title")?.trim();
        let body = module["body"]
            .as_str()
            .ok_or_else(|| Error::Message("Template module body must be text".into()))?
            .trim();
        let heading = document::paragraph(mod_title, "heading");
        let element_id = heading["id"]
            .as_str()
            .ok_or_else(|| Error::Message("Generated heading paragraph is missing an ID".into()))?
            .to_owned();
        paragraphs.push(heading);
        if body.is_empty() {
            paragraphs.push(document::paragraph("", "body"));
        } else {
            paragraphs.extend(body.lines().map(|line| document::paragraph(line, "body")));
        }
        section_links.push((cell.to_owned(), mod_title.to_owned(), element_id));
    }

    let mut created_note_ids = Vec::new();
    let paired_note_id = if linked && !section_links.is_empty() {
        let note = notes::execute(
            conn,
            "note.create",
            &json!({
                "folderId": folder,
                "document": {
                    "schemaVersion": 1,
                    "segments": [{
                        "richText": {
                            "id": util::new_id(),
                            "paragraphs": paragraphs
                        }
                    }]
                }
            }),
        )?;
        let id = util::required_str(&note, "id")?.to_owned();
        created_note_ids.push(id.clone());
        Some(id)
    } else {
        None
    };

    let node_count = compiled["nodeCount"]
        .as_i64()
        .unwrap_or(util::checked_count(modules.len())?);
    let mut saved = super::canvas::save(
        conn,
        &json!({
            "title": title,
            "folderId": folder,
            "padFolderId": p.get("padFolderId"),
            "parentDiagramId": p.get("parentDiagramId"),
            "xmlContent": xml,
            "svgPreview": compiled.get("svg"),
            "bindings": [],
            "icon": util::required_str(&compiled, "icon")?,
            "accentHex": util::required_str(&compiled, "accentHex")?,
            "nodeCount": node_count,
            "edgeCount": compiled["edgeCount"],
            "pageCount": 1,
            "autoBindNewNodes": false,
            "syncEdgesToNoteLinks": false
        }),
        true,
    )?;

    if let Some(note_id) = paired_note_id.as_deref() {
        let diagram_id = util::required_str(&saved, "id")?.to_owned();
        super::pad_element_bindings::pair(
            conn,
            &json!({ "diagramId": diagram_id, "noteId": note_id }),
        )?;
        let page_by_cell: HashMap<String, String> = inspection["shapes"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|shape| {
                let cell = shape["cellId"].as_str()?.to_owned();
                let page = shape["pageId"].as_str().unwrap_or("page-1").to_owned();
                Some((cell, page))
            })
            .collect();
        let now = util::now();
        for (cell_id, mod_title, element_id) in &section_links {
            let page_id = page_by_cell
                .get(cell_id)
                .map(String::as_str)
                .unwrap_or("page-1");
            conn.execute(
                "INSERT INTO pad_element_bindings(
                    id, diagram_id, page_id, cell_id, cell_label, sub_diagram_id,
                    note_id, element_kind, element_id, element_label, created_at, updated_at, deleted_at
                 ) VALUES(?1,?2,?3,?4,?5,NULL,?6,'text',?7,?8,?9,?9,NULL)
                 ON CONFLICT(diagram_id, page_id, cell_id) DO UPDATE SET
                    cell_label=excluded.cell_label,
                    note_id=excluded.note_id,
                    element_kind=excluded.element_kind,
                    element_id=excluded.element_id,
                    element_label=excluded.element_label,
                    deleted_at=NULL,
                    updated_at=max(excluded.updated_at, pad_element_bindings.updated_at+0.000001)",
                params![
                    util::new_id(),
                    diagram_id,
                    page_id,
                    cell_id,
                    mod_title,
                    note_id,
                    element_id,
                    mod_title,
                    now
                ],
            )?;
        }
        saved = super::canvas::get(conn, &diagram_id)?;
    }

    super::canvas::cache_compiled_metrics(conn, &saved, &inspection)?;
    saved["createdNoteIds"] = json!(created_note_ids);
    Ok(saved)
}
