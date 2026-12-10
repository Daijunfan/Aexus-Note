//! FTS5 ranking with Unicode substring fallback and attachment search.
mod omni;
pub(crate) use omni::execute as omni_search;
use crate::document;
use crate::util::{now, optional_str};
use crate::{Error, Result};
use rusqlite::types::Value as SqlValue;
use rusqlite::{params_from_iter, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;

pub(crate) fn fold(text: &str) -> String {
    text.nfc().flat_map(char::to_lowercase).collect::<String>().nfc().collect()
}

pub(crate) fn contains(text: &str, needle: &str) -> bool {
    fold(text).contains(&fold(needle))
}

struct Filters {
    names: HashSet<String>,
    tags: Vec<String>,
    predicate: String,
    values: Vec<SqlValue>,
}

fn filters(p: &Value, has_query: bool) -> Result<Filters> {
    let mut names = HashSet::new();
    let mut tags = Vec::new();
    if let Some(raw) = p.get("filters") {
        let raw = raw.as_array().ok_or_else(|| Error::Message("filters must be an array of strings.".into()))?;
        for value in raw {
            let name = value.as_str().ok_or_else(|| Error::Message("Each search filter must be a string.".into()))?;
            if let Some(tag) = name.strip_prefix("tag:") { tags.push(tag.to_owned()); }
            else if ["locked","checklists","attachments","tables","drawings","links","math","pinned"].contains(&name) { names.insert(name.to_owned()); }
            else { return Err(Error::Message(format!("Unknown search filter: {name}"))); }
        }
    }
    if let Some(raw) = p.get("tags") {
        let raw = raw.as_array().ok_or_else(|| Error::Message("tags must be an array of strings.".into()))?;
        for value in raw {
            tags.push(value.as_str().ok_or_else(|| Error::Message("Each tag filter must be a string.".into()))?.to_owned());
        }
    }
    let mut clauses = vec!["n.is_deleted=0"];
    let mut values = Vec::new();
    if let Some(folder) = optional_str(p,"folderId") {
        clauses.push("n.folder_id=?"); values.push(SqlValue::Text(folder.to_owned()));
    }
    if has_query { clauses.push("n.is_locked=0"); }
    else if names.contains("locked") { clauses.push("n.is_locked=1"); }
    else if !names.is_empty() || !tags.is_empty() { clauses.push("n.is_locked=0"); }
    for (name,column) in [
        ("checklists","n.has_checklist=1"),("attachments","n.has_attachments=1"),
        ("tables","n.has_tables=1"),("drawings","n.has_sketches=1"),
        ("links","n.has_links=1"),("math","n.has_math=1"),("pinned","n.is_pinned=1"),
    ] { if names.contains(name) { clauses.push(column); } }
    Ok(Filters { names,tags,predicate:clauses.join(" AND "),values })
}

pub(crate) fn scope(p: &Value) -> Result<&str> {
    let scope = match p.get("scope") {
        None => "all",
        Some(value) => value.as_str().ok_or_else(|| Error::Message("scope must be a string.".into()))?,
    };
    if !["all","notes","attachments","workspace","mindmap","drawio","topology"].contains(&scope) {
        return Err(Error::Message(format!("Unknown search scope: {scope}")));
    }
    Ok(scope)
}

pub fn execute(conn: &Connection, p: &Value) -> Result<Value> {
    let scope = scope(p)?;
    let query = match p.get("query") {
        Some(Value::String(query)) => query.trim(),
        None => "",
        _ => return Err(Error::Message("query must be a string.".into())),
    };
    let limit = p.get("limit").map(|v| v.as_u64().ok_or_else(|| Error::Message("limit must be nonnegative.".into()))).transpose()?.unwrap_or(100);
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    let filter = filters(p,!query.is_empty())?;
    let empty = || json!({"query":query,"total":0,"results":[],"notes":[],"attachments":[],"pages":[],"databases":[],"items":[],"canvases":[],"topology":[]});
    if limit==0 || (filter.names.contains("locked") && (!query.is_empty() || filter.names.len()>1 || !filter.tags.is_empty())) {
        return Ok(empty());
    }
    if filter.tags.iter().any(|tag| crate::tags::clean(tag).is_empty()) { return Ok(empty()); }
    let terms: Vec<String> = query.split(|c: char| !c.is_alphanumeric()).filter(|s| !s.is_empty()).map(str::to_owned).collect();
    let display_terms = if terms.is_empty() && !query.is_empty() { vec![query.to_owned()] } else { terms.clone() };
    let substring = !query.is_empty() && (terms.is_empty() || !query.is_ascii());
    let (mut note_results,total_notes) = if matches!(scope,"all"|"notes") {
        let fts_matches = fts(conn,&filter,&terms)?;
        note_results(conn,query,&filter,&fts_matches,&display_terms,substring,limit)?
    } else { (Vec::new(),0) };
    let attachments = if query.is_empty() || filter.names.contains("locked") || !matches!(scope,"all"|"attachments") {
        Vec::new()
    } else {
        attachment_results(conn,query,&filter,limit)?
    };
    let attachment_owners: HashSet<&str> = attachments.iter().filter_map(|a| a["attachment"]["noteId"].as_str()).collect();
    let before_dedup = note_results.len();
    if !attachment_owners.is_empty() && !query.is_empty() {
        note_results.retain(|result| {
            let note = &result["note"];
            !note["id"].as_str().is_some_and(|id| attachment_owners.contains(id))
                || query.split_whitespace().all(|term| contains(note["title"].as_str().unwrap_or(""),term)
                    || contains(note["plainText"].as_str().unwrap_or(""),term)
                    || note["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).any(|tag| contains(tag,term)))
        });
    }
    let mut results = Vec::new();
    for result in &note_results {
        let note = &result["note"];
        results.push(json!({"id":note["id"],"kind":"note","title":note["title"],
            "snippet":result["highlightedSnippet"],"score":result["score"],"note":note,"updatedAt":note["updatedAt"],
            "paragraphId":paragraph_match(&note["document"],result["highlightedSnippet"].as_str().unwrap_or(""),&display_terms),
            "highlightedSnippet":result["highlightedSnippet"],"matchedTerms":result["matchedTerms"]}));
    }
    let mut owners = HashMap::new();
    for attachment in &attachments {
        let record = &attachment["attachment"];
        let note_id = record["noteId"].as_str().unwrap_or("");
        let segment_id = resolve_attachment_segment(conn, &mut owners, note_id, record["id"].as_str().unwrap_or(""))?;
        results.push(json!({"id":record["id"],"kind":"attachment","attachmentId":record["id"],"noteId":note_id,"segmentId":segment_id,
            "title":record["filename"],"snippet":attachment["highlightedSnippet"],"updatedAt":record["createdAt"],
            "score":1.0,"attachment":record,"noteTitle":attachment["noteTitle"]}));
    }
    results.sort_by(|a,b| b["score"].as_f64().unwrap_or(0.0).total_cmp(&a["score"].as_f64().unwrap_or(0.0)));
    Ok(json!({"query":query,"total":total_notes.saturating_sub(before_dedup-note_results.len())+attachments.len(),"results":results,
        "notes":note_results,"attachments":attachments,"pages":[],"databases":[],"items":[],"canvases":[],"topology":[]}))
}

fn fts(conn: &Connection, filters: &Filters, terms: &[String]) -> Result<HashMap<String,(f64,String)>> {
    if terms.is_empty() { return Ok(HashMap::new()); }
    let query = terms.iter().map(|term| format!("\"{}\"*",term.replace('"',"\"\""))).collect::<Vec<_>>().join(" ");
    let mut values = vec![SqlValue::Text(query)];
    values.extend(filters.values.clone());
    let sql = format!(
        "SELECT n.id,bm25(notes_fts),snippet(notes_fts,2,char(30),char(31),'…',18)
         FROM notes_fts JOIN notes n ON n.id=notes_fts.note_id
         WHERE notes_fts MATCH ? AND {} ORDER BY bm25(notes_fts)",filters.predicate);
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(values),|row| Ok((row.get::<_,String>(0)?,row.get::<_,f64>(1)?,row.get::<_,String>(2)?)))?;
    let mut result = HashMap::new();
    for row in rows {
        let (id,rank,snippet) = row?;
        result.insert(id,(rank,escape_html(&snippet).replace('\u{1e}',"<mark>").replace('\u{1f}',"</mark>")));
    }
    Ok(result)
}

fn note_results(
    conn: &Connection, query: &str, filters: &Filters, fts: &HashMap<String,(f64,String)>,
    terms: &[String], substring: bool, limit: usize,
) -> Result<(Vec<Value>,usize)> {
    let mut values = filters.values.clone();
    let restriction = if !query.is_empty() && !substring {
        let ids: Vec<_> = fts.keys().collect();
        if ids.is_empty() { return Ok((Vec::new(),0)); }
        values.push(SqlValue::Text(serde_json::to_string(&ids)?));
        " AND n.id IN(SELECT value FROM json_each(?))"
    } else { "" };
    let body = if substring { "n.plain_text" } else { "''" };
    let sql = format!("SELECT {},{body} FROM notes n WHERE {}{restriction}",crate::notes::SUMMARY_COLUMNS,filters.predicate);
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(values),|row| Ok((crate::notes::summary_from_row(row)?,row.get::<_,String>(25)?)))?;
    let reference = now();
    let chunks: Vec<_> = query.split_whitespace().collect();
    let mut ranked = Vec::new();
    for row in rows {
        let (summary,plain_text) = row?;
        if !filters.tags.iter().all(|tag| crate::tags::matches(&summary["tags"],tag)) { continue; }
        let id = summary["id"].as_str().unwrap_or("");
        if substring && !(fts.contains_key(id) && terms.len()==chunks.len()) {
            let ocr = {
                let mut statement = conn.prepare("SELECT ocr_text FROM attachments WHERE note_id=? AND ocr_text IS NOT NULL")?;
                let rows = statement.query_map([id],|row| row.get::<_,String>(0))?;
                rows.collect::<rusqlite::Result<Vec<_>>>()?.join("\n")
            };
            if !chunks.iter().all(|term| {
                contains(summary["title"].as_str().unwrap_or(""),term) || contains(&plain_text,term) || contains(&ocr,term)
                    || summary["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).any(|tag| contains(tag,term))
            }) { continue; }
        }
        let fts_score = fts.get(id).map(|(rank,_)| (-rank).max(0.1)).unwrap_or(if query.is_empty() {0.0} else {1.0});
        let title_boost = if terms.iter().any(|term| contains(summary["title"].as_str().unwrap_or(""),term)) {5.0} else {0.0};
        let updated = summary["updatedAt"].as_f64().unwrap_or(0.0);
        let recency = 1.0/(1.0+(reference-updated).max(0.0)/86_400.0);
        let score = fts_score+title_boost+if recency.is_finite() {recency} else {0.0}
            +if summary["isPinned"].as_bool()==Some(true) {0.5} else {0.0};
        ranked.push((summary,score));
    }
    ranked.sort_by(|(a,score_a),(b,score_b)| score_b.total_cmp(score_a)
        .then_with(|| b["updatedAt"].as_f64().unwrap_or(0.0).total_cmp(&a["updatedAt"].as_f64().unwrap_or(0.0)))
        .then_with(|| a["id"].as_str().cmp(&b["id"].as_str())));
    let total = ranked.len();
    let mut results = Vec::new();
    for (summary,score) in ranked.into_iter().take(limit) {
        let id = summary["id"].as_str().unwrap_or("");
        let note = if summary["isLocked"].as_bool()==Some(true) {summary.clone()} else {crate::notes::load(conn,id)?};
        let text = note["snippet"].as_str().filter(|text| !text.is_empty()).unwrap_or_else(|| note["plainText"].as_str().unwrap_or(""));
        let snippet = fts.get(id).map(|(_,snippet)| snippet.clone()).filter(|s| !s.is_empty()).unwrap_or_else(|| highlight(text,terms));
        results.push(json!({"note":note,"highlightedSnippet":snippet,"matchedTerms":terms,"score":score}));
    }
    Ok((results,total))
}

fn attachment_results(conn: &Connection, query: &str, filters: &Filters, limit: usize) -> Result<Vec<Value>> {
    let sql = format!(
        "SELECT a.id,a.note_id,a.kind,a.filename,a.mime_type,a.ut_type_identifier,a.byte_size,a.relative_path,a.ocr_text,a.created_at,n.title,n.tags_json
         FROM attachments a JOIN notes n ON n.id=a.note_id WHERE {} AND n.is_locked=0 ORDER BY a.created_at DESC,a.id",filters.predicate);
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(filters.values.clone()),|row| Ok((
        json!({"id":row.get::<_,String>(0)?,"noteId":row.get::<_,String>(1)?,"kind":row.get::<_,String>(2)?,
            "filename":row.get::<_,String>(3)?,"mimeType":row.get::<_,String>(4)?,"utTypeIdentifier":row.get::<_,Option<String>>(5)?,
            "byteSize":row.get::<_,i64>(6)?,"relativePath":row.get::<_,String>(7)?,"ocrText":row.get::<_,Option<String>>(8)?,
            "createdAt":row.get::<_,f64>(9)?}),
        row.get::<_,String>(10)?,row.get::<_,String>(11)?
    )))?;
    let mut results = Vec::new();
    for row in rows {
        let (attachment,note_title,tags) = row?;
        if !["filename","mimeType","ocrText"].iter().any(|key| contains(attachment[*key].as_str().unwrap_or(""),query)) { continue; }
        let tags: Value = serde_json::from_str(&tags).unwrap_or_else(|_| json!([]));
        if !filters.tags.iter().all(|filter| crate::tags::matches(&tags,filter)) { continue; }
        let text = attachment["ocrText"].as_str().filter(|s| !s.is_empty()).unwrap_or_else(|| attachment["mimeType"].as_str().unwrap_or(""));
        results.push(json!({"attachment":attachment,"noteTitle":note_title,"highlightedSnippet":highlight(text,&[query.to_owned()])}));
        if results.len()>=limit { break; }
    }
    Ok(results)
}

pub(crate) fn escape_html(text: &str) -> String {
    text.replace('&',"&amp;").replace('<',"&lt;").replace('>',"&gt;").replace('"',"&quot;").replace('\'',"&#39;")
}

pub(crate) fn highlight(text: &str, terms: &[String]) -> String {
    if terms.is_empty() { return escape_html(&document::prefix(text,240)); }
    let graphemes: Vec<_> = text.grapheme_indices(true).collect();
    let mut folded = String::new();
    let mut ranges = Vec::new();
    for (index,(start,grapheme)) in graphemes.iter().enumerate() {
        let begin = folded.len();
        folded.push_str(&fold(grapheme));
        ranges.push((begin,folded.len(),*start,graphemes.get(index+1).map(|(start,_)| *start).unwrap_or(text.len())));
    }
    let mut matches = Vec::new();
    for term in terms {
        let term = fold(term);
        if term.is_empty() { continue; }
        for (start,_) in folded.match_indices(&term) {
            let end = start+term.len();
            if let (Some(a),Some(b)) = (ranges.iter().find(|r| r.1>start),ranges.iter().rev().find(|r| r.0<end)) {
                matches.push((a.2,b.3));
            }
        }
    }
    matches.sort_unstable();
    let mut merged: Vec<(usize,usize)> = Vec::new();
    for (start,end) in matches {
        if let Some(last) = merged.last_mut().filter(|last| start<=last.1) { last.1=last.1.max(end); }
        else { merged.push((start,end)); }
    }
    let focus = merged.first().map(|m| m.0).unwrap_or(0);
    let focus_index = graphemes.iter().position(|(start,_)| *start>=focus).unwrap_or(0);
    let start = graphemes.get(focus_index.saturating_sub(36)).map(|(start,_)| *start).unwrap_or(0);
    let end = graphemes.get((focus_index+180).min(graphemes.len())).map(|(start,_)| *start).unwrap_or(text.len());
    let mut result = if start>0 {"…".to_owned()} else {String::new()};
    let mut cursor = start;
    for (a,b) in merged.into_iter().filter(|(a,b)| *a>=start && *b<=end) {
        result.push_str(&escape_html(&text[cursor..a]));
        result.push_str("<mark>"); result.push_str(&escape_html(&text[a..b])); result.push_str("</mark>");
        cursor=b;
    }
    result.push_str(&escape_html(&text[cursor..end]));
    if end<text.len() { result.push('…'); }
    result
}

fn paragraph_match(document: &Value, snippet: &str, terms: &[String]) -> Option<String> {
    let line = snippet.lines().find(|line|line.contains("<mark>"))?;
    let opening = line.find("<mark>")?+6;
    let closing = line[opening..].find("</mark>")?+opening;
    let term = crate::document::html::decode_entities(&line[opening..closing]);
    let comparable = |text: &str| fold(text).nfd().filter(|ch|!unicode_normalization::char::is_combining_mark(*ch)).collect::<String>();
    let normalized = comparable(&term);
    if !terms.iter().any(|term|!term.is_empty()&&normalized.contains(&comparable(term))) { return None; }
    let context = crate::document::html::decode_entities(&line.replace("<mark>","").replace("</mark>",""));
    let context = context.trim_matches(|character: char|character.is_whitespace()||character=='…');
    let mut matches = Vec::new();
    let mut contextual = Vec::new();
    for segment in document["segments"].as_array().into_iter().flatten() {
        for paragraph in segment["richText"]["paragraphs"].as_array().into_iter().flatten() {
            let text = crate::document::paragraph_text(paragraph);
            if !contains(&text,&term) { continue; }
            let Some(id) = paragraph["id"].as_str() else { continue };
            matches.push(id);
            if !context.is_empty() && contains(&text,context) { contextual.push(id); }
        }
    }
    if contextual.len()==1 {Some(contextual[0].to_owned())}
    else if matches.len()==1 {Some(matches[0].to_owned())} else {None}
}

/// Resolve only matched attachments; a single search may hit the same note many times.
fn resolve_attachment_segment(
    conn: &Connection,
    documents: &mut HashMap<String, Value>,
    note_id: &str,
    attachment_id: &str,
) -> Result<Option<String>> {
    use std::collections::hash_map::Entry;
    let document = match documents.entry(note_id.to_owned()) {
        Entry::Occupied(entry) => entry.into_mut(),
        Entry::Vacant(entry) => entry.insert(crate::notes::load(conn, note_id)?["document"].take()),
    };
    Ok(attachment_segment(document, attachment_id))
}

fn attachment_segment(document: &Value, attachment_id: &str) -> Option<String> {
    for segment in document["segments"].as_array().into_iter().flatten() {
        for (kind,key) in [("attachment","attachmentId"),("audio","attachmentId")] {
            let payload = &segment[kind];
            if payload[key].as_str().is_some_and(|id|id.eq_ignore_ascii_case(attachment_id)) {
                return payload["id"].as_str().map(str::to_owned);
            }
        }
        if segment["sketch"]["sketchData"]["previewAttachmentId"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(attachment_id)) {
            return segment["sketch"]["id"].as_str().map(str::to_owned);
        }
    }
    None
}
