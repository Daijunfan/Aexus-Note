//! Private workspace allocation. Never rename over, replace, or reuse an existing directory.
use std::{fs, path::{Component, Path, PathBuf}};

use rusqlite::Connection;

use super::super::{files, guard, source_copy::ReviewedSource};
use crate::{managed_store::identity, util, Error, Result};

pub(super) struct Layout {
    pub(super) source: ReviewedSource,
    pub(super) attachments: PathBuf,
    pub(super) directory: PathBuf,
    identity: identity::FileId,
    keep: bool,
}

impl Layout {
    pub(super) fn allocate(conn: &Connection, source: &Path, managed: &Path) -> Result<Self> {
        if !conn.is_autocommit() {
            return Err(Error::Message("Isolated import requires its own transaction boundary".into()));
        }
        if !source.is_absolute() || !managed.is_absolute()
            || managed.components().any(|part| matches!(part, Component::ParentDir)) {
            return Err(Error::Message("Isolated import requires absolute source and managed root paths".into()));
        }
        // A hard-linked main file may have its WAL under a different name.
        // Retain the selected identity through staging and host publication.
        let source = ReviewedSource::new(source)?;
        let parent = source.path().parent()
            .ok_or_else(|| Error::Message("SQLite source has no parent directory".into()))?;
        let attachments = parent.join("Attachments");
        guard::import(conn, source.path(), &attachments)?;
        let root = files::absolute(managed)?;
        if root.parent().is_none() || root == parent || root.starts_with(files::absolute(&attachments)?) {
            return Err(Error::Message("Managed import root overlaps the source database or its attachments".into()));
        }
        if let Some(current) = files::attachment_root(conn)? {
            if root.starts_with(files::absolute(&current)?) {
                return Err(Error::Message("Managed import root overlaps the active workspace attachment directory".into()));
            }
        }
        if let Some(current) = conn.path().filter(|value| !value.is_empty() && *value != ":memory:") {
            if files::absolute(Path::new(current))?.parent() == Some(root.as_path()) {
                return Err(Error::Message("Use a separate managed root outside the active database directory".into()));
            }
        }
        fs::create_dir_all(&root)?;
        if root.canonicalize()? != root || !root.is_dir() {
            return Err(Error::Message("Managed import root changed while preparing the workspace".into()));
        }
        let directory = root.join(format!("Imported-{}", util::new_id()));
        let mut builder = fs::DirBuilder::new();
        builder.recursive(false);
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.create(&directory)?;
        let identity = identity::entry_id(&directory, true).map_err(|error| {
            // No data has been staged yet. Never recurse without identity.
            let mut failure = Error::Io(error);
            if let Err(cleanup) = fs::remove_dir(&directory) {
                failure = failure.with_recovery_warnings(vec![format!(
                    "Unable to remove empty import directory at {}: {cleanup}", directory.display(),
                )]);
            }
            failure
        })?;
        Ok(Self { source, attachments, directory, identity, keep: false })
    }

    pub(super) fn retain(mut self) { self.keep = true; }

    fn discard(&self) -> std::io::Result<()> {
        // The native selector may have been pending while another process
        // changed this pathname. Only the originally allocated tree is ours.
        if self.directory.canonicalize()? != self.directory
            || identity::entry_id(&self.directory, true)? != self.identity {
            return Err(std::io::Error::other("The import directory changed; preserving it"));
        }
        fs::remove_dir_all(&self.directory)
    }

    pub(super) fn abort(mut self, error: Error) -> Error {
        self.keep = true;
        match self.discard() {
            Ok(()) => error,
            Err(cleanup) if cleanup.kind() == std::io::ErrorKind::NotFound => error,
            Err(cleanup) => error.with_recovery_warnings(vec![format!(
                "Unable to remove incomplete import at {}: {cleanup}", self.directory.display(),
            )]),
        }
    }
}

impl Drop for Layout {
    fn drop(&mut self) {
        if !self.keep {
            let _ = self.discard();
        }
    }
}
