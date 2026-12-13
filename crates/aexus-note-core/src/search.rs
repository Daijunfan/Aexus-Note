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
    if text.is_ascii() { return text.to_ascii_lowercase(); }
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
    let ids_only = scope == "notes" && p["projection"] == "ids";
    let limit = match p.get("limit") {
        Some(v) => usize::try_from(v.as_u64().ok_or_else(|| Error::Message("limit must be nonnegative.".into()))?).unwrap_or(usize::MAX),
        None if ids_only => usize::MAX,
        None => 100,
    };
    let filter = filters(p,!query.is_empty())?;
    let empty = || json!({"query":query,"total":0,"results":[],"notes":[],"attachments":[],"pages":[],"databases":[],"items":[],"canvases":[],"topology":[]});
    if limit==0 || (filter.names.contains("locked") && (!query.is_empty() || filter.names.len()>1 || !filter.tags.is_empty())) {
        return Ok(empty());
    }
    if filter.tags.iter().any(|tag| crate::tags::clean(tag).is_empty()) { return Ok(empty()); }
    let terms: Vec<String> = query.split(|c: char| !c.is_alphanumeric()).filter(|s| !s.is_empty()).map(str::to_owned).collect();
    let display_terms = if terms.is_empty() && !query.is_empty() { vec![query.to_owned()] } else { terms.clone() };
    let (mut note_results,total_notes) = if matches!(scope,"all"|"notes") {
        let expression = terms.iter().map(|term| format!("\"{}\"*",term.replace('"',"\"\""))).collect::<Vec<_>>().join(" ");
        note_results(conn,query,&filter,&expression,&display_terms,ids_only,limit)?
    } else { (Vec::new(),0) };
    if ids_only {
        let mut response = empty();
        response["total"] = json!(total_notes);
        response["results"] = Value::Array(note_results);
        return Ok(response);
    }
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
    let mut response = empty();
    response["total"] = json!(total_notes.saturating_sub(before_dedup-note_results.len())+attachments.len());
    response["results"] = Value::Array(results);
    response["notes"] = Value::Array(note_results);
    response["attachments"] = Value::Array(attachments);
    Ok(response)
}

#[derive(Clone, Copy)]
struct FtsHit {
    rank: f64,
    rowid: i64,
}

impl FtsHit {
    // Legacy duplicate rows used the last hit in ascending bm25 order.
    fn replaces(self, old: Self) -> bool {
        self.rank.total_cmp(&old.rank).then_with(|| self.rowid.cmp(&old.rowid)).is_gt()
    }
}

fn snippets(conn: &Connection, expression: &str, ranked: &[RankedNote]) -> Result<HashMap<i64,String>> {
    let ids: Vec<_> = ranked.iter().filter_map(|note| note.hit.map(|hit| hit.rowid)).collect();
    if ids.is_empty() { return Ok(HashMap::new()); }
    // Unary + keeps SQLite from re-running the prefix scan for every rowid
    // in the IN list. Only the winners in this read transaction need snippets.
    let mut statement = conn.prepare_cached(
        "SELECT notes_fts.rowid,snippet(notes_fts,2,char(30),char(31),'…',18)
         FROM notes_fts JOIN notes n ON n.id=notes_fts.note_id
         WHERE notes_fts MATCH ? AND +notes_fts.rowid IN (SELECT value FROM json_each(?))
           AND n.is_locked=0 AND n.is_deleted=0"
    )?;
    let mut rows = statement.query([expression,&serde_json::to_string(&ids)?])?;
    let mut snippets = HashMap::with_capacity(ids.len());
    while let Some(row) = rows.next()? {
        let text = escape_html(row_text(row,1)?).replace('\u{1e}',"<mark>").replace('\u{1f}',"</mark>");
        snippets.insert(row.get(0)?,text);
    }
    Ok(snippets)
}

// Only the Unicode fallback also needs rows outside the FTS result set.
fn substring_ranks(conn: &Connection, filters: &Filters, expression: &str) -> Result<HashMap<String,FtsHit>> {
    let mut hits = HashMap::new();
    if expression.is_empty() { return Ok(hits); }
    let sql = format!(
        "SELECT n.id,bm25(notes_fts),notes_fts.rowid
         FROM notes_fts JOIN notes n ON n.id=notes_fts.note_id
         WHERE notes_fts MATCH ? AND {}",filters.predicate);
    let mut statement = conn.prepare_cached(&sql)?;
    let values = std::iter::once(SqlValue::Text(expression.to_owned())).chain(filters.values.iter().cloned());
    let mut rows = statement.query(params_from_iter(values))?;
    while let Some(row) = rows.next()? {
        let hit = FtsHit { rank: row.get(1)?, rowid: row.get(2)? };
        hits.entry(row.get::<_,String>(0)?)
            .and_modify(|old| { if hit.replaces(*old) { *old = hit; } })
            .or_insert(hit);
    }
    Ok(hits)
}

struct RankedNote {
    id: std::ops::Range<usize>,
    score: f64,
    updated: f64,
    locked: bool,
    hit: Option<FtsHit>,
}

fn row_text<'a>(row: &'a rusqlite::Row<'_>, index: usize) -> Result<&'a str> {
    row.get_ref(index)?.as_str().map_err(|err| Error::Message(err.to_string()))
}

fn basic_han(ch: char) -> bool {
    matches!(ch, '\u{4e00}'..='\u{9fff}')
}

// For an ASCII or basic-Han needle, only ASCII case can affect a
// match in these ranges. Other text (including combining marks and
// compatibility ideographs) goes through the full NFC case fold.
fn simple_text(text: &str) -> bool {
    text.is_ascii() || text.chars().all(|ch|
        ch.is_ascii() || basic_han(ch) || matches!(ch,
            '\u{00b7}' | '\u{2010}'..='\u{2027}' | '\u{3000}'..='\u{303f}' | '\u{ff01}'..='\u{ff60}')
    )
}

fn search_text(text: &str, han_only: bool) -> std::borrow::Cow<'_, str> {
    if han_only && simple_text(text) {
        std::borrow::Cow::Borrowed(text)
    } else {
        std::borrow::Cow::Owned(fold(text))
    }
}

fn note_results(
    conn: &Connection, query: &str, filters: &Filters, expression: &str,
    terms: &[String], ids_only: bool, limit: usize,
) -> Result<(Vec<Value>,usize)> {
    let substring = !query.is_empty() && (expression.is_empty() || !query.is_ascii());
    let direct = !substring && !expression.is_empty();
    let hits = if substring { substring_ranks(conn,filters,expression)? } else { HashMap::new() };
    let mut values = Vec::new();
    // Prefix-only searches use the filtered FTS join directly, avoiding a
    // round trip through a JSON array of every matching note ID.
    let (source,extra) = if direct {
        values.push(SqlValue::Text(expression.to_owned()));
        ("notes_fts JOIN notes n ON n.id=notes_fts.note_id WHERE notes_fts MATCH ? AND", "bm25(notes_fts),notes_fts.rowid,n.rowid")
    } else if substring {
        ("notes n WHERE", "n.plain_text,CASE WHEN EXISTS(SELECT 1 FROM attachments)
            THEN coalesce((SELECT group_concat(a.ocr_text,char(10)) FROM attachments a WHERE a.note_id=n.id),'') ELSE '' END")
    } else {
        ("notes n WHERE", "NULL,NULL")
    };
    values.extend(filters.values.iter().cloned());
    let tag_column = if substring || !filters.tags.is_empty() { "n.tags_json" } else { "NULL" };
    let sql = format!(
        "SELECT n.id,n.title,n.updated_at,n.is_pinned,n.is_locked,{tag_column},{extra}
         FROM {source} {}",filters.predicate
    );
    let mut statement = conn.prepare_cached(&sql)?;
    let mut rows = statement.query(params_from_iter(values))?;
    let reference = now();
    let chunks: Vec<_> = query.split_whitespace().map(fold).collect();
    let folded_terms: Vec<_> = terms.iter().map(|term| fold(term)).collect();
    let han_only = substring && query.chars().all(|ch| basic_han(ch) || ch.is_whitespace());
    // Store the IDs in one buffer for the lifetime of this query. Only the
    // FTS join can repeat a note, so the fallback scan needs no dedup table.
    let mut ids = String::new();
    let mut ranked: Vec<RankedNote> = Vec::new();
    let mut positions: HashMap<i64,usize> = HashMap::new();
    let mut title_buffer = String::new();
    while let Some(row) = rows.next()? {
        let id = row_text(row,0)?;
        let locked: bool = row.get(4)?;
        let raw_tags = if substring || !filters.tags.is_empty() { row_text(row,5)? } else { "[]" };
        let tag_cache = std::cell::OnceCell::new();
        let tags = || tag_cache.get_or_init(|| {
            if locked || raw_tags == "[]" { return Value::Null; }
            serde_json::from_str::<Value>(raw_tags).unwrap_or(Value::Null)
        });
        if !filters.tags.iter().all(|tag| crate::tags::matches(tags(),tag)) { continue; }
        let hit = if direct {
            Some(FtsHit { rank: row.get(6)?, rowid: row.get(7)? })
        } else { hits.get(id).copied() };
        let raw_title = row_text(row,1)?;
        let title = if folded_terms.is_empty() {
            std::borrow::Cow::Borrowed("")
        } else if direct && simple_text(raw_title) {
            // Prefix-only queries are ASCII. Reuse one buffer even for mixed
            // English/Chinese titles, leaving the original row untouched.
            title_buffer.clear();
            title_buffer.push_str(raw_title);
            title_buffer.make_ascii_lowercase();
            std::borrow::Cow::Borrowed(title_buffer.as_str())
        } else {
            search_text(raw_title,han_only)
        };
        if substring && !(hit.is_some() && terms.len()==chunks.len()) {
            let plain_text = row_text(row,6)?;
            let ocr = row_text(row,7)?;
            let body_fold = std::cell::OnceCell::new();
            let ocr_fold = std::cell::OnceCell::new();
            if !chunks.iter().all(|term| {
                title.contains(term) || (plain_text != raw_title && body_fold.get_or_init(|| search_text(plain_text,han_only)).contains(term))
                    || ocr_fold.get_or_init(|| search_text(ocr,han_only)).contains(term)
                    || tags().as_array().into_iter().flatten().filter_map(Value::as_str)
                        .any(|tag| search_text(tag,han_only).contains(term))
            }) { continue; }
        }
        let fts_score = hit.map(|hit| (-hit.rank).max(0.1)).unwrap_or(if query.is_empty() {0.0} else {1.0});
        let title_boost = if folded_terms.iter().any(|term| title.contains(term)) {5.0} else {0.0};
        let updated: f64 = row.get(2)?;
        let recency = 1.0/(1.0+(reference-updated).max(0.0)/86_400.0);
        let score = fts_score+title_boost+if recency.is_finite() {recency} else {0.0}
            +if row.get::<_,bool>(3)? {0.5} else {0.0};
        if direct {
            use std::collections::hash_map::Entry;
            match positions.entry(row.get::<_,i64>(8)?) {
                Entry::Occupied(position) => {
                    let old = &mut ranked[*position.get()];
                    if hit.zip(old.hit).is_some_and(|(new,prev)| new.replaces(prev)) {
                        old.hit = hit;
                        old.score = score;
                    }
                    continue;
                }
                Entry::Vacant(position) => { position.insert(ranked.len()); }
            }
        }
        let start = ids.len();
        ids.push_str(id);
        ranked.push(RankedNote { id:start..ids.len(),score,updated,locked,hit });
    }
    let total = ranked.len();
    let order = |a: &RankedNote, b: &RankedNote| {
        b.score.total_cmp(&a.score)
            .then_with(|| b.updated.total_cmp(&a.updated))
            .then_with(|| ids[a.id.clone()].cmp(&ids[b.id.clone()]))
    };
    // Apply the cap only after all filters and the final weighted score.
    if limit < total {
        ranked.select_nth_unstable_by(limit,order);
        ranked.truncate(limit);
    }
    ranked.sort_unstable_by(order);
    if ids_only {
        // The sidebar already owns the summaries. Avoid reading, decoding and
        // sending entire documents on each keystroke just to filter its rows.
        let results = ranked.into_iter().map(|note| json!({"id":&ids[note.id]})).collect();
        return Ok((results,total));
    }
    let mut snippets = snippets(conn,expression,&ranked)?;
    let mut results = Vec::with_capacity(ranked.len());
    for RankedNote { id, score, locked, hit, .. } in ranked {
        let id = &ids[id];
        let note = if locked {crate::notes::summary(conn,id)?} else {crate::notes::load(conn,id)?};
        let text = note["snippet"].as_str().filter(|text| !text.is_empty()).unwrap_or_else(|| note["plainText"].as_str().unwrap_or(""));
        let snippet = hit.and_then(|hit| snippets.remove(&hit.rowid))
            .filter(|s| !s.is_empty()).unwrap_or_else(|| highlight(text,terms));
        let mut result = json!({"highlightedSnippet":snippet,"matchedTerms":terms,"score":score});
        result["note"] = note;
        results.push(result);
    }
    Ok((results,total))
}

fn attachment_results(conn: &Connection, query: &str, filters: &Filters, limit: usize) -> Result<Vec<Value>> {
    // Drive the join from attachments. Starting from the owner index probes
    // every note in the library even when there are no attachments.
    let sql = format!(
        "SELECT a.id,a.note_id,a.kind,a.filename,a.mime_type,a.ut_type_identifier,a.byte_size,a.relative_path,a.ocr_text,a.created_at,n.title,n.tags_json
         FROM attachments a CROSS JOIN notes n ON n.id=a.note_id WHERE {} ORDER BY a.created_at DESC,a.id",filters.predicate);
    let mut statement = conn.prepare_cached(&sql)?;
    let mut rows = statement.query(params_from_iter(&filters.values))?;
    let mut results = Vec::new();
    let needle = fold(query);
    let han_only = needle.chars().all(basic_han);
    while let Some(row) = rows.next()? {
        let filename = row_text(row,3)?;
        let mime_type = row_text(row,4)?;
        let ocr = row.get_ref(8)?.as_str_or_null().map_err(|e| Error::Message(e.to_string()))?;
        if ![filename,mime_type,ocr.unwrap_or("")].iter().any(|s| search_text(s,han_only).contains(&needle)) { continue; }
        if !filters.tags.is_empty() {
            let tags = serde_json::from_str(row_text(row,11)?).unwrap_or(Value::Null);
            if !filters.tags.iter().all(|filter| crate::tags::matches(&tags,filter)) { continue; }
        }
        let text = ocr.filter(|s| !s.is_empty()).unwrap_or(mime_type);
        results.push(json!({"attachment":{
            "id":row_text(row,0)?,"noteId":row_text(row,1)?,"kind":row_text(row,2)?,
            "filename":filename,"mimeType":mime_type,"utTypeIdentifier":row.get::<_,Option<String>>(5)?,
            "byteSize":row.get::<_,i64>(6)?,"relativePath":row_text(row,7)?,"ocrText":ocr,
            "createdAt":row.get::<_,f64>(9)?},
            "noteTitle":row_text(row,10)?,"highlightedSnippet":highlight(text,std::slice::from_ref(&needle))}));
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
            // Folded byte offsets are monotonic, even when case folding
            // changes length. Avoid scanning the whole OCR text for every hit.
            let first = ranges.partition_point(|r| r.1 <= start);
            let after = ranges.partition_point(|r| r.0 < end);
            if let (Some(a),Some(b)) = (ranges.get(first),ranges[..after].last()) {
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
