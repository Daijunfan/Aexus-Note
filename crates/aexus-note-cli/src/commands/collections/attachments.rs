mod ocr;
mod scope;

use super::super::{action, id, payload};
use crate::args::{validate_uuid, Options};
use crate::error::{CliError, Result};
use crate::{input, output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(tokens: &[String], session: &mut Session) -> Result<Output> {
    let (verb, rest) = action(tokens)?;
    let options = Options::parse(
        rest, &["kind", "note", "query", "out", "transcript"], &[],
        &["missing", "native-audio", "anchor"],
    )?;
    match verb {
        "list" => return scope::list(session, &options),
        "reindex" => return ocr::reindex(session, &options),
        "add" | "import" => {
            let note_id = validate_uuid(options.required(0, "note ID")?, "note")?;
            let path = input::resolve_path(options.required(1, "attachment path")?);
            ocr::require_active_note(session, &note_id)?;
            let mut data = payload(&options, &[("transcript", "transcript")]);
            if let Some(value) = options.value("kind") {
                data["kind"] = json!(scope::kind(value)?);
            }
            data["noteId"] = json!(note_id);
            data["path"] = json!(path);
            data["nativeAudio"] = json!(options.has("native-audio"));
            data["appendToDocument"] = json!(true);
            let imported = session.request("attachment.import", data)?;
            let record = ocr::after_import(session, imported)?;
            return Ok(Output::named(public_attachment(record), "filename"));
        }
        "preview" | "get" | "source" | "delete" => {}
        _ => return Err(CliError::usage(format!("Unknown attachment action '{verb}'."))),
    }

    let requested = id(&options, "attachment")?;
    let attachment_id = scope::visible_id(session, &requested)?;
    match verb {
        "source" => {
            let mut result = session.request("attachment.source", json!({
                "id":attachment_id, "anchor":options.has("anchor")
            }))?;
            if !options.has("anchor") {
                return Ok(Output::named(crate::output::note(result), "title"));
            }
            let note_id = result["noteId"].as_str()
                .ok_or_else(|| CliError::runtime("Attachment source anchor has no noteId."))?;
            let text = format!("{note_id}\t{}", result["segmentId"].as_str().unwrap_or("No editor segment"));
            if result["segmentId"].is_null() {
                if let Some(object) = result.as_object_mut() {
                    object.remove("segmentId");
                }
            }
            Ok(Output::raw(result, text))
        }
        "delete" => {
            let record = session.request("attachment.delete", json!({"id":attachment_id}))?;
            let text = format!("Deleted {}.", record["filename"].as_str().unwrap_or(""));
            Ok(Output::raw(public_attachment(record), text))
        }
        _ => {
            let record = session.request("attachment.get", json!({"id":attachment_id}))?;
            if verb == "get" && options.value("out").is_none() {
                return Ok(Output::data(public_attachment(record)));
            }
            let source = record["path"].as_str()
                .ok_or_else(|| CliError::runtime("Attachment has no resolved path."))?;
            if !std::path::Path::new(source).is_file() {
                return Err(CliError::not_found(format!(
                    "File is missing for {}.", record["filename"].as_str().unwrap_or("")
                )));
            }
            let path = if let Some(path) = options.value("out") {
                let exported = session.request("attachment.export", json!({
                    "id":attachment_id, "path":input::resolve_path(path)
                }))?;
                exported["path"].as_str()
                    .ok_or_else(|| CliError::runtime("Attachment export returned no path."))?.to_owned()
            } else {
                source.to_owned()
            };
            Ok(Output::raw(json!({"path":path,"filename":record["filename"]}), path))
        }
    }
}

pub(super) fn public_attachment(record:Value)->Value{
    let mut object=serde_json::Map::new();
    for key in ["id","noteId","kind","filename","mimeType","utTypeIdentifier","byteSize","relativePath","ocrText","createdAt"]{
        if let Some(value)=record.get(key){
            if value.is_null()&&matches!(key,"utTypeIdentifier"|"ocrText"){continue;}
            object.insert(key.to_owned(),value.clone());
        }
    }
    Value::Object(object)
}
