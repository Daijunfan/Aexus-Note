use std::collections::HashMap;
use rusqlite::{params,Connection};
use serde_json::{json,Value};
use crate::{asset_files,util,Error,Result};

fn export(conn:&Connection,p:&Value)->Result<Value>{
    let diagram=super::canvas::get(conn,util::required_str(p,"id")?)?;
    let format=util::optional_str(p,"format").unwrap_or("dsl");
    let is_code=diagram["padKind"].as_str()==Some("code");
    let content=match format{
        "xml"|"drawio"=>util::required_str(&diagram,"xmlContent")?.to_owned(),
        "json"=>serde_json::to_string_pretty(&diagram)?,
        "code"=>if is_code{diagram["codeSource"].as_str().unwrap_or("").to_owned()}
            else{return Err(Error::Message("Code export is only supported for code diagram pads".into()));},
        "dsl" if is_code=>diagram["codeSource"].as_str().unwrap_or("").to_owned(),
        "dsl"|"svg"=>{
            let mut document=super::pure("canvas.xml.decode",json!({"xml":diagram["xmlContent"]}))?;
            document["title"]=diagram["title"].clone();
            let result=super::pure(if format=="svg"{"canvas.dsl.svg"}else{"canvas.dsl.format"},json!({"document":document}))?;
            util::required_str(&result,format)?.to_owned()
        }
        _=>return Err(Error::Message(format!("Unsupported diagram export format: {format}")))
    };
    let mut result=json!({"id":diagram["id"],"format":format,"content":content});
    if let Some(path)=util::optional_str(p,"path"){
        let path=util::expanded_path(path)?;
        asset_files::export_bytes(&path,content.as_bytes())?;
        result["path"]=json!(path.to_string_lossy());
    }
    Ok(result)
}

pub(super) fn import(conn:&Connection,p:&Value,client:crate::Client)->Result<Value>{
    let content=if let Some(path)=util::optional_str(p,"path"){std::fs::read_to_string(util::expanded_path(path)?)?}
        else{util::optional_str(p,"content").or_else(||util::optional_str(p,"source"))
            .or_else(||util::optional_str(p,"xmlContent")).ok_or_else(||Error::Message("path or content is required".into()))?.to_owned()};
    let content = content.strip_prefix('\u{feff}').unwrap_or(&content);
    let mut payload=p.clone();
    if content.trim_start().starts_with('<'){payload["xmlContent"]=json!(content);}
    else if content.trim_start().starts_with('{'){
        let imported:Value=serde_json::from_str(content)?;
        if let Some(xml)=imported["xmlContent"].as_str(){payload["xmlContent"]=json!(xml);}
        else{
            let encoded=super::pure("canvas.dsl.compile",json!({"document":imported,"kind":"diagram"}))?;
            payload["xmlContent"]=encoded["xml"].clone();
            if payload["title"].is_null(){payload["title"]=encoded["document"]["title"].clone();}
        }
    }else{
        let compiled=super::pure("canvas.dsl.compile",json!({"source":content,"kind":"diagram"}))?;
        payload["xmlContent"]=compiled["xml"].clone();
        if payload["title"].is_null(){payload["title"]=compiled["document"]["title"].clone();}
    }
    super::canvas::save_for(conn,&payload,true,client)
}

fn duplicate(conn:&Connection,p:&Value)->Result<Value>{
    let mut value=super::canvas::get(conn,util::required_str(p,"id")?)?;
    let is_code = value["padKind"].as_str() == Some("code");
    let xml = if is_code {
        value["xmlContent"].as_str().unwrap_or("").to_owned()
    } else {
        let mut xml=util::required_str(&value,"xmlContent")?.to_owned();
        let inspection=super::canvas_bindings::inspect(&xml)?;
        for binding in inspection["bindings"].as_array().into_iter().flatten(){
            let result=super::pure("canvas.xml.bind",json!({"xml":xml,"pageId":binding["pageId"],
                "cellId":binding["cellId"],"noteId":null}))?;
            xml=util::required_str(&result,"xml")?.to_owned();
        }
        xml
    };
    value["id"]=json!(util::new_id());
    value["title"]=json!(util::optional_str(p,"title").map(str::to_owned)
        .unwrap_or_else(||format!("{} Copy",value["title"].as_str().unwrap_or("Untitled Diagram"))));
    value["xmlContent"]=json!(xml);value["isPinned"]=json!(false);
    if let Some(object)=value.as_object_mut(){
        for key in ["sortOrder","createdAt","updatedAt","expectedUpdatedAt","bindings","directedEdges"]{object.remove(key);}
    }
    super::canvas::save(conn,&value,true)
}

fn delete(conn:&Connection,p:&Value)->Result<Value>{
    let id=util::required_str(p,"id")?;
    let old=super::canvas::get(conn,id)?;
    util::check_expected(p,"canvas",id,old["updatedAt"].as_f64().unwrap_or(0.0))?;
    let mut statement=conn.prepare("SELECT id FROM drawio_detached_notes WHERE diagram_id=?1")?;
    let owned=statement.query_map([id],|r|r.get::<_,String>(0))?.collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    if !owned.is_empty(){
        let mut statement=conn.prepare("SELECT id,xml_content FROM drawio_diagrams WHERE id<>?1 ORDER BY id")?;
        let other=statement.query_map([id],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?)))?
            .collect::<std::result::Result<Vec<_>,_>>()?;
        let mut owners=HashMap::new();
        for(diagram_id,xml)in other{
            let Ok(inspection)=super::canvas_bindings::inspect(&xml) else { continue; };
            for binding in inspection["bindings"].as_array().into_iter().flatten(){
                if let Some(note_id)=binding["noteId"].as_str(){
                    owners.entry(note_id.to_ascii_uppercase()).or_insert_with(||diagram_id.clone());
                }
            }
        }
        for note_id in owned{
            if let Some(owner)=owners.get(&note_id.to_ascii_uppercase()){
                let old=super::detached::get(conn,false,&note_id)?;
                let updated=util::next_timestamp(old["updatedAt"].as_f64().unwrap_or(0.0))?;
                conn.execute("UPDATE drawio_detached_notes SET diagram_id=?1,updated_at=?2 WHERE id=?3",params![owner,updated,note_id])?;
            } else { crate::detached_assets::remove_for_owner(conn,&note_id)?; }
        }
    }
    super::links::delete_entity(conn,"drawioDiagram",id)?;
    conn.execute("DELETE FROM drawio_diagrams WHERE id=?1",[id])?;
    Ok(json!({"deleted":true,"id":id}))
}

fn convert(conn:&Connection,p:&Value)->Result<Value>{
    let id=util::required_str(p,"id")?;
    let source_mindmap=conn.query_row("SELECT EXISTS(SELECT 1 FROM mindmap_documents WHERE id=?1)",[id],|r|r.get::<_,bool>(0))?;
    let source=if source_mindmap{
        super::pure("canvas.mindmap.decode",json!({"mindmap":super::mindmap::get(conn,id)?}))?
    }else{super::pure("canvas.xml.decode",json!({"xml":super::canvas::get(conn,id)?["xmlContent"]}))?};
    let kind=util::optional_str(p,"kind").or_else(||util::optional_str(p,"targetKind")).unwrap_or(if source_mindmap{"diagram"}else{"mindmap"});
    let mut compiled=super::pure("canvas.dsl.compile",json!({"document":source,"kind":kind}))?;
    if let Some(title)=util::optional_str(p,"title"){
        compiled["document"]["title"]=json!(title);
        compiled=super::pure("canvas.dsl.compile",json!({"document":compiled["document"],"kind":kind}))?;
    }
    if !util::bool_or(p,"save",false){return Ok(compiled);}
    let(target_kind,saved)=if kind=="mindmap"{
        let mut value=compiled["mindmap"].clone();
        if let Some(folder)=p.get("folderId"){value["folderId"]=folder.clone();}
        ("mindMap",super::mindmap::save(conn,&value,true)?)
    }else{
        ("drawioDiagram",super::canvas::save(conn,&json!({"title":compiled["document"]["title"],
            "xmlContent":compiled["xml"],"folderId":p["folderId"]}),true)?)
    };
    super::links::execute(conn,"cross-link.create",&json!({"sourceKind":if source_mindmap{"mindMap"}else{"drawioDiagram"},
        "sourceId":id,"targetKind":target_kind,"targetId":saved["id"],"relationType":"compiledTo"}))?;
    Ok(saved)
}

pub(super) fn execute(conn:&Connection,operation:&str,p:&Value)->Result<Value>{
    match operation{
        "canvas.export"=>export(conn,p),
        "canvas.import"=>import(conn,p,crate::Client::Workspace),
        "canvas.duplicate"=>duplicate(conn,p),
        "canvas.copyDraft"=>super::canvas_copy::copy(conn,p),
        "canvas.template.create"=>super::canvas_templates::create(conn,p),
        "canvas.delete"=>delete(conn,p),
        "canvas.convert"=>convert(conn,p),
        "canvas.createLinkedNote"=>super::canvas_notes::create_linked(conn,p,crate::Client::Workspace),
        "canvas.compileToNote"=>super::canvas_synthesis::compile(conn,p,&HashMap::new()),
        _=>Err(Error::Message(format!("Unknown canvas operation: {operation}")))
    }
}
