//! Pad pairs and per-cell links share the Store's write transaction.
use crate::{crypto, notes, util, Error, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

pub(super) fn pair(conn: &Connection, p: &Value) -> Result<Value> {
    let id = util::required_str(p, "diagramId")?;
    let (code, previous, updated): (bool, Option<String>, f64) = conn.query_row(
        "SELECT coalesce(pad_kind,'drawio')='code',paired_note_id,updated_at FROM drawio_diagrams WHERE id=?1",
        [id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))
    ).optional()?.ok_or_else(|| util::not_found("Diagram",id))?;
    if code {
        return Err(Error::Message("CODE_DIAGRAM_CANNOT_PAIR".into()));
    }
    util::check_expected(p, "canvas", id, updated)?;
    let next = if p.get("noteId") == Some(&Value::Null) {
        None
    } else {
        let requested = util::required_str(p, "noteId")?;
        let note: String = conn
            .query_row(
                "SELECT id FROM notes WHERE upper(id)=upper(?1) AND is_deleted=0",
                [requested],
                |r| r.get(0),
            )
            .optional()?
            .ok_or_else(|| util::not_found("Note", requested))?;
        let conflict: Option<String> = conn
            .query_row(
                "SELECT title FROM drawio_diagrams WHERE id<>?1 AND paired_note_id IS NOT NULL
             AND upper(paired_note_id)=upper(?2) AND coalesce(pad_kind,'drawio')<>'code'",
                params![id, note],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(title) = conflict {
            return Err(Error::Message(format!("PAD_NOTE_PAIR_CONFLICT: {title}")));
        }
        Some(note)
    };
    let mut cleared = 0;
    if previous != next {
        if let Some(previous) = &previous {
            // Trash hides a pair without destroying it. Only a deliberate replacement
            // discards the hidden owner's cell links.
            let replacing_trashed = next.is_some()
                && conn.query_row("SELECT is_deleted FROM notes WHERE id=?1", [previous], |r| {
                    r.get::<_, bool>(0)
                })?;
            let active_count: i64 = conn.query_row(
                "SELECT count(*) FROM pad_element_bindings WHERE diagram_id=?1 AND deleted_at IS NULL",
                [id],
                |r| r.get(0),
            )?;
            if replacing_trashed || util::bool_or(p, "clearBindings", false) {
                conn.execute("DELETE FROM pad_element_bindings WHERE diagram_id=?1", [id])?;
                cleared = active_count as usize;
            } else {
                if active_count > 0 {
                    return Err(Error::Message(format!("PAD_PAIR_HAS_BINDINGS:{active_count}")));
                }
                // Discard stale soft-deleted bindings before changing the paired note owner.
                conn.execute(
                    "DELETE FROM pad_element_bindings WHERE diagram_id=?1 AND deleted_at IS NOT NULL",
                    [id],
                )?;
            }
        }
        conn.execute("UPDATE drawio_diagrams SET paired_note_id=?2,updated_at=?3,auto_bind_new_nodes=0,sync_edges_to_links=0 WHERE id=?1",
            params![id,next,util::next_timestamp(updated)?])?;
    }
    Ok(json!({"diagram":super::canvas::get(conn,id)?,"clearedBindingsCount":cleared}))
}

pub(super) fn by_note(conn: &Connection, p: &Value) -> Result<Value> {
    let note = util::required_str(p, "noteId")?;
    Ok(conn.query_row(
        "SELECT d.id,d.title,d.icon,d.accent_hex,d.node_count,
            (SELECT count(*) FROM drawio_diagrams c WHERE upper(c.parent_diagram_id)=upper(d.id)),
            n.id,CASE WHEN n.is_locked THEN 'Locked Note' ELSE n.title END
         FROM drawio_diagrams d JOIN notes n ON n.id=d.paired_note_id AND n.is_deleted=0
         WHERE d.paired_note_id IS NOT NULL AND upper(d.paired_note_id)=upper(?1) AND coalesce(d.pad_kind,'drawio')<>'code'",
        [note], |r| Ok(json!({"id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,
            "icon":r.get::<_,String>(2)?,"accentHex":r.get::<_,String>(3)?,
            "nodeCount":r.get::<_,i64>(4)?,"subDiagramCount":r.get::<_,i64>(5)?,
            "pairedNoteId":r.get::<_,String>(6)?,"pairedNoteTitle":r.get::<_,String>(7)?}))
    ).optional()?.unwrap_or(Value::Null))
}

/// Soft-delete recovery window (10 minutes) so `Cmd+Z` after 300ms autosave
/// automatically restores deleted cell bindings without data loss.
const SOFT_DELETE_RETENTION_SECONDS: f64 = 600.0;

pub(super) fn prune(conn: &Connection, diagram: &str, shapes: &Value) -> Result<()> {
    prune_at(conn, diagram, shapes, util::now())
}

pub(super) fn prune_at(conn: &Connection, diagram: &str, shapes: &Value, now: f64) -> Result<()> {
    let shapes_json = serde_json::to_string(shapes)?;
    // 1. Revive soft-deleted bindings whose (page_id, cell_id) reappeared (e.g. via Cmd+Z),
    //    only when they still belong to the diagram's currently paired note.
    conn.execute(
        "UPDATE pad_element_bindings
         SET deleted_at = NULL,
             updated_at = max(updated_at + 0.000001, ?3)
         WHERE diagram_id = ?1
           AND deleted_at IS NOT NULL
           AND (page_id, cell_id) IN (
               SELECT json_extract(value, '$.pageId'), json_extract(value, '$.cellId')
               FROM json_each(?2)
           )
           AND EXISTS (
               SELECT 1 FROM drawio_diagrams d
               WHERE d.id = pad_element_bindings.diagram_id
                 AND d.paired_note_id IS NOT NULL
                 AND upper(d.paired_note_id) = upper(pad_element_bindings.note_id)
           )",
        params![diagram, shapes_json, now],
    )?;
    // 2. Soft-delete active bindings whose cells disappeared from the saved XML.
    conn.execute(
        "UPDATE pad_element_bindings
         SET deleted_at = ?3
         WHERE diagram_id = ?1
           AND deleted_at IS NULL
           AND (page_id, cell_id) NOT IN (
               SELECT json_extract(value, '$.pageId'), json_extract(value, '$.cellId')
               FROM json_each(?2)
           )",
        params![diagram, shapes_json, now],
    )?;
    // 3. Physically purge stale soft-deleted bindings older than the 10-minute window.
    let cutoff = now - SOFT_DELETE_RETENTION_SECONDS;
    conn.execute(
        "DELETE FROM pad_element_bindings
         WHERE diagram_id = ?1
           AND deleted_at IS NOT NULL
           AND deleted_at < ?2",
        params![diagram, cutoff],
    )?;
    Ok(())
}

pub(super) fn cells(conn: &Connection, sessions: &mut crypto::SessionState, p: &Value) -> Result<Value> {
    let id = util::required_str(p, "diagramId")?;
    let raw: String = conn
        .query_row("SELECT xml_content FROM drawio_diagrams WHERE id=?1", [id], |r| {
            r.get(0)
        })
        .optional()?
        .ok_or_else(|| util::not_found("Diagram", id))?;
    let (safe, _) = super::privacy::protect_canvas(conn, &raw)?;
    let inspection = super::canvas_bindings::inspect(&safe)?;
    // Use the same session-aware projection for both ends of the link.
    let bindings = query_bindings(conn, sessions, &json!({"diagramId":id}), None)?;
    let by_cell: HashMap<_, _> = bindings
        .iter()
        .map(|b| ((b["pageId"].as_str(), b["cellId"].as_str()), b))
        .collect();
    let mut query = conn.prepare_cached(
        "SELECT json_extract(value,'$.pageId'),json_extract(value,'$.pageName'),
                json_extract(value,'$.cellId'),json_extract(value,'$.cellLabel'),
                coalesce(d.id,json_extract(value,'$.subDiagramId')),d.title,
                CASE WHEN d.id IS NOT NULL THEN coalesce(d.pad_kind,'drawio') END,d.diagram_type
         FROM json_each(?1) LEFT JOIN drawio_diagrams d
           ON d.id=json_extract(value,'$.subDiagramId') COLLATE NOCASE",
    )?;
    let rows = query.query_map([serde_json::to_string(&inspection["shapes"])?], |r| {
        let text = |i: usize| r.get::<_, Option<String>>(i);
        let page = text(0)?;
        let cell = text(2)?;
        let binding = by_cell.get(&(page.as_deref(),cell.as_deref())).copied().unwrap_or(&Value::Null);
        let mut item = json!({"pageId":page,"pageName":text(1)?,"cellId":cell,"label":text(3)?,
            "subDiagramId":text(4)?,"subDiagramTitle":text(5)?,"subDiagramKind":text(6)?,
            "subDiagramType":text(7)?,"boundElementId":binding["elementId"],"boundElementKind":binding["elementKind"],
            "boundElementLabel":binding["elementLabel"]});
        if item["subDiagramId"].is_null() {
            for key in ["subDiagramId","subDiagramTitle","subDiagramKind","subDiagramType"] {
                item[key] = binding[key].clone();
            }
        }
        Ok(item)
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(Value::Array(rows))
}

fn element_ids(doc: &Value) -> HashSet<(&'static str, &str)> {
    let mut ids = HashSet::new();
    for segment in doc["segments"].as_array().into_iter().flatten() {
        for p in segment["richText"]["paragraphs"].as_array().into_iter().flatten() {
            if let Some(id) = p["id"].as_str() {
                ids.insert(("text", id));
            }
        }
        if let Some(asset) = segment.get("attachment").or_else(|| segment.get("image")) {
            for id in [&asset["id"], &asset["attachmentId"], &asset["attachment"]["id"]] {
                if let Some(id) = id.as_str() {
                    ids.insert(("image", id));
                }
            }
        }
    }
    ids
}

pub(super) fn list(conn: &Connection, sessions: &mut crypto::SessionState, p: &Value) -> Result<Value> {
    Ok(Value::Array(query_bindings(conn, sessions, p, None)?))
}

fn query_bindings(
    conn: &Connection,
    sessions: &mut crypto::SessionState,
    p: &Value,
    id: Option<&str>,
) -> Result<Vec<Value>> {
    let mut query = conn.prepare_cached(
        "SELECT b.id,b.diagram_id,d.title,b.page_id,b.cell_id,b.cell_label,b.sub_diagram_id,
          s.title,CASE WHEN s.id IS NOT NULL THEN coalesce(s.pad_kind,'drawio') END,s.diagram_type,
          b.note_id,b.element_kind,b.element_id,
          b.element_label,b.updated_at,n.is_locked
         FROM pad_element_bindings b JOIN drawio_diagrams d ON d.id=b.diagram_id
         JOIN notes n ON n.id=b.note_id AND n.is_deleted=0 LEFT JOIN drawio_diagrams s ON s.id=b.sub_diagram_id
         WHERE b.deleted_at IS NULL
           AND (?1 IS NULL OR b.diagram_id=?1) AND (?2 IS NULL OR upper(b.note_id)=upper(?2))
           AND (?3 IS NULL OR b.element_id=?3) AND (?4 IS NULL OR b.id=?4)
         ORDER BY b.note_id,b.created_at,b.id"
    )?;
    let mut rows = query.query(params![
        util::optional_str(p, "diagramId"),
        util::optional_str(p, "noteId"),
        util::optional_str(p, "elementId"),
        id
    ])?;
    let mut result = Vec::new();
    // Keep the document blob out of the sort. Read and parse once per distinct owner.
    let mut pending = rows.next()?;
    while let Some(first) = pending {
        let note: String = first.get(10)?;
        let encrypted = first.get::<_, bool>(15)?;
        let owner = if encrypted {
            crypto::note_get(conn, sessions, &note)?
        } else {
            notes::load(conn, &note)?
        };
        let locked = encrypted && owner["isUnlocked"] != true;
        let ids = element_ids(&owner["document"]);
        let elements = notes::elements(conn, &owner)?;
        let mut labels = HashMap::new();
        for item in elements.as_array().into_iter().flatten() {
            for id in [item["elementId"].as_str(), item["attachmentId"].as_str()]
                .into_iter()
                .flatten()
            {
                labels.insert(
                    (item["elementKind"].as_str().unwrap_or_default(), id),
                    &item["label"],
                );
            }
        }
        while let Some(row) = pending {
            if row.get::<_, String>(10)? != note {
                break;
            }
            let text = |i: usize| row.get::<_, Option<String>>(i);
            let kind: String = row.get(11)?;
            let element: String = row.get(12)?;
            let key = (kind.as_str(), element.as_str());
            let cached: String = row.get(13)?;
            let label = if locked {
                json!("Locked Note")
            } else if encrypted || cached.is_empty() {
                labels.get(&key).copied().cloned().unwrap_or_else(|| json!(""))
            } else {
                Value::String(cached)
            };
            result.push(json!({"id":text(0)?,"diagramId":text(1)?,"diagramTitle":text(2)?,
                "pageId":text(3)?,"cellId":text(4)?,"cellLabel":text(5)?,
                "subDiagramId":text(6)?,"subDiagramTitle":text(7)?,"subDiagramKind":text(8)?,"subDiagramType":text(9)?,
                "noteId":note,"elementKind":kind,"elementId":element,"elementLabel":label,
                "noteLocked":locked,"elementExists":locked || ids.contains(&key),"updatedAt":row.get::<_,f64>(14)?}));
            pending = rows.next()?;
        }
    }
    Ok(result)
}

pub(super) fn set(conn: &Connection, sessions: &mut crypto::SessionState, p: &Value) -> Result<Value> {
    let diagram = util::required_str(p, "diagramId")?;
    let note = util::required_str(p, "noteId")?;
    let kind = util::required_str(p, "elementKind")?;
    if !matches!(kind, "text" | "image") {
        return Err(Error::Message("Invalid elementKind".into()));
    }
    let element = util::required_str(p, "elementId")?;
    let cell = util::required_str(p, "cellId")?;
    let (owner,locked): (String,bool) = conn.query_row(
        "SELECT n.id,n.is_locked FROM drawio_diagrams d JOIN notes n ON d.paired_note_id=n.id
         WHERE d.id=?1 AND coalesce(d.pad_kind,'drawio')='drawio' AND upper(n.id)=upper(?2) AND n.is_deleted=0",
        params![diagram,note], |r|Ok((r.get(0)?,r.get(1)?))
    ).optional()?.ok_or_else(||Error::Message("PAD_NOT_PAIRED_WITH_NOTE".into()))?;
    let sub = util::optional_str(p, "subDiagramId")
        .map(|target| {
            conn.query_row(
                "SELECT id FROM drawio_diagrams WHERE id=?1 COLLATE NOCASE",
                [target],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .ok_or_else(|| util::not_found("Diagram", target))
        })
        .transpose()?;
    let label = if locked {
        ""
    } else {
        util::optional_str(p, "elementLabel").unwrap_or("")
    };
    let id: String = conn.query_row(
        "INSERT INTO pad_element_bindings(id,diagram_id,page_id,cell_id,cell_label,sub_diagram_id,
           note_id,element_kind,element_id,element_label,created_at,updated_at,deleted_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?11,NULL)
         ON CONFLICT(diagram_id,page_id,cell_id) DO UPDATE SET cell_label=excluded.cell_label,
           sub_diagram_id=excluded.sub_diagram_id,note_id=excluded.note_id,element_kind=excluded.element_kind,
           element_id=excluded.element_id,element_label=excluded.element_label,deleted_at=NULL,
           updated_at=max(excluded.updated_at,pad_element_bindings.updated_at+0.000001)
         RETURNING id",
        params![
            util::new_id(),
            diagram,
            util::optional_str(p, "pageId").unwrap_or("page-1"),
            cell,
            util::optional_str(p, "cellLabel").unwrap_or(""),
            sub,
            owner,
            kind,
            element,
            label,
            util::now()
        ],
        |r| r.get(0),
    )?;
    query_bindings(conn, sessions, &Value::Null, Some(&id))?
        .pop()
        .ok_or_else(|| util::not_found("Pad element binding", &id))
}

pub(super) fn delete(conn: &Connection, p: &Value) -> Result<Value> {
    let count = if let Some(id) = util::optional_str(p, "id") {
        conn.execute("DELETE FROM pad_element_bindings WHERE id=?1", [id])?
    } else {
        conn.execute(
            "DELETE FROM pad_element_bindings WHERE diagram_id=?1 AND page_id=?2 AND cell_id=?3",
            params![
                util::required_str(p, "diagramId")?,
                util::optional_str(p, "pageId").unwrap_or("page-1"),
                util::required_str(p, "cellId")?
            ],
        )?
    };
    Ok(json!({"deleted":count!=0}))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::database;

    #[test]
    fn prune_at_soft_deletes_revives_within_window_and_purges_after_ttl() -> Result<()> {
        let conn = database::open(std::path::Path::new(":memory:"))?;
        let folder_id = notes::default_folder(&conn)?;
        let now = 10_000.0;
        let note_id = "NOTE-1";
        let diagram_id = "DIAG-1";
        conn.execute(
            "INSERT INTO notes(id,folder_id,title,snippet,document_json,plain_text,is_pinned,is_locked,is_quick_note,is_deleted,created_at,updated_at,tags_json,has_checklist,has_attachments,has_tables,has_sketches,has_links,has_math,word_count,character_count)
             VALUES(?1,?2,'T','','{\"schemaVersion\":1,\"segments\":[]}','',0,0,0,0,?3,?3,'[]',0,0,0,0,0,0,0,0)",
            params![note_id, folder_id, now],
        )?;
        conn.execute(
            "INSERT INTO drawio_diagrams(id,title,xml_content,created_at,updated_at,paired_note_id)
             VALUES(?1,'Pad','',?2,?2,?3)",
            params![diagram_id, now, note_id],
        )?;
        conn.execute(
            "INSERT INTO pad_element_bindings(id,diagram_id,page_id,cell_id,cell_label,note_id,element_kind,element_id,element_label,created_at,updated_at,deleted_at)
             VALUES('BIND-1',?1,'page-1','cell_1','Node 1',?2,'text','ELEM-1','Heading 1',?3,?3,NULL)",
            params![diagram_id, note_id, now],
        )?;

        let with_cell = json!([{"pageId": "page-1", "cellId": "cell_1"}]);
        let without_cell = json!([{"pageId": "page-1", "cellId": "cell_other"}]);

        // Delete cell_1 at t=10_000 -> soft-deleted (not physically removed).
        prune_at(&conn, diagram_id, &without_cell, 10_000.0)?;
        let deleted_at: Option<f64> = conn.query_row(
            "SELECT deleted_at FROM pad_element_bindings WHERE id='BIND-1'",
            [],
            |r| r.get(0),
        )?;
        assert_eq!(deleted_at, Some(10_000.0));

        // Another edit at t=10_599 (within 600s) keeps original deleted_at without purging.
        prune_at(&conn, diagram_id, &without_cell, 10_599.0)?;
        let deleted_at: Option<f64> = conn.query_row(
            "SELECT deleted_at FROM pad_element_bindings WHERE id='BIND-1'",
            [],
            |r| r.get(0),
        )?;
        assert_eq!(deleted_at, Some(10_000.0));

        // Cmd+Z restores cell_1 at t=10_599.5 -> deleted_at cleared back to NULL!
        prune_at(&conn, diagram_id, &with_cell, 10_599.5)?;
        let deleted_at: Option<f64> = conn.query_row(
            "SELECT deleted_at FROM pad_element_bindings WHERE id='BIND-1'",
            [],
            |r| r.get(0),
        )?;
        assert_eq!(deleted_at, None);

        // Delete again at t=20_000 and prune at t=20_601 (> 600s) -> physically deleted!
        prune_at(&conn, diagram_id, &without_cell, 20_000.0)?;
        prune_at(&conn, diagram_id, &without_cell, 20_601.0)?;
        let remaining: i64 = conn.query_row(
            "SELECT count(*) FROM pad_element_bindings WHERE id='BIND-1'",
            [],
            |r| r.get(0),
        )?;
        assert_eq!(remaining, 0);
        Ok(())
    }
}
