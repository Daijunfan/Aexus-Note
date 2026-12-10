use super::super::{action, find_by_id, id, payload};
use crate::args::{validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::{output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(command: &str, tokens: &[String], session: &mut Session) -> Result<Output> {
    let (verb, rest) = action(tokens)?;
    if command == "tag" { return tags(verb, rest, session); }
    match verb {
        "list" => {
            Options::parse(rest,&[],&[],&[])?.expect_count(0,0)?;
            let result=session.request("folder.list",json!({}))?;
            let folders=Value::Array(result.as_array().ok_or_else(||CliError::runtime("Expected folders."))?.iter().cloned().map(crate::output::folder).collect());
            let items=folders.as_array().ok_or_else(||CliError::runtime("Expected folders."))?;
            let text=if items.is_empty(){"No folders.".to_owned()}else{items.iter().map(|folder|format!("{}\t{}\tparent:{}",folder["id"].as_str().unwrap_or(""),folder["name"].as_str().unwrap_or(""),folder["parentId"].as_str().unwrap_or("root"))).collect::<Vec<_>>().join("\n")};
            Ok(Output::raw(folders,text))
        }
        "create" => {
            let options = Options::parse(rest,&["parent","icon","color"],&[],&[])?;
            let mut data = payload(&options,&[("icon","icon"),("color","colorHex")]);
            if let Some(parent)=options.value("parent"){data["parentId"]=json!(validate_uuid(parent,"parent folder")?);}
            let name = options.required(0,"folder name")?.trim();
            if name.is_empty() { return Err(CliError::usage("Folder name cannot be empty.")); }
            data["name"] = json!(name);
            session.request("folder.create",data).map(|folder|Output::named(crate::output::folder(folder),"name"))
        }
        "rename" => {
            let options = Options::parse(rest,&[],&[],&["yes","y","force"])?;
            let name = options.required(1,"new folder name")?.trim();
            if name.is_empty() { return Err(CliError::usage("Folder name cannot be empty.")); }
            session.request("folder.update",json!({"id":id(&options,"folder")?,"name":name})).map(|folder|Output::named(crate::output::folder(folder),"name"))
        }
        "move" => {
            let options = Options::parse(rest,&["parent"],&[],&[])?;
            let parent = options.value("parent").or_else(|| options.positionals.get(1).map(String::as_str));
            let parent = match parent {
                Some(raw) if !matches!(raw.to_lowercase().as_str(),"root"|"none") => json!(validate_uuid(raw,"folder")?),
                _ => Value::Null,
            };
            let folder_id=id(&options,"folder")?;
            let folder=session.request("folder.move",json!({"id":folder_id,"parentId":parent}))?;
            let text=format!("Moved folder {folder_id} -> {}",parent.as_str().unwrap_or("root"));
            Ok(Output::raw(crate::output::folder(folder),text))
        }
        "sort" => {
            let options = Options::parse(rest,&[],&[],&[])?;
            options.expect_count(1,2)?;
            let folder_id = id(&options,"folder")?;
            let folder=if let Some(sort) = options.positionals.get(1) {
                let sort = match sort.to_lowercase().as_str() {
                    "manual" => json!("manual"), "dateedited" => json!("dateEdited"), "datecreated" => json!("dateCreated"),
                    "title" => json!("title"), "inherit" => Value::Null,
                    _ => return Err(CliError::usage("Choose manual, dateEdited, dateCreated, title, or inherit.")),
                };
                session.request("folder.update",json!({"id":folder_id,"sortPreference":sort}))?
            } else {
                find_by_id(&session.request("folder.list",json!({}))?,&folder_id,"Folder")?
            };
            let text=format!("{}\t{}",folder["name"].as_str().unwrap_or(""),folder["sortPreference"].as_str().unwrap_or("inherit"));
            Ok(Output::raw(crate::output::folder(folder),text))
        }
        "delete" => {
            let options = Options::parse(rest,&[],&[],&["yes","y","force"])?;
            let folder_id=id(&options,"folder")?;
            session.request("folder.delete",json!({"id":folder_id}))?;
            Ok(Output::raw(json!({"deletedId":folder_id}),format!("Deleted folder {folder_id}")))
        }
        _ => Err(CliError::usage(format!("Unknown folder action '{verb}'."))),
    }
}

fn tags(verb: &str, rest: &[String], session: &mut Session) -> Result<Output> {
    match verb {
        "list" => {
            let options = Options::parse(rest,&["query"],&[],&[])?;
            let mut tags = session.request("tag.list",json!({}))?;
            if let Some(items) = tags.as_array_mut() {
                if let Some(query) = options.value("query") {
                    let query = query.trim().trim_matches('#').to_lowercase();
                    items.retain(|tag| tag["name"].as_str().or_else(||tag["tag"].as_str()).is_some_and(|name| name.to_lowercase().contains(&query)));
                }
                for tag in items {
                    if tag.get("tag").is_none() {
                        if let Some(name) = tag.get("name").cloned() {
                            tag["tag"] = name;
                            if let Some(object) = tag.as_object_mut() { object.remove("name"); }
                        }
                    }
                }
            }
            let items=tags.as_array().ok_or_else(||CliError::runtime("Expected tags."))?;
            let text=if items.is_empty(){"No tags.".to_owned()}else{items.iter().map(|tag|format!("#{}\t({})",tag["tag"].as_str().unwrap_or(""),tag["count"].as_u64().unwrap_or(0))).collect::<Vec<_>>().join("\n")};
            Ok(Output::raw(tags,text))
        }
        "notes" => {
            let options = Options::parse(rest,&[],&[],&[])?;
            options.required(0,"tag")?;
            let mut notes = session.request("note.list",json!({}))?;
            if let Some(items) = notes.as_array_mut() {
                items.retain(|note| options.positionals.iter().all(|filter| note["tags"].as_array()
                    .is_some_and(|tags| tags.iter().any(|tag| tag.as_str().is_some_and(|tag| {
                        let filter = filter.trim().trim_matches('#').to_lowercase();
                        let tag = tag.to_lowercase();
                        tag == filter || tag.starts_with(&(filter + "/"))
                    })))));
            }
            super::note_rows(notes,session)
        }
        "rename" => {
            let options = Options::parse(rest,&[],&[],&["yes","y","force"])?;
            let result=session.request("tag.rename",json!({"oldName":options.required(0,"old tag")?,"newName":options.required(1,"new tag")?}))?;
            let count=result["updatedNotes"].as_u64().or_else(||result["updated"].as_u64()).unwrap_or(0);
            Ok(Output::raw(json!({"updatedNotes":count}),format!("Renamed tag in {count} note(s).")))
        }
        "delete" => {
            let options = Options::parse(rest,&[],&[],&["yes","y","force"])?;
            let result=session.request("tag.delete",json!({"name":options.required(0,"tag")?}))?;
            let count=result["updatedNotes"].as_u64().or_else(||result["updated"].as_u64()).unwrap_or(0);
            Ok(Output::raw(json!({"updatedNotes":count}),format!("Removed tag from {count} note(s).")))
        }
        _ => Err(CliError::usage(format!("Unknown tag action '{verb}'."))),
    }
}
