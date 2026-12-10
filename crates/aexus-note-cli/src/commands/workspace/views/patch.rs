//! Decode the four editable SavedDatabaseViewTab fields with Swift Codable defaults.
use crate::args::validate_uuid;
use crate::error::{CliError,Result};
use serde_json::{json,Value};
use std::collections::BTreeSet;

pub(super) fn apply(tab:&mut Value,patch:&Value)->Result<()>{
    let object=patch.as_object().ok_or_else(||invalid("Saved view edits must be an object."))?;
    let fields=["filterGroup","sortRules","groupBy","showCompleted"];
    if !fields.iter().any(|key|object.get(*key).is_some_and(|value|!value.is_null())){
        return Err(CliError::usage("Supply filterGroup, sortRules, groupBy, or showCompleted in the JSON."));
    }
    for key in fields{
        if let Some(value)=object.get(key).filter(|value|!value.is_null()){
            tab[key]=match key{
                "filterGroup"=>filter_group(value)?,
                "sortRules"=>Value::Array(array(value,"sortRules")?.iter().map(sort_rule).collect::<Result<_>>()?),
                "groupBy"=>group_by(value)?,
                _=>json!(value.as_bool().ok_or_else(||invalid("showCompleted must be a boolean."))?),
            };
        }
    }
    Ok(())
}

fn filter_group(value:&Value)->Result<Value>{
    object(value,"filterGroup")?;
    let conjunction=optional_string(value,"conjunction","and")?;
    if !matches!(conjunction.as_str(),"and"|"or"){return Err(invalid("Unknown filter conjunction."));}
    let rules=optional_array(value,"rules")?.iter().map(filter_rule).collect::<Result<Vec<_>>>()?;
    let subgroups=optional_array(value,"subgroups")?.iter().map(filter_group).collect::<Result<Vec<_>>>()?;
    Ok(json!({"id":identifier(value)?,"conjunction":conjunction,"rules":rules,"subgroups":subgroups}))
}

fn filter_rule(value:&Value)->Result<Value>{
    object(value,"filter rule")?;
    let field=field_target(required_string(value,"field")?);
    let op=required_string(value,"op")?;
    if !matches!(op,"is"|"is_not"|"contains"|"not_contains"|"starts_with"|"ends_with"|"empty"|"not_empty"
        |"gt"|"gte"|"lt"|"lte"|"before"|"after"|"on_or_before"|"on_or_after"){
        return Err(invalid("Unknown filter operator."));
    }
    Ok(json!({"id":identifier(value)?,"field":field,"op":op,"value":optional_string(value,"value","")?,
        "isEnabled":optional_bool(value,"isEnabled",true)?}))
}

fn sort_rule(value:&Value)->Result<Value>{
    object(value,"sort rule")?;
    Ok(json!({"id":identifier(value)?,"field":field_target(required_string(value,"field")?),
        "ascending":optional_bool(value,"ascending",true)?}))
}

fn group_by(value:&Value)->Result<Value>{
    object(value,"groupBy")?;
    let field=group_field(&optional_string(value,"field","none")?);
    let collapsed=optional_array(value,"collapsedGroupKeys")?.iter().map(|value|{
        value.as_str().map(str::to_owned).ok_or_else(||invalid("collapsedGroupKeys must contain strings."))
    }).collect::<Result<BTreeSet<_>>>()?;
    Ok(json!({"field":field,"ascending":optional_bool(value,"ascending",true)?,
        "hideEmptyGroups":optional_bool(value,"hideEmptyGroups",false)?,"collapsedGroupKeys":collapsed}))
}

fn identifier(value:&Value)->Result<String>{
    match value.get("id").filter(|id|!id.is_null()){
        Some(id)=>validate_uuid(id.as_str().ok_or_else(||invalid("id must be a UUID string."))?,"view rule"),
        None=>Ok(uuid::Uuid::new_v4().hyphenated().to_string().to_uppercase()),
    }
}

fn field_target(raw:&str)->String{
    let bare=raw.strip_prefix("builtin:").unwrap_or(raw);
    if matches!(bare,"title"|"status"|"priority"|"dueDate"|"isCompleted"|"isFlagged"|"tags"|"createdAt"|"updatedAt"){
        return format!("builtin:{bare}");
    }
    for prefix in ["prop:","formula:","relation:","rollup:"]{
        if let Some(id)=raw.strip_prefix(prefix).and_then(|id|validate_uuid(id,"field").ok()){return format!("{prefix}{id}");}
    }
    validate_uuid(raw,"field").map_or_else(|_|"builtin:title".to_owned(),|id|format!("prop:{id}"))
}

fn group_field(raw:&str)->String{
    if matches!(raw,"none"|"status"|"priority"|"isCompleted"|"tags"){return raw.to_owned();}
    if raw=="dueDate"{return "dueDate:relative".to_owned();}
    if let Some(granularity)=raw.strip_prefix("dueDate:"){
        let granularity=if matches!(granularity,"relative"|"day"|"week"|"month"|"year"){granularity}else{"relative"};
        return format!("dueDate:{granularity}");
    }
    let id=raw.strip_prefix("prop:").unwrap_or(raw);
    validate_uuid(id,"group").map_or_else(|_|"none".to_owned(),|id|format!("prop:{id}"))
}

fn optional_string(value:&Value,key:&str,default:&str)->Result<String>{
    match value.get(key).filter(|value|!value.is_null()){
        Some(value)=>value.as_str().map(str::to_owned).ok_or_else(||invalid(format!("{key} must be a string."))),
        None=>Ok(default.to_owned()),
    }
}

fn required_string<'a>(value:&'a Value,key:&str)->Result<&'a str>{
    value.get(key).and_then(Value::as_str).ok_or_else(||invalid(format!("{key} must be a string.")))
}

fn optional_bool(value:&Value,key:&str,default:bool)->Result<bool>{
    match value.get(key).filter(|value|!value.is_null()){
        Some(value)=>value.as_bool().ok_or_else(||invalid(format!("{key} must be a boolean."))),
        None=>Ok(default),
    }
}

fn optional_array<'a>(value:&'a Value,key:&str)->Result<&'a [Value]>{
    match value.get(key).filter(|value|!value.is_null()){
        Some(value)=>array(value,key),None=>Ok(&[]),
    }
}

fn array<'a>(value:&'a Value,key:&str)->Result<&'a [Value]>{
    value.as_array().map(Vec::as_slice).ok_or_else(||invalid(format!("{key} must be an array.")))
}

fn object(value:&Value,label:&str)->Result<()>{
    if value.is_object(){Ok(())}else{Err(invalid(format!("{label} must be an object.")))}
}

fn invalid(message:impl AsRef<str>)->CliError{
    CliError::usage(format!("Invalid saved view JSON: {}",message.as_ref()))
}
