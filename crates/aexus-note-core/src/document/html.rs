//! Portable HTML-to-text import, matching the reference's plain-text import path.
use serde_json::Value;

pub(crate) fn from_html(html: &str) -> Value {
    super::from_text(&plain_text(html))
}

pub(crate) fn plain_text(html: &str) -> String {
    let mut text = String::new();
    let mut position = 0;
    let mut hidden: Option<String> = None;
    let mut pre = false;
    while position < html.len() {
        let rest = &html[position..];
        if rest.starts_with("<!--") {
            position += rest.find("-->").map(|end| end + 3).unwrap_or(rest.len());
            continue;
        }
        if rest.starts_with('<') {
            if let Some(length) = tag_end(rest) {
                let tag = rest[1..length].trim();
                let closing = tag.starts_with('/');
                let name = tag.trim_start_matches('/').split(|c: char| c.is_whitespace() || c == '/').next().unwrap_or("").to_ascii_lowercase();
                if let Some(current) = hidden.as_deref() {
                    if closing && current == name { hidden = None; }
                } else if ["script","style","head"].contains(&name.as_str()) && !closing {
                    hidden = Some(name);
                } else {
                    if name == "pre" { pre = !closing; }
                    if name == "br" || name == "hr" || ["p","div","section","article","header","footer","h1","h2","h3","h4","h5","h6","blockquote","pre","li","tr","table"].contains(&name.as_str()) {
                        if !text.ends_with('\n') && !text.is_empty() { text.push('\n'); }
                    } else if (name == "td" || name == "th") && closing {
                        text.push('\t');
                    }
                }
                position += length + 1;
                continue;
            }
        }
        let first_length = rest.chars().next().map(char::len_utf8).unwrap_or(0);
        let end = rest[first_length..].find('<').map(|index| index + first_length).unwrap_or(rest.len());
        let raw = &rest[..end];
        if hidden.is_none() {
            let decoded = decode_entities(raw);
            for character in decoded.chars() {
                if pre || !character.is_whitespace() {
                    text.push(character);
                } else if !text.is_empty() && !text.ends_with([' ','\n','\t']) {
                    text.push(' ');
                }
            }
        }
        position += end;
    }
    text.lines().map(str::trim_end).collect::<Vec<_>>().join("\n").trim().to_owned()
}

fn tag_end(raw: &str) -> Option<usize> {
    let mut quote = None;
    for (index,character) in raw.char_indices().skip(1) {
        if let Some(open) = quote {
            if character == open { quote = None; }
        } else if character == '"' || character == '\'' {
            quote = Some(character);
        } else if character == '>' {
            return Some(index);
        }
    }
    None
}

pub(crate) fn decode_entities(raw: &str) -> String {
    let mut result = String::new();
    let mut remaining = raw;
    while let Some(start) = remaining.find('&') {
        result.push_str(&remaining[..start]);
        let tail = &remaining[start + 1..];
        let Some(end) = tail.find(';').filter(|end| *end <= 32) else {
            result.push('&');
            remaining = tail;
            continue;
        };
        let entity = &tail[..end];
        let decoded = if let Some(hex) = entity.strip_prefix("#x").or_else(|| entity.strip_prefix("#X")) {
            u32::from_str_radix(hex,16).ok().and_then(char::from_u32)
        } else if let Some(decimal) = entity.strip_prefix('#') {
            decimal.parse::<u32>().ok().and_then(char::from_u32)
        } else {
            match entity {
                "amp"=>Some('&'),"lt"=>Some('<'),"gt"=>Some('>'),"quot"=>Some('"'),"apos"=>Some('\''),
                "nbsp"=>Some('\u{00a0}'),"copy"=>Some('©'),"reg"=>Some('®'),"trade"=>Some('™'),
                "ndash"=>Some('–'),"mdash"=>Some('—'),"hellip"=>Some('…'),"bull"=>Some('•'),
                "lsquo"=>Some('‘'),"rsquo"=>Some('’'),"ldquo"=>Some('“'),"rdquo"=>Some('”'),
                "euro"=>Some('€'),"pound"=>Some('£'),"yen"=>Some('¥'),"cent"=>Some('¢'),
                "times"=>Some('×'),"divide"=>Some('÷'),"minus"=>Some('−'),"plusmn"=>Some('±'),
                "laquo"=>Some('«'),"raquo"=>Some('»'),"middot"=>Some('·'),
                _=>None,
            }
        };
        if let Some(character) = decoded {
            result.push(character);
            remaining = &tail[end + 1..];
        } else {
            result.push('&');
            remaining = tail;
        }
    }
    result.push_str(remaining);
    result
}
