use super::{required,string,TYPES};
use crate::workspace::array;
use crate::{Error,Result};
use serde_json::{json,Value};

pub(super) fn append_schemas(properties:&mut Vec<Value>,specs:&Value)->Result<()>{
    let specs=specs.as_array().ok_or_else(||Error::Message("propertySpecs must be a string array".into()))?;
    for spec in specs{
        let raw=spec.as_str().ok_or_else(||Error::Message("propertySpecs entries must be strings".into()))?;
        let (name,definition)=raw.split_once(':').ok_or_else(||Error::Message("A property specification requires name:type".into()))?;
        let name=name.trim();let (kind,choices)=definition.split_once('=').map_or((definition,None),|(kind,choices)|(kind,Some(choices)));
        let kind=TYPES.iter().find(|candidate|candidate.eq_ignore_ascii_case(kind.trim())).copied()
            .ok_or_else(||Error::Message("Unknown property type".into()))?;
        if name.is_empty(){return Err(Error::Message("A property name cannot be empty".into()));}
        if properties.iter().any(|property|string(property,"name").is_some_and(|existing|existing.eq_ignore_ascii_case(name))){
            return Err(Error::Message(format!("Database property '{name}' already exists")));
        }
        if choices.is_some()&&!["select","multiSelect"].contains(&kind){return Err(Error::Message("Only select and multiSelect properties have choices".into()));}
        let options=choices.map(|choices|choices.split(',').map(str::trim).filter(|label|!label.is_empty())
            .map(|label|json!({"id":crate::util::new_id(),"label":label,"colorHex":"#007AFF"})).collect::<Vec<_>>()).unwrap_or_default();
        properties.push(json!({"id":crate::util::new_id(),"name":name,"type":kind,"options":options,"isVisibleInTable":true,"isVisibleInCard":false,"sortOrder":0}));
    }
    Ok(())
}

pub(crate) fn assign_properties(item:&mut Value,payload:&Value,database:&Value)->Result<()>{
    let Some(assignments)=payload.get("propertyAssignments")else{return Ok(());};
    let assignments=assignments.as_array().ok_or_else(||Error::Message("propertyAssignments must be a string array".into()))?;
    for assignment in assignments{
        let assignment=assignment.as_str().ok_or_else(||Error::Message("propertyAssignments entries must be strings".into()))?;
        let (key,raw)=assignment.split_once('=').ok_or_else(||Error::Message("A property assignment requires name-or-id=value".into()))?;
        let key=key.trim();
        let schemas=array(database,"properties").into_iter().filter(|schema|
            string(schema,"name").is_some_and(|name|name.eq_ignore_ascii_case(key))||
            string(schema,"id").is_some_and(|id|id.eq_ignore_ascii_case(key))).collect::<Vec<_>>();
        if schemas.len()!=1{return Err(Error::Message(format!("Use the name or UUID of exactly one database property for '{key}'")));}
        let schema=&schemas[0];let kind=required(schema,"type")?;let id=required(schema,"id")?;
        let trimmed=raw.trim();
        let value=match kind{
            "text"=>json!({"text":{"_0":raw}}),
            "url"=>json!({"url":{"_0":trimmed}}),
            "number"=>{
                let number=trimmed.parse::<f64>().ok().filter(|number|number.is_finite()).ok_or_else(||Error::Message(format!("'{key}' expects a finite number")))?;
                json!({"number":{"_0":number}})
            }
            "checkbox"=>{
                let value=match trimmed.to_ascii_lowercase().as_str(){"true"|"1"|"yes"|"on"=>true,"false"|"0"|"no"|"off"=>false,_=>return Err(Error::Message(format!("'{key}' expects a boolean")))};
                json!({"checkbox":{"_0":value}})
            }
            "select"=>json!({"select":{"_0":if trimmed.is_empty(){None}else{Some(choice(schema,trimmed)? )}}}),
            "multiSelect"=>json!({"multiSelect":{"_0":trimmed.split(',').map(str::trim).filter(|value|!value.is_empty()).map(|value|choice(schema,value)).collect::<Result<Vec<_>>>()?}}),
            "date"=>{
                let date=if trimmed.is_empty(){None}else{
                    let raw=if trimmed.len()==10{format!("{trimmed}T00:00:00Z")}else{trimmed.to_owned()};
                    Some(chrono::DateTime::parse_from_rfc3339(&raw).map(|date|date.timestamp_millis() as f64/1000.0)
                        .map_err(|_|Error::Message(format!("'{key}' expects an ISO 8601 date")))?)
                };
                json!({"date":{"_0":date}})
            }
            _=>return Err(Error::Message(format!("Unknown property type: {kind}")))
        };
        item["propertyValues"][id]=value;
    }
    Ok(())
}

fn choice(schema:&Value,label:&str)->Result<String>{
    array(schema,"options").iter().find(|option|
        string(option,"id").is_some_and(|id|id.eq_ignore_ascii_case(label))||
        string(option,"label").is_some_and(|name|name.eq_ignore_ascii_case(label)))
        .and_then(|option|string(option,"id")).map(str::to_owned)
        .ok_or_else(||Error::Message(format!("Unknown choice '{label}'")))
}
