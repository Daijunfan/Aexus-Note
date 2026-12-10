//! Public CLI DTOs: keep UI-only graph and storage metadata out of command output.
use super::{display,endpoint::Endpoint};
use serde_json::{json,Map,Value};

pub(super) fn string<'a>(value:&'a Value,key:&str)->&'a str{
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

pub(super) fn select(value:&Value,fields:&[&str])->Value{
    let mut output=Map::new();
    for key in fields{
        if let Some(value)=value.get(*key).filter(|value|!value.is_null()){
            output.insert((*key).to_owned(),value.clone());
        }
    }
    Value::Object(output)
}

pub(super) fn cross_link(value:&Value)->Value{
    select(value,&["id","sourceKind","sourceId","sourceSubId","targetKind","targetId","targetSubId","relationType","createdAt"])
}

pub(super) fn resolved_link(value:&Value)->Value{
    select(value,&["id","sourceKind","sourceId","sourceSubId","sourceTitle","targetKind","targetId","targetSubId","targetTitle","relationType","createdAt"])
}

pub(super) fn note_link(value:&Value)->Value{
    let mut result=select(value,&["sourceNoteId","targetNoteId","targetTitle","contextSnippet"]);
    if result.get("contextSnippet").is_none(){result["contextSnippet"]=json!("");}
    result
}

pub(super) fn resolved_note(value:&Value,source_title:String)->Value{
    let source=string(value,"sourceNoteId");
    let target=string(value,"targetNoteId");
    json!({"id":format!("{source}->{target}"),"sourceKind":"note","sourceId":source,"sourceTitle":source_title,
        "targetKind":"note","targetId":target,"targetTitle":string(value,"targetTitle"),"relationType":"reference"})
}

pub(super) fn row(value:&Value,resolved:bool)->String{
    let source=format!("{}:{}",string(value,"sourceKind"),string(value,"sourceId"));
    let target=format!("{}:{}",string(value,"targetKind"),string(value,"targetId"));
    if resolved{
        format!("{}\t{} ({}) -[{}]-> {} ({})",string(value,"id"),source,string(value,"sourceTitle"),
            string(value,"relationType"),target,string(value,"targetTitle"))
    }else{
        format!("{}\t{} -[{}]-> {}",string(value,"id"),source,string(value,"relationType"),target)
    }
}

pub(super) fn title(raw: &str, untitled: &str) -> String {
    let trimmed=raw.trim();
    if trimmed.is_empty() { return untitled.to_owned(); }
    let formatted=display::graph_title(trimmed);
    if formatted.is_empty(){trimmed.to_owned()}else{formatted}
}

pub(super) fn graph_node(value: &Value, untitled: &str) -> Value {
    let mut node=select(value,&["id","folderId","isPinned","isLocked","tags","degree","x","y"]);
    node["title"]=json!(title(string(value,"title"), untitled));
    if let Some(depth)=value.get("hierarchyDepth").filter(|value|!value.is_null()){node["hop"]=depth.clone();}
    node["uri"]=json!(Endpoint{kind:"note".to_owned(),id:string(value,"id").to_owned(),sub:None}.uri());
    node
}

pub(super) fn graph_edge(value:&Value)->Value{
    select(value,&["sourceId","targetId","kind","sharedTags"])
}
