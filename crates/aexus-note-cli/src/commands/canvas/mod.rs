mod bindings;
mod codec;
mod persist;
mod presentation;
mod pure;
mod stored;

use crate::args::GlobalArgs;
use crate::error::Result;
use crate::{output::Output, session::Session};

pub fn run(tokens: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let (verb, rest) = super::action(tokens)?;
    match verb {
        "dsl" => {
            let (subcommand, rest) = super::action(rest)?;
            let subcommand = subcommand.to_lowercase();
            pure::run(if subcommand == "validate" { "parse" } else { &subcommand }, rest, session)
        }
        "render" | "diff" | "validate" | "template" => pure::run(verb, rest, session),
        "bindings" | "backlinks" | "bind" | "unbind" | "create-linked-note" | "compile-to-note" => bindings::run(verb, rest, session),
        _ => stored::run(verb, rest, globals, session),
    }
}
