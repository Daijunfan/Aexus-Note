mod args;
mod commands;
mod error;
mod help;
mod input;
mod output;
mod platform;
mod rpc;
mod session;

use args::GlobalArgs;
use error::Result;
use session::{Client, Session};
use std::process::ExitCode;

fn main()->ExitCode{
    let raw:Vec<String>=std::env::args().skip(1).collect();
    let rpc_errors=raw.iter().any(|arg|arg.eq_ignore_ascii_case("rpc")||arg.eq_ignore_ascii_case("rpc-stdio"));
    let forced_json=rpc_errors||raw.iter().any(|arg|matches!(arg.as_str(),"--json"|"--format=json"));
    let arguments=match GlobalArgs::parse(&raw){
        Ok(arguments)=>arguments,
        Err(error)=>{output::emit_error(&error,forced_json,rpc_errors);return ExitCode::from(error.exit_code);}
    };
    let command_name=arguments.tokens.first().map(|value|value.to_lowercase());
    let command=command_name.as_deref();
    let json_errors=arguments.json||matches!(command,Some("rpc"|"rpc-stdio"));
    let result=if arguments.version{
        output::write_stdout(&format!("aexus-cross {}",env!("CARGO_PKG_VERSION")))
    }else if arguments.help||arguments.tokens.is_empty()||command==Some("help"){
        let help_topic = arguments.tokens.get(1).filter(|_| command == Some("help"))
            .map(|topic| topic.to_lowercase());
        let topic = if command == Some("help") { help_topic.as_deref() } else { command };
        let usage = help::text(topic);
        // Swift prints topic help directly. Only its root fallback uses emitSuccess.
        if arguments.json && usage == help::text(None) {
            output::Output::data(serde_json::json!({ "usage": usage.trim_end_matches('\n') })).emit(&arguments)
        } else {
            output::write_stdout(usage)
        }
    }else{
        run(&arguments, command)
    };
    match result{
        Ok(())=>ExitCode::SUCCESS,
        Err(error)=>{output::emit_error(&error,json_errors,matches!(command,Some("rpc"|"rpc-stdio")));ExitCode::from(error.exit_code)}
    }
}

fn run(arguments: &GlobalArgs, command: Option<&str>) -> Result<()> {
    // The CLI starts no threads before environment overrides are applied.
    if let Some(directory)=arguments.attachments.as_deref().filter(|directory|!directory.trim().is_empty()){
        std::env::set_var("AEXUS_ATTACHMENTS_DIR",input::resolve_path(directory));
    }
    match command {
        Some("rpc") => rpc::once(&arguments.tokens[1..], &mut Session::new(arguments, Client::Rpc)),
        Some("rpc-stdio") => rpc::stdio(&arguments.tokens[1..], &mut Session::new(arguments, Client::Rpc)),
        _ => commands::dispatch(arguments, &mut Session::new(arguments, Client::Command))?.emit(arguments),
    }
}
