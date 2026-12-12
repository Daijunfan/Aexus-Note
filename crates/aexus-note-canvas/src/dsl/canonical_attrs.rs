use super::model::{Group, Node, Rect};
use super::syntax::{escape, number};

fn optional(attrs: &mut Vec<String>, key: &str, value: Option<&str>, quoted: bool) {
    if let Some(value) = value.filter(|value| !value.is_empty()) {
        attrs.push(if quoted { format!("{key}:\"{}\"", escape(value)) } else { format!("{key}:{value}") });
    }
}

fn note_title(title: &str) -> String {
    if title.contains("]]") || title.ends_with(']') || title.contains(['\n', '"']) {
        format!("note:\"{}\"", escape(title))
    } else {
        format!("note:[[{title}]]")
    }
}

fn binding(attrs: &mut Vec<String>, title: &Option<String>, id: &Option<String>) {
    match (title,id) {
        (Some(title), Some(id)) => attrs.push(format!("{} | noteId:{id}", note_title(title))),
        (_, Some(id)) => attrs.push(format!("noteId:{id}")),
        (Some(title), _) if !title.is_empty() => attrs.push(note_title(title)),
        _ => {}
    }
}

fn geometry(attrs: &mut Vec<String>, frame: &Rect, mindmap: bool) {
    if mindmap {
        attrs.push(format!("x:{}", number(frame.x)));
        attrs.push(format!("y:{}", number(frame.y)));
        return;
    }
    for (key, value) in [("x",frame.x),("y",frame.y),("w",frame.width),("h",frame.height)] {
        attrs.push(format!("{key}:{value}"));
    }
    if frame.relative == Some(true) {
        attrs.push("relative:true".into());
        if let Some(x) = frame.offset_x { attrs.push(format!("offsetX:{x}")); }
        if let Some(y) = frame.offset_y { attrs.push(format!("offsetY:{y}")); }
    }
}

pub(super) fn node(node: &Node, mindmap: bool) -> String {
    let mut attrs = Vec::new();
    if mindmap { attrs.push(format!("id:{}", node.id)); }
    for (key, value) in [
        ("shape", node.shape.as_deref()), ("color", node.color_hex.as_deref()),
        ("fill", node.fill_hex.as_deref()), ("stroke", node.stroke_hex.as_deref()),
        ("fontColor", node.font_color_hex.as_deref()),
    ] { optional(&mut attrs, key, value, false); }
    if let Some(marker) = &node.marker { attrs.push(format!("marker:{marker}")); }
    optional(&mut attrs, "sticker", node.sticker_raw.as_deref(), true);
    let mut labels = node.labels.clone();
    labels.sort();
    for label in labels {
        attrs.push(if label.contains([',', ' ', ':']) { format!("tag:\"{}\"", escape(&label)) } else { format!("tag:{label}") });
    }
    if node.is_collapsed { attrs.push("collapsed:true".into()); }
    if node.preferred_side != "auto" { attrs.push(format!("side:{}", node.preferred_side)); }
    optional(&mut attrs, "url", node.hyperlink_url.as_deref(), true);
    optional(&mut attrs, "latex", node.equation_latex.as_deref(), true);
    optional(&mut attrs, "callout", node.callout_text.as_deref(), true);
    if let Some(schedule) = &node.schedule {
        optional(&mut attrs, "start", schedule.start_date_iso.as_deref(), false);
        optional(&mut attrs, "end", schedule.end_date_iso.as_deref(), false);
        if let Some(progress) = schedule.progress { attrs.push(format!("progress:{progress}")); }
        optional(&mut attrs, "assignee", schedule.assignee.as_deref(), true);
        if schedule.is_milestone { attrs.push("milestone:true".into()); }
    }
    binding(&mut attrs, &node.linked_note_title, &node.linked_note_id);
    for (key, value) in [
        ("studyDocId", &node.linked_study_document_id),
        ("excerptId", &node.linked_study_excerpt_id),
        ("blockPageId", &node.linked_block_page_id),
    ] {
        if let Some(value) = value { attrs.push(format!("{key}:{value}")); }
    }
    if let Some(frame) = &node.frame { geometry(&mut attrs, frame, mindmap); }
    optional(&mut attrs, "style", node.style_raw.as_deref(), true);
    if !mindmap {
        if let Some(cell) = &node.cell_id { attrs.push(format!("cellId:\"{}\"", escape(cell))); }
    }
    attrs.join(", ")
}

pub(super) fn group(group: &Group) -> String {
    let mut attrs = Vec::new();
    if let Some(frame) = &group.frame { geometry(&mut attrs, frame, false); }
    binding(&mut attrs, &group.linked_note_title, &group.linked_note_id);
    optional(&mut attrs, "fill", group.fill_hex.as_deref(), false);
    optional(&mut attrs, "stroke", group.stroke_hex.as_deref(), false);
    optional(&mut attrs, "style", group.style_raw.as_deref(), true);
    if let Some(cell) = &group.cell_id { attrs.push(format!("cellId:\"{}\"", escape(cell))); }
    attrs.join(", ")
}

pub(super) fn suffix(attrs: &str) -> String {
    if attrs.is_empty() { String::new() } else { format!(" [{attrs}]") }
}
