use chrono::{DateTime, Local, NaiveDate, TimeZone, Utc};
use serde_json::Value;

pub(super) fn uuid(raw: &str) -> Option<String> {
    uuid::Uuid::parse_str(raw.trim()).ok().map(|id| id.hyphenated().to_string().to_uppercase())
}

pub(super) fn new_id() -> String { uuid::Uuid::new_v4().hyphenated().to_string().to_uppercase() }

pub(super) fn stable_id(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(id) = uuid(trimmed) { return id; }
    let mut high = 0xcbf2_9ce4_8422_2325_u64;
    let mut low = 0x8422_2325_cbf2_9ce4_u64;
    for byte in trimmed.as_bytes() {
        high = (high ^ u64::from(*byte)).wrapping_mul(0x0000_0100_0000_01b3);
        low = (low ^ u64::from(*byte ^ 0x5a)).wrapping_mul(0x0000_0100_0000_01b3);
    }
    let mut bytes = [0_u8; 16];
    bytes[..8].copy_from_slice(&high.to_be_bytes());
    bytes[8..].copy_from_slice(&low.to_be_bytes());
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    uuid::Uuid::from_bytes(bytes).hyphenated().to_string().to_uppercase()
}

pub(super) fn namespaced_id(raw: &str, namespace: &str) -> String {
    uuid(raw).unwrap_or_else(|| stable_id(&format!("{namespace}:{raw}")))
}

pub(super) fn text(value: &Value, key: &str, fallback: &str) -> String {
    value.get(key).and_then(Value::as_str).unwrap_or(fallback).to_owned()
}

pub(super) fn optional(value: &Value, key: &str) -> Option<String> {
    value.get(key).and_then(Value::as_str).map(str::to_owned)
}

pub(super) fn linked_id(value: &Value, key: &str) -> Option<String> {
    value.get(key).and_then(Value::as_str).and_then(uuid)
}

pub(super) fn now() -> f64 {
    let current = Utc::now();
    current.timestamp() as f64 + f64::from(current.timestamp_subsec_nanos()) / 1_000_000_000.0
}

fn date_time(seconds: f64) -> Option<DateTime<Utc>> {
    if !seconds.is_finite() { return None; }
    let whole = seconds.floor();
    let nanoseconds = ((seconds - whole) * 1_000_000_000.0).round() as u32;
    DateTime::from_timestamp(whole as i64, nanoseconds.min(999_999_999))
}

pub(super) fn seconds(value: Option<&Value>) -> Option<f64> {
    match value? {
        Value::Number(number) => number.as_f64().filter(|number| number.is_finite()),
        Value::String(raw) => DateTime::parse_from_rfc3339(raw).ok().map(|date| {
            date.timestamp() as f64 + f64::from(date.timestamp_subsec_nanos()) / 1_000_000_000.0
        }),
        _ => None,
    }
}

fn local_start(date: NaiveDate) -> Option<f64> {
    // A local day can start after midnight when a timezone advances its offset.
    (0..24).find_map(|hour| {
        date.and_hms_opt(hour, 0, 0).and_then(|time| Local.from_local_datetime(&time).earliest())
            .map(|time| time.timestamp() as f64)
    })
}

pub(super) fn today() -> f64 {
    local_start(Local::now().date_naive()).unwrap_or_else(now)
}

pub(super) fn parse_day(raw: Option<&str>) -> Option<f64> {
    let date = NaiveDate::parse_from_str(raw?.trim(), "%Y-%m-%d").ok()?;
    local_start(date)
}

pub(super) fn format_day(value: Option<&Value>) -> String {
    let seconds = seconds(value).unwrap_or_else(now);
    date_time(seconds).map(|time| time.with_timezone(&Local).format("%Y-%m-%d").to_string())
        .unwrap_or_else(|| Local::now().format("%Y-%m-%d").to_string())
}

pub(super) fn put_optional(object: &mut serde_json::Map<String, Value>, key: &str, value: Option<String>) {
    if let Some(value) = value { object.insert(key.into(), Value::String(value)); }
}
