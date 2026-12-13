use super::{property_value,Context};
use crate::formula::{self,ResultValue};
use crate::workspace::{array,boolean,number,string};
use chrono::Days;
use serde_json::Value;
use std::cmp::Ordering;
use std::collections::HashSet;
use unicode_normalization::{char::is_combining_mark,UnicodeNormalization};

struct PreparedGroup<'a> {
    or: bool,
    rules: Vec<&'a Value>,
    subgroups: Vec<PreparedGroup<'a>>,
}

fn prepare_group<'a>(group: &'a Value, depth: usize) -> Option<PreparedGroup<'a>> {
    if depth > 128 { return None; }
    let rules = group.get("rules").and_then(Value::as_array)
        .map(|list| list.iter().filter(|rule| active(rule)).collect::<Vec<_>>())
        .unwrap_or_default();
    let subgroups = group.get("subgroups").and_then(Value::as_array)
        .map(|list| list.iter().filter_map(|sub| prepare_group(sub, depth + 1)).collect::<Vec<_>>())
        .unwrap_or_default();
    if rules.is_empty() && subgroups.is_empty() { return None; }
    Some(PreparedGroup { or: string(group, "conjunction") == Some("or"), rules, subgroups })
}

fn matches_prepared(context: &Context, item: &Value, group: &PreparedGroup<'_>) -> bool {
    if group.or {
        group.rules.iter().any(|rule| matches_rule(context, item, rule))
            || group.subgroups.iter().any(|sub| matches_prepared(context, item, sub))
    } else {
        group.rules.iter().all(|rule| matches_rule(context, item, rule))
            && group.subgroups.iter().all(|sub| matches_prepared(context, item, sub))
    }
}

pub(super) fn query(context:&Context,search:&str,show_completed:bool)->Vec<Value>{
    let search=fold(search);
    let properties = context.database.get("properties").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]);
    let prepared_filter = prepare_group(&context.config["filterGroup"], 0);
    let mut items=context.items.iter().filter(|item|{
        if !show_completed&&boolean(item,"isCompleted",false){return false;}
        if !search.is_empty(){
            let mut matched = fold(string(item, "title").unwrap_or("")).contains(&search)
                || fold(string(item, "notes").unwrap_or("")).contains(&search);
            if !matched {
                if let Some(tags) = item.get("tags").and_then(Value::as_array) {
                    matched = tags.iter().filter_map(Value::as_str).any(|tag| fold(tag).contains(&search));
                }
            }
            if !matched {
                for schema in properties {
                    if let Some(id) = string(schema, "id") {
                        if fold(&super::export::property_text(&property_value(&item["propertyValues"][id], Some(schema)))).contains(&search) {
                            matched = true;
                            break;
                        }
                    }
                }
            }
            if !matched { return false; }
        }
        prepared_filter.as_ref().is_none_or(|group| matches_prepared(context, item, group))
    }).cloned().collect::<Vec<_>>();
    let rules=array(&context.config,"sortRules");
    let status_columns = std::cell::OnceCell::new();
    items.sort_by(|left,right|{
        for rule in &rules{
            let field=string(rule,"field").unwrap_or("builtin:title");
            let comparison=match field.strip_prefix("builtin:").unwrap_or(field){
                "priority"=>number(left,"priority",0.0).total_cmp(&number(right,"priority",0.0)),
                "status"=>{
                    let columns=status_columns.get_or_init(|| crate::workspace::store::sorted_columns(&context.database));
                    let order=|item:&Value|columns.iter().position(|c|c["id"]==item["columnId"]).unwrap_or(usize::MAX);
                    order(left).cmp(&order(right))
                }
                _=>{
                    let l=context.value(left,field,&mut HashSet::new());
                    let r=context.value(right,field,&mut HashSet::new());
                    compare(&l,&r)
                }
            };
            if comparison!=Ordering::Equal{return if boolean(rule,"ascending",true){comparison}else{comparison.reverse()};}
        }
        number(left,"sortOrder",0.0).total_cmp(&number(right,"sortOrder",0.0))
            .then_with(||number(left,"createdAt",0.0).total_cmp(&number(right,"createdAt",0.0)))
    });
    items
}

fn active(rule:&Value)->bool{
    if !boolean(rule,"isEnabled",true){return false;}
    let op=string(rule,"op").unwrap_or("contains");
    ["empty","not_empty","isEmpty","isNotEmpty"].contains(&op)||!operand(rule).trim().is_empty()
}

fn operand(rule:&Value)->String{
    rule.get("value").map(|value|value.as_str().map(str::to_owned).unwrap_or_else(||value.to_string())).unwrap_or_default()
}

fn matches_rule(context:&Context,item:&Value,rule:&Value)->bool{
    let op=string(rule,"op").unwrap_or("contains");
    let expected=operand(rule).trim().to_owned();
    let actual=context.value(item,string(rule,"field").unwrap_or("builtin:title"),&mut HashSet::new());
    if ["empty","isEmpty"].contains(&op){return actual.empty();}
    if ["not_empty","isNotEmpty"].contains(&op){return !actual.empty();}
    if expected.is_empty(){return true;}
    if let ResultValue::Date(date)=&actual{
        let expected_date=match expected.to_lowercase().as_str(){
            "today"=>formula::start_of_day(context.now),
            "tomorrow"=>formula::local_datetime(context.now).and_then(|date|date.checked_add_days(Days::new(1))).and_then(|d|formula::start_of_day(d.timestamp() as f64)),
            "yesterday"=>formula::local_datetime(context.now).and_then(|date|date.checked_sub_days(Days::new(1))).and_then(|d|formula::start_of_day(d.timestamp() as f64)),
            _=>formula::parse_date(&expected).and_then(formula::start_of_day)
        };
        if let (Some(actual),Some(expected))=(formula::start_of_day(*date),expected_date){
            if let Some(result)=compare_numbers(op,actual,expected){return result;}
        }
    }else if actual.empty()&&["before","after","on_or_before","on_or_after","gt","gte","lt","lte"].contains(&op){return false;}
    if let (Some(actual),Ok(expected))=(actual.number(),expected.parse::<f64>()){
        if let Some(result)=compare_numbers(op,actual,expected){return result;}
    }
    if let ResultValue::Boolean(actual)=actual{
        let expected=["true","1","yes","checked","done"].contains(&expected.to_lowercase().as_str());
        match op{"is"|"equals"=>return actual==expected,"is_not"|"notEquals"=>return actual!=expected,_=>{}}
    }
    let expected=fold(&expected);
    if let ResultValue::List(list)=&actual{
        match op{
            "is"|"equals"=>return list.iter().any(|v|fold(&v.text())==expected),
            "is_not"|"notEquals"=>return !list.iter().any(|v|fold(&v.text())==expected),
            "contains"=>return list.iter().any(|v|fold(&v.text()).contains(&expected)),
            "not_contains"|"notContains"=>return !list.iter().any(|v|fold(&v.text()).contains(&expected)),
            _=>{}
        }
    }
    let actual=fold(&actual.text());
    match op{
        "is"|"equals"=>actual==expected,"is_not"|"notEquals"=>actual!=expected,
        "contains"=>actual.contains(&expected),"not_contains"|"notContains"=>!actual.contains(&expected),
        "starts_with"|"startsWith"=>actual.starts_with(&expected),"ends_with"|"endsWith"=>actual.ends_with(&expected),
        _=>false
    }
}

fn compare_numbers(op:&str,actual:f64,expected:f64)->Option<bool>{
    Some(match op{
        "is"|"equals"=>(actual-expected).abs()<1e-9,
        "is_not"|"notEquals"=>(actual-expected).abs()>=1e-9,
        "gt"|"greaterThan"|"after"=>actual>expected,
        "gte"|"greaterThanOrEqual"|"on_or_after"=>actual>=expected,
        "lt"|"lessThan"|"before"=>actual<expected,
        "lte"|"lessThanOrEqual"|"on_or_before"=>actual<=expected,
        _=>return None
    })
}

fn compare(left:&ResultValue,right:&ResultValue)->Ordering{
    match (left.empty(),right.empty()){
        (true,true)=>return Ordering::Equal,(true,false)=>return Ordering::Greater,(false,true)=>return Ordering::Less,_=>{}
    }
    if let (ResultValue::Date(left),ResultValue::Date(right))=(left,right){
        return left.total_cmp(right);
    }
    if let (Some(left),Some(right))=(left.number(),right.number()){
        return if (left-right).abs()<1e-9{Ordering::Equal}else{left.total_cmp(&right)};
    }
    natural_compare(&left.text(),&right.text())
}

pub(super) fn fold(text:&str)->String{
    text.nfkd().filter(|ch|!is_combining_mark(*ch)).flat_map(char::to_lowercase).collect()
}

fn natural_compare(left:&str,right:&str)->Ordering{
    let left=fold(left).chars().collect::<Vec<_>>();let right=fold(right).chars().collect::<Vec<_>>();
    let (mut l,mut r)=(0,0);
    while l<left.len()&&r<right.len(){
        if left[l].is_ascii_digit()&&right[r].is_ascii_digit(){
            let lstart=l;let rstart=r;
            while l<left.len()&&left[l].is_ascii_digit(){l+=1;}
            while r<right.len()&&right[r].is_ascii_digit(){r+=1;}
            let lnum=left[lstart..l].iter().collect::<String>();let rnum=right[rstart..r].iter().collect::<String>();
            let lnum=lnum.trim_start_matches('0');let rnum=rnum.trim_start_matches('0');
            let comparison=lnum.len().cmp(&rnum.len()).then_with(||lnum.cmp(rnum));
            if comparison!=Ordering::Equal{return comparison;}
        }else{
            let comparison=left[l].cmp(&right[r]);if comparison!=Ordering::Equal{return comparison;}l+=1;r+=1;
        }
    }
    (left.len()-l).cmp(&(right.len()-r))
}
