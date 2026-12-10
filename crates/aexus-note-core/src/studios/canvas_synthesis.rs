use std::collections::{HashMap,HashSet,VecDeque};
use rusqlite::{Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{document,notes,util,Result};

fn text_run(text:&str)->Value{document::paragraph(text,"body")["runs"][0].clone()}
fn linked_run(id:&str,title:&str)->Value{
    let mut run=text_run(title);run["link"]=json!({"note":{"noteId":id,"title":title}});run
}
fn checklist(note:&Value)->Vec<Value>{
    note["document"]["segments"].as_array().into_iter().flatten()
        .flat_map(|segment|segment["richText"]["paragraphs"].as_array().into_iter().flatten())
        .filter(|paragraph|paragraph["style"].as_str()==Some("checklist")).cloned().collect()
}
fn count(note:&Value)->(usize,usize){
    let items=checklist(note);
    (items.iter().filter(|item|item["isChecked"].as_bool()==Some(true)).count(),items.len())
}
fn title(note:&Value,fallback:&str,trim:bool)->String{
    if note["isLocked"].as_bool()==Some(true)&&note["isUnlocked"].as_bool()!=Some(true){return "Locked Note".into();}
    let raw=note["title"].as_str().unwrap_or("");
    let value=if trim{raw.trim()}else{raw};
    if value.is_empty(){fallback.to_owned()}else{value.to_owned()}
}

pub(super) fn compile(conn:&Connection,p:&Value,readable:&HashMap<String,Value>)->Result<Value>{
    let diagram=super::canvas::get(conn,util::required_str(p,"id")?)?;
    let bindings=&diagram["bindings"];
    let mut ids=Vec::new();
    let mut note_map=HashMap::new();
    for binding in bindings.as_array().into_iter().flatten(){
        let id=util::required_str(binding,"noteId")?;
        if note_map.contains_key(id){continue;}
        let existing=conn.query_row("SELECT id FROM notes WHERE id=?1 AND is_deleted=0",[id],|r|r.get::<_,String>(0)).optional()?;
        if existing.is_none(){continue;}
        let note=readable.get(id).cloned().map(Ok).unwrap_or_else(||notes::get(conn,id))?;
        ids.push(id.to_owned());note_map.insert(id.to_owned(),note);
    }
    let mut outgoing:HashMap<String,Vec<String>>=HashMap::new();
    let mut degree:HashMap<String,usize>=ids.iter().map(|id|(id.clone(),0)).collect();
    let mut edge_count=0;
    for edge in diagram["directedEdges"].as_array().into_iter().flatten(){
        let source=util::required_str(edge,"sourceNoteId")?;
        let target=util::required_str(edge,"targetNoteId")?;
        if source==target||!note_map.contains_key(source)||!note_map.contains_key(target){continue;}
        outgoing.entry(source.to_owned()).or_default().push(target.to_owned());
        *degree.entry(target.to_owned()).or_default()+=1;edge_count+=1;
    }
    let mut queue:VecDeque<_>=ids.iter().filter(|id|degree.get(*id)==Some(&0)).cloned().collect();
    let mut visited=HashSet::new();
    let mut ordered=Vec::new();
    while let Some(id)=queue.pop_front(){
        if !visited.insert(id.clone()){continue;}
        ordered.push(id.clone());
        for target in outgoing.get(&id).into_iter().flatten(){
            if let Some(degree)=degree.get_mut(target){*degree=degree.saturating_sub(1);if *degree==0{queue.push_back(target.clone());}}
        }
    }
    ordered.extend(ids.into_iter().filter(|id|!visited.contains(id)));
    let readable_note=|note:&Value|note["isLocked"].as_bool()!=Some(true)||note["isUnlocked"].as_bool()==Some(true);
    let(done,total)=ordered.iter().filter_map(|id|note_map.get(id)).filter(|note|readable_note(note))
        .map(count).fold((0,0),|(done,total),(d,t)|(done+d,total+t));
    let diagram_title=diagram["title"].as_str().unwrap_or("Untitled Diagram");
    let mut summary=format!("Compiled from Aexus Pad diagram \"{diagram_title}\" · {} linked module notes · {edge_count} flow connections",ordered.len());
    if total>0{summary.push_str(&format!(" · Tasks {done}/{total} completed."));}else{summary.push('.');}
    let mut quote=document::paragraph(&summary,"blockQuote");quote["runs"][0]["isItalic"]=json!(true);
    let mut segments=vec![json!({"richText":{"id":util::new_id(),"paragraphs":[
        document::paragraph(&format!("{diagram_title} — Architecture Synthesis"),"body"),quote]}})];
    if !ordered.is_empty(){
        let mut rows=vec![vec!["Order".to_owned(),"Module / Node".into(),"Page".into(),"Tasks".into(),"Downstream".into()]];
        for(index,id)in ordered.iter().enumerate(){
            let Some(note)=note_map.get(id)else{continue};
            let page=bindings.as_array().into_iter().flatten().find(|binding|binding["noteId"].as_str()==Some(id.as_str()))
                .and_then(|binding|binding["pageName"].as_str()).unwrap_or("Page-1");
            let(d,t)=count(note);
            let tasks=if !readable_note(note){"Locked".into()}else if t>0{format!("{d}/{t}")}else{"—".into()};
            let downstream:Vec<_>=outgoing.get(id).into_iter().flatten().filter_map(|id|note_map.get(id)).map(|note|title(note,"Untitled",false)).collect();
            rows.push(vec![(index+1).to_string(),title(note,"Untitled Note",false),page.to_owned(),tasks,
                if downstream.is_empty(){"Terminal".into()}else{downstream.join(", ")}]);
        }
        segments.push(json!({"table":{"id":util::new_id(),"data":{"rows":rows,"hasHeaderRow":true}}}));
    }
    let mut paragraphs=Vec::new();
    for(index,id)in ordered.iter().enumerate(){
        let Some(note)=note_map.get(id).filter(|note|readable_note(note))else{continue};
        let mut heading=document::paragraph("","heading");
        let mut prefix=text_run(&format!("{}. ",index+1));prefix["isBold"]=json!(true);
        let mut link=linked_run(id,&title(note,"Untitled Module",true));link["isBold"]=json!(true);
        heading["runs"]=json!([prefix,link]);paragraphs.push(heading);
        if let Some(tags)=note["tags"].as_array().filter(|tags|!tags.is_empty()){
            let runs:Vec<_>=tags.iter().filter_map(Value::as_str).map(|tag|{
                let mut run=text_run(&format!("#{tag} "));run["tagName"]=json!(tag);run
            }).collect();
            let mut paragraph=document::paragraph("","body");paragraph["runs"]=json!(runs);paragraphs.push(paragraph);
        }
        if let Some(snippet)=note["snippet"].as_str().map(str::trim).filter(|s|!s.is_empty()){
            paragraphs.push(document::paragraph(snippet,"body"));
        }
        for item in checklist(note){
            let text=document::paragraph_text(&item);
            if !text.trim().is_empty(){
                let mut paragraph=document::paragraph(text.trim(),"checklist");
                paragraph["isChecked"]=json!(item["isChecked"].as_bool().unwrap_or(false));paragraphs.push(paragraph);
            }
        }
        if let Some(targets)=outgoing.get(id).filter(|targets|!targets.is_empty()){
            let mut prefix=text_run("Flows into: ");prefix["isBold"]=json!(true);
            let mut runs=vec![prefix];
            for(index,target)in targets.iter().enumerate(){
                if let Some(note)=note_map.get(target){
                    if index>0{runs.push(text_run("  ·  "));}runs.push(linked_run(target,&title(note,"Untitled",false)));
                }
            }
            let mut paragraph=document::paragraph("","body");paragraph["runs"]=json!(runs);paragraphs.push(paragraph);
        }
    }
    if paragraphs.is_empty(){paragraphs.push(document::paragraph("","body"));}
    segments.push(json!({"richText":{"id":util::new_id(),"paragraphs":paragraphs}}));
    let mut doc=json!({"schemaVersion":1,"segments":segments});
    if let Some(title)=util::optional_str(p,"title"){document::set_title(&mut doc,title)?;}
    let note=notes::execute(conn,"note.create",&json!({"document":doc,"folderId":p.get("folderId").unwrap_or(&diagram["folderId"])}))?;
    super::links::execute(conn,"cross-link.create",&json!({"sourceKind":"drawioDiagram","sourceId":diagram["id"],
        "targetKind":"note","targetId":note["id"],"relationType":"compiledTo"}))?;
    Ok(note)
}
