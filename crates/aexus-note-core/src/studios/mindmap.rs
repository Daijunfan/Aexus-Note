use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{crypto::SessionState,util,Error,Result};

const COLUMNS:&str="id,title,icon,folder_id,structure_raw,theme_id,root_node_id,nodes_json,annotations_json,
    linked_study_doc_id,linked_note_id,is_favorite,node_count,created_at,updated_at";

fn row(r:&rusqlite::Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({"id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,"icon":r.get::<_,String>(2)?,
        "folderId":r.get::<_,Option<String>>(3)?,"structureRaw":r.get::<_,String>(4)?,"themeId":r.get::<_,String>(5)?,
        "rootNodeId":r.get::<_,String>(6)?,"nodes":super::parse_json(r,7)?,"annotations":super::parse_json(r,8)?,
        "linkedStudyDocId":r.get::<_,Option<String>>(9)?,"linkedNoteId":r.get::<_,Option<String>>(10)?,
        "isFavorite":r.get::<_,bool>(11)?,"nodeCount":r.get::<_,i64>(12)?,
        "createdAt":r.get::<_,f64>(13)?,"updatedAt":r.get::<_,f64>(14)?}))
}

fn protect(conn:&Connection,sessions:Option<&SessionState>,value:&mut Value)->Result<()>{
    super::privacy::protect_mindmap_nodes_with_session(conn,sessions,&mut value["nodes"])?;
    if let Some(id)=value["linkedNoteId"].as_str(){
        match super::privacy::note_visibility_with_session(conn,sessions,id)? {
            super::privacy::NoteVisibility::Redacted(label)=>{value["title"]=json!(label);}
            super::privacy::NoteVisibility::Readable(title)=>{
                if value["title"].as_str()==Some("Locked Note"){value["title"]=json!(title);}
            }
        }
    }
    Ok(())
}

pub(super) fn get(conn:&Connection,id:&str)->Result<Value>{
    get_with_session(conn,None,id)
}

pub(super) fn get_with_session(conn:&Connection,sessions:Option<&SessionState>,id:&str)->Result<Value>{
    let mut value=conn.query_row(&format!("SELECT {COLUMNS} FROM mindmap_documents WHERE id=?1"),[id],row)
        .optional()?.ok_or_else(||util::not_found("Mind map",id))?;
    protect(conn,sessions,&mut value)?;
    Ok(value)
}

pub(super) fn save(conn:&Connection,p:&Value,creating:bool)->Result<Value>{
    let wrapper=p;
    let mut document=p.get("document").cloned().unwrap_or_else(||p.clone());
    if !document.is_object(){return Err(Error::Message("Mind-map document must be an object".into()));}
    if let (Some(_),Some(outer_id))=(wrapper.get("document"),wrapper.get("id")){
        let outer_id=outer_id.as_str().filter(|id|!id.is_empty())
            .ok_or_else(||Error::Message("Outer mind-map id must be a nonempty string".into()))?;
        if let Some(inner_id)=document.get("id"){
            let inner_id=inner_id.as_str().filter(|id|!id.is_empty())
                .ok_or_else(||Error::Message("Mind-map document id must be a nonempty string".into()))?;
            let same=match(uuid::Uuid::parse_str(outer_id),uuid::Uuid::parse_str(inner_id)){
                (Ok(outer),Ok(inner))=>outer==inner,
                _=>outer_id==inner_id,
            };
            if !same{return Err(Error::Message("Outer mind-map id and document.id must identify the same entity".into()));}
        }else{document["id"]=json!(outer_id);}
    }
    let p=&document;
    let id=if creating{util::optional_str(p,"id").map(str::to_owned).unwrap_or_else(util::new_id)}
        else{util::required_str(p,"id")?.to_owned()};
    let now=util::now();
    let mut value=if creating{
        json!({"id":id,"title":"Untitled Mind Map","icon":"arrow.triangle.branch","folderId":null,
            "structureRaw":"mindMap","themeId":"classicPaper","rootNodeId":util::new_id(),"nodes":[],
            "annotations":{"boundaries":[],"summaries":[],"relationships":[],"lineStyleRaw":"tapered",
                "branchColorModeRaw":"rainbow","fontFamilyRaw":"rounded","numberingStyleRaw":"none",
                "branchWeightRaw":"regular","showDotGrid":true,"showMiniMap":true,"directionRaw":null},
            "linkedStudyDocId":null,"linkedNoteId":null,"isFavorite":false,"nodeCount":1,
            "createdAt":now,"updatedAt":now})
    }else{get(conn,&id)?};
    let previous_timestamp=value["updatedAt"].as_f64().ok_or_else(||Error::Message("Mind-map updatedAt is invalid".into()))?;
    if !creating{
        util::check_expected(wrapper,"mindmap",&id,previous_timestamp)?;
        util::check_expected(p,"mindmap",&id,previous_timestamp)?;
    }
    let updated_at=if creating{now}else{util::next_timestamp(previous_timestamp)?};
    for key in ["title","icon","folderId","structureRaw","themeId","rootNodeId","nodes","annotations","linkedStudyDocId","linkedNoteId","isFavorite"]{
        if let Some(field)=p.get(key){value[key]=field.clone();}
    }
    if !value["annotations"].is_object(){return Err(Error::Message("Mind-map annotations must be an object".into()));}
    super::mindmap_tree::normalize(&mut value)?;
    protect(conn,None,&mut value)?;
    value["updatedAt"]=json!(updated_at);
    let nodes=serde_json::to_string(&value["nodes"])?;
    let annotations=serde_json::to_string(&value["annotations"])?;
    let sql=if creating{"INSERT INTO mindmap_documents(id,title,icon,folder_id,structure_raw,theme_id,root_node_id,
        nodes_json,annotations_json,linked_study_doc_id,linked_note_id,is_favorite,node_count,created_at,updated_at)
        VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)"}
        else{"UPDATE mindmap_documents SET title=?2,icon=?3,folder_id=?4,structure_raw=?5,theme_id=?6,
        root_node_id=?7,nodes_json=?8,annotations_json=?9,linked_study_doc_id=?10,linked_note_id=?11,
        is_favorite=?12,node_count=?13,created_at=?14,updated_at=?15 WHERE id=?1"};
    conn.execute(sql,params![id,value["title"].as_str().unwrap_or("Untitled Mind Map"),
        value["icon"].as_str().unwrap_or("arrow.triangle.branch"),value["folderId"].as_str(),
        value["structureRaw"].as_str().unwrap_or("mindMap"),value["themeId"].as_str().unwrap_or("classicPaper"),
        value["rootNodeId"].as_str(),nodes,annotations,value["linkedStudyDocId"].as_str(),value["linkedNoteId"].as_str(),
        value["isFavorite"].as_bool().unwrap_or(false),value["nodeCount"].as_i64(),value["createdAt"].as_f64(),updated_at])?;
    get(conn,&id)
}

pub(super) fn execute(conn:&Connection,sessions:&SessionState,operation:&str,p:&Value)->Result<Value>{
    match operation{
        "mindmap.get"=>get_with_session(conn,Some(sessions),util::required_str(p,"id")?),
        "mindmap.create"|"mindmap.import"=>{
            let saved=save(conn,p,true)?;
            get_with_session(conn,Some(sessions),util::required_str(&saved,"id")?)
        }
        "mindmap.update"|"mindmap.move"|"mindmap.rename"=>{
            let saved=save(conn,p,false)?;
            get_with_session(conn,Some(sessions),util::required_str(&saved,"id")?)
        }
        "mindmap.list"=>{
            let mut statement=conn.prepare_cached("SELECT id,title,icon,folder_id,structure_raw,theme_id,root_node_id,
                linked_study_doc_id,linked_note_id,is_favorite,node_count,created_at,updated_at FROM mindmap_documents
                WHERE (?1=0 OR folder_id IS ?2) ORDER BY is_favorite DESC,updated_at DESC,created_at DESC")?;
            let mut rows=statement.query_map(params![p.get("folderId").is_some(),util::optional_str(p,"folderId")],|r|Ok(json!({
                "id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,"icon":r.get::<_,String>(2)?,
                "folderId":r.get::<_,Option<String>>(3)?,"structureRaw":r.get::<_,String>(4)?,"themeId":r.get::<_,String>(5)?,
                "rootNodeId":r.get::<_,String>(6)?,"linkedStudyDocId":r.get::<_,Option<String>>(7)?,
                "linkedNoteId":r.get::<_,Option<String>>(8)?,"isFavorite":r.get::<_,bool>(9)?,"nodeCount":r.get::<_,i64>(10)?,
                "createdAt":r.get::<_,f64>(11)?,"updatedAt":r.get::<_,f64>(12)?
            })))?.collect::<std::result::Result<Vec<_>,_>>()?;
            for row in &mut rows{
                if let Some(id)=row["linkedNoteId"].as_str(){
                    match super::privacy::note_visibility_with_session(conn,Some(sessions),id)? {
                        super::privacy::NoteVisibility::Redacted(label)=>{row["title"]=json!(label);}
                        super::privacy::NoteVisibility::Readable(title)=>{
                            if row["title"].as_str()==Some("Locked Note"){row["title"]=json!(title);}
                        }
                    }
                }
            }
            Ok(json!(rows))
        }
        "mindmap.duplicate"=>{
            let mut value=get(conn,util::required_str(p,"id")?)?;
            value["id"]=json!(util::new_id());
            value["title"]=json!(util::optional_str(p,"title").map(str::to_owned)
                .unwrap_or_else(||format!("{} Copy",value["title"].as_str().unwrap_or("Mind Map"))));
            super::mindmap_tree::duplicate(&mut value);
            save(conn,&value,true)
        }
        "mindmap.delete"=>{
            let id=util::required_str(p,"id")?;
            let old=get(conn,id)?;
            let actual=old["updatedAt"].as_f64().ok_or_else(||Error::Message("Mind-map updatedAt is invalid".into()))?;
            util::check_expected(p,"mindmap",id,actual)?;
            super::links::delete_entity(conn,"mindMap",id)?;
            super::links::delete_entity(conn,"mindMapNode",id)?;
            conn.execute("DELETE FROM mindmap_documents WHERE id=?1",[id])?;
            Ok(json!({"deleted":true,"id":id}))
        }
        "mindmap.export"=>{
            let value=get(conn,util::required_str(p,"id")?)?;
            match util::optional_str(p,"format").unwrap_or("json"){
                "json"=>Ok(json!({"format":"json","content":serde_json::to_string_pretty(&value)?,"mindmap":value})),
                "dsl"=>{
                    let document=super::pure("canvas.mindmap.decode",json!({"mindmap":value}))?;
                    super::pure("canvas.dsl.format",json!({"document":document}))
                }
                format=>Err(Error::Message(format!("Unsupported mind-map export format: {format}")))
            }
        }
        _=>Err(Error::Message(format!("Unknown mind-map operation: {operation}")))
    }
}
