use std::collections::HashSet;
use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Error,Result};

fn names(topology: bool) -> (&'static str,&'static str,&'static str) {
    if topology { ("topology_folders","topology_maps","folder_id") }
    else { ("drawio_folders","drawio_diagrams","pad_folder_id") }
}

fn row(row: &rusqlite::Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({"id":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?,
        "parentId":row.get::<_,Option<String>>(2)?,"sortOrder":row.get::<_,i64>(3)?,
        "createdAt":row.get::<_,f64>(4)?,"updatedAt":row.get::<_,f64>(5)?}))
}

fn get(conn:&Connection,table:&str,id:&str)->Result<Value>{
    conn.query_row(&format!("SELECT id,name,parent_id,sort_order,created_at,updated_at FROM {table} WHERE id=?1"),
        [id],row).optional()?.ok_or_else(||util::not_found("Studio folder",id))
}

pub(super) fn execute(conn:&Connection,topology:bool,action:&str,p:&Value)->Result<Value>{
    let (table,entities,column)=names(topology);
    if action=="list" {
        let mut statement=conn.prepare_cached(&format!("SELECT id,name,parent_id,sort_order,created_at,updated_at FROM {table} ORDER BY sort_order,created_at,id"))?;
        let values=statement.query_map([],row)?.collect::<std::result::Result<Vec<_>,_>>()?;
        return Ok(json!(values));
    }
    if action=="get" { return get(conn,table,util::required_str(p,"id")?); }
    if action=="delete" {
        let id=util::required_str(p,"id")?;
        let old=get(conn,table,id)?;
        util::check_expected(p,"studioFolder",id,old["updatedAt"].as_f64().unwrap_or(0.0))?;
        let parent=util::optional_str(&old,"parentId");
        let mut statement=conn.prepare(&format!(
            "WITH RECURSIVE descendants(id) AS (SELECT ?1 UNION SELECT f.id FROM {table} f JOIN descendants d ON f.parent_id=d.id)
             SELECT id,updated_at FROM {entities} WHERE {column} IN (SELECT id FROM descendants)"))?;
        let moved=statement.query_map([id],|row|Ok((row.get::<_,String>(0)?,row.get::<_,f64>(1)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        drop(statement);
        for(entity_id,updated)in moved{
            conn.execute(&format!("UPDATE {entities} SET {column}=?1,updated_at=?2 WHERE id=?3"),
                params![parent,util::next_timestamp(updated)?,entity_id])?;
        }
        conn.execute(&format!("DELETE FROM {table} WHERE id=?1"),[id])?;
        return Ok(json!({"id":id,"deleted":true}));
    }
    let creating=action=="create";
    if !creating && !matches!(action,"update"|"move"|"rename") {
        return Err(Error::Message(format!("Unknown studio folder operation: {action}")));
    }
    let id=if creating {util::new_id()}else{util::required_str(p,"id")?.to_owned()};
    let mut entity=if creating {
        json!({"id":id,"name":"New Folder","parentId":null,"sortOrder":0,"createdAt":util::now(),"updatedAt":util::now()})
    }else{get(conn,table,&id)?};
    if !creating{util::check_expected(p,"studioFolder",&id,entity["updatedAt"].as_f64().unwrap_or(0.0))?;}
    for key in ["name","parentId","sortOrder"]{
        if let Some(value)=p.get(key){entity[key]=value.clone();}
    }
    let trimmed=entity["name"].as_str().unwrap_or("").trim();
    if trimmed.is_empty() {
        if creating {
            entity["name"]=json!("New Folder");
        } else {
            return Err(Error::Message("Folder name cannot be empty.".into()));
        }
    } else {
        entity["name"]=json!(trimmed);
    }
    let mut cursor=util::optional_str(&entity,"parentId").map(str::to_owned);
    let mut seen=HashSet::new();
    while let Some(parent)=cursor {
        if parent==id || !seen.insert(parent.clone()){
            return Err(Error::Message("Folder move would create a cycle".into()));
        }
        let ancestor=get(conn,table,&parent)?;
        cursor=util::optional_str(&ancestor,"parentId").map(str::to_owned);
    }
    if creating && p.get("sortOrder").is_none(){
        let order:i64=conn.query_row(&format!("SELECT COALESCE(MAX(sort_order),-1)+1 FROM {table} WHERE parent_id IS ?1"),
            [util::optional_str(&entity,"parentId")],|row|row.get(0))?;
        entity["sortOrder"]=json!(order);
    }
    entity["updatedAt"]=json!(if creating{util::now()}else{util::next_timestamp(entity["updatedAt"].as_f64().unwrap_or(0.0))?});
    conn.execute(&format!(
        "INSERT INTO {table}(id,name,parent_id,sort_order,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6)
         ON CONFLICT(id) DO UPDATE SET name=excluded.name,parent_id=excluded.parent_id,sort_order=excluded.sort_order,updated_at=excluded.updated_at"),
        params![id,entity["name"].as_str(),util::optional_str(&entity,"parentId"),entity["sortOrder"].as_i64().unwrap_or(0),
            entity["createdAt"].as_f64(),entity["updatedAt"].as_f64()])?;
    get(conn,table,&id)
}
