use std::collections::{HashMap,HashSet};
use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Error,Result};

pub(super) fn inspect(xml:&str)->Result<Value>{
    super::pure("canvas.xml.inspect",json!({"xml":xml}))
}

pub(super) fn apply_captions(bindings:&mut Value,captions:&Value)->Result<()>{
    fn key(row:&Value)->Option<(&str,&str,&str)>{
        Some((row["pageId"].as_str()?,row["cellId"].as_str()?,row["noteId"].as_str()?))
    }
    let captions=captions.as_array().ok_or_else(||Error::Message("bindings must be an array".into()))?;
    let labels:HashMap<_,_>=captions.iter().filter_map(|row|Some((key(row)?,row["cellLabel"].as_str()?))).collect();
    for row in bindings.as_array_mut().into_iter().flatten(){
        if let Some(label)=key(row).and_then(|key|labels.get(&key)).filter(|label|!label.is_empty()){
            row["cellLabel"]=json!(label);
        }
    }
    Ok(())
}

pub(super) fn list(conn:&Connection,p:&Value)->Result<Value>{
    let mut statement=conn.prepare_cached("SELECT b.diagram_id,b.page_id,b.page_name,b.cell_id,
        CASE WHEN n.is_locked=1 THEN 'Locked Note' WHEN n.is_deleted=1 THEN 'Deleted Note' ELSE b.cell_label END,
        b.note_id,b.updated_at,d.updated_at,d.title,d.accent_hex FROM drawio_node_bindings b JOIN notes n ON n.id=b.note_id
        JOIN drawio_diagrams d ON d.id=b.diagram_id
        WHERE (?1 IS NULL OR b.diagram_id=?1) AND (?2 IS NULL OR upper(b.note_id)=upper(?2))
        ORDER BY b.page_name,b.cell_label")?;
    let rows=statement.query_map(params![util::optional_str(p,"diagramId"),util::optional_str(p,"noteId")],|r|Ok(json!({
        "diagramId":r.get::<_,String>(0)?,"pageId":r.get::<_,String>(1)?,"pageName":r.get::<_,String>(2)?,
        "cellId":r.get::<_,String>(3)?,"cellLabel":r.get::<_,String>(4)?,"noteId":r.get::<_,String>(5)?,
        "updatedAt":r.get::<_,f64>(6)?,"diagramUpdatedAt":r.get::<_,f64>(7)?,
        "diagramTitle":r.get::<_,String>(8)?,"diagramAccentHex":r.get::<_,String>(9)?
    })))?.collect::<std::result::Result<Vec<_>,_>>()?;
    Ok(json!(rows))
}

pub(super) fn has_private(conn:&Connection,bindings:&Value)->Result<bool>{
    for binding in bindings.as_array().into_iter().flatten(){
        if let Some(id)=binding["noteId"].as_str(){
            let protected=conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE upper(id)=upper(?1) AND (is_locked=1 OR is_deleted=1))",
                [id],|r|r.get::<_,bool>(0))?;
            if protected{return Ok(true);}
        }
    }
    Ok(false)
}

pub(super) fn replace(conn:&Connection,id:&str,bindings:&Value)->Result<()>{
    let bindings=bindings.as_array().ok_or_else(||Error::Message("bindings must be an array".into()))?;
    conn.execute("DELETE FROM drawio_node_bindings WHERE diagram_id=?1",[id])?;
    for binding in bindings{
        let note_id=util::required_str(binding,"noteId")?;
        let state=conn.query_row("SELECT id,is_locked,is_deleted FROM notes WHERE upper(id)=upper(?1)",
            [note_id],|r|Ok((r.get::<_,String>(0)?,r.get::<_,bool>(1)?,r.get::<_,bool>(2)?))).optional()?;
        let Some((note_id,locked,deleted))=state else{continue};
        let label=if locked{"Locked Note"}else if deleted{"Deleted Note"}else{util::optional_str(binding,"cellLabel").unwrap_or("")};
        conn.execute("INSERT INTO drawio_node_bindings(diagram_id,page_id,page_name,cell_id,cell_label,note_id,updated_at)
            VALUES(?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(diagram_id,page_id,cell_id) DO UPDATE SET
            page_name=excluded.page_name,cell_label=excluded.cell_label,note_id=excluded.note_id,updated_at=excluded.updated_at",
            params![id,util::required_str(binding,"pageId")?,util::optional_str(binding,"pageName").unwrap_or("Page-1"),
                util::required_str(binding,"cellId")?,label,note_id,util::now()])?;
    }
    Ok(())
}

fn pairs(edges:&Value)->Result<HashSet<(String,String)>>{
    let edges=edges.as_array().ok_or_else(||Error::Message("directedEdges must be an array".into()))?;
    let mut result=HashSet::new();
    for edge in edges{
        let source=util::required_str(edge,"sourceNoteId")?.to_uppercase();
        let target=util::required_str(edge,"targetNoteId")?.to_uppercase();
        if source!=target{result.insert((source,target));}
    }
    Ok(result)
}

pub(super) fn synchronize_edges(conn:&Connection,id:&str,previous:&Value,next:&Value)->Result<()>{
    let previous=pairs(previous)?;
    let next=pairs(next)?;
    for(source,target)in next.difference(&previous){
        super::note_projection::update_link(conn,source,target,true)?;
    }
    let removed:HashSet<_>=previous.difference(&next).cloned().collect();
    if removed.is_empty(){return Ok(());}
    let mut statement=conn.prepare("SELECT xml_content FROM drawio_diagrams WHERE id<>?1 AND sync_edges_to_links=1 AND coalesce(pad_kind,'drawio')<>'code' AND edge_count>0")?;
    let other_xml=statement.query_map([id],|r|r.get::<_,String>(0))?.collect::<std::result::Result<Vec<_>,_>>()?;
    let mut elsewhere=HashSet::new();
    for xml in other_xml{
        if let Ok(inspected)=inspect(&xml){elsewhere.extend(pairs(&inspected["directedEdges"])?);}
    }
    for(source,target)in removed.difference(&elsewhere){
        super::note_projection::update_link(conn,source,target,false)?;
    }
    Ok(())
}

pub(super) fn execute(conn:&Connection,operation:&str,p:&Value)->Result<Value>{
    execute_for(conn, operation, p, crate::Client::Workspace)
}

pub(super) fn execute_for(conn:&Connection,operation:&str,p:&Value,client:crate::Client)->Result<Value>{
    if operation=="canvas.binding.list"{return list(conn,p);}
    if !matches!(operation,"canvas.binding.set"|"canvas.binding.create"|"canvas.binding.update"|"canvas.binding.delete"){
        return Err(Error::Message(format!("Unknown canvas binding operation: {operation}")));
    }
    let diagram_id=util::required_str(p,"diagramId")?;
    let page_id=util::required_str(p,"pageId")?;
    let cell_id=util::required_str(p,"cellId")?;
    let deleting=operation=="canvas.binding.delete";
    let note_id=if deleting{None}else{Some(util::required_str(p,"noteId")?)};
    let mut title=util::optional_str(p,"noteTitle").or_else(||util::optional_str(p,"cellLabel")).unwrap_or("").to_owned();
    if let Some(note_id)=note_id{
        let known=conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE upper(id)=upper(?1))
            OR EXISTS(SELECT 1 FROM drawio_detached_notes WHERE upper(id)=upper(?1))",[note_id],|r|r.get::<_,bool>(0))?;
        if !known{return Err(util::not_found("Bound note",note_id));}
        let state=conn.query_row("SELECT title,is_locked,is_deleted FROM notes WHERE upper(id)=upper(?1)",[note_id],
            |r|Ok((r.get::<_,String>(0)?,r.get::<_,bool>(1)?,r.get::<_,bool>(2)?))).optional()?;
        if let Some((note_title,locked,deleted))=state{
            if locked{title="Locked Note".into();}else if deleted{title="Deleted Note".into();}else if title.is_empty(){title=note_title;}
        }
    }
    let diagram=super::canvas::get(conn,diagram_id)?;
    let result=super::pure("canvas.xml.bind",json!({"xml":diagram["xmlContent"],"pageId":page_id,"cellId":cell_id,
        "noteId":note_id,"noteTitle":title}))?;
    let mut update=json!({"id":diagram_id,"xmlContent":result["xml"],"svgPreview":null});
    if let Some(expected)=p.get("expectedUpdatedAt"){update["expectedUpdatedAt"]=expected.clone();}
    let updated=super::canvas::save_for(conn,&update,false,client)?;
    if deleting{Ok(json!({"deleted":true,"diagramId":diagram_id,"pageId":page_id,"cellId":cell_id,
        "diagramUpdatedAt":updated["updatedAt"]}))}
    else{
        let result=list(conn,&json!({"diagramId":diagram_id}))?;
        if let Some(binding)=result.as_array().into_iter().flatten().find(|binding|
            binding["pageId"].as_str()==Some(page_id)&&binding["cellId"].as_str()==Some(cell_id)){return Ok(binding.clone());}
        let inspected=inspect(util::required_str(&updated,"xmlContent")?)?;
        let mut binding=inspected["bindings"].as_array().into_iter().flatten().find(|binding|
            binding["pageId"].as_str()==Some(page_id)&&binding["cellId"].as_str()==Some(cell_id)).cloned()
            .ok_or_else(||Error::Message("The requested cell binding was not persisted".into()))?;
        binding["diagramId"]=json!(diagram_id);binding["updatedAt"]=updated["updatedAt"].clone();
        binding["diagramUpdatedAt"]=updated["updatedAt"].clone();
        Ok(binding)
    }
}
