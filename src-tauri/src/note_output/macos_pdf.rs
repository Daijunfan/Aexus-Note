//! CoreText pagination and CoreGraphics PDF output matching ImportExportService.
use objc2::rc::autoreleasepool;
use objc2_app_kit::NSBaselineOffsetAttributeName;
use objc2_core_foundation::{
    CFAttributedString, CFMutableData, CFRange, CFRetained, CGPoint, CGRect, CGSize,
};
use objc2_core_graphics::{
    CGContext, CGDataConsumer, CGPDFContextBeginPage, CGPDFContextClose,
    CGPDFContextCreate, CGPDFContextEndPage, CGPath,
};
use objc2_core_text::CTFramesetter;
use objc2_foundation::{NSAttributedString, NSMutableAttributedString, NSNumber, NSRange};

use crate::rich_text::{document::ExportSpan, macos::attributed_string};

struct PdfContext(CFRetained<CGContext>);

impl Drop for PdfContext {
    fn drop(&mut self) {
        CGPDFContextClose(Some(&self.0));
    }
}

/// PDFKit separates the system font's low underscore from the rest of the
/// line. A 1 pt lift at 13 pt keeps the real glyph on its original text line.
/// Apply after projection: neither RTF nor native printing should inherit it.
fn align_underscores(text: &NSMutableAttributedString, spans: &[ExportSpan]) {
    let mut location = 0;
    for span in spans {
        if !span.monospaced && span.text.contains('_') {
            let lift = NSNumber::numberWithDouble(f64::from(span.points) / 13.0);
            for (index, unit) in span.text.encode_utf16().enumerate() {
                if unit == u16::from(b'_') {
                    // SAFETY: The native projection concatenates the same spans.
                    // Each underscore is one UTF-16 unit. AppKit expects NSNumber.
                    unsafe {
                        text.addAttribute_value_range(
                            NSBaselineOffsetAttributeName, &lift, NSRange::new(location + index, 1),
                        );
                    }
                }
            }
        }
        location += span.text.encode_utf16().count();
    }
}

pub(super) fn render(spans: &[ExportSpan]) -> Result<Vec<u8>, String> {
    autoreleasepool(|_| {
        let attributed = attributed_string(spans);
        align_underscores(&attributed, spans);
        let length = isize::try_from(attributed.length())
            .map_err(|_| "The note exceeds CoreText's document length limit.".to_owned())?;
        let data = CFMutableData::new(None, 0)
            .ok_or_else(|| "Cannot allocate the native note PDF buffer.".to_owned())?;
        let consumer = CGDataConsumer::with_cf_data(Some(&data))
            .ok_or_else(|| "Cannot create the native note PDF consumer.".to_owned())?;
        let media_box = CGRect::new(CGPoint::ZERO, CGSize::new(612.0, 792.0));
        let printable = CGRect::new(CGPoint::new(54.0, 54.0), CGSize::new(504.0, 684.0));
        // SAFETY: The media box is a live CGRect; no auxiliary dictionary is supplied.
        let context = PdfContext(unsafe { CGPDFContextCreate(Some(&consumer), &media_box, None) }
            .ok_or_else(|| "Cannot create the native note PDF context.".to_owned())?);
        let native: &NSAttributedString = &attributed;
        // SAFETY: NSAttributedString and CFAttributedString are toll-free bridged.
        // The retained native string outlives its framesetter and every drawn frame.
        let cf_string = unsafe {
            &*std::ptr::from_ref(native).cast::<CFAttributedString>()
        };
        // SAFETY: The attributed string is valid, and a null transform means identity.
        let framesetter = unsafe { CTFramesetter::with_attributed_string(cf_string) };
        let path = unsafe { CGPath::with_rect(printable, std::ptr::null()) };
        let mut location = 0;
        loop {
            // SAFETY: No page/frame attributes are supplied, all objects are retained,
            // and the range is a valid suffix measured in UTF-16 code units.
            unsafe {
                CGPDFContextBeginPage(Some(&context.0), None);
                let frame = framesetter.frame(CFRange { location, length: 0 }, &path, None);
                frame.draw(&context.0);
                let visible = frame.visible_string_range();
                CGPDFContextEndPage(Some(&context.0));
                if visible.length == 0 {
                    break;
                }
                location = location.checked_add(visible.length)
                    .ok_or_else(|| "CoreText returned an invalid pagination range.".to_owned())?;
                if location >= length {
                    break;
                }
            }
        }
        // Closing finalizes the PDF before its backing data is copied to Rust.
        drop(context);
        let bytes = data.to_vec();
        if !bytes.starts_with(b"%PDF-") {
            return Err("CoreGraphics did not return a valid note PDF.".to_owned());
        }
        Ok(bytes)
    })
}
