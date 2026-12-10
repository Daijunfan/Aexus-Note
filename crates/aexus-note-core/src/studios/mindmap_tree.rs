use std::collections::{HashMap,HashSet};
use serde_json::{json,Value};
use crate::{util,Error,Result};

fn node(id:&str,title:&str)->Value{
    let now=util::now();
    json!({"id":id,"parentId":null,"title":title,"noteText":"","labels":[],"isCollapsed":false,
        "sortOrder":0,"preferredSide":"auto","createdAt":now,"updatedAt":now})
}

pub(super) fn normalize(value:&mut Value)->Result<()>{
    let title=value["title"].as_str().filter(|s|!s.is_empty()).unwrap_or("Central Topic").to_owned();
    let mut root=value["rootNodeId"].as_str().map(str::to_owned).unwrap_or_else(util::new_id);
    let nodes=value["nodes"].as_array_mut().ok_or_else(||Error::Message("Mind-map nodes must be an array".into()))?;
    if nodes.is_empty(){nodes.push(node(&root,&title));}
    let mut seen=HashSet::new();
    for item in nodes.iter(){
        if !item.is_object(){return Err(Error::Message("Mind-map node must be an object".into()));}
        util::required_str(item,"id")?;
    }
    nodes.retain(|item|seen.insert(item["id"].as_str().unwrap_or("").to_owned()));
    if !seen.contains(&root){
        root=nodes.iter().find(|item|item["parentId"].is_null()).unwrap_or(&nodes[0])["id"]
            .as_str().unwrap_or("").to_owned();
    }
    for item in nodes.iter_mut(){
        let id=item["id"].as_str().unwrap_or("").to_owned();
        if id==root{
            item["parentId"]=Value::Null;item["floatingPosition"]=Value::Null;item["isCollapsed"]=json!(false);
        }else if let Some(parent)=item["parentId"].as_str(){
            if parent==id||!seen.contains(parent){item["parentId"]=json!(root);}
        }else if item["floatingPosition"].is_null(){item["parentId"]=json!(root);}
    }
    let mut children:HashMap<String,Vec<usize>>=HashMap::new();
    let mut pending=Vec::new();
    for(index,item)in nodes.iter().enumerate(){
        if let Some(parent)=item["parentId"].as_str(){children.entry(parent.to_owned()).or_default().push(index);}
        else{pending.push(index);}
    }
    let mut anchored=HashSet::new();
    while let Some(index)=pending.pop(){
        if anchored.insert(index){
            if let Some(indices)=children.get(nodes[index]["id"].as_str().unwrap_or("")){pending.extend(indices);}
        }
    }
    for index in 0..nodes.len(){
        if anchored.contains(&index){continue;}
        nodes[index]["parentId"]=json!(root);
        pending.push(index);
        while let Some(current)=pending.pop(){
            if anchored.insert(current){
                if let Some(indices)=children.get(nodes[current]["id"].as_str().unwrap_or("")){pending.extend(indices);}
            }
        }
    }
    let mut siblings:HashMap<Option<String>,Vec<usize>>=HashMap::new();
    for(index,item)in nodes.iter().enumerate(){
        if item["id"].as_str()!=Some(root.as_str()){
            siblings.entry(item["parentId"].as_str().map(str::to_owned)).or_default().push(index);
        }
    }
    for bucket in siblings.values_mut(){
        bucket.sort_by(|a,b|{
            nodes[*a]["sortOrder"].as_i64().unwrap_or(0).cmp(&nodes[*b]["sortOrder"].as_i64().unwrap_or(0))
                .then_with(||nodes[*a]["createdAt"].as_f64().unwrap_or(0.0)
                    .total_cmp(&nodes[*b]["createdAt"].as_f64().unwrap_or(0.0)))
        });
        for(order,index)in bucket.iter().enumerate(){nodes[*index]["sortOrder"]=json!(order);}
    }
    let count=nodes.len();
    value["rootNodeId"]=json!(root);
    value["nodeCount"]=json!(count);
    Ok(())
}

pub(super) fn duplicate(value:&mut Value){
    let mut mapping=HashMap::new();
    for item in value["nodes"].as_array().into_iter().flatten(){
        if let Some(id)=item["id"].as_str(){mapping.insert(id.to_owned(),util::new_id());}
    }
    for item in value["nodes"].as_array_mut().into_iter().flatten(){
        for key in ["id","parentId"]{
            if let Some(replacement)=item[key].as_str().and_then(|id|mapping.get(id)){item[key]=json!(replacement);}
        }
    }
    if let Some(root)=value["rootNodeId"].as_str().and_then(|id|mapping.get(id)){value["rootNodeId"]=json!(root);}
    for field in ["boundaries","summaries","relationships"]{
        for annotation in value["annotations"][field].as_array_mut().into_iter().flatten(){
            annotation["id"]=json!(util::new_id());
            for key in ["rootNodeId","parentNodeId","sourceNodeId","targetNodeId"]{
                if let Some(replacement)=annotation[key].as_str().and_then(|id|mapping.get(id)){annotation[key]=json!(replacement);}
            }
            for key in ["nodeIds","targetNodeIds"]{
                for id in annotation[key].as_array_mut().into_iter().flatten(){
                    if let Some(replacement)=id.as_str().and_then(|id|mapping.get(id)){*id=json!(replacement);}
                }
            }
        }
    }
}
