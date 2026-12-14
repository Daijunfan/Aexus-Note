//! Original Pad gallery persistence: module notes, bindings and links commit together.
use std::collections::HashSet;
use rusqlite::Connection;
use serde_json::{json,Map,Value};
use crate::{document,localization,notes,settings,util,Error,Result};

pub(super) fn create(conn:&Connection,p:&Value)->Result<Value>{
    let name=util::required_str(p,"name")?;
    let linked=match p.get("createLinkedNotes"){
        None=>false,
        Some(value)=>value.as_bool().ok_or_else(||Error::Message("createLinkedNotes must be a boolean".into()))?,
    };
    let english=localization::is_english(conn,p)?;
    let language=if english{"en"}else{"zhHans"};
    // Store.saveCompiledDiagram persists the native light preview; theme is a view concern.
    let mut request=json!({"name":name,"language":language,"isDark":false});
    let mut compiled=super::pure("canvas.template.build",request.clone())?;
    let modules=compiled["modules"].as_array()
        .ok_or_else(||Error::Message("Template builder did not return modules".into()))?.clone();
    let blank=name=="blankCanvas";
    let folder=match util::optional_str(p,"folderId"){
        Some(id)=>Some(id.to_owned()),
        None if !blank=>Some(notes::default_folder(conn)?),
        None=>None,
    };
    let preferences=settings::load(conn)?;
    let style=preferences["newNoteStartsWith"].as_str().unwrap_or("body");
    let mut note_ids=Map::new();
    let mut created_note_ids=Vec::new();
    let mut cells=HashSet::new();
    for module in &modules{
        let cell=util::required_str(module,"cellId")?;
        if !cells.insert(cell){return Err(Error::Message("Template has duplicate module cell IDs".into()));}
        if !linked{continue;}
        let title=util::required_str(module,"title")?.trim();
        let body=module["body"].as_str()
            .ok_or_else(||Error::Message("Template module body must be text".into()))?.trim();
        let mut paragraphs=vec![document::paragraph(title,style)];
        if body.is_empty(){paragraphs.push(document::paragraph("","body"));}
        else{paragraphs.extend(body.lines().map(|line|document::paragraph(line,"body")));}
        let note=notes::execute(conn,"note.create",&json!({
            "folderId":folder,"document":{"schemaVersion":1,"segments":[{
                "richText":{"id":util::new_id(),"paragraphs":paragraphs}
            }]}
        }))?;
        let id=util::required_str(&note,"id")?.to_owned();
        created_note_ids.push(id.clone());
        note_ids.insert(cell.to_owned(),json!(id));
    }
    if !note_ids.is_empty(){
        request["noteIdsByCellId"]=json!(note_ids);
        compiled=super::pure("canvas.template.build",request)?;
    }
    let original_title=util::required_str(&compiled,"title")?;
    let default_title=if blank{if english{"Untitled Node Flow"}else{"未命名节点流图"}}else{original_title};
    let title=util::optional_str(p,"title").filter(|title|!title.trim().is_empty()).unwrap_or(default_title);
    let xml=util::required_str(&compiled,"xml")?;
    let inspection=super::canvas_bindings::inspect(xml)?;
    let mut bindings=Vec::new();
    for module in &modules{
        let cell=util::required_str(module,"cellId")?;
        if let Some(id)=note_ids.get(cell){
            bindings.push(json!({"pageId":"page-1","pageName":original_title,
                "cellId":cell,"cellLabel":util::required_str(module,"title")?,"noteId":id}));
        }
    }
    let node_count=util::checked_count(bindings.len())?;
    let mut saved=super::canvas::save(conn,&json!({
        "title":title,"folderId":folder,"padFolderId":p.get("padFolderId"),
        "parentDiagramId":p.get("parentDiagramId"),
        "xmlContent":xml,"svgPreview":compiled.get("svg"),"bindings":bindings,
        "icon":util::required_str(&compiled,"icon")?,"accentHex":util::required_str(&compiled,"accentHex")?,
        "nodeCount":node_count,"edgeCount":compiled["edgeCount"],"pageCount":1,
        "autoBindNewNodes":false,"syncEdgesToNoteLinks":false
    }),true)?;
    if linked{
        for edge in inspection["directedEdges"].as_array().into_iter().flatten(){
            super::note_projection::update_link(conn,
                util::required_str(edge,"sourceNoteId")?,util::required_str(edge,"targetNoteId")?,true)?;
        }
    }
    super::canvas::cache_compiled_metrics(conn,&saved,&inspection)?;
    saved["createdNoteIds"]=json!(created_note_ids);
    Ok(saved)
}
