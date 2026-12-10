use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::Path;

pub(super) fn append(conn: &Connection, path: &Path, result: &mut Value) -> Result<()> {
    let integrity = {
        let mut statement = conn.prepare("PRAGMA integrity_check")?;
        let rows = statement.query_map([],|row| row.get::<_,String>(0))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    let foreign_keys = {
        let mut statement = conn.prepare("PRAGMA foreign_key_check")?;
        let rows = statement.query_map([],|row| Ok(json!({"table":row.get::<_,String>(0)?,
            "rowid":row.get::<_,Option<i64>>(1)?,"parent":row.get::<_,String>(2)?,"foreignKeyId":row.get::<_,i64>(3)?})))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    let enabled: bool = conn.query_row("PRAGMA foreign_keys",[],|row| row.get(0))?;
    let mut missing = Vec::new();
    {
        let mut statement = conn.prepare("SELECT id,relative_path FROM attachments ORDER BY id")?;
        let rows = statement.query_map([],|row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?)))?;
        for row in rows {
            let (id,relative) = row?;
            if !crate::asset_files::resolved(conn,&relative).is_ok_and(|path| path.is_file()) {
                missing.push(format!("{id}:{relative}"));
            }
        }
    }
    let broken = broken_links(conn)?;
    let valid_journal = result["journalMode"].as_str().is_some_and(|mode| mode.eq_ignore_ascii_case("wal"))
        || (path == Path::new(":memory:") && result["journalMode"].as_str()==Some("memory"));
    let healthy = integrity.len()==1 && integrity[0].eq_ignore_ascii_case("ok")
        && foreign_keys.is_empty() && enabled && missing.is_empty() && broken.is_empty()
        && result["schemaVersion"].as_i64()==Some(7) && valid_journal;
    result["healthy"] = json!(healthy);
    result["integrityCheck"] = json!(integrity.join("\n"));
    result["foreignKeysEnabled"] = json!(enabled);
    result["foreignKeyViolations"] = json!(foreign_keys);
    result["missingAttachments"] = json!(missing);
    result["brokenCrossLinks"] = json!(broken);
    result["prunedCrossLinks"] = json!(0);
    Ok(())
}

fn broken_links(conn: &Connection) -> Result<Vec<String>> {
    let mut entities: HashMap<&str,HashSet<String>> = HashMap::new();
    for (kind,table) in [("note","notes"),("blockPage","block_pages"),("workspaceDatabase","workspace_databases"),
        ("workspaceItem","workspace_items"),("mindMap","mindmap_documents"),("drawioDiagram","drawio_diagrams"),("topologyMap","topology_maps")] {
        let mut statement = conn.prepare(&format!("SELECT id FROM {table}"))?;
        let rows = statement.query_map([],|row| row.get::<_,String>(0))?;
        let ids = rows.collect::<rusqlite::Result<Vec<_>>>()?.into_iter().map(|id| id.to_ascii_uppercase()).collect();
        entities.insert(kind,ids);
    }
    let mut nodes = entities.get("mindMap").cloned().unwrap_or_default();
    let mut statement = conn.prepare("SELECT nodes_json FROM mindmap_documents")?;
    let rows = statement.query_map([],|row| row.get::<_,String>(0))?;
    for row in rows {
        let raw = row?;
        let value: Value = serde_json::from_str(&raw).map_err(|error| Error::Message(format!("Cannot inspect mind-map node identifiers: {error}")))?;
        for node in value.as_array().into_iter().flatten() {
            if let Some(id) = node["id"].as_str() { nodes.insert(id.to_ascii_uppercase()); }
        }
    }
    entities.insert("mindMapNode",nodes);
    let mut statement = conn.prepare("SELECT id,source_kind,source_id,target_kind,target_id FROM entity_cross_links ORDER BY id")?;
    let rows = statement.query_map([],|row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?,row.get::<_,String>(2)?,row.get::<_,String>(3)?,row.get::<_,String>(4)?)))?;
    let mut broken = Vec::new();
    for row in rows {
        let (id,source_kind,source_id,target_kind,target_id) = row?;
        let exists = |kind: &str,id: &str| entities.get(canonical_kind(kind)).is_some_and(|ids| ids.contains(&id.to_ascii_uppercase()));
        if !exists(&source_kind,&source_id) || !exists(&target_kind,&target_id) { broken.push(id); }
    }
    Ok(broken)
}

fn canonical_kind(kind: &str) -> &str {
    match kind {
        "notes" => "note","page" | "block_page" | "notion" => "blockPage",
        "database" | "workspace_database" => "workspaceDatabase","item" | "workspace_item" => "workspaceItem",
        "mindmap" | "mind_map" => "mindMap","mindmap_node" => "mindMapNode",
        "canvas" | "drawio_diagram" => "drawioDiagram","topology" | "map" => "topologyMap",
        _ => kind,
    }
}

pub(super) fn prune(conn: &Connection) -> Result<Vec<String>> {
    let broken = broken_links(conn)?;
    for id in &broken { conn.execute("DELETE FROM entity_cross_links WHERE id=?",[id])?; }
    Ok(broken)
}
