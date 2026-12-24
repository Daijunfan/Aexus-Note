use super::{graphemes, math_fragment, numeric};

pub(super) fn likely_currency(inner: &str) -> bool {
    let trimmed = inner.trim();
    if trimmed.is_empty() {
        return true;
    }
    graphemes(trimmed).first().is_some_and(|value| numeric(value))
        && trimmed.contains(' ')
        && !trimmed.contains(['\\', '_', '^', '=', '+', '-'])
}

pub(super) fn dollar_delimited(input: &str) -> String {
    let chars = graphemes(input);
    let mut output = String::with_capacity(input.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == "$" && (index == 0 || chars[index - 1] != "\\") {
            let double = chars.get(index + 1) == Some(&"$");
            let delimiter_len = if double { 2 } else { 1 };
            let start = index + delimiter_len;
            let end = (start..chars.len()).find(|&cursor| {
                chars[cursor] == "$"
                    && (cursor == 0 || chars[cursor - 1] != "\\")
                    && (!double || chars.get(cursor + 1) == Some(&"$"))
            });
            if let Some(end) = end.filter(|&end| end > start) {
                let inner = chars[start..end].concat();
                // In "$5–$10" the second dollar sign starts another price.
                let prices = !double && numeric(chars[start]) && chars.get(end + 1).is_some_and(|c| numeric(c));
                if !prices && !likely_currency(&inner) {
                    output.push_str(&math_fragment(&inner, true));
                    index = end + delimiter_len;
                    continue;
                }
            }
        }
        output.push_str(chars[index]);
        index += 1;
    }
    output
}
