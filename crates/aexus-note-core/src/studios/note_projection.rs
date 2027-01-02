use rusqlite::{Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{document,notes,util,Error,Result};

fn run(text:&str)->Value{document::paragraph(text,"body")["runs"][0].clone()}

pub(super) fn add(document:&mut Value,target:&str,title:&str)->Result<()>{
    add_with_policy(document,target,title,true)
}

fn add_with_policy(document:&mut Value,target:&str,title:&str,check_text_references:bool)->Result<()>{
    let trimmed=title.trim();
    let display=if trimmed.is_empty(){"Untitled Note"}else{trimmed};
    let folded=crate::search::fold(display);
    if document::references(document).iter().any(|reference|
        reference.target_id.as_deref().is_some_and(|id|id.eq_ignore_ascii_case(target))||
        (check_text_references&&!trimmed.is_empty()&&reference.target_id.is_none()
            &&crate::search::fold(reference.title.trim())==folded)){return Ok(());}
    let mut link=run(display);
    link["link"]=json!({"note":{"noteId":target,"title":display}});
    let segments=document["segments"].as_array_mut().ok_or_else(||Error::Message("Missing note segments".into()))?;
    if let Some(index)=segments.iter().rposition(|segment|segment.get("richText").is_some()){
        let paragraphs=segments[index]["richText"]["paragraphs"].as_array_mut()
            .ok_or_else(||Error::Message("Missing rich-text paragraphs".into()))?;
        while paragraphs.len()>1&&paragraphs.last().is_some_and(|p|p["style"].as_str()==Some("body")
            &&document::paragraph_text(p).trim().is_empty()&&p["runs"].as_array().into_iter().flatten().all(|r|r["link"].is_null())){
            paragraphs.pop();
        }
        if let Some(last)=paragraphs.last_mut().filter(|p|p["style"].as_str()==Some("body")
            &&p["runs"][0]["text"].as_str().is_some_and(|text|text.starts_with("→ "))){
            let runs=last["runs"].as_array_mut().ok_or_else(||Error::Message("Missing paragraph runs".into()))?;
            runs.push(run("  ·  "));runs.push(link);
        }else{
            let mut paragraph=document::paragraph("→ ","body");
            paragraph["runs"].as_array_mut().ok_or_else(||Error::Message("Missing paragraph runs".into()))?.push(link);
            paragraphs.push(paragraph);
        }
    }else{
        let mut paragraph=document::paragraph("→ ","body");
        paragraph["runs"].as_array_mut().ok_or_else(||Error::Message("Missing paragraph runs".into()))?.push(link);
        segments.push(json!({"richText":{"id":util::new_id(),"paragraphs":[paragraph]}}));
    }
    Ok(())
}

fn remove(document:&mut Value,target:&str,title:&str)->Result<()>{
    let title=title.trim();
    let wiki=if title.is_empty(){None}else{Some(regex::Regex::new(&format!(r"(?i)\[\[\s*({})\s*\]\]",regex::escape(title)))
        .map_err(|e|Error::Message(e.to_string()))?)};
    let quick=if title.is_empty(){None}else{Some(regex::Regex::new(&format!(r#"(?i)(^|[\s(\[{{"'“‘])>>\s*({})([\s.,;:!?)]*$)"#,regex::escape(title)))
        .map_err(|e|Error::Message(e.to_string()))?)};
    for segment in document["segments"].as_array_mut().into_iter().flatten(){
        let Some(paragraphs)=segment.get_mut("richText").and_then(|rich|rich.get_mut("paragraphs")).and_then(Value::as_array_mut)else{continue};
        let mut next=Vec::new();
        for mut paragraph in paragraphs.drain(..){
            let runs=paragraph["runs"].as_array().cloned().unwrap_or_default();
            let flow=paragraph["style"].as_str()==Some("body")&&runs.first().is_some_and(|r|r["text"].as_str()==Some("→ "))
                &&runs.iter().skip(1).all(|r|r["link"].get("note").is_some()||
                    (r["text"].as_str()==Some("  ·  ")&&r["link"].is_null()));
            let mut filtered=Vec::new();
            for mut text_run in runs{
                if text_run["link"]["note"]["noteId"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(target)){
                    if flow{continue;}
                    if let Some(object)=text_run.as_object_mut(){object.remove("link");}
                }
                if let Some(text)=text_run["text"].as_str(){
                    let mut text=text.to_owned();
                    if let Some(regex)=&wiki{text=regex.replace_all(&text,"$1").into_owned();}
                    if let Some(regex)=&quick{text=regex.replace_all(&text,"$1$2$3").into_owned();}
                    text_run["text"]=json!(text);
                }
                filtered.push(text_run);
            }
            if flow{
                let remaining:Vec<_>=filtered.into_iter().filter(|r|!r["link"].is_null()).collect();
                if remaining.is_empty(){continue;}
                let mut rebuilt=vec![run("→ ")];
                for(index,link)in remaining.into_iter().enumerate(){
                    if index>0{rebuilt.push(run("  ·  "));}rebuilt.push(link);
                }
                paragraph["runs"]=json!(rebuilt);
            }else{
                if filtered.is_empty(){filtered.push(run(""));}
                paragraph["runs"]=json!(filtered);
            }
            next.push(paragraph);
        }
        if next.is_empty(){next.push(document::paragraph("","body"));}
        *paragraphs=next;
    }
    Ok(())
}

/// The caller has validated both endpoints and resolved same-title text
/// references before choosing the exact target UUID.
pub(crate) fn edit_explicit_connection(
    document: &mut Value,
    target: &str,
    title: &str,
    connected: bool,
) -> Result<()> {
    if connected {
        add_with_policy(document, target, title, false)
    } else {
        remove(document, target, title)
    }
}

#[allow(dead_code)]
pub(crate) fn update_link(conn:&Connection,source:&str,target:&str,adding:bool)->Result<()>{
    if source.eq_ignore_ascii_case(target){return Ok(());}
    let source_id=conn.query_row("SELECT id FROM notes WHERE upper(id)=upper(?1) AND is_locked=0 AND is_deleted=0",
        [source],|r|r.get::<_,String>(0)).optional()?;
    let Some(source_id)=source_id else{return Ok(())};
    let original=notes::get(conn,&source_id)?["document"].clone();
    let mut doc=original.clone();
    if adding{
        let target_meta=conn.query_row("SELECT id,title FROM notes WHERE upper(id)=upper(?1) AND is_locked=0 AND is_deleted=0",
            [target],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?))).optional()?;
        let Some((target_id,title))=target_meta else{return Ok(())};
        // Explicit repository connections do not treat a same-title text reference
        // resolving to another note as an authored link to this target.
        let has_text_reference=document::references(&doc).iter().any(|reference|
            reference.target_id.is_none()&&crate::search::fold(reference.title.trim())==crate::search::fold(title.trim()));
        if has_text_reference{add_with_policy(&mut doc,&target_id,&title,false)?;}
        else{add(&mut doc,&target_id,&title)?;}
    }else{
        let existing=notes::links(conn,&source_id,false)?;
        let title=existing.as_array().into_iter().flatten()
            .find(|link|link["targetNoteId"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(target)))
            .and_then(|link|link["targetTitle"].as_str()).unwrap_or("").trim();
        let mut removable_title=String::new();
        if !title.is_empty(){
            let mut statement=conn.prepare("SELECT id,title FROM notes WHERE is_deleted=0 AND is_locked=0 ORDER BY rowid")?;
            let rows=statement.query_map([],|row|Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?)))?;
            for row in rows{
                let(id,candidate)=row?;
                if crate::search::fold(candidate.trim())==crate::search::fold(title){
                    if id.eq_ignore_ascii_case(target){removable_title=title.to_owned();}
                    break;
                }
            }
        }
        // Structured identifiers can still be removed when the target was purged.
        remove(&mut doc,target,&removable_title)?;
    }
    if doc!=original{notes::save_document(conn,&source_id,&doc)?;}
    Ok(())
}
