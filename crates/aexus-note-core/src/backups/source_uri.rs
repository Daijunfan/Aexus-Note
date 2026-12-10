//! Source-only SQLite URI policy; never create missing WAL coordination files.
use std::{fs, path::Path};

use super::guard;
use crate::{Error, Result};

pub(super) fn checked(path: &Path) -> Result<String> {
    let path = path.canonicalize()?;
    // This path is exclusively for live WAL sources. Do not open temporary
    // descriptors to probe headers or readability: closing one can release a
    // different SQLite connection's process-owned POSIX locks. SQLite verifies
    // the header and access through the read-only VFS in its pinned read txn.
    let entry = fs::metadata(&path)?;
    if !entry.is_file() || entry.len() < 100 {
        return Err(Error::Message("Database import source must be a regular SQLite file".into()));
    }
    for suffix in ["-wal", "-shm"] {
        let sidecar = guard::sidecar(&path, suffix);
        if !existing_file(&sidecar)? {
            return Err(Error::Message(format!(
                "A source-safe WAL import requires existing WAL and SHM files; {} is missing. Use a standalone backup or an active source with readable sidecars.",
                sidecar.display(),
            )));
        }
    }
    let path = uri_path(&path)?;
    let mut uri = String::from("file://");
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    for byte in path.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~/:".contains(&byte) {
            uri.push(char::from(byte));
        } else {
            uri.push('%');
            uri.push(char::from(HEX[usize::from(byte >> 4)]));
            uri.push(char::from(HEX[usize::from(byte & 15)]));
        }
    }
    uri.push_str("?mode=ro&readonly_shm=1");
    Ok(uri)
}

fn existing_file(path: &Path) -> Result<bool> {
    match fs::metadata(path) {
        Ok(metadata) if metadata.is_file() => Ok(true),
        Ok(_) => Err(Error::Message(format!("SQLite sidecar must be a regular file: {}", path.display()))),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(error.into()),
    }
}

fn uri_path(path: &Path) -> Result<String> {
    let path = path.to_str().ok_or_else(|| Error::Message("SQLite source path is not valid UTF-8".into()))?;
    #[cfg(windows)]
    {
        let path = path.replace('\\', "/");
        let path = if let Some(unc) = path.strip_prefix("//?/UNC/") {
            format!("//{unc}")
        } else { path.strip_prefix("//?/").unwrap_or(&path).to_owned() };
        // Local drives use file:///C:/... and UNC paths file:////server/share/...
        Ok(if path.starts_with('/') { path } else { format!("/{path}") })
    }
    #[cfg(not(windows))]
    { Ok(path.to_owned()) }
}
