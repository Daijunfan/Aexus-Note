//! Atomic Map duplication and draft recovery, including detached binary ownership.
use std::collections::{HashMap,HashSet};
use rusqlite::Connection;
use serde_json::{json,Value};
use crate::{util,Error,Result};

pub(super) fn copy(conn:&Connection,p:&Value,draft:bool)->Result<Value>{
    let mut value=if draft{
        p.get("map").filter(|value|value.is_object()).cloned()
            .ok_or_else(||Error::Message("Map draft requires a map object".into()))?
    }else{super::topology::get(conn,util::required_str(p,"id")?)?};
    super::topology::validate(&value["nodes"],&value["edges"])?;
    let source_id=util::required_str(&value,"id")?.to_owned();
    if !draft{
        util::check_expected(p,"topology",&source_id,value["updatedAt"].as_f64().unwrap_or(0.0))?;
    }
    let snapshots=match p.get("notes"){
        None=>Vec::new(),
        Some(value)=>value.as_array().cloned()
            .ok_or_else(||Error::Message("Draft notes must be an array".into()))?,
    };
    let mut snapshot_ids=HashSet::new();
    for note in &snapshots{
        let id=util::required_str(note,"id")?;
        if !snapshot_ids.insert(id.to_ascii_uppercase()){
            return Err(Error::Message("Draft contains duplicate detached note IDs".into()));
        }
        crate::document::validate(&note["document"])?;
    }
    let new_id=util::new_id();
    value["id"]=json!(new_id);
    value["title"]=json!(util::optional_str(p,"title").map(str::to_owned)
        .unwrap_or_else(||format!("{} Copy",value["title"].as_str().unwrap_or("Untitled Map"))));
    let mut node_ids=HashMap::new();
    let mut detached_ids=HashMap::new();
    for node in value["nodes"].as_array_mut().into_iter().flatten(){
        let old=util::required_str(node,"id")?.to_owned();
        let id=util::new_id();
        node_ids.insert(old,id.clone());node["id"]=json!(id);
        if node["noteBinding"]["kind"].as_str()==Some("detachedMapNote"){
            let old=util::required_str(&node["noteBinding"],"mapNoteId")?.to_ascii_uppercase();
            let id=detached_ids.entry(old).or_insert_with(util::new_id);
            node["noteBinding"]["mapNoteId"]=json!(id);
        }
    }
    for edge in value["edges"].as_array_mut().into_iter().flatten(){
        edge["id"]=json!(util::new_id());
        for key in ["sourceNodeId","targetNodeId"]{
            let old=util::required_str(edge,key)?;
            edge[key]=json!(node_ids.get(old)
                .ok_or_else(||Error::Message("Map edge references a missing node".into()))?);
        }
    }
    if value["mindmap"].is_object() {
        value["mindmap"]["id"] = json!(util::new_id());
        fn rewrite_topic(topic: &mut Value, detached_ids: &mut HashMap<String, String>) {
            if let Some(binding) = topic
                .get_mut("extras")
                .and_then(|e| e.get_mut("noteBinding"))
            {
                if binding["kind"].as_str() == Some("detachedMapNote") {
                    if let Some(old) = binding["mapNoteId"].as_str().map(str::to_ascii_uppercase) {
                        let new_note_id = detached_ids.entry(old).or_insert_with(util::new_id);
                        binding["mapNoteId"] = json!(new_note_id);
                    }
                }
            }
            if let Some(children) = topic.get_mut("children").and_then(Value::as_array_mut) {
                for child in children {
                    rewrite_topic(child, detached_ids);
                }
            }
        }
        if let Some(root) = value["mindmap"].get_mut("root") {
            rewrite_topic(root, &mut detached_ids);
        }
        if let Some(floating) = value["mindmap"].get_mut("floating").and_then(Value::as_array_mut) {
            for item in floating {
                rewrite_topic(item, &mut detached_ids);
            }
        }
    }
    if let Some(object)=value.as_object_mut(){
        for key in ["sortOrder","createdAt","updatedAt","expectedUpdatedAt"]{object.remove(key);}
    }
    let created=super::topology::save(conn,&value,true)?;
    for(old,id)in detached_ids{
        let original=super::detached::get(conn,true,&old)?;
        let source=util::required_str(&original,"id")?;
        let mut doc=snapshots.iter()
            .find(|snapshot|snapshot["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(source)))
            .map(|snapshot|snapshot["document"].clone()).unwrap_or_else(||original["document"].clone());
        super::detached::execute(conn,true,"create",&json!({"id":id,"mapId":new_id,"document":doc}))?;
        crate::detached_assets::clone_for_owner(conn,source,&id,&mut doc)?;
        super::detached::execute(conn,true,"update",&json!({"id":id,"document":doc}))?;
    }
    Ok(created)
}
