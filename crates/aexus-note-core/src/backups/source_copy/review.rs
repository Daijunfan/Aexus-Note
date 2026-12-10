//! Bind an isolated import to the selected file, including the handle used
//! for reading. Legacy CLI import and bundle restore retain their own policy.
use std::path::{Path, PathBuf};

use super::{changed, copy_closed, guard, layout, sqlite, Layout};
use crate::{ImportFileId, Result};

pub(in crate::backups) struct ReviewedSource {
    selected: PathBuf,
    canonical: PathBuf,
    id: ImportFileId,
}

impl ReviewedSource {
    pub(in crate::backups) fn new(path: &Path) -> Result<Self> {
        let selected = path.to_path_buf();
        let id = ImportFileId::read(path)?;
        let canonical = path.canonicalize()?;
        let source = Self { selected, canonical, id };
        source.verify()?;
        Ok(source)
    }

    pub(in crate::backups) fn path(&self) -> &Path { &self.canonical }

    pub(in crate::backups) fn id(&self) -> &ImportFileId { &self.id }

    pub(in crate::backups) fn verify(&self) -> Result<()> {
        if ImportFileId::read(&self.selected)? != self.id
            || self.selected.canonicalize()? != self.canonical
            || ImportFileId::read(self.path())? != self.id {
            return Err(changed());
        }
        Ok(())
    }

    pub(in crate::backups) fn snapshot(&self, destination: &Path) -> Result<()> {
        self.verify()?;
        match layout(self.path())? {
            Layout::Closed => copy_closed(self.path(), destination, Some(self.id()))?,
            Layout::Wal => self.copy_live(destination)?,
        }
        self.verify()
    }

    fn copy_live(&self, destination: &Path) -> Result<()> {
        // Capture the main and coordination files as one set. WAL contents
        // may legitimately advance while SQLite holds the read transaction.
        let wal = guard::sidecar(self.path(), "-wal");
        let shm = guard::sidecar(self.path(), "-shm");
        let wal_id = ImportFileId::read(&wal)?;
        let shm_id = ImportFileId::read(&shm)?;
        #[cfg(windows)]
        let _pins = [
            pin(self.path(), self.id())?,
            pin(&wal, &wal_id)?,
            pin(&shm, &shm_id)?,
        ];
        self.verify()?;
        let conn = sqlite::source(self.path())?;
        let verify = || -> Result<()> {
            self.verify()?;
            if !matches!(layout(self.path())?, Layout::Wal)
                || ImportFileId::read(&wal)? != wal_id || ImportFileId::read(&shm)? != shm_id {
                return Err(changed());
            }
            #[cfg(unix)]
            {
                // The native unix VFS compares its actual open inode to its
                // filename. No duplicate descriptor may disturb SQLite locks.
                let mut moved = -1;
                conn.file_control(rusqlite::DEFAULT_NAME, rusqlite::FileControl::HasMoved(&mut moved))?;
                if moved != 0 { return Err(changed()); }
            }
            self.verify()
        };
        verify()?;
        super::super::copy_to_file(&conn, destination)?;
        verify()
    }
}

#[cfg(windows)]
fn pin(path: &Path, expected: &ImportFileId) -> Result<std::fs::File> {
    use std::os::windows::fs::OpenOptionsExt;
    const SHARE_READ_WRITE: u32 = 0x0001 | 0x0002;
    const OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    // An OPEN_EXISTING handle without FILE_SHARE_DELETE prevents a rename
    // between verification and SQLite's native open. It outlives that connection.
    let file = std::fs::OpenOptions::new().read(true).share_mode(SHARE_READ_WRITE)
        .custom_flags(OPEN_REPARSE_POINT).open(path)?;
    if &ImportFileId::from_file(&file)? != expected { return Err(changed()); }
    Ok(file)
}
