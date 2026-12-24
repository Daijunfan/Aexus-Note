//! Recursive folder import, preserving the reference's sorted depth-first order.
use super::import_export::import_with_options;
use crate::util::{expanded_path, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::fs;
use std::path::Path;

struct Frame {
    folder_id: String,
    entries: std::vec::IntoIter<fs::DirEntry>,
}

fn sorted_entries(path: &Path) -> Result<std::vec::IntoIter<fs::DirEntry>> {
    let mut entries = fs::read_dir(path)?.collect::<std::io::Result<Vec<_>>>()?;
    entries.sort_by_key(|entry|entry.file_name());
    Ok(entries.into_iter())
}

pub(super) fn execute(conn: &Connection, p: &Value) -> Result<Value> {
    let root = expanded_path(required_str(p,"path")?)?;
    if !root.is_dir() { return Err(Error::Message("Import folder path must name a directory.".into())); }
    let root_name = optional_str(p,"name").map(str::to_owned).unwrap_or_else(|| {
        root.file_name().and_then(|name|name.to_str()).unwrap_or("Imported Notes").to_owned()
    });
    let parent = optional_str(p,"parentFolderId").or_else(||optional_str(p,"folderId"));
    // CLI dispatches every directory here, including single RTFD packages.
    if root.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("rtfd")) {
        let mut options = p.clone();
        if let Some(id) = parent { options["folderId"] = json!(id); }
        let note = import_with_options(conn, &options, false)?;
        return Ok(json!({"folderId":note["folderId"],"foldersCreated":0,"notesImported":1,
            "folders":[],"notes":[{"id":note["id"],"title":note["title"],"folderId":note["folderId"],
            "sourcePath":root}],"skipped":[]}));
    }
    let root_folder = crate::folders::execute(conn,"folder.create",&json!({"name":root_name,"parentId":parent}))?;
    let root_id = required_str(&root_folder,"id")?.to_owned();
    let mut folders = vec![root_folder];
    let mut notes = Vec::new();
    let mut skipped = Vec::new();
    let mut stack = vec![Frame {folder_id:root_id.clone(),entries:sorted_entries(&root)?}];
    let mut visited = HashSet::from([root.canonicalize()?]);
    while let Some(frame) = stack.last_mut() {
        let Some(entry) = frame.entries.next() else { stack.pop(); continue; };
        let folder_id = frame.folder_id.clone();
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') { continue; }
        let path = entry.path();
        let file_type = entry.file_type()?;
        let extension = path.extension().and_then(|value|value.to_str()).unwrap_or("").to_ascii_lowercase();
        if file_type.is_symlink() && path.is_dir() {
            skipped.push(json!({"path":path.to_string_lossy(),"reason":"directorySymlink"}));
            continue;
        }
        if file_type.is_dir() && extension!="rtfd" {
            if !visited.insert(path.canonicalize()?) { return Err(Error::Message("Import folder contains a directory cycle.".into())); }
            let folder = crate::folders::execute(conn,"folder.create",&json!({"name":name,"parentId":folder_id}))?;
            stack.push(Frame {folder_id:required_str(&folder,"id")?.to_owned(),entries:sorted_entries(&path)?});
            folders.push(folder);
            continue;
        }
        if !["md","markdown","txt","text","html","htm","rtf","rtfd"].contains(&extension.as_str()) {
            skipped.push(json!({"path":path.to_string_lossy(),"reason":"unsupportedExtension"}));
            continue;
        }
        let mut options = json!({"path":path.to_string_lossy(),"folderId":folder_id});
        if matches!(extension.as_str(), "rtf" | "rtfd") {
            let relative = path.strip_prefix(&root).map_err(|_|Error::Message("Import path leaves its selected directory.".into()))?
                .to_string_lossy().replace('\\',"/");
            if let Some(converted) = p["convertedDocuments"].get(&relative) {
                options["convertedDocument"] = converted.clone();
            }
        }
        let note = import_with_options(conn, &options, true)?;
        notes.push(json!({"id":note["id"],"title":note["title"],"folderId":folder_id,"sourcePath":path.to_string_lossy()}));
    }
    let imported_refs: Vec<(&str, Option<&str>, Option<&str>)> = notes
        .iter()
        .filter_map(|note| {
            let id = note["id"].as_str()?;
            Some((id, None, note["title"].as_str()))
        })
        .collect();
    super::indexes::refresh_links_batch(conn, &imported_refs, true)?;
    Ok(json!({"folderId":root_id,"foldersCreated":folders.len(),"notesImported":notes.len(),
        "folders":folders,"notes":notes,"skipped":skipped}))
}
