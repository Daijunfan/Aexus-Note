use super::{blocks, get, save};
use crate::workspace::{array, required, string};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};

pub(super) fn execute(conn:&Connection,operation:&str,payload:&Value)->Result<Value>{
    match operation{
        "blocks.synced.create"=>{
            let page_id=string(payload,"pageId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing pageId".into()))?;
            let mut host=get(conn,page_id)?;
            if host["properties"]["_syncedSource"].as_str()==Some("true"){
                return Err(Error::Message("Cannot create a synced block inside another synced source".into()));
            }
            let ids=array(payload,"blockIds").iter().filter_map(Value::as_str).map(str::to_owned).collect::<Vec<_>>();
            let first=ids.first().ok_or_else(||Error::Message("Select at least one block".into()))?;
            let mut host_blocks=array(&host,"blocks");
            let mut canonical=Vec::new();
            for id in &ids{
                if blocks::target_crosses_synced_mirror(&host_blocks, id, true) {
                    return Err(Error::Message("Cannot create a synced block from blocks inside an existing synced mirror".into()));
                }
                let mut block=blocks::find(&host_blocks,id).ok_or_else(||Error::Message(format!("Block not found: {id}")))?;
                if blocks::contains_synced_block(&block) {
                    return Err(Error::Message("Cannot nest a synced block inside another synced block".into()));
                }
                blocks::fresh_ids(&mut block);canonical.push(block);
            }
            let source_id=crate::util::new_id();
            let title=string(payload,"title").map(str::to_owned)
                .unwrap_or_else(||blocks::plain_text(&canonical).chars().take(60).collect());
            let source=save(conn,&json!({
                "id":source_id,"title":if title.is_empty(){"Synced Block"}else{&title},
                "icon":"arrow.triangle.2.circlepath","isFullWidth":true,"blocks":canonical,
                "properties":{"_syncedSource":"true"},"folderId":host["folderId"]
            }))?;
            let wrapper=wrapper(&source);
            if !blocks::insert(&mut host_blocks,&wrapper,Some(first),"before"){
                return Err(Error::Message("First selected block not found".into()));
            }
            for id in &ids{blocks::remove(&mut host_blocks,id);}
            host["blocks"]=Value::Array(host_blocks);
            let saved=save(conn,&host)?;
            Ok(json!({"updatedPage":saved,"sourcePage":source,"syncedBlockId":wrapper["id"]}))
        }
        "blocks.synced.update"=>{
            let id=required(payload,"sourceId")?;
            let mut source=get(conn,id)?;
            ensure_source(&source)?;
            let content=payload.get("blocks").and_then(Value::as_array).cloned()
                .ok_or_else(||Error::Message("Synced blocks must be an array".into()))?;
            let content=if content.is_empty(){vec![blocks::paragraph("")]}else{content};
            if content.iter().any(blocks::contains_synced_block) {
                return Err(Error::Message("Cannot nest a synced block inside a synced source".into()));
            }
            source["blocks"]=json!(content);
            let source=save(conn,&source)?;
            let affected=propagate(conn,id,&array(&source,"blocks"))?;
            let updated_ids:Vec<String>=affected.iter().map(|(page_id,_,_)|page_id.clone()).collect();
            let updated_mirrors:Vec<Value>=affected.iter().map(|(page_id,previous_updated_at,updated_at)|json!({
                "id":page_id,"previousUpdatedAt":previous_updated_at,"updatedAt":updated_at
            })).collect();
            Ok(json!({"sourceId":id,"updatedPageIds":updated_ids,"updatedMirrors":updated_mirrors,"sourcePage":source,"updatedAt":source["updatedAt"]}))
        }
        "blocks.synced.link"=>{
            let source=get(conn,required(payload,"sourceId")?)?;ensure_source(&source)?;
            let page_id=string(payload,"pageId").or_else(||string(payload,"targetPageId")).ok_or_else(||Error::Message("Missing pageId".into()))?;
            if string(&source,"id")==Some(page_id){return Err(Error::Message("A synced source cannot contain its own mirror".into()));}
            let mut target=get(conn,page_id)?;
            if target["properties"]["_syncedSource"].as_str()==Some("true"){
                return Err(Error::Message("Cannot link a synced block inside another synced source".into()));
            }
            let mut list=array(&target,"blocks");
            let after_id=string(payload,"afterBlockId");
            if after_id.is_some_and(|anchor| blocks::target_crosses_synced_mirror(&list, anchor, false)) {
                return Err(Error::Message("Cannot link a synced block inside an existing synced mirror".into()));
            }
            if !blocks::insert(&mut list,&wrapper(&source),after_id,"after"){
                return Err(Error::Message("Anchor block not found".into()));
            }
            target["blocks"]=Value::Array(list);save(conn,&target)
        }
        "blocks.synced.unlink"=>{
            let page_id=required(payload,"pageId")?;
            let id=string(payload,"syncedBlockId").or_else(||string(payload,"blockId")).ok_or_else(||Error::Message("Missing syncedBlockId".into()))?;
            let mut page=get(conn,page_id)?;let mut list=array(&page,"blocks");
            if page["properties"]["_syncedSource"].as_str()!=Some("true") && blocks::target_crosses_synced_mirror(&list, id, false) {
                return Err(Error::Message("Cannot unlink a nested synced block inside another synced mirror".into()));
            }
            let block=blocks::find(&list,id).ok_or_else(||Error::Message(format!("Block not found: {id}")))?;
            if string(&block,"type")!=Some("syncedBlock"){return Err(Error::Message("Block is not a synced mirror".into()));}
            let mut content=array(&block,"children");
            if let Some(source_id)=string(&block,"syncedSourceId"){
                let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM block_pages WHERE id=?1)",[source_id],|row|row.get(0))?;
                if exists{content=array(&get(conn,source_id)?,"blocks");}
            }
            if content.is_empty(){content.push(blocks::paragraph(""));}
            let mut anchor=id.to_owned();
            for mut child in content{
                blocks::fresh_ids(&mut child);
                blocks::insert(&mut list,&child,Some(&anchor),"after");
                anchor=required(&child,"id")?.to_owned();
            }
            blocks::remove(&mut list,id);page["blocks"]=Value::Array(list);save(conn,&page)
        }
        "blocks.synced.references"=>{
            let id=required(payload,"sourceId")?;
            let mut result=Vec::new();
            for page in super::containing_text(conn,id,Some(id),true)?{
                if page["properties"]["_syncedSource"].as_str()==Some("true"){continue;}
                blocks::visit(&array(&page,"blocks"),&mut |block|{
                    if string(block,"type")==Some("syncedBlock")&&string(block,"syncedSourceId")==Some(id){
                        result.push(json!({"sourceId":id,"pageId":page["id"],"pageTitle":page["title"],"pageIcon":page["icon"],"blockId":block["id"]}));
                    }
                });
            }
            Ok(Value::Array(result))
        }
        _=>Err(Error::Message(format!("Unsupported synced-block operation: {operation}"))),
    }
}

fn ensure_source(page:&Value)->Result<()>{
    if page["properties"]["_syncedSource"].as_str()!=Some("true"){
        return Err(Error::Message("Page is not a synced source".into()));
    }
    Ok(())
}

fn wrapper(source:&Value)->Value{
    let mut block=blocks::paragraph(string(source,"title").unwrap_or("Synced Block"));
    block["type"]=json!("syncedBlock");block["syncedSourceId"]=source["id"].clone();
    block["children"]=source["blocks"].clone();block
}

pub(super) fn propagate(conn:&Connection,source_id:&str,content:&[Value])->Result<Vec<(String, f64, f64)>>{
    fn replace(blocks:&mut [Value],source:&str,content:&[Value])->bool{
        let mut changed=false;
        for block in blocks{
            if string(block,"type")==Some("syncedBlock")&&string(block,"syncedSourceId")==Some(source){
                if block["children"]!=json!(content){block["children"]=json!(content);changed=true;}
                continue;
            }
            if let Some(children)=block.get_mut("children").and_then(Value::as_array_mut){
                changed|=replace(children,source,content);
            }
            if let Some(columns)=block.get_mut("columns").and_then(Value::as_array_mut){
                for column in columns{
                    if let Some(children)=column.get_mut("blocks").and_then(Value::as_array_mut){changed|=replace(children,source,content);}
                }
            }
        }
        changed
    }
    fn record_affected(affected: &mut Vec<(String, f64, f64)>, page_id: String, previous_updated_at: f64, updated_at: f64) {
        if let Some(entry) = affected.iter_mut().find(|(id, _, _)| id == &page_id) {
            entry.2 = updated_at;
        } else {
            affected.push((page_id, previous_updated_at, updated_at));
        }
    }
    fn propagate_recursive(
        conn: &Connection,
        source_id: &str,
        content: &[Value],
        visited: &mut std::collections::HashSet<String>,
        affected: &mut Vec<(String, f64, f64)>,
    ) -> Result<()> {
        if !visited.insert(source_id.to_owned()) {
            return Ok(());
        }
        for mut page in super::containing_text(conn, source_id, Some(source_id), false)? {
            let page_id = required(&page, "id")?.to_owned();
            if page_id == source_id {
                continue;
            }
            let is_source = page["properties"]["_syncedSource"].as_str() == Some("true");
            let mut list = array(&page, "blocks");
            if replace(&mut list, source_id, content) {
                let previous_updated_at = page["updatedAt"].as_f64().unwrap_or(0.0);
                page["blocks"] = Value::Array(list);
                let saved = save(conn, &page)?;
                let updated_at = saved["updatedAt"].as_f64().unwrap_or(0.0);
                record_affected(affected, page_id.clone(), previous_updated_at, updated_at);
                if is_source {
                    propagate_recursive(conn, &page_id, &array(&saved, "blocks"), visited, affected)?;
                }
            }
        }
        Ok(())
    }
    let mut visited = std::collections::HashSet::new();
    let mut affected = Vec::new();
    propagate_recursive(conn, source_id, content, &mut visited, &mut affected)?;
    Ok(affected)
}
