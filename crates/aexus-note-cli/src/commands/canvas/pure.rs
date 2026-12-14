use super::{codec, persist, presentation};
use crate::args::Options;
use crate::error::{CliError, Result};
use crate::{input, output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(verb: &str, rest: &[String], session: &mut Session) -> Result<Output> {
    match verb {
        "template" | "templates" => template(rest, verb == "templates", session),
        "parse" | "validate" => {
            let options = Options::parse(rest, &[], &[], &[])?;
            let source = input::read_text(options.required(0, "DSL path or '-'")?)?;
            let document = codec::parse(&source, session)?;
            let nodes = document["nodes"].as_array().map_or(0, Vec::len);
            let edges = document["edges"].as_array().map_or(0, Vec::len);
            let kind = document["kind"].as_str().unwrap_or("");
            let title = document["title"].as_str().unwrap_or("");
            if verb == "validate" {
                let formatted = codec::format(&document, session)?;
                let lines = formatted.split('\n').filter(|line| !line.is_empty()).count();
                let text = format!("Valid {kind} DSL: \"{title}\" ({lines} lines)");
                Ok(Output::raw(json!({ "valid": true, "kind": kind, "title": title, "nodes": nodes, "edges": edges }), text))
            } else {
                let groups = document["groups"].as_array().map_or(0, Vec::len);
                let text = format!("Parsed {kind} '{title}': {nodes} top-level nodes, {groups} groups, {edges} edges");
                Ok(Output::raw(document, text))
            }
        }
        "format" => {
            let options = Options::parse(rest, &["out"], &[], &[])?;
            let source = input::read_text(options.required(0, "DSL path or '-'")?)?;
            let document = codec::parse(&source, session)?;
            let text = codec::format(&document, session)?;
            input::write_text(options.value("out"), &text, Some(session.db_path()))?;
            Ok(Output::raw(json!({ "dsl": text }), text))
        }
        "diff" => {
            let options = Options::parse(rest, &[], &[], &[])?;
            let before = codec::resolve(options.required(0, "left canvas")?, session)?;
            let after = codec::resolve(options.required(1, "right canvas")?, session)?;
            let result = session.request("canvas.dsl.diff", json!({ "before": before, "after": after }))?;
            Ok(presentation::diff(result))
        }
        "render" | "svg" => {
            let options = Options::parse(rest, &["out"], &[], &["dark"])?;
            let document = codec::resolve(options.required(0, "canvas ID or path")?, session)?;
            let result = session.request("canvas.dsl.svg", json!({ "document": document, "isDark": options.has("dark") }))?;
            let text = super::super::content_string(&result)?;
            input::write_text(options.value("out"), &text, Some(session.db_path()))?;
            Ok(Output::raw(json!({ "title": document["title"], "kind": document["kind"], "svg": text }), text))
        }
        "compile" => {
            let options = Options::parse(rest, &["to", "out"], &[], &[])?;
            let document = codec::resolve(options.required(0, "canvas ID or path")?, session)?;
            let target = options.value("to").unwrap_or("drawio").to_lowercase();
            let text = match target.as_str() {
                "mindmap" | "json" => {
                    let value = session.request("canvas.mindmap.encode", json!({ "document": document }))?;
                    serde_json::to_string_pretty(&presentation::mindmap(value.get("mindmap").unwrap_or(&value))).map_err(|error| CliError::runtime(error.to_string()))?
                }
                "drawio" | "xml" | "svg" | "dsl" => codec::export(&document, &target, None, session)?,
                _ => return Err(CliError::usage(format!("Unsupported compile target '{target}'. Expected: drawio, mindmap, svg, dsl."))),
            };
            input::write_text(options.value("out"), &text, Some(session.db_path()))?;
            Ok(Output::raw(json!({ "to": target, "output": text }), text))
        }
        _ => Err(CliError::usage(format!("Unknown canvas DSL action '{verb}'."))),
    }
}

pub fn variables(options: &Options) -> Value {
    let mut variables = json!({});
    for assignment in options.many("var") {
        if let Some((key, value)) = assignment.split_once('=') {
            let key = key.trim();
            if !key.is_empty() { variables[key] = json!(value); }
        }
    }
    variables
}

pub(super) fn apply_template(name: &str, options: &Options, session: &mut Session) -> Result<Value> {
    let result = session.request("canvas.dsl.template", json!({ "name": name, "variables": variables(options) }))
        .map_err(|error| {
            if let Some(diagnostics) = serde_json::from_str::<Value>(&error.message).ok().filter(Value::is_array) {
                return codec::diagnostics_error(diagnostics);
            }
            if error.message.starts_with("Unknown canvas template ") {
                return codec::diagnostics_error(json!([{ "line": 1, "column": 1, "severity": "error", "message": error.message }]));
            }
            error
        })?;
    result.get("document").cloned().filter(Value::is_object)
        .ok_or_else(|| CliError::runtime("Template returned no document."))
}

fn catalogue(session: &mut Session) -> Result<Vec<Value>> {
    let response = session.request("canvas.dsl.template", json!({}))?;
    let templates = response.get("templates").unwrap_or(&response);
    let items = templates.as_array().ok_or_else(|| CliError::runtime("Template catalogue did not return an array."))?;
    Ok(items.iter().map(|item| json!({ "name": item["name"], "kind": item["kind"], "description": item["description"] })).collect())
}

fn template(rest: &[String], force_list: bool, session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["title", "out"], &["var"], &["list", "create"])?;
    let items = catalogue(session)?;
    if force_list || options.has("list") || options.positionals.is_empty() || options.positionals.first().is_some_and(|value| value == "list") {
        let text = items.iter().map(|item| format!("{}\t[{}]\t{}", item["name"].as_str().unwrap_or(""),
            item["kind"].as_str().unwrap_or(""), item["description"].as_str().unwrap_or(""))).collect::<Vec<_>>().join("\n");
        return Ok(Output::raw(json!(items), text));
    }
    let name = options.required(0, "template name")?;
    if !items.iter().any(|item| item["name"].as_str().is_some_and(|candidate| candidate.eq_ignore_ascii_case(name))) {
        return Err(CliError::not_found(format!("Unknown canvas template '{name}'.")));
    }
    let mut document = apply_template(name, &options, session)?;
    if let Some(title) = options.value("title").filter(|title| !title.is_empty()) { document["title"] = json!(title); }
    let text = codec::format(&document, session)?;
    input::write_text(options.value("out"), &text, Some(session.db_path()))?;
    if options.has("create") {
        Ok(presentation::saved(persist::save_new(&document, None, false, None, None, session)?, "Created "))
    } else {
        Ok(Output::raw(json!({ "template": name, "dsl": text, "document": document }), text))
    }
}
