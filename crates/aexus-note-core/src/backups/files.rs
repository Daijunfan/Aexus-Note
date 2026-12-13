//! Portable attachment copying and staged publication without overwriting live assets.
use std::{collections::{HashMap, HashSet}, fs, io::{Read, Write}, path::{Component, Path, PathBuf}};

use rusqlite::{params, Connection, TransactionBehavior};
use serde_json::Value;

use crate::{asset_files, detached_assets, util, Error, Result};

pub(super) const MAX_PAGE_COVER_BYTES: u64 = 32 * 1024 * 1024;
const ALLOWED_COVER_EXTENSIONS: &[&str] = &["png", "jpg", "jpeg", "webp", "gif", "heic"];

pub(super) fn has_table(connection: &Connection, name: &str) -> Result<bool> {
    let mut statement = connection.prepare(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1 LIMIT 1;",
    )?;
    Ok(statement.exists([name])?)
}

pub(super) fn managed_cover_leaf(value: &str) -> Result<Option<(&str, String)>> {
    const PREFIX: &str = "Attachments/Covers/";
    let trimmed = value.trim();
    if trimmed.replace('\\', "/").starts_with(PREFIX) && !trimmed.starts_with(PREFIX) {
        return Err(Error::Message("Invalid page cover path separator in backup".into()));
    }
    if !trimmed.starts_with(PREFIX) {
        return Ok(None);
    }
    if trimmed != value {
        return Err(Error::Message("Page cover reference contains ambiguous surrounding whitespace".into()));
    }
    let leaf = &value[PREFIX.len()..];
    if leaf.is_empty() || matches!(leaf, "." | "..") || leaf.contains(['/', '\\', '\0', ':']) {
        return Err(Error::Message("Invalid page cover path in backup".into()));
    }
    let ext = Path::new(leaf)
        .extension()
        .and_then(|value| value.to_str())
        .map(|value| value.to_ascii_lowercase())
        .filter(|value| ALLOWED_COVER_EXTENSIONS.contains(&value.as_str()))
        .ok_or_else(|| Error::Message("Unsupported page cover extension in backup".into()))?;
    Ok(Some((leaf, ext)))
}

pub(super) struct StagingDirectory {
    path: PathBuf,
    published: bool,
}

impl StagingDirectory {
    pub(super) fn new(parent: &Path) -> Result<Self> {
        fs::create_dir_all(parent)?;
        let path = parent.join(format!(".aexus-stage-{}", util::new_id()));
        fs::create_dir(&path)?;
        Ok(Self { path, published: false })
    }

    pub(super) fn path(&self) -> &Path { &self.path }

    pub(super) fn publish(mut self, destination: &Path, overwrite: bool) -> Result<()> {
        let previous = if destination.exists() {
            if !overwrite {
                return Err(Error::Message("Backup destination already exists; choose another path or set overwrite".into()));
            }
            // Overwrite permits replacing an existing backup, never recursively
            // consuming an unrelated directory with a backup-like name.
            super::manifest::read(destination)?;
            let parent = destination.parent().ok_or_else(|| Error::Message("Invalid backup destination".into()))?;
            let previous = parent.join(format!(".aexus-backup-old-{}", util::new_id()));
            fs::rename(destination, &previous)?;
            Some(previous)
        } else { None };
        if let Some(previous) = &previous {
            if let Err(error) = asset_files::defer_previous_backup(previous.clone()) {
                fs::rename(previous, destination).map_err(|rollback| Error::Message(format!(
                    "Backup cleanup registration failed: {error}; the previous backup remains at {}: {rollback}",
                    previous.display(),
                )))?;
                return Err(error);
            }
        }
        if let Err(error) = fs::rename(&self.path, destination) {
            if let Some(previous) = &previous {
                fs::rename(previous, destination).map_err(|rollback| Error::Message(format!(
                    "Backup publication failed: {error}; the previous backup remains at {}: {rollback}",
                    previous.display(),
                )))?;
            }
            return Err(error.into());
        }
        self.published = true;
        Ok(())
    }
}

impl Drop for StagingDirectory {
    fn drop(&mut self) {
        if !self.published {
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

pub(super) fn absolute(path: &Path) -> Result<PathBuf> {
    let path = if path.is_absolute() { path.to_path_buf() } else { std::env::current_dir()?.join(path) };
    if path.exists() { return Ok(path.canonicalize()?); }
    let parent = path.parent().ok_or_else(|| Error::Message("Invalid filesystem path".into()))?;
    let leaf = path.file_name().ok_or_else(|| Error::Message("Invalid filesystem name".into()))?;
    Ok(absolute(parent)?.join(leaf))
}

pub(super) fn checked_file(root: &Path, relative: &Path) -> Result<PathBuf> {
    if relative.as_os_str().is_empty() || relative.components().any(|part| !matches!(part, Component::Normal(_))) {
        return Err(Error::Message("Backup entry must remain inside its bundle".into()));
    }
    let canonical_root = root.canonicalize()?;
    let mut joined = canonical_root.clone();
    for part in relative.components() {
        if let Component::Normal(segment) = part {
            joined.push(segment);
        }
    }
    let candidate = joined.canonicalize()?;
    if !candidate.starts_with(&canonical_root) || !candidate.is_file() {
        return Err(Error::Message("Backup entry is not a contained regular file".into()));
    }
    Ok(candidate)
}

pub(super) fn write_json(path: &Path, value: &Value) -> Result<()> {
    let mut file = fs::OpenOptions::new().write(true).create_new(true).open(path)?;
    serde_json::to_writer_pretty(&mut file, value)?;
    file.write_all(b"\n")?;
    file.sync_all()?;
    Ok(())
}

pub(super) fn attachment_root(connection: &Connection) -> Result<Option<PathBuf>> {
    let in_memory = connection.path().is_none_or(|path| path.is_empty() || path == ":memory:");
    if in_memory && std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none() && references(connection)?.is_empty() {
        return Ok(None);
    }
    asset_files::root(connection).map(Some)
}

pub(super) fn validate_references(connection: &Connection, source: &Path) -> Result<()> {
    for relative in references(connection)? {
        checked_file(source, Path::new(&normalized(&relative)?))?;
    }
    Ok(())
}

pub(super) fn references(connection: &Connection) -> Result<Vec<String>> {
    let mut statement = connection.prepare("SELECT relative_path FROM attachments;")?;
    let mut references = statement.query_map([], |row| row.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    let mut statement = connection.prepare("SELECT CAST(document_json AS BLOB) FROM templates;")?;
    let rows = statement.query_map([], |row| row.get::<_, Vec<u8>>(0))?;
    for row in rows {
        let content: Value = serde_json::from_slice(&row?)?;
        if let Some(attachments) = content["attachments"].as_array() {
            for attachment in attachments {
                references.push(util::required_str(attachment, "relativePath")?.to_owned());
            }
        }
    }
    for attachment in detached_assets::all(connection)? {
        references.push(util::required_str(&attachment, "relativePath")?.to_owned());
    }
    if has_table(connection, "block_pages")? {
        let mut statement = connection.prepare(
            "SELECT cover_style FROM block_pages WHERE cover_style IS NOT NULL ORDER BY id;",
        )?;
        let rows = statement.query_map([], |row| row.get::<_, String>(0))?;
        for row in rows {
            let cover = row?;
            if managed_cover_leaf(&cover)?.is_some() {
                references.push(cover);
            }
        }
    }
    Ok(references)
}

pub(super) fn copy_tree(source: &Path, destination: &Path) -> Result<usize> {
    let entries = tree_files(source)?;
    if !entries.is_empty() { fs::create_dir_all(destination)?; }
    for entry in &entries {
        let target = destination.join(&entry.relative);
        let parent = target.parent().ok_or_else(|| Error::Message("Attachment has no parent".into()))?;
        fs::create_dir_all(parent)?;
        let mut input = fs::File::open(&entry.canonical)?;
        let mut output = fs::OpenOptions::new().write(true).create_new(true).open(&target)?;
        std::io::copy(&mut input, &mut output)?;
        output.sync_all()?;
    }
    Ok(entries.len())
}

pub(super) fn restore_attachments(
    destination: &Connection, staged: &mut Connection, source_root: &Path,
) -> Result<usize> {
    validate_references(staged, source_root)?;
    let incoming = tree_files(source_root)?;
    let destination_root = match attachment_root(destination)? {
        Some(root) => absolute(&root)?,
        None if incoming.is_empty() && references(staged)?.is_empty() => return Ok(0),
        None => return Err(Error::Message("An attachment directory is required to restore files".into())),
    };
    let source_absolute = absolute(source_root)?;
    if source_absolute != destination_root
        && (source_absolute.starts_with(&destination_root) || destination_root.starts_with(&source_absolute)) {
        return Err(Error::Message("Source and destination attachment directories must not contain one another".into()));
    }
    let previous = tree_files(&destination_root)?;
    let prefix = format!(".restore-{}", util::new_id());
    let mut replacements = HashMap::new();
    let mut kept = HashSet::new();
    for entry in &incoming {
        let original = physical_relative(&entry.relative)?;
        let relative = format!("Attachments/{original}");
        let original_target = asset_files::resolved(destination, &relative)?;
        let identical = original_target.is_file() && identical_files(&entry.canonical, &original_target)?;
        let relative = if original_target.exists() && !identical {
            if let Some(leaf) = original.strip_prefix("Covers/").filter(|leaf| !leaf.contains('/')) {
                format!("Attachments/Covers/restore-{}-{leaf}", util::new_id())
            } else {
                format!("Attachments/{prefix}/{original}")
            }
        } else { relative };
        let installed = if identical { original_target } else {
            asset_files::copy_new(destination, &entry.canonical, &relative)?
        };
        kept.insert(installed.canonicalize()?);
        replacements.insert(original, relative);
    }
    let transaction = staged.transaction_with_behavior(TransactionBehavior::Immediate)?;
    rewrite_paths(&transaction, &replacements)?;
    transaction.commit()?;
    for entry in previous {
        if !kept.contains(&entry.canonical) {
            asset_files::defer_delete(entry.logical)?;
        }
    }
    Ok(incoming.len())
}

fn rewrite_paths(connection: &Connection, replacements: &HashMap<String, String>) -> Result<()> {
    let mut statement = connection.prepare("SELECT id, relative_path FROM attachments;")?;
    let rows = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
    let attachments = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for (id, relative) in attachments {
        let replacement = replacement(&relative, replacements)?;
        connection.execute("UPDATE attachments SET relative_path = ?1 WHERE id = ?2;", params![replacement, id])?;
    }
    for attachment in detached_assets::all(connection)? {
        let id = util::required_str(&attachment, "id")?;
        let path = replacement(util::required_str(&attachment, "relativePath")?, replacements)?;
        detached_assets::set_relative_path(connection, id, path)?;
    }
    let mut statement = connection.prepare("SELECT id, CAST(document_json AS BLOB) FROM templates;")?;
    let rows = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, Vec<u8>>(1)?)))?;
    let templates = rows.collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for (id, bytes) in templates {
        let mut content: Value = serde_json::from_slice(&bytes)?;
        let Some(attachments) = content.get_mut("attachments").and_then(Value::as_array_mut) else { continue };
        for attachment in attachments {
            let old = util::required_str(attachment, "relativePath")?;
            let replacement = replacement(old, replacements)?;
            attachment["relativePath"] = Value::String(replacement.to_owned());
        }
        connection.execute(
            "UPDATE templates SET document_json = ?1 WHERE id = ?2;",
            params![serde_json::to_vec(&content)?, id],
        )?;
    }
    if has_table(connection, "block_pages")? {
        let mut statement = connection.prepare(
            "SELECT id, cover_style FROM block_pages WHERE cover_style IS NOT NULL ORDER BY id;",
        )?;
        let pages = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        drop(statement);
        for (id, cover) in pages {
            if managed_cover_leaf(&cover)?.is_some() {
                let next = replacement(&cover, replacements)?;
                connection.execute(
                    "UPDATE block_pages SET cover_style = ?1 WHERE id = ?2;",
                    params![next, id],
                )?;
            }
        }
    }
    Ok(())
}

fn replacement<'a>(relative: &str, replacements: &'a HashMap<String, String>) -> Result<&'a str> {
    let key = normalized(relative)?;
    replacements.get(&key).map(String::as_str).ok_or_else(|| Error::Message(format!(
        "Backup is missing attachment file {key}",
    )))
}

pub(super) fn normalized(relative: &str) -> Result<String> {
    let normalized = relative.trim().replace('\\', "/");
    checked_relative(normalized.strip_prefix("Attachments/").unwrap_or(&normalized))
}

fn physical_relative(relative: &Path) -> Result<String> {
    let relative = relative.to_str()
        .ok_or_else(|| Error::Message("Attachment path is not valid UTF-8".into()))?;
    checked_relative(&relative.replace('\\', "/"))
}

fn checked_relative(relative: &str) -> Result<String> {
    if relative.is_empty() || relative.starts_with('/') || relative.starts_with('~')
        || relative.contains('\0')
        || relative.split('/').any(|part| part.is_empty() || part == "." || part == ".." || part.contains(':')) {
        return Err(Error::Message("Invalid attachment path in backup".into()));
    }
    Ok(relative.to_owned())
}

struct FileEntry {
    relative: PathBuf,
    logical: PathBuf,
    canonical: PathBuf,
}

fn tree_files(root: &Path) -> Result<Vec<FileEntry>> {
    match fs::symlink_metadata(root) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(error.into()),
        Ok(_) => {}
    }
    let canonical_root = root.canonicalize()?;
    if !canonical_root.is_dir() {
        return Err(Error::Message("Attachment root must be a directory".into()));
    }
    let mut result = Vec::new();
    visit(&canonical_root, root, Path::new(""), &mut HashSet::new(), &mut result)?;
    Ok(result)
}

fn visit(
    root: &Path, directory: &Path, prefix: &Path,
    ancestors: &mut HashSet<PathBuf>, result: &mut Vec<FileEntry>,
) -> Result<()> {
    let canonical = directory.canonicalize()?;
    if !canonical.starts_with(root) || !ancestors.insert(canonical.clone()) {
        return Err(Error::Message("Backup attachment directory contains an escaping or cyclic symlink".into()));
    }
    let mut entries = fs::read_dir(directory)?.collect::<std::io::Result<Vec<_>>>()?;
    entries.sort_by_key(fs::DirEntry::file_name);
    for entry in entries {
        let logical = entry.path();
        let relative = prefix.join(entry.file_name());
        physical_relative(&relative)?;
        let candidate = logical.canonicalize()?;
        if !candidate.starts_with(root) {
            return Err(Error::Message("Backup attachment symlink escapes its root".into()));
        }
        if candidate.is_dir() {
            visit(root, &logical, &relative, ancestors, result)?;
        } else if candidate.is_file() {
            result.push(FileEntry { relative, logical, canonical: candidate });
        } else {
            return Err(Error::Message("Backup contains an unsupported attachment file type".into()));
        }
    }
    ancestors.remove(&canonical);
    Ok(())
}

fn identical_files(first: &Path, second: &Path) -> Result<bool> {
    if fs::metadata(first)?.len() != fs::metadata(second)?.len() { return Ok(false); }
    if first.canonicalize()? == second.canonicalize()? { return Ok(true); }
    let mut first = fs::File::open(first)?;
    let mut second = fs::File::open(second)?;
    let mut left = [0u8; 8_192];
    let mut right = [0u8; 8_192];
    loop {
        let left_count = first.read(&mut left)?;
        let right_count = second.read(&mut right)?;
        if left_count != right_count || left[..left_count] != right[..right_count] { return Ok(false); }
        if left_count == 0 { return Ok(true); }
    }
}
