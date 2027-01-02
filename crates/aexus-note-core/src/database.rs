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

fn sqlite_immutable_uri(path: &Path) -> String {
    let raw = path.to_string_lossy();
    let mut encoded = String::with_capacity(raw.len() + 24);
    encoded.push_str("file:");
    for ch in raw.chars() {
        match ch {
            '?' => encoded.push_str("%3F"),
            '#' => encoded.push_str("%23"),
            '%' => encoded.push_str("%25"),
            '\\' => encoded.push('/'),
            _ => encoded.push(ch),
        }
    }
    encoded.push_str("?immutable=1");
    encoded
}

/// Pure read-only SQLite open for sandboxed CLI queries.
/// Never creates directories, never toggles WAL journal_mode, and never runs write migrations.
/// Falls back to `immutable=1` URI if the directory is read-only and SQLite cannot create `-shm`.
pub(crate) fn open_readonly(path: &Path) -> Result<Connection> {
    if path.as_os_str().is_empty() {
        return Err(Error::Message("Database path must not be empty".into()));
    }
    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let open_attempt = Connection::open_with_flags(path, flags).and_then(|conn| {
        conn.busy_timeout(Duration::from_millis(5_000))?;
        conn.set_prepared_statement_cache_capacity(128);
        conn.execute_batch(
            "PRAGMA temp_store = MEMORY;
             PRAGMA cache_size = -32000;",
        )?;
        // Probe schema read so WAL-on-RO-dir `-shm` creation errors surface here for fallback.
        let _: i32 = conn.pragma_query_value(None, "user_version", |row| row.get(0))?;
        Ok(conn)
    });
    let connection = match open_attempt {
        Ok(conn) => conn,
        Err(_) => {
            let uri = sqlite_immutable_uri(path);
            let conn = Connection::open_with_flags(
                &uri,
                OpenFlags::SQLITE_OPEN_READ_ONLY
                    | OpenFlags::SQLITE_OPEN_URI
                    | OpenFlags::SQLITE_OPEN_NO_MUTEX,
            )?;
            conn.busy_timeout(Duration::from_millis(5_000))?;
            conn.set_prepared_statement_cache_capacity(128);
            conn.execute_batch(
                "PRAGMA temp_store = MEMORY;
                 PRAGMA cache_size = -32000;",
            )?;
            conn
        }
    };
    migrations::check_compatible(&connection)?;
    Ok(connection)
}
