use super::{required,store,string};
use crate::{Error,Result};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json,Value};

pub(crate) fn unwrap_entity(payload:&Value,key:&str)->Result<Value>{
    if !payload.is_object(){return Err(Error::Message("Expected an object payload".into()));}
    let Some(inner)=payload.get(key) else{return Ok(payload.clone());};
    if !inner.is_object(){return Err(Error::Message(format!("{key} must be an object")));}
    if matches!(key,"item"|"database") && inner.get(key).is_some() {
        return Err(Error::Message(format!("Unexpected nested {key} wrapper")));
    }
    let mut value=inner.clone();
    if key == "database" && value.get("parentNoteId").is_none() {
        if let Some(owner) = payload.get("parentNoteId") { value["parentNoteId"] = owner.clone(); }
    }
    for field in ["id","databaseId","pageId","itemId","viewId","tabId","activate","expectedUpdatedAts"]{
        if value.get(field).is_none(){
            if let Some(outer)=payload.get(field){value[field]=outer.clone();}
        }
    }
    let outer=payload.get("expectedUpdatedAt");
    let nested=value.get("expectedUpdatedAt");
    for token in [outer,nested].into_iter().flatten(){
        if token.as_f64().is_none_or(|n|!n.is_finite()){
            return Err(Error::Message("expectedUpdatedAt must be a finite JSON number".into()));
        }
    }
    if let (Some(outer),Some(nested))=(outer,nested){
        if outer.as_f64()!=nested.as_f64(){return Err(Error::Message("Conflicting outer and nested expectedUpdatedAt values".into()));}
    }
    if let Some(token)=outer{value["expectedUpdatedAt"]=token.clone();}
    Ok(value)
}

pub(crate) fn strip_token(value:&mut Value){
    if let Some(object)=value.as_object_mut(){object.remove("expectedUpdatedAt");}
}

pub(crate) fn check(conn:&Connection,payload:&Value,entity:&str,id:&str)->Result<()>{
    if payload.get("expectedUpdatedAt").is_none(){return Ok(());}
    let table=match entity{"page"=>"block_pages","note"=>"notes","database"=>"workspace_databases","item"=>"workspace_items",
        _=>return Err(Error::Message(format!("Unsupported version owner: {entity}")))};
    let actual=conn.query_row(&format!("SELECT updated_at FROM {table} WHERE id=?1"),[id],|row|row.get::<_,f64>(0))
        .optional()?
        .ok_or_else(||Error::Message(format!("{entity} not found: {id}")))?;
    crate::util::check_expected(payload,entity,id,actual)
}

pub(super) fn workspace(conn:&Connection,operation:&str,payload:&Value)->Result<()>{
    if matches!(operation,"workspace.item.reorder"|"workspace.items.reorder"){
        if payload.get("expectedUpdatedAt").is_some(){
            return Err(Error::Message("A multi-item reorder uses expectedUpdatedAts keyed by item id".into()));
        }
        // The reorder validates every supplied token against the single
        // snapshot used to build its write order, before the first UPDATE.
        return Ok(());
    }
    if payload.get("expectedUpdatedAt").is_none(){return Ok(());}
    let suffix=operation.rsplit('.').next().unwrap_or("");
    if matches!(suffix,"get"|"list")||operation.starts_with("workspace.export")||
        matches!(operation,"workspace.query"|"workspace.formula.evaluate"|"workspace.summary"){return Ok(());}
    if matches!(operation,"workspace.database.create"|"workspace.item.create"){
        return Err(Error::Message("expectedUpdatedAt applies to existing entities, not creation".into()));
    }
    // Match each handler's write target. Subtasks and timelines use itemId,
    // while editing/deleting an item or database uses its own id.
    if matches!(operation,"workspace.item.update"|"workspace.item.move"|"workspace.item.complete"|"workspace.item.delete"){
        check(conn,payload,"item",required(payload,"id")?)
    }else if operation.starts_with("workspace.item.subtask.")||operation.starts_with("workspace.subtask.")||operation=="workspace.timeline.update"{
        let id=string(payload,"itemId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing itemId".into()))?;
        check(conn,payload,"item",id)
    }else if matches!(operation,"workspace.database.update"|"workspace.database.delete"){
        check(conn,payload,"database",required(payload,"id")?)
    }else if operation.starts_with("workspace."){
        check(conn,payload,"database",super::database_id(payload)?)
    }else{Ok(())}
}

pub(crate) fn pages(conn:&Connection,operation:&str,payload:&Value)->Result<()>{
    if payload.get("expectedUpdatedAt").is_none(){return Ok(());}
    if matches!(operation,"pages.get"|"pages.list"|"pages.todos"|"pages.export"|"pages.template.list"|"blocks.synced.references"){return Ok(());}
    let id=if operation=="pages.template.apply"{
        string(payload,"targetPageId").ok_or_else(||Error::Message("A template creation has no target version; use targetPageId for a versioned replacement".into()))?
    }else if operation=="blocks.synced.update"{
        required(payload,"sourceId")?
    }else if operation=="pages.fromNote"{
        let id=string(payload,"noteId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing noteId".into()))?;
        return check(conn,payload,"note",id);
    }else if operation=="pages.create"{
        return Err(Error::Message("expectedUpdatedAt applies to an existing page".into()));
    }else if matches!(operation,"pages.update"|"blocks.update"|"pages.convertToNote"|"pages.toMindmap"){
        required(payload,"id")?
    }else if operation=="blocks.synced.link"{
        string(payload,"pageId").or_else(||string(payload,"targetPageId"))
            .ok_or_else(||Error::Message("Missing pageId".into()))?
    }else{
        string(payload,"pageId").or_else(||string(payload,"id"))
            .ok_or_else(||Error::Message("Missing pageId".into()))?
    };
    check(conn,payload,"page",id)
}

pub(super) fn patch_item(conn:&Connection,existing:Value,patch:&Value)->Result<Value>{
    let mut value=super::merge(existing.clone(),patch);
    let mut properties=super::wire::property_values(existing.get("propertyValues").unwrap_or(&json!({})))?;
    for key in ["propertyValues","propertyValuesPatch"]{
        if let Some(incoming)=patch.get(key){
            let map=if key=="propertyValuesPatch"{
                incoming.as_object().cloned().ok_or_else(||Error::Message("propertyValuesPatch must be an object".into()))?
            }else{super::wire::property_values(incoming)?.as_object().cloned().unwrap_or_default()};
            for (id,property) in map{
                super::wire::uuid(&id,"property key")?;
                if key=="propertyValuesPatch"&&property.is_null(){
                    if let Some(map)=properties.as_object_mut(){map.remove(&id);}
                }else{
                    super::wire::property_value(&property)?;
                    properties[&id]=property;
                }
            }
        }
    }
    if let Some(removals)=patch.get("removePropertyValueKeys"){
        let removals=removals.as_array().ok_or_else(||Error::Message("removePropertyValueKeys must be an array".into()))?;
        for id in removals{
            let id=id.as_str().ok_or_else(||Error::Message("Property removal keys must be UUID strings".into()))?;
            super::wire::uuid(id,"property key")?;
            if let Some(map)=properties.as_object_mut(){map.remove(id);}
        }
    }
    value["propertyValues"]=properties;
    if patch.get("propertyAssignments").is_some(){
        let database=store::database(conn,required(&value,"databaseId")?)?;
        super::wire::assign_properties(&mut value,patch,&database)?;
    }
    if let Some(map)=value.as_object_mut(){
        for key in ["propertyValuesPatch","removePropertyValueKeys","propertyAssignments","expectedUpdatedAt"]{map.remove(key);}
    }
    Ok(value)
}

pub(crate) fn next_timestamp(previous:f64)->f64{
    crate::util::now().max(previous+0.000_001)
}

