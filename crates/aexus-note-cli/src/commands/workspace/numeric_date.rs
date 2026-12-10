//! Localized numeric dates for the human-readable, date-only due field.
use chrono::{DateTime, Local, TimeZone, Utc};

#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

pub(super) fn format(date: DateTime<Utc>) -> String {
    // CoreFoundation consumes an instant and applies the default time zone.
    #[cfg(target_os = "macos")]
    if let Some(text) = macos::format(date) {
        return text;
    }

    // Windows expects local calendar fields. Keep the UTC date only at the
    // representable limits of chrono, where the local offset could overflow.
    let utc = date.naive_utc();
    let local = utc.checked_add_offset(Local.offset_from_utc_datetime(&utc)).unwrap_or(utc).date();
    #[cfg(windows)]
    if let Some(text) = windows::format(local) {
        return text;
    }

    // Preserve the previous display for unsupported targets or native failures.
    local.format("%-m/%-d/%Y").to_string()
}
