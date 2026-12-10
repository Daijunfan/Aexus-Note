use super::uuid;
use serde_json::Value;
use unicode_segmentation::UnicodeSegmentation;
use uuid::Uuid;

pub(super) struct Node {
    pub id: String,
    pub paragraph_id: Option<Uuid>,
    pub label: String,
    pub is_math: bool,
    pub children: Vec<Node>,
}

impl Node {
    fn new(id: String, paragraph_id: Option<Uuid>, label: String, is_math: bool) -> Self {
        Self { id, paragraph_id, label, is_math, children: Vec::new() }
    }
}

fn paragraph_id(value: &Value) -> Result<Option<Uuid>, String> {
    value.get("id").filter(|id| !id.is_null()).map(|id| uuid(id, "paragraph.id")).transpose()
}

fn paragraph_text(paragraph: &Value) -> Result<String, String> {
    let Some(runs) = paragraph.get("runs").filter(|runs| !runs.is_null()) else { return Ok(String::new()); };
    let runs = runs.as_array().ok_or("Paragraph runs must be an array.")?;
    let mut text = String::new();
    for run in runs {
        if !run.is_object() { return Err("TextRun must be an object.".into()); }
        if let Some(value) = run.get("text").filter(|value| !value.is_null()) {
            text.push_str(value.as_str().ok_or("TextRun text must be a string.")?);
        }
    }
    Ok(text)
}

fn append(root: &mut Node, heading: Option<usize>, child: Node, limited: bool) {
    let (children, limit) = match heading {
        Some(index) => (&mut root.children[index].children, 8),
        None => (&mut root.children, 12),
    };
    if !limited || children.len() < limit { children.push(child); }
}

pub(super) fn build(document: &Value, title: &str) -> Result<Node, String> {
    let segments = document["segments"].as_array().ok_or("Note outline requires note.document.segments.")?;
    let mut root = Node::new("root_0".into(), None, title.to_owned(), false);
    let mut heading = None;
    let mut counter = 1usize;
    let mut skipped_title = false;
    for segment in segments {
        let object = segment.as_object().ok_or("Note document segments must be Swift enum objects.")?;
        if object.len() != 1 { return Err("Note document segments must contain one Swift enum case.".into()); }
        if let Some(rich_text) = segment.get("richText") {
            let paragraphs = rich_text["paragraphs"].as_array().ok_or("A richText segment requires paragraphs.")?;
            for paragraph in paragraphs {
                if !paragraph.is_object() { return Err("A richText paragraph must be an object.".into()); }
                let raw = paragraph_text(paragraph)?;
                let text = raw.trim();
                if text.is_empty() { continue; }
                let style = paragraph.get("style").and_then(Value::as_str).unwrap_or("body");
                if !skipped_title && (style == "title" || super::caseless::equal(text, title)) {
                    skipped_title = true;
                    continue;
                }
                let id = format!("sec_{counter}");
                counter += 1;
                let paragraph_id = paragraph_id(paragraph)?;
                match style {
                    "title" | "heading" => {
                        root.children.push(Node::new(id, paragraph_id, text.to_owned(), false));
                        heading = Some(root.children.len() - 1);
                    }
                    "subheading" => append(&mut root, heading, Node::new(id, paragraph_id, text.to_owned(), false), false),
                    "checklist" | "bulletList" | "numberedList" | "dashedList" => {
                        let prefix = if style == "checklist" {
                            if paragraph["isChecked"].as_bool().unwrap_or(false) { "☑ " } else { "☐ " }
                        } else { "• " };
                        let label = format!("{prefix}{}", text.graphemes(true).take(48).collect::<String>());
                        append(&mut root, heading, Node::new(id, paragraph_id, label, false), true);
                    }
                    _ => {
                        if root.children.is_empty() && counter <= 8 {
                            root.children.push(Node::new(id, paragraph_id, text.graphemes(true).take(52).collect(), false));
                        }
                    }
                }
            }
        } else if let Some(latex) = segment.get("latex") {
            let expression = latex["expression"].as_str().ok_or("A latex segment requires an expression.")?.trim();
            if expression.is_empty() { continue; }
            let id = format!("math_{counter}");
            counter += 1;
            let paragraph_id = Some(uuid(&latex["id"], "latex.id")?);
            append(&mut root, heading, Node::new(id, paragraph_id, ["$$", expression, "$$"].concat(), true), false);
        }
    }
    Ok(root)
}
