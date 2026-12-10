use crate::args::GlobalArgs;
use crate::error::{CliError, Result};
use chrono::{DateTime, SecondsFormat, Utc};
use serde_json::{json, Value};
use std::io::Write;

pub struct Output {
    pub data: Value,
    pub text: Option<String>,
    pub representation: bool,
}

impl Output {
    pub fn data(data: Value) -> Self { Self { data, text: None, representation: false } }
    pub fn raw(data: Value, text: impl Into<String>) -> Self {
        Self { data, text: Some(text.into()), representation: false }
    }
    pub fn json(data: Value) -> Self { Self { data, text: None, representation: true } }
    pub fn named(data: Value, label: &str) -> Self {
        let text = format!("{}\t{}", data["id"].as_str().unwrap_or(""), data[label].as_str().unwrap_or(""));
        Self::raw(data, text)
    }

    pub fn emit(mut self, arguments: &GlobalArgs) -> Result<()> {
        format_dates(&mut self.data);
        let text = if arguments.json {
            serde_json::to_string_pretty(&json!({"ok":true,"data":self.data}))
                .map_err(|e| CliError::runtime(e.to_string()))?
        } else if arguments.quiet {
            return Ok(());
        } else if self.representation {
            serde_json::to_string_pretty(&self.data).map_err(|e| CliError::runtime(e.to_string()))?
        } else {
            self.text.unwrap_or_else(|| display_value(&self.data))
        };
        if text.is_empty() { return Ok(()); }
        write_stdout(&text)
    }
}

pub fn write_stdout(text: &str) -> Result<()> {
    let stdout = std::io::stdout();
    let mut writer = stdout.lock();
    writer.write_all(text.as_bytes()).and_then(|()| {
        if text.ends_with('\n') { Ok(()) } else { writer.write_all(b"\n") }
    }).map_err(|e| CliError::runtime(format!("Cannot write standard output: {e}")))
}

pub fn display_value(value: &Value) -> String {
    match value {
        Value::Null => String::new(),
        Value::String(text) => text.clone(),
        Value::Array(items) => items.iter().map(display_row).collect::<Vec<_>>().join("\n"),
        _ => serde_json::to_string_pretty(value).unwrap_or_else(|_| value.to_string()),
    }
}

fn display_row(value: &Value) -> String {
    let Some(object) = value.as_object() else { return display_value(value); };
    let id = object.get("id").and_then(Value::as_str);
    let label = object.get("title").or_else(|| object.get("name")).or_else(|| object.get("filename"))
        .or_else(|| object.get("tag")).and_then(Value::as_str);
    match (id, label) {
        (Some(id), Some(label)) => format!("{id}\t{label}"),
        (None, Some(label)) => label.to_owned(),
        _ => value.to_string(),
    }
}

/// Swift CLI encodes dates as ISO 8601; persistence and RPC retain epoch seconds.
pub fn format_dates(value: &mut Value) {
    match value {
        Value::Object(object) => {
            for (key, field) in object {
                if matches!(key.as_str(), "createdAt" | "updatedAt" | "deletedAt" | "completedAt" | "dueDate" | "exportedAt" | "lastOpenedAt") {
                    if let Some(seconds) = field.as_f64().filter(|s| s.is_finite()) {
                        if let Some(date) = DateTime::<Utc>::from_timestamp(seconds.floor() as i64, 0) {
                            *field = Value::String(date.to_rfc3339_opts(SecondsFormat::Secs, true));
                        }
                    }
                } else if key == "date" {
                    if let Some(date) = field.get_mut("_0") {
                        if let Some(seconds) = date.as_f64().filter(|s| s.is_finite()) {
                            if let Some(timestamp) = DateTime::<Utc>::from_timestamp(seconds.floor() as i64, 0) {
                                *date = Value::String(timestamp.to_rfc3339_opts(SecondsFormat::Secs, true));
                            }
                        }
                    }
                }
                format_dates(field);
            }
        }
        Value::Array(values) => values.iter_mut().for_each(format_dates),
        _ => {}
    }
}

pub fn emit_error(error: &CliError, json_output: bool, rpc: bool) {
    if json_output {
        let mut envelope=error.envelope();
        if !rpc {
            if let Some(object)=envelope.as_object_mut(){object.remove("data");}
            if error.details.is_none(){if let Some(object)=envelope["error"].as_object_mut(){object.remove("details");}}
        }
        let encoded=if rpc{envelope.to_string()}else{serde_json::to_string_pretty(&envelope).unwrap_or_else(|_|envelope.to_string())};
        let _ = write_stdout(&encoded);
    } else {
        let _ = writeln!(std::io::stderr().lock(), "{error}");
    }
}

pub fn swift_date(value: &Value) -> String {
    let timestamp=value.as_f64().filter(|seconds|seconds.is_finite())
        .and_then(|seconds|DateTime::<Utc>::from_timestamp(seconds.floor() as i64,0))
        .or_else(||value.as_str().and_then(|raw|DateTime::parse_from_rfc3339(raw).ok()).map(|date|date.with_timezone(&Utc)));
    timestamp.map(|date|date.format("%Y-%m-%d %H:%M:%S +0000").to_string())
        .unwrap_or_else(||value.as_str().unwrap_or("").to_owned())
}

/// Project one public DTO only; nested document and property payloads stay intact.
pub fn select_fields(value:Value,keys:&[&str],omit_null:&[&str])->Value{
    let Some(object)=value.as_object() else{return value;};
    let mut result=serde_json::Map::new();
    for &key in keys{
        if let Some(field)=object.get(key){
            if field.is_null()&&omit_null.contains(&key){continue;}
            result.insert(key.to_owned(),field.clone());
        }
    }
    Value::Object(result)
}

pub fn redacted_note(value: &Value) -> bool {
    value["isLocked"].as_bool() == Some(true) && value["isUnlocked"].as_bool() != Some(true)
}

/// Project the native CLI Note, not the host's editor/session envelope.
pub fn note(mut value: Value) -> Value {
    if value["isLocked"].as_bool() == Some(true) {
        // NoteRepository.unlockNote restores content, tags and text counts only.
        // Other flags stay scrubbed until removeLock actually saves plaintext.
        for key in ["hasChecklist", "hasAttachments", "hasTables", "hasSketches", "hasLinks", "hasMath"] {
            value[key] = Value::Bool(false);
        }
        value["thumbnailAttachmentId"] = Value::Null;
        if redacted_note(&value) {
            // Swift's emptyLockedDocument has no paragraph, unlike NoteDocument.empty().
            value["document"] = json!({"schemaVersion":1, "segments":[]});
            value["plainText"] = json!("");
            value["snippet"] = json!("");
            value["tags"] = json!([]);
            value["wordCount"] = json!(0);
            value["characterCount"] = json!(0);
        }
    }
    select_fields(value,&["id","folderId","title","snippet","document","plainText","isPinned","isLocked","isQuickNote","isDeleted",
        "deletedAt","createdAt","updatedAt","tags","hasChecklist","hasAttachments","hasTables","hasSketches","hasLinks","hasMath",
        "wordCount","characterCount","thumbnailAttachmentId","sortOrder"],&["deletedAt","thumbnailAttachmentId"])
}

pub fn folder(value:Value)->Value{
    select_fields(value,&["id","name","parentId","icon","colorHex","sortOrder","sortPreference","createdAt","updatedAt"],
        &["parentId","colorHex","sortPreference"])
}

pub fn note_version(value:Value)->Value{
    select_fields(value,&["id","noteId","title","documentJSON","plainText","reason","createdAt"],&[])
}

pub fn tree_entry(value:Value)->Value{
    select_fields(value,&["reference","parent","originalParent","folderId","title","icon","isDeleted","sortOrder"],
        &["parent","originalParent"])
}
