use super::super::super::{page_reference,payload};
use super::super::presentation::string;
use crate::args::{validate_uuid,Options};
use crate::error::{CliError,Result};
use crate::{output::{self,Output},session::Session};
use serde_json::{json,Value};
use std::collections::{BTreeMap,BTreeSet};

pub(super) fn run(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    if verb=="update"{
        let mut first_pos:Option<&str>=None;
        let mut i=0;
        while i<rest.len(){
            let tok=&rest[i];
            if tok=="--"{first_pos=rest.get(i+1).map(String::as_str);break;}
            if tok.starts_with("--"){i+=if tok.contains('='){1}else{2};continue;}
            first_pos=Some(tok.as_str());
            break;
        }
        if first_pos.is_some_and(|arg|arg.get(..6).is_some_and(|p|p.eq_ignore_ascii_case("notes:"))){
            let options=Options::parse(rest,&["title","body","file","append"],&[],&[])?;
            let reference=page_reference(options.required(0,"page reference")?)?;
            let mut data=payload(&options,&[("title","title")]);
            data["id"]=reference["id"].clone();
            if let Some(path)=options.value("file"){data["markdown"]=json!(crate::input::read_text(path)?);}
            else if let Some(body)=options.value("body"){data["markdown"]=json!(body);}
            if let Some(append)=options.value("append"){data["appendMarkdown"]=json!(append);}
            session.request("note.update",data)?;
            return Ok(reference_output(reference));
        }
        return super::update(rest,session);
    }
    let values:&[&str]=match verb{
        "tree"|"list"=>&["folder"],"create"=>&["title","body","folder","parent","studio","code","code-file"],
        "move"=>&["folder","parent","before","after"],_=>&[],
    };
    let options=Options::parse(rest,values,&[],if matches!(verb,"tree"|"list"){&["trash"]}else{&[]})?;
    match verb{
        "tree"|"list"=>{
            let folder=options.value("folder").map(|raw|validate_uuid(raw,"folder")).transpose()?;
            let entries=session.request("tree.list",json!({"folderId":folder,"deletedOnly":options.has("trash"),"includeDeleted":options.has("trash")}))?;
            let entries=entries.as_array().ok_or_else(||CliError::runtime("Expected page tree entries."))?;
            let data=Value::Array(entries.iter().cloned().map(output::tree_entry).collect());
            Ok(Output::raw(data,tree_text(entries)))
        }
        "create"=>{
            let kind=options.required(0,"page kind")?.to_lowercase();
            if !matches!(kind.as_str(),"notes"|"notion"){return Err(CliError::usage("Choose 'notes' or 'notion'. Run 'aexus pages --help'."));}
            if options.value("folder").is_some()&&options.value("parent").is_some(){return Err(CliError::usage("Choose either --folder or --parent."));}
            let mut data=json!({});
            if options.value("studio").is_none(){
                data=payload(&options,&[("body","markdown")]);
            }
            data["title"]=json!(options.value("title").unwrap_or(""));
            data["kind"]=json!(kind);
            if let Some(folder)=options.value("folder"){data["folderId"]=json!(validate_uuid(folder,"folder")?);}
            if let Some(parent)=options.value("parent"){data["parent"]=page_reference(parent)?;}
            if let Some(studio)=options.value("studio"){
                if kind!="notion"{return Err(CliError::usage("--studio is only valid for 'notion' pages."));}
                let studio=studio.to_lowercase();
                let lang=super::studio_language(&studio)?;
                let code=if let Some(path)=options.value("code-file"){crate::input::read_text(path)?}
                    else if let Some(inline)=options.value("code"){inline.to_owned()}
                    else if let Some(body)=options.value("body"){body.to_owned()}
                    else{String::new()};
                data["icon"]=json!(format!("studio.{studio}"));
                data["properties"]=json!({"aexusStudioKind":studio});
                data["blocks"]=json!([super::studio_code_block(code, lang)]);
            }
            let saved=session.request("tree.create",data)?;
            Ok(reference_output(json!({"kind":kind,"id":saved["id"]})))
        }
        "duplicate"|"trash"|"restore"=>{
            if verb=="duplicate"{options.expect_count(1,1)?;}
            let reference=page_reference(options.required(0,"page reference")?)?;
            let operation=match verb{"duplicate"=>"tree.duplicate","trash"=>"tree.delete",_=>"tree.restore"};
            let saved=session.request(operation,reference.clone())?;
            let reference=if verb=="duplicate"{json!({"kind":reference["kind"],"id":saved["id"]})}else{reference};
            Ok(reference_output(reference))
        }
        "move"=>move_tree(&options,session),
        _=>Err(CliError::usage(format!("Unknown pages action '{verb}'."))),
    }
}

fn move_tree(options:&Options,session:&mut Session)->Result<Output>{
    let reference=page_reference(options.required(0,"page reference")?)?;
    let destinations=["folder","parent","before","after"].iter().filter(|key|options.value(key).is_some()).count();
    if destinations!=1{return Err(CliError::usage("Choose one destination: --folder, --parent, --before, or --after."));}
    let mut data=reference.clone();
    if let Some(folder)=options.value("folder"){
        data["folderId"]=json!(validate_uuid(folder,"folder")?);data["parent"]=Value::Null;
        session.request("tree.move",data)?;
        return Ok(reference_output(reference));
    }
    if let Some(parent)=options.value("parent"){
        data["parent"]=page_reference(parent)?;
        session.request("tree.move",data)?;
        return Ok(reference_output(reference));
    }
    let adjacent=options.value("before").or_else(||options.value("after")).ok_or_else(||CliError::usage("Missing adjacent page."))?;
    let adjacent=page_reference(adjacent)?;
    if same_reference(&reference,&adjacent){return Err(CliError::usage("A page cannot be positioned beside itself."));}
    let list=session.request("tree.list",json!({}))?;
    let nodes=list.as_array().ok_or_else(||CliError::runtime("Expected page tree entries."))?;
    let target=nodes.iter().find(|node|same_reference(node,&adjacent)).ok_or_else(||CliError::not_found("Adjacent page not found."))?;
    let parent=target.get("parent").cloned().unwrap_or(Value::Null);
    let folder=target.get("folderId").cloned().unwrap_or(Value::Null);
    data["parent"]=parent.clone();data["folderId"]=folder.clone();
    session.request("tree.move",data)?;
    let mut siblings:Vec<&Value>=nodes.iter().filter(|node|!same_reference(node,&reference)
        &&node.get("parent").unwrap_or(&Value::Null)==&parent&&node.get("folderId").unwrap_or(&Value::Null)==&folder).collect();
    siblings.sort_by(|a,b|a["sortOrder"].as_f64().unwrap_or(0.0).total_cmp(&b["sortOrder"].as_f64().unwrap_or(0.0)));
    let index=siblings.iter().position(|node|same_reference(node,&adjacent)).ok_or_else(||CliError::not_found("Adjacent page no longer belongs to its parent."))?;
    let mut references:Vec<Value>=siblings.iter().map(|node|entry_reference(node).clone()).collect();
    references.insert(index+usize::from(options.value("after").is_some()),reference.clone());
    session.request("tree.reorder",json!({"nodes":references,"parent":parent,"folderId":folder}))?;
    Ok(reference_output(reference))
}

fn entry_reference(value:&Value)->&Value{value.get("reference").or_else(||value.get("ref")).unwrap_or(value)}

fn key(value:&Value)->String{
    let value=entry_reference(value);
    format!("{}:{}",string(value,"kind"),string(value,"id").to_uppercase())
}

fn same_reference(lhs:&Value,rhs:&Value)->bool{key(lhs)==key(rhs)}

fn reference_output(reference:Value)->Output{
    let text=key(&reference);
    Output::raw(reference,text)
}

fn tree_text(entries:&[Value])->String{
    if entries.is_empty(){return "No pages.".to_owned();}
    let mut children:BTreeMap<String,Vec<&Value>>=BTreeMap::new();
    for entry in entries{
        let parent=entry.get("parent").filter(|parent|!parent.is_null()).map(key).unwrap_or_default();
        children.entry(parent).or_default().push(entry);
    }
    let mut stack:Vec<_>=children.get("").into_iter().flatten().rev().map(|entry|(*entry,0)).collect();
    let mut visited=BTreeSet::new();
    let mut lines=Vec::new();
    while let Some((entry,depth))=stack.pop(){
        let reference=key(entry);
        if !visited.insert(reference.clone()){continue;}
        let title=string(entry,"title");
        lines.push(format!("{}{}\t{}","  ".repeat(depth),reference,if title.is_empty(){"Untitled"}else{title}));
        if let Some(children)=children.get(&reference){stack.extend(children.iter().rev().map(|child|(*child,depth+1)));}
    }
    lines.join("\n")
}
