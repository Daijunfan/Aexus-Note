use super::NativeSecret;

pub(super) const SUPPORTED: bool = false;
pub(super) const METHOD: &str = "unavailable";
pub(super) const CREDENTIAL_STORE: &str = "unavailable";

pub(super) fn availability() -> Result<&'static str, String> { Ok("unavailable") }
pub(super) fn contains(_account: &str) -> Result<bool, String> { Ok(false) }
pub(super) fn store(_account: &str, _password: &str) -> Result<(), String> {
    Err("Native authentication is not supported on this platform.".to_owned())
}
pub(super) fn delete(_account: &str) -> Result<(), String> {
    Err("Native authentication is not supported on this platform.".to_owned())
}
pub(super) fn authenticate(
    _account: &str,
    _reason: &str,
    _native_window_handle: Option<isize>,
) -> Result<NativeSecret, String> {
    Err("Native authentication is not supported on this platform.".to_owned())
}
