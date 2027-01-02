//! Lossless Swift NoteDocument helpers. Database schema v7 still stores body schema v1.
pub(crate) mod html;
pub(crate) mod rtf;
mod markdown;
mod render;
pub(crate) use markdown::{from_markdown, inline_runs};
pub(crate) use render::{escape_markdown_table_cell, to_html, to_markdown};

use crate::util::new_id;
use crate::{Error, Result};
use regex::Regex;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::sync::OnceLock;
use unicode_segmentation::UnicodeSegmentation;

pub fn from_text(text: &str) -> Value {
    let normalized = text.replace("\r\n", "\n").replace('\r', "\n");
    let paragraphs: Vec<Value> = normalized.split('\n').map(|line| paragraph(line, "body")).collect();
    json!({"schemaVersion":1,"segments":[{"richText":{"id":new_id(),"paragraphs":paragraphs}}]})
}

pub(crate) fn paragraph(text: &str, style: &str) -> Value {
    json!({
        "id":new_id(),"style":style,"runs":[{
            "id":new_id(),"text":text,"isBold":false,"isItalic":false,
            "isUnderline":false,"isStrikethrough":false,"isInlineCode":false,
            "fontSizeDelta":0
        }],"isChecked":false,"indentLevel":0,"isCollapsed":false,"alignment":"leading"
    })
}

pub(crate) fn validate(document: &Value) -> Result<()> {
    if !document.is_object() || document.get("schemaVersion").and_then(Value::as_u64).is_none() {
        return Err(Error::Message("A note document requires a numeric schemaVersion.".into()));
    }
    let segments = document.get("segments").and_then(Value::as_array)
        .ok_or_else(|| Error::Message("A note document requires a segments array.".into()))?;
    for segment in segments {
        let object = segment.as_object().ok_or_else(|| Error::Message("Each document segment must be an object.".into()))?;
        if let Some(kind) = segment.get("type").and_then(Value::as_str) {
            match kind {
                "database" => { crate::util::required_str(segment, "databaseId")?; }
                "visualLink" => {
                    crate::util::required_str(segment, "targetId")?;
                    if !matches!(segment["targetKind"].as_str(), Some("note"|"page"|"pad"|"diagram"|"map"|"mindmap"))
                        || !segment["displayMode"].is_null()
                           && !matches!(segment["displayMode"].as_str(), Some("card"|"inline"|"preview")) {
                        return Err(Error::Message("Invalid visualLink targetKind or displayMode".into()));
                    }
                }
                "toggle" | "callout" | "columns" | "bookmark" | "toc" | "noteBlocks" => {}
                _ => return Err(Error::Message(format!("Unknown document segment type: {kind}"))),
            }
            crate::util::required_str(segment, "id")?;
            continue;
        }
        if object.len() != 1 {
            return Err(Error::Message("Each document segment must have exactly one Swift enum case.".into()));
        }
        if let Some(rich) = segment.get("richText") {
            let paragraphs = rich.get("paragraphs").and_then(Value::as_array)
                .ok_or_else(|| Error::Message("A richText segment requires paragraphs.".into()))?;
            for paragraph in paragraphs {
                if !paragraph.is_object() {
                    return Err(Error::Message("A paragraph must be an object.".into()));
                }
                if let Some(runs) = paragraph.get("runs") {
                    let runs = runs.as_array().ok_or_else(|| Error::Message("Paragraph runs must be an array.".into()))?;
                    for run in runs {
                        if !run.is_object() || run.get("text").is_some_and(|text| !text.is_string()) {
                            return Err(Error::Message("TextRun text must be a string.".into()));
                        }
                    }
                }
            }
        } else if let Some(rich_rows) = segment.get("table").and_then(|t| t.get("data")).and_then(|d| d.get("richRows")) {
            if !rich_rows.is_null() {
                let rows = rich_rows.as_array().ok_or_else(|| Error::Message("Table richRows must be an array.".into()))?;
                for row in rows {
                    let cells = row.as_array().ok_or_else(|| Error::Message("Table richRows row must be an array.".into()))?;
                    for cell in cells {
                        let runs = cell.as_array().ok_or_else(|| Error::Message("Table richRows cell must be an array.".into()))?;
                        for run in runs {
                            if !run.is_object() || run.get("text").is_some_and(|text| !text.is_string()) {
                                return Err(Error::Message("Table cell TextRun text must be a string.".into()));
                            }
                        }
                    }
                }
            }
        }
    }
    Ok(())
}

pub(crate) fn paragraph_text(paragraph: &Value) -> String {
    run_text(&paragraph["runs"])
}

fn run_text(runs: &Value) -> String {
    runs.as_array().into_iter().flatten().filter_map(|run| {
        run["text"].as_str().filter(|s| !s.is_empty()).or_else(|| run["visualLink"]["title"].as_str())
    }).collect()
}

pub(crate) fn prefix(text: &str, length: usize) -> String {
    text.graphemes(true).take(length).collect()
}

pub(crate) fn character_count(text: &str) -> usize {
    text.graphemes(true).count()
}

// Only user-visible fields are indexed. Keep IDs, URLs of private media and layout metadata out.
fn extension_text(value: &Value, blocks: &mut Vec<String>) {
    match value {
        Value::String(text) => append_nonempty(blocks, text),
        Value::Array(parts) => for part in parts { extension_text(part, blocks); },
        Value::Object(fields) => {
            for key in ["title","summary","subtitle","description","descriptionText","caption","label","text",
                        "runs","richRuns","url","bookmarkURL","body","content","richText","paragraphs",
                        "children","columns","blocks","segments","noteBlocks","toggle","callout","bookmark",
                        "visualLink","database","toc"] {
                let Some(child) = fields.get(key) else { continue; };
                if matches!(key, "runs" | "richRuns") {
                    // Formatting boundaries do not split words. Page blocks also mirror runs in text.
                    let text = run_text(child);
                    if value["text"].as_str() != Some(&text) { append_nonempty(blocks, &text); }
                } else { extension_text(child, blocks); }
            }
        }
        _ => {}
    }
}

pub fn analyze(document: &Value) -> Result<Value> {
    validate(document)?;
    let mut blocks = Vec::new();
    let mut tags = Vec::new();
    let mut seen_tags = HashSet::new();
    let mut checklist = false;
    let mut attachments = false;
    let mut tables = false;
    let mut sketches = false;
    let mut links = false;
    let mut math = false;
    let mut thumbnail: Option<String> = None;
    let mut latex_fallback: Option<String> = None;
    if let Some(segments) = document["segments"].as_array() {
        for segment in segments {
            let kind = segment["type"].as_str().or_else(|| segment.as_object()?.keys().next().map(String::as_str));
            if matches!(kind, Some("toggle"|"callout"|"columns"|"toc"|"noteBlocks"|"database"|"visualLink"))
                || segment["type"] == "bookmark" {
                links |= matches!(kind, Some("bookmark"|"visualLink"));
                tables |= kind == Some("database");
                let before = blocks.len();
                extension_text(segment, &mut blocks);
                if blocks.len() == before {
                    if let Some(label) = segment["viewType"].as_str().or_else(|| segment["targetKind"].as_str()) {
                        append_nonempty(&mut blocks, label);
                    }
                }
                continue;
            }
            if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                for paragraph in paragraphs {
                    checklist |= paragraph["style"].as_str() == Some("checklist");
                    if let Some(runs) = paragraph["runs"].as_array() {
                        for run in runs {
                            if let Some(tag) = run["tagName"].as_str() {
                                push_tag(&mut tags, &mut seen_tags, tag);
                            }
                            links |= !run["link"].is_null() || run["visualLink"].is_object();
                            math |= !run["mathResult"].is_null() || !run["latexExpression"].is_null();
                        }
                    }
                    let text = paragraph_text(paragraph);
                    for (_, _, tag) in tag_spans(&text) {
                        push_tag(&mut tags, &mut seen_tags, &tag);
                    }
                    links |= !text_references(&text).is_empty();
                    // Stored explicit math runs are authoritative; plain expressions are
                    // recognized conservatively so prose ending in '=' is not classified.
                    if text.trim_end().ends_with('=') {
                        let expression = text.trim().trim_end_matches('=').trim();
                        math |= !expression.is_empty()
                            && expression.chars().any(|c| c.is_ascii_digit())
                            && expression.chars().all(|c| c.is_ascii_digit() || c.is_whitespace() || "+-*/%^().,=".contains(c));
                    }
                    blocks.push(text);
                }
            } else if let Some(table) = segment.get("table") {
                tables = true;
                if let Some(rich_rows) = table["data"]["richRows"].as_array() {
                    let mut row_lines = Vec::with_capacity(rich_rows.len());
                    for row in rich_rows {
                        let Some(cells) = row.as_array() else { continue; };
                        let mut cell_texts = Vec::with_capacity(cells.len());
                        for cell in cells {
                            if let Some(runs) = cell.as_array() {
                                for run in runs {
                                    if let Some(tag) = run["tagName"].as_str() {
                                        push_tag(&mut tags, &mut seen_tags, tag);
                                    }
                                    links |= !run["link"].is_null() || run["visualLink"].is_object();
                                    math |= !run["mathResult"].is_null() || !run["latexExpression"].is_null();
                                }
                            }
                            let cell_text = run_text(cell);
                            for (_, _, tag) in tag_spans(&cell_text) {
                                push_tag(&mut tags, &mut seen_tags, &tag);
                            }
                            links |= !text_references(&cell_text).is_empty();
                            cell_texts.push(cell_text);
                        }
                        row_lines.push(cell_texts.join("\t"));
                    }
                    append_nonempty(&mut blocks, &row_lines.join("\n"));
                } else if let Some(rows) = table["data"]["rows"].as_array() {
                    let mut row_lines = Vec::with_capacity(rows.len());
                    for row in rows {
                        let Some(cells) = row.as_array() else { continue; };
                        let mut cell_texts = Vec::with_capacity(cells.len());
                        for cell in cells {
                            let (plain, runs) = markdown::parse_table_cell(cell.as_str().unwrap_or(""));
                            for run in &runs {
                                links |= !run["link"].is_null() || run["visualLink"].is_object();
                                math |= !run["mathResult"].is_null() || !run["latexExpression"].is_null();
                            }
                            for (_, _, tag) in tag_spans(&plain) {
                                push_tag(&mut tags, &mut seen_tags, &tag);
                            }
                            links |= !text_references(&plain).is_empty();
                            cell_texts.push(plain);
                        }
                        row_lines.push(cell_texts.join("\t"));
                    }
                    append_nonempty(&mut blocks, &row_lines.join("\n"));
                }
            } else if segment.get("attachment").is_some() {
                attachments = true;
            } else if let Some(sketch) = segment.get("sketch") {
                sketches = true;
                if thumbnail.is_none() {
                    thumbnail = sketch["sketchData"]["previewAttachmentId"].as_str().map(str::to_owned);
                }
            } else if let Some(audio) = segment.get("audio") {
                attachments = true;
                if let Some(transcript) = audio["transcript"].as_str().filter(|s| !s.is_empty()) {
                    blocks.push(transcript.to_owned());
                }
            } else if let Some(bookmark) = segment.get("bookmark") {
                links = true;
                let parts: Vec<&str> = ["title", "descriptionText", "url"].iter()
                    .filter_map(|key| bookmark[*key].as_str()).map(str::trim)
                    .filter(|s| !s.is_empty()).collect();
                if !parts.is_empty() { blocks.push(parts.join(" — ")); }
            } else if let Some(latex) = segment.get("latex") {
                math = true;
                if let Some(expression) = latex["expression"].as_str().map(str::trim).filter(|s| !s.is_empty()) {
                    blocks.push(expression.to_owned());
                    if latex_fallback.is_none() { latex_fallback = Some(expression.to_owned()); }
                }
            } else if let Some(diagram) = segment.get("drawioDiagram") {
                if let Some(caption) = diagram["caption"].as_str() { append_nonempty(&mut blocks, caption); }
            }
        }
    }
    let plain_text = blocks.join("\n");
    let mut lines = plain_text.lines().map(str::trim).filter(|line| !line.is_empty());
    let title = lines.next().unwrap_or("New Note").to_owned();
    let mut snippet_parts = Vec::new();
    let mut count = 0;
    for line in lines {
        if count >= 260 { break; }
        count += character_count(line) + 1;
        snippet_parts.push(line);
    }
    let mut snippet = snippet_parts.join(" ");
    if snippet.is_empty() { snippet = latex_fallback.unwrap_or_default(); }
    Ok(json!({
        "title":title,"snippet":prefix(&snippet,240),"plainText":plain_text,
        "tags":tags,"hasChecklist":checklist,"hasAttachments":attachments,
        "hasTables":tables,"hasSketches":sketches,"hasLinks":links,"hasMath":math,
        "wordCount":plain_text.split_whitespace().count(),"characterCount":character_count(&plain_text),
        "thumbnailAttachmentId":thumbnail
    }))
}

fn append_nonempty(blocks: &mut Vec<String>, text: &str) {
    if !text.trim().is_empty() { blocks.push(text.trim().to_owned()); }
}

fn push_tag(tags: &mut Vec<String>, seen: &mut HashSet<String>, raw: &str) {
    let tag = raw.trim_matches(|c: char| c == '#' || c.is_whitespace());
    if !tag.is_empty() && seen.insert(tag.to_lowercase()) { tags.push(tag.to_owned()); }
}

fn token_regex() -> Option<&'static Regex> {
    static TOKEN: OnceLock<Option<Regex>> = OnceLock::new();
    TOKEN.get_or_init(|| Regex::new(r"[A-Za-z0-9_\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}][A-Za-z0-9_/\-\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]*").ok()).as_ref()
}

fn boundary(character: Option<char>) -> bool {
    character.is_none_or(|c| c.is_whitespace() || "([{\"'“‘".contains(c))
}

fn is_hex_color(text: &str) -> bool {
    if ![3, 4, 6, 8].contains(&text.len()) || !text.bytes().all(|b| b.is_ascii_hexdigit()) { return false; }
    let digit = text.bytes().any(|b| b.is_ascii_digit());
    let upper = text.bytes().any(|b| b.is_ascii_uppercase());
    let lower = text.bytes().any(|b| b.is_ascii_lowercase());
    let mut chars = text.chars().map(|c| c.to_ascii_lowercase());
    let first = chars.next();
    digit || (upper && !lower) || chars.all(|c| Some(c) == first)
}

pub(crate) fn tag_spans(text: &str) -> Vec<(usize, usize, String)> {
    static URL: OnceLock<Option<Regex>> = OnceLock::new();
    let urls = URL.get_or_init(|| Regex::new(r#"(?i)(?:[a-z][a-z0-9+.\-]*://|www\.|mailto:)[^\s<>")\]]+"#).ok());
    let url_ranges: Vec<_> = urls.as_ref().map(|re| re.find_iter(text).map(|m| m.range()).collect()).unwrap_or_default();
    let Some(regex) = token_regex() else { return Vec::new(); };
    let mut spans = Vec::new();
    for (start, _) in text.match_indices('#') {
        if !boundary(text[..start].chars().next_back()) || url_ranges.iter().any(|r| r.contains(&start)) { continue; }
        let Some(token) = regex.find_at(text, start + 1).filter(|m| m.start() == start + 1) else { continue; };
        let name = token.as_str().trim_end_matches(['/', '-']);
        if name.is_empty() || is_hex_color(name) || name.chars().all(|c| c.is_numeric()) { continue; }
        spans.push((start, start + 1 + name.len(), name.to_owned()));
    }
    spans
}

pub(crate) fn rewrite_tag(document: &mut Value, old: &str, replacement: Option<&str>) {
    if let Some(segments) = document["segments"].as_array_mut() {
        for segment in segments {
            if let Some(paragraphs) = segment.get_mut("richText").and_then(|rich| rich.get_mut("paragraphs")).and_then(Value::as_array_mut) {
                for paragraph in paragraphs {
                    if let Some(runs) = paragraph.get_mut("runs").and_then(Value::as_array_mut) {
                        for run in runs {
                            if run["tagName"].as_str().is_some_and(|tag| tag.eq_ignore_ascii_case(old) || tag.to_lowercase() == old.to_lowercase()) {
                                if let Some(object) = run.as_object_mut() {
                                    match replacement {
                                        Some(tag) => { object.insert("tagName".into(), json!(tag)); }
                                        None => { object.remove("tagName"); }
                                    }
                                }
                            }
                            if let Some(text) = run["text"].as_str() {
                                let mut result = text.to_owned();
                                for (start, end, name) in tag_spans(text).into_iter().rev() {
                                    if name.to_lowercase() == old.to_lowercase() {
                                        result.replace_range(start..end, &replacement.map(|tag| format!("#{tag}")).unwrap_or_default());
                                    }
                                }
                                if replacement.is_none() { result = result.replace("  ", " ").trim_matches(' ').to_owned(); }
                                run["text"] = json!(result);
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Blank paragraphs can precede a matching H1, but a table or other block is content.
pub(crate) fn first_import_paragraph(document: &mut Value, skip: usize) -> Option<&mut Value> {
    document.get_mut("segments")?.as_array_mut()?.iter_mut()
        .map_while(|s| s.get_mut("richText")?.get_mut("paragraphs")?.as_array_mut())
        .flatten().skip(skip).find(|p| !paragraph_text(p).trim().is_empty())
}

/// Prepend an import title without replacing any source runs. Returns whether one was added.
pub(crate) fn apply_import_title(document: &mut Value, title: &str) -> Result<bool> {
    let title = title.trim();
    if title.is_empty() { return Ok(false); }
    if first_import_paragraph(document, 0).is_some_and(|p| {
        p["style"] == "title" && paragraph_text(p).trim().to_lowercase() == title.to_lowercase()
    }) {
        return Ok(false);
    }
    let segments = document["segments"].as_array_mut()
        .ok_or_else(|| Error::Message("A note document requires a segments array.".into()))?;
    let heading = paragraph(title, "title");
    if let Some(paragraphs) = segments.first_mut().and_then(|s| s.get_mut("richText"))
        .and_then(|rich| rich["paragraphs"].as_array_mut()) {
        paragraphs.insert(0, heading);
    } else {
        segments.insert(0, json!({"richText":{"id":new_id(),"paragraphs":[heading]}}));
    }
    Ok(true)
}

pub(crate) fn set_title(document: &mut Value, title: &str) -> Result<()> {
    validate(document)?;
    if let Some(segments) = document["segments"].as_array_mut() {
        for segment in segments.iter_mut() {
            if let Some(paragraphs) = segment.get_mut("richText").and_then(|rich| rich.get_mut("paragraphs")).and_then(Value::as_array_mut) {
                for paragraph in paragraphs {
                    if !paragraph_text(paragraph).trim().is_empty() {
                        let mut first = paragraph["runs"].as_array().and_then(|runs| runs.first()).cloned()
                            .unwrap_or_else(|| json!({"id":new_id(),"text":""}));
                        first["text"] = json!(title);
                        paragraph["runs"] = json!([first]);
                        return Ok(());
                    }
                }
            } else if segment.get("type").is_some() || segment_plain_text(segment).is_some_and(|text| !text.trim().is_empty()) {
                break;
            }
        }
        segments.insert(0, json!({"richText":{"id":new_id(),"paragraphs":[paragraph(title,"title")]}}));
    }
    Ok(())
}

fn segment_plain_text(segment: &Value) -> Option<&str> {
    segment["latex"]["expression"].as_str().or_else(|| segment["audio"]["transcript"].as_str())
        .or_else(|| segment["bookmark"]["title"].as_str()).or_else(|| segment["drawioDiagram"]["caption"].as_str())
        .or_else(|| segment["table"]["data"]["rows"][0][0].as_str())
}

#[derive(Clone, Debug)]
pub(crate) struct Reference {
    pub target_id: Option<String>,
    pub title: String,
    pub context: String,
}

pub(crate) fn references(document: &Value) -> Vec<Reference> {
    let mut refs = Vec::new();
    if let Some(segments) = document["segments"].as_array() {
        for segment in segments {
            if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                for paragraph in paragraphs {
                    let text = paragraph_text(paragraph);
                    let context = prefix(text.trim(), 160);
                    if let Some(runs) = paragraph["runs"].as_array() {
                        for run in runs {
                            if let Some(note) = run["link"].get("note") {
                                if let Some(id) = note["noteId"].as_str() {
                                    refs.push(Reference {
                                        target_id: Some(id.to_owned()),
                                        title: note["title"].as_str().unwrap_or("").to_owned(), context: context.clone(),
                                    });
                                }
                            }
                        }
                    }
                    refs.extend(text_references(&text));
                }
            } else if let Some(rich_rows) = segment["table"]["data"]["richRows"].as_array() {
                for row in rich_rows {
                    for cell in row.as_array().into_iter().flatten() {
                        let text = run_text(cell);
                        let context = prefix(text.trim(), 160);
                        for run in cell.as_array().into_iter().flatten() {
                            if let Some(note) = run["link"].get("note") {
                                if let Some(id) = note["noteId"].as_str() {
                                    refs.push(Reference {
                                        target_id: Some(id.to_owned()),
                                        title: note["title"].as_str().unwrap_or("").to_owned(),
                                        context: context.clone(),
                                    });
                                }
                            }
                        }
                        refs.extend(text_references(&text));
                    }
                }
            }
        }
    }
    refs
}

fn text_references(text: &str) -> Vec<Reference> {
    if !text.contains("[[") && !text.contains(">>") { return Vec::new(); }
    let mut refs = Vec::new();
    let mut seen = HashSet::new();
    for line in text.lines() {
        let context = prefix(line.trim(), 160);
        let mut add = |title: &str| {
            let title = title.trim();
            if !title.is_empty() && seen.insert(title.to_lowercase()) {
                refs.push(Reference { target_id: None, title: title.to_owned(), context: context.clone() });
            }
        };
        let mut remaining = line;
        while let Some(start) = remaining.find("[[") {
            remaining = &remaining[start + 2..];
            let Some(end) = remaining.find("]]") else { break; };
            if !remaining[..end].contains(['[', ']']) { add(&remaining[..end]); }
            remaining = &remaining[end + 2..];
        }
        for (start, _) in line.match_indices(">>") {
            if !boundary(line[..start].chars().next_back()) { continue; }
            let tail = &line[start + 2..];
            let end = tail.find(['<', '>']).unwrap_or(tail.len());
            add(tail[..end].trim().trim_end_matches(['.', ',', ';', ':', '!', '?', ')']).trim());
        }
    }
    refs
}
