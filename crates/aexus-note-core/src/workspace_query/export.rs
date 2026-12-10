use super::{priority_name,property_value,Context};
use crate::formula::{self,ResultValue};
use crate::workspace::{array,boolean,number,string};
use crate::{Error,Result};
use chrono::{SecondsFormat,Utc};
use serde_json::Value;
use std::collections::HashSet;

pub(super) fn render(context:&Context,items:&[Value],format:&str)->Result<String>{
    let markdown=match format{
        "csv"=>false,"markdown"|"md"=>true,
        _=>return Err(Error::Message(format!("Unsupported workspace export format: {format}")))
    };
    let properties=array(&context.database,"properties").into_iter().filter(|p|boolean(p,"isVisibleInTable",true)).collect::<Vec<_>>();
    let formulas=array(&context.config,"formulas").into_iter().filter(|p|boolean(p,"isVisibleInTable",true)).collect::<Vec<_>>();
    let rollups=array(&context.config,"rollups").into_iter().filter(|p|boolean(p,"isVisibleInTable",true)).collect::<Vec<_>>();
    let mut headers=if markdown{vec!["Done","Title","Status","Priority","Due Date"]}
        else{vec!["Title","Status","Priority","Completed","Due Date","Tags"]}
        .into_iter().map(str::to_owned).collect::<Vec<_>>();
    for spec in properties.iter().chain(&formulas).chain(&rollups){
        headers.push(string(spec,"name").unwrap_or("").to_owned());
    }
    let mut rows=Vec::new();
    let placeholder=if markdown{"-"}else{""};
    for item in items{
        let status=array(&context.database,"columns").into_iter().find(|column|column["id"]==item["columnId"])
            .and_then(|column|string(&column,"name").map(str::to_owned)).unwrap_or_default();
        let due=item["dueDate"].as_f64().and_then(formula::local_datetime).map(|date|{
            if markdown{date.format("%Y-%m-%d").to_string()}else{date.with_timezone(&Utc).to_rfc3339_opts(SecondsFormat::Secs,true)}
        }).unwrap_or_else(||placeholder.to_owned());
        let mut row=if markdown{
            vec![if boolean(item,"isCompleted",false){"[x]"}else{"[ ]"}.into(),string(item,"title").unwrap_or("").into(),
                status,if number(item,"priority",0.0)==0.0{"-"}else{priority_name(item)}.into(),due]
        }else{
            vec![string(item,"title").unwrap_or("").into(),status,priority_name(item).into(),
                boolean(item,"isCompleted",false).to_string(),due,
                array(item,"tags").iter().filter_map(Value::as_str).collect::<Vec<_>>().join("; ")]
        };
        for property in &properties{
            let id=string(property,"id").unwrap_or("");
            let value=property_value(&item["propertyValues"][id],Some(property));
            let text=property_text(&value);
            row.push(if text.is_empty(){placeholder.into()}else{text});
        }
        for formula in &formulas{
            let value=context.evaluate(string(formula,"expression").unwrap_or(""),item,&mut HashSet::new());
            let text=value.formatted(formula.get("format").unwrap_or(&Value::Null));
            row.push(if text.is_empty(){placeholder.into()}else{text});
        }
        for rollup in &rollups{
            let result=context.rollup_summary(item,rollup,&context.database,&context.config,&mut HashSet::new());
            let text=string(&result,"formattedValue").unwrap_or("").to_owned();
            row.push(if text.is_empty(){placeholder.into()}else{text});
        }
        rows.push(row);
    }
    if markdown{
        let cell=|raw:&str|raw.replace('|',"\\|").replace('\n'," ");
        let line=|cells:&[String]|format!("| {} |",cells.iter().map(|value|cell(value)).collect::<Vec<_>>().join(" | "));
        let mut output=vec![format!("# {}",string(&context.database,"title").unwrap_or("")),String::new(),line(&headers),
            format!("| {} |",vec!["---";headers.len()].join(" | "))];
        output.extend(rows.iter().map(|row|line(row)));
        Ok(output.join("\n"))
    }else{
        let mut output=vec![headers];output.extend(rows);
        Ok(output.iter().map(|row|row.iter().map(|value|escape_csv(value)).collect::<Vec<_>>().join(",")).collect::<Vec<_>>().join("\n"))
    }
}

pub(super) fn property_text(value:&ResultValue)->String{
    match value{
        ResultValue::Number(number)=>number.to_string(),
        ResultValue::Boolean(checked)=>if *checked{"Yes"}else{"No"}.into(),
        ResultValue::Date(epoch)=>formula::local_datetime(*epoch).map(|date|date.with_timezone(&Utc).to_rfc3339_opts(SecondsFormat::Secs,true)).unwrap_or_default(),
        _=>value.text()
    }
}

fn escape_csv(raw:&str)->String{
    if raw.contains([',','"','\n']){format!("\"{}\"",raw.replace('"',"\"\""))}else{raw.to_owned()}
}
