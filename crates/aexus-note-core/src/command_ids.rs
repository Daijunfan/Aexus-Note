//! Normalize typed UUID command arguments without touching opaque content IDs.
use serde_json::Value;
use crate::{Error,Result};

fn uuid(value:&mut Value){
    if let Some(parsed)=value.as_str().and_then(|text|uuid::Uuid::parse_str(text).ok()){
        *value=Value::String(parsed.hyphenated().to_string().to_uppercase());
    }
}

fn fields(value:&mut Value,canvas:bool)->Result<()>{
    for key in ["id","noteId","folderId","parentFolderId","parentNoteId","parentPageId","databaseId","itemId",
        "sourceId","targetId","mapId","diagramId","mindmapId","canvasId","topicId","versionId","attachmentId",
        "targetNoteId","targetPageId","viewId","templateId","columnId","propertyId","categoryId",
        "blockId","subtaskId","tabId","padFolderId","parentDiagramId","parentMapId","detachedId","mapNoteId"]{
        if let Some(value)=value.get_mut(key){uuid(value);}
    }
    if !canvas{if let Some(value)=value.get_mut("pageId"){uuid(value);}}
    for key in ["ids","orderedIds","orderedItemIds","noteIds","folderIds"]{
        if let Some(values)=value.get_mut(key).and_then(Value::as_array_mut){for value in values{uuid(value);}}
    }
    if let Some(tokens)=value.get_mut("expectedUpdatedAts").and_then(Value::as_object_mut){
        let original=std::mem::take(tokens);
        for(key,token)in original{
            let key=uuid::Uuid::parse_str(&key).map(|id|id.hyphenated().to_string().to_uppercase()).unwrap_or(key);
            if tokens.insert(key,token).is_some(){return Err(Error::Message("Duplicate UUID in expectedUpdatedAts".into()));}
        }
    }
    Ok(())
}

pub(crate) fn normalize(operation:&str,payload:&mut Value)->Result<()>{
    if operation.starts_with("settings.")||operation.starts_with("security."){return Ok(());}
    let canvas=operation.starts_with("canvas.");
    fields(payload,canvas)?;
    if operation.starts_with("note.history.") {
        for key in ["fromVersionId","otherVersionId","toVersionId","from","to"] {
            if let Some(value)=payload.get_mut(key){uuid(value);}
        }
    }
    if operation == "tree.list" {
        if let Some(id) = payload.get_mut("directParent").and_then(|parent| parent.get_mut("id")) {
            uuid(id);
        }
    }
    for key in ["note","page","database","item","parent"]{
        if let Some(value)=payload.get_mut(key).filter(|value|value.is_object()){fields(value,canvas)?;}
    }
    if operation.starts_with("mindmap."){
        if let Some(value)=payload.get_mut("document").filter(|value|value.is_object()){fields(value,false)?;}
    }
    if operation.starts_with("topology."){
        if let Some(value)=payload.get_mut("map").filter(|value|value.is_object()){fields(value,false)?;}
    }
    Ok(())
}
