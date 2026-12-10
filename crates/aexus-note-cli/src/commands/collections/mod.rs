mod attachments;
mod folders;
mod saved;
mod settings;

use crate::error::{CliError, Result};
use crate::{output::Output, session::Session};

pub fn run(command: &str, tokens: &[String], session: &mut Session) -> Result<Output> {
    match command {
        "folder" | "tag" => folders::run(command, tokens, session),
        "smart-folder" | "template" | "trash" => saved::run(command, tokens, session),
        "attachment" => attachments::run(tokens, session),
        "settings" => settings::run(tokens, session),
        _ => Err(CliError::usage(format!("Unknown command '{command}'."))),
    }
}

fn note_rows(mut notes:serde_json::Value,session:&mut Session)->Result<Output>{
    let items=notes.as_array_mut().ok_or_else(||CliError::runtime("Expected notes."))?;
    for note in items.iter_mut(){
        if note.get("document").is_none(){
            let id=note["id"].as_str().ok_or_else(||CliError::runtime("Note summary has no id."))?;
            *note=session.request("note.get",serde_json::json!({"id":id}))?;
        }
        *note=crate::output::note(std::mem::take(note));
    }
    let text=items.iter().map(|note|format!("{}\t{}",note["id"].as_str().unwrap_or(""),note["title"].as_str().unwrap_or(""))).collect::<Vec<_>>().join("\n");
    Ok(Output::raw(notes,text))
}
