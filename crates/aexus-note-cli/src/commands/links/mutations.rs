use super::{endpoint::Endpoint,presentation,resolution::Resolver};
use crate::args::{validate_uuid,Options};
use crate::error::{CliError,Result};
use crate::{output::Output,session::Session};
use serde_json::{json,Value};

pub(super) fn add(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["from","to","relation"],&[],&[])?;
    let mut resolver=Resolver::default();
    let source=resolver.resolve(&Endpoint::parse(options.required_value("from")?)?,session)?;
    let target=resolver.resolve(&Endpoint::parse(options.required_value("to")?)?,session)?;
    if source==target{return Err(CliError::usage(format!("Cannot create self-link on {}:{}.",source.kind,source.id)));}
    let relation=options.value("relation").unwrap_or("").trim();
    if source.whole_note()&&target.whole_note()&&matches!(relation,""|"reference"){
        set_connection(&source.id,&target.id,true,session)?;
        let links=session.request("note.link.list",json!({}))?;
        let link=links.as_array().into_iter().flatten().find(|link|pair_matches(link,&source.id,&target.id))
            .ok_or_else(||CliError::runtime("Could not save the visible note connection."))?;
        let value=presentation::resolved_note(link,resolver.title(&source,session)?);
        let text=presentation::row(&value,true);
        return Ok(Output::raw(value,text));
    }
    for(endpoint,label)in[(&source,"Source"),(&target,"Target")]{
        resolver.ensure_exists(endpoint,session).map_err(|error|{
            if error.exit_code==3{CliError::not_found(format!("{label} entity not found: {}:{}",endpoint.kind,endpoint.id))}else{error}
        })?;
    }
    let saved=session.request("cross-link.create",json!({"sourceKind":source.kind,"sourceId":source.id,"sourceSubId":source.sub,
        "targetKind":target.kind,"targetId":target.id,"targetSubId":target.sub,"relationType":relation}))?;
    let text=presentation::row(&saved,false);
    Ok(Output::raw(presentation::cross_link(&saved),text))
}

pub(super) fn remove(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["from","to","id"],&[],&[])?;
    if let Some(raw)=options.positionals.first().map(String::as_str).or_else(||options.value("id")){
        if let Some((source,target))=note_pair(raw){
            if !set_connection(&source,&target,false,session)?{
                return Err(CliError::not_found(format!("Note connection not found: {raw}")));
            }
            return Ok(Output::raw(json!({"removedId":raw}),"Unlinked the notes and kept their readable text."));
        }
        let id=validate_uuid(raw,"link")?;
        let result=session.request("cross-link.delete",json!({"id":id}))?;
        if result["deleted"].as_bool()!=Some(true){return Err(CliError::not_found(format!("Cross-link not found: {id}")));}
        return Ok(Output::raw(json!({"removedId":id}),format!("Removed cross-link {id}")));
    }
    let source=Endpoint::parse(options.required_value("from")?)?;
    let target=Endpoint::parse(options.required_value("to")?)?;
    if source.whole_note()&&target.whole_note(){
        let changed=set_connection(&source.id,&target.id,false,session)?;
        let count=usize::from(changed)+unlink(&source,&target,session)?;
        let text=if count>0{"Unlinked the notes and kept their readable text."}else{"No note connection to remove."};
        return Ok(Output::raw(json!({"removedCount":count}),text));
    }
    let mut resolver=Resolver::default();
    let resolved_source=resolver.resolve(&source,session);
    let resolved_target=resolver.resolve(&target,session);
    if let(Ok(source),Ok(target))=(resolved_source,resolved_target){
        if let Some(scope)=[&source,&target].into_iter().find(|endpoint|endpoint.kind=="mindMap"){
            let links=resolver.graph_links(Some(scope),session)?;
            let matches:Vec<_>=links.iter().filter(|link|source.matches(link,"source",true)&&target.matches(link,"target",true)).collect();
            for link in &matches{session.request("cross-link.delete",json!({"id":link["id"]}))?;}
            return Ok(Output::raw(json!({"removedCount":matches.len()}),format!("Removed {} cross-link(s).",matches.len())));
        }
    }
    let count=unlink(&source,&target,session)?;
    Ok(Output::raw(json!({"removedCount":count}),format!("Removed {count} cross-link(s).")))
}

fn unlink(source:&Endpoint,target:&Endpoint,session:&mut Session)->Result<usize>{
    let result=session.request("cross-link.unlink",json!({"sourceKind":source.kind,"sourceId":source.id,"sourceSubId":source.sub,
        "targetKind":target.kind,"targetId":target.id,"targetSubId":target.sub}))?;
    Ok(result["deleted"].as_u64().unwrap_or(0)as usize)
}

fn set_connection(source:&str,target:&str,connected:bool,session:&mut Session)->Result<bool>{
    let result=session.request("note.connection.set",json!({"sourceId":source,"targetId":target,"connected":connected}))?;
    result["changed"].as_bool().ok_or_else(||CliError::runtime("Expected the note connection change result."))
}

fn note_pair(raw:&str)->Option<(String,String)>{
    let(source,target)=raw.split_once("->")?;
    Some((validate_uuid(source,"source note").ok()?,validate_uuid(target,"target note").ok()?))
}

fn pair_matches(link:&Value,source:&str,target:&str)->bool{
    presentation::string(link,"sourceNoteId").eq_ignore_ascii_case(source)
        &&presentation::string(link,"targetNoteId").eq_ignore_ascii_case(target)
}
