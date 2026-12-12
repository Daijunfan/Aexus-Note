//! Borrowed RAII handles: text page → page → document → input bytes / PDFium.

#[path = "pdfium_preview.rs"]
pub(super) mod preview;

use std::ptr::NonNull;
use super::{
    append_pdf_page,
    pdfium_bindings::{
        Pdfium, RawDocument, RawPage, RawTextPage, FPDF_ERR_FILE, FPDF_ERR_FORMAT,
        FPDF_ERR_PASSWORD, FPDF_ERR_SECURITY, FPDF_ERR_PAGE,
    },
};

pub(super) fn extract(api: &Pdfium, bytes: &[u8]) -> Result<Option<String>, String> {
    let document = Document::open(api, bytes)?;
    // SAFETY: The document is live and the caller holds the global PDFium lock.
    let count = unsafe { (api.page_count)(document.raw.as_ptr()) };
    if count < 0 {
        return Err("The PDF text engine returned an invalid page count.".into());
    }
    let mut output = String::new();
    for index in 0..count {
        let page = document.page(index)?;
        let text_page = page.text_page()?;
        let text = text_page.text()
            .map_err(|error| format!("Cannot extract selectable text on PDF page {}: {error}", index + 1))?;
        if text.contains("\r\n") {
            append_pdf_page(&mut output, &text.replace("\r\n", "\n"));
        } else {
            append_pdf_page(&mut output, &text);
        }
    }
    Ok((!output.is_empty()).then_some(output))
}

struct Document<'a> {
    raw: NonNull<RawDocument>,
    api: &'a Pdfium,
    // FPDF_LoadMemDocument64 borrows this buffer until FPDF_CloseDocument.
    _bytes: &'a [u8],
}

impl<'a> Document<'a> {
    fn open(api: &'a Pdfium, bytes: &'a [u8]) -> Result<Self, String> {
        // SAFETY: The bytes remain borrowed by this owner; a null password asks
        // only for the empty/default password and never prompts or stores secrets.
        let raw = unsafe {
            (api.load_document)(bytes.as_ptr().cast(), bytes.len(), std::ptr::null())
        };
        let raw = NonNull::new(raw).ok_or_else(|| {
            // SAFETY: This is the immediately preceding failed LoadMemDocument64,
            // an API explicitly documented to set FPDF_GetLastError.
            let error = unsafe { (api.last_error)() };
            let reason = match error {
                FPDF_ERR_FILE => "the PDF could not be read",
                FPDF_ERR_FORMAT => "the PDF is malformed or unsupported",
                FPDF_ERR_PASSWORD => "the PDF requires a password",
                FPDF_ERR_SECURITY => "the PDF uses unsupported encryption",
                FPDF_ERR_PAGE => "the PDF contains invalid page data",
                _ => "the native PDF decoder failed",
            };
            format!("Cannot open the PDF attachment: {reason} (PDFium error {error}).")
        })?;
        Ok(Self { raw, api, _bytes: bytes })
    }

    fn page(&self, index: i32) -> Result<Page<'_>, String> {
        // SAFETY: index is bounded by the live document's page count.
        let raw = unsafe { (self.api.load_page)(self.raw.as_ptr(), index) };
        let raw = NonNull::new(raw)
            .ok_or_else(|| format!("The PDF text engine cannot read page {}.", index + 1))?;
        Ok(Page { raw, document: self })
    }
}

impl Drop for Document<'_> {
    fn drop(&mut self) {
        // SAFETY: Borrowing ensures all pages were dropped before the document.
        unsafe { (self.api.close_document)(self.raw.as_ptr()) };
    }
}

struct Page<'a> {
    raw: NonNull<RawPage>,
    document: &'a Document<'a>,
}

impl Page<'_> {
    fn text_page(&self) -> Result<TextPage<'_>, String> {
        // SAFETY: The page remains borrowed until the text-page guard drops.
        let raw = unsafe { (self.document.api.load_text_page)(self.raw.as_ptr()) };
        let raw = NonNull::new(raw)
            .ok_or_else(|| "The PDF text engine cannot prepare this page's selectable text.".to_owned())?;
        Ok(TextPage { raw, page: self })
    }
}

impl Drop for Page<'_> {
    fn drop(&mut self) {
        // SAFETY: All borrowed text-page guards have ended before this drop.
        unsafe { (self.document.api.close_page)(self.raw.as_ptr()) };
    }
}

struct TextPage<'a> {
    raw: NonNull<RawTextPage>,
    page: &'a Page<'a>,
}

impl TextPage<'_> {
    fn text(&self) -> Result<String, String> {
        let api = self.page.document.api;
        // SAFETY: The text-page handle and owning page/document remain live.
        let count = unsafe { (api.count_chars)(self.raw.as_ptr()) };
        if count < 0 {
            return Err("The native engine could not count the page's characters.".into());
        }
        let mut output = String::new();
        let mut index = 0;
        while index < count {
            let first = self.unicode(index)?;
            let scalar = if (0xd800..=0xdbff).contains(&first) {
                // Windows PDFium uses 16-bit wchar_t internally. A supplementary
                // mapping may occupy two adjacent indexes despite the u32 API.
                if index + 1 >= count {
                    return Err("The PDF ends with an unpaired Unicode high surrogate.".into());
                }
                let second = self.unicode(index + 1)?;
                if !(0xdc00..=0xdfff).contains(&second) {
                    return Err("The PDF contains an unpaired Unicode high surrogate.".into());
                }
                index += 1;
                0x10000 + ((first - 0xd800) << 10) + (second - 0xdc00)
            } else {
                first
            };
            let character = char::from_u32(scalar)
                .ok_or_else(|| "The PDF contains an invalid Unicode scalar or lone low surrogate.".to_owned())?;
            output.try_reserve(character.len_utf8())
                .map_err(|_| "Cannot allocate the PDF's decoded text.".to_owned())?;
            output.push(character);
            index += 1;
        }
        Ok(output)
    }

    fn unicode(&self, index: i32) -> Result<u32, String> {
        let api = self.page.document.api;
        // SAFETY: text() checks every index against FPDFText_CountChars. Both
        // calls are serialized with every other PDFium operation in the process.
        match unsafe { (api.has_unicode_map_error)(self.raw.as_ptr(), index) } {
            0 => {}
            1 => return Err(format!("Character {} has an invalid Unicode mapping; partial text was not indexed.", index + 1)),
            _ => return Err(format!("The native engine could not inspect Unicode mapping at character {}.", index + 1)),
        }
        let value = unsafe { (api.get_unicode)(self.raw.as_ptr(), index) };
        if value == 0 {
            return Err(format!("Character {} has no usable Unicode mapping; partial text was not indexed.", index + 1));
        }
        Ok(value)
    }
}

impl Drop for TextPage<'_> {
    fn drop(&mut self) {
        // SAFETY: The owning page/document/API are borrowed by this guard.
        unsafe { (self.page.document.api.close_text_page)(self.raw.as_ptr()) };
    }
}
