use crate::error::{CliError,Result};
use crate::{input,output::Output,session::Session};
use serde_json::{json,Value};
use unicode_segmentation::UnicodeSegmentation;

pub(super) fn status(value:Value)->Output{
    let mut counts=json!({});
    for key in ["notes","deletedNotes","folders","tags","attachments","noteLinks","blockPages",
        "workspaceDatabases","workspaceItems","mindMaps","drawioDiagrams","crossLinks"]{
        counts[key]=value["counts"][key].clone();
    }
    let mut data=project(&value,&["databasePath","attachmentsPath","schemaVersion","journalMode","dataVersion"]);
    data["counts"]=counts;
    let mut lines=vec![
        format!("Database:    {}",data["databasePath"].as_str().unwrap_or("")),
        format!("Attachments: {}",data["attachmentsPath"].as_str().unwrap_or("")),
        format!("Schema:      v{} (journal={}, data_version={})",data["schemaVersion"],data["journalMode"].as_str().unwrap_or(""),data["dataVersion"]),
        "Counts:".to_owned(),
    ];
    append_counts(&mut lines,&data["counts"]);
    Output::raw(data,lines.join("\n"))
}

pub(super) fn doctor(value:Value)->Output{
    let data=project(&value,&["healthy","integrityCheck","schemaVersion","journalMode","missingAttachments","brokenCrossLinks","prunedCrossLinks"]);
    let mut lines=vec![
        format!("Healthy:            {}",if data["healthy"].as_bool()==Some(true){"YES"}else{"NO"}),
        format!("integrity_check:    {}",data["integrityCheck"].as_str().unwrap_or("")),
        format!("schema_version:     v{}",data["schemaVersion"]),
        format!("journal_mode:       {}",data["journalMode"].as_str().unwrap_or("")),
        format!("missingAttachments: {}",data["missingAttachments"].as_array().map_or(0,Vec::len)),
        format!("brokenCrossLinks:   {}",data["brokenCrossLinks"].as_array().map_or(0,Vec::len)),
    ];
    if let Some(count)=data["prunedCrossLinks"].as_u64().filter(|count|*count>0){lines.push(format!("prunedCrossLinks:   {count}"));}
    Output::raw(data,lines.join("\n"))
}

pub(super) fn backup(data:Value)->Output{
    let mut lines=vec![format!("Bundle: {}",data["bundlePath"].as_str().unwrap_or("")),
        format!("Manifest Schema: v{}",data["schemaVersion"]),
        format!("Exported At: {}",crate::output::swift_date(&data["exportedAt"]))];
    append_counts(&mut lines,&data["counts"]);
    Output::raw(data,lines.join("\n"))
}

pub(super) fn search(response:Value,query:&str,scope:&str,limit:usize,session:&mut Session)->Result<Output>{
    let raw=response.get("results").unwrap_or(&response).as_array().ok_or_else(||CliError::runtime("Expected search results."))?;
    let mut hits=Vec::new();
    for result in raw{
        let kind=result["kind"].as_str().or_else(||result["scope"].as_str()).unwrap_or("");
        let hit_scope=match kind{
            "note"|"notes"=>"note","attachment"=>"attachment","page"|"blockPage"=>"blockPage",
            "blockPageBlock"=>"blockPageBlock","item"|"workspaceItem"=>"workspaceItem",
            "mindmap"|"mindMap"=>"mindmap",
            "canvas" if result["canvasKind"]=="mindmap"||result["entityKind"]=="mindMap"=>"mindmap",
            "canvas"|"drawio"|"diagram"=>"drawio","topology" if scope=="topology"=>"topology",_=>continue,
        };
        let matches=match scope{
            "notes"=>hit_scope=="note","attachments"=>hit_scope=="attachment",
            "workspace"=>matches!(hit_scope,"blockPage"|"blockPageBlock"|"workspaceItem"),
            "mindmap"=>hit_scope=="mindmap","drawio"=>hit_scope=="drawio","topology"=>hit_scope=="topology",_=>true,
        };
        if !matches{continue;}
        let id=result["id"].as_str().unwrap_or("");
        let raw_title=result["title"].as_str().unwrap_or("");
        let title=if hit_scope=="note"&&raw_title.is_empty(){"Untitled"}else{raw_title};
        let mut hit=json!({"scope":hit_scope,"id":id,"title":title,"snippet":result["snippet"].as_str().or_else(||result["highlightedSnippet"].as_str()).unwrap_or("")});
        for key in ["attachmentId","noteId","paragraphId","segmentId","canvasId","pageId","cellId","topicId","location"]{
            if let Some(value)=result.get(key).filter(|value|!value.is_null()){hit[key]=value.clone();}
        }
        let entity_kind=match hit_scope{"blockPage"|"blockPageBlock"=>"blockPage","workspaceItem"=>"workspaceItem","mindmap"=>"mindMap","drawio"=>"drawioDiagram","topology"=>"topologyMap",_=>"note"};
        if hit_scope=="attachment"{
            let anchor=session.request("attachment.source",json!({"id":id,"anchor":true}))?;
            hit["attachmentId"]=json!(id);
            for key in ["noteId","segmentId"]{
                if let Some(value)=anchor.get(key).filter(|value|!value.is_null()){hit[key]=value.clone();}
                else if let Some(object)=hit.as_object_mut(){object.remove(key);}
            }
            let uri=anchor["uri"].as_str().ok_or_else(||CliError::runtime("Attachment source anchor has no URI."))?;
            hit["uri"]=json!(uri);
        }else{
            let entity_id=hit["canvasId"].as_str().or_else(||hit["pageId"].as_str()).unwrap_or(id);
            let sub=hit["paragraphId"].as_str().or_else(||hit["topicId"].as_str()).or_else(||hit["cellId"].as_str())
                .or_else(||if hit_scope=="blockPageBlock"{Some(id)}else{None});
            hit["uri"]=json!(result["uri"].as_str().map(str::to_owned).unwrap_or_else(||input::entity_uri(entity_kind,entity_id,sub,Some(raw_title))));
        }
        hits.push(hit);
    }
    hits.sort_by_key(|hit|match hit["scope"].as_str().unwrap_or(""){
        "note"=>0,"attachment"=>1,"blockPage"|"blockPageBlock"=>2,"workspaceItem"=>3,"mindmap"=>4,"drawio"=>5,_=>6
    });
    hits.truncate(limit);
    let text=if hits.is_empty(){format!("No matches for '{query}'.")}else{
        hits.iter().map(|hit|{
            let location=hit["location"].as_str().map(|location|format!("{location}\t")).unwrap_or_default();
            let snippet=hit["snippet"].as_str().unwrap_or("").graphemes(true).take(80).collect::<String>();
            format!("[{}] {}\t{}\t{location}{snippet}",hit["scope"].as_str().unwrap_or(""),hit["id"].as_str().unwrap_or(""),hit["title"].as_str().unwrap_or(""))
        }).collect::<Vec<_>>().join("\n")
    };
    Ok(Output::raw(json!(hits),text))
}

fn project(value:&Value,keys:&[&str])->Value{
    let mut data=serde_json::Map::new();
    for key in keys{if let Some(value)=value.get(*key){data.insert((*key).to_owned(),value.clone());}}
    Value::Object(data)
}

fn append_counts(lines:&mut Vec<String>,counts:&Value){
    if let Some(counts)=counts.as_object(){
        let mut keys:Vec<_>=counts.keys().collect();keys.sort();
        for key in keys{lines.push(format!("  {key}: {}",counts[key]));}
    }
}
