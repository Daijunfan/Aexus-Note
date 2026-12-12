//! Persist the native single-note outline compiler inside the caller's transaction.
use crate::{document, notes, util, Error, Result};
use rusqlite::Connection;
use serde_json::{json, Map, Value};

pub(crate) fn compile(
    conn: &Connection,
    payload: &Value,
    readable_note: &Value,
) -> Result<(Value, Option<Value>)> {
    let id = util::required_str(readable_note, "id")?;
    for key in ["noteId", "id"] {
        if let Some(requested) = payload.get(key) {
            let requested = requested.as_str()
                .ok_or_else(|| Error::Message(format!("{key} must be a note identifier.")))?;
            if !requested.eq_ignore_ascii_case(id) {
                return Err(Error::Message("The authorized note does not match the compile request.".into()));
            }
        }
    }
    let current = notes::summary(conn, id)?;
    util::check_expected(payload, "note", id, current["updatedAt"].as_f64().unwrap_or(0.0))?;
    if current["isDeleted"].as_bool() == Some(true) {
        return Err(Error::Message("Cannot compile a deleted note into a Node Flow.".into()));
    }
    if current["isLocked"].as_bool() == Some(true)
        && readable_note["isUnlocked"].as_bool() != Some(true)
    {
        return Err(Error::Message("Unlock the note before compiling it into a Node Flow.".into()));
    }
    let original = readable_note.get("document")
        .ok_or_else(|| Error::Message("The authorized note has no document.".into()))?;
    document::validate(original)?;
    let direction = match payload.get("direction") {
        None => "leftToRight",
        Some(value) => value.as_str()
            .ok_or_else(|| Error::Message("direction must be leftToRight or topToBottom.".into()))?,
    };
    if !matches!(direction, "leftToRight" | "topToBottom") {
        return Err(Error::Message("direction must be leftToRight or topToBottom.".into()));
    }
    let split = boolean(payload, "splitHeadingsIntoSubNotes", false)?;
    let auto_bind = boolean(payload, "autoBindNewNodes", false)?;
    let sync_edges = boolean(payload, "syncEdgesToNoteLinks", true)?;
    let title = readable_note["title"].as_str().unwrap_or("");
    let folder_id = util::required_str(&current, "folderId")?;
    let mut source_document = original.clone();
    let children = if split {
        create_heading_notes(conn, original, title, folder_id, &mut source_document)?
    } else {
        Map::new()
    };
    // Compile the original outline, before adding the generated navigation links.
    let compiled = super::pure("canvas.noteOutline.compile", json!({
        "note":readable_note, "direction":direction, "childNoteIdsByParagraphId":children
    }))?;
    let xml = util::required_str(&compiled, "xml")?;
    let english=crate::localization::is_english(conn,payload)?;
    let flow_label=if english{"Node Flow"}else{"节点流图"};
    let base_title = if title.trim().is_empty() { if english{"Note Flow"}else{"笔记节点流图"} } else { title };
    let raw_bindings = compiled["bindings"].as_array()
        .ok_or_else(|| Error::Message("The note-outline compiler did not return bindings.".into()))?;
    let bindings = raw_bindings.iter().map(|binding| {
        Ok(json!({
            "pageId":"page-1", "pageName":base_title,
            "cellId":util::required_str(binding,"cellId")?,
            "cellLabel":binding["label"].as_str().or_else(||binding["cellLabel"].as_str()).unwrap_or(""),
            "noteId":util::required_str(binding,"noteId")?
        }))
    }).collect::<Result<Vec<_>>>()?;
    let edge_count = compiled["edgeCount"].as_i64().filter(|count| *count >= 0)
        .ok_or_else(|| Error::Message("The note-outline compiler returned an invalid edge count.".into()))?;
    let node_count = util::checked_count(bindings.len())?.max(1);
    let preview=super::pure("canvas.xml.preview",json!({"xml":xml,"isDark":false}))?;
    let saved = super::canvas::save(conn, &json!({
        "title":format!("{base_title} — {flow_label}"), "folderId":folder_id,
        "xmlContent":xml, "svgPreview":preview["svg"], "icon":"flowchart", "accentHex":"#2563EB",
        "autoBindNewNodes":auto_bind, "syncEdgesToNoteLinks":sync_edges,
        "nodeCount":node_count, "edgeCount":edge_count, "pageCount":1, "bindings":bindings
    }), true)?;
    let inspection = super::canvas_bindings::inspect(xml)?;
    super::canvas::cache_compiled_metrics(conn, &saved, &inspection)?;
    Ok((saved, (source_document != *original).then_some(source_document)))
}

fn boolean(payload: &Value, key: &str, default: bool) -> Result<bool> {
    payload.get(key).map(|value| value.as_bool()
        .ok_or_else(|| Error::Message(format!("{key} must be a boolean."))))
        .transpose().map(|value|value.unwrap_or(default))
}

fn create_heading_notes(
    conn: &Connection,
    original: &Value,
    source_title: &str,
    folder_id: &str,
    source_document: &mut Value,
) -> Result<Map<String, Value>> {
    let settings = crate::settings::load(conn)?;
    let initial_style = settings["newNoteStartsWith"].as_str().unwrap_or("body");
    let source_display = if source_title.is_empty() { "Note" } else { source_title };
    let body = format!("Sub-module spawned from \"{source_display}\".");
    let folded_title = crate::search::fold(source_title.trim());
    let mut children = Map::new();
    for segment in original["segments"].as_array().into_iter().flatten() {
        let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() else { continue };
        // The native split pass resets this flag for each rich-text segment.
        let mut skipped_title = false;
        for paragraph in paragraphs {
            let text = document::paragraph_text(paragraph);
            let title = text.trim();
            if title.is_empty() { continue; }
            let style = paragraph["style"].as_str().unwrap_or("body");
            if !skipped_title && (style == "title" || crate::search::fold(title) == folded_title) {
                skipped_title = true;
                continue;
            }
            if !matches!(style, "heading" | "subheading") { continue; }
            let paragraph_id = util::required_str(paragraph, "id")?;
            let child_id = util::new_id();
            let child_document = json!({"schemaVersion":1,"segments":[{"richText":{
                "id":util::new_id(),
                "paragraphs":[document::paragraph(title,initial_style),document::paragraph(&body,"body")]
            }}]});
            let child = notes::execute(conn, "note.create", &json!({
                "id":child_id,"folderId":folder_id,"document":child_document
            }))?;
            children.insert(paragraph_id.to_owned(), child["id"].clone());
            super::note_projection::add(source_document, util::required_str(&child,"id")?, title)?;
        }
    }
    Ok(children)
}
