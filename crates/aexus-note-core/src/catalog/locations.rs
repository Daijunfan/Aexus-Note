//! Cached subentity destinations for original CLI search scopes.
use crate::{document, search};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use unicode_segmentation::UnicodeSegmentation;

pub(super) fn page_entries(blocks: &[Value], parent: &str) -> Value {
    let mut entries = Vec::new();
    let path = if parent.is_empty() {Vec::new()} else {vec![parent.to_owned()]};
    walk_blocks(blocks, &path, 0, &mut HashSet::new(), &mut entries);
    Value::Array(entries)
}

fn walk_blocks(blocks: &[Value], path: &[String], depth: usize, seen: &mut HashSet<String>, output: &mut Vec<Value>) {
    if depth >= 32 { return; }
    for block in blocks {
        let Some(id) = block["id"].as_str() else { continue };
        if !seen.insert(id.to_owned()) { continue; }
        let text = crate::pages::blocks::own_text(block);
        output.push(json!({"id":id,"text":text,"location":path.join(" · ")}));
        if block["type"].as_str() == Some("columnList") {
            for (index,column) in block["columns"].as_array().into_iter().flatten().enumerate() {
                let mut child_path = path.to_vec();
                child_path.push(format!("第 {} 列", index+1));
                if let Some(children) = column["blocks"].as_array() {
                    walk_blocks(children, &child_path, depth+1, seen, output);
                }
            }
        }
        if let Some(children) = block["children"].as_array() {
            let mut child_path = path.to_vec();
            if block["type"].as_str() == Some("toggle") && !text.is_empty() {
                child_path.push(document::prefix(&text,45));
            }
            walk_blocks(children, &child_path, depth+1, seen, output);
        }
    }
}

pub(super) fn mindmap_entries(metadata: &Value, nodes: &Value, visible: &HashSet<String>) -> Value {
    let nodes: Vec<&Value> = nodes.as_array().into_iter().flatten()
        .filter(|node| node["id"].as_str().is_some_and(|id|visible.contains(id))).collect();
    let titles: HashMap<&str,String> = nodes.iter().filter_map(|node|
        node["id"].as_str().map(|id|(id,display_title(node,"Untitled Topic")))).collect();
    let mut entries = Vec::new();
    for node in &nodes {
        let title = display_title(node,"Untitled Topic");
        let mut details = Vec::new();
        for key in ["noteText","quoteText"] {
            if let Some(value) = node[key].as_str().filter(|value|!value.is_empty()) { details.push(value.to_owned()); }
        }
        let labels = node["labels"].as_array().into_iter().flatten().filter_map(Value::as_str).collect::<Vec<_>>().join(" ");
        if !labels.is_empty() { details.push(labels); }
        let mut path = Vec::new();
        if let Some(parent) = node["parentId"].as_str().and_then(|id|titles.get(id)) { path.push(parent.as_str()); }
        path.push(metadata["title"].as_str().unwrap_or(""));
        entries.push(json!({"id":node["id"],"title":title,"details":details,"location":path.join(" · ")}));
    }
    Value::Array(entries)
}

pub(super) fn canvas_entries(
    metadata: &Value, inspection: &Value, bindings: &[Value],
    readable: &HashMap<String,(String,String)>, private: &HashSet<String>,
) -> Value {
    let overrides: HashMap<(&str,&str),&str> = bindings.iter().filter_map(|binding|Some((
        (binding["pageId"].as_str()?,binding["cellId"].as_str()?),binding["noteId"].as_str()?))).collect();
    let mut entries = Vec::new();
    for shape in inspection["shapes"].as_array().into_iter().flatten() {
        let page = shape["pageId"].as_str().unwrap_or("page-1");
        let cell = shape["cellId"].as_str().unwrap_or("");
        if cell.is_empty() { continue; }
        let note_id = overrides.get(&(page,cell)).copied().or_else(||shape["noteId"].as_str());
        if note_id.is_some_and(|id|private.contains(&id.to_ascii_uppercase())) { continue; }
        let note = note_id.and_then(|id|readable.get(&id.to_ascii_uppercase()));
        let label = shape["cellLabel"].as_str().unwrap_or("");
        let title = if label.is_empty() {note.map(|note|note.0.as_str()).unwrap_or("画布节点")} else {label};
        let details: Vec<&str> = note.into_iter().flat_map(|note|[note.0.as_str(),note.1.as_str()])
            .filter(|value|!value.is_empty()).collect();
        entries.push(json!({
            "id":format!("{}:{page}:{cell}",metadata["id"].as_str().unwrap_or("")),
            "title":title,"matchTitle":label,"details":details,"pageId":page,"cellId":cell,
            "noteId":note.and(note_id),"location":format!("{} · {}",shape["pageName"].as_str().unwrap_or("Page-1"),metadata["title"].as_str().unwrap_or(""))
        }));
    }
    Value::Array(entries)
}

pub(super) fn expand(kind: &str, metadata: &Value, query: &str, score: f64) -> Option<Vec<Value>> {
    match kind {
        "page" => Some(page_hits(metadata,query,score)),
        "mindmap" | "canvas" => Some(canvas_hits(kind,metadata,query,score)),
        "item" => Some(if search::contains(metadata["title"].as_str().unwrap_or(""),query)
            || search::contains(metadata["notes"].as_str().unwrap_or(""),query) {
            vec![hit(metadata,"item",metadata["title"].as_str().unwrap_or(""),metadata["notes"].as_str().unwrap_or(""),score)]
        } else {Vec::new()}),
        _ => None,
    }
}

pub(super) fn clean(metadata: &Value) -> Value {
    let mut metadata = metadata.clone();
    if let Some(object) = metadata.as_object_mut() {
        object.remove("_searchLocations");
        object.remove("_searchParentTitle");
    }
    metadata
}

fn hit(metadata: &Value, kind: &str, title: &str, snippet: &str, score: f64) -> Value {
    let mut result = json!({"id":metadata["id"],"kind":kind,"title":title,"snippet":snippet,
        "highlightedSnippet":snippet,"score":score,"updatedAt":metadata["updatedAt"],"folderId":metadata["folderId"]});
    result[if kind=="blockPageBlock" {"page"} else {kind}] = clean(metadata);
    result
}

fn page_hits(page: &Value, query: &str, score: f64) -> Vec<Value> {
    let title = display_title(page,"Untitled");
    let terms: Vec<&str> = query.split_whitespace().filter(|term|!search::contains(&title,term)).collect();
    let id = page["id"].as_str().unwrap_or("");
    if terms.is_empty() {
        let mut result = hit(page,"page",&title,page["snippet"].as_str().unwrap_or(""),score);
        result["uri"] = json!(uri("blockPage",id,None,None,&title));
        if let Some(parent) = page["_searchParentTitle"].as_str().filter(|parent|!parent.is_empty()) { result["location"]=json!(parent); }
        return vec![result];
    }
    let mut results = Vec::new();
    for entry in page["_searchLocations"].as_array().into_iter().flatten() {
        let text = entry["text"].as_str().unwrap_or("");
        if text.is_empty() || !terms.iter().all(|term|search::contains(text,term)) { continue; }
        let block = entry["id"].as_str().unwrap_or("");
        let mut result = hit(page,"blockPageBlock",&title,&excerpt(text,terms[0]),score);
        result["id"]=json!(block);result["pageId"]=json!(id);result["blockId"]=json!(block);
        result["uri"]=json!(uri("blockPage",id,Some(block),None,&title));
        if let Some(path) = entry["location"].as_str().filter(|path|!path.is_empty()) { result["location"]=json!(path); }
        results.push(result);
    }
    if results.is_empty() {
        if let Some(properties) = page["properties"].as_object() {
            let mut properties: Vec<_> = properties.iter().filter(|(key,value)|!key.starts_with('_')&&value.is_string()).collect();
            properties.sort_by_key(|(key,_)|search::fold(key));
            for (key,value) in properties {
                let value = value.as_str().unwrap_or("");
                if !terms.iter().all(|term|search::contains(&format!("{key} {value}"),term)) { continue; }
                let mut result = hit(page,"page",&title,&excerpt(&format!("{key}：{value}"),terms[0]),score);
                result["uri"]=json!(uri("blockPage",id,None,None,&title));
                if let Some(parent) = page["_searchParentTitle"].as_str().filter(|parent|!parent.is_empty()) { result["location"]=json!(parent); }
                results.push(result);break;
            }
        }
    }
    results
}

fn canvas_hits(kind: &str, metadata: &Value, query: &str, score: f64) -> Vec<Value> {
    let mindmap = kind=="mindmap";
    let id = metadata["id"].as_str().unwrap_or("");
    let title = metadata["title"].as_str().unwrap_or("");
    let mut results = Vec::new();
    if search::contains(title,query) {
        let snippet = if mindmap {
            format!("{} topics ({})",metadata["nodeCount"].as_i64().unwrap_or(0),metadata["structureRaw"].as_str().unwrap_or(""))
        } else {format!("{} nodes, {} edges",metadata["nodeCount"].as_i64().unwrap_or(0),metadata["edgeCount"].as_i64().unwrap_or(0))};
        let mut result = hit(metadata,"canvas",title,&snippet,score);
        result["uri"]=json!(uri(if mindmap {"mindMap"} else {"drawioDiagram"},id,None,None,title));
        if mindmap {result["canvasKind"]=json!("mindmap");result["entityKind"]=json!("mindMap");}
        results.push(result);
    }
    for entry in metadata["_searchLocations"].as_array().into_iter().flatten() {
        let title = entry["title"].as_str().unwrap_or("");
        let matching_title = entry["matchTitle"].as_str().unwrap_or(title);
        let details: Vec<&str> = entry["details"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
        let title_matches = search::contains(matching_title,query);
        if !title_matches && !search::contains(&details.join(" "),query) { continue; }
        let snippet = if mindmap {
            details.iter().copied().find(|detail|search::contains(detail,query)).or_else(||details.first().copied()).unwrap_or("")
        } else {
            details.iter().copied().find(|detail|*detail!=title&&search::contains(detail,query)).unwrap_or("")
        };
        let mut result = hit(metadata,"canvas",title,snippet,if title_matches {2.0}else{1.0});
        result["id"]=entry["id"].clone();result["canvasId"]=json!(id);result["location"]=entry["location"].clone();
        if mindmap {
            result["canvasKind"]=json!("mindmap");result["entityKind"]=json!("mindMap");
            result["topicId"]=entry["id"].clone();
            result["uri"]=json!(uri("mindMapNode",id,entry["id"].as_str(),None,title));
        } else {
            for key in ["pageId","cellId","noteId"] { if !entry[key].is_null() {result[key]=entry[key].clone();} }
            let page = entry["pageId"].as_str().unwrap_or("page-1");
            let cell = entry["cellId"].as_str().unwrap_or("");
            let sub = if page.contains(':') {cell.to_owned()} else {format!("{page}:{cell}")};
            result["uri"]=json!(uri("drawioDiagram",id,Some(&sub),page.contains(':').then_some(page),title));
        }
        results.push(result);
    }
    results
}

fn display_title(value: &Value, fallback: &str) -> String {
    value["title"].as_str().map(str::trim).filter(|title|!title.is_empty()).unwrap_or(fallback).to_owned()
}

fn excerpt(text: &str, term: &str) -> String {
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let graphemes: Vec<&str> = line.graphemes(true).collect();
    let mut folded = String::new();
    let mut ends = Vec::new();
    for grapheme in &graphemes {folded.push_str(&search::fold(grapheme));ends.push(folded.len());}
    let first = folded.find(&search::fold(term)).and_then(|offset|ends.iter().position(|end|*end>offset)).unwrap_or(0);
    let start = first.saturating_sub(32);
    let end = (start+140.max(document::character_count(term)+32)).min(graphemes.len());
    format!("{}{}{}",if start>0 {"…"}else{""},graphemes[start..end].concat(),if end<graphemes.len() {"…"}else{""})
}

// URLComponents query items preserve punctuation such as the Draw.io page
// separator. Delimiters &, =, # and a literal % must remain percent-encoded.
fn encode(text: &str) -> String {
    use std::fmt::Write;
    let mut result = String::with_capacity(text.len());
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~!$'()*+,:;@/?".contains(&byte) {
            result.push(char::from(byte));
        } else {
            let _ = write!(result, "%{byte:02X}");
        }
    }
    result
}

fn uri(kind: &str, id: &str, sub: Option<&str>, page: Option<&str>, title: &str) -> String {
    let mut fields = Vec::new();
    if let Some(sub) = sub.filter(|sub|!sub.is_empty()) {fields.push(format!("sub={}",encode(sub)));}
    if let Some(page) = page {fields.push(format!("pageId={}",encode(page)));}
    if !title.trim().is_empty() {fields.push(format!("title={}",encode(&document::prefix(title.trim(),180))));}
    format!("aexus://{kind}/{}{}",id.to_ascii_uppercase(),
        if fields.is_empty(){String::new()}else{format!("?{}",fields.join("&"))})
}
