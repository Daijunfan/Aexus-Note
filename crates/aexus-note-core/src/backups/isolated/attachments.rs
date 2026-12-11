//! Copy only recorded asset references. An unrelated sibling file is never imported.
use std::{collections::HashMap, fs, io::Read, path::Path};

use rusqlite::{Connection, TransactionBehavior};
use same_file::Handle;

use super::super::files;
use crate::{util, Error, Result};

mod records;

pub(super) fn copy(conn: &mut Connection, source: &Path, destination: &Path) -> Result<usize> {
    fs::create_dir(destination)?;
    let mut copies = Copies { source, destination, assigned: HashMap::new(), count: 0 };
    let transaction = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    records::copy(&transaction, &mut copies)?;
    files::validate_references(&transaction, destination)?;
    transaction.commit()?;
    Ok(copies.count)
}

struct Copies<'a> {
    source: &'a Path,
    destination: &'a Path,
    assigned: HashMap<String, String>,
    count: usize,
}

impl Copies<'_> {
    fn place(&mut self, stored: &str, filename: &str, size: i64) -> Result<Option<String>> {
        if stored.trim() != stored {
            return Err(Error::Message("Attachment reference contains ambiguous surrounding whitespace".into()));
        }
        let relative = files::normalized(stored)?;
        if self.assigned.is_empty() { ensure_entry(self.source, true)?; }
        let previous = self.assigned.get(&relative);
        // A case-insensitive destination may also collide on distinct source
        // names. Read those from their own source, never from the other record.
        let occupied = self.destination.join(&relative).try_exists()?;
        let target = if previous.is_some() || occupied {
            let leaf = relative.rsplit('/').next().unwrap_or(&relative);
            format!(".imported-{}/{leaf}", util::new_id())
        } else {
            relative.clone()
        };
        if let Some(first) = previous {
            // Legacy databases can share a physical path across owners. Duplicate
            // the already verified snapshot so retiring either record is safe.
            copy_one(self.destination, self.destination, first, &target, None)?;
        } else {
            copy_one(self.source, self.destination, &relative, &target, None)?;
        }
        validate_file(self.destination, &target, filename, size)?;
        let replacement = (target != relative).then(|| format!("Attachments/{target}"));
        self.assigned.entry(relative).or_insert(target);
        self.count += 1;
        Ok(replacement)
    }

    fn place_cover(&mut self, stored: &str, ext: &str) -> Result<Option<String>> {
        let relative = files::normalized(stored)?;
        if self.assigned.is_empty() { ensure_entry(self.source, true)?; }
        let previous = self.assigned.get(&relative);
        let occupied = self.destination.join(&relative).try_exists()?;
        // Keep relocated covers as a single leaf segment directly inside Attachments/Covers/.
        let target = if previous.is_some() || occupied {
            format!("Covers/{}.{ext}", util::new_id())
        } else {
            relative.clone()
        };
        let limit = Some(files::MAX_PAGE_COVER_BYTES);
        if let Some(first) = previous {
            copy_one(self.destination, self.destination, first, &target, limit)?;
        } else {
            copy_one(self.source, self.destination, &relative, &target, limit)?;
        }
        let copied_path = files::checked_file(self.destination, Path::new(&target))?;
        if fs::metadata(copied_path)?.len() > files::MAX_PAGE_COVER_BYTES {
            return Err(Error::Message(format!("Imported page cover exceeds size limit: {relative}")));
        }
        let replacement = (target != relative).then(|| format!("Attachments/{target}"));
        self.assigned.entry(relative).or_insert(target);
        self.count += 1;
        Ok(replacement)
    }
}

fn ensure_entry(path: &Path, directory: bool) -> Result<()> {
    let entry = fs::symlink_metadata(path)?;
    #[cfg(windows)]
    let link = {
        use std::os::windows::fs::MetadataExt;
        const REPARSE_POINT: u32 = 0x0000_0400;
        entry.file_attributes() & REPARSE_POINT != 0
    };
    #[cfg(not(windows))]
    let link = entry.file_type().is_symlink();
    if link || (directory && !entry.is_dir()) || (!directory && !entry.is_file()) {
        return Err(Error::Message(format!("Unsafe attachment source: {}", path.display())));
    }
    Ok(())
}

fn copy_one(root: &Path, destination: &Path, relative: &str, output_name: &str, max_bytes: Option<u64>) -> Result<()> {
    let mut physical = root.to_path_buf();
    let mut names = relative.split('/').peekable();
    while let Some(name) = names.next() {
        physical.push(name);
        ensure_entry(&physical, names.peek().is_some())?;
    }
    // An in-tree hard link may still alias a database or another workspace.
    crate::managed_store::check_import_file(&physical)?;
    let checked = files::checked_file(root, Path::new(relative))?;
    let mut source = Handle::from_file(fs::File::open(&checked)?)?;
    let before = source.as_file().metadata()?;
    if source != Handle::from_path(&physical)? || !before.is_file() {
        return Err(Error::Message(format!("Attachment source changed: {relative}")));
    }
    if max_bytes.is_some_and(|limit| before.len() > limit) {
        return Err(Error::Message(format!("Imported page cover exceeds size limit: {relative}")));
    }
    let target = destination.join(output_name);
    let parent = target.parent().ok_or_else(|| Error::Message("Attachment has no parent".into()))?;
    fs::create_dir_all(parent)?;
    if !parent.canonicalize()?.starts_with(destination.canonicalize()?) {
        return Err(Error::Message("Attachment destination leaves the isolated workspace".into()));
    }
    let mut output = fs::OpenOptions::new().write(true).create_new(true).open(&target)?;
    let copied = if let Some(limit) = max_bytes {
        let written = std::io::copy(&mut source.as_file_mut().take(limit + 1), &mut output)?;
        if written > limit {
            return Err(Error::Message(format!("Imported page cover exceeds size limit: {relative}")));
        }
        written
    } else {
        std::io::copy(source.as_file_mut(), &mut output)?
    };
    output.sync_all()?;
    let after = source.as_file().metadata()?;
    if copied != before.len() || copied != after.len() || before.modified()? != after.modified()?
        || source != Handle::from_path(&physical)? {
        return Err(Error::Message(format!("Attachment changed during import: {relative}")));
    }
    Ok(())
}

fn validate_file(root: &Path, relative: &str, filename: &str, size: i64) -> Result<()> {
    if filename.trim().is_empty() || matches!(filename, "." | "..") || filename.contains(['/', '\\', '\0', ':']) {
        return Err(Error::Message("Imported attachment has an unsafe filename".into()));
    }
    let path = files::checked_file(root, Path::new(relative))?;
    if u64::try_from(size).ok() != Some(fs::metadata(path)?.len()) {
        return Err(Error::Message(format!("Imported attachment size does not match its record: {relative}")));
    }
    Ok(())
}
