//! GlobalOmniSearchOverlay uses the catalog's order, not FTS ranking.
//! Filter before each category's cap. Resolve owner documents only for attachment hits.
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};

#[derive(Clone, Copy)]
enum Group { Note, Page, Pad, Map, Attachment }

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

    fn statement(self) -> String {
        match self {
            Self::Note => "SELECT id,title,CASE WHEN is_locked=0 THEN snippet ELSE '' END,is_locked
                FROM notes WHERE is_deleted=0 AND (?1 IS NULL OR folder_id=?1)
                ORDER BY is_pinned DESC,updated_at DESC,id".into(),
            Self::Page => format!("SELECT p.id,p.title,'',p.icon FROM block_pages p
                WHERE p.is_deleted=0 AND {} AND (?1 IS NULL OR p.folder_id=?1)
                AND (p.linked_note_id IS NULL OR EXISTS (
                    SELECT 1 FROM notes n WHERE n.id=p.linked_note_id AND n.is_locked=0 AND n.is_deleted=0))
                ORDER BY p.sort_order,p.created_at,p.id", crate::catalog::VISIBLE_PAGE),
            Self::Pad => "SELECT id,title,'' FROM drawio_diagrams
                WHERE (?1 IS NULL OR folder_id=?1) ORDER BY is_pinned DESC,sort_order,updated_at DESC".into(),
            Self::Map => "SELECT id,title,'',json_array_length(nodes_json),json_array_length(edges_json),coalesce(map_kind,'topology')
                FROM topology_maps WHERE (?1 IS NULL OR folder_id=?1) ORDER BY sort_order,updated_at DESC".into(),
            Self::Attachment => "SELECT a.id,a.filename,coalesce(a.ocr_text,''),a.note_id,a.kind
                FROM attachments a CROSS JOIN notes n ON n.id=a.note_id
                WHERE n.is_locked=0 AND n.is_deleted=0 AND (?1 IS NULL OR n.folder_id=?1)
                ORDER BY a.created_at DESC,a.id".into(),
        }
    }

    fn append(self, conn: &Connection, needle: &str, folder: Option<&str>, results: &mut Vec<Value>) -> Result<()> {
        let mut statement = conn.prepare_cached(&self.statement())?;
        let mut rows = statement.query([folder])?;
        let end = results.len() + self.limit();
        let mut owners = std::collections::HashMap::new();
        // Work on SQLite's borrowed text until a result is actually displayed.
        // Restrict the fast path to needles whose case and normalisation are
        // unaffected by non-ASCII letters in the simple text ranges.
        let simple = needle.chars().all(|ch| ch.is_ascii() || super::basic_han(ch));
        let han_only = needle.chars().all(super::basic_han);
        let mut buffer = String::new();
        let mut matches = |text: &str| {
            if !simple || !super::simple_text(text) {
                return super::fold(text).contains(needle);
            }
            if han_only { return text.contains(needle); }
            buffer.clear();
            buffer.push_str(text);
            buffer.make_ascii_lowercase();
            buffer.contains(needle)
        };
        while let Some(row) = rows.next()? {
            let title = super::row_text(row,1)?;
            let snippet = super::row_text(row,2)?;
            if !needle.is_empty() && !matches(title) && (snippet == title || !matches(snippet)) {
                continue;
            }
            let id: String = row.get(0)?;
            let mut item = json!({"kind": self.kind(), "id": id,
                                  "title": title, "snippet": snippet});
            match self {
                Self::Note => item["isLocked"] = json!(row.get::<_, bool>(3)?),
                Self::Page => item["icon"] = json!(row.get::<_, String>(3)?),
                Self::Pad => {}
                Self::Map => {
                    let map_kind: String = row.get(5)?;
                    item["mapKind"] = json!(map_kind);
                    if map_kind == "mindmap" {
                        let mind_raw: String = conn
                            .prepare_cached("SELECT coalesce(mindmap_json,'') FROM topology_maps WHERE id=?1")?
                            .query_row([&id], |r| r.get(0))
                            .unwrap_or_default();
                        let (topics, links) = count_mindmap_stats(&mind_raw);
                        item["nodeCount"] = json!(topics);
                        item["edgeCount"] = json!(links);
                    } else {
                        item["nodeCount"] = json!(row.get::<_, i64>(3)?);
                        item["edgeCount"] = json!(row.get::<_, i64>(4)?);
                    }
                }
                Self::Attachment => {
                    let note_id: String = row.get(3)?;
                    let segment_id = super::resolve_attachment_segment(
                        conn, &mut owners, &note_id, &id,
                    )?;
                    item["noteId"] = json!(note_id);
                    item["segmentId"] = json!(segment_id);
                    item["attachmentKind"] = json!(row.get::<_, String>(4)?);
                }
            }
            results.push(item);
            if results.len() == end { break; }
        }
        Ok(())
    }
}

fn count_mindmap_topics_and_bound(node: &Value) -> (i64, i64) {
    let mut topics = 1;
    let bound_kind = node
        .get("extras")
        .and_then(|e| e.get("noteBinding"))
        .and_then(|b| b.get("kind"))
        .and_then(Value::as_str);
    let mut bound = i64::from(matches!(bound_kind, Some("linkedNote" | "note" | "detachedMapNote")));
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
    let Ok(parsed) = serde_json::from_str::<Value>(raw) else { return (0, 0); };
    let (mut topics, mut bound) = parsed.get("root").map(count_mindmap_topics_and_bound).unwrap_or((0, 0));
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
    let text = |key: &str| payload.get(key).map(|value| value.as_str()
        .ok_or_else(|| Error::Message(format!("{key} must be a string")))).transpose();
    let query = text("query")?.unwrap_or("").trim();
    let needle = super::fold(query);
    let folder = text("folderId")?;
    let groups: &[Group] = match text("category")?.unwrap_or("all") {
        "all" => &[Note, Page, Pad, Map],
        "notes" => &[Note, Page],
        "workspace" => &[Page],
        "canvas" => &[Pad, Map],
        "pad" => &[Pad],
        "map" => &[Map],
        "attachments" => &[Attachment],
        _ => return Err(Error::Message("Unknown Omni search category".into())),
    };
    let mut results = Vec::new();
    for group in groups {
        group.append(conn, &needle, folder, &mut results)?;
    }
    Ok(json!({"query": query, "total":results.len(), "results":results}))
}
