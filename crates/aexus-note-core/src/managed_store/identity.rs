//! Validate the final path component. The caller checks its managed parent
//! directory and compares the identity again before destructive maintenance.
use crate::{Error, Result};
use std::path::Path;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[cfg_attr(windows, repr(C))]
pub(crate) struct FileId {
    volume: u64,
    #[cfg(unix)]
    index: u64,
    #[cfg(windows)]
    index: [u8; 16],
}

fn invalid_file() -> Error {
    Error::Message("Managed storage requires a regular file with one link and no reparse point".into())
}

#[cfg(unix)]
pub(crate) fn entry_id_from_metadata(metadata: &std::fs::Metadata) -> FileId {
    use std::os::unix::fs::MetadataExt;
    FileId { volume: metadata.dev(), index: metadata.ino() }
}

#[cfg(unix)]
pub(crate) fn entry_id(path: &Path, expect_dir: bool) -> std::io::Result<FileId> {
    let metadata = std::fs::symlink_metadata(path)?;
    if metadata.file_type().is_symlink() || metadata.is_dir() != expect_dir {
        return Err(std::io::Error::other("Entry type changed or is a symlink"));
    }
    Ok(entry_id_from_metadata(&metadata))
}

#[cfg(unix)]
pub(crate) fn opened_entry_id(file: &std::fs::File) -> std::io::Result<FileId> {
    Ok(entry_id_from_metadata(&file.metadata()?))
}

#[cfg(unix)]
pub(super) fn file_id(path: &Path) -> Result<FileId> {
    // lstat rejects a symlink without following it. Opening and then closing
    // another descriptor could release SQLite's process-owned POSIX locks.
    unix_identity(&std::fs::symlink_metadata(path)?)
}

#[cfg(unix)]
pub(super) fn opened_id(file: &std::fs::File) -> Result<FileId> {
    unix_identity(&file.metadata()?)
}

#[cfg(unix)]
fn unix_identity(metadata: &std::fs::Metadata) -> Result<FileId> {
    use std::os::unix::fs::MetadataExt;
    if !metadata.is_file() || metadata.nlink() != 1 {
        return Err(invalid_file());
    }
    Ok(entry_id_from_metadata(metadata))
}

#[cfg(windows)]
pub(crate) fn entry_id(path: &Path, expect_dir: bool) -> std::io::Result<FileId> {
    use std::fs::OpenOptions;
    use std::os::windows::fs::OpenOptionsExt;

    const FILE_READ_ATTRIBUTES: u32 = 0x0080;
    const FILE_SHARE_ALL: u32 = 0x0001 | 0x0002 | 0x0004;
    const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x0200_0000;

    let mut flags = FILE_FLAG_OPEN_REPARSE_POINT;
    if expect_dir {
        flags |= FILE_FLAG_BACKUP_SEMANTICS;
    }
    // Open briefly to query the value-type volume/file ID and drop the handle
    // immediately so later deletes or renames never hit ERROR_SHARING_VIOLATION.
    let file = OpenOptions::new()
        .access_mode(FILE_READ_ATTRIBUTES)
        .share_mode(FILE_SHARE_ALL)
        .custom_flags(flags)
        .open(path)?;
    windows::inspect_entry(&file, expect_dir)
}

#[cfg(windows)]
pub(crate) fn opened_entry_id(file: &std::fs::File) -> std::io::Result<FileId> {
    windows::inspect_entry(file, false)
}

#[cfg(windows)]
pub(super) fn file_id(path: &Path) -> Result<FileId> {
    use std::fs::{self, OpenOptions};
    use std::os::windows::fs::{MetadataExt, OpenOptionsExt};

    const FILE_READ_ATTRIBUTES: u32 = 0x0080;
    const FILE_SHARE_READ_WRITE: u32 = 0x0001 | 0x0002;
    const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0400;

    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
        return Err(invalid_file());
    }
    // Open only an existing entry. Inspect the entry itself even if it was
    // replaced after the metadata check, and deny rename during both queries.
    let file = OpenOptions::new()
        .access_mode(FILE_READ_ATTRIBUTES)
        .share_mode(FILE_SHARE_READ_WRITE)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)?;
    opened_id(&file)
}

#[cfg(windows)]
pub(super) fn opened_id(file: &std::fs::File) -> Result<FileId> {
    windows::inspect(file)
}

#[cfg(windows)]
mod windows {
    use super::{invalid_file, FileId, Result};
    use std::{ffi::c_void, fs::File, io, mem::size_of, os::windows::io::{AsRawHandle, RawHandle}, ptr};

    const FILE_TYPE_DISK: u32 = 1;
    const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x0010;
    const DEVICE_OR_REPARSE: u32 = 0x0040 | 0x0400;
    const DIRECTORY_OR_DEVICE_OR_REPARSE: u32 = FILE_ATTRIBUTE_DIRECTORY | DEVICE_OR_REPARSE;
    const FILE_ID_INFO: i32 = 0x12;

    // BY_HANDLE_FILE_INFORMATION. Each FILETIME consists of two DWORDs
    // with DWORD alignment, including on 64-bit Windows.
    #[repr(C)]
    #[derive(Default)]
    struct FileInformation {
        attributes: u32,
        _times: [[u32; 2]; 3],
        volume_serial: u32,
        _size_high_low: [u32; 2],
        links: u32,
        index_high_low: [u32; 2],
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        #[link_name = "GetFileType"]
        fn file_type(handle: RawHandle) -> u32;
        #[link_name = "GetFileInformationByHandle"]
        fn information(handle: RawHandle, output: *mut FileInformation) -> i32;
        #[link_name = "GetFileInformationByHandleEx"]
        fn information_ex(handle: RawHandle, class: i32, output: *mut c_void, size: u32) -> i32;
    }

    fn read_file_id(handle: RawHandle, basic: &FileInformation) -> io::Result<FileId> {
        // Prefer full 128-bit FILE_ID_INFO (NTFS/ReFS); fall back to 64-bit
        // BY_HANDLE_FILE_INFORMATION on FAT32/exFAT/SMB volumes that lack FileIdInfo.
        let mut id = FileId { volume: 0, index: [0; 16] };
        // SAFETY: Windows FileId has the FILE_ID_INFO layout (ULONGLONG
        // followed by 16 bytes). The buffer is writable for exactly its size.
        let success = unsafe {
            information_ex(handle, FILE_ID_INFO, ptr::from_mut(&mut id).cast(), size_of::<FileId>() as u32)
        };
        if success == 0 {
            let error = io::Error::last_os_error();
            match error.raw_os_error() {
                Some(1 | 50 | 87) => {
                    let mut fallback = [0u8; 16];
                    fallback[0..4].copy_from_slice(&basic.index_high_low[1].to_le_bytes());
                    fallback[4..8].copy_from_slice(&basic.index_high_low[0].to_le_bytes());
                    return Ok(FileId { volume: u64::from(basic.volume_serial), index: fallback });
                }
                _ => return Err(error),
            }
        }
        Ok(id)
    }

    pub(super) fn inspect_entry(file: &File, expect_dir: bool) -> io::Result<FileId> {
        let handle = file.as_raw_handle();
        // SAFETY: The caller owns the open file for this entire synchronous
        // call. The queries do not close, retain, or mutate the handle.
        if unsafe { file_type(handle) } != FILE_TYPE_DISK {
            return Err(io::Error::other("Cleanup target is not a disk entry"));
        }
        let mut basic = FileInformation::default();
        // SAFETY: The writable output matches BY_HANDLE_FILE_INFORMATION.
        if unsafe { information(handle, &mut basic) } == 0 {
            return Err(io::Error::last_os_error());
        }
        let is_dir = basic.attributes & FILE_ATTRIBUTE_DIRECTORY != 0;
        if basic.attributes & DEVICE_OR_REPARSE != 0 || is_dir != expect_dir {
            return Err(io::Error::other("Entry type changed or is a reparse point"));
        }
        read_file_id(handle, &basic)
    }

    pub(super) fn inspect(file: &File) -> Result<FileId> {
        let handle = file.as_raw_handle();
        // SAFETY: The caller owns the open file for this entire synchronous
        // call. The queries do not close, retain, or mutate the handle.
        if unsafe { file_type(handle) } != FILE_TYPE_DISK {
            return Err(invalid_file());
        }
        let mut basic = FileInformation::default();
        // SAFETY: The writable output matches BY_HANDLE_FILE_INFORMATION.
        if unsafe { information(handle, &mut basic) } == 0 {
            return Err(io::Error::last_os_error().into());
        }
        if basic.links != 1 || basic.attributes & DIRECTORY_OR_DEVICE_OR_REPARSE != 0 {
            return Err(invalid_file());
        }
        read_file_id(handle, &basic).map_err(Into::into)
    }
}
