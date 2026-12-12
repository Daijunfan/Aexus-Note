use crate::workspace::{merge, string};
use crate::{Error, Result};
use serde_json::{json, Map, Value};

pub(super) fn prepare(existing: Value, patch: &Value) -> Result<Value> {
    if !patch.is_object() { return Err(Error::Message("Page input must be an object".into())); }
    let mut properties = existing.get("properties").and_then(Value::as_object).cloned().unwrap_or_default();
    for key in ["properties", "propertiesPatch"] {
        if let Some(value) = patch.get(key) {
            let values = value.as_object().ok_or_else(|| Error::Message(format!("{key} must be an object")))?;
            for (key, value) in values {
                if !value.is_string() { return Err(Error::Message("Page property values must be strings".into())); }
                properties.insert(key.clone(), value.clone());
            }
        }
    }
    if let Some(values) = patch.get("propertyAssignments") {
        let values = values.as_array().ok_or_else(|| Error::Message("propertyAssignments must be an array".into()))?;
        for value in values {
            let assignment = value.as_str().ok_or_else(|| Error::Message("Page property assignments must be strings".into()))?;
            let (key, value) = assignment.split_once('=').ok_or_else(|| Error::Message("Page property assignment requires key=value".into()))?;
            let key = key.trim();
            if key.is_empty() || key.starts_with('_') { return Err(Error::Message("Page property key must be a nonempty visible name".into())); }
            properties.insert(key.to_owned(), json!(value));
        }
    }
    for name in ["removePropertyKeys", "removeProperties"] {
        if let Some(values) = patch.get(name) {
            let values = values.as_array().ok_or_else(|| Error::Message(format!("{name} must be an array")))?;
            for value in values {
                let key = value.as_str().ok_or_else(|| Error::Message("Removed page property names must be strings".into()))?;
                properties.remove(key);
            }
        }
    }
    if let Some(font) = patch.get("fontStyle") {
        let font = font.as_str().ok_or_else(|| Error::Message("fontStyle must be a string".into()))?;
        if !["default", "serif", "mono"].contains(&font) { return Err(Error::Message("fontStyle must be default, serif, or mono".into())); }
        set_property(&mut properties, "_fontStyle", (font != "default").then_some(font));
    }
    if let Some(small) = patch.get("isSmallText") {
        let small = small.as_bool().ok_or_else(|| Error::Message("isSmallText must be a Boolean".into()))?;
        set_property(&mut properties, "_smallText", small.then_some("true"));
    }
    if let Some(description) = patch.get("pageDescription").or_else(|| patch.get("description")) {
        let description = description.as_str().ok_or_else(|| Error::Message("pageDescription must be a string".into()))?;
        set_property(&mut properties, "_description", (!description.trim().is_empty()).then_some(description));
    }
    let mut value = merge(existing, patch);
    value["properties"] = Value::Object(properties);
    if let Some(markdown) = patch.get("markdown") {
        let markdown = markdown.as_str().ok_or_else(|| Error::Message("markdown must be a string".into()))?;
        value["blocks"] = Value::Array(super::markdown::parse(markdown));
    } else if let Some(markdown) = patch.get("appendMarkdown") {
        let markdown = markdown.as_str().ok_or_else(|| Error::Message("appendMarkdown must be a string".into()))?;
        let mut blocks = value.get("blocks").and_then(Value::as_array).cloned().unwrap_or_default();
        blocks.extend(super::markdown::parse(markdown));
        value["blocks"] = Value::Array(blocks);
    }
    if let Some(object) = value.as_object_mut() {
        for key in ["expectedUpdatedAt", "propertiesPatch", "propertyAssignments", "removePropertyKeys", "removeProperties",
            "markdown", "appendMarkdown", "fontStyle", "isSmallText", "pageDescription", "description"] {
            object.remove(key);
        }
    }
    validate(&value)?;
    Ok(value)
}

fn set_property(properties: &mut Map<String, Value>, key: &str, value: Option<&str>) {
    if let Some(value) = value { properties.insert(key.to_owned(), json!(value)); }
    else { properties.remove(key); }
}

pub(super) fn validate(value: &Value) -> Result<()> {
    for key in ["id", "parentPageId", "parentNoteId", "folderId", "linkedNoteId", "pageTrashRootId"] {
        if let Some(value) = value.get(key).filter(|value| !value.is_null()) {
            let id = value.as_str().ok_or_else(|| Error::Message(format!("{key} must be a UUID string or null")))?;
            uuid::Uuid::parse_str(id).map_err(|_| Error::Message(format!("Invalid {key}: {id}")))?;
        }
    }
    for key in ["title", "icon", "coverStyle"] {
        if value.get(key).is_some_and(|value| !(value.is_string() || key == "coverStyle" && value.is_null())) {
            return Err(Error::Message(format!("{key} must be a string")));
        }
    }
    for key in ["isFavorite", "isTemplate", "isFullWidth", "isDeleted"] {
        if value.get(key).is_some_and(|value| !value.is_boolean()) { return Err(Error::Message(format!("{key} must be a Boolean"))); }
    }
    if value.get("sortOrder").is_some_and(|value| value.as_i64().is_none()) { return Err(Error::Message("sortOrder must be an integer".into())); }
    for key in ["createdAt", "updatedAt"] {
        if value.get(key).is_some_and(|value| !value.as_f64().is_some_and(f64::is_finite)) {
            return Err(Error::Message(format!("{key} must be a finite number")));
        }
    }
    Ok(())
}

pub(super) fn decorate(mut page: Value) -> Value {
    let blocks = page.get("blocks").and_then(Value::as_array).map(Vec::as_slice).unwrap_or_default();
    let text = super::blocks::plain_text(blocks);
    let stats = super::blocks::stats(blocks, &text);
    let headings = super::blocks::headings(blocks);
    let title = string(&page, "title").unwrap_or("").trim();
    let display_title = if title.is_empty() { "Untitled" } else { title }.to_owned();
    page["displayTitle"] = json!(display_title);
    page["plainText"] = Value::String(text);
    page["stats"] = stats;
    page["headings"] = headings;
    page["fontStyle"] = json!(page["properties"]["_fontStyle"].as_str().filter(|font| ["serif", "mono"].contains(font)).unwrap_or("default"));
    page["isSmallText"] = json!(page["properties"]["_smallText"].as_str() == Some("true"));
    page["pageDescription"] = json!(page["properties"]["_description"].as_str().unwrap_or(""));
    page
}
