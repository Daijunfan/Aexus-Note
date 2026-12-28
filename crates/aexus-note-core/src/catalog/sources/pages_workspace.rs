use super::{add, named_strings, value_strings, Visibility};
use crate::util::required_str;
use crate::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

pub(super) fn populate(conn: &Connection, visibility: &Visibility) -> Result<()> {
    let mut pages = super::super::page_summaries(conn,false)?;
    pages.retain(|page| visibility.linked_note(page["parentNoteId"].as_str()));
    loop {
        let ids: HashSet<String> = pages.iter().filter_map(|page| page["id"].as_str().map(str::to_owned)).collect();
        let before = pages.len();
        pages.retain(|page| page["parentPageId"].as_str().is_none_or(|id| ids.contains(id)));
        if pages.len()==before { break; }
    }
    let page_ids: HashSet<String> = pages.iter().filter_map(|page| page["id"].as_str().map(str::to_owned)).collect();
    let page_titles: HashMap<String,String> = pages.iter().filter_map(|page|page["id"].as_str().map(|id| {
        let title=page["title"].as_str().unwrap_or("").trim();
        (id.to_owned(),if title.is_empty() {"Untitled".to_owned()} else {title.to_owned()})
    })).collect();
    let folders = crate::folders::list(conn)?;
    let folder_titles: HashMap<String,String> = folders.as_array().into_iter().flatten()
        .filter_map(|folder|Some((folder["id"].as_str()?.to_owned(),folder["name"].as_str()?.to_owned()))).collect();
    for mut page in pages {
        let id = required_str(&page,"id")?.to_owned();
        let raw: String = conn.query_row("SELECT blocks_json FROM block_pages WHERE id=?",[&id],|row| row.get(0))?;
        let blocks: Vec<Value> = serde_json::from_str(&raw)?;
        let parent = page["parentPageId"].as_str().and_then(|id|page_titles.get(id))
            .or_else(||page["folderId"].as_str().and_then(|id|folder_titles.get(id))).cloned().unwrap_or_default();
        page["_searchLocations"] = super::super::locations::page_entries(&blocks,&parent);
        page["_searchParentTitle"] = json!(parent);
        let mut body = crate::pages::blocks::plain_text(&blocks);
        if let Some(description) = page["properties"]["_description"].as_str().filter(|text| !text.is_empty()) {
            body.push('\n'); body.push_str(description);
        }
        let mut has_checklist=false;
        let mut has_table=false;
        let mut has_drawing=false;
        let mut has_link=false;
        let mut has_math=false;
        crate::pages::blocks::visit(&blocks,&mut |block| {
            match block["type"].as_str() {
                Some("todo"|"checklist"|"checkListItem")=>has_checklist=true,
                Some("simpleTable")=>has_table=true,
                Some("mindMapEmbed")=>has_drawing=true,
                Some("bookmark"|"subpageLink")=>has_link=true,
                Some("equation")=>has_math=true,
                _=>{}
            }
            has_link |= block["richRuns"].as_array().into_iter().flatten().any(|run| !run["link"].is_null());
            has_math |= block["richRuns"].as_array().into_iter().flatten().any(|run| !run["latexExpression"].is_null() || !run["mathResult"].is_null());
        });
        page["hasChecklist"]=json!(has_checklist);page["hasTables"]=json!(has_table);
        page["hasSketches"]=json!(has_drawing);page["hasLinks"]=json!(has_link);page["hasMath"]=json!(has_math);
        page["tags"]=json!(crate::document::tag_spans(&body).into_iter().map(|(_,_,tag)|tag).collect::<Vec<_>>());
        add(conn,"page",page,body)?;
    }
    let mut databases = crate::workspace::store::databases(conn)?;
    databases.retain(|database| {
        database["parentPageId"].as_str().is_none_or(|id| page_ids.contains(id))
            && visibility.linked_note(database["parentNoteId"].as_str())
    });
    let mut folders = HashMap::new();
    for mut database in databases {
        let id = required_str(&database,"id")?.to_owned();
        folders.insert(id,database["folderId"].clone());
        let mut body = Vec::new();
        for field in ["columns","properties","views","advancedConfig"] {
            named_strings(&database[field],&["name","title","label","description"],&mut body,0);
        }
        database["hasTables"]=json!(true);
        add(conn,"database",database,body.join("\n"))?;
    }
    for mut item in crate::workspace::store::items(conn,None)? {
        let Some(folder) = item["databaseId"].as_str().and_then(|id| folders.get(id)) else { continue; };
        if !visibility.linked_note(item["linkedNoteId"].as_str()) { continue; }
        item["folderId"]=folder.clone();
        let mut body = Vec::new();
        if let Some(notes) = item["notes"].as_str() { body.push(notes.to_owned()); }
        named_strings(&item["subtasks"],&["title"],&mut body,0);
        value_strings(&item["propertyValues"],&mut body);
        value_strings(&item["tags"],&mut body);
        item["hasChecklist"]=json!(item["subtasks"].as_array().is_some_and(|items| !items.is_empty()));
        item["hasLinks"]=json!(!item["linkedNoteId"].is_null());
        add(conn,"item",item,body.join("\n"))?;
    }
    Ok(())
}
