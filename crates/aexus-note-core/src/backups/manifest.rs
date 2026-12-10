//! Portable .aexusbackup v2 manifest, readable by the original Swift implementation.
use std::{fs, path::Path};

use base64::{engine::general_purpose::STANDARD, Engine};
use rusqlite::Connection;
use serde_json::{json, Value};

use super::{codec, files};
use crate::{detached_assets, settings, util, Error, Result};

pub(super) const SNAPSHOT_FILE: &str = "database.sqlite";

pub(super) fn read(bundle: &Path) -> Result<Value> {
    let path = files::checked_file(bundle, Path::new("manifest.json"))?;
    let manifest: Value = serde_json::from_slice(&fs::read(path)?)?;
    let version = manifest["schemaVersion"].as_i64()
        .ok_or_else(|| Error::Message("Backup has no valid manifest schemaVersion".into()))?;
    if !(1..=2).contains(&version) {
        return Err(Error::Message(format!("Unsupported backup manifest version {version}")));
    }
    if !manifest["exportedAt"].as_f64().is_some_and(f64::is_finite) {
        return Err(Error::Message("Backup has no valid manifest exportedAt date".into()));
    }
    for field in ["folders", "notes", "smartFolders", "attachments", "links", "versions", "templates"] {
        if !manifest[field].is_array() {
            return Err(Error::Message(format!("Backup is missing its {field} array")));
        }
    }
    if !manifest["settings"].is_object() {
        return Err(Error::Message("Backup settings must be an object".into()));
    }
    Ok(manifest)
}

pub(super) fn array<'a>(manifest: &'a Value, field: &str) -> Result<&'a [Value]> {
    match manifest.get(field) {
        None | Some(Value::Null) => Ok(&[]),
        Some(Value::Array(items)) => Ok(items),
        Some(_) => Err(Error::Message(format!("Backup field {field} must be an array"))),
    }
}

pub(super) fn export(connection: &Connection) -> Result<Value> {
    let mut manifest = json!({
        "schemaVersion": 2,
        "exportedAt": util::now(),
        "settings": settings::load(connection)?,
        "links": codec::rows(connection, "note_links")?,
        "detachedAttachments": detached_assets::all(connection)?,
        "sqliteSnapshot": {"file": SNAPSHOT_FILE, "schemaVersion": 7},
    });
    for (field, table) in codec::ENTITIES {
        manifest[*field] = Value::Array(codec::rows(connection, table)?);
    }
    let mut notes = codec::rows(connection, "notes")?;
    let placements = placements(&notes, array(&manifest, "blockPages")?)?;
    let mut records = Vec::with_capacity(notes.len());
    for mut note in notes.drain(..) {
        let object = note.as_object_mut().ok_or_else(|| Error::Message("Invalid stored note".into()))?;
        let encrypted_payload = object.remove("encryptedPayload").unwrap_or(Value::Null);
        let salt = object.remove("salt").unwrap_or(Value::Null);
        if object.get("isLocked").and_then(Value::as_bool).unwrap_or(false) {
            object.insert("document".into(), json!({"schemaVersion": 1, "segments": []}));
        }
        records.push(json!({"note": note, "encryptedPayload": encrypted_payload, "salt": salt}));
    }
    manifest["notes"] = Value::Array(records);
    manifest["pageTreePlacements"] = Value::Array(placements);

    let databases = array(&manifest, "workspaceDatabases")?;
    let configs = databases.iter().filter_map(|database| {
        let id = database["id"].as_str()?;
        Some((id.to_owned(), database["advancedConfig"].clone()))
    }).collect::<Vec<_>>();
    let parents = databases.iter().filter_map(|database| {
        Some((database["id"].as_str()?.to_owned(), Value::String(database["parentPageId"].as_str()?.to_owned())))
    }).collect::<Vec<_>>();
    manifest["databaseAdvancedConfigs"] = codec::swift_dictionary(configs);
    manifest["databaseParentPageIds"] = codec::swift_dictionary(parents);
    // Swift UUID dictionaries are encoded as alternating arrays, including custom properties.
    if let Some(items) = manifest["workspaceItems"].as_array_mut() {
        for item in items {
            item["propertyValues"] = codec::swift_dictionary(codec::dictionary(&item["propertyValues"])?);
        }
    }
    for (key, field) in [
        ("master_password_salt", "masterPasswordSalt"),
        ("master_password_verifier", "masterPasswordVerifier"),
    ] {
        if let Some(bytes) = settings::metadata(connection, key)? {
            manifest[field] = Value::String(STANDARD.encode(bytes));
        }
    }
    if let Some(bytes) = settings::metadata(connection, "master_password_hint")? {
        manifest["masterPasswordHint"] = Value::String(String::from_utf8(bytes)
            .map_err(|_| Error::Message("Master password hint is not valid UTF-8".into()))?);
    }
    Ok(manifest)
}

pub(super) fn summary(manifest: &Value, path: &Path) -> Result<Value> {
    let mut counts = serde_json::Map::new();
    for field in ["folders", "notes", "attachments", "detachedAttachments", "templates", "workspaceDatabases",
        "workspaceItems", "drawioDiagrams", "blockPages", "mindMapDocuments", "topologyMaps", "versions", "entityCrossLinks"] {
        counts.insert(field.into(), Value::from(array(manifest, field)?.len()));
    }
    Ok(json!({
        "path": path, "schemaVersion": manifest["schemaVersion"],
        "exportedAt": manifest["exportedAt"], "counts": counts,
        "noteCount": array(manifest, "notes")?.len(),
        "attachmentCount": array(manifest, "attachments")?.len() + array(manifest, "detachedAttachments")?.len(),
        "hasSQLiteSnapshot": manifest["sqliteSnapshot"]["file"].as_str() == Some(SNAPSHOT_FILE)
            && path.join(SNAPSHOT_FILE).is_file(),
    }))
}

fn placements(notes: &[Value], pages: &[Value]) -> Result<Vec<Value>> {
    let mut placements = Vec::with_capacity(notes.len() + pages.len());
    for (kind, records) in [("notes", notes), ("notion", pages)] {
        for record in records {
            let id = util::required_str(record, "id")?;
            let parent = if let Some(id) = record["parentNoteId"].as_str() {
                json!({"kind": "notes", "id": id})
            } else if let Some(id) = record["parentPageId"].as_str() {
                json!({"kind": "notion", "id": id})
            } else { Value::Null };
            placements.push(json!({
                "reference": {"kind": kind, "id": id},
                "parent": parent,
                "trashRootId": record["pageTrashRootId"],
            }));
        }
    }
    Ok(placements)
}
