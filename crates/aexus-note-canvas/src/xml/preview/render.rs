use super::{colors, exact_integer, ParsedPreview, PreviewBox};
use std::collections::{BTreeMap, BTreeSet};
use unicode_segmentation::UnicodeSegmentation;

fn escape_attribute(value: &str) -> String {
    crate::xml::escape_text(value).replace('"', "&quot;")
}

fn dimension(distance: f64, minimum: f64) -> String {
    let pixels = distance.ceil().max(minimum);
    if exact_integer(pixels) {
        (pixels as i64).to_string()
    } else {
        // Swift Double.description keeps dimensions wider than a 64-bit Int.
        // Such dimensions have a positive exponent, including its explicit '+'.
        format!("{pixels:e}").replace('e', "e+")
    }
}

fn unique_boxes(boxes: &[PreviewBox]) -> BTreeMap<&str, &PreviewBox> {
    let mut by_id = BTreeMap::new();
    let mut ambiguous = BTreeSet::new();
    for shape in boxes.iter().filter(|shape| !shape.id.is_empty()) {
        if by_id.insert(shape.id.as_str(), shape).is_some() {
            ambiguous.insert(shape.id.as_str());
        }
    }
    for id in ambiguous {
        by_id.remove(id);
    }
    by_id
}

pub(super) fn svg(parsed: &ParsedPreview, is_dark: bool) -> Option<String> {
    let first = parsed.boxes.first()?;
    let min_x = parsed.boxes.iter().map(|shape| shape.x).fold(first.x, f64::min) - 24.0;
    let min_y = parsed.boxes.iter().map(|shape| shape.y).fold(first.y, f64::min) - 24.0;
    let max_x = parsed.boxes.iter().map(|shape| shape.x + shape.width)
        .fold(first.x + first.width, f64::max) + 24.0;
    let max_y = parsed.boxes.iter().map(|shape| shape.y + shape.height)
        .fold(first.y + first.height, f64::max) + 24.0;
    let width = dimension(max_x - min_x, 200.0);
    let height = dimension(max_y - min_y, 120.0);
    let left = min_x.floor() as i64;
    let top = min_y.floor() as i64;
    let by_id = unique_boxes(&parsed.boxes);
    let connector_stroke = if is_dark { "#94A3B8" } else { "#475569" };
    let background = if is_dark { "#1E1E22" } else { "#FFFFFF" };
    let mut parts = vec![
        format!("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{width}\" height=\"{height}\" viewBox=\"{left} {top} {width} {height}\">"),
        format!("<defs><marker id=\"aexusArr\" viewBox=\"0 0 10 10\" refX=\"8\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"{connector_stroke}\"/></marker></defs>"),
        format!("<rect x=\"{left}\" y=\"{top}\" width=\"{width}\" height=\"{height}\" fill=\"{background}\"/>"),
    ];
    if parsed.omitted_invalid_geometry {
        parts.push("<!-- Unrepresentable shape geometry omitted. -->".to_owned());
    }
    if by_id.len() != parsed.boxes.len() {
        parts.push("<!-- Missing or duplicate cell IDs: ambiguous connectors omitted. -->".to_owned());
    }

    let mut connectors=Vec::new();
    for (source, target) in &parsed.edges {
        let (Some(source), Some(target)) = (by_id.get(source.as_str()), by_id.get(target.as_str())) else {
            continue;
        };
        let sx = source.x + source.width;
        let sy = source.y + source.height * 0.5;
        let tx = target.x;
        let ty = target.y + target.height * 0.5;
        let midpoint = (sx + tx) * 0.5;
        connectors.push(format!(
            "<path d=\"M {} {} C {} {}, {} {}, {} {}\" fill=\"none\" stroke=\"{connector_stroke}\" stroke-width=\"2\" marker-end=\"url(#aexusArr)\"/>",
            sx as i64, sy as i64, midpoint as i64, sy as i64,
            midpoint as i64, ty as i64, tx as i64, ty as i64,
        ));
    }

    let parents:BTreeSet<_>=parsed.boxes.iter().filter_map(|shape|shape.parent.as_deref()).collect();
    let mut leaves=Vec::new();
    for shape in &parsed.boxes {
        let container=parents.contains(shape.id.as_str());
        let parts=if container {&mut parts} else {&mut leaves};
        let title = crate::xml::escape_text(&shape.title.graphemes(true).take(28).collect::<String>());
        let (fill, stroke, font) = if is_dark {
            colors::dark(&shape.fill, &shape.stroke, &shape.font_color)
        } else {
            (shape.fill.clone(), shape.stroke.clone(), shape.font_color.clone())
        };
        parts.push(format!(
            "<rect x=\"{}\" y=\"{}\" width=\"{}\" height=\"{}\" rx=\"10\" fill=\"{}\" stroke=\"{}\" stroke-width=\"2\"/>",
            shape.x as i64, shape.y as i64, shape.width as i64, shape.height as i64,
            escape_attribute(&fill), escape_attribute(&stroke),
        ));
        if !title.is_empty() {
            parts.push(format!(
                "<text x=\"{}\" y=\"{}\" text-anchor=\"middle\" fill=\"{}\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"13\" font-weight=\"600\">{title}</text>",
                (shape.x + shape.width * 0.5).round() as i64,
                (shape.y + if container {20.0} else {shape.height * 0.5 + 4.0}).round() as i64,
                escape_attribute(&font),
            ));
        }
    }
    parts.extend(connectors);
    parts.extend(leaves);
    parts.push("</svg>".to_owned());
    Some(parts.join(""))
}
