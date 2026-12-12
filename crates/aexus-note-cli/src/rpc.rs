use crate::args::Options;
use crate::error::{CliError, Result};
use crate::input;
use crate::session::Session;
use serde_json::{json, Value};
use std::io::{BufRead, Write};

pub fn once(tokens: &[String], session: &mut Session) -> Result<()> {
    let options = Options::parse(tokens, &["operation", "payload", "file"], &[], &[])?;
    options.expect_count(0, 0)?;
    if options.value("payload").is_some() && options.value("file").is_some() {
        return Err(CliError::usage("Choose --payload JSON or --file <path|->."));
    }
    let operation = options.required_value("operation")?;
    if operation.trim().is_empty() { return Err(CliError::usage("--operation cannot be empty.")); }
    let payload = match options.value("file") {
        Some(path) => input::read_json(path)?,
        None => serde_json::from_str(options.value("payload").unwrap_or("{}"))
            .map_err(|e| CliError::usage(format!("Invalid RPC payload JSON: {e}")))?,
    };
    let data = session.request(operation, payload)?;
    crate::output::write_stdout(&success(data).to_string())
}

fn success(data: Value) -> Value {
    let mut response = json!({"ok":true,"error":null});
    response["data"] = data;
    response
}

pub fn stdio(tokens: &[String], session: &mut Session) -> Result<()> {
    Options::parse(tokens, &[], &[], &[])?.expect_count(0, 0)?;
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    let mut reader = stdin.lock();
    let mut writer = stdout.lock();
    let mut line = String::new();
    loop {
        line.clear();
        if reader.read_line(&mut line).map_err(|e| CliError::runtime(format!("Cannot read RPC input: {e}")))? == 0 {
            break;
        }
        if line.trim().is_empty() { continue; }
        let response = match serde_json::from_str::<Value>(&line) {
            Ok(request) => process(request, session),
            Err(error) => CliError::usage(format!("Invalid JSON request: {error}")).envelope(),
        };
        serde_json::to_writer(&mut writer, &response).map_err(|e| CliError::runtime(format!("Cannot encode RPC response: {e}")))?;
        writer.write_all(b"\n").and_then(|()| writer.flush())
            .map_err(|e| CliError::runtime(format!("Cannot write RPC response: {e}")))?;
    }
    Ok(())
}

fn process(mut request: Value, session: &mut Session) -> Value {
    let id = request.get_mut("id").map(Value::take);
    let payload = request.get_mut("payload").map(Value::take).unwrap_or_else(|| json!({}));
    let result = request.get("operation").or_else(|| request.get("op")).and_then(Value::as_str)
        .filter(|operation| !operation.trim().is_empty())
        .ok_or_else(|| CliError::usage("Each request needs a nonempty string 'operation'."))
        .and_then(|operation| session.request(operation, payload));
    let mut response = match result {
        Ok(data) => success(data),
        Err(error) => error.envelope(),
    };
    if let Some(id) = id { response["id"] = id; }
    // Revalidation can revoke an unlock even if the operation itself failed.
    let revoked = session.take_revoked_note_ids();
    if !revoked.is_empty() {
        response["revokedNoteIds"] = json!(revoked);
    }
    response
}
