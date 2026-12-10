use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{document,util,Error,Result};

fn names(topology:bool)->(&'static str,&'static str,&'static str){
    if topology{("topology_detached_notes","map_id","mapId")}
    else{("drawio_detached_notes","diagram_id","diagramId")}
}

fn row(row:&rusqlite::Row<'_>,owner:&str)->rusqlite::Result<Value>{
    let mut value=json!({"id":row.get::<_,String>(0)?,"title":row.get::<_,String>(2)?,
        "document":super::parse_json(row,3)?,"createdAt":row.get::<_,f64>(4)?,"updatedAt":row.get::<_,f64>(5)?});
    value[owner]=json!(row.get::<_,String>(1)?);
    Ok(value)
}

pub(super) fn get(conn:&Connection,topology:bool,id:&str)->Result<Value>{
    let(table,column,key)=names(topology);
    conn.query_row(&format!("SELECT id,{column},title,document_json,created_at,updated_at FROM {table} WHERE upper(id)=upper(?1)"),
        [id],|r|row(r,key)).optional()?.ok_or_else(||util::not_found("Detached note",id))
}

fn unlink_topology(conn:&Connection,id:&str)->Result<()>{
    let mut statement=conn.prepare("SELECT id,nodes_json,updated_at FROM topology_maps WHERE instr(upper(nodes_json),upper(?1))>0")?;
    let rows=statement.query_map([id],|row|Ok((row.get::<_,String>(0)?,super::parse_json(row,1)?,row.get::<_,f64>(2)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(map_id,mut nodes,updated)in rows{
        let mut changed=false;
        for node in nodes.as_array_mut().into_iter().flatten(){
            if node["noteBinding"]["mapNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)){
                node["noteBinding"]=json!({"kind":"none"});
                changed=true;
            }
        }
        if changed{
            conn.execute("UPDATE topology_maps SET nodes_json=?1,updated_at=?2 WHERE id=?3",
                params![serde_json::to_string(&nodes)?,util::next_timestamp(updated)?,map_id])?;
        }
    }
    Ok(())
}

pub(super) fn execute(conn:&Connection,topology:bool,action:&str,p:&Value)->Result<Value>{
    let(table,column,key)=names(topology);
    match action{
        "get"=>get(conn,topology,util::required_str(p,"id")?),
        "list"=>{
            let mut statement=conn.prepare_cached(&format!("SELECT id,{column},title,document_json,created_at,updated_at
                FROM {table} WHERE (?1 IS NULL OR {column}=?1) ORDER BY created_at,id"))?;
            let rows=statement.query_map([util::optional_str(p,key)],|r|row(r,key))?
                .collect::<std::result::Result<Vec<_>,_>>()?;
            Ok(json!(rows))
        }
        "clone"=>{
            let source=get(conn,topology,util::required_str(p,"id")?)?;
            let source_id=util::required_str(&source,"id")?;
            util::check_expected(p,"detachedNote",source_id,source["updatedAt"].as_f64().unwrap_or(0.0))?;
            let owner=util::required_str(p,key)?;
            let mut doc=p.get("document").cloned().unwrap_or_else(||source["document"].clone());
            document::validate(&doc)?;
            if let Some(title)=util::optional_str(p,"title"){document::set_title(&mut doc,title)?;}
            let mut create=json!({"document":doc});
            create[key]=json!(owner);
            let target=execute(conn,topology,"create",&create)?;
            let target_id=util::required_str(&target,"id")?;
            crate::detached_assets::clone_for_owner(conn,source_id,target_id,&mut doc)?;
            execute(conn,topology,"update",&json!({"id":target_id,"document":doc}))
        }
        "restore"=>{
            // Undo retains this row and its files. Missing owners are never fabricated.
            let existing=get(conn,topology,util::required_str(p,"id")?)?;
            if p.get("document").is_some()||p.get("text").is_some()||p.get("title").is_some(){
                execute(conn,topology,"update",p)
            }else{
                util::check_expected(p,"detachedNote",util::required_str(&existing,"id")?,
                    existing["updatedAt"].as_f64().unwrap_or(0.0))?;
                Ok(existing)
            }
        }
        "create"|"update"=>{
            let creating=action=="create";
            let id=if creating{util::optional_str(p,"id").map(str::to_owned).unwrap_or_else(util::new_id)}
                else{util::required_str(p,"id")?.to_owned()};
            let mut value=if creating{
                let title=util::optional_str(p,"title").filter(|s|!s.trim().is_empty()).unwrap_or("Node Note");
                let body=util::optional_str(p,"initialBody").or_else(||util::optional_str(p,"text")).unwrap_or("");
                let mut value=json!({"id":id,"title":title,"document":document::from_text(&format!("{title}\n{body}")),
                    "createdAt":util::now(),"updatedAt":util::now()});
                value[key]=json!(util::required_str(p,key)?);
                value
            }else{get(conn,topology,&id)?};
            let id=util::required_str(&value,"id")?.to_owned();
            if !creating{util::check_expected(p,"detachedNote",&id,value["updatedAt"].as_f64().unwrap_or(0.0))?;}
            if let Some(doc)=p.get("document"){value["document"]=doc.clone();}
            else if !creating{
                if let Some(text)=util::optional_str(p,"text"){value["document"]=document::from_text(text);}
                if let Some(title)=util::optional_str(p,"title"){document::set_title(&mut value["document"],title)?;}
            }
            let metrics=document::analyze(&value["document"])?;
            value["title"]=metrics["title"].clone();
            value["updatedAt"]=json!(if creating{util::now()}else{util::next_timestamp(value["updatedAt"].as_f64().unwrap_or(0.0))?});
            if creating{
                conn.execute(&format!("INSERT INTO {table}(id,{column},title,document_json,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6)"),
                    params![id,value[key].as_str(),value["title"].as_str(),serde_json::to_string(&value["document"])?,
                        value["createdAt"].as_f64(),value["updatedAt"].as_f64()])?;
            }else{
                conn.execute(&format!("UPDATE {table} SET title=?1,document_json=?2,updated_at=?3 WHERE id=?4"),
                    params![value["title"].as_str(),serde_json::to_string(&value["document"])?,value["updatedAt"].as_f64(),id])?;
            }
            get(conn,topology,&id)
        }
        "delete"=>{
            let id=util::required_str(p,"id")?;
            let old=get(conn,topology,id)?;
            let id=util::required_str(&old,"id")?;
            util::check_expected(p,"detachedNote",id,old["updatedAt"].as_f64().unwrap_or(0.0))?;
            if util::bool_or(p,"ifUnreferenced",false)&&referenced(conn,topology,id)? {
                return Ok(json!({"deleted":false,"id":id,"reason":"referenced"}));
            }
            let retained=match p.get("preserveForUndo"){
                None=>false,
                Some(value)=>value.as_bool().ok_or_else(||Error::Message("preserveForUndo must be a boolean".into()))?,
            };
            if retained{
                if topology{unlink_topology(conn,id)?;}
                else{super::privacy::remove_detached_references(conn,id)?;}
                return Ok(json!({"deleted":false,"id":id,"unlinked":true,"retainedForUndo":true,"note":old}));
            }
            crate::detached_assets::remove_for_owner(conn,id)?;
            if topology{unlink_topology(conn,id)?;}
            else{super::privacy::remove_detached_references(conn,id)?;}
            conn.execute(&format!("DELETE FROM {table} WHERE upper(id)=upper(?1)"),[id])?;
            Ok(json!({"deleted":true,"id":id}))
        }
        _=>Err(Error::Message(format!("Unknown detached note operation: {action}")))
    }
}

fn referenced(conn:&Connection,topology:bool,id:&str)->Result<bool>{
    let sql=if topology{"SELECT nodes_json FROM topology_maps"}else{"SELECT xml_content FROM drawio_diagrams"};
    let mut statement=conn.prepare(sql)?;
    let rows=statement.query_map([],|row|row.get::<_,String>(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
    for raw in rows{
        let found=if topology{
            let nodes:Value=serde_json::from_str(&raw)?;
            nodes.as_array().into_iter().flatten().any(|node|node["noteBinding"]["mapNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)))
        }else{
            let inspected=super::canvas_bindings::inspect(&raw)?;
            inspected["bindings"].as_array().into_iter().flatten().any(|binding|binding["noteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)))
        };
        if found{return Ok(true);}
    }
    Ok(false)
}
