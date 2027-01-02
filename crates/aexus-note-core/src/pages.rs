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
const SUMMARY_COLUMNS: &str = "id,parent_page_id,parent_note_id,folder_id,title,icon,cover_style,is_favorite,is_template,is_full_width,is_deleted,properties_json,linked_note_id,sort_order,created_at,updated_at,page_trash_root_id";

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let normalized=crate::workspace::input::unwrap_entity(payload,"page")?;
    crate::workspace::input::pages(conn,operation,&normalized)?;
    let payload=&normalized;
    match operation {
        "pages.list" => Ok(Value::Array(list(conn,payload)?)),
        "pages.todos" => Ok(Value::Array(todos(conn,payload)?)),
        "pages.template.list" => templates::catalog(conn,payload),
        "pages.get" => get(conn,required(payload,"id")?),
        "pages.create" => create(conn,payload),
        "pages.update" | "blocks.update" => {
            let id = required(payload,"id")?;
            let existing = get(conn,id)?;
            let previous_title = existing["title"].clone();
            let previous_cover = existing["coverStyle"].as_str().map(str::to_owned);
            let mut patch = payload.clone();
            if let Some(object)=patch.as_object_mut() {
                for key in ["isDeleted","pageTrashRootId","createdAt","parentNoteId","parentPageId","folderId"] { object.remove(key); }
            }
            let prepared = input::prepare(existing, &patch)?;
            reject_nested_synced_source(&prepared)?;
            let mut value = save(conn, &prepared)?;
            if let Some(old_cover) = previous_cover.as_deref() {
                if old_cover.starts_with("Attachments/Covers/")
                    && value["coverStyle"].as_str() != Some(old_cover)
                {
                    crate::asset_references::defer_if_unreferenced(conn, old_cover)?;
                }
            }
            if previous_title != value["title"] && value["isDeleted"].as_bool() != Some(true) {
                crate::page_tree::sync_subpage_link_title(
                    conn,
                    "notion",
                    id,
                    value["parentNoteId"].as_str(),
                    value["title"].as_str().unwrap_or(""),
                    false,
                )?;
            }
            attach_propagated_mirrors(conn, id, &mut value)?;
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

fn map_page_summary(row:&Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({
        "id":row.get::<_,String>(0)?,"parentPageId":row.get::<_,Option<String>>(1)?,
        "parentNoteId":row.get::<_,Option<String>>(2)?,"folderId":row.get::<_,Option<String>>(3)?,
        "title":row.get::<_,String>(4)?,"icon":row.get::<_,String>(5)?,
        "coverStyle":row.get::<_,Option<String>>(6)?,"isFavorite":row.get::<_,bool>(7)?,
        "isTemplate":row.get::<_,bool>(8)?,"isFullWidth":row.get::<_,bool>(9)?,
        "isDeleted":row.get::<_,bool>(10)?,"properties":decode_json(row.get(11)?,11)?,
        "linkedNoteId":row.get::<_,Option<String>>(12)?,
        "sortOrder":row.get::<_,i64>(13)?,"createdAt":row.get::<_,f64>(14)?,
        "updatedAt":row.get::<_,f64>(15)?,"pageTrashRootId":row.get::<_,Option<String>>(16)?
    }))
}

fn ensure_linked_note_unlocked(conn: &Connection, page: &Value) -> Result<()> {
    let Some(note_id) = string(page, "linkedNoteId").filter(|id| !id.is_empty()) else {
        return Ok(());
    };
    let locked: bool = conn
        .prepare_cached("SELECT is_locked FROM notes WHERE upper(id)=upper(?1)")?
        .query_row([note_id], |row| row.get(0))
        .optional()?
        .unwrap_or(false);
    if locked {
        return Err(Error::Message(
            "This page is linked to a locked note. Remove the lock on the note before accessing or exporting it."
                .into(),
        ));
    }
    Ok(())
}

fn get_unchecked(conn:&Connection,id:&str)->Result<Value>{
    let value=conn.query_row(&format!("SELECT {COLUMNS} FROM block_pages WHERE id=?1"),[id],map_page)
        .optional()?.ok_or_else(||Error::Message(format!("Block page not found: {id}")))?;
    Ok(input::decorate(value))
}

pub(crate) fn get(conn:&Connection,id:&str)->Result<Value>{
    let value = get_unchecked(conn, id)?;
    ensure_linked_note_unlocked(conn, &value)?;
    Ok(value)
}

pub(super) fn containing_text(conn:&Connection,needle:&str,exclude_id:Option<&str>,active_only:bool)->Result<Vec<Value>>{
    let mut clauses=vec!["instr(blocks_json, ?1) > 0"];
    if active_only {
        clauses.push("is_deleted=0");
        clauses.push("(linked_note_id IS NULL OR NOT EXISTS (SELECT 1 FROM notes n WHERE upper(n.id)=upper(block_pages.linked_note_id) AND n.is_locked=1))");
    }
    if exclude_id.is_some() { clauses.push("id<>?2"); }
    let sql=format!("SELECT {COLUMNS} FROM block_pages WHERE {} ORDER BY sort_order,created_at,id",clauses.join(" AND "));
    let mut statement=conn.prepare(&sql)?;
    let rows=if let Some(exclude)=exclude_id {
        statement.query_map(params![needle,exclude],map_page)?
    } else {
        statement.query_map([needle],map_page)?
    };
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

pub(crate) fn list(conn:&Connection,options:&Value)->Result<Vec<Value>>{
    let include_deleted=boolean(options,"includeDeleted",false);
    let deleted_only=boolean(options,"deletedOnly",false);
    let include_templates=boolean(options,"includeTemplates",false);
    let templates_only=boolean(options,"templatesOnly",false);
    let include_synced=boolean(options,"includeSyncedSources",false);
    let folder_id=string(options,"folderId");
    let query=string(options,"query").unwrap_or("").trim().to_lowercase();
    let summary_only=boolean(options,"summaryOnly",false) && query.is_empty();

    let mut clauses:Vec<&str>=vec![
        "(linked_note_id IS NULL OR NOT EXISTS (SELECT 1 FROM notes n WHERE upper(n.id)=upper(block_pages.linked_note_id) AND n.is_locked=1))"
    ];
    let mut binds:Vec<rusqlite::types::Value>=Vec::new();
    if deleted_only {
        clauses.push("is_deleted=1");
    } else if !include_deleted {
        clauses.push("is_deleted=0");
    }
    if templates_only {
        clauses.push("is_template=1");
    } else if !include_templates {
        clauses.push("is_template=0");
    }
    if let Some(folder)=folder_id {
        clauses.push("folder_id=?");
        binds.push(rusqlite::types::Value::Text(folder.to_owned()));
    }
    let where_clause=if clauses.is_empty(){String::new()}else{format!(" WHERE {}",clauses.join(" AND "))};
    if summary_only {
        let sql=format!("SELECT {SUMMARY_COLUMNS} FROM block_pages{where_clause} ORDER BY sort_order,created_at,id");
        let mut statement=conn.prepare(&sql)?;
        let rows=statement.query_map(rusqlite::params_from_iter(binds),map_page_summary)?;
        let mut pages=rows.collect::<rusqlite::Result<Vec<_>>>()?;
        if !include_synced {
            pages.retain(|page| page["properties"]["_syncedSource"].as_str()!=Some("true"));
        }
        return Ok(pages);
    }

    let sql=format!("SELECT {COLUMNS} FROM block_pages{where_clause} ORDER BY sort_order,created_at,id");
    let mut statement=conn.prepare(&sql)?;
    let rows=statement.query_map(rusqlite::params_from_iter(binds),map_page)?;
    let mut pages=rows.collect::<rusqlite::Result<Vec<_>>>()?;
    if !include_synced {
        pages.retain(|page| page["properties"]["_syncedSource"].as_str()!=Some("true"));
    }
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

struct PageTodoRow {
    id: String,
    page_id: String,
    target_page_id: String,
    text: String,
    checked: bool,
    locked: bool,
    updated_at: f64,
}

fn collect_page_todos(
    page_id: &str,
    locked: bool,
    updated_at: f64,
    list: &[Value],
    source_page_id: &str,
    collected: &mut std::collections::HashMap<(String, String), PageTodoRow>,
) {
    for block in list {
        let owner_id = if string(block, "type") == Some("syncedBlock") {
            string(block, "syncedSourceId")
                .map(str::trim)
                .filter(|sid| !sid.is_empty())
                .unwrap_or(source_page_id)
        } else {
            source_page_id
        };
        if string(block, "type") == Some("todo") {
            let block_id = string(block, "id").unwrap_or("");
            let raw_text = string(block, "text").filter(|s| !s.is_empty()).map(str::to_owned).unwrap_or_else(|| {
                block.get("richRuns").and_then(Value::as_array)
                    .map(|runs| runs.iter().filter_map(|run| run["text"].as_str()).collect::<String>())
                    .unwrap_or_default()
            });
            let collapsed = raw_text.split_whitespace().collect::<Vec<_>>().join(" ");
            if !block_id.is_empty() && !collapsed.is_empty() {
                let key = (owner_id.to_owned(), block_id.to_owned());
                let replace = match collected.get(&key) {
                    None => true,
                    Some(existing) => (existing.locked && !locked)
                        || (existing.locked == locked
                            && (updated_at > existing.updated_at
                                || ((updated_at - existing.updated_at).abs() <= f64::EPSILON
                                    && page_id < existing.page_id.as_str()))),
                };
                if replace {
                    collected.insert(key, PageTodoRow {
                        id: block_id.to_owned(),
                        page_id: page_id.to_owned(),
                        target_page_id: owner_id.to_owned(),
                        text: collapsed,
                        checked: boolean(block, "isChecked", false),
                        locked,
                        updated_at,
                    });
                }
            }
        }
        if let Some(children) = block.get("children").and_then(Value::as_array) {
            if !children.is_empty() {
                collect_page_todos(page_id, locked, updated_at, children, owner_id, collected);
            }
        }
        if let Some(columns) = block.get("columns").and_then(Value::as_array) {
            for column in columns {
                if let Some(col_blocks) = column.get("blocks").and_then(Value::as_array) {
                    if !col_blocks.is_empty() {
                        collect_page_todos(page_id, locked, updated_at, col_blocks, owner_id, collected);
                    }
                }
            }
        }
    }
}

fn todos(conn: &Connection, payload: &Value) -> Result<Vec<Value>> {
    let limit = payload.get("limit").and_then(Value::as_u64).map(|v| (v as usize).min(200)).unwrap_or(12);
    let mut statement = conn.prepare(
        "SELECT id, blocks_json, properties_json, updated_at FROM block_pages \
         WHERE is_deleted=0 AND is_template=0 AND instr(blocks_json, '\"todo\"') > 0 \
           AND (linked_note_id IS NULL OR NOT EXISTS (SELECT 1 FROM notes n WHERE upper(n.id)=upper(block_pages.linked_note_id) AND n.is_locked=1))"
    )?;
    let mut rows = statement.query([])?;
    let mut collected = std::collections::HashMap::new();
    while let Some(row) = rows.next()? {
        let id: String = row.get(0)?;
        let properties = decode_json(row.get(2)?, 2)?;
        if properties["_syncedSource"].as_str() == Some("true") {
            continue;
        }
        let locked = properties["isLocked"].as_str() == Some("1");
        let updated_at: f64 = row.get(3)?;
        let blocks = decode_json(row.get(1)?, 1)?;
        if let Some(list) = blocks.as_array() {
            collect_page_todos(&id, locked, updated_at, list, &id, &mut collected);
        }
    }
    let mut items: Vec<PageTodoRow> = collected.into_values().collect();
    items.sort_by(|a, b| {
        a.checked.cmp(&b.checked)
            .then_with(|| b.updated_at.total_cmp(&a.updated_at))
            .then_with(|| a.id.cmp(&b.id))
    });
    items.truncate(limit);
    Ok(items.into_iter().map(|item| json!({
        "id": item.id,
        "pageId": item.page_id,
        "targetPageId": item.target_page_id,
        "text": item.text,
        "checked": item.checked,
        "locked": item.locked,
        "updatedAt": item.updated_at,
    })).collect())
}

pub(super) fn reject_nested_synced_source(page: &Value) -> Result<()> {
    if page["properties"]["_syncedSource"].as_str() == Some("true")
        && page.get("blocks").and_then(Value::as_array).is_some_and(|list| list.iter().any(blocks::contains_synced_block))
    {
        return Err(Error::Message("Cannot nest a synced block inside a synced source".into()));
    }
    Ok(())
}

pub(crate) fn create(conn:&Connection,input:&Value)->Result<Value>{
    let prepared=input::prepare(json!({}),input)?;
    reject_nested_synced_source(&prepared)?;
    ensure_linked_note_unlocked(conn, &prepared)?;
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
    let mut visiting = std::collections::HashSet::new();
    visiting.insert(id.to_owned());
    hydrate_synced_mirrors(conn, id, &mut blocks, &mut std::collections::HashMap::new(), &mut visiting)?;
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
    get_unchecked(conn,id)
}

fn hydrate_synced_mirrors(
    conn: &Connection,
    page_id: &str,
    blocks: &mut [Value],
    cache: &mut std::collections::HashMap<String, Option<Vec<Value>>>,
    visiting: &mut std::collections::HashSet<String>,
) -> Result<()> {
    for block in blocks {
        if string(block, "type") == Some("syncedBlock") {
            if let Some(source_id) = string(block, "syncedSourceId")
                .map(str::trim)
                .filter(|sid| !sid.is_empty() && *sid != page_id && !visiting.contains(*sid))
                .map(str::to_owned)
            {
                if !cache.contains_key(&source_id) {
                    let resolved = conn.query_row(
                        "SELECT blocks_json, properties_json FROM block_pages WHERE id=?1",
                        [&source_id],
                        |row| Ok((decode_json(row.get(0)?, 0)?, decode_json(row.get(1)?, 1)?)),
                    ).optional()?;
                    let canonical = if let Some((src_blocks, props)) = resolved {
                        if props["_syncedSource"].as_str() == Some("true") {
                            if let Some(mut nested) = src_blocks.as_array().cloned() {
                                visiting.insert(source_id.clone());
                                hydrate_synced_mirrors(conn, &source_id, &mut nested, cache, visiting)?;
                                visiting.remove(&source_id);
                                Some(nested)
                            } else {
                                None
                            }
                        } else {
                            None
                        }
                    } else {
                        None
                    };
                    cache.insert(source_id.clone(), canonical);
                }
                if let Some(Some(canonical)) = cache.get(&source_id) {
                    block["children"] = Value::Array(canonical.clone());
                }
                continue;
            }
        }
        if let Some(children) = block.get_mut("children").and_then(Value::as_array_mut) {
            hydrate_synced_mirrors(conn, page_id, children, cache, visiting)?;
        }
        if let Some(columns) = block.get_mut("columns").and_then(Value::as_array_mut) {
            for column in columns {
                if let Some(col_blocks) = column.get_mut("blocks").and_then(Value::as_array_mut) {
                    hydrate_synced_mirrors(conn, page_id, col_blocks, cache, visiting)?;
                }
            }
        }
    }
    Ok(())
}

pub(super) fn attach_propagated_mirrors(conn: &Connection, id: &str, value: &mut Value) -> Result<()> {
    if value["properties"]["_syncedSource"].as_str() == Some("true") {
        let affected = synced::propagate(conn, id, &array(value, "blocks"))?;
        value["propagatedMirrors"] = json!(affected.iter().map(|(page_id, previous_updated_at, updated_at)| json!({
            "id": page_id, "previousUpdatedAt": previous_updated_at, "updatedAt": updated_at
        })).collect::<Vec<_>>());
    }
    Ok(())
}

fn embed_database(conn:&Connection,payload:&Value)->Result<Value>{
    let id=string(payload,"pageId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing pageId".into()))?;
    let mut page=get(conn,id)?;
    let english = crate::localization::is_english(conn, payload)?;
    let database=if let Some(database_id)=string(payload,"databaseId"){
        crate::workspace::store::database(conn,database_id)?
    }else{
        crate::workspace::blueprint::create(conn,&json!({
            "title":string(payload,"title").unwrap_or(if english { "Inline Task Board" } else { "内嵌任务看板" }),
            "parentPageId":id,
            "icon":"rectangle.split.3x1","colorHex":string(payload,"colorHex").unwrap_or("#007AFF"),
            "language":payload.get("language"),"systemLocale":payload.get("systemLocale")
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

