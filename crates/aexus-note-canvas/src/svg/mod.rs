//! SVG previews use the original Swift palettes, page selection and layout geometry.
mod diagram;
mod mindmap;
mod mindmap_layout;

use crate::xml;
use serde_json::Value;
use std::collections::BTreeMap;
use unicode_segmentation::UnicodeSegmentation;

#[cfg(windows)]
pub(super) const FONT: &str = "-apple-system, BlinkMacSystemFont, PingFang SC, Segoe UI, sans-serif";
#[cfg(not(windows))]
pub(super) const FONT: &str = "-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif";
pub(super) const BRANCH_COLORS: [&str; 6] = ["#2563EB","#059669","#EA580C","#7C3AED","#DB2777","#0D9488"];

#[derive(Clone, Copy)]
pub(super) struct Rect { pub x: f64, pub y: f64, pub width: f64, pub height: f64 }
pub(super) type Frames = BTreeMap<String, Rect>;

impl Rect {
    pub(super) fn frame(value: &Value, defaults: [f64; 4]) -> Self {
        let frame = &value["frame"];
        let get = |key: &str, default: f64| frame[key].as_f64().filter(|value| value.is_finite()).unwrap_or(default);
        Self { x:get("x",defaults[0]), y:get("y",defaults[1]), width:get("width",defaults[2]), height:get("height",defaults[3]) }
    }
    pub(super) fn offset(self, parent: Option<&Self>) -> Self {
        parent.map_or(self, |parent| Self { x:self.x+parent.x, y:self.y+parent.y, ..self })
    }
    pub(super) fn center(self) -> (f64,f64) { (self.x+self.width*0.5,self.y+self.height*0.5) }
}

pub(super) fn field<'a>(value: &'a Value, key: &str, fallback: &'a str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or(fallback)
}
pub(super) fn flag(value: &Value, key: &str) -> bool { value.get(key).and_then(Value::as_bool).unwrap_or(false) }
pub(super) fn prefix(value: &str, length: usize) -> String { value.graphemes(true).take(length).collect() }
pub(super) fn count(value: &str) -> usize { value.graphemes(true).count() }

pub(super) fn header(rects: &[Rect], pad: f64, minimum: (i64,i64), surface: &str, defs: &str) -> String {
    let min_x = rects.iter().map(|r|r.x).reduce(f64::min).unwrap_or(0.0)-pad;
    let min_y = rects.iter().map(|r|r.y).reduce(f64::min).unwrap_or(0.0)-pad;
    let max_x = rects.iter().map(|r|r.x+r.width).reduce(f64::max).unwrap_or(400.0)+pad;
    let max_y = rects.iter().map(|r|r.y+r.height).reduce(f64::max).unwrap_or(240.0)+pad;
    let x=min_x.floor() as i64; let y=min_y.floor() as i64;
    let width=((max_x-min_x).ceil() as i64).max(minimum.0);
    let height=((max_y-min_y).ceil() as i64).max(minimum.1);
    format!("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{width}\" height=\"{height}\" viewBox=\"{x} {y} {width} {height}\">{defs}<rect x=\"{x}\" y=\"{y}\" width=\"{width}\" height=\"{height}\" fill=\"{}\"/>",xml::escape_attribute(surface))
}

pub(super) fn rectangle(rect: Rect, radius: i64, fill: &str, stroke: &str, width: &str, extra: &str) -> String {
    format!("<rect x=\"{}\" y=\"{}\" width=\"{}\" height=\"{}\" rx=\"{radius}\" fill=\"{}\" stroke=\"{}\" stroke-width=\"{width}\"{extra}/>",
        rect.x as i64,rect.y as i64,rect.width as i64,rect.height as i64,xml::escape_attribute(fill),xml::escape_attribute(stroke))
}

pub(super) fn text(x: f64, y: f64, value: &str, fill: &str, size: i64, weight: Option<i64>, centered: bool) -> String {
    let anchor=if centered{" text-anchor=\"middle\""}else{""};
    let weight=weight.map(|weight|format!(" font-weight=\"{weight}\"")).unwrap_or_default();
    format!("<text x=\"{}\" y=\"{}\"{anchor} fill=\"{}\" font-family=\"{FONT}\" font-size=\"{size}\"{weight}>{}</text>",x as i64,y as i64,xml::escape_attribute(fill),xml::escape_text(value))
}

pub(crate) fn render(document: &Value, dark: bool) -> Result<String,String> {
    if field(document,"kind","diagram")=="mindmap" { Ok(mindmap::render(document,dark)) }
    else { diagram::render(document,dark) }
}
