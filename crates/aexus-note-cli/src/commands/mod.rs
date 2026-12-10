mod canvas;
mod collections;
mod links;
mod misc;
mod notes;
mod workspace;

use crate::args::{parse_bool, validate_uuid, GlobalArgs, Options};
use crate::error::{CliError, Result};
use crate::output::Output;
use crate::session::Session;
use serde_json::{json, Map, Value};

pub fn dispatch(arguments: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let command = arguments.tokens.first().map(|s| s.to_lowercase()).unwrap_or_default();
    let mut tokens = arguments.tokens[1..].to_vec();
    if matches!(command.as_str(), "note" | "folder" | "tag" | "smart-folder" | "attachment"
        | "trash" | "template" | "settings" | "pages" | "workspace" | "canvas" | "link"
        | "backup" | "gui" | "database" | "topology") {
        if let Some(action) = tokens.first_mut() { *action = action.to_lowercase(); }
    }
    let rest = tokens.as_slice();
    match command.as_str() {
        "note" => notes::run(rest, arguments, session),
        "folder" | "tag" | "smart-folder" | "attachment" | "trash" | "template" | "settings" =>
            collections::run(&command, rest, session),
        "pages" | "workspace" => workspace::run(&command, rest, arguments, session),
        "canvas" => canvas::run(rest, arguments, session),
        "link" => links::run(rest, session),
        "status" | "doctor" | "search" | "backup" | "gui" | "database" | "topology" =>
            misc::run(&command, rest, session),
        _ => Err(CliError::usage(format!("Unknown command '{command}'. Run 'aexus-cross --help'."))),
    }
}

pub fn action(tokens: &[String]) -> Result<(&str, &[String])> {
    tokens.split_first().map(|(first, rest)| (first.as_str(), rest))
        .ok_or_else(|| CliError::usage("Missing subcommand; use --help for available actions."))
}

pub fn payload(options: &Options, fields: &[(&str, &str)]) -> Value {
    let mut result = Map::new();
    for &(option, field) in fields {
        if let Some(value) = options.value(option) { result.insert(field.to_owned(), json!(value)); }
    }
    Value::Object(result)
}

pub fn id(options: &Options, label: &str) -> Result<String> {
    validate_uuid(options.required(0, label)?, label)
}

pub fn put_bool_fields(target: &mut Value, options: &Options, fields: &[(&str, &str)]) -> Result<()> {
    for &(option, field) in fields {
        if let Some(raw) = options.value(option) { target[field] = json!(parse_bool(raw, option)?); }
    }
    Ok(())
}

pub fn call(session: &mut Session, operation: &str, payload: Value) -> Result<Output> {
    session.request(operation, payload).map(Output::data)
}

pub fn find_by_id(array: &Value, wanted: &str, label: &str) -> Result<Value> {
    array.as_array().and_then(|items| items.iter().find(|item| {
        item.get("id").and_then(Value::as_str).is_some_and(|id| id.eq_ignore_ascii_case(wanted))
    })).cloned().ok_or_else(|| CliError::not_found(format!("{label} not found: {wanted}")))
}

pub fn page_reference(raw: &str) -> Result<Value> {
    let (kind, id) = raw.split_once(':').ok_or_else(|| CliError::usage("Use notes:<UUID> or notion:<UUID>."))?;
    let kind = kind.to_lowercase();
    if !matches!(kind.as_str(), "notes" | "notion") {
        return Err(CliError::usage("Page kind must be notes or notion."));
    }
    Ok(json!({"kind":kind,"id":validate_uuid(id,"page")?}))
}

pub fn content_string(value: &Value) -> Result<String> {
    value.as_str().or_else(|| ["content", "output", "dsl", "xml", "xmlContent", "svg"].iter()
        .find_map(|key| value.get(key).and_then(Value::as_str)))
        .map(str::to_owned).ok_or_else(|| CliError::runtime("The operation did not return textual content."))
}
