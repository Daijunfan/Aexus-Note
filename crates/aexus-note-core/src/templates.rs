//! Reusable note documents own their copied assets independently of Notes.
use std::collections::{HashMap, HashSet};

use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use crate::{asset_files, assets, document, notes, util, Error, Result};

mod attachments;
mod builtins;

pub(crate) use builtins::seed as seed_builtins;

fn decode(row: &rusqlite::Row<'_>) -> rusqlite::Result<Value> {
    let bytes: Vec<u8> = row.get(4)?;
    let content: Value = serde_json::from_slice(&bytes).map_err(|error|
        rusqlite::Error::FromSqlConversionFailure(4,rusqlite::types::Type::Blob,Box::new(error)))?;
    let (document,attachments) = if content.get("document").is_some() {
        (content["document"].clone(),content.get("attachments").cloned().unwrap_or(json!([])))
    } else { (content,json!([])) };
    Ok(json!({
        "id":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?,
        "icon":row.get::<_,String>(2)?,"description":row.get::<_,String>(3)?,
        "document":document,"attachments":attachments,"isBuiltIn":row.get::<_,bool>(5)?
    }))
}

pub(crate) fn get(conn: &Connection, id: &str) -> Result<Value> {
    conn.query_row("SELECT id,name,icon,description,document_json,is_built_in FROM templates WHERE id=?1",
        [id],decode).optional()?.ok_or_else(|| util::not_found("Template",id))
}

pub(crate) fn store(conn: &Connection, template: &Value) -> Result<()> {
    let content = if template["attachments"].as_array().is_some_and(|a| !a.is_empty()) {
        json!({"document":template["document"],"attachments":template["attachments"]})
    } else { template["document"].clone() };
    conn.execute(
        "INSERT INTO templates(id,name,icon,description,document_json,is_built_in) VALUES(?1,?2,?3,?4,?5,?6)
         ON CONFLICT(id) DO UPDATE SET name=excluded.name,icon=excluded.icon,description=excluded.description,
         document_json=excluded.document_json,is_built_in=excluded.is_built_in",
        params![util::required_str(template,"id")?,util::required_str(template,"name")?,
            template["icon"].as_str().unwrap_or("doc.text"),template["description"].as_str().unwrap_or(""),
            serde_json::to_vec(&content)?,util::bool_or(template,"isBuiltIn",false)]
    )?;
    Ok(())
}

fn source_document(conn: &Connection, payload: &Value, authorized: Option<&Value>) -> Result<Option<Value>> {
    if payload.get("noteId").is_none_or(Value::is_null) {
        return Ok(None);
    }
    let requested_id = util::required_str(payload, "noteId")?;
    let note = match authorized {
        Some(note) => note.clone(),
        None => notes::get(conn, requested_id)?,
    };
    let note_id = util::required_str(&note, "id")?;
    if attachments::parse_id(requested_id)? != attachments::parse_id(note_id)? {
        return Err(Error::Message("Authorized template source does not match noteId".into()));
    }
    let (locked, deleted): (bool, bool) = conn.query_row(
        "SELECT is_locked,is_deleted FROM notes WHERE id=?1", [note_id],
        |row| Ok((row.get(0)?, row.get(1)?)),
    ).optional()?.ok_or_else(|| util::not_found("Note", note_id))?;
    if deleted || note["isDeleted"].as_bool() != Some(false) {
        return Err(Error::Message("Deleted notes cannot become templates".into()));
    }
    if note["isLocked"].as_bool() != Some(locked)
        || note["isRedacted"].as_bool() == Some(true)
        || note["isLockedRedacted"].as_bool() == Some(true)
        || (locked && (authorized.is_none() || note["isUnlocked"].as_bool() != Some(true)))
    {
        return Err(Error::Message("Unlock the source note before saving a template".into()));
    }
    Ok(Some(note["document"].clone()))
}

fn save(conn: &Connection, payload: &Value, creating: bool, authorized: Option<&Value>) -> Result<Value> {
    let id = if creating { util::new_id() } else { util::required_str(payload,"id")?.to_owned() };
    let owner_id = attachments::parse_id(&id)?;
    let old = if creating {
        json!({"id":id,"name":"New Template","icon":"doc.text","description":"","document":document::from_text(""),"attachments":[],"isBuiltIn":false})
    } else { get(conn,&id)? };
    let mut template = old.clone();
    for key in ["name","icon","description","document"] {
        if let Some(value) = payload.get(key) { template[key] = value.clone(); }
    }
    if let Some(source) = source_document(conn, payload, authorized)? {
        template["document"] = source;
    }
    crate::page_tree::redact_locked_subpage_links(conn, &mut template["document"])?;
    document::analyze(&template["document"])?;
    let originals = attachments::sources(conn, &template)?;
    let owned = attachments::owned_records(&old)?;
    let mut copied = Vec::with_capacity(originals.len());
    let mut replacements = HashMap::new();
    for source in originals {
        if attachments::parse_id(util::required_str(&source, "noteId")?)? == owner_id {
            copied.push(source);
        } else {
            let copy = attachments::copy_for_owner(conn, &source, &id, true)?;
            replacements.insert(
                util::required_str(&source, "id")?.to_owned(),
                util::required_str(&copy, "id")?.to_owned(),
            );
            copied.push(copy);
        }
    }
    asset_files::remap_ids(&mut template["document"], &replacements);
    let kept: HashSet<_> = copied.iter()
        .map(|record| attachments::parse_id(util::required_str(record, "id")?))
        .collect::<Result<_>>()?;
    for (id, record) in owned {
        if !kept.contains(&id) {
            asset_files::defer_delete(asset_files::resolved(conn, util::required_str(&record, "relativePath")?)?)?;
        }
    }
    template["attachments"] = json!(copied);
    store(conn, &template)?;
    Ok(template)
}

/// The caller supplies a fresh crypto::note_get projection, never a payload
/// authorization flag. All writes participate in the caller's SQL/FileTransaction.
pub(crate) fn create_from_authorized(conn: &Connection, payload: &Value, note: &Value) -> Result<Value> {
    util::required_str(payload, "noteId")?;
    save(conn, payload, true, Some(note))
}

fn apply(conn: &Connection, payload: &Value) -> Result<Value> {
    let template = get(conn, util::required_str(payload, "id")?)?;
    document::analyze(&template["document"])?;
    let originals = attachments::sources(conn, &template)?;
    let id = util::new_id();
    let mut doc = template["document"].clone();
    let mut replacements = HashMap::new();
    let mut records = Vec::with_capacity(originals.len());
    for source in originals {
        let copy = attachments::copy_for_owner(conn, &source, &id, false)?;
        replacements.insert(
            util::required_str(&source, "id")?.to_owned(),
            util::required_str(&copy, "id")?.to_owned(),
        );
        records.push(copy);
    }
    asset_files::remap_ids(&mut doc, &replacements);
    notes::execute(conn, "note.create", &json!({"id":id,"folderId":payload.get("folderId"),"document":doc}))?;
    for record in records { assets::insert_record(conn, &record)?; }
    notes::save_document(conn, &id, &doc)
}

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    match operation {
        "template.list" => {
            let mut statement = conn.prepare_cached("SELECT id,name,icon,description,document_json,is_built_in FROM templates ORDER BY is_built_in DESC,name,id")?;
            let rows = statement.query_map([],decode)?;
            Ok(Value::Array(rows.collect::<std::result::Result<Vec<_>,_>>()?))
        }
        "template.get" => get(conn,util::required_str(payload,"id")?),
        "template.preview" => {
            let template=get(conn,util::required_str(payload,"id")?)?;
            let format=util::optional_str(payload,"format").unwrap_or("markdown");
            let doc=&template["document"];
            let content=match format{
                "markdown"|"md"=>document::to_markdown(doc)?,
                "html"=>document::to_html(doc,template["name"].as_str().unwrap_or("Template"))?,
                "text"=>document::analyze(doc)?["plainText"].as_str().unwrap_or("").to_owned(),
                "json"=>serde_json::to_string_pretty(doc)?,
                _=>return Err(Error::Message(format!("Unsupported template preview format: {format}")))
            };
            Ok(json!({"id":template["id"],"format":format,"content":content,"document":doc}))
        },
        "template.create" => save(conn,payload,true,None),
        "template.update" => save(conn,payload,false,None),
        "template.apply" => apply(conn,payload),
        "template.delete" => {
            let id = util::required_str(payload,"id")?;
            let template = get(conn,id)?;
            if util::bool_or(&template,"isBuiltIn",false) {
                return Err(Error::Message("Built-in templates cannot be deleted".into()));
            }
            for record in template["attachments"].as_array().into_iter().flatten() {
                asset_files::defer_delete(asset_files::resolved(conn,util::required_str(record,"relativePath")?)?)?;
            }
            conn.execute("DELETE FROM templates WHERE id=?1",[id])?;
            Ok(json!({"deleted":true,"id":id}))
        }
        _ => Err(Error::Message(format!("Unknown template operation: {operation}"))),
    }
}
