use std::{fs, path::{Path, PathBuf}, thread};

use super::{document::ExportSpan, windows_control::NativeControl};

pub(super) fn read_text(path: &Path, extension: &str) -> Result<String, String> {
    let source = if extension == "rtfd" { package_rtf(path)? } else { path.to_owned() };
    let bytes = fs::read(&source).map_err(|error| format!("Cannot read RTF: {error}"))?;
    if !bytes.trim_ascii_start().starts_with(b"{\\rtf") {
        return Err("The selected source does not contain a genuine RTF document.".into());
    }
    // RichEdit does not resolve AppKit's package attachment control. Do not
    // silently drop the object-replacement text that NSAttributedString returns.
    if extension == "rtfd" && contains_control(&bytes, b"\\NeXTGraphic") {
        return Err("This RTFD package uses Apple attachment references that Windows RichEdit cannot decode. Import the package on macOS or export it as RTF first.".into());
    }
    native_worker(move || NativeControl::new()?.read_rtf(&bytes))
}

pub(super) fn write_rtf(spans: &[ExportSpan]) -> Result<Vec<u8>, String> {
    native_worker(|| NativeControl::new()?.write_rtf(spans))
}

fn package_rtf(path: &Path) -> Result<PathBuf, String> {
    if !path.is_dir() {
        return Err("Windows RTFD import requires a package directory containing TXT.rtf; serialized AppKit file wrappers are unsupported.".into());
    }
    let mut member = None;
    for entry in fs::read_dir(path).map_err(|error| error.to_string())? {
        let entry = entry.map_err(|error| error.to_string())?;
        if entry.file_name().to_string_lossy().eq_ignore_ascii_case("TXT.rtf") {
            if member.is_some() {
                return Err("The RTFD package has ambiguous TXT.rtf members.".into());
            }
            let candidate = entry.path();
            if !candidate.is_file() {
                return Err("The RTFD TXT.rtf member is not a regular file.".into());
            }
            member = Some(candidate);
        }
    }
    member.ok_or_else(|| "The RTFD package has no genuine TXT.rtf member.".into())
}

fn contains_control(bytes: &[u8], control: &[u8]) -> bool {
    bytes.windows(control.len()).any(|part| part.eq_ignore_ascii_case(control))
}

fn native_worker<T: Send>(work: impl FnOnce() -> Result<T, String> + Send) -> Result<T, String> {
    thread::scope(|scope| {
        let worker = thread::Builder::new().name("aexus-rich-text".into())
            .spawn_scoped(scope, work)
            .map_err(|error| format!("Cannot start the native rich-text worker: {error}"))?;
        worker.join().map_err(|_| "The native rich-text worker failed.".to_owned())?
    })
}
