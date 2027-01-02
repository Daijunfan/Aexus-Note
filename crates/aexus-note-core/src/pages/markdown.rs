use super::blocks;
use crate::workspace::{array, boolean, number, string};
use serde_json::{json, Value};

pub(super) fn render(page:&Value)->String{
    let title=string(page,"title").unwrap_or("Untitled").trim();
    let mut lines=vec![format!("# {}",if title.is_empty(){"Untitled"}else{title}),String::new()];
    let mut properties=page.get("properties").and_then(Value::as_object)
        .map(|p|p.iter().filter(|(key,_)|!key.starts_with('_')).collect::<Vec<_>>()).unwrap_or_default();
    properties.sort_by_key(|entry|entry.0.to_lowercase());
    let has_properties=!properties.is_empty();
    for (key,value) in properties{
        if let Some(value)=value.as_str().filter(|v|!v.is_empty()){lines.push(format!("- **{key}**: {value}"));}
    }
    if has_properties{lines.push(String::new());}
    render_blocks(&array(page,"blocks"),0,&mut lines);
    format!("{}\n",lines.join("\n").trim())
}

fn inline(block:&Value)->String{
    let text=blocks::own_text(block);
    let runs=array(block,"richRuns");
    let concatenated=runs.iter().filter_map(|r|string(r,"text")).collect::<String>();
    if runs.is_empty()||(!string(block,"text").unwrap_or("").is_empty()&&concatenated!=text){return text;}
    runs.iter().map(|run|{
        let mut text=string(run,"text").unwrap_or("").to_owned();
        if boolean(run,"isInlineCode",false){let tick=char::from(96);text=format!("{tick}{text}{tick}");}
        if boolean(run,"isBold",false){text=format!("**{text}**");}
        if boolean(run,"isItalic",false){text=format!("*{text}*");}
        if boolean(run,"isStrikethrough",false){text=format!("~~{text}~~");}
        if let Some(url)=run["link"]["url"]["_0"].as_str(){text=format!("[{text}]({url})");}
        else if let Some(id)=run["link"]["note"]["noteId"].as_str(){text=format!("[{text}](aexus://note/{id})");}
        text
    }).collect()
}

fn render_blocks(list:&[Value],indent:usize,out:&mut Vec<String>){
    let pad="  ".repeat(indent);
    let mut counter=0;
    for block in list{
        let kind=string(block,"type").unwrap_or("paragraph");
        let text=if ["codeBlock","equation"].contains(&kind){blocks::own_text(block)}else{inline(block)};
        counter=if kind=="numberedList"{counter+1}else{0};
        match kind{
            "heading1"=>out.push(format!("{pad}# {text}")),
            "heading2"=>out.push(format!("{pad}## {text}")),
            "heading3"=>out.push(format!("{pad}### {text}")),
            "todo"=>out.push(format!("{pad}- [{}] {text}",if boolean(block,"isChecked",false){"x"}else{" "})),
            "bulletList"=>out.push(format!("{pad}- {text}")),
            "numberedList"=>out.push(format!("{pad}{counter}. {text}")),
            "toggle"=>{out.push(format!("{pad}- **{}**",if text.is_empty(){"Toggle"}else{&text}));render_blocks(&array(block,"children"),indent+1,out);}
            "callout"=>out.push(format!("{pad}> {} {text}",string(block,"calloutIcon").unwrap_or("💡"))),
            "quote"=>out.push(format!("{pad}> {text}")),
            "codeBlock"=>{
                let fence=char::from(96).to_string().repeat(3);
                out.push(format!("{pad}{fence}{}",string(block,"codeLanguage").unwrap_or("swift")));
                out.extend(text.split('\n').map(|line|format!("{pad}{line}")));
                out.push(format!("{pad}{fence}"));
            }
            "equation"=>out.push(format!("{pad}$$\n{pad}{text}\n{pad}$$")),
            "divider"=>out.push(format!("{pad}---")),
            "columnList"=>for (index,column) in array(block,"columns").iter().enumerate(){
                out.push(format!("{pad}<!-- Column {} -->",index+1));render_blocks(&array(column,"blocks"),indent,out);
            },
            "subpageLink"=>{
                let text=if text.is_empty(){"Subpage"}else{&text};
                out.push(if let Some(id)=string(block,"targetPageId"){
                    format!("{pad}- [{text}](aexus://workspace/{id})")
                }else{format!("{pad}- [[{text}]]")});
            }
            "syncedBlock"=>render_blocks(&array(block,"children"),indent,out),
            "inlineDatabase"=>{
                let text=if text.is_empty(){"Embedded Database"}else{&text};
                out.push(if let Some(id)=string(block,"inlineDatabaseId"){
                    format!("{pad}[Database: {text}](aexus://database/{id})")
                }else{format!("{pad}[Database: {text}]")});
            }
            "mindMapEmbed"=>out.push(format!("{pad}- 🧠 Mind Map: {text}")),
            "tableOfContents"=>out.push(format!("{pad}*[Table of Contents]*")),
            "bookmark"=>out.push(format!("{pad}[{text}]({})",string(block,"bookmarkURL").unwrap_or(&text))),
            "simpleTable"=>{
                let rows=blocks::table_rows(block);
                if let Some(first)=rows.first(){
                    let format_row = |row: &[String]| {
                        row.iter()
                            .map(|cell| crate::document::escape_markdown_table_cell(cell))
                            .collect::<Vec<_>>()
                            .join(" | ")
                    };
                    out.push(format!("{pad}| {} |",format_row(first)));
                    out.push(format!("{pad}| {} |",first.iter().map(|_|"---").collect::<Vec<_>>().join(" | ")));
                    for row in rows.iter().skip(1){out.push(format!("{pad}| {} |",format_row(row)));}
                }
            }
            _=>out.push(if text.is_empty(){String::new()}else{format!("{pad}{text}")}),
        }
        if !["toggle","syncedBlock"].contains(&kind){render_blocks(&array(block,"children"),indent+1,out);}
    }
}

pub(super) fn to_document(page:&Value)->Value{
    let title=string(page,"title").unwrap_or("Untitled");
    let mut title_block=blocks::paragraph(if title.trim().is_empty(){"Untitled"}else{title});
    title_block["richRuns"]=json!([blocks::text_run(title)]);
    let mut paragraphs=vec![blocks::paragraph_for_note(&title_block,"title",0)];
    let mut segments=Vec::new();
    append_document(&array(page,"blocks"),0,&mut paragraphs,&mut segments);
    flush(&mut paragraphs,&mut segments);
    json!({"schemaVersion":1,"segments":segments})
}

fn flush(paragraphs:&mut Vec<Value>,segments:&mut Vec<Value>){
    if !paragraphs.is_empty(){
        segments.push(json!({"richText":{"id":crate::util::new_id(),"paragraphs":std::mem::take(paragraphs)}}));
    }
}

fn append_document(list:&[Value],indent:usize,paragraphs:&mut Vec<Value>,segments:&mut Vec<Value>){
    for block in list{
        let kind=string(block,"type").unwrap_or("paragraph");
        let id=string(block,"id").map(str::to_owned).unwrap_or_else(crate::util::new_id);
        let style=match kind{
            "paragraph"=>"body","heading1"=>"heading","heading2"|"heading3"|"toggle"=>"subheading",
            "todo"=>"checklist","bulletList"|"subpageLink"|"mindMapEmbed"=>"bulletList","numberedList"=>"numberedList",
            "callout"|"quote"=>"blockQuote","codeBlock"=>"monostyled",_=>""
        };
        if !style.is_empty(){
            let mut paragraph=blocks::paragraph_for_note(block,style,indent);
            if kind=="callout"{
                let text=format!("{} {}",string(block,"calloutIcon").unwrap_or("💡"),blocks::own_text(block));
                paragraph["runs"]=json!([blocks::text_run(&text)]);
            }
            paragraphs.push(paragraph);
        }else{
            match kind{
                "equation"=>{flush(paragraphs,segments);segments.push(json!({"latex":{"id":id,"expression":blocks::own_text(block)}}));}
                "divider"=>{flush(paragraphs,segments);segments.push(json!({"divider":{"id":id}}));}
                "columnList"=>for column in array(block,"columns"){append_document(&array(&column,"blocks"),indent,paragraphs,segments);},
                "inlineDatabase"=>if let Some(database)=string(block,"inlineDatabaseId"){
                    flush(paragraphs,segments);segments.push(json!({"database":{"id":id,"databaseId":database}}));
                },
                "bookmark"=>if let Some(url)=string(block,"bookmarkURL"){
                    flush(paragraphs,segments);segments.push(json!({"bookmark":{"id":id,"url":url,"title":blocks::own_text(block),"descriptionText":block["metadata"].get("description")}}));
                },
                "simpleTable"=>{
                    flush(paragraphs,segments);
                    let mut rows=blocks::table_rows(block);let count=rows.iter().map(Vec::len).max().unwrap_or(1).max(1);
                    for row in &mut rows{row.resize(count,String::new());}
                    segments.push(json!({"table":{"id":id,"data":{"rows":rows,"hasHeaderRow":block["metadata"]["tableHasHeaderRow"].as_str()!=Some("0")}}}));
                }
                "syncedBlock"=>append_document(&array(block,"children"),indent,paragraphs,segments),
                _=>{}
            }
        }
        if kind!="syncedBlock"{append_document(&array(block,"children"),indent+1,paragraphs,segments);}
    }
}

pub(super) fn from_document(document:&Value,title:&str)->Vec<Value>{
    let mut result=Vec::new();let mut skipped_title=false;
    for segment in array(document,"segments"){
        if let Some(rich)=segment.get("richText"){
            for paragraph in array(rich,"paragraphs"){
                let runs=array(&paragraph,"runs");
                let text=runs.iter().filter_map(|r|string(r,"text")).collect::<String>();
                let style=string(&paragraph,"style").unwrap_or("body");
                if !skipped_title&&style=="title"&&text.trim()==title.trim(){skipped_title=true;continue;}
                skipped_title=true;
                let kind=match style{
                    "title"|"heading"=>"heading1","subheading"=>"heading2","monostyled"=>"codeBlock",
                    "blockQuote"=>"quote","checklist"=>"todo","bulletList"|"dashedList"=>"bulletList","numberedList"=>"numberedList",_=>"paragraph"
                };
                let mut block=blocks::paragraph(&text);block["type"]=json!(kind);
                if let Some(id)=paragraph.get("id"){block["id"]=id.clone();}
                block["richRuns"]=json!(runs);block["isChecked"]=json!(boolean(&paragraph,"isChecked",false));
                block["isExpanded"]=json!(!boolean(&paragraph,"isCollapsed",false));block["indentLevel"]=json!(number(&paragraph,"indentLevel",0.0).max(0.0) as i64);
                block["codeLanguage"]=json!(string(&paragraph,"codeLanguage").unwrap_or("swift"));result.push(block);
            }
        }else{
            let Some((kind,value))=segment.as_object().and_then(|o|o.iter().next())else{continue;};
            let mut block=blocks::paragraph("");
            if let Some(id)=value.get("id"){block["id"]=id.clone();}
            match kind.as_str(){
                "divider"=>block["type"]=json!("divider"),
                "database"=>{block["type"]=json!("inlineDatabase");block["inlineDatabaseId"]=value["databaseId"].clone();}
                "latex"=>{block["type"]=json!("equation");block["text"]=value["expression"].clone();}
                "bookmark"=>{
                    block["type"]=json!("bookmark");block["bookmarkURL"]=value["url"].clone();
                    block["text"]=value.get("title").filter(|v|v.is_string()).unwrap_or(&value["url"]).clone();
                    if let Some(description)=string(value,"descriptionText"){block["metadata"]["description"]=json!(description);}
                }
                "table"=>{
                    block["type"]=json!("codeBlock");block["codeLanguage"]=json!("markdown");block["showLineNumbers"]=json!(false);
                    let rows=value["data"]["rows"].as_array().cloned().unwrap_or_default();
                    block["text"]=json!(rows.iter().map(|row|row.as_array().into_iter().flatten().filter_map(Value::as_str).collect::<Vec<_>>().join(" | ")).collect::<Vec<_>>().join("\n"));
                }
                "drawioDiagram"=>{
                    block["type"]=json!("callout");block["text"]=json!(string(value,"caption").unwrap_or("Aexus Pad Diagram"));block["calloutIcon"]=json!("📐");block["colorTone"]=json!("orange");
                }
                "audio"=>block["text"]=json!(string(value,"transcript").unwrap_or("")),
                _=>continue,
            }
            result.push(block);
        }
    }
    if result.is_empty(){result.push(blocks::paragraph(""));}
    result
}

pub(super) fn parse(markdown: &str) -> Vec<Value> {
    let mut result = Vec::new();
    let mut code_language: Option<String> = None;
    let mut code_lines = Vec::new();
    for line in markdown.replace("\r\n", "\n").split('\n') {
        let trimmed = line.trim_matches(|character: char| character.is_whitespace() && character != '\n' && character != '\r');
        if let Some(language) = &code_language {
            if trimmed.starts_with("```") {
                let mut block = blocks::paragraph(&code_lines.join("\n"));
                block["type"] = json!("codeBlock");
                block["codeLanguage"] = json!(language);
                result.push(block);
                code_language = None;
                code_lines.clear();
            } else { code_lines.push(line.to_owned()); }
            continue;
        }
        if let Some(language) = trimmed.strip_prefix("```") {
            code_language = Some(if language.trim().is_empty() { "swift" } else { language.trim() }.to_owned());
            continue;
        }
        if trimmed.is_empty() { continue; }
        let (kind, text, checked) = if let Some(text) = trimmed.strip_prefix("### ") { ("heading3", text, false) }
        else if let Some(text) = trimmed.strip_prefix("## ") { ("heading2", text, false) }
        else if let Some(text) = trimmed.strip_prefix("# ") { ("heading1", text, false) }
        else if let Some(text) = trimmed.strip_prefix("- [x] ").or_else(|| trimmed.strip_prefix("- [X] ")) { ("todo", text, true) }
        else if let Some(text) = trimmed.strip_prefix("- [ ] ") { ("todo", text, false) }
        else if let Some(text) = trimmed.strip_prefix("- ").or_else(|| trimmed.strip_prefix("* ")) { ("bulletList", text, false) }
        else if let Some(text) = trimmed.strip_prefix("> ") { ("quote", text, false) }
        else if trimmed == "---" { ("divider", "", false) }
        else { ("paragraph", line, false) };
        let mut block = blocks::paragraph(text);
        block["type"] = json!(kind);
        block["isChecked"] = json!(checked);
        result.push(block);
    }
    // Native BlockTreeEngine intentionally ignores an unterminated code fence.
    if result.is_empty() { result.push(blocks::paragraph("")); }
    result
}
