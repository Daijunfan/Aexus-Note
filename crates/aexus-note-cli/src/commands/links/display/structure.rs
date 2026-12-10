use super::{graphemes, letter, numeric, read_argument, scripts, tables, trim_spaces, whitespace};

fn environment_name(value: &str) -> bool {
    !value.is_empty() && value.bytes().all(|byte| byte.is_ascii_alphabetic() || byte == b'*')
}

fn render_environment(name: &str, body: &str) -> String {
    let rows: Vec<_> = body.split(r"\\").map(str::trim).filter(|row| !row.is_empty()).collect();
    let columns = |skip_empty: bool| rows.iter().map(|row| {
        row.split('&').map(str::trim).filter(|column| !skip_empty || !column.is_empty()).collect::<Vec<_>>().join(", ")
    }).collect::<Vec<_>>().join("; ");
    match name {
        "bmatrix"|"Bmatrix"|"matrix"|"smallmatrix" => format!("[{}]",columns(false)),
        "pmatrix" => format!("({})",columns(false)),
        "vmatrix" => format!("|{}|",columns(false)),
        "Vmatrix" => format!("‖{}‖",columns(false)),
        "cases" => format!("{{ {} }}",columns(true)),
        _ => rows.iter().map(|row| row.replace('&'," ").trim().to_owned()).collect::<Vec<_>>().join("; "),
    }
}

pub(super) fn fold_environments(input: &str) -> String {
    if !input.contains(r"\begin{") { return input.to_owned(); }
    let mut output = input.to_owned();
    for _ in 0..8 {
        let replacement = output.match_indices(r"\begin{").find_map(|(start,_)| {
            let name_start = start+7;
            let close = name_start+output[name_start..].find('}')?;
            let name = &output[name_start..close];
            if !environment_name(name) { return None; }
            let end_marker = format!(r"\end{{{name}}}");
            let body_start = close+1;
            let body_end = body_start+output[body_start..].find(&end_marker)?;
            Some((start,body_end+end_marker.len(),render_environment(name,&output[body_start..body_end])))
        });
        let Some((start,end,value)) = replacement else { break };
        output.replace_range(start..end,&value);
    }
    if !output.contains(r"\begin{") { return output; }
    let mut result = String::with_capacity(output.len());
    let mut cursor = 0;
    while cursor < output.len() {
        let suffix = &output[cursor..];
        let beginning = suffix.starts_with(r"\begin{");
        let marker_len = if beginning { 7 } else if suffix.starts_with(r"\end{") { 5 } else { 0 };
        if let Some(close) = suffix.get(marker_len..)
            .filter(|_| marker_len > 0).and_then(|tail| tail.find('}'))
        {
            let name = &suffix[marker_len..marker_len+close];
            if environment_name(name) {
                if beginning {
                    match name {
                        "matrix"|"bmatrix"|"pmatrix"|"vmatrix"|"Vmatrix"|"Bmatrix"|"smallmatrix" => result.push('['),
                        "cases" => result.push_str("{ "),
                        _ => {}
                    }
                }
                cursor += marker_len+close+1;
                continue;
            }
        }
        let character = suffix.chars().next().expect("cursor is inside the input");
        result.push(character);
        cursor += character.len_utf8();
    }
    result
}

fn expand(
    input: &str, names: &[&str], arity: usize, allow_star: bool, transform: impl Fn(&[String]) -> String,
) -> String {
    if !input.contains('\\') { return input.to_owned(); }
    let chars = graphemes(input);
    let mut output = String::with_capacity(input.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == "\\" {
            let mut end = index+1;
            while end < chars.len() && (letter(chars[end]) || (allow_star && chars[end] == "*")) { end += 1; }
            if names.contains(&chars[index+1..end].concat().as_str()) {
                let mut arguments = Vec::with_capacity(arity);
                let mut cursor = end;
                for _ in 0..arity {
                    let Some((argument,next)) = read_argument(&chars,cursor) else { break };
                    arguments.push(argument);
                    cursor = next;
                }
                if arguments.len() == arity {
                    output.push_str(&transform(&arguments));
                    index = cursor;
                    continue;
                }
            }
        }
        output.push_str(chars[index]);
        index += 1;
    }
    output
}

fn expand_sqrt(input: &str) -> String {
    if !input.contains(r"\sqrt") { return input.to_owned(); }
    let chars = graphemes(input);
    let mut output = String::with_capacity(input.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == "\\" {
            let mut end = index+1;
            while end < chars.len() && letter(chars[end]) { end += 1; }
            if chars[index+1..end].concat() == "sqrt" {
                let mut cursor = end;
                while cursor < chars.len() && whitespace(chars[cursor]) { cursor += 1; }
                let mut prefix = String::new();
                if let Some(offset) = chars.get(cursor+1..)
                    .filter(|_| chars.get(cursor) == Some(&"["))
                    .and_then(|suffix| suffix.iter().position(|value| *value == "]"))
                {
                    let close = cursor+1+offset;
                    let degree = chars[cursor+1..close].concat();
                    let degree = trim_spaces(&degree);
                    prefix = match degree {
                        "3" => "∛".to_owned(), "4" => "∜".to_owned(),
                        _ => format!("{}√",scripts::mapped(degree,false)),
                    };
                    cursor = close+1;
                }
                if let Some((body,next)) = read_argument(&chars,cursor) {
                    let clean = trim_spaces(&body);
                    let radical = if prefix.is_empty() { "√" } else { &prefix };
                    if graphemes(clean).len() <= 1 || graphemes(clean).into_iter().all(numeric) {
                        output.push_str(&format!("{radical}{clean}"));
                    } else { output.push_str(&format!("{radical}({clean})")); }
                    index = next;
                    continue;
                }
            }
        }
        output.push_str(chars[index]);
        index += 1;
    }
    output
}

pub(super) fn expand_structured(input: &str) -> String {
    if !input.contains('\\') { return input.to_owned(); }
    let mut output = input.to_owned();
    for _ in 0..5 {
        let before = output.clone();
        output = expand(&output,&["frac","dfrac","tfrac","cfrac"],2,false,|arguments| {
            let left = trim_spaces(&arguments[0]);
            let right = trim_spaces(&arguments[1]);
            let wrap = |value: &str, denominator: bool| {
                if graphemes(value).len() > 1 && (value.contains('+') || value.contains('-') || value.contains(' ') || (denominator && value.contains('/'))) {
                    format!("({value})")
                } else { value.to_owned() }
            };
            format!("{}/{}",wrap(left,false),wrap(right,true))
        });
        output = expand(&output,&["binom","dbinom","tbinom"],2,false,|arguments| {
            format!("C({}, {})",trim_spaces(&arguments[0]),trim_spaces(&arguments[1]))
        });
        output = expand_sqrt(&output);
        output = expand(&output,&["mathbb"],1,false,|arguments| {
            graphemes(&arguments[0]).into_iter().map(|value| tables::blackboard(value).unwrap_or(value)).collect()
        });
        output = expand(&output,&["text","textrm","textbf","textit","texttt","mbox","mathrm","mathbf","mathit",
            "mathsf","mathtt","mathcal","mathfrak","operatorname","boldsymbol","bm","operatorname*"],1,true,|arguments| arguments[0].clone());
        for (names,accent) in [
            (&["vec","overrightarrow"][..],"\u{20d7}"),(&["hat","widehat"][..],"\u{0302}"),
            (&["bar","overline"][..],"\u{0304}"),(&["tilde","widetilde"][..],"\u{0303}"),
            (&["dot"][..],"\u{0307}"),(&["ddot"][..],"\u{0308}"),
        ] {
            output = expand(&output,names,1,false,|arguments| {
                let text = trim_spaces(&arguments[0]);
                if text.is_empty() { String::new() } else { format!("{text}{accent}") }
            });
        }
        output = expand(&output,&["hspace","vspace","phantom","hphantom","vphantom","label","tag"],1,false,|_| " ".to_owned());
        output = expand(&output,&["color","textcolor"],1,false,|_| String::new());
        if output == before { break; }
    }
    output
}
