//! The native DrawioCompilerEngine preview renderer, independent of the Canvas DSL.
mod colors;
mod entities;
mod number;
mod parse;
mod render;
mod syntax;
mod title;

use serde_json::{json, Value};

#[derive(Default)]
struct ParsedPreview {
    boxes: Vec<PreviewBox>,
    edges: Vec<(String, String)>,
    omitted_invalid_geometry: bool,
}

struct PreviewBox {
    id: String,
    parent: Option<String>,
    title: String,
    fill: String,
    stroke: String,
    font_color: String,
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

// Swift Int is 64-bit on both supported platforms. The upper bound must be
// exclusive: converting i64::MAX to f64 rounds it up to 2^63.
fn exact_integer(value: f64) -> bool {
    ((i64::MIN as f64)..-(i64::MIN as f64)).contains(&value) && value.fract() == 0.0
}

pub(crate) fn preview(payload: &Value) -> Result<Value, String> {
    let xml = payload.get("xml").and_then(Value::as_str)
        .ok_or_else(|| "canvas.xml.preview requires xml.".to_owned())?;
    let is_dark = payload.get("isDark").and_then(Value::as_bool).unwrap_or(false);
    let svg = render::svg(&parse::collect(xml), is_dark);
    Ok(json!({ "svg": svg }))
}
