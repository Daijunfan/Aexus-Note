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

fn redact_fields(node:&mut Value,label:&str)->bool{
    let mut changed=false;
    if node["title"].as_str()!=Some(label){node["title"]=json!(label);changed=true;}
    for key in ["noteText","quoteText","calloutText","equationLatex","snippet","plainText","noteBody","noteTitle","projectedSpec","notes"]{
        if let Some(val)=node.get_mut(key){
            if val.as_str()!=Some(""){*val=json!("");changed=true;}
        }
    }
    for key in ["callout","equation","link"]{
        if let Some(val)=node.get_mut(key){
            if !val.is_null(){*val=Value::Null;changed=true;}
        }
    }
    for key in ["tags","labels","markers"]{
        if let Some(val)=node.get_mut(key){
            if val.as_array().is_none_or(|a|!a.is_empty()){*val=json!([]);changed=true;}
        }
    }
    if node["isRedacted"].as_bool()!=Some(true){node["isRedacted"]=json!(true);changed=true;}
    changed
}

pub(super) fn protect_topology_nodes(conn:&Connection,nodes:&mut Value)->Result<bool>{
    let mut changed=false;
    for node in nodes.as_array_mut().into_iter().flatten(){
        if !matches!(node["noteBinding"]["kind"].as_str(), Some("linkedNote" | "note")){continue;}
        if let Some(id)=node["noteBinding"]["noteId"].as_str(){
            if let Some(label)=private_note_label(conn,id)?{
                changed|=redact_fields(node,label);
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
                changed|=redact_fields(node,label);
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

pub(super) fn protect_mindmap_sheet_topics(conn:&Connection,sheet:&mut Value)->Result<bool>{
    // First collect distinct linked note IDs; skip SQL completely when none are linked.
    fn collect_ids(topic:&Value,out:&mut std::collections::HashSet<String>){
        if let Some(id)=topic.get("extras").and_then(|e|e.get("noteBinding"))
            .filter(|b|matches!(b["kind"].as_str(), Some("linkedNote" | "note")))
            .and_then(|b|b["noteId"].as_str())
        {
            out.insert(id.to_ascii_uppercase());
        }
        if let Some(children)=topic.get("children").and_then(Value::as_array){
            for child in children{collect_ids(child,out);}
        }
    }
    let mut linked_ids=std::collections::HashSet::new();
    if let Some(root)=sheet.get("root"){collect_ids(root,&mut linked_ids);}
    if let Some(floating)=sheet.get("floating").and_then(Value::as_array){
        for item in floating{collect_ids(item,&mut linked_ids);}
    }
    if linked_ids.is_empty(){return Ok(false);}

    let mut stmt=conn.prepare_cached("SELECT is_locked,is_deleted FROM notes WHERE UPPER(id)=?1")?;
    let mut states=std::collections::HashMap::with_capacity(linked_ids.len());
    for id in linked_ids{
        if let Some(state)=stmt.query_row([&id],|r|Ok((r.get::<_,bool>(0)?,r.get::<_,bool>(1)?))).optional()?{
            states.insert(id,state);
        }
    }
    fn visit(states:&std::collections::HashMap<String,(bool,bool)>,topic:&mut Value)->bool{
        let mut changed=false;
        if let Some(id)=topic.get("extras").and_then(|e|e.get("noteBinding"))
            .filter(|b|matches!(b["kind"].as_str(), Some("linkedNote" | "note")))
            .and_then(|b|b["noteId"].as_str())
        {
            let label=match states.get(&id.to_ascii_uppercase()){
                Some((true,_))=>Some("Locked Note"),
                Some((_,true))|None=>Some("Deleted Note"),
                _=>None,
            };
            if let Some(label)=label{
                changed|=redact_fields(topic,label);
            }
        }
        if let Some(children)=topic.get_mut("children").and_then(Value::as_array_mut){
            for child in children{
                changed|=visit(states,child);
            }
        }
        changed
    }
    let mut changed=false;
    if let Some(root)=sheet.get_mut("root"){
        changed|=visit(&states,root);
    }
    if let Some(floating)=sheet.get_mut("floating").and_then(Value::as_array_mut){
        for item in floating{
            changed|=visit(&states,item);
        }
    }
    Ok(changed)
}

fn redact_mindmap_sheet_topics(sheet:&mut Value,id:&str,remove_binding:bool)->bool{
    let label=if remove_binding{"Deleted Note"}else{"Locked Note"};
    fn visit(topic:&mut Value,id:&str,remove_binding:bool,label:&str)->bool{
        let mut changed=false;
        let matches=topic.get("extras").and_then(|e|e.get("noteBinding"))
            .and_then(|b|b.get("noteId")).and_then(Value::as_str)
            .is_some_and(|v|v.eq_ignore_ascii_case(id));
        if matches{
            redact_fields(topic,label);
            if remove_binding{
                if let Some(extras)=topic.get_mut("extras").and_then(Value::as_object_mut){
                    extras.insert("noteBinding".into(),json!({"kind":"none"}));
                }
            }
            changed=true;
        }
        if let Some(children)=topic.get_mut("children").and_then(Value::as_array_mut){
            for child in children{
                changed|=visit(child,id,remove_binding,label);
            }
        }
        changed
    }
    let mut changed=false;
    if let Some(root)=sheet.get_mut("root"){
        changed|=visit(root,id,remove_binding,label);
    }
    if let Some(floating)=sheet.get_mut("floating").and_then(Value::as_array_mut){
        for item in floating{
            changed|=visit(item,id,remove_binding,label);
        }
    }
    changed
}

fn redact_maps(conn:&Connection,id:&str,remove_binding:bool)->Result<()>{
    let mut statement=conn.prepare("SELECT id,nodes_json,mindmap_json,updated_at FROM topology_maps WHERE instr(upper(nodes_json),upper(?1))>0 OR instr(upper(coalesce(mindmap_json,'')),upper(?1))>0")?;
    let maps=statement.query_map([id],|r|Ok((r.get::<_,String>(0)?,super::parse_json(r,1)?,r.get::<_,Option<String>>(2)?,r.get::<_,f64>(3)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(map_id,mut nodes,mindmap_raw,updated)in maps{
        let mut changed=false;
        for node in nodes.as_array_mut().into_iter().flatten(){
            if node["noteBinding"]["noteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)){
                redact_fields(node,"Locked Note");
                if remove_binding{node["noteBinding"]=json!({"kind":"none"});}
                changed=true;
            }
        }
        let mut mindmap_changed=false;
        let mut next_mindmap_str=mindmap_raw.clone();
        if let Some(raw)=mindmap_raw.as_deref(){
            if let Ok(mut sheet)=serde_json::from_str::<Value>(raw){
                if redact_mindmap_sheet_topics(&mut sheet,id,remove_binding){
                    next_mindmap_str=Some(serde_json::to_string(&sheet)?);
                    mindmap_changed=true;
                }
            }
        }
        if changed||mindmap_changed{
            conn.execute("UPDATE topology_maps SET nodes_json=?1,mindmap_json=?2,updated_at=?3 WHERE id=?4",
                params![serde_json::to_string(&nodes)?,next_mindmap_str,util::next_timestamp(updated)?,map_id])?;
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
    // A cached paragraph excerpt must not survive encryption as plaintext.
    conn.execute("UPDATE pad_element_bindings SET element_label='',updated_at=max(updated_at+0.000001,?2)
        WHERE upper(note_id)=upper(?1) AND EXISTS(SELECT 1 FROM notes WHERE id=?1 AND is_locked=1)",
        params![id,util::now()])?;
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
