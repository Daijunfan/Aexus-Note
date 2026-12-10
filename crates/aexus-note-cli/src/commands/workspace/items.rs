use super::super::{action,id,payload,put_bool_fields};
use super::presentation;
use crate::args::{parse_bool,validate_uuid,Options};
use crate::error::{CliError,Result};
use crate::{output::Output,session::Session};
use chrono::{DateTime,Local,NaiveDate,TimeZone};
use serde_json::{json,Value};

pub fn run(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    if verb=="db-subtask"{return subtask(rest,session);}
    let values:&[&str]=match verb{
        "db-item-add"=>&["title","column","notes","priority","due-date"],
        "db-item-update"=>&["title","notes","completed","priority","due-date","flagged","linked-note"],
        "db-item-move"=>&["column"],_=>&[],
    };
    let options=Options::parse(rest,values,if verb=="db-item-update"{&["property"]}else{&[]},&[])?;
    let entity_id=id(&options,if matches!(verb,"db-items"|"db-item-add"){"database"}else{"item"})?;
    match verb{
        "db-items"=>{
            let database=session.request("workspace.database.get",json!({"id":entity_id}))?;
            let items=session.request("workspace.item.list",json!({"databaseId":entity_id,"includeCompleted":true}))?;
            let items=items.as_array().ok_or_else(||CliError::runtime("Expected workspace items."))?;
            let text=if items.is_empty(){format!("No items in '{}'.",presentation::string(&database,"title"))}else{
                items.iter().map(|item|presentation::item_row(item,&database)).collect::<Vec<_>>().join("\n")
            };
            Ok(Output::raw(Value::Array(items.iter().map(presentation::item).collect()),text))
        }
        "db-item-delete"=>{
            session.request("workspace.item.get",json!({"id":entity_id}))?;
            session.request("workspace.item.delete",json!({"id":entity_id}))?;
            Ok(Output::raw(json!({"deletedId":entity_id}),format!("Deleted item {entity_id}")))
        }
        "db-item-add"|"db-item-update"=>{
            let creating=verb=="db-item-add";
            let mut data=payload(&options,&[("title","title"),("notes","notes")]);
            let existing=if creating{None}else{Some(session.request("workspace.item.get",json!({"id":entity_id}))?)};
            let database_id=if let Some(item)=&existing{
                data["id"]=json!(entity_id);
                item["databaseId"].as_str().ok_or_else(||CliError::runtime("Workspace item has no databaseId."))?.to_owned()
            }else{
                let title=options.required_value("title")?;
                if title.trim().is_empty(){return Err(CliError::usage("Missing --title <t>."));}
                data["databaseId"]=json!(entity_id);
                entity_id
            };
            if let Some(raw)=options.value("priority"){
                let number=match raw.trim().to_lowercase().as_str(){""|"none"|"0"=>0,"low"|"1"=>1,"medium"|"med"|"2"=>2,"high"|"3"=>3,
                    _=>return Err(CliError::usage("Priority must be none, low, medium, or high."))};
                data["priority"]=json!(number);
            }
            put_bool_fields(&mut data,&options,&[("completed","isCompleted"),("flagged","isFlagged")])?;
            if let Some(raw)=options.value("due-date"){let(date,has_time)=date_value(raw)?;data["dueDate"]=date;data["hasTime"]=json!(has_time);}
            if let Some(raw)=options.value("linked-note"){
                if raw.eq_ignore_ascii_case("none"){data["linkedNoteId"]=Value::Null;}
                else{
                    let note_id=validate_uuid(raw,"note")?;
                    let note=session.request("note.get",json!({"id":note_id}))?;
                    if note["isDeleted"].as_bool()==Some(true){return Err(CliError::not_found(format!("Note not found: {note_id}")));}
                    data["linkedNoteId"]=json!(note_id);
                }
            }
            let mut column_name=String::new();
            if creating||!options.many("property").is_empty(){
                let database=session.request("workspace.database.get",json!({"id":database_id}))?;
                if creating{
                    let column=resolve_column(&database,options.value("column"))?;
                    data["columnId"]=column["id"].clone();
                    data["isCompleted"]=json!(column["isCompletedStage"].as_bool().unwrap_or(false));
                    column_name=presentation::string(&column,"name").to_owned();
                    let items=session.request("workspace.item.list",json!({"databaseId":database_id,"includeCompleted":true}))?;
                    data["sortOrder"]=json!(items.as_array().ok_or_else(||CliError::runtime("Expected workspace items."))?.len());
                }
                if !options.many("property").is_empty(){
                    let old=existing.as_ref().and_then(|item|item.get("propertyValues")).cloned().unwrap_or_else(||json!({}));
                    data["propertyValues"]=assign_properties(old,&database,options.many("property"))?;
                }
            }
            let saved=session.request(if creating{"workspace.item.create"}else{"workspace.item.update"},data)?;
            let text=if creating{format!("{}\t{}\tcol:{column_name}",presentation::string(&saved,"id"),presentation::string(&saved,"title"))}
                else{format!("{}\t{}\tcompleted:{}",presentation::string(&saved,"id"),presentation::string(&saved,"title"),saved["isCompleted"].as_bool().unwrap_or(false))};
            Ok(Output::raw(presentation::item(&saved),text))
        }
        "db-item-move"=>{
            let raw=options.value("column").or_else(||options.positionals.get(1).map(String::as_str)).ok_or_else(||CliError::usage("Missing --column."))?;
            let item=session.request("workspace.item.get",json!({"id":entity_id}))?;
            let database=session.request("workspace.database.get",json!({"id":item["databaseId"]}))?;
            let column=resolve_column(&database,Some(raw))?;
            let moved=session.request("workspace.item.move",json!({"id":entity_id,"columnId":column["id"]}))?;
            let text=format!("Moved item {} -> {} (completed={})",presentation::string(&moved,"id"),presentation::string(&column,"name"),moved["isCompleted"].as_bool().unwrap_or(false));
            Ok(Output::raw(presentation::item(&moved),text))
        }
        _=>Err(CliError::usage(format!("Unknown item action '{verb}'."))),
    }
}

fn resolve_column(database:&Value,raw:Option<&str>)->Result<Value>{
    let mut columns:Vec<_>=database["columns"].as_array().into_iter().flatten().collect();
    if let Some(raw)=raw.map(str::trim).filter(|raw|!raw.is_empty()){
        let column=columns.iter().find(|column|presentation::string(column,"id").eq_ignore_ascii_case(raw))
            .or_else(||columns.iter().find(|column|presentation::string(column,"name").eq_ignore_ascii_case(raw)));
        return column.map(|column|(*column).clone()).ok_or_else(||CliError::not_found(format!(
            "Column '{raw}' not found in database '{}'.",presentation::string(database,"title"))));
    }
    columns.sort_by_key(|column|column["sortOrder"].as_i64().unwrap_or(0));
    columns.iter().find(|column|column["isDefaultNewItemStage"].as_bool()==Some(true)&&column["isCompletedStage"].as_bool()!=Some(true))
        .or_else(||columns.iter().find(|column|column["isDefaultNewItemStage"].as_bool()==Some(true)))
        .or_else(||columns.iter().find(|column|column["isCompletedStage"].as_bool()!=Some(true)))
        .or_else(||columns.first()).map(|column|(*column).clone())
        .ok_or_else(||CliError::not_found(format!("Database '{}' has no columns.",presentation::string(database,"title"))))
}

fn date_value(raw:&str)->Result<(Value,bool)>{
    if raw.eq_ignore_ascii_case("none"){return Ok((Value::Null,false));}
    if let Ok(date)=NaiveDate::parse_from_str(raw,"%Y-%m-%d"){
        if date.format("%Y-%m-%d").to_string()==raw{
            let midnight=date.and_hms_opt(0,0,0).ok_or_else(||CliError::usage("Invalid date."))?;
            let local=Local.from_local_datetime(&midnight).earliest().ok_or_else(||CliError::usage("Date is not valid in the local timezone."))?;
            return Ok((json!(local.timestamp() as f64),false));
        }
    }
    DateTime::parse_from_rfc3339(raw).map(|date|(json!(date.timestamp_millis() as f64/1000.0),true))
        .map_err(|_|CliError::usage("Expected YYYY-MM-DD, an ISO 8601 timestamp, or none."))
}

fn assign_properties(mut values:Value,database:&Value,assignments:&[String])->Result<Value>{
    for assignment in assignments{
        let (key,raw)=assignment.split_once('=').ok_or_else(||CliError::usage("--property expects name-or-id=value."))?;
        let key=key.trim();
        let matches:Vec<_>=database["properties"].as_array().into_iter().flatten().filter(|schema|
            schema["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(key))
                ||schema["name"].as_str().is_some_and(|name|name.eq_ignore_ascii_case(key))).collect();
        let schema=match matches.as_slice(){[schema]=>*schema,_=>return Err(CliError::usage(format!("Use a unique property name or UUID for '{key}'.")))};
        let property_id=schema["id"].as_str().ok_or_else(||CliError::runtime("Property schema has no id."))?;
        let value=property_value(raw,schema)?;
        if let Some(entries)=values.as_array_mut(){
            if !entries.as_chunks::<2>().1.is_empty(){return Err(CliError::runtime("Malformed Swift property-value dictionary."));}
            if let Some(index)=entries.chunks(2).position(|pair|pair[0].as_str().is_some_and(|id|id.eq_ignore_ascii_case(property_id))){
                entries[index*2+1]=value;
            }else{entries.push(json!(property_id));entries.push(value);}
        }else{
            if values.is_null(){values=json!({});}
            let object=values.as_object_mut().ok_or_else(||CliError::runtime("Malformed property-value dictionary."))?;
            object.insert(property_id.to_owned(),value);
        }
    }
    Ok(values)
}

fn property_value(raw:&str,schema:&Value)->Result<Value>{
    let kind=schema["type"].as_str().ok_or_else(||CliError::runtime("Property schema has no type."))?;
    let clean=raw.trim();
    let choice=|label:&str|->Result<Value>{
        schema["options"].as_array().into_iter().flatten().find(|option|
            option["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(label))
                ||option["label"].as_str().is_some_and(|name|name.eq_ignore_ascii_case(label)))
            .map(|option|option["id"].clone()).ok_or_else(||CliError::usage(format!("Unknown property choice '{label}'.")))
    };
    let value=match kind{
        "text"=>json!(raw),"url"=>json!(clean),
        "number"=>json!(clean.parse::<f64>().ok().filter(|n|n.is_finite()).ok_or_else(||CliError::usage("Property expects a finite number."))?),
        "checkbox"=>json!(parse_bool(clean,"property")?),
        "select"=>if clean.is_empty(){Value::Null}else{choice(clean)?},
        "multiSelect"=>Value::Array(clean.split(',').filter(|v|!v.is_empty()).map(str::trim).map(choice).collect::<Result<Vec<_>>>()?),
        "date"=>{
            if clean.is_empty(){Value::Null}
            else if let Ok(date)=NaiveDate::parse_from_str(clean,"%Y-%m-%d"){
                let midnight=date.and_hms_opt(0,0,0).ok_or_else(||CliError::usage("Invalid property date."))?;
                json!(midnight.and_utc().timestamp() as f64)
            }else{
                let date=DateTime::parse_from_rfc3339(clean).map_err(|_|CliError::usage("Property expects an ISO 8601 date."))?;
                json!(date.timestamp_millis() as f64/1000.0)
            }
        },
        _=>return Err(CliError::usage(format!("Unsupported property type '{kind}'."))),
    };
    let mut tagged=json!({});tagged[kind]=json!({"_0":value});Ok(tagged)
}

fn subtask(rest:&[String],session:&mut Session)->Result<Output>{
    let (verb,tokens)=action(rest)?;
    let verb=verb.to_lowercase();
    if !matches!(verb.as_str(),"add"|"check"|"rename"|"remove"){return Err(CliError::usage("Choose subtask add, check, rename, or remove."));}
    let options=Options::parse(tokens,&["title","completed"],&[],&[])?;
    let mut data=payload(&options,&[("title","title")]);data["id"]=json!(id(&options,"item")?);
    if verb=="add"&&options.positionals.len()!=1{return Err(CliError::usage("Subtask add expects one item ID."));}
    if verb=="add"||verb=="rename"{options.required_value("title")?;}
    if verb!="add"{data["subtaskId"]=json!(validate_uuid(options.required(1,"subtask ID")?,"subtask")?);}
    if verb=="check"{data["isCompleted"]=json!(options.value("completed").map(|v|parse_bool(v,"completed")).transpose()?.unwrap_or(true));}
    let item=session.request(&format!("workspace.item.subtask.{verb}"),data)?;
    let text=item["subtasks"].as_array().into_iter().flatten().map(|subtask|format!("{}\t[{}] {}",
        presentation::string(subtask,"id"),if subtask["isCompleted"].as_bool()==Some(true){"x"}else{" "},presentation::string(subtask,"title")))
        .collect::<Vec<_>>().join("\n");
    Ok(Output::raw(presentation::item(&item),text))
}
