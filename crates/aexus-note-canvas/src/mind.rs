//! Pure mind-map layout, catalog, SVG, XMind and Live Code operations backed by `aexus-mind`.
use aexus_mind::{
    compute_sheet_layout_for_surface, decode_resource, encode_resource, export_sheet_svg,
    parse_live_code, read_xmind_bytes, serialize_live_code, write_xmind_bytes, LiveCodeFormat,
    Sheet, Skeleton, SvgExportOptions, Workbook, MIND_MAP_THEMES,
};
use serde_json::{json, Map, Value};
use std::collections::HashMap;

pub(crate) fn execute(operation: &str, payload: Value) -> Result<Value, String> {
    match operation {
        "mind.layout" => layout(payload),
        "mind.catalog" => Ok(catalog()),
        "mind.svg" => export_svg(payload),
        "mind.xmind.import" => import_xmind(&payload),
        "mind.xmind.export" => export_xmind(payload),
        "mind.livecode.parse" => parse_code(payload),
        "mind.livecode.serialize" => serialize_code(payload),
        _ => Err(format!("Unknown mind operation: {operation}")),
    }
}

fn strip_redundant_alias(obj: &mut Map<String, Value>, canonical: &str, alias: &str) {
    if obj.contains_key(canonical) {
        obj.remove(alias);
    }
}

fn normalize_legacy_sheet_aliases(sheet: &mut Value) {
    let Some(root) = sheet.as_object_mut() else { return };
    if let Some(options) = root.get_mut("options").and_then(Value::as_object_mut) {
        strip_redundant_alias(options, "rainbow", "rainbowBranches");
        strip_redundant_alias(options, "compact", "compactLayout");
    }
    for key in ["boundaries", "summaries"] {
        if let Some(items) = root.get_mut(key).and_then(Value::as_array_mut) {
            for item in items {
                if let Some(obj) = item.as_object_mut() {
                    strip_redundant_alias(obj, "topics", "topicIds");
                }
            }
        }
    }
    if let Some(rels) = root.get_mut("relationships").and_then(Value::as_array_mut) {
        for rel in rels {
            if let Some(obj) = rel.as_object_mut() {
                strip_redundant_alias(obj, "source", "sourceId");
                strip_redundant_alias(obj, "target", "targetId");
            }
        }
    }
}

fn take_sheet(mut payload: Value) -> Result<(Sheet, Map<String, Value>), String> {
    if let Value::Object(mut map) = payload {
        if let Some(mut sheet_val) = map.remove("sheet") {
            normalize_legacy_sheet_aliases(&mut sheet_val);
            let sheet: Sheet = serde_json::from_value(sheet_val)
                .map_err(|error| format!("Invalid mindmap sheet: {error}"))?;
            return Ok((sheet, map));
        }
        payload = Value::Object(map);
    }
    normalize_legacy_sheet_aliases(&mut payload);
    let sheet: Sheet = serde_json::from_value(payload)
        .map_err(|error| format!("Invalid mindmap sheet: {error}"))?;
    Ok((sheet, Map::new()))
}

fn layout(payload: Value) -> Result<Value, String> {
    let (sheet, mut map) = take_sheet(payload)?;
    let dark = map.get("dark").and_then(Value::as_bool).unwrap_or(false);
    let host_paper = map.remove("hostPaper").and_then(|v| v.as_str().map(str::to_owned));
    let host_ink = map.remove("hostInk").and_then(|v| v.as_str().map(str::to_owned));
    let resources: Option<HashMap<String, String>> = map
        .remove("resources")
        .and_then(|v| serde_json::from_value(v).ok());
    let computed = compute_sheet_layout_for_surface(
        &sheet,
        dark,
        resources.as_ref(),
        host_paper.as_deref(),
        host_ink.as_deref(),
    );
    serde_json::to_value(computed).map_err(|error| format!("Failed to serialize layout: {error}"))
}

fn catalog() -> Value {
    let skeletons: Vec<Value> = Skeleton::ALL
        .iter()
        .map(|s| {
            json!({
                "key": s.as_key(),
                "titleZh": s.title_zh(),
                "supportsTapered": s.supports_tapered_branches(),
            })
        })
        .collect();
    let themes: Vec<Value> = MIND_MAP_THEMES
        .iter()
        .map(|t| {
            json!({
                "id": t.id,
                "nameZh": t.name_zh,
                "nameEn": t.name_en,
                "lightCanvasBg": t.light_canvas_bg,
                "darkCanvasBg": t.dark_canvas_bg,
                "rootFill": t.root_fill,
                "rootText": t.root_text,
                "rainbow": t.rainbow,
            })
        })
        .collect();
    json!({ "skeletons": skeletons, "themes": themes })
}

fn export_svg(payload: Value) -> Result<Value, String> {
    let (sheet, map) = take_sheet(payload)?;
    let options = SvgExportOptions {
        dark_mode: map.get("dark").and_then(Value::as_bool).unwrap_or(false),
        transparent_background: map
            .get("transparent")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        padding: map
            .get("padding")
            .and_then(Value::as_f64)
            .filter(|v| v.is_finite())
            .map(|v| v.clamp(0.0, 256.0))
            .unwrap_or(36.0),
    };
    let svg = export_sheet_svg(&sheet, &options);
    Ok(json!({ "svg": svg }))
}

const MAX_XMIND_BASE64_BYTES: usize = 44 * 1024 * 1024; // ~32 MiB binary archive

fn import_xmind(payload: &Value) -> Result<Value, String> {
    let b64 = payload
        .get("base64")
        .and_then(Value::as_str)
        .ok_or_else(|| "base64 payload is required".to_owned())?;
    if b64.len() > MAX_XMIND_BASE64_BYTES {
        return Err("XMind archive exceeds the 32 MiB import limit".to_owned());
    }
    let bytes = decode_resource(b64).map_err(|error| format!("Invalid base64: {error}"))?;
    let workbook =
        read_xmind_bytes(&bytes).map_err(|error| format!("Failed to read XMind archive: {error}"))?;
    let val = serde_json::to_value(&workbook)
        .map_err(|error| format!("Failed to serialize workbook: {error}"))?;
    Ok(json!({ "workbook": val }))
}

fn export_xmind(payload: Value) -> Result<Value, String> {
    let Value::Object(mut map) = payload else {
        return Err("workbook or sheet is required".to_owned());
    };
    let workbook: Workbook = if let Some(mut wb) = map.remove("workbook") {
        if let Some(sheets) = wb.get_mut("sheets").and_then(Value::as_array_mut) {
            for sheet in sheets {
                normalize_legacy_sheet_aliases(sheet);
            }
        }
        serde_json::from_value(wb).map_err(|error| format!("Invalid workbook: {error}"))?
    } else if let Some(mut sheet_val) = map.remove("sheet") {
        normalize_legacy_sheet_aliases(&mut sheet_val);
        let sheet: Sheet = serde_json::from_value(sheet_val)
            .map_err(|error| format!("Invalid sheet: {error}"))?;
        Workbook::single_sheet(sheet)
    } else {
        return Err("workbook or sheet is required".to_owned());
    };
    let bytes = write_xmind_bytes(&workbook)
        .map_err(|error| format!("Failed to write XMind archive: {error}"))?;
    Ok(json!({ "base64": encode_resource(&bytes) }))
}

fn parse_format(map: &Map<String, Value>) -> LiveCodeFormat {
    match map.get("format").and_then(Value::as_str).unwrap_or("markdown") {
        "mermaid" => LiveCodeFormat::Mermaid,
        _ => LiveCodeFormat::Markdown,
    }
}

fn parse_code(payload: Value) -> Result<Value, String> {
    let Value::Object(mut map) = payload else {
        return Err("text is required".to_owned());
    };
    let format = parse_format(&map);
    let text = map
        .remove("text")
        .and_then(|v| match v { Value::String(s) => Some(s), _ => None })
        .ok_or_else(|| "text is required".to_owned())?;
    let existing: Option<Sheet> = map
        .remove("existingSheet")
        .and_then(|mut v| {
            normalize_legacy_sheet_aliases(&mut v);
            serde_json::from_value(v).ok()
        });
    let parsed = parse_live_code(&text, format, existing.as_ref());
    serde_json::to_value(parsed).map_err(|error| format!("Failed to serialize parse result: {error}"))
}

fn serialize_code(payload: Value) -> Result<Value, String> {
    let (sheet, map) = take_sheet(payload)?;
    let format = parse_format(&map);
    let text = serialize_live_code(&sheet, format);
    Ok(json!({ "text": text }))
}
