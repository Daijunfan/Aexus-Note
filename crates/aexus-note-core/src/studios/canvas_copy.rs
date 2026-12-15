//! Preserve a Pad draft atomically without sharing its detached attachment ownership.
use std::collections::{hash_map::Entry,HashMap,HashSet};
use rusqlite::Connection;
use serde_json::{json,Value};
use crate::{util,Error,Result};

pub(super) fn copy(conn:&Connection,p:&Value)->Result<Value>{
    let mut value=p.get("diagram").filter(|value|value.is_object()).cloned()
        .ok_or_else(||Error::Message("Pad draft requires a diagram object".into()))?;
    let is_code = value.get("padKind").and_then(Value::as_str) == Some("code");
    let mut xml = if is_code {
        value.get("xmlContent").and_then(Value::as_str).unwrap_or("").to_owned()
    } else {
        util::required_str(&value,"xmlContent")?.to_owned()
    };
    let snapshots=match p.get("notes"){
        None=>Vec::new(),
        Some(value)=>value.as_array().cloned()
            .ok_or_else(||Error::Message("Draft notes must be an array".into()))?,
    };
    let mut snapshot_ids=HashSet::new();
    for note in &snapshots{
        if !snapshot_ids.insert(util::required_str(note,"id")?.to_ascii_uppercase()){
            return Err(Error::Message("Draft contains duplicate detached note IDs".into()));
        }
        crate::document::validate(&note["document"])?;
    }
    let new_id=util::new_id();
    let mut copies=HashMap::new();
    if !is_code {
        let inspection=super::canvas_bindings::inspect(&xml)?;
        for binding in inspection["bindings"].as_array().into_iter().flatten(){
            let old=util::required_str(binding,"noteId")?;
            let key=old.to_ascii_uppercase();
            if let Entry::Vacant(entry)=copies.entry(key.clone()){
                let exists:bool=conn.query_row(
                    "SELECT EXISTS(SELECT 1 FROM drawio_detached_notes WHERE upper(id)=upper(?1))",
                    [old],|row|row.get(0))?;
                if !exists{
                    if snapshot_ids.contains(&key){return Err(util::not_found("Detached note",&key));}
                    continue;
                }
                let original=super::detached::get(conn,false,old)?;
                let source=util::required_str(&original,"id")?.to_owned();
                let document=snapshots.iter()
                    .find(|note|note["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(&source)))
                    .map(|note|note["document"].clone()).unwrap_or_else(||original["document"].clone());
                entry.insert((source,util::new_id(),document));
            }
            let (_,id,_)=&copies[&key];
            let rebound=super::pure("canvas.xml.bind",json!({
                "xml":xml,"pageId":binding["pageId"],"cellId":binding["cellId"],"noteId":id
            }))?;
            xml=util::required_str(&rebound,"xml")?.to_owned();
        }
    }
    value["id"]=json!(new_id);
    value["xmlContent"]=json!(xml);
    value["isPinned"]=json!(false);
    if let Some(title)=p.get("title"){value["title"]=title.clone();}
    if let Some(object)=value.as_object_mut(){
        for key in ["sortOrder","createdAt","updatedAt","expectedUpdatedAt","bindings","directedEdges"]{object.remove(key);}
    }
    let created=super::canvas::save(conn,&value,true)?;
    for(_,(source,id,mut document))in copies{
        super::detached::execute(conn,false,"create",&json!({"id":id,"diagramId":new_id,"document":document}))?;
        crate::detached_assets::clone_for_owner(conn,&source,&id,&mut document)?;
        super::detached::execute(conn,false,"update",&json!({"id":id,"document":document}))?;
    }
    Ok(created)
}
