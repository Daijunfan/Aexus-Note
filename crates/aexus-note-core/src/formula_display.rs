//! Presentation-only port of AexusCore's LaTeXDisplayFormatter.
//! Shared by graph titles and the editable labels of subpage links.

mod commands;
mod numeric;
mod scripts;
mod spans;
mod structure;
mod tables;

use unicode_segmentation::UnicodeSegmentation;

pub fn format_formula_display(raw: &str) -> String {
    if raw.is_empty() || !raw.contains(['\\', '_', '^', '$']) {
        return raw.to_owned();
    }
    // Some pasted display-math titles have the literal expanded delimiter
    // instead of "$$". Only unwrap it around a recognized formula.
    let raw = raw.strip_prefix("70711").and_then(|s| s.strip_suffix("70711"))
        .filter(|s| commands::recognized(s) || scripts::candidate(s, true) || scripts::candidate(s, false))
        .unwrap_or(raw);
    if !raw.contains(['\\', '$', '^']) && !scripts::candidate(raw, true) {
        return raw.to_owned();
    }
    let text = if raw.contains('$') {
        spans::dollar_delimited(raw)
    } else {
        raw.to_owned()
    };
    let bare_tex =
        commands::recognized(&text) || text.contains("_{") || text.contains("^{");
    if !bare_tex && !scripts::candidate(&text, true) && !scripts::candidate(&text, false) {
        return text;
    }
    math_fragment(&text, bare_tex)
}

fn math_fragment(input: &str, strip_braces: bool) -> String {
    // Only dollar_delimited consumes matched delimiters. A remaining '$'
    // may be a price alongside a formula in the same title.
    let mut text = structure::fold_environments(input);
    text = structure::expand_structured(&text);
    text = commands::replace(&text);
    text = scripts::convert(&text);
    if strip_braces {
        text = text.replace("{}", "");
        if !text.contains("{ ") {
            text = text.replace(['{', '}'], "");
        }
    }
    normalize_whitespace(&text)
}

fn normalize_whitespace(input: &str) -> String {
    let mut output = String::with_capacity(input.len());
    let mut previous_space = false;
    for value in graphemes(input) {
        if matches!(value, " " | "\t") {
            if !previous_space {
                output.push(' ');
                previous_space = true;
            }
        } else {
            if matches!(value, "," | ";") && previous_space && output.ends_with(' ') {
                output.pop();
            }
            output.push_str(value);
            previous_space = false;
        }
    }
    trim_spaces(&output).to_owned()
}

fn graphemes(input: &str) -> Vec<&str> {
    input.graphemes(true).collect()
}

fn letter(value: &str) -> bool {
    value.chars().next().is_some_and(char::is_alphabetic)
}

fn numeric(value: &str) -> bool {
    value.chars().next().is_some_and(numeric::is_numeric)
}

fn whitespace(value: &str) -> bool {
    value.chars().next().is_some_and(char::is_whitespace)
}

/// Foundation CharacterSet.whitespaces does not remove line endings.
fn trim_spaces(value: &str) -> &str {
    value.trim_matches(|character| {
        matches!(
            character,
            '\t' | ' ' | '\u{00a0}' | '\u{1680}' | '\u{2000}'..='\u{200a}'
                | '\u{202f}' | '\u{205f}' | '\u{3000}'
        )
    })
}

fn read_argument(chars: &[&str], index: usize) -> Option<(String, usize)> {
    let mut cursor = index;
    while cursor < chars.len() && whitespace(chars[cursor]) {
        cursor += 1;
    }
    let value = *chars.get(cursor)?;
    if value == "{" {
        let start = cursor + 1;
        let mut end = start;
        let mut depth = 1;
        while end < chars.len() {
            if chars[end] == "\\" && end + 1 < chars.len() {
                end += 2;
                continue;
            }
            if chars[end] == "{" {
                depth += 1;
            } else if chars[end] == "}" {
                depth -= 1;
                if depth == 0 {
                    return Some((chars[start..end].concat(), end + 1));
                }
            }
            end += 1;
        }
        return Some((chars[start..].concat(), chars.len()));
    }
    if value == "\\" {
        let mut end = cursor + 1;
        while end < chars.len() && letter(chars[end]) {
            end += 1;
        }
        if end == cursor + 1 && end < chars.len() {
            end += 1;
        }
        return Some((chars[cursor..end].concat(), end));
    }
    Some((value.to_owned(), cursor + 1))
}
