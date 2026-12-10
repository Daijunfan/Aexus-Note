//! Touch ID-only data protection Keychain. The ACL binds access to the current
//! biometric enrollment and device; no login-password/watch fallback is added.

use core_foundation::base::{CFType, CFTypeRef, TCFType};
use core_foundation::boolean::CFBoolean;
use core_foundation::data::CFData;
use core_foundation::dictionary::CFDictionary;
use core_foundation::string::{CFString, CFStringRef};
use objc2::rc::autoreleasepool;
use objc2_foundation::NSString;
use objc2_local_authentication::{LAContext, LAError, LAPolicy};
use security_framework::access_control::{ProtectionMode, SecAccessControl};
use security_framework::passwords::AccessControlOptions;
use security_framework_sys::base::{
    errSecAuthFailed as ERR_SEC_AUTH_FAILED, errSecDuplicateItem as ERR_SEC_DUPLICATE_ITEM,
    errSecItemNotFound as ERR_SEC_ITEM_NOT_FOUND, errSecSuccess as ERR_SEC_SUCCESS,
};
use security_framework_sys::item::{
    kSecAttrAccessControl, kSecAttrAccount, kSecAttrLabel, kSecAttrService,
    kSecAttrSynchronizable, kSecClass, kSecClassGenericPassword, kSecReturnAttributes,
    kSecReturnData, kSecUseAuthenticationContext, kSecUseDataProtectionKeychain, kSecValueData,
};
use security_framework_sys::keychain_item::{SecItemAdd, SecItemCopyMatching, SecItemDelete, SecItemUpdate};

use super::{NativeSecret, SERVICE};

pub(super) const SUPPORTED: bool = true;
pub(super) const METHOD: &str = "touchId";
pub(super) const CREDENTIAL_STORE: &str = "macOSKeychain";

// Security.framework/SecBase.h: omitted from security-framework-sys 2.17.
const ERR_SEC_USER_CANCELED: i32 = -128;
const ERR_SEC_INTERACTION_NOT_ALLOWED: i32 = -25308;

type Query = Vec<(CFString, CFType)>;

pub(super) fn availability() -> Result<&'static str, String> {
    autoreleasepool(|_| {
        // SAFETY: this worker creates and owns its context; a policy preflight displays no UI.
        let context = unsafe { LAContext::new() };
        match unsafe { context.canEvaluatePolicy_error(LAPolicy::DeviceOwnerAuthenticationWithBiometrics) } {
            Ok(()) => Ok("available"),
            Err(error) => Ok(match LAError(error.code()) {
                LAError::BiometryNotEnrolled | LAError::PasscodeNotSet => "notConfigured",
                LAError::BiometryNotAvailable | LAError::BiometryNotPaired | LAError::BiometryDisconnected => "notPresent",
                LAError::BiometryLockout => "lockedOut",
                _ => "unavailable",
            }),
        }
    })
}

pub(super) fn contains(account: &str) -> Result<bool, String> {
    autoreleasepool(|_| {
        let mut values = query(account, None);
        // SAFETY: the key is a Security.framework constant; the query requests metadata only.
        values.push(pair(unsafe { kSecReturnAttributes }, CFBoolean::true_value()));
        let dictionary = CFDictionary::from_CFType_pairs(&values);
        let mut output: CFTypeRef = std::ptr::null();
        // SAFETY: the dictionary and output slot remain alive throughout this synchronous call.
        let status = unsafe { SecItemCopyMatching(dictionary.as_concrete_TypeRef(), &mut output) };
        let _output = retained_output(output);
        match status {
            ERR_SEC_SUCCESS => Ok(true),
            ERR_SEC_ITEM_NOT_FOUND => Ok(false),
            _ => Err(keychain_error(status)),
        }
    })
}

pub(super) fn store(account: &str, password: &str) -> Result<(), String> {
    autoreleasepool(|_| {
        let access = SecAccessControl::create_with_protection(
            Some(ProtectionMode::AccessibleWhenUnlockedThisDeviceOnly),
            AccessControlOptions::BIOMETRY_CURRENT_SET.bits(),
        ).map_err(|error| keychain_error(error.code()))?;
        let data = CFData::from_buffer(password.as_bytes());
        let base = query(account, None);
        let mut values = base.clone();
        // SAFETY: all dictionary keys below are immutable framework constants.
        values.push(pair(unsafe { kSecAttrAccessControl }, access.clone()));
        values.push(pair(unsafe { kSecValueData }, data.clone()));
        values.push(pair(unsafe { kSecAttrLabel }, CFString::new("Aexus-Note-cross note password")));
        let dictionary = CFDictionary::from_CFType_pairs(&values);
        // SAFETY: Security copies values before returning; no result object is requested.
        let status = unsafe { SecItemAdd(dictionary.as_concrete_TypeRef(), std::ptr::null_mut()) };
        if status == ERR_SEC_SUCCESS {
            return Ok(());
        }
        if status != ERR_SEC_DUPLICATE_ITEM {
            return Err(keychain_error(status));
        }
        let matching = CFDictionary::from_CFType_pairs(&base);
        let update = CFDictionary::from_CFType_pairs(&[
            pair(unsafe { kSecAttrAccessControl }, access),
            pair(unsafe { kSecValueData }, data),
        ]);
        // SAFETY: existing credential matching is confined to this service/account.
        let status = unsafe { SecItemUpdate(matching.as_concrete_TypeRef(), update.as_concrete_TypeRef()) };
        if status == ERR_SEC_SUCCESS { Ok(()) } else { Err(keychain_error(status)) }
    })
}

pub(super) fn delete(account: &str) -> Result<(), String> {
    autoreleasepool(|_| {
        let dictionary = CFDictionary::from_CFType_pairs(&query(account, None));
        // SAFETY: this query identifies only the independent workspace credential.
        let status = unsafe { SecItemDelete(dictionary.as_concrete_TypeRef()) };
        match status {
            ERR_SEC_SUCCESS | ERR_SEC_ITEM_NOT_FOUND => Ok(()),
            _ => Err(keychain_error(status)),
        }
    })
}

pub(super) fn authenticate(
    account: &str,
    reason: &str,
    _native_window_handle: Option<isize>,
) -> Result<NativeSecret, String> {
    let state = availability()?;
    if state != "available" {
        return Err(format!("Touch ID is unavailable ({state})."));
    }
    autoreleasepool(|_| {
        let mut values = query(account, Some(reason));
        values.push(pair(unsafe { kSecReturnData }, CFBoolean::true_value()));
        let dictionary = CFDictionary::from_CFType_pairs(&values);
        let mut output: CFTypeRef = std::ptr::null();
        // SAFETY: only this explicitly requested lookup permits OS UI. A fresh
        // context and the stored BiometryCurrentSet ACL require biometric approval.
        let status = unsafe { SecItemCopyMatching(dictionary.as_concrete_TypeRef(), &mut output) };
        let output = retained_output(output);
        if status != ERR_SEC_SUCCESS {
            return Err(keychain_error(status));
        }
        let data = output.and_then(|value| value.downcast_into::<CFData>())
            .ok_or_else(|| "The native credential store returned invalid data.".to_owned())?;
        NativeSecret::from_bytes(data.bytes().to_vec())
    })
}

/// The Keychain documentation explicitly accepts LAContext as this dictionary value.
/// The retained CFType bridge keeps the Objective-C object alive until the query drops.
fn query(account: &str, reason: Option<&str>) -> Query {
    // SAFETY: the context is worker-local and is never reused after an authentication.
    let context = unsafe { LAContext::new() };
    unsafe {
        context.setInteractionNotAllowed(reason.is_none());
        context.setTouchIDAuthenticationAllowableReuseDuration(0.0);
        context.setLocalizedFallbackTitle(Some(&NSString::new()));
        if let Some(reason) = reason {
            context.setLocalizedReason(&NSString::from_str(reason));
        }
    }
    // SAFETY: LAContext is an NSObject accepted by kSecUseAuthenticationContext;
    // Core Foundation retains the bridged object through the dictionary callbacks.
    let context_value = unsafe {
        CFType::wrap_under_get_rule((&*context as *const LAContext).cast())
    };
    unsafe {
        vec![
            pair(kSecClass, CFString::wrap_under_get_rule(kSecClassGenericPassword)),
            pair(kSecAttrService, CFString::new(SERVICE)),
            pair(kSecAttrAccount, CFString::new(account)),
            pair(kSecAttrSynchronizable, CFBoolean::false_value()),
            pair(kSecUseDataProtectionKeychain, CFBoolean::true_value()),
            pair(kSecUseAuthenticationContext, context_value),
        ]
    }
}

fn pair(key: CFStringRef, value: impl TCFType) -> (CFString, CFType) {
    // SAFETY: callers supply only the immutable kSec* constants imported above.
    (unsafe { CFString::wrap_under_get_rule(key) }, value.into_CFType())
}

fn retained_output(output: CFTypeRef) -> Option<CFType> {
    if output.is_null() { None } else {
        // SAFETY: nonnull output is a retained object from SecItemCopyMatching.
        Some(unsafe { CFType::wrap_under_create_rule(output) })
    }
}

fn keychain_error(status: i32) -> String {
    match status {
        ERR_SEC_ITEM_NOT_FOUND => "Native authentication is not enrolled for this workspace. Enable it again.".to_owned(),
        ERR_SEC_USER_CANCELED => "Native authentication was canceled.".to_owned(),
        ERR_SEC_AUTH_FAILED => "Touch ID authentication was not approved.".to_owned(),
        ERR_SEC_INTERACTION_NOT_ALLOWED => "The Keychain is locked or requires authentication. Unlock the device and try again.".to_owned(),
        _ => format!("The native credential store could not complete the operation (OSStatus {status})."),
    }
}
