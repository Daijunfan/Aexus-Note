use super::super::{call,content_string,id,payload};
use super::presentation;
use crate::args::{validate_uuid,Options};
use crate::error::{CliError,Result};
use crate::{input,output::Output,session::Session};
use serde_json::{json,Value};

pub fn run(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    match verb{
        "db-list"=>{
            Options::parse(rest,&[],&[],&[])?;
            let databases=session.request("workspace.database.list",json!({}))?;
            let items=databases.as_array().ok_or_else(||CliError::runtime("Expected workspace databases."))?;
            let text=if items.is_empty(){"No workspace databases.".to_owned()}else{
                items.iter().map(presentation::database_row).collect::<Vec<_>>().join("\n")
            };
            Ok(Output::raw(Value::Array(items.iter().map(presentation::database).collect()),text))
        }
        "db-create"|"db-update"=>{
            let creating=verb=="db-create";
            let options=Options::parse(rest,if creating{&["title","view","columns","folder"]}else{&["title","view"]},
                if creating{&[]}else{&["property"]},&[])?;
            let mut data=payload(&options,&[("title","title")]);
            if creating{
                let title=options.value("title").or_else(||options.positionals.first().map(String::as_str))
                    .filter(|title|!title.trim().is_empty()).ok_or_else(||CliError::usage("Missing database title."))?;
                data["title"]=json!(title);
                if let Some(folder)=options.value("folder"){data["folderId"]=json!(validate_uuid(folder,"folder")?);}
            }else{
                if options.values.is_empty()&&options.many("property").is_empty(){return Err(CliError::usage("Supply --title, --view, or --property."));}
                data["id"]=json!(id(&options,"database")?);
            }
            if let Some(view)=options.value("view"){
                let view=view.to_lowercase();
                if !matches!(view.as_str(),"list"|"board"|"table"|"calendar"|"gallery"){return Err(CliError::usage("Expected list, board, table, calendar, or gallery."));}
                data["defaultView"]=json!(view);
            }
            if let Some(columns)=options.value("columns"){
                let names:Vec<_>=columns.split(',').map(str::trim).filter(|name|!name.is_empty()).collect();
                if names.is_empty(){return Err(CliError::usage("--columns cannot be empty."));}
                data["columns"]=json!(names.iter().enumerate().map(|(index,name)|{
                    let lower=name.to_lowercase();
                    json!({"id":new_id(),"name":name,"colorHex":"#8E8E93","sortOrder":index,"isDefaultNewItemStage":false,
                        "isCompletedStage":index==names.len()-1&&(lower.contains("done")||lower.contains("complete"))})
                }).collect::<Vec<_>>());
            }
            if !options.many("property").is_empty(){
                let database=session.request("workspace.database.get",json!({"id":data["id"]}))?;
                let mut properties=database["properties"].as_array().cloned().unwrap_or_default();
                for raw in options.many("property"){
                    let schema=property_schema(raw)?;
                    if properties.iter().any(|property|presentation::string(property,"name").to_lowercase()==presentation::string(&schema,"name").to_lowercase()){
                        return Err(CliError::usage(format!("Database property '{}' already exists.",presentation::string(&schema,"name"))));
                    }
                    properties.push(schema);
                }
                data["properties"]=json!(properties);
            }
            let saved=session.request(if creating{"workspace.database.create"}else{"workspace.database.update"},data)?;
            Ok(presentation::summary(saved))
        }
        "db-delete"=>{
            let options=Options::parse(rest,&[],&[],&[])?;
            let id=id(&options,"database")?;
            let database=session.request("workspace.database.get",json!({"id":id}))?;
            session.request("workspace.database.delete",json!({"id":id}))?;
            Ok(Output::raw(json!({"deletedId":id}),format!("Deleted database '{}'.",presentation::string(&database,"title"))))
        }
        "export"=>{
            let options=Options::parse(rest,&["format","out"],&[],&[])?;
            let result=session.request("workspace.export",json!({"databaseId":id(&options,"database")?,"format":options.value("format").unwrap_or("csv")}))?;
            let text=content_string(&result)?;
            input::write_text(options.value("out"),&text,Some(session.db_path()))?;
            Ok(Output::raw(result,text))
        }
        "formula"=>{
            let options=Options::parse(rest,&["database","item"],&[],&[])?;
            let mut data=payload(&options,&[("database","databaseId"),("item","itemId")]);
            data["expression"]=json!(options.required(0,"formula expression")?);
            call(session,"workspace.formula.evaluate",data)
        }
        _=>Err(CliError::usage(format!("Unknown database action '{verb}'."))),
    }
}

fn property_schema(raw:&str)->Result<Value>{
    let(name,type_options)=raw.split_once(':').ok_or_else(||CliError::usage("--property expects name:type."))?;
    let name=name.trim();
    let(type_name,choices)=type_options.split_once('=').map_or((type_options,None),|(kind,choices)|(kind,Some(choices).filter(|value|!value.is_empty())));
    let kind=match type_name.trim().to_lowercase().as_str(){
        "text"=>"text","number"=>"number","select"=>"select","multiselect"=>"multiSelect","date"=>"date","checkbox"=>"checkbox","url"=>"url",
        _=>return Err(CliError::usage("--property needs a name and a type from text, number, select, multiSelect, date, checkbox, url.")),
    };
    if name.is_empty(){return Err(CliError::usage("--property needs a non-empty name."));}
    let mut options=Vec::new();
    if let Some(choices)=choices{
        if !matches!(kind,"select"|"multiSelect"){return Err(CliError::usage("Only select and multiSelect properties have choices."));}
        options=choices.split(',').map(str::trim).filter(|label|!label.is_empty())
            .map(|label|json!({"id":new_id(),"label":label,"colorHex":"#007AFF"})).collect();
    }
    Ok(json!({"id":new_id(),"name":name,"type":kind,"options":options,"isVisibleInTable":true,"isVisibleInCard":false}))
}

fn new_id()->String{uuid::Uuid::new_v4().hyphenated().to_string().to_uppercase()}
