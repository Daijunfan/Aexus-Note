use super::{graphemes, letter, tables};

pub(super) fn recognized(text: &str) -> bool {
    if !text.contains('\\') {
        return false;
    }
    let chars = graphemes(text);
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == "\\" && index + 1 < chars.len() {
            let next = chars[index + 1];
            if matches!(next, "," | ";" | ":" | "!" | "|" | "\\" | "{" | "}") {
                return true;
            }
            if letter(next) {
                let mut end = index + 1;
                while end < chars.len() && letter(chars[end]) {
                    end += 1;
                }
                let command = chars[index + 1..end].concat();
                if tables::symbol(&command).is_some()
                    || tables::spacing(&command)
                    || tables::sizing(&command)
                    || tables::operator(&command)
                    || tables::structured(&command)
                {
                    return true;
                }
                index = end;
                continue;
            }
        }
        index += 1;
    }
    false
}

pub(super) fn replace(input: &str) -> String {
    if !input.contains('\\') {
        return input.to_owned();
    }
    let chars = graphemes(input);
    let mut output = String::with_capacity(input.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == "\\" && index + 1 < chars.len() {
            let next = chars[index + 1];
            if !letter(next) {
                match next {
                    "," | ";" | ":" | "!" | " " => output.push(' '),
                    "\\" => output.push_str("; "),
                    "|" => output.push('‖'),
                    "{" => output.push_str(super::LITERAL_LBRACE),
                    "}" => output.push_str(super::LITERAL_RBRACE),
                    "%" | "&" | "_" | "#" | "$" => output.push_str(next),
                    _ => {
                        output.push('\\');
                        output.push_str(next);
                    }
                }
                index += 2;
                continue;
            }
            let mut end = index + 1;
            while end < chars.len() && letter(chars[end]) {
                end += 1;
            }
            let command = chars[index + 1..end].concat();
            if tables::sizing(&command) {
                if matches!(command.as_str(), "left" | "right")
                    && chars.get(end) == Some(&".")
                {
                    end += 1;
                }
            } else if tables::spacing(&command) {
                output.push(' ');
            } else if command == "lbrace" {
                output.push_str(super::LITERAL_LBRACE);
            } else if command == "rbrace" {
                output.push_str(super::LITERAL_RBRACE);
            } else if let Some(symbol) = tables::symbol(&command) {
                output.push_str(symbol);
            } else if tables::operator(&command) {
                output.push_str(&command);
            } else {
                output.push_str(&chars[index..end].concat());
            }
            index = end;
            continue;
        }
        output.push_str(chars[index]);
        index += 1;
    }
    output
}
