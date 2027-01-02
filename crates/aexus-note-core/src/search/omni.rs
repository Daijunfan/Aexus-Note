//! GlobalOmniSearchOverlay uses the catalog's order, not FTS ranking.
//! Filter before each category's cap. Resolve owner documents only for attachment hits.
//! When `query` is non-empty, performs full-text matching across Notes, Pages,
//! Pads/Code Diagrams, Maps/MindMaps, and Attachments while strictly excluding
//! locked notes from matching or leaking (aligned with `search.rs`).
use crate::{document, Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use unicode_segmentation::UnicodeSegmentation;

#[derive(Clone, Copy)]
enum Group {
    Note,
    Page,
    Pad,
    Map,
    Attachment,
}

struct Matcher<'a> {
    needle: &'a str,
    simple: bool,
    han_only: bool,
    buffer: String,
}

impl<'a> Matcher<'a> {
    fn new(needle: &'a str) -> Self {
        let simple = needle.chars().all(|ch| ch.is_ascii() || super::basic_han(ch));
        let han_only = !needle.is_empty() && needle.chars().all(super::basic_han);
        Self {
            needle,
            simple,
            han_only,
            buffer: String::new(),
        }
    }

    fn contains(&mut self, text: &str) -> bool {
        if self.needle.is_empty() {
            return true;
        }
        if text.is_empty() {
            return false;
        }
        if !self.simple || !super::simple_text(text) {
            return super::fold(text).contains(self.needle);
        }
        if self.han_only {
            return text.contains(self.needle);
        }
        self.buffer.clear();
        self.buffer.push_str(text);
        self.buffer.make_ascii_lowercase();
        self.buffer.contains(self.needle)
    }

    /// Build a concise plain-text excerpt centered around the first match.
    fn excerpt(&self, text: &str) -> String {
        let collapsed = text.split_whitespace().collect::<Vec<_>>().join(" ");
        if collapsed.is_empty() {
            return String::new();
        }
        if self.needle.is_empty() {
            return document::prefix(&collapsed, 120);
        }
        let graphemes: Vec<_> = collapsed.grapheme_indices(true).collect();
        let mut folded = String::new();
        let mut ranges = Vec::with_capacity(graphemes.len());
        for (idx, (start, g)) in graphemes.iter().enumerate() {
            let begin = folded.len();
            folded.push_str(&super::fold(g));
            let end = graphemes.get(idx + 1).map(|(s, _)| *s).unwrap_or(collapsed.len());
            ranges.push((begin, folded.len(), *start, end));
        }
        let Some(hit_start) = folded.find(self.needle) else {
            return document::prefix(&collapsed, 120);
        };
        let focus_idx = ranges.partition_point(|r| r.1 <= hit_start);
        let start_idx = focus_idx.saturating_sub(28);
        let end_idx = (focus_idx + 92).min(graphemes.len());
        let byte_start = graphemes.get(start_idx).map(|(s, _)| *s).unwrap_or(0);
        let byte_end = graphemes.get(end_idx).map(|(s, _)| *s).unwrap_or(collapsed.len());
        let mut out = String::new();
        if byte_start > 0 {
            out.push('…');
        }
        out.push_str(&collapsed[byte_start..byte_end]);
        if byte_end < collapsed.len() {
            out.push('…');
        }
        out
    }
}

struct PrivateNotes {
    ids: Vec<String>,
    upper: HashSet<String>,
}

impl PrivateNotes {
    fn load(conn: &Connection) -> Result<Self> {
        let mut stmt = conn.prepare_cached("SELECT id FROM notes WHERE is_locked=1 OR is_deleted=1")?;
        let ids: Vec<String> = stmt
            .query_map([], |row| row.get::<_, String>(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let upper = ids.iter().map(|id| id.to_ascii_uppercase()).collect();
        Ok(Self { ids, upper })
    }

    fn is_private(&self, note_id: Option<&str>) -> bool {
        note_id.is_some_and(|id| self.upper.contains(&id.to_ascii_uppercase()))
    }
}

impl Group {
    fn kind(self) -> &'static str {
        match self {
            Self::Note => "note",
            Self::Page => "page",
            Self::Pad => "canvas",
            Self::Map => "topology",
            Self::Attachment => "attachment",
        }
    }

    fn limit(self) -> usize {
        match self {
            Self::Note => 12,
            Self::Page => 8,
            Self::Pad | Self::Map => 6,
            Self::Attachment => 16,
        }
    }

    fn append(
        self,
        conn: &Connection,
        matcher: &mut Matcher<'_>,
        folder: Option<&str>,
        private_notes: Option<&PrivateNotes>,
        results: &mut Vec<Value>,
    ) -> Result<()> {
        match self {
            Self::Note => append_notes(conn, matcher, folder, results),
            Self::Page => append_pages(conn, matcher, folder, results),
            Self::Pad => append_pads(conn, matcher, folder, private_notes, results),
            Self::Map => append_maps(conn, matcher, folder, private_notes, results),
            Self::Attachment => append_attachments(conn, matcher, folder, results),
        }
    }
}

fn append_notes(
    conn: &Connection,
    matcher: &mut Matcher<'_>,
    folder: Option<&str>,
    results: &mut Vec<Value>,
) -> Result<()> {
    let end = results.len() + Group::Note.limit();
    if matcher.needle.is_empty() {
        let mut stmt = conn.prepare_cached(
            "SELECT id,title,CASE WHEN is_locked=0 THEN snippet ELSE '' END,is_locked
             FROM notes WHERE is_deleted=0 AND (?1 IS NULL OR folder_id=?1)
             ORDER BY is_pinned DESC,updated_at DESC,id",
        )?;
        let mut rows = stmt.query([folder])?;
        while let Some(row) = rows.next()? {
            let id: String = row.get(0)?;
            let title = super::row_text(row, 1)?;
            let snippet = super::row_text(row, 2)?;
            let is_locked: bool = row.get(3)?;
            results.push(json!({
                "kind": Group::Note.kind(),
                "id": id,
                "title": title,
                "snippet": snippet,
                "isLocked": is_locked,
            }));
            if results.len() == end {
                break;
            }
        }
        return Ok(());
    }

    // Strictly exclude locked notes when searching (aligned with `search.rs`),
    // preventing plaintext title/snippet/tag matching or leakage.
    let mut stmt = conn.prepare_cached(
        "SELECT id,title,snippet,plain_text,tags_json
         FROM notes WHERE is_deleted=0 AND is_locked=0 AND (?1 IS NULL OR folder_id=?1)
         ORDER BY is_pinned DESC,updated_at DESC,id",
    )?;
    let mut rows = stmt.query([folder])?;
    while let Some(row) = rows.next()? {
        let title = super::row_text(row, 1)?;
        let snippet = super::row_text(row, 2)?;
        let title_hit = matcher.contains(title);
        let snippet_hit = !title_hit && snippet != title && matcher.contains(snippet);
        let mut display_snippet: Option<String> = None;

        if !title_hit && !snippet_hit {
            let plain_text = super::row_text(row, 3)?;
            if plain_text != title && plain_text != snippet && matcher.contains(plain_text) {
                display_snippet = Some(matcher.excerpt(plain_text));
            } else {
                let raw_tags = super::row_text(row, 4)?;
                let matched_tag = if raw_tags != "[]" && !raw_tags.is_empty() {
                    serde_json::from_str::<Value>(raw_tags)
                        .ok()
                        .and_then(|val| {
                            val.as_array()
                                .into_iter()
                                .flatten()
                                .filter_map(Value::as_str)
                                .find(|tag| matcher.contains(tag))
                                .map(str::to_owned)
                        })
                } else {
                    None
                };
                if let Some(tag) = matched_tag {
                    display_snippet = Some(if snippet.is_empty() {
                        format!("#{tag}")
                    } else {
                        snippet.to_owned()
                    });
                } else {
                    continue;
                }
            }
        }

        let id: String = row.get(0)?;
        let out_snippet = display_snippet.unwrap_or_else(|| snippet.to_owned());
        results.push(json!({
            "kind": Group::Note.kind(),
            "id": id,
            "title": title,
            "snippet": out_snippet,
            "isLocked": false,
        }));
        if results.len() == end {
            break;
        }
    }
    Ok(())
}

fn append_pages(
    conn: &Connection,
    matcher: &mut Matcher<'_>,
    folder: Option<&str>,
    results: &mut Vec<Value>,
) -> Result<()> {
    let end = results.len() + Group::Page.limit();
    let visibility_sql = format!(
        "WHERE p.is_deleted=0 AND {} AND (?1 IS NULL OR p.folder_id=?1)
         AND (p.linked_note_id IS NULL OR EXISTS (
             SELECT 1 FROM notes n WHERE upper(n.id)=upper(p.linked_note_id) AND n.is_locked=0 AND n.is_deleted=0))
         AND (p.parent_note_id IS NULL OR EXISTS (
             SELECT 1 FROM notes n WHERE upper(n.id)=upper(p.parent_note_id) AND n.is_locked=0 AND n.is_deleted=0))",
        crate::catalog::VISIBLE_PAGE
    );
    if matcher.needle.is_empty() {
        let sql = format!(
            "SELECT p.id,p.title,p.icon FROM block_pages p {visibility_sql}
             ORDER BY p.sort_order,p.created_at,p.id"
        );
        let mut stmt = conn.prepare_cached(&sql)?;
        let mut rows = stmt.query([folder])?;
        while let Some(row) = rows.next()? {
            results.push(json!({
                "kind": Group::Page.kind(),
                "id": row.get::<_, String>(0)?,
                "title": super::row_text(row, 1)?,
                "snippet": "",
                "icon": row.get::<_, String>(2)?,
            }));
            if results.len() == end {
                break;
            }
        }
        return Ok(());
    }

    let sql = format!(
        "SELECT p.id,p.title,p.icon,p.blocks_json,p.properties_json FROM block_pages p {visibility_sql}
         ORDER BY p.sort_order,p.created_at,p.id"
    );
    let mut stmt = conn.prepare_cached(&sql)?;
    let mut rows = stmt.query([folder])?;
    while let Some(row) = rows.next()? {
        let title = super::row_text(row, 1)?;
        let mut snippet = String::new();
        if !matcher.contains(title) {
            let blocks_raw = super::row_text(row, 3)?;
            let mut body_matched = false;
            if let Ok(blocks) = serde_json::from_str::<Vec<Value>>(blocks_raw) {
                let text = crate::pages::blocks::plain_text(&blocks);
                if matcher.contains(&text) {
                    snippet = matcher.excerpt(&text);
                    body_matched = true;
                }
            }
            if !body_matched {
                let props_raw = super::row_text(row, 4)?;
                if let Ok(props) = serde_json::from_str::<Value>(props_raw) {
                    if let Some(desc) = props["_description"].as_str() {
                        if matcher.contains(desc) {
                            snippet = matcher.excerpt(desc);
                            body_matched = true;
                        }
                    }
                }
            }
            if !body_matched {
                continue;
            }
        }
        results.push(json!({
            "kind": Group::Page.kind(),
            "id": row.get::<_, String>(0)?,
            "title": title,
            "snippet": snippet,
            "icon": row.get::<_, String>(2)?,
        }));
        if results.len() == end {
            break;
        }
    }
    Ok(())
}

fn search_detached_notes(
    conn: &Connection,
    table: &str,
    owner_col: &str,
    owner_id: &str,
    matcher: &mut Matcher<'_>,
) -> Result<(Option<String>, HashSet<String>)> {
    let sql = format!("SELECT id,title,document_json FROM {table} WHERE {owner_col}=?1 ORDER BY id");
    let mut stmt = conn.prepare_cached(&sql)?;
    let mut rows = stmt.query([owner_id])?;
    let mut matched_excerpt = None;
    let mut ids = HashSet::new();
    while let Some(row) = rows.next()? {
        let id: String = row.get(0)?;
        ids.insert(id.to_ascii_uppercase());
        if matched_excerpt.is_some() {
            continue;
        }
        let title = super::row_text(row, 1)?;
        if matcher.contains(title) {
            matched_excerpt = Some(matcher.excerpt(title));
            continue;
        }
        let raw = super::row_text(row, 2)?;
        if let Ok(doc) = serde_json::from_str::<Value>(raw) {
            if let Ok(metrics) = document::analyze(&doc) {
                if let Some(plain) = metrics["plainText"].as_str() {
                    if matcher.contains(plain) {
                        matched_excerpt = Some(matcher.excerpt(plain));
                    }
                }
            }
        }
    }
    Ok((matched_excerpt, ids))
}

fn match_value_fields(
    value: &Value,
    fields: &[&str],
    matcher: &mut Matcher<'_>,
) -> Option<String> {
    for field in fields {
        if let Some(text) = value.get(*field).and_then(Value::as_str) {
            if !text.trim().is_empty() && matcher.contains(text) {
                return Some(matcher.excerpt(text));
            }
        }
    }
    None
}

fn match_string_arrays(
    value: &Value,
    fields: &[&str],
    matcher: &mut Matcher<'_>,
) -> Option<String> {
    for field in fields {
        if let Some(arr) = value.get(*field).and_then(Value::as_array) {
            for item in arr.iter().filter_map(Value::as_str) {
                if !item.trim().is_empty() && matcher.contains(item) {
                    return Some(matcher.excerpt(item));
                }
            }
        }
    }
    None
}

fn match_drawio_pad_content(
    conn: &Connection,
    diagram_id: &str,
    xml: &str,
    private_notes: &PrivateNotes,
    matcher: &mut Matcher<'_>,
) -> Result<Option<String>> {
    let (detached_hit, detached_ids) =
        search_detached_notes(conn, "drawio_detached_notes", "diagram_id", diagram_id, matcher)?;
    if detached_hit.is_some() {
        return Ok(detached_hit);
    }
    if xml.trim().is_empty() {
        return Ok(None);
    }
    let redacted_xml = if private_notes.ids.is_empty() {
        xml.to_owned()
    } else {
        match aexus_note_canvas::execute(
            "canvas.xml.redact",
            json!({"xml": xml, "noteIds": private_notes.ids, "removeBindings": false}),
        ) {
            Ok(val) => val["xml"].as_str().unwrap_or(xml).to_owned(),
            Err(_) => return Ok(None),
        }
    };
    let Ok(decoded) = aexus_note_canvas::execute(
        "canvas.xml.decode",
        json!({"xml": redacted_xml, "noteBindings": []}),
    ) else {
        return Ok(None);
    };

    let mut visible = HashSet::new();
    let mut stack: Vec<&Value> = decoded["nodes"].as_array().into_iter().flatten().collect();
    while let Some(node) = stack.pop() {
        let linked = node["linkedNoteId"].as_str().or_else(|| {
            matches!(node["noteBinding"]["kind"].as_str(), Some("linkedNote" | "note"))
                .then(|| node["noteBinding"]["noteId"].as_str())
                .flatten()
        });
        if node["isRedacted"].as_bool() == Some(true)
            || (private_notes.is_private(linked)
                && !linked.is_some_and(|id| detached_ids.contains(&id.to_ascii_uppercase())))
        {
            continue;
        }
        if let Some(id) = node["id"].as_str() {
            visible.insert(id.to_owned());
        }
        if let Some(excerpt) = match_value_fields(
            node,
            &[
                "title",
                "label",
                "subtitle",
                "description",
                "noteText",
                "quoteText",
                "calloutText",
                "equationLatex",
                "text",
            ],
            matcher,
        )
        .or_else(|| match_string_arrays(node, &["tags", "labels"], matcher))
        {
            return Ok(Some(excerpt));
        }
        stack.extend(node["children"].as_array().into_iter().flatten());
    }

    for group in decoded["groups"].as_array().into_iter().flatten() {
        if let Some(excerpt) = match_value_fields(group, &["label", "title"], matcher) {
            return Ok(Some(excerpt));
        }
    }
    for edge in decoded["edges"].as_array().into_iter().flatten() {
        let source = edge["sourceId"].as_str().or_else(|| edge["sourceNodeId"].as_str());
        let target = edge["targetId"].as_str().or_else(|| edge["targetNodeId"].as_str());
        if source.is_some_and(|id| !visible.contains(id))
            || target.is_some_and(|id| !visible.contains(id))
        {
            continue;
        }
        if let Some(excerpt) = match_value_fields(edge, &["label", "title"], matcher) {
            return Ok(Some(excerpt));
        }
    }
    for page in decoded["pages"].as_array().into_iter().flatten() {
        if let Some(excerpt) = match_value_fields(page, &["name"], matcher) {
            return Ok(Some(excerpt));
        }
    }
    Ok(None)
}

fn append_pads(
    conn: &Connection,
    matcher: &mut Matcher<'_>,
    folder: Option<&str>,
    private_notes: Option<&PrivateNotes>,
    results: &mut Vec<Value>,
) -> Result<()> {
    let end = results.len() + Group::Pad.limit();
    if matcher.needle.is_empty() {
        let mut stmt = conn.prepare_cached(
            "SELECT id,title,coalesce(pad_kind,'drawio'),diagram_type
             FROM drawio_diagrams WHERE (?1 IS NULL OR pad_folder_id=?1)
             ORDER BY is_pinned DESC,sort_order,updated_at DESC",
        )?;
        let mut rows = stmt.query([folder])?;
        while let Some(row) = rows.next()? {
            results.push(json!({
                "kind": Group::Pad.kind(),
                "id": row.get::<_, String>(0)?,
                "title": super::row_text(row, 1)?,
                "snippet": "",
                "padKind": row.get::<_, String>(2)?,
                "diagramType": row.get::<_, Option<String>>(3)?,
            }));
            if results.len() == end {
                break;
            }
        }
        return Ok(());
    }

    let fallback_private;
    let private_notes = match private_notes {
        Some(p) => p,
        None => {
            fallback_private = PrivateNotes::load(conn)?;
            &fallback_private
        }
    };
    let mut stmt = conn.prepare_cached(
        "SELECT id,title,coalesce(pad_kind,'drawio'),diagram_type,coalesce(code_source,''),coalesce(xml_content,'')
         FROM drawio_diagrams WHERE (?1 IS NULL OR pad_folder_id=?1)
         ORDER BY is_pinned DESC,sort_order,updated_at DESC",
    )?;
    let mut rows = stmt.query([folder])?;
    while let Some(row) = rows.next()? {
        let id: String = row.get(0)?;
        let title = super::row_text(row, 1)?;
        let pad_kind: String = row.get(2)?;
        let diagram_type: Option<String> = row.get(3)?;
        let mut snippet = String::new();
        if !matcher.contains(title) {
            if pad_kind == "code" {
                let code_source = super::row_text(row, 4)?;
                if diagram_type.as_deref().is_some_and(|dt| matcher.contains(dt)) {
                    snippet = diagram_type.clone().unwrap_or_default();
                } else if matcher.contains(code_source) {
                    snippet = matcher.excerpt(code_source);
                } else {
                    continue;
                }
            } else {
                let xml = super::row_text(row, 5)?;
                match match_drawio_pad_content(conn, &id, xml, private_notes, matcher)? {
                    Some(excerpt) => snippet = excerpt,
                    None => continue,
                }
            }
        }
        results.push(json!({
            "kind": Group::Pad.kind(),
            "id": id,
            "title": title,
            "snippet": snippet,
            "padKind": pad_kind,
            "diagramType": diagram_type,
        }));
        if results.len() == end {
            break;
        }
    }
    Ok(())
}

fn match_mindmap_topic(
    topic: &Value,
    private_notes: &PrivateNotes,
    detached_ids: &HashSet<String>,
    matcher: &mut Matcher<'_>,
) -> Option<String> {
    let linked = topic
        .get("extras")
        .and_then(|e| e.get("noteBinding"))
        .filter(|b| matches!(b["kind"].as_str(), Some("linkedNote" | "note")))
        .and_then(|b| b["noteId"].as_str());
    let hidden = topic["isRedacted"].as_bool() == Some(true)
        || (private_notes.is_private(linked)
            && !linked.is_some_and(|id| detached_ids.contains(&id.to_ascii_uppercase())));
    if !hidden {
        if let Some(excerpt) = match_value_fields(
            topic,
            &[
                "title",
                "notes",
                "noteText",
                "callout",
                "calloutText",
                "label",
                "subtitle",
                "description",
                "equationLatex",
            ],
            matcher,
        )
        .or_else(|| match_string_arrays(topic, &["labels", "tags"], matcher))
        {
            return Some(excerpt);
        }
    }
    for child in topic["children"].as_array().into_iter().flatten() {
        if let Some(excerpt) = match_mindmap_topic(child, private_notes, detached_ids, matcher) {
            return Some(excerpt);
        }
    }
    None
}

fn match_map_content(
    conn: &Connection,
    map_id: &str,
    nodes_raw: &str,
    edges_raw: &str,
    mindmap_raw: &str,
    private_notes: &PrivateNotes,
    matcher: &mut Matcher<'_>,
) -> Result<Option<String>> {
    let (detached_hit, detached_ids) =
        search_detached_notes(conn, "topology_detached_notes", "map_id", map_id, matcher)?;
    if detached_hit.is_some() {
        return Ok(detached_hit);
    }

    if let Ok(nodes) = serde_json::from_str::<Value>(nodes_raw) {
        let mut visible = HashSet::new();
        for node in nodes.as_array().into_iter().flatten() {
            let linked = node["linkedNoteId"].as_str().or_else(|| {
                matches!(node["noteBinding"]["kind"].as_str(), Some("linkedNote" | "note"))
                    .then(|| node["noteBinding"]["noteId"].as_str())
                    .flatten()
            });
            if node["isRedacted"].as_bool() == Some(true)
                || (private_notes.is_private(linked)
                    && !linked.is_some_and(|id| detached_ids.contains(&id.to_ascii_uppercase())))
            {
                continue;
            }
            if let Some(id) = node["id"].as_str() {
                visible.insert(id.to_owned());
            }
            if let Some(excerpt) = match_value_fields(
                node,
                &[
                    "title",
                    "label",
                    "subtitle",
                    "description",
                    "noteText",
                    "quoteText",
                    "calloutText",
                    "equationLatex",
                    "text",
                ],
                matcher,
            )
            .or_else(|| match_string_arrays(node, &["tags", "labels"], matcher))
            {
                return Ok(Some(excerpt));
            }
        }
        if let Ok(edges) = serde_json::from_str::<Value>(edges_raw) {
            for edge in edges.as_array().into_iter().flatten() {
                let source = edge["sourceId"].as_str().or_else(|| edge["sourceNodeId"].as_str());
                let target = edge["targetId"].as_str().or_else(|| edge["targetNodeId"].as_str());
                if source.is_some_and(|id| !visible.contains(id))
                    || target.is_some_and(|id| !visible.contains(id))
                {
                    continue;
                }
                if let Some(excerpt) = match_value_fields(edge, &["label", "title"], matcher) {
                    return Ok(Some(excerpt));
                }
            }
        }
    }

    if !mindmap_raw.trim().is_empty() {
        if let Ok(sheet) = serde_json::from_str::<Value>(mindmap_raw) {
            if let Some(root) = sheet.get("root") {
                if let Some(excerpt) =
                    match_mindmap_topic(root, private_notes, &detached_ids, matcher)
                {
                    return Ok(Some(excerpt));
                }
            }
            for item in sheet["floating"].as_array().into_iter().flatten() {
                if let Some(excerpt) =
                    match_mindmap_topic(item, private_notes, &detached_ids, matcher)
                {
                    return Ok(Some(excerpt));
                }
            }
        }
    }

    Ok(None)
}

fn append_maps(
    conn: &Connection,
    matcher: &mut Matcher<'_>,
    folder: Option<&str>,
    private_notes: Option<&PrivateNotes>,
    results: &mut Vec<Value>,
) -> Result<()> {
    let end = results.len() + Group::Map.limit();
    if matcher.needle.is_empty() {
        let mut stmt = conn.prepare_cached(
            "SELECT id,title,json_array_length(nodes_json),json_array_length(edges_json),
                    coalesce(map_kind,'topology'),coalesce(mindmap_json,'')
             FROM topology_maps WHERE (?1 IS NULL OR folder_id=?1)
             ORDER BY sort_order,updated_at DESC",
        )?;
        let mut rows = stmt.query([folder])?;
        while let Some(row) = rows.next()? {
            let map_kind: String = row.get(4)?;
            let (node_count, edge_count) = if map_kind == "mindmap" {
                count_mindmap_stats(super::row_text(row, 5)?)
            } else {
                (row.get::<_, i64>(2)?, row.get::<_, i64>(3)?)
            };
            results.push(json!({
                "kind": Group::Map.kind(),
                "id": row.get::<_, String>(0)?,
                "title": super::row_text(row, 1)?,
                "snippet": "",
                "mapKind": map_kind,
                "nodeCount": node_count,
                "edgeCount": edge_count,
            }));
            if results.len() == end {
                break;
            }
        }
        return Ok(());
    }

    let fallback_private;
    let private_notes = match private_notes {
        Some(p) => p,
        None => {
            fallback_private = PrivateNotes::load(conn)?;
            &fallback_private
        }
    };
    let mut stmt = conn.prepare_cached(
        "SELECT id,title,json_array_length(nodes_json),json_array_length(edges_json),
                coalesce(map_kind,'topology'),coalesce(mindmap_json,''),nodes_json,edges_json
         FROM topology_maps WHERE (?1 IS NULL OR folder_id=?1)
         ORDER BY sort_order,updated_at DESC",
    )?;
    let mut rows = stmt.query([folder])?;
    while let Some(row) = rows.next()? {
        let id: String = row.get(0)?;
        let title = super::row_text(row, 1)?;
        let map_kind: String = row.get(4)?;
        let mindmap_raw = super::row_text(row, 5)?;
        let mut snippet = String::new();
        if !matcher.contains(title) {
            let nodes_raw = super::row_text(row, 6)?;
            let edges_raw = super::row_text(row, 7)?;
            match match_map_content(
                conn,
                &id,
                nodes_raw,
                edges_raw,
                mindmap_raw,
                private_notes,
                matcher,
            )? {
                Some(excerpt) => snippet = excerpt,
                None => continue,
            }
        }
        let (node_count, edge_count) = if map_kind == "mindmap" {
            count_mindmap_stats(mindmap_raw)
        } else {
            (row.get::<_, i64>(2)?, row.get::<_, i64>(3)?)
        };
        results.push(json!({
            "kind": Group::Map.kind(),
            "id": id,
            "title": title,
            "snippet": snippet,
            "mapKind": map_kind,
            "nodeCount": node_count,
            "edgeCount": edge_count,
        }));
        if results.len() == end {
            break;
        }
    }
    Ok(())
}

fn append_attachments(
    conn: &Connection,
    matcher: &mut Matcher<'_>,
    folder: Option<&str>,
    results: &mut Vec<Value>,
) -> Result<()> {
    let end = results.len() + Group::Attachment.limit();
    let mut stmt = conn.prepare_cached(
        "SELECT a.id,a.filename,coalesce(a.ocr_text,''),a.note_id,a.kind
         FROM attachments a CROSS JOIN notes n ON n.id=a.note_id
         WHERE n.is_locked=0 AND n.is_deleted=0 AND (?1 IS NULL OR n.folder_id=?1)
         ORDER BY a.created_at DESC,a.id",
    )?;
    let mut rows = stmt.query([folder])?;
    let mut owners = HashMap::new();
    while let Some(row) = rows.next()? {
        let title = super::row_text(row, 1)?;
        let snippet = super::row_text(row, 2)?;
        if !matcher.needle.is_empty()
            && !matcher.contains(title)
            && (snippet == title || !matcher.contains(snippet))
        {
            continue;
        }
        let id: String = row.get(0)?;
        let note_id: String = row.get(3)?;
        let segment_id = super::resolve_attachment_segment(conn, &mut owners, &note_id, &id)?;
        results.push(json!({
            "kind": Group::Attachment.kind(),
            "id": id,
            "title": title,
            "snippet": snippet,
            "noteId": note_id,
            "segmentId": segment_id,
            "attachmentKind": row.get::<_, String>(4)?,
        }));
        if results.len() == end {
            break;
        }
    }
    Ok(())
}

fn count_mindmap_topics_and_bound(node: &Value) -> (i64, i64) {
    let mut topics = 1;
    let bound_kind = node
        .get("extras")
        .and_then(|e| e.get("noteBinding"))
        .and_then(|b| b.get("kind"))
        .and_then(Value::as_str);
    let mut bound =
        i64::from(matches!(bound_kind, Some("linkedNote" | "note" | "detachedMapNote")));
    if let Some(children) = node.get("children").and_then(Value::as_array) {
        for child in children {
            let (t, b) = count_mindmap_topics_and_bound(child);
            topics += t;
            bound += b;
        }
    }
    (topics, bound)
}

fn count_mindmap_stats(raw: &str) -> (i64, i64) {
    let Ok(parsed) = serde_json::from_str::<Value>(raw) else {
        return (0, 0);
    };
    let (mut topics, mut bound) = parsed
        .get("root")
        .map(count_mindmap_topics_and_bound)
        .unwrap_or((0, 0));
    if let Some(floating) = parsed.get("floating").and_then(Value::as_array) {
        for node in floating {
            let (t, b) = count_mindmap_topics_and_bound(node);
            topics += t;
            bound += b;
        }
    }
    (topics, bound)
}

pub(crate) fn execute(conn: &Connection, payload: &Value) -> Result<Value> {
    use Group::{Attachment, Map, Note, Pad, Page};
    let text = |key: &str| {
        payload
            .get(key)
            .map(|value| {
                value
                    .as_str()
                    .ok_or_else(|| Error::Message(format!("{key} must be a string")))
            })
            .transpose()
    };
    let query = text("query")?.unwrap_or("").trim();
    let needle = super::fold(query);
    let category = text("category")?.unwrap_or("all");
    let folder = text("folderId")?;
    let explicit_pad_folder = text("padFolderId")?;
    let explicit_map_folder = text("mapFolderId")?;
    let groups: &[Group] = match category {
        "all" => &[Note, Page, Pad, Map, Attachment],
        "notes" => &[Note, Page],
        "workspace" => &[Page],
        "canvas" => &[Pad, Map],
        "pad" => &[Pad],
        "map" => &[Map],
        "attachments" => &[Attachment],
        _ => return Err(Error::Message("Unknown Omni search category".into())),
    };
    let (in_note_folders, in_pad_folders, in_map_folders) = if let Some(fid) = folder {
        let in_notes: bool = conn
            .prepare_cached("SELECT EXISTS(SELECT 1 FROM folders WHERE id=?1)")?
            .query_row([fid], |r| r.get(0))?;
        let in_pads: bool = conn
            .prepare_cached("SELECT EXISTS(SELECT 1 FROM drawio_folders WHERE id=?1)")?
            .query_row([fid], |r| r.get(0))?;
        let in_maps: bool = conn
            .prepare_cached("SELECT EXISTS(SELECT 1 FROM topology_folders WHERE id=?1)")?
            .query_row([fid], |r| r.get(0))?;
        (in_notes, in_pads, in_maps)
    } else {
        (false, false, false)
    };
    let note_folder = if matches!(category, "notes" | "workspace" | "attachments")
        || in_note_folders
        || (!in_pad_folders && !in_map_folders)
    {
        folder
    } else {
        None
    };
    let pad_folder = explicit_pad_folder.or_else(|| {
        if in_pad_folders || matches!(category, "pad" | "canvas") {
            folder
        } else {
            None
        }
    });
    let map_folder = explicit_map_folder.or_else(|| {
        if in_map_folders || matches!(category, "map" | "canvas") {
            folder
        } else {
            None
        }
    });
    let mut matcher = Matcher::new(&needle);
    let needs_private = !needle.is_empty()
        && groups
            .iter()
            .any(|g| matches!(g, Group::Pad | Group::Map));
    let private_notes = if needs_private {
        Some(PrivateNotes::load(conn)?)
    } else {
        None
    };
    let mut results = Vec::new();
    for group in groups {
        let scoped_folder = match group {
            Note | Page | Attachment => note_folder,
            Pad => pad_folder,
            Map => map_folder,
        };
        group.append(
            conn,
            &mut matcher,
            scoped_folder,
            private_notes.as_ref(),
            &mut results,
        )?;
    }
    Ok(json!({"query": query, "total": results.len(), "results": results}))
}
