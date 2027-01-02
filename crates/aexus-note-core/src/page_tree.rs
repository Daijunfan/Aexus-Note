//! A shared Notes/Notion hierarchy, preserving placement and trash ownership.
mod duplicate;
mod retention;
mod trash;

pub(crate) use retention::expire_notes;
use retention::purge_old_notes;

use crate::workspace::{array, boolean, required, string};
use crate::{Error, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
enum Kind { Note, Page }
impl Kind {
    fn parse(raw:&str)->Result<Self>{
        match raw{"notes"|"note"=>Ok(Self::Note),"notion"|"page"|"pages"=>Ok(Self::Page),
            _=>Err(Error::Message(format!("Unknown page kind: {raw}")))}
    }
    fn name(self)->&'static str{match self{Self::Note=>"notes",Self::Page=>"notion"}}
    fn table(self)->&'static str{match self{Self::Note=>"notes",Self::Page=>"block_pages"}}
}

#[derive(Clone, Debug, Eq, PartialEq, Hash)]
struct Reference { kind:Kind, id:String }
impl Reference {
    fn from_value(value:&Value)->Result<Self>{
        Ok(Self{kind:Kind::parse(string(value,"kind").unwrap_or("notes"))?,id:required(value,"id")?.to_owned()})
    }
    fn value(&self)->Value{json!({"kind":self.kind.name(),"id":self.id})}
}

#[derive(Clone)]
struct Record {
    reference:Reference,
    parent:Option<Reference>,
    folder:Option<String>,
    title:String,
    icon:String,
    deleted:bool,
    visible:bool,
    locked:bool,
    favorite:bool,
    order:i64,
    created:f64,
    updated:f64,
    trash_root:Option<String>,
    snippet:String,
}

pub(crate) fn execute(conn:&Connection,operation:&str,payload:&Value)->Result<Value>{
    if payload.get("expectedUpdatedAt").is_some(){
        if operation=="tree.create"||operation=="trash.empty"||(operation=="note.purge"&&payload.get("id").is_none()&&payload.get("ref").is_none()){
            return Err(Error::Message("This operation requires per-entity expectedUpdatedAts rather than a singular token".into()));
        }
        if !matches!(operation,"tree.list"|"trash.list"|"tree.reorder"){
            let reference=reference(payload)?;
            crate::workspace::input::check(conn,payload,if reference.kind==Kind::Note{"note"}else{"page"},&reference.id)?;
        }
    }
    match operation{
        "tree.list"=>Ok(Value::Array(list(conn,payload)?)),
        "trash.list"=>{
            let mut options=payload.clone();options["includeDeleted"]=json!(true);options["deletedOnly"]=json!(true);
            Ok(Value::Array(list(conn,&options)?))
        },
        "tree.create"=>create(conn,payload),
        "tree.insertSubpageLink" => {
            let child = Reference {
                kind: Kind::parse(required(payload, "childKind")?)?,
                id: required(payload, "childId")?.to_owned(),
            };
            let inserted = insert_subpage_links(conn, required(payload, "parentNoteId")?, Some(&child))?;
            Ok(json!({"inserted":inserted}))
        }
        "tree.move"|"note.move"=>move_node(conn,payload),
        "tree.reorder"=>reorder(conn,payload),
        "tree.delete"|"note.delete"=>{
            let reference=reference(payload)?;
            lifecycle(conn,&reference,true)?;
            Ok(json!({"deleted":true,"id":reference.id,"kind":reference.kind.name()}))
        }
        "tree.restore"|"note.restore"|"trash.restore"=>{
            let reference=reference(payload)?;
            lifecycle(conn,&reference,false)?;
            entity(conn,&reference)
        }
        "tree.duplicate"|"note.duplicate"=>duplicate::duplicate(conn,&reference(payload)?),
        "note.purge" if payload.get("id").is_none()&&payload.get("ref").is_none()=>purge_old_notes(conn,payload),
        "note.purge"|"tree.purge"|"trash.purge"=>purge(conn,&reference(payload)?),
        "trash.empty"=>trash::empty(conn,payload),
        _=>Err(Error::Message(format!("Unsupported tree operation: {operation}"))),
    }
}

fn reference(payload:&Value)->Result<Reference>{
    Reference::from_value(payload.get("ref").unwrap_or(payload))
}

fn records(conn:&Connection)->Result<Vec<Record>>{
    query_records(conn, "", None, false)
}

#[derive(Clone, Copy)]
enum DeletedFilter { ActiveOnly, DeletedOnly, All }

fn query_records(
    conn: &Connection,
    predicate: &'static str,
    id: Option<&str>,
    include_snippet: bool,
) -> Result<Vec<Record>> {
    // Both halves use the same indexed parent/ID predicate and binding.
    let snippet_col = if include_snippet { "snippet" } else { "''" };
    let sql=format!("SELECT 'notes',id,parent_note_id,parent_page_id,folder_id,title,'note.text',is_deleted,1,is_locked,is_pinned,sort_order,created_at,updated_at,page_trash_root_id,{snippet_col}
        FROM notes {predicate} UNION ALL
        SELECT 'notion',id,parent_note_id,parent_page_id,folder_id,title,icon,is_deleted,
        (is_template=0 AND IFNULL(CASE WHEN json_valid(properties_json) THEN json_extract(properties_json,'$._syncedSource') END,'')!='true'),
        0,is_favorite,sort_order,created_at,updated_at,page_trash_root_id,'' FROM block_pages {predicate}
        ORDER BY 12,13,2,1");
    let mut statement=conn.prepare_cached(&sql)?;
    let rows=statement.query_map(rusqlite::params_from_iter(id),|row|{
        let kind=if row.get::<_,String>(0)?=="notes"{Kind::Note}else{Kind::Page};
        let note:Option<String>=row.get(2)?;let page:Option<String>=row.get(3)?;
        Ok(Record{
            reference:Reference{kind,id:row.get(1)?},
            parent:note.map(|id|Reference{kind:Kind::Note,id}).or_else(||page.map(|id|Reference{kind:Kind::Page,id})),
            folder:row.get(4)?,title:row.get(5)?,icon:row.get(6)?,deleted:row.get(7)?,
            visible:row.get(8)?,locked:row.get(9)?,favorite:row.get(10)?,order:row.get(11)?,
            created:row.get(12)?,updated:row.get(13)?,trash_root:row.get(14)?,snippet:row.get(15)?
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

fn index(records:&[Record])->HashMap<Reference,&Record>{
    records.iter().map(|record|(record.reference.clone(),record)).collect()
}

fn folder_of(record:&Record,by_ref:&HashMap<Reference,&Record>)->Option<String>{
    if record.parent.is_none() { return record.folder.clone(); }
    let mut folder=record.folder.clone();
    let mut current=Some(record);let mut visited=HashSet::new();
    while let Some(record)=current{
        if !visited.insert(record.reference.clone()){break;}
        if record.folder.is_some(){folder=record.folder.clone();}
        current=record.parent.as_ref().and_then(|reference|by_ref.get(reference).copied());
    }
    folder
}

fn visible_parent(record:&Record,by_ref:&HashMap<Reference,&Record>)->Option<Reference>{
    record.parent.as_ref().and_then(|parent|by_ref.get(parent))
        .filter(|parent|parent.visible&&parent.deleted==record.deleted)
        .map(|record|record.reference.clone())
}

fn entry(record:&Record,by_ref:&HashMap<Reference,&Record>,fallback:&str,sidebar:bool)->Value{
    let parent=visible_parent(record,by_ref);
    let mut item = json!({
        "id":record.reference.id,"kind":record.reference.kind.name(),
        "parent":parent.as_ref().map(Reference::value),
        "folderId":folder_of(record,by_ref).unwrap_or_else(||fallback.to_owned()),
        "title":record.title,"icon":record.icon,"isDeleted":record.deleted,"isLocked":record.locked,
        "sortOrder":record.order,"updatedAt":record.updated
    });
    if !sidebar {
        item["ref"] = record.reference.value();
        item["reference"] = record.reference.value();
        item["originalParent"] = if record.deleted { record.parent.as_ref().map_or(Value::Null, Reference::value) } else { Value::Null };
        item["parentNoteId"] = json!(record.parent.as_ref().filter(|p|p.kind==Kind::Note).map(|p|&p.id));
        item["parentPageId"] = json!(record.parent.as_ref().filter(|p|p.kind==Kind::Page).map(|p|&p.id));
        item["isPinned"] = json!(record.favorite);
        item["isFavorite"] = json!(record.favorite);
        item["createdAt"] = json!(record.created);
        item["pageTrashRootId"] = json!(record.trash_root);
        item["snippet"] = json!(record.snippet);
    }
    item
}

fn direct_records(
    conn: &Connection,
    parent: &Reference,
    deleted: DeletedFilter,
    include_snippet: bool,
) -> Result<Vec<Record>> {
    let predicate = match (parent.kind, deleted) {
        (Kind::Note, DeletedFilter::ActiveOnly) => "WHERE parent_note_id=?1 AND is_deleted=0",
        (Kind::Note, DeletedFilter::DeletedOnly) => "WHERE parent_note_id=?1 AND is_deleted=1",
        (Kind::Note, DeletedFilter::All) => "WHERE parent_note_id=?1",
        (Kind::Page, DeletedFilter::ActiveOnly) => "WHERE parent_page_id=?1 AND parent_note_id IS NULL AND is_deleted=0",
        (Kind::Page, DeletedFilter::DeletedOnly) => "WHERE parent_page_id=?1 AND parent_note_id IS NULL AND is_deleted=1",
        (Kind::Page, DeletedFilter::All) => "WHERE parent_page_id=?1 AND parent_note_id IS NULL",
    };
    query_records(conn, predicate, Some(&parent.id), include_snippet)
}

// Only the parent and its ancestor chain are needed to reproduce visible_parent
// and inherited folders. Ancestors are indexed but never emitted as extra rows.
fn ancestors(conn: &Connection, parent: &Reference) -> Result<Vec<Record>> {
    let mut chain = Vec::new();
    let mut seen = HashSet::new();
    let mut next = Some(parent.clone());
    while let Some(reference) = next {
        if !seen.insert(reference.clone()) { break; }
        let rows = query_records(conn, "WHERE id=?1", Some(&reference.id), false)?;
        let Some(record) = rows.into_iter().find(|r| r.reference == reference) else { break; };
        next = record.parent.clone();
        chain.push(record);
    }
    Ok(chain)
}

pub(crate) fn list(conn:&Connection,options:&Value)->Result<Vec<Value>>{
    let parent = options.get("directParent").map(Reference::from_value).transpose()?;
    let kind=string(options,"kind").map(Kind::parse).transpose()?;
    let sidebar = string(options, "projection") == Some("sidebar");
    let deleted_filter = if boolean(options, "deletedOnly", false) {
        DeletedFilter::DeletedOnly
    } else if boolean(options, "includeDeleted", false) {
        DeletedFilter::All
    } else {
        DeletedFilter::ActiveOnly
    };
    let mut records = match &parent {
        Some(reference) => direct_records(conn, reference, deleted_filter, !sidebar)?,
        None => {
            let predicate = match deleted_filter {
                DeletedFilter::ActiveOnly => "WHERE is_deleted=0",
                DeletedFilter::DeletedOnly => "WHERE is_deleted=1",
                DeletedFilter::All => "",
            };
            query_records(conn, predicate, None, !sidebar)?
        }
    };
    let count = records.len();
    if let Some(reference) = &parent {
        if count == 0 { return Ok(Vec::new()); }
        records.extend(ancestors(conn,reference)?);
    }
    let by_ref = if records.iter().any(|r| r.parent.is_some()) { index(&records) } else { HashMap::new() };
    let expected_parent=parent.as_ref().map(Reference::value);
    let fallback=crate::notes::default_folder_if_exists(conn)?.unwrap_or_default();
    let mut result=Vec::new();
    for record in &records[..count]{
        if parent.as_ref().is_some_and(|p| record.parent.as_ref()!=Some(p)){continue;}
        if !record.visible||kind.is_some_and(|kind|record.reference.kind!=kind){continue;}
        let item=entry(record,&by_ref,&fallback,sidebar);
        if expected_parent.as_ref().is_some_and(|p| &item["parent"]!=p){continue;}
        if let Some(folder)=string(options,"folderId"){
            if string(&item,"folderId")!=Some(folder){continue;}
        }
        result.push(item);
    }
    Ok(result)
}

fn entity(conn:&Connection,reference:&Reference)->Result<Value>{
    match reference.kind{Kind::Note=>crate::notes::get(conn,&reference.id),Kind::Page=>crate::pages::get(conn,&reference.id)}
}

fn create(conn:&Connection,payload:&Value)->Result<Value>{
    let kind=Kind::parse(string(payload,"kind").unwrap_or("notes"))?;
    let mut input=payload.clone();
    if let Some(object)=input.as_object_mut(){
        for key in ["parent","parentNoteId","parentPageId"]{object.remove(key);}
    }
    let saved=match kind{
        Kind::Note=>crate::notes::execute(conn,"note.create",&input)?,
        Kind::Page=>{
            // PageTreeRepository passes an empty title for a blank child.
            // Standalone pages.create keeps BlockPageRepository's default.
            if input.get("title").is_none() { input["title"] = json!(""); }
            crate::pages::create(conn,&input)?
        }
    };
    let id=required(&saved,"id")?.to_owned();
    let mut location=payload.clone();location["id"]=json!(id);location["kind"]=json!(kind.name());
    move_node(conn,&location)?;
    let child = Reference { kind, id };
    if payload["insertSubpageLink"] != false {
        if let Some(Reference { kind: Kind::Note, id }) = destination(payload)? {
            insert_subpage_links(conn, &id, Some(&child))?;
        }
    }
    entity(conn, &child)
}

// Backfill each parent in a single document write, preserving sibling order.
pub(crate) fn migrate_subpage_links(conn: &Connection) -> Result<()> {
    let mut statement = conn.prepare(
        "SELECT id FROM notes WHERE is_deleted=0 AND is_locked=0 AND id IN (
            SELECT parent_note_id FROM notes WHERE parent_note_id IS NOT NULL AND is_deleted=0
            UNION SELECT parent_note_id FROM block_pages WHERE parent_note_id IS NOT NULL AND is_deleted=0
        )"
    )?;
    let parents = statement.query_map([], |row| row.get::<_,String>(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
    for id in parents { insert_subpage_links(conn, &id, None)?; }
    Ok(())
}

// Borrow plain titles at insertion and leave unchanged runs untouched during repair.
fn formatted_subpage_title(raw: &str) -> Option<String> {
    if !raw.contains(['\\', '_', '^', '$']) { return None; }
    let formatted = crate::format_formula_display(raw);
    (!formatted.is_empty() && formatted != raw).then_some(formatted)
}

pub(crate) fn subpage_display_title(kind: &str, raw_title: &str, locked: bool) -> String {
    let title = if locked {
        "Locked Note"
    } else if raw_title.trim().is_empty() {
        if kind == "notes" { "New Note" } else { "Untitled Page" }
    } else {
        raw_title
    };
    formatted_subpage_title(title).unwrap_or_else(|| title.to_owned())
}

pub(crate) fn sync_subpage_link_title(
    conn: &Connection,
    child_kind: &str,
    child_id: &str,
    parent_note_id: Option<&str>,
    raw_title: &str,
    locked: bool,
) -> Result<bool> {
    let Some(parent_id) = parent_note_id.filter(|id| !id.is_empty() && !id.eq_ignore_ascii_case(child_id)) else {
        return Ok(false);
    };
    let kind = Kind::parse(child_kind)?;
    let Ok(mut note) = crate::notes::load(conn, parent_id) else { return Ok(false); };
    if note["isLocked"] == true || note["isDeleted"] == true { return Ok(false); }
    let label = subpage_display_title(kind.name(), raw_title, locked);
    let mut doc = note["document"].take();
    let mut changed = false;
    let runs = doc["segments"].as_array_mut().into_iter().flatten()
        .filter_map(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut()).flatten()
        .filter_map(|p| p.get_mut("runs")?.as_array_mut()).flatten();
    for run in runs {
        if run["subpageKind"].as_str() != Some(kind.name()) { continue; }
        let matched = match kind {
            Kind::Note => run["link"]["note"]["noteId"].as_str()
                .is_some_and(|id| id.eq_ignore_ascii_case(child_id)),
            Kind::Page => run["link"]["url"]["_0"].as_str()
                .and_then(|url| url.strip_prefix("aexus://page/"))
                .is_some_and(|id| id.eq_ignore_ascii_case(child_id)),
        };
        if matched && run["text"].as_str() != Some(label.as_str()) {
            run["text"] = Value::String(label.clone());
            changed = true;
        }
    }
    if changed {
        crate::notes::write_content(conn, parent_id, &doc, false)?;
    }
    Ok(changed)
}

/// Scan all unlocked notes (regardless of `is_deleted` or `parent_note_id`) whose document
/// contains a `subpageKind: "notes"` link to `child_id` and redact the link display text.
pub(crate) fn redact_subpage_links_to_note(conn: &Connection, child_id: &str) -> Result<()> {
    let mut statement = conn.prepare(
        r#"SELECT id FROM notes
           WHERE is_locked=0
             AND document_json IS NOT NULL
             AND instr(CAST(document_json AS TEXT), '"subpageKind"')>0
             AND instr(upper(CAST(document_json AS TEXT)), upper(?1))>0"#,
    )?;
    let ids = statement
        .query_map([child_id], |row| row.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for note_id in ids {
        let Ok(mut note) = crate::notes::load(conn, &note_id) else {
            continue;
        };
        if note["isLocked"] == true {
            continue;
        }
        let mut doc = note["document"].take();
        let mut changed = false;
        let runs = doc["segments"]
            .as_array_mut()
            .into_iter()
            .flatten()
            .filter_map(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut())
            .flatten()
            .filter_map(|p| p.get_mut("runs")?.as_array_mut())
            .flatten();
        for run in runs {
            if run["subpageKind"].as_str() != Some("notes") {
                continue;
            }
            if run["link"]["note"]["noteId"]
                .as_str()
                .is_some_and(|target| target.eq_ignore_ascii_case(child_id))
                && run["text"].as_str() != Some("Locked Note")
            {
                run["text"] = Value::String("Locked Note".to_owned());
                changed = true;
            }
        }
        if changed {
            crate::notes::write_content(conn, &note_id, &doc, true)?;
        }
    }
    Ok(())
}

pub(crate) fn has_note_subpage_link(doc: &Value) -> bool {
    doc["segments"].as_array().into_iter().flatten()
        .filter_map(|s| s.get("richText")?.get("paragraphs")?.as_array()).flatten()
        .filter_map(|p| p.get("runs")?.as_array()).flatten()
        .any(|run| run["subpageKind"].as_str() == Some("notes"))
}

pub(crate) fn redact_locked_subpage_links(conn: &Connection, doc: &mut Value) -> Result<bool> {
    if !has_note_subpage_link(doc) { return Ok(false); }
    let mut locked_cache: HashMap<String, bool> = HashMap::new();
    let mut stmt = conn.prepare_cached("SELECT is_locked FROM notes WHERE UPPER(id)=?1")?;
    let mut changed = false;
    let runs = doc["segments"].as_array_mut().into_iter().flatten()
        .filter_map(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut()).flatten()
        .filter_map(|p| p.get_mut("runs")?.as_array_mut()).flatten();
    for run in runs {
        if run["subpageKind"].as_str() != Some("notes") { continue; }
        let Some(target_id) = run["link"]["note"]["noteId"].as_str() else { continue; };
        let key = target_id.to_ascii_uppercase();
        let locked = if let Some(&cached) = locked_cache.get(&key) {
            cached
        } else {
            let value = match stmt.query_row([&key], |r| r.get::<_, bool>(0)) {
                Ok(flag) => flag,
                Err(rusqlite::Error::QueryReturnedNoRows) => false,
                Err(err) => return Err(err.into()),
            };
            locked_cache.insert(key, value);
            value
        };
        if locked && run["text"].as_str() != Some("Locked Note") {
            run["text"] = Value::String("Locked Note".to_owned());
            changed = true;
        }
    }
    Ok(changed)
}

pub(crate) fn migrate_subpage_link_titles(conn: &Connection) -> Result<()> {
    let mut statement = conn.prepare(
        r#"SELECT id FROM notes WHERE is_locked=0 AND is_deleted=0
           AND instr(CAST(document_json AS TEXT), '"subpageKind"')>0"#,
    )?;
    let ids = statement.query_map([], |row| row.get::<_, String>(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
    for id in ids {
        let mut doc = crate::notes::load(conn, &id)?["document"].take();
        let mut changed = false;
        let runs = doc["segments"].as_array_mut().into_iter().flatten()
            .filter_map(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut()).flatten()
            .filter_map(|p| p.get_mut("runs")?.as_array_mut()).flatten();
        for run in runs {
            if !matches!(run["subpageKind"].as_str(), Some("notes" | "notion")) { continue; }
            if let Some(title) = run["text"].as_str().and_then(formatted_subpage_title) {
                run["text"] = Value::String(title);
                changed = true;
            }
        }
        if changed { crate::notes::write_content(conn, &id, &doc, false)?; }
    }
    Ok(())
}

fn insert_subpage_links(conn: &Connection, parent: &str, only: Option<&Reference>) -> Result<bool> {
    let mut note = crate::notes::load(conn, parent)?;
    if note["isLocked"] == true || note["isDeleted"] == true { return Ok(false); }
    let mut doc = note["document"].take();
    let segments = doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Missing note segments".into()))?;
    let mut linked = HashSet::new();
    for segment in segments.iter() {
        let runs = segment["richText"]["paragraphs"].as_array().into_iter().flatten()
            .flat_map(|p| p["runs"].as_array().into_iter().flatten());
        for run in runs {
            let link = &run["link"];
            if let Some(id) = link["note"]["noteId"].as_str() { linked.insert(id.to_ascii_uppercase()); }
            if let Some(id) = link["url"]["_0"].as_str().and_then(|url| url.strip_prefix("aexus://page/")) {
                linked.insert(id.to_ascii_uppercase());
            }
            if let Some(id) = run["visualLink"]["targetId"].as_str() { linked.insert(id.to_ascii_uppercase()); }
        }
        let visual = if segment["type"] == "visualLink" { segment } else { &segment["visualLink"] };
        if let Some(id) = visual["targetId"].as_str() { linked.insert(id.to_ascii_uppercase()); }
    }
    let parent_ref = Reference { kind: Kind::Note, id: parent.to_owned() };
    let mut pending = Vec::new();
    for child in direct_records(conn, &parent_ref, DeletedFilter::ActiveOnly, false)? {
        let Reference { kind, id } = child.reference;
        if child.deleted || !child.visible || only.is_some_and(|r| r.kind != kind || !r.id.eq_ignore_ascii_case(&id))
            || linked.contains(&id.to_ascii_uppercase()) { continue; }
        let label = subpage_display_title(kind.name(), &child.title, child.locked);
        let mut paragraph = crate::document::paragraph(&label, "body");
        let run = &mut paragraph["runs"][0];
        run["subpageKind"] = json!(kind.name());
        run["link"] = match kind {
            Kind::Note => json!({"note":{"noteId":id}}),
            Kind::Page => json!({"url":{"_0":format!("aexus://page/{id}")}}),
        };
        pending.push(paragraph);
    }
    if pending.is_empty() { return Ok(false); }
    if let Some(paragraphs) = segments.iter_mut().find_map(|s| s.get_mut("richText")?["paragraphs"].as_array_mut()) {
        let index = paragraphs.len().min(1);
        paragraphs.splice(index..index, pending);
    } else {
        segments.insert(0, json!({"richText":{"id":crate::util::new_id(),"paragraphs":pending}}));
    }
    crate::notes::write_content(conn, parent, &doc, false)?;
    Ok(true)
}

fn destination(payload:&Value)->Result<Option<Reference>>{
    if let Some(parent)=payload.get("parent"){
        if parent.is_null(){return Ok(None);}
        return Reference::from_value(parent).map(Some);
    }
    if let Some(id)=string(payload,"parentNoteId"){return Ok(Some(Reference{kind:Kind::Note,id:id.into()}));}
    if let Some(id)=string(payload,"parentPageId"){return Ok(Some(Reference{kind:Kind::Page,id:id.into()}));}
    if let Some(destination)=payload.get("destination"){
        if let Some(parent)=destination.get("page"){return Reference::from_value(parent).map(Some);}
        if destination.get("kind").is_some(){return Reference::from_value(destination).map(Some);}
    }
    Ok(None)
}

fn move_node(conn:&Connection,payload:&Value)->Result<Value>{
    let reference=reference(payload)?;
    let records=records(conn)?;let by_ref=index(&records);
    let source=by_ref.get(&reference).copied().ok_or_else(||Error::Message(format!("Page not found: {}",reference.id)))?;
    if source.deleted{return Err(Error::Message("Restore the page before moving it".into()));}
    let parent=destination(payload)?;
    let fallback=crate::notes::default_folder(conn)?;
    let folder=if let Some(target)=parent.as_ref(){
        if target.kind == Kind::Page && reference.kind == Kind::Note {
            return Err(Error::nesting("A Page cannot contain a Note"));
        }
        let target_record=by_ref.get(target).copied().filter(|r|r.visible&&!r.deleted)
            .ok_or_else(||Error::Message(format!("Parent page not found: {}",target.id)))?;
        let mut cursor=Some(target.clone());let mut visited=HashSet::new();
        let mut under_page=false;
        while let Some(next)=cursor{
            if next==reference{return Err(Error::Message("A page cannot be moved inside itself or one of its descendants".into()));}
            if !visited.insert(next.clone()){return Err(Error::Message("The destination hierarchy contains a cycle".into()));}
            under_page |= next.kind == Kind::Page;
            cursor=by_ref.get(&next).and_then(|r|r.parent.clone());
        }
        if under_page && (reference.kind == Kind::Note ||
            branch(source,&records,false).iter().any(|r|r.reference.kind == Kind::Note)) {
            return Err(Error::nesting("A Page cannot contain a Note, even indirectly"));
        }
        folder_of(target_record,&by_ref).or_else(||source.folder.clone()).unwrap_or(fallback)
    }else{
        string(payload,"folderId").or_else(||payload.get("destination").and_then(|d|string(d,"folderId")))
            .map(str::to_owned).or_else(||folder_of(source,&by_ref)).unwrap_or(fallback)
    };
    let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM folders WHERE id=?1)",[&folder],|r|r.get(0))?;
    if !exists{return Err(Error::Message(format!("Folder not found: {folder}")));}
    let order=payload.get("sortOrder").and_then(Value::as_i64).unwrap_or_else(||{
        records.iter().filter(|r|r.reference!=reference&&r.visible&&!r.deleted&&r.parent==parent&&
            (parent.is_some()||folder_of(r,&by_ref).as_deref()==Some(folder.as_str())))
            .map(|r|r.order).max().unwrap_or(-1)+1
    });
    write_location(conn,&reference,parent.as_ref(),Some(&folder),order)?;
    if source.folder.as_deref()!=Some(&folder) {
        for descendant in branch(source,&records,false){
            if descendant.reference==reference || descendant.folder.as_deref()==Some(&folder){continue;}
            conn.execute(&format!("UPDATE {} SET folder_id=?1,updated_at=MAX(updated_at+0.000001,?3) WHERE id=?2",descendant.reference.kind.table()),
                params![folder,descendant.reference.id,crate::util::now()])?;
        }
    }
    entity(conn,&reference)
}

fn write_location(conn:&Connection,reference:&Reference,parent:Option<&Reference>,folder:Option<&str>,order:i64)->Result<()>{
    if reference.kind == Kind::Note && parent.is_some_and(|r| r.kind == Kind::Page) {
        return Err(Error::nesting("A Page cannot contain a Note"));
    }
    conn.execute(&format!("UPDATE {} SET parent_note_id=?1,parent_page_id=?2,folder_id=COALESCE(?3,folder_id),sort_order=?4,updated_at=MAX(?5,updated_at+0.000001) WHERE id=?6",reference.kind.table()),
        params![parent.filter(|r|r.kind==Kind::Note).map(|r|&r.id),parent.filter(|r|r.kind==Kind::Page).map(|r|&r.id),folder,order,crate::util::now(),reference.id])?;
    Ok(())
}

fn branch<'a>(root:&'a Record,records:&'a [Record],active_only:bool)->Vec<&'a Record>{
    let mut children:HashMap<_,Vec<_>>=HashMap::new();
    for record in records.iter().rev().filter(|record|!active_only||!record.deleted){
        if let Some(parent)=&record.parent{children.entry(parent).or_default().push(record);}
    }
    let mut result=Vec::new();let mut stack=vec![root];let mut visited=HashSet::new();
    while let Some(record)=stack.pop(){
        if !visited.insert(record.reference.clone()){continue;}
        result.push(record);
        if let Some(next)=children.remove(&record.reference){stack.extend(next);}
    }
    result
}

fn lifecycle(conn:&Connection,reference:&Reference,deleted:bool)->Result<()>{
    let records=records(conn)?;let by_ref=index(&records);
    let root=by_ref.get(reference).copied().ok_or_else(||Error::Message(format!("Page not found: {}",reference.id)))?;
    if root.deleted==deleted{return Ok(());}
    if !deleted {
        let parent_deleted = root.parent.as_ref().and_then(|p| by_ref.get(p)).is_some_and(|p| p.deleted);
        // Enforce "Right cannot contain Left" on restore (including legacy trashed rows):
        // a Page ancestor must never contain a Note or a subtree containing a Note.
        let mut under_page = false;
        let mut cursor = root.parent.clone();
        let mut seen = HashSet::new();
        while let Some(ancestor_ref) = cursor {
            if !seen.insert(ancestor_ref.clone()) { break; }
            if ancestor_ref.kind == Kind::Page {
                under_page = true;
                break;
            }
            cursor = by_ref.get(&ancestor_ref).and_then(|r| r.parent.clone());
        }
        let subtree_has_note = root.reference.kind == Kind::Note
            || branch(root, &records, false).iter().any(|r| {
                r.reference.kind == Kind::Note
                    && (!r.deleted || (root.trash_root.is_some() && r.trash_root == root.trash_root))
            });
        if parent_deleted || (under_page && subtree_has_note) {
            let fallback=crate::notes::default_folder(conn)?;
            let folder=folder_of(root,&by_ref).unwrap_or(fallback);
            write_location(conn,reference,None,Some(&folder),root.order)?;
        }
    }
    let mut stack=vec![root];let mut visited=HashSet::new();let now=crate::util::now();
    while let Some(record)=stack.pop(){
        if !visited.insert(record.reference.clone()){continue;}
        let trash_root=if deleted{Some(reference.id.as_str())}else{None};
        set_deleted(conn,record,deleted,trash_root,now)?;
        if deleted||(root.trash_root.is_some()||reference.kind==Kind::Page){
            stack.extend(records.iter().filter(|child|child.parent.as_ref()==Some(&record.reference)&&
                if deleted{!child.deleted}else{child.deleted&&child.trash_root==root.trash_root}));
        }
    }
    Ok(())
}

fn set_deleted(conn:&Connection,record:&Record,deleted:bool,root:Option<&str>,now:f64)->Result<()>{
    match record.reference.kind{
        Kind::Note=>{
            conn.execute("UPDATE notes SET is_deleted=?1,is_pinned=CASE WHEN ?1 THEN 0 ELSE is_pinned END,deleted_at=?2,page_trash_root_id=?3,updated_at=MAX(?4,updated_at+0.000001) WHERE id=?5",
                params![deleted,deleted.then_some(now),root,now,record.reference.id])?;
            crate::notes::refresh_indexes(conn,&record.reference.id)?;
            if !deleted {
                if record.locked {
                    crate::studios::redact_note(conn, &record.reference.id)?;
                    redact_subpage_links_to_note(conn, &record.reference.id)?;
                } else if let Ok(mut restored) = crate::notes::load(conn, &record.reference.id) {
                    let mut doc = restored["document"].take();
                    if redact_locked_subpage_links(conn, &mut doc)? {
                        crate::notes::write_content(conn, &record.reference.id, &doc, false)?;
                    }
                }
            }
        }
        Kind::Page=>{
            conn.execute("UPDATE block_pages SET is_deleted=?1,page_trash_root_id=?2,updated_at=MAX(?3,updated_at+0.000001) WHERE id=?4",
                params![deleted,root,now,record.reference.id])?;
        }
    }
    Ok(())
}

// Drag/drop specifies just two observed positions. Resolve all other siblings
// from the same write transaction so a parallel move cannot be undone here.
fn reorder_adjacent(conn:&Connection,payload:&Value)->Result<Value>{
    let current=records(conn)?;
    let by_ref=index(&current);
    let fallback=crate::notes::default_folder(conn)?;
    let observed=|value:&Value| -> Result<&Record> {
        let reference=Reference::from_value(value)?;
        let changed=||Error::Message("The page position changed. Reload the sidebar and retry.".into());
        let row=by_ref.get(&reference).copied().filter(|row|row.visible&&!row.deleted).ok_or_else(changed)?;
        if row.parent!=destination(value)? || Some(row.order)!=value["sortOrder"].as_i64()
            || string(value,"folderId")!=Some(folder_of(row,&by_ref).as_deref().unwrap_or(&fallback)){
            return Err(changed());
        }
        Ok(row)
    };
    let source=observed(&payload["source"])?;
    let target=observed(&payload["sibling"])?;
    if source.reference==target.reference{return Err(Error::Message("A page cannot be positioned beside itself.".into()));}
    check_versions(conn,payload,std::slice::from_ref(&source.reference))?;
    let after=match string(payload,"position"){
        Some("after")=>true,Some("before")=>false,
        _=>return Err(Error::Message("Expected before or after for page placement.".into())),
    };
    let same_parent=|row:&Record| row.parent==target.parent && (target.parent.is_some() ||
        row.folder.as_ref().unwrap_or(&fallback)==target.folder.as_ref().unwrap_or(&fallback));
    let mut siblings:Vec<_>=current.iter().filter(|row|row.visible&&!row.deleted&&same_parent(row)).collect();
    let mut index=siblings.iter().position(|row|row.reference==target.reference)
        .ok_or_else(||Error::Message("Adjacent page not found.".into()))? + usize::from(after);
    if let Some(previous)=siblings.iter().position(|row|row.reference==source.reference){
        if previous<index{index-=1;}
        if previous==index{return Ok(source.reference.value());}
        siblings.remove(previous);
    }
    siblings.insert(index,source);
    if !same_parent(source){
        move_node(conn,&json!({"ref":source.reference.value(),"parent":target.parent.as_ref().map(Reference::value),
            "folderId":payload["sibling"]["folderId"],"sortOrder":index}))?;
    }else if source.order!=index as i64{
        write_location(conn,&source.reference,source.parent.as_ref(),None,index as i64)?;
    }
    for (order,row) in siblings.into_iter().enumerate(){
        // Shifting an adjacent row changes neither its content nor its parent.
        if order==index || row.order==order as i64 {continue;}
        conn.prepare_cached(&format!("UPDATE {} SET sort_order=?1 WHERE id=?2",row.reference.kind.table()))?
            .execute(params![order as i64,row.reference.id])?;
    }
    Ok(source.reference.value())
}

fn reorder(conn:&Connection,payload:&Value)->Result<Value>{
    if payload.get("sibling").is_some(){return reorder_adjacent(conn,payload);}
    let nodes=if let Some(nodes)=payload.get("nodes").and_then(Value::as_array){nodes.clone()}
        else{array(payload,"ids").into_iter().map(|id|json!({"id":id,"kind":string(payload,"kind").unwrap_or("notes")})).collect()};
    let references=nodes.iter().map(reference).collect::<Result<Vec<_>>>()?;
    check_versions(conn,payload,&references)?;
    let current=records(conn)?;
    let by_ref=index(&current);
    let mut location=payload.clone();
    if let Some(object)=location.as_object_mut(){
        for key in ["nodes","ids","ref","expectedUpdatedAt","expectedUpdatedAts"]{object.remove(key);}
    }
    let explicit=["parent","parentNoteId","parentPageId","folderId","destination"].iter().any(|key|payload.get(*key).is_some());
    let parent=destination(payload)?;
    let folder=string(payload,"folderId").or_else(||payload.get("destination").and_then(|d|string(d,"folderId")));
    let mut result=Vec::new();let mut visited=HashSet::new();
    for node in nodes{
        let reference=reference(&node)?;
        if !visited.insert(reference.clone()){continue;}
        crate::workspace::input::check(conn,&node,if reference.kind==Kind::Note{"note"}else{"page"},&reference.id)?;
        let original=by_ref.get(&reference).ok_or_else(||Error::Message("Reordered page not found".into()))?;
        if original.deleted{return Err(Error::Message("Restore the page before moving it".into()));}
        let same_parent=original.parent==parent && (parent.is_some() || folder.is_none() || folder==original.folder.as_deref());
        if !explicit || same_parent {
            let order=result.len() as i64;
            if original.order!=order {write_location(conn,&reference,original.parent.as_ref(),None,order)?;}
            result.push(entity(conn,&reference)?);
        }else{
            location["id"]=json!(reference.id);location["kind"]=json!(reference.kind.name());
            location["sortOrder"]=json!(result.len());result.push(move_node(conn,&location)?);
        }
    }
    Ok(Value::Array(result))
}

fn check_versions(conn:&Connection,payload:&Value,references:&[Reference])->Result<()>{
    if payload.get("expectedUpdatedAt").is_some(){
        if references.len()!=1{return Err(Error::Message("A multi-page operation uses expectedUpdatedAts keyed by kind:id".into()));}
        let reference=&references[0];
        crate::workspace::input::check(conn,payload,if reference.kind==Kind::Note{"note"}else{"page"},&reference.id)?;
    }
    let Some(tokens)=payload.get("expectedUpdatedAts")else{return Ok(());};
    let tokens=tokens.as_object().ok_or_else(||Error::Message("expectedUpdatedAts must be an object".into()))?;
    let mut aliases=HashMap::new();
    for reference in references{
        for key in [reference.id.clone(),format!("{}:{}",reference.kind.name(),reference.id)]{
            aliases.entry(key).and_modify(|value|*value=None).or_insert(Some(reference));
        }
    }
    for (key,token) in tokens{
        let Some(Some(reference))=aliases.get(key) else{
            return Err(Error::Message(format!("Version key must identify exactly one affected page: {key}")));
        };
        crate::workspace::input::check(conn,&json!({"expectedUpdatedAt":token}),if reference.kind==Kind::Note{"note"}else{"page"},&reference.id)?;
    }
    Ok(())
}

fn collect_synced_source_ids(blocks: &[Value], out: &mut HashSet<String>) {
    crate::pages::blocks::visit(blocks, &mut |block| {
        if block["type"].as_str() == Some("syncedBlock") {
            if let Some(sid) = block["syncedSourceId"]
                .as_str()
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                out.insert(sid.to_owned());
            }
        }
    });
}

/// Capture file addresses while their owner still exists. The transaction
/// retires only unreferenced paths after the database commit.
fn prepare_purge(conn: &Connection, reference: &Reference) -> Result<(Vec<String>, HashSet<String>)> {
    let mut paths = Vec::new();
    let mut synced_sources = HashSet::new();
    if reference.kind == Kind::Note {
        let mut attachments = conn.prepare(
            "SELECT relative_path FROM attachments WHERE note_id=?1 ORDER BY id",
        )?;
        paths = attachments.query_map([&reference.id], |row| row.get::<_, String>(0))?
            .collect::<rusqlite::Result<_>>()?;
        crate::studios::remove_note_references(conn, &reference.id)?;
        crate::notes::delete_note_fts(conn, &reference.id)?;
        conn.execute(
            "UPDATE workspace_items SET linked_note_id=NULL, linked_checklist_item_id=NULL
             WHERE upper(linked_note_id)=upper(?1)",
            [&reference.id],
        )?;
    } else {
        let page_meta: Option<(Option<String>, String)> = conn
            .query_row(
                "SELECT cover_style, blocks_json FROM block_pages WHERE id=?1",
                [&reference.id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .ok();
        if let Some((cover_style, blocks_raw)) = page_meta {
            if let Some(cover) = cover_style.filter(|c| c.starts_with("Attachments/Covers/")) {
                paths.push(cover);
            }
            if let Ok(blocks) = serde_json::from_str::<Vec<Value>>(&blocks_raw) {
                collect_synced_source_ids(&blocks, &mut synced_sources);
            }
        }
        conn.execute(
            "UPDATE workspace_databases SET parent_page_id=NULL WHERE upper(parent_page_id)=upper(?1)",
            [&reference.id],
        )?;
    }
    let kind = if reference.kind == Kind::Note { "note" } else { "blockPage" };
    crate::studios::delete_entity_links(conn, kind, &reference.id)?;
    Ok((paths, synced_sources))
}

fn gc_orphan_synced_sources(conn: &Connection, candidates: &HashSet<String>) -> Result<()> {
    for source_id in candidates {
        let is_synced_source: bool = conn
            .query_row(
                "SELECT EXISTS(
                    SELECT 1 FROM block_pages
                    WHERE id=?1 AND json_valid(properties_json)
                      AND json_extract(properties_json, '$._syncedSource') = 'true'
                )",
                [source_id],
                |row| row.get(0),
            )?;
        if !is_synced_source {
            continue;
        }
        let still_referenced: bool = conn.query_row(
            "SELECT EXISTS(
                SELECT 1 FROM block_pages
                WHERE id<>?1 AND instr(blocks_json, ?1) > 0
            )",
            [source_id],
            |row| row.get(0),
        )?;
        if !still_referenced {
            crate::studios::delete_entity_links(conn, "blockPage", source_id)?;
            conn.execute("DELETE FROM block_pages WHERE id=?1", [source_id])?;
        }
    }
    Ok(())
}

fn purge(conn: &Connection, reference: &Reference) -> Result<Value> {
    let exists: bool = conn.query_row(
        &format!("SELECT EXISTS(SELECT 1 FROM {} WHERE id=?1)", reference.kind.table()),
        [&reference.id],
        |row| row.get(0),
    )?;
    if !exists {
        let label = if reference.kind == Kind::Note { "Note" } else { "Block page" };
        return Err(Error::Message(format!("{label} not found: {}", reference.id)));
    }
    let (paths, synced_sources) = prepare_purge(conn, reference)?;
    let notes = if reference.kind == Kind::Note { vec![&reference.id] } else { Vec::new() };
    // Swift permanently deletes only the requested entity. Foreign keys detach children.
    conn.execute(&format!("DELETE FROM {} WHERE id=?1", reference.kind.table()), [&reference.id])?;
    if !synced_sources.is_empty() {
        gc_orphan_synced_sources(conn, &synced_sources)?;
    }
    Ok(json!({"deleted":true,"id":reference.id,"kind":reference.kind.name(),
              "purgedNoteIds":notes,"purgedAttachmentPaths":paths}))
}


