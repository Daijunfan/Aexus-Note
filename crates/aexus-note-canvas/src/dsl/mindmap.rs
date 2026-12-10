use super::mindmap_tree::{self, Entry};
use super::mindmap_util as util;
use super::model::{self, Boundary, Document, Edge, Node, Page, Rect, Schedule, Summary};
use serde_json::{json, Map, Value};
use std::collections::HashMap;

fn array<'a>(value: &'a Value, key: &str) -> &'a [Value] {
    value.get(key).and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[])
}

fn ids(value: &Value, key: &str) -> Vec<String> {
    array(value, key).iter().filter_map(Value::as_str).filter_map(util::uuid).collect()
}

fn read_entry(value: &Value, now: f64) -> Entry {
    let frame = value.get("floatingPosition").filter(|point| point.is_object()).map(|point| {
        Rect::new(point.get("x").and_then(Value::as_f64).unwrap_or(0.0),
            point.get("y").and_then(Value::as_f64).unwrap_or(0.0), 160.0, 48.0)
    });
    let schedule = value.get("taskInfo").filter(|task| task.is_object()).map(|task| Schedule {
        start_date_iso: Some(util::format_day(task.get("startDate"))),
        end_date_iso: Some(util::format_day(task.get("endDate"))),
        progress: Some(task.get("progress").and_then(Value::as_i64).unwrap_or(0).clamp(0, 100)),
        assignee: util::optional(task, "assignee").filter(|value| !value.is_empty()),
        is_milestone: task.get("isMilestone").and_then(Value::as_bool).unwrap_or(false),
    });
    let marker = util::optional(value, "marker").filter(|marker| matches!(marker.as_str(),
        "priority1" | "priority2" | "priority3" | "priority4" | "priority5"
        | "task0" | "task25" | "task50" | "task75" | "task100"
        | "star" | "flag" | "idea" | "fire" | "heart" | "question" | "warning" | "check"));
    Entry {
        node: Node {
            id: util::linked_id(value, "id").unwrap_or_else(util::new_id),
            parent_id: util::linked_id(value, "parentId"),
            title: util::text(value, "title", "Topic"), note_text: util::text(value, "noteText", ""),
            quote_text: util::optional(value, "quoteText"),
            source_page_index: value.get("sourcePageIndex").and_then(Value::as_i64),
            marker, sticker_raw: util::optional(value, "stickerRaw"),
            labels: array(value, "labels").iter().filter_map(Value::as_str).map(str::to_owned).collect(),
            shape: util::optional(value, "shapeHex"), color_hex: util::optional(value, "colorHex"),
            hyperlink_url: util::optional(value, "hyperlinkURL"),
            equation_latex: util::optional(value, "equationLatex"), callout_text: util::optional(value, "calloutText"),
            is_collapsed: value.get("isCollapsed").and_then(Value::as_bool).unwrap_or(false),
            preferred_side: value.get("preferredSide").and_then(Value::as_str)
                .filter(|side| matches!(*side, "auto" | "left" | "right")).unwrap_or("auto").to_owned(),
            frame, schedule, linked_note_id: util::linked_id(value, "linkedNoteId"),
            linked_study_document_id: util::linked_id(value, "linkedStudyDocumentId"),
            linked_study_excerpt_id: util::linked_id(value, "linkedStudyExcerptId"),
            linked_block_page_id: util::linked_id(value, "linkedBlockPageId"), ..Node::default()
        },
        sort_order: value.get("sortOrder").and_then(Value::as_i64).unwrap_or(0),
        created_at: util::seconds(value.get("createdAt")).unwrap_or(now),
    }
}

pub(super) fn decode(value: &Value) -> Result<Value, String> {
    let raw = if let Some(text) = value.as_str() {
        serde_json::from_str::<Value>(text).map_err(|error| error.to_string())?
    } else {
        value.clone()
    };
    let raw = raw.get("mindmap").unwrap_or(&raw);
    if !raw.is_object() || !raw.get("nodes").is_some_and(Value::is_array) {
        return Err("MindMap document must contain a nodes array.".into());
    }
    let now = util::now();
    let title = util::text(raw, "title", "Untitled Mind Map");
    let mut entries: Vec<Entry> = array(raw, "nodes").iter().filter(|node| node.is_object()).map(|node| read_entry(node, now)).collect();
    let mut root = util::linked_id(raw, "rootNodeId").unwrap_or_else(util::new_id);
    mindmap_tree::normalize(&mut entries, &mut root, &title, now);
    for entry in &mut entries {
        if !entry.node.is_floating { entry.node.frame = None; }
    }
    let annotations = raw.get("annotations").unwrap_or(&Value::Null);
    let boundaries = array(annotations, "boundaries").iter().filter_map(|boundary| {
        Some(Boundary {
            id: util::linked_id(boundary, "id")?, root_node_id: util::linked_id(boundary, "rootNodeId")?,
            node_ids: ids(boundary, "nodeIds"), title: util::text(boundary, "title", "Boundary"),
            color_hex: util::text(boundary, "colorHex", "#3B82F6"),
            is_dashed: boundary.get("isDashed").and_then(Value::as_bool).unwrap_or(true),
        })
    }).collect();
    let summaries = array(annotations, "summaries").iter().filter_map(|summary| {
        Some(Summary {
            id: util::linked_id(summary, "id")?, parent_node_id: util::linked_id(summary, "parentNodeId")?,
            target_node_ids: ids(summary, "targetNodeIds"), title: util::text(summary, "title", "Summary"),
            color_hex: util::text(summary, "colorHex", "#8B5CF6"),
        })
    }).collect();
    let edges = array(annotations, "relationships").iter().filter_map(|edge| {
        Some(Edge {
            id: util::linked_id(edge, "id")?, source_id: util::linked_id(edge, "sourceNodeId")?,
            target_id: util::linked_id(edge, "targetNodeId")?, label: util::text(edge, "label", "Related"),
            color_hex: Some(util::text(edge, "colorHex", "#F97316")),
            is_dashed: edge.get("isDashed").and_then(Value::as_bool).unwrap_or(true),
            arrow: Some("open".into()),
            bend_x: Some(edge.pointer("/bendOffset/x").and_then(Value::as_f64).unwrap_or(0.0)),
            bend_y: Some(edge.pointer("/bendOffset/y").and_then(Value::as_f64).unwrap_or(-56.0)),
            ..Edge::default()
        })
    }).collect();
    let structure = model::structure(raw.get("structureRaw").and_then(Value::as_str).unwrap_or("mindMap"));
    let direction = annotations.get("directionRaw").and_then(Value::as_str)
        .filter(|direction| matches!(*direction, "LR" | "RL" | "TB" | "BT"))
        .unwrap_or(if structure == "orgChart" { "TB" } else { "LR" }).to_owned();
    let document = Document {
        kind: "mindmap".into(), title: title.clone(), direction, structure,
        theme_id: util::text(raw, "themeId", "classicPaper"),
        line_style_raw: util::text(annotations, "lineStyleRaw", "tapered"),
        branch_color_mode_raw: util::text(annotations, "branchColorModeRaw", "rainbow"),
        numbering_style_raw: util::text(annotations, "numberingStyleRaw", "none"),
        nodes: mindmap_tree::tree(&entries, &root), boundaries, summaries, edges,
        pages: vec![Page { id: "page-1".into(), name: title, index: 0 }],
        linked_note_id: util::linked_id(raw, "linkedNoteId"), linked_study_doc_id: util::linked_id(raw, "linkedStudyDocId"),
        ..Document::default()
    };
    serde_json::to_value(document).map_err(|error| error.to_string())
}

fn write_entry(entry: &Entry, now: f64) -> Value {
    let node = &entry.node;
    let mut object = Map::from_iter([
        ("id".into(), json!(node.id)), ("title".into(), json!(node.title)),
        ("noteText".into(), json!(node.note_text)), ("labels".into(), json!(node.labels)),
        ("isCollapsed".into(), json!(node.is_collapsed)), ("sortOrder".into(), json!(entry.sort_order)),
        ("preferredSide".into(), json!(node.preferred_side)),
        ("createdAt".into(), json!(entry.created_at)), ("updatedAt".into(), json!(now)),
    ]);
    for (key, value) in [
        ("parentId", &node.parent_id), ("quoteText", &node.quote_text), ("marker", &node.marker),
        ("stickerRaw", &node.sticker_raw), ("shapeHex", &node.shape), ("colorHex", &node.color_hex),
        ("hyperlinkURL", &node.hyperlink_url), ("equationLatex", &node.equation_latex),
        ("calloutText", &node.callout_text), ("linkedNoteId", &node.linked_note_id),
        ("linkedStudyDocumentId", &node.linked_study_document_id),
        ("linkedStudyExcerptId", &node.linked_study_excerpt_id), ("linkedBlockPageId", &node.linked_block_page_id),
    ] { util::put_optional(&mut object, key, value.clone()); }
    if let Some(page) = node.source_page_index { object.insert("sourcePageIndex".into(), json!(page)); }
    if node.is_floating {
        let (x, y) = node.frame.as_ref().map(|frame| (frame.x, frame.y)).unwrap_or((280.0, -140.0));
        object.insert("floatingPosition".into(), json!({ "x": x, "y": y }));
    }
    if let Some(schedule) = &node.schedule {
        let start = util::parse_day(schedule.start_date_iso.as_deref()).unwrap_or_else(util::today);
        let end = util::parse_day(schedule.end_date_iso.as_deref()).unwrap_or(start).max(start);
        object.insert("taskInfo".into(), json!({
            "startDate": start, "endDate": end, "progress": schedule.progress.unwrap_or(0).clamp(0, 100),
            "assignee": schedule.assignee.as_deref().unwrap_or(""), "isMilestone": schedule.is_milestone,
        }));
    }
    Value::Object(object)
}

pub(super) fn encode(value: &Value) -> Result<Value, String> {
    let source = value.get("document").unwrap_or(value);
    let document = super::conversion::convert(model::decode(source)?, "mindmap")?;
    let flat = model::flatten(&document.nodes);
    let now = util::now();
    let id_map: HashMap<String, String> = flat.iter().map(|node| (node.id.clone(), util::namespaced_id(&node.id, "mindmap-node"))).collect();
    let mut root = flat.iter().find(|node| node.parent_id.is_none() && !node.is_floating).or_else(|| flat.first())
        .and_then(|node| id_map.get(&node.id)).cloned().unwrap_or_else(util::new_id);
    let mut siblings: HashMap<Option<String>, i64> = HashMap::new();
    let mut entries: Vec<Entry> = flat.into_iter().map(|mut node| {
        node.id = id_map.get(&node.id).cloned().unwrap_or_else(util::new_id);
        node.parent_id = if node.id == root { None } else { node.parent_id.as_ref().and_then(|parent| id_map.get(parent)).cloned() };
        node.color_hex = node.color_hex.clone().or_else(|| node.fill_hex.clone()).or_else(|| node.stroke_hex.clone());
        node.children.clear();
        node.frame = if node.is_floating {
            Some(node.frame.as_ref().map(|frame| Rect::new(frame.x, frame.y, 160.0, 48.0)).unwrap_or_else(|| Rect::new(280.0, -140.0, 160.0, 48.0)))
        } else {
            None
        };
        let counter = siblings.entry(node.parent_id.clone()).or_default();
        let order = *counter;
        *counter += 1;
        Entry { node, sort_order: order, created_at: now }
    }).collect();
    mindmap_tree::normalize(&mut entries, &mut root, &document.title, now);
    let boundaries: Vec<Value> = document.boundaries.iter().filter_map(|boundary| {
        let root = id_map.get(&boundary.root_node_id).or_else(|| boundary.node_ids.first().and_then(|id| id_map.get(id)))?;
        let mut nodes: Vec<String> = boundary.node_ids.iter().filter_map(|id| id_map.get(id).cloned()).collect();
        if nodes.is_empty() { nodes.push(root.clone()); }
        Some(json!({
            "id": util::namespaced_id(&boundary.id, "mindmap-boundary"), "rootNodeId": root, "nodeIds": nodes,
            "title": boundary.title, "colorHex": boundary.color_hex, "isDashed": boundary.is_dashed,
        }))
    }).collect();
    let summaries: Vec<Value> = document.summaries.iter().filter_map(|summary| {
        let parent = id_map.get(&summary.parent_node_id)?;
        Some(json!({
            "id": util::namespaced_id(&summary.id, "mindmap-summary"), "parentNodeId": parent,
            "targetNodeIds": summary.target_node_ids.iter().filter_map(|id| id_map.get(id)).collect::<Vec<_>>(),
            "title": summary.title, "colorHex": summary.color_hex,
        }))
    }).collect();
    let relationships: Vec<Value> = document.edges.iter().filter_map(|edge| {
        let source = id_map.get(&edge.source_id)?;
        let target = id_map.get(&edge.target_id)?;
        Some(json!({
            "id": util::namespaced_id(&edge.id, "mindmap-rel"), "sourceNodeId": source, "targetNodeId": target,
            "label": if edge.label.is_empty() { "Related" } else { &edge.label },
            "colorHex": edge.color_hex.as_deref().unwrap_or("#F97316"),
            "bendOffset": { "x": edge.bend_x.unwrap_or(0.0), "y": edge.bend_y.unwrap_or(-56.0) }, "isDashed": edge.is_dashed,
        }))
    }).collect();
    let id = util::linked_id(value, "existingId").or_else(|| util::linked_id(source, "existingId"))
        .or_else(|| util::linked_id(value, "id")).unwrap_or_else(util::new_id);
    let mut output = json!({
        "id": id, "title": document.title, "icon": "arrow.triangle.branch",
        "structureRaw": document.structure, "themeId": document.theme_id, "rootNodeId": root,
        "nodes": entries.iter().map(|entry| write_entry(entry, now)).collect::<Vec<_>>(),
        "annotations": {
            "boundaries": boundaries, "summaries": summaries, "relationships": relationships,
            "lineStyleRaw": document.line_style_raw, "branchColorModeRaw": document.branch_color_mode_raw,
            "fontFamilyRaw": "rounded", "numberingStyleRaw": document.numbering_style_raw,
            "branchWeightRaw": "regular", "showDotGrid": true, "showMiniMap": true, "directionRaw": document.direction,
        },
        "isFavorite": false, "nodeCount": entries.len(), "createdAt": now, "updatedAt": now,
    });
    if let Some(object) = output.as_object_mut() {
        util::put_optional(object, "linkedNoteId", document.linked_note_id);
        util::put_optional(object, "linkedStudyDocId", document.linked_study_doc_id);
    }
    Ok(output)
}
