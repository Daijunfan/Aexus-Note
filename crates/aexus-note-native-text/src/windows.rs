use std::{marker::PhantomData, os::windows::ffi::OsStrExt, path::Path, rc::Rc};

use windows::{
    core::PCWSTR,
    Graphics::Imaging::{
        BitmapAlphaMode, BitmapDecoder, BitmapInterpolationMode, BitmapPixelFormat,
        BitmapTransform, ColorManagementMode, ExifOrientationMode,
    },
    Media::Ocr::OcrEngine,
    Storage::{FileAccessMode, Streams::IRandomAccessStream},
    Win32::System::WinRT::{
        CreateRandomAccessStreamOnFile, RoInitialize, RoUninitialize, RO_INIT_MULTITHREADED,
    },
};

use super::{nonempty_text, windows_pdf, MAX_IMAGE_DIMENSION};

/// A successful RoInitialize, including S_FALSE, needs one matching uninitialize.
/// Rc's marker prevents accidentally moving the guard to a different thread.
struct Apartment {
    _same_thread: PhantomData<Rc<()>>,
}

impl Apartment {
    fn enter() -> Result<Self, String> {
        // SAFETY: This service runs on the caller's blocking worker. A thread
        // already initialized as STA is rejected rather than changing its mode.
        unsafe { RoInitialize(RO_INIT_MULTITHREADED) }
            .map_err(|error| format!("Cannot initialize the Windows OCR worker: {error}"))?;
        Ok(Self { _same_thread: PhantomData })
    }
}

impl Drop for Apartment {
    fn drop(&mut self) {
        // SAFETY: This same-thread guard exists only after successful initialization.
        unsafe { RoUninitialize() };
    }
}

pub(super) fn extract(path: &Path, kind: &str) -> Result<Option<String>, String> {
    match kind {
        "image" | "sketch" => image_text(path),
        "pdf" => windows_pdf::extract(path),
        _ => Err(format!("Unsupported Windows text extraction kind: {kind}")),
    }
}

fn image_text(path: &Path) -> Result<Option<String>, String> {
    let _apartment = Apartment::enter()?;
    let engine = OcrEngine::TryCreateFromUserProfileLanguages().map_err(|error| {
        format!("Windows OCR is unavailable for the installed user languages: {error}")
    })?;
    let maximum = OcrEngine::MaxImageDimension()
        .map_err(|error| format!("Cannot determine the Windows OCR image limit: {error}"))?
        .min(MAX_IMAGE_DIMENSION);
    if maximum == 0 {
        return Err("Windows OCR reported an invalid image size limit.".into());
    }

    let file_name: Vec<u16> = path.as_os_str().encode_wide().chain([0]).collect();
    // StorageFile rejects the verbatim paths returned by Windows canonicalization.
    // SAFETY: The UTF-16 path and its trailing NUL stay live during the read-only call.
    let stream: IRandomAccessStream = unsafe {
        CreateRandomAccessStreamOnFile(PCWSTR(file_name.as_ptr()), FileAccessMode::Read.0 as u32)
    }
    .map_err(|error| format!("Cannot open the image attachment for Windows OCR: {error}"))?;
    let decoder = BitmapDecoder::CreateAsync(&stream)
        .and_then(|operation| operation.join())
        .map_err(|error| format!("Windows cannot decode this image attachment: {error}"))?;
    let width = decoder
        .PixelWidth()
        .map_err(|error| format!("Cannot read the attachment image width: {error}"))?;
    let height = decoder
        .PixelHeight()
        .map_err(|error| format!("Cannot read the attachment image height: {error}"))?;
    let (width, height) = thumbnail_dimensions(width, height, maximum)?;

    let transform = BitmapTransform::new()
        .map_err(|error| format!("Cannot create the OCR image transform: {error}"))?;
    transform
        .SetScaledWidth(width)
        .and_then(|()| transform.SetScaledHeight(height))
        .and_then(|()| transform.SetInterpolationMode(BitmapInterpolationMode::Fant))
        .map_err(|error| format!("Cannot configure the OCR image thumbnail: {error}"))?;
    let bitmap = decoder
        .GetSoftwareBitmapTransformedAsync(
            BitmapPixelFormat::Bgra8,
            BitmapAlphaMode::Premultiplied,
            &transform,
            ExifOrientationMode::RespectExifOrientation,
            ColorManagementMode::ColorManageToSRgb,
        )
        .and_then(|operation| operation.join())
        .map_err(|error| format!("Cannot decode the orientation-correct OCR thumbnail: {error}"))?;

    let result = engine
        .RecognizeAsync(&bitmap)
        .and_then(|operation| operation.join())
        .map_err(|error| format!("Windows text recognition failed: {error}"))?;
    let observations = result
        .Lines()
        .map_err(|error| format!("Cannot read the recognized text lines: {error}"))?;
    let count = observations
        .Size()
        .map_err(|error| format!("Cannot read the recognized text line count: {error}"))?;
    let mut lines = Vec::new();
    for index in 0..count {
        let line = observations
            .GetAt(index)
            .and_then(|line| line.Text())
            .map_err(|error| format!("Cannot read recognized text line {}: {error}", index + 1))?;
        lines.push(line.to_string_lossy());
    }
    Ok(nonempty_text(lines.join("\n")))
}

fn thumbnail_dimensions(width: u32, height: u32, maximum: u32) -> Result<(u32, u32), String> {
    if width == 0 || height == 0 {
        return Err("The attachment image has no pixels.".into());
    }
    let longest = width.max(height);
    if longest <= maximum {
        return Ok((width, height));
    }
    let scaled = |dimension: u32| {
        let value = (u64::from(dimension) * u64::from(maximum) / u64::from(longest)).max(1);
        u32::try_from(value).map_err(|_| "The OCR thumbnail dimensions are invalid.".to_owned())
    };
    Ok((scaled(width)?, scaled(height)?))
}
