use std::collections::{HashMap, HashSet};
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

fn unlink_mindmap_topics(sheet:&mut Value,id:&str)->bool{
    fn visit(topic:&mut Value,id:&str)->bool{
        let mut changed=false;
        let matches=topic.get("extras").and_then(|e|e.get("noteBinding"))
            .and_then(|b|b.get("mapNoteId")).and_then(Value::as_str)
            .is_some_and(|v|v.eq_ignore_ascii_case(id));
        if matches{
            if let Some(extras)=topic.get_mut("extras").and_then(Value::as_object_mut){
                extras.insert("noteBinding".into(),json!({"kind":"none"}));
                changed=true;
            }
        }
        if let Some(children)=topic.get_mut("children").and_then(Value::as_array_mut){
            for child in children{changed|=visit(child,id);}
        }
        changed
    }
    let mut changed=false;
    if let Some(root)=sheet.get_mut("root"){changed|=visit(root,id);}
    if let Some(floating)=sheet.get_mut("floating").and_then(Value::as_array_mut){
        for item in floating{changed|=visit(item,id);}
    }
    changed
}

fn unlink_topology(conn:&Connection,id:&str)->Result<()>{
    let mut statement=conn.prepare("SELECT id,nodes_json,mindmap_json,updated_at FROM topology_maps WHERE instr(upper(nodes_json),upper(?1))>0 OR instr(upper(coalesce(mindmap_json,'')),upper(?1))>0")?;
    let rows=statement.query_map([id],|row|Ok((row.get::<_,String>(0)?,super::parse_json(row,1)?,row.get::<_,Option<String>>(2)?,row.get::<_,f64>(3)?)))?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    drop(statement);
    for(map_id,mut nodes,mindmap_raw,updated)in rows{
        let mut changed=false;
        for node in nodes.as_array_mut().into_iter().flatten(){
            if node["noteBinding"]["mapNoteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id)){
                node["noteBinding"]=json!({"kind":"none"});
                changed=true;
            }
        }
        let mut next_mindmap=mindmap_raw;
        if let Some(raw)=next_mindmap.as_ref(){
            if let Ok(mut sheet)=serde_json::from_str::<Value>(raw){
                if unlink_mindmap_topics(&mut sheet,id){
                    next_mindmap=Some(serde_json::to_string(&sheet)?);
                    changed=true;
                }
            }
        }
        if changed{
            conn.execute("UPDATE topology_maps SET nodes_json=?1,mindmap_json=?2,updated_at=?3 WHERE id=?4",
                params![serde_json::to_string(&nodes)?,next_mindmap,util::next_timestamp(updated)?,map_id])?;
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
        "prune" if topology => prune_requested(conn, p),
        "promoteToNote" if topology => promote_to_note(conn, p),
        "restore"=>{
            // Undo retains this row and its files. Missing owners are never fabricated.
            if p.get("document").is_some()||p.get("text").is_some()||p.get("title").is_some(){
                execute(conn,topology,"update",p)
            }else{
                let existing=get(conn,topology,util::required_str(p,"id")?)?;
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
                if topology {
                    unlink_topology(conn,id)?;
                    let mut undo = undo_notes(conn)?;
                    undo.entry(util::required_str(&old, "mapId")?.to_owned()).or_default().insert(id.to_ascii_uppercase());
                    store_undo(conn, &undo)?;
                } else { super::privacy::remove_detached_references(conn,id)?; }
                return Ok(json!({"deleted":false,"id":id,"unlinked":true,"retainedForUndo":true,"note":old}));
            }
            crate::detached_assets::remove_for_owner(conn,id)?;
            if topology {
                unlink_topology(conn,id)?;
                let mut undo = undo_notes(conn)?;
                if !undo.is_empty() {
                    let key = id.to_ascii_uppercase();
                    undo.retain(|_, held| { held.remove(&key); !held.is_empty() });
                    store_undo(conn, &undo)?;
                }
            } else { super::privacy::remove_detached_references(conn,id)?; }
            conn.execute(&format!("DELETE FROM {table} WHERE upper(id)=upper(?1)"),[id])?;
            Ok(json!({"deleted":true,"id":id}))
        }
        _=>Err(Error::Message(format!("Unknown detached note operation: {action}")))
    }
}

fn is_placeholder_detached_title(raw: &str) -> bool {
    matches!(
        raw.trim().to_ascii_lowercase().as_str(),
        "" | "new note" | "node note" | "new node" | "untitled" | "untitled note" | "新节点" | "无标题笔记" | "未命名"
    )
}

fn find_and_rebind_mindmap_topic(
    topic: &mut Value,
    node_id: Option<&str>,
    detached_id: &str,
    new_note_id: &str,
    found_detached: &mut Option<String>,
    found_title: &mut Option<String>,
    rebound: &mut bool,
    apply_rebind: bool,
) {
    let id_matches = node_id.is_none_or(|nid| {
        topic["id"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(nid))
    });
    let binding_is_detached = topic
        .get("extras")
        .and_then(|e| e.get("noteBinding"))
        .and_then(|b| {
            (b["kind"].as_str() == Some("detachedMapNote"))
                .then(|| b["mapNoteId"].as_str())
                .flatten()
        })
        .map(str::to_owned);
    let matches_target = if let Some(ref map_note_id) = binding_is_detached {
        id_matches && (detached_id.is_empty() || map_note_id.eq_ignore_ascii_case(detached_id))
    } else {
        false
    };
    if matches_target {
        if found_detached.is_none() {
            *found_detached = binding_is_detached.clone();
        }
        if found_title.is_none() {
            let label = topic["title"]
                .as_str()
                .or_else(|| topic["label"].as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty());
            if let Some(label) = label {
                *found_title = Some(label.to_owned());
            }
        }
        if apply_rebind {
            if let Some(extras) = topic.get_mut("extras").and_then(Value::as_object_mut) {
                extras.insert(
                    "noteBinding".into(),
                    json!({"kind": "linkedNote", "noteId": new_note_id}),
                );
                *rebound = true;
            }
        }
    }
    if let Some(children) = topic.get_mut("children").and_then(Value::as_array_mut) {
        for child in children {
            find_and_rebind_mindmap_topic(
                child,
                node_id,
                detached_id,
                new_note_id,
                found_detached,
                found_title,
                rebound,
                apply_rebind,
            );
        }
    }
}

fn inspect_or_rebind_map(
    map: &mut Value,
    node_id: Option<&str>,
    detached_id: &str,
    new_note_id: &str,
    apply_rebind: bool,
) -> (Option<String>, Option<String>, bool) {
    let mut found_detached = None;
    let mut found_title = None;
    let mut rebound = false;
    for node in map["nodes"].as_array_mut().into_iter().flatten() {
        let id_matches = node_id.is_none_or(|nid| {
            node["id"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(nid))
        });
        let binding_note = (node["noteBinding"]["kind"].as_str() == Some("detachedMapNote"))
            .then(|| node["noteBinding"]["mapNoteId"].as_str())
            .flatten()
            .map(str::to_owned);
        if let Some(ref map_note_id) = binding_note {
            if id_matches && (detached_id.is_empty() || map_note_id.eq_ignore_ascii_case(detached_id)) {
                if found_detached.is_none() {
                    found_detached = Some(map_note_id.clone());
                }
                if found_title.is_none() {
                    let label = node["title"]
                        .as_str()
                        .or_else(|| node["label"].as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty());
                    if let Some(label) = label {
                        found_title = Some(label.to_owned());
                    }
                }
                if apply_rebind {
                    node["noteBinding"] = json!({"kind": "linkedNote", "noteId": new_note_id});
                    rebound = true;
                }
            }
        }
    }
    if let Some(root) = map["mindmap"].get_mut("root") {
        find_and_rebind_mindmap_topic(
            root,
            node_id,
            detached_id,
            new_note_id,
            &mut found_detached,
            &mut found_title,
            &mut rebound,
            apply_rebind,
        );
    }
    for item in map["mindmap"]
        .get_mut("floating")
        .and_then(Value::as_array_mut)
        .into_iter()
        .flatten()
    {
        find_and_rebind_mindmap_topic(
            item,
            node_id,
            detached_id,
            new_note_id,
            &mut found_detached,
            &mut found_title,
            &mut rebound,
            apply_rebind,
        );
    }
    (found_detached, found_title, rebound)
}

/// Atomically promote a topology/mindmap detached note into a formal Note inside the
/// active SQLite transaction + FileTransaction:
/// 1. Validate map, node binding, and detached note record.
/// 2. Create formal note preserving full `document_json` and real non-empty node/detached title.
/// 3. Migrate all `detached_attachments` into formal `attachments` table (preserving `attachment_id`
///    when unshared, remapping cleanly if shared by another map) with disk files copied atomically.
/// 4. Rebind matching node/topic(s) to `linkedNote` and prune unreferenced detached note/assets.
/// 5. Return `{ "note": ..., "map": ... }`.
fn promote_to_note(conn: &Connection, p: &Value) -> Result<Value> {
    let map_id = util::required_str(p, "mapId")?;
    let node_id = util::optional_str(p, "nodeId");
    let explicit_detached_id = util::optional_str(p, "detachedId");
    if node_id.is_none() && explicit_detached_id.is_none() {
        return Err(Error::Message("promoteToNote requires nodeId or detachedId".into()));
    }

    let mut map = super::topology::get(conn, map_id)?;
    if p.get("expectedUpdatedAt").is_some() {
        util::check_expected(p, "topology", map_id, map["updatedAt"].as_f64().unwrap_or(0.0))?;
    }

    let (bound_detached, node_title, _) = inspect_or_rebind_map(
        &mut map,
        node_id,
        explicit_detached_id.unwrap_or(""),
        "",
        false,
    );
    let resolved_detached_id = match (explicit_detached_id, bound_detached) {
        (Some(req), Some(bound)) => {
            if !req.eq_ignore_ascii_case(&bound) {
                return Err(Error::Message("nodeId does not match detachedId binding".into()));
            }
            bound
        }
        (Some(req), None) => {
            if node_id.is_some() {
                return Err(Error::Message("Specified node is not bound to that detached note".into()));
            }
            req.to_owned()
        }
        (None, Some(bound)) => bound,
        (None, None) => {
            return Err(Error::Message("Target node is not bound to a detached note".into()));
        }
    };

    let detached = get(conn, true, &resolved_detached_id)?;
    let detached_id = util::required_str(&detached, "id")?.to_owned();
    let detached_owner_map = util::required_str(&detached, "mapId")?;
    if !detached_owner_map.eq_ignore_ascii_case(map_id) {
        // Allow promotion if this map actually references the detached note.
        let (check_bound, _, _) = inspect_or_rebind_map(&mut map, node_id, &detached_id, "", false);
        if check_bound.is_none() {
            return Err(Error::Message("Detached note does not belong to the specified map".into()));
        }
    }

    // Prepare document and preserve real non-empty node label over stale placeholder titles.
    let mut doc = if let Some(override_doc) = p.get("document").filter(|v| v.is_object()) {
        document::validate(override_doc)?;
        override_doc.clone()
    } else {
        detached["document"].clone()
    };
    document::validate(&doc)?;

    let explicit_title = util::optional_str(p, "title").map(str::trim).filter(|s| !s.is_empty());
    let detached_title = detached["title"].as_str().map(str::trim).filter(|s| !s.is_empty());
    let chosen_title = explicit_title
        .or_else(|| node_title.as_deref().filter(|t| !is_placeholder_detached_title(t)))
        .or_else(|| detached_title.filter(|t| !is_placeholder_detached_title(t)))
        .or(node_title.as_deref())
        .or(detached_title)
        .unwrap_or("Untitled Note")
        .to_owned();

    let current_doc_title = document::analyze(&doc)?["title"]
        .as_str()
        .unwrap_or("")
        .trim()
        .to_owned();
    if current_doc_title != chosen_title {
        document::set_title(&mut doc, &chosen_title)?;
    }

    // Determine whether any other map (or another unbound node in this map when nodeId is scoped)
    // still references this detached note.
    let detached_upper = detached_id.to_ascii_uppercase();
    let other_map_owners = map_owners(conn, Some(map_id), &HashSet::from([detached_upper.clone()]))?;
    let note_id = util::new_id();

    // Rebind the target node/topic(s) in our in-memory map snapshot so we can check whether
    // this map still has any other node referencing the same detached note.
    let (_, _, rebound) = inspect_or_rebind_map(&mut map, node_id, &detached_id, &note_id, true);
    let still_in_this_map = super::topology::detached_ids(&map["nodes"], &map["mindmap"]).contains(&detached_upper);
    let shared_elsewhere = !other_map_owners.is_empty() || still_in_this_map;

    // 1. Create the formal Note record first (satisfies attachments FK).
    let mut create_payload = json!({
        "id": note_id,
        "document": doc,
    });
    if let Some(folder_id) = util::optional_str(p, "folderId") {
        create_payload["folderId"] = json!(folder_id);
    }
    let created = crate::notes::execute(conn, "note.create", &create_payload)?;
    let formal_note_id = util::required_str(&created, "id")?.to_owned();

    // 2. Migrate all detached_attachments for this detached note into formal `attachments`.
    let detached_records = crate::detached_assets::records_for_note(conn, &detached_id)?;
    let mut remapped_ids = HashMap::new();
    for rec in &detached_records {
        let old_att_id = util::required_str(rec, "id")?.to_owned();
        let old_rel = util::required_str(rec, "relativePath")?;
        let filename = crate::asset_files::sanitize_filename(util::required_str(rec, "filename")?);
        let target_att_id = if shared_elsewhere {
            let fresh = util::new_id();
            remapped_ids.insert(old_att_id.clone(), fresh.clone());
            fresh
        } else {
            // Unshared: delete metadata entry first so ID can be preserved verbatim in `attachments`.
            crate::detached_assets::delete_record(conn, &old_att_id)?;
            crate::asset_files::defer_delete(crate::asset_files::resolved(conn, old_rel)?)?;
            old_att_id.clone()
        };
        let new_rel = format!("Attachments/{formal_note_id}/{target_att_id}-{filename}");
        let source_path = crate::asset_files::resolved(conn, old_rel)?;
        if source_path.is_file() {
            crate::asset_files::copy_new(conn, &source_path, &new_rel)?;
        }
        let mut migrated = rec.clone();
        migrated["id"] = json!(target_att_id);
        migrated["noteId"] = json!(formal_note_id);
        migrated["filename"] = json!(filename);
        migrated["relativePath"] = json!(new_rel);
        crate::assets::insert_record(conn, &migrated)?;
    }

    if !remapped_ids.is_empty() {
        crate::asset_files::remap_ids(&mut doc, &remapped_ids);
        crate::notes::write_content(conn, &formal_note_id, &doc, false)?;
    } else if !detached_records.is_empty() {
        // Refresh note has_attachments / thumbnail_attachment_id now that attachments rows exist.
        crate::notes::write_content(conn, &formal_note_id, &doc, false)?;
    }

    // 3. Persist updated map bindings (if any node/topic in this map was rebound).
    let saved_map = if rebound {
        let now = util::next_timestamp(map["updatedAt"].as_f64().unwrap_or(0.0))?;
        let nodes_json = serde_json::to_string(&map["nodes"])?;
        let mindmap_json = if map["mindmap"].is_null() {
            None
        } else {
            Some(serde_json::to_string(&map["mindmap"])?)
        };
        conn.execute(
            "UPDATE topology_maps SET nodes_json=?1, mindmap_json=?2, updated_at=?3 WHERE id=?4",
            params![nodes_json, mindmap_json, now, map_id],
        )?;
        super::topology::get(conn, map_id)?
    } else {
        super::topology::get(conn, map_id)?
    };

    // 4. Clean up undo tracker and orphan detached note row (or transfer ownership if shared).
    let mut undo = undo_notes(conn)?;
    if let Some(held) = undo.get_mut(map_id) {
        if held.remove(&detached_upper) {
            undo.retain(|_, set| !set.is_empty());
            store_undo(conn, &undo)?;
        }
    }
    if !shared_elsewhere {
        conn.execute("DELETE FROM topology_detached_notes WHERE upper(id)=upper(?1)", [&detached_id])?;
    } else if let Some(next_owner) = other_map_owners.get(&detached_upper) {
        if !still_in_this_map && detached_owner_map.eq_ignore_ascii_case(map_id) {
            conn.execute(
                "UPDATE topology_detached_notes SET map_id=?1, updated_at=?2 WHERE id=?3",
                params![next_owner, util::next_timestamp(detached["updatedAt"].as_f64().unwrap_or(0.0))?, detached_id],
            )?;
        }
    }

    let final_note = crate::notes::get(conn, &formal_note_id)?;
    Ok(json!({
        "note": final_note,
        "map": saved_map
    }))
}

// One scan for the entire change set. A malformed stored sheet aborts deletion.
fn map_owners(conn: &Connection, except: Option<&str>, ids: &HashSet<String>)
    -> Result<HashMap<String, String>>
{
    let mut owners = HashMap::new();
    let mut statement = conn.prepare(
        "SELECT id,nodes_json,coalesce(nullif(mindmap_json,''),'null') FROM topology_maps
         WHERE id IS NOT ?1 ORDER BY id")?;
    let mut rows = statement.query([except])?;
    while let Some(row) = rows.next()? {
        let nodes = super::parse_json(row, 1)?;
        let sheet = super::parse_json(row, 2)?;
        for key in super::topology::detached_ids(&nodes, &sheet).intersection(ids) {
            owners.entry(key.clone()).or_insert(row.get(0)?);
        }
        if owners.len() == ids.len() { break; }
    }
    Ok(owners)
}

// Remember only actually unlinked notes. Newly created, not-yet-bound drafts
// must not be swept by an unrelated autosave. Metadata shares the write transaction.
type UndoNotes = HashMap<String, HashSet<String>>;
const UNDO_KEY: &str = "topology.undoDetachedIds";

fn undo_notes(conn: &Connection) -> Result<UndoNotes> {
    match crate::settings::metadata(conn, UNDO_KEY)? {
        Some(bytes) => Ok(serde_json::from_slice(&bytes)?),
        None => Ok(HashMap::new()),
    }
}

fn store_undo(conn: &Connection, undo: &UndoNotes) -> Result<()> {
    let bytes = (!undo.is_empty()).then(|| serde_json::to_vec(undo)).transpose()?;
    crate::settings::set_metadata(conn, UNDO_KEY, bytes.as_deref())
}

fn id_set(value: &Value) -> Result<HashSet<String>> {
    let ids: Vec<String> = serde_json::from_value(value.clone())?;
    Ok(ids.into_iter().map(|s| s.to_ascii_uppercase()).collect())
}

pub(super) fn prune_map_notes(conn: &Connection, map: &str, mut ids: HashSet<String>,
    live: &HashSet<String>, retain: Option<&Value>) -> Result<Vec<String>>
{
    let mut undo = undo_notes(conn)?;
    let previous = undo.remove(map).unwrap_or_default();
    ids.extend(previous.iter().cloned());
    ids.retain(|id| !live.contains(id));
    let held: HashSet<_> = match retain {
        Some(list) => ids.intersection(&id_set(list)?).cloned().collect(),
        None => HashSet::new(),
    };
    let changed = previous != held;
    if !held.is_empty() {
        ids.retain(|id| !held.contains(id));
        undo.insert(map.to_owned(), held);
    }
    if changed { store_undo(conn, &undo)?; }
    // All remaining candidates are absent from this map, or the map is being deleted.
    collect_unreferenced(conn, Some(map), ids, &undo)
}

fn prune_requested(conn: &Connection, p: &Value) -> Result<Value> {
    let mut undo = undo_notes(conn)?;
    let map = util::optional_str(p, "mapId");
    let ids = if let Some(map) = map {
        let mut allowed = undo.get(map).cloned().unwrap_or_default();
        let mut owned = conn.prepare("SELECT upper(id) FROM topology_detached_notes WHERE map_id=?1")?;
        for row in owned.query_map([map], |r| r.get::<_, String>(0))? { allowed.insert(row?); }
        if let Some(list) = p.get("ids") {
            let requested = id_set(list)?;
            allowed.retain(|id| requested.contains(id));
        }
        allowed
    } else {
        id_set(p.get("ids").ok_or_else(|| Error::Message("prune requires mapId or ids".into()))?)?
    };
    for (owner, pending) in &mut undo {
        if map.is_none() || map == Some(owner.as_str()) { pending.retain(|id| !ids.contains(id)); }
    }
    undo.retain(|_, set| !set.is_empty());
    store_undo(conn, &undo)?;
    let pruned = collect_unreferenced(conn, None, ids, &undo)?;
    Ok(json!({"prunedDetachedNoteIds":pruned}))
}

fn collect_unreferenced(conn: &Connection, except: Option<&str>, ids: HashSet<String>, undo: &UndoNotes)
    -> Result<Vec<String>>
{
    let mut pruned = Vec::new();
    if ids.is_empty() { return Ok(pruned); }
    let mut owners = map_owners(conn, except, &ids)?;
    for (map, pending) in undo {
        for id in pending.intersection(&ids) {
            owners.entry(id.clone()).or_insert_with(|| map.clone());
        }
    }
    for key in ids {
        let Some((id, owner, updated)) = conn.query_row(
            "SELECT id,map_id,updated_at FROM topology_detached_notes WHERE upper(id)=?1", [&key],
            |r| Ok((r.get::<_,String>(0)?, r.get::<_,String>(1)?, r.get::<_,f64>(2)?))
        ).optional()? else { continue; };
        if let Some(next) = owners.get(&key) {
            if Some(owner.as_str()) == except {
                conn.execute("UPDATE topology_detached_notes SET map_id=?1,updated_at=?2 WHERE id=?3",
                    params![next,util::next_timestamp(updated)?,id])?;
            }
        } else {
            crate::detached_assets::remove_for_owner(conn, &id)?;
            conn.execute("DELETE FROM topology_detached_notes WHERE id=?1", [&id])?;
            pruned.push(id);
        }
    }
    pruned.sort();
    Ok(pruned)
}

pub(super) fn prune_canvas_notes(
    conn: &Connection,
    diagram_id: &str,
    mut candidates: HashSet<String>,
    live: &HashSet<String>,
    include_all_owned: bool,
    retain: Option<&Value>,
) -> Result<Vec<String>> {
    if include_all_owned {
        let mut owned = conn.prepare("SELECT upper(id) FROM drawio_detached_notes WHERE diagram_id=?1")?;
        for row in owned.query_map([diagram_id], |r| r.get::<_, String>(0))? {
            candidates.insert(row?);
        }
    }
    candidates.retain(|id| !live.contains(id));
    if let Some(list) = retain {
        let held = id_set(list)?;
        candidates.retain(|id| !held.contains(id));
    }
    if candidates.is_empty() {
        return Ok(Vec::new());
    }
    // Filter candidates to rows that actually exist in `drawio_detached_notes`,
    // skipping regular `notes` IDs without scanning other diagrams.
    let mut detached_rows = Vec::new();
    let mut lookup = conn.prepare_cached(
        "SELECT id, diagram_id, updated_at FROM drawio_detached_notes WHERE upper(id)=?1",
    )?;
    for key in &candidates {
        if let Some(row) = lookup
            .query_row([key], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, f64>(2)?,
                ))
            })
            .optional()?
        {
            detached_rows.push((key.clone(), row.0, row.1, row.2));
        }
    }
    drop(lookup);
    if detached_rows.is_empty() {
        return Ok(Vec::new());
    }
    let target_keys: HashSet<String> = detached_rows.iter().map(|(key, _, _, _)| key.clone()).collect();
    let mut other_owners: HashMap<String, String> = HashMap::new();
    let mut others = conn.prepare(
        "SELECT id, xml_content FROM drawio_diagrams
         WHERE id <> ?1 AND coalesce(pad_kind,'drawio') <> 'code'
         ORDER BY id",
    )?;
    let other_diagrams = others
        .query_map([diagram_id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(others);
    for (other_id, xml) in other_diagrams {
        let Ok(inspected) = super::canvas_bindings::inspect(&xml) else {
            continue;
        };
        for binding in inspected["bindings"].as_array().into_iter().flatten() {
            if let Some(note_id) = binding["noteId"].as_str() {
                let key = note_id.to_ascii_uppercase();
                if target_keys.contains(&key) {
                    other_owners.entry(key).or_insert_with(|| other_id.clone());
                }
            }
        }
        if other_owners.len() == target_keys.len() {
            break;
        }
    }
    let mut pruned = Vec::new();
    for (key, id, owner, updated) in detached_rows {
        if let Some(next_owner) = other_owners.get(&key) {
            if owner.eq_ignore_ascii_case(diagram_id) {
                conn.execute(
                    "UPDATE drawio_detached_notes SET diagram_id=?1, updated_at=?2 WHERE id=?3",
                    params![next_owner, util::next_timestamp(updated)?, id],
                )?;
            }
        } else {
            crate::detached_assets::remove_for_owner(conn, &id)?;
            conn.execute("DELETE FROM drawio_detached_notes WHERE id=?1", [&id])?;
            pruned.push(id);
        }
    }
    pruned.sort();
    Ok(pruned)
}

fn referenced(conn:&Connection,topology:bool,id:&str)->Result<bool>{
    if topology {
        let key = id.to_ascii_uppercase();
        if undo_notes(conn)?.values().any(|held| held.contains(&key)) { return Ok(true); }
        return Ok(!map_owners(conn, None, &HashSet::from([key]))?.is_empty());
    }
    let mut statement=conn.prepare(
        "SELECT xml_content FROM drawio_diagrams
         WHERE coalesce(pad_kind,'drawio')<>'code'
           AND (
             instr(upper(xml_content),upper(?1))>0
             OR id IN (SELECT diagram_id FROM drawio_node_bindings WHERE upper(note_id)=upper(?1))
             OR (length(xml_content) - length(replace(xml_content, '<diagram', ''))) / 8
              > (length(xml_content) - length(replace(xml_content, '<mxGraphModel', ''))) / 13
           )",
    )?;
    let rows=statement.query_map([id],|row|row.get::<_,String>(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
    for raw in rows{
        let Ok(inspected)=super::canvas_bindings::inspect(&raw) else { continue; };
        if inspected["bindings"].as_array().into_iter().flatten().any(|binding|binding["noteId"].as_str().is_some_and(|value|value.eq_ignore_ascii_case(id))){
            return Ok(true);
        }
    }
    Ok(false)
}
