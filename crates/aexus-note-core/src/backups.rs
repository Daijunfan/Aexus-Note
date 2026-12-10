//! Portable backup bundles and explicit SQLite imports share staged restoration.
use std::{path::{Path, PathBuf}, fs};

use rusqlite::Connection;
use serde_json::{json, Value};

use crate::{database, util, Error, Result};

mod codec;
mod files;
mod guard;
mod isolated;
mod legacy;
mod manifest;
mod privacy;
mod readonly_vfs;
mod source_copy;
mod source_uri;
mod sqlite;

pub(crate) use guard::same_database_file;
pub(crate) use isolated::import_isolated;
pub use isolated::PendingImport;

pub fn inspect_backup_manifest(path: &Path) -> Result<Value> {
    manifest::summary(&manifest::read(path)?, path)
}

pub(crate) fn execute(connection: &mut Connection, operation: &str, payload: &Value) -> Result<Value> {
    if !connection.is_autocommit() {
        return Err(Error::Message("Backup operations require an independent transaction boundary".into()));
    }
    let path = util::expanded_path(util::required_str(payload, "path")?)?;
    match operation {
        "backup.create" => create(connection, &path, util::bool_or(payload, "overwrite", false)),
        "backup.inspect" => inspect_backup_manifest(&path),
        "backup.restore" => restore(connection, &path),
        "database.import" => import(connection, &path, payload),
        _ => Err(Error::Message(format!("Unknown backup operation: {operation}"))),
    }
}

fn create(connection: &Connection, requested: &Path, overwrite: bool) -> Result<Value> {
    let bundle = if requested.extension().and_then(|extension| extension.to_str()) == Some("aexusbackup") {
        requested.to_path_buf()
    } else { requested.join("AexusNotes.aexusbackup") };
    let bundle = files::absolute(&bundle)?;
    let source_attachments = files::attachment_root(connection)?;
    if let Some(root) = &source_attachments {
        let root = files::absolute(root)?;
        if bundle.starts_with(&root) || root.starts_with(&bundle) {
            return Err(Error::Message("A backup bundle must be outside the live attachment directory".into()));
        }
    }
    if let Some(path) = connection.path().filter(|path| !path.is_empty() && *path != ":memory:") {
        if files::absolute(Path::new(path))?.starts_with(&bundle) {
            return Err(Error::Message("A backup bundle cannot contain the live database".into()));
        }
    }
    if bundle.exists() && !overwrite {
        return Err(Error::Message("Backup destination already exists; choose another path or set overwrite".into()));
    }
    let parent = bundle.parent().ok_or_else(|| Error::Message("Backup destination has no parent".into()))?;
    let staging = files::StagingDirectory::new(parent)?;
    let snapshot_path = staging.path().join(manifest::SNAPSHOT_FILE);
    copy_to_file(connection, &snapshot_path)?;
    let snapshot = sqlite::prepare(&snapshot_path)?;
    let archive = manifest::export(&snapshot)?;
    if let Some(root) = source_attachments {
        files::validate_references(&snapshot, &root)?;
        files::copy_tree(&root, &staging.path().join("Attachments"))?;
    }
    files::write_json(&staging.path().join("manifest.json"), &archive)?;
    sqlite::make_standalone(&snapshot)?;
    drop(snapshot);
    let mut result = manifest::summary(&archive, &bundle)?;
    result["hasSQLiteSnapshot"] = Value::Bool(true);
    result["databaseSchemaVersion"] = json!(database::SCHEMA_VERSION);
    staging.publish(&bundle, overwrite)?;
    Ok(result)
}

fn restore(connection: &mut Connection, bundle: &Path) -> Result<Value> {
    guard::restore(connection, bundle)?;
    let archive = manifest::read(bundle)?;
    let staging = files::StagingDirectory::new(&staging_parent(connection))?;
    let path = staging.path().join(manifest::SNAPSHOT_FILE);
    let mut staged = if archive.get("sqliteSnapshot").is_some() {
        if archive["sqliteSnapshot"]["file"].as_str() != Some(manifest::SNAPSHOT_FILE)
            || archive["sqliteSnapshot"]["schemaVersion"].as_i64() != Some(i64::from(database::SCHEMA_VERSION)) {
            return Err(Error::Message("Unsupported SQLite snapshot descriptor in backup".into()));
        }
        let source_path = files::checked_file(bundle, Path::new(manifest::SNAPSHOT_FILE))?;
        source_copy::snapshot(&source_path, &path)?;
        sqlite::prepare(&path)?
    } else {
        let mut staged = database::open(&path)?;
        legacy::restore(&mut staged, &archive)?;
        staged
    };
    let copied = files::restore_attachments(connection, &mut staged, &bundle.join("Attachments"))?;
    sqlite::validate(&staged)?;
    let result = json!({
        "restored": true, "path": bundle, "schemaVersion": database::SCHEMA_VERSION,
        "noteCount": manifest::array(&archive, "notes")?.len(), "attachmentFiles": copied,
    });
    // No fallible operation may follow a successful replacement: file rollback is tied to this result.
    sqlite::copy(&staged, connection)?;
    connection.flush_prepared_statement_cache();
    Ok(result)
}

fn import(connection: &mut Connection, path: &Path, payload: &Value) -> Result<Value> {
    let path = path.canonicalize()?;
    let source_attachments = match util::optional_str(payload, "attachmentsPath") {
        Some(path) => util::expanded_path(path)?,
        None => path.parent().unwrap_or_else(|| Path::new(".")).join("Attachments"),
    };
    guard::import(connection, &path, &source_attachments)?;
    let staging = files::StagingDirectory::new(&staging_parent(connection))?;
    let staged_path = staging.path().join(manifest::SNAPSHOT_FILE);
    source_copy::snapshot(&path, &staged_path)?;
    let mut staged = sqlite::prepare(&staged_path)?;
    let copied = files::restore_attachments(connection, &mut staged, &source_attachments)?;
    sqlite::validate(&staged)?;
    let count: i64 = staged.query_row("SELECT COUNT(*) FROM notes;", [], |row| row.get(0))?;
    let result = json!({
        "imported": true, "sourcePath": path, "schemaVersion": database::SCHEMA_VERSION,
        "noteCount": count, "attachmentFiles": copied,
    });
    sqlite::copy(&staged, connection)?;
    connection.flush_prepared_statement_cache();
    Ok(result)
}

fn copy_to_file(source: &Connection, destination: &Path) -> Result<()> {
    // Reserve a new private file; this helper must never truncate an existing database.
    let file = fs::OpenOptions::new().write(true).create_new(true).open(destination)?;
    drop(file);
    let mut target = Connection::open(destination)?;
    sqlite::copy(source, &mut target)
}

fn staging_parent(connection: &Connection) -> PathBuf {
    connection.path().filter(|path| !path.is_empty() && *path != ":memory:")
        .and_then(|path| Path::new(path).parent())
        .filter(|parent| !parent.as_os_str().is_empty())
        .map(Path::to_path_buf)
        .unwrap_or_else(std::env::temp_dir)
}
