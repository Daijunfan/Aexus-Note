//! Settings imports are new workspaces. Unlike database.import, this operation
//! never uses SQLite's backup API against the currently open workspace.
use std::path::Path;

use rusqlite::Connection;
use serde_json::{json, Value};

use super::sqlite;
use crate::{database, AexusStore, Error, ImportFileId, Result};

mod attachments;
mod content;
mod layout;
mod schema;

/// A verified workspace that has not yet been selected by the native client.
/// Dropping this value closes SQLite before removing the private directory.
#[must_use = "commit after publishing the workspace selection, or drop to discard the copy"]
pub struct PendingImport {
    // Fields drop in declaration order. In particular, Windows must release the
    // database and its WAL handles before the layout guard removes the files.
    store: AexusStore,
    summary: Value,
    layout: layout::Layout,
}

impl PendingImport {
    pub fn store(&self) -> &AexusStore { &self.store }

    pub fn summary(&self) -> &Value { &self.summary }

    /// Compare this identity with the original picker token before committing.
    pub fn source_id(&self) -> &ImportFileId { self.layout.source.id() }

    /// No fallible work remains once the native selection has been persisted.
    pub fn commit(self) -> (AexusStore, Value) {
        self.layout.retain();
        (self.store, self.summary)
    }
}

pub(crate) fn import_isolated(
    conn: &Connection, source: &Path, managed_root: &Path,
) -> Result<PendingImport> {
    let layout = layout::Layout::allocate(conn, source, managed_root)?;
    match prepare(&layout, managed_root) {
        Ok((store, summary)) => Ok(PendingImport { store, summary, layout }),
        Err(error) => Err(layout.abort(error)),
    }
}

fn prepare(layout: &layout::Layout, managed_root: &Path) -> Result<(AexusStore, Value)> {
    let path = layout.directory.join("AexusNotes.sqlite");
    let attachments = layout.directory.join("Attachments");
    if path.to_str().is_none() || layout.source.path().to_str().is_none() {
        return Err(Error::Message("Imported workspace paths must be valid UTF-8".into()));
    }
    layout.source.snapshot(&path)?;
    // A normal open may create missing tables. Validate the untouched copy first.
    schema::validate(&path)?;
    let mut staged = sqlite::prepare(&path)?;
    content::validate(&staged)?;
    let copied = attachments::copy(&mut staged, &layout.attachments, &attachments)?;
    let count: i64 = staged.query_row("SELECT COUNT(*) FROM notes", [], |row| row.get(0))?;
    drop(staged);

    let store = AexusStore::open_managed_import(&path, managed_root)?;
    layout.source.verify()?;
    let summary = json!({
        "imported": true, "sourcePath": layout.source.path(), "path": path,
        "workspacePath": layout.directory, "attachmentsPath": attachments,
        "schemaVersion": database::SCHEMA_VERSION, "noteCount": count, "attachmentFiles": copied,
    });
    Ok((store, summary))
}
