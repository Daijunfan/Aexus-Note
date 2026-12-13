//! Pure query projection over the shared workspace data model.
mod aggregate;
mod export;
mod filter;
mod group;

use crate::formula::{self, ResultValue};
use crate::workspace::{array, boolean, database_id, merge, number, property_payload, required, store, string};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

pub(crate) fn execute(conn:&Connection,operation:&str,payload:&Value)->Result<Value>{
    if operation=="workspace.formula.evaluate"&&string(payload,"databaseId").is_none()
        &&string(payload,"itemId").is_none()&&payload.get("item").is_none(){
        let expression=required(payload,"expression")?;
        let properties=payload.get("properties").and_then(Value::as_object);
        let value=formula::evaluate(expression,crate::util::now(),&mut |name|{
            let value=properties.and_then(|p|p.get(name).or_else(||p.iter().find(|(key,_)|key.to_lowercase()==name.to_lowercase()).map(|(_,value)|value)));
            value.map(|v|property_value(v,None)).unwrap_or(ResultValue::Null)
        });
        return Ok(value.json());
    }
    let mut payload=payload.clone();
    if payload.get("item").is_none(){
        if let Some(id)=string(&payload,"itemId"){
            payload["item"]=store::item(conn,id)?;
        }
    }
    if string(&payload,"databaseId").is_none(){
        if let Some(id)=payload.get("item").and_then(|item|string(item,"databaseId")).map(str::to_owned){
            payload["databaseId"]=json!(id);
        }
    }
    let context=Context::load(conn,&payload)?;
    if operation=="workspace.formula.evaluate"{
        let item=payload.get("item").cloned().or_else(||context.items.first().cloned())
            .ok_or_else(||Error::Message("A formula item is required when the database has no rows".into()))?;
        let mut visiting=HashSet::new();
        let value=context.evaluate(required(&payload,"expression")?,&item,&mut visiting);
        return Ok(value.json());
    }
    let show_completed=boolean(&payload,"showCompleted",boolean(&context.config,"showCompleted",true));
    let query=string(&payload,"query").or_else(||string(&payload,"searchQuery")).unwrap_or("").trim().to_lowercase();
    let filtered=filter::query(&context,&query,show_completed);
    if operation.starts_with("workspace.export"){
        let format=if operation.ends_with(".csv"){"csv"}else if operation.ends_with(".markdown"){"markdown"}else{string(&payload,"format").unwrap_or("csv")};
        let content=export::render(&context,&filtered,format)?;
        return Ok(json!({"format":format,"content":content}));
    }
    if operation=="workspace.summary"{
        let field=string(&payload,"field").unwrap_or("builtin:title");
        let function=string(&payload,"function").unwrap_or("count");
        return Ok(context.summary(&filtered,field,function));
    }
    let compact_groups=boolean(&payload,"compactGroups",false);
    let groups=group::group(&context,&filtered,compact_groups);
    let mut summaries=serde_json::Map::new();
    if let Some(specs)=context.config["columnSummaries"].as_object(){
        for (field,function) in specs{
            if let Some(function)=function.as_str(){summaries.insert(field.clone(),context.summary(&filtered,field,function));}
        }
    }
    let mut spans=serde_json::Map::new();
    let mut computed=serde_json::Map::new();
    for item in &filtered{
        let id=required(item,"id")?;
        if let Some(span)=context.timeline_span(item){spans.insert(id.into(),span);}
        let mut values=serde_json::Map::new();
        for (key,prefix) in [("formulas","formula"),("relations","relation"),("rollups","rollup")]{
            for spec in entries(&context.config,key){
                if let Some(spec_id)=string(spec,"id"){
                    let field=format!("{prefix}:{spec_id}");
                    let (value,display)=if prefix=="rollup"{
                        let summary=context.rollup_summary(item,spec,&context.database,&context.config,&mut HashSet::new());
                        (rollup_value(&summary),string(&summary,"formattedValue").unwrap_or("").to_owned())
                    }else{
                        let value=context.value(item,&field,&mut HashSet::new());
                        let display=value.formatted(spec.get("format").unwrap_or(&Value::Null));
                        (value,display)
                    };
                    let mut cell=value.json();
                    cell["displayText"]=json!(display);cell["formatted"]=cell["displayText"].clone();
                    if prefix=="relation"{
                        cell["relatedItemIds"]=context.config["itemRelationsByKey"][id][spec_id].as_array().cloned().map(Value::Array).unwrap_or_else(||json!([]));
                        cell["targetDatabaseId"]=spec["targetDatabaseId"].clone();
                    }
                    values.insert(field,cell);
                }
            }
        }
        computed.insert(id.into(),Value::Object(values));
    }
    Ok(json!({
        "items":filtered,"groups":groups,"summaries":summaries,"computedByItem":computed,
        "timelineSpans":spans,"total":context.items.len(),"filteredTotal":filtered.len(),
        "viewType":context.config["activeViewType"],"viewTabs":context.config["viewTabs"],
        "activeViewTabId":context.config["activeViewTabId"],"config":context.config,"database":context.database
    }))
}

fn entries<'a>(object: &'a Value, key: &str) -> &'a [Value] {
    object[key].as_array().map(Vec::as_slice).unwrap_or_default()
}

fn rollup_value(summary: &Value) -> ResultValue {
    if let Some(number)=summary["numericValue"].as_f64(){ResultValue::Number(number)}
    else{ResultValue::Text(string(summary,"formattedValue").unwrap_or("").into())}
}

struct Context{
    database:Value,
    config:Value,
    items:Vec<Value>,
    databases:HashMap<String,Value>,
    target_items:HashMap<String,Vec<Value>>,
    item_index:HashMap<String,HashMap<String,usize>>,
    now:f64,
}

fn build_item_index(items:&[Value])->HashMap<String,usize>{
    items.iter().enumerate().filter_map(|(idx,item)|string(item,"id").map(|id|(id.to_owned(),idx))).collect()
}

impl Context{
    fn load(conn:&Connection,payload:&Value)->Result<Self>{
        let id=database_id(payload)?;
        let database=store::database(conn,id)?;
        let mut config=store::config(conn,id)?;
        if let Some(patch)=payload.get("config"){config=merge(config,patch);}
        let selected=string(payload,"viewId").or_else(||string(&config,"activeViewTabId")).map(str::to_owned);
        if let Some(view_id)=selected{
            if let Some(view)=array(&config,"viewTabs").into_iter().find(|v|string(v,"id")==Some(view_id.as_str())){
                for key in ["filterGroup","sortRules","groupBy","columnSummaries","timelineScale","showCompleted","hiddenPropertyKeys","columnWidths"]{
                    if let Some(value)=view.get(key){config[key]=value.clone();}
                }
                config["activeViewTabId"]=json!(view_id);
                if let Some(kind)=view.get("viewType"){config["activeViewType"]=kind.clone();}
            }else if string(payload,"viewId").is_some(){return Err(Error::Message(format!("View not found: {view_id}")));}
        }
        if let Some(patch)=payload.get("config"){
            crate::workspace::wire::config_value(patch)?;
            config=merge(config,patch);
        }
        // Load only the selected database and relation target databases actually referenced.
        let items = store::items(conn, Some(id))?;
        if entries(&config,"relations").is_empty()
            && config["itemRelationsByKey"].as_object().is_none_or(|map|map.is_empty()){
            return Ok(Self{database,config,items,databases:HashMap::new(),target_items:HashMap::new(),item_index:HashMap::new(),now:crate::util::now()});
        }
        let mut needed_targets: HashSet<String> = HashSet::new();
        for relation in entries(&config, "relations") {
            if let Some(target_id) = string(relation, "targetDatabaseId").filter(|s| !s.is_empty()) {
                needed_targets.insert(target_id.to_owned());
            }
        }
        let mut target_items: HashMap<String, Vec<Value>> = HashMap::new();
        let mut databases: HashMap<String, Value> = HashMap::new();
        let mut item_index: HashMap<String, HashMap<String, usize>> = HashMap::new();
        item_index.insert(id.to_owned(), build_item_index(&items));
        for target_id in needed_targets {
            if target_id == id { continue; }
            if let Some(target_db) = store::database_optional(conn, &target_id)? {
                databases.insert(target_id.clone(), target_db);
                let loaded = store::items(conn, Some(&target_id))?;
                item_index.insert(target_id.clone(), build_item_index(&loaded));
                target_items.insert(target_id, loaded);
            }
        }
        Ok(Self{database,config,items,databases,target_items,item_index,now:crate::util::now()})
    }

    fn item_by_id(&self, db_id: &str, item_id: &str) -> Option<&Value> {
        let index = *self.item_index.get(db_id)?.get(item_id)?;
        if string(&self.database, "id") == Some(db_id) {
            self.items.get(index)
        } else {
            self.target_items.get(db_id)?.get(index)
        }
    }

    fn value(&self,item:&Value,field:&str,visiting:&mut HashSet<String>)->ResultValue{
        self.value_in(item,field,&self.database,&self.config,visiting)
    }

    fn value_in(&self,item:&Value,field:&str,database:&Value,config:&Value,visiting:&mut HashSet<String>)->ResultValue{
        let field=field.strip_prefix("builtin:").unwrap_or(field);
        if let Some(id)=field.strip_prefix("prop:"){
            let schema=entries(database,"properties").iter().find(|p|string(p,"id")==Some(id));
            return property_value(&item["propertyValues"][id],schema);
        }
        if let Some(id)=field.strip_prefix("formula:"){
            let spec=entries(config,"formulas").iter().find(|f|string(f,"id")==Some(id));
            let Some(spec)=spec else{return ResultValue::Null;};
            if !visiting.insert(id.to_owned()){return ResultValue::Error("Circular formula".into());}
            let value=self.evaluate_in(string(spec,"expression").unwrap_or(""),item,database,config,visiting);
            visiting.remove(id);return value;
        }
        if let Some(id)=field.strip_prefix("relation:"){
            let targets=entries(&config["itemRelationsByKey"][required(item,"id").unwrap_or("")],id);
            if targets.is_empty(){return ResultValue::Null;}
            let relation=entries(config,"relations").iter().find(|r|string(r,"id")==Some(id));
            let target_id=relation.and_then(|r|string(r,"targetDatabaseId")).or_else(||string(database,"id")).unwrap_or("");
            return ResultValue::List(targets.iter().filter_map(Value::as_str).map(|id|{
                let title=self.item_by_id(target_id,id).and_then(|item|string(item,"title")).unwrap_or(id);
                ResultValue::Text(title.into())
            }).collect());
        }
        if let Some(id)=field.strip_prefix("rollup:"){
            let spec=entries(config,"rollups").iter().find(|r|string(r,"id")==Some(id));
            let Some(spec)=spec else{return ResultValue::Null;};
            return rollup_value(&self.rollup_summary(item,spec,database,config,visiting));
        }
        match field{
            "title"=>nonempty(string(item,"title").unwrap_or("")),
            "status"=>nonempty(entries(database,"columns").iter().find(|c|c["id"]==item["columnId"]).and_then(|c|string(c,"name")).unwrap_or("")),
            "priority"=>if number(item,"priority",0.0)==0.0{ResultValue::Null}else{ResultValue::Text(priority_name(item).into())},
            "dueDate"=>item["dueDate"].as_f64().map(ResultValue::Date).unwrap_or(ResultValue::Null),
            "createdAt"=>ResultValue::Date(number(item,"createdAt",0.0)),
            "updatedAt"=>ResultValue::Date(number(item,"updatedAt",0.0)),
            "isCompleted"=>ResultValue::Boolean(boolean(item,"isCompleted",false)),
            "isFlagged"=>ResultValue::Boolean(boolean(item,"isFlagged",false)),
            "tags"=>{let tags=array(item,"tags");if tags.is_empty(){ResultValue::Null}else{ResultValue::List(tags.iter().map(ResultValue::from_json).collect())}}
            raw if uuid::Uuid::parse_str(raw).is_ok()=>{
                self.value_in(item,&format!("prop:{raw}"),database,config,visiting)
            }
            _=>nonempty(string(item,"title").unwrap_or("")),
        }
    }

    fn rollup_summary(&self,item:&Value,spec:&Value,database:&Value,config:&Value,visiting:&mut HashSet<String>)->Value{
        let relation_id=string(spec,"relationPropertyId").unwrap_or("");
        let field=string(spec,"targetField").unwrap_or("builtin:isCompleted");
        let function=string(spec,"aggregation").unwrap_or("checked_percent");
        let relation=entries(config,"relations").iter().find(|r|string(r,"id")==Some(relation_id));
        let Some(relation)=relation else{return json!({"field":field,"function":function,"numericValue":null,"formattedValue":""});};
        let target=string(relation,"targetDatabaseId").unwrap_or("");
        let targets=entries(&config["itemRelationsByKey"][string(item,"id").unwrap_or("")],relation_id);
        if targets.is_empty(){return aggregate::summarize(field,function,&[]);}
        let target_database=self.databases.get(target).unwrap_or(database);
        let mut seen=HashSet::new();
        let empty_config=json!({});
        let values=targets.iter().filter_map(Value::as_str)
            .filter(|id|seen.insert(*id))
            .filter_map(|id|self.item_by_id(target,id))
            .map(|item|self.value_in(item,field,target_database,&empty_config,visiting)).collect::<Vec<_>>();
        aggregate::summarize(field,function,&values)
    }

    fn evaluate(&self,expression:&str,item:&Value,visiting:&mut HashSet<String>)->ResultValue{
        self.evaluate_in(expression,item,&self.database,&self.config,visiting)
    }

    fn evaluate_in(&self,expression:&str,item:&Value,database:&Value,config:&Value,visiting:&mut HashSet<String>)->ResultValue{
        formula::evaluate(expression,self.now,&mut |name|{
            let key=name.trim();let lower=key.to_lowercase();
            for (collection,prefix) in [("properties","prop"),("formulas","formula"),("rollups","rollup")]{
                let specs=entries(if collection=="properties"{database}else{config},collection);
                let spec=specs.iter().find(|s|string(s,"name")==Some(key))
                    .or_else(||specs.iter().find(|s|string(s,"name").is_some_and(|s|s.to_lowercase()==lower)));
                if let Some(id)=spec.and_then(|s|string(s,"id")){
                    return self.value_in(item,&format!("{prefix}:{id}"),database,config,visiting);
                }
            }
            match lower.as_str(){
                "title"|"name"|"标题"|"名称"=>ResultValue::Text(string(item,"title").unwrap_or("").into()),
                "notes"|"description"|"备注"=>ResultValue::Text(string(item,"notes").unwrap_or("").into()),
                "priority"|"优先级"=>ResultValue::Number(number(item,"priority",0.0)),
                "priorityname"|"priority label"=>ResultValue::Text(priority_name(item).into()),
                "subtasks"|"subtaskcount"=>ResultValue::Number(array(item,"subtasks").len() as f64),
                "completedsubtasks"=>ResultValue::Number(array(item,"subtasks").iter().filter(|s|boolean(s,"isCompleted",false)).count() as f64),
                "status"|"stage"|"column"|"状态"|"阶段"=>self.value_in(item,"status",database,config,visiting),
                "completed"|"done"|"iscompleted"|"已完成"|"完成"=>self.value_in(item,"isCompleted",database,config,visiting),
                "flagged"|"isflagged"|"星标"|"旗标"=>self.value_in(item,"isFlagged",database,config,visiting),
                "duedate"|"due date"|"due"|"截止日期"|"日期"=>self.value_in(item,"dueDate",database,config,visiting),
                "created"|"createdat"|"created time"|"创建时间"=>self.value_in(item,"createdAt",database,config,visiting),
                "updated"|"updatedat"|"edited time"|"更新时间"=>self.value_in(item,"updatedAt",database,config,visiting),
                "tags"|"标签"=>ResultValue::List(array(item,"tags").iter().map(ResultValue::from_json).collect()),
                _=>ResultValue::Null
            }
        })
    }

    fn summary(&self,items:&[Value],field:&str,function:&str)->Value{
        let values=items.iter().map(|item|self.value(item,field,&mut HashSet::new())).collect::<Vec<_>>();
        aggregate::summarize(field,function,&values)
    }

    fn timeline_span(&self,item:&Value)->Option<Value>{
        let id=string(item,"id")?;
        if let Some(span)=self.config["timelineSpansByKey"].get(id){return Some(span.clone());}
        let get_date=|key:&str|->Option<f64>{
            let property=string(&self.config,key)?;
            property_value(&item["propertyValues"][property],None).date()
        };
        let start=get_date("timelineStartPropertyId").or_else(||item["dueDate"].as_f64())?;
        let end=get_date("timelineEndPropertyId").or_else(||item["dueDate"].as_f64()).unwrap_or(start).max(start);
        Some(json!({"startDate":start,"endDate":end}))
    }
}

fn nonempty(text:&str)->ResultValue{if text.is_empty(){ResultValue::Null}else{ResultValue::Text(text.into())}}

fn priority_name(item:&Value)->&'static str{
    match number(item,"priority",0.0) as i64{1=>"Low",2=>"Medium",3=>"High",_=>"None"}
}

fn property_value(raw:&Value,schema:Option<&Value>)->ResultValue{
    if raw.is_null(){return ResultValue::Null;}
    let payload=property_payload(raw);
    let kind=raw.as_object().and_then(|o|o.keys().find(|key|["text","number","select","multiSelect","date","checkbox","url"].contains(&key.as_str())).map(String::as_str))
        .or_else(||schema.and_then(|s|string(s,"type"))).unwrap_or("");
    let option_label=|id:&str|->String{
        schema.and_then(|schema|schema.get("options")).and_then(Value::as_array)
            .and_then(|options|options.iter().find(|option|string(option,"id")==Some(id)))
            .and_then(|option|string(option,"label")).unwrap_or(id).into()
    };
    match kind{
        "date"=>payload.as_f64().or_else(||payload.as_str().and_then(formula::parse_date)).map(ResultValue::Date).unwrap_or(ResultValue::Null),
        "select"=>payload.as_str().map(|id|ResultValue::Text(option_label(id))).unwrap_or(ResultValue::Null),
        "multiSelect"=>ResultValue::List(payload.as_array().into_iter().flatten().filter_map(Value::as_str).map(|id|ResultValue::Text(option_label(id))).collect()),
        "text"|"url"=>nonempty(payload.as_str().unwrap_or("")),
        "checkbox"=>ResultValue::Boolean(payload.as_bool().unwrap_or(false)),
        "number"=>payload.as_f64().map(ResultValue::Number).unwrap_or(ResultValue::Null),
        _=>ResultValue::from_json(&payload)
    }
}
