//! A small preserving DOM over quick-xml. Unchanged subtrees retain their original bytes.
use base64::{engine::general_purpose::STANDARD, Engine};
use flate2::read::{DeflateDecoder, ZlibDecoder};
use quick_xml::{events::{BytesStart, Event}, Reader};
use std::io::Read;
use std::ops::Range;
use std::sync::Arc;

const MAX_INFLATED_PAGE_BYTES: u64 = 8 * 1024 * 1024;
const MAX_XML_DEPTH: usize = 512;

#[derive(Clone, Debug)]
pub(super) enum Node {
    Element(Element),
    Text { raw: String, value: String },
    Raw(String),
}

impl Node {
    pub(super) fn xml(&self) -> String {
        match self {
            Self::Element(element) => element.xml(),
            Self::Text { raw, .. } | Self::Raw(raw) => raw.clone(),
        }
    }

    pub(super) fn element(&self) -> Option<&Element> {
        match self { Self::Element(element) => Some(element), _ => None }
    }
}

#[derive(Clone, Debug)]
struct OriginalSlice {
    source: Arc<str>,
    range: Range<usize>,
}

#[derive(Clone, Debug)]
pub(super) struct Element {
    pub name: String,
    pub attrs: Vec<(String, String)>,
    pub children: Vec<Node>,
    original: Option<OriginalSlice>,
}

impl Element {
    pub(super) fn new(name: &str) -> Self {
        Self { name: name.to_owned(), attrs: Vec::new(), children: Vec::new(), original: None }
    }

    pub(super) fn attr(&self, name: &str) -> Option<&str> {
        self.attrs.iter().find(|(key, _)| key == name).map(|(_, value)| value.as_str())
    }

    pub(super) fn set_attr(&mut self, name: &str, value: &str) {
        if self.attr(name) == Some(value) { return; }
        self.original = None;
        if let Some((_, existing)) = self.attrs.iter_mut().find(|(key, _)| key == name) {
            *existing = value.to_owned();
        } else {
            self.attrs.push((name.to_owned(), value.to_owned()));
        }
    }

    pub(super) fn remove_attr(&mut self, name: &str) {
        if self.attrs.iter().any(|(key, _)| key == name) {
            self.original = None;
            self.attrs.retain(|(key, _)| key != name);
        }
    }

    pub(super) fn child(&self, name: &str) -> Option<&Element> {
        self.children.iter().filter_map(Node::element).find(|child| child.name == name)
    }

    pub(super) fn set_children(&mut self, children: Vec<Node>) {
        self.original = None;
        self.children = children;
    }

    pub(super) fn text(&self) -> String {
        self.children.iter().map(|child| match child {
            Node::Text { value, .. } => value.clone(),
            Node::Element(element) => element.text(),
            Node::Raw(_) => String::new(),
        }).collect()
    }

    pub(super) fn xml(&self) -> String {
        if let Some(original) = &self.original { return original.source[original.range.clone()].to_owned(); }
        let mut out = format!("<{}", self.name);
        for (key, value) in &self.attrs {
            out.push_str(&format!(" {key}=\"{}\"", escape_attribute(value)));
        }
        if self.children.is_empty() {
            out.push_str("/>");
        } else {
            out.push('>');
            for child in &self.children { out.push_str(&child.xml()); }
            out.push_str(&format!("</{}>", self.name));
        }
        out
    }
}

#[derive(Clone, Debug)]
pub(super) struct Document {
    pub nodes: Vec<Node>,
}

impl Document {
    pub(super) fn root(&self) -> Result<&Element, String> {
        self.nodes.iter().find_map(Node::element).ok_or_else(|| "Empty XML document.".to_owned())
    }

    pub(super) fn replace_root(&mut self, replacement: Element) {
        if let Some(index) = self.nodes.iter().position(|node| node.element().is_some()) {
            self.nodes[index] = Node::Element(replacement);
        }
    }

    pub(super) fn xml(&self) -> String {
        self.nodes.iter().map(Node::xml).collect()
    }
}

fn attributes(start: &BytesStart<'_>, reader: &Reader<&[u8]>) -> Result<Vec<(String, String)>, String> {
    start.attributes().map(|attribute| {
        let attribute = attribute.map_err(|error| error.to_string())?;
        let key = std::str::from_utf8(attribute.key.as_ref()).map_err(|error| error.to_string())?;
        let value = attribute.decode_and_unescape_value(reader.decoder()).map_err(|error| error.to_string())?;
        Ok((key.to_owned(), value.into_owned()))
    }).collect()
}

pub(super) fn parse(xml: &str) -> Result<Document, String> {
    let xml = xml.strip_prefix('\u{feff}').unwrap_or(xml);
    if xml.trim().is_empty() { return Err("Empty Aexus Pad XML input.".to_owned()); }
    let source: Arc<str> = Arc::from(xml);
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);
    let mut stack: Vec<(usize, Element)> = Vec::new();
    let mut nodes = Vec::new();
    loop {
        let from = reader.buffer_position() as usize;
        let event = reader.read_event().map_err(|error| format!("Invalid Aexus Pad XML: {error}"))?;
        let to = reader.buffer_position() as usize;
        let raw = xml.get(from..to).ok_or_else(|| "Invalid XML byte boundary.".to_owned())?;
        let node = match event {
            Event::Start(start) => {
                if stack.len() >= MAX_XML_DEPTH { return Err("Aexus Pad XML nesting is too deep.".to_owned()); }
                let name = std::str::from_utf8(start.name().as_ref()).map_err(|error| error.to_string())?.to_owned();
                stack.push((from, Element { name, attrs: attributes(&start, &reader)?, children: Vec::new(), original: None }));
                None
            }
            Event::Empty(start) => {
                let name = std::str::from_utf8(start.name().as_ref()).map_err(|error| error.to_string())?.to_owned();
                Some(Node::Element(Element { name, attrs: attributes(&start, &reader)?, children: Vec::new(), original: Some(OriginalSlice { source: Arc::clone(&source), range: from..to }) }))
            }
            Event::End(_) => {
                let (begin, mut element) = stack.pop().ok_or_else(|| "Unexpected XML closing tag.".to_owned())?;
                element.original = Some(OriginalSlice { source: Arc::clone(&source), range: begin..to });
                Some(Node::Element(element))
            }
            Event::Text(text) => Some(Node::Text {
                raw: raw.to_owned(),
                value: text.unescape().map_err(|error| error.to_string())?.into_owned(),
            }),
            Event::CData(text) => Some(Node::Text {
                raw: raw.to_owned(),
                value: text.decode().map_err(|error| error.to_string())?.into_owned(),
            }),
            Event::Eof => break,
            _ => Some(Node::Raw(raw.to_owned())),
        };
        if let Some(node) = node {
            if let Some((_, parent)) = stack.last_mut() { parent.children.push(node); }
            else { nodes.push(node); }
        }
    }
    if !stack.is_empty() { return Err("Unclosed XML element.".to_owned()); }
    if nodes.iter().any(|node| matches!(node, Node::Text { value, .. } if !value.trim().is_empty())) {
        return Err("Text outside the XML root element.".to_owned());
    }
    if nodes.iter().filter(|node| node.element().is_some()).count() != 1 {
        return Err("Aexus Pad XML must have one root element.".to_owned());
    }
    Ok(Document { nodes })
}

pub(super) fn escape_attribute(value: &str) -> String {
    escape_text(value).replace('"', "&quot;").replace('\r', "&#13;").replace('\n', "&#10;").replace('\t', "&#9;")
}

pub(super) fn escape_text(value: &str) -> String {
    value.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn bounded_inflate(reader: impl Read) -> Result<String, String> {
    let mut bytes = Vec::new();
    reader.take(MAX_INFLATED_PAGE_BYTES + 1).read_to_end(&mut bytes).map_err(|error| error.to_string())?;
    if bytes.len() as u64 > MAX_INFLATED_PAGE_BYTES {
        return Err("Compressed Drawio page exceeds the 8 MiB limit.".to_owned());
    }
    let raw = String::from_utf8(bytes).map_err(|error| error.to_string())?;
    let decoded = urlencoding::decode(&raw).map(|value| value.into_owned()).unwrap_or(raw);
    let decoded = decoded.trim();
    if decoded.starts_with("<mxGraphModel") || decoded.starts_with("<root") {
        Ok(decoded.to_owned())
    } else {
        Err("Compressed Drawio page does not contain graph XML.".to_owned())
    }
}

pub(super) fn inflate_page(page: &Element) -> Result<String, String> {
    let payload: String = page.text().chars().filter(|character| !character.is_whitespace()).collect();
    if payload.is_empty() {
        return Err("Drawio page has no mxGraphModel or compressed payload.".to_owned());
    }
    let compressed = STANDARD.decode(payload).map_err(|error| format!("Invalid compressed Drawio page: {error}"))?;
    bounded_inflate(DeflateDecoder::new(compressed.as_slice()))
        .or_else(|_| bounded_inflate(ZlibDecoder::new(compressed.as_slice())))
}

pub(super) fn graph_model(page: &Element) -> Result<Element, String> {
    if page.name == "mxGraphModel" { return Ok(page.clone()); }
    if let Some(model) = page.child("mxGraphModel") { return Ok(model.clone()); }
    let document = parse(&inflate_page(page)?)?;
    let root = document.root()?.clone();
    if root.name == "root" {
        let mut model = Element::new("mxGraphModel");
        model.set_children(vec![Node::Element(root)]);
        Ok(model)
    } else if root.name == "mxGraphModel" { Ok(root) }
    else { Err("Compressed Drawio page has an invalid root.".to_owned()) }
}

pub(super) fn cell(element: &Element) -> Option<(&Element, &str)> {
    let inner = if element.name == "mxCell" { element } else { element.child("mxCell")? };
    let id = inner.attr("id").or_else(|| element.attr("id"))?;
    Some((inner, id))
}
