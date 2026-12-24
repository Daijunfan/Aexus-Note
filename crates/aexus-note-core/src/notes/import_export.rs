//! File import and portable note exports. No database transaction is started here.
use crate::document;
use crate::util::{expanded_path, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

pub(super) fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "note.import" => import(conn,p),
        "note.export" => export(conn,p),
        "note.exportAll" => export_all(conn,p),
        _ => Err(Error::Message(format!("Unknown import/export operation: {op}"))),
    }
}

fn format_name(raw: &str) -> Result<&'static str> {
    match raw.to_ascii_lowercase().as_str() {
        "md" | "markdown" => Ok("markdown"),
        "txt" | "text" | "plain" => Ok("text"),
        "html" | "htm" => Ok("html"),
        "json" => Ok("json"),
        _ => Err(Error::Message(format!("Unsupported note format: {raw}"))),
    }
}

fn file_stem(path: &Path) -> Option<&str> {
    path.file_stem()?.to_str().map(str::trim).filter(|s| !s.is_empty())
}

pub(super) fn import_with_options(conn: &Connection, p: &Value, defer_incoming: bool) -> Result<Value> {
    for key in ["path", "filename", "format", "content", "title"] {
        if p.get(key).is_some_and(|value| !value.is_string()) {
            return Err(Error::Message(format!("Import {key} must be a string.")));
        }
    }
    let path = optional_str(p,"path").map(expanded_path).transpose()?;
    let filename = optional_str(p, "filename").map(str::trim).filter(|s| !s.is_empty()).map(Path::new);
    let title = optional_str(p, "title").map(str::trim).filter(|s| !s.is_empty());
    let stem = filename.and_then(file_stem).or_else(|| path.as_deref().and_then(file_stem));
    let inferred = filename.and_then(Path::extension).or_else(|| path.as_deref().and_then(Path::extension))
        .and_then(|extension| extension.to_str()).unwrap_or("text");
    let raw_format = optional_str(p,"format").unwrap_or(inferred).to_ascii_lowercase();
    let format = match raw_format.as_str() { "rtf" => "rtf", "rtfd" => "rtfd", other => format_name(other)? };
    let mut doc = if let Some(converted) = p.get("convertedDocument") {
        let doc = converted.get("document").unwrap_or(converted).clone();
        document::validate(&doc)?;
        doc
    } else {
        let bytes = match optional_str(p,"content") {
            Some(content) => content.as_bytes().to_vec(),
            None => {
                let input = path.as_ref().ok_or_else(|| Error::Message("Import requires path, content, or convertedDocument.".into()))?;
                let input = if format == "rtfd" { rtfd_text_file(input)? } else { input.clone() };
                fs::read(&input).map_err(|error| Error::Message(format!("Cannot read {}: {error}", input.display())))?
            }
        };
        decode_import(&bytes, format).map_err(|error| {
            let source = path.as_ref().map(|path| path.display().to_string()).unwrap_or_else(|| "inline content".into());
            Error::Message(format!("Cannot import {source}: {error}"))
        })?
    };
    if format == "json" {
        // A portable document already carries its own title.
        if let Some(title) = title {
            document::set_title(&mut doc, title)?;
        } else if document::analyze(&doc)?["title"] == "New Note" {
            if let Some(name) = stem { document::set_title(&mut doc, name)?; }
        }
    } else if let Some(name) = title.or(stem) {
        if document::apply_import_title(&mut doc, name)? {
            // Markdown H1s and native RTF conversions can already have a title style.
            if let Some(first) = document::first_import_paragraph(&mut doc, 1) {
                if first["style"] == "title" {
                    first["style"] = json!(if format == "markdown" { "heading" } else { "body" });
                }
            }
        }
    } else if format != "markdown" && p.get("convertedDocument").is_none() {
        // Unnamed plain-text imports retain the original first-line title convention.
        if let Some(first) = document::first_import_paragraph(&mut doc, 0) {
            first["style"] = json!("title");
        }
    }
    let mut payload = json!({"document":doc});
    for key in ["folderId","isQuickNote","parentNoteId","parentPageId"] {
        if let Some(value) = p.get(key) { payload[key] = value.clone(); }
    }
    super::create_with_options(conn, &payload, defer_incoming)
}

fn import(conn: &Connection, p: &Value) -> Result<Value> {
    import_with_options(conn, p, false)
}

fn decode_import(bytes: &[u8], format: &str) -> Result<Value> {
    if format == "rtf" || format == "rtfd" {
        return Ok(document::from_text(&document::rtf::decode(bytes)?));
    }
    let content = std::str::from_utf8(bytes)
        .map_err(|_| Error::Message(format!("{format} import requires valid UTF-8.")))?;
    let content = content.strip_prefix('\u{feff}').unwrap_or(content);
    match format {
        "markdown" => Ok(document::from_markdown(content)),
        "html" => Ok(document::html::from_html(content)),
        "json" => {
            let value: Value = serde_json::from_str(content)?;
            let doc = value.get("document").unwrap_or(&value).clone();
            document::validate(&doc)?;
            Ok(doc)
        }
        "text" => Ok(document::from_text(content)),
        _ => Err(Error::Message(format!("Unsupported note import format: {format}"))),
    }
}

fn rtfd_text_file(path: &Path) -> Result<PathBuf> {
    if !path.is_dir() {
        return Err(Error::Message("RTFD import requires a directory package containing TXT.rtf; flat RTFD data needs native conversion.".into()));
    }
    let mut found = None;
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        if entry.file_name().to_string_lossy().eq_ignore_ascii_case("TXT.rtf") {
            if found.is_some() { return Err(Error::Message("RTFD package contains more than one TXT.rtf entry.".into())); }
            if !entry.file_type()?.is_file() {
                return Err(Error::Message("RTFD TXT.rtf must be a regular file.".into()));
            }
            found = Some(entry.path());
        }
    }
    found.ok_or_else(|| Error::Message(format!("RTFD package {} is missing TXT.rtf.", path.display())))
}

fn render(note: &Value, format: &str) -> Result<String> {
    if note["isLocked"].as_bool() == Some(true) && note["isUnlocked"].as_bool() != Some(true) {
        return Err(Error::Message("Unlock the note before exporting stored content.".into()));
    }
    let doc = &note["document"];
    match format {
        "markdown" => document::to_markdown(doc),
        "html" => document::to_html(doc,note["title"].as_str().unwrap_or("New Note")),
        "json" => Ok(serde_json::to_string_pretty(note)?),
        "text" => {
            let metrics = document::analyze(doc)?;
            let text = metrics["plainText"].as_str().unwrap_or("");
            Ok(if text.trim().is_empty() {note["title"].as_str().unwrap_or("New Note")} else {text}.to_owned())
        }
        _ => Err(Error::Message(format!("Unsupported note format: {format}"))),
    }
}

fn export(conn: &Connection, p: &Value) -> Result<Value> {
    let note = super::load(conn,required_str(p,"id")?)?;
    export_authorized(p,&note)
}

/// Receives a fresh note projection from the caller that owns the unlock session.
pub(crate) fn export_authorized(p: &Value, note: &Value) -> Result<Value> {
    let id = required_str(note,"id")?;
    if optional_str(p,"id").is_some_and(|requested| !requested.eq_ignore_ascii_case(id)) {
        return Err(Error::Message("Export projection does not match the requested note.".into()));
    }
    let format = format_name(optional_str(p,"format").unwrap_or("markdown"))?;
    let content = render(note,format)?;
    let mut result = json!({"id":id,"format":format,"content":content});
    if let Some(raw) = optional_str(p,"path") {
        let path = expanded_path(raw)?;
        atomic_write(&path,content.as_bytes(),true)?;
        result["path"] = json!(path.to_string_lossy());
    }
    Ok(result)
}

fn export_all(conn: &Connection, p: &Value) -> Result<Value> {
    let raw = optional_str(p,"path").or_else(|| optional_str(p,"directory")).ok_or_else(|| Error::Message("Export all requires a destination path.".into()))?;
    let root = expanded_path(raw)?;
    let format = format_name(optional_str(p,"format").unwrap_or("markdown"))?;
    let extension = match format {"markdown"=>".md","text"=>".txt","html"=>".html",_=>".json"};
    let folder_values = crate::folders::list(conn)?;
    let mut folders: Vec<Value> = folder_values.as_array().cloned().unwrap_or_default();
    folders.sort_by(|left,right| {
        left["sortOrder"].as_f64().unwrap_or(0.0).total_cmp(&right["sortOrder"].as_f64().unwrap_or(0.0))
            .then_with(|| left["createdAt"].as_f64().unwrap_or(0.0).total_cmp(&right["createdAt"].as_f64().unwrap_or(0.0)))
            .then_with(|| left["id"].as_str().cmp(&right["id"].as_str()))
    });
    let by_id: HashMap<&str,&Value> = folders.iter().filter_map(|folder| folder["id"].as_str().map(|id| (id,folder))).collect();
    let summaries = super::list(conn,&json!({"isLocked":false,"folderId":p["folderId"]}))?;
    let mut included = HashSet::new();
    for note in summaries.as_array().into_iter().flatten() {
        let mut cursor = note["folderId"].as_str();
        let mut visited = HashSet::new();
        while let Some(id) = cursor {
            if !visited.insert(id) { return Err(Error::Message("Cannot export cyclic folder hierarchy.".into())); }
            included.insert(id.to_owned());
            cursor = by_id.get(id).and_then(|folder| folder["parentId"].as_str());
        }
    }
    fs::create_dir_all(&root)?;
    let mut targets: HashMap<String,PathBuf> = HashMap::new();
    let mut used: HashMap<PathBuf,HashSet<String>> = HashMap::new();
    let mut pending: Vec<&Value> = folders.iter().filter(|folder| folder["id"].as_str().is_some_and(|id| included.contains(id))).collect();
    while !pending.is_empty() {
        let before = pending.len();
        let mut next = Vec::new();
        for folder in pending {
            let id = required_str(folder,"id")?;
            let parent = folder["parentId"].as_str();
            let destination = if let Some(parent) = parent.filter(|id| included.contains(*id)) {
                let Some(path) = targets.get(parent) else { next.push(folder); continue; };
                path.clone()
            } else { root.clone() };
            let path = reserve(&destination,folder["name"].as_str().unwrap_or("Untitled"),"",&mut used)?;
            fs::create_dir(&path)?;
            targets.insert(id.to_owned(),path);
        }
        if next.len() == before { return Err(Error::Message("Cannot export cyclic folder hierarchy.".into())); }
        pending = next;
    }
    let mut files = Vec::new();
    for summary in summaries.as_array().into_iter().flatten() {
        let id = required_str(summary,"id")?;
        let note = super::load(conn,id)?;
        let destination = summary["folderId"].as_str().and_then(|id| targets.get(id)).unwrap_or(&root);
        let path = reserve(destination,note["title"].as_str().unwrap_or("Untitled"),extension,&mut used)?;
        atomic_write(&path,render(&note,format)?.as_bytes(),false)?;
        files.push(json!({"id":id,"path":path.to_string_lossy()}));
    }
    Ok(json!({"path":root.to_string_lossy(),"format":format,"count":files.len(),"files":files}))
}

fn reserve(directory: &Path, raw: &str, extension: &str, used: &mut HashMap<PathBuf,HashSet<String>>) -> Result<PathBuf> {
    if !used.contains_key(directory) {
        let existing = fs::read_dir(directory)?.map(|entry| entry.map(|entry| entry.file_name().to_string_lossy().to_lowercase())).collect::<std::io::Result<HashSet<_>>>()?;
        used.insert(directory.to_path_buf(),existing);
    }
    let names = used.get_mut(directory).ok_or_else(|| Error::Message("Cannot reserve an export filename.".into()))?;
    let replaced: String = raw.chars().map(|ch| if "/\\:?%*|\"<>".contains(ch) || ch.is_control() {'-'} else {ch}).collect();
    let sanitized = document::prefix(replaced.trim().trim_end_matches(['.',' ']),80);
    let sanitized = if sanitized.is_empty() {"Untitled"} else {&sanitized};
    let base = crate::asset_files::sanitize_filename(sanitized);
    let mut suffix = 0_u64;
    loop {
        let name = if suffix == 0 {format!("{base}{extension}")} else {format!("{base}-{suffix}{extension}")};
        if names.insert(name.to_lowercase()) { return Ok(directory.join(name)); }
        suffix = suffix.checked_add(1).ok_or_else(|| Error::Message("Too many conflicting export filenames.".into()))?;
    }
}

fn atomic_write(path: &Path, bytes: &[u8], replace: bool) -> Result<()> {
    if replace{crate::asset_files::export_bytes(path,bytes)}
    else{crate::asset_files::export_bytes_new(path,bytes)}
}
