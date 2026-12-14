use super::{codec, presentation};
use crate::args::validate_uuid;
use crate::error::Result;
use crate::session::Session;
use serde_json::{json, Value};

pub(super) fn save_new(
    document: &Value,
    folder: Option<&str>,
    pinned: bool,
    original_xml: Option<&str>,
    parent_diagram: Option<&str>,
    session: &mut Session,
) -> Result<Value> {
    let folder = folder.map(|id| validate_uuid(id, "folder")).transpose()?;
    let kind = codec::kind(document["kind"].as_str().unwrap_or("diagram"))?;
    let mut data = if kind == "mindmap" {
        let encoded = session.request("canvas.mindmap.encode", json!({ "document": document }))?;
        encoded.get("mindmap").cloned().unwrap_or(encoded)
    } else {
        // The public CLI store applies create-only title, folder and binding defaults.
        match original_xml {
            Some(xml) => diagram_data(document, xml, session)?,
            None => {
                let encoded = session.request("canvas.xml.encode", json!({ "document": document }))?;
                let xml = super::super::content_string(&encoded)?;
                let indexed = codec::parse_xml(&xml, session)?;
                indexed_diagram(document, &indexed, &xml, session)?
            }
        }
    };
    data["folderId"] = json!(folder);
    if kind == "diagram" {
        if let Some(parent_id) = parent_diagram {
            data["parentDiagramId"] = json!(parent_id);
        }
    }
    data[if kind == "mindmap" { "isFavorite" } else { "isPinned" }] = json!(pinned);
    let saved = session.request(if kind == "mindmap" { "mindmap.create" } else { "canvas.create" }, data)?;
    Ok(presentation::summary(&saved, document, kind))
}

pub(super) fn encode_update(
    loaded: &codec::Loaded,
    document: &Value,
    original_xml: Option<&str>,
    session: &mut Session,
) -> Result<Value> {
    let mut data = if loaded.kind == "mindmap" {
        let encoded = session.request("canvas.mindmap.encode", json!({
            "document": document, "existingId": loaded.entity["id"]
        }))?;
        encoded.get("mindmap").cloned().unwrap_or(encoded)
    } else {
        let normalized = codec::convert(document, "diagram", session)?;
        let xml = match original_xml {
            Some(xml) => xml.to_owned(),
            None => super::super::content_string(&session.request("canvas.xml.encode", json!({
                "document": normalized, "existingXml": loaded.xml
            }))?)?,
        };
        let mut data = json!({ "title": normalized["title"], "xmlContent": xml });
        let reindex = original_xml.is_some() || loaded.xml.as_deref() != Some(xml.as_str());
        data["indexBindings"] = json!(reindex);
        if reindex {
            let merged = session.request("canvas.xml.decode", json!({ "xml": xml }))?;
            let rendered = diagram_data(&merged, &xml, session)?;
            for key in ["svgPreview", "nodeCount", "edgeCount", "pageCount"] {
                data[key] = rendered[key].clone();
            }
        } else {
            for key in ["svgPreview", "nodeCount", "edgeCount", "pageCount"] {
                data[key] = loaded.entity[key].clone();
            }
        }
        data
    };
    data["id"] = loaded.entity["id"].clone();
    data["expectedUpdatedAt"] = loaded.entity["updatedAt"].clone();
    for key in ["folderId", "createdAt", "isFavorite", "isPinned"] {
        if let Some(value) = loaded.entity.get(key) { data[key] = value.clone(); }
    }
    Ok(data)
}

pub(super) fn diagram_data(document: &Value, xml: &str, session: &mut Session) -> Result<Value> {
    indexed_diagram(document, document, xml, session)
}

/// Swift renders from the source DSL, but indexes the final flat XML document.
/// Containers count as vertices and only edges with resolved endpoints survive.
fn indexed_diagram(document: &Value, indexed: &Value, xml: &str, session: &mut Session) -> Result<Value> {
    let preview = session.request("canvas.dsl.svg", json!({ "document": document }))?;
    let count = |field: &str| indexed[field].as_array().map_or(0, Vec::len);
    Ok(json!({
        "title": document["title"], "xmlContent": xml, "svgPreview": preview["svg"],
        "nodeCount": count("nodes") + count("groups"),
        "edgeCount": count("edges"),
        "pageCount": count("pages").max(1)
    }))
}
