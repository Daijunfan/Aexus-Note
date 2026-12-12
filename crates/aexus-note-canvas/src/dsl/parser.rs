use super::model::{self, Boundary, Diagnostic, Document, Edge, Group, Page, Rect, Summary};
use super::{statements, syntax};
use std::collections::{HashMap, HashSet};

enum Scope { Page(String), Vertex(String) }
struct Block { scope: Scope, line: usize, column: usize }

struct Parser {
    document: Document,
    diagnostics: Vec<Diagnostic>,
    saw_header: bool,
    has_kind: bool,
    implicit_page: bool,
    current_page: String,
    last_node: Option<String>,
    indent: Vec<(usize, String)>,
    blocks: Vec<Block>,
    vertices: HashMap<String, usize>,
    edge_ids: HashSet<String>,
    boundary_ids: HashSet<String>,
    summary_ids: HashSet<String>,
    page_ids: HashSet<String>,
    cells_by_page: HashMap<String, HashSet<String>>,
    aliases_by_page: HashMap<String, HashSet<String>>,
    edge_refs: Vec<(Edge, usize, usize)>,
    boundary_refs: Vec<(Boundary, usize, usize)>,
    summary_refs: Vec<(Summary, usize, usize)>,
    next_node: usize,
    next_edge: usize,
}

impl Parser {
    fn new() -> Self {
        Self {
            document: Document { pages: Vec::new(), ..Document::default() },
            diagnostics: Vec::new(), saw_header: false, has_kind: false, implicit_page: false,
            current_page: "page-1".into(), last_node: None, indent: Vec::new(), blocks: Vec::new(),
            vertices: HashMap::new(), edge_ids: HashSet::new(), boundary_ids: HashSet::new(),
            summary_ids: HashSet::new(), page_ids: HashSet::new(), cells_by_page: HashMap::new(),
            aliases_by_page: HashMap::new(), edge_refs: Vec::new(), boundary_refs: Vec::new(),
            summary_refs: Vec::new(), next_node: 0, next_edge: 0,
        }
    }

    fn diagnostic(&mut self, line: usize, column: usize, message: impl Into<String>) {
        self.diagnostics.push(Diagnostic::new(line, column, message));
    }

    fn vertex(&mut self, id: &str, line: usize, column: usize) {
        if let Some(first) = self.vertices.get(id) {
            self.diagnostic(line, column, format!("Duplicate identifier '{id}' (already defined on line {first})."));
        } else {
            self.vertices.insert(id.to_owned(), line);
        }
    }

    fn cell(&mut self, id: &str, page: &str, line: usize, column: usize) {
        if id.is_empty() || matches!(id, "0" | "1") || !self.cells_by_page.entry(page.to_owned()).or_default().insert(id.to_owned()) {
            self.diagnostic(line, column, format!("Invalid or duplicate Aexus Pad cell ID '{id}' on page '{page}'."));
        }
    }

    fn next_node_id(&mut self) -> String {
        loop {
            self.next_node += 1;
            let id = format!("n{}", self.next_node);
            if !self.vertices.contains_key(&id) { return id; }
        }
    }

    fn next_edge_id(&mut self) -> String {
        loop {
            self.next_edge += 1;
            let id = format!("e{}", self.next_edge);
            if !self.edge_ids.contains(&id) { return id; }
        }
    }

    fn ensure_page(&mut self, id: &str, name: &str) {
        if self.page_ids.insert(id.to_owned()) {
            self.document.pages.push(Page { id: id.to_owned(), name: name.to_owned(), index: self.document.pages.len() });
        }
    }

    fn ensure_implicit_page(&mut self) {
        if self.blocks.is_empty() {
            self.implicit_page = true;
            self.ensure_page("page-1", "Page-1");
        }
    }

    fn parent_id(&self) -> Option<String> {
        self.blocks.iter().rev().find_map(|block| match &block.scope {
            Scope::Vertex(id) => Some(id.clone()), Scope::Page(_) => None,
        })
    }

    fn page_id(&self) -> String {
        self.blocks.iter().rev().find_map(|block| match &block.scope {
            Scope::Page(id) => Some(id.clone()), Scope::Vertex(_) => None,
        }).unwrap_or_else(|| self.current_page.clone())
    }

    fn header(&mut self, text: &str, line: usize, column: usize) -> syntax::Parsed<()> {
        let Some((key, raw)) = text.split_once(':') else { return Ok(()); };
        let value = syntax::unquote(raw.trim(), line, column)?;
        match key.trim() {
            "kind" => {
                let kind = value.to_lowercase();
                if matches!(kind.as_str(), "mindmap" | "diagram") {
                    self.document.kind = kind;
                    self.has_kind = true;
                } else {
                    self.diagnostic(line, column, format!("Invalid kind '{value}'. Expected 'mindmap' or 'diagram'."));
                }
            }
            "title" => self.document.title = if value.is_empty() { "Untitled Canvas".into() } else { value },
            "direction" => {
                let direction = value.to_uppercase();
                if matches!(direction.as_str(), "LR" | "TB" | "RL" | "BT") {
                    self.document.direction = direction;
                } else {
                    self.diagnostic(line, column, format!("Invalid direction '{value}'. Expected LR, TB, RL, or BT."));
                }
            }
            "structure" => self.document.structure = model::structure(&value),
            "theme" if !value.is_empty() => self.document.theme_id = value,
            "lineStyle" if !value.is_empty() => self.document.line_style_raw = value,
            "branchColor" if !value.is_empty() => self.document.branch_color_mode_raw = value,
            "numbering" if !value.is_empty() => self.document.numbering_style_raw = value,
            _ => {}
        }
        Ok(())
    }

    fn mindmap(&mut self, text: &str, indent: usize, line: usize, column: usize) -> syntax::Parsed<()> {
        if let Some(after_marker) = text.strip_prefix('>') {
            let index = self.last_node.as_ref().and_then(|id| self.document.nodes.iter().position(|node| &node.id == id));
            let Some(index) = index else {
                let prefix = if text.starts_with(">>") { "Quote line '>>'" } else { "Note line '>'" };
                return Err(Diagnostic::new(line, column, format!("{prefix} must follow a topic node.")));
            };
            if let Some(rest) = after_marker.strip_prefix('>') {
                let (body, raw_attrs) = syntax::split_trailing_attributes(rest.trim(), line, column)?;
                self.document.nodes[index].quote_text = Some(syntax::unquote(body, line, column)?);
                if let Some(attrs) = raw_attrs {
                    if let Some(page) = syntax::parse_attributes(attrs, line, column)?.integer("page") {
                        self.document.nodes[index].source_page_index = Some(page.max(0));
                    }
                }
            } else {
                let note = after_marker.trim();
                let node = &mut self.document.nodes[index];
                if !node.note_text.is_empty() { node.note_text.push('\n'); }
                node.note_text.push_str(note);
            }
        } else if text.starts_with("- ") || text == "-" {
            let parsed = syntax::topic(text[1..].trim(), false, line, column)?;
            let parent = if self.indent.is_empty() {
                if indent != 0 { return Err(Diagnostic::new(line, column, "Root topic must start at column 1 without leading indentation.")); }
                None
            } else if self.indent.last().is_some_and(|top| indent > top.0) {
                self.indent.last().map(|top| top.1.clone())
            } else {
                if !self.indent.iter().any(|level| level.0 == indent) {
                    return Err(Diagnostic::new(line, column, format!("Inconsistent indentation at column {column}: does not match any active sibling indentation level.")));
                }
                while self.indent.last().is_some_and(|level| level.0 >= indent) { self.indent.pop(); }
                if let Some(parent) = self.indent.last() {
                    Some(parent.1.clone())
                } else if indent == 0 {
                    None
                } else {
                    return Err(Diagnostic::new(line, column, format!("Inconsistent indentation at column {column}.")));
                }
            };
            let id = parsed.attrs.value("id").filter(|id| !id.trim().is_empty()).unwrap_or_else(|| self.next_node_id());
            self.vertex(&id, line, column);
            self.document.nodes.push(statements::node(id.clone(), parent, parsed.title, false, None, parsed.attrs));
            self.indent.push((indent, id.clone()));
            self.last_node = Some(id);
        } else if let Some(rest) = text.strip_prefix("floating ") {
            let parsed = syntax::topic(rest.trim(), true, line, column)?;
            let id = parsed.attrs.value("id").filter(|id| !id.trim().is_empty()).unwrap_or_else(|| self.next_node_id());
            self.vertex(&id, line, column);
            let title = if parsed.title.is_empty() { "Floating Topic".into() } else { parsed.title };
            let mut node = statements::node(id.clone(), None, title, true, None, parsed.attrs);
            if node.frame.is_none() { node.frame = Some(Rect::new(280.0, -140.0, 160.0, 48.0)); }
            self.document.nodes.push(node);
            self.indent = vec![(indent, id.clone())];
            self.last_node = Some(id);
        } else if text.starts_with("boundary ") {
            self.last_node = None;
            let boundary = statements::boundary(text, line, column)?;
            if !self.boundary_ids.insert(boundary.id.clone()) {
                self.diagnostic(line, column, format!("Duplicate boundary identifier '{}'.", boundary.id));
            } else {
                self.boundary_refs.push((boundary.clone(), line, column));
                self.document.boundaries.push(boundary);
            }
        } else if text.starts_with("summary ") {
            self.last_node = None;
            let summary = statements::summary(text, line, column)?;
            if !self.summary_ids.insert(summary.id.clone()) {
                self.diagnostic(line, column, format!("Duplicate summary identifier '{}'.", summary.id));
            } else {
                self.summary_refs.push((summary.clone(), line, column));
                self.document.summaries.push(summary);
            }
        } else if text.starts_with("link ") {
            self.last_node = None;
            let default_id = self.next_edge_id();
            let edge = statements::edge(text, "link", default_id, None, line, column, true)?;
            self.add_edge(edge, line, column, "link");
        } else {
            self.diagnostic(line, column, format!("Unrecognized mindmap statement '{text}'."));
        }
        Ok(())
    }

    fn add_edge(&mut self, edge: Edge, line: usize, column: usize, keyword: &str) {
        if !self.edge_ids.insert(edge.id.clone()) {
            self.diagnostic(line, column, format!("Duplicate {keyword} identifier '{}'.", edge.id));
        } else {
            self.edge_refs.push((edge.clone(), line, column));
            self.document.edges.push(edge);
        }
    }

    fn diagram(&mut self, text: &str, line: usize, column: usize) -> syntax::Parsed<()> {
        if text.starts_with("page ") {
            if !self.blocks.is_empty() {
                return Err(Diagnostic::new(line, column, "'page' blocks cannot be nested inside another block."));
            }
            let parsed = syntax::container(text, "page", line, column)?;
            if !parsed.has_brace { return Err(Diagnostic::new(line, column, "Expected '{' at end of 'page' declaration.")); }
            self.ensure_page(&parsed.id, &parsed.label);
            self.current_page.clone_from(&parsed.id);
            self.blocks.push(Block { scope: Scope::Page(parsed.id), line, column });
        } else if text.starts_with("group ") {
            self.ensure_implicit_page();
            let parsed = syntax::container(text, "group", line, column)?;
            if !parsed.has_brace { return Err(Diagnostic::new(line, column, "Expected '{' at end of 'group' declaration.")); }
            let page = self.page_id();
            self.vertex(&parsed.id, line, column);
            self.cell(parsed.attrs.get("cellId").unwrap_or(&parsed.id), &page, line, column);
            self.aliases_by_page.entry(page.clone()).or_default().insert(parsed.id.clone());
            self.document.groups.push(Group {
                id: parsed.id.clone(), parent_group_id: self.parent_id(), label: parsed.label,
                linked_note_id: statements::uuid(parsed.attrs.get("noteId")), linked_note_title: parsed.attrs.value("note"),
                frame: statements::frame(&parsed.attrs),
                fill_hex: parsed.attrs.value("fill").or_else(|| parsed.attrs.value("fillColor")),
                stroke_hex: parsed.attrs.value("stroke").or_else(|| parsed.attrs.value("strokeColor")),
                style_raw: parsed.attrs.value("style"), page_id: Some(page), cell_id: parsed.attrs.value("cellId"),
            });
            self.blocks.push(Block { scope: Scope::Vertex(parsed.id), line, column });
        } else if text.starts_with("node ") {
            self.ensure_implicit_page();
            let parsed = syntax::container(text, "node", line, column)?;
            let page = self.page_id();
            self.vertex(&parsed.id, line, column);
            self.cell(parsed.attrs.get("cellId").unwrap_or(&parsed.id), &page, line, column);
            self.aliases_by_page.entry(page.clone()).or_default().insert(parsed.id.clone());
            self.document.nodes.push(statements::node(parsed.id.clone(), self.parent_id(), parsed.label, false, Some(page), parsed.attrs));
            if parsed.has_brace { self.blocks.push(Block { scope: Scope::Vertex(parsed.id), line, column }); }
        } else if text.starts_with("edge ") {
            self.ensure_implicit_page();
            let page = self.page_id();
            let default_id = self.next_edge_id();
            let mut edge = statements::edge(text, "edge", default_id, Some(page.clone()), line, column, false)?;
            edge.parent_id = self.parent_id();
            self.cell(edge.cell_id.as_deref().unwrap_or(&edge.id), &page, line, column);
            self.add_edge(edge, line, column, "edge");
        } else {
            self.diagnostic(line, column, format!("Unrecognized diagram statement '{text}'."));
        }
        Ok(())
    }

    fn finish(mut self) -> Result<Document, Vec<Diagnostic>> {
        if !self.saw_header { self.diagnostic(1, 1, "Missing required 'aexus-canvas v1' header."); }
        if !self.has_kind { self.diagnostic(1, 1, "Missing required 'kind: mindmap | diagram' header."); }
        for block in &self.blocks {
            self.diagnostics.push(Diagnostic::new(block.line, block.column, format!("Unclosed block '{{' opened at line {}:{}.", block.line, block.column)));
        }
        for (edge, line, column) in &self.edge_refs {
            for (name, id) in [("source", &edge.source_id), ("target", &edge.target_id)] {
                let exists = if let Some(page) = &edge.page_id {
                    self.aliases_by_page.get(page).is_some_and(|aliases| aliases.contains(id))
                } else {
                    self.vertices.contains_key(id)
                };
                if !exists {
                    self.diagnostics.push(Diagnostic::new(*line, *column, format!("Dangling edge/link {name} '{id}' does not match any declared node or group.")));
                }
            }
        }
        for (boundary, line, column) in &self.boundary_refs {
            if !boundary.root_node_id.is_empty() && !self.vertices.contains_key(&boundary.root_node_id) {
                self.diagnostics.push(Diagnostic::new(*line, *column, format!("Boundary root node '{}' does not exist.", boundary.root_node_id)));
            }
            for id in &boundary.node_ids {
                if !self.vertices.contains_key(id) {
                    self.diagnostics.push(Diagnostic::new(*line, *column, format!("Boundary references unknown node '{id}'.")));
                }
            }
        }
        for (summary, line, column) in &self.summary_refs {
            if !summary.parent_node_id.is_empty() && !self.vertices.contains_key(&summary.parent_node_id) {
                self.diagnostics.push(Diagnostic::new(*line, *column, format!("Summary parent node '{}' does not exist.", summary.parent_node_id)));
            }
            for id in &summary.target_node_ids {
                if !self.vertices.contains_key(id) {
                    self.diagnostics.push(Diagnostic::new(*line, *column, format!("Summary references unknown target node '{id}'.")));
                }
            }
        }
        if !self.diagnostics.is_empty() { return Err(self.diagnostics); }
        if self.document.kind == "mindmap" && self.document.nodes.is_empty() {
            return Err(vec![Diagnostic::new(1, 1, "Mindmap document must contain at least one root topic.")]);
        }
        for summary in &mut self.document.summaries {
            if summary.parent_node_id.is_empty() {
                if let Some(first) = summary.target_node_ids.first() {
                    summary.parent_node_id = self.document.nodes.iter().find(|node| &node.id == first)
                        .and_then(|node| node.parent_id.clone()).or_else(|| self.document.nodes.first().map(|node| node.id.clone())).unwrap_or_default();
                }
            }
        }
        for boundary in &mut self.document.boundaries {
            if boundary.root_node_id.is_empty() {
                boundary.root_node_id = boundary.node_ids.first().cloned().unwrap_or_default();
            }
        }
        if self.document.pages.is_empty() {
            self.document.pages.push(Page {
                id: "page-1".into(),
                name: if self.implicit_page { "Page-1".into() } else { self.document.title.clone() },
                index: 0,
            });
        }
        if self.document.kind == "mindmap" { self.document.nodes = model::build_tree(&self.document.nodes); }
        Ok(self.document)
    }
}

pub(super) fn parse(source: &str) -> Result<Document, Vec<Diagnostic>> {
    let source = source.replace("\r\n", "\n").replace('\r', "\n");
    let mut parser = Parser::new();
    for (index, raw) in source.split('\n').enumerate() {
        let line = index + 1;
        let indent: usize = raw.chars().take_while(|ch| matches!(ch, ' ' | '\t')).map(|ch| if ch == '\t' { 2 } else { 1 }).sum();
        let column = indent + 1;
        let text = raw.trim();
        if text.is_empty() || text.starts_with("//") || text.starts_with("%%") { continue; }
        if !parser.saw_header {
            parser.saw_header = true;
            if text == "aexus-canvas v1" { continue; }
            parser.diagnostic(line, column, format!("Expected 'aexus-canvas v1' header before '{text}'."));
        }
        if parser.blocks.is_empty() && parser.indent.is_empty()
            && ["kind:", "title:", "direction:", "structure:", "theme:", "lineStyle:", "branchColor:", "numbering:"].iter().any(|key| text.starts_with(key)) {
            if let Err(error) = parser.header(text, line, column) { parser.diagnostics.push(error); }
            continue;
        }
        if !parser.has_kind {
            parser.diagnostic(line, column, "Missing 'kind: mindmap | diagram' header before body statement.");
            parser.document.kind = if text.starts_with('-') || text.starts_with("floating ") { "mindmap" } else { "diagram" }.into();
            parser.has_kind = true;
            continue;
        }
        if text == "}" {
            if parser.blocks.pop().is_none() {
                parser.diagnostic(line, column, "Unexpected closing brace '}' with no matching opening block.");
            }
            continue;
        }
        let result = if parser.document.kind == "mindmap" {
            parser.mindmap(text, indent, line, column)
        } else {
            parser.diagram(text, line, column)
        };
        if let Err(error) = result { parser.diagnostics.push(error); }
    }
    parser.finish()
}
