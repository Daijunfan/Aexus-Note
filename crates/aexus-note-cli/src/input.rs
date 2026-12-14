use crate::error::{CliError, Result};
use serde_json::Value;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

pub fn resolve_path(raw: &str) -> PathBuf {
    let home = std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE"));
    if raw == "~" {
        if let Some(home) = home { return PathBuf::from(home); }
    } else if raw.starts_with("~/") || raw.starts_with("~\\") {
        if let Some(home) = home { return PathBuf::from(home).join(&raw[2..]); }
    }
    let path = PathBuf::from(raw);
    if path.is_absolute() { path } else { std::env::current_dir().unwrap_or_default().join(path) }
}

pub fn read_text(path: &str) -> Result<String> {
    if path == "-" {
        let mut text = String::new();
        std::io::stdin().read_to_string(&mut text).map_err(|e| CliError::runtime(format!("Cannot read UTF-8 standard input: {e}")))?;
        Ok(text)
    } else {
        let resolved = resolve_path(path);
        std::fs::read_to_string(&resolved).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                CliError::not_found(format!("Input file not found: {}", resolved.display()))
            } else {
                CliError::runtime(format!("Cannot read '{}': {e}", resolved.display()))
            }
        })
    }
}

pub fn read_json(path: &str) -> Result<Value> {
    serde_json::from_str(&read_text(path)?).map_err(|e| CliError::usage(format!("Invalid JSON input: {e}")))
}

/// Accept dates emitted by the native CLI without changing the RPC wire format.
pub fn normalize_document_dates(value: &mut Value) {
    fn normalize(field: &mut Value) {
        if let Some(raw) = field.as_str() {
            if let Ok(date) = chrono::DateTime::parse_from_rfc3339(raw) {
                *field = serde_json::json!(date.timestamp_millis() as f64 / 1000.0);
            }
        }
    }
    match value {
        Value::Object(object) => {
            for (key, field) in object {
                if matches!(key.as_str(), "createdAt" | "updatedAt" | "deletedAt" | "completedAt" | "dueDate" | "exportedAt" | "lastOpenedAt") {
                    normalize(field);
                } else if key == "date" {
                    if let Some(date) = field.get_mut("_0") { normalize(date); }
                }
                normalize_document_dates(field);
            }
        }
        Value::Array(values) => values.iter_mut().for_each(normalize_document_dates),
        _ => {}
    }
}

fn absolute_canonical(path: &Path) -> std::io::Result<PathBuf> {
    let path = if path.is_absolute() {
        path.to_path_buf()
    } else {
        std::env::current_dir()?.join(path)
    };
    let mut ancestor = path.as_path();
    let mut suffix = Vec::new();
    loop {
        match std::fs::symlink_metadata(ancestor) {
            Ok(_) => {
                let mut resolved = ancestor.canonicalize()?;
                for part in suffix.into_iter().rev() {
                    resolved.push(part);
                }
                return Ok(resolved);
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                let Some(leaf) = ancestor.file_name() else {
                    return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "Invalid export path"));
                };
                suffix.push(leaf.to_os_string());
                let Some(parent) = ancestor.parent() else {
                    return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "Invalid export path"));
                };
                ancestor = parent;
            }
            Err(error) => return Err(error),
        }
    }
}

fn validate_export_destination(resolved: &Path, db_path: Option<&Path>) -> Result<()> {
    let Some(db) = db_path.filter(|p| !p.as_os_str().is_empty() && *p != Path::new(":memory:")) else {
        return Ok(());
    };
    let destination = absolute_canonical(resolved)
        .map_err(|e| CliError::runtime(format!("Invalid output path '{}': {e}", resolved.display())))?;
    let database = absolute_canonical(db)
        .map_err(|e| CliError::runtime(format!("Invalid database path '{}': {e}", db.display())))?;
    for suffix in ["", "-wal", "-shm", "-journal"] {
        let mut name = database.as_os_str().to_os_string();
        name.push(suffix);
        let protected = absolute_canonical(Path::new(&name))
            .unwrap_or_else(|_| PathBuf::from(&name));
        if destination == protected {
            return Err(CliError::usage(
                "Output destination cannot overwrite the active database or a SQLite sidecar.",
            ));
        }
    }
    let attachments = std::env::var_os("AEXUS_ATTACHMENTS_DIR")
        .filter(|s| !s.is_empty())
        .and_then(|s| s.to_str().map(resolve_path))
        .unwrap_or_else(|| database.parent().unwrap_or_else(|| Path::new(".")).join("Attachments"));
    if let Ok(managed) = absolute_canonical(&attachments) {
        if destination.starts_with(&managed) {
            return Err(CliError::usage(
                "Output destination must be outside the store's managed attachments directory.",
            ));
        }
    }
    Ok(())
}

pub fn write_bytes(path: Option<&str>, content: &[u8], db_path: Option<&Path>) -> Result<()> {
    let Some(path) = path.filter(|p| !p.is_empty()) else { return Ok(()); };
    if path == "-" { return Ok(()); }
    let resolved = resolve_path(path);
    validate_export_destination(&resolved, db_path)?;
    if let Some(parent) = resolved.parent().filter(|p| !p.as_os_str().is_empty()) {
        std::fs::create_dir_all(parent).map_err(|e| CliError::runtime(format!("Cannot create output directory: {e}")))?;
    }
    write_output(&resolved, content)
        .map_err(|e| CliError::runtime(format!("Cannot write '{}': {e}", resolved.display())))
}

pub fn write_text(path: Option<&str>, content: &str, db_path: Option<&Path>) -> Result<()> {
    write_bytes(path, content.as_bytes(), db_path)
}

// Match the native CLI's atomic text exports. In-place formatting must never
// truncate the input before all output bytes have been written successfully.
fn write_output(path: &Path, content: &[u8]) -> std::io::Result<()> {
    use std::fs::{self, OpenOptions};

    let destination = match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_symlink() => fs::canonicalize(path)?,
        Ok(_) => path.to_owned(),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => path.to_owned(),
        Err(error) => return Err(error),
    };
    match fs::metadata(&destination) {
        Ok(meta) => {
            // Keep device/pipe output streaming. Check access to a regular
            // file before replacing it, even on a writable parent directory.
            let mut existing = OpenOptions::new().write(true).open(&destination)?;
            if !meta.is_file() { return existing.write_all(content); }
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    let temporary = destination.with_file_name(format!(".aexus-{}.tmp", uuid::Uuid::new_v4()));
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&temporary)?;
    let written = file.write_all(content).and_then(|()| file.sync_all());
    drop(file);
    let result = written.and_then(|()| fs::rename(&temporary, &destination));
    if result.is_err() { let _ = fs::remove_file(&temporary); }
    result
}

pub fn file_extension(path: &str) -> String {
    Path::new(path).extension().and_then(|x| x.to_str()).unwrap_or("").to_lowercase()
}

/// URLComponents query-item encoding used by native Aexus entity links.
pub fn entity_uri(kind:&str,id:&str,sub:Option<&str>,title:Option<&str>)->String{
    fn encode(raw:&str)->String{
        use std::fmt::Write;
        let mut result=String::new();
        for byte in raw.bytes(){
            if byte.is_ascii_alphanumeric()||b"-._~!$'()*+,:;@/?".contains(&byte){result.push(char::from(byte));}
            else{let _=write!(result,"%{byte:02X}");}
        }
        result
    }
    let mut query=Vec::new();
    if let Some(sub)=sub.filter(|sub|!sub.is_empty()){query.push(format!("sub={}",encode(sub)));}
    if let Some(title)=title.map(str::trim).filter(|title|!title.is_empty()){
        use unicode_segmentation::UnicodeSegmentation;
        query.push(format!("title={}",encode(&title.graphemes(true).take(180).collect::<String>())));
    }
    let mut result=format!("aexus://{kind}/{}",id.to_ascii_uppercase());
    if !query.is_empty(){result.push('?');result.push_str(&query.join("&"));}
    result
}

