//! Idempotent native showcase provisioning under the caller's store transaction.
use rusqlite::Connection;
use serde_json::{json, Value};

use crate::{localization::is_english, studios, util, Result};

#[path = "showcase/blueprints.rs"]
mod blueprint_data;
mod notes;
mod pages;

/// Unlocalized source blueprints, matching BlockWorkspaceBridge.starterBlueprints.
pub(crate) fn blueprints() -> Vec<Value> { blueprint_data::catalog(false, false) }

pub(crate) fn blueprint(id: &str) -> Result<Value> {
    blueprints().into_iter().find(|value| value["id"].as_str() == Some(id))
        .ok_or_else(|| util::not_found("Workspace blueprint", id))
}

/// Gallery/application variants match BlockWorkspaceTemplatesView exactly.
pub(crate) fn localized_blueprints(english: bool) -> Vec<Value> {
    blueprint_data::catalog(english, true)
}

pub(crate) fn localized_blueprint(id: &str, english: bool) -> Result<Value> {
    let original = blueprint(id)?;
    Ok(localized_blueprints(english).into_iter()
        .find(|value| value["id"].as_str() == Some(id)).unwrap_or(original))
}

fn starter_diagram(conn: &Connection, english: bool) -> Result<Value> {
    studios::execute(conn, "canvas.create", &json!({
        "title":blueprint_data::text(english,"节点流图画布","Node Flow Blueprint"),
        "icon":"flowchart","accentHex":"#F08705",
        "autoBindNewNodes":false,"syncEdgesToNoteLinks":false
    }))
}

fn starter_map(conn: &Connection, english: bool) -> Result<Value> {
    let first = util::new_id();
    let second = util::new_id();
    studios::execute(conn, "topology.create", &json!({
        "title": blueprint_data::text(english, "我的第一个图谱", "My First Map"),
        "nodes": [
            {"id": first, "code": "n1", "title": blueprint_data::text(english, "核心想法", "Core Idea"),
             "x": 180, "y": 220, "colorHex": "#007AFF", "noteBinding": {"kind": "none"}},
            {"id": second, "code": "n2", "title": blueprint_data::text(english, "关联概念", "Related Concept"),
             "x": 470, "y": 220, "colorHex": "#34C759", "noteBinding": {"kind": "none"}}
        ],
        "edges": [{"id": util::new_id(), "sourceNodeId": first, "targetNodeId": second,
                   "label": "", "style": "solid", "arrowStyle": "directed"}]
    }))
}

pub(crate) fn bootstrap(conn: &Connection, payload: &Value) -> Result<Value> {
    let english = is_english(conn, payload)?;
    let sections = payload["sections"].as_array()
        .ok_or_else(|| crate::Error::Message("Expected studio sections".into()))?;
    let mut result = json!({});
    for section in sections {
        let name = section.as_str().unwrap_or_default();
        if name == "pages" {
            result[name] = json!({"created": pages::seed(conn, english)?.is_some()});
            continue;
        }
        let list = match name {
            "pad" => "canvas.list",
            "map" => "topology.list",
            _ => return Err(crate::Error::Message(format!("Unknown studio section: {name}"))),
        };
        let entities = studios::execute(conn, list, &json!({}))?;
        let existing = entities.as_array().and_then(|entries| entries.first());
        result[name] = if let Some(entity) = existing {
            json!({"id": entity["id"], "created": false})
        } else {
            let entity = if name == "pad" { starter_diagram(conn, english)? } else { starter_map(conn, english)? };
            json!({"id": entity["id"], "created": true})
        };
    }
    Ok(result)
}

pub(crate) fn execute(conn: &Connection, payload: &Value) -> Result<Value> {
    let english = is_english(conn, payload)?;
    let (note_id, notes_created) = notes::seed(conn)?;
    let has_diagram: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM drawio_diagrams)", [], |row| row.get(0),
    )?;
    let diagram = if has_diagram { None } else { Some(starter_diagram(conn, english)?) };
    let page_id = pages::seed(conn, english)?;
    Ok(json!({
        "id":note_id,"noteId":note_id,"targetNoteId":note_id,"welcomeNoteId":note_id,
        "created":notes_created || diagram.is_some() || page_id.is_some(),
        "notesCreated":if notes_created {5} else {0},
        "diagramId":diagram.as_ref().and_then(|value| value["id"].as_str()),
        "pageId":page_id,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::AexusStore;

    #[test]
    fn first_visit_provisions_only_requested_studios() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let mut store = AexusStore::open(directory.path().join("studio.sqlite"))?;
        let options = json!({"sections": ["pad"], "language": "en"});
        let first = store.execute("studio.bootstrap", options.clone())?;
        assert_eq!(first["pad"]["created"], true);
        let repeated = store.execute("studio.bootstrap", options)?;
        assert_eq!(repeated["pad"]["created"], false);
        assert_eq!(repeated["pad"]["id"], first["pad"]["id"]);
        assert_eq!(store.execute("topology.list", json!({}))?, json!([]));

        let all = store.execute("studio.bootstrap", json!({"sections": ["pages", "pad", "map"], "language": "en"}))?;
        assert_eq!(all["pad"]["created"], false);
        assert_eq!(all["pages"]["created"], true);
        let map = store.execute("topology.get", json!({"id": all["map"]["id"]}))?;
        assert_eq!(map["title"], "My First Map");
        assert_eq!(map["nodes"].as_array().map(Vec::len), Some(2));
        assert_eq!(map["edges"].as_array().map(Vec::len), Some(1));
        assert_eq!(store.execute("pages.list", json!({}))?.as_array().map(Vec::len), Some(3));
        assert_eq!(store.execute("note.list", json!({}))?, json!([]));
        Ok(())
    }
}
