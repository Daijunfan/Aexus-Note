//! Portable renderers for the original Swift document model.
use super::{paragraph_text, validate};
use crate::search::escape_html;
use crate::{Error, Result};
use serde_json::Value;

mod extensions;
use extensions::{extension, visual_link};

pub(crate) fn to_markdown(document: &Value) -> Result<String> {
    validate(document)?;
    let mut output = Vec::new();
    if let Some(segments) = document["segments"].as_array() {
        for segment in segments {
            if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                let mut number = 0_usize;
                for paragraph in paragraphs {
                    let style = paragraph["style"].as_str().unwrap_or("body");
                    if style == "numberedList" { number += 1; } else { number = 0; }
                    let text = paragraph["runs"].as_array().map(|runs| runs.iter().map(markdown_run).collect::<String>()).unwrap_or_default();
                    let indent = "  ".repeat(paragraph["indentLevel"].as_u64().unwrap_or(0).min(64) as usize);
                    output.push(match style {
                        "title" => format!("# {text}"),
                        "heading" => format!("## {text}"),
                        "subheading" => format!("### {text}"),
                        "monostyled" => format!("\u{0060}\u{0060}\u{0060}{}\n{}\n\u{0060}\u{0060}\u{0060}",paragraph["codeLanguage"].as_str().unwrap_or(""),paragraph_text(paragraph)),
                        "blockQuote" => format!("{indent}> {text}"),
                        "checklist" => format!("{indent}- [{}] {text}",if paragraph["isChecked"].as_bool().unwrap_or(false) {"x"} else {" "}),
                        "bulletList" | "dashedList" => format!("{indent}- {text}"),
                        "numberedList" => format!("{indent}{number}. {text}"),
                        _ => format!("{indent}{text}"),
                    });
                }
                continue;
            }
            if let Some(rendered) = extension(segment, document, false) {
                output.push(rendered);
            } else if let Some(table) = segment.get("table") {
                let rows = table["data"]["rows"].as_array().cloned().unwrap_or_default();
                let width = rows.iter().filter_map(Value::as_array).map(Vec::len).max().unwrap_or(0);
                let mut lines = Vec::new();
                for (index,row) in rows.iter().enumerate() {
                    let cells: Vec<String> = (0..width).map(|column| row[column].as_str().unwrap_or("").to_owned()).collect();
                    lines.push(format!("| {} |",cells.join(" | ")));
                    if index == 0 { lines.push(format!("| {} |",vec!["---";width].join(" | "))); }
                }
                output.push(lines.join("\n"));
            } else if let Some(attachment) = segment.get("attachment") {
                output.push(format!("![Attachment]({})",attachment["attachmentId"].as_str().unwrap_or("")));
            } else if segment.get("sketch").is_some() {
                output.push("_[Inline Sketch]_".into());
            } else if let Some(audio) = segment.get("audio") {
                let seconds = audio["duration"].as_f64().unwrap_or(0.0).round() as i64;
                output.push(match audio["transcript"].as_str().filter(|text| !text.is_empty()) {
                    Some(transcript) => format!("_[Audio Recording ({seconds}s)]: {transcript}_"),
                    None => format!("_[Audio Recording ({seconds}s)]_"),
                });
            } else if let Some(bookmark) = segment.get("bookmark") {
                let url = bookmark["url"].as_str().unwrap_or("");
                let title = bookmark["title"].as_str().filter(|title| !title.is_empty()).unwrap_or(url);
                output.push(format!("[{title}]({url})"));
            } else if segment.get("divider").is_some() {
                output.push("---".into());
            } else if let Some(diagram) = segment.get("drawioDiagram") {
                output.push(format!("_[Embedded Aexus Pad Diagram ({}): {}]_",diagram["caption"].as_str().filter(|text| !text.is_empty()).unwrap_or("Aexus Pad Diagram"),diagram["diagramId"].as_str().unwrap_or("")));
            } else if let Some(latex) = segment.get("latex") {
                output.push(format!("\u{0024}\u{0024}\n{}\n\u{0024}\u{0024}",latex["expression"].as_str().unwrap_or("")));
            } else {
                return Err(Error::Message("This document has a segment unsupported by Markdown export; use JSON to preserve it.".into()));
            }
        }
    }
    Ok(output.join("\n"))
}

fn markdown_run(run: &Value) -> String {
    if run["visualLink"].is_object() { return visual_link(&run["visualLink"], run["text"].as_str(), false); }
    let raw = run["text"].as_str().unwrap_or("");
    if let Some(latex) = run["latexExpression"].as_str().filter(|text| !text.is_empty()) {
        return format!("\u{0024}{latex}\u{0024}");
    }
    let mut text = raw.to_owned();
    if run["isInlineCode"].as_bool().unwrap_or(false) { text = format!("\u{0060}{text}\u{0060}"); }
    if run["isBold"].as_bool().unwrap_or(false) { text = format!("**{text}**"); }
    if run["isItalic"].as_bool().unwrap_or(false) { text = format!("*{text}*"); }
    if run["isStrikethrough"].as_bool().unwrap_or(false) { text = format!("~~{text}~~"); }
    if let Some(url) = run["link"]["url"]["_0"].as_str() {
        text = format!("[{raw}]({url})");
    } else if let Some(note) = run["link"].get("note") {
        text = format!("[[{}]]",note["title"].as_str().unwrap_or(raw));
    }
    text
}

pub(crate) fn to_html(document: &Value, title: &str) -> Result<String> {
    validate(document)?;
    let mut blocks = Vec::new();
    if let Some(segments) = document["segments"].as_array() {
        for segment in segments {
            if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                for paragraph in paragraphs {
                    let text = paragraph["runs"].as_array().map(|runs| runs.iter().map(html_run).collect::<String>()).unwrap_or_default();
                    let indent = paragraph["indentLevel"].as_u64().unwrap_or(0).saturating_mul(20);
                    let attribute = if indent == 0 { String::new() } else { format!(" style=\"margin-left:{indent}px\"") };
                    blocks.push(match paragraph["style"].as_str().unwrap_or("body") {
                        "title" => format!("<h1{attribute}>{text}</h1>"),
                        "heading" => format!("<h2{attribute}>{text}</h2>"),
                        "subheading" => format!("<h3{attribute}>{text}</h3>"),
                        "monostyled" => format!("<pre{attribute}><code>{}</code></pre>",escape_html(&paragraph_text(paragraph))),
                        "blockQuote" => format!("<blockquote{attribute}>{text}</blockquote>"),
                        "checklist" => {
                            let checked = paragraph["isChecked"].as_bool().unwrap_or(false);
                            format!("<div class=\"checklist\"{attribute}><input type=\"checkbox\" disabled{}> <span{}>{text}</span></div>",if checked {" checked"} else {""},if checked {" class=\"checked\""} else {""})
                        }
                        "bulletList" | "dashedList" => format!("<ul{attribute}><li>{text}</li></ul>"),
                        "numberedList" => format!("<ol{attribute}><li>{text}</li></ol>"),
                        _ => format!("<p{attribute}>{}</p>",if text.is_empty() {"&nbsp;"} else {&text}),
                    });
                }
            } else if let Some(rendered) = extension(segment, document, true) {
                blocks.push(rendered);
            } else if let Some(table) = segment.get("table") {
                let mut html = String::from("<table>");
                if let Some(rows) = table["data"]["rows"].as_array() {
                    for (index,row) in rows.iter().enumerate() {
                        html.push_str("<tr>");
                        let tag = if index == 0 && table["data"]["hasHeaderRow"].as_bool().unwrap_or(false) {"th"} else {"td"};
                        if let Some(cells) = row.as_array() {
                            for cell in cells { html.push_str(&format!("<{tag}>{}</{tag}>",escape_html(cell.as_str().unwrap_or("")))); }
                        }
                        html.push_str("</tr>");
                    }
                }
                html.push_str("</table>");
                blocks.push(html);
            } else if let Some(bookmark) = segment.get("bookmark") {
                let url = bookmark["url"].as_str().unwrap_or("");
                let title = bookmark["title"].as_str().unwrap_or(url);
                let description = bookmark["descriptionText"].as_str().map(|text| format!("<div class=\"bookmark-desc\">{}</div>",escape_html(text))).unwrap_or_default();
                blocks.push(format!("<div class=\"bookmark\"><a href=\"{}\">{}</a>{description}</div>",escape_html(url),escape_html(title)));
            } else if let Some(attachment) = segment.get("attachment") {
                blocks.push(format!("<p class=\"attachment\">Attachment: {}</p>",escape_html(attachment["attachmentId"].as_str().unwrap_or(""))));
            } else if segment.get("sketch").is_some() {
                blocks.push("<p class=\"attachment\">[Sketch]</p>".into());
            } else if let Some(audio) = segment.get("audio") {
                let fallback = format!("Audio Recording ({}s)",audio["duration"].as_f64().unwrap_or(0.0).round() as i64);
                blocks.push(format!("<p class=\"attachment\">{}</p>",escape_html(audio["transcript"].as_str().unwrap_or(&fallback))));
            } else if segment.get("divider").is_some() {
                blocks.push("<hr>".into());
            } else if let Some(diagram) = segment.get("drawioDiagram") {
                blocks.push(format!("<div class=\"embedded-drawio\" data-diagram-id=\"{}\">[Embedded Aexus Pad: {}]</div>",escape_html(diagram["diagramId"].as_str().unwrap_or("")),escape_html(diagram["caption"].as_str().filter(|text| !text.is_empty()).unwrap_or("Aexus Pad Diagram"))));
            } else if let Some(latex) = segment.get("latex") {
                blocks.push(format!("<div class=\"math-block\">\u{0024}\u{0024}{}\u{0024}\u{0024}</div>",escape_html(latex["expression"].as_str().unwrap_or(""))));
            } else {
                return Err(Error::Message("This document has a segment unsupported by HTML export; use JSON to preserve it.".into()));
            }
        }
    }
    Ok(format!("<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>{}</title><style>\n{}\n</style></head><body>\n{}\n</body></html>",escape_html(title),HTML_STYLE,blocks.join("\n")))
}

fn html_run(run: &Value) -> String {
    if run["visualLink"].is_object() { return visual_link(&run["visualLink"], run["text"].as_str(), true); }
    if let Some(latex) = run["latexExpression"].as_str().filter(|text| !text.is_empty()) {
        return format!("<span class=\"math-inline\">\u{0024}{}\u{0024}</span>",escape_html(latex));
    }
    let mut text = escape_html(run["text"].as_str().unwrap_or(""));
    for (field,tag) in [("isInlineCode","code"),("isBold","strong"),("isItalic","em"),("isUnderline","u"),("isStrikethrough","s")] {
        if run[field].as_bool().unwrap_or(false) { text = format!("<{tag}>{text}</{tag}>"); }
    }
    if let Some(color) = run["highlight"].as_str() {
        let palette = match color {
            "purple" => Some(("#AF52DE","#EBD9FA")),
            "pink" => Some(("#FF2D55","#FFD6E0")),
            "orange" => Some(("#FF9500","#FFE5C2")),
            "mint" => Some(("#00C7BE","#CCF5F2")),
            "blue" => Some(("#007AFF","#D1E7FF")),
            _ => None,
        };
        if let Some((ink,background)) = palette {
            text = format!("<mark style=\"background:{background};color:{ink}\">{text}</mark>");
        }
    }
    if let Some(url) = run["link"]["url"]["_0"].as_str() {
        text = format!("<a href=\"{}\">{text}</a>",escape_html(url));
    }
    text
}

const HTML_STYLE: &str = r##"body{font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif;max-width:740px;margin:40px auto;padding:0 24px;color:#1c1c1e;line-height:1.6}h1{font-size:28px;margin-bottom:12px}h2{font-size:21px;margin-top:22px}h3{font-size:17px;margin-top:16px}
pre{background:#f4f4f6;padding:12px 14px;border-radius:8px;overflow-x:auto;font-family:ui-monospace,SFMono-Regular,Menlo,monospace}code{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;background:#f0f0f2;padding:1px 4px;border-radius:4px}blockquote{border-left:3px solid #e5a900;padding-left:12px;color:#555;margin-left:0}
table{border-collapse:collapse;width:100%;margin:14px 0}th,td{border:1px solid #d1d1d6;padding:8px 10px;text-align:left}th{background:#fbf5db}.checked{text-decoration:line-through;color:#8e8e93}hr{border:none;border-top:1px solid #e5e5ea;margin:20px 0}"##;

fn view_name(value: Option<&str>) -> &str {
    match value { Some("list") => "List", Some("board") => "Board", Some("table") => "Table", Some("calendar") => "Calendar", Some("gallery") => "Gallery", Some("timeline") => "Timeline", _ => "Default" }
}
