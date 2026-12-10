use serde_json::{json, Value};
use uuid::Uuid;

#[derive(Clone, Copy)]
pub(crate) enum FontWeight {
    Regular,
    Semibold,
    Bold,
}

pub(crate) struct ExportSpan {
    pub text: String,
    pub points: u16,
    pub weight: FontWeight,
    pub monospaced: bool,
}

impl ExportSpan {
    fn new(text: String, style: &str) -> Self {
        let (points, weight, monospaced) = match style {
            "title" => (22, FontWeight::Bold, false),
            "heading" => (17, FontWeight::Semibold, false),
            "subheading" => (15, FontWeight::Semibold, false),
            "monostyled" => (12, FontWeight::Regular, true),
            _ => (13, FontWeight::Regular, false),
        };
        Self { text, points, weight, monospaced }
    }

    fn body(text: String) -> Self {
        Self::new(text, "body")
    }
}

/// Mirrors NoteDocument.fromPlainText followed by importedPlainText. Imported
/// native attributes are intentionally reduced to .string by the reference app.
pub(super) fn from_plain_text(text: &str) -> Value {
    let normalized = text.replace("\r\n", "\n");
    let mut promoted_title = false;
    let paragraphs: Vec<Value> = normalized
        .split('\n')
        .map(|line| {
            let style = if !promoted_title && !line.trim().is_empty() {
                promoted_title = true;
                "title"
            } else {
                "body"
            };
            json!({
                "id": Uuid::new_v4().to_string(),
                "style": style,
                "runs": [{
                    "id": Uuid::new_v4().to_string(), "text": line,
                    "isBold": false, "isItalic": false, "isUnderline": false,
                    "isStrikethrough": false, "isInlineCode": false, "fontSizeDelta": 0
                }],
                "isChecked": false, "indentLevel": 0, "isCollapsed": false,
                "alignment": "leading"
            })
        })
        .collect();
    json!({
        "schemaVersion": 1,
        "segments": [{"richText": {"id": Uuid::new_v4().to_string(), "paragraphs": paragraphs}}]
    })
}

/// This projection deliberately follows makeAttributedString rather than the
/// editor's richer NSAttributedString bridge, which file export never calls.
pub(crate) fn export_spans(note: &Value) -> Result<Vec<ExportSpan>, String> {
    if note.get("isDeleted").and_then(Value::as_bool) == Some(true) {
        return Err("A deleted note cannot be exported.".into());
    }
    if note.get("isLocked").and_then(Value::as_bool) == Some(true)
        && note.get("isUnlocked").and_then(Value::as_bool) != Some(true)
    {
        return Err("Unlock the note before exporting it.".into());
    }
    let segments = note.get("document")
        .and_then(|document| document.get("segments"))
        .and_then(Value::as_array)
        .ok_or_else(|| "The authorized note has no document segments.".to_owned())?;
    let mut spans = Vec::new();
    for segment in segments {
        let object = segment.as_object()
            .filter(|object| object.len() == 1)
            .ok_or_else(|| "A document segment must contain one Swift enum case.".to_owned())?;
        let (kind, data) = object.iter().next()
            .ok_or_else(|| "A document segment is empty.".to_owned())?;
        match kind.as_str() {
            "richText" => {
                let paragraphs = data.get("paragraphs").and_then(Value::as_array)
                    .ok_or_else(|| "A richText segment requires paragraphs.".to_owned())?;
                for paragraph in paragraphs {
                    let style = string(paragraph, "style")?;
                    let prefix = match style {
                        "checklist" if paragraph.get("isChecked").and_then(Value::as_bool) == Some(true) => "☑ ",
                        "checklist" => "☐ ",
                        "bulletList" => "• ",
                        "dashedList" => "- ",
                        "blockQuote" => "│ ",
                        _ => "",
                    };
                    let runs = paragraph.get("runs").and_then(Value::as_array)
                        .ok_or_else(|| "A paragraph requires text runs.".to_owned())?;
                    let mut text = prefix.to_owned();
                    for run in runs {
                        text.push_str(string(run, "text")?);
                    }
                    text.push('\n');
                    spans.push(ExportSpan::new(text, style));
                }
            }
            "table" => {
                let rows = data.get("data").and_then(|table| table.get("rows"))
                    .and_then(Value::as_array)
                    .ok_or_else(|| "A table segment requires rows.".to_owned())?;
                let mut lines = Vec::with_capacity(rows.len());
                for row in rows {
                    let cells = row.as_array()
                        .ok_or_else(|| "A table row must be an array.".to_owned())?
                        .iter().map(|cell| cell.as_str()
                            .ok_or_else(|| "A table cell must be text.".to_owned()))
                        .collect::<Result<Vec<_>, _>>()?;
                    lines.push(cells.join("\t"));
                }
                spans.push(ExportSpan::body(format!("{}\n", lines.join("\n"))));
            }
            "audio" => {
                if let Some(transcript) = data.get("transcript").and_then(Value::as_str)
                    .filter(|text| !text.is_empty())
                {
                    spans.push(ExportSpan::body(format!("{transcript}\n")));
                }
            }
            "bookmark" => {
                let url = string(data, "url")?;
                let title = data.get("title").and_then(Value::as_str).unwrap_or(url);
                spans.push(ExportSpan::body(format!("{title} ({url})\n")));
            }
            "divider" => spans.push(ExportSpan::body("────────────────────\n".into())),
            "latex" => spans.push(ExportSpan::body(format!("{}\n", string(data, "expression")?))),
            "drawioDiagram" => {
                let caption = data.get("caption").and_then(Value::as_str)
                    .map(str::trim).filter(|text| !text.is_empty())
                    .unwrap_or("Aexus Pad Diagram");
                spans.push(ExportSpan::body(format!("[Aexus Pad: {caption}]\n")));
            }
            "attachment" | "sketch" | "database" => {}
            other => return Err(format!("Unsupported document segment in RTF export: {other}")),
        }
    }
    if spans.iter().all(|span| span.text.is_empty()) {
        spans.push(ExportSpan::body(string(note, "title")?.to_owned()));
    }
    Ok(spans)
}

fn string<'a>(value: &'a Value, key: &str) -> Result<&'a str, String> {
    value.get(key).and_then(Value::as_str)
        .ok_or_else(|| format!("RTF document field {key} must be text."))
}
