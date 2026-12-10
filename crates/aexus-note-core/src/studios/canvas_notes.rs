//! Atomic linked-note creation and MindMap compilation used by the original CLI.
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use crate::{document, notes, util, Error, Result};

fn display_title(node: &Value) -> &str {
    node["title"].as_str().map(str::trim).filter(|title| !title.is_empty()).unwrap_or("Untitled Topic")
}

fn existing_note(conn: &Connection, id: Option<&str>) -> Result<Option<Value>> {
    let Some(id) = id else { return Ok(None); };
    let existing = conn.query_row("SELECT id FROM notes WHERE upper(id)=upper(?1) AND is_deleted=0", [id], |row| row.get::<_, String>(0)).optional()?;
    existing.map(|id| notes::get(conn, &id)).transpose()
}

fn created_note(conn: &Connection, p: &Value, folder: &Value, title: &str, body: &str) -> Result<Value> {
    let title = util::optional_str(p, "title").unwrap_or(title);
    let body = util::optional_str(p, "markdown").or_else(|| util::optional_str(p, "body")).unwrap_or(body);
    notes::execute(conn, "note.create", &json!({"folderId":p.get("folderId").unwrap_or(folder),
        "title":title,"markdown":format!("# {title}\n\n{body}")}))
}

pub(super) fn create_linked(conn: &Connection, p: &Value, client: crate::Client) -> Result<Value> {
    let id = util::optional_str(p, "canvasId").or_else(|| util::optional_str(p, "diagramId"))
        .or_else(|| util::optional_str(p, "id")).ok_or_else(|| Error::Message("canvasId or diagramId is required".into()))?;
    let is_map = conn.query_row("SELECT EXISTS(SELECT 1 FROM mindmap_documents WHERE id=?1)", [id], |row| row.get::<_, bool>(0))?;
    if is_map {
        let map = super::mindmap::get(conn, id)?;
        util::check_expected(p, "mindmap", id, map["updatedAt"].as_f64().unwrap_or(0.0))?;
        let topic_id = util::required_str(p, "topicId")?;
        let mut nodes = map["nodes"].as_array().cloned().ok_or_else(|| Error::Message("Mind-map nodes must be an array".into()))?;
        let topic = nodes.iter_mut().find(|node| node["id"].as_str().is_some_and(|value| value.eq_ignore_ascii_case(topic_id)))
            .ok_or_else(|| util::not_found("Mind-map topic", topic_id))?;
        if let Some(mut note) = existing_note(conn, topic["linkedNoteId"].as_str())? {
            note["didCreate"] = json!(false); return Ok(note);
        }
        let mut note = created_note(conn, p, &map["folderId"], display_title(topic), topic["noteText"].as_str().unwrap_or(""))?;
        topic["linkedNoteId"] = note["id"].clone();
        super::mindmap::save(conn, &json!({"id":id,"nodes":nodes}), false)?;
        note["didCreate"] = json!(true);
        return Ok(note);
    }
    let diagram = super::canvas::get(conn, id)?;
    util::check_expected(p, "canvas", id, diagram["updatedAt"].as_f64().unwrap_or(0.0))?;
    let page_id = util::optional_str(p, "pageId");
    let cell_id = util::optional_str(p, "cellId");
    let mut default_title = "New Note".to_owned();
    if let Some(cell_id) = cell_id {
        let page_id = page_id.ok_or_else(|| Error::Message("pageId is required with cellId".into()))?;
        let inspected = super::canvas_bindings::inspect(util::required_str(&diagram, "xmlContent")?)?;
        let shape = inspected["shapes"].as_array().into_iter().flatten()
            .find(|shape| shape["pageId"].as_str() == Some(page_id) && shape["cellId"].as_str() == Some(cell_id))
            .ok_or_else(|| util::not_found("Aexus Pad shape", &format!("{page_id}/{cell_id}")))?;
        let label = shape["cellLabel"].as_str().unwrap_or("");
        default_title = if label.is_empty() { "Untitled Note".into() } else { label.to_owned() };
        let existing = diagram["bindings"].as_array().into_iter().flatten()
            .find(|binding| binding["pageId"].as_str() == Some(page_id) && binding["cellId"].as_str() == Some(cell_id))
            .and_then(|binding| binding["noteId"].as_str());
        if let Some(mut note) = existing_note(conn, existing)? { note["didCreate"] = json!(false); return Ok(note); }
    } else if p.get("canvasId").is_some() {
        return Err(Error::Message("pageId and cellId are required for a Pad linked note".into()));
    }
    let mut note = if util::bool_or(p, "detached", false) {
        let title = util::optional_str(p, "title").unwrap_or(&default_title);
        let body = util::optional_str(p, "markdown").or_else(||util::optional_str(p,"initialBody")).unwrap_or("");
        super::detached::execute(conn, false, "create", &json!({"diagramId":id,"document":document::from_markdown(&format!("# {title}\n\n{body}"))}))?
    } else { created_note(conn, p, &diagram["folderId"], &default_title, "")? };
    if let (Some(page_id),Some(cell_id)) = (page_id,cell_id) {
        super::canvas_bindings::execute_for(conn, "canvas.binding.set", &json!({"diagramId":id,"pageId":page_id,"cellId":cell_id,
            "noteId":note["id"],"noteTitle":note["title"]}),client)?;
    }
    note["didCreate"] = json!(true);
    Ok(note)
}

fn markdown_outline(map: &Value) -> Result<String> {
    fn append(nodes: &[Value], depth: usize, lines: &mut Vec<String>) {
        for node in nodes {
            let indent = "  ".repeat(depth);
            lines.push(format!("{indent}- {}", node["title"].as_str().unwrap_or("")));
            if let Some(note) = node["noteText"].as_str().filter(|value| !value.is_empty()) {
                lines.push(format!("{indent}  > {}", note.replace('\n', " ")));
            }
            if let Some(children) = node["children"].as_array() { append(children, depth+1, lines); }
        }
    }
    let doc = super::pure("canvas.mindmap.decode", json!({"mindmap":map}))?;
    let mut lines = vec![format!("# {}",doc["title"].as_str().unwrap_or("")),String::new()];
    if let Some(nodes) = doc["nodes"].as_array() { append(nodes,0,&mut lines); }
    Ok(lines.join("\n")+"\n")
}

pub(super) fn compile_mindmap(conn: &Connection, p: &Value) -> Result<Value> {
    let id = util::optional_str(p, "mindmapId").or_else(||util::optional_str(p,"id"))
        .ok_or_else(||Error::Message("mindmapId is required".into()))?;
    let map = super::mindmap::get(conn,id)?;
    util::check_expected(p,"mindmap",id,map["updatedAt"].as_f64().unwrap_or(0.0))?;
    let content = if let Some(doc) = p.get("document") { document::validate(doc)?; doc.clone() }
        else { document::from_text(&util::optional_str(p,"markdown").map(str::to_owned).map(Ok).unwrap_or_else(||markdown_outline(&map))?) };
    let note = notes::execute(conn,"note.create",&json!({"folderId":map["folderId"],"title":map["title"],"document":content}))?;
    conn.execute("UPDATE mindmap_documents SET linked_note_id=?1,updated_at=?2 WHERE id=?3",
        params![note["id"].as_str(),util::now(),id])?;
    super::links::execute(conn,"cross-link.create",&json!({"sourceKind":"mindMap","sourceId":id,
        "targetKind":"note","targetId":note["id"],"relationType":"compiledTo"}))?;
    Ok(note)
}

pub(super) fn backlinks(conn: &Connection, p: &Value) -> Result<Value> {
    let note_id=util::optional_str(p,"noteId").or_else(||util::optional_str(p,"id"))
        .ok_or_else(||Error::Message("noteId is required".into()))?;
    let mut result=Vec::new();
    let mut statement=conn.prepare("SELECT id FROM mindmap_documents WHERE instr(upper(nodes_json),upper(?1))>0
        OR upper(linked_note_id)=upper(?1) ORDER BY updated_at DESC")?;
    let ids=statement.query_map([note_id],|row|row.get::<_,String>(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for id in ids {
        let map=super::mindmap::get(conn,&id)?;
        for node in map["nodes"].as_array().into_iter().flatten(){
            if node["linkedNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(note_id)){
                result.push(json!({"canvasId":id,"canvasTitle":map["title"],"kind":"mindmap","itemTitle":display_title(node),
                    "noteId":note_id,"topicId":node["id"]}));
            }
        }
    }
    let links=super::links::execute(conn,"cross-link.list",&json!({"kind":"note","entityId":note_id}))?;
    for link in links.as_array().into_iter().flatten(){
        if link["sourceKind"].as_str()!=Some("mindMap")||link["relationType"].as_str()!=Some("compiledTo")
            ||!link["targetId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(note_id)){continue;}
        let id=util::required_str(link,"sourceId")?;
        let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM mindmap_documents WHERE id=?1)",[id],|row|row.get(0))?;
        if !exists{continue;}
        let map=super::mindmap::get(conn,id)?;
        result.push(json!({"canvasId":id,"canvasTitle":map["title"],"kind":"mindmap","itemTitle":map["title"],"noteId":note_id}));
    }
    let diagrams=super::canvas::backlinks(conn,p)?;
    for mut binding in diagrams.as_array().into_iter().flatten().cloned(){
        binding["canvasId"]=binding["diagramId"].clone();binding["canvasTitle"]=binding["diagramTitle"].clone();
        binding["kind"]=json!("diagram");binding["itemTitle"]=binding["cellLabel"].clone();result.push(binding);
    }
    Ok(json!(result))
}
