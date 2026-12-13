//! One authorized note projected exactly like ImportExportService.makeAttributedString.
use serde_json::{json, Value};

use crate::{rich_text::document::{export_spans, ExportSpan}, routing::Store};

pub(super) struct NoteOutput {
    pub(super) id: String,
    pub(super) title: String,
    pub(super) spans: Vec<ExportSpan>,
}

pub(super) fn title_localized(note: &Value, english: bool) -> String {
    note["title"].as_str().filter(|value| !value.is_empty())
        .unwrap_or(if english { "Untitled Note" } else { "未命名笔记" }).to_owned()
}

pub(super) fn prepare(store: &Store, id: &str, english: bool) -> Result<NoteOutput, String> {
    if id.trim().is_empty() {
        return Err("A note identifier is required.".to_owned());
    }
    let note = store.execute_core("note.get", json!({ "id": id }))?;
    let id = note["id"].as_str()
        .ok_or_else(|| "The note projection has no identifier.".to_owned())?.to_owned();
    // This shared projector enforces deleted/locked authorization and preserves
    // the reference's plain table text, paragraph fonts and omitted image blocks.
    // No core mutex is held during native layout or an operating-system dialog.
    let spans = export_spans(&note)?;
    Ok(NoteOutput { id, title: title_localized(&note, english), spans })
}

pub(super) fn pdf_filename(title: &str, english: bool) -> String {
    let stem: String = title.chars().take(80)
        .map(|character| if character.is_control() || "\\/:*?\"<>|".contains(character) { '-' } else { character })
        .collect();
    let stem = stem.trim_matches([' ', '.']);
    let fallback = if english { "Untitled Note" } else { "未命名笔记" };
    format!("{}.pdf", if stem.is_empty() { fallback } else { stem })
}

/// WebView2 renders the same attributed-span content; this never invokes HTML
/// export or inserts attachment images, table markup, hyperlinks or authored run formatting.
#[cfg(target_os = "windows")]
pub(super) fn windows_html(
    spans: &[ExportSpan], title: &str, mode: super::renderer::Mode,
) -> Result<String, String> {
    use crate::rich_text::document::FontWeight;

    // Some Windows locales resolve system-ui to a CJK font whose low
    // underscore splits identifiers in PDFKit. Keep complete text runs and
    // let the system supply glyphs outside Segoe UI's coverage.
    let proportional = match mode {
        super::renderer::Mode::Pdf => "'Segoe UI',system-ui,sans-serif",
        super::renderer::Mode::Print => "system-ui,sans-serif",
    };
    let mut html = format!(
        "<!doctype html><html><head><meta charset=\"utf-8\"><title>{}</title><style>{WINDOWS_STYLE}</style></head><body><pre>",
        escape_html(title),
    );
    for span in spans {
        let weight = match span.weight {
            FontWeight::Regular => 400,
            FontWeight::Semibold => 600,
            FontWeight::Bold => 700,
        };
        let family = if span.monospaced { "ui-monospace,Consolas,monospace" } else { proportional };
        html.push_str(&format!(
            "<span style=\"font-family:{family};font-size:{}pt;font-weight:{weight}\">{}</span>",
            span.points, escape_html(&span.text),
        ));
        if html.len() > 128 * 1024 * 1024 {
            return Err("The native note output exceeds the 128 MiB document limit.".to_owned());
        }
    }
    html.push_str("</pre></body></html>");
    Ok(html)
}

#[cfg(target_os = "windows")]
fn escape_html(value: &str) -> String {
    value.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
        .replace('"', "&quot;").replace('\'', "&#39;")
}

#[cfg(target_os = "windows")]
const WINDOWS_STYLE: &str = r#"
@page{size:letter}
html{color-scheme:light;background:white}
body{margin:0;padding:0;background:white;color:#000}
pre{margin:0;padding:0;font-family:system-ui,sans-serif;font-size:13pt;line-height:normal;white-space:pre-wrap;overflow-wrap:anywhere;tab-size:8}
"#;
