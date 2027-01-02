//! Read-only endpoint normalization equivalent to MindMapRepository/CrossLinkRepository.
use super::endpoint::Endpoint;
use crate::args::validate_uuid;
use crate::error::{CliError,Result};
use crate::session::Session;
use serde_json::{json,Value};
use std::collections::BTreeMap;
use unicode_segmentation::UnicodeSegmentation;

#[derive(Default)]
pub(super) struct Resolver {
    maps:BTreeMap<String,Option<Value>>,
    map_ids:Option<Vec<String>>,
}

impl Resolver {
    fn map(&mut self,id:&str,session:&mut Session)->Result<Option<&Value>>{
        let key=id.to_uppercase();
        if let std::collections::btree_map::Entry::Vacant(entry)=self.maps.entry(key.clone()){
            let value=match session.request("mindmap.get",json!({"id":key})){
                Ok(value)=>Some(value),Err(error) if error.exit_code==3=>None,Err(error)=>return Err(error),
            };
            entry.insert(value);
        }
        Ok(self.maps.get(&key).and_then(Option::as_ref))
    }

    pub(super) fn resolve(&mut self,endpoint:&Endpoint,session:&mut Session)->Result<Endpoint>{
        if !matches!(endpoint.kind.as_str(),"mindMap"|"mindMapNode"){return Ok(endpoint.clone());}
        let missing=||CliError::not_found(match endpoint.sub.as_deref(){
            Some(topic)=>format!("Mind map topic not found or not unique: {topic}."),
            None if endpoint.kind=="mindMapNode"=>format!("Mind map topic not found or not unique: {}.",endpoint.id),
            _=>format!("Mind map not found: {}.",endpoint.id),
        });
        if let Some(sub)=&endpoint.sub{
            let topic=validate_uuid(sub,"topic").map_err(|_|missing())?;
            let map=self.map(&endpoint.id,session)?.ok_or_else(missing)?;
            if find_node(&map["nodes"],&topic).is_none(){return Err(missing());}
            return Ok(Endpoint{kind:"mindMap".to_owned(),id:string(map,"id").to_owned(),sub:Some(topic)});
        }
        if endpoint.kind=="mindMap"{
            let map=self.map(&endpoint.id,session)?.ok_or_else(missing)?;
            return Ok(Endpoint{kind:"mindMap".to_owned(),id:string(map,"id").to_owned(),sub:None});
        }
        if self.map_ids.is_none(){
            let maps=session.request("mindmap.list",json!({}))?;
            self.map_ids=Some(maps.as_array().ok_or_else(||CliError::runtime("Expected mind maps."))?
                .iter().filter_map(|map|map["id"].as_str().map(str::to_owned)).collect());
        }
        let ids=self.map_ids.clone().unwrap_or_default();
        let mut found=None;
        for id in ids{
            if let Some(map)=self.map(&id,session)?{
                if find_node(&map["nodes"],&endpoint.id).is_some(){
                    if found.is_some(){return Err(missing());}
                    found=Some(Endpoint{kind:"mindMap".to_owned(),id:string(map,"id").to_owned(),sub:Some(endpoint.id.to_uppercase())});
                }
            }
        }
        found.ok_or_else(missing)
    }

    pub(super) fn graph_links(&mut self,scope:Option<&Endpoint>,session:&mut Session)->Result<Vec<Value>>{
        let payload=scope.filter(|scope|scope.kind!="mindMap"&&scope.kind!="mindMapNode")
            .map_or_else(||json!({}),|scope|json!({"kind":scope.kind,"entityId":scope.id,"subId":scope.sub}));
        let links=session.request("cross-link.list",payload)?;
        let mut output=Vec::new();
        for link in links.as_array().ok_or_else(||CliError::runtime("Expected cross-links."))?{
            let mut link=link.clone();
            let mut valid=true;
            for side in ["source","target"]{
                let endpoint=Endpoint::from_link(&link,side);
                let resolved=match self.resolve(&endpoint,session){
                    Ok(endpoint)=>endpoint,Err(error) if error.exit_code==3=>{valid=false;break;},Err(error)=>return Err(error),
                };
                link[format!("{side}Kind")]=json!(resolved.kind);
                link[format!("{side}Id")]=json!(resolved.id);
                link[format!("{side}SubId")]=json!(resolved.sub);
            }
            if valid&&scope.is_none_or(|scope|scope.matches(&link,"source",false)||scope.matches(&link,"target",false)){
                output.push(link);
            }
        }
        Ok(output)
    }

    pub(super) fn ensure_exists(&mut self,endpoint:&Endpoint,session:&mut Session)->Result<()>{
        if matches!(endpoint.kind.as_str(),"mindMap"|"mindMapNode"){
            self.resolve(endpoint,session)?;
        }else{
            session.request(operation(&endpoint.kind),json!({"id":endpoint.id}))?;
        }
        Ok(())
    }

    pub(super) fn title(&mut self,endpoint:&Endpoint,session:&mut Session)->Result<String>{
        if matches!(endpoint.kind.as_str(),"mindMap"|"mindMapNode"){
            let resolved=match self.resolve(endpoint,session){
                Ok(value)=>value,
                Err(error) if error.exit_code==3=>return Ok(if endpoint.kind=="mindMapNode"||endpoint.sub.is_some(){"Missing Mind Map Topic"}else{"Missing Mind Map"}.to_owned()),
                Err(error)=>return Err(error),
            };
            let map=self.map(&resolved.id,session)?.ok_or_else(||CliError::not_found("Mind map not found."))?;
            if let Some(topic)=resolved.sub.as_deref().and_then(|id|find_node(&map["nodes"],id)){
                return Ok(fallback(string(topic,"title").trim(),"Untitled Topic").to_owned());
            }
            return Ok(fallback(string(map,"title"),"Untitled Mind Map").to_owned());
        }
        let entity=match session.request(operation(&endpoint.kind),json!({"id":endpoint.id})){
            Ok(value)=>value,Err(error) if error.exit_code==3=>return Ok(missing_title(&endpoint.kind).to_owned()),
            Err(error)=>return Err(error),
        };
        let title=string(&entity,"title");
        Ok(match endpoint.kind.as_str(){
            "note" if entity["isLocked"].as_bool()==Some(true)=>"Locked Note".to_owned(),
            "note"=>fallback(title.trim(),"Untitled Note").to_owned(),
            "blockPage"=>{
                let page_title=fallback(title.trim(),"Untitled");
                if let Some(block)=endpoint.sub.as_deref().and_then(|id|find_block(&entity["blocks"],id)){
                    let text=own_text(block).split_whitespace().collect::<Vec<_>>().join(" ");
                    let name=if text.is_empty(){block_name(string(block,"type")).to_owned()}else{text.graphemes(true).take(72).collect()};
                    format!("{name} · {page_title}")
                }else{fallback(title.trim(),"Untitled Page").to_owned()}
            }
            "workspaceDatabase"=>fallback(title,"Untitled Database").to_owned(),
            "workspaceItem"=>fallback(title,"Untitled Item").to_owned(),
            "drawioDiagram"=>fallback(title,"Untitled Diagram").to_owned(),
            "topologyMap"=>fallback(title,"Untitled Map").to_owned(),
            _=>missing_title(&endpoint.kind).to_owned(),
        })
    }
}

fn operation(kind:&str)->&str{
    match kind{"note"=>"note.get","blockPage"=>"pages.get","workspaceDatabase"=>"workspace.database.get",
        "workspaceItem"=>"workspace.item.get","drawioDiagram"=>"canvas.get","topologyMap"=>"topology.get",_=>"mindmap.get"}
}
fn missing_title(kind:&str)->&str{
    match kind{"note"=>"Deleted Note","blockPage"=>"Workspace Page","workspaceDatabase"=>"Database",
        "workspaceItem"=>"Database Item","drawioDiagram"=>"Aexus Pad Diagram","topologyMap"=>"Topology Map",_=>"Missing Mind Map"}
}
fn fallback<'a>(value:&'a str,default:&'a str)->&'a str{if value.is_empty(){default}else{value}}
fn string<'a>(value:&'a Value,key:&str)->&'a str{value.get(key).and_then(Value::as_str).unwrap_or("")}

fn find_node<'a>(nodes:&'a Value,id:&str)->Option<&'a Value>{
    let mut pending:Vec<_>=nodes.as_array().into_iter().flatten().collect();
    while let Some(node)=pending.pop(){
        if string(node,"id").eq_ignore_ascii_case(id){return Some(node);}
        pending.extend(node["children"].as_array().into_iter().flatten());
    }
    None
}

fn find_block<'a>(blocks:&'a Value,id:&str)->Option<&'a Value>{
    let mut pending:Vec<_>=blocks.as_array().into_iter().flatten().collect();
    while let Some(block)=pending.pop(){
        if string(block,"id").eq_ignore_ascii_case(id){return Some(block);}
        pending.extend(block["children"].as_array().into_iter().flatten());
        for column in block["columns"].as_array().into_iter().flatten(){
            pending.extend(column["blocks"].as_array().into_iter().flatten());
        }
    }
    None
}

fn own_text(block:&Value)->String{
    let text=string(block,"text");
    if !text.is_empty(){return text.to_owned();}
    let runs:Vec<_>=block["richRuns"].as_array().into_iter().flatten().collect();
    if !runs.is_empty(){return runs.iter().map(|run|string(run,"text")).collect();}
    string(block,"bookmarkURL").to_owned()
}
fn block_name(kind:&str)->&str{
    match kind{
        "heading1"|"heading"=>"Heading 1","heading2"=>"Heading 2","heading3"=>"Heading 3",
        "todo"|"checkListItem"|"checklist"=>"To-do List","bulletList"|"bulletListItem"=>"Bulleted List",
        "numberedList"|"numberedListItem"=>"Numbered List","toggle"|"toggleListItem"=>"Toggle List","callout"=>"Callout",
        "quote"|"studyExcerptEmbed"=>"Quote","codeBlock"=>"Code Block","equation"=>"Math Equation","subpageLink"|"pageLink"=>"Subpage Link",
        "inlineDatabase"|"databaseView"=>"Inline Database","mindMapEmbed"=>"Mind Map Embed","bookmark"=>"Web Bookmark","simpleTable"=>"Table",
        "divider"=>"Divider","columnList"=>"Columns (2 / 3)","syncedBlock"=>"Synced Block","tableOfContents"=>"Table of Contents",
        _=>"Text",
    }
}
