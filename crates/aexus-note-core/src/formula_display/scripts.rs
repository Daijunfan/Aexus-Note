use super::{graphemes, latin_letter, numeric, read_argument, tables, trim_spaces, LITERAL_RBRACE};

fn valid_base(chars: &[&str], index: usize, subscript: bool) -> bool {
    let Some(previous) = index.checked_sub(1).and_then(|i| chars.get(i)).copied() else { return false };
    let math = previous.chars().next().is_some_and(|value| {
        let value = value as u32;
        (0x0370..=0x03ff).contains(&value) || (0x2100..=0x214f).contains(&value) || (0x2200..=0x22ff).contains(&value)
    });
    if matches!(previous, ")" | "]" | "}" | LITERAL_RBRACE | "‖" | "|") || math { return true; }
    if latin_letter(previous) {
        if !subscript { return true; }
        if let Some(prev2_idx) = index.checked_sub(2) {
            let previous_two = chars[prev2_idx];
            if latin_letter(previous_two) || matches!(previous_two, "_" | "@") {
                return false;
            }
            if numeric(previous_two) {
                let mut cursor = prev2_idx;
                while cursor > 0 && numeric(chars[cursor - 1]) {
                    cursor -= 1;
                }
                if cursor > 0 {
                    let before_digits = chars[cursor - 1];
                    if latin_letter(before_digits) || matches!(before_digits, "_" | "@") {
                        return false;
                    }
                }
            }
        }
        return true;
    }
    !subscript && numeric(previous)
}

pub(super) fn candidate(text: &str, subscript: bool) -> bool {
    if text.contains(if subscript { "_{" } else { "^{" }) { return true; }
    let chars = graphemes(text);
    if chars.len() < 3 { return false; }
    let target = if subscript { "_" } else { "^" };
    for index in 1..chars.len()-1 {
        if chars[index] != target || !valid_base(&chars,index,subscript) { continue; }
        let next = chars[index+1];
        if numeric(next) { return true; }
        if tables::script(next,subscript).is_some()
            && (!subscript || index+2 >= chars.len() || (!latin_letter(chars[index+2]) && chars[index+2] != "_"))
        { return true; }
    }
    false
}

pub(super) fn mapped(text: &str, subscript: bool) -> String {
    let mut output = String::with_capacity(text.len());
    for value in graphemes(text) {
        match tables::script(value,subscript) {
            Some(character) => output.push(character),
            None => output.push_str(value),
        }
    }
    output
}

fn try_mapped(text: &str, subscript: bool, accept_existing_subscript: bool) -> Option<String> {
    let mut output = String::new();
    for value in graphemes(text).into_iter().filter(|value| *value != " ") {
        if let Some(character) = tables::script(value, subscript) {
            output.push(character);
        } else if subscript && accept_existing_subscript && tables::is_subscript_glyph(value) {
            output.push_str(value);
        } else {
            return None;
        }
    }
    (!output.is_empty()).then_some(output)
}

pub(super) fn convert(input: &str) -> String {
    if !input.contains('_') && !input.contains('^') { return input.to_owned(); }
    let chars = graphemes(input);
    let mut output = String::with_capacity(input.len());
    let mut index = 0;
    while index < chars.len() {
        let value = chars[index];
        if matches!(value,"_"|"^") && index+1 < chars.len() {
            let subscript = value == "_";
            if chars[index+1] == "{" {
                if let Some((argument,next)) = read_argument(&chars,index+1) {
                    let argument = trim_spaces(&argument);
                    let replacement = try_mapped(argument, subscript, false).unwrap_or_else(|| {
                        let nested = convert(argument);
                        if subscript {
                            try_mapped(&nested, true, true).unwrap_or_else(|| format!("_{nested}"))
                        } else {
                            format!("^({nested})")
                        }
                    });
                    output.push_str(&replacement);
                    index = next;
                    continue;
                }
            } else if valid_base(&chars,index,subscript) {
                if numeric(chars[index+1]) {
                    let mut end = index+1;
                    while end < chars.len() && numeric(chars[end]) { end += 1; }
                    if !subscript || end >= chars.len() || (!latin_letter(chars[end]) && chars[end] != "_") {
                        output.push_str(&mapped(&chars[index+1..end].concat(),subscript));
                        index = end;
                        continue;
                    }
                } else if let Some(character) = tables::script(chars[index+1],subscript).filter(|_| {
                    index+2 >= chars.len() || (!latin_letter(chars[index+2]) && (!subscript || chars[index+2] != "_"))
                }) {
                    output.push(character);
                    index += 2;
                    continue;
                }
            }
        }
        output.push_str(value);
        index += 1;
    }
    output
}
