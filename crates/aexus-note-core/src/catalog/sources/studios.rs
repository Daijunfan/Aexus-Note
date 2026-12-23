use super::{add, named_strings, warning, Visibility};
use crate::document;
use crate::util::required_str;
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashSet;

pub(super) fn populate(conn: &Connection, visibility: &Visibility) -> Result<()> {
    canvases(conn,visibility)?;
    mindmaps(conn,visibility)?;
    topology(conn,visibility)
}

fn canvases(conn: &Connection, visibility: &Visibility) -> Result<()> {
    let mut statement = conn.prepare("SELECT id,folder_id,pad_folder_id,title,xml_content,icon,accent_hex,is_pinned,node_count,edge_count,page_count,sort_order,created_at,updated_at,pad_kind,diagram_type,code_source FROM drawio_diagrams ORDER BY is_pinned DESC,sort_order,updated_at DESC")?;
    let rows = statement.query_map([],|row| Ok((
        json!({"id":row.get::<_,String>(0)?,"folderId":row.get::<_,Option<String>>(1)?,"padFolderId":row.get::<_,Option<String>>(2)?,
            "title":row.get::<_,String>(3)?,"icon":row.get::<_,String>(5)?,"accentHex":row.get::<_,String>(6)?,
            "isPinned":row.get::<_,bool>(7)?,"nodeCount":row.get::<_,i64>(8)?,"edgeCount":row.get::<_,i64>(9)?,
            "pageCount":row.get::<_,i64>(10)?,"sortOrder":row.get::<_,i64>(11)?,"createdAt":row.get::<_,f64>(12)?,"updatedAt":row.get::<_,f64>(13)?,
            "padKind":row.get::<_,String>(14)?,"diagramType":row.get::<_,Option<String>>(15)?,
            "hasSketches":true}),
        row.get::<_,String>(4)?,
        row.get::<_,Option<String>>(16)?
    )))?;
    for row in rows {
        let (mut metadata,xml,code_source) = row?;
        let id = required_str(&metadata,"id")?.to_owned();
        if metadata["padKind"].as_str() == Some("code") {
            let mut body = Vec::new();
            if let Some(dt) = metadata["diagramType"].as_str() { body.push(dt.to_owned()); }
            if let Some(code) = code_source { body.push(code); }
            add(conn,"canvas",metadata,body.join("\n"))?;
            continue;
        }
        let (mut body,detached_ids) = detached(conn,"drawio_detached_notes","diagram_id",&id)?;
        let bindings = {
            let mut statement = conn.prepare("SELECT page_id,cell_id,note_id FROM drawio_node_bindings WHERE diagram_id=?")?;
            let rows = statement.query_map([&id],|row| Ok(json!({"pageId":row.get::<_,String>(0)?,"cellId":row.get::<_,String>(1)?,"noteId":row.get::<_,String>(2)?})))?;
            rows.collect::<rusqlite::Result<Vec<_>>>()?
        };
        let mut private_ids = visibility.private_notes.clone();
        private_ids.extend(bindings.iter().filter_map(|binding| binding["noteId"].as_str())
            .filter(|id| !visibility.linked_note(Some(id))).map(str::to_owned));
        let private_set: HashSet<String> = private_ids.iter().map(|id|id.to_ascii_uppercase()).collect();
        let decoded = (|| -> Result<(Value,Value)> {
            let xml = if private_ids.is_empty() {xml.clone()} else {
                let redacted = aexus_note_canvas::execute("canvas.xml.redact",json!({"xml":xml,"noteIds":private_ids,"removeBindings":false})).map_err(Error::Message)?;
                required_str(&redacted,"xml")?.to_owned()
            };
            let inspection = aexus_note_canvas::execute("canvas.xml.inspect",json!({"xml":xml})).map_err(Error::Message)?;
            let decoded = aexus_note_canvas::execute("canvas.xml.decode",json!({"xml":xml,"noteBindings":bindings})).map_err(Error::Message)?;
            Ok((decoded,inspection))
        })();
        match decoded {
            Ok((decoded,inspection)) => {
                let mut parts = Vec::new();
                let visible = node_text(&decoded["nodes"],visibility,&detached_ids,&mut parts);
                named_strings(&decoded["groups"],&["label"],&mut parts,0);
                edge_text(&decoded["edges"],&visible,&mut parts);
                named_strings(&decoded["pages"],&["name"],&mut parts,0);
                body.extend(parts);
                metadata["hasLinks"]=json!(!bindings.is_empty());
                metadata["_searchLocations"]=super::super::locations::canvas_entries(&metadata,&inspection,&bindings,&visibility.readable_notes,&private_set);
            }
            Err(error) => {
                warning(conn,"canvas",&id,&error.to_string())?;
                metadata["searchWarning"]=json!("Diagram text could not be indexed; its title remains searchable.");
            }
        }
        add(conn,"canvas",metadata,body.join("\n"))?;
    }
    Ok(())
}

fn mindmaps(conn: &Connection, visibility: &Visibility) -> Result<()> {
    let mut statement = conn.prepare("SELECT id,title,icon,folder_id,structure_raw,theme_id,root_node_id,nodes_json,annotations_json,linked_note_id,is_favorite,node_count,created_at,updated_at FROM mindmap_documents ORDER BY is_favorite DESC,updated_at DESC,created_at DESC")?;
    let rows = statement.query_map([],|row| Ok((
        json!({"id":row.get::<_,String>(0)?,"title":row.get::<_,String>(1)?,"icon":row.get::<_,String>(2)?,
            "folderId":row.get::<_,Option<String>>(3)?,"structureRaw":row.get::<_,String>(4)?,"themeId":row.get::<_,String>(5)?,
            "rootNodeId":row.get::<_,String>(6)?,"linkedNoteId":row.get::<_,Option<String>>(9)?,"isFavorite":row.get::<_,bool>(10)?,
            "nodeCount":row.get::<_,i64>(11)?,"createdAt":row.get::<_,f64>(12)?,"updatedAt":row.get::<_,f64>(13)?,"hasSketches":true}),
        row.get::<_,String>(7)?,row.get::<_,String>(8)?
    )))?;
    for row in rows {
        let (mut metadata,nodes,annotations) = row?;
        if !visibility.linked_note(metadata["linkedNoteId"].as_str()) { continue; }
        let nodes: Value = serde_json::from_str(&nodes)?;
        let annotations: Value = serde_json::from_str(&annotations)?;
        let mut body = Vec::new();
        let visible = node_text(&nodes,visibility,&HashSet::new(),&mut body);
        metadata["_searchLocations"]=super::super::locations::mindmap_entries(&metadata,&nodes,&visible);
        edge_text(&annotations["relationships"],&visible,&mut body);
        named_strings(&annotations["boundaries"],&["title","label"],&mut body,0);
        named_strings(&annotations["summaries"],&["title","label"],&mut body,0);
        metadata["hasLinks"]=json!(!metadata["linkedNoteId"].is_null());
        add(conn,"mindmap",metadata,body.join("\n"))?;
    }
    Ok(())
}

fn topology(conn: &Connection, visibility: &Visibility) -> Result<()> {
    let mut statement = conn.prepare("SELECT id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at,map_kind,mindmap_json FROM topology_maps ORDER BY id")?;
    let rows = statement.query_map([],|row| Ok((
        json!({"id":row.get::<_,String>(0)?,"title":row.get::<_,String>(1)?,"folderId":row.get::<_,Option<String>>(2)?,
            "sortOrder":row.get::<_,i64>(5)?,"createdAt":row.get::<_,f64>(6)?,"updatedAt":row.get::<_,f64>(7)?,
            "mapKind":row.get::<_,Option<String>>(8)?.unwrap_or_else(||"topology".into()),"hasSketches":true}),
        row.get::<_,String>(3)?,row.get::<_,String>(4)?,row.get::<_,Option<String>>(9)?
    )))?;
    for row in rows {
        let (mut metadata,nodes,edges,mindmap_raw) = row?;
        let id = required_str(&metadata,"id")?.to_owned();
        let nodes: Value = serde_json::from_str(&nodes)?;
        let edges: Value = serde_json::from_str(&edges)?;
        let (mut body,detached_ids) = detached(conn,"topology_detached_notes","map_id",&id)?;
        let visible = node_text(&nodes,visibility,&detached_ids,&mut body);
        edge_text(&edges,&visible,&mut body);
        if let Some(mraw) = mindmap_raw {
            if let Ok(sheet) = serde_json::from_str::<Value>(&mraw) {
                fn collect_topics(topic: &Value, visibility: &Visibility, out: &mut Vec<String>) {
                    let is_private_linked = topic.get("extras").and_then(|e| e.get("noteBinding"))
                        .filter(|b| matches!(b["kind"].as_str(), Some("linkedNote" | "note")))
                        .and_then(|b| b["noteId"].as_str())
                        .is_some_and(|nid| !visibility.linked_note(Some(nid)));
                    if !is_private_linked {
                        if let Some(t) = topic["title"].as_str().filter(|s| !s.trim().is_empty()) { out.push(t.to_owned()); }
                        if let Some(n) = topic["notes"].as_str().filter(|s| !s.trim().is_empty()) { out.push(n.to_owned()); }
                        if let Some(c) = topic["callout"].as_str().filter(|s| !s.trim().is_empty()) { out.push(c.to_owned()); }
                    }
                    for child in topic["children"].as_array().into_iter().flatten() {
                        collect_topics(child, visibility, out);
                    }
                }
                if let Some(root) = sheet.get("root") { collect_topics(root, visibility, &mut body); }
                for item in sheet["floating"].as_array().into_iter().flatten() { collect_topics(item, visibility, &mut body); }
            }
        }
        metadata["nodeCount"]=json!(nodes.as_array().map(Vec::len).unwrap_or(0));
        metadata["edgeCount"]=json!(edges.as_array().map(Vec::len).unwrap_or(0));
        metadata["hasLinks"]=json!(edges.as_array().is_some_and(|edges| !edges.is_empty()));
        add(conn,"topology",metadata,body.join("\n"))?;
    }
    Ok(())
}

fn detached(conn: &Connection, table: &str, owner_key: &str, owner_id: &str) -> Result<(Vec<String>,HashSet<String>)> {
    let mut statement = conn.prepare(&format!("SELECT id,title,document_json FROM {table} WHERE {owner_key}=? ORDER BY id"))?;
    let rows = statement.query_map([owner_id],|row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?,row.get::<_,String>(2)?)))?;
    let mut body = Vec::new();
    let mut ids = HashSet::new();
    for row in rows {
        let (id,title,raw) = row?;
        let document: Value = serde_json::from_str(&raw)?;
        let metrics = document::analyze(&document)?;
        body.push(title);
        if let Some(text) = metrics["plainText"].as_str() { body.push(text.to_owned()); }
        ids.insert(id.to_ascii_uppercase());
    }
    Ok((body,ids))
}

fn node_text(nodes: &Value, visibility: &Visibility, detached: &HashSet<String>, output: &mut Vec<String>) -> HashSet<String> {
    let mut visible = HashSet::new();
    let mut stack: Vec<&Value> = nodes.as_array().into_iter().flatten().collect();
    while let Some(node) = stack.pop() {
        let linked = node["linkedNoteId"].as_str().or_else(|| {
            (matches!(node["noteBinding"]["kind"].as_str(), Some("linkedNote" | "note"))).then(|| node["noteBinding"]["noteId"].as_str()).flatten()
        });
        if node["isRedacted"].as_bool()==Some(true)
            || (!visibility.linked_note(linked) && !linked.is_some_and(|id| detached.contains(&id.to_ascii_uppercase()))) { continue; }
        if let Some(id) = node["id"].as_str() { visible.insert(id.to_owned()); }
        for field in ["title","label","noteText","quoteText","calloutText","equationLatex","linkedNoteTitle","hyperlinkURL","description","text"] {
            if let Some(text) = node[field].as_str().filter(|text| !text.trim().is_empty()) { output.push(text.to_owned()); }
        }
        for field in ["tags","labels"] {
            output.extend(node[field].as_array().into_iter().flatten().filter_map(Value::as_str).map(str::to_owned));
        }
        stack.extend(node["children"].as_array().into_iter().flatten());
    }
    visible
}

fn edge_text(edges: &Value, visible: &HashSet<String>, output: &mut Vec<String>) {
    for edge in edges.as_array().into_iter().flatten() {
        let source = edge["sourceId"].as_str().or_else(|| edge["sourceNodeId"].as_str());
        let target = edge["targetId"].as_str().or_else(|| edge["targetNodeId"].as_str());
        if source.is_some_and(|id| !visible.contains(id)) || target.is_some_and(|id| !visible.contains(id)) { continue; }
        for field in ["label","title"] {
            if let Some(text) = edge[field].as_str().filter(|text| !text.is_empty()) { output.push(text.to_owned()); }
        }
    }
}
