//! The v5 migration projects legacy system reminders into note checklist paragraphs.
//! The caller owns one transaction spanning DDL, conversion, and version update.
//! As in the original v5 migration, reminder-only custom properties are projected into categories.
use std::collections::BTreeMap;

use rusqlite::{params, Connection, OptionalExtension, Row};
use serde::Deserialize;
use serde_json::{json, Value};

use super::{reminder_categories::Categories, reminder_documents};
use crate::{document, notes, util, Error, Result};

pub(super) struct Reminder {
    pub(super) id: String,
    pub(super) database_id: String,
    pub(super) title: String,
    pub(super) notes: String,
    pub(super) is_completed: bool,
    completed_at: Option<f64>,
    due_date: Option<f64>,
    has_time: bool,
    priority: i64,
    is_flagged: bool,
    subtasks_json: String,
    pub(super) property_values_json: String,
    linked_note_id: Option<String>,
    pub(super) linked_checklist_item_id: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Subtask {
    pub(super) title: String,
    pub(super) is_completed: bool,
    sort_order: i64,
}

impl Reminder {
    fn from_row(row: &Row<'_>) -> rusqlite::Result<Self> {
        Ok(Self {
            id: row.get(0)?, database_id: row.get(1)?, title: row.get(2)?,
            notes: row.get(3)?, is_completed: row.get(4)?, completed_at: row.get(5)?,
            due_date: row.get(6)?, has_time: row.get(7)?, priority: row.get(8)?,
            is_flagged: row.get(9)?, subtasks_json: row.get(10)?,
            property_values_json: row.get(11)?, linked_note_id: row.get(12)?,
            linked_checklist_item_id: row.get(13)?,
        })
    }

    pub(super) fn subtasks(&self) -> Result<Vec<Subtask>> {
        let mut subtasks: Vec<Subtask> = serde_json::from_str(&self.subtasks_json)
            .map_err(|error| Error::Message(format!("Invalid subtasks in reminder {}: {error}", self.id)))?;
        subtasks.sort_by_key(|subtask| subtask.sort_order);
        Ok(subtasks)
    }

    fn metadata(&self, category_id: Option<String>, timestamp: f64) -> Value {
        let priority = if (0..=3).contains(&self.priority) { self.priority } else { 0 };
        let mut metadata = json!({
            "hasTime": self.has_time, "priority": priority, "isFlagged": self.is_flagged,
        });
        if let Some(category_id) = category_id {
            metadata["categoryId"] = Value::String(category_id);
        }
        if let Some(due_date) = self.due_date {
            metadata["dueDate"] = json!(due_date);
        }
        if self.is_completed {
            metadata["completedAt"] = json!(self.completed_at.unwrap_or(timestamp));
        }
        metadata
    }
}

struct LinkedNote {
    id: String,
    items: Vec<(Reminder, Value)>,
}

pub(super) fn migrate(connection: &Connection) -> Result<()> {
    let timestamp = util::now();
    let databases = system_databases(connection)?;
    if !databases.is_empty() {
        let mut categories = Categories::load(connection, &databases)?;
        let mut standalone = Vec::new();
        let mut linked = Vec::<LinkedNote>::new();
        let mut linked_indices = BTreeMap::<String, usize>::new();

        for (database_id, _) in &databases {
            for item in database_items(connection, database_id)? {
                let category_id = categories.resolve(connection, &item, timestamp)?;
                let metadata = item.metadata(category_id, timestamp);
                let note_id = match &item.linked_note_id {
                    Some(id) => connection.query_row(
                        "SELECT id FROM notes WHERE UPPER(id) = UPPER(?1) AND is_locked = 0 LIMIT 1;",
                        [id], |row| row.get::<_, String>(0),
                    ).optional()?,
                    None => None,
                };
                if let Some(note_id) = note_id {
                    let index = *linked_indices.entry(note_id.clone()).or_insert_with(|| {
                        linked.push(LinkedNote { id: note_id, items: Vec::new() });
                        linked.len() - 1
                    });
                    linked[index].items.push((item, metadata));
                } else {
                    standalone.push((item, metadata));
                }
            }
        }

        for LinkedNote { id: note_id, items } in linked {
            let bytes: Option<Vec<u8>> = connection.query_row(
                "SELECT CAST(document_json AS BLOB) FROM notes WHERE id = ?1 AND is_locked = 0;",
                [&note_id], |row| row.get(0),
            )?;
            let bytes = bytes.ok_or_else(|| Error::Message(format!(
                "Refused to replace missing document data in linked note {note_id}",
            )))?;
            let mut stored: Value = serde_json::from_slice(&bytes).map_err(|error| {
                Error::Message(format!("Invalid document in linked note {note_id}: {error}"))
            })?;
            document::analyze(&stored)?;
            for (item, metadata) in items {
                reminder_documents::merge(&mut stored, &item, &metadata)?;
            }
            reminder_documents::save(connection, &note_id, &stored, timestamp)?;
        }
        reminder_documents::create_standalone(connection, &standalone, timestamp)?;
        for (database_id, _) in &databases {
            connection.execute("DELETE FROM workspace_databases WHERE id = ?1;", [database_id])?;
        }
    }
    connection.execute(
        "UPDATE workspace_databases SET default_view = 'list' WHERE default_view = 'reminders';",
        [],
    )?;
    connection.execute("DELETE FROM metadata WHERE key = 'workspace.reminder_preferences.v1';", [])?;
    connection.execute("DELETE FROM note_tasks_index;", [])?;

    // Rebuild after every document conversion. Locked or deleted bodies never enter indexes.
    let mut statement = connection.prepare(
        "SELECT id FROM notes WHERE is_deleted = 0 AND is_locked = 0 ORDER BY created_at ASC;",
    )?;
    let rows = statement.query_map([], |row| row.get::<_, String>(0))?;
    let active_ids = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for id in active_ids {
        notes::refresh_indexes(connection, &id)?;
    }
    Ok(())
}

fn system_databases(connection: &Connection) -> Result<Vec<(String, String)>> {
    let mut statement = connection.prepare(
        "SELECT id, properties_json FROM workspace_databases WHERE is_system_reminders = 1 ORDER BY created_at ASC;",
    )?;
    let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
    let databases = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(databases)
}

fn database_items(connection: &Connection, database_id: &str) -> Result<Vec<Reminder>> {
    let mut statement = connection.prepare(
        "SELECT id, database_id, title, notes, is_completed, completed_at, due_date, has_time,
         priority, is_flagged, subtasks_json, property_values_json, linked_note_id, linked_checklist_item_id
         FROM workspace_items WHERE database_id = ?1
         ORDER BY is_completed ASC, sort_order ASC, created_at ASC;",
    )?;
    let rows = statement.query_map(params![database_id], Reminder::from_row)?;
    let items = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(items)
}
