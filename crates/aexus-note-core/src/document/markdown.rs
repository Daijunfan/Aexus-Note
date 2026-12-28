//! Swift-compatible Markdown and inline LaTeX import.
use super::{from_text, paragraph};
use crate::util::new_id;
use serde_json::{json, Value};

const FENCE: &str = "\u{0060}\u{0060}\u{0060}";

pub(crate) fn from_markdown(markdown: &str) -> Value {
    let normalized = markdown.replace("\r\n","\n").replace('\r',"\n");
    let lines: Vec<&str> = normalized.split('\n').collect();
    let mut segments = Vec::new();
    let mut paragraphs = Vec::new();
    let mut index = 0;
    while index<lines.len() {
        let line = lines[index];
        let trimmed = line.trim_matches([' ','\t']);
        if trimmed.starts_with(FENCE) || trimmed.starts_with("~~~") {
            let marker = if trimmed.starts_with(FENCE) {FENCE} else {"~~~"};
            let language = trimmed[3..].trim();
            let mut code = Vec::new();
            index+=1;
            while index<lines.len() && !lines[index].trim().starts_with(marker) {
                code.push(lines[index]); index+=1;
            }
            let closed = index<lines.len();
            if closed { index+=1; }
            if closed || !code.is_empty() {
                let mut p = paragraph(&code.join("\n"),"monostyled");
                if !language.is_empty() { p["codeLanguage"]=json!(language); }
                paragraphs.push(p);
            }
            continue;
        }
        let latex = if trimmed.starts_with("$$") {Some(("$$","$$"))}
            else if trimmed.starts_with("\\[") {Some(("\\[","\\]"))} else {None};
        if let Some((open,close)) = latex {
            let after = &trimmed[open.len()..];
            let mut expression = Vec::new();
            if after.len()>=close.len() && after.ends_with(close) {
                expression.push(&after[..after.len()-close.len()]); index+=1;
            } else {
                if !after.trim().is_empty() { expression.push(after.trim()); }
                index+=1;
                while index<lines.len() {
                    let content = lines[index].trim();
                    index+=1;
                    if let Some(prefix) = content.strip_suffix(close) {
                        if !prefix.trim().is_empty() { expression.push(prefix.trim()); }
                        break;
                    }
                    expression.push(lines[index-1]);
                }
            }
            let expression = expression.join("\n").trim().to_owned();
            if !expression.is_empty() {
                flush(&mut segments,&mut paragraphs);
                segments.push(json!({"latex":{"id":new_id(),"expression":expression}}));
            }
            continue;
        }
        if trimmed.contains('|') && lines.get(index+1).is_some_and(|line| table_separator(line)) {
            let mut raw_rows = vec![table_row(line)];
            index+=2;
            while index<lines.len() && !lines[index].trim().is_empty() && lines[index].contains('|') {
                raw_rows.push(table_row(lines[index])); index+=1;
            }
            let columns = raw_rows.iter().map(Vec::len).max().unwrap_or(1).max(1);
            let mut rows = Vec::with_capacity(raw_rows.len());
            let mut rich_rows = Vec::with_capacity(raw_rows.len());
            for mut raw_row in raw_rows {
                raw_row.resize(columns, String::new());
                let mut plain_row = Vec::with_capacity(columns);
                let mut rich_row = Vec::with_capacity(columns);
                for cell in raw_row {
                    let (plain, runs) = parse_table_cell(&cell);
                    plain_row.push(plain);
                    rich_row.push(runs);
                }
                rows.push(plain_row);
                rich_rows.push(rich_row);
            }
            flush(&mut segments,&mut paragraphs);
            segments.push(json!({"table":{"id":new_id(),"data":{"rows":rows,"richRows":rich_rows,"hasHeaderRow":true}}}));
            continue;
        }
        if trimmed.len()>=3 && ['-','*','_'].iter().any(|marker| trimmed.chars().all(|c| c==*marker)) {
            flush(&mut segments,&mut paragraphs);
            segments.push(json!({"divider":{"id":new_id()}})); index+=1; continue;
        }
        let indent = (line.chars().take_while(|c| *c==' ' || *c=='\t').map(|c| if c=='\t' {2} else {1}).sum::<usize>()/2).min(6);
        let heading = trimmed.bytes().take_while(|b| *b==b'#').count();
        let mut style = "body";
        let mut content = if indent>0 {trimmed} else {line};
        let mut checked = false;
        if (1..=6).contains(&heading) && trimmed[heading..].chars().next().is_some_and(char::is_whitespace) {
            style = if heading==1 {"title"} else if heading==2 {"heading"} else {"subheading"};
            content = trimmed[heading..].trim_start();
        } else if trimmed==">" || trimmed.starts_with("> ") {
            style="blockQuote"; content=trimmed.strip_prefix("> ").unwrap_or("");
        } else if let Some((body,is_checked)) = checklist(trimmed) {
            style="checklist"; content=body; checked=is_checked;
        } else if let Some(body) = trimmed.strip_prefix("-- ") {
            style="dashedList"; content=body;
        } else if let Some(body) = ["- ","* ","+ "].iter().find_map(|prefix| trimmed.strip_prefix(*prefix)) {
            style="bulletList"; content=body;
        } else {
            let digits=trimmed.bytes().take_while(u8::is_ascii_digit).count();
            if digits>0 && trimmed.get(digits..digits+1).is_some_and(|c| c=="." || c==")")
                && trimmed.get(digits+1..).and_then(|s| s.chars().next()).is_some_and(char::is_whitespace) {
                style="numberedList"; content=trimmed[digits+1..].trim_start();
            }
        }
        let mut p=paragraph(content,style);
        p["runs"]=Value::Array(inline_runs(content));
        p["isChecked"]=json!(checked);
        if !["title","heading","subheading"].contains(&style) { p["indentLevel"]=json!(indent); }
        paragraphs.push(p);
        index+=1;
    }
    flush(&mut segments,&mut paragraphs);
    if segments.is_empty() {from_text("")} else {json!({"schemaVersion":1,"segments":segments})}
}

fn checklist(text: &str) -> Option<(&str,bool)> {
    if !text.starts_with(['-','*','+']) { return None; }
    let remainder = text.get(1..)?;
    if !remainder.chars().next()?.is_whitespace() { return None; }
    let remainder = remainder.trim_start();
    let marker = remainder.get(..3)?;
    if !["[ ]","[x]","[X]"].contains(&marker) { return None; }
    Some((remainder[3..].trim_start(),marker!="[ ]"))
}

fn flush(segments: &mut Vec<Value>, paragraphs: &mut Vec<Value>) {
    if !paragraphs.is_empty() {
        segments.push(json!({"richText":{"id":new_id(),"paragraphs":std::mem::take(paragraphs)}}));
    }
}

fn table_separator(text: &str) -> bool {
    let text = text.trim();
    text.contains('|') && text.contains('-') && text.trim_matches('|').split('|').all(|cell| {
        let core=cell.trim().trim_matches(':');
        core.len()>=2 && core.chars().all(|c| c=='-')
    })
}

pub(crate) fn is_safe_href(raw: &str) -> bool {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.chars().any(char::is_control) {
        return false;
    }
    let lower = trimmed.to_ascii_lowercase();
    ["http://", "https://", "mailto:", "tel:", "aexus://"]
        .iter()
        .any(|scheme| lower.starts_with(scheme))
}

fn find_closing_backticks(chars: &[char], start: usize, ticks: usize) -> Option<usize> {
    let mut index = start;
    while index < chars.len() {
        if chars[index] == '\u{0060}' {
            let run_len = chars[index..].iter().take_while(|c| **c == '\u{0060}').count();
            if run_len == ticks {
                return Some(index);
            }
            index += run_len;
            continue;
        }
        index += 1;
    }
    None
}

fn table_row(text: &str) -> Vec<String> {
    let mut text=text.trim();
    if let Some(rest)=text.strip_prefix('|') {text=rest;}
    if text.ends_with('|') && !text.ends_with("\\|") {text=&text[..text.len()-1];}
    let chars: Vec<char> = text.chars().collect();
    let mut cells=Vec::new();
    let mut current=String::new();
    let mut index=0;
    let mut code_ticks: Option<usize> = None;
    while index<chars.len() {
        let character = chars[index];
        if character=='\\' && chars.get(index+1)==Some(&'|') {
            current.push('|');
            index+=2;
            continue;
        }
        if character=='\u{0060}' {
            let ticks = chars[index..].iter().take_while(|c| **c=='\u{0060}').count();
            for _ in 0..ticks { current.push('\u{0060}'); }
            match code_ticks {
                None => {
                    if find_closing_backticks(&chars, index+ticks, ticks).is_some() {
                        code_ticks = Some(ticks);
                    }
                }
                Some(open) if open == ticks => { code_ticks = None; }
                _ => {}
            }
            index+=ticks;
            continue;
        }
        if character=='|' && code_ticks.is_none() {
            cells.push(current.trim().to_owned());
            current.clear();
            index+=1;
            continue;
        }
        current.push(character);
        index+=1;
    }
    cells.push(current.trim().to_owned());
    cells
}

fn br_tag_end(chars: &[char], start: usize) -> Option<usize> {
    if chars.get(start) != Some(&'<') { return None; }
    if !matches!(chars.get(start + 1), Some('b' | 'B'))
        || !matches!(chars.get(start + 2), Some('r' | 'R')) {
        return None;
    }
    let mut cursor = start + 3;
    while matches!(chars.get(cursor), Some(' ' | '\t')) { cursor += 1; }
    if chars.get(cursor) == Some(&'/') {
        cursor += 1;
        while matches!(chars.get(cursor), Some(' ' | '\t')) { cursor += 1; }
    }
    (chars.get(cursor) == Some(&'>')).then_some(cursor)
}

pub(crate) fn decode_table_cell_breaks(text: &str) -> String {
    if !text.contains('<') && !text.contains('\r') {
        return text.to_owned();
    }
    let normalized = text.replace("\r\n", "\n").replace('\r', "\n");
    let chars: Vec<char> = normalized.chars().collect();
    let mut output = String::with_capacity(normalized.len());
    let mut index = 0;
    while index < chars.len() {
        if chars[index] == '\u{0060}' {
            let ticks = chars[index..].iter().take_while(|c| **c == '\u{0060}').count();
            if let Some(close) = find_closing_backticks(&chars, index + ticks, ticks) {
                output.extend(&chars[index..close + ticks]);
                index = close + ticks;
                continue;
            }
            output.extend(&chars[index..index + ticks]);
            index += ticks;
            continue;
        }
        if let Some(end) = br_tag_end(&chars, index) {
            output.push('\n');
            index = end + 1;
            continue;
        }
        output.push(chars[index]);
        index += 1;
    }
    output
}

pub(crate) fn parse_table_cell(raw: &str) -> (String, Vec<Value>) {
    let decoded = decode_table_cell_breaks(raw);
    let mut runs = Vec::new();
    let mut plain = String::new();
    for (line_idx, line) in decoded.split('\n').enumerate() {
        if line_idx > 0 {
            runs.push(run("\n", Style::default()));
            plain.push('\n');
        }
        if !line.is_empty() {
            let parsed = inline_runs(line);
            for item in &parsed {
                if let Some(text) = item["text"].as_str() {
                    plain.push_str(text);
                }
            }
            runs.extend(parsed);
        }
    }
    if runs.is_empty() {
        runs.push(run("", Style::default()));
    }
    (plain, runs)
}

#[derive(Clone,Copy,Default)]
struct Style {
    bold: bool,
    italic: bool,
    strike: bool,
    highlight: bool,
}

fn run(text: &str, style: Style) -> Value {
    let mut value=json!({"id":new_id(),"text":text,"isBold":style.bold,"isItalic":style.italic,
        "isUnderline":false,"isStrikethrough":style.strike,"isInlineCode":false,"fontSizeDelta":0});
    if style.highlight {value["highlight"]=json!("orange");}
    value
}

pub(crate) fn inline_runs(text: &str) -> Vec<Value> {
    let chars: Vec<char>=text.chars().collect();
    let runs=parse_inline(&chars,Style::default(),0);
    if runs.is_empty() {vec![run("",Style::default())]} else {runs}
}

fn emit(buffer: &mut String, runs: &mut Vec<Value>, style: Style) {
    if !buffer.is_empty() {runs.push(run(buffer,style));buffer.clear();}
}

fn ascii_word(c: char) -> bool {c.is_ascii_alphanumeric() || c=='_'}

fn sequence(chars: &[char], start: usize, needle: &[char]) -> Option<usize> {
    let mut index=start;
    while index+needle.len()<=chars.len() {
        if needle.first()!=Some(&'\\') && chars[index]=='\\' {index+=2;continue;}
        if chars[index..index+needle.len()]==*needle {return Some(index);}
        index+=1;
    }
    None
}

fn single_close(chars: &[char], start: usize, marker: char) -> Option<usize> {
    let mut index=start;
    while index<chars.len() {
        if chars[index]=='\\' {index+=2;continue;}
        if chars[index]==marker {
            if chars.get(index+1)==Some(&marker) {index+=2;continue;}
            if index>start && !chars[index-1].is_whitespace() {
                if marker=='_' && chars.get(index+1).is_some_and(|c| c.is_alphanumeric()) {index+=1;continue;}
                return Some(index);
            }
        }
        index+=1;
    }
    None
}

fn dollar_close(chars: &[char], start: usize) -> Option<usize> {
    if chars.get(start).is_none_or(|c| c.is_whitespace()) {return None;}
    let mut index=start;
    while index<chars.len() {
        if chars[index]=='\n' {return None;}
        if chars[index]=='\\' {index+=2;continue;}
        if chars[index]=='$' {
            return if index>start && !chars[index-1].is_whitespace() && !chars.get(index+1).is_some_and(|c| ascii_word(*c)) {Some(index)} else {None};
        }
        index+=1;
    }
    None
}

fn parse_inline(chars: &[char], style: Style, depth: usize) -> Vec<Value> {
    if depth>=64 {return vec![run(&chars.iter().collect::<String>(),style)];}
    let mut runs=Vec::new();
    let mut buffer=String::new();
    let mut index=0;
    while index<chars.len() {
        let character=chars[index];
        if character=='\\' && index+1<chars.len() {
            if matches!(chars[index+1], '(' | '[') {
                let closer = if chars[index+1] == '(' { ['\\', ')'] } else { ['\\', ']'] };
                if let Some(close)=sequence(chars,index+2,&closer) {
                    let expression=chars[index+2..close].iter().collect::<String>().trim().to_owned();
                    if !expression.is_empty() {
                        emit(&mut buffer,&mut runs,style);
                        let mut value=run(&expression,Style::default()); value["latexExpression"]=json!(expression);
                        runs.push(value);index=close+2;continue;
                    }
                }
            }
            if "*_\u{0060}~[]()\\$#".contains(chars[index+1]) {
                buffer.push(chars[index+1]);index+=2;continue;
            }
        }
        if character=='\u{0060}' {
            let ticks=chars[index..].iter().take_while(|c| **c=='\u{0060}').count();
            if let Some(close)=find_closing_backticks(chars,index+ticks,ticks) {
                if close>index+ticks {
                    emit(&mut buffer,&mut runs,style);
                    let mut code: String = chars[index+ticks..close].iter().collect();
                    if code.len() >= 2 && code.starts_with(' ') && code.ends_with(' ') && !code.bytes().all(|b| b == b' ') {
                        code = code[1..code.len() - 1].to_owned();
                    }
                    let mut value=run(&code,Style::default());
                    value["isInlineCode"]=json!(true);runs.push(value);index=close+ticks;continue;
                }
            }
            for _ in 0..ticks { buffer.push('\u{0060}'); }
            index+=ticks;continue;
        }
        if character=='$' && chars.get(index+1)!=Some(&'$') {
            if let Some(close)=dollar_close(chars,index+1) {
                let expression=chars[index+1..close].iter().collect::<String>().trim().to_owned();
                if !expression.is_empty() {
                    emit(&mut buffer,&mut runs,style);
                    let mut value=run(&expression,Style::default());value["latexExpression"]=json!(expression);
                    runs.push(value);index=close+1;continue;
                }
            }
        }
        if character=='[' || (character=='!' && chars.get(index+1)==Some(&'[')) {
            let bracket=if character=='!' {index+1} else {index};
            if chars.get(bracket+1)!=Some(&'[') {
                if let Some(close)=sequence(chars,bracket+1,&[']']) {
                    if chars.get(close+1)==Some(&'(') {
                        if let Some(end)=sequence(chars,close+2,&[')']) {
                            let label=chars[bracket+1..close].iter().collect::<String>();
                            let url=chars[close+2..end].iter().collect::<String>().trim().to_owned();
                            if !url.is_empty() {
                                emit(&mut buffer,&mut runs,style);
                                if is_safe_href(&url) {
                                    if label.is_empty() {
                                        let mut value=run(&url,style);
                                        value["link"]=json!({"url":{"_0":url}});
                                        runs.push(value);
                                    } else {
                                        let mut inner = parse_inline(&chars[bracket+1..close], style, depth+1);
                                        for item in &mut inner {
                                            item["link"]=json!({"url":{"_0":url}});
                                        }
                                        runs.extend(inner);
                                    }
                                } else if !label.is_empty() {
                                    runs.extend(parse_inline(&chars[bracket+1..close], style, depth+1));
                                }
                                index=end+1;continue;
                            }
                        }
                    }
                }
            }
        }
        let mut wrapped=false;
        for size in [3,2] {
            let permitted=matches!(character,'*'|'_') || (size==2 && matches!(character,'~'|'='));
            let boundary_ok = character != '_' || index == 0 || !ascii_word(chars[index-1]);
            if permitted && boundary_ok && chars.get(index..index+size).is_some_and(|s| s.iter().all(|c| *c==character)) {
                if let Some(close)=sequence(chars,index+size,&vec![character;size]) {
                    let close_boundary_ok = character != '_' || !chars.get(close+size).is_some_and(|c| ascii_word(*c));
                    if close>index+size && close_boundary_ok {
                        emit(&mut buffer,&mut runs,style);
                        let mut nested=style;
                        match character {
                            '*'|'_' => {nested.bold=true;if size==3 {nested.italic=true;}},
                            '~'=>nested.strike=true,'='=>nested.highlight=true,_=>{}
                        }
                        runs.extend(parse_inline(&chars[index+size..close],nested,depth+1));
                        index=close+size;wrapped=true;break;
                    }
                }
            }
        }
        if wrapped {continue;}
        if matches!(character,'*'|'_') && (index==0 || !ascii_word(chars[index-1]))
            && chars.get(index+1).is_some_and(|c| !c.is_whitespace() && *c!=character) {
            if let Some(close)=single_close(chars,index+1,character) {
                if !chars.get(close+1).is_some_and(|c| ascii_word(*c)) {
                    emit(&mut buffer,&mut runs,style);
                    runs.extend(parse_inline(&chars[index+1..close],Style {italic:true,..style},depth+1));
                    index=close+1;continue;
                }
            }
        }
        buffer.push(character);index+=1;
    }
    emit(&mut buffer,&mut runs,style);
    runs
}
