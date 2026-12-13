use std::collections::HashSet;
use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Error,Result};

const COLUMNS:&str="id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at";

fn row(r:&rusqlite::Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({"id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,"folderId":r.get::<_,Option<String>>(2)?,
        "nodes":super::parse_json(r,3)?,"edges":super::parse_json(r,4)?,"sortOrder":r.get::<_,i64>(5)?,
        "createdAt":r.get::<_,f64>(6)?,"updatedAt":r.get::<_,f64>(7)?}))
}

pub(super) fn get(conn:&Connection,id:&str)->Result<Value>{
    let mut value=conn.query_row(&format!("SELECT {COLUMNS} FROM topology_maps WHERE id=?1"),[id],row)
        .optional()?.ok_or_else(||util::not_found("Topology map",id))?;
    super::privacy::protect_topology_nodes(conn,&mut value["nodes"])?;
    Ok(value)
}

pub(super) fn validate(nodes:&Value,edges:&Value)->Result<()>{
    let nodes=nodes.as_array().ok_or_else(||Error::Message("nodes must be an array".into()))?;
    let edges=edges.as_array().ok_or_else(||Error::Message("edges must be an array".into()))?;
    let mut node_ids=HashSet::new();
    for node in nodes{
        if !node.is_object(){return Err(Error::Message("Each map node must be an object".into()));}
        let id=util::required_str(node,"id")?;
        if !node_ids.insert(id){return Err(Error::Message(format!("Duplicate map node ID: {id}")));}
        for key in ["x","y"]{
            if node.get(key).is_some()&&!node[key].as_f64().is_some_and(f64::is_finite){
                return Err(Error::Message(format!("Node {key} must be a finite number")));
            }
        }
        if let Some(binding)=node.get("noteBinding"){
            match binding["kind"].as_str(){
                Some("none")=>{},
                Some("linkedNote")=>{util::required_str(binding,"noteId")?;},
                Some("detachedMapNote")=>{util::required_str(binding,"mapNoteId")?;},
                _=>return Err(Error::Message("Invalid topology noteBinding kind".into()))
            }
        }
    }
    let mut edge_ids=HashSet::new();
    for edge in edges{
        if !edge_ids.insert(util::required_str(edge,"id")?){return Err(Error::Message("Duplicate map edge ID".into()));}
        for key in ["sourceNodeId","targetNodeId"]{
            if !node_ids.contains(util::required_str(edge,key)?){return Err(Error::Message(format!("Map edge has a missing {key}")));}
        }
    }
    Ok(())
}

pub(super) fn save(conn:&Connection,p:&Value,creating:bool)->Result<Value>{
    let id=if creating{util::optional_str(p,"id").map(str::to_owned).unwrap_or_else(util::new_id)}
        else{util::required_str(p,"id")?.to_owned()};
    let now=util::now();
    let mut value=if creating{
        let order=conn.query_row("SELECT coalesce(max(sort_order),-1)+1 FROM topology_maps WHERE folder_id IS ?1",
            [util::optional_str(p,"folderId")],|r|r.get::<_,i64>(0))?;
        json!({"id":id,"title":"Untitled Map","folderId":null,"nodes":[],"edges":[],"sortOrder":order,
            "createdAt":now,"updatedAt":now})
    }else{get(conn,&id)?};
    if !creating{util::check_expected(p,"topology",&id,value["updatedAt"].as_f64().unwrap_or(0.0))?;}
    let now=if creating{now}else{util::next_timestamp(value["updatedAt"].as_f64().unwrap_or(0.0))?};
    for key in ["title","folderId","nodes","edges","sortOrder"]{
        if let Some(field)=p.get(key){value[key]=field.clone();}
    }
    let title=value["title"].as_str().unwrap_or("").trim();
    value["title"]=json!(if title.is_empty(){"Untitled Map"}else{title});
    validate(&value["nodes"],&value["edges"])?;
    super::privacy::protect_topology_nodes(conn,&mut value["nodes"])?;
    value["updatedAt"]=json!(now);
    let nodes_json=serde_json::to_string(&value["nodes"])?;
    let edges_json=serde_json::to_string(&value["edges"])?;
    let title=value["title"].as_str();
    let folder=value["folderId"].as_str();
    let order=value["sortOrder"].as_i64().unwrap_or(0);
    let created=value["createdAt"].as_f64();
    let fields=params![id,title,folder,nodes_json,edges_json,order,created,now];
    if creating{
        conn.execute("INSERT INTO topology_maps(id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at)
            VALUES(?1,?2,?3,?4,?5,?6,?7,?8)",fields)?;
    }else{
        conn.execute("UPDATE topology_maps SET title=?2,folder_id=?3,nodes_json=?4,edges_json=?5,sort_order=?6,
            created_at=?7,updated_at=?8 WHERE id=?1",fields)?;
    }
    get(conn,&id)
}

fn delete(conn:&Connection,p:&Value)->Result<Value>{
    let id=util::required_str(p,"id")?;
    let old=get(conn,id)?;
    util::check_expected(p,"topology",id,old["updatedAt"].as_f64().unwrap_or(0.0))?;
    let mut statement=conn.prepare("SELECT id FROM topology_detached_notes WHERE map_id=?1")?;
    let owned=statement.query_map([id],|r|r.get::<_,String>(0))?.collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for detached_id in owned{
        let mut statement=conn.prepare("SELECT id,nodes_json FROM topology_maps WHERE id<>?1 AND instr(upper(nodes_json),upper(?2))>0 ORDER BY id")?;
        let maps=statement.query_map(params![id,detached_id],|r|Ok((r.get::<_,String>(0)?,super::parse_json(r,1)?)))?
            .collect::<std::result::Result<Vec<_>,_>>()?;
        let owner=maps.iter().find(|(_,nodes)|nodes.as_array().into_iter().flatten()
            .any(|node|node["noteBinding"]["mapNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(&detached_id)))).map(|(id,_)|id);
        if let Some(owner)=owner{
            // Shared detached notes survive deletion of their original owning map.
            let old=super::detached::get(conn,true,&detached_id)?;
            let updated=util::next_timestamp(old["updatedAt"].as_f64().unwrap_or(0.0))?;
            conn.execute("UPDATE topology_detached_notes SET map_id=?1,updated_at=?2 WHERE id=?3",params![owner,updated,detached_id])?;
        } else { crate::detached_assets::remove_for_owner(conn,&detached_id)?; }
    }
    conn.execute("DELETE FROM topology_maps WHERE id=?1",[id])?;
    Ok(json!({"deleted":true,"id":id}))
}

pub(super) fn execute(conn:&Connection,operation:&str,p:&Value)->Result<Value>{
    match operation{
        "topology.get"=>get(conn,util::required_str(p,"id")?),
        "topology.findByNote"=>{
            let note_id = util::required_str(p, "noteId")?;
            let mut statement = conn.prepare_cached(
                &format!("SELECT {COLUMNS} FROM topology_maps WHERE instr(upper(nodes_json), upper(?1))>0 ORDER BY sort_order ASC, updated_at DESC")
            )?;
            let maps = statement.query_map([note_id], row)?.collect::<std::result::Result<Vec<_>, _>>()?;
            drop(statement);
            for mut map in maps {
                let matched = map["nodes"].as_array().into_iter().flatten().any(|node| {
                    let binding = &node["noteBinding"];
                    (binding["kind"].as_str() == Some("linkedNote")
                        && binding["noteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)))
                    || (binding["kind"].as_str() == Some("detachedMapNote")
                        && binding["mapNoteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)))
                });
                if matched {
                    super::privacy::protect_topology_nodes(conn, &mut map["nodes"])?;
                    return Ok(map);
                }
            }
            Ok(Value::Null)
        }
        "topology.list"=>{
            let mut statement=conn.prepare_cached("SELECT id,title,folder_id,sort_order,created_at,updated_at,
                json_array_length(nodes_json),json_array_length(edges_json) FROM topology_maps
                WHERE (?1=0 OR folder_id IS ?2) ORDER BY sort_order ASC,updated_at DESC")?;
            let rows=statement.query_map(params![p.get("folderId").is_some(),util::optional_str(p,"folderId")],|r|Ok(json!({
                "id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,"folderId":r.get::<_,Option<String>>(2)?,
                "sortOrder":r.get::<_,i64>(3)?,"createdAt":r.get::<_,f64>(4)?,"updatedAt":r.get::<_,f64>(5)?,
                "nodeCount":r.get::<_,i64>(6)?,"edgeCount":r.get::<_,i64>(7)?
            })))?.collect::<std::result::Result<Vec<_>,_>>()?;
            Ok(json!(rows))
        }
        "topology.create"=>save(conn,p,true),
        "topology.update"|"topology.rename"|"topology.move"=>save(conn,p,false),
        "topology.duplicate"=>super::topology_copy::copy(conn,p,false),
        "topology.copyDraft"=>super::topology_copy::copy(conn,p,true),
        "topology.delete"=>delete(conn,p),
        "topology.export"=>{
            let map=get(conn,util::required_str(p,"id")?)?;
            if util::optional_str(p,"format")==Some("dsl"){
                super::pure("topology.dsl.serialize",json!({"map":map,"noteTitlesById":p["noteTitlesById"]}))
            }else{Ok(json!({"format":"json","content":serde_json::to_string_pretty(&map)?,"map":map}))}
        }
        "topology.import"=>save(conn,p.get("map").unwrap_or(p),true),
        _=>Err(Error::Message(format!("Unknown topology operation: {operation}")))
    }
}
