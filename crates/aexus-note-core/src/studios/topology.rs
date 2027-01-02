use std::collections::{HashMap, HashSet};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use crate::{crypto::SessionState, util, Error, Result};

const COLUMNS: &str = "id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at,parent_map_id,map_kind,mindmap_json";

fn parse_optional_json(r: &rusqlite::Row<'_>, index: usize) -> rusqlite::Result<Option<Value>> {
    let raw: Option<String> = r.get(index)?;
    match raw {
        None => Ok(None),
        Some(text) if text.trim().is_empty() => Ok(None),
        Some(text) => serde_json::from_str(&text)
            .map(Some)
            .map_err(|error| rusqlite::Error::FromSqlConversionFailure(index, rusqlite::types::Type::Text, Box::new(error))),
    }
}

/// Zero-allocation streaming topic counter for `topology.list` — skips all strings/notes/metadata.
fn count_mindmap_topics_str(raw: &str) -> i64 {
    use serde::de::{self, DeserializeSeed, Deserializer, IgnoredAny, MapAccess, SeqAccess, Visitor};
    use std::fmt;

    struct TopicCounter<'a>(&'a mut i64);
    impl<'de> DeserializeSeed<'de> for TopicCounter<'_> {
        type Value = ();
        fn deserialize<D: Deserializer<'de>>(self, deserializer: D) -> std::result::Result<(), D::Error> {
            struct TopicVisitor<'a>(&'a mut i64);
            impl<'de> Visitor<'de> for TopicVisitor<'_> {
                type Value = ();
                fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { f.write_str("topic object") }
                fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> std::result::Result<(), A::Error> {
                    *self.0 += 1;
                    while let Some(key) = map.next_key::<std::borrow::Cow<'de, str>>()? {
                        if key == "children" {
                            map.next_value_seed(TopicSeqCounter(self.0))?;
                        } else {
                            let _ = map.next_value::<IgnoredAny>()?;
                        }
                    }
                    Ok(())
                }
                fn visit_unit<E: de::Error>(self) -> std::result::Result<(), E> { Ok(()) }
            }
            deserializer.deserialize_any(TopicVisitor(self.0))
        }
    }

    struct TopicSeqCounter<'a>(&'a mut i64);
    impl<'de> DeserializeSeed<'de> for TopicSeqCounter<'_> {
        type Value = ();
        fn deserialize<D: Deserializer<'de>>(self, deserializer: D) -> std::result::Result<(), D::Error> {
            struct SeqVisitor<'a>(&'a mut i64);
            impl<'de> Visitor<'de> for SeqVisitor<'_> {
                type Value = ();
                fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { f.write_str("topic array") }
                fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> std::result::Result<(), A::Error> {
                    while seq.next_element_seed(TopicCounter(self.0))?.is_some() {}
                    Ok(())
                }
                fn visit_unit<E: de::Error>(self) -> std::result::Result<(), E> { Ok(()) }
            }
            deserializer.deserialize_any(SeqVisitor(self.0))
        }
    }

    struct SheetVisitor<'a>(&'a mut i64);
    impl<'de> Visitor<'de> for SheetVisitor<'_> {
        type Value = ();
        fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { f.write_str("mindmap sheet") }
        fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> std::result::Result<(), A::Error> {
            while let Some(key) = map.next_key::<std::borrow::Cow<'de, str>>()? {
                match key.as_ref() {
                    "root" => map.next_value_seed(TopicCounter(self.0))?,
                    "floating" => map.next_value_seed(TopicSeqCounter(self.0))?,
                    _ => { let _ = map.next_value::<IgnoredAny>()?; }
                }
            }
            Ok(())
        }
    }

    let mut total = 0i64;
    let mut de = serde_json::Deserializer::from_str(raw);
    let _ = de.deserialize_map(SheetVisitor(&mut total));
    total
}

fn mindmap_has_note(sheet: &Value, note_id: &str) -> bool {
    fn visit(topic: &Value, note_id: &str) -> bool {
        if let Some(binding) = topic.get("extras").and_then(|e| e.get("noteBinding")) {
            let matched = (matches!(binding["kind"].as_str(), Some("linkedNote" | "note"))
                && binding["noteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)))
                || (binding["kind"].as_str() == Some("detachedMapNote")
                    && binding["mapNoteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)));
            if matched {
                return true;
            }
        }
        topic
            .get("children")
            .and_then(Value::as_array)
            .is_some_and(|children| children.iter().any(|child| visit(child, note_id)))
    }
    if sheet.get("root").is_some_and(|root| visit(root, note_id)) {
        return true;
    }
    sheet
        .get("floating")
        .and_then(Value::as_array)
        .is_some_and(|floating| floating.iter().any(|item| visit(item, note_id)))
}

fn row(r: &rusqlite::Row<'_>) -> rusqlite::Result<Value> {
    let map_kind: String = r.get::<_, Option<String>>(9)?.unwrap_or_else(|| "topology".into());
    let mindmap = parse_optional_json(r, 10)?;
    Ok(json!({
        "id": r.get::<_, String>(0)?,
        "title": r.get::<_, String>(1)?,
        "folderId": r.get::<_, Option<String>>(2)?,
        "parentMapId": r.get::<_, Option<String>>(8)?,
        "mapKind": map_kind,
        "nodes": super::parse_json(r, 3)?,
        "edges": super::parse_json(r, 4)?,
        "mindmap": mindmap,
        "sortOrder": r.get::<_, i64>(5)?,
        "createdAt": r.get::<_, f64>(6)?,
        "updatedAt": r.get::<_, f64>(7)?,
    }))
}

pub(super) fn get(conn: &Connection, id: &str) -> Result<Value> {
    get_with_session(conn, None, id)
}

pub(super) fn get_with_session(
    conn: &Connection,
    sessions: Option<&SessionState>,
    id: &str,
) -> Result<Value> {
    let mut value = conn
        .query_row(&format!("SELECT {COLUMNS} FROM topology_maps WHERE id=?1"), [id], row)
        .optional()?
        .ok_or_else(|| util::not_found("Topology map", id))?;
    super::privacy::protect_topology_nodes_with_session(conn, sessions, &mut value["nodes"])?;
    if value["mindmap"].is_object() {
        super::privacy::protect_mindmap_sheet_topics_with_session(conn, sessions, &mut value["mindmap"])?;
    }
    Ok(value)
}

pub(super) fn validate(nodes: &Value, edges: &Value) -> Result<()> {
    let nodes = nodes.as_array().ok_or_else(|| Error::Message("nodes must be an array".into()))?;
    let edges = edges.as_array().ok_or_else(|| Error::Message("edges must be an array".into()))?;
    let mut node_ids = HashSet::new();
    for node in nodes {
        if !node.is_object() {
            return Err(Error::Message("Each map node must be an object".into()));
        }
        let id = util::required_str(node, "id")?;
        if !node_ids.insert(id) {
            return Err(Error::Message(format!("Duplicate map node ID: {id}")));
        }
        for key in ["x", "y"] {
            if node.get(key).is_some() && !node[key].as_f64().is_some_and(f64::is_finite) {
                return Err(Error::Message(format!("Node {key} must be a finite number")));
            }
        }
        if let Some(binding) = node.get("noteBinding") {
            match binding["kind"].as_str() {
                Some("none") => {}
                Some("linkedNote" | "note") => {
                    util::required_str(binding, "noteId")?;
                }
                Some("detachedMapNote") => {
                    util::required_str(binding, "mapNoteId")?;
                }
                _ => return Err(Error::Message("Invalid topology noteBinding kind".into())),
            }
        }
    }
    let mut edge_ids = HashSet::new();
    for edge in edges {
        if !edge_ids.insert(util::required_str(edge, "id")?) {
            return Err(Error::Message("Duplicate map edge ID".into()));
        }
        for key in ["sourceNodeId", "targetNodeId"] {
            if !node_ids.contains(util::required_str(edge, key)?) {
                return Err(Error::Message(format!("Map edge has a missing {key}")));
            }
        }
    }
    Ok(())
}

// Both spellings identify the same Notes entity. Detached IDs have their own namespace.
fn binding_key(node: &Value) -> Option<(bool, String)> {
    let binding = &node["noteBinding"];
    let (detached, field) = match binding["kind"].as_str()? {
        "note" | "linkedNote" => (false, "noteId"),
        "detachedMapNote" => (true, "mapNoteId"),
        _ => return None,
    };
    Some((detached, binding[field].as_str()?.to_ascii_uppercase()))
}

// A sheet can carry bindings on both its main tree and detached floating topics.
fn visit_bound_nodes(map: &mut Value, mut visit: impl FnMut(&str, &mut Value)) {
    fn topic(node: &mut Value, visit: &mut impl FnMut(&str, &mut Value)) {
        if node["extras"]["noteBinding"].is_object() {
            let id = node["id"].as_str().unwrap_or_default().to_owned();
            visit(&id, &mut node["extras"]);
        }
        for child in node.get_mut("children").and_then(Value::as_array_mut).into_iter().flatten() {
            topic(child, visit);
        }
    }
    for node in map["nodes"].as_array_mut().into_iter().flatten() {
        if node["noteBinding"].is_object() {
            let id = node["id"].as_str().unwrap_or_default().to_owned();
            visit(&id, node);
        }
    }
    if let Some(root) = map["mindmap"].get_mut("root") { topic(root, &mut visit); }
    for item in map["mindmap"].get_mut("floating").and_then(Value::as_array_mut).into_iter().flatten() {
        topic(item, &mut visit);
    }
}

type Owners = HashMap<(bool, String), String>;

fn owners(map: &mut Value) -> Owners {
    let mut old = HashMap::new();
    visit_bound_nodes(map, |id, node| {
        if let Some(key) = binding_key(node) { old.insert(key, id.to_owned()); }
    });
    old
}

fn unique_bindings(map: &mut Value, previous: &Owners) {
    let mut winners = HashMap::new();
    let mut index = 0;
    visit_bound_nodes(map, |id, node| {
        if let Some(key) = binding_key(node) {
            // An explicit transfer wins even if the old owner follows it in draw order.
            if previous.get(&key).map(String::as_str) == Some(id) {
                winners.entry(key).or_insert(index);
            } else {
                winners.insert(key, index);
            }
            index += 1;
        }
    });
    if index == winners.len() { return; }
    index = 0;
    visit_bound_nodes(map, |_, node| {
        if let Some(key) = binding_key(node) {
            if winners[&key] != index { node["noteBinding"] = json!({"kind":"none"}); }
            index += 1;
        }
    });
}

pub(super) fn detached_ids(nodes: &Value, sheet: &Value) -> HashSet<String> {
    fn visit(topic: &Value, ids: &mut HashSet<String>) {
        if let Some((true, id)) = binding_key(&topic["extras"]) { ids.insert(id); }
        for child in topic["children"].as_array().into_iter().flatten() { visit(child, ids); }
    }
    let mut ids = nodes.as_array().into_iter().flatten().filter_map(binding_key)
        .filter_map(|(detached, id)| detached.then_some(id)).collect();
    visit(&sheet["root"], &mut ids);
    for topic in sheet["floating"].as_array().into_iter().flatten() { visit(topic, &mut ids); }
    ids
}

fn propagate_map_folder(conn: &Connection, root_id: &str, folder_id: Option<&str>) -> Result<()> {
    let now = util::now();
    conn.execute(
        "WITH RECURSIVE desc_maps(id) AS (
            SELECT id FROM topology_maps WHERE parent_map_id=?1
            UNION
            SELECT m.id FROM topology_maps m JOIN desc_maps d ON m.parent_map_id=d.id
        ) UPDATE topology_maps
          SET folder_id=?2, updated_at=MAX(updated_at+0.000001, ?3)
          WHERE id IN (SELECT id FROM desc_maps) AND folder_id IS NOT ?2",
        params![root_id, folder_id, now],
    )?;
    Ok(())
}

pub(super) fn save(conn: &Connection, p: &Value, creating: bool) -> Result<Value> {
    let id = if creating {
        util::optional_str(p, "id").map(str::to_owned).unwrap_or_else(util::new_id)
    } else {
        util::required_str(p, "id")?.to_owned()
    };
    let now = util::now();
    let mut value = if creating {
        let kind = match util::optional_str(p, "mapKind") {
            None | Some("topology") => "topology",
            Some("mindmap") => "mindmap",
            Some(other) => return Err(Error::Message(format!("Invalid mapKind: {other}"))),
        };
        let default_title = if kind == "mindmap" { "Untitled Mind Map" } else { "Untitled Map" };
        json!({
            "id": id,
            "title": default_title,
            "folderId": null,
            "parentMapId": null,
            "mapKind": kind,
            "nodes": [],
            "edges": [],
            "mindmap": null,
            "sortOrder": 0,
            "createdAt": now,
            "updatedAt": now,
        })
    } else {
        get(conn, &id)?
    };
    if !creating {
        util::check_expected(p, "topology", &id, value["updatedAt"].as_f64().unwrap_or(0.0))?;
    }
    let previous = owners(&mut value);
    let was_mindmap = value["mapKind"] == "mindmap";
    let previous_folder = value["folderId"].as_str().map(str::to_owned);
    let now = if creating {
        now
    } else {
        util::next_timestamp(value["updatedAt"].as_f64().unwrap_or(0.0))?
    };
    for key in ["title", "folderId", "parentMapId", "mapKind", "nodes", "edges", "mindmap", "sortOrder"] {
        if let Some(field) = p.get(key) {
            value[key] = field.clone();
        }
    }
    if p.get("parentMapId").is_none() && p.get("folderId").is_some() {
        let incoming_folder = p["folderId"].as_str();
        if incoming_folder != previous_folder.as_deref() {
            value["parentMapId"] = Value::Null;
        }
    }

    if creating && p.get("sortOrder").is_none() {
        let order = conn.query_row(
            "SELECT coalesce(max(sort_order),-1)+1 FROM topology_maps WHERE folder_id IS ?1 AND parent_map_id IS ?2",
            params![value["folderId"].as_str(), value["parentMapId"].as_str()],
            |r| r.get::<_, i64>(0),
        )?;
        value["sortOrder"] = json!(order);
    }
    let map_kind = match value["mapKind"].as_str() {
        Some("topology") => "topology",
        Some("mindmap") => "mindmap",
        Some(other) => return Err(Error::Message(format!("Invalid mapKind: {other}"))),
        None => "topology",
    };
    value["mapKind"] = json!(map_kind);
    let parent = value["parentMapId"].as_str();
    let inherited = super::Hierarchy::Map.placement(conn, &id, parent, map_kind == "mindmap", !creating && !was_mindmap)?;
    if parent.is_some() { value["folderId"] = json!(inherited); }
    if !value["mindmap"].is_null()
        && (!value["mindmap"].is_object() || !value["mindmap"].get("root").is_some_and(Value::is_object))
    {
        return Err(Error::Message("mindmap must be a JSON object with a root topic".into()));
    }
    let title = value["title"].as_str().unwrap_or("").trim();
    let fallback_title = if map_kind == "mindmap" { "Untitled Mind Map" } else { "Untitled Map" };
    value["title"] = json!(if title.is_empty() { fallback_title } else { title });
    validate(&value["nodes"], &value["edges"])?;
    unique_bindings(&mut value, &previous);
    super::privacy::protect_topology_nodes(conn, &mut value["nodes"])?;
    if value["mindmap"].is_object() {
        super::privacy::protect_mindmap_sheet_topics(conn, &mut value["mindmap"])?;
    }
    value["updatedAt"] = json!(now);
    let nodes_json = serde_json::to_string(&value["nodes"])?;
    let edges_json = serde_json::to_string(&value["edges"])?;
    let mindmap_json = if value["mindmap"].is_null() {
        None
    } else {
        Some(serde_json::to_string(&value["mindmap"])?)
    };
    let title = value["title"].as_str();
    let folder = value["folderId"].as_str();
    let parent_map = value["parentMapId"].as_str();
    let order = value["sortOrder"].as_i64().unwrap_or(0);
    let created = value["createdAt"].as_f64();
    let fields = params![id, title, folder, nodes_json, edges_json, order, created, now, parent_map, map_kind, mindmap_json];
    if creating {
        conn.execute(
            "INSERT INTO topology_maps(id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at,parent_map_id,map_kind,mindmap_json)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
            fields,
        )?;
    } else {
        conn.execute(
            "UPDATE topology_maps SET title=?2,folder_id=?3,nodes_json=?4,edges_json=?5,sort_order=?6,
             created_at=?7,updated_at=?8,parent_map_id=?9,map_kind=?10,mindmap_json=?11 WHERE id=?1",
            fields,
        )?;
        if p.get("folderId").is_some() || p.get("parentMapId").is_some() {
            propagate_map_folder(conn, &id, folder)?;
        }
    }
    let mut saved = get(conn, &id)?;
    if !creating {
        let candidates = previous.into_keys().filter_map(|(detached, id)| detached.then_some(id)).collect();
        let live = detached_ids(&saved["nodes"], &saved["mindmap"]);
        let pruned = super::detached::prune_map_notes(conn, &id, candidates, &live, p.get("retainDetachedIds"))?;
        saved["prunedDetachedNoteIds"] = json!(pruned);
    }
    Ok(saved)
}

fn delete(conn: &Connection, p: &Value) -> Result<Value> {
    let id = util::required_str(p, "id")?;
    let old = get(conn, id)?;
    util::check_expected(p, "topology", id, old["updatedAt"].as_f64().unwrap_or(0.0))?;
    let mut candidates = detached_ids(&old["nodes"], &old["mindmap"]);
    let mut statement = conn.prepare("SELECT upper(id) FROM topology_detached_notes WHERE map_id=?1")?;
    for row in statement.query_map([id], |r| r.get::<_, String>(0))? { candidates.insert(row?); }
    // Transfer shared owners before the map foreign key cascades.
    let pruned = super::detached::prune_map_notes(conn, id, candidates, &HashSet::new(), None)?;
    super::links::delete_entity(conn, "mindMap", id)?;
    super::links::delete_entity(conn, "mindMapNode", id)?;
    super::links::delete_entity(conn, "topologyMap", id)?;
    conn.execute("DELETE FROM topology_maps WHERE id=?1", [id])?;
    Ok(json!({"deleted": true, "id": id, "prunedDetachedNoteIds": pruned}))
}

fn reorder(conn: &Connection, p: &Value) -> Result<Value> {
    let ids = p["orderedIds"]
        .as_array()
        .ok_or_else(|| Error::Message("orderedIds must be an array".into()))?;
    let mut statement = conn.prepare_cached(
        "SELECT id, sort_order, updated_at FROM topology_maps ORDER BY sort_order ASC, updated_at DESC",
    )?;
    let rows: Vec<(String, i64, f64)> = statement
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, f64>(2)?)))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(statement);
    let by_id: HashMap<&str, (i64, f64)> = rows.iter().map(|(id, ord, upd)| (id.as_str(), (*ord, *upd))).collect();
    let mut ordered: Vec<&str> = Vec::with_capacity(rows.len());
    let mut seen: std::collections::HashSet<&str> = std::collections::HashSet::with_capacity(rows.len());
    for value in ids {
        let id = value
            .as_str()
            .ok_or_else(|| Error::Message("orderedIds must contain map ID strings".into()))?;
        if !by_id.contains_key(id) {
            return Err(util::not_found("Topology map", id));
        }
        if seen.insert(id) {
            ordered.push(id);
        }
    }
    for (id, _, _) in &rows {
        if seen.insert(id.as_str()) {
            ordered.push(id.as_str());
        }
    }
    if p.get("expectedUpdatedAt").is_some() {
        if ordered.len() != 1 {
            return Err(Error::Message("A multi-map reorder uses expectedUpdatedAts keyed by map ID".into()));
        }
        let id = ordered[0];
        util::check_expected(p, "topology", id, by_id[id].1)?;
    }
    if let Some(tokens) = p.get("expectedUpdatedAts") {
        let tokens = tokens
            .as_object()
            .ok_or_else(|| Error::Message("expectedUpdatedAts must be an object".into()))?;
        for (id, token) in tokens {
            let Some((_, actual)) = by_id.get(id.as_str()) else {
                return Err(util::not_found("Reordered topology map", id));
            };
            util::check_expected(&json!({"expectedUpdatedAt": token}), "topology", id, *actual)?;
        }
    }
    let mut changed_count = 0usize;
    for (index, id) in ordered.iter().enumerate() {
        let target_order = util::checked_count(index)?;
        let (prev_order, _) = by_id[*id];
        if prev_order != target_order {
            // Reordering sort_order does not alter map content; preserve updated_at to avoid CAS conflicts.
            conn.execute(
                "UPDATE topology_maps SET sort_order=?1 WHERE id=?2",
                params![target_order, id],
            )?;
            changed_count += 1;
        }
    }
    Ok(json!({"reordered": changed_count}))
}

fn bindings_by_note(conn: &Connection, sessions: &SessionState, p: &Value) -> Result<Value> {
    let filter = util::optional_str(p, "noteId").map(str::to_ascii_uppercase);
    // Read visibility once, without loading note documents or querying per node.
    let mut state = conn.prepare_cached(
        "SELECT upper(id),is_locked,title FROM notes WHERE is_deleted=0 AND (?1 IS NULL OR upper(id)=?1)"
    )?;
    let notes = state.query_map([&filter], |row| Ok((row.get::<_,String>(0)?, (row.get::<_,bool>(1)?, row.get::<_,String>(2)?))))?
        .collect::<rusqlite::Result<HashMap<_,_>>>()?;
    if notes.is_empty() {
        return Ok(match filter {
            Some(_) => Value::Array(Vec::new()),
            None => json!({"byNoteId":{}}),
        });
    }
    let mut grouped: HashMap<String, Vec<Value>> = HashMap::new();
    let mut query = if filter.is_some() {
        conn.prepare_cached(
            "SELECT id,title,coalesce(map_kind,'topology'),nodes_json,mindmap_json
             FROM topology_maps
             WHERE (instr(nodes_json,'\"noteBinding\"')>0 AND instr(upper(nodes_json),?1)>0)
                OR (instr(coalesce(mindmap_json,''),'\"noteBinding\"')>0 AND instr(upper(coalesce(mindmap_json,'')),?1)>0)
             ORDER BY sort_order,updated_at DESC"
        )?
    } else {
        conn.prepare_cached(
            "SELECT id,title,coalesce(map_kind,'topology'),nodes_json,mindmap_json
             FROM topology_maps
             WHERE instr(nodes_json,'\"noteBinding\"')>0
                OR instr(coalesce(mindmap_json,''),'\"noteBinding\"')>0
             ORDER BY sort_order,updated_at DESC"
        )?
    };
    let mut rows = if let Some(ref note_id) = filter {
        query.query([note_id])?
    } else {
        query.query([])?
    };
    while let Some(row) = rows.next()? {
        let map_id: String = row.get(0)?;
        let title: String = row.get(1)?;
        let kind: String = row.get(2)?;
        let mut add = |node: &Value, binding_owner: &Value| {
            let Some((false, id)) = binding_key(binding_owner) else { return };
            let Some((locked, note_title)) = notes.get(&id) else { return };
            let label = if *locked {
                crate::crypto::unlocked_note_title(conn, sessions, &id)
                    .unwrap_or_else(|| "Locked Note".to_owned())
            } else {
                let raw = node["title"].as_str().or_else(|| node["label"].as_str()).unwrap_or("");
                if node["isRedacted"].as_bool() == Some(true) || raw == "Locked Note" {
                    note_title.clone()
                } else {
                    raw.to_owned()
                }
            };
            grouped.entry(id.clone()).or_default().push(json!({
                "mapId":map_id,"mapTitle":title,"mapKind":kind,
                "nodeId":node["id"],"nodeLabel":label,"noteId":id
            }));
        };
        let nodes_raw: String = row.get(3)?;
        if nodes_raw.contains("\"noteBinding\"") {
            let nodes: Value = serde_json::from_str(&nodes_raw)?;
            for node in nodes.as_array().into_iter().flatten() { add(node, node); }
        }
        if let Some(mindmap_raw) = row.get::<_, Option<String>>(4)? {
            if mindmap_raw.contains("\"noteBinding\"") {
                let sheet: Value = serde_json::from_str(&mindmap_raw)?;
                let mut stack: Vec<_> = sheet["floating"].as_array().into_iter().flatten().rev().collect();
                stack.push(&sheet["root"]);
                while let Some(topic) = stack.pop() {
                    add(topic, &topic["extras"]);
                    stack.extend(topic["children"].as_array().into_iter().flatten().rev());
                }
            }
        }
    }
    Ok(match filter {
        Some(id) => Value::Array(grouped.remove(&id).unwrap_or_default()),
        None => json!({"byNoteId":grouped}),
    })
}

pub(super) fn execute(conn: &Connection, sessions: &SessionState, operation: &str, p: &Value) -> Result<Value> {
    match operation {
        "topology.get" => get_with_session(conn, Some(sessions), util::required_str(p, "id")?),
        "topology.bindingsByNote" => bindings_by_note(conn, sessions, p),
        "topology.findByNote" => {
            let note_id = util::required_str(p, "noteId")?;
            let mut statement = conn.prepare_cached(&format!(
                "SELECT {COLUMNS} FROM topology_maps
                 WHERE instr(upper(nodes_json), upper(?1))>0 OR instr(upper(coalesce(mindmap_json,'')), upper(?1))>0
                 ORDER BY sort_order ASC, updated_at DESC"
            ))?;
            let maps = statement
                .query_map([note_id], row)?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            drop(statement);
            for mut map in maps {
                let matched_nodes = map["nodes"].as_array().into_iter().flatten().any(|node| {
                    let binding = &node["noteBinding"];
                    (matches!(binding["kind"].as_str(), Some("linkedNote" | "note"))
                        && binding["noteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)))
                        || (binding["kind"].as_str() == Some("detachedMapNote")
                            && binding["mapNoteId"].as_str().is_some_and(|v| v.eq_ignore_ascii_case(note_id)))
                });
                let matched_mindmap = map["mindmap"].is_object() && mindmap_has_note(&map["mindmap"], note_id);
                if matched_nodes || matched_mindmap {
                    super::privacy::protect_topology_nodes_with_session(conn, Some(sessions), &mut map["nodes"])?;
                    if map["mindmap"].is_object() {
                        super::privacy::protect_mindmap_sheet_topics_with_session(conn, Some(sessions), &mut map["mindmap"])?;
                    }
                    return Ok(map);
                }
            }
            Ok(Value::Null)
        }
        "topology.list" => {
            let mut statement = conn.prepare_cached(
                "SELECT id,title,folder_id,sort_order,created_at,updated_at,
                 json_array_length(nodes_json),json_array_length(edges_json),
                 parent_map_id,map_kind,mindmap_json
                 FROM topology_maps
                 WHERE (?1=0 OR folder_id IS ?2) ORDER BY sort_order ASC,updated_at DESC",
            )?;
            let rows = statement
                .query_map(
                    params![p.get("folderId").is_some(), util::optional_str(p, "folderId")],
                    |r| {
                        let map_kind: String = r.get::<_, Option<String>>(9)?.unwrap_or_else(|| "topology".into());
                        let mut node_count: i64 = r.get(6)?;
                        let edge_count: i64 = r.get(7)?;
                        if map_kind == "mindmap" {
                            if let Some(raw) = r.get_ref(10)?.as_str_or_null()? {
                                if !raw.trim().is_empty() {
                                    node_count = count_mindmap_topics_str(raw);
                                }
                            }
                        }
                        Ok(json!({
                            "id": r.get::<_, String>(0)?,
                            "title": r.get::<_, String>(1)?,
                            "folderId": r.get::<_, Option<String>>(2)?,
                            "parentMapId": r.get::<_, Option<String>>(8)?,
                            "mapKind": map_kind,
                            "sortOrder": r.get::<_, i64>(3)?,
                            "createdAt": r.get::<_, f64>(4)?,
                            "updatedAt": r.get::<_, f64>(5)?,
                            "nodeCount": node_count,
                            "edgeCount": edge_count,
                        }))
                    },
                )?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            Ok(json!(rows))
        }
        "topology.create" => {
            let mut saved = save(conn, p, true)?;
            super::privacy::protect_topology_nodes_with_session(conn, Some(sessions), &mut saved["nodes"])?;
            if saved["mindmap"].is_object() {
                super::privacy::protect_mindmap_sheet_topics_with_session(conn, Some(sessions), &mut saved["mindmap"])?;
            }
            Ok(saved)
        }
        "topology.update" | "topology.rename" | "topology.move" => {
            let mut saved = save(conn, p, false)?;
            super::privacy::protect_topology_nodes_with_session(conn, Some(sessions), &mut saved["nodes"])?;
            if saved["mindmap"].is_object() {
                super::privacy::protect_mindmap_sheet_topics_with_session(conn, Some(sessions), &mut saved["mindmap"])?;
            }
            Ok(saved)
        }
        "topology.reorder" => reorder(conn, p),
        "topology.duplicate" => super::topology_copy::copy(conn, p, false),
        "topology.copyDraft" => super::topology_copy::copy(conn, p, true),
        "topology.delete" => delete(conn, p),
        "topology.export" => {
            let map = get(conn, util::required_str(p, "id")?)?;
            if util::optional_str(p, "format") == Some("dsl") {
                super::pure(
                    "topology.dsl.serialize",
                    json!({"map": map, "noteTitlesById": p["noteTitlesById"]}),
                )
            } else {
                Ok(json!({
                    "format": "json",
                    "content": serde_json::to_string_pretty(&map)?,
                    "map": map
                }))
            }
        }
        "topology.import" => save(conn, p.get("map").unwrap_or(p), true),
        _ => Err(Error::Message(format!("Unknown topology operation: {operation}"))),
    }
}
