//! Local XML 1.0 lexical guards before preview delegate callbacks.
//! Grammar: https://www.w3.org/TR/REC-xml/ (productions 4, 4a, 5, 10, 14-17, 23-26, 80-81).
//! DTD contents, custom entity expansion and encoding conversion remain outside this guard.
use quick_xml::events::{BytesDecl, BytesPI, BytesStart, Event};

#[derive(Default)]
pub(super) struct Guard {
    seen_event: bool,
    seen_element: bool,
    seen_doctype: bool,
}

impl Guard {
    /// Call before dispatching each event. On false, stop parsing but retain any
    /// boxes already collected, matching the original XMLParser delegate.
    pub(super) fn accepts(&mut self, event: &Event<'_>) -> bool {
        let accepted = match event {
            Event::Start(start) | Event::Empty(start) => {
                self.seen_element = true;
                element(start)
            }
            Event::End(end) => std::str::from_utf8(end.name().as_ref()).is_ok_and(valid_name),
            Event::Decl(decl) => !self.seen_event && declaration(decl),
            Event::PI(instruction) => processing_instruction(instruction),
            Event::Text(text) => valid_bytes(text.as_ref())
                && !text.as_ref().windows(3).any(|part| part == b"]]>"),
            Event::Comment(text) => valid_bytes(text.as_ref())
                && !text.as_ref().windows(2).any(|part| part == b"--")
                && !text.as_ref().ends_with(b"-"),
            Event::CData(text) => valid_bytes(text.as_ref()),
            Event::DocType(text) => {
                let valid = !self.seen_element && !self.seen_doctype && valid_bytes(text.as_ref());
                self.seen_doctype = true;
                valid
            }
            Event::Eof => true,
        };
        self.seen_event = true;
        accepted
    }
}

fn name_start(character: char) -> bool {
    matches!(character,
        ':' | 'A'..='Z' | '_' | 'a'..='z'
        | '\u{C0}'..='\u{D6}' | '\u{D8}'..='\u{F6}' | '\u{F8}'..='\u{2FF}'
        | '\u{370}'..='\u{37D}' | '\u{37F}'..='\u{1FFF}' | '\u{200C}'..='\u{200D}'
        | '\u{2070}'..='\u{218F}' | '\u{2C00}'..='\u{2FEF}' | '\u{3001}'..='\u{D7FF}'
        | '\u{F900}'..='\u{FDCF}' | '\u{FDF0}'..='\u{FFFD}' | '\u{10000}'..='\u{EFFFF}'
    )
}

fn name_character(character: char) -> bool {
    name_start(character) || matches!(character,
        '-' | '.' | '0'..='9' | '\u{B7}' | '\u{300}'..='\u{36F}' | '\u{203F}'..='\u{2040}'
    )
}

pub(super) fn valid_name(value: &str) -> bool {
    let mut characters = value.chars();
    characters.next().is_some_and(name_start) && characters.all(name_character)
}

pub(super) fn xml_characters(value: &str) -> bool {
    value.chars().all(|character| matches!(character,
        '\t' | '\n' | '\r' | ' '..='\u{D7FF}' | '\u{E000}'..='\u{FFFD}' | '\u{10000}'..='\u{10FFFF}'
    ))
}

fn valid_bytes(value: &[u8]) -> bool {
    std::str::from_utf8(value).is_ok_and(xml_characters)
}

fn whitespace(value: u8) -> bool {
    matches!(value, b' ' | b'\t' | b'\r' | b'\n')
}

fn skip_space(bytes: &[u8], mut cursor: usize) -> usize {
    while bytes.get(cursor).is_some_and(|value| whitespace(*value)) {
        cursor += 1;
    }
    cursor
}

/// Keep values escaped here: a literal '<' is illegal, but '&lt;' is valid.
fn attributes(raw: &str) -> Option<Vec<(&str, &str)>> {
    let bytes = raw.as_bytes();
    let mut cursor = 0usize;
    let mut attributes: Vec<(&str, &str)> = Vec::new();
    while cursor < bytes.len() {
        if !whitespace(bytes[cursor]) {
            return None;
        }
        cursor = skip_space(bytes, cursor);
        if cursor == bytes.len() {
            break;
        }
        let key_start = cursor;
        while cursor < bytes.len() && !whitespace(bytes[cursor]) && bytes[cursor] != b'=' {
            cursor += 1;
        }
        let key = raw.get(key_start..cursor)?;
        if !valid_name(key) || attributes.iter().any(|(seen, _)| *seen == key) {
            return None;
        }
        cursor = skip_space(bytes, cursor);
        if bytes.get(cursor) != Some(&b'=') {
            return None;
        }
        cursor = skip_space(bytes, cursor + 1);
        let quote = *bytes.get(cursor)?;
        if !matches!(quote, b'\'' | b'"') {
            return None;
        }
        cursor += 1;
        let value_start = cursor;
        while cursor < bytes.len() && bytes[cursor] != quote {
            if bytes[cursor] == b'<' {
                return None;
            }
            cursor += 1;
        }
        if cursor == bytes.len() {
            return None;
        }
        let value = raw.get(value_start..cursor)?;
        if !xml_characters(value) {
            return None;
        }
        attributes.push((key, value));
        cursor += 1;
    }
    Some(attributes)
}

fn element(start: &BytesStart<'_>) -> bool {
    let qualified_name = start.name();
    let Ok(name) = std::str::from_utf8(qualified_name.as_ref()) else { return false };
    let Ok(raw) = std::str::from_utf8(start.attributes_raw()) else { return false };
    valid_name(name) && attributes(raw).is_some()
}

fn processing_instruction(instruction: &BytesPI<'_>) -> bool {
    let Ok(target) = std::str::from_utf8(instruction.target()) else { return false };
    valid_name(target) && !target.eq_ignore_ascii_case("xml")
        && valid_bytes(instruction.as_ref())
        && instruction.content().first().is_none_or(|value| whitespace(*value))
}

fn version(value: &str) -> bool {
    value.strip_prefix("1.").is_some_and(|minor| {
        !minor.is_empty() && minor.bytes().all(|byte| byte.is_ascii_digit())
    })
}

fn encoding_name(value: &str) -> bool {
    // The Swift helper always supplies UTF-8 data. A wide-character
    // declaration cannot describe this byte stream, even for ASCII markup.
    if ["UTF-16", "UTF16", "UTF-32", "UTF32", "UCS-2", "UCS-4"].iter().any(|encoding| {
        value.eq_ignore_ascii_case(encoding)
            || value.get(..encoding.len()).is_some_and(|prefix| prefix.eq_ignore_ascii_case(encoding))
                && value.get(encoding.len()..).is_some_and(|end| end.eq_ignore_ascii_case("LE") || end.eq_ignore_ascii_case("BE"))
    }) {
        return false;
    }
    let mut bytes = value.bytes();
    bytes.next().is_some_and(|byte| byte.is_ascii_alphabetic())
        && bytes.all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'_' | b'-'))
}

fn declaration(decl: &BytesDecl<'_>) -> bool {
    let Ok(raw) = std::str::from_utf8(decl.as_ref()) else { return false };
    let Some(raw) = raw.strip_prefix("xml") else { return false };
    let Some(attributes) = attributes(raw) else { return false };
    let mut attributes = attributes.into_iter();
    if !matches!(attributes.next(), Some(("version", value)) if version(value)) {
        return false;
    }
    let mut stage = 0;
    for (name, value) in attributes {
        match (name, stage) {
            ("encoding", 0) if encoding_name(value) => stage = 1,
            ("standalone", 0 | 1) if matches!(value, "yes" | "no") => stage = 2,
            _ => return false,
        }
    }
    true
}
