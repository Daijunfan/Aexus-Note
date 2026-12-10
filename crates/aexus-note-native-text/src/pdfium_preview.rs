//! Render a single bounded first page. No handles or borrowed input leave the
//! PDFium critical section; the PNG encoder runs after the process-wide lock.
use super::{Document, Pdfium};
use crate::PDF_PREVIEW_LIMIT;

const FPDF_BITMAP_BGRA: i32 = 4;
const FPDF_ANNOT: i32 = 1;

pub(crate) struct Preview {
    pixels: Vec<u8>,
    width: u32,
    height: u32,
    pages: u32,
}

pub(crate) fn render(api: &Pdfium, bytes: &[u8]) -> Result<Preview, String> {
    let document = Document::open(api, bytes)?;
    // SAFETY: Document and page handles are alive under the PDFium engine lock.
    let count = unsafe { (api.page_count)(document.raw.as_ptr()) };
    if count <= 0 {
        return Err("The PDF has no readable first page.".into());
    }
    let page = document.page(0)?;
    let raw = page.raw.as_ptr();
    let (w, h) = unsafe { (f64::from((api.width)(raw)), f64::from((api.height)(raw))) };
    if !w.is_finite() || !h.is_finite() || w <= 0.0 || h <= 0.0 {
        return Err("The PDF page has invalid dimensions.".into());
    }
    let scale = f64::from(PDF_PREVIEW_LIMIT) / w.max(h);
    let dimension = |value: f64| (value * scale).round().clamp(1.0, f64::from(PDF_PREVIEW_LIMIT)) as i32;
    let width = dimension(w);
    let height = dimension(h);
    let stride = width * 4;
    let mut pixels = vec![255_u8; (stride * height) as usize];
    // SAFETY: BGRA has a 4-byte stride per pixel. The dimensions are 1..=720.
    // This fixed white buffer outlives the synchronous render and destroy calls.
    // The bitmap borrows its storage; PDFium never frees an external buffer.
    unsafe {
        let bitmap = (api.create_bitmap)(width, height, FPDF_BITMAP_BGRA, pixels.as_mut_ptr().cast(), stride);
        if bitmap.is_null() {
            return Err("PDFium could not allocate the first-page bitmap.".into());
        }
        (api.render_bitmap)(bitmap, raw, 0, 0, width, height, 0, FPDF_ANNOT);
        (api.destroy_bitmap)(bitmap);
    }
    Ok(Preview { pixels, width: width as u32, height: height as u32, pages: count as u32 })
}

impl Preview {
    pub(crate) fn into_png(mut self) -> Result<(Vec<u8>, u32), String> {
        for pixel in self.pixels.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
        }
        let mut bytes = Vec::new();
        let mut encoder = png::Encoder::new(&mut bytes, self.width, self.height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder.write_header().map_err(|error| error.to_string())?;
        writer.write_image_data(&self.pixels).map_err(|error| error.to_string())?;
        writer.finish().map_err(|error| error.to_string())?;
        Ok((bytes, self.pages))
    }
}
