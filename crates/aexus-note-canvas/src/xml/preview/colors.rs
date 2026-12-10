type Rgb = (f64, f64, f64);

fn parse_hex(raw: &str) -> Option<Rgb> {
    let hex = raw.trim().strip_prefix('#')?;
    let expanded = if hex.len() == 3 {
        hex.chars().flat_map(|character| [character, character]).collect::<String>()
    } else {
        hex.to_owned()
    };
    if expanded.len() != 6 {
        return None;
    }
    let value = u32::from_str_radix(&expanded, 16).ok()?;
    Some((
        f64::from((value >> 16) & 0xFF) / 255.0,
        f64::from((value >> 8) & 0xFF) / 255.0,
        f64::from(value & 0xFF) / 255.0,
    ))
}

fn format_hex(rgb: Rgb) -> String {
    fn channel(value: f64) -> u8 {
        (value * 255.0).round().clamp(0.0, 255.0) as u8
    }
    format!("#{:02X}{:02X}{:02X}", channel(rgb.0), channel(rgb.1), channel(rgb.2))
}

fn luminance(rgb: Rgb) -> f64 {
    0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2
}

pub(super) fn dark(fill: &str, stroke: &str, font_color: &str) -> (String, String, String) {
    let resolved_stroke = if stroke == "none" {
        stroke.to_owned()
    } else if let Some(rgb) = parse_hex(stroke) {
        let lightness = luminance(rgb);
        if lightness < 0.18 {
            "#94A3B8".to_owned()
        } else if lightness < 0.55 {
            format_hex((
                rgb.0 + (1.0 - rgb.0) * 0.34,
                rgb.1 + (1.0 - rgb.1) * 0.34,
                rgb.2 + (1.0 - rgb.2) * 0.34,
            ))
        } else {
            stroke.to_owned()
        }
    } else {
        "#60A5FA".to_owned()
    };

    let mut fill_is_dark = true;
    let resolved_fill = if fill == "none" {
        fill.to_owned()
    } else if let Some(rgb) = parse_hex(fill) {
        let lightness = luminance(rgb);
        if lightness > 0.58 {
            let tint = if resolved_stroke == "none" { stroke } else { &resolved_stroke };
            parse_hex(tint).map_or_else(|| "#282A32".to_owned(), |color| {
                format_hex((
                    0.157 * 0.82 + color.0 * 0.18,
                    0.165 * 0.82 + color.1 * 0.18,
                    0.196 * 0.82 + color.2 * 0.18,
                ))
            })
        } else {
            fill_is_dark = lightness < 0.50;
            fill.to_owned()
        }
    } else {
        "#282A32".to_owned()
    };
    let resolved_font = parse_hex(font_color).map_or_else(|| "#F1F5F9".to_owned(), |rgb| {
        if fill_is_dark && luminance(rgb) < 0.62 {
            "#F1F5F9".to_owned()
        } else {
            font_color.to_owned()
        }
    });
    (resolved_fill, resolved_stroke, resolved_font)
}
