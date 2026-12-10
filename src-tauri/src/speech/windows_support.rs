use windows::{
    core::{w, IUnknown, Interface, PCWSTR, PWSTR},
    Win32::{
        Globalization::{LCIDToLocaleName, LocaleNameToLCID},
        Media::Speech::{ISpPhrase, ISpObjectToken, ISpObjectTokenCategory, SpObjectTokenCategory, SPCAT_RECOGNIZERS, SPEVENT},
        System::Com::{CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED},
    },
};

use super::super::contracts::SpeechError;

pub(super) fn native_error(error: windows::core::Error) -> SpeechError {
    SpeechError::new("recognitionFailed", format!("Windows speech recognition failed: {error}"))
}

pub(super) struct Apartment;

impl Apartment {
    pub(super) fn enter() -> Result<Self, SpeechError> {
        unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }.ok().map_err(native_error)?;
        Ok(Self)
    }
}

impl Drop for Apartment {
    fn drop(&mut self) {
        unsafe { CoUninitialize() };
    }
}

pub(super) struct ComString(pub(super) PWSTR);

impl ComString {
    pub(super) fn text(&self) -> Result<String, SpeechError> {
        if self.0.is_null() { return Ok(String::new()); }
        unsafe { self.0.to_string() }.map_err(|_| SpeechError::new(
            "recognitionFailed", "The speech engine returned invalid text.",
        ))
    }
}

impl Drop for ComString {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe { CoTaskMemFree(Some(self.0.0.cast())) };
        }
    }
}

pub(super) struct Event(pub(super) SPEVENT);

impl Event {
    pub(super) fn id(&self) -> i32 { self.0._bitfield & 0xffff }

    pub(super) fn phrase(&self) -> Result<ISpPhrase, SpeechError> {
        let kind = (self.0._bitfield as u32 >> 16) as i32;
        if kind != 2 || self.0.lParam.0 == 0 {
            return Err(SpeechError::new("recognitionFailed", "The speech engine returned an invalid recognition event."));
        }
        // The event owns the original reference. QueryInterface returns an owned
        // phrase reference without extending a borrowed pointer's lifetime.
        let raw = self.0.lParam.0 as *mut std::ffi::c_void;
        let object = unsafe { IUnknown::from_raw_borrowed(&raw) }.ok_or_else(|| SpeechError::new(
            "recognitionFailed", "The speech recognition event has no result object.",
        ))?;
        object.cast().map_err(native_error)
    }
}

impl Drop for Event {
    fn drop(&mut self) {
        let pointer = self.0.lParam.0 as *mut std::ffi::c_void;
        if pointer.is_null() { return; }
        let kind = (self.0._bitfield as u32 >> 16) as i32;
        // Matches SAPI SpClearEvent: token/object uses Release; pointer/string uses
        // CoTaskMemFree. END_SR_STREAM has undefined lParam type and owns no pointer.
        unsafe {
            match kind {
                1 | 2 => drop(IUnknown::from_raw(pointer)),
                3 | 4 => CoTaskMemFree(Some(pointer.cast_const())),
                _ => {}
            }
        }
    }
}

pub(super) struct Engine {
    pub(super) token: ISpObjectToken,
    pub(super) locales: Vec<String>,
    pub(super) language_ids: Vec<u32>,
}

pub(super) fn locale_name(id: u32) -> Option<String> {
    let mut name = [0_u16; 128];
    let count = unsafe { LCIDToLocaleName(id, Some(&mut name), 0) };
    (count > 1).then(|| String::from_utf16_lossy(&name[..count as usize - 1]))
}

pub(super) fn locale_id(name: &str) -> Option<u32> {
    let name: Vec<_> = name.encode_utf16().chain(Some(0)).collect();
    let id = unsafe { LocaleNameToLCID(PCWSTR(name.as_ptr()), 0) };
    (id != 0).then_some(id & 0xffff)
}

pub(super) fn engines() -> Result<Vec<Engine>, SpeechError> {
    let category: ISpObjectTokenCategory = unsafe {
        CoCreateInstance(&SpObjectTokenCategory, None, CLSCTX_INPROC_SERVER)
    }.map_err(native_error)?;
    unsafe { category.SetId(SPCAT_RECOGNIZERS, false) }.map_err(native_error)?;
    let default = unsafe { category.GetDefaultTokenId() }.ok()
        .and_then(|value| ComString(value).text().ok()).unwrap_or_default();
    let tokens = unsafe { category.EnumTokens(PCWSTR::null(), PCWSTR::null()) }.map_err(native_error)?;
    let mut count = 0;
    unsafe { tokens.GetCount(&mut count) }.map_err(native_error)?;
    let mut engines = Vec::new();
    let mut default_index = None;
    for index in 0..count {
        let token = unsafe { tokens.Item(index) }.map_err(native_error)?;
        let attributes = match unsafe { token.OpenKey(w!("Attributes")) } { Ok(value) => value, Err(_) => continue };
        let languages = match unsafe { attributes.GetStringValue(w!("Language")) } {
            Ok(value) => ComString(value).text()?,
            Err(_) => continue,
        };
        let language_ids: Vec<_> = languages.split(';')
            .filter_map(|value| u32::from_str_radix(value.trim(), 16).ok()).collect();
        let locales: Vec<_> = language_ids.iter().filter_map(|id| locale_name(*id)).collect();
        if locales.is_empty() { continue; }
        let id = unsafe { token.GetId() }.map_err(native_error)?;
        if ComString(id).text()?.eq_ignore_ascii_case(&default) { default_index = Some(engines.len()); }
        engines.push(Engine { token, locales, language_ids });
    }
    if let Some(index) = default_index { engines.swap(0, index); }
    Ok(engines)
}
