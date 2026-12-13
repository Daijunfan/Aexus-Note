//! Connection-local FTS cache. External writers invalidate via PRAGMA data_version.
use super::sources;
use crate::search::{contains, fold, highlight};
use crate::util::{now, optional_str};
use crate::{Error, Result};
use rusqlite::types::Value as SqlValue;
use rusqlite::{params, params_from_iter, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

const STATE: &str = "CREATE TEMP TABLE IF NOT EXISTS aexus_search_state(
    singleton INTEGER PRIMARY KEY CHECK(singleton=1),data_version INTEGER NOT NULL,dirty INTEGER NOT NULL);
    INSERT OR IGNORE INTO aexus_search_state VALUES(1,-1,1);";

pub(super) struct SearchDocument {
    pub kind: &'static str,
    pub id: String,
    pub title: String,
    pub body: String,
    pub folder_id: Option<String>,
    pub metadata: Value,
}

pub(super) fn invalidate(conn: &Connection) -> Result<()> {
    let exists: bool = conn
        .prepare_cached("SELECT EXISTS(SELECT 1 FROM sqlite_temp_master WHERE type='table' AND name='aexus_search_state')")?
        .query_row([], |row| row.get(0))?;
    if exists {
        conn.prepare_cached("UPDATE temp.aexus_search_state SET dirty=1 WHERE singleton=1")?
            .execute([])?;
    }
    Ok(())
}

fn ensure(conn: &Connection) -> Result<()> {
    conn.execute_batch(STATE)?;
    conn.execute_batch("CREATE TEMP TABLE IF NOT EXISTS aexus_search_documents(
        rowid INTEGER PRIMARY KEY,kind TEXT NOT NULL,entity_id TEXT NOT NULL,title TEXT NOT NULL,
        body TEXT NOT NULL,title_fold TEXT NOT NULL,body_fold TEXT NOT NULL,folder_id TEXT,
        updated_at REAL NOT NULL,metadata_json TEXT NOT NULL,UNIQUE(kind,entity_id));
        CREATE VIRTUAL TABLE IF NOT EXISTS temp.aexus_search_fts USING fts5(title,body,tokenize='unicode61');
        CREATE TEMP TABLE IF NOT EXISTS aexus_search_warnings(kind TEXT NOT NULL,entity_id TEXT NOT NULL,error TEXT NOT NULL);")?;
    let current: i64 = conn.query_row("PRAGMA data_version",[],|row| row.get(0))?;
    let (stored,dirty): (i64,bool) = conn.query_row("SELECT data_version,dirty FROM temp.aexus_search_state WHERE singleton=1",[],|row| Ok((row.get(0)?,row.get(1)?)))?;
    if stored == current && !dirty { return Ok(()); }
    conn.execute("DELETE FROM temp.aexus_search_fts",[])?;
    conn.execute("DELETE FROM temp.aexus_search_documents",[])?;
    conn.execute("DELETE FROM temp.aexus_search_warnings",[])?;
    sources::populate(conn)?;
    conn.execute("UPDATE temp.aexus_search_state SET data_version=?,dirty=0 WHERE singleton=1",[current])?;
    Ok(())
}

pub(super) fn insert(conn: &Connection, document: SearchDocument) -> Result<()> {
    conn.execute("INSERT INTO temp.aexus_search_documents(kind,entity_id,title,body,title_fold,body_fold,folder_id,updated_at,metadata_json)
        VALUES(?,?,?,?,?,?,?,?,?)",params![document.kind,document.id,document.title,document.body,
        fold(&document.title),fold(&document.body),document.folder_id,
        document.metadata["updatedAt"].as_f64().unwrap_or(0.0),serde_json::to_string(&document.metadata)?])?;
    let rowid = conn.last_insert_rowid();
    conn.execute("INSERT INTO temp.aexus_search_fts(rowid,title,body) VALUES(?,?,?)",params![rowid,document.title,document.body])?;
    Ok(())
}

pub(super) fn complete(conn: &Connection, p: &Value, result: &mut Value) -> Result<()> {
    let scope = crate::search::scope(p)?;
    if matches!(scope,"notes"|"attachments") { return Ok(()); }
    let query = optional_str(p,"query").unwrap_or("").trim();
    let limit = p["limit"].as_u64().unwrap_or(100);
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    let filters: Vec<&str> = p["filters"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
    if limit == 0 || filters.contains(&"locked") { return Ok(()); }
    ensure(conn)?;
    {
        let mut statement = conn.prepare("SELECT kind,entity_id,error FROM temp.aexus_search_warnings ORDER BY kind,entity_id")?;
        let rows = statement.query_map([],|row| Ok(json!({"kind":row.get::<_,String>(0)?,"id":row.get::<_,String>(1)?,"error":row.get::<_,String>(2)?})))?;
        result["searchWarnings"] = Value::Array(rows.collect::<rusqlite::Result<Vec<_>>>()?);
    }
    let terms: Vec<String> = query.split(|c: char| !c.is_alphanumeric()).filter(|term| !term.is_empty()).map(str::to_owned).collect();
    let display_terms = if terms.is_empty() && !query.is_empty() {vec![query.to_owned()]} else {terms.clone()};
    let chunks: Vec<String> = query.split_whitespace().map(fold).collect();
    let fallback = p.get("scope").is_some() || !query.is_ascii() || terms.is_empty();
    let mut clauses = Vec::new();
    let scope_clause = match scope {
        "workspace" => Some("d.kind IN('page','item')"),
        "mindmap" => Some("d.kind='mindmap'"),
        "drawio" => Some("d.kind='canvas'"),
        "topology" => Some("d.kind='topology'"),
        "all" if p.get("scope").is_some() => Some("d.kind IN('page','item','mindmap','canvas')"),
        _ => None,
    };
    if let Some(clause) = scope_clause { clauses.push(clause.to_owned()); }
    let mut values = Vec::new();
    let mut fts_query = None;
    if !terms.is_empty() {
        fts_query = Some(terms.iter().map(|term| format!("\"{}\"*",term.replace('"',"\"\""))).collect::<Vec<_>>().join(" "));
    }
    if !query.is_empty() {
        let mut matching = Vec::new();
        if let Some(fts_query) = &fts_query {
            matching.push("d.rowid IN(SELECT rowid FROM temp.aexus_search_fts WHERE aexus_search_fts MATCH ?)".to_owned());
            values.push(SqlValue::Text(fts_query.clone()));
        }
        if fallback {
            let mut pieces = Vec::new();
            for chunk in &chunks {
                pieces.push("(instr(d.title_fold,?)>0 OR instr(d.body_fold,?)>0)");
                values.push(SqlValue::Text(chunk.clone())); values.push(SqlValue::Text(chunk.clone()));
            }
            if !pieces.is_empty() { matching.push(format!("({})",pieces.join(" AND "))); }
        }
        if matching.is_empty() { return Ok(()); }
        clauses.push(format!("({})",matching.join(" OR ")));
    }
    if let Some(folder) = optional_str(p,"folderId") {
        clauses.push("d.folder_id=?".into()); values.push(SqlValue::Text(folder.to_owned()));
    }
    let predicate = if clauses.is_empty() {"1".to_owned()} else {clauses.join(" AND ")};
    let sql = format!("SELECT d.kind,d.entity_id,d.title,d.body,d.updated_at,d.metadata_json FROM temp.aexus_search_documents d WHERE {predicate} ORDER BY d.rowid");
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(values),|row| Ok((
        row.get::<_,String>(0)?,row.get::<_,String>(1)?,row.get::<_,String>(2)?,
        row.get::<_,String>(3)?,row.get::<_,f64>(4)?,row.get::<_,String>(5)?
    )))?;
    let mut ranked = Vec::new();
    let reference = now();
    for row in rows {
        let (kind,id,title,body,updated,raw) = row?;
        let metadata: Value = serde_json::from_str(&raw)?;
        if !accepts(&metadata,&filters,p) { continue; }
        let title_boost = if display_terms.iter().any(|term| contains(&title,term)) {5.0} else {0.0};
        let recency = 1.0/(1.0+(reference-updated).max(0.0)/86_400.0);
        let pinned = metadata["isPinned"].as_bool().or_else(|| metadata["isFavorite"].as_bool()).unwrap_or(false);
        let score = if query.is_empty() {0.0} else {1.0} + title_boost + recency + if pinned {0.5} else {0.0};
        if p.get("scope").is_some() {
            if let Some(hits)=super::locations::expand(&kind,&metadata,query,score) {ranked.extend(hits);continue;}
        }
        let snippet = highlight(if body.is_empty() {&title} else {&body},&display_terms);
        let external_kind = if kind == "mindmap" {"canvas"} else {&kind};
        let mut hit = json!({"id":id,"kind":external_kind,"title":title,"snippet":snippet,"highlightedSnippet":snippet,
            "matchedTerms":display_terms,"score":score,"updatedAt":updated,"folderId":metadata["folderId"]});
        hit[external_kind] = super::locations::clean(&metadata);
        if kind == "mindmap" { hit["canvasKind"]=json!("mindmap"); hit["entityKind"]=json!("mindMap"); }
        ranked.push(hit);
    }
    let added = ranked.len();
    let total = result["total"].as_u64().unwrap_or(0).saturating_add(added as u64);
    let mut combined = result["results"].as_array_mut().map(std::mem::take).unwrap_or_default();
    combined.append(&mut ranked);
    if p.get("scope").is_some() {
        combined.sort_by_key(scope_order);
    } else {
        combined.sort_by(|a,b| b["score"].as_f64().unwrap_or(0.0).total_cmp(&a["score"].as_f64().unwrap_or(0.0))
            .then_with(|| b["updatedAt"].as_f64().unwrap_or(0.0).total_cmp(&a["updatedAt"].as_f64().unwrap_or(0.0)))
            .then_with(|| a["kind"].as_str().cmp(&b["kind"].as_str()))
            .then_with(|| a["id"].as_str().cmp(&b["id"].as_str())));
    }
    combined.truncate(limit);
    // Reorder the original payloads without copying every document or OCR body.
    let mut take_by_id = |key: &str, kind: &str| -> HashMap<String,Value> {
        result[key].as_array_mut().into_iter().flatten().map(|entry| {
            (entry[kind]["id"].as_str().unwrap_or_default().to_owned(),entry.take())
        }).collect()
    };
    let mut old_notes = take_by_id("notes","note");
    let mut old_attachments = take_by_id("attachments","attachment");
    let mut arrays: HashMap<&str,Vec<Value>> = ["notes","attachments","pages","databases","items","canvases","topology","mindmaps"].into_iter().map(|name| (name,Vec::new())).collect();
    for hit in &combined {
        let id = hit["id"].as_str().unwrap_or("");
        let (key,value) = match hit["kind"].as_str() {
            Some("note") => ("notes",old_notes.remove(id).unwrap_or_else(||hit.clone())),
            Some("attachment") => ("attachments",old_attachments.remove(id).unwrap_or_else(||hit.clone())),
            Some("page"|"blockPageBlock") => ("pages",hit.clone()),Some("database") => ("databases",hit.clone()),
            Some("item") => ("items",hit.clone()),Some("canvas") => ("canvases",hit.clone()),
            Some("topology") => ("topology",hit.clone()),
            _ => return Err(Error::Message("Unknown indexed search entity kind.".into())),
        };
        if let Some(array) = arrays.get_mut(key) { array.push(value); }
        if hit["canvasKind"].as_str()==Some("mindmap") {
            if let Some(array) = arrays.get_mut("mindmaps") { array.push(hit.clone()); }
        }
    }
    for (key,items) in arrays { result[key] = Value::Array(items); }
    result["results"] = Value::Array(combined);
    result["total"] = json!(total);
    Ok(())
}

fn scope_order(hit: &Value) -> u8 {
    match hit["kind"].as_str() {
        Some("note")=>0,Some("attachment")=>1,Some("page"|"blockPageBlock")=>2,
        Some("item")=>3,Some("canvas") if hit["canvasKind"]=="mindmap"=>4,
        Some("canvas")=>5,_=>6,
    }
}

fn accepts(metadata: &Value, filters: &[&str], p: &Value) -> bool {
    let mut tags: HashSet<&str> = p["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
    for filter in filters {
        if let Some(tag) = filter.strip_prefix("tag:") { tags.insert(tag); continue; }
        let field = match *filter {
            "checklists"=>"hasChecklist","attachments"=>"hasAttachments","tables"=>"hasTables",
            "drawings"=>"hasSketches","links"=>"hasLinks","math"=>"hasMath","pinned"=>"isPinned",
            _=>return false,
        };
        let matches = metadata[field].as_bool().unwrap_or(false)
            || (field=="isPinned" && metadata["isFavorite"].as_bool().unwrap_or(false));
        if !matches { return false; }
    }
    tags.into_iter().all(|tag| crate::tags::matches(&metadata["tags"],tag))
}
