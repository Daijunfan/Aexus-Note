//! Minimal ABI from the pinned chromium-8193 fpdfview.h / fpdf_text.h.
//! Read-only text and bitmap rendering. No form-fill, actions, JavaScript or XFA.

use std::{ffi::{c_char, c_int, c_uint, c_ulong, c_void}, path::Path, ptr};
use libloading::os::windows::{
    Library, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32,
};

pub(super) const FPDF_ERR_FILE: c_ulong = 2;
pub(super) const FPDF_ERR_FORMAT: c_ulong = 3;
pub(super) const FPDF_ERR_PASSWORD: c_ulong = 4;
pub(super) const FPDF_ERR_SECURITY: c_ulong = 5;
pub(super) const FPDF_ERR_PAGE: c_ulong = 6;

#[repr(C)]
pub(super) struct RawDocument { _private: [u8; 0] }
#[repr(C)]
pub(super) struct RawPage { _private: [u8; 0] }
#[repr(C)]
pub(super) struct RawBitmap { _private: [u8; 0] }
#[repr(C)]
pub(super) struct RawTextPage { _private: [u8; 0] }

/// Complete pinned header layout, initialized with its stable version-2 subset.
#[repr(C)]
struct LibraryConfig {
    version: c_int,
    user_font_paths: *const *const c_char,
    isolate: *mut c_void,
    v8_embedder_slot: c_uint,
    platform: *mut c_void,
    renderer_type: c_int,
    font_library_type: c_int,
    brotli_enabled: c_int,
    isolate_per_document: c_int,
}

pub(super) struct Pdfium {
    pub load_document: unsafe extern "system" fn(*const c_void, usize, *const c_char) -> *mut RawDocument,
    pub close_document: unsafe extern "system" fn(*mut RawDocument),
    pub last_error: unsafe extern "system" fn() -> c_ulong,
    pub page_count: unsafe extern "system" fn(*mut RawDocument) -> c_int,
    pub load_page: unsafe extern "system" fn(*mut RawDocument, c_int) -> *mut RawPage,
    pub close_page: unsafe extern "system" fn(*mut RawPage),
    pub width: unsafe extern "system" fn(*mut RawPage) -> f32,
    pub height: unsafe extern "system" fn(*mut RawPage) -> f32,
    pub create_bitmap: unsafe extern "system" fn(c_int, c_int, c_int, *mut c_void, c_int) -> *mut RawBitmap,
    pub destroy_bitmap: unsafe extern "system" fn(*mut RawBitmap),
    pub render_bitmap: unsafe extern "system" fn(
        *mut RawBitmap, *mut RawPage, c_int, c_int, c_int, c_int, c_int, c_int,
    ),
    pub load_text_page: unsafe extern "system" fn(*mut RawPage) -> *mut RawTextPage,
    pub close_text_page: unsafe extern "system" fn(*mut RawTextPage),
    pub count_chars: unsafe extern "system" fn(*mut RawTextPage) -> c_int,
    pub get_unicode: unsafe extern "system" fn(*mut RawTextPage, c_int) -> c_uint,
    pub has_unicode_map_error: unsafe extern "system" fn(*mut RawTextPage, c_int) -> c_int,
    destroy: unsafe extern "system" fn(),
    // Every copied function pointer is bounded by this retained DLL lifetime.
    _library: Library,
}

impl Pdfium {
    /// Called only while the process-wide PDFium mutex is held. The application
    /// pins this instance for its process lifetime; individual documents use RAII.
    pub(super) fn load(path: &Path) -> Result<Self, String> {
        if !path.is_absolute() {
            return Err("The PDFium resource path must be absolute.".into());
        }
        if !path.is_file() {
            return Err("The bundled PDF text engine is missing (pdfium/pdfium.dll).".into());
        }
        let path = path.canonicalize()
            .map_err(|error| format!("Cannot resolve the bundled PDF text engine: {error}"))?;
        // SAFETY: Only the Manager-pinned, architecture-specific application
        // resource is loaded. Its dependent DLL search excludes PATH and cwd.
        let library = unsafe {
            Library::load_with_flags(
                path.as_os_str(), LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32,
            )
        }.map_err(|error| format!("Cannot load the bundled PDF text engine for this Windows architecture: {error}"))?;
        // SAFETY: Each signature is transcribed from both pinned Windows headers.
        // All symbols must resolve before initialization, so failure unloads cleanly.
        let (initialize, api) = unsafe {
            let initialize: unsafe extern "system" fn(*const LibraryConfig) =
                symbol(&library, b"FPDF_InitLibraryWithConfig\0")?;
            let api = Self {
                load_document: symbol(&library, b"FPDF_LoadMemDocument64\0")?,
                close_document: symbol(&library, b"FPDF_CloseDocument\0")?,
                last_error: symbol(&library, b"FPDF_GetLastError\0")?,
                page_count: symbol(&library, b"FPDF_GetPageCount\0")?,
                load_page: symbol(&library, b"FPDF_LoadPage\0")?,
                close_page: symbol(&library, b"FPDF_ClosePage\0")?,
                width: symbol(&library, b"FPDF_GetPageWidthF\0")?,
                height: symbol(&library, b"FPDF_GetPageHeightF\0")?,
                create_bitmap: symbol(&library, b"FPDFBitmap_CreateEx\0")?,
                destroy_bitmap: symbol(&library, b"FPDFBitmap_Destroy\0")?,
                render_bitmap: symbol(&library, b"FPDF_RenderPageBitmap\0")?,
                load_text_page: symbol(&library, b"FPDFText_LoadPage\0")?,
                close_text_page: symbol(&library, b"FPDFText_ClosePage\0")?,
                count_chars: symbol(&library, b"FPDFText_CountChars\0")?,
                get_unicode: symbol(&library, b"FPDFText_GetUnicode\0")?,
                has_unicode_map_error: symbol(&library, b"FPDFText_HasUnicodeMapError\0")?,
                destroy: symbol(&library, b"FPDF_DestroyLibrary\0")?,
                _library: library,
            };
            (initialize, api)
        };
        let config = LibraryConfig {
            version: 2, user_font_paths: ptr::null(), isolate: ptr::null_mut(),
            v8_embedder_slot: 0, platform: ptr::null_mut(), renderer_type: 0,
            font_library_type: 0, brotli_enabled: 0, isolate_per_document: 0,
        };
        // SAFETY: Version 2 consumes the documented prefix and uses default
        // fonts. The pinned binary disables V8/XFA; no action API is ever called.
        unsafe { initialize(&config) };
        Ok(api)
    }
}

impl Drop for Pdfium {
    fn drop(&mut self) {
        // SAFETY: The global owner outlives all borrowed document/page handles.
        // The DLL field is still retained throughout native teardown.
        unsafe { (self.destroy)() };
    }
}

unsafe fn symbol<T: Copy>(library: &Library, name: &[u8]) -> Result<T, String> {
    // SAFETY: The private call sites specify the exact pinned C ABI function type.
    unsafe { library.get::<T>(name) }.map(|symbol| *symbol).map_err(|error| {
        let name = String::from_utf8_lossy(name.strip_suffix(&[0]).unwrap_or(name));
        format!("The bundled PDF text engine lacks required symbol {name}: {error}")
    })
}
