use super::super::{action, call};
use crate::args::{parse_bool, Options};
use crate::error::{CliError, Result};
use crate::{output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(tokens: &[String], session: &mut Session) -> Result<Output> {
    let (verb,rest) = action(tokens)?;
    let options = Options::parse(rest,&[],&[],&[])?;
    if verb == "get" {
        options.expect_count(0,0)?;
        return call(session,"settings.get",json!({}));
    }
    if verb != "set" { return Err(CliError::usage("Use settings get or settings set <key> <value>.")); }
    options.expect_count(2,2)?;
    let key = options.required(0,"setting key")?;
    let raw = options.required(1,"setting value")?;
    let value = match key {
        "appearance" => choice(raw,&["system","light","dark"])?,
        "defaultSort" => choice(raw,&["manual","dateEdited","dateCreated","title"])?,
        "sortDirection" => choice(raw,&["ascending","descending"])?,
        "newNoteStartsWith" => choice(raw,&["title","heading","subheading","body"])?,
        "accentColorHex" => {
            let digits = raw.trim_start_matches('#');
            if digits.len() != 6 || !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
                return Err(CliError::usage("Use a six-digit RGB hex color."));
            }
            json!(format!("#{}",digits.to_uppercase()))
        }
        "groupByDate" | "sortCheckedItemsToBottom" | "enableMarkdownShortcuts" | "enableMathNotes"
        | "showWordCountBar" | "useBiometricsForLockedNotes" => json!(parse_bool(raw,key)?),
        "autoLockMinutes" => json!(raw.parse::<u64>().map_err(|_|CliError::usage("Use zero or a positive number of minutes."))?),
        "defaultFontSize" => number(raw,12.0,28.0)?,
        "zoomScale" => number(raw,0.70,2.0)?,
        "taskCompletionGraceDelay" => number(raw,0.0,f64::MAX)?,
        _ => return Err(CliError::usage(format!("Unknown setting '{key}'."))),
    };
    let mut data = json!({});
    data[key] = value;
    call(session,"settings.update",data)
}

fn choice(raw:&str, choices:&[&str]) -> Result<Value> {
    choices.iter().find(|choice|choice.eq_ignore_ascii_case(raw)).map(|choice|json!(choice))
        .ok_or_else(||CliError::usage(format!("Choose {}.",choices.join(", "))))
}

fn number(raw:&str,min:f64,max:f64) -> Result<Value> {
    let number = raw.parse::<f64>().map_err(|_|CliError::usage("Expected a finite number."))?;
    if !number.is_finite() || !(min..=max).contains(&number) { return Err(CliError::usage(format!("Expected a number from {min} to {max}."))); }
    Ok(json!(number))
}
