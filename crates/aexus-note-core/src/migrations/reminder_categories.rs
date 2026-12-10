//! Category recovery for the pre-v5 system-reminders databases.
use std::collections::BTreeMap;

use rusqlite::{params, Connection};
use serde_json::Value;

use super::reminders::Reminder;
use crate::{util, Error, Result};

#[derive(Clone)]
struct CategoryOption {
    label: String,
    color: Option<String>,
}

pub(super) struct Categories {
    ids_by_name: BTreeMap<String, String>,
    options_by_database: BTreeMap<String, BTreeMap<String, CategoryOption>>,
    next_sort_order: i64,
}

impl Categories {
    pub(super) fn load(connection: &Connection, databases: &[(String, String)]) -> Result<Self> {
        let mut statement = connection.prepare(
            "SELECT id, name FROM task_categories ORDER BY sort_order ASC, created_at ASC;",
        )?;
        let rows = statement.query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
        })?;
        let mut ids_by_name = BTreeMap::new();
        for row in rows {
            let (id, name) = row?;
            ids_by_name.insert(name.to_lowercase(), id);
        }
        let next_sort_order = connection.query_row(
            "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM task_categories;",
            [], |row| row.get(0),
        )?;
        let mut options_by_database = BTreeMap::new();
        for (id, raw) in databases {
            let parsed: Value = serde_json::from_str(raw)?;
            let schemas = parsed.as_array().ok_or_else(|| {
                Error::Message(format!("Invalid reminder property schema in database {id}"))
            })?;
            let mut selects: Vec<&Value> = schemas.iter()
                .filter(|schema| schema.get("type").and_then(Value::as_str) == Some("select"))
                .collect();
            selects.sort_by_key(|schema| {
                !schema.get("name").and_then(Value::as_str).unwrap_or("").to_lowercase().contains("category")
            });
            let mut options = BTreeMap::new();
            for schema in selects {
                if let Some(values) = schema.get("options").and_then(Value::as_array) {
                    for option in values {
                        let option_id = required_text(option, "id")?.to_uppercase();
                        let label = required_text(option, "label")?.to_owned();
                        let color = option.get("colorHex").and_then(Value::as_str).map(str::to_owned);
                        options.entry(option_id).or_insert(CategoryOption { label, color });
                    }
                }
            }
            options_by_database.insert(id.clone(), options);
        }
        Ok(Self { ids_by_name, options_by_database, next_sort_order })
    }

    pub(super) fn resolve(
        &mut self, connection: &Connection, item: &Reminder, timestamp: f64,
    ) -> Result<Option<String>> {
        let selected = self.selected_option(item)?;
        if let Some(option) = selected.filter(|option| !option.label.trim().is_empty()) {
            return self.ensure(connection, option.label.trim(), option.color.as_deref(), timestamp).map(Some);
        }
        match title_category(&item.title) {
            Some(name) => self.ensure(connection, &name, None, timestamp).map(Some),
            None => Ok(None),
        }
    }

    fn selected_option(&self, item: &Reminder) -> Result<Option<CategoryOption>> {
        let Some(options) = self.options_by_database.get(&item.database_id) else {
            return Ok(None);
        };
        let raw = item.property_values_json.trim();
        if raw.is_empty() {
            return Ok(None);
        }
        let values: Value = serde_json::from_str(raw)?;
        let candidates: Vec<&Value> = match &values {
            Value::Object(properties) => properties.values().collect(),
            Value::Array(properties) if properties.as_chunks::<2>().1.is_empty() => {
                // Swift Dictionary<UUID, PropertyValue> uses alternating key/value entries.
                properties.as_chunks::<2>().0.iter().map(|pair| &pair[1]).collect()
            }
            _ => return Err(Error::Message(format!(
                "Invalid property values in legacy reminder {}", item.id,
            ))),
        };
        Ok(candidates.into_iter().find_map(|value| {
            let id = value.get("select")?.get("_0")?.as_str()?.to_uppercase();
            options.get(&id).cloned()
        }))
    }

    fn ensure(
        &mut self, connection: &Connection, name: &str, preferred_color: Option<&str>, timestamp: f64,
    ) -> Result<String> {
        let key = name.to_lowercase();
        if let Some(id) = self.ids_by_name.get(&key) {
            return Ok(id.clone());
        }
        let (icon, color) = category_style(name, preferred_color, self.next_sort_order);
        let id = util::new_id();
        connection.execute(
            "INSERT INTO task_categories (id, name, icon, color_hex, sort_order, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6);",
            params![id, name, icon, color, self.next_sort_order, timestamp],
        )?;
        self.next_sort_order = self.next_sort_order.checked_add(1).ok_or_else(|| {
            Error::Message("Task category sort order overflow".into())
        })?;
        self.ids_by_name.insert(key, id.clone());
        Ok(id)
    }
}

fn required_text<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    value.get(key).and_then(Value::as_str).ok_or_else(|| {
        Error::Message(format!("Invalid legacy category option field {key}"))
    })
}

fn title_category(title: &str) -> Option<String> {
    let mut parts = title.split('-');
    let first = parts.next()?.trim();
    let second = parts.next()?.trim();
    parts.next()?;
    (!first.is_empty() && !second.is_empty()).then(|| format!("{first}-{second}"))
}

fn category_style<'a>(
    name: &str, preferred_color: Option<&'a str>, sort_order: i64,
) -> (&'static str, &'a str) {
    const PALETTE: [(&str, &str); 8] = [
        ("folder.badge.gearshape", "#007AFF"), ("sparkles", "#5856D6"),
        ("hammer.fill", "#FF9500"), ("bolt.shield.fill", "#34C759"),
        ("star.fill", "#AF52DE"), ("flag.fill", "#FF2D55"),
        ("bookmark.fill", "#00C7BE"), ("tray.full.fill", "#E5A900"),
    ];
    match name {
        "网页端-Research" => ("sparkles", "#5856D6"),
        "网页端-Eng" => ("hammer.fill", "#007AFF"),
        "Anti-Eng" => ("bolt.shield.fill", "#FF9500"),
        _ => {
            let lower = name.to_lowercase();
            if lower.contains("research") {
                ("sparkles", preferred_color.unwrap_or("#5856D6"))
            } else if lower.contains("anti") || lower.contains("security") {
                ("bolt.shield.fill", preferred_color.unwrap_or("#FF9500"))
            } else if lower.contains("eng") || lower.contains("dev") {
                ("hammer.fill", preferred_color.unwrap_or("#007AFF"))
            } else {
                let index = (sort_order.unsigned_abs() % PALETTE.len() as u64) as usize;
                let (icon, color) = PALETTE[index];
                (icon, preferred_color.unwrap_or(color))
            }
        }
    }
}
