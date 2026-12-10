//! Build the user's numeric year/month/day pattern once per CLI thread.
use crate::platform::macos::{Owned, Ref};
use chrono::{DateTime, Utc};
use std::{ffi::c_void, ptr};

type Formatter = *mut c_void;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    static kCFAbsoluteTimeIntervalSince1970: f64;

    fn CFDateFormatterCreateDateFormatFromTemplate(
        allocator: Ref, template: Ref, options: usize, locale: Ref,
    ) -> Ref;
    fn CFDateFormatterCreate(
        allocator: Ref, locale: Ref, date_style: isize, time_style: isize,
    ) -> Formatter;
    fn CFDateFormatterSetFormat(formatter: Formatter, pattern: Ref);
    fn CFDateFormatterCreateStringWithAbsoluteTime(
        allocator: Ref, formatter: Formatter, absolute_time: f64,
    ) -> Ref;
}

fn make_formatter() -> Option<Owned> {
    let locale = Owned::current_locale()?;
    let template = Owned::string("yMd")?;
    // SAFETY: The locale and template are live CF objects. Null selects the
    // default allocator, zero requests no options, and Create transfers ownership.
    let pattern = unsafe {
        Owned::from_create(CFDateFormatterCreateDateFormatFromTemplate(
            ptr::null(), template.as_ptr(), 0, locale.as_ptr(),
        ))?
    };
    // SAFETY: Both styles are kCFDateFormatterNoStyle. The formatter is owned
    // here and CoreFoundation copies the localized pattern during SetFormat.
    unsafe {
        let formatter = Owned::from_create(CFDateFormatterCreate(
            ptr::null(), locale.as_ptr(), 0, 0,
        ))?;
        CFDateFormatterSetFormat(formatter.as_ptr().cast_mut(), pattern.as_ptr());
        Some(formatter)
    }
}

thread_local! {
    // A public CLI invocation formats one command. Keep this mutable native
    // object private to the thread while rendering all rows of that command.
    static NUMERIC: Option<Owned> = make_formatter();
}

pub(super) fn format(date: DateTime<Utc>) -> Option<String> {
    NUMERIC.with(|slot| {
        let formatter = slot.as_ref()?;
        // SAFETY: The thread owns this configured formatter for the entire call.
        // The epoch offset is an immutable CFTimeInterval in seconds. The Create
        // result is an owned CFString, held alive through its lossless conversion.
        unsafe {
            let absolute_time = date.timestamp() as f64 - kCFAbsoluteTimeIntervalSince1970;
            let text = Owned::from_create(CFDateFormatterCreateStringWithAbsoluteTime(
                ptr::null(), formatter.as_ptr().cast_mut(), absolute_time,
            ))?;
            text.to_string_lossless().filter(|text| !text.is_empty())
        }
    })
}
