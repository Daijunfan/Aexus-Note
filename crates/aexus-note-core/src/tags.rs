//! Document-backed tags: metadata is a projection, never an independent tag source.
use crate::document;
use crate::util::{new_id, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

pub fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "tag.list" => list(conn),
        "tag.notes" => notes(conn, p),
        "tag.rename" => {
            let old = optional_str(p,"oldName").or_else(|| optional_str(p,"from")).ok_or_else(|| Error::Message("Missing oldName.".into()))?;
            let new = optional_str(p,"newName").or_else(|| optional_str(p,"to")).ok_or_else(|| Error::Message("Missing newName.".into()))?;
            mutate(conn, old, Some(new))
        }
        "tag.delete" => mutate(conn, required_str(p,"name")?, None),
        _ => Err(Error::Message(format!("Unknown tag operation: {op}"))),
    }
}

pub(crate) fn clean(tag: &str) -> &str {
    tag.trim_matches(|c: char| c == '#' || c.is_whitespace())
}

pub(crate) fn matches(tags: &Value, filter: &str) -> bool {
    let needle = clean(filter).to_lowercase();
    if needle.is_empty() { return false; }
    let prefix = format!("{needle}/");
    tags.as_array().is_some_and(|tags| tags.iter().filter_map(Value::as_str).any(|tag| {
        let tag = tag.to_lowercase();
        tag == needle || tag.starts_with(&prefix)
    }))
}

pub(crate) fn list(conn: &Connection) -> Result<Value> {
    let mut statement = conn.prepare("SELECT tags_json FROM notes WHERE is_deleted=0 AND is_locked=0 AND tags_json<>'[]' ORDER BY rowid")?;
    let rows = statement.query_map([], |row| row.get::<_,String>(0))?;
    let mut counts: HashMap<String,(String,usize)> = HashMap::new();
    for row in rows {
        let json = row?;
        let tags = serde_json::from_str::<Vec<String>>(&json).unwrap_or_default();
        for tag in tags {
            let entry = counts.entry(tag.to_lowercase()).or_insert_with(|| (tag,0));
            entry.1 += 1;
        }
    }
    let mut tags: Vec<_> = counts.into_values().collect();
    tags.sort_by_key(|(name, _)| crate::search::fold(name));
    Ok(Value::Array(tags.into_iter().map(|(name,count)| json!({"name":name,"count":count})).collect()))
}

fn string_tags(p: &Value) -> Result<Vec<String>> {
    let raw = p.get("tags").and_then(Value::as_array).ok_or_else(|| Error::Message("tags must be an array of strings.".into()))?;
    let mut seen = HashSet::new();
    let mut tags = Vec::new();
    for value in raw {
        let name = value.as_str().ok_or_else(|| Error::Message("Every tag must be a string.".into()))?;
        let name = clean(name);
        if name.is_empty() || name.contains(['\n','\r']) {
            return Err(Error::Message("A tag must contain a nonempty single-line name.".into()));
        }
        if seen.insert(name.to_lowercase()) { tags.push(name.to_owned()); }
    }
    Ok(tags)
}

fn notes(conn: &Connection, p: &Value) -> Result<Value> {
    let tags = string_tags(p)?;
    let list = crate::notes::list(conn, &json!({"folderId":p["folderId"],"isLocked":false}))?;
    let any = p["matchMode"].as_str() == Some("any");
    Ok(Value::Array(list.as_array().into_iter().flatten().filter(|note| {
        if any { tags.iter().any(|tag| matches(&note["tags"],tag)) }
        else { tags.iter().all(|tag| matches(&note["tags"],tag)) }
    }).cloned().collect()))
}

pub(crate) fn set_note_tags(conn: &Connection, p: &Value) -> Result<Value> {
    let id = required_str(p,"id")?;
    let current = crate::notes::load(conn,id)?;
    crate::util::check_expected(p,"note",id,current["updatedAt"].as_f64().unwrap_or(0.0))?;
    if current["isLocked"].as_bool() == Some(true) { return Err(Error::Message("Unlock the note before editing tags.".into())); }
    let mut doc = current["document"].clone();
    replace_document_tags(&mut doc,&p["tags"])?;
    crate::notes::save_document(conn,id,&doc)
}

pub(crate) fn replace_document_tags(doc: &mut Value, raw_tags: &Value) -> Result<()> {
    let desired = string_tags(&json!({"tags":raw_tags}))?;
    let metrics = document::analyze(doc)?;
    let existing: Vec<String> = metrics["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).map(str::to_owned).collect();
    let wanted: HashMap<String,&str> = desired.iter().map(|tag| (tag.to_lowercase(),tag.as_str())).collect();
    let mut present = HashSet::new();
    for old in &existing {
        match wanted.get(&old.to_lowercase()) {
            Some(replacement) => {
                present.insert(old.to_lowercase());
                if old.as_str() != *replacement { document::rewrite_tag(doc,old,Some(*replacement)); }
            }
            None => document::rewrite_tag(doc,old,None),
        }
    }
    let missing: Vec<_> = desired.iter().filter(|tag| !present.contains(&tag.to_lowercase())).collect();
    if !missing.is_empty() {
        let mut runs = Vec::new();
        for (index,tag) in missing.into_iter().enumerate() {
            if index != 0 { runs.push(json!({"id":new_id(),"text":" "})); }
            runs.push(json!({"id":new_id(),"text":format!("#{tag}"),"tagName":tag}));
        }
        let mut paragraph = document::paragraph("","body");
        paragraph["runs"] = Value::Array(runs);
        let segments = doc["segments"].as_array_mut().ok_or_else(|| Error::Message("Missing document segments.".into()))?;
        segments.push(json!({"richText":{"id":new_id(),"paragraphs":[paragraph]}}));
    }
    Ok(())
}

fn mutate(conn: &Connection, old: &str, new: Option<&str>) -> Result<Value> {
    let old = clean(old);
    let new = new.map(clean);
    if old.is_empty() || new.is_some_and(str::is_empty) { return Ok(json!({"updated":0})); }
    let summaries = crate::notes::list(conn,&json!({"isLocked":false}))?;
    let mut updated = 0;
    for summary in summaries.as_array().into_iter().flatten() {
        if !summary["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).any(|tag| tag.to_lowercase() == old.to_lowercase()) { continue; }
        let id = summary["id"].as_str().ok_or_else(|| Error::Message("Invalid note identifier.".into()))?;
        let mut doc = crate::notes::load(conn,id)?["document"].clone();
        document::rewrite_tag(&mut doc,old,new);
        crate::notes::save_document(conn,id,&doc)?;
        updated += 1;
    }
    if let Some(new) = new {
        let folders = {
            let mut statement = conn.prepare("SELECT id,rules_json,updated_at FROM smart_folders")?;
            let rows = statement.query_map([], |row| Ok((row.get::<_,String>(0)?,row.get::<_,String>(1)?,row.get::<_,f64>(2)?)))?;
            rows.collect::<rusqlite::Result<Vec<_>>>()?
        };
        for (id,raw,previous) in folders {
            let Ok(mut rules) = serde_json::from_str::<Value>(&raw) else { continue; };
            let mut changed = false;
            if let Some(rules) = rules.as_array_mut() {
                for rule in rules {
                    if rule["tag"]["_0"].as_str().is_some_and(|tag| clean(tag).to_lowercase() == old.to_lowercase()) {
                        rule["tag"]["_0"] = json!(new);
                        changed = true;
                    }
                }
            }
            if changed {
                conn.execute("UPDATE smart_folders SET rules_json=?,updated_at=? WHERE id=?",params![serde_json::to_string(&rules)?,crate::util::next_timestamp(previous)?,id])?;
            }
        }
    }
    Ok(json!({"updated":updated}))
}
