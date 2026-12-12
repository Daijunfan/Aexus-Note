use super::{entities::Entities, exact_integer, syntax::xml_characters, title, ParsedPreview, PreviewBox};
use quick_xml::{events::{BytesStart, Event}, Reader};

type Attributes = Vec<(String, String)>;

struct Vertex {
    id: String,
    parent: Option<String>,
    label: String,
    style: String,
}

#[derive(Default)]
struct Delegate {
    parsed: ParsedPreview,
    finished_first_page: bool,
    pending_id: Option<String>,
    pending_label: Option<String>,
    active_vertex: Option<Vertex>,
}

fn attr<'a>(attributes: &'a Attributes, name: &str) -> Option<&'a str> {
    attributes.iter().find(|(key, _)| key == name).map(|(_, value)| value.as_str())
}

fn number(attributes: &Attributes, name: &str) -> f64 {
    attr(attributes, name).and_then(super::number::parse).unwrap_or(0.0)
}

fn representable(origin: f64, extent: f64) -> bool {
    exact_integer(extent.trunc())
        && exact_integer((origin - 24.0).floor())
        && exact_integer((origin + extent + 24.0).ceil())
}

fn style_value<'a>(key: &str, style: &'a str, fallback: &'a str, allow_none: bool) -> &'a str {
    style.split(';').filter_map(|part| part.trim_start_matches('=').split_once('=')).find_map(|(name, value)| {
        let value = value.trim();
        (name == key && !value.is_empty() && (allow_none || value != "none")).then_some(value)
    }).unwrap_or(fallback)
}

impl Delegate {
    fn start(&mut self, name: &str, attributes: &Attributes) {
        if self.finished_first_page {
            return;
        }
        match name {
            "UserObject" | "object" => {
                self.pending_id = attr(attributes, "id").map(str::to_owned);
                self.pending_label = attr(attributes, "label").map(str::to_owned);
            }
            "mxCell" => {
                let id = attr(attributes, "id").or(self.pending_id.as_deref()).unwrap_or("");
                if matches!(id, "0" | "1") {
                    return;
                }
                if attr(attributes, "vertex") == Some("1") {
                    self.active_vertex = Some(Vertex {
                        id: id.to_owned(),
                        parent: attr(attributes,"parent").map(str::to_owned),
                        label: self.pending_label.as_deref().or_else(|| attr(attributes, "value"))
                            .unwrap_or("").to_owned(),
                        style: attr(attributes, "style").unwrap_or("").to_owned(),
                    });
                } else if let (Some("1"), Some(source), Some(target)) = (
                    attr(attributes, "edge"),
                    attr(attributes, "source").filter(|value| !value.is_empty()),
                    attr(attributes, "target").filter(|value| !value.is_empty()),
                ) {
                    self.parsed.edges.push((source.to_owned(), target.to_owned()));
                }
            }
            "mxGeometry" => {
                let Some(vertex) = self.active_vertex.as_ref() else { return };
                if attr(attributes, "relative") == Some("1") {
                    return;
                }
                let x = number(attributes, "x");
                let y = number(attributes, "y");
                let width = number(attributes, "width");
                let height = number(attributes, "height");
                if !representable(x, width) || !representable(y, height) {
                    self.parsed.omitted_invalid_geometry = true;
                    return;
                }
                if width <= 8.0 || height <= 8.0 {
                    return;
                }
                let borderless = vertex.style.starts_with("text;") || vertex.style.contains(";text;");
                let fill = style_value("fillColor", &vertex.style, if borderless { "none" } else { "#EFF6FF" }, true);
                let stroke = style_value("strokeColor", &vertex.style, if borderless { "none" } else { "#2563EB" }, true);
                let font_color = style_value("fontColor", &vertex.style, if fill == "#1E293B" { "#FFFFFF" } else { "#0F172A" }, false);
                self.parsed.boxes.push(PreviewBox {
                    id: vertex.id.clone(),
                    parent: vertex.parent.clone(),
                    title: title::primary(&vertex.label),
                    fill: fill.to_owned(),
                    stroke: stroke.to_owned(),
                    font_color: font_color.to_owned(),
                    x, y, width, height,
                });
            }
            _ => {}
        }
    }

    fn end(&mut self, name: &str) {
        match name {
            "mxCell" => self.active_vertex = None,
            "UserObject" | "object" => {
                self.pending_id = None;
                self.pending_label = None;
            }
            "diagram" if !self.parsed.boxes.is_empty() => self.finished_first_page = true,
            _ => {}
        }
    }
}

fn element(start: &BytesStart<'_>, entities: &mut Entities) -> Option<(String, Attributes)> {
    let name = std::str::from_utf8(start.name().as_ref()).ok()?.to_owned();
    let mut attributes = Vec::new();
    for attribute in start.attributes() {
        let attribute = attribute.ok()?;
        let key = std::str::from_utf8(attribute.key.as_ref()).ok()?.to_owned();
        // XMLParser normalizes literal attribute whitespace before expanding
        // character references, which must retain their referenced character.
        let decoded = std::str::from_utf8(attribute.value.as_ref()).ok()?;
        let normalized = decoded.replace("\r\n", " ").replace(['\r', '\n', '\t'], " ");
        let value = entities.decode(&normalized)?.into_owned();
        if !xml_characters(&value) {
            return None;
        }
        attributes.push((key, value));
    }
    Some((name, attributes))
}

/// Match the native XML delegate rather than decoding the full Canvas document:
/// compressed page text is not expanded, and a parse failure retains prior boxes.
pub(super) fn collect(xml: &str) -> ParsedPreview {
    let xml = xml.strip_prefix('\u{FEFF}').unwrap_or(xml);
    let mut reader = Reader::from_str(xml);
    let mut entities = Entities::default();
    let mut offset = 0;
    reader.config_mut().check_comments = true;
    let mut delegate = Delegate::default();
    let mut depth = 0usize;
    let mut seen_root = false;
    let mut syntax = super::syntax::Guard::default();
    while let Ok(event) = reader.read_event() {
        if !syntax.accepts(&event) {
            break;
        }
        let start_offset = offset;
        offset = reader.buffer_position() as usize;
        match event {
            Event::DocType(_) => {
                let Some(raw) = xml.get(start_offset..offset) else { break };
                if entities.declare(raw).is_none() {
                    break;
                }
            }
            Event::Start(start) => {
                if depth == 0 && seen_root {
                    break;
                }
                let Some((name, attributes)) = element(&start, &mut entities) else { break };
                seen_root = true;
                depth += 1;
                delegate.start(&name, &attributes);
            }
            Event::Empty(start) => {
                if depth == 0 && seen_root {
                    break;
                }
                let Some((name, attributes)) = element(&start, &mut entities) else { break };
                seen_root = true;
                delegate.start(&name, &attributes);
                delegate.end(&name);
            }
            Event::End(end) => {
                if depth == 0 {
                    break;
                }
                let name = end.name();
                let Ok(name) = std::str::from_utf8(name.as_ref()) else { break };
                depth -= 1;
                delegate.end(name);
            }
            Event::Text(text) => {
                let Ok(raw) = std::str::from_utf8(text.as_ref()) else { break };
                let Some(value) = entities.decode(raw) else { break };
                if !xml_characters(&value)
                    || (depth == 0 && !value.chars().all(|character| matches!(character, ' ' | '\t' | '\n' | '\r')))
                {
                    break;
                }
            }
            Event::CData(text)
                if depth == 0 || !std::str::from_utf8(text.as_ref()).is_ok_and(xml_characters) =>
            {
                break;
            }
            Event::Eof => break,
            _ => {}
        }
    }
    let boxes = &mut delegate.parsed.boxes;
    if boxes.iter().any(|item| item.parent.as_deref().is_some_and(|parent| parent != "1")) {
        let order = crate::diagram_layout::parent_order(boxes.iter().map(|item| (item.id.as_str(),item.parent.as_deref())));
        let mut offsets = std::collections::HashMap::new();
        for (position,index) in order.iter().enumerate() {
            let item = &mut boxes[*index];
            if let Some((_,x,y)) = item.parent.as_ref().and_then(|id| offsets.get(id)) {
                item.x += x;
                item.y += y;
            }
            offsets.insert(item.id.clone(), (position,item.x,item.y));
        }
        boxes.sort_by_key(|item| offsets[&item.id].0);
    }
    delegate.parsed
}
