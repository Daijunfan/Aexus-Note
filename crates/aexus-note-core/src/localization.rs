//! Resolve the effective application language without changing a stored setting.
//! AppLanguage.systemPrefersEnglish uses the preferred UI language before the
//! current locale; every non-Chinese language falls back to English.
use crate::{settings, util, Error, Result};
use rusqlite::Connection;
use serde_json::Value;

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
use macos::preferred_language;
#[cfg(windows)]
mod windows;
#[cfg(windows)]
use windows::preferred_language;

#[cfg(not(any(target_os = "macos", windows)))]
fn preferred_language() -> Option<String> {
    ["LC_ALL", "LC_MESSAGES", "LANG"].into_iter()
        .filter_map(|key| std::env::var(key).ok())
        .find(|value| !value.trim().is_empty())
}

fn locale_prefers_english(locale: Option<&str>) -> bool {
    locale.is_none_or(|value| !value.trim().to_lowercase().starts_with("zh"))
}

pub fn system_prefers_english() -> bool {
    let locale = preferred_language();
    locale_prefers_english(locale.as_deref())
}

/// A host may have already resolved the system locale for a rendering request.
/// The saved preference and an explicit language take priority over that locale.
pub(crate) fn is_english(conn: &Connection, payload: &Value) -> Result<bool> {
    let settings = settings::load(conn)?;
    let language = match payload.get("language") {
        Some(Value::String(value)) => value.as_str(),
        None | Some(Value::Null) => settings["language"].as_str().unwrap_or("system"),
        Some(_) => return Err(Error::Message("language must be text".into())),
    }.trim().to_lowercase();
    match language.as_str() {
        "zhhans" | "zh-hans" | "zh_hans" | "zh" | "zh-cn" | "zh_cn" | "zh-hant" | "zh_hant"
            | "chinese" | "cn" => return Ok(false),
        "en" | "en-us" | "en_us" | "en-gb" | "en_gb" | "english" => return Ok(true),
        _ => {}
    }
    let locale = ["locale", "systemLocale"].into_iter()
        .filter_map(|key| util::optional_str(payload, key))
        .find(|raw| !raw.trim().is_empty())
        .map(str::to_owned)
        .or_else(preferred_language);
    Ok(locale_prefers_english(locale.as_deref()))
}
