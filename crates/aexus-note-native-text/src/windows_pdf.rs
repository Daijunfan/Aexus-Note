//! Selectable text and explicit first-page previews share one pinned PDFium.
//! Neither extraction nor preview runs scripts, actions or form callbacks.

use std::{fs::{self, File}, io::Read, path::{Path, PathBuf}, sync::{Mutex, OnceLock}};
use super::{pdfium_bindings::Pdfium, pdfium_document};

static RESOURCE_DLL: OnceLock<Result<PathBuf, String>> = OnceLock::new();
// PDFium is not thread-safe. Keep initialization, every SDK call, and all handle
// drops under this one process-wide lock. The library stays pinned until exit.
static ENGINE: Mutex<Option<Pdfium>> = Mutex::new(None);

/// Record only the app resource directory; do not load native code or make image
/// OCR depend on the presence of the optional PDF engine during application setup.
pub(super) fn configure_resources(resource_directory: Result<PathBuf, String>) -> Result<(), String> {
    let location = resource_directory.and_then(|directory| {
        if !directory.is_absolute() {
            return Err("The application PDFium resource directory is not absolute.".into());
        }
        Ok(directory.join("pdfium").join("pdfium.dll"))
    });
    match RESOURCE_DLL.set(location.clone()) {
        Ok(()) => location.map(|_| ()),
        Err(attempted) if RESOURCE_DLL.get() == Some(&attempted) => attempted.map(|_| ()),
        Err(_) => Err("The native PDF resource directory was already configured differently.".into()),
    }
}

pub(super) fn extract(path: &Path) -> Result<Option<String>, String> {
    with_document(path, pdfium_document::extract)
}

pub(super) fn preview(path: &Path) -> Result<(Vec<u8>, u32), String> {
    with_document(path, pdfium_document::preview::render)?.into_png()
}

const MAX_PDF_BYTES: u64 = 128 * 1024 * 1024;

fn with_document<T>(
    path: &Path,
    operation: impl FnOnce(&Pdfium, &[u8]) -> Result<T, String>,
) -> Result<T, String> {
    let library_path = RESOURCE_DLL.get()
        .ok_or_else(|| "The native PDF engine has not been configured with application resources.".to_owned())?
        .as_ref().map_err(Clone::clone)?;
    let metadata = fs::metadata(path)
        .map_err(|error| format!("Cannot inspect the PDF attachment: {error}"))?;
    if metadata.len() > MAX_PDF_BYTES {
        return Err(format!("The PDF attachment exceeds the {} MB native processing limit.", MAX_PDF_BYTES / (1024 * 1024)));
    }
    let mut engine = ENGINE.lock()
        .map_err(|_| "The native PDF engine failed during an earlier operation; restart the application before retrying PDF extraction.".to_owned())?;
    if engine.is_none() {
        *engine = Some(Pdfium::load(library_path)?);
    }
    let api = engine.as_ref()
        .ok_or_else(|| "The native PDF engine could not be initialized.".to_owned())?;
    let file = File::open(path)
        .map_err(|error| format!("Cannot read the PDF attachment: {error}"))?;
    let mut bytes = Vec::with_capacity((metadata.len() as usize).min(64 * 1024 * 1024));
    file.take(MAX_PDF_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| format!("Cannot read the PDF attachment: {error}"))?;
    if (bytes.len() as u64) > MAX_PDF_BYTES {
        return Err(format!("The PDF attachment exceeds the {} MB native processing limit.", MAX_PDF_BYTES / (1024 * 1024)));
    }
    operation(api, &bytes)
}
