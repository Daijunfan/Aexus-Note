//! Swift-compatible AES-GCM payloads and explicitly scoped unlock sessions.
use std::collections::{HashMap, HashSet};
use std::time::Instant;

use aes_gcm::{aead::Aead, Aes256Gcm, KeyInit, Nonce};
use pbkdf2::pbkdf2_hmac;
use rand::RngCore;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::{document, notes, settings, studios, util, Error, Result};

const SALT_BYTES: usize = 16;
const NONCE_BYTES: usize = 12;
const TAG_BYTES: usize = 16;
const ITERATIONS: u32 = 100_000;
const SWIFT_EPOCH_OFFSET: f64 = 978_307_200.0;
const SALT_KEY: &str = "master_password_salt";
const VERIFIER_KEY: &str = "master_password_verifier";
const HINT_KEY: &str = "master_password_hint";

mod cli;
mod session;
pub(crate) use crate::notes::set_note_connection;
pub(crate) use cli::{lock_cli, unlock_cli};
pub(crate) use session::SessionState;
use session::{SessionEffect, UnlockedNote};

fn derived_key(password: &str, salt: &[u8]) -> [u8; 32] {
    let mut key = [0_u8; 32];
    pbkdf2_hmac::<Sha256>(password.as_bytes(), salt, ITERATIONS, &mut key);
    key
}

fn verifier(password: &str, salt: &[u8]) -> Vec<u8> {
    let mut key = derived_key(password, salt);
    let mut hash = Sha256::new();
    hash.update(b"AexusNotes-Verifier-v1:");
    hash.update(key);
    key.fill(0);
    hash.finalize().to_vec()
}

pub(crate) fn verify_password(conn: &Connection, password: &str) -> Result<bool> {
    let Some(salt) = settings::metadata(conn, SALT_KEY)? else { return Ok(false); };
    let Some(expected) = settings::metadata(conn, VERIFIER_KEY)? else { return Ok(false); };
    let candidate = verifier(password, &salt);
    if expected.len() != candidate.len() { return Ok(false); }
    let mismatch = expected.iter().zip(candidate.iter()).fold(0_u8, |bits, (a, b)| bits | (*a ^ *b));
    Ok(mismatch == 0)
}

fn translate_document_dates(value: &mut Value, offset: f64) {
    match value {
        Value::Object(fields) => {
            for (key, field) in fields.iter_mut() {
                if key == "taskMeta" {
                    if let Some(task) = field.as_object_mut() {
                        for date_key in ["dueDate", "completedAt"] {
                            if let Some(date) = task.get_mut(date_key) {
                                if let Some(seconds) = date.as_f64() {
                                    *date = json!(seconds + offset);
                                }
                            }
                        }
                    }
                } else {
                    translate_document_dates(field, offset);
                }
            }
        }
        Value::Array(values) => {
            for value in values { translate_document_dates(value, offset); }
        }
        _ => {}
    }
}

pub(crate) fn encrypt(document: &Value, password: &str) -> Result<Vec<u8>> {
    if password.is_empty() { return Err(Error::Message("Password cannot be empty".into())); }
    let mut document = document.clone();
    translate_document_dates(&mut document, -SWIFT_EPOCH_OFFSET);
    let plaintext = serde_json::to_vec(&document)?;
    let mut salt = [0_u8; SALT_BYTES];
    let mut nonce = [0_u8; NONCE_BYTES];
    rand::rngs::OsRng.fill_bytes(&mut salt);
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    let mut key = derived_key(password, &salt);
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| Error::Message("Invalid encryption key".into()))?;
    key.fill(0);
    let encrypted = cipher.encrypt(Nonce::from_slice(&nonce), plaintext.as_slice())
        .map_err(|_| Error::Message("Note encryption failed".into()))?;
    let mut payload = Vec::with_capacity(SALT_BYTES + NONCE_BYTES + encrypted.len());
    payload.extend_from_slice(&salt);
    payload.extend_from_slice(&nonce);
    payload.extend_from_slice(&encrypted);
    Ok(payload)
}

pub(crate) fn decrypt(payload: &[u8], password: &str) -> Result<Value> {
    if payload.len() < SALT_BYTES + NONCE_BYTES + TAG_BYTES {
        return Err(Error::Message("Encrypted note payload is corrupted".into()));
    }
    let mut key = derived_key(password, &payload[..SALT_BYTES]);
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| Error::Message("Invalid encryption key".into()))?;
    key.fill(0);
    let plaintext = cipher.decrypt(
        Nonce::from_slice(&payload[SALT_BYTES..SALT_BYTES + NONCE_BYTES]),
        &payload[SALT_BYTES + NONCE_BYTES..],
    ).map_err(|_| Error::Message("Incorrect password or corrupted encrypted note".into()))?;
    let mut document: Value = serde_json::from_slice(&plaintext)?;
    document::analyze(&document)?;
    translate_document_dates(&mut document, SWIFT_EPOCH_OFFSET);
    Ok(document)
}

fn encrypted_payload(conn: &Connection, id: &str) -> Result<Vec<u8>> {
    conn.query_row("SELECT encrypted_payload FROM notes WHERE id=?1 AND is_locked=1", [id], |row| row.get::<_,Option<Vec<u8>>>(0))
        .optional()?.ok_or_else(|| Error::Message("Note is not locked".into()))?
        .ok_or_else(|| Error::Message("Encrypted note payload is corrupted".into()))
}

pub(crate) fn is_locked(conn: &Connection, id: &str) -> Result<bool> {
    conn.query_row("SELECT is_locked FROM notes WHERE id=?1", [id], |row| row.get(0))
        .optional()?.ok_or_else(|| util::not_found("Note",id))
}

fn unlocked_value(mut note: Value, document: &Value) -> Result<Value> {
    let metrics = document::analyze(document)?;
    if let Some(fields) = metrics.as_object() {
        for (key,value) in fields {
            note[key] = value.clone();
        }
    }
    note["document"] = document.clone();
    note["isLocked"] = json!(true);
    note["isUnlocked"] = json!(true);
    note["isRedacted"] = json!(false);
    Ok(note)
}

pub(crate) fn unlocked_note_title(conn: &Connection, sessions: &SessionState, id: &str) -> Option<String> {
    let session = sessions.unlocked.get(id).or_else(|| {
        sessions.unlocked.iter()
            .find(|(key, _)| key.eq_ignore_ascii_case(id))
            .map(|(_, value)| value)
    })?;
    // Verify current transaction snapshot ciphertext digest so external edits/locks never leak stale memory plaintext.
    let current = conn
        .prepare_cached("SELECT is_locked, is_deleted, encrypted_payload FROM notes WHERE upper(id)=upper(?1)")
        .ok()?
        .query_row([id], |row| {
            Ok((
                row.get::<_, bool>(0)?,
                row.get::<_, bool>(1)?,
                row.get::<_, Option<Vec<u8>>>(2)?,
            ))
        })
        .optional()
        .ok()??;
    if !current.0 || current.1 {
        return None;
    }
    let payload = current.2?;
    if Sha256::digest(&payload).as_slice() != session.digest.as_slice() {
        return None;
    }
    let metrics = document::analyze(&session.document).ok()?;
    Some(metrics["title"].as_str().unwrap_or("New Note").to_owned())
}

pub(crate) fn project_unlocked_subpages(conn: &Connection, sessions: &SessionState, document: &mut Value) -> Result<()> {
    if sessions.unlocked.is_empty() { return Ok(()); }
    let runs = document["segments"].as_array_mut().into_iter().flatten()
        .filter_map(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut()).flatten()
        .filter_map(|p| p.get_mut("runs")?.as_array_mut()).flatten();
    for run in runs {
        if run["subpageKind"].as_str() != Some("notes") { continue; }
        let Some(target_id) = run["link"]["note"]["noteId"].as_str() else { continue; };
        let Some(title) = unlocked_note_title(conn, sessions, target_id) else { continue; };
        let label = crate::page_tree::subpage_display_title("notes", &title, false);
        run["text"] = Value::String(label);
    }
    Ok(())
}

pub(crate) fn note_get(conn: &Connection, sessions: &mut SessionState, id: &str) -> Result<Value> {
    let mut note = notes::get(conn,id)?;
    if !note["isLocked"].as_bool().unwrap_or(false) {
        // A note converted to plaintext elsewhere is still readable.
        sessions.unlocked.remove(id);
        project_unlocked_subpages(conn, sessions, &mut note["document"])?;
        return Ok(note);
    }
    if note["isDeleted"].as_bool() == Some(true) {
        // Soft-deleted locked notes must never expose plaintext via a stale unlock session.
        sessions.revoke(id);
        note["document"] = Value::Null;
        note["isUnlocked"] = json!(false);
        note["isRedacted"] = json!(true);
        return Ok(note);
    }
    if let Some(session) = sessions.unlocked.get(id) {
        let payload = encrypted_payload(conn,id)?;
        let digest = Sha256::digest(&payload).to_vec();
        let document = if digest == session.digest {
            session.document.clone()
        } else {
            match decrypt(&payload,&session.password) {
                Ok(document) => document,
                Err(_) => {
                    sessions.revoke(id);
                    note["document"] = Value::Null;
                    note["isUnlocked"] = json!(false);
                    note["isRedacted"] = json!(true);
                    return Ok(note);
                }
            }
        };
        let mut value = unlocked_value(note,&document)?;
        project_unlocked_subpages(conn, sessions, &mut value["document"])?;
        sessions.pending.push(SessionEffect::Unlock(id.to_owned(),UnlockedNote {
            document,password:session.password.clone(),digest,accessed:session.accessed
        }));
        return Ok(value);
    }
    note["document"] = Value::Null;
    note["isUnlocked"] = json!(false);
    note["isRedacted"] = json!(true);
    Ok(note)
}

fn write_master(conn: &Connection, password: &str, hint: Option<&str>) -> Result<()> {
    if password.is_empty() { return Err(Error::Message("Password cannot be empty".into())); }
    let mut salt = [0_u8; SALT_BYTES];
    rand::rngs::OsRng.fill_bytes(&mut salt);
    settings::set_metadata(conn,SALT_KEY,Some(&salt))?;
    settings::set_metadata(conn,VERIFIER_KEY,Some(&verifier(password,&salt)))?;
    settings::set_metadata(conn,HINT_KEY,hint.filter(|s| !s.is_empty()).map(str::as_bytes))?;
    Ok(())
}

fn scrub_plaintext(conn: &Connection, id: &str) -> Result<()> {
    conn.execute(
        "UPDATE notes SET document_json=NULL,plain_text='',snippet='',tags_json='[]',
         has_checklist=0,has_attachments=0,has_tables=0,has_sketches=0,has_links=0,has_math=0,
         word_count=0,character_count=0,thumbnail_attachment_id=NULL WHERE id=?1",[id]
    )?;
    crate::notes::delete_note_fts(conn, id)?;
    for sql in [
        "DELETE FROM note_tasks_index WHERE note_id=?1",
        "DELETE FROM note_links WHERE source_note_id=?1",
        "DELETE FROM note_versions WHERE note_id=?1",
        "UPDATE attachments SET ocr_text=NULL WHERE note_id=?1",
    ] { conn.execute(sql,[id])?; }
    studios::redact_note(conn,id)?;
    Ok(())
}

pub(crate) fn save_locked(conn: &Connection, sessions: &mut SessionState, payload: &Value) -> Result<Value> {
    let id = util::required_str(payload,"id")?;
    let current = notes::summary(conn,id)?;
    if current["isDeleted"].as_bool().unwrap_or(false) { return Err(Error::Message("Cannot edit a deleted note".into())); }
    util::check_expected(payload,"note",id,current["updatedAt"].as_f64().unwrap_or(0.0))?;
    let has_content = ["document","markdown","text","title","appendMarkdown","appendSketch","tags"]
        .iter().any(|key|payload.get(*key).is_some());
    if !has_content {
        return notes::execute(conn,"note.update",payload);
    }
    // A metadata-only patch never decrypts or replaces the existing ciphertext.
    let mut verified = note_get(conn,sessions,id)?;
    if verified["isUnlocked"].as_bool()!=Some(true) {
        return Err(Error::Message("Unlock this note before editing".into()));
    }
    let session = sessions.unlocked.get(id).ok_or_else(|| Error::Message("Unlock this note before editing".into()))?;
    let password = session.password.clone();
    // note_get checked the current ciphertext digest, re-authenticating any
    // external change. Use that same verified document inside this transaction.
    let original = verified["document"].take();
    let mut document = notes::updated_document(payload,original)?;
    crate::page_tree::redact_locked_subpage_links(conn, &mut document)?;
    let mut metadata = json!({"id":id});
    for key in ["isPinned","isQuickNote","folderId","parentNoteId","parentPageId","parent","sortOrder"]{
        if let Some(value)=payload.get(key){metadata[key]=value.clone();}
    }
    let stored=notes::execute(conn,"note.update",&metadata)?;
    let updated=util::next_timestamp(stored["updatedAt"].as_f64().unwrap_or(0.0))?;
    let metrics = document::analyze(&document)?;
    let encrypted = encrypt(&document,&password)?;
    conn.execute(
        "UPDATE notes SET title=?1,encrypted_payload=?2,salt=?3,updated_at=?4 WHERE id=?5 AND is_locked=1",
        params![metrics["title"].as_str().unwrap_or("New Note"),&encrypted,&encrypted[..SALT_BYTES],updated,id]
    )?;
    scrub_plaintext(conn,id)?;
    let mut value = unlocked_value(notes::get(conn,id)?,&document)?;
    project_unlocked_subpages(conn, sessions, &mut value["document"])?;
    sessions.pending.push(SessionEffect::Unlock(id.to_owned(),UnlockedNote {
        document,password,digest:Sha256::digest(&encrypted).to_vec(),accessed:Instant::now()
    }));
    Ok(value)
}

fn lock_note(
    conn: &Connection,
    sessions: &mut SessionState,
    payload: &Value,
    per_note_password: Option<&str>,
) -> Result<Value> {
    let id = util::required_str(payload, "id")?;
    let current = notes::get(conn, id)?;
    let updated = current["updatedAt"].as_f64().unwrap_or(0.0);
    util::check_expected(payload, "note", id, updated)?;
    if current["isLocked"].as_bool() == Some(true) {
        sessions.pending.push(SessionEffect::Close(id.to_owned()));
        return Ok(current);
    }
    let password = if let Some(password) = per_note_password {
        password
    } else {
        let master = optional_password(payload, "password")?
            .or(sessions.master_password.as_deref())
            .ok_or_else(|| Error::Message("Enter the master password to lock this note".into()))?;
        if !verify_password(conn, master)? {
            return Err(Error::Message("Incorrect master password".into()));
        }
        master
    };
    let document = current.get("document").ok_or_else(|| Error::Message("Note document is missing".into()))?;
    document::analyze(document)?;
    let encrypted = encrypt(document, password)?;
    conn.execute(
        "UPDATE notes SET is_locked=1,encrypted_payload=?1,salt=?2,updated_at=?3 WHERE id=?4",
        params![&encrypted, &encrypted[..SALT_BYTES], util::next_timestamp(updated)?, id],
    )?;
    scrub_plaintext(conn, id)?;
    crate::page_tree::redact_subpage_links_to_note(conn, id)?;
    sessions.pending.push(SessionEffect::Close(id.to_owned()));
    let mut value = notes::get(conn, id)?;
    value["document"] = Value::Null;
    value["isUnlocked"] = json!(false);
    value["isRedacted"] = json!(true);
    Ok(value)
}

pub(crate) fn execute(conn: &Connection, sessions: &mut SessionState, operation: &str, payload: &Value) -> Result<Value> {
    match operation {
        "security.status" => {
            let configured = settings::metadata(conn, VERIFIER_KEY)?.is_some();
            let hint = settings::metadata(conn, HINT_KEY)?.map(String::from_utf8)
                .transpose().map_err(|_| Error::Message("Password hint is not valid UTF-8".into()))?;
            Ok(json!({"hasMasterPassword":configured, "passwordHint":hint}))
        }
        "security.setPassword" => {
            if settings::metadata(conn,VERIFIER_KEY)?.is_some() {
                return Err(Error::Message("Master password is already configured".into()));
            }
            let password = required_password(payload,"password")?;
            write_master(conn,password,util::optional_str(payload,"hint"))?;
            sessions.pending.push(SessionEffect::Master(password.to_owned()));
            Ok(json!({"configured":true}))
        }
        "security.verifyPassword" => {
            let password = required_password(payload,"password")?;
            let valid = verify_password(conn,password)?;
            if valid { sessions.pending.push(SessionEffect::Master(password.to_owned())); }
            Ok(json!({"valid":valid}))
        }
        "security.changePassword" => {
            let old = required_password(payload,"oldPassword")?;
            let new = required_password(payload,"newPassword")?;
            if !verify_password(conn,old)? { return Err(Error::Message("Incorrect password".into())); }
            let mut statement = conn.prepare("SELECT id,encrypted_payload FROM notes WHERE is_locked=1")?;
            let records = statement.query_map([],|row| Ok((row.get::<_,String>(0)?,row.get::<_,Vec<u8>>(1)?)))?
                .collect::<std::result::Result<Vec<_>,_>>()?;
            drop(statement);
            let prepared = records.into_iter().map(|(id,encrypted)| {
                Ok((id,encrypt(&decrypt(&encrypted,old)?,new)?))
            }).collect::<Result<Vec<_>>>()?;
            for (id,encrypted) in prepared {
                conn.execute("UPDATE notes SET encrypted_payload=?1,salt=?2 WHERE id=?3",
                    params![&encrypted,&encrypted[..SALT_BYTES],id])?;
            }
            write_master(conn,new,util::optional_str(payload,"hint"))?;
            sessions.pending.push(SessionEffect::Clear);
            sessions.pending.push(SessionEffect::Master(new.to_owned()));
            Ok(json!({"changed":true}))
        }
        "note.unlock" => {
            let id = util::required_str(payload,"id")?;
            let password = required_password(payload,"password")?;
            let current = notes::get(conn, id)?;
            if current["isDeleted"].as_bool() == Some(true) {
                sessions.revoke(id);
                return Err(Error::Message("Restore this note from Trash before unlocking it".into()));
            }
            let encrypted = encrypted_payload(conn,id)?;
            let document = decrypt(&encrypted,password)?;
            let value = unlocked_value(current,&document)?;
            sessions.pending.push(SessionEffect::Unlock(id.to_owned(),UnlockedNote {
                document,password:password.to_owned(),digest:Sha256::digest(&encrypted).to_vec(),accessed:Instant::now()
            }));
            if verify_password(conn,password)? { sessions.pending.push(SessionEffect::Master(password.to_owned())); }
            Ok(value)
        }
        "note.close" => {
            if let Some(id) = util::optional_str(payload,"id") {
                sessions.pending.push(SessionEffect::Close(id.to_owned()));
            } else { sessions.pending.push(SessionEffect::Clear); }
            Ok(json!({"closed":true}))
        }
        "note.lock" => lock_note(conn, sessions, payload, None),
        "note.removeLock" => {
            let id = util::required_str(payload,"id")?;
            let current=notes::get(conn,id)?;
            util::check_expected(payload,"note",id,current["updatedAt"].as_f64().unwrap_or(0.0))?;
            let password = optional_password(payload,"password")?
                .or_else(|| sessions.unlocked.get(id).map(|s| s.password.as_str()))
                .or(sessions.master_password.as_deref())
                .ok_or_else(|| Error::Message("Enter the password to remove the lock".into()))?;
            let document = decrypt(&encrypted_payload(conn,id)?,password)?;
            conn.execute("UPDATE notes SET is_locked=0,encrypted_payload=NULL,salt=NULL WHERE id=?1",[id])?;
            notes::write_content(conn,id,&document,true)?;
            let value = notes::get(conn,id)?;
            if value["isDeleted"].as_bool() != Some(true) {
                let live_title = value["title"].as_str().unwrap_or("New Note");
                crate::page_tree::sync_subpage_link_title(
                    conn,
                    "notes",
                    id,
                    value["parentNoteId"].as_str(),
                    live_title,
                    false,
                )?;
                studios::restore_unlocked_note_titles(conn, id, live_title)?;
            }
            sessions.pending.push(SessionEffect::Plaintext(id.to_owned()));
            Ok(value)
        }
        _ => Err(Error::Message(format!("Unknown security operation: {operation}"))),
    }
}


/// Queue session revocation for any currently unlocked notes that were soft-deleted
/// (or removed) inside the active transaction. Applied atomically on COMMIT.
pub(crate) fn revoke_deleted_sessions(conn: &Connection, sessions: &mut SessionState) -> Result<()> {
    let unlocked = sessions.unlocked_ids();
    if unlocked.is_empty() {
        return Ok(());
    }
    let mut stmt = conn.prepare_cached("SELECT is_deleted FROM notes WHERE upper(id)=upper(?1)")?;
    for id in unlocked {
        let deleted = stmt
            .query_row([&id], |row| row.get::<_, bool>(0))
            .optional()?
            .unwrap_or(true);
        if deleted {
            sessions.queue_close(id);
        }
    }
    Ok(())
}

/// Authorize from current ciphertext, never only from a cached unlocked ID.
pub(crate) fn validated_unlocked_ids(conn:&Connection,sessions:&mut SessionState)->Result<HashSet<String>>{
    let mut valid=HashSet::new();
    for id in sessions.unlocked_ids(){
        let exists=conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1)",[&id],|row|row.get::<_,bool>(0))?;
        if !exists { sessions.revoke(&id); continue; }
        if note_get(conn,sessions,&id)?["isUnlocked"].as_bool()==Some(true){valid.insert(id);}
    }
    Ok(valid)
}

/// Idle database observation must never extend the unlock inactivity deadline.
pub(crate) fn revalidate_external_change(conn:&Connection,sessions:&mut SessionState)->Result<()>{
    let accessed:HashMap<_,_>=sessions.unlocked.iter().map(|(id,note)|(id.clone(),note.accessed)).collect();
    validated_unlocked_ids(conn,sessions)?;
    sessions.finish(true);
    for(id,accessed)in accessed{if let Some(note)=sessions.unlocked.get_mut(&id){note.accessed=accessed;}}
    if let Some(password)=sessions.master_password.as_ref(){
        if !verify_password(conn,password)?{sessions.master_password=None;sessions.master_accessed=None;}
    }
    Ok(())
}

fn required_password<'a>(payload:&'a Value,key:&str)->Result<&'a str>{
    payload.get(key).and_then(Value::as_str).filter(|value|!value.is_empty())
        .ok_or_else(||Error::Message(format!("{key} must be a nonempty password string")))
}

fn optional_password<'a>(payload:&'a Value,key:&str)->Result<Option<&'a str>>{
    match payload.get(key){None|Some(Value::Null)=>Ok(None),Some(_)=>required_password(payload,key).map(Some)}
}
