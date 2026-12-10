use std::{fs, path::Path};

use objc2::{rc::{autoreleasepool, Retained}, runtime::AnyObject, AnyThread};
use objc2_app_kit::{
    NSAttributedStringAppKitDocumentFormats, NSAttributedStringDocumentFormats,
    NSColor, NSDocumentTypeDocumentAttribute, NSDocumentTypeDocumentOption,
    NSFont, NSFontAttributeName, NSFontWeightBold, NSFontWeightRegular,
    NSFontWeightSemibold, NSForegroundColorAttributeName, NSRTFTextDocumentType,
};
use objc2_foundation::{
    NSAttributedString, NSData, NSDictionary, NSFileWrapper, NSFileWrapperReadingOptions,
    NSMutableAttributedString, NSRange, NSString, NSURL,
};

use super::document::{ExportSpan, FontWeight};

pub(super) fn read_text(path: &Path, extension: &str) -> Result<String, String> {
    autoreleasepool(|_| {
        let attributed = if extension == "rtfd" {
            let url = NSURL::from_path(path, path.is_dir(), None)
                .ok_or_else(|| "Cannot create the RTFD file URL.".to_owned())?;
            let wrapper = NSFileWrapper::initWithURL_options_error(
                NSFileWrapper::alloc(), &url, NSFileWrapperReadingOptions::Immediate,
            ).map_err(|error| format!("Cannot read the RTFD package: {error}"))?;
            // SAFETY: The wrapper is retained for the whole synchronous native
            // call. No document-attributes out pointer is requested.
            unsafe {
                NSAttributedString::initWithRTFDFileWrapper_documentAttributes(
                    NSAttributedString::alloc(), &wrapper, None,
                )
            }.ok_or_else(|| "AppKit cannot decode this RTFD package.".to_owned())?
        } else {
            let bytes = fs::read(path).map_err(|error| format!("Cannot read RTF: {error}"))?;
            let data = NSData::with_bytes(&bytes);
            // SAFETY: Framework constants are immutable NSStrings; the option
            // key's documented value is the RTF document-type NSString.
            let options = NSDictionary::<NSString, AnyObject>::from_slices(
                &[unsafe { NSDocumentTypeDocumentOption }],
                &[unsafe { NSRTFTextDocumentType }.as_ref()],
            );
            // SAFETY: The dictionary has the documented key/value classes and
            // all inputs remain alive until decoding completes.
            unsafe {
                NSAttributedString::initWithData_options_documentAttributes_error(
                    NSAttributedString::alloc(), &data, &options, None,
                )
            }.map_err(|error| format!("AppKit cannot decode this RTF file: {error}"))?
        };
        Ok(attributed.string().to_string())
    })
}

/// Shared native attributed projection for RTF, CoreText PDF and NSTextView print.
pub(crate) fn attributed_string(spans: &[ExportSpan]) -> Retained<NSMutableAttributedString> {
    let result = NSMutableAttributedString::new();
    let ink = NSColor::colorWithSRGBRed_green_blue_alpha(0.0, 0.0, 0.0, 1.0);
    for span in spans {
        // SAFETY: NSFontWeight constants are immutable framework values.
        let weight = unsafe {
            match span.weight {
                FontWeight::Regular => NSFontWeightRegular,
                FontWeight::Semibold => NSFontWeightSemibold,
                FontWeight::Bold => NSFontWeightBold,
            }
        };
        let font = if span.monospaced {
            NSFont::monospacedSystemFontOfSize_weight(f64::from(span.points), weight)
        } else {
            NSFont::systemFontOfSize_weight(f64::from(span.points), weight)
        };
        let attributes = NSDictionary::<NSString, AnyObject>::from_slices(
            &[unsafe { NSFontAttributeName }, unsafe { NSForegroundColorAttributeName }],
            &[font.as_ref(), ink.as_ref()],
        );
        let text = NSString::from_str(&span.text);
        // SAFETY: The font/color keys contain NSFont/NSColor respectively;
        // the initializer retains these attributes and the text.
        let piece = unsafe {
            NSAttributedString::initWithString_attributes(
                NSAttributedString::alloc(), &text, Some(&attributes),
            )
        };
        result.appendAttributedString(&piece);
    }
    result
}

pub(super) fn write_rtf(spans: &[ExportSpan]) -> Result<Vec<u8>, String> {
    autoreleasepool(|_| {
        let result = attributed_string(spans);
        let attributes = NSDictionary::<NSString, AnyObject>::from_slices(
            &[unsafe { NSDocumentTypeDocumentAttribute }],
            &[unsafe { NSRTFTextDocumentType }.as_ref()],
        );
        // SAFETY: This is a valid full UTF-16 range and the exported document
        // type key contains its documented NSString value.
        let data = unsafe {
            result.dataFromRange_documentAttributes_error(
                NSRange::new(0, result.length()), &attributes,
            )
        }.map_err(|error| format!("AppKit cannot encode the note as RTF: {error}"))?;
        Ok(data.to_vec())
    })
}
