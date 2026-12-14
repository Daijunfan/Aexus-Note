//! Manifest-only v1/v2 archives are reconstructed off to the side before target replacement.
use std::collections::HashSet;

use rusqlite::{params, Connection, TransactionBehavior};
use serde_json::{json, Value};

use super::{codec, manifest, privacy};
use crate::{detached_assets, document, notes, settings, util, Error, Result};

pub(super) fn restore(connection: &mut Connection, archive: &Value) -> Result<()> {
    let transaction = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
    transaction.pragma_update(None, "defer_foreign_keys", true)?;
    let records = manifest::array(archive, "notes")?;
    let attachments = manifest::array(archive, "attachments")?;
    let mut prepared_notes = Vec::with_capacity(records.len());
    let mut locked = HashSet::new();
    for record in records {
        let note = prepare_note(record, attachments)?;
        if util::bool_or(&note, "isLocked", false) {
            locked.insert(util::required_str(&note, "id")?.to_owned());
        }
        prepared_notes.push(note);
    }
    codec::insert_rows(&transaction, "notes", &prepared_notes)?;

    let folders = identifiers(manifest::array(archive, "folders")?)?;
    let pad_folders = identifiers(manifest::array(archive, "drawioFolders")?)?;
    let note_ids = identifiers(&prepared_notes)?;
    let diagram_ids = identifiers(manifest::array(archive, "drawioDiagrams")?)?;
    let map_ids = identifiers(manifest::array(archive, "topologyMaps")?)?;
    let map_folders = identifiers(manifest::array(archive, "topologyFolders")?)?;
    for (field, table) in codec::ENTITIES {
        let mut entities = manifest::array(archive, field)?.to_vec();
        if *table == "note_versions" {
            entities.retain(|version| !version["noteId"].as_str().is_some_and(|id| locked.contains(id)));
        }
        if *table == "drawio_node_bindings" {
            entities.retain(|binding| {
                binding["diagramId"].as_str().is_some_and(|id| diagram_ids.contains(id))
                    && binding["noteId"].as_str().is_some_and(|id| note_ids.contains(id))
            });
        }
        for entity in &mut entities {
            match *table {
                "workspace_databases" | "drawio_diagrams" | "block_pages" | "mindmap_documents" => {
                    clear_missing_reference(entity, "folderId", &folders);
                }
                _ => {}
            }
            if *table == "drawio_diagrams" {
                // Original v2 archives did not include drawio_folders.
                clear_missing_reference(entity, "padFolderId", &pad_folders);
                clear_missing_reference(entity, "parentDiagramId", &diagram_ids);
            }
            if *table == "topology_maps" {
                clear_missing_reference(entity, "folderId", &map_folders);
                clear_missing_reference(entity, "parentMapId", &map_ids);
            }
            if matches!(*table, "block_pages" | "mindmap_documents") {
                clear_missing_reference(entity, "linkedNoteId", &note_ids);
            }
        }
        codec::insert_rows(&transaction, table, &entities)?;
    }
    for attachment in manifest::array(archive, "detachedAttachments")? {
        detached_assets::insert_record(&transaction, attachment)?;
    }
    restore_placements(&transaction, archive)?;
    for (id, config) in codec::dictionary(&archive["databaseAdvancedConfigs"])? {
        if !config.is_object() {
            return Err(Error::Message("Backup database configuration must be an object".into()));
        }
        transaction.execute(
            "UPDATE workspace_databases SET advanced_config_json = ?1 WHERE id = ?2;",
            params![serde_json::to_string(&config)?, id],
        )?;
    }
    let page_ids = identifiers(manifest::array(archive, "blockPages")?)?;
    for (id, parent) in codec::dictionary(&archive["databaseParentPageIds"])? {
        if let Some(parent) = parent.as_str().filter(|id| page_ids.contains(*id)) {
            transaction.execute("UPDATE workspace_databases SET parent_page_id = ?1 WHERE id = ?2;", params![parent, id])?;
        }
    }
    settings::set_metadata(&transaction, "app_settings_json", Some(&serde_json::to_vec(&archive["settings"])?))?;
    restore_password(&transaction, archive)?;
    for note in &prepared_notes {
        notes::refresh_indexes(&transaction, util::required_str(note, "id")?)?;
    }
    privacy::scrub(&transaction)?;
    transaction.commit()?;
    Ok(())
}

fn prepare_note(record: &Value, attachments: &[Value]) -> Result<Value> {
    let mut note = record.get("note").filter(|note| note.is_object()).cloned()
        .ok_or_else(|| Error::Message("Backup note record is missing its note object".into()))?;
    let id = util::required_str(&note, "id")?.to_owned();
    util::required_str(&note, "folderId")?;
    for flag in ["isPinned", "isLocked", "isQuickNote", "isDeleted"] {
        if note.get(flag).is_none() { note[flag] = Value::Bool(false); }
    }
    for field in ["createdAt", "updatedAt"] {
        if note.get(field).is_none() { note[field] = json!(util::now()); }
    }
    if note.get("sortOrder").is_none() { note["sortOrder"] = json!(0); }
    if util::bool_or(&note, "isLocked", false) {
        note["encryptedPayload"] = record["encryptedPayload"].clone();
        note["salt"] = record["salt"].clone();
        note["document"] = Value::Null;
        note["plainText"] = json!("");
        note["snippet"] = json!("");
        note["tags"] = json!([]);
        note["thumbnailAttachmentId"] = Value::Null;
        if note.get("title").is_none() { note["title"] = json!(""); }
        for field in ["hasChecklist", "hasAttachments", "hasTables", "hasSketches", "hasLinks", "hasMath"] {
            note[field] = Value::Bool(false);
        }
        for field in ["wordCount", "characterCount"] { note[field] = json!(0); }
    } else {
        let metrics = document::analyze(&note["document"])?;
        let previous_thumbnail = note["thumbnailAttachmentId"].clone();
        util::merge_object(&mut note, &metrics)?;
        if !previous_thumbnail.is_null() {
            note["thumbnailAttachmentId"] = previous_thumbnail;
        }
        let owns_attachments = attachments.iter().any(|attachment| attachment["noteId"].as_str() == Some(id.as_str()));
        if owns_attachments { note["hasAttachments"] = Value::Bool(true); }
        note["encryptedPayload"] = Value::Null;
        note["salt"] = Value::Null;
    }
    Ok(note)
}

fn identifiers(records: &[Value]) -> Result<HashSet<String>> {
    records.iter().map(|record| util::required_str(record, "id").map(str::to_owned)).collect()
}

fn clear_missing_reference(value: &mut Value, field: &str, valid: &HashSet<String>) {
    if value[field].as_str().is_some_and(|id| !valid.contains(id)) {
        value[field] = Value::Null;
    }
}

fn restore_password(connection: &Connection, archive: &Value) -> Result<()> {
    let salt = codec::decode_data(&archive["masterPasswordSalt"], "masterPasswordSalt")?;
    let verifier = codec::decode_data(&archive["masterPasswordVerifier"], "masterPasswordVerifier")?;
    match (salt, verifier) {
        (Some(salt), Some(verifier)) if salt.len() == 16 && verifier.len() == 32 => {
            settings::set_metadata(connection, "master_password_salt", Some(&salt))?;
            settings::set_metadata(connection, "master_password_verifier", Some(&verifier))?;
            if let Some(hint) = archive["masterPasswordHint"].as_str().filter(|hint| !hint.is_empty()) {
                settings::set_metadata(connection, "master_password_hint", Some(hint.as_bytes()))?;
            }
        }
        (None, None) => {}
        _ => return Err(Error::Message("Backup master-password records are incomplete or malformed".into())),
    }
    Ok(())
}

fn restore_placements(connection: &Connection, archive: &Value) -> Result<()> {
    for placement in manifest::array(archive, "pageTreePlacements")? {
        let reference = &placement["reference"];
        let table = match util::required_str(reference, "kind")? {
            "notes" => "notes",
            "notion" => "block_pages",
            _ => return Err(Error::Message("Unknown page-tree kind in backup".into())),
        };
        let mut note_parent = None;
        let mut page_parent = None;
        if let Some(parent) = placement.get("parent").filter(|parent| !parent.is_null()) {
            let id = util::required_str(parent, "id")?;
            match util::required_str(parent, "kind")? {
                "notes" => note_parent = Some(id),
                "notion" => page_parent = Some(id),
                _ => return Err(Error::Message("Unknown page-tree parent kind in backup".into())),
            }
        }
        let changed = connection.execute(
            &format!("UPDATE {table} SET parent_note_id = ?1, parent_page_id = ?2, page_trash_root_id = ?3 WHERE id = ?4;"),
            params![note_parent, page_parent, util::optional_str(placement, "trashRootId"), util::required_str(reference, "id")?],
        )?;
        if changed != 1 {
            return Err(Error::Message("Backup page-tree placement refers to a missing entity".into()));
        }
    }
    Ok(())
}
