mod canonical;
mod canonical_attrs;
mod conversion;
mod diff;
mod mindmap;
mod mindmap_tree;
mod mindmap_util;
mod model;
mod parser;
mod statements;
mod syntax;
mod templates;
mod validation;

use serde_json::{json, Value};

fn diagnostics_error(diagnostics: Vec<model::Diagnostic>) -> String {
    serde_json::to_string(&diagnostics).unwrap_or_else(|error| error.to_string())
}

pub(crate) fn parse(source: &str) -> Result<Value, String> {
    let document = parser::parse(source).map_err(diagnostics_error)?;
    serde_json::to_value(document).map_err(|error| error.to_string())
}

/// Check an externally supplied AST without dropping caller metadata.
pub(crate) fn validate_document(document: &Value) -> Result<Value, String> {
    model::decode(document)?;
    Ok(document.clone())
}

pub(crate) fn format(document: &Value) -> Result<String, String> {
    Ok(canonical::format(&model::decode(document)?))
}

pub(crate) fn convert(document: &Value, kind: &str) -> Result<Value, String> {
    let target = kind.trim().to_lowercase();
    let converted = conversion::convert(model::decode(document)?, &target)?;
    serde_json::to_value(converted).map_err(|error| error.to_string())
}

pub(crate) fn decode_mindmap(value: &Value) -> Result<Value, String> { mindmap::decode(value) }
pub(crate) fn encode_mindmap(value: &Value) -> Result<Value, String> { mindmap::encode(value) }

fn source(value: &Value) -> Option<&str> {
    value.as_str().or_else(|| ["source", "dsl", "text"].into_iter().find_map(|key| value.get(key).and_then(Value::as_str)))
}

fn document(value: &Value) -> Result<Value, String> {
    if let Some(source) = source(value) { return parse(source); }
    if let Some(document) = value.get("document") { return self::document(document); }
    if value.is_object() && (value.get("kind").is_some() || value.get("nodes").is_some()) {
        return serde_json::to_value(model::decode(value)?).map_err(|error| error.to_string());
    }
    Err("Expected canvas source/dsl/text or a CanvasDSLDocument object.".into())
}

fn validation(payload: &Value) -> Value {
    match document(payload) {
        Ok(document) => {
            // Validate references in direct AST input using the same grammar checks.
            let checked = if source(payload).is_some() {
                Ok(())
            } else {
                format(&document).and_then(|source| parse(&source).map(|_| ()))
            };
            match checked {
                Ok(()) => json!({ "valid": true, "document": document, "diagnostics": [] }),
                Err(error) => invalid(error),
            }
        }
        Err(error) => invalid(error),
    }
}

fn invalid(error: String) -> Value {
    let diagnostics = serde_json::from_str::<Value>(&error).ok().filter(Value::is_array)
        .unwrap_or_else(|| json!([{ "line": 1, "column": 1, "severity": "error", "message": error }]));
    json!({ "valid": false, "document": null, "diagnostics": diagnostics })
}

pub(crate) fn execute(operation: &str, payload: &Value) -> Result<Value, String> {
    let operation = operation.strip_prefix("canvas.dsl.").or_else(|| operation.strip_prefix("dsl.")).unwrap_or(operation);
    match operation {
        "parse" | "validate" => Ok(validation(payload)),
        "format" => Ok(json!({ "dsl": format(&document(payload)?)? })),
        "diff" => {
            let before = payload.get("before").or_else(|| payload.get("left")).or_else(|| payload.get("lhs"))
                .ok_or("Canvas diff requires 'before'.")?;
            let after = payload.get("after").or_else(|| payload.get("right")).or_else(|| payload.get("rhs"))
                .ok_or("Canvas diff requires 'after'.")?;
            let before = model::decode(&document(before)?)?;
            let after = model::decode(&document(after)?)?;
            Ok(diff::diff(&before, &after))
        }
        "template" => {
            let Some(name) = payload.get("name").or_else(|| payload.get("template")).and_then(Value::as_str) else {
                return Ok(json!({ "templates": templates::list() }));
            };
            let variables = payload.get("variables").or_else(|| payload.get("vars")).unwrap_or(&Value::Null);
            let source = templates::source(name, variables)?;
            let document = parse(&source)?;
            let dsl = format(&document)?;
            Ok(json!({ "document": document, "dsl": dsl }))
        }
        "convert" => {
            let kind = payload.get("kind").or_else(|| payload.get("to")).and_then(Value::as_str)
                .ok_or("Canvas conversion requires 'kind' or 'to'.")?;
            let document = convert(&document(payload)?, kind)?;
            Ok(json!({ "dsl": format(&document)?, "document": document }))
        }
        _ => Err(format!("Unsupported canvas DSL operation '{operation}'.")),
    }
}
