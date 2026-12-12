//! The permissive line grammar used by TopologyCodeCodec.swift.
use super::model::Draft;
use uuid::Uuid;

pub(super) fn identifier(raw: &str) -> String {
    raw.trim()
        .chars()
        .filter(|ch| ch.is_alphanumeric() || *ch == '_' || *ch == '-')
        .collect()
}

pub(super) fn escape(value: &str) -> String {
    value.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', " ")
}

fn read_quoted(input: &str) -> Option<(String, usize)> {
    if !input.starts_with('"') {
        return None;
    }
    let mut result = String::new();
    let mut escaped = false;
    for (offset, ch) in input[1..].char_indices() {
        if escaped {
            result.push(ch);
            escaped = false;
        } else if ch == '\\' {
            escaped = true;
        } else if ch == '"' {
            return Some((result, offset + 2));
        } else {
            result.push(ch);
        }
    }
    Some((result, input.len()))
}

pub(super) fn quoted(input: &str) -> Option<String> {
    let start = input.find('"')?;
    read_quoted(&input[start..]).map(|(text, _)| text)
}

pub(super) fn strip_comment(input: &str) -> &str {
    let mut in_quotes = false;
    let mut escaped = false;
    let mut bracket_depth = 0usize;
    let mut previous = None;
    for (offset, ch) in input.char_indices() {
        if escaped {
            escaped = false;
        } else if ch == '\\' && in_quotes {
            escaped = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if !in_quotes {
            match ch {
                '[' => bracket_depth += 1,
                ']' => bracket_depth = bracket_depth.saturating_sub(1),
                '/' if input[offset..].starts_with("//") => return &input[..offset],
                '#' if bracket_depth == 0
                    && previous.is_none_or(char::is_whitespace) =>
                {
                    return &input[..offset];
                }
                _ => {}
            }
        }
        previous = Some(ch);
    }
    input
}

fn bracket_end(input: &str) -> Option<usize> {
    let mut in_quotes = false;
    let mut escaped = false;
    for (offset, ch) in input.char_indices() {
        if escaped {
            escaped = false;
        } else if ch == '\\' && in_quotes {
            escaped = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if ch == ']' && !in_quotes {
            return Some(offset);
        }
    }
    None
}

fn split_attributes(input: &str) -> Vec<&str> {
    let mut result = Vec::new();
    let mut start = 0;
    let mut in_quotes = false;
    let mut escaped = false;
    for (offset, ch) in input.char_indices() {
        if escaped {
            escaped = false;
        } else if ch == '\\' && in_quotes {
            escaped = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if ch == ',' && !in_quotes {
            result.push(&input[start..offset]);
            start = offset + 1;
        }
    }
    if start < input.len() {
        result.push(&input[start..]);
    }
    result
}

pub(super) fn node_declaration(input: &str) -> Option<Draft> {
    let input = input.trim_start();
    let code_len = input
        .char_indices()
        .find(|(_, ch)| !(ch.is_alphanumeric() || *ch == '_' || *ch == '-'))
        .map_or(input.len(), |(offset, _)| offset);
    if code_len == 0 {
        return None;
    }
    let code = input[..code_len].to_owned();
    let mut draft = Draft { title: code.clone(), code, ..Draft::default() };
    let mut rest = input[code_len..].trim_start();
    if let Some((title, consumed)) = read_quoted(rest) {
        draft.title = title;
        rest = rest[consumed..].trim_start();
    }
    while !rest.is_empty() {
        if let Some(after_at) = rest.strip_prefix('@') {
            let Some(body) = after_at.trim_start().strip_prefix('(') else {
                break;
            };
            let Some(end) = body.find(')') else { break };
            let coordinates: Vec<_> = body[..end].split(',').filter(|part| !part.is_empty()).map(str::trim).collect();
            let parsed = match coordinates.as_slice() {
                [x, y] => x.parse::<f64>().ok().zip(y.parse::<f64>().ok()),
                _ => None,
            };
            if let Some((x, y)) = parsed.filter(|(x, y)| x.is_finite() && y.is_finite()) {
                draft.x = Some(x);
                draft.y = Some(y);
            }
            rest = body[end + 1..].trim_start();
        } else if let Some(body) = rest.strip_prefix('[') {
            let Some(end) = bracket_end(body) else { break };
            for raw in split_attributes(&body[..end]) {
                let item = raw.trim();
                let lower = item.to_lowercase();
                if lower == "map-note" || lower.starts_with("map-note:") {
                    draft.detached = true;
                } else if let Some((key, raw_value)) = item.split_once(':') {
                    let value = quoted(raw_value).unwrap_or_else(|| raw_value.trim().to_owned());
                    match key.trim().to_lowercase().as_str() {
                        "color" => draft.color = Some(value),
                        "note" => draft.note_title = Some(value),
                        "note-id" => {
                            draft.note_id = Uuid::parse_str(&value)
                                .ok()
                                .map(|id| id.to_string().to_uppercase());
                        }
                        _ => {}
                    }
                }
            }
            rest = body[end + 1..].trim_start();
        } else {
            break;
        }
    }
    Some(draft)
}

const CONNECTORS: [(&str, &str, &str); 7] = [
    ("<-.->", "dashed", "bidirectional"),
    ("-.->", "dashed", "directed"),
    ("-.-", "dashed", "undirected"),
    ("<->", "solid", "bidirectional"),
    ("-->", "solid", "directed"),
    ("->", "solid", "directed"),
    ("--", "solid", "undirected"),
];

pub(super) fn starts_edge(rest: &str) -> bool {
    let first = rest.split_whitespace().next().unwrap_or("");
    CONNECTORS.iter().any(|(token, _, _)| first == *token)
}

/// Match only outside inline titles. A quoted arrow in either endpoint or
/// the edge label must never override the actual connector.
pub(super) fn connector(input: &str) -> Option<(usize, usize, &'static str, &'static str)> {
    let mut depth = 0usize;
    let mut in_quotes = false;
    let mut escaped = false;
    let mut compact = None;
    for (offset, ch) in input.char_indices() {
        if escaped {
            escaped = false;
        } else if ch == '\\' && in_quotes {
            escaped = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if !in_quotes {
            match ch {
                '[' => depth += 1,
                ']' => depth = depth.saturating_sub(1),
                ':' if depth == 0 => break,
                '<' | '-' if depth == 0 => {
                    let suffix = &input[offset..];
                    if let Some(&(token, style, arrow)) = CONNECTORS.iter()
                        .find(|(token, _, _)| suffix.starts_with(*token))
                    {
                        let found = (offset, token.len(), style, arrow);
                        // '--' is also legal in identifiers. Prefer a delimited
                        // operator in exported code, retaining compact A--B.
                        if token != "--" || (input[..offset].ends_with(char::is_whitespace)
                            && suffix[token.len()..].starts_with(char::is_whitespace))
                        {
                            return Some(found);
                        }
                        compact.get_or_insert(found);
                    }
                }
                _ => {}
            }
        }
    }
    compact
}

pub(super) fn endpoint(raw: &str) -> Option<(String, Option<String>)> {
    let input = raw.trim();
    if let Some((prefix, inside)) = input.split_once('[')
        .and_then(|(prefix, inside)| inside.strip_suffix(']').map(|inside| (prefix, inside)))
    {
        let code = identifier(prefix);
        let label = quoted(inside).unwrap_or_else(|| inside.trim().to_owned());
        return (!code.is_empty()).then_some((code, Some(label)));
    }
    let code = identifier(input);
    (!code.is_empty()).then_some((code, None))
}

pub(super) fn target_and_label(input: &str) -> (&str, String) {
    let mut in_quotes = false;
    let mut escaped = false;
    let mut depth = 0usize;
    for (offset, ch) in input.char_indices() {
        if escaped {
            escaped = false;
        } else if ch == '\\' && in_quotes {
            escaped = true;
        } else if ch == '"' {
            in_quotes = !in_quotes;
        } else if !in_quotes {
            match ch {
                '[' => depth += 1,
                ']' => depth = depth.saturating_sub(1),
                ':' if depth == 0 => {
                    let label = input[offset + 1..].trim();
                    return (
                        input[..offset].trim(),
                        quoted(label).unwrap_or_else(|| label.to_owned()),
                    );
                }
                _ => {}
            }
        }
    }
    (input, String::new())
}
