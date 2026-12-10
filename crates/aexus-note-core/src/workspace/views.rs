use super::{array,boolean,database_id,merge,mutations,store,string};
use crate::{Error,Result};
use rusqlite::Connection;
use serde_json::{json,Value};

const FIELDS:[&str;7]=["filterGroup","sortRules","groupBy","columnSummaries","timelineScale","columnWidths","wrapTableCells"];

pub(super) fn execute(conn:&Connection,operation:&str,payload:&Value)->Result<Value>{
    let database_id=database_id(payload)?;
    store::database(conn,database_id)?;
    let mut config=store::config(conn,database_id)?;
    if operation=="workspace.view.list"{
        let mut tabs=array(&config,"viewTabs");
        for tab in &mut tabs{tab["updatedAt"]=config["updatedAt"].clone();tab["databaseUpdatedAt"]=config["updatedAt"].clone();}
        return Ok(Value::Array(tabs));
    }
    let view_id=string(payload,"viewId").or_else(||string(payload,"tabId")).map(str::to_owned);
    if operation=="workspace.view.get"{
        if let Some(id)=view_id{
            let mut tab=array(&config,"viewTabs").into_iter().find(|view|string(view,"id")==Some(id.as_str()))
                .ok_or_else(||Error::Message(format!("View not found: {id}")))?;
            tab["updatedAt"]=config["updatedAt"].clone();tab["databaseUpdatedAt"]=config["updatedAt"].clone();
            return Ok(tab);
        }
        return Ok(config);
    }
    let Some(id)=view_id else{return mutations::update_config(conn,payload);};
    let mut tabs=array(&config,"viewTabs");
    let index=tabs.iter().position(|view|string(view,"id")==Some(id.as_str()))
        .ok_or_else(||Error::Message(format!("View not found: {id}")))?;
    let mut patch=payload.get("view").or_else(||payload.get("config")).cloned().unwrap_or_else(||payload.clone());
    if let Some(object)=patch.as_object_mut(){
        for key in ["databaseId","viewId","tabId","id","activate","expectedUpdatedAt","databaseUpdatedAt","updatedAt"]{object.remove(key);}
        if !object.contains_key("viewType"){
            if let Some(kind)=object.remove("type"){object.insert("viewType".into(),kind);}
        }
    }
    tabs[index]=merge(tabs[index].clone(),&patch);
    let kind=string(&tabs[index],"viewType").unwrap_or("table");
    if !["board","table","timeline","list","calendar","gallery"].contains(&kind){
        return Err(Error::Message(format!("Unknown database view: {kind}")));
    }
    if string(&config,"activeViewTabId")==Some(id.as_str())||boolean(payload,"activate",false){
        activate(&mut config,&tabs[index]);
    }
    config["viewTabs"]=Value::Array(tabs);
    store::save_config(conn,database_id,&config)
}

pub(crate) fn ensure_tabs(config:&mut Value,database_id:&str,default_type:&str){
    let mut tabs=array(config,"viewTabs");
    if tabs.is_empty(){
        let mut kinds=vec![("Board","board"),("Table","table"),("Timeline","timeline"),("List","list"),("Calendar","calendar"),("Gallery","gallery")];
        if let Some(index)=kinds.iter().position(|(_,kind)|*kind==default_type){
            let selected=kinds.remove(index);kinds.insert(0,selected);
        }
        tabs=kinds.into_iter().map(|(name,kind)|json!({
            "id":stable_id(&format!("database-view:{}:{kind}",database_id.to_uppercase())),
            "name":name,"viewType":kind,
            "filterGroup":{"id":stable_id(&format!("database-view-filter:{database_id}:{kind}")),"conjunction":"and","rules":[],"subgroups":[]},
            "sortRules":[],"groupBy":{"field":"none","ascending":true,"hideEmptyGroups":false,"collapsedGroupKeys":[]},
            "columnSummaries":if kind=="table"{json!({"builtin:title":"count","builtin:isCompleted":"checked_percent"})}else{json!({})},
            "timelineScale":"month","showCompleted":true,"hiddenPropertyKeys":[],"columnWidths":{}
        })).collect();
        config["activeViewTabId"]=tabs[0]["id"].clone();
        config["activeViewType"]=tabs[0]["viewType"].clone();
        if config["columnSummaries"].as_object().is_none_or(|m|m.is_empty()){
            config["columnSummaries"]=tabs[0]["columnSummaries"].clone();
        }
        for key in FIELDS{
            if let Some(value)=config.get(key){tabs[0][key]=value.clone();}
        }
    }else if !tabs.iter().any(|tab|tab["id"]==config["activeViewTabId"]){
        activate(config,&tabs[0]);
    }
    config["viewTabs"]=Value::Array(tabs);
}

fn activate(config:&mut Value,tab:&Value){
    config["activeViewTabId"]=tab["id"].clone();
    config["activeViewType"]=tab["viewType"].clone();
    for key in FIELDS{
        if let Some(value)=tab.get(key){config[key]=value.clone();}
    }
}

/// Matches CrossLinkIDCodec's deterministic dual-lane FNV identifier.
pub(crate) fn stable_id(raw:&str)->String{
    let raw=raw.trim();
    if let Ok(id)=uuid::Uuid::parse_str(raw){return id.hyphenated().to_string().to_uppercase();}
    let mut hi=0xcbf29ce484222325_u64;
    let mut lo=0x84222325cbf29ce4_u64;
    for byte in raw.bytes(){
        hi=(hi^u64::from(byte)).wrapping_mul(0x100000001b3);
        lo=(lo^u64::from(byte^0x5a)).wrapping_mul(0x100000001b3);
    }
    let mut bytes=[0_u8;16];
    bytes[..8].copy_from_slice(&hi.to_be_bytes());bytes[8..].copy_from_slice(&lo.to_be_bytes());
    bytes[6]=(bytes[6]&0x0f)|0x50;bytes[8]=(bytes[8]&0x3f)|0x80;
    uuid::Uuid::from_bytes(bytes).hyphenated().to_string().to_uppercase()
}
