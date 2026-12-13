use crate::workspace::{array, boolean, number, required, string};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashMap;
use unicode_segmentation::UnicodeSegmentation;

pub(crate) fn paragraph(text:&str)->Value{
    json!({
        "id":crate::util::new_id(),"type":"paragraph","text":text,"richRuns":[],
        "isChecked":false,"isExpanded":true,"indentLevel":0,"calloutIcon":"💡",
        "colorTone":"default","textColorTone":"default","codeLanguage":"swift",
        "showLineNumbers":true,"wrapCode":false,"columns":[],"children":[],"metadata":{}
    })
}

fn elements<'a>(block: &'a Value, key: &str) -> &'a [Value] {
    block[key].as_array().map(Vec::as_slice).unwrap_or_default()
}

pub(crate) fn own_text(block:&Value)->String{
    let text=string(block,"text").unwrap_or("");
    if !text.is_empty(){return text.to_owned();}
    let runs=elements(block,"richRuns");
    if !runs.is_empty(){return runs.iter().filter_map(|r|string(r,"text")).collect();}
    string(block,"bookmarkURL").unwrap_or("").to_owned()
}

pub(crate) fn plain_text(blocks:&[Value])->String{
    let mut parts=Vec::new();
    visit(blocks,&mut |block|{
        let text=own_text(block);
        if !text.is_empty(){parts.push(text);}
        if string(block,"type")==Some("simpleTable"){
            for row in table_rows(block){parts.push(row.join("\t"));}
        }
    });
    parts.join("\n")
}

pub(crate) fn visit(blocks:&[Value],visitor:&mut impl FnMut(&Value)){
    for block in blocks{
        visitor(block);
        visit(elements(block,"children"),visitor);
        for column in elements(block,"columns"){visit(elements(column,"blocks"),visitor);}
    }
}

pub(super) fn stats(blocks:&[Value],text:&str)->Value{
    let mut count=0;
    let mut todos=0;
    let mut checked=0;
    let mut headings=0;
    visit(blocks,&mut |block|{
        count+=1;
        let kind=string(block,"type").unwrap_or("paragraph");
        if kind=="todo"{todos+=1;if boolean(block,"isChecked",false){checked+=1;}}
        if ["heading1","heading2","heading3"].contains(&kind){headings+=1;}
    });
    json!({"blocks":count,"blockCount":count,"words":text.split_whitespace().count(),"characters":text.graphemes(true).count(),
        "todoTotal":todos,"todoCompleted":checked,"headings":headings})
}

pub(crate) fn headings(blocks:&[Value])->Value{
    let mut result=Vec::new();
    visit(blocks,&mut |block|{
        if let Some(level)=match string(block,"type"){Some("heading1")=>Some(1),Some("heading2")=>Some(2),Some("heading3")=>Some(3),_=>None}{
            result.push(json!({"id":block["id"],"blockId":block["id"],"level":level,"title":own_text(block)}));
        }
    });
    Value::Array(result)
}

pub(crate) fn table_rows(block:&Value)->Vec<Vec<String>>{
    let raw=block["metadata"]["tableRowsJSON"].as_str().unwrap_or("");
    serde_json::from_str::<Vec<Vec<String>>>(raw).ok().filter(|v|!v.is_empty())
        .unwrap_or_else(||vec![vec!["Column 1".into(),"Column 2".into(),"Column 3".into()],vec![String::new();3],vec![String::new();3]])
}

mod wire;

pub(crate) fn normalize(blocks:&[Value])->Result<Vec<Value>>{
    wire::normalize(blocks,0)
}

pub(crate) fn fresh_ids(block:&mut Value){
    collect_fresh_ids(block,&mut HashMap::new());
}

pub(crate) fn collect_fresh_ids(block:&mut Value,ids:&mut HashMap<String,String>){
    if let Some(list)=block.as_array_mut(){
        for block in list{collect_fresh_ids(block,ids);}
        return;
    }
    if let Some(old)=string(block,"id").map(str::to_owned){
        block["id"]=json!(ids.entry(old).or_insert_with(crate::util::new_id).clone());
    }
    if string(block,"type")==Some("syncedBlock")
        && string(block,"syncedSourceId").is_some_and(|source|!source.trim().is_empty())
    {
        return;
    }
    if let Some(children)=block.get_mut("children").and_then(Value::as_array_mut){
        for child in children{collect_fresh_ids(child,ids);}
    }
    if let Some(columns)=block.get_mut("columns").and_then(Value::as_array_mut){
        for column in columns{
            column["id"]=json!(crate::util::new_id());
            if let Some(children)=column.get_mut("blocks").and_then(Value::as_array_mut){
                for child in children{collect_fresh_ids(child,ids);}
            }
        }
    }
}

pub(crate) fn find(blocks:&[Value],id:&str)->Option<Value>{
    for block in blocks{
        if string(block,"id")==Some(id){return Some(block.clone());}
        if let Some(found)=find(elements(block,"children"),id){return Some(found);}
        for column in elements(block,"columns"){
            if let Some(found)=find(elements(column,"blocks"),id){return Some(found);}
        }
    }
    None
}

pub(crate) fn remove(blocks:&mut Vec<Value>,id:&str)->Option<Value>{
    if let Some(index)=blocks.iter().position(|b|string(b,"id")==Some(id)){return Some(blocks.remove(index));}
    for block in blocks{
        if let Some(children)=block.get_mut("children").and_then(Value::as_array_mut){
            if let Some(found)=remove(children,id){return Some(found);}
        }
        if let Some(columns)=block.get_mut("columns").and_then(Value::as_array_mut){
            for column in columns{
                if let Some(children)=column.get_mut("blocks").and_then(Value::as_array_mut){
                    if let Some(found)=remove(children,id){return Some(found);}
                }
            }
        }
    }
    None
}

pub(crate) fn insert(blocks:&mut Vec<Value>,block:&Value,anchor:Option<&str>,position:&str)->bool{
    let Some(anchor)=anchor else{blocks.push(block.clone());return true;};
    if let Some(index)=blocks.iter().position(|b|string(b,"id")==Some(anchor)){
        if position=="insideEnd"{
            if !blocks[index]["children"].is_array(){blocks[index]["children"]=json!([]);}
            if let Some(children)=blocks[index]["children"].as_array_mut(){children.push(block.clone());}
        }else{blocks.insert(index+usize::from(position!="before"),block.clone());}
        return true;
    }
    for candidate in blocks{
        if let Some(children)=candidate.get_mut("children").and_then(Value::as_array_mut){
            if insert(children,block,Some(anchor),position){return true;}
        }
        if let Some(columns)=candidate.get_mut("columns").and_then(Value::as_array_mut){
            for column in columns{
                if let Some(children)=column.get_mut("blocks").and_then(Value::as_array_mut){
                    if insert(children,block,Some(anchor),position){return true;}
                }
            }
        }
    }
    false
}

pub(super) fn target_crosses_synced_mirror(blocks: &[Value], target_id: &str, reject_mirror_self: bool) -> bool {
    fn visit(blocks: &[Value], target_id: &str, reject_mirror_self: bool, under_mirror: bool) -> bool {
        for block in blocks {
            let is_mirror = string(block, "type") == Some("syncedBlock")
                && string(block, "syncedSourceId").is_some_and(|s| !s.trim().is_empty());
            if string(block, "id") == Some(target_id) {
                return under_mirror || (reject_mirror_self && is_mirror);
            }
            let next_under = under_mirror || is_mirror;
            if let Some(children) = block.get("children").and_then(Value::as_array) {
                if visit(children, target_id, reject_mirror_self, next_under) {
                    return true;
                }
            }
            if let Some(columns) = block.get("columns").and_then(Value::as_array) {
                for column in columns {
                    if let Some(col_blocks) = column.get("blocks").and_then(Value::as_array) {
                        if visit(col_blocks, target_id, reject_mirror_self, next_under) {
                            return true;
                        }
                    }
                }
            }
        }
        false
    }
    visit(blocks, target_id, reject_mirror_self, false)
}

pub(super) fn contains_synced_block(block: &Value) -> bool {
    if string(block, "type") == Some("syncedBlock") {
        return true;
    }
    if let Some(children) = block.get("children").and_then(Value::as_array) {
        if children.iter().any(contains_synced_block) {
            return true;
        }
    }
    if let Some(columns) = block.get("columns").and_then(Value::as_array) {
        for column in columns {
            if let Some(col_blocks) = column.get("blocks").and_then(Value::as_array) {
                if col_blocks.iter().any(contains_synced_block) {
                    return true;
                }
            }
        }
    }
    false
}

pub(super) fn execute(conn:&Connection,operation:&str,payload:&Value)->Result<Value>{
    let page_id=string(payload,"pageId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing pageId".into()))?;
    let mut page=super::get(conn,page_id)?;
    let mut blocks=array(&page,"blocks");
    let is_synced_source = page["properties"]["_syncedSource"].as_str() == Some("true");
    let anchor=string(payload,"anchorId").or_else(||string(payload,"afterBlockId"));
    let position=string(payload,"position").unwrap_or("after");
    match operation{
        "blocks.insert"=>{
            if !is_synced_source && anchor.is_some_and(|a| target_crosses_synced_mirror(&blocks, a, position == "insideEnd")) {
                return Err(Error::Message("Cannot insert blocks inside a synced block mirror; edit the synced source instead".into()));
            }
            let mut block=payload.get("block").cloned().unwrap_or_else(||paragraph(string(payload,"text").unwrap_or("")));
            if is_synced_source && contains_synced_block(&block) {
                return Err(Error::Message("Cannot nest a synced block inside another synced source".into()));
            }
            if block.get("id").is_none(){block["id"]=json!(crate::util::new_id());}
            if !insert(&mut blocks,&block,anchor,position){return Err(Error::Message("Anchor block not found".into()));}
        }
        "blocks.delete"=>{
            let id=required(payload,"blockId")?;
            if !is_synced_source && target_crosses_synced_mirror(&blocks, id, false) {
                return Err(Error::Message("Cannot delete a block inside a synced block mirror; edit the synced source instead".into()));
            }
            if remove(&mut blocks,id).is_none(){return Err(Error::Message(format!("Block not found: {id}")));}
        }
        "blocks.duplicate"=>{
            let id=required(payload,"blockId")?;
            if !is_synced_source && target_crosses_synced_mirror(&blocks, id, false) {
                return Err(Error::Message("Cannot duplicate a block inside a synced block mirror; edit the synced source instead".into()));
            }
            let mut duplicate=find(&blocks,id).ok_or_else(||Error::Message(format!("Block not found: {id}")))?;
            fresh_ids(&mut duplicate);
            insert(&mut blocks,&duplicate,Some(id),"after");
        }
        "blocks.move"=>{
            let id=required(payload,"blockId")?;
            if !is_synced_source && (
                target_crosses_synced_mirror(&blocks, id, false)
                || anchor.is_some_and(|a| target_crosses_synced_mirror(&blocks, a, position == "insideEnd"))
            ) {
                return Err(Error::Message("Cannot move blocks across a synced block mirror boundary; edit the synced source instead".into()));
            }
            let block=remove(&mut blocks,id).ok_or_else(||Error::Message(format!("Block not found: {id}")))?;
            if !insert(&mut blocks,&block,anchor,position){return Err(Error::Message("Cannot move block into itself or a missing anchor".into()));}
        }
        _=>return Err(Error::Message(format!("Unsupported block operation: {operation}"))),
    }
    if blocks.is_empty(){blocks.push(paragraph(""));}
    page["blocks"]=Value::Array(blocks);
    // Only the editor body is changed; current page placement remains intact.
    let mut saved=super::save(conn,&page)?;
    super::attach_propagated_mirrors(conn, page_id, &mut saved)?;
    Ok(saved)
}

pub(crate) fn paragraph_for_note(block:&Value,style:&str,extra_indent:usize)->Value{
    let text=own_text(block);
    let rich=array(block,"richRuns");
    let combined=rich.iter().filter_map(|r|string(r,"text")).collect::<String>();
    let kind=string(block,"type").unwrap_or("paragraph");
    let runs=if ["codeBlock","toggle","subpageLink","mindMapEmbed"].contains(&kind){vec![text_run(&text)]}
        else if !rich.is_empty() && (string(block,"text").unwrap_or("").is_empty()||combined==text){rich}
        else{crate::document::inline_runs(&text)};
    let mut paragraph = json!({"id":string(block,"id").map(str::to_owned).unwrap_or_else(crate::util::new_id),
        "style":style,"runs":runs,"isChecked":kind=="todo"&&boolean(block,"isChecked",false),
        "isCollapsed":kind=="toggle"&&!boolean(block,"isExpanded",true),"indentLevel":(number(block,"indentLevel",0.0).max(0.0) as usize+extra_indent).min(6),
        "alignment":"leading"});
    if kind == "codeBlock" {
        paragraph["codeLanguage"] = json!(string(block, "codeLanguage").unwrap_or("text"));
    }
    paragraph
}

pub(crate) fn text_run(text:&str)->Value{
    json!({"id":crate::util::new_id(),"text":text,"isBold":false,"isItalic":false,
        "isUnderline":false,"isStrikethrough":false,"isInlineCode":false,"fontSizeDelta":0})
}
