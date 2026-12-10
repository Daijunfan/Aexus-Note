use super::model::Diagnostic;
use std::collections::BTreeMap;

pub(super) type Parsed<T> = Result<T, Diagnostic>;

#[derive(Default)]
pub(super) struct Attributes {
    pub single: BTreeMap<String, String>,
    pub labels: Vec<String>,
}

impl Attributes {
    pub fn get(&self, key: &str) -> Option<&str> { self.single.get(key).map(String::as_str) }
    pub fn value(&self, key: &str) -> Option<String> { self.single.get(key).cloned() }
    pub fn flag(&self, key: &str, fallback: bool) -> bool {
        self.get(key).map(|value| value.eq_ignore_ascii_case("true") || value == "1").unwrap_or(fallback)
    }
    pub fn number(&self, key: &str) -> Option<f64> { self.get(key).and_then(|value| value.parse().ok()) }
    pub fn integer(&self, key: &str) -> Option<i64> { self.get(key).and_then(|value| value.parse().ok()) }
}

pub(super) struct Topic {
    pub title: String,
    pub attrs: Attributes,
}

pub(super) struct Container {
    pub id: String,
    pub label: String,
    pub attrs: Attributes,
    pub has_brace: bool,
}

pub(super) fn unquote_prefix(text: &str, line: usize, column: usize) -> Parsed<(String, &str)> {
    if !text.starts_with('"') {
        return Err(Diagnostic::new(line, column, "Expected opening quote '\"'."));
    }
    let mut value = String::new();
    let mut escaping = false;
    for (index, ch) in text.char_indices().skip(1) {
        if escaping {
            value.push(match ch { 'n' => '\n', 't' => '\t', other => other });
            escaping = false;
        } else if ch == '\\' {
            escaping = true;
        } else if ch == '"' {
            return Ok((value, &text[index + ch.len_utf8()..]));
        } else {
            value.push(ch);
        }
    }
    Err(Diagnostic::new(line, column, format!("Unclosed string literal starting at line {line}.")))
}

pub(super) fn unquote(raw: &str, line: usize, column: usize) -> Parsed<String> {
    if raw.starts_with('"') {
        unquote_prefix(raw, line, column).map(|result| result.0)
    } else {
        Ok(raw.to_owned())
    }
}

pub(super) fn split_trailing_attributes(input: &str, line: usize, column: usize) -> Parsed<(&str, Option<&str>)> {
    let trimmed = input.trim();
    if !trimmed.ends_with(']') { return Ok((trimmed, None)); }
    let chars: Vec<(usize, char)> = trimmed.char_indices().collect();
    let mut in_quotes = false;
    let mut escaping = false;
    let mut in_wiki = false;
    let mut depth = 0_i64;
    let mut open = None;
    let mut index = 0;
    while index < chars.len() {
        let (byte, ch) = chars[index];
        let next = chars.get(index + 1).map(|entry| entry.1);
        if in_wiki {
            if ch == ']' && next == Some(']') {
                in_wiki = false;
                index += 2;
            } else {
                index += 1;
            }
            continue;
        }
        if escaping {
            escaping = false;
        } else if ch == '\\' && in_quotes {
            escaping = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if !in_quotes {
            if depth > 0 && ch == '[' && next == Some('[') {
                in_wiki = true;
                index += 2;
                continue;
            } else if ch == '[' {
                if depth == 0 { open = Some(byte); }
                depth += 1;
            } else if ch == ']' {
                depth -= 1;
                if depth < 0 {
                    return Err(Diagnostic::new(line, column, "Unmatched ']' in attributes."));
                }
            }
        }
        index += 1;
    }
    if in_quotes { return Err(Diagnostic::new(line, column, "Unclosed quote inside attribute list.")); }
    if in_wiki { return Err(Diagnostic::new(line, column, "Unclosed '[[...]]' reference inside attribute list.")); }
    match open {
        Some(open) if depth == 0 => Ok((trimmed[..open].trim(), Some(trimmed[open + 1..trimmed.len() - 1].trim()))),
        _ => Err(Diagnostic::new(line, column, "Unbalanced '[' / ']' in attribute list.")),
    }
}

fn split_parts(raw: &str, separator: char) -> Vec<&str> {
    if !raw.contains(separator) { return if raw.is_empty() { Vec::new() } else { vec![raw] }; }
    let chars: Vec<(usize, char)> = raw.char_indices().collect();
    let mut result = Vec::new();
    let mut start = 0;
    let mut index = 0;
    let mut in_quotes = false;
    let mut in_wiki = false;
    let mut bracket_depth = 0_usize;
    while index < chars.len() {
        let (byte, ch) = chars[index];
        let next = chars.get(index + 1).map(|entry| entry.1);
        if in_wiki {
            if ch == ']' && next == Some(']') {
                in_wiki = false;
                index += 2;
                continue;
            }
        } else if in_quotes {
            if ch == '\\' && next.is_some() { index += 2; continue; }
            if ch == '"' { in_quotes = false; }
        } else if ch == '"' {
            in_quotes = true;
        } else if ch == '[' {
            if next == Some('[') { in_wiki = true; index += 2; continue; }
            bracket_depth += 1;
        } else if ch == ']' {
            bracket_depth = bracket_depth.saturating_sub(1);
        } else if ch == separator && bracket_depth == 0 {
            result.push(&raw[start..byte]);
            start = byte + ch.len_utf8();
        }
        index += 1;
    }
    if start < raw.len() { result.push(&raw[start..]); }
    result
}

fn parse_pair(raw: &str, line: usize, column: usize) -> Parsed<(String, String)> {
    let item = raw.trim();
    if matches!(item, "dashed" | "collapsed" | "milestone") {
        return Ok((item.to_owned(), "true".into()));
    }
    let mut in_quotes = false;
    let mut escaping = false;
    let mut separator = None;
    for (index, ch) in item.char_indices() {
        if escaping { escaping = false; continue; }
        if ch == '\\' && in_quotes { escaping = true; continue; }
        if ch == '"' { in_quotes = !in_quotes; continue; }
        if !in_quotes && matches!(ch, ':' | '=') { separator = Some(index); break; }
    }
    let Some(separator) = separator else {
        return Err(Diagnostic::new(line, column, format!("Expected 'key:value' or 'key=value' attribute in '{item}'.")));
    };
    let key = item[..separator].trim().to_owned();
    let raw_value = item[separator + 1..].trim();
    let value = if raw_value.starts_with('"') {
        unquote_prefix(raw_value, line, column)?.0
    } else if raw_value.starts_with("[[") && raw_value.ends_with("]]") && raw_value.len() >= 4 {
        raw_value[2..raw_value.len() - 2].to_owned()
    } else {
        raw_value.to_owned()
    };
    Ok((key, value))
}

pub(super) fn parse_attributes(raw: &str, line: usize, column: usize) -> Parsed<Attributes> {
    let mut result = Attributes::default();
    for part in split_parts(raw, ',') {
        let item = part.trim();
        if item.is_empty() { continue; }
        if item.contains('|') && !item.starts_with("style:") && !item.starts_with("style=") {
            let subparts = split_parts(item, '|');
            if subparts.len() > 1 {
                for sub in subparts {
                    let (key, value) = parse_pair(sub, line, column)?;
                    if matches!(key.as_str(), "tag" | "label") { result.labels.push(value.clone()); }
                    result.single.insert(key, value);
                }
                continue;
            }
        }
        let (key, value) = parse_pair(item, line, column)?;
        match key.as_str() {
            "tag" | "label" => result.labels.push(value),
            "tags" | "labels" => result.labels.extend(value.split(',').map(str::trim).filter(|part| !part.is_empty()).map(str::to_owned)),
            _ => { result.single.insert(key, value); }
        }
    }
    Ok(result)
}

pub(super) fn optional_attributes(raw: Option<&str>, line: usize, column: usize) -> Parsed<Attributes> {
    raw.map(|attrs| parse_attributes(attrs, line, column)).unwrap_or_else(|| Ok(Attributes::default()))
}

pub(super) fn topic(rest: &str, floating: bool, line: usize, column: usize) -> Parsed<Topic> {
    let (head, mut raw_attrs) = split_trailing_attributes(rest, line, column)?;
    let title = if head.starts_with('"') {
        let (title, remainder) = unquote_prefix(head, line, column)?;
        if !floating && !remainder.trim().is_empty() {
            return Err(Diagnostic::new(line, column, format!("Unexpected tokens '{remainder}' after quoted topic title.")));
        }
        title
    } else if let Some(suffix) = raw_attrs.filter(|suffix| likely_title_suffix(suffix)) {
        raw_attrs = None;
        if head.is_empty() { format!("[{suffix}]") } else { format!("{head} [{suffix}]") }
    } else {
        head.to_owned()
    };
    if !floating && title.is_empty() { return Err(Diagnostic::new(line, column, "Topic title cannot be empty.")); }
    Ok(Topic { title, attrs: optional_attributes(raw_attrs, line, column)? })
}

fn likely_title_suffix(raw: &str) -> bool {
    let trimmed = raw.trim();
    !trimmed.is_empty() && !trimmed.contains([':', '=', ','])
        && !matches!(trimmed.to_lowercase().as_str(), "dashed" | "collapsed" | "milestone")
}

pub(super) fn container(text: &str, keyword: &str, line: usize, column: usize) -> Parsed<Container> {
    let mut rest = text[keyword.len()..].trim();
    let has_brace = rest.ends_with('{');
    if has_brace { rest = rest[..rest.len() - 1].trim(); }
    let (id, after_id) = if rest.starts_with('"') {
        let (id, remainder) = unquote_prefix(rest, line, column)?;
        (id, remainder.trim())
    } else {
        let Some(space) = rest.find(char::is_whitespace) else {
            return Err(Diagnostic::new(line, column, format!("Expected '{keyword} <id> \"Label\" {{'.")));
        };
        (rest[..space].to_owned(), rest[space..].trim())
    };
    let (head, raw_attrs) = split_trailing_attributes(after_id, line, column)?;
    let label = unquote(head, line, column)?;
    Ok(Container {
        label: if label.is_empty() { id.clone() } else { label },
        id, attrs: optional_attributes(raw_attrs, line, column)?, has_brace,
    })
}

pub(super) fn diagram_node(text: &str, line: usize, column: usize) -> Parsed<Container> {
    let rest = text["node ".len()..].trim();
    let Some(space) = rest.find(char::is_whitespace) else {
        return Err(Diagnostic::new(line, column, "Expected 'node <id> \"Label\" [...]'."));
    };
    let id = rest[..space].trim().to_owned();
    let (head, raw_attrs) = split_trailing_attributes(rest[space..].trim(), line, column)?;
    let label = unquote(head, line, column)?;
    Ok(Container {
        label: if label.is_empty() { id.clone() } else { label },
        id, attrs: optional_attributes(raw_attrs, line, column)?, has_brace: false,
    })
}

pub(super) fn escape(raw: &str) -> String {
    raw.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n").replace('\t', "\\t")
}

pub(super) fn identifier(raw: &str) -> String {
    let cleaned: String = raw.chars().map(|ch| if ch.is_alphanumeric() || "_-.:".contains(ch) { ch } else { '_' }).collect();
    if cleaned.is_empty() { "id".into() } else { cleaned }
}

pub(super) fn number(value: f64) -> String {
    if !value.is_finite() || value == 0.0 { return "0".into(); }
    if value.fract() == 0.0 { format!("{value:.0}") } else { format!("{value:.2}") }
}
