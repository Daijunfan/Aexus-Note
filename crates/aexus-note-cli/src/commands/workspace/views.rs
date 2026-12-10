mod patch;

use super::super::id;
use super::presentation;
use crate::args::Options;
use crate::error::{CliError,Result};
use crate::{input,output::Output,session::Session};
use serde_json::{json,Value};

pub fn run(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    let values:&[&str]=match verb{"db-view"=>&["view","file"],"db-view-items"=>&["view"],_=>&[]};
    let options=Options::parse(rest,values,&[],&[])?;
    let database_id=id(&options,"database")?;
    let database=session.request("workspace.database.get",json!({"id":database_id}))?;
    let mut config=database.get("advancedConfig").cloned().ok_or_else(||CliError::runtime("Database has no advanced view configuration."))?;
    let tabs=config["viewTabs"].as_array().ok_or_else(||CliError::runtime("Database has no saved view tabs."))?;
    if verb=="db-views"{
        let text=tabs.iter().map(|tab|format!("{}\t{}\t{}{}",presentation::string(tab,"id"),presentation::string(tab,"name"),
            presentation::string(tab,"viewType"),if tab["id"]==config["activeViewTabId"]{"\tactive"}else{""})).collect::<Vec<_>>().join("\n");
        return Ok(Output::raw(Value::Array(tabs.iter().map(presentation::saved_view).collect()),text));
    }
    let index=resolve_tab(tabs,options.value("view"),config.get("activeViewTabId"))?;
    let mut tab=tabs[index].clone();
    if verb=="db-view-items"{
        let result=session.request("workspace.query",json!({"databaseId":database_id,"viewId":tab["id"],"showCompleted":tab["showCompleted"]}))?;
        let groups=presentation::groups(result.get("groups").unwrap_or(&result));
        let text=presentation::groups_text(&groups);
        return Ok(Output::raw(groups,text));
    }
    if let Some(path)=options.value("file"){
        let patch=input::read_json(path)?;
        patch::apply(&mut tab,&patch)?;
        config["viewTabs"][index]=tab.clone();
        if config["activeViewTabId"]==tab["id"]{
            for key in ["filterGroup","sortRules","groupBy","showCompleted"]{if let Some(value)=tab.get(key){config[key]=value.clone();}}
        }
        session.request("workspace.view.update",json!({"databaseId":database_id,"advancedConfig":config}))?;
    }
    Ok(Output::json(presentation::saved_view(&tab)))
}

fn resolve_tab(tabs:&[Value],selector:Option<&str>,active:Option<&Value>)->Result<usize>{
    if tabs.is_empty(){return Err(CliError::not_found("Database has no saved views."));}
    let Some(selector)=selector else{return Ok(active.and_then(|id|tabs.iter().position(|tab|tab.get("id")==Some(id))).unwrap_or(0));};
    if let Some(index)=tabs.iter().position(|tab|tab["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(selector))){return Ok(index);}
    let names:Vec<_>=tabs.iter().enumerate().filter(|(_,tab)|tab["name"].as_str().is_some_and(|name|name.eq_ignore_ascii_case(selector))).map(|(index,_)|index).collect();
    if let [index]=names.as_slice(){return Ok(*index);}
    if names.is_empty(){
        if let Some(index)=tabs.iter().position(|tab|tab["viewType"].as_str().is_some_and(|kind|kind.eq_ignore_ascii_case(selector))){return Ok(index);}
    }
    Err(CliError::usage(format!("Use a unique saved view name, type, or ID for '{selector}'.")))
}
