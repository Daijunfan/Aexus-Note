//! Shared content patching for ordinary and encrypted note sessions.
use crate::document;
use crate::util::new_id;
use crate::{Error, Result};
use serde_json::{json, Value};

pub(crate) const CONTENT_FIELDS: &[&str] = &["document","markdown","text","title","appendMarkdown","appendSketch","tags"];

pub(crate) fn updated_document(payload: &Value, original: Value) -> Result<Value> {
    let mut doc = if let Some(value) = payload.get("document") {
        value.clone()
    } else if let Some(value) = payload.get("markdown") {
        document::from_markdown(value.as_str().ok_or_else(|| Error::Message("markdown must be a string.".into()))?)
    } else if let Some(value) = payload.get("text") {
        document::from_text(value.as_str().ok_or_else(|| Error::Message("text must be a string.".into()))?)
    } else { original };
    document::validate(&doc)?;
    if let Some(title) = payload.get("title") {
        let title = title.as_str().ok_or_else(|| Error::Message("title must be a string.".into()))?;
        if payload.get("document").is_none() { document::set_title(&mut doc,title)?; }
    }
    if let Some(value) = payload.get("appendMarkdown") {
        let markdown = value.as_str().ok_or_else(|| Error::Message("appendMarkdown must be a string.".into()))?;
        let appended = document::from_markdown(markdown);
        let segments = doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Missing document segments.".into()))?;
        segments.extend(appended["segments"].as_array().into_iter().flatten().cloned());
    }
    if let Some(sketch) = payload.get("appendSketch") {
        if !sketch.is_object() || !sketch["canvasHeight"].as_f64().is_some_and(|height| height.is_finite() && height>0.0) {
            return Err(Error::Message("appendSketch requires a SketchPayload with positive canvasHeight.".into()));
        }
        if !sketch["strokes"].is_array() {
            return Err(Error::Message("SketchPayload requires a strokes array.".into()));
        }
        let segments = doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Missing document segments.".into()))?;
        segments.push(json!({"sketch":{"id":new_id(),"sketchData":sketch}}));
    }
    if let Some(tags) = payload.get("tags") { crate::tags::replace_document_tags(&mut doc,tags)?; }
    document::validate(&doc)?;
    Ok(doc)
}
