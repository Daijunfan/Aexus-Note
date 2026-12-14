//! Shared sRGB luminance and contrast helpers.

pub(crate) const DARK_PAPER_LUMINANCE: f64 = 0.4;
pub(crate) const MIN_TEXT_CONTRAST: f64 = 4.5;

/// Native dark-paper classification uses weighted components without gamma.
pub(crate) fn brightness([r, g, b]: [f64; 3]) -> f64 {
    0.2126 * r + 0.7152 * g + 0.0722 * b
}

/// WCAG relative luminance of unquantized sRGB components.
pub(crate) fn relative_luminance(rgb: [f64; 3]) -> f64 {
    fn linear(channel: f64) -> f64 {
        if channel <= 0.04045 {
            channel / 12.92
        } else {
            ((channel + 0.055) / 1.055).powf(2.4)
        }
    }
    brightness(rgb.map(linear))
}

pub(crate) fn contrast_ratio(background: f64, foreground: f64) -> f64 {
    (background.max(foreground) + 0.05) / (background.min(foreground) + 0.05)
}
