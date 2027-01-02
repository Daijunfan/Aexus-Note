//! Settings and metadata retain unknown fields for forward-compatible round trips.
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use crate::{util, Error, Result};

pub(crate) fn metadata(conn: &Connection, key: &str) -> Result<Option<Vec<u8>>> {
    Ok(conn
        .query_row("SELECT value FROM metadata WHERE key=?1", [key], |row| row.get(0))
        .optional()?)
}

pub(crate) fn set_metadata(conn: &Connection, key: &str, value: Option<&[u8]>) -> Result<()> {
    if let Some(value) = value {
        conn.execute(
            "INSERT INTO metadata(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            params![key, value],
        )?;
    } else {
        conn.execute("DELETE FROM metadata WHERE key=?1", [key])?;
    }
    Ok(())
}

pub(crate) fn defaults() -> Value {
    json!({
        "appearance":"light", "accentColorHex":"#E5A900",
        "defaultSort":"dateEdited", "sortDirection":"descending", "groupByDate":true,
        "newNoteStartsWith":"body", "defaultFontSize":18.0, "zoomScale":1.0,
        "sortCheckedItemsToBottom":false, "enableMarkdownShortcuts":true,
        "enableMathNotes":true, "showWordCountBar":true,
        "useBiometricsForLockedNotes":true, "autoLockMinutes":5,
        "taskCompletionGraceDelay":0.0, "language":"system"
    })
}

pub(crate) fn load(conn: &Connection) -> Result<Value> {
    let mut value = defaults();
    if let Some(bytes) = metadata(conn, "app_settings_json")? {
        let Ok(stored) = serde_json::from_slice::<Value>(&bytes) else { return Ok(value); };
        if util::merge_object(&mut value, &stored).is_err() { return Ok(defaults()); }
    }
    if normalize(&mut value).is_err() { return Ok(defaults()); }
    Ok(value)
}

fn normalize(value: &mut Value) -> Result<()> {
    let fallback = defaults();
    if let Some(fields) = fallback.as_object() {
        for (key,default) in fields {
            if value[key].is_null() { value[key] = default.clone(); }
            let valid = match default {
                Value::Bool(_) => value[key].is_boolean(),
                Value::String(_) => value[key].is_string(),
                Value::Number(_) if key == "autoLockMinutes" => value[key].as_i64().is_some(),
                Value::Number(_) => value[key].as_f64().is_some_and(f64::is_finite),
                _ => true,
            };
            if !valid { return Err(Error::Message(format!("Invalid settings field: {key}"))); }
        }
    }
    let appearance = value["appearance"].as_str().unwrap_or("light");
    if !["system", "light", "dark"].contains(&appearance) {
        return Err(Error::Message("Unknown appearance".into()));
    }
    let zoom = value["zoomScale"].as_f64().unwrap_or(1.0);
    value["zoomScale"] = json!((zoom.clamp(0.7, 2.0) * 100.0).round() / 100.0);
    Ok(())
}

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    match operation {
        "settings.get" => load(conn),
        "settings.resolvedLanguage" => {
            let english = crate::localization::is_english(conn, &Value::Null)?;
            Ok(json!({"language": if english { "en" } else { "zhHans" }}))
        }
        "settings.update" => {
            let mut current = load(conn)?;
            util::merge_object(&mut current, payload.get("settings").unwrap_or(payload))?;
            normalize(&mut current)?;
            set_metadata(conn, "app_settings_json", Some(&serde_json::to_vec(&current)?))?;
            Ok(current)
        }
        _ => Err(Error::Message(format!("Unknown settings operation: {operation}"))),
    }
}
