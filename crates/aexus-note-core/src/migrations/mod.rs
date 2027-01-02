//! Schema evolution follows the original SQLite layout, including v5 reminder data.
use rusqlite::{params, Connection, TransactionBehavior};

use super::SCHEMA_VERSION;
use crate::{Error, Result};

mod reminder_categories;
mod reminder_documents;
mod reminders;
mod validate;

struct ExistingDatabase {
    version: i32,
    is_new: bool,
}

struct AddedColumn {
    table: &'static str,
    name: &'static str,
    declaration: &'static str,
    since: i32,
}

const ADDED_COLUMNS: &[AddedColumn] = &[
    AddedColumn {
        table: "notes", name: "sort_order",
        declaration: "INTEGER NOT NULL DEFAULT 0", since: 3,
    },
    AddedColumn {
        table: "workspace_databases", name: "folder_id",
        declaration: "TEXT REFERENCES folders(id) ON DELETE SET NULL", since: 5,
    },
    AddedColumn {
        table: "workspace_databases", name: "advanced_config_json",
        declaration: "TEXT NOT NULL DEFAULT '{}'", since: 6,
    },
    AddedColumn {
        table: "workspace_databases", name: "parent_page_id",
        declaration: "TEXT", since: 6,
    },
    AddedColumn {
        table: "notes", name: "parent_note_id",
        declaration: "TEXT REFERENCES notes(id) ON DELETE SET NULL", since: 7,
    },
    AddedColumn {
        table: "notes", name: "parent_page_id",
        declaration: "TEXT REFERENCES block_pages(id) ON DELETE SET NULL", since: 7,
    },
    AddedColumn {
        table: "notes", name: "page_trash_root_id",
        declaration: "TEXT", since: 7,
    },
    AddedColumn {
        table: "block_pages", name: "parent_note_id",
        declaration: "TEXT REFERENCES notes(id) ON DELETE SET NULL", since: 7,
    },
    AddedColumn {
        table: "block_pages", name: "page_trash_root_id",
        declaration: "TEXT", since: 7,
    },
    AddedColumn {
        table: "workspace_databases", name: "parent_note_id",
        declaration: "TEXT REFERENCES notes(id) ON DELETE SET NULL", since: 0,
    },
    // This source addition did not bump user_version, so it is also ensured for v7 files.
    AddedColumn {
        table: "drawio_diagrams", name: "pad_folder_id",
        declaration: "TEXT REFERENCES drawio_folders(id) ON DELETE SET NULL", since: 0,
    },
    AddedColumn {
        table: "drawio_diagrams", name: "parent_diagram_id",
        declaration: "TEXT REFERENCES drawio_diagrams(id) ON DELETE SET NULL", since: 0,
    },
    AddedColumn {
        table: "drawio_diagrams", name: "pad_kind",
        declaration: "TEXT NOT NULL DEFAULT 'drawio'", since: 0,
    },
    AddedColumn {
        table: "drawio_diagrams", name: "diagram_type",
        declaration: "TEXT", since: 0,
    },
    AddedColumn {
        table: "drawio_diagrams", name: "code_source",
        declaration: "TEXT", since: 0,
    },
    AddedColumn {
        table: "drawio_diagrams", name: "paired_note_id",
        declaration: "TEXT REFERENCES notes(id) ON DELETE SET NULL", since: 0,
    },
    AddedColumn {
        table: "topology_maps", name: "parent_map_id",
        declaration: "TEXT REFERENCES topology_maps(id) ON DELETE SET NULL", since: 0,
    },
    AddedColumn {
        table: "topology_maps", name: "map_kind",
        declaration: "TEXT NOT NULL DEFAULT 'topology'", since: 0,
    },
    AddedColumn {
        table: "topology_maps", name: "mindmap_json",
        declaration: "TEXT", since: 0,
    },
    AddedColumn {
        table: "pad_element_bindings", name: "deleted_at",
        declaration: "REAL", since: 0,
    },
];

pub(super) fn check_compatible(connection: &Connection) -> Result<()> {
    inspect(connection).map(|_| ())
}

fn inspect(connection: &Connection) -> Result<ExistingDatabase> {
    let version: i32 = connection.pragma_query_value(None, "user_version", |row| row.get(0))?;
    if !(0..=SCHEMA_VERSION).contains(&version) {
        return Err(Error::Message(format!(
            "Unsupported database schema version {version}; supported versions are 0 through {SCHEMA_VERSION}"
        )));
    }
    let has_notes: bool = connection.query_row(
        "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'notes');",
        [], |row| row.get(0),
    )?;
    if !has_notes {
        let user_tables: i64 = connection.query_row(
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%';",
            [], |row| row.get(0),
        )?;
        if version != 0 || user_tables != 0 {
            return Err(Error::Message(
                "The selected file is not a recognized Aexus Notes database".into(),
            ));
        }
    }
    Ok(ExistingDatabase { version, is_new: !has_notes })
}

pub(super) fn apply(connection: &mut Connection) -> Result<()> {
    let transaction = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
    // Re-read after acquiring the write transaction in case another process migrated first.
    let existing = inspect(&transaction)?;
    for sql in [
        include_str!("../schema/base.sql"),
        include_str!("../schema/workspace.sql"),
        include_str!("../schema/drawio.sql"),
        include_str!("../schema/tasks.sql"),
        include_str!("../schema/pages.sql"),
        include_str!("../schema/topology.sql"),
    ] {
        transaction.execute_batch(sql)?;
    }
    for column in ADDED_COLUMNS {
        ensure_column(&transaction, column, existing.version)?;
    }
    transaction.execute_batch(include_str!("../schema/indexes.sql"))?;
    validate::schema(&transaction)?;

    // All final columns exist before repository helpers participate in the old data migration.
    if existing.version < 5 && !existing.is_new {
        reminders::migrate(&transaction)?;
    }
    if transaction.execute(
        "INSERT OR IGNORE INTO metadata(key,value) VALUES('subpage_inline_links_migrated_v1',x'31')", [],
    )? == 1 {
        crate::page_tree::migrate_subpage_links(&transaction)?;
    }
    if transaction.execute(
        "INSERT OR IGNORE INTO metadata(key,value) VALUES('subpage_inline_links_math_format_v2',x'31')", [],
    )? == 1 {
        crate::page_tree::migrate_subpage_link_titles(&transaction)?;
    }
    if existing.version < SCHEMA_VERSION {
        transaction.pragma_update(None, "user_version", SCHEMA_VERSION)?;
    }
    transaction.commit()?;
    Ok(())
}

fn ensure_column(connection: &Connection, column: &AddedColumn, version: i32) -> Result<()> {
    let present: bool = connection.query_row(
        "SELECT EXISTS(SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2);",
        params![column.table, column.name], |row| row.get(0),
    )?;
    if present {
        return Ok(());
    }
    if column.since != 0 && version >= column.since {
        return Err(Error::Message(format!(
            "Schema version {version} is missing required column {}.{}",
            column.table, column.name,
        )));
    }
    // These identifiers and declarations are private constants, never caller-provided strings.
    connection.execute_batch(&format!(
        "ALTER TABLE {} ADD COLUMN {} {};",
        column.table, column.name, column.declaration,
    ))?;
    Ok(())
}
