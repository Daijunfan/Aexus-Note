//! Database-scoped native credentials. Call from a blocking worker, never the UI thread.
//! The command owner verifies the core master password before enrollment and passes
//! authenticated secrets directly to core. This module has no frontend secret command.

use std::path::Path;
use std::sync::{Mutex, MutexGuard, TryLockError};

use serde::Serialize;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(target_os = "windows")]
#[path = "windows.rs"]
mod platform;
#[cfg(not(any(target_os = "macos", target_os = "windows")))]
#[path = "unsupported.rs"]
mod platform;

/// Intentionally unrelated to the original application's Keychain service.
#[cfg(any(target_os = "macos", target_os = "windows"))]
const SERVICE: &str = "com.aexus.note.cross.lock.v1";

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct AuthStatus {
    pub(crate) supported: bool,
    pub(crate) available: bool,
    pub(crate) enabled: bool,
    pub(crate) method: &'static str,
    pub(crate) availability: &'static str,
    pub(crate) credential_store: &'static str,
}

/// No Debug, Clone, or Serialize implementation can expose this value accidentally.
pub(crate) struct NativeSecret(Zeroizing<String>);

impl NativeSecret {
    #[cfg(any(target_os = "macos", target_os = "windows"))]
    fn from_bytes(bytes: Vec<u8>) -> Result<Self, String> {
        let bytes = Zeroizing::new(bytes);
        let value = std::str::from_utf8(&bytes)
            .map_err(|_| "The stored native credential is invalid. Enable authentication again.".to_owned())?;
        if value.is_empty() {
            return Err("The stored native credential is empty. Enable authentication again.".to_owned());
        }
        Ok(Self(Zeroizing::new(value.to_owned())))
    }

    /// Borrow only for a Rust-native core operation; never include this in an IPC result.
    pub(crate) fn expose(&self) -> &str {
        self.0.as_str()
    }
}

/// Send + Sync: OS authentication objects are created only inside each worker call.
pub(crate) struct NativeAuth {
    account: String,
    operation: Mutex<()>,
}

impl NativeAuth {
    /// The core must have opened the independent database before constructing this service.
    /// No Keychain/Credential Manager operation occurs during construction.
    pub(crate) fn new(database_path: &Path) -> Result<Self, String> {
        if database_path == Path::new(":memory:") {
            return Err("Native authentication requires a persistent workspace database.".to_owned());
        }
        let canonical = database_path.canonicalize()
            .map_err(|_| "Cannot identify the workspace database for native authentication.".to_owned())?;
        if !canonical.is_file() {
            return Err("Native authentication requires a workspace database file.".to_owned());
        }
        let digest = Sha256::digest(canonical.as_os_str().as_encoded_bytes());
        let account = format!("database-{digest:x}");
        Ok(Self { account, operation: Mutex::new(()) })
    }

    /// Availability and enrollment checks never permit authentication UI.
    pub(crate) fn status(&self) -> Result<AuthStatus, String> {
        let _operation = self.lock()?;
        let availability = platform::availability()?;
        let enabled = platform::contains(&self.account)?;
        Ok(AuthStatus {
            supported: platform::SUPPORTED,
            available: availability == "available",
            enabled,
            method: platform::METHOD,
            availability,
            credential_store: platform::CREDENTIAL_STORE,
        })
    }

    /// The caller must first obtain valid=true from core security.verifyPassword.
    /// Enrollment fails honestly if the OS store or current authentication policy fails.
    pub(crate) fn store_verified(&self, password: &str) -> Result<(), String> {
        if password.is_empty() {
            return Err("A verified, nonempty master password is required.".to_owned());
        }
        let _operation = self.lock()?;
        let availability = platform::availability()?;
        if availability != "available" {
            return Err(format!("Native authentication is unavailable ({availability})."));
        }
        platform::store(&self.account, password)
    }

    /// Idempotent for an absent credential, including after biometric enrollment changes.
    pub(crate) fn delete(&self) -> Result<(), String> {
        let _operation = self.lock()?;
        platform::delete(&self.account)
    }

    /// May present OS authentication UI only after an explicit user unlock request.
    /// On Windows the HWND comes from the native main window, never the frontend.
    pub(crate) fn authenticate(
        &self,
        reason: &str,
        native_window_handle: Option<isize>,
    ) -> Result<NativeSecret, String> {
        if reason.trim().is_empty() {
            return Err("A reason is required for native authentication.".to_owned());
        }
        let _operation = self.lock()?;
        platform::authenticate(&self.account, reason, native_window_handle)
    }

    fn lock(&self) -> Result<MutexGuard<'_, ()>, String> {
        self.operation.try_lock().map_err(|error| match error {
            TryLockError::WouldBlock => "Another native authentication operation is in progress.".to_owned(),
            TryLockError::Poisoned(_) => "Native authentication is unavailable after a failed operation.".to_owned(),
        })
    }
}
