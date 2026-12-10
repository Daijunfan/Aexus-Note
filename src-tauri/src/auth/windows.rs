//! The current Windows user's local Credential Manager store, gated by Windows
//! Hello verification in the owning desktop window. Hello may use PIN or biometrics.

use std::ffi::c_void;
use std::ptr::NonNull;

use windows::core::{factory, Error, HSTRING, PCWSTR, PWSTR};
use windows::Security::Credentials::UI::{
    UserConsentVerificationResult, UserConsentVerifier, UserConsentVerifierAvailability,
};
use windows::Win32::Foundation::{ERROR_NOT_FOUND, E_NOINTERFACE, HWND, REGDB_E_CLASSNOTREG};
use windows::Win32::Security::Credentials::{
    CredDeleteW, CredFree, CredReadW, CredWriteW, CREDENTIALW,
    CRED_MAX_CREDENTIAL_BLOB_SIZE, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC,
};
use windows::Win32::System::WinRT::{
    IUserConsentVerifierInterop, RoInitialize, RoUninitialize, RO_INIT_MULTITHREADED,
};
use windows_future::IAsyncOperation;
use zeroize::{Zeroize, Zeroizing};

use super::{NativeSecret, SERVICE};

pub(super) const SUPPORTED: bool = true;
pub(super) const METHOD: &str = "windowsHello";
pub(super) const CREDENTIAL_STORE: &str = "windowsCredentialManager";

pub(super) fn availability() -> Result<&'static str, String> {
    let _apartment = Apartment::new()?;
    // A desktop app needs this interface, not the UWP-only verification call.
    // Older Windows versions may expose the device check without desktop consent UI.
    match factory::<UserConsentVerifier, IUserConsentVerifierInterop>() {
        Ok(_) => {}
        Err(error) if error.code() == E_NOINTERFACE || error.code() == REGDB_E_CLASSNOTREG => {
            return Ok("unavailable");
        }
        Err(error) => return Err(platform_error("check desktop Windows Hello support", error)),
    }
    let value = UserConsentVerifier::CheckAvailabilityAsync()
        .and_then(|operation| operation.join())
        .map_err(|error| platform_error("check Windows Hello availability", error))?;
    Ok(match value {
        UserConsentVerifierAvailability::Available => "available",
        UserConsentVerifierAvailability::DeviceNotPresent => "notPresent",
        UserConsentVerifierAvailability::NotConfiguredForUser => "notConfigured",
        UserConsentVerifierAvailability::DisabledByPolicy => "disabledByPolicy",
        UserConsentVerifierAvailability::DeviceBusy => "busy",
        _ => "unavailable",
    })
}

pub(super) fn contains(account: &str) -> Result<bool, String> {
    // CredRead returns one OS-owned structure even for existence checks. Never
    // copy or expose its blob here; Credential::drop scrubs it before CredFree.
    Ok(read(account)?.is_some())
}

pub(super) fn store(account: &str, password: &str) -> Result<(), String> {
    let length = u32::try_from(password.len())
        .ok().filter(|length| *length <= CRED_MAX_CREDENTIAL_BLOB_SIZE)
        .ok_or_else(|| "The master password exceeds the Windows credential store limit.".to_owned())?;
    let mut target = target(account);
    let mut user: Vec<u16> = "master".encode_utf16().chain(std::iter::once(0)).collect();
    let mut secret = Zeroizing::new(password.as_bytes().to_vec());
    let credential = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: PWSTR(target.as_mut_ptr()),
        UserName: PWSTR(user.as_mut_ptr()),
        CredentialBlobSize: length,
        CredentialBlob: secret.as_mut_ptr(),
        // This persists for this Windows user on this computer, without roaming.
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        ..Default::default()
    };
    // SAFETY: all buffers outlive this synchronous call, with byte length checked above.
    unsafe { CredWriteW(&credential, 0) }
        .map_err(|error| platform_error("store the workspace credential", error))
}

pub(super) fn delete(account: &str) -> Result<(), String> {
    let target = target(account);
    // SAFETY: target is a live NUL-terminated UTF-16 service/account name.
    match unsafe { CredDeleteW(PCWSTR(target.as_ptr()), CRED_TYPE_GENERIC, None) } {
        Ok(()) => Ok(()),
        Err(error) if not_found(&error) => Ok(()),
        Err(error) => Err(platform_error("remove the workspace credential", error)),
    }
}

pub(super) fn authenticate(
    account: &str,
    reason: &str,
    native_window_handle: Option<isize>,
) -> Result<NativeSecret, String> {
    let handle = native_window_handle.filter(|handle| *handle != 0)
        .ok_or_else(|| "Windows Hello requires the active native workspace window.".to_owned())?;
    let _apartment = Apartment::new()?;
    let interop: IUserConsentVerifierInterop = factory::<UserConsentVerifier, IUserConsentVerifierInterop>()
        .map_err(|error| platform_error("open Windows Hello", error))?;
    // SAFETY: the command owner supplies the live HWND of its own native main
    // window. This worker waits; the window's UI thread remains free to pump messages.
    let operation: IAsyncOperation<UserConsentVerificationResult> = unsafe {
        interop.RequestVerificationForWindowAsync(
            HWND(handle as *mut c_void),
            &HSTRING::from(reason),
        )
    }.map_err(|error| platform_error("request Windows Hello verification", error))?;
    let result = operation.join()
        .map_err(|error| platform_error("complete Windows Hello verification", error))?;
    match result {
        UserConsentVerificationResult::Verified => {}
        UserConsentVerificationResult::Canceled => return Err("Windows Hello authentication was canceled.".to_owned()),
        UserConsentVerificationResult::DeviceNotPresent => return Err("Windows Hello is unavailable on this device.".to_owned()),
        UserConsentVerificationResult::NotConfiguredForUser => return Err("Set up Windows Hello before enabling native authentication.".to_owned()),
        UserConsentVerificationResult::DisabledByPolicy => return Err("Windows Hello is disabled by the device policy.".to_owned()),
        UserConsentVerificationResult::DeviceBusy => return Err("Windows Hello is busy. Try again.".to_owned()),
        UserConsentVerificationResult::RetriesExhausted => return Err("Windows Hello authentication is locked after unsuccessful attempts.".to_owned()),
        _ => return Err("Windows Hello authentication was not approved.".to_owned()),
    }
    // Only a successful explicit verification may release a credential to Rust core.
    let credential = read(account)?
        .ok_or_else(|| "Native authentication is not enrolled for this workspace.".to_owned())?;
    NativeSecret::from_bytes(credential.bytes()?.to_vec())
}

fn target(account: &str) -> Vec<u16> {
    format!("{SERVICE}/{account}").encode_utf16().chain(std::iter::once(0)).collect()
}

fn read(account: &str) -> Result<Option<Credential>, String> {
    let target = target(account);
    let mut pointer = std::ptr::null_mut();
    // SAFETY: pointer is an output slot; successful results are released by Credential.
    match unsafe { CredReadW(PCWSTR(target.as_ptr()), CRED_TYPE_GENERIC, None, &mut pointer) } {
        Ok(()) => NonNull::new(pointer).map(Credential).map(Some)
            .ok_or_else(|| "The native credential store returned an empty result.".to_owned()),
        Err(error) if not_found(&error) => Ok(None),
        Err(error) => Err(platform_error("read the workspace credential", error)),
    }
}

struct Credential(NonNull<CREDENTIALW>);

impl Credential {
    fn bytes(&self) -> Result<&[u8], String> {
        // SAFETY: this structure is owned by a successful CredReadW result.
        let credential = unsafe { self.0.as_ref() };
        let length = credential.CredentialBlobSize;
        if length == 0 || length > CRED_MAX_CREDENTIAL_BLOB_SIZE || credential.CredentialBlob.is_null() {
            return Err("The stored native credential is invalid. Enable authentication again.".to_owned());
        }
        // SAFETY: Windows supplies the blob and its size; the owned structure remains alive.
        Ok(unsafe { std::slice::from_raw_parts(credential.CredentialBlob, length as usize) })
    }
}

impl Drop for Credential {
    fn drop(&mut self) {
        // SAFETY: the Windows allocation is exclusively owned and remains valid
        // through this destructor; scrub its secret bytes before freeing it exactly once.
        unsafe {
            let credential = self.0.as_ref();
            if !credential.CredentialBlob.is_null() && credential.CredentialBlobSize > 0 {
                std::slice::from_raw_parts_mut(
                    credential.CredentialBlob,
                    credential.CredentialBlobSize as usize,
                ).zeroize();
            }
            CredFree(self.0.as_ptr().cast());
        }
    }
}

struct Apartment;

impl Apartment {
    fn new() -> Result<Self, String> {
        // SAFETY: native auth runs on a blocking worker. Success (including S_FALSE)
        // is paired with one RoUninitialize; incompatible STA use fails rather than blocking UI.
        unsafe { RoInitialize(RO_INIT_MULTITHREADED) }
            .map_err(|error| platform_error("initialize the Windows authentication worker", error))?;
        Ok(Self)
    }
}

impl Drop for Apartment {
    fn drop(&mut self) {
        // SAFETY: this worker successfully initialized one WinRT apartment reference.
        unsafe { RoUninitialize() };
    }
}

fn not_found(error: &Error) -> bool {
    error.code() == windows::core::HRESULT::from_win32(ERROR_NOT_FOUND.0)
}

fn platform_error(operation: &str, error: Error) -> String {
    format!("Could not {operation} (HRESULT {}).", error.code())
}
