//! A source-only proxy of SQLite's native VFS; never registered as the default.
//! The registered descriptor lives for the process, as required by SQLite.
//! Source URIs must retain readonly_shm=1 and must not request immutable/nolock.
#![deny(unsafe_op_in_unsafe_fn)]
mod io;
mod shm;
mod vfs;

use std::{ffi::{c_char, c_int}, mem, ptr, sync::OnceLock};
use rusqlite::ffi;
use crate::{Error, Result};

const NAME: &str = "aexus-source-readonly-v1";
static REGISTERED: OnceLock<std::result::Result<(), String>> = OnceLock::new();

#[repr(C)]
struct SourceFile {
    _base: ffi::sqlite3_file,
    inner: *mut ffi::sqlite3_file,
    owner_vfs: *mut ffi::sqlite3_vfs,
    #[cfg(windows)]
    _shm_pin: Option<std::fs::File>,
}

impl SourceFile {
    fn empty() -> Self {
        Self {
            _base: ffi::sqlite3_file { pMethods: ptr::null() },
            inner: ptr::null_mut(),
            owner_vfs: ptr::null_mut(),
            #[cfg(windows)]
            _shm_pin: None,
        }
    }
}

pub(super) fn name() -> Result<&'static str> {
    if !source_permissions_safe() {
        return Err(Error::Message("Live SQLite sources cannot be opened as Unix root because the native VFS may change SHM ownership; use an unprivileged process or import a cleanly closed standalone file".into()));
    }
    match REGISTERED.get_or_init(register) {
        Ok(()) => Ok(NAME),
        Err(message) => Err(Error::Message(message.clone())),
    }
}

#[cfg(unix)]
unsafe extern "C" {
    fn geteuid() -> std::ffi::c_uint;
}

fn source_permissions_safe() -> bool {
    #[cfg(unix)]
    {
        // SAFETY: POSIX geteuid has no pointer arguments or filesystem effects.
        // SQLite's native SHM opener invokes fchown only for effective UID zero.
        unsafe { geteuid() != 0 }
    }
    #[cfg(not(unix))]
    { true }
}

fn register() -> std::result::Result<(), String> {
    // SAFETY: SQLite initializes and serializes its VFS registry internally.
    // Only this OnceLock publishes our descriptor; its backing allocation is
    // intentionally retained after a successful registration.
    unsafe {
        let status = ffi::sqlite3_initialize();
        if status != ffi::SQLITE_OK {
            return Err(format!("Cannot initialize source SQLite VFS: {status}"));
        }
        if !ffi::sqlite3_vfs_find(c"aexus-source-readonly-v1".as_ptr()).is_null() {
            return Err("The source SQLite VFS name is already registered".into());
        }
        #[cfg(windows)]
        let parent_name = c"win32";
        #[cfg(not(windows))]
        let parent_name = c"unix";
        let parent = ffi::sqlite3_vfs_find(parent_name.as_ptr());
        let Some(native) = parent.as_ref() else {
            return Err("SQLite native filesystem VFS is unavailable".into());
        };
        if native.iVersion < 2 || native.szOsFile < mem::size_of::<ffi::sqlite3_file>() as c_int
            || native.xOpen.is_none() || native.xAccess.is_none() || native.xFullPathname.is_none() {
            return Err("SQLite native filesystem VFS lacks required interfaces".into());
        }
        let size = c_int::try_from(mem::size_of::<SourceFile>())
            .map_err(|_| "Source SQLite file wrapper is too large".to_owned())?;
        let proxy = Box::new(ffi::sqlite3_vfs {
            iVersion: 2, szOsFile: size, mxPathname: native.mxPathname,
            pNext: ptr::null_mut(), zName: c"aexus-source-readonly-v1".as_ptr(),
            pAppData: parent.cast(), xOpen: Some(open), xDelete: Some(vfs::deny_delete),
            xAccess: Some(vfs::access), xFullPathname: Some(vfs::full_pathname),
            xDlOpen: Some(vfs::dl_open), xDlError: Some(vfs::dl_error),
            xDlSym: Some(vfs::dl_sym), xDlClose: Some(vfs::dl_close),
            xRandomness: Some(vfs::randomness), xSleep: Some(vfs::sleep),
            xCurrentTime: Some(vfs::current_time), xGetLastError: Some(vfs::last_error),
            xCurrentTimeInt64: Some(vfs::current_time_i64),
            xSetSystemCall: None, xGetSystemCall: None, xNextSystemCall: None,
        });
        let proxy = Box::into_raw(proxy);
        let status = ffi::sqlite3_vfs_register(proxy, 0);
        if status != ffi::SQLITE_OK {
            drop(Box::from_raw(proxy));
            return Err(format!("Cannot register source SQLite VFS: {status}"));
        }
    }
    Ok(())
}

/// The callback arguments and allocated file storage are owned by SQLite.
/// The native allocation is separately aligned by sqlite3_malloc64 and is
/// released only after the native xClose callback, including failed xOpen.
unsafe extern "C" fn open(
    proxy: *mut ffi::sqlite3_vfs, filename: *const c_char,
    file: *mut ffi::sqlite3_file, flags: c_int, out_flags: *mut c_int,
) -> c_int {
    // SAFETY: SQLite allocates at least szOsFile bytes with SQLite alignment.
    unsafe {
        if file.is_null() { return ffi::SQLITE_MISUSE; }
        ptr::write(file.cast::<SourceFile>(), SourceFile::empty());
        if !source_permissions_safe() { return ffi::SQLITE_READONLY; }
        if filename.is_null() || flags & ffi::SQLITE_OPEN_DELETEONCLOSE != 0 {
            return ffi::SQLITE_CANTOPEN;
        }
        let parent = vfs::parent(proxy);
        let Some(native) = parent.as_ref() else { return ffi::SQLITE_CANTOPEN; };
        let Some(native_open) = native.xOpen else { return ffi::SQLITE_CANTOPEN; };
        let is_main = flags & ffi::SQLITE_OPEN_MAIN_DB != 0;
        if is_main && (ffi::sqlite3_uri_boolean(filename, c"readonly_shm".as_ptr(), 0) == 0
            || ffi::sqlite3_uri_boolean(filename, c"immutable".as_ptr(), 0) != 0
            || ffi::sqlite3_uri_boolean(filename, c"nolock".as_ptr(), 0) != 0) {
            return ffi::SQLITE_CANTOPEN;
        }
        #[cfg(windows)]
        let pin = if is_main {
            match shm::pin(filename) {
                Ok(file) => Some(file),
                Err(_) => return ffi::SQLITE_CANTOPEN,
            }
        } else { None };
        let inner = ffi::sqlite3_malloc64(native.szOsFile as u64).cast::<ffi::sqlite3_file>();
        if inner.is_null() { return ffi::SQLITE_NOMEM; }
        ptr::write_bytes(inner.cast::<u8>(), 0, native.szOsFile as usize);
        ptr::write(file.cast::<SourceFile>(), SourceFile {
            _base: ffi::sqlite3_file { pMethods: ptr::null() }, inner, owner_vfs: proxy,
            #[cfg(windows)]
            _shm_pin: pin,
        });
        let readonly = (flags & !(ffi::SQLITE_OPEN_READWRITE | ffi::SQLITE_OPEN_CREATE
            | ffi::SQLITE_OPEN_EXCLUSIVE | ffi::SQLITE_OPEN_DELETEONCLOSE))
            | ffi::SQLITE_OPEN_READONLY;
        let mut actual = 0;
        // Preserve filename verbatim: SQLite stores URI parameters after its
        // first NUL, and the native SHM implementation reads those parameters.
        let status = native_open(parent, filename, inner, readonly, &mut actual);
        if status != ffi::SQLITE_OK {
            io::close(file);
            return status;
        }
        let Some(methods) = (*inner).pMethods.as_ref() else {
            io::close(file);
            return ffi::SQLITE_CANTOPEN;
        };
        if actual & ffi::SQLITE_OPEN_READONLY == 0
            || methods.xClose.is_none() || methods.xRead.is_none()
            || methods.xFileSize.is_none() || methods.xLock.is_none()
            || methods.xUnlock.is_none() || methods.xCheckReservedLock.is_none()
            || (is_main && (methods.iVersion < 2 || methods.xShmMap.is_none()
                || methods.xShmLock.is_none() || methods.xShmBarrier.is_none()
                || methods.xShmUnmap.is_none())) {
            io::close(file);
            return ffi::SQLITE_CANTOPEN;
        }
        (*file).pMethods = &io::METHODS;
        if !out_flags.is_null() { *out_flags = readonly; }
        ffi::SQLITE_OK
    }
}

/// Callers may use the borrowed method table only while this SQLite file is open.
unsafe fn parts<'a>(
    file: *mut ffi::sqlite3_file,
) -> Option<(*mut ffi::sqlite3_file, &'a ffi::sqlite3_io_methods)> {
    // SAFETY: All installed callbacks receive our initialized SourceFile.
    unsafe {
        let outer = file.cast::<SourceFile>().as_ref()?;
        let inner = outer.inner;
        let methods = inner.as_ref()?.pMethods.as_ref()?;
        Some((inner, methods))
    }
}
