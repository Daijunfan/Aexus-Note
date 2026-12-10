//! Match AexusLocalization.systemPrefersEnglish using macOS user preferences.
use std::ffi::{c_ulong, c_void};

type Object = *const c_void;

// On macOS CFIndex is pointer-sized and signed. Match the CoreFoundation
// signatures used by assets/macos.rs for shared symbols.
#[repr(C)]
struct Range {
    location: isize,
    length: isize,
}

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    #[link_name = "CFLocaleCopyPreferredLanguages"]
    fn copy_preferred_languages() -> Object;
    #[link_name = "CFLocaleCopyCurrent"]
    fn copy_current_locale() -> Object;
    #[link_name = "CFLocaleGetValue"]
    fn locale_value(locale: Object, key: Object) -> Object;
    #[link_name = "kCFLocaleLanguageCode"]
    static LANGUAGE_CODE: Object;

    #[link_name = "CFArrayGetCount"]
    fn array_count(array: Object) -> isize;
    #[link_name = "CFArrayGetValueAtIndex"]
    fn array_value(array: Object, index: isize) -> Object;
    #[link_name = "CFGetTypeID"]
    fn type_id(value: Object) -> c_ulong;
    #[link_name = "CFStringGetTypeID"]
    fn string_type_id() -> c_ulong;
    #[link_name = "CFStringGetLength"]
    fn string_length(string: Object) -> isize;
    #[link_name = "CFStringGetCharacters"]
    fn string_characters(string: Object, range: Range, buffer: *mut u16);
    #[link_name = "CFRelease"]
    fn release(value: Object);
}

// Only the two Copy functions transfer ownership. Get values are borrowed.
struct Copied(Object);

impl Drop for Copied {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: This unique guard owns exactly one retain from Copy.
            unsafe { release(self.0) };
        }
    }
}

pub(super) fn preferred_language() -> Option<String> {
    first_preference().or_else(current_language)
}

fn first_preference() -> Option<String> {
    // SAFETY: The copied array contains CFString locale identifiers. Check its
    // bounds before reading index zero and keep it alive until decoding ends.
    unsafe {
        let languages = Copied(copy_preferred_languages());
        if languages.0.is_null() || array_count(languages.0) == 0 { return None; }
        decode(array_value(languages.0, 0))
    }
}

fn current_language() -> Option<String> {
    // SAFETY: LANGUAGE_CODE is a framework constant. The copied locale owns
    // the borrowed value through the conversion to an independent Rust String.
    unsafe {
        let locale = Copied(copy_current_locale());
        if locale.0.is_null() { return None; }
        decode(locale_value(locale.0, LANGUAGE_CODE))
    }
}

/// # Safety
/// The argument must be null or a live CF object for the duration of this call.
unsafe fn decode(value: Object) -> Option<String> {
    // SAFETY: Check the dynamic type before using CFString accessors. The
    // immutable string length and the destination both count UTF-16 units.
    let units = unsafe {
        if value.is_null() || type_id(value) != string_type_id() { return None; }
        let length = string_length(value);
        if length <= 0 { return None; }
        let mut units = vec![0_u16; usize::try_from(length).ok()?];
        string_characters(value, Range { location: 0, length }, units.as_mut_ptr());
        units
    };
    let language = String::from_utf16(&units).ok()?.trim().to_lowercase();
    (!language.is_empty()).then_some(language)
}
