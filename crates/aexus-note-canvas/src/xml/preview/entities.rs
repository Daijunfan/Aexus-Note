//! The preview accepts internal literal entities, never external identifiers,
//! parameter entities, or references from one custom entity to another.
//! A single budget covers all attributes and text nodes in the input.
use super::syntax::{valid_name, xml_characters};
use quick_xml::escape::{resolve_xml_entity, unescape_with};
use std::{borrow::Cow, collections::HashMap};

const DECLARATION_BYTES: usize = 128 * 1024;
const MAX_ENTITIES: usize = 256;
const EXPANSION_BYTES: usize = 64 * 1024;

#[derive(Default)]
pub(super) struct Entities {
    literals: HashMap<String, String>,
    expanded: usize,
}

fn space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\r')
}

fn after_space(input: &str) -> Option<&str> {
    input.strip_prefix(space).map(|rest| rest.trim_start_matches(space))
}

fn name(input: &str) -> Option<(&str, &str)> {
    let end = input.find(|c| space(c) || c == '[').unwrap_or(input.len());
    let (key, rest) = input.split_at(end);
    valid_name(key).then_some((key, rest))
}

impl Entities {
    /// Use the original bytes: quick-xml accepts a case-insensitive DOCTYPE
    /// keyword and discards the space that must separate it from the name.
    pub(super) fn declare(&mut self, raw: &str) -> Option<()> {
        if raw.len() > DECLARATION_BYTES {
            return None;
        }
        let data = raw.strip_prefix("<!DOCTYPE")?.strip_suffix('>')?;
        let (_, rest) = name(after_space(data)?)?;
        let rest = rest.trim_matches(space);
        if rest.is_empty() {
            return Some(());
        }

        let mut subset = rest.strip_prefix('[')?.strip_suffix(']')?.trim_start_matches(space);
        while !subset.is_empty() {
            if let Some(comment) = subset.strip_prefix("<!--") {
                let (body, rest) = comment.split_once("-->")?;
                if body.contains("--") || body.ends_with('-') {
                    return None;
                }
                subset = rest.trim_start_matches(space);
                continue;
            }
            if self.literals.len() >= MAX_ENTITIES {
                return None;
            }
            let declaration = after_space(subset.strip_prefix("<!ENTITY")?)?;
            let (key, rest) = name(declaration)?;
            let value = after_space(rest)?;
            let quote = value.chars().next().filter(|&c| matches!(c, '\'' | '"'))?;
            let (literal, tail) = value.strip_prefix(quote)?.split_once(quote)?;
            subset = tail.trim_start_matches(space).strip_prefix('>')?.trim_start_matches(space);
            // Decode once with only the XML built-ins and character references.
            // Never feed the replacement back into a parser or a resolver.
            if literal.contains(['<', '%']) || resolve_xml_entity(key).is_some() {
                return None;
            }
            let decoded = unescape_with(literal, resolve_xml_entity).ok()?;
            if !xml_characters(&decoded) || decoded.len() > EXPANSION_BYTES {
                return None;
            }
            let replacement = decoded.replace("\r\n", " ").replace(['\r', '\n', '\t'], " ");
            if self.literals.insert(key.to_owned(), replacement).is_some() {
                return None;
            }
        }
        Some(())
    }

    pub(super) fn decode<'a>(&mut self, raw: &'a str) -> Option<Cow<'a, str>> {
        let literals = &self.literals;
        let expanded = &mut self.expanded;
        unescape_with(raw, |key| {
            if let Some(builtin) = resolve_xml_entity(key) {
                return Some(builtin);
            }
            let replacement = literals.get(key)?;
            let total = expanded.checked_add(replacement.len())?;
            if total > EXPANSION_BYTES {
                return None;
            }
            *expanded = total;
            Some(replacement.as_str())
        }).ok()
    }
}
