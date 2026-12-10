//! Native decoder defaults with strict known-field shapes and unknown-field retention.
use crate::workspace::{merge, string};
use crate::{Error, Result};
use serde_json::{json, Value};

pub(super) fn normalize(values: &[Value], depth: usize) -> Result<Vec<Value>> {
    if depth > 128 { return Err(Error::Message("Block nesting exceeds 128 levels".into())); }
    let mut output = Vec::with_capacity(values.len());
    for raw in values {
        if !raw.is_object() { return Err(Error::Message("Each block must be an object".into())); }
        validate_scalars(raw)?;
        let mut block = merge(super::paragraph(""), raw);
        if string(&block, "id").is_none() { block["id"] = json!(crate::util::new_id()); }
        for key in ["type", "text", "richRuns", "isChecked", "isExpanded", "indentLevel", "calloutIcon",
            "colorTone", "textColorTone", "showLineNumbers", "wrapCode", "columns", "children", "metadata"] {
            if block[key].is_null() { block[key] = super::paragraph("")[key].clone(); }
        }
        let kind = match string(&block, "type").unwrap_or("paragraph") {
            "checkListItem" | "checklist" => "todo",
            "bulletListItem" => "bulletList", "numberedListItem" => "numberedList",
            "toggleListItem" => "toggle", "pageLink" => "subpageLink", "databaseView" => "inlineDatabase",
            "studyExcerptEmbed" => "quote", "heading" => "heading1", other => other,
        }.to_owned();
        block["type"] = json!(kind);
        block["indentLevel"] = json!(block["indentLevel"].as_i64().unwrap_or(0).max(0));
        block["codeLanguage"] = json!(language(string(raw, "codeLanguage")));
        let children = array(raw, "children")?;
        block["children"] = json!(normalize(&children, depth + 1)?);
        let mut columns = Vec::new();
        for mut column in array(raw, "columns")? {
            if !column.is_object() { return Err(Error::Message("Page columns must be objects".into())); }
            check_id(&column, "id")?;
            if column.get("widthRatio").is_some_and(|ratio| !ratio.is_null() && !ratio.as_f64().is_some_and(f64::is_finite)) {
                return Err(Error::Message("Column widthRatio must be finite".into()));
            }
            if string(&column, "id").is_none() { column["id"] = json!(crate::util::new_id()); }
            column["widthRatio"] = json!(column["widthRatio"].as_f64().unwrap_or(0.5).max(0.15));
            let mut blocks = normalize(&array(&column, "blocks")?, depth + 1)?;
            if blocks.is_empty() { blocks.push(super::paragraph("")); }
            column["blocks"] = json!(blocks); columns.push(column);
        }
        block["columns"] = json!(columns);
        for run in array(raw, "richRuns")? {
            if !run.is_object() { return Err(Error::Message("Rich runs must be objects".into())); }
            check_id(&run, "id")?;
            for key in ["text", "fontName", "textColorHex", "highlightColorHex"] {
                if run.get(key).is_some_and(|value| !value.is_null() && !value.is_string()) {
                    return Err(Error::Message(format!("TextRun.{key} must be a string")));
                }
            }
            for key in ["isBold", "isItalic", "isUnderline", "isStrikethrough", "isInlineCode"] {
                if run.get(key).is_some_and(|value| !value.is_null() && !value.is_boolean()) {
                    return Err(Error::Message(format!("TextRun.{key} must be a Boolean")));
                }
            }
            if run.get("fontSizeDelta").is_some_and(|value| !value.is_null() && !value.as_f64().is_some_and(f64::is_finite)) {
                return Err(Error::Message("TextRun.fontSizeDelta must be finite".into()));
            }
        }
        if !block["metadata"].as_object().is_some_and(|values| values.values().all(Value::is_string)) {
            return Err(Error::Message("Block metadata must contain string values".into()));
        }
        output.push(block);
    }
    Ok(output)
}

fn array(value: &Value, key: &str) -> Result<Vec<Value>> {
    match value.get(key).filter(|value| !value.is_null()) {
        Some(value) => value.as_array().cloned().ok_or_else(|| Error::Message(format!("Block {key} must be an array"))),
        None => Ok(Vec::new()),
    }
}

fn validate_scalars(block: &Value) -> Result<()> {
    for key in ["id", "targetPageId", "syncedSourceId", "inlineDatabaseId", "embeddedEntityId", "embeddedDocumentId"] {
        check_id(block, key)?;
    }
    for key in ["type", "text", "calloutIcon", "colorTone", "textColorTone", "codeLanguage", "bookmarkURL"] {
        if block.get(key).is_some_and(|value| !value.is_null() && !value.is_string()) {
            return Err(Error::Message(format!("Block {key} must be a string")));
        }
    }
    for key in ["isChecked", "isExpanded", "showLineNumbers", "wrapCode"] {
        if block.get(key).is_some_and(|value| !value.is_null() && !value.is_boolean()) {
            return Err(Error::Message(format!("Block {key} must be a Boolean")));
        }
    }
    for key in ["indentLevel", "embeddedPageIndex"] {
        if block.get(key).is_some_and(|value| !value.is_null() && value.as_i64().is_none()) {
            return Err(Error::Message(format!("Block {key} must be an integer")));
        }
    }
    Ok(())
}

fn check_id(value: &Value, key: &str) -> Result<()> {
    if let Some(value) = value.get(key).filter(|value| !value.is_null()) {
        let id = value.as_str().ok_or_else(|| Error::Message(format!("{key} must be a UUID string")))?;
        crate::workspace::wire::uuid(id, key)?;
    }
    Ok(())
}

fn language(raw: Option<&str>) -> String {
    let language = raw.unwrap_or("text").trim().to_lowercase();
    match language.as_str() {
        "" | "txt" | "plaintext" | "plain" => "text",
        "js" | "jsx" => "javascript", "ts" | "tsx" => "typescript", "py" => "python",
        "sh" | "bash" | "zsh" | "shell" => "shellscript", "yml" => "yaml", "md" => "markdown",
        "rs" => "rust", "golang" => "go", other => other,
    }.to_owned()
}
