use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Result};

pub(super) fn private_note_label(conn:&Connection,id:&str)->Result<Option<&'static str>>{
    let state=conn.query_row("SELECT is_locked,is_deleted FROM notes WHERE upper(id)=upper(?1)",
        [id],|r|Ok((r.get::<_,bool>(0)?,r.get::<_,bool>(1)?))).optional()?;
    Ok(match state{
        Some((true,_))=>Some("Locked Note"),
        Some((_,true))|None=>Some("Deleted Note"),
        _=>None
    })
}

fn redact_fields(node:&mut Value,label:&str){
    node["title"]=json!(label);
    for key in ["noteText","quoteText","calloutText","equationLatex","snippet","plainText","noteBody","noteTitle","projectedSpec"]{
        if node.get(key).is_some(){node[key]=json!("");}
    }
    for key in ["tags","labels"]{if node.get(key).is_some(){node[key]=json!([]);}}
    node["isRedacted"]=json!(true);
}

pub(super) fn protect_topology_nodes(conn:&Connection,nodes:&mut Value)->Result<bool>{
    let mut changed=false;
    for node in nodes.as_array_mut().into_iter().flatten(){
        if node["noteBinding"]["kind"].as_str()!=Some("linkedNote"){continue;}
        if let Some(id)=node["noteBinding"]["noteId"].as_str(){
            if let Some(label)=private_note_label(conn,id)?{
                let before=node.clone();
                redact_fields(node,label);
                changed|=*node!=before;
            }
        }
    }
    Ok(changed)
}

pub(super) fn protect_mindmap_nodes(conn:&Connection,nodes:&mut Value)->Result<bool>{
    let mut changed=false;
    for node in nodes.as_array_mut().into_iter().flatten(){
        if let Some(id)=node["linkedNoteId"].as_str(){
            if let Some(label)=private_note_label(conn,id)?{
                let before=node.clone();
                redact_fields(node,label);
                changed|=*node!=before;
            }
        }
    }
    Ok(changed)
}

pub(super) fn protect_canvas(conn:&Connection,xml:&str)->Result<(String,bool)>{
    let mut statement=conn.prepare_cached("SELECT id FROM notes WHERE is_locked=1 OR is_deleted=1")?;
    let ids=statement.query_map([],|r|r.get::<_,String>(0))?.collect::<std::result::Result<Vec<_>,_>>()?;
    if ids.is_empty(){return Ok((xml.to_owned(),false));}
    let result=super::pure("canvas.xml.redact",json!({"xml":xml,"noteIds":ids,"removeBindings":false}))?;
    let cleaned=util::required_str(&result,"xml")?.to_owned();
    let changed=cleaned!=xml;
    Ok((cleaned,changed))
}

fn redact_diagrams(conn:&Connection,id:&str,remove_binding:bool)->Result<()>{
    let mut statement=conn.prepare(
        "SELECT id,xml_content,updated_at FROM drawio_diagrams
         WHERE instr(upper(xml_content),upper(?1))>0
            OR id IN (SELECT diagram_id FROM drawio_node_bindings WHERE upper(note_id)=upper(?1))
            OR (length(xml_content) - length(replace(xml_content, '<diagram', ''))) / 8
             > (length(xml_content) - length(replace(xml_content, '<mxGraphModel', ''))) / 13",
    )?;
    let diagrams=statement.query_map([id],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?,r.get::<_,f64>(2)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(diagram_id,xml,updated)in diagrams{
        let result=super::pure("canvas.xml.redact",json!({"xml":xml,"noteIds":[id],"removeBindings":remove_binding}))?;
        let cleaned=util::required_str(&result,"xml")?;
        let had_binding=conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM drawio_node_bindings WHERE diagram_id=?1 AND upper(note_id)=upper(?2))",
            params![diagram_id,id],|r|r.get::<_,bool>(0))?;
        if cleaned!=xml||had_binding{
            conn.execute("UPDATE drawio_diagrams SET xml_content=?1,svg_preview=NULL,updated_at=?2 WHERE id=?3",
                params![cleaned,util::next_timestamp(updated)?,diagram_id])?;
        }
    }
    if remove_binding{
        conn.execute("DELETE FROM drawio_node_bindings WHERE upper(note_id)=upper(?1)",[id])?;
    }else{
        conn.execute("UPDATE drawio_node_bindings SET cell_label='Locked Note',updated_at=?1 WHERE upper(note_id)=upper(?2)",
            params![util::now(),id])?;
    }
    Ok(())
}

fn redact_maps(conn:&Connection,id:&str,remove_binding:bool)->Result<()>{
    let mut statement=conn.prepare("SELECT id,nodes_json,updated_at FROM topology_maps WHERE instr(upper(nodes_json),upper(?1))>0")?;
    let maps=statement.query_map([id],|r|Ok((r.get::<_,String>(0)?,super::parse_json(r,1)?,r.get::<_,f64>(2)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(map_id,mut nodes,updated)in maps{
        let mut changed=false;
        for node in nodes.as_array_mut().into_iter().flatten(){
            if node["noteBinding"]["noteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)){
                redact_fields(node,"Locked Note");
                if remove_binding{node["noteBinding"]=json!({"kind":"none"});}
                changed=true;
            }
        }
        if changed{
            conn.execute("UPDATE topology_maps SET nodes_json=?1,updated_at=?2 WHERE id=?3",
                params![serde_json::to_string(&nodes)?,util::next_timestamp(updated)?,map_id])?;
        }
    }
    let mut statement=conn.prepare("SELECT id,nodes_json,linked_note_id,updated_at FROM mindmap_documents
        WHERE instr(upper(nodes_json),upper(?1))>0 OR upper(linked_note_id)=upper(?1)")?;
    let maps=statement.query_map([id],|r|Ok((r.get::<_,String>(0)?,super::parse_json(r,1)?,r.get::<_,Option<String>>(2)?,r.get::<_,f64>(3)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(map_id,mut nodes,linked,updated)in maps{
        let mut changed=false;
        for node in nodes.as_array_mut().into_iter().flatten(){
            if node["linkedNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)){
                redact_fields(node,"Locked Note");
                if remove_binding{node["linkedNoteId"]=Value::Null;}
                changed=true;
            }
        }
        if changed||linked.as_deref().is_some_and(|value|value.eq_ignore_ascii_case(id)){
            conn.execute("UPDATE mindmap_documents SET nodes_json=?1,updated_at=?2,
                title=CASE WHEN upper(linked_note_id)=upper(?4) THEN 'Locked Note' ELSE title END,
                linked_note_id=CASE WHEN ?5 AND upper(linked_note_id)=upper(?4) THEN NULL ELSE linked_note_id END WHERE id=?3",
                params![serde_json::to_string(&nodes)?,util::next_timestamp(updated)?,map_id,id,remove_binding])?;
        }
    }
    Ok(())
}

pub(crate) fn redact_note(conn:&Connection,id:&str)->Result<()>{
    redact_diagrams(conn,id,false)?;
    redact_maps(conn,id,false)
}

pub(crate) fn remove_note_references(conn:&Connection,id:&str)->Result<()>{
    redact_diagrams(conn,id,true)?;
    redact_maps(conn,id,true)?;
    super::links::delete_entity(conn,"note",id)
}

pub(super) fn remove_detached_references(conn:&Connection,id:&str)->Result<()>{
    // Pad-owned notes use the same aexusNoteId XML attribute, but never a notes FK.
    redact_diagrams(conn,id,true)
}
