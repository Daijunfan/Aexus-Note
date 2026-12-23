//! Validation keeps original objects so future fields survive round trips.
mod cli;
pub(super) use cli::assign_properties;

use super::{required,string};
use crate::{Error,Result};
use serde_json::{json,Value};
use std::collections::HashSet;

pub(super) const TYPES:[&str;7]=["text","number","select","multiSelect","date","checkbox","url"];

pub(crate) fn uuid(id:&str,label:&str)->Result<()>{
    uuid::Uuid::parse_str(id).map(|_|()).map_err(|_|Error::Message(format!("{label} must be a UUID")))
}

pub(super) fn object(value:&Value,label:&str)->Result<()>{
    if !value.is_object(){return Err(Error::Message(format!("{label} must be an object")));}Ok(())
}

pub(super) fn fields(value:&Value,strings:&[&str],booleans:&[&str],numbers:&[&str],nullable:&[&str])->Result<()>{
    for key in strings{
        if let Some(field)=value.get(*key){
            if !(field.is_string()||field.is_null()&&nullable.contains(key)){return Err(Error::Message(format!("{key} must be a string")));}
        }
    }
    for key in booleans{
        if value.get(*key).is_some_and(|field|!field.is_boolean()){return Err(Error::Message(format!("{key} must be a boolean")));}
    }
    for key in numbers{
        if let Some(field)=value.get(*key){
            if !(field.as_f64().is_some_and(f64::is_finite)||field.is_null()&&nullable.contains(key)){
                return Err(Error::Message(format!("{key} must be a finite number")));
            }
        }
    }
    Ok(())
}

pub(super) fn integers(value:&Value,keys:&[&str],nullable:&[&str])->Result<()>{
    for key in keys{
        if let Some(field)=value.get(*key){
            if !(field.as_i64().is_some()||field.is_null()&&nullable.contains(key)){
                return Err(Error::Message(format!("{key} must be an integer")));
            }
        }
    }
    Ok(())
}

pub(crate) fn property_values(raw:&Value)->Result<Value>{
    let result=if let Some(entries)=raw.as_array(){
        let (pairs,remainder)=entries.as_chunks::<2>();
        if !remainder.is_empty(){return Err(Error::Message("Legacy propertyValues requires alternating key/value pairs".into()));}
        let mut map=serde_json::Map::new();
        for pair in pairs{
            let key=pair[0].as_str().ok_or_else(||Error::Message("Property keys must be UUID strings".into()))?;
            uuid(key,"property key")?;
            if map.insert(key.to_owned(),pair[1].clone()).is_some(){return Err(Error::Message(format!("Duplicate property key: {key}")));}
        }
        Value::Object(map)
    }else if raw.is_object(){raw.clone()}else{return Err(Error::Message("propertyValues must be an object or a legacy key/value array".into()));};
    for (id,value) in result.as_object().into_iter().flatten(){uuid(id,"property key")?;property_value(value)?;}
    Ok(result)
}

pub(crate) fn property_value(value:&Value)->Result<()>{
    object(value,"PropertyValue")?;
    let cases=TYPES.iter().filter(|kind|value.get(**kind).is_some()).copied().collect::<Vec<_>>();
    if cases.len()!=1{return Err(Error::Message("PropertyValue must contain exactly one recognized typed enum case".into()));}
    // Native PropertyValue is independently typed; columns may contain heterogeneous values.
    let kind=cases[0];
    let payload=&value[kind];object(payload,"PropertyValue associated payload")?;
    let value=payload.get("_0").unwrap_or(&Value::Null);
    let valid=match kind{
        "text"|"url"=>value.is_string(),
        "number"=>value.as_f64().is_some_and(f64::is_finite),
        "checkbox"=>value.is_boolean(),
        "date"=>value.is_null()||value.as_f64().is_some_and(f64::is_finite),
        "select"=>value.is_null()||value.as_str().is_some_and(|id|uuid::Uuid::parse_str(id).is_ok()),
        "multiSelect"=>value.as_array().is_some_and(|ids|ids.iter().all(|id|id.as_str().is_some_and(|id|uuid::Uuid::parse_str(id).is_ok()))),
        _=>false
    };
    if !valid{return Err(Error::Message(format!("Invalid associated value for PropertyValue.{kind}")));}
    Ok(())
}

fn identifiers(value:&Value,keys:&[&str])->Result<()>{
    for key in keys{
        if let Some(id)=value.get(*key){
            if id.is_null(){continue;}
            uuid(id.as_str().ok_or_else(||Error::Message(format!("{key} must be a UUID string")))?,key)?;
        }
    }
    Ok(())
}

pub(super) fn database(input:&Value)->Result<Value>{
    object(input,"database")?;
    let mut result=input.clone();
    fields(input,&["title","icon","colorHex","defaultView","defaultViewType"],&[],&["createdAt","updatedAt"],&[])?;
    identifiers(input,&["id","folderId","parentPageId","parentNoteId"])?;
    if let Some(columns)=input.get("columns"){
        let columns=columns.as_array().ok_or_else(||Error::Message("columns must be an array".into()))?;
        let mut normalized=Vec::new();let mut seen=HashSet::new();
        for (index,column) in columns.iter().enumerate(){
            let mut column=if let Some(name)=column.as_str(){json!({"name":name})}else{column.clone()};
            object(&column,"column")?;
            if column.get("id").is_none(){column["id"]=json!(crate::util::new_id());}
            let id=required(&column,"id")?;uuid(id,"column id")?;
            if !seen.insert(id.to_uppercase()){return Err(Error::Message("Duplicate workspace column id".into()));}
            fields(&column,&["name","colorHex"],&["isCompletedStage","isDefaultNewItemStage"],&[],&[])?;
            integers(&column,&["sortOrder","wipLimit"],&["wipLimit"])?;
            if column.get("name").is_none(){column["name"]=json!("New Stage");}
            for (key,value) in [("colorHex",json!("#8E8E93")),("sortOrder",json!(index)),("isCompletedStage",json!(false)),("isDefaultNewItemStage",json!(false))]{
                if column.get(key).is_none(){column[key]=value;}
            }
            normalized.push(column);
        }
        result["columns"]=Value::Array(normalized);
    }
    let mut properties=if let Some(properties)=input.get("properties"){
        properties.as_array().cloned().ok_or_else(||Error::Message("properties must be an array".into()))?
    }else{Vec::new()};
    if let Some(specs)=input.get("propertySpecs"){cli::append_schemas(&mut properties,specs)?;}
    if input.get("properties").is_some()||input.get("propertySpecs").is_some(){
        let mut ids=HashSet::new();
        for property in &mut properties{
            object(property,"property schema")?;
            if property.get("id").is_none(){property["id"]=json!(crate::util::new_id());}
            let id=required(property,"id")?;uuid(id,"property id")?;
            if !ids.insert(id.to_uppercase()){return Err(Error::Message("Duplicate property id".into()));}
            if !property.get("name").is_some_and(Value::is_string){
                return Err(Error::Message("Property name must be a string".into()));
            }
            let kind=required(property,"type")?;
            if !TYPES.contains(&kind){return Err(Error::Message(format!("Unknown property type: {kind}")));}
            fields(property,&["name","type"],&["isVisibleInTable","isVisibleInCard"],&[],&[])?;
            let mut options=if let Some(options)=property.get("options"){
                options.as_array().cloned().ok_or_else(||Error::Message("Property options must be an array".into()))?
            }else{Vec::new()};
            let mut option_ids=HashSet::new();
            for option in &mut options{
                object(option,"property option")?;
                if option.get("id").is_none(){option["id"]=json!(crate::util::new_id());}
                let id=required(option,"id")?;uuid(id,"option id")?;
                if !option_ids.insert(id.to_uppercase()){return Err(Error::Message("Duplicate property option id".into()));}
                if !option.get("label").is_some_and(Value::is_string){
                    return Err(Error::Message("Property option label must be a string".into()));
                }
                fields(option,&["label","colorHex"],&[],&[],&[])?;
                if option.get("colorHex").is_none(){option["colorHex"]=json!("#007AFF");}
            }
            property["options"]=Value::Array(options);
            for (key,value) in [("isVisibleInTable",json!(true)),("isVisibleInCard",json!(false))]{
                if property.get(key).is_none(){property[key]=value;}
            }
        }
        result["properties"]=Value::Array(properties);
    }
    if let Some(views)=input.get("views"){
        let views=views.as_array().ok_or_else(||Error::Message("views must be an array".into()))?;
        let mut normalized=Vec::new();
        for view in views{
            object(view,"view")?;let mut view=view.clone();
            if view.get("id").is_none(){view["id"]=json!(crate::util::new_id());}
            identifiers(&view,&["id","filterPropertyId"])?;
            if string(&view,"type")==Some("reminders"){view["type"]=json!("list");}
            let kind=required(&view,"type")?;
            if !["list","board","table","calendar","gallery"].contains(&kind){return Err(Error::Message(format!("Invalid legacy view type: {kind}")));}
            fields(&view,&["name","filterValue","sortKey"],&["sortAscending","showCompleted"],&[],&["filterValue","sortKey"])?;
            if view.get("name").is_none(){view["name"]=json!(kind);}
            for key in ["sortAscending","showCompleted"]{if view.get(key).is_none(){view[key]=json!(true);}}
            normalized.push(view);
        }
        result["views"]=Value::Array(normalized);
    }
    if let Some(config)=input.get("advancedConfig"){config_value(config)?;}
    if let Some(object)=result.as_object_mut(){object.remove("propertySpecs");object.remove("expectedUpdatedAt");}
    Ok(result)
}

pub(super) fn item(value:&Value)->Result<()>{
    object(value,"item")?;
    identifiers(value,&["id","databaseId","columnId","linkedNoteId","linkedChecklistItemId"])?;
    fields(value,&["title","notes","coverColorHex"],&["isCompleted","isFlagged","hasTime"],&["sortOrder","priority","createdAt","updatedAt","dueDate","completedAt"],&["coverColorHex","dueDate","completedAt"])?;
    integers(value,&["sortOrder"],&[])?;
    if let Some(priority)=value.get("priority"){
        if priority.as_i64().is_none_or(|p|!(0..=3).contains(&p)){return Err(Error::Message("priority must be 0, 1, 2, or 3".into()));}
    }
    if let Some(tags)=value.get("tags"){
        if !tags.as_array().is_some_and(|tags|tags.iter().all(Value::is_string)){return Err(Error::Message("tags must be a string array".into()));}
    }
    if let Some(subtasks)=value.get("subtasks"){
        let subtasks=subtasks.as_array().ok_or_else(||Error::Message("subtasks must be an array".into()))?;
        let mut ids=HashSet::new();
        for subtask in subtasks{
            object(subtask,"subtask")?;let id=required(subtask,"id")?;uuid(id,"subtask id")?;
            if !ids.insert(id.to_uppercase()){return Err(Error::Message("Duplicate subtask id".into()));}
            fields(subtask,&["title"],&["isCompleted"],&[],&[])?;
            integers(subtask,&["sortOrder"],&[])?;
        }
    }
    if let Some(raw)=value.get("propertyValues"){
        property_values(raw)?;
    }
    Ok(())
}

pub(crate) fn config_value(config:&Value)->Result<()>{
    object(config,"advancedConfig")?;
    fields(config,&["activeViewType","timelineScale"],&["wrapTableCells","showCompleted"],&["updatedAt"],&[])?;
    identifiers(config,&["activeViewTabId","timelineStartPropertyId","timelineEndPropertyId","defaultTemplateId"])?;
    if let Some(kind)=string(config,"activeViewType"){
        if !["list","board","table","calendar","gallery","timeline"].contains(&kind){return Err(Error::Message(format!("Unknown database view: {kind}")));}
    }
    for key in ["viewTabs","sortRules","formulas","relations","rollups","dependencies","templates"]{
        if let Some(entries)=config.get(key){
            let entries=entries.as_array().ok_or_else(||Error::Message(format!("{key} must be an array")))?;
            for entry in entries{
                object(entry,key)?;
                identifiers(entry,&["id","targetDatabaseId","relationPropertyId","fromItemId","toItemId"])?;
                fields(entry,&["name","expression","viewType"],&["ascending","showCompleted","isVisibleInTable","isVisibleInCard","allowMultiple","isBidirectional"],&[],&[])?;
                if let Some(kind)=string(entry,"viewType"){
                    if !["list","board","table","calendar","gallery","timeline"].contains(&kind){return Err(Error::Message(format!("Unknown database view: {kind}")));}
                }
            }
        }
    }
    for key in ["filterGroup","groupBy","columnSummaries","itemRelationsByKey","timelineSpansByKey","columnWidths"]{
        if let Some(value)=config.get(key){object(value,key)?;}
    }
    for key in ["hiddenPropertyKeys","collapsedGroupKeys"]{
        if let Some(value)=config.get(key){
            if !value.as_array().is_some_and(|values|values.iter().all(Value::is_string)){return Err(Error::Message(format!("{key} must be a string array")));}
        }
    }
    Ok(())
}
