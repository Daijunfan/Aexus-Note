use std::path::Path;

use objc2::{
    rc::{autoreleasepool, Retained},
    AnyThread,
};
use objc2_app_kit::{NSBitmapImageFileType, NSBitmapImageRep, NSImage};
use objc2_core_foundation::{CFBoolean, CFDictionary, CFNumber, CFRetained, CFType, CFURL};
use objc2_core_graphics::CGImage;
use objc2_foundation::{NSArray, NSDictionary, NSSize, NSString, NSURL};
use objc2_image_io::{
    kCGImageSourceCreateThumbnailFromImageAlways, kCGImageSourceCreateThumbnailWithTransform,
    kCGImageSourceShouldCache, kCGImageSourceShouldCacheImmediately,
    kCGImageSourceThumbnailMaxPixelSize, CGImageSource,
};
use objc2_pdf_kit::{PDFDisplayBox, PDFDocument};
use objc2_vision::{VNImageRequestHandler, VNRecognizeTextRequest, VNRequest, VNRequestTextRecognitionLevel};

use super::{nonempty_text, MAX_IMAGE_DIMENSION};

pub(super) fn extract(path: &Path, kind: &str) -> Result<Option<String>, String> {
    autoreleasepool(|_| match kind {
        "image" | "sketch" => image_text(path),
        "pdf" => pdf_text(path),
        _ => Err(format!("Unsupported macOS text extraction kind: {kind}")),
    })
}

fn thumbnail(path: &Path) -> Result<CFRetained<CGImage>, String> {
    let url = CFURL::from_file_path(path)
        .ok_or_else(|| "Cannot create the attachment file URL.".to_owned())?;
    // SAFETY: ImageIO's exported option keys are immutable framework constants.
    // CFDictionary retains each correctly typed CFBoolean/CFNumber value.
    let source_options = CFDictionary::<CFType, CFType>::from_slices(
        &[unsafe { kCGImageSourceShouldCache }.as_ref()],
        &[CFBoolean::new(false).as_ref()],
    );
    // SAFETY: URL and dictionary remain alive during ImageIO's read-only call.
    let source = unsafe { CGImageSource::with_url(&url, Some(source_options.as_opaque())) }
        .ok_or_else(|| "ImageIO cannot open this attachment image.".to_owned())?;

    let maximum = CFNumber::new_i64(i64::from(MAX_IMAGE_DIMENSION));
    let options = CFDictionary::<CFType, CFType>::from_slices(
        &[
            unsafe { kCGImageSourceCreateThumbnailFromImageAlways }.as_ref(),
            unsafe { kCGImageSourceCreateThumbnailWithTransform }.as_ref(),
            unsafe { kCGImageSourceShouldCacheImmediately }.as_ref(),
            unsafe { kCGImageSourceThumbnailMaxPixelSize }.as_ref(),
        ],
        &[
            CFBoolean::new(true).as_ref(),
            CFBoolean::new(true).as_ref(),
            CFBoolean::new(true).as_ref(),
            maximum.as_ref(),
        ],
    );
    // SAFETY: The options use the documented ImageIO key/value types and index 0.
    let image = unsafe { source.thumbnail_at_index(0, Some(options.as_opaque())) }
        .or_else(|| unsafe { source.image_at_index(0, None) })
        .ok_or_else(|| "ImageIO cannot decode this attachment image.".to_owned())?;
    // The native app has a full-image fallback. Keep that fallback only when it
    // also respects the worker's pixel bound; never feed an unbounded bitmap.
    let width = CGImage::width(Some(&image));
    let height = CGImage::height(Some(&image));
    if width == 0 || height == 0 {
        return Err("The attachment image has no pixels.".into());
    }
    if width > MAX_IMAGE_DIMENSION as usize || height > MAX_IMAGE_DIMENSION as usize {
        return Err("ImageIO could not create an OCR thumbnail within 2560 pixels.".into());
    }
    Ok(image)
}

fn image_text(path: &Path) -> Result<Option<String>, String> {
    let image = thumbnail(path)?;
    let request = VNRecognizeTextRequest::new();
    request.setRecognitionLevel(VNRequestTextRecognitionLevel::Accurate);
    request.setUsesLanguageCorrection(true);
    let languages = NSArray::from_retained_slice(&[
        NSString::from_str("zh-Hans"),
        NSString::from_str("zh-Hant"),
        NSString::from_str("en-US"),
    ]);
    request.setRecognitionLanguages(&languages);
    let options = NSDictionary::new();
    // SAFETY: An empty options dictionary has no incorrectly typed auxiliary
    // values. The immutable CGImage remains retained throughout performRequests.
    let handler = unsafe {
        VNImageRequestHandler::initWithCGImage_options(
            VNImageRequestHandler::alloc(),
            &image,
            &options,
        )
    };
    let requests = NSArray::<VNRequest>::from_slice(&[&request]);
    handler
        .performRequests_error(&requests)
        .map_err(|error| format!("Vision text recognition failed: {error}"))?;

    let mut lines = Vec::new();
    if let Some(observations) = request.results() {
        for index in 0..observations.count() {
            let observation = observations.objectAtIndex(index);
            if let Some(candidate) = observation.topCandidates(1).firstObject() {
                lines.push(candidate.string().to_string());
            }
        }
    }
    Ok(nonempty_text(lines.join("\n")))
}

fn open_pdf(path: &Path) -> Result<Retained<PDFDocument>, String> {
    let url = NSURL::from_file_path(path)
        .ok_or_else(|| "Cannot create the PDF attachment file URL.".to_owned())?;
    // SAFETY: PDFKit objects are created, read, and released on this same worker.
    // No PDFView, delegate, mutation, or cross-thread sharing is involved.
    let document = unsafe { PDFDocument::initWithURL(PDFDocument::alloc(), &url) }
        .ok_or_else(|| "PDFKit cannot open this PDF attachment.".to_owned())?;
    // PDFKit may already have opened an encrypted file with an empty password.
    // Neither caller attempts to unlock a document or request credentials.
    if unsafe { document.isLocked() } {
        return Err("The PDF attachment requires a password.".into());
    }
    Ok(document)
}

fn preview_png(image: &NSImage) -> Result<Vec<u8>, String> {
    let tiff = image.TIFFRepresentation()
        .ok_or_else(|| "PDFKit returned no thumbnail bitmap.".to_owned())?;
    let bitmap = NSBitmapImageRep::imageRepWithData(&tiff)
        .ok_or_else(|| "AppKit cannot read the PDF thumbnail bitmap.".to_owned())?;
    if bitmap.pixelsWide() <= 0 || bitmap.pixelsHigh() <= 0 {
        return Err("The PDF thumbnail has no pixels.".into());
    }
    // SAFETY: An empty dictionary requests AppKit's default lossless PNG encoding.
    let data = unsafe {
        bitmap.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new())
    }.ok_or_else(|| "AppKit cannot encode the PDF thumbnail as PNG.".to_owned())?;
    let bytes = data.to_vec();
    if !bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err("The PDF thumbnail has no valid PNG signature.".into());
    }
    Ok(bytes)
}

pub(super) fn pdf_preview(path: &Path) -> Result<(Vec<u8>, u32), String> {
    autoreleasepool(|_| {
        let document = open_pdf(path)?;
        // SAFETY: The worker owns the unlocked document until rendering finishes.
        let count = u32::try_from(unsafe { document.pageCount() })
            .map_err(|_| "The PDF attachment has too many pages.".to_owned())?;
        if count == 0 {
            return Err("The PDF attachment has no pages.".into());
        }
        let page = unsafe { document.pageAtIndex(0) }
            .ok_or_else(|| "PDFKit cannot read the first PDF page.".to_owned())?;
        let crop = unsafe { page.boundsForBox(PDFDisplayBox::CropBox) }.size;
        if !crop.width.is_finite() || !crop.height.is_finite() || crop.width <= 0.0 || crop.height <= 0.0 {
            return Err("The first PDF page has an invalid crop box.".into());
        }
        // Match AexusRenderCache's square request. PDFKit handles rotation and
        // fits the crop box while preserving the page's aspect ratio.
        let side = f64::from(super::PDF_PREVIEW_LIMIT);
        let image = unsafe {
            page.thumbnailOfSize_forBox(NSSize::new(side, side), PDFDisplayBox::CropBox)
        };
        Ok((preview_png(&image)?, count))
    })
}

fn pdf_text(path: &Path) -> Result<Option<String>, String> {
    let document = open_pdf(path)?;
    let mut output = String::new();
    let count = unsafe { document.pageCount() };
    for index in 0..count {
        let page = unsafe { document.pageAtIndex(index) }
            .ok_or_else(|| format!("PDFKit cannot read PDF page {}.", index + 1))?;
        if let Some(text) = unsafe { page.string() } {
            super::append_pdf_page(&mut output, &text.to_string());
        }
    }
    Ok((!output.is_empty()).then_some(output))
}
