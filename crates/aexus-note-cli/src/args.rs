use crate::error::{CliError, Result};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Default, Debug)]
pub struct GlobalArgs {
    pub db: Option<String>,
    pub attachments: Option<String>,
    pub json: bool,
    pub quiet: bool,
    pub help: bool,
    pub version: bool,
    pub format: Option<String>,
    pub tokens: Vec<String>,
}

impl GlobalArgs {
    pub fn parse(raw: &[String]) -> Result<Self> {
        let mut result = Self::default();
        let mut seen_command = false;
        let mut index = 0;
        while index < raw.len() {
            let argument = &raw[index];
            if argument == "--" {
                result.tokens.extend_from_slice(&raw[index + 1..]);
                break;
            }
            let (key, inline) = argument.split_once('=').map_or((argument.as_str(), None), |(k, v)| (k, Some(v)));
            let mut take_value = || -> Result<String> {
                if let Some(value) = inline {
                    return Ok(value.to_owned());
                }
                index += 1;
                raw.get(index).cloned().ok_or_else(|| CliError::usage(format!("Missing value after {key}.")))
            };
            match key {
                "--db" => result.db = Some(take_value()?),
                "--attachments" => result.attachments = Some(take_value()?),
                "--format" | "-f" if !seen_command => {
                    let format = normalize_format(&take_value()?)?;
                    result.json |= format == "json";
                    result.format = Some(format);
                }
                "--json" if inline.is_none() => result.json = true,
                "--quiet" | "-q" if inline.is_none() => result.quiet = true,
                "--help" | "-h" if inline.is_none() => result.help = true,
                "--version" | "-V" if inline.is_none() => result.version = true,
                _ => {
                    if !argument.starts_with('-') {
                        seen_command = true;
                    }
                    result.tokens.push(argument.clone());
                }
            }
            index += 1;
        }
        Ok(result)
    }
}

pub fn normalize_format(raw: &str) -> Result<String> {
    let lower = raw.trim().to_lowercase();
    let normalized = match lower.as_str() {
        "txt" => "text",
        "markdown" => "md",
        "drawio" => "xml",
        "text" | "json" | "dsl" | "md" | "svg" | "xml" | "tsv" | "csv" | "html" => lower.as_str(),
        _ => return Err(CliError::usage(format!("Unsupported output format '{raw}'."))),
    };
    Ok(normalized.to_owned())
}

#[derive(Default, Debug)]
pub struct Options {
    pub positionals: Vec<String>,
    pub values: BTreeMap<String, String>,
    pub repeated: BTreeMap<String, Vec<String>>,
    pub flags: BTreeSet<String>,
}

impl Options {
    pub fn parse(tokens: &[String], values: &[&str], repeated: &[&str], flags: &[&str]) -> Result<Self> {
        let mut output = Self::default();
        let mut index = 0;
        while index < tokens.len() {
            let token = &tokens[index];
            if token == "--" {
                output.positionals.extend_from_slice(&tokens[index + 1..]);
                break;
            }
            if token.starts_with("--") || (token == "-f" && values.contains(&"format")) {
                let raw = if token == "-f" { "format" } else { &token[2..] };
                let (key, inline) = raw.split_once('=').map_or((raw, None), |(k, v)| (k, Some(v)));
                if values.contains(&key) || repeated.contains(&key) {
                    let value = match inline {
                        Some(value) => value.to_owned(),
                        None => {
                            index += 1;
                            tokens.get(index).cloned().ok_or_else(|| CliError::usage(format!("Missing value for '--{key}'.")))?
                        }
                    };
                    if repeated.contains(&key) {
                        output.repeated.entry(key.to_owned()).or_default().push(value);
                    } else {
                        output.values.insert(key.to_owned(), value);
                    }
                } else if inline.is_none() && flags.contains(&key) {
                    output.flags.insert(key.to_owned());
                } else {
                    return Err(CliError::usage(format!("Unknown option '--{key}'.")));
                }
            } else if token.starts_with('-') && token != "-" {
                return Err(CliError::usage(format!("Unknown flag '{token}'.")));
            } else {
                output.positionals.push(token.clone());
            }
            index += 1;
        }
        Ok(output)
    }

    pub fn value(&self, key: &str) -> Option<&str> {
        self.values.get(key).map(String::as_str)
    }

    pub fn required(&self, index: usize, description: &str) -> Result<&str> {
        self.positionals.get(index).map(String::as_str).ok_or_else(|| CliError::usage(format!("Missing {description}.")))
    }

    pub fn required_value(&self, key: &str) -> Result<&str> {
        self.value(key).ok_or_else(|| CliError::usage(format!("Missing --{key}.")))
    }

    pub fn has(&self, flag: &str) -> bool {
        self.flags.contains(flag)
    }

    pub fn many(&self, key: &str) -> &[String] {
        self.repeated.get(key).map_or(&[], Vec::as_slice)
    }

    pub fn expect_count(&self, minimum: usize, maximum: usize) -> Result<()> {
        if (minimum..=maximum).contains(&self.positionals.len()) {
            Ok(())
        } else {
            Err(CliError::usage(format!("Expected {minimum} to {maximum} positional arguments.")))
        }
    }
}

pub fn parse_bool(raw: &str, name: &str) -> Result<bool> {
    match raw.trim().to_lowercase().as_str() {
        "1" | "true" | "yes" | "on" => Ok(true),
        "0" | "false" | "no" | "off" => Ok(false),
        _ => Err(CliError::usage(format!("Invalid boolean for {name}; expected true or false."))),
    }
}

pub fn validate_uuid(raw: &str, label: &str) -> Result<String> {
    let trimmed = raw.trim();
    let bytes = trimmed.as_bytes();
    let valid = bytes.len() == 36 && bytes.iter().enumerate().all(|(i, b)| {
        if matches!(i, 8 | 13 | 18 | 23) { *b == b'-' } else { b.is_ascii_hexdigit() }
    });
    if valid { Ok(trimmed.to_ascii_uppercase()) } else { Err(CliError::usage(format!("Invalid {label} UUID '{raw}'."))) }
}
