//! Block pages keep their original nested JSON and mixed-tree placement.
pub(crate) mod blocks;
mod bridge;
mod input;
mod markdown;
mod synced;
mod templates;

use crate::workspace::{array, boolean, decode_json, number, required, string};
use crate::{Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};
use unicode_segmentation::UnicodeSegmentation;

const COLUMNS: &str = "id,parent_page_id,parent_note_id,folder_id,title,icon,cover_style,is_favorite,is_template,is_full_width,is_deleted,blocks_json,properties_json,linked_note_id,sort_order,created_at,updated_at,page_trash_root_id";

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let normalized=crate::workspace::input::unwrap_entity(payload,"page")?;
    crate::workspace::input::pages(conn,operation,&normalized)?;
    let payload=&normalized;
    match operation {
        "pages.list" => Ok(Value::Array(list(conn,payload)?)),
        "pages.template.list" => templates::catalog(conn,payload),
        "pages.get" => get(conn,required(payload,"id")?),
        "pages.create" => create(conn,payload),
        "pages.update" | "blocks.update" => {
            let id = required(payload,"id")?;
            let existing = get(conn,id)?;
            let mut patch = payload.clone();
            if let Some(object)=patch.as_object_mut() {
                for key in ["isDeleted","pageTrashRootId","createdAt","parentNoteId","parentPageId","folderId"] { object.remove(key); }
            }
            let value = save(conn,&input::prepare(existing,&patch)?)?;
            if value["properties"]["_syncedSource"].as_str()==Some("true") {
                synced::propagate(conn,id,&array(&value,"blocks"))?;
            }
            Ok(value)
        }
        "pages.delete" | "pages.restore" | "pages.purge" | "pages.duplicate" => {
            let mut payload=payload.clone(); payload["kind"]=json!("notion");
            let op=match operation {
                "pages.delete"=>"tree.delete","pages.restore"=>"tree.restore",
                "pages.purge"=>"trash.purge",_=>"tree.duplicate"
            };
            crate::page_tree::execute(conn,op,&payload)
        }
        "pages.convertToNote" => bridge::sync_note(conn,payload),
        "pages.fromNote" => bridge::import_note(conn,payload),
        "pages.export" => {
            let page=get(conn,required(payload,"id")?)?;
            let format=string(payload,"format").unwrap_or("markdown");
            let content=match format{
                "markdown"|"md"=>markdown::render(&page),
                "text"|"txt"=>string(&page,"plainText").unwrap_or("").to_owned(),
                "json"=>serde_json::to_string_pretty(&page)?,
                _=>return Err(Error::Message(format!("Unsupported page export format: {format}")))
            };
            Ok(json!({"id":page["id"],"format":format,"content":content}))
        }
        "pages.template.apply" => templates::apply(conn,payload),
        "pages.embedDatabase" => embed_database(conn,payload),
        "pages.toMindmap" => bridge::generate_map(conn,payload),
        "blocks.insert" | "blocks.delete" | "blocks.move" | "blocks.duplicate" => blocks::execute(conn,operation,payload),
        "blocks.synced.create" | "blocks.synced.update" | "blocks.synced.link" | "blocks.synced.unlink" |
        "blocks.synced.references" => synced::execute(conn,operation,payload),
        _ => Err(Error::Message(format!("Unsupported page operation: {operation}"))),
    }
}

fn map_page(row:&Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({
        "id":row.get::<_,String>(0)?,"parentPageId":row.get::<_,Option<String>>(1)?,
        "parentNoteId":row.get::<_,Option<String>>(2)?,"folderId":row.get::<_,Option<String>>(3)?,
        "title":row.get::<_,String>(4)?,"icon":row.get::<_,String>(5)?,
        "coverStyle":row.get::<_,Option<String>>(6)?,"isFavorite":row.get::<_,bool>(7)?,
        "isTemplate":row.get::<_,bool>(8)?,"isFullWidth":row.get::<_,bool>(9)?,
        "isDeleted":row.get::<_,bool>(10)?,"blocks":decode_json(row.get(11)?,11)?,
        "properties":decode_json(row.get(12)?,12)?,"linkedNoteId":row.get::<_,Option<String>>(13)?,
        "sortOrder":row.get::<_,i64>(14)?,"createdAt":row.get::<_,f64>(15)?,
        "updatedAt":row.get::<_,f64>(16)?,"pageTrashRootId":row.get::<_,Option<String>>(17)?
    }))
}

pub(crate) fn get(conn:&Connection,id:&str)->Result<Value>{
    let value=conn.query_row(&format!("SELECT {COLUMNS} FROM block_pages WHERE id=?1"),[id],map_page)
        .optional()?.ok_or_else(||Error::Message(format!("Block page not found: {id}")))?;
    Ok(input::decorate(value))
}

pub(crate) fn all(conn:&Connection)->Result<Vec<Value>>{
    let mut statement=conn.prepare(&format!("SELECT {COLUMNS} FROM block_pages ORDER BY sort_order,created_at,id"))?;
    let rows=statement.query_map([],map_page)?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

pub(crate) fn list(conn:&Connection,options:&Value)->Result<Vec<Value>>{
    let mut pages=all(conn)?;
    pages.retain(|page|{
        (boolean(options,"includeDeleted",false)||!boolean(page,"isDeleted",false))
        && (!boolean(options,"deletedOnly",false)||boolean(page,"isDeleted",false))
        && (boolean(options,"includeTemplates",false)||!boolean(page,"isTemplate",false))
        && (!boolean(options,"templatesOnly",false)||boolean(page,"isTemplate",false))
        && (boolean(options,"includeSyncedSources",false)||page["properties"]["_syncedSource"].as_str()!=Some("true"))
        && string(options,"folderId").is_none_or(|id|string(page,"folderId")==Some(id))
    });
    let query=string(options,"query").unwrap_or("").trim().to_lowercase();
    let mut result=Vec::new();
    for mut page in pages {
        let block_list=page["blocks"].as_array().map(Vec::as_slice).unwrap_or_default();
        let text=blocks::plain_text(block_list);
        if !query.is_empty() && !string(&page,"title").unwrap_or("").to_lowercase().contains(&query) &&
            !text.to_lowercase().contains(&query) {continue;}
        let collapsed=text.split_whitespace().collect::<Vec<_>>().join(" ");
        let mut graphemes=collapsed.graphemes(true);
        let mut snippet=graphemes.by_ref().take(140).collect::<String>();
        if graphemes.next().is_some(){snippet.push('…');}
        let stats=blocks::stats(block_list,&text);
        let headings=blocks::headings(block_list);
        if let Some(map)=page.as_object_mut(){map.remove("blocks");}
        page["snippet"]=Value::String(snippet); page["plainText"]=Value::String(text);
        page["stats"]=stats; page["headings"]=headings;
        result.push(page);
    }
    Ok(result)
}

pub(crate) fn create(conn:&Connection,input:&Value)->Result<Value>{
    let prepared=input::prepare(json!({}),input)?;
    let input=&prepared;
    let id=string(input,"id").map(str::to_owned).unwrap_or_else(crate::util::new_id);
    let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM block_pages WHERE id=?1)",[&id],|r|r.get(0))?;
    if exists{return Err(Error::Message(format!("Block page already exists: {id}")));}
    let folder=if let Some(folder)=string(input,"folderId"){folder.to_owned()}else{crate::notes::default_folder(conn)?};
    let mut value=input.clone();
    value["id"]=json!(id);value["folderId"]=json!(folder);
    value["parentNoteId"]=Value::Null;value["parentPageId"]=Value::Null;
    if value.get("blocks").is_none(){value["blocks"]=json!([blocks::paragraph("")]);}
    let saved=save(conn,&value)?;
    let mut location=json!({"id":saved["id"],"kind":"notion","folderId":folder});
    for key in ["parent","parentNoteId","parentPageId","sortOrder"] {
        if let Some(value)=input.get(key){location[key]=value.clone();}
    }
    crate::page_tree::execute(conn,"tree.move",&location)?;
    get(conn,&id)
}

pub(crate) fn save(conn:&Connection,input:&Value)->Result<Value>{
    input::validate(input)?;
    let id=required(input,"id")?;
    let blocks=input.get("blocks").cloned().unwrap_or_else(||json!([blocks::paragraph("")]));
    if !blocks.is_array(){return Err(Error::Message("blocks must be an array".into()));}
    let mut blocks=blocks::normalize(blocks.as_array().map(Vec::as_slice).unwrap_or_default())?;
    if blocks.is_empty(){blocks.push(blocks::paragraph(""));}
    let properties=input.get("properties").cloned().unwrap_or_else(||json!({}));
    if !properties.is_object(){return Err(Error::Message("properties must be an object".into()));}
    if properties.as_object().is_some_and(|map|map.values().any(|v|!v.is_string())){
        return Err(Error::Message("Page property values must be strings".into()));
    }
    let now=crate::util::now();
    conn.execute(
        "INSERT INTO block_pages (id,parent_page_id,parent_note_id,folder_id,title,icon,cover_style,is_favorite,is_template,is_full_width,is_deleted,blocks_json,properties_json,linked_note_id,sort_order,created_at,updated_at,page_trash_root_id)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18)
         ON CONFLICT(id) DO UPDATE SET parent_page_id=excluded.parent_page_id,parent_note_id=excluded.parent_note_id,
         folder_id=excluded.folder_id,title=excluded.title,icon=excluded.icon,cover_style=excluded.cover_style,
         is_favorite=excluded.is_favorite,is_template=excluded.is_template,is_full_width=excluded.is_full_width,
         is_deleted=excluded.is_deleted,blocks_json=excluded.blocks_json,properties_json=excluded.properties_json,
         linked_note_id=excluded.linked_note_id,sort_order=excluded.sort_order,updated_at=MAX(excluded.updated_at,block_pages.updated_at+0.000001),page_trash_root_id=excluded.page_trash_root_id",
        params![id,string(input,"parentPageId"),string(input,"parentNoteId"),string(input,"folderId"),
            string(input,"title").unwrap_or("Untitled"),string(input,"icon").unwrap_or("").trim(),string(input,"coverStyle"),
            boolean(input,"isFavorite",false),boolean(input,"isTemplate",false),boolean(input,"isFullWidth",false),boolean(input,"isDeleted",false),
            serde_json::to_string(&blocks)?,serde_json::to_string(&properties)?,string(input,"linkedNoteId"),
            number(input,"sortOrder",0.0) as i64,number(input,"createdAt",now),now,string(input,"pageTrashRootId")]
    )?;
    get(conn,id)
}

fn embed_database(conn:&Connection,payload:&Value)->Result<Value>{
    let id=string(payload,"pageId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing pageId".into()))?;
    let mut page=get(conn,id)?;
    let database=if let Some(database_id)=string(payload,"databaseId"){
        crate::workspace::store::database(conn,database_id)?
    }else{
        crate::workspace::blueprint::create(conn,&json!({
            "title":string(payload,"title").unwrap_or("内嵌任务看板"),"parentPageId":id,
            "icon":"rectangle.split.3x1","colorHex":string(payload,"colorHex").unwrap_or("#007AFF")
        }))?
    };
    let mut block=blocks::paragraph("");
    block["type"]=json!("inlineDatabase");block["inlineDatabaseId"]=database["id"].clone();
    block["text"]=database["title"].clone();
    let mut list=array(&page,"blocks");list.push(block);page["blocks"]=Value::Array(list);
    save(conn,&page)?;
    bridge::link(conn,id,"workspaceDatabase",required(&database,"id")?,"reference")?;
    Ok(database)
}

