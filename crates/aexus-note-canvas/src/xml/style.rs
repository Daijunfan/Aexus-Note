use super::dom::escape_text;
use regex::{Captures, Regex};
use serde_json::Value;
use std::sync::LazyLock;

static SPEC_FOOTER: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r#"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>.*?</div>"#).ok());
static LATEX_FOOTER: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r"(?is)<hr\b[^>]*>\s*\$\$.*$").ok());
static BLOCK_BREAK: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r"(?i)<\s*(br\s*/?|hr\b[^>]*/?|/div|/p|/li|/tr|/h[1-6])\s*>").ok());
static FORMATTING_TAG: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r"(?is)</?(?:br|hr|div|span|b|strong|i|em|u|s|strike|sub|sup|p|font|ul|ol|li|table|thead|tbody|tr|td|th|h[1-6]|pre|code|blockquote|a|img|small|big|center)\b[^>]*>").ok());
static NUMERIC_ENTITY: LazyLock<Option<Regex>> = LazyLock::new(|| Regex::new(r"&#(x?[0-9A-Fa-f]+);").ok());
static LATEX_PATTERNS: LazyLock<Vec<Regex>> = LazyLock::new(|| [
    r"(?is)<hr\b[^>]*>\s*\$\$(.+?)\$\$\s*$",
    r#"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>\s*\$\$(.+?)\$\$\s*</div>"#,
].iter().filter_map(|pattern| Regex::new(pattern).ok()).collect());

fn replace(text: String, regex: &Option<Regex>, replacement: &str) -> String {
    regex.as_ref().map_or_else(|| text.clone(), |regex| regex.replace_all(&text, replacement).into_owned())
}

pub(super) fn decode_entities(input: &str) -> String {
    let mut value = input.to_owned();
    for (from, to) in [("&nbsp;", " "), ("&#160;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'")] {
        value = value.replace(from, to);
    }
    if let Some(regex) = NUMERIC_ENTITY.as_ref() {
        value = regex.replace_all(&value, |captures: &Captures<'_>| {
            let token = &captures[1];
            let code = token.strip_prefix('x').map_or_else(|| token.parse::<u32>(), |hex| u32::from_str_radix(hex, 16));
            code.ok().and_then(char::from_u32).map(|character| character.to_string()).unwrap_or_else(|| captures[0].to_owned())
        }).into_owned();
    }
    value.replace("&amp;", "&")
}

pub(super) fn label(raw: &str, primary_only: bool) -> String {
    let mut value = raw.to_owned();
    if raw.contains('<') {
        if primary_only {
            value = replace(value, &SPEC_FOOTER, "");
            value = replace(value, &LATEX_FOOTER, "");
        }
        value = replace(value, &BLOCK_BREAK, " ");
        value = replace(value, &FORMATTING_TAG, "");
    }
    decode_entities(&value).split_whitespace().collect::<Vec<_>>().join(" ")
}

pub(super) fn latex(raw: &str) -> Option<String> {
    LATEX_PATTERNS.iter().find_map(|pattern| {
        pattern.captures(raw).and_then(|capture| capture.get(1)).map(|capture| decode_entities(capture.as_str()).trim().to_owned()).filter(|text| !text.is_empty())
    })
}

pub(super) fn identifier(raw: &str) -> String {
    let value: String = raw.chars().map(|character| if character.is_alphanumeric() || "_-.:".contains(character) { character } else { '_' }).collect();
    if value.is_empty() { "id".to_owned() } else { value }
}

pub(super) fn value<'a>(key: &str, raw: &'a str) -> Option<&'a str> {
    raw.split(';').filter_map(|part| part.split_once('=')).find_map(|(name, value)| {
        let value = value.trim();
        (name == key && !value.is_empty() && value != "none").then_some(value)
    })
}

pub(super) fn shape(raw: &str) -> Option<&'static str> {
    for (needle, shape) in [("cylinder", "cylinder"), ("rhombus", "diamond"), ("hexagon", "hexagon"), ("cloud", "cloud"), ("umlActor", "actor"), ("parallelogram", "parallelogram"), ("ellipse", "ellipse")] {
        if raw.contains(needle) { return Some(shape); }
    }
    if raw.starts_with("text;") || raw.contains(";text;") { Some("text") }
    else if raw.contains("arcSize=50") { Some("capsule") }
    else if raw.contains("rounded=0") { Some("rect") }
    else if raw.contains("rounded=1") { Some("roundedRect") }
    else { None }
}

fn text<'a>(value: &'a Value, name: &str, fallback: &'a str) -> &'a str {
    value.get(name).and_then(Value::as_str).unwrap_or(fallback)
}

pub(super) fn node_style(node: &Value) -> String {
    if let Some(raw) = node.get("styleRaw").and_then(Value::as_str).filter(|raw| !raw.is_empty()) { return raw.to_owned(); }
    let shape = text(node, "shape", "").to_lowercase();
    let prefix = match shape.as_str() {
        "rect" | "rectangle" => "rounded=0;",
        "capsule" => "rounded=1;arcSize=50;",
        "ellipse" => "ellipse;",
        "diamond" => "rhombus;",
        "hexagon" => "shape=hexagon;perimeter=hexagonPerimeter2;",
        "cylinder" => "shape=cylinder3;boundedLbl=1;backgroundOutline=1;size=14;",
        "parallelogram" => "shape=parallelogram;perimeter=parallelogramPerimeter;",
        "cloud" => "ellipse;shape=cloud;",
        "actor" => "shape=umlActor;verticalLabelPosition=bottom;verticalAlign=top;",
        "text" => "text;strokeColor=none;fillColor=none;",
        "note" => "shape=note;size=15;",
        _ => "rounded=1;arcSize=14;",
    };
    format!("{prefix}whiteSpace=wrap;html=1;fillColor={};strokeColor={};fontColor={};strokeWidth=2;fontSize=13;fontFamily=PingFang SC;spacing=8;",
        text(node, "fillHex", "#EFF6FF"), text(node, "strokeHex", "#2563EB"), text(node, "fontColorHex", "#0F172A"))
}

pub(super) fn edge_style(edge: &Value) -> String {
    if let Some(raw) = edge.get("styleRaw").and_then(Value::as_str).filter(|raw| !raw.is_empty()) { return raw.to_owned(); }
    let arrow = text(edge, "arrow", "block");
    let fill = if arrow == "open" || arrow == "none" { "0" } else { "1" };
    let dashed = if edge.get("isDashed").and_then(Value::as_bool).unwrap_or(false) { "dashed=1;" } else { "" };
    format!("edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;{dashed}strokeColor={};strokeWidth=2;endArrow={arrow};endFill={fill};fontFamily=PingFang SC;", text(edge, "colorHex", "#475569"))
}

pub(super) fn node_label(node: &Value) -> String {
    let title = escape_text(text(node, "title", ""));
    node.get("equationLatex").and_then(Value::as_str).filter(|latex| !latex.is_empty()).map_or_else(
        || title.clone(),
        |latex| format!("<b>{title}</b><hr>{fence}{}{fence}", escape_text(latex), fence = "$$"),
    )
}
