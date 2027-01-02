use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Error,Result};

const COLUMNS:&str="id,source_kind,source_id,source_sub_id,target_kind,target_id,target_sub_id,relation_type,created_at";

fn kind(raw:&str)->Result<&'static str>{
    match raw.trim().to_lowercase().as_str(){
        "note"|"notes"=>Ok("note"),
        "page"|"blockpage"|"block_page"|"workspace"|"mission"=>Ok("blockPage"),
        "database"|"workspacedatabase"|"workspace_database"=>Ok("workspaceDatabase"),
        "item"|"workspaceitem"|"workspace_item"=>Ok("workspaceItem"),
        "mindmap"|"mind_map"|"xmind"=>Ok("mindMap"),
        "mindmapnode"|"mind_map_node"|"topic"=>Ok("mindMapNode"),
        "topology"|"topologymap"|"topology_map"|"map"=>Ok("topologyMap"),
        "drawio"|"drawiodiagram"|"drawio_diagram"|"diagram"|"canvas"|"pad"=>Ok("drawioDiagram"),
        _=>Err(Error::Message(format!("Invalid cross-link entity kind: {raw}")))
    }
}

fn identifier(raw:&str)->String{
    if let Ok(id)=uuid::Uuid::parse_str(raw.trim()){return id.hyphenated().to_string().to_uppercase();}
    let(mut hi,mut lo)=(0xcbf29ce484222325u64,0x84222325cbf29ce4u64);
    for byte in raw.trim().bytes(){
        hi=(hi^u64::from(byte)).wrapping_mul(0x100000001b3);
        lo=(lo^u64::from(byte^0x5a)).wrapping_mul(0x100000001b3);
    }
    let mut bytes=[0u8;16];
    bytes[..8].copy_from_slice(&hi.to_be_bytes());
    bytes[8..].copy_from_slice(&lo.to_be_bytes());
    bytes[6]=(bytes[6]&0x0f)|0x50;
    bytes[8]=(bytes[8]&0x3f)|0x80;
    uuid::Uuid::from_bytes(bytes).hyphenated().to_string().to_uppercase()
}

fn clean(value:Option<&str>)->Option<&str>{value.map(str::trim).filter(|s|!s.is_empty())}

fn row(r:&rusqlite::Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({"id":r.get::<_,String>(0)?,"sourceKind":r.get::<_,String>(1)?,
        "sourceId":r.get::<_,String>(2)?,"sourceSubId":r.get::<_,Option<String>>(3)?,
        "targetKind":r.get::<_,String>(4)?,"targetId":r.get::<_,String>(5)?,
        "targetSubId":r.get::<_,Option<String>>(6)?,"relationType":r.get::<_,String>(7)?,
        "createdAt":r.get::<_,f64>(8)?}))
}

fn create(conn:&Connection,p:&Value)->Result<Value>{
    let sk=kind(util::required_str(p,"sourceKind")?)?;
    let tk=kind(util::required_str(p,"targetKind")?)?;
    let si=identifier(util::required_str(p,"sourceId")?);
    let ti=identifier(util::required_str(p,"targetId")?);
    let ss=clean(util::optional_str(p,"sourceSubId"));
    let ts=clean(util::optional_str(p,"targetSubId"));
    let relation=clean(util::optional_str(p,"relationType")).unwrap_or("reference");
    if sk==tk&&si==ti&&ss==ts{return Err(Error::Message("Cannot link an identical entity endpoint to itself".into()));}
    if let Some(existing)=conn.query_row(&format!("SELECT {COLUMNS} FROM entity_cross_links
        WHERE source_kind=?1 AND upper(source_id)=upper(?2) AND source_sub_id IS ?3
        AND target_kind=?4 AND upper(target_id)=upper(?5) AND target_sub_id IS ?6 AND relation_type=?7 LIMIT 1"),
        params![sk,si,ss,tk,ti,ts,relation],row).optional()?{return Ok(existing);}
    let id=util::optional_str(p,"id").map(identifier).unwrap_or_else(util::new_id);
    if let Some(existing)=conn.query_row(&format!("SELECT {COLUMNS} FROM entity_cross_links WHERE upper(id)=upper(?1)"),
        [&id],row).optional()?{return Ok(existing);}
    let now=util::now();
    conn.execute("INSERT INTO entity_cross_links(id,source_kind,source_id,source_sub_id,target_kind,target_id,target_sub_id,relation_type,created_at)
        VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9)",params![id,sk,si,ss,tk,ti,ts,relation,now])?;
    Ok(json!({"id":id,"sourceKind":sk,"sourceId":si,"sourceSubId":ss,"targetKind":tk,
        "targetId":ti,"targetSubId":ts,"relationType":relation,"createdAt":now}))
}

fn list(conn:&Connection,p:&Value)->Result<Value>{
    let endpoint_kind=util::optional_str(p,"entityKind").or_else(||util::optional_str(p,"kind")).map(kind).transpose()?;
    let endpoint_id=util::optional_str(p,"entityId").or_else(||util::optional_str(p,"id")).map(identifier);
    let sub=clean(util::optional_str(p,"entitySubId").or_else(||util::optional_str(p,"subId")));
    let source_kind=util::optional_str(p,"sourceKind").map(kind).transpose()?;
    let target_kind=util::optional_str(p,"targetKind").map(kind).transpose()?;
    let source_id=util::optional_str(p,"sourceId").map(identifier);
    let target_id=util::optional_str(p,"targetId").map(identifier);
    let relation=clean(util::optional_str(p,"relationType"));
    let mut statement=conn.prepare_cached(&format!("SELECT {COLUMNS} FROM entity_cross_links
        WHERE (((?1 IS NULL OR source_kind=?1) AND (?2 IS NULL OR upper(source_id)=upper(?2)) AND (?3 IS NULL OR source_sub_id=?3))
            OR ((?1 IS NULL OR target_kind=?1) AND (?2 IS NULL OR upper(target_id)=upper(?2)) AND (?3 IS NULL OR target_sub_id=?3)))
        AND (?4 IS NULL OR source_kind=?4) AND (?5 IS NULL OR upper(source_id)=upper(?5))
        AND (?6 IS NULL OR target_kind=?6) AND (?7 IS NULL OR upper(target_id)=upper(?7))
        AND (?8 IS NULL OR relation_type=?8) AND (?9 IS NULL OR source_sub_id=?9)
        AND (?10 IS NULL OR target_sub_id=?10) ORDER BY created_at DESC,id ASC"))?;
    let rows=statement.query_map(params![endpoint_kind,endpoint_id,sub,source_kind,source_id,target_kind,target_id,relation,
        clean(util::optional_str(p,"sourceSubId")),clean(util::optional_str(p,"targetSubId"))],row)?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    Ok(json!(rows))
}

pub(crate) fn delete_entity(conn:&Connection,entity_kind:&str,id:&str)->Result<()>{
    let normalized = identifier(id);
    conn.execute("DELETE FROM entity_cross_links
        WHERE (source_kind=?1 AND (upper(source_id)=upper(?2) OR upper(source_id)=upper(?3)))
           OR (target_kind=?1 AND (upper(target_id)=upper(?2) OR upper(target_id)=upper(?3)))",
        params![entity_kind,id,normalized])?;
    Ok(())
}

pub(super) fn execute(conn:&Connection,operation:&str,p:&Value)->Result<Value>{
    match operation.rsplit('.').next().unwrap_or(""){
        "list"|"backlinks"=>list(conn,p),
        "get"=>conn.query_row(&format!("SELECT {COLUMNS} FROM entity_cross_links WHERE upper(id)=upper(?1)"),
            [util::required_str(p,"id")?],row).optional()?.ok_or_else(||util::not_found("Cross-link",p["id"].as_str().unwrap_or(""))),
        "create"|"link"|"upsert"=>create(conn,p),
        "delete"=>{
            let id=util::required_str(p,"id")?;
            let deleted=conn.execute("DELETE FROM entity_cross_links WHERE upper(id)=upper(?1)",[id])?;
            Ok(json!({"deleted":deleted>0,"id":id}))
        }
        "unlink"=>{
            let sk=kind(util::required_str(p,"sourceKind")?)?;
            let tk=kind(util::required_str(p,"targetKind")?)?;
            let deleted=conn.execute("DELETE FROM entity_cross_links WHERE source_kind=?1 AND upper(source_id)=upper(?2)
                AND source_sub_id IS ?3 AND target_kind=?4 AND upper(target_id)=upper(?5) AND target_sub_id IS ?6
                AND (?7 IS NULL OR relation_type=?7)",
                params![sk,identifier(util::required_str(p,"sourceId")?),clean(util::optional_str(p,"sourceSubId")),
                    tk,identifier(util::required_str(p,"targetId")?),clean(util::optional_str(p,"targetSubId")),
                    clean(util::optional_str(p,"relationType"))])?;
            Ok(json!({"deleted":deleted}))
        }
        "replaceOutgoing"=>{
            let sk=kind(util::required_str(p,"sourceKind")?)?;
            let si=identifier(util::required_str(p,"sourceId")?);
            let ss=clean(util::optional_str(p,"sourceSubId"));
            let relation=clean(util::optional_str(p,"relationType")).unwrap_or("reference");
            let targets=p["targets"].as_array().ok_or_else(||Error::Message("targets must be an array".into()))?;
            let existing=list(conn,&json!({"sourceKind":sk,"sourceId":si,"relationType":relation}))?;
            let mut kept=std::collections::HashSet::new();
            let mut result=Vec::new();
            for target in targets{
                let mut candidate=json!({"sourceKind":sk,"sourceId":si,"sourceSubId":ss,"relationType":relation,
                    "targetKind":target["kind"],"targetId":target.get("entityId").unwrap_or(&target["id"]),"targetSubId":target["subId"]});
                if candidate["targetKind"].is_null(){candidate["targetKind"]=target["targetKind"].clone();}
                let tk=kind(util::required_str(&candidate,"targetKind")?)?;
                let ti=identifier(util::required_str(&candidate,"targetId")?);
                if tk==sk&&ti==si&&clean(util::optional_str(&candidate,"targetSubId"))==ss{continue;}
                let created=create(conn,&candidate)?;
                if let Some(id)=created["id"].as_str(){if kept.insert(id.to_owned()){result.push(created);}}
            }
            for old in existing.as_array().into_iter().flatten(){
                if clean(old["sourceSubId"].as_str())==ss&&!kept.contains(old["id"].as_str().unwrap_or("")){
                    conn.execute("DELETE FROM entity_cross_links WHERE id=?1",[old["id"].as_str()])?;
                }
            }
            Ok(json!(result))
        }
        _=>Err(Error::Message(format!("Unknown cross-link operation: {operation}")))
    }
}
