mod hierarchy;

use super::super::{content_string,id,payload,put_bool_fields};
use crate::args::{validate_uuid,GlobalArgs,Options};
use super::presentation;
use crate::error::{CliError,Result};
use crate::{input,output::Output,session::Session};
use serde_json::{json,Value};

pub(super) fn studio_language(studio: &str) -> Result<&'static str> {
    match studio {
        "html" => Ok("html"),
        "markdown" => Ok("markdown"),
        "svg" => Ok("xml"),
        "latex" => Ok("latex"),
        "slides" => Ok("markdown"),
        "data" => Ok("json"),
        _ => Err(CliError::usage(
            "Unknown --studio kind. Expected: html, markdown, svg, latex, slides, data.",
        )),
    }
}

pub(super) fn studio_code_block(code: String, lang: &str) -> Value {
    json!({
        "id": uuid::Uuid::new_v4().to_string().to_uppercase(),
        "type": "codeBlock",
        "text": code,
        "codeLanguage": lang
    })
}

pub fn tree(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    hierarchy::run(verb,rest,session)
}

pub fn run(verb:&str,rest:&[String],globals:&GlobalArgs,session:&mut Session)->Result<Output>{
    match verb {
        "pages"=>{
            let options=Options::parse(rest,&[],&[],&["tree","deleted"])?;
            let deleted=options.has("deleted");
            let pages=session.request("pages.list",json!({"includeDeleted":deleted,"deletedOnly":deleted,
                "includeTemplates":deleted,"includeSyncedSources":deleted}))?;
            let items:Vec<Value>=pages.as_array().ok_or_else(||CliError::runtime("Expected block pages."))?
                .iter().filter(|page|page["isDeleted"].as_bool().unwrap_or(false)==deleted
                    &&(deleted||(page["isTemplate"].as_bool()!=Some(true)&&page["properties"]["_syncedSource"]!="true"))).cloned().collect();
            let text=if options.has("tree")&&!deleted{page_tree_text(&items)}else{
                items.iter().map(|page|format!("{}\t{}{}\tparent:{}",presentation::string(page,"id"),page_title(page),
                    if page["isFavorite"].as_bool()==Some(true){" ★"}else{""},page["parentPageId"].as_str().unwrap_or("root"))).collect::<Vec<_>>().join("\n")
            };
            Ok(Output::raw(Value::Array(items.iter().map(presentation::page).collect()),
                if text.is_empty(){"No block pages.".to_owned()}else{text}))
        }
        "page-get"=>{
            let options=Options::parse(rest,&["format"],&[],&[])?;
            let page_id=id(&options,"page")?;
            let page=session.request("pages.get",json!({"id":page_id}))?;
            let format=options.value("format").or(globals.format.as_deref()).unwrap_or("text").to_lowercase();
            match format.as_str(){
                "json"=>Ok(Output::json(presentation::page(&page))),
                "md"|"markdown"=>{
                    let rendered=session.request("pages.export",json!({"id":page_id,"format":"markdown"}))?;
                    Ok(Output::raw(presentation::page(&page),content_string(&rendered)?))
                }
                "text"|"txt"=>Ok(Output::raw(presentation::page(&page),
                    format!("ID:    {page_id}\nTitle: {}\n---\n{}",page_title(&page),presentation::string(&page,"plainText")))),
                _=>Err(CliError::usage(format!("Unsupported block page format '{format}'. Expected: text, md, json."))),
            }
        }
        "page-create"=>{
            let options=Options::parse(rest,&["title","body","file","parent","folder","studio","code","code-file"],&[],&["favorite"])?;
            let title=options.value("title").or_else(||options.positionals.first().map(String::as_str))
                .filter(|title|!title.trim().is_empty()).ok_or_else(||CliError::usage("Missing block page title."))?;
            let mut data=json!({"title":title,"isFavorite":options.has("favorite")});
            for (option,key) in [("parent","parentPageId"),("folder","folderId")]{
                if let Some(raw)=options.value(option){data[key]=json!(validate_uuid(raw,option)?);}
            }
            if let Some(studio)=options.value("studio"){
                let studio=studio.to_lowercase();
                let lang=studio_language(&studio)?;
                let code=if let Some(path)=options.value("code-file"){input::read_text(path)?}
                    else if let Some(inline)=options.value("code"){inline.to_owned()}
                    else if let Some(path)=options.value("file"){input::read_text(path)?}
                    else if let Some(body)=options.value("body"){body.to_owned()}
                    else{String::new()};
                data["icon"]=json!(format!("studio.{studio}"));
                data["properties"]=json!({"aexusStudioKind":studio});
                data["blocks"]=json!([studio_code_block(code, lang)]);
            } else if let Some(path)=options.value("file"){data["markdown"]=json!(input::read_text(path)?);}
            else if let Some(body)=options.value("body"){data["markdown"]=json!(body);}
            Ok(presentation::summary(session.request("pages.create",data)?))
        }
        "page-update"=>update(rest,session),
        "page-delete"=>{
            let options=Options::parse(rest,&[],&[],&["permanent"])?;
            let page_id=id(&options,"page")?;
            session.request("pages.get",json!({"id":page_id}))?;
            let permanent=options.has("permanent");
            session.request(if permanent{"trash.purge"}else{"pages.delete"},json!({"id":page_id,"kind":"notion"}))?;
            Ok(Output::raw(json!({"deletedId":page_id,"permanent":permanent}),format!("Deleted block page {page_id}")))
        }
        "page-duplicate"=>{
            let options=Options::parse(rest,&[],&[],&[])?;
            let page_id=id(&options,"page")?;
            let page=session.request("pages.get",json!({"id":page_id}))?;
            if page["isDeleted"].as_bool()==Some(true)||page["isTemplate"].as_bool()==Some(true)||page["properties"]["_syncedSource"]=="true"{
                return Err(CliError::not_found(format!("Block page not found: {page_id}")));
            }
            let copy=session.request("tree.duplicate",json!({"id":page_id,"kind":"notion"}))?;
            Ok(presentation::summary(copy))
        }
        "page-to-note"|"page-from-note"|"page-to-mindmap"|"page-embed-db"|"templates"|"template-apply"=>bridge(verb,rest,session),
        _=>Err(CliError::usage(format!("Unknown page action '{verb}'."))),
    }
}

fn bridge(verb:&str,rest:&[String],session:&mut Session)->Result<Output>{
    let values:&[&str]=match verb{
        "page-from-note"=>&["parent","password"],"page-embed-db"=>&["title"],
        "template-apply"=>&["title","parent","page"],_=>&[],
    };
    let options=Options::parse(rest,values,&[],&[])?;
    if verb=="templates"{
        let templates=session.request("pages.template.list",json!({}))?;
        let data=presentation::template_summaries(&templates);
        let text=data.as_array().into_iter().flatten().map(|template|format!("{}\t{}\t{}",
            presentation::string(template,"id"),presentation::string(template,"title"),presentation::string(template,"kind"))).collect::<Vec<_>>().join("\n");
        return Ok(Output::raw(data,text));
    }
    let operation=match verb{
        "page-to-note"=>"pages.convertToNote","page-from-note"=>"pages.fromNote","page-to-mindmap"=>"pages.toMindmap",
        "page-embed-db"=>"pages.embedDatabase",_=>"pages.template.apply",
    };
    let raw=options.required(0,"entity or template ID")?;
    let id=if verb=="template-apply"{raw.to_owned()}else{validate_uuid(raw,if verb=="page-from-note"{"note"}else{"block page"})?};
    let mut data=payload(&options,&[("password","password"),("title","title")]);
    data["id"]=json!(id);
    for (option,key) in [("parent","parentPageId"),("page","targetPageId")]{
        if let Some(raw)=options.value(option){data[key]=json!(validate_uuid(raw,option)?);}
    }
    if data.get("targetPageId").is_some()&&data.get("parentPageId").is_some(){return Err(CliError::usage("Choose --parent or --page."));}
    if verb=="page-embed-db"&&data.get("title").is_none(){data["title"]=json!("内嵌任务看板");}
    Ok(presentation::summary(session.request(operation,data)?))
}

pub(super) fn update(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["title","body","file","append","favorite","full-width","small-text","font","cover","icon","description","studio","code","code-file"],&["property","remove-property"],&[])?;
    let raw_id=options.required(0,"page ID")?;
    let page_id=if raw_id.get(..7).is_some_and(|p|p.eq_ignore_ascii_case("notion:")){
        validate_uuid(&raw_id[7..],"page")?
    }else{
        id(&options,"page")?
    };
    let mut data=payload(&options,&[("title","title"),("description","pageDescription")]);
    if let Some(icon)=options.value("icon"){data["icon"]=json!(if icon.is_empty(){"doc.richtext"}else{icon});}
    data["id"]=json!(page_id);
    put_bool_fields(&mut data,&options,&[("favorite","isFavorite"),("full-width","isFullWidth"),("small-text","isSmallText")])?;
    if let Some(font)=options.value("font"){
        let font=font.to_lowercase();
        if !matches!(font.as_str(),"default"|"serif"|"mono"){return Err(CliError::usage("Choose font default, serif, or mono."));}
        data["fontStyle"]=json!(font);
    }
    if let Some(cover)=options.value("cover"){
        let cover=cover.to_lowercase();
        if !matches!(cover.as_str(),"none"|"paper"|"ocean"|"sage"|"dusk"|"amber"|"royal"|"rose"|"graphite"|"sunset"|"sand"|"aurora"|"midnight"){
            return Err(CliError::usage("Invalid --cover. Choose a built-in cover preset or none."));
        }
        data["coverStyle"]=if cover=="none"{Value::Null}else{json!(cover)};
    }
    let has_studio_edit=options.value("studio").is_some()||options.value("code").is_some()||options.value("code-file").is_some();
    if !has_studio_edit{
        if let Some(path)=options.value("file"){data["markdown"]=json!(input::read_text(path)?);}
        else if let Some(body)=options.value("body"){data["markdown"]=json!(body);}
        else if let Some(append)=options.value("append"){data["appendMarkdown"]=json!(append);}
    }
    let has_prop_edit=!options.many("property").is_empty()||!options.many("remove-property").is_empty();
    if has_studio_edit||has_prop_edit{
        let page=session.request("pages.get",json!({"id":page_id}))?;
        let mut properties=presentation::object(&page["properties"]);
        if has_studio_edit{
            let studio=options.value("studio").map(str::to_lowercase)
                .or_else(||page["properties"]["aexusStudioKind"].as_str().map(str::to_owned))
                .unwrap_or_else(||"html".to_owned());
            let lang=studio_language(&studio)?;
            properties.insert("aexusStudioKind".to_owned(),json!(studio));
            if options.value("icon").is_none()&&options.value("studio").is_some(){data["icon"]=json!(format!("studio.{studio}"));}
            let code_opt=if let Some(path)=options.value("code-file"){Some(input::read_text(path)?)}
                else if let Some(inline)=options.value("code"){Some(inline.to_owned())}
                else if let Some(path)=options.value("file"){Some(input::read_text(path)?)}
                else{options.value("body").map(str::to_owned)};
            if let Some(code)=code_opt{
                let mut blocks=page["blocks"].as_array().cloned().unwrap_or_default();
                if let Some(existing)=blocks.iter_mut().find(|b|b["type"].as_str()==Some("codeBlock")){
                    existing["text"]=json!(code);
                    existing["codeLanguage"]=json!(lang);
                }else{
                    blocks.insert(0,studio_code_block(code, lang));
                }
                data["blocks"]=Value::Array(blocks);
            }
        }
        for assignment in options.many("property"){
            let (key,value)=assignment.split_once('=').ok_or_else(||CliError::usage("--property expects key=value."))?;
            validate_property_key(key)?;properties.insert(key.trim().to_owned(),json!(value));
        }
        for key in options.many("remove-property"){validate_property_key(key)?;properties.remove(key.trim());}
        data["properties"]=Value::Object(properties);
    }
    Ok(presentation::summary(session.request("pages.update",data)?))
}

fn validate_property_key(key:&str)->Result<()>{
    if key.trim().is_empty()||key.trim().starts_with('_'){Err(CliError::usage("Property names cannot be empty or start with '_'."))}else{Ok(())}
}

fn page_title(page:&Value)->&str{
    presentation::page_title(page)
}

fn page_tree_text(pages:&[Value])->String{
    use std::collections::{HashMap,HashSet};
    let mut sorted:Vec<&Value>=pages.iter().collect();
    sorted.sort_by(|a,b|a["sortOrder"].as_f64().unwrap_or(0.0).total_cmp(&b["sortOrder"].as_f64().unwrap_or(0.0))
        .then_with(||a["createdAt"].as_f64().unwrap_or(0.0).total_cmp(&b["createdAt"].as_f64().unwrap_or(0.0))));
    let ids:HashSet<String>=sorted.iter().filter_map(|page|page["id"].as_str().map(str::to_lowercase)).collect();
    let mut children:HashMap<String,Vec<&Value>>=HashMap::new();
    for page in sorted{
        let id=page["id"].as_str().unwrap_or("").to_lowercase();
        let parent=page["parentPageId"].as_str().map(str::to_lowercase)
            .filter(|parent|parent!=&id&&ids.contains(parent)).unwrap_or_default();
        children.entry(parent).or_default().push(page);
    }
    let mut stack:Vec<(&Value,usize)>=children.get("").into_iter().flatten().rev().map(|page|(*page,0)).collect();
    let mut visited=HashSet::new();
    let mut lines=Vec::new();
    while let Some((page,depth))=stack.pop(){
        let id=page["id"].as_str().unwrap_or("");
        if !visited.insert(id.to_lowercase()){continue;}
        lines.push(format!("{}- {id}\t{}","  ".repeat(depth),page_title(page)));
        if let Some(children)=children.get(&id.to_lowercase()){
            stack.extend(children.iter().rev().map(|child|(*child,depth+1)));
        }
    }
    lines.join("\n")
}
