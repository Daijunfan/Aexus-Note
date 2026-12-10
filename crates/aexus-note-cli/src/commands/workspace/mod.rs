mod databases;
mod items;
mod numeric_date;
mod pages;
mod presentation;
mod views;

use crate::args::GlobalArgs;
use crate::error::{CliError,Result};
use crate::{output::Output,session::Session};

pub fn run(command:&str,tokens:&[String],globals:&GlobalArgs,session:&mut Session)->Result<Output> {
    let (verb,rest)=super::action(tokens)?;
    if command=="pages" { return pages::tree(verb,rest,session); }
    match verb {
        "pages"|"page-get"|"page-create"|"page-update"|"page-delete"|"page-duplicate"|"page-to-note"
        |"page-from-note"|"page-to-mindmap"|"page-embed-db"|"templates"|"template-apply"=>pages::run(verb,rest,globals,session),
        "db-list"|"db-create"|"db-update"|"db-delete"|"export"|"formula"=>databases::run(verb,rest,session),
        "db-items"|"db-item-add"|"db-item-update"|"db-item-move"|"db-item-delete"|"db-subtask"=>items::run(verb,rest,session),
        "db-views"|"db-view"|"db-view-items"=>views::run(verb,rest,session),
        _=>Err(CliError::usage(format!("Unknown workspace action '{verb}'."))),
    }
}
