//! Forward native VFS services with the native descriptor, never our pAppData.
use std::{ffi::{c_char, c_int, c_void}, ptr};
use rusqlite::ffi;

pub(super) unsafe fn parent(proxy: *mut ffi::sqlite3_vfs) -> *mut ffi::sqlite3_vfs {
    // SAFETY: Our registered descriptor keeps its native VFS in pAppData.
    unsafe { proxy.as_ref().map_or(ptr::null_mut(), |vfs| vfs.pAppData.cast()) }
}

pub(super) unsafe extern "C" fn deny_delete(
    _proxy: *mut ffi::sqlite3_vfs, _name: *const c_char, _sync: c_int,
) -> c_int {
    // The VFS contract requires an IOERR-family failure for xDelete.
    ffi::SQLITE_IOERR_DELETE
}

// Each callback uses exactly the native callback's ABI and forwards SQLite's
// borrowed arguments unchanged. The native VFS is process-lived.
macro_rules! forward {
    ($name:ident, $field:ident, ($($arg:ident: $ty:ty),*) -> $ret:ty, $fallback:expr) => {
        pub(super) unsafe extern "C" fn $name(
            proxy: *mut ffi::sqlite3_vfs, $($arg: $ty),*
        ) -> $ret {
            // SAFETY: SQLite owns all callback arguments; parent is registered
            // for the process and must receive its own descriptor as argument.
            unsafe {
                let native = parent(proxy);
                let Some(vfs) = native.as_ref() else { return $fallback; };
                let Some(callback) = vfs.$field else { return $fallback; };
                callback(native, $($arg),*)
            }
        }
    };
}

forward!(access, xAccess,
    (name: *const c_char, flags: c_int, output: *mut c_int) -> c_int, ffi::SQLITE_IOERR_ACCESS);
forward!(full_pathname, xFullPathname,
    (name: *const c_char, length: c_int, output: *mut c_char) -> c_int, ffi::SQLITE_CANTOPEN);
forward!(dl_open, xDlOpen, (name: *const c_char) -> *mut c_void, ptr::null_mut());
type DlSymbol = Option<unsafe extern "C" fn(*mut ffi::sqlite3_vfs, *mut c_void, *const c_char)>;
pub(super) unsafe extern "C" fn dl_sym(
    proxy: *mut ffi::sqlite3_vfs, library: *mut c_void, name: *const c_char,
) -> DlSymbol {
    // SAFETY: Resolve through the native VFS and preserve its optional result.
    unsafe {
        let native = parent(proxy);
        let callback = native.as_ref()?.xDlSym?;
        callback(native, library, name)
    }
}
pub(super) unsafe extern "C" fn dl_close(proxy: *mut ffi::sqlite3_vfs, library: *mut c_void) {
    // SAFETY: Close a native library through the same native VFS that opened it.
    unsafe {
        let native = parent(proxy);
        if let Some(callback) = native.as_ref().and_then(|vfs| vfs.xDlClose) {
            callback(native, library);
        }
    }
}
forward!(randomness, xRandomness, (length: c_int, output: *mut c_char) -> c_int, 0);
forward!(sleep, xSleep, (microseconds: c_int) -> c_int, 0);
forward!(current_time, xCurrentTime, (output: *mut f64) -> c_int, ffi::SQLITE_ERROR);
forward!(current_time_i64, xCurrentTimeInt64,
    (output: *mut ffi::sqlite3_int64) -> c_int, ffi::SQLITE_ERROR);

pub(super) unsafe extern "C" fn dl_error(
    proxy: *mut ffi::sqlite3_vfs, length: c_int, output: *mut c_char,
) {
    // SAFETY: SQLite supplies an output buffer with the specified capacity.
    unsafe {
        if length > 0 && !output.is_null() { *output = 0; }
        let native = parent(proxy);
        if let Some(callback) = native.as_ref().and_then(|vfs| vfs.xDlError) {
            callback(native, length, output);
        }
    }
}

pub(super) unsafe extern "C" fn last_error(
    proxy: *mut ffi::sqlite3_vfs, length: c_int, output: *mut c_char,
) -> c_int {
    // SAFETY: SQLite supplies an output buffer with the specified capacity.
    unsafe {
        if length > 0 && !output.is_null() { *output = 0; }
        let native = parent(proxy);
        native.as_ref().and_then(|vfs| vfs.xGetLastError)
            .map_or(0, |callback| callback(native, length, output))
    }
}
