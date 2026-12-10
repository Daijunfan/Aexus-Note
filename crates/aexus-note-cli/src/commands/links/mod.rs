mod display;
mod endpoint;
mod graph;
mod mutations;
mod presentation;
mod resolution;

use endpoint::Endpoint;
use resolution::Resolver;
use crate::args::Options;
use crate::error::{CliError,Result};
use crate::{output::Output,session::Session};
use serde_json::{json,Value};

pub fn run(tokens:&[String],session:&mut Session)->Result<Output>{
    let(verb,rest)=super::action(tokens)?;
    match verb{
        "list"=>list(rest,session),
        "add"=>mutations::add(rest,session),
        "remove"=>mutations::remove(rest,session),
        "graph"=>graph::run(rest,session),
        _=>Err(CliError::usage(format!("Unknown link action '{verb}'."))),
    }
}

fn list(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["kind","id","sub","entity"],&[],&[])?;
    let mut resolver=Resolver::default();
    let scope=Endpoint::scope(&options)?.map(|endpoint|resolver.resolve(&endpoint,session)).transpose()?;
    let links=if scope.as_ref().is_some_and(|scope|scope.kind=="mindMap"){
        resolver.graph_links(scope.as_ref(),session)?
    }else{
        let payload=scope.as_ref().map_or_else(||json!({}),|scope|json!({"kind":scope.kind,"entityId":scope.id,"subId":scope.sub}));
        session.request("cross-link.list",payload)?.as_array().cloned().ok_or_else(||CliError::runtime("Expected cross-links."))?
    };
    let mut result=Vec::new();
    for link in &links{
        let mut value=presentation::resolved_link(link);
        value["sourceTitle"]=json!(resolver.title(&Endpoint::from_link(link,"source"),session)?);
        value["targetTitle"]=json!(resolver.title(&Endpoint::from_link(link,"target"),session)?);
        result.push(value);
    }
    if scope.as_ref().is_none_or(Endpoint::whole_note){
        let notes=session.request("note.link.list",json!({}))?;
        let mut selected:Vec<&Value>=notes.as_array().into_iter().flatten().filter(|link|{
            scope.as_ref().is_none_or(|scope|["sourceNoteId","targetNoteId"].iter()
                .any(|key|presentation::string(link,key).eq_ignore_ascii_case(&scope.id)))
        }).collect();
        // Native scoped queries concatenate outgoing links before backlinks.
        if let Some(scope)=&scope{selected.sort_by_key(|link|!presentation::string(link,"sourceNoteId").eq_ignore_ascii_case(&scope.id));}
        for link in selected{
            let source=presentation::string(link,"sourceNoteId");
            let target=presentation::string(link,"targetNoteId");
            let duplicate=links.iter().any(|existing|{
                let s=Endpoint::from_link(existing,"source");let t=Endpoint::from_link(existing,"target");
                s.whole_note()&&t.whole_note()&&s.id.eq_ignore_ascii_case(source)&&t.id.eq_ignore_ascii_case(target)
                    &&matches!(presentation::string(existing,"relationType"),""|"reference")
            });
            if !duplicate{
                let endpoint=Endpoint{kind:"note".to_owned(),id:source.to_owned(),sub:None};
                result.push(presentation::resolved_note(link,resolver.title(&endpoint,session)?));
            }
        }
    }
    let text=if result.is_empty(){"No links.".to_owned()}else{result.iter().map(|link|presentation::row(link,true)).collect::<Vec<_>>().join("\n")};
    Ok(Output::raw(json!(result),text))
}
