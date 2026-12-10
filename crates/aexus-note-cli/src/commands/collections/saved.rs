use super::super::{action, call, content_string, find_by_id, id, page_reference, payload};
use crate::args::{parse_bool, validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::{output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(command:&str,tokens:&[String],session:&mut Session)->Result<Output> {
    let (verb,rest)=action(tokens)?;
    match command {
        "smart-folder"=>smart(verb,rest,session),
        "template"=>template(verb,rest,session),
        "trash"=>trash(verb,rest,session),
        _=>Err(CliError::usage(format!("Unknown saved collection '{command}'."))),
    }
}

fn smart(verb:&str,rest:&[String],session:&mut Session)->Result<Output> {
    let options=Options::parse(rest,&["name","mode","icon"],&["rule"],&[])?;
    match verb {
        "list"=>call(session,"smart-folder.list",json!({})),
        "notes"|"evaluate"=>{let notes=session.request("smart-folder.evaluate",json!({"id":id(&options,"smart folder")?}))?;super::note_rows(notes,session)},
        "delete"=>{
            let folder_id=id(&options,"smart folder")?;
            let folder=find_by_id(&session.request("smart-folder.list",json!({}))?,&folder_id,"Smart folder")?;
            session.request("smart-folder.delete",json!({"id":folder_id}))?;
            let text=format!("Deleted {}.",folder["name"].as_str().unwrap_or(""));
            Ok(Output::raw(folder,text))
        },
        "create"|"update"=>{
            let mut data=payload(&options,&[("icon","icon")]);
            if let Some(name)=options.value("name"){if name.trim().is_empty(){return Err(CliError::usage("Provide a nonempty --name."));}data["name"]=json!(name.trim());}
            if let Some(mode)=options.value("mode") {
                let mode=mode.to_lowercase();
                if !matches!(mode.as_str(),"all"|"any") { return Err(CliError::usage("Match mode must be all or any.")); }
                data["matchMode"]=json!(mode);
            }
            if !options.many("rule").is_empty() {
                data["rules"]=Value::Array(options.many("rule").iter().map(|rule|smart_rule(rule)).collect::<Result<Vec<_>>>()?);
            }
            if verb=="create" {
                if options.required_value("name")?.trim().is_empty() { return Err(CliError::usage("Provide a nonempty --name.")); }
                if options.many("rule").is_empty() { return Err(CliError::usage("Provide at least one --rule kind=value.")); }
                session.request("smart-folder.create",data).map(|folder|Output::named(folder,"name"))
            } else {
                data["id"]=json!(id(&options,"smart folder")?);
                session.request("smart-folder.update",data).map(|folder|Output::named(folder,"name"))
            }
        }
        _=>Err(CliError::usage(format!("Unknown smart-folder action '{verb}'."))),
    }
}

fn smart_rule(raw:&str)->Result<Value> {
    let (key,value)=raw.split_once('=').ok_or_else(||CliError::usage("Write a rule as kind=value."))?;
    let value=value.trim();
    if value.is_empty() { return Err(CliError::usage("Provide a rule value.")); }
    let (kind,payload)=match key {
        "tag"=>{
            let tag=value.trim_matches(|character:char|character=='#'||character.is_whitespace());
            if tag.is_empty(){return Err(CliError::usage("Provide a tag name."));}
            ("tag",json!(tag))
        },
        "text"=>("textContains",json!(value)),
        "created-days"|"edited-days"=>{
            let days=value.parse::<u32>().ok().filter(|days|*days>0).ok_or_else(||CliError::usage("Use a positive number of days."))?;
            (if key=="created-days" {"createdWithinDays"} else {"editedWithinDays"},json!(days))
        }
        "checklist"=>{
            let choice=["any","hasUnchecked","allChecked"].into_iter().find(|choice|choice.eq_ignore_ascii_case(value))
                .ok_or_else(||CliError::usage("Checklist rule expects any, hasUnchecked, or allChecked."))?;
            ("checklist",json!(choice))
        }
        "attachment"=>{
            if value=="any"{("hasAttachments",Value::Null)}else{
                let choice=["image","pdf","audio","sketch","file"].into_iter().find(|choice|choice.eq_ignore_ascii_case(value))
                    .ok_or_else(||CliError::usage("Unknown attachment rule kind."))?;
                ("hasAttachments",json!(choice))
            }
        }
        "folder"=>("inFolder",json!(validate_uuid(value,"folder")?)),
        "pinned"=>("isPinned",json!(parse_bool(value,key)?)),
        "locked"=>("isLocked",json!(parse_bool(value,key)?)),
        "quick-note"=>("isQuickNote",json!(parse_bool(value,key)?)),
        "links"=>("hasLinks",json!(parse_bool(value,key)?)),
        _=>return Err(CliError::usage(format!("Unknown rule '{key}'."))),
    };
    let mut output=json!({});
    output[kind]=if payload.is_null(){json!({})}else{json!({"_0":payload})};
    Ok(output)
}

fn template(verb:&str,rest:&[String],session:&mut Session)->Result<Output> {
    let options=Options::parse(rest,&["kind","query","folder","name","icon","description"],&[],&[])?;
    if verb=="list" {
        let kind=options.value("kind");
        if kind.is_some_and(|kind|!matches!(kind,"built-in"|"custom")) { return Err(CliError::usage("Choose built-in or custom.")); }
        let mut templates=session.request("template.list",json!({}))?;
        if let Some(items)=templates.as_array_mut() {
            let query=options.value("query").unwrap_or("").trim().to_lowercase();
            items.retain(|template| {
                let matching_kind=kind.is_none_or(|kind|template["isBuiltIn"].as_bool().unwrap_or(false)==(kind=="built-in"));
                let matches=template["name"].as_str().unwrap_or("").to_lowercase().contains(&query)
                    ||template["description"].as_str().unwrap_or("").to_lowercase().contains(&query);
                matching_kind&&matches
            });
        }
        if let Some(items)=templates.as_array_mut(){for template in items{*template=public_template(std::mem::take(template));}}
        return Ok(Output::data(templates));
    }
    let template_id=id(&options,if verb=="save" {"note"} else {"template"})?;
    match verb {
        "save"=>{
            if options.required_value("name")?.trim().is_empty() { return Err(CliError::usage("Provide a template --name.")); }
            let mut data=payload(&options,&[("icon","icon"),("description","description")]);
            data["name"]=json!(options.required_value("name")?.trim());
            data["noteId"]=json!(template_id);
            session.request("template.create",data).map(|template|Output::named(public_template(template),"name"))
        }
        "use"|"apply"=>{
            let folder=options.value("folder").map(|folder|validate_uuid(folder,"folder")).transpose()?;
            session.request("template.apply",json!({"id":template_id,"folderId":folder})).map(|note|Output::named(crate::output::note(note),"title"))
        },
        "preview"=>{
            let template=find_by_id(&session.request("template.list",json!({}))?,&template_id,"Template")?;
            let preview=session.request("template.preview",json!({"id":template_id,"format":"markdown"}))?;
            Ok(Output::raw(public_template(template),content_string(&preview)?))
        }
        "delete"=>{
            let template=find_by_id(&session.request("template.list",json!({}))?,&template_id,"Template")?;
            session.request("template.delete",json!({"id":template_id}))?;
            let text=format!("Deleted {}.",template["name"].as_str().unwrap_or(""));
            Ok(Output::raw(public_template(template),text))
        },
        _=>Err(CliError::usage(format!("Unknown template action '{verb}'."))),
    }
}

fn trash(verb:&str,rest:&[String],session:&mut Session)->Result<Output> {
    let options=Options::parse(rest,&["kind"],&[],&[])?;
    if verb=="list" {
        let mut entries=session.request("trash.list",json!({}))?;
        if let Some(kind)=options.value("kind") {
            let kind=kind.to_lowercase();
            if !matches!(kind.as_str(),"notes"|"notion") {return Err(CliError::usage("Trash kind must be notes or notion."));}
            if let Some(items)=entries.as_array_mut() {
                items.retain(|entry|entry["kind"].as_str().or_else(||entry["reference"]["kind"].as_str())==Some(kind.as_str()));
            }
        }
        let text=entries.as_array().into_iter().flatten().map(|entry|{
            let reference=entry.get("reference").unwrap_or(entry);
            format!("{}:{}\t{}",reference["kind"].as_str().unwrap_or(""),reference["id"].as_str().unwrap_or(""),entry["title"].as_str().unwrap_or(""))
        }).collect::<Vec<_>>().join("\n");
        if let Some(items)=entries.as_array_mut(){for entry in items{*entry=crate::output::tree_entry(std::mem::take(entry));}}
        return Ok(Output::raw(entries,text));
    }
    if verb=="empty" {
        options.expect_count(0,0)?;
        return call(session,"trash.empty",json!({}));
    }
    let reference=page_reference(options.required(0,"page reference")?)?;
    let operation=match verb {
        "restore"=>"trash.restore","delete"|"purge"=>"trash.purge",
        _=>return Err(CliError::usage(format!("Unknown trash action '{verb}'."))),
    };
    session.request(operation,reference.clone())?;
    let text=format!("{}:{}",reference["kind"].as_str().unwrap_or(""),reference["id"].as_str().unwrap_or(""));
    Ok(Output::raw(reference,text))
}

fn public_template(value:Value)->Value{
    let mut template=crate::output::select_fields(value,&["id","name","icon","description","document","isBuiltIn","attachments"],&["attachments"]);
    // Native repository stores and returns no optional attachment list when empty.
    if template["attachments"].as_array().is_some_and(Vec::is_empty){
        if let Some(object)=template.as_object_mut(){object.remove("attachments");}
    }else if let Some(items)=template.get_mut("attachments").and_then(Value::as_array_mut){
        for attachment in items{*attachment=super::attachments::public_attachment(std::mem::take(attachment));}
    }
    template
}
