//! Attachment records and cross-platform file storage.
use std::collections::{HashMap, HashSet};
use std::fs;

use base64::Engine;
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};

use crate::{asset_files, detached_assets, notes, util, Error, Result};

#[cfg(target_os = "macos")]
mod macos;

struct InferredType {
    mime: String,
    identifier: Option<String>,
    kind: &'static str,
}

fn infer_type(filename: &str) -> InferredType {
    #[cfg(target_os = "macos")]
    if let Some(metadata) = macos::infer(filename) { return metadata; }
    let mime = mime_guess::from_path(filename).first_or_octet_stream().to_string();
    InferredType { kind: kind_for_mime(&mime), mime, identifier: None }
}

const COLUMNS: &str = "a.id,a.note_id,a.kind,a.filename,a.mime_type,a.ut_type_identifier,a.byte_size,a.relative_path,a.ocr_text,a.created_at";

fn row_value(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({
        "id":row.get::<_,String>(0)?, "noteId":row.get::<_,String>(1)?,
        "kind":row.get::<_,String>(2)?, "filename":row.get::<_,String>(3)?,
        "mimeType":row.get::<_,String>(4)?, "utTypeIdentifier":row.get::<_,Option<String>>(5)?,
        "byteSize":row.get::<_,i64>(6)?, "relativePath":row.get::<_,String>(7)?,
        "ocrText":row.get::<_,Option<String>>(8)?, "createdAt":row.get::<_,f64>(9)?
    }))
}

pub(crate) fn raw_get(conn: &Connection, id: &str) -> Result<Value> {
    if let Some(record) = conn.query_row(&format!("SELECT {COLUMNS} FROM attachments a WHERE a.id=?1"), [id], row_value).optional()? { return Ok(record); }
    detached_assets::raw_get(conn,id)?.ok_or_else(||util::not_found("Attachment",id))
}

pub(crate) fn records_for_note(conn: &Connection, note_id: &str) -> Result<Vec<Value>> {
    if detached_assets::owner_exists(conn,note_id)? { return detached_assets::records_for_note(conn,note_id); }
    let mut statement = conn.prepare_cached(&format!("SELECT {COLUMNS} FROM attachments a WHERE a.note_id=?1 ORDER BY a.created_at,a.id"))?;
    let rows = statement.query_map([note_id], row_value)?;
    Ok(rows.collect::<std::result::Result<Vec<_>, _>>()?)
}

fn authorize(conn: &Connection, note_id: &str, unlocked: &HashSet<String>, editing: bool) -> Result<()> {
    if detached_assets::owner_exists(conn,note_id)? { return Ok(()); }
    let (locked, deleted): (bool, bool) = conn.query_row(
        "SELECT is_locked,is_deleted FROM notes WHERE id=?1", [note_id],
        |row| Ok((row.get(0)?, row.get(1)?)),
    ).optional()?.ok_or_else(|| util::not_found("Note", note_id))?;
    if (locked && !unlocked.contains(note_id)) || (editing && deleted) {
        return Err(Error::Message("Attachment owner is locked or deleted".into()));
    }
    Ok(())
}

fn kind_for_mime(mime: &str) -> &'static str {
    if mime == "application/pdf" { "pdf" }
    else if mime.starts_with("image/") { "image" }
    else if mime.starts_with("audio/") { "audio" }
    else { "file" }
}

pub(crate) fn insert_record(conn: &Connection, record: &Value) -> Result<()> {
    if detached_assets::owner_exists(conn,util::required_str(record,"noteId")?)? { return detached_assets::insert_record(conn,record); }
    conn.execute(
        "INSERT INTO attachments(id,note_id,kind,filename,mime_type,ut_type_identifier,byte_size,relative_path,ocr_text,created_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)",
        params![
            util::required_str(record,"id")?, util::required_str(record,"noteId")?,
            util::required_str(record,"kind")?, util::required_str(record,"filename")?,
            util::required_str(record,"mimeType")?, util::optional_str(record,"utTypeIdentifier"),
            record["byteSize"].as_i64().unwrap_or(0), util::required_str(record,"relativePath")?,
            util::optional_str(record,"ocrText"), util::number_or(record,"createdAt",util::now())
        ],
    )?;
    Ok(())
}

fn import(conn: &Connection, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    let note_id = util::required_str(payload, "noteId")?;
    authorize(conn, note_id, unlocked, true)?;
    let source = util::optional_str(payload, "path").map(util::expanded_path).transpose()?;
    let filename = payload["filename"].as_str()
        .map(str::to_owned)
        .or_else(|| source.as_ref().and_then(|p| p.file_name()).map(|s| s.to_string_lossy().into_owned()))
        .unwrap_or_else(|| "attachment.bin".into());
    let filename = asset_files::sanitize_filename(&filename);
    let id = util::new_id();
    let relative = format!("Attachments/{note_id}/{id}-{filename}");
    let byte_size = if let Some(encoded) = util::optional_str(payload, "dataBase64") {
        let bytes = base64::engine::general_purpose::STANDARD.decode(encoded)
            .map_err(|_| Error::Message("Invalid attachment base64".into()))?;
        asset_files::write_new(conn, &relative, &bytes)?;
        util::checked_count(bytes.len())?
    } else if let Some(source) = source {
        if !source.is_file() {
            return Err(Error::Message("Attachment source is not a regular file".into()));
        }
        let target = asset_files::copy_new(conn, &source, &relative)?;
        i64::try_from(fs::metadata(target)?.len()).map_err(|_| Error::Message("Attachment is too large".into()))?
    } else {
        return Err(Error::Message("Provide an attachment path or dataBase64".into()));
    };
    let inferred = infer_type(&filename);
    let mime = util::optional_str(payload, "mimeType").filter(|mime| !mime.is_empty())
        .unwrap_or(&inferred.mime);
    let identifier = util::optional_str(payload, "utTypeIdentifier")
        .filter(|value| !value.is_empty()).or(inferred.identifier.as_deref());
    let kind = util::optional_str(payload, "kind").unwrap_or_else(|| {
        if mime == inferred.mime { inferred.kind } else { kind_for_mime(mime) }
    });
    if !["image","pdf","audio","sketch","file"].contains(&kind) {
        return Err(Error::Message("Unknown attachment kind".into()));
    }
    let locked = conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1 AND is_locked=1)",[note_id],|row|row.get::<_,bool>(0))?;
    let ocr = if locked { None } else { util::optional_str(payload,"ocrText") };
    let record = json!({
        "id":id,"noteId":note_id,"kind":kind,"filename":filename,"mimeType":mime,
        "utTypeIdentifier":identifier,"byteSize":byte_size,
        "relativePath":relative,"ocrText":ocr,"createdAt":util::now()
    });
    insert_record(conn, &record)?;
    refresh_owner(conn,note_id)?;
    Ok(record)
}

fn refresh_owner(conn:&Connection,note_id:&str)->Result<()> {
    if detached_assets::owner_exists(conn,note_id)? { Ok(()) } else { notes::refresh_indexes(conn,note_id) }
}

fn list(conn: &Connection, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    let note_id = util::optional_str(payload, "noteId");
    if let Some(note_id) = note_id {
        authorize(conn, note_id, unlocked, false)?;
    }
    let mut statement = conn.prepare_cached(&format!(
        "SELECT {COLUMNS} FROM attachments a JOIN notes n ON n.id=a.note_id
         WHERE (?1 IS NULL OR a.note_id=?1) AND (?2 IS NULL OR a.kind=?2)
         AND (n.is_locked=0 OR ?3) AND (n.is_deleted=0 OR ?4)
         ORDER BY a.created_at DESC,a.id"
    ))?;
    let rows = statement.query_map(params![
        note_id, util::optional_str(payload,"kind"),
        note_id.is_some_and(|id| unlocked.contains(id)),
        note_id.is_some()
    ], row_value)?;
    let needle = util::optional_str(payload,"query").unwrap_or("").to_lowercase();
    let mut records = rows.collect::<std::result::Result<Vec<_>,_>>()?;
    if let Some(owner) = note_id {
        if detached_assets::owner_exists(conn,owner)? { records.extend(detached_assets::records_for_note(conn,owner)?); }
    }
    let kind = util::optional_str(payload,"kind");
    let values = records.into_iter().filter(|value| kind.is_none_or(|kind|value["kind"].as_str()==Some(kind))).filter(|value| {
        needle.is_empty() || ["filename","mimeType","ocrText"].iter().any(|key|
            value[*key].as_str().is_some_and(|text| text.to_lowercase().contains(&needle)))
    }).collect::<Vec<_>>();
    Ok(Value::Array(values))
}

pub(crate) fn duplicate_note(conn: &Connection, source_id: &str, target_id: &str, document: &mut Value) -> Result<()> {
    let source = notes::get(conn, source_id)?;
    if source["isLocked"].as_bool().unwrap_or(false) {
        return Err(Error::Message("Unlock and remove the lock before duplicating this note".into()));
    }
    let mut replacements = HashMap::new();
    for record in records_for_note(conn, source_id)? {
        let old_id = util::required_str(&record,"id")?;
        let id = util::new_id();
        let filename = asset_files::sanitize_filename(util::required_str(&record,"filename")?);
        let relative = format!("Attachments/{target_id}/{id}-{filename}");
        let source_path = asset_files::resolved(conn, util::required_str(&record,"relativePath")?)?;
        asset_files::copy_new(conn, &source_path, &relative)?;
        let mut copy = record.clone();
        copy["id"] = json!(id);
        copy["noteId"] = json!(target_id);
        copy["relativePath"] = json!(relative);
        insert_record(conn, &copy)?;
        replacements.insert(old_id.to_owned(), id);
    }
    asset_files::remap_ids(document, &replacements);
    Ok(())
}

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value, unlocked: &HashSet<String>) -> Result<Value> {
    match operation {
        "attachment.list" => list(conn, payload, unlocked),
        "attachment.import" => import(conn, payload, unlocked),
        "attachment.get" | "attachment.source" | "attachment.export" => {
            let id = util::required_str(payload,"id")?;
            let mut record = raw_get(conn,id)?;
            authorize(conn,util::required_str(&record,"noteId")?,unlocked,false)?;
            let path = asset_files::resolved(conn,util::required_str(&record,"relativePath")?)?;
            if operation == "attachment.export" {
                let destination = util::expanded_path(util::required_str(payload,"path")?)?;
                let destination = if destination.is_dir() {
                    let filename = asset_files::sanitize_filename(util::required_str(&record,"filename")?);
                    let target = destination.join(filename);
                    crate::export_paths::validate_destination(conn, &target)?;
                    target
                } else { destination };
                if path.canonicalize()? == destination.canonicalize().unwrap_or_else(|_| destination.clone()) {
                    return Err(Error::Message("Export destination is the attachment source".into()));
                }
                asset_files::export_copy(&path,&destination)?;
                return Ok(json!({"id":id,"path":destination}));
            }
            record["path"] = json!(path);
            if util::bool_or(payload,"includeData",false) {
                record["dataBase64"] = json!(base64::engine::general_purpose::STANDARD.encode(fs::read(&path)?));
            }
            if let Some(anchor) = payload.get("anchor") { record["anchor"] = anchor.clone(); }
            Ok(record)
        }
        "attachment.delete" => {
            let id = util::required_str(payload,"id")?;
            let record = raw_get(conn,id)?;
            let note_id = util::required_str(&record,"noteId")?;
            authorize(conn,note_id,unlocked,true)?;
            let relative = util::required_str(&record,"relativePath")?;
            if detached_assets::owner_exists(conn,note_id)? { detached_assets::delete_record(conn,id)?; }
            else { conn.execute("DELETE FROM attachments WHERE id=?1",[id])?; }
            crate::asset_references::defer_if_unreferenced(conn, relative)?;
            refresh_owner(conn,note_id)?;
            Ok(json!({"deleted":true,"id":id}))
        }
        "attachment.ocr.update" => {
            let id = util::required_str(payload,"id")?;
            let record = raw_get(conn,id)?;
            let note_id = util::required_str(&record,"noteId")?;
            authorize(conn,note_id,&HashSet::new(),true)?;
            if detached_assets::owner_exists(conn,note_id)? { detached_assets::update_ocr(conn,id,util::optional_str(payload,"ocrText"))?; }
            else { conn.execute("UPDATE attachments SET ocr_text=?1 WHERE id=?2",params![util::optional_str(payload,"ocrText"),id])?; }
            refresh_owner(conn,note_id)?;
            raw_get(conn,id)
        }
        "attachment.reindex" => {
            let values = if let Some(id)=util::optional_str(payload,"id") {
                let record=raw_get(conn,id)?;
                authorize(conn,util::required_str(&record,"noteId")?,&HashSet::new(),true)?;
                json!([record])
            }else{list(conn,payload,&HashSet::new())?};
            let mut pending = Vec::new();
            let mut owners = HashSet::new();
            for record in values.as_array().into_iter().flatten() {
                if let Some(id) = util::optional_str(payload,"id") {
                    if record["id"].as_str() != Some(id) { continue; }
                }
                if (payload.get("id").is_some()||record["ocrText"].as_str().is_none_or(str::is_empty)) &&
                    matches!(record["kind"].as_str(),Some("image"|"sketch"|"pdf")) {
                    pending.push(record.clone());
                }
                owners.insert(util::required_str(record,"noteId")?.to_owned());
            }
            for owner in &owners { refresh_owner(conn,owner)?; }
            Ok(json!({"reindexed":owners.len(),"requiresOCR":pending}))
        }
        _ => Err(Error::Message(format!("Unknown attachment operation: {operation}"))),
    }
}
