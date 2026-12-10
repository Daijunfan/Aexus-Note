//! Read-only file methods; locks and reads stay with SQLite's native VFS.
use std::{ffi::{c_int, c_void}, ptr};
use rusqlite::ffi;
use super::{parts, shm, SourceFile};

pub(super) static METHODS: ffi::sqlite3_io_methods = ffi::sqlite3_io_methods {
    iVersion: 3,
    xClose: Some(close), xRead: Some(read), xWrite: Some(deny_write),
    xTruncate: Some(deny_truncate), xSync: Some(deny_sync),
    xFileSize: Some(file_size), xLock: Some(lock), xUnlock: Some(unlock),
    xCheckReservedLock: Some(check_reserved), xFileControl: Some(file_control),
    xSectorSize: Some(sector_size), xDeviceCharacteristics: Some(characteristics),
    xShmMap: Some(shm::map), xShmLock: Some(shm::lock),
    xShmBarrier: Some(shm::barrier), xShmUnmap: Some(shm::unmap),
    xFetch: Some(fetch), xUnfetch: Some(unfetch),
};

pub(super) unsafe extern "C" fn close(file: *mut ffi::sqlite3_file) -> c_int {
    // SAFETY: Move the wrapper's owned resources out exactly once, clear the
    // SQLite-visible method pointer, close native mappings/handle before free,
    // and only then release the Windows pathname-protection handle.
    unsafe {
        if file.is_null() { return ffi::SQLITE_MISUSE; }
        let state = ptr::replace(file.cast::<SourceFile>(), SourceFile::empty());
        let inner = state.inner;
        if inner.is_null() { return ffi::SQLITE_OK; }
        let methods = (*inner).pMethods.as_ref();
        let unmap = methods.filter(|methods| methods.iVersion >= 2)
            .and_then(|methods| methods.xShmUnmap)
            .map_or(ffi::SQLITE_OK, |callback| callback(inner, 0));
        let status = methods.and_then(|methods| methods.xClose)
            .map_or(ffi::SQLITE_OK, |callback| callback(inner));
        ffi::sqlite3_free(inner.cast());
        if status != ffi::SQLITE_OK { status } else { unmap }
    }
}

// Native methods receive their original file allocation, not our outer object.
// No callback allocates Rust-owned memory or panics across the C ABI.
macro_rules! forward {
    ($name:ident, $field:ident, ($($arg:ident: $ty:ty),*) -> $ret:ty, $fallback:expr) => {
        unsafe extern "C" fn $name(file: *mut ffi::sqlite3_file, $($arg: $ty),*) -> $ret {
            // SAFETY: SQLite supplies a live SourceFile; parts is borrowed only
            // during this callback and the native ABI is preserved exactly.
            unsafe {
                let Some((inner, methods)) = parts(file) else { return $fallback; };
                let Some(callback) = methods.$field else { return $fallback; };
                callback(inner, $($arg),*)
            }
        }
    };
}

forward!(read, xRead,
    (buffer: *mut c_void, length: c_int, offset: ffi::sqlite3_int64) -> c_int, ffi::SQLITE_IOERR_READ);
forward!(file_size, xFileSize, (size: *mut ffi::sqlite3_int64) -> c_int, ffi::SQLITE_IOERR_FSTAT);
forward!(lock, xLock, (level: c_int) -> c_int, ffi::SQLITE_IOERR_LOCK);
forward!(unlock, xUnlock, (level: c_int) -> c_int, ffi::SQLITE_IOERR_UNLOCK);
forward!(check_reserved, xCheckReservedLock,
    (reserved: *mut c_int) -> c_int, ffi::SQLITE_IOERR_CHECKRESERVEDLOCK);

unsafe extern "C" fn deny_write(
    _file: *mut ffi::sqlite3_file, _data: *const c_void,
    _length: c_int, _offset: ffi::sqlite3_int64,
) -> c_int { ffi::SQLITE_READONLY }

unsafe extern "C" fn deny_truncate(
    _file: *mut ffi::sqlite3_file, _size: ffi::sqlite3_int64,
) -> c_int { ffi::SQLITE_READONLY }

unsafe extern "C" fn deny_sync(_file: *mut ffi::sqlite3_file, _flags: c_int) -> c_int {
    ffi::SQLITE_READONLY
}

unsafe extern "C" fn file_control(
    file: *mut ffi::sqlite3_file, operation: c_int, argument: *mut c_void,
) -> c_int {
    // SAFETY: Control argument types are fixed by SQLite's public operation
    // constants. Never expose an unwrapped native file/VFS or mutable OS handle.
    unsafe {
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_NOTFOUND; };
        match operation {
            ffi::SQLITE_FCNTL_FILE_POINTER => {
                if argument.is_null() { return ffi::SQLITE_MISUSE; }
                *argument.cast::<*mut ffi::sqlite3_file>() = file;
                return ffi::SQLITE_OK;
            }
            ffi::SQLITE_FCNTL_VFS_POINTER => {
                if argument.is_null() { return ffi::SQLITE_MISUSE; }
                *argument.cast::<*mut ffi::sqlite3_vfs>() = (*file.cast::<SourceFile>()).owner_vfs;
                return ffi::SQLITE_OK;
            }
            ffi::SQLITE_FCNTL_SIZE_HINT | ffi::SQLITE_FCNTL_OVERWRITE
            | ffi::SQLITE_FCNTL_SYNC | ffi::SQLITE_FCNTL_BEGIN_ATOMIC_WRITE
            | ffi::SQLITE_FCNTL_COMMIT_ATOMIC_WRITE | ffi::SQLITE_FCNTL_ROLLBACK_ATOMIC_WRITE
            | ffi::SQLITE_FCNTL_WIN32_SET_HANDLE => return ffi::SQLITE_READONLY,
            ffi::SQLITE_FCNTL_LOCKSTATE | ffi::SQLITE_FCNTL_LAST_ERRNO
            | ffi::SQLITE_FCNTL_VFSNAME | ffi::SQLITE_FCNTL_HAS_MOVED
            | ffi::SQLITE_FCNTL_LOCK_TIMEOUT | ffi::SQLITE_FCNTL_BUSYHANDLER
            | ffi::SQLITE_FCNTL_PERSIST_WAL | ffi::SQLITE_FCNTL_POWERSAFE_OVERWRITE
            | ffi::SQLITE_FCNTL_MMAP_SIZE | ffi::SQLITE_FCNTL_WIN32_AV_RETRY
            | ffi::SQLITE_FCNTL_FILESTAT | ffi::SQLITE_FCNTL_EXTERNAL_READER
            | ffi::SQLITE_FCNTL_DATA_VERSION => {}
            _ => return ffi::SQLITE_NOTFOUND,
        }
        methods.xFileControl.map_or(ffi::SQLITE_NOTFOUND,
            |callback| callback(inner, operation, argument))
    }
}

unsafe extern "C" fn sector_size(file: *mut ffi::sqlite3_file) -> c_int {
    // SAFETY: Native device information is read through the live native handle.
    unsafe { parts(file).and_then(|(inner, methods)| methods.xSectorSize.map(|callback| callback(inner))).unwrap_or(512) }
}

unsafe extern "C" fn characteristics(file: *mut ffi::sqlite3_file) -> c_int {
    // SAFETY: Keep native capabilities except immutable; source change detection
    // must remain enabled even if a future native VFS advertises that property.
    unsafe {
        parts(file).and_then(|(inner, methods)| methods.xDeviceCharacteristics.map(|callback| callback(inner)))
            .unwrap_or(0) & !ffi::SQLITE_IOCAP_IMMUTABLE
    }
}

unsafe extern "C" fn fetch(
    file: *mut ffi::sqlite3_file, offset: ffi::sqlite3_int64,
    length: c_int, output: *mut *mut c_void,
) -> c_int {
    // SAFETY: A null result tells SQLite to use xRead. Any native mapping comes
    // from a file opened with READONLY and keeps its native lifetime rules.
    unsafe {
        if output.is_null() { return ffi::SQLITE_MISUSE; }
        *output = ptr::null_mut();
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_IOERR_READ; };
        methods.xFetch.filter(|_| methods.iVersion >= 3)
            .map_or(ffi::SQLITE_OK, |callback| callback(inner, offset, length, output))
    }
}

unsafe extern "C" fn unfetch(
    file: *mut ffi::sqlite3_file, offset: ffi::sqlite3_int64, pointer: *mut c_void,
) -> c_int {
    // SAFETY: Return the exact native mapping to the method that owns it.
    unsafe {
        let Some((inner, methods)) = parts(file) else { return ffi::SQLITE_IOERR; };
        methods.xUnfetch.filter(|_| methods.iVersion >= 3)
            .map_or(ffi::SQLITE_OK, |callback| callback(inner, offset, pointer))
    }
}
