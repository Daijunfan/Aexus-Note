//! Small, shared value and identifier helpers for repository boundaries.
use std::path::PathBuf;

use serde_json::Value;

use crate::{Error, Result};

pub(crate) fn now() -> f64 {
    chrono::Utc::now().timestamp_micros() as f64 / 1_000_000.0
}


/// Acknowledgement tokens must advance even after restoring a future-dated record.
pub(crate) fn next_timestamp(previous:f64)->Result<f64>{
    if !previous.is_finite(){
        return Err(Error::Message("Stored update timestamp must be finite".into()));
    }
    let value=now().max(previous+0.000_001);
    if !value.is_finite()||value<=previous{
        return Err(Error::Message("Stored update timestamp cannot be advanced".into()));
    }
    Ok(value)
}

pub(crate) fn new_id() -> String {
    uuid::Uuid::new_v4().hyphenated().to_string().to_uppercase()
}

pub(crate) fn required_str<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    value
        .get(key)
        .and_then(Value::as_str)
        .filter(|text| !text.trim().is_empty())
        .ok_or_else(|| Error::Message(format!("Missing or invalid {key}")))
}

pub(crate) fn optional_str<'a>(value: &'a Value, key: &str) -> Option<&'a str> {
    value.get(key).and_then(Value::as_str)
}

pub(crate) fn bool_or(value: &Value, key: &str, fallback: bool) -> bool {
    value.get(key).and_then(Value::as_bool).unwrap_or(fallback)
}

pub(crate) fn number_or(value: &Value, key: &str, fallback: f64) -> f64 {
    value
        .get(key)
        .and_then(Value::as_f64)
        .filter(|number| number.is_finite())
        .unwrap_or(fallback)
}

pub(crate) fn merge_object(base: &mut Value, patch: &Value) -> Result<()> {
    let fields = patch
        .as_object()
        .ok_or_else(|| Error::Message("Expected an object payload".into()))?;
    let target = base
        .as_object_mut()
        .ok_or_else(|| Error::Message("Expected an object to update".into()))?;
    target.extend(fields.iter().map(|(key, value)| (key.clone(), value.clone())));
    Ok(())
}

/// Explicit CLI paths have the same tilde convention as the Swift application.
pub(crate) fn expanded_path(raw: &str) -> Result<PathBuf> {
    let raw = raw.trim();
    if raw.is_empty() || raw.contains('\0') {
        return Err(Error::Message("A nonempty filesystem path is required".into()));
    }
    if raw == "~" || raw.starts_with("~/") || raw.starts_with("~\\") {
        let base = directories::BaseDirs::new()
            .ok_or_else(|| Error::Message("Cannot resolve the home directory".into()))?;
        return Ok(if raw.len() == 1 {
            base.home_dir().to_path_buf()
        } else {
            base.home_dir().join(&raw[2..])
        });
    }
    Ok(PathBuf::from(raw))
}

pub(crate) fn not_found(kind: &str, id: &str) -> Error {
    Error::Message(format!("{kind} not found: {id}"))
}

pub(crate) fn checked_count(count: usize) -> Result<i64> {
    i64::try_from(count).map_err(|_| Error::Message("Value is too large to store".into()))
}


/// Compare the editor's last acknowledged token inside the caller's SQL transaction.
pub(crate) fn check_expected(payload:&Value,entity:&str,id:&str,actual:f64)->Result<()>{
    if let Some(token)=payload.get("expectedUpdatedAt"){
        let expected=token.as_f64().filter(|value|value.is_finite())
            .ok_or_else(||Error::Message("expectedUpdatedAt must be a finite JSON number".into()))?;
        if expected!=actual{
            return Err(Error::Conflict{entity:entity.to_owned(),id:id.to_owned(),expected,actual});
        }
    }
    Ok(())
}
