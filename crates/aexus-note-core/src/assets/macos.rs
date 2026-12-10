//! Extension type metadata from the same macOS type registry as AttachmentStore.
//! No data file is opened by this adapter and no UI is initialized.
#![deny(unsafe_op_in_unsafe_fn)]
use std::{ffi::{c_char, c_void, CStr}, path::Path, ptr};

type StringRef = *const c_void;
const UTF8: u32 = 0x0800_0100;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFStringCreateWithBytes(
        allocator: *const c_void, bytes: *const u8, length: isize, encoding: u32, external: u8,
    ) -> StringRef;
    fn CFStringGetLength(value: StringRef) -> isize;
    fn CFStringGetMaximumSizeForEncoding(length: isize, encoding: u32) -> isize;
    fn CFStringGetCString(value: StringRef, buffer: *mut c_char, size: isize, encoding: u32) -> u8;
    fn CFRelease(value: *const c_void);
}

#[link(name = "CoreServices", kind = "framework")]
unsafe extern "C" {
    static kUTTagClassFilenameExtension: StringRef;
    static kUTTagClassMIMEType: StringRef;
    static kUTTypeData: StringRef;
    static kUTTypePDF: StringRef;
    static kUTTypeImage: StringRef;
    static kUTTypeAudio: StringRef;
    fn UTTypeCreatePreferredIdentifierForTag(
        tag_class: StringRef, tag: StringRef, conforms: StringRef,
    ) -> StringRef;
    fn UTTypeCopyPreferredTagWithClass(identifier: StringRef, tag_class: StringRef) -> StringRef;
    fn UTTypeConformsTo(identifier: StringRef, conforms: StringRef) -> u8;
}

/// Only Create/Copy results are owned. Framework constants are borrowed.
struct OwnedString(StringRef);

impl OwnedString {
    fn new(value: StringRef) -> Option<Self> {
        if value.is_null() { None } else { Some(Self(value)) }
    }

    fn text(&self) -> Option<String> {
        // SAFETY: The input is a live CFString. The writable length includes
        // the trailing NUL, and no C pointer is kept beyond this call.
        unsafe {
            let length = CFStringGetMaximumSizeForEncoding(CFStringGetLength(self.0), UTF8);
            let capacity = length.checked_add(1)?;
            let mut bytes = vec![0_u8; usize::try_from(capacity).ok()?];
            if capacity <= 0 || CFStringGetCString(self.0, bytes.as_mut_ptr().cast(), capacity, UTF8) == 0 {
                return None;
            }
            Some(CStr::from_bytes_until_nul(&bytes).ok()?.to_str().ok()?.to_owned())
        }
    }
}

impl Drop for OwnedString {
    fn drop(&mut self) {
        // SAFETY: Exactly one release for each successful Create/Copy.
        unsafe { CFRelease(self.0); }
    }
}

pub(super) fn infer(filename: &str) -> Option<super::InferredType> {
    let ext = Path::new(filename).extension()?.to_str()?.to_lowercase();
    if ext.is_empty() { return None; }
    // SAFETY: Each function borrows its live CFString arguments synchronously;
    // extension bytes are valid UTF-8 for the specified length.
    unsafe {
        let tag = OwnedString::new(CFStringCreateWithBytes(
            ptr::null(), ext.as_ptr(), isize::try_from(ext.len()).ok()?, UTF8, 0,
        ))?;
        let uti = OwnedString::new(UTTypeCreatePreferredIdentifierForTag(
            kUTTagClassFilenameExtension, tag.0, kUTTypeData,
        ))?;
        let mime = OwnedString::new(UTTypeCopyPreferredTagWithClass(uti.0, kUTTagClassMIMEType))
            .and_then(|tag| tag.text()).unwrap_or_else(|| "application/octet-stream".into());
        let kind = if UTTypeConformsTo(uti.0, kUTTypePDF) != 0 { "pdf" }
            else if UTTypeConformsTo(uti.0, kUTTypeImage) != 0 { "image" }
            else if UTTypeConformsTo(uti.0, kUTTypeAudio) != 0 { "audio" }
            else { super::kind_for_mime(&mime) };
        Some(super::InferredType { mime, identifier: Some(uti.text()?), kind })
    }
}
