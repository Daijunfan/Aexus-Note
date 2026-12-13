use super::{property_value,Context};
use crate::formula;
use crate::workspace::{array,boolean,number,property_payload,string};
use chrono::Days;
use serde_json::{json,Value};
use std::collections::BTreeMap;

pub(super) fn group(context:&Context,items:&[Value],compact:bool)->Vec<Value>{
    let spec=&context.config["groupBy"];
    let field=string(spec,"field").unwrap_or("none");
    let ascending=boolean(spec,"ascending",true);
    let hide_empty=boolean(spec,"hideEmptyGroups",false);
    match field{
        "none"|""=>vec![{
            let mut value=json!({"id":"all","key":"all","title":"All Items","colorHex":context.database["colorHex"],"isCollapsed":false});
            if compact {
                value["itemIds"]=json!(items.iter().filter_map(|item|string(item,"id")).collect::<Vec<_>>());
            } else {
                value["items"]=json!(items);
            }
            value
        }],
        "status"=>{
            let mut columns=crate::workspace::store::sorted_columns(&context.database);
            if !ascending{columns.reverse();}
            columns.iter().filter_map(|column|{
                let entries=items.iter().filter(|item|item["columnId"]==column["id"]).collect::<Vec<_>>();
                if hide_empty&&entries.is_empty(){return None;}
                let mut value=make(context,&format!("status:{}",string(column,"id").unwrap_or("")),string(column,"name").unwrap_or(""),
                    string(column,"colorHex").unwrap_or("#8E8E93"),if boolean(column,"isCompletedStage",false){"checkmark.circle.fill"}else{"circle.dotted"},&entries,compact);
                value["stageColumnId"]=column["id"].clone();Some(value)
            }).collect()
        }
        "priority"=>{
            let levels=if ascending{vec![3,2,1,0]}else{vec![0,1,2,3]};
            levels.into_iter().filter_map(|priority|{
                let entries=items.iter().filter(|item|number(item,"priority",0.0) as i64==priority).collect::<Vec<_>>();
                if hide_empty&&entries.is_empty(){return None;}
                let (title,color,icon)=match priority{
                    3=>("High Priority","#FF3B30","exclamationmark.3"),2=>("Medium Priority","#FF9500","exclamationmark.2"),
                    1=>("Low Priority","#007AFF","exclamationmark"),_=>("No Priority","#8E8E93","minus")
                };
                let mut value=make(context,&format!("priority:{priority}"),title,color,icon,&entries,compact);
                value["groupPriority"]=json!(priority);Some(value)
            }).collect()
        }
        "isCompleted"=>{
            let states=if ascending{[false,true]}else{[true,false]};
            states.into_iter().filter_map(|completed|{
                let entries=items.iter().filter(|item|boolean(item,"isCompleted",false)==completed).collect::<Vec<_>>();
                if hide_empty&&entries.is_empty(){return None;}
                Some(make(context,if completed{"comp:done"}else{"comp:open"},if completed{"Completed"}else{"In Progress"},
                    if completed{"#34C759"}else{"#007AFF"},if completed{"checkmark.circle.fill"}else{"circle"},&entries,compact))
            }).collect()
        }
        "tags"=>{
            let mut buckets:BTreeMap<String,Vec<&Value>>=BTreeMap::new();let mut empty=Vec::new();
            for item in items{
                let tags=array(item,"tags");
                if tags.is_empty(){empty.push(item);}
                for tag in tags.iter().filter_map(Value::as_str){buckets.entry(tag.into()).or_default().push(item);}
            }
            let mut groups=buckets.into_iter().map(|(tag,entries)|make(context,&format!("tag:{tag}"),&format!("#{tag}"),"#5856D6","tag.fill",&entries,compact)).collect::<Vec<_>>();
            if !ascending{groups.reverse();}
            if !empty.is_empty(){groups.push(make(context,"tag:_none","No Tags","#8E8E93","tag.slash",&empty,compact));}
            groups
        }
        "dueDate"=>by_date(context,items,"relative",compact),
        key if key.starts_with("dueDate:")=>by_date(context,items,key.trim_start_matches("dueDate:"),compact),
        key=>{
            let id=key.strip_prefix("prop:").unwrap_or(key);
            let Some(schema)=array(&context.database,"properties").into_iter().find(|schema|string(schema,"id")==Some(id))else{
                let entries:Vec<&Value>=items.iter().collect();
                return vec![make(context,"all","All Items","#8E8E93","square.grid.2x2",&entries,compact)];
            };
            by_property(context,items,&schema,compact)
        }
    }
}

fn make(context:&Context,key:&str,title:&str,color:&str,icon:&str,items:&[&Value],compact:bool)->Value{
    let collapsed=array(&context.config["groupBy"],"collapsedGroupKeys").iter().any(|value|value.as_str()==Some(key));
    let mut value=json!({"id":key,"key":key,"title":title,"colorHex":color,"iconName":icon,"isCollapsed":collapsed,
        "stageColumnId":null,"groupPriority":null,"defaultPropertyAssignment":null});
    if compact {
        value["itemIds"]=json!(items.iter().filter_map(|item|string(item,"id")).collect::<Vec<_>>());
    } else {
        value["items"]=json!(items);
    }
    value
}

fn by_date(context:&Context,items:&[Value],granularity:&str,compact:bool)->Vec<Value>{
    let spec=&context.config["groupBy"];let ascending=boolean(spec,"ascending",true);let hide=boolean(spec,"hideEmptyGroups",false);
    let Some(today)=formula::local_datetime(context.now).map(|d|d.date_naive())else{return Vec::new();};
    if granularity=="relative"{
        let tomorrow=today.checked_add_days(Days::new(1)).unwrap_or(today);
        let end=today.checked_add_days(Days::new(8)).unwrap_or(today);
        let mut buckets:Vec<Vec<&Value>>=vec![Vec::new();7];
        for item in items{
            let date=item["dueDate"].as_f64().and_then(formula::local_datetime).map(|d|d.date_naive());
            let index=if let Some(day)=date{
                if day<today{
                    if boolean(item,"isCompleted",false){5}else{0}
                }else if day==today{1}else if day==tomorrow{2}else if day<end{3}else{4}
            }else{6};
            buckets[index].push(item);
        }
        let definitions=[
            ("date:overdue","Overdue","#FF3B30",false),("date:today","Today","#E5A900",false),
            ("date:tomorrow","Tomorrow","#FF9500",false),("date:next7","Next 7 Days","#007AFF",false),
            ("date:later","Later","#34C759",false),("date:earlier","Earlier","#8E8E93",true),
            ("date:none","No Date","#8E8E93",false)
        ];
        let mut groups=definitions.into_iter().zip(buckets).filter_map(|((key,title,color,only_non_empty),entries)|{
            if (hide||only_non_empty)&&entries.is_empty(){None}else{Some(make(context,key,title,color,"calendar",&entries,compact))}
        }).collect::<Vec<_>>();
        if !ascending{groups.reverse();}return groups;
    }
    let pattern=match granularity{"week"=>"%G-W%V","month"=>"%Y-%m","year"=>"%Y",_=>"%Y-%m-%d"};
    let mut buckets:BTreeMap<String,Vec<&Value>>=BTreeMap::new();let mut empty=Vec::new();
    for item in items{
        if let Some(date)=item["dueDate"].as_f64().and_then(formula::local_datetime){
            buckets.entry(date.format(pattern).to_string()).or_default().push(item);
        }else{empty.push(item);}
    }
    let mut groups=buckets.into_iter().map(|(key,entries)|make(context,&format!("date:{key}"),&key,"#007AFF","calendar",&entries,compact)).collect::<Vec<_>>();
    if !ascending{groups.reverse();}
    if !empty.is_empty(){groups.push(make(context,"date:none","No Date","#8E8E93","calendar.badge.exclamationmark",&empty,compact));}
    groups
}

fn by_property(context:&Context,items:&[Value],schema:&Value,compact:bool)->Vec<Value>{
    let id=string(schema,"id").unwrap_or("");let kind=string(schema,"type").unwrap_or("text");
    let name=string(schema,"name").unwrap_or("Property");
    let spec=&context.config["groupBy"];let ascending=boolean(spec,"ascending",true);let hide=boolean(spec,"hideEmptyGroups",false);
    if kind=="select"||kind=="multiSelect"{
        let mut options=array(schema,"options");
        let valid_option_ids: std::collections::HashSet<&str> = options.iter()
            .filter_map(|opt| string(opt, "id"))
            .collect();
        let mut buckets:BTreeMap<String,Vec<&Value>>=BTreeMap::new();let mut empty=Vec::new();
        for item in items{
            let raw=property_payload(&item["propertyValues"][id]);
            let mut ids=if kind=="select"{raw.as_str().map(|id|vec![id.to_owned()]).unwrap_or_default()}
                else{raw.as_array().into_iter().flatten().filter_map(Value::as_str).map(str::to_owned).collect::<Vec<_>>()};
            ids.retain(|opt_id| valid_option_ids.contains(opt_id.as_str()));
            if ids.is_empty(){empty.push(item);}
            for id in ids{buckets.entry(id).or_default().push(item);}
        }
        if !ascending{options.reverse();}
        let mut groups=Vec::new();
        for option in options{
            let option_id=string(&option,"id").unwrap_or("");
            let entries=buckets.remove(option_id).unwrap_or_default();
            if hide&&entries.is_empty(){continue;}
            let mut value=make(context,&format!("prop:{id}:{option_id}"),string(&option,"label").unwrap_or(""),
                string(&option,"colorHex").unwrap_or("#8E8E93"),if kind=="select"{"chevron.down.circle"}else{"tag"},&entries,compact);
            let property=if kind=="select"{json!({"select":{"_0":option_id}})}else{json!({"multiSelect":{"_0":[option_id]}})};
            value["defaultPropertyAssignment"]=json!({"propertyId":id,"value":property});groups.push(value);
        }
        if !empty.is_empty()||!hide{groups.push(make(context,&format!("prop:{id}:_empty"),&format!("No {name}"),"#8E8E93","tag",&empty,compact));}
        return groups;
    }
    if kind=="checkbox"{
        let mut groups=Vec::new();
        for checked in if ascending{[true,false]}else{[false,true]}{
            let entries=items.iter().filter(|item|property_payload(&item["propertyValues"][id]).as_bool().unwrap_or(false)==checked).collect::<Vec<_>>();
            if hide&&entries.is_empty(){continue;}
            let mut value=make(context,&format!("prop:{id}:{checked}"),&format!("{name}: {}",if checked{"Yes"}else{"No"}),
                if checked{"#34C759"}else{"#8E8E93"},if checked{"checkmark.square.fill"}else{"square"},&entries,compact);
            value["defaultPropertyAssignment"]=json!({"propertyId":id,"value":{"checkbox":{"_0":checked}}});groups.push(value);
        }
        return groups;
    }
    let mut buckets:BTreeMap<String,Vec<&Value>>=BTreeMap::new();let mut empty=Vec::new();
    for item in items{
        let text=property_value(&item["propertyValues"][id],Some(schema)).text().trim().to_owned();
        if text.is_empty(){empty.push(item);}else{buckets.entry(text).or_default().push(item);}
    }
    let mut groups=buckets.into_iter().map(|(text,entries)|make(context,&format!("prop:{id}:{text}"),&text,"#007AFF","text.alignleft",&entries,compact)).collect::<Vec<_>>();
    if !ascending{groups.reverse();}
    if !empty.is_empty(){groups.push(make(context,&format!("prop:{id}:_empty"),"Empty","#8E8E93","text.alignleft",&empty,compact));}
    groups
}
