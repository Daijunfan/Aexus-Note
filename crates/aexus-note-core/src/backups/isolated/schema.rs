//! Inspect the private, unmodified snapshot before normal open can repair missing tables.
use std::{collections::BTreeMap, path::Path};

use rusqlite::{Connection, OpenFlags};

use crate::{database, Error, Result};

type Columns = Vec<(String, String, bool, i64, i64)>;
type ForeignKeys = Vec<(String, String, String, String, String)>;

pub(super) fn validate(path: &Path) -> Result<()> {
    // Only this private copy may need SQLite to create coordination files. The
    // untrusted schema is inspected before any DDL, migrations, or data repairs.
    let conn = Connection::open_with_flags(path,
        OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
    conn.pragma_update(None, "trusted_schema", false)?;
    conn.pragma_update(None, "query_only", true)?;
    let version: i32 = conn.pragma_query_value(None, "user_version", |row| row.get(0))?;
    if version != database::SCHEMA_VERSION {
        return Err(Error::Message(format!(
            "Compatible database import requires Aexus schema {}, found {version}", database::SCHEMA_VERSION,
        )));
    }
    let executable_schema: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type IN ('trigger','view'))", [], |row| row.get(0),
    )?;
    if executable_schema {
        return Err(Error::Message("The selected database contains unsupported triggers or views".into()));
    }
    // Compare structured schema metadata with a fresh in-memory v7 reference,
    // never execute a CREATE statement supplied by the imported database.
    let reference = database::open(Path::new(":memory:"))?;
    let incoming = tables(&conn)?;
    let expected = tables(&reference)?;
    if incoming.keys().ne(expected.keys()) {
        return Err(Error::Message("The selected database has missing or unsupported Aexus tables".into()));
    }
    for (table, definition) in &expected {
        let source = &incoming[table];
        if table == "notes_fts" {
            if compact(source) != compact(definition) {
                return Err(Error::Message("The selected database has an incompatible FTS5 definition".into()));
            }
        } else if compact(source).starts_with("createvirtualtable") {
            return Err(Error::Message(format!("Unexpected virtual table in Aexus database: {table}")));
        }
        let incoming_cols = columns(&conn, table)?;
        let expected_cols = columns(&reference, table)?;
        let incoming_fks = foreign_keys(&conn, table)?;
        let expected_fks = foreign_keys(&reference, table)?;
        if !compatible_columns(table, &incoming_cols, &expected_cols)
            || !compatible_foreign_keys(table, &incoming_fks, &expected_fks) {
            return Err(Error::Message(format!("Incompatible columns or foreign keys in Aexus table {table}")));
        }
    }
    let integrity: String = conn.query_row("PRAGMA integrity_check", [], |row| row.get(0))?;
    if integrity != "ok" {
        return Err(Error::Message(format!("Imported SQLite integrity check failed: {integrity}")));
    }
    // Every note must take exactly one of the two privacy validation paths.
    // SQLite's flexible typing would otherwise permit values such as 2 or 'x'
    // to bypass both the locked and the unlocked row predicates.
    let bad_flags: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM notes WHERE is_locked NOT IN (0,1) OR is_deleted NOT IN (0,1))",
        [], |row| row.get(0),
    )?;
    if bad_flags {
        return Err(Error::Message("Imported notes contain invalid lock or deletion flags".into()));
    }
    super::super::sqlite::validate(&conn)
}

fn tables(conn: &Connection) -> Result<BTreeMap<String, String>> {
    let mut statement = conn.prepare(
        "SELECT name,sql FROM sqlite_schema WHERE type='table' AND substr(name,1,7)<>'sqlite_' ORDER BY name",
    )?;
    let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

fn columns(conn: &Connection, table: &str) -> Result<Columns> {
    let mut statement = conn.prepare(
        "SELECT name,upper(type),[notnull],pk,hidden FROM pragma_table_xinfo(?1) ORDER BY name",
    )?;
    let rows = statement.query_map([table], |row| {
        Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?, row.get(4)?))
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

fn foreign_keys(conn: &Connection, table: &str) -> Result<ForeignKeys> {
    let mut statement = conn.prepare(
        "SELECT [from],[table],[to],on_update,on_delete FROM pragma_foreign_key_list(?1) ORDER BY 1,2,3,4,5",
    )?;
    let rows = statement.query_map([table], |row| {
        Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?, row.get(4)?))
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

fn is_additive_v7_column(table: &str, col: &str) -> bool {
    matches!(
        (table, col),
        ("drawio_diagrams", "pad_folder_id" | "parent_diagram_id" | "pad_kind" | "diagram_type" | "code_source" | "paired_note_id")
            | ("pad_element_bindings", "deleted_at")
            | ("workspace_databases", "parent_note_id")
            | ("topology_maps", "parent_map_id" | "map_kind" | "mindmap_json")
    )
}

fn compatible_columns(table: &str, incoming: &Columns, expected: &Columns) -> bool {
    if incoming == expected {
        return true;
    }
    // Every incoming column must match the reference definition, and any missing
    // column from an older v7 DB may only be an additive (since: 0) column.
    incoming.iter().all(|col| expected.contains(col))
        && expected
            .iter()
            .all(|col| incoming.contains(col) || is_additive_v7_column(table, &col.0))
}

fn compatible_foreign_keys(table: &str, incoming: &ForeignKeys, expected: &ForeignKeys) -> bool {
    if incoming == expected {
        return true;
    }
    incoming.iter().all(|fk| expected.contains(fk))
        && expected
            .iter()
            .all(|fk| incoming.contains(fk) || is_additive_v7_column(table, &fk.0))
}

fn compact(sql: &str) -> String {
    sql.chars().filter(|c| !c.is_ascii_whitespace() && !matches!(*c, '\'' | '"' | '`'))
        .map(|c| c.to_ascii_lowercase()).collect()
}
