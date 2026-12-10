use super::{action, content_string, id, payload};
use crate::args::{GlobalArgs, Options};
use crate::error::{CliError, Result};
use crate::{input, output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(tokens: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let (verb, rest) = action(tokens)?;
    match verb {
        "list" => {
            let options = Options::parse(rest, &["folder", "tag"], &[], &["deleted", "pinned", "quick-note"])?;
            let mut data=json!({});
            if !options.has("deleted"){
                if let Some(folder)=options.value("folder"){
                    let folder_id=crate::args::validate_uuid(folder,"folder")?;
                    let folders=session.request("folder.list",json!({}))?;
                    let settings=session.request("settings.get",json!({}))?;
                    let folder=folders.as_array().into_iter().flatten().find(|folder|folder["id"].as_str().is_some_and(|id|id.eq_ignore_ascii_case(&folder_id)));
                    let sort=folder.and_then(|folder|folder["sortPreference"].as_str()).or_else(||settings["defaultSort"].as_str()).unwrap_or("dateEdited");
                    data["folderId"]=json!(folder_id);data["sort"]=json!(sort);
                    data["direction"]=json!(settings["sortDirection"].as_str().unwrap_or("descending"));
                }
            }
            data["deletedOnly"] = json!(options.has("deleted"));
            data["includeDeleted"] = json!(options.has("deleted"));
            if options.has("pinned") { data["isPinned"] = json!(true); }
            if options.has("quick-note") { data["isQuickNote"] = json!(true); }
            let mut notes = session.request("note.list", data)?;
            if let (Some(tag), Some(items)) = (options.value("tag"), notes.as_array_mut()) {
                let tag = tag.trim().trim_matches('#');
                if !tag.is_empty(){items.retain(|note| note["tags"].as_array().is_some_and(|tags| tags.iter()
                    .any(|t| t.as_str().is_some_and(|t| t.eq_ignore_ascii_case(tag)))));}
            }
            if globals.json {
                if let Some(items) = notes.as_array_mut() {
                    for item in items {
                        let note_id = item["id"].as_str().ok_or_else(|| CliError::runtime("Note summary is missing its id."))?;
                        *item = crate::output::note(session.request("note.get", json!({"id":note_id}))?);
                    }
                }
            }
            let text = list_text(&notes);
            Ok(Output::raw(notes,text))
        }
        "get" => get(rest, globals, session),
        "create" => create(rest, session),
        "update" => update(rest, session),
        "delete" => {
            let options = Options::parse(rest, &[], &[], &["purge", "permanent", "force", "yes", "y"])?;
            let permanent = options.has("purge") || options.has("permanent") || options.has("force");
            let note_id=id(&options,"note")?;
            session.request(if permanent { "note.purge" } else { "note.delete" },json!({"id":note_id}))?;
            let text=if permanent{format!("Permanently deleted note {note_id}.")}else{format!("Moved note {note_id} to Recently Deleted.")};
            Ok(Output::raw(json!({"deletedId":note_id,"permanent":permanent}),text))
        }
        "restore" => {
            let options = Options::parse(rest, &["folder"], &[], &[])?;
            let note_id = id(&options, "note")?;
            session.request("note.restore", json!({"id":note_id}))?;
            if let Some(folder)=options.value("folder"){
                session.request("note.update",json!({"id":note_id,"folderId":crate::args::validate_uuid(folder,"folder")?}))?;
            }
            let restored=session.request("note.get",json!({"id":note_id}))?;
            Ok(Output::raw(crate::output::note(restored),format!("Restored note {note_id}.")))
        }
        "purge" => {
            let options = Options::parse(rest, &["id", "older-than-days"], &[], &[])?;
            if let Some(note_id) = options.value("id").or_else(|| options.positionals.first().map(String::as_str)) {
                let note_id=crate::args::validate_uuid(note_id,"note")?;
                session.request("note.purge",json!({"id":note_id}))?;
                Ok(Output::raw(json!({"purgedId":note_id}),format!("Permanently deleted note {note_id}.")))
            } else {
                let days = options.required_value("older-than-days")?.parse::<u64>()
                    .map_err(|_| CliError::usage("--older-than-days requires a nonnegative integer."))?;
                let threshold = chrono::Utc::now().timestamp() as f64 - days as f64 * 86_400.0;
                let notes = session.request("note.list", json!({"includeDeleted":true,"deletedOnly":true}))?;
                let mut count = 0;
                for note in notes.as_array().ok_or_else(|| CliError::runtime("Expected a note list."))? {
                    if note["deletedAt"].as_f64().is_some_and(|date| date < threshold) {
                        session.request("note.purge", json!({"id":note["id"]}))?;
                        count += 1;
                    }
                }
                Ok(Output::raw(json!({"purgedCount":count}),format!("Purged {count} deleted note(s).")))
            }
        }
        "move" => {
            let options = Options::parse(rest, &["folder"], &[], &[])?;
            let folder = options.value("folder").or_else(|| options.positionals.get(1).map(String::as_str))
                .ok_or_else(|| CliError::usage("Missing --folder."))?;
            let note_id=id(&options,"note")?;
            let folder_id=crate::args::validate_uuid(folder,"folder")?;
            let moved=session.request("note.update",json!({"id":note_id,"folderId":folder_id}))?;
            Ok(Output::raw(json!({"noteId":note_id,"folderId":folder_id,"sortOrder":moved["sortOrder"]}),format!("Moved note {note_id} to folder {folder_id}")))
        }
        "pin" => {
            let options = Options::parse(rest, &[], &[], &["on", "off"])?;
            let mut data = json!({"id":id(&options,"note")?});
            if options.has("on") { data["isPinned"] = json!(true); }
            else if options.has("off") { data["isPinned"] = json!(false); }
            let note=session.request("note.pin",data)?;
            let text=format!("Note {} pinned={}",note["id"].as_str().unwrap_or(""),note["isPinned"].as_bool().unwrap_or(false));
            Ok(Output::raw(crate::output::note(note),text))
        }
        "tag" => {
            let options = Options::parse(rest, &[], &["add", "remove"], &[])?;
            if options.many("add").is_empty() && options.many("remove").is_empty() {
                return Err(CliError::usage("Provide --add <tag> or --remove <tag>."));
            }
            let note_id = id(&options,"note")?;
            let note = session.request("note.get", json!({"id":note_id}))?;
            let mut tags: Vec<String> = note["tags"].as_array().into_iter().flatten()
                .filter_map(Value::as_str).map(str::to_owned).collect();
            for tag in options.many("add") {
                let clean = tag.trim().trim_matches('#');
                if !clean.is_empty() && !tags.iter().any(|tag| tag.eq_ignore_ascii_case(clean)) { tags.push(clean.to_owned()); }
            }
            tags.retain(|tag| !options.many("remove").iter().any(|remove| tag.eq_ignore_ascii_case(remove.trim().trim_matches('#'))));
            let note=session.request("note.tags",json!({"id":note_id,"tags":tags}))?;
            let tags=note["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).collect::<Vec<_>>().join(", ");
            Ok(Output::raw(crate::output::note(note),format!("Note {note_id} tags: {tags}")))
        }
        "lock" | "unlock" | "close" | "remove-lock" => {
            let flags: &[&str] = if verb == "unlock" { &["remove"] } else { &[] };
            let options = Options::parse(rest, &["password"], &[], flags)?;
            if verb != "close" && options.value("password").is_none_or(str::is_empty) {
                return Err(CliError::usage("Missing --password <pw>."));
            }
            let note_id = id(&options, "note")?;
            let mut data = payload(&options, &[("password", "password")]);
            data["id"] = json!(note_id);
            let note = match verb {
                "lock" => session.request("note.lock", data)?,
                "close" => session.request("note.close", data)?,
                _ => {
                    let operation = if verb == "remove-lock" || options.has("remove") {
                        "note.removeLock"
                    } else {
                        "note.unlock"
                    };
                    session.request(operation, data).map_err(decryption_error)?
                }
            };
            let note_id = note["id"].as_str().unwrap_or(&note_id);
            let text = match verb {
                "lock" => format!("Locked note {note_id}"),
                "close" => format!("Closed note {note_id}"),
                _ => format!("Unlocked note {note_id} (isLocked={}):\n{}",
                    note["isLocked"].as_bool().unwrap_or(false), note["plainText"].as_str().unwrap_or("")),
            };
            let result = if verb == "close" { note } else { crate::output::note(note) };
            Ok(Output::raw(result, text))
        }
        "versions" | "history" => {
            let options = Options::parse(rest, &["snapshot"], &[], &[])?;
            let mut data = json!({"id":id(&options,"note")?});
            let operation = if let Some(reason) = options.value("snapshot") { data["reason"] = json!(reason); "note.history.snapshot" } else { "note.history" };
            let result=session.request(operation,data)?;
            let result=match result{
                Value::Array(versions)=>Value::Array(versions.into_iter().map(crate::output::note_version).collect()),
                version=>crate::output::note_version(version),
            };
            let text=if options.value("snapshot").is_some(){format!("Created snapshot {} ({})",result["id"].as_str().unwrap_or(""),result["reason"].as_str().unwrap_or(""))}
            else{
                let versions=result.as_array().ok_or_else(||CliError::runtime("Expected note versions."))?;
                if versions.is_empty(){format!("No saved versions for note {}.",id(&options,"note")?)}
                else{versions.iter().map(|version|format!("{}\t{}\t{}\t{}",version["id"].as_str().unwrap_or(""),crate::output::swift_date(&version["createdAt"]),
                    version["reason"].as_str().unwrap_or(""),version["title"].as_str().unwrap_or(""))).collect::<Vec<_>>().join("\n")}
            };
            Ok(Output::raw(result,text))
        }
        "restore-version" => {
            let options = Options::parse(rest, &[], &[], &[])?;
            let version_id=id(&options,"version")?;
            let restored=session.request("note.history.restore",json!({"versionId":version_id}))?;
            let text=format!("Restored note {} from version {version_id}.",restored["id"].as_str().unwrap_or(""));
            Ok(Output::raw(crate::output::note(restored),text))
        }
        "duplicate" => {
            let options = Options::parse(rest, &[], &[], &[])?;
            let copied=session.request("tree.duplicate",json!({"kind":"notes","id":id(&options,"note")?}))?;
            let copy_id=copied["id"].as_str().or_else(||copied["reference"]["id"].as_str()).ok_or_else(||CliError::runtime("Duplicated note has no id."))?;
            session.request("note.get",json!({"id":copy_id})).map(|note|Output::named(crate::output::note(note),"title"))
        }
        "export" => export(rest, globals, session),
        "export-all" => {
            let options = Options::parse(rest, &["out"], &[], &[])?;
            options.expect_count(0,0)?;
            let path=input::resolve_path(options.required_value("out")?);
            let result=session.request("note.exportAll",json!({"path":path}))?;
            let files:Vec<Value>=result["files"].as_array().into_iter().flatten().filter_map(|file|file.as_str().or_else(||file["path"].as_str()).map(|path|json!(path))).collect();
            let count=result["exported"].as_u64().or_else(||result["count"].as_u64()).unwrap_or(files.len() as u64);
            let directory=result["directory"].as_str().or_else(||result["path"].as_str()).map(str::to_owned).unwrap_or_else(||path.to_string_lossy().into_owned());
            let text=format!("Exported {count} note(s) to {directory}.");
            Ok(Output::raw(json!({"directory":directory,"exported":count,"files":files}),text))
        }
        "import" => {
            let options = Options::parse(rest, &["folder"], &[], &[])?;
            let folder = options.value("folder").map(|folder| crate::args::validate_uuid(folder, "folder")).transpose()?;
            let path = input::resolve_path(options.required(0, "import path")?);
            if !path.exists() {
                return Err(CliError::not_found(format!("Import path not found: {}", path.display())));
            }
            let directory = path.is_dir();
            let mut data = json!({"path":path});
            if let Some(folder) = folder {
                data[if directory { "parentFolderId" } else { "folderId" }] = json!(folder);
            }
            let result = session.request(if directory { "note.importFolder" } else { "note.import" }, data)?;
            if directory {
                let folders = result["foldersCreated"].as_u64().ok_or_else(|| CliError::runtime("Directory import returned no folder count."))?;
                let notes = result["notesImported"].as_u64().ok_or_else(|| CliError::runtime("Directory import returned no note count."))?;
                Ok(Output::raw(json!({"foldersCreated":folders,"notesImported":notes}),
                    format!("Imported {notes} note(s) across {folders} folder(s).")))
            } else {
                let text = format!("Imported note {}\t{}", result["id"].as_str().unwrap_or(""), result["title"].as_str().unwrap_or(""));
                Ok(Output::raw(crate::output::note(result), text))
            }
        }
        _ => Err(CliError::usage(format!("Unknown note action '{verb}'."))),
    }
}

// Limit Swift CryptoError compatibility to public decryption commands. Structured
// conflict and recovery errors must keep their original message, code and details.
fn decryption_error(error: CliError) -> CliError {
    if error.details.is_some() {
        return error;
    }
    match error.message.as_str() {
        "Incorrect password or corrupted encrypted note" => {
            CliError::usage("Failed to decrypt note with the provided password.")
        }
        "Encrypted note payload is corrupted" => CliError::usage("Encrypted note payload is corrupted."),
        _ => error,
    }
}

fn get(rest: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["format","password"], &[], &["meta-only"])?;
    let note_id = id(&options,"note")?;
    let mut note = session.request("note.get", json!({"id":note_id}))?;
    if note["isLocked"].as_bool() == Some(true) {
        if let Some(password) = options.value("password").filter(|password| !password.is_empty()) {
            note = session.request("note.unlock", json!({"id":note_id,"password":password}))
                .map_err(decryption_error)?;
        }
    }
    let redacted = crate::output::redacted_note(&note);
    if redacted && !options.has("meta-only") {
        let title = note["title"].as_str().filter(|title| !title.is_empty()).unwrap_or(&note_id);
        return Err(CliError::locked(format!(
            "Note '{title}' is locked. Pass --password <pw> or run 'aexus note unlock'."
        )));
    }
    let format = options.value("format").or(globals.format.as_deref()).unwrap_or("text").to_lowercase();
    match format.as_str() {
        "json" => Ok(Output::json(crate::output::note(note))),
        "md" | "markdown" if redacted => {
            // Swift exports the empty metadata document and emits one newline.
            Ok(Output::raw(crate::output::note(note), "\n"))
        }
        "md" | "markdown" => {
            let output = session.request("note.export", json!({"id":note_id,"format":"markdown"}))?;
            Ok(Output::raw(crate::output::note(note), content_string(&output)?))
        }
        "text" | "txt" => {
            let title = note["title"].as_str().unwrap_or("");
            let body = note["plainText"].as_str().unwrap_or("");
            let tags=note["tags"].as_array().into_iter().flatten().filter_map(Value::as_str).collect::<Vec<_>>().join(", ");
            let mut text = format!("ID:      {note_id}\nTitle:   {title}\nFolder:  {}\nTags:    {tags}\nPinned:  {}  Locked: {}  Deleted: {}",
                note["folderId"].as_str().unwrap_or(""),note["isPinned"].as_bool().unwrap_or(false),note["isLocked"].as_bool().unwrap_or(false),note["isDeleted"].as_bool().unwrap_or(false));
            if !body.is_empty(){text.push_str("\n---\n");text.push_str(body);}
            Ok(Output::raw(crate::output::note(note), text))
        }
        _ => Err(CliError::usage("Expected note format text, md, or json.")),
    }
}

fn create(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["title","body","file","folder"], &["tag"], &["pin","quick-note"])?;
    let title = options.value("title").or_else(|| options.positionals.first().map(String::as_str)).unwrap_or("");
    let body = options.value("file").map(input::read_text).transpose()?.unwrap_or_else(|| options.value("body").unwrap_or("").to_owned());
    let mut source = if !title.is_empty() && !body.trim_start().starts_with("# ") {
        if body.is_empty() { format!("# {title}") } else { format!("# {title}\n\n{body}") }
    } else { body };
    if !options.many("tag").is_empty() {
        if !source.is_empty() { source.push_str("\n\n"); }
        source.push_str(&options.many("tag").iter().map(|tag| format!("#{}",tag.trim().trim_start_matches('#'))).collect::<Vec<_>>().join(" "));
    }
    let mut data=json!({});
    if let Some(folder)=options.value("folder"){data["folderId"]=json!(crate::args::validate_uuid(folder,"folder")?);}
    data["isQuickNote"] = json!(options.has("quick-note"));
    data["isPinned"] = json!(options.has("pin"));
    if source.is_empty() { data["title"] = json!(title); }
    else { data["markdown"] = json!(source); }
    session.request("note.create",data).map(|note|Output::named(crate::output::note(note),"title"))
}

fn update(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["title","body","file","append","document","append-sketch"], &[], &[])?;
    let mut data = payload(&options, &[("title","title"),("append","appendMarkdown")]);
    data["id"] = json!(id(&options,"note")?);
    if options.value("document").is_some() || options.value("append-sketch").is_some() {
        if options.values.len() != 1 { return Err(CliError::usage("Use --document or --append-sketch by itself.")); }
        if let Some(path) = options.value("document") {
            let raw = input::read_json(path)?;
            let source = raw.get("data").filter(|v| v.is_object()).unwrap_or(&raw);
            data["document"] = source.get("document").unwrap_or(source).clone();
            input::normalize_document_dates(&mut data["document"]);
        } else if let Some(path) = options.value("append-sketch") { data["appendSketch"] = input::read_json(path)?; }
    } else if let Some(path) = options.value("file") {
        data["markdown"] = json!(input::read_text(path)?);
    } else if let Some(body) = options.value("body") {
        data["markdown"] = json!(body);
    }
    session.request("note.update",data).map(|note|Output::named(crate::output::note(note),"title"))
}

fn export(rest: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["format","out"], &[], &[])?;
    let format = options.value("format").or(globals.format.as_deref()).unwrap_or("md").to_lowercase();
    let canonical = match format.as_str() { "md" | "markdown" => "markdown", "txt" | "text" => "text", "html" | "json" => format.as_str(),
        _ => return Err(CliError::usage("Expected export format md, text, html, or json.")) };
    let note_id = id(&options,"note")?;
    let output = session.request("note.export", json!({"id":note_id,"format":canonical}))?;
    let mut content = content_string(&output)?;
    if canonical == "json" {
        let note: Value = serde_json::from_str(&content).map_err(|e| CliError::runtime(format!("Invalid JSON export: {e}")))?;
        let mut note=crate::output::note(note);
        crate::output::format_dates(&mut note);
        content = serde_json::to_string_pretty(&note).map_err(|e| CliError::runtime(e.to_string()))?;
    }
    input::write_text(options.value("out"), &content)?;
    Ok(Output::raw(json!({"noteId":note_id,"format":format,"content":content}),content))
}

fn list_text(notes:&Value)->String{
    let items=notes.as_array().map(Vec::as_slice).unwrap_or_default();
    if items.is_empty(){return "No notes.".to_owned();}
    items.iter().map(|note|{
        let flags:[(&str,&str);3]=[("isPinned","PIN"),("isLocked","LOCK"),("isDeleted","DEL")];
        let flags=flags.into_iter().filter(|(key,_)|note[*key].as_bool()==Some(true)).map(|(_,label)|label).collect::<Vec<_>>().join(",");
        let suffix=if flags.is_empty(){String::new()}else{format!(" [{flags}]")};
        format!("{}\t{}{suffix}\tfolder:{}",note["id"].as_str().unwrap_or(""),note["title"].as_str().filter(|title|!title.is_empty()).unwrap_or("Untitled"),note["folderId"].as_str().unwrap_or(""))
    }).collect::<Vec<_>>().join("\n")
}
