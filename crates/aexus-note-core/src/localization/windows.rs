//! Follow the user's display language before the regional format.
use std::{io, ptr};

const MUI_LANGUAGE_NAME: u32 = 8;
const LOCALE_NAME_MAX_LENGTH: usize = 85;
const ERROR_INSUFFICIENT_BUFFER: i32 = 122;

#[link(name = "kernel32")]
unsafe extern "system" {
    #[link_name = "GetUserPreferredUILanguages"]
    fn user_ui_languages(flags: u32, count: *mut u32, names: *mut u16, length: *mut u32) -> i32;
    #[link_name = "GetUserDefaultLocaleName"]
    fn user_locale_name(name: *mut u16, capacity: i32) -> i32;
}

pub(super) fn preferred_language() -> Option<String> {
    first_ui_language().or_else(default_locale)
}

fn first_ui_language() -> Option<String> {
    // A change to the language list between calls may require a new size.
    for _ in 0..2 {
        let mut count = 0;
        let mut length = 0;
        // SAFETY: A null buffer and zero input length request the size in
        // UTF-16 code units. Both output pointers refer to live, distinct DWORDs.
        let ok = unsafe {
            user_ui_languages(MUI_LANGUAGE_NAME, &mut count, ptr::null_mut(), &mut length)
        };
        if ok == 0 || length < 2 {
            return None;
        }

        let mut names = vec![0_u16; length as usize];
        // SAFETY: The buffer has exactly the capacity supplied in length.
        // Kernel32 uses it only during the call and reports the number written.
        let ok = unsafe {
            user_ui_languages(MUI_LANGUAGE_NAME, &mut count, names.as_mut_ptr(), &mut length)
        };
        if ok == 0 {
            if io::Error::last_os_error().raw_os_error() == Some(ERROR_INSUFFICIENT_BUFFER) {
                continue;
            }
            return None;
        }
        if count == 0 {
            return None;
        }
        return first_name(names.get(..length as usize)?);
    }
    None
}

fn default_locale() -> Option<String> {
    let mut name = [0_u16; LOCALE_NAME_MAX_LENGTH];
    // SAFETY: The capacity is in UTF-16 units and includes the trailing NUL.
    let written = unsafe { user_locale_name(name.as_mut_ptr(), name.len() as i32) };
    first_name(name.get(..usize::try_from(written).ok()?)?)
}

fn first_name(buffer: &[u16]) -> Option<String> {
    let end = buffer.iter().position(|&unit| unit == 0)?;
    let name = String::from_utf16(&buffer[..end]).ok()?;
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_owned())
}
