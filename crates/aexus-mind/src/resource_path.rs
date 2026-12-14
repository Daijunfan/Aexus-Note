//! Archive reference lookup for embedded resources.

use std::collections::HashMap;

#[derive(Clone, Copy)]
pub(crate) enum ReferenceKind {
    Image,
}

/// Decode exactly one layer of %HH escapes as UTF-8, preserving literal '+'.
/// Invalid escapes or UTF-8 yield None; the caller chooses how to handle them.
pub fn decode_once(source: &str) -> Option<String> {
    let mut bytes = Vec::with_capacity(source.len());
    let mut remaining = source.bytes();
    while let Some(byte) = remaining.next() {
        if byte == b'%' {
            let high = char::from(remaining.next()?).to_digit(16)?;
            let low = char::from(remaining.next()?).to_digit(16)?;
            bytes.push(((high << 4) | low) as u8);
        } else {
            bytes.push(byte);
        }
    }
    String::from_utf8(bytes).ok()
}

pub(crate) fn resolve<'a>(
    reference: &str,
    _kind: ReferenceKind,
    available: &'a HashMap<String, String>,
) -> Option<&'a str> {
    let path = reference.strip_prefix("xap:").unwrap_or(reference);
    for candidate in [path, path.trim_start_matches('/')] {
        if let Some((path, _)) = available.get_key_value(candidate) {
            return Some(path);
        }
        if let Some(decoded) = decode_once(candidate) {
            if let Some((path, _)) = available.get_key_value(&decoded) {
                return Some(path);
            }
        }
    }
    None
}
