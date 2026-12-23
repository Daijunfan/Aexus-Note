use super::{branch, entity, folder_of, index, records, visible_parent, write_location, Kind, Reference};
use crate::workspace::{array, required, store, string};
use crate::{Error, Result};
use regex::{Captures, Regex};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashMap;

struct Mappings {
    pages:HashMap<Reference,Reference>,
    blocks:HashMap<String,String>,
    databases:HashMap<String,String>,
    items:HashMap<String,String>,
    urls:Regex,
    markdown:Regex,
}

impl Mappings {
    fn page(&self,kind:Kind,id:&str)->Option<&str>{
        self.pages.get(&Reference{kind,id:id.into()})
            .or_else(||self.pages.iter().find(|(source,_)|source.kind==kind&&source.id.eq_ignore_ascii_case(id)).map(|(_,target)|target))
            .map(|r|r.id.as_str())
    }
    fn lookup<'a>(map:&'a HashMap<String,String>,id:&str)->Option<&'a str>{
        map.get(id).or_else(||map.iter().find(|(key,_)|key.eq_ignore_ascii_case(id)).map(|(_,value)|value)).map(String::as_str)
    }
    fn url(&self,value:&str)->String{
        self.urls.replace_all(value,|captures:&Captures<'_>|{
            let host=captures.get(1).map_or("",|m|m.as_str()).to_ascii_lowercase();
            let id=captures.get(2).map_or("",|m|m.as_str());
            let is_page=["workspace","blockpage","block-page","block_page","page","notion","mission"].contains(&host.as_str());
            let replacement=match host.as_str(){
                "note"|"notes"=>self.page(Kind::Note,id),
                _ if is_page=>self.page(Kind::Page,id),
                "database"|"workspacedatabase"|"workspace-database"|"workspace_database"=>Self::lookup(&self.databases,id),
                "item"|"workspaceitem"|"workspace-item"|"workspace_item"=>Self::lookup(&self.items,id),
                _=>None,
            };
            let original=captures.get(0).map_or("",|m|m.as_str());
            let Some(replacement)=replacement else{return original.to_owned();};
            let mut mapped=original.replacen(id,replacement,1);
            if is_page{
                if let Some((path,query))=mapped.split_once('?'){
                    let query=query.split('&').map(|part|{
                        if let Some((key,id))=part.split_once('='){
                            if key=="sub"{
                                if let Some(block)=Self::lookup(&self.blocks,id){return format!("{key}={block}");}
                            }
                        }
                        part.to_owned()
                    }).collect::<Vec<_>>().join("&");
                    mapped=format!("{path}?{query}");
                }
            }
            mapped
        }).into_owned()
    }
    fn markdown_links(&self,text:&str)->String{
        self.markdown.replace_all(text,|captures:&Captures<'_>|{
            let prefix=captures.get(1).map_or("",|m|m.as_str());
            let url=captures.get(2).map_or("",|m|m.as_str());
            format!("{prefix}{}",self.url(url))
        }).into_owned()
    }
    fn remap(&self,value:&mut Value){
        match value{
            Value::Object(object)=>{
                let block_type=object.get("type").and_then(Value::as_str).map(str::to_owned);
                let target_kind = match object.get("targetKind").and_then(Value::as_str) {
                    Some("note") => Some(Kind::Note), Some("page") => Some(Kind::Page), _ => None
                };
                let inline_block=block_type.as_deref().is_some_and(|kind|!["codeBlock","equation"].contains(&kind));
                for (key,value) in object{
                    if let Some(id)=value.as_str(){
                        let mapped=match key.as_str(){
                            "targetId"=>target_kind.and_then(|kind| self.page(kind,id)),
                            "noteId"|"linkedNoteId"|"parentNoteId"=>self.page(Kind::Note,id),
                            "targetPageId"|"parentPageId"=>self.page(Kind::Page,id),
                            "databaseId"|"inlineDatabaseId"|"targetDatabaseId"=>self.databases.get(id).map(String::as_str),
                            "fromItemId"|"toItemId"=>self.items.get(id).map(String::as_str),
                            _=>None,
                        };
                        if let Some(mapped)=mapped{*value=json!(mapped);}
                        else if key=="text"&&inline_block&&id.to_ascii_lowercase().contains("aexus://"){*value=json!(self.markdown_links(id));}
                        else if ["bookmarkURL","url","_0"].contains(&key.as_str())&&id.to_ascii_lowercase().starts_with("aexus://"){*value=json!(self.url(id));}
                    }else{self.remap(value);}
                }
            }
            Value::Array(list)=>{for value in list{self.remap(value);}}
            _=>{}
        }
    }
}

struct DatabaseCopy {
    database:Value,
    owner:String,
    items:Vec<Value>,
}

pub(super) fn duplicate(conn:&Connection,reference:&Reference)->Result<Value>{
    let all=records(conn)?;let by_ref=index(&all);
    let root=by_ref.get(reference).copied().filter(|r|r.visible&&!r.deleted)
        .ok_or_else(||Error::Message(format!("Page not found: {}",reference.id)))?;
    let branch=branch(root,&all,true).into_iter().filter(|r|r.visible&&!r.deleted).collect::<Vec<_>>();
    if branch.iter().any(|r|r.locked){
        return Err(Error::Message("Locked notes cannot be duplicated. Remove the lock before copying this subtree".into()));
    }
    let mut mappings=Mappings{
        pages:branch.iter().map(|r|(r.reference.clone(),Reference{kind:r.reference.kind,id:crate::util::new_id()})).collect(),
        blocks:HashMap::new(),databases:HashMap::new(),items:HashMap::new(),
        urls:Regex::new(r#"(?i)aexus://([a-z_-]+)/([0-9a-f-]{36})(\?[^\s<>"')\]]*)?"#).map_err(|error|Error::Message(error.to_string()))?,
        markdown:Regex::new(r#"(?i)(\]\(<?)(aexus://[^\s)>]+)"#).map_err(|error|Error::Message(error.to_string()))?
    };
    let mut page_sources=HashMap::new();
    for record in &branch{
        if record.reference.kind==Kind::Page{
            let mut source=crate::pages::get(conn,&record.reference.id)?;
            if let Some(blocks)=source.get_mut("blocks"){
                crate::pages::blocks::collect_fresh_ids(blocks,&mut mappings.blocks);
            }
            page_sources.insert(record.reference.id.clone(),source);
        }
    }
    let mut database_copies=Vec::new();
    for database in store::databases(conn)?{
        let parent = string(&database,"parentPageId").map(|id|(Kind::Page,id))
            .or_else(||string(&database,"parentNoteId").map(|id|(Kind::Note,id)));
        if let Some((kind,owner))=parent{
            if let Some(copy_owner)=mappings.page(kind,owner).map(str::to_owned){
                let database_id=required(&database,"id")?.to_owned();
                let items=store::items(conn,Some(&database_id))?;
                mappings.databases.insert(database_id,crate::util::new_id());
                for item in &items{mappings.items.insert(required(item,"id")?.to_owned(),crate::util::new_id());}
                database_copies.push(DatabaseCopy{database,owner:copy_owner,items});
            }
        }
    }
    let fallback=crate::notes::default_folder(conn)?;
    let folder=folder_of(root,&by_ref).unwrap_or(fallback);
    let parent=visible_parent(root,&by_ref);
    let order=all.iter().filter(|r|r.visible&&!r.deleted&&visible_parent(r,&by_ref)==parent&&
        (parent.is_some()||folder_of(r,&by_ref).as_deref()==Some(folder.as_str())))
        .map(|r|r.order).max().unwrap_or(-1)+1;
    let now=crate::util::now();
    let mut notes_to_reindex=Vec::new();
    for record in &branch{
        let copy=mappings.pages.get(&record.reference).ok_or_else(||Error::Message("Missing copied page mapping".into()))?;
        let is_root=record.reference==*reference;
        match record.reference.kind{
            Kind::Note=>{
                let source=crate::notes::get(conn,&record.reference.id)?;
                let mut document=source["document"].clone();
                mappings.remap(&mut document);
                let title=if is_root{format!("{} Copy",string(&source,"title").unwrap_or(""))}else{string(&source,"title").unwrap_or("").to_owned()};
                if is_root { crate::document::set_title(&mut document,&title)?; }
                crate::notes::execute(conn,"note.create",&json!({
                    "id":copy.id,"folderId":folder,"title":title,"document":document,
                    "isQuickNote":source["isQuickNote"],"isPinned":false
                }))?;
                crate::assets::duplicate_note(conn,&record.reference.id,&copy.id,&mut document)?;
                crate::notes::save_document(conn,&copy.id,&document)?;
                notes_to_reindex.push(copy.id.clone());
            }
            Kind::Page=>{
                let mut page=page_sources.get(&record.reference.id).cloned().ok_or_else(||Error::Message("Missing source page".into()))?;
                mappings.remap(&mut page);
                page["id"]=json!(copy.id);page["parentPageId"]=Value::Null;page["parentNoteId"]=Value::Null;
                page["folderId"]=json!(folder);page["isFavorite"]=json!(false);page["isTemplate"]=json!(false);
                page["isDeleted"]=json!(false);page["linkedNoteId"]=Value::Null;page["pageTrashRootId"]=Value::Null;
                page["createdAt"]=json!(now);page["updatedAt"]=json!(now);
                if is_root{page["title"]=json!(format!("{} Copy",string(&page,"title").unwrap_or("Untitled")));}
                if let Some(properties)=page["properties"].as_object_mut(){properties.remove("_syncedSource");}
                crate::pages::save(conn,&page)?;
            }
        }
        let copy_parent=if is_root{parent.clone()}else{record.parent.as_ref().and_then(|r|mappings.pages.get(r)).cloned()};
        let sibling_order=if is_root{order}else{
            branch.iter().filter(|r|r.parent==record.parent).position(|r|r.reference==record.reference).unwrap_or(0) as i64
        };
        write_location(conn,copy,copy_parent.as_ref(),Some(&folder),sibling_order)?;
    }
    // Create every owned database before its items, preserving internal relation targets.
    for copy in &database_copies{
        let mut database=copy.database.clone();
        let old_id=required(&database,"id")?.to_owned();
        database["id"]=json!(mappings.databases.get(&old_id).ok_or_else(||Error::Message("Missing database mapping".into()))?);
        let owner_key = if database["parentNoteId"].is_string() { "parentNoteId" } else { "parentPageId" };
        database[owner_key]=json!(copy.owner);database["folderId"]=json!(folder);
        database["createdAt"]=json!(now);database["updatedAt"]=json!(now);
        if let Some(object)=database.as_object_mut(){object.remove("advancedConfig");}
        store::save_database(conn,&database)?;
    }
    for copy in database_copies{
        let old_id=required(&copy.database,"id")?;
        let new_id=mappings.databases.get(old_id).ok_or_else(||Error::Message("Missing database mapping".into()))?;
        let mut config=copy.database["advancedConfig"].clone();
        mappings.remap(&mut config);
        let old_relations=config["itemRelationsByKey"].clone();let old_spans=config["timelineSpansByKey"].clone();
        config["itemRelationsByKey"]=json!({});config["timelineSpansByKey"]=json!({});
        for mut item in copy.items{
            let old_item=required(&item,"id")?.to_owned();
            let new_item=mappings.items.get(&old_item).ok_or_else(||Error::Message("Missing item mapping".into()))?;
            mappings.remap(&mut item);
            if item.get("linkedNoteId").and_then(Value::as_str).is_none_or(|id|!mappings.pages.values().any(|r|r.kind==Kind::Note&&r.id==id)){
                item["linkedChecklistItemId"]=Value::Null;
            }
            item["id"]=json!(new_item);item["databaseId"]=json!(new_id);
            item["createdAt"]=json!(now);item["updatedAt"]=json!(now);
            if let Some(subtasks)=item.get_mut("subtasks").and_then(Value::as_array_mut){
                for subtask in subtasks{subtask["id"]=json!(crate::util::new_id());}
            }
            store::save_item(conn,&item)?;
            if let Some(relations)=old_relations.get(&old_item){
                let mut relations=relations.clone();
                if let Some(properties)=relations.as_object_mut(){
                    for targets in properties.values_mut(){
                        if let Some(targets)=targets.as_array_mut(){
                            for target in targets{
                                if let Some(mapped)=target.as_str().and_then(|id|mappings.items.get(id)){*target=json!(mapped);}
                            }
                        }
                    }
                }
                config["itemRelationsByKey"][new_item]=relations;
            }
            if let Some(span)=old_spans.get(&old_item){config["timelineSpansByKey"][new_item]=span.clone();}
        }
        let edges=array(&config,"dependencies").into_iter().filter_map(|mut edge|{
            let from=string(&edge,"fromItemId")?;let to=string(&edge,"toItemId")?;
            if mappings.items.values().any(|id|id==from)&&mappings.items.values().any(|id|id==to){
                edge["id"]=json!(crate::util::new_id());Some(edge)
            }else{None}
        }).collect::<Vec<_>>();
        config["dependencies"]=Value::Array(edges);config["updatedAt"]=json!(now);
        store::save_config(conn,new_id,&config)?;
    }
    for id in notes_to_reindex{crate::notes::refresh_indexes(conn,&id)?;}
    let copied=mappings.pages.get(reference).ok_or_else(||Error::Message("Missing root copy".into()))?;
    entity(conn,copied)
}
