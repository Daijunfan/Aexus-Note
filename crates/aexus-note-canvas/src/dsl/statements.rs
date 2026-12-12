use super::model::{Boundary, Diagnostic, Edge, Node, Rect, Schedule, Summary};
use super::syntax::{self, Attributes, Parsed};

pub(super) fn frame(attrs: &Attributes) -> Option<Rect> {
    let x = attrs.number("x");
    let y = attrs.number("y");
    let width = attrs.number("w").or_else(|| attrs.number("width"));
    let height = attrs.number("h").or_else(|| attrs.number("height"));
    if attrs.flag("relative", false) {
        return Some(Rect {
            x:x.unwrap_or_default(), y:y.unwrap_or_default(), width:width.unwrap_or_default(), height:height.unwrap_or_default(),
            relative:Some(true), offset_x:attrs.number("offsetX"), offset_y:attrs.number("offsetY"),
        });
    }
    if x.is_none() && y.is_none() && width.is_none() && height.is_none() { return None; }
    Some(Rect::new(x.unwrap_or(80.0), y.unwrap_or(80.0), width.unwrap_or(180.0), height.unwrap_or(64.0)))
}

pub(super) fn uuid(value: Option<&str>) -> Option<String> {
    value.and_then(|value| uuid::Uuid::parse_str(value).ok()).map(|id| id.hyphenated().to_string().to_uppercase())
}

fn marker(value: Option<&str>) -> Option<String> {
    value.filter(|value| matches!(*value,
        "priority1" | "priority2" | "priority3" | "priority4" | "priority5"
        | "task0" | "task25" | "task50" | "task75" | "task100"
        | "star" | "flag" | "idea" | "fire" | "heart" | "question" | "warning" | "check"
    )).map(str::to_owned)
}

pub(super) fn node(
    id: String, parent_id: Option<String>, title: String, is_floating: bool,
    page_id: Option<String>, attrs: Attributes,
) -> Node {
    let start = attrs.value("start");
    let end = attrs.value("end");
    let progress = attrs.integer("progress").map(|value| value.clamp(0, 100));
    let assignee = attrs.value("assignee");
    let is_milestone = attrs.flag("milestone", false);
    let schedule = if start.is_some() || end.is_some() || progress.is_some() || assignee.is_some() || is_milestone {
        Some(Schedule { start_date_iso: start, end_date_iso: end, progress, assignee, is_milestone })
    } else {
        None
    };
    Node {
        id, parent_id, title, shape: attrs.value("shape"), color_hex: attrs.value("color"),
        fill_hex: attrs.value("fill").or_else(|| attrs.value("fillColor")),
        stroke_hex: attrs.value("stroke").or_else(|| attrs.value("strokeColor")),
        font_color_hex: attrs.value("fontColor"), marker: marker(attrs.get("marker")),
        sticker_raw: attrs.value("sticker"), labels: attrs.labels.clone(),
        hyperlink_url: attrs.value("url"), equation_latex: attrs.value("latex"),
        callout_text: attrs.value("callout"), is_collapsed: attrs.flag("collapsed", false),
        is_floating,
        preferred_side: attrs.get("side").filter(|side| matches!(*side, "auto" | "left" | "right")).unwrap_or("auto").to_owned(),
        schedule, frame: frame(&attrs), style_raw: attrs.value("style"),
        linked_note_id: uuid(attrs.get("noteId")), linked_note_title: attrs.value("note"),
        linked_study_document_id: uuid(attrs.get("studyDocId")),
        linked_study_excerpt_id: uuid(attrs.get("excerptId")),
        linked_block_page_id: uuid(attrs.get("blockPageId")),
        cell_id: if page_id.is_some() { attrs.value("cellId") } else { None },
        page_id, ..Node::default()
    }
}

pub(super) fn edge(
    text: &str, keyword: &str, default_id: String, page_id: Option<String>,
    line: usize, column: usize, mindmap: bool,
) -> Parsed<Edge> {
    let (head, raw_attrs) = syntax::split_trailing_attributes(text[keyword.len()..].trim(), line, column)?;
    let Some(arrow) = head.find("->") else {
        return Err(Diagnostic::new(line, column, format!("Expected '->' in '{keyword}' statement.")));
    };
    let source = head[..arrow].trim();
    let after = head[arrow + 2..].trim();
    let separator = if mindmap {
        after.find(':')
    } else {
        after.char_indices().find_map(|(index, ch)| {
            if ch != ':' { return None; }
            let next = after[index + 1..].chars().next();
            let previous = after[..index].chars().next_back();
            if next.is_none() || next.is_some_and(char::is_whitespace) || next == Some('"')
                || previous.is_some_and(char::is_whitespace) {
                Some(index)
            } else {
                None
            }
        })
    };
    let (target, label) = if let Some(separator) = separator {
        (after[..separator].trim(), syntax::unquote(after[separator + 1..].trim(), line, column)?)
    } else {
        (after, String::new())
    };
    if source.is_empty() || target.is_empty() {
        return Err(Diagnostic::new(line, column, format!("Both source and target identifiers are required for '{keyword}'.")));
    }
    let attrs = syntax::optional_attributes(raw_attrs, line, column)?;
    Ok(Edge {
        id: attrs.value("id").filter(|id| !id.is_empty()).unwrap_or(default_id),
        source_id: source.to_owned(), target_id: target.to_owned(), label,
        color_hex: attrs.value("color").or_else(|| attrs.value("stroke")),
        is_dashed: attrs.flag("dashed", mindmap), arrow: attrs.value("arrow"),
        bend_x: attrs.number("bendX").filter(|value| value.is_finite()),
        bend_y: attrs.number("bendY").filter(|value| value.is_finite()),
        style_raw: attrs.value("style"), page_id,
        cell_id: if mindmap { None } else { attrs.value("cellId") },
        parent_id: None,
    })
}

struct Annotation {
    id: String,
    title: String,
    parameters: String,
    nodes: Vec<String>,
    attrs: Attributes,
}

fn annotation(text: &str, keyword: &str, expected: &str, line: usize, column: usize) -> Parsed<Annotation> {
    let rest = text[keyword.len() + 1..].trim();
    let Some(space) = rest.find(char::is_whitespace) else {
        return Err(Diagnostic::new(line, column, format!("Expected '{expected}'.")));
    };
    let id = rest[..space].trim().to_owned();
    let mut parameters = rest[space..].trim();
    let title = if parameters.starts_with('"') {
        let (value, remainder) = syntax::unquote_prefix(parameters, line, column)?;
        parameters = remainder.trim();
        value
    } else if keyword == "boundary" {
        "Boundary".into()
    } else {
        "Summary".into()
    };
    let mut nodes = Vec::new();
    let mut trailing = parameters;
    if let Some(start) = parameters.find("nodes:[") {
        let tail = &parameters[start + "nodes:[".len()..];
        let Some(end) = tail.find(']') else {
            return Err(Diagnostic::new(line, column, format!("Unclosed 'nodes:[...]' list in {keyword}.")));
        };
        nodes = tail[..end].split(',').map(str::trim).filter(|id| !id.is_empty()).map(str::to_owned).collect();
        trailing = tail[end + 1..].trim();
    }
    let attrs = if trailing.is_empty() {
        Attributes::default()
    } else {
        let (_, raw_attrs) = syntax::split_trailing_attributes(trailing, line, column)?;
        syntax::optional_attributes(raw_attrs, line, column)?
    };
    Ok(Annotation { id, title, parameters: parameters.to_owned(), nodes, attrs })
}

pub(super) fn boundary(text: &str, line: usize, column: usize) -> Parsed<Boundary> {
    let parsed = annotation(text, "boundary", "boundary <id> \"Label\" nodes:[...]", line, column)?;
    Ok(Boundary {
        id: parsed.id,
        root_node_id: parsed.attrs.value("root").or_else(|| parsed.nodes.first().cloned()).unwrap_or_default(),
        node_ids: parsed.nodes, title: parsed.title,
        color_hex: parsed.attrs.value("color").unwrap_or_else(|| "#3B82F6".into()),
        is_dashed: parsed.attrs.flag("dashed", true),
    })
}

pub(super) fn summary(text: &str, line: usize, column: usize) -> Parsed<Summary> {
    let parsed = annotation(text, "summary", "summary <id> \"Label\" parent:<id> nodes:[...]", line, column)?;
    let parent = parsed.parameters.find("parent:").map(|index| {
        parsed.parameters[index + "parent:".len()..].chars().take_while(|ch| !ch.is_whitespace()).collect::<String>()
    }).unwrap_or_default();
    Ok(Summary {
        id: parsed.id, parent_node_id: parent, target_node_ids: parsed.nodes, title: parsed.title,
        color_hex: parsed.attrs.value("color").unwrap_or_else(|| "#8B5CF6".into()),
    })
}
