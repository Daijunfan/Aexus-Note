//! SQLite connection setup. Versioned schema and data changes are atomic.
use std::{path::Path, time::Duration};

use rusqlite::{Connection, OpenFlags};

use crate::{Error, Result};

#[path = "migrations/mod.rs"]
mod migrations;

pub(crate) const SCHEMA_VERSION: i32 = 7;

pub(crate) fn open(path: &Path) -> Result<Connection> {
    if path.as_os_str().is_empty() {
        return Err(Error::Message("Database path must not be empty".into()));
    }
    let in_memory = path == Path::new(":memory:");
    if let Some(parent) = path.parent().filter(|parent| !in_memory && !parent.as_os_str().is_empty()) {
        std::fs::create_dir_all(parent)?;
    }

    // AexusStore serializes this connection. NOMUTEX must never be shared concurrently.
    let mut connection = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_WRITE
            | OpenFlags::SQLITE_OPEN_CREATE
            | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    connection.busy_timeout(Duration::from_millis(5_000))?;
    connection.set_prepared_statement_cache_capacity(128);

    // Refuse newer and unrelated files before changing their persistent journal mode.
    migrations::check_compatible(&connection)?;
    connection.pragma_update(None, "foreign_keys", true)?;
    let journal_mode: String =
        connection.query_row("PRAGMA journal_mode = WAL;", [], |row| row.get(0))?;
    if !in_memory && !journal_mode.eq_ignore_ascii_case("wal") {
        return Err(Error::Message(format!(
            "The database does not support WAL journaling (reported {journal_mode})"
        )));
    }
    connection.execute_batch(
        "PRAGMA synchronous = NORMAL;
         PRAGMA temp_store = MEMORY;
         PRAGMA cache_size = -32000;",
    )?;
    if !in_memory {
        // Matches the reference writer configuration when no separate reader pool is used.
        connection.execute_batch(
            "PRAGMA mmap_size = 268435456;
             PRAGMA wal_autocheckpoint = 1000;",
        )?;
    }
    migrations::apply(&mut connection)?;
    connection.flush_prepared_statement_cache();
    Ok(connection)
}
