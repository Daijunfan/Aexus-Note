//! Format local calendar fields using the current user's Windows regional settings.
use chrono::{Datelike, NaiveDate};
use std::ptr;

#[repr(C)]
struct SystemTime {
    year: u16,
    month: u16,
    day_of_week: u16,
    day: u16,
    hour: u16,
    minute: u16,
    second: u16,
    milliseconds: u16,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetDateFormatEx(
        locale_name: *const u16,
        flags: u32,
        date: *const SystemTime,
        format: *const u16,
        output: *mut u16,
        capacity: i32,
        calendar: *const u16,
    ) -> i32;
}

pub(super) fn format(date: NaiveDate) -> Option<String> {
    if !(1601..=30827).contains(&date.year()) {
        return None;
    }
    let fields = SystemTime {
        year: date.year() as u16,
        month: date.month() as u16,
        day_of_week: date.weekday().num_days_from_sunday() as u16,
        day: date.day() as u16,
        hour: 0,
        minute: 0,
        second: 0,
        milliseconds: 0,
    };
    // SAFETY: fields has the SDK's SYSTEMTIME layout. A null locale selects
    // LOCALE_NAME_USER_DEFAULT. With no custom pattern and zero flags Windows
    // uses DATE_SHORTDATE including user overrides. Capacity zero queries size.
    let needed = unsafe {
        GetDateFormatEx(ptr::null(), 0, &fields, ptr::null(), ptr::null_mut(), 0, ptr::null())
    };
    if needed <= 1 {
        return None;
    }
    let mut buffer = vec![0_u16; needed as usize];
    // SAFETY: Both calls are synchronous. The buffer holds exactly the requested
    // number of UTF-16 code units including the terminating NUL. A changed user
    // setting may produce a shorter result or fail with insufficient space.
    let written = unsafe {
        GetDateFormatEx(ptr::null(), 0, &fields, ptr::null(), buffer.as_mut_ptr(), needed, ptr::null())
    };
    if written <= 1 || written > needed {
        return None;
    }
    let units = buffer[..written as usize].strip_suffix(&[0])?;
    String::from_utf16(units).ok()
}
