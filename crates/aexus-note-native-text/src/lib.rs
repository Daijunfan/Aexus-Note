//! Blocking, read-only extraction and PDF thumbnails for authorized attachments.
//!
//! The caller owns authorization, background scheduling, and the later transactional
//! attachment.ocr.update. This crate never opens the database or launches a UI.

use std::path::{Path, PathBuf};

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "windows")]
mod windows_pdf;
#[cfg(target_os = "windows")]
mod pdfium_bindings;
#[cfg(target_os = "windows")]
mod pdfium_document;

#[cfg(any(target_os = "macos", target_os = "windows"))]
const MAX_IMAGE_DIMENSION: u32 = 2560;

#[cfg(any(target_os = "macos", target_os = "windows"))]
const PDF_PREVIEW_LIMIT: u32 = 360 * 2;

/// PNG of the first visible page plus the count from that same document.
/// The caller resolves the attachment ID and verifies access before and after.
pub fn pdf_preview(path: &Path) -> Result<(Vec<u8>, u32), String> {
    if !path.is_absolute() || !path.is_file() {
        return Err("PDF previews require an existing absolute attachment path.".into());
    }
    #[cfg(target_os = "macos")]
    {
        macos::pdf_preview(path)
    }
    #[cfg(target_os = "windows")]
    {
        windows_pdf::preview(path)
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        Err("Native PDF previews require macOS or Windows.".into())
    }
}

/// Record the absolute resource directory provided by the host or CLI.
///
/// On Windows this resolves only `pdfium/pdfium.dll` under that directory. The
/// library is loaded lazily, so a missing PDF engine never disables image OCR.
/// Other platforms do not need a bundled engine and ignore the supplied result.
pub fn configure_resources(resource_dir: Result<PathBuf, String>) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        windows_pdf::configure_resources(resource_dir)
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = resource_dir;
        Ok(())
    }
}

/// Extract image/sketch OCR or selectable PDF text on a background worker.
///
/// None means a successfully processed document contains no searchable text, or
/// the known attachment kind is audio/file. Actual decoding and platform failures
/// are errors so the caller can leave the attachment pending and report the cause.
pub fn extract(path: &Path, kind: &str) -> Result<Option<String>, String> {
    match kind {
        "audio" | "file" => return Ok(None),
        "image" | "sketch" | "pdf" => {}
        _ => return Err(format!("Unsupported attachment kind for text extraction: {kind}")),
    }

    let metadata = std::fs::metadata(path)
        .map_err(|error| format!("Cannot read the attachment for text extraction: {error}"))?;
    if !metadata.is_file() {
        return Err("Text extraction requires a regular attachment file.".into());
    }

    #[cfg(target_os = "macos")]
    {
        macos::extract(path, kind)
    }
    #[cfg(target_os = "windows")]
    {
        windows::extract(path, kind)
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        Err("Native attachment text extraction is supported on macOS and Windows.".into())
    }
}

#[cfg(any(target_os = "macos", target_os = "windows"))]
fn nonempty_text(text: String) -> Option<String> {
    let trimmed = text.trim();
    if trimmed.is_empty() { None }
    else if trimmed.len() == text.len() { Some(text) }
    else { Some(trimmed.to_owned()) }
}

// Accumulate one page at a time. Keep only the final string and the current
// page alive, preserving the existing single separator between nonempty pages.
#[cfg(any(target_os = "macos", target_os = "windows"))]
fn append_pdf_page(output: &mut String, text: &str) {
    let page = text.trim();
    if page.is_empty() { return; }
    if !output.is_empty() { output.push('\n'); }
    output.push_str(page);
}
