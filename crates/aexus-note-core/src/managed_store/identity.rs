//! Validate the final path component. The caller checks its managed parent
//! directory and compares the identity again before destructive maintenance.
use crate::{Error, Result};
use std::path::Path;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[cfg_attr(windows, repr(C))]
pub(super) struct FileId {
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
    Ok(FileId { volume: metadata.dev(), index: metadata.ino() })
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
    const DIRECTORY_OR_DEVICE_OR_REPARSE: u32 = 0x0010 | 0x0040 | 0x0400;
    const FILE_ID_INFO: i32 = 0x12;

    // BY_HANDLE_FILE_INFORMATION. Each FILETIME consists of two DWORDs
    // with DWORD alignment, including on 64-bit Windows.
    #[repr(C)]
    #[derive(Default)]
    struct FileInformation {
        attributes: u32,
        _times: [[u32; 2]; 3],
        _volume_serial: u32,
        _size_high_low: [u32; 2],
        links: u32,
        _index_high_low: [u32; 2],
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

        // ReFS can have colliding 64-bit indexes. Require the full FILE_ID_INFO
        // on all managed Windows volumes, failing closed if unavailable.
        let mut id = FileId { volume: 0, index: [0; 16] };
        // SAFETY: Windows FileId has the FILE_ID_INFO layout (ULONGLONG
        // followed by 16 bytes). The buffer is writable for exactly its size.
        let success = unsafe {
            information_ex(handle, FILE_ID_INFO, ptr::from_mut(&mut id).cast(), size_of::<FileId>() as u32)
        };
        if success == 0 {
            return Err(io::Error::last_os_error().into());
        }
        Ok(id)
    }
}
