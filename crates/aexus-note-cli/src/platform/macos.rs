//! Small CoreFoundation ownership boundary for locale-aware CLI presentation.
#![deny(unsafe_op_in_unsafe_fn)]
use std::{ffi::c_void, ptr};

pub(crate) type Ref = *const c_void;
const UTF8: u32 = 0x0800_0100;

#[repr(C)]
struct Range {
    location: isize,
    length: isize,
}

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFLocaleCopyCurrent() -> Ref;
    fn CFStringCreateWithBytes(
        allocator: Ref, bytes: *const u8, count: isize, encoding: u32, external: u8,
    ) -> Ref;
    fn CFStringGetLength(value: Ref) -> isize;
    fn CFStringGetCharacters(value: Ref, range: Range, buffer: *mut u16);
    fn CFStringFindWithOptionsAndLocale(
        source: Ref, needle: Ref, range: Range, options: usize, locale: Ref, found: *mut Range,
    ) -> u8;
    fn CFRelease(value: Ref);
}

/// One non-null Create/Copy reference, never a borrowed constant.
pub(crate) struct Owned(Ref);

impl Owned {
    /// # Safety
    /// A non-null pointer must transfer one owned CoreFoundation reference.
    pub(crate) unsafe fn from_create(value: Ref) -> Option<Self> {
        if value.is_null() { None } else { Some(Self(value)) }
    }

    pub(crate) fn current_locale() -> Option<Self> {
        // SAFETY: The Copy rule transfers an owned locale, or returns null.
        unsafe { Self::from_create(CFLocaleCopyCurrent()) }
    }

    pub(crate) fn string(text: &str) -> Option<Self> {
        let count = isize::try_from(text.len()).ok()?;
        // SAFETY: CF copies exactly count bytes of UTF-8 before returning.
        unsafe {
            Self::from_create(CFStringCreateWithBytes(ptr::null(), text.as_ptr(), count, UTF8, 0))
        }
    }

    pub(crate) fn as_ptr(&self) -> Ref { self.0 }

    /// # Safety
    /// The reference must point to a CFString, not a formatter or locale.
    pub(crate) unsafe fn to_string_lossless(&self) -> Option<String> {
        // SAFETY: The caller guarantees the type. CF counts UTF-16 code units,
        // so the full range fits the buffer, including any embedded U+0000.
        let length = unsafe { CFStringGetLength(self.0) };
        let mut units = vec![0_u16; usize::try_from(length).ok()?];
        if !units.is_empty() {
            let range = Range { location: 0, length };
            // SAFETY: self remains alive and the buffer owns length units.
            unsafe { CFStringGetCharacters(self.0, range, units.as_mut_ptr()) };
        }
        String::from_utf16(&units).ok()
    }
}

impl Drop for Owned {
    fn drop(&mut self) {
        // SAFETY: The private constructor accepted exactly one owned reference.
        unsafe { CFRelease(self.0) };
    }
}

// Match under the user's current locale, independently of the UI language.
const CASE_INSENSITIVE: usize = 1;
const NONLITERAL: usize = 1 << 4;
const DIACRITIC_INSENSITIVE: usize = 1 << 7;

pub(super) struct Matcher {
    needle: Owned,
    locale: Owned,
    options: usize,
}

impl Matcher {
    pub(super) fn new(needle: &str, mode: super::Mode) -> Option<Self> {
        let mut options = CASE_INSENSITIVE | NONLITERAL;
        if matches!(mode, super::Mode::Standard) {
            options |= DIACRITIC_INSENSITIVE;
        }
        Some(Self { needle: Owned::string(needle)?, locale: Owned::current_locale()?, options })
    }

    pub(super) fn contains(&self, value: &str) -> Option<bool> {
        let source = Owned::string(value)?;
        // SAFETY: Both strings and the locale stay alive for the call. The
        // range uses CFString UTF-16 units, and the match range is optional.
        unsafe {
            let range = Range { location: 0, length: CFStringGetLength(source.as_ptr()) };
            Some(CFStringFindWithOptionsAndLocale(
                source.as_ptr(), self.needle.as_ptr(), range,
                self.options, self.locale.as_ptr(), ptr::null_mut(),
            ) != 0)
        }
    }
}
