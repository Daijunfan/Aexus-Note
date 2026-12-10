//! Locale-aware substring search using Windows NLS. Keep case intact until
//! the locale-specific comparison, including for ASCII input such as Turkish I.

use super::Mode;
use std::ffi::c_void;
use std::ptr;

// WinNls.h. Linguistic filters preserve distinctions unrelated to case or
// accents that NORM_IGNORECASE and NORM_IGNORENONSPACE can also discard.
const FIND_FROMSTART: u32 = 0x0040_0000;
const LINGUISTIC_IGNORECASE: u32 = 0x10;
const LINGUISTIC_IGNOREDIACRITIC: u32 = 0x20;
const NORM_LINGUISTIC_CASING: u32 = 0x0800_0000;
const NORMALIZATION_C: i32 = 1;
const ERROR_INSUFFICIENT_BUFFER: u32 = 122;

#[link(name = "kernel32")]
unsafe extern "system" {
    #[link_name = "NormalizeString"]
    fn normalize_string(
        form: i32,
        source: *const u16,
        source_len: i32,
        dest: *mut u16,
        dest_len: i32,
    ) -> i32;

    #[link_name = "FindNLSStringEx"]
    fn find_nls_string_ex(
        locale: *const u16,
        flags: u32,
        source: *const u16,
        source_len: i32,
        needle: *const u16,
        needle_len: i32,
        found_len: *mut i32,
        version: *const c_void,
        reserved: *const c_void,
        sort_handle: isize,
    ) -> i32;

    // Reads the calling thread's last error and takes no pointers.
    #[link_name = "GetLastError"]
    safe fn get_last_error() -> u32;
}

pub(super) struct Matcher {
    needle: Vec<u16>,
    flags: u32,
}

impl Matcher {
    pub(super) fn new(needle: &str, mode: Mode) -> Option<Self> {
        let mut flags = FIND_FROMSTART | LINGUISTIC_IGNORECASE | NORM_LINGUISTIC_CASING;
        if matches!(mode, Mode::Standard) {
            flags |= LINGUISTIC_IGNOREDIACRITIC;
        }
        Some(Self { needle: nfc(needle)?, flags })
    }

    pub(super) fn contains(&self, value: &str) -> Option<bool> {
        let source = nfc(value)?;
        let source_len = i32::try_from(source.len()).ok()?;
        let needle_len = i32::try_from(self.needle.len()).ok()?;
        // SAFETY: Both nonempty UTF-16 buffers live through the call. Explicit
        // lengths include embedded NULs. A null locale selects the user default.
        // The found length is optional and all reserved arguments are zero.
        let index = unsafe {
            find_nls_string_ex(
                ptr::null(),
                self.flags,
                source.as_ptr(),
                source_len,
                self.needle.as_ptr(),
                needle_len,
                ptr::null_mut(),
                ptr::null(),
                ptr::null(),
                0,
            )
        };
        if index >= 0 {
            return Some(true);
        }
        // NLS clears the last error for an ordinary miss. An API error asks
        // the caller to fall back, never silently excluding a candidate.
        (get_last_error() == 0).then_some(false)
    }
}

// NLS linguistic accent filtering can differ on decomposed characters.
// Compose both sides without folding compatibility forms or removing marks.
fn nfc(value: &str) -> Option<Vec<u16>> {
    if value.is_empty() {
        return None;
    }
    let units = value.encode_utf16().count();
    let source_len = i32::try_from(units).ok()?;
    let mut source = Vec::new();
    source.try_reserve_exact(units).ok()?;
    source.extend(value.encode_utf16());
    if value.is_ascii() {
        return Some(source);
    }

    // SAFETY: The source has source_len UTF-16 units. Passing null and zero
    // for the output requests the documented size estimate.
    let mut capacity = unsafe {
        normalize_string(NORMALIZATION_C, source.as_ptr(), source_len, ptr::null_mut(), 0)
    };
    if capacity <= 0 {
        return None;
    }
    loop {
        let size = usize::try_from(capacity).ok()?;
        let mut dest = Vec::new();
        dest.try_reserve_exact(size).ok()?;
        dest.resize(size, 0);
        // SAFETY: The buffers do not overlap. The destination contains exactly
        // capacity writable UTF-16 units and the source is still alive.
        let written = unsafe {
            normalize_string(NORMALIZATION_C, source.as_ptr(), source_len, dest.as_mut_ptr(), capacity)
        };
        if written > 0 {
            dest.truncate(usize::try_from(written).ok()?);
            return Some(dest);
        }
        if get_last_error() != ERROR_INSUFFICIENT_BUFFER {
            return None;
        }
        // On a short buffer the negated return value is the next estimate.
        let next = written.checked_neg()?;
        if next <= capacity {
            return None;
        }
        capacity = next;
    }
}
