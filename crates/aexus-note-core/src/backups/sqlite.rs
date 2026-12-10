//! SQLite's online backup API copies WAL state without ever migrating the source file.
use std::{path::Path, thread, time::{Duration, Instant}};

use rusqlite::{backup::{Backup, StepResult}, config::DbConfig, Connection, OpenFlags, TransactionBehavior};

use super::{privacy, readonly_vfs, source_uri};
use crate::{database, Error, Result};

pub(super) fn source(path: &Path) -> Result<Connection> {
    let uri = source_uri::checked(path)?;
    let connection = Connection::open_with_flags_and_vfs(
        uri, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX | OpenFlags::SQLITE_OPEN_URI,
        readonly_vfs::name()?,
    )?;
    // Close must not checkpoint, truncate, or remove the selected source's sidecars.
    connection.set_db_config(DbConfig::SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, true)?;
    connection.busy_timeout(Duration::from_millis(5_000))?;
    connection.pragma_update(None, "query_only", true)?;
    // Hold one consistent read snapshot for the entire online backup operation.
    connection.execute_batch("BEGIN DEFERRED;")?;
    let _: i32 = connection.pragma_query_value(None, "user_version", |row| row.get(0))?;
    Ok(connection)
}

pub(super) fn copy(source: &Connection, destination: &mut Connection) -> Result<()> {
    if !destination.is_autocommit() {
        return Err(Error::Message("SQLite backup destination must not have an active transaction".into()));
    }
    let backup = Backup::new(source, destination)?;
    let mut blocked_since = None;
    loop {
        match backup.step(256)? {
            StepResult::Done => return Ok(()),
            StepResult::More => blocked_since = None,
            StepResult::Busy | StepResult::Locked => {
                let start = blocked_since.get_or_insert_with(Instant::now);
                if start.elapsed() >= Duration::from_secs(5) {
                    return Err(Error::Message("Database remained busy during SQLite backup".into()));
                }
                thread::sleep(Duration::from_millis(10));
            }
            _ => return Err(Error::Message("Unexpected SQLite backup status".into())),
        }
    }
}

pub(super) fn prepare(path: &Path) -> Result<Connection> {
    let mut connection = database::open(path)?;
    let transaction = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
    privacy::scrub(&transaction)?;
    validate(&transaction)?;
    transaction.commit()?;
    Ok(connection)
}

pub(super) fn validate(connection: &Connection) -> Result<()> {
    let version: i32 = connection.pragma_query_value(None, "user_version", |row| row.get(0))?;
    if version != database::SCHEMA_VERSION {
        return Err(Error::Message(format!("Expected schema 7, found {version}")));
    }
    let integrity: String = connection.query_row("PRAGMA quick_check;", [], |row| row.get(0))?;
    if integrity != "ok" {
        return Err(Error::Message(format!("Backup database failed its integrity check: {integrity}")));
    }
    let mut statement = connection.prepare("PRAGMA foreign_key_check;")?;
    let mut rows = statement.query([])?;
    if let Some(row) = rows.next()? {
        let table: String = row.get(0)?;
        return Err(Error::Message(format!("Backup contains a broken foreign key in {table}")));
    }
    Ok(())
}

pub(super) fn make_standalone(connection: &Connection) -> Result<()> {
    let busy: i64 = connection.query_row("PRAGMA wal_checkpoint(TRUNCATE);", [], |row| row.get(0))?;
    if busy != 0 {
        return Err(Error::Message("Unable to checkpoint the backup snapshot".into()));
    }
    let mode: String = connection.query_row("PRAGMA journal_mode = DELETE;", [], |row| row.get(0))?;
    if !mode.eq_ignore_ascii_case("delete") {
        return Err(Error::Message("Unable to finalize a standalone SQLite snapshot".into()));
    }
    Ok(())
}
