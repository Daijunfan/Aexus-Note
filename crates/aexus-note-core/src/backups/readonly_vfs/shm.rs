//! Native WAL locks and read-only SHM mappings, with deletion disabled.
use std::{ffi::{c_int, c_void}, ptr};
use rusqlite::ffi;
use super::{parts, source_permissions_safe};

pub(super) unsafe extern "C" fn map(
    file: *mut ffi::sqlite3_file, page: c_int, size: c_int,
    _extend: c_int, output: *mut *mut c_void,
) -> c_int {
    // SAFETY: SQLite supplies the live wrapper and a writable output pointer.
    // readonly_shm=1 is checked at xOpen. Never extend an existing SHM file.
    unsafe {
        if output.is_null() { return ffi::SQLITE_MISUSE; }
        *output = ptr::null_mut();
        if !source_permissions_safe() { return ffi::SQLITE_PERM; }
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_IOERR_SHMMAP; };
        let Some(callback) = methods.xShmMap.filter(|_| methods.iVersion >= 2)
            else { return ffi::SQLITE_IOERR_SHMMAP; };
        let status = callback(inner, page, size, 0, output);
        if status == ffi::SQLITE_OK {
            if (*output).is_null() { return ffi::SQLITE_IOERR_SHMSIZE; }
            // A native VFS may reuse an existing writable process-local SHM
            // mapping. SQLite must still set WAL_SHM_RDONLY and never write a
            // read mark through our pointer. Preserve native CANTINIT errors
            // so SQLite itself performs its normal locked read-only recovery.
            return ffi::SQLITE_READONLY;
        }
        status
    }
}

pub(super) unsafe extern "C" fn lock(
    file: *mut ffi::sqlite3_file, offset: c_int, count: c_int, flags: c_int,
) -> c_int {
    // SAFETY: Preserve the native lock protocol and every native error.
    unsafe {
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_IOERR_SHMLOCK; };
        methods.xShmLock.filter(|_| methods.iVersion >= 2)
            .map_or(ffi::SQLITE_IOERR_SHMLOCK, |callback| callback(inner, offset, count, flags))
    }
}

pub(super) unsafe extern "C" fn barrier(file: *mut ffi::sqlite3_file) {
    // SAFETY: Main-file open rejects native VFSes without this callback.
    unsafe {
        let Some((inner, methods)) = parts(file) else { return; };
        if let Some(callback) = methods.xShmBarrier.filter(|_| methods.iVersion >= 2) {
            callback(inner);
        }
    }
}

pub(super) unsafe extern "C" fn unmap(
    file: *mut ffi::sqlite3_file, _delete: c_int,
) -> c_int {
    // SAFETY: Native unmap releases its own mappings and locks. Passing zero
    // is essential: Unix and Windows can delete SHM without VFS.xDelete.
    unsafe {
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_IOERR_SHMMAP; };
        methods.xShmUnmap.filter(|_| methods.iVersion >= 2)
            .map_or(ffi::SQLITE_OK, |callback| callback(inner, 0))
    }
}

#[cfg(windows)]
pub(super) unsafe fn pin(filename: *const std::ffi::c_char) -> std::io::Result<std::fs::File> {
    use std::{ffi::CStr, fs, io, os::windows::fs::{MetadataExt, OpenOptionsExt}, path::PathBuf};
    // Win32's native readonly_shm open uses OPEN_ALWAYS. An OPEN_EXISTING
    // handle that denies FILE_SHARE_DELETE pins the real pathname first.
    // OPEN_REPARSE_POINT prevents following a replaceable link masquerading
    // as the SHM file. The source's parent path has already been canonicalized.
    // SAFETY: SQLite supplies its live, NUL-terminated native UTF-8 filename.
    let source = unsafe { CStr::from_ptr(filename) }.to_str()
        .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
    let mut path = PathBuf::from(source).into_os_string();
    path.push("-shm");
    let path = PathBuf::from(path);
    const REPARSE_POINT: u32 = 0x0000_0400;
    const OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const SHARE_READ_WRITE: u32 = 0x0000_0001 | 0x0000_0002;
    let invalid = || io::Error::new(io::ErrorKind::InvalidInput,
        "Source SHM must remain the same regular file without a reparse point");
    let before = fs::symlink_metadata(&path)?;
    if !before.is_file() || before.file_attributes() & REPARSE_POINT != 0 { return Err(invalid()); }
    let pin = fs::OpenOptions::new().read(true).share_mode(SHARE_READ_WRITE)
        .custom_flags(OPEN_REPARSE_POINT).open(&path)?;
    let opened = pin.metadata()?;
    let after = fs::symlink_metadata(&path)?;
    if !opened.is_file() || !after.is_file()
        || (opened.file_attributes() | after.file_attributes()) & REPARSE_POINT != 0 {
        return Err(invalid());
    }
    let held = same_file::Handle::from_file(pin.try_clone()?)?;
    let named = same_file::Handle::from_path(&path)?;
    if held != named { return Err(invalid()); }
    Ok(pin)
}
