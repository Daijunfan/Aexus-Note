//! Persisted Swift smart-folder rules with lazy content/attachment evaluation.
use crate::util::{new_id, now, optional_str, required_str};
use crate::{Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};
use std::collections::HashSet;

static NULL_RULE_VALUE: Value = Value::Null;

const COLUMNS: &str = "id,name,icon,match_mode,rules_json,created_at,updated_at";

pub fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "smart-folder.list" => list(conn),
        "smart-folder.get" => get(conn, required_str(p,"id")?),
        "smart-folder.create" => save(conn,p,true),
        "smart-folder.update" => save(conn,p,false),
        "smart-folder.delete" => {
            let id = required_str(p,"id")?;
            let current = get(conn,id)?;
            crate::util::check_expected(p,"smartFolder",id,current["updatedAt"].as_f64().unwrap_or(0.0))?;
            conn.execute("DELETE FROM smart_folders WHERE id=?", [id])?;
            Ok(json!({"deleted":true,"id":id}))
        }
        "smart-folder.evaluate" => evaluate(conn, required_str(p,"id")?),
        _ => Err(Error::Message(format!("Unknown smart-folder operation: {op}"))),
    }
}

fn map(row: &Row<'_>) -> rusqlite::Result<Value> {
    let raw: String = row.get(4)?;
    let rules = serde_json::from_str::<Value>(&raw).ok().filter(Value::is_array).unwrap_or_else(|| json!([]));
    Ok(json!({"id":row.get::<_,String>(0)?,"name":row.get::<_,String>(1)?,
        "icon":row.get::<_,String>(2)?,"matchMode":row.get::<_,String>(3)?,
        "rules":rules,"createdAt":row.get::<_,f64>(5)?,"updatedAt":row.get::<_,f64>(6)?}))
}

pub(crate) fn get(conn: &Connection, id: &str) -> Result<Value> {
    conn.query_row(&format!("SELECT {COLUMNS} FROM smart_folders WHERE id=?"), [id], map)
        .optional()?.ok_or_else(|| Error::Message(format!("Smart folder not found: {id}")))
}

pub(crate) fn list(conn: &Connection) -> Result<Value> {
    let mut statement = conn.prepare(&format!("SELECT {COLUMNS} FROM smart_folders ORDER BY created_at,id"))?;
    let rows = statement.query_map([], map)?;
    Ok(Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?))
}

fn save(conn: &Connection, p: &Value, create: bool) -> Result<Value> {
    let mut folder = if create {
        json!({"id":optional_str(p,"id").map(str::to_owned).unwrap_or_else(new_id),"name":"",
            "icon":"gearshape.fill","matchMode":"all","rules":[],"createdAt":now()})
    } else {
        let current = get(conn,required_str(p,"id")?)?;
        crate::util::check_expected(p,"smartFolder",required_str(&current,"id")?,current["updatedAt"].as_f64().unwrap_or(0.0))?;
        current
    };
    let timestamp = if create {folder["createdAt"].as_f64().unwrap_or_else(now)}
        else {crate::util::next_timestamp(folder["updatedAt"].as_f64().unwrap_or(0.0))?};
    for key in ["name","icon","matchMode","rules"] {
        if let Some(value) = p.get(key) { folder[key] = value.clone(); }
    }
    let id = required_str(&folder,"id")?;
    let name = required_str(&folder,"name")?;
    let icon = required_str(&folder,"icon")?;
    let mode = required_str(&folder,"matchMode")?;
    if !["all","any"].contains(&mode) { return Err(Error::Message("matchMode must be all or any.".into())); }
    let rules = folder["rules"].as_array().ok_or_else(|| Error::Message("rules must be an array.".into()))?;
    for rule in rules { validate_rule(rule)?; }
    let sql = if create {
        "INSERT INTO smart_folders(id,name,icon,match_mode,rules_json,created_at,updated_at) VALUES(?,?,?,?,?,?,?)"
    } else {
        "INSERT INTO smart_folders(id,name,icon,match_mode,rules_json,created_at,updated_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,icon=excluded.icon,match_mode=excluded.match_mode,rules_json=excluded.rules_json,updated_at=excluded.updated_at"
    };
    conn.execute(sql,params![id,name,icon,mode,serde_json::to_string(rules)?,folder["createdAt"].as_f64().unwrap_or_else(now),timestamp])?;
    get(conn,id)
}

fn rule_case(rule: &Value) -> Result<(&str,&Value)> {
    let object = rule.as_object().filter(|object| object.len()==1)
        .ok_or_else(|| Error::Message("Each smart-folder rule must be a Swift enum object.".into()))?;
    object.iter().next().map(|(key,payload)| (key.as_str(),payload.get("_0").unwrap_or(&NULL_RULE_VALUE)))
        .ok_or_else(|| Error::Message("Empty smart-folder rule.".into()))
}

fn validate_rule(rule: &Value) -> Result<()> {
    let (kind,value) = rule_case(rule)?;
    let valid = match kind {
        "tag" | "textContains" | "inFolder" => value.is_string(),
        "createdWithinDays" | "editedWithinDays" => value.as_i64().is_some(),
        "checklist" => value.as_str().is_some_and(|s| ["any","hasUnchecked","allChecked"].contains(&s)),
        "hasAttachments" => value.is_null() || value.as_str().is_some_and(|s| ["image","pdf","video","audio","file","scan","sketch"].contains(&s)),
        "isPinned" | "isLocked" | "isQuickNote" | "hasLinks" => value.is_boolean(),
        _ => false,
    };
    if valid { Ok(()) } else { Err(Error::Message(format!("Invalid smart-folder rule: {kind}"))) }
}

struct Candidate {
    summary: Value,
    document: Option<Value>,
    plain_text: Option<String>,
    attachment_kinds: Option<HashSet<String>>,
}

impl Candidate {
    fn body(&mut self, conn: &Connection) -> Result<&Value> {
        if self.document.is_none() {
            let note = crate::notes::load(conn,required_str(&self.summary,"id")?)?;
            self.plain_text = note["plainText"].as_str().map(str::to_owned);
            self.document = Some(note["document"].clone());
        }
        self.document.as_ref().ok_or_else(|| Error::Message("Note document is unavailable.".into()))
    }

    fn attachments(&mut self, conn: &Connection) -> Result<&HashSet<String>> {
        if self.attachment_kinds.is_none() {
            let mut statement = conn.prepare("SELECT DISTINCT kind FROM attachments WHERE note_id=?")?;
            let rows = statement.query_map([required_str(&self.summary,"id")?],|row| row.get::<_,String>(0))?;
            self.attachment_kinds = Some(rows.collect::<rusqlite::Result<HashSet<_>>>()?);
        }
        self.attachment_kinds.as_ref().ok_or_else(|| Error::Message("Attachment metadata is unavailable.".into()))
    }
}

pub(crate) fn evaluate(conn: &Connection, id: &str) -> Result<Value> {
    let folder = get(conn,id)?;
    let rules = folder["rules"].as_array().ok_or_else(|| Error::Message("Invalid stored smart-folder rules.".into()))?;
    if rules.is_empty() { return Ok(json!([])); }
    for rule in rules { validate_rule(rule)?; }
    let all = folder["matchMode"].as_str() != Some("any");
    let reference = now();
    let summaries = crate::notes::list(conn,&json!({}))?;
    let mut matched = Vec::new();
    for summary in summaries.as_array().into_iter().flatten() {
        let mut candidate = Candidate {summary:summary.clone(),document:None,plain_text:None,attachment_kinds:None};
        let mut accepted = all;
        for rule in rules {
            let matches = matches_rule(conn,&mut candidate,rule,reference)?;
            if all && !matches { accepted=false; break; }
            if !all && matches { accepted=true; break; }
        }
        if accepted { matched.push(candidate.summary); }
    }
    Ok(Value::Array(matched))
}

fn matches_rule(conn: &Connection, candidate: &mut Candidate, rule: &Value, reference: f64) -> Result<bool> {
    let (kind,value) = rule_case(rule)?;
    let locked = candidate.summary["isLocked"].as_bool().unwrap_or(false);
    if kind == "isLocked" { return Ok(locked == value.as_bool().unwrap_or(false)); }
    if locked { return Ok(false); }
    let result = match kind {
        "tag" => crate::tags::matches(&candidate.summary["tags"],value.as_str().unwrap_or("")),
        "createdWithinDays" | "editedWithinDays" => {
            let key = if kind=="createdWithinDays" {"createdAt"} else {"updatedAt"};
            candidate.summary[key].as_f64().unwrap_or(0.0) >= reference - value.as_i64().unwrap_or(0).max(0) as f64*86_400.0
        }
        "isPinned" | "isQuickNote" | "hasLinks" => candidate.summary[kind].as_bool() == value.as_bool(),
        "inFolder" => candidate.summary["folderId"].as_str() == value.as_str(),
        "textContains" => {
            let needle = value.as_str().unwrap_or("").trim();
            if needle.is_empty() || crate::search::contains(candidate.summary["title"].as_str().unwrap_or(""),needle) {
                true
            } else {
                candidate.body(conn)?;
                crate::search::contains(candidate.plain_text.as_deref().unwrap_or(""),needle)
            }
        }
        "hasAttachments" => {
            if (value.is_null() && candidate.summary["hasAttachments"].as_bool()==Some(true))
                || (value.as_str()==Some("sketch") && candidate.summary["hasSketches"].as_bool()==Some(true)) {
                true
            } else {
                let kinds = candidate.attachments(conn)?;
                let recorded = value.as_str().map(|kind| kinds.contains(kind)).unwrap_or(!kinds.is_empty());
                if recorded { true }
                else if value.as_str()==Some("audio") {
                    candidate.body(conn)?["segments"].as_array().is_some_and(|segments| segments.iter().any(|s| s.get("audio").is_some()))
                } else { false }
            }
        }
        "checklist" => {
            if value.as_str()==Some("any") && candidate.summary["hasChecklist"].as_bool()==Some(true) {
                true
            } else {
                let mut any = false;
                let mut unchecked = false;
                if let Some(segments) = candidate.body(conn)?["segments"].as_array() {
                    for segment in segments {
                        if let Some(paragraphs) = segment["richText"]["paragraphs"].as_array() {
                            for paragraph in paragraphs.iter().filter(|p| p["style"].as_str()==Some("checklist")) {
                                any=true;
                                unchecked |= paragraph["isChecked"].as_bool()!=Some(true);
                            }
                        }
                    }
                }
                match value.as_str() { Some("any")=>any,Some("hasUnchecked")=>unchecked,Some("allChecked")=>any&&!unchecked,_=>false }
            }
        }
        _ => return Err(Error::Message(format!("Unsupported smart-folder rule: {kind}"))),
    };
    Ok(result)
}
