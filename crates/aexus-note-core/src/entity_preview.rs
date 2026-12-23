//! One indexed join per entity table, preserving input order, duplicates and missing targets.
use crate::{util, Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};

pub(crate) fn batch(conn: &Connection, payload: &Value) -> Result<Value> {
    let items = payload["items"]
        .as_array()
        .ok_or_else(|| Error::Message("Expected items array".into()))?;
    let mut keys = Vec::with_capacity(items.len());
    for item in items {
        let id = util::required_str(item, "id")?;
        let kind = util::required_str(item, "kind")?;
        if !matches!(
            kind,
            "note" | "page" | "pad" | "diagram" | "map" | "mindmap"
        ) {
            return Err(Error::Message(format!("Unknown preview kind: {kind}")));
        }
        let key = uuid::Uuid::parse_str(id)
            .map(|u| u.to_string().to_ascii_uppercase())
            .unwrap_or_else(|_| id.to_owned());
        keys.push((kind, key));
    }
    // Do not expose raw SVG, document bodies, or snippets from locked or trashed notes.
    let mut statement = conn.prepare_cached(
        "WITH q AS (SELECT key AS idx, value->>'$[0]' AS kind, value->>'$[1]' AS id FROM json_each(?1))
         SELECT q.idx, coalesce(n.title,p.title,d.title,m.title),
                CASE WHEN n.is_locked=1 THEN '' ELSE coalesce(n.snippet,d.diagram_type,
                     json_extract(p.properties_json,'$._description'),
                     CASE WHEN m.map_kind='mindmap' AND json_valid(m.mindmap_json)
                          THEN json_extract(m.mindmap_json,'$.skeleton') END,'') END,
                CASE WHEN p.id IS NOT NULL THEN coalesce(json_extract(p.properties_json,'$.aexusStudioKind'),
                     json_extract(p.properties_json,'$.pageKind'),'page') END,
                d.pad_kind, m.map_kind,
                CASE WHEN m.map_kind='mindmap' AND json_valid(m.mindmap_json)
                     THEN coalesce(json_extract(m.mindmap_json,'$.skeleton'),json_extract(m.mindmap_json,'$.skeletonKey')) END,
                coalesce(n.is_locked,0)
         FROM q
         LEFT JOIN notes n ON q.kind='note' AND n.id=q.id AND n.is_deleted=0
         LEFT JOIN block_pages p ON q.kind='page' AND p.id=q.id AND p.is_deleted=0
         LEFT JOIN drawio_diagrams d ON q.kind IN ('pad','diagram') AND d.id=q.id
         LEFT JOIN topology_maps m ON q.kind IN ('map','mindmap') AND m.id=q.id ORDER BY q.idx"
    )?;
    let previews = statement.query_map([serde_json::to_string(&keys)?], |row| {
        let item = &items[row.get::<_,u32>(0)? as usize];
        let title: Option<String> = row.get(1)?;
        let locked: bool = row.get(7)?;
        let mut result = json!({
            "kind":item["kind"], "id":item["id"], "deleted":title.is_none(),
            "title":if locked { "Locked Note" } else { title.as_deref().unwrap_or("") },
            "subtitle":row.get::<_,String>(2)?,
            "badge":if title.is_none() { "deleted" } else if locked { "locked" } else { item["kind"].as_str().unwrap_or_default() }
        });
        for (index, key) in [(3,"pageKind"),(4,"padKind"),(5,"mapKind"),(6,"skeletonKey")] {
            if let Some(value) = row.get::<_,Option<String>>(index)? { result[key] = json!(value); }
        }
        Ok(result)
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(json!({"items":previews}))
}
