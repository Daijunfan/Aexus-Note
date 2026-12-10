//! Fixtures derived from DrawioCompilerEngine.swift 546-714, not the DSL SVG renderer.
//! These are source-only handoffs; the Manager owns test execution.
use aexus_note_canvas::execute;
use base64::{engine::general_purpose::STANDARD, Engine};
use flate2::{write::DeflateEncoder, Compression};
use serde_json::{json, Value};
use std::io::Write;

fn preview(xml: &str, is_dark: bool) -> Value {
    execute("canvas.xml.preview", json!({"xml":xml, "isDark":is_dark}))
        .expect("preview operation should return its nullable SVG")
}

fn svg(xml: &str, is_dark: bool) -> String {
    preview(xml, is_dark)["svg"].as_str().expect("fixture has a represented box").to_owned()
}

fn model(cells: &str) -> String {
    format!("<mxGraphModel><root>{cells}</root></mxGraphModel>")
}

fn compressed_page(model: &str) -> String {
    let encoded = urlencoding::encode(model);
    let mut compressor = DeflateEncoder::new(Vec::new(), Compression::default());
    compressor.write_all(encoded.as_bytes()).expect("compress fixture");
    let bytes = compressor.finish().expect("finish fixture");
    format!("<diagram id='compressed'>{}</diagram>", STANDARD.encode(bytes))
}

#[test]
fn missing_xml_errors_but_documents_without_a_represented_box_return_null() {
    for payload in [json!({}), json!({"xml":null}), json!({"xml":42})] {
        assert!(execute("canvas.xml.preview", payload).is_err());
    }
    for xml in [
        "",
        " \t\n",
        "<mxfile/>",
        "<html/>",
        "<mxGraphModel><root><mxCell id='n' vertex='1'/></root></mxGraphModel>",
        "<mxGraphModel><root><mxCell id='n' vertex='1'><mxGeometry width='8' height='40'/></mxCell></root></mxGraphModel>",
        "<mxGraphModel><root><mxCell id='n' vertex='1'><mxGeometry width='40' height='8'/></mxCell></root></mxGraphModel>",
        "<mxGraphModel><root><mxCell id='n' vertex='1'><mxGeometry relative='1' width='100' height='40'/></mxCell></root></mxGraphModel>",
        "<mxGraphModel><root><mxCell id='0' vertex='1'><mxGeometry width='100' height='40'/></mxCell></root></mxGraphModel>",
    ] {
        assert_eq!(preview(xml, false), json!({"svg":null}), "{xml:?}");
        assert_eq!(preview(xml, true), json!({"svg":null}), "{xml:?}");
    }
}

#[test]
fn first_effective_page_skips_compressed_and_empty_pages_then_stops() {
    let compressed = compressed_page(&model(
        "<mxCell id='compressed-node' value='Compressed title' vertex='1'><mxGeometry x='9000' y='9000' width='100' height='40'/></mxCell>"
    ));
    let empty = model(
        "<mxCell id='tiny' value='Too small' vertex='1'><mxGeometry width='8' height='40'/></mxCell><mxCell id='early-edge' edge='1' source='a' target='b'/>"
    );
    let effective = model(
        "<mxCell id='a' value='First A' vertex='1'><mxGeometry x='10' y='20' width='100' height='40'/></mxCell><mxCell id='b' value='First B' vertex='1'><mxGeometry x='250' y='80' width='100' height='40'/></mxCell>"
    );
    let later = model(
        "<mxCell id='late' value='Later title' vertex='1'><mxGeometry x='5000' y='5000' width='100' height='40'/></mxCell>"
    );
    let xml = format!(
        "<mxfile>{compressed}<diagram id='empty'>{empty}</diagram><diagram id='effective'>{effective}</diagram><diagram id='later'>{later}</diagram></mxfile>"
    );
    let rendered = svg(&xml, false);
    assert!(rendered.contains(r##"width="388" height="148" viewBox="-14 -4 388 148""##));
    assert!(rendered.contains(">First A</text>"));
    assert!(rendered.contains(">First B</text>"));
    assert_eq!(rendered.matches("rx=\"10\"").count(), 2);
    for absent in ["Compressed title", "Too small", "Later title"] {
        assert!(!rendered.contains(absent), "{absent}");
    }
    // The original delegate retains edges encountered on an earlier empty page.
    assert!(rendered.contains(r##"<path d="M 110 40 C 180 40, 180 100, 250 100" fill="none" stroke="#475569" stroke-width="2" marker-end="url(#aexusArr)"/>"##));
    assert_eq!(preview(&format!("<mxfile>{compressed}</mxfile>"), false), json!({"svg":null}));
}

#[test]
fn object_labels_remove_primary_footers_and_keep_twenty_eight_whole_graphemes() {
    let prefix = "界".repeat(27);
    let family = "👩‍👩‍👧‍👦";
    let geometry = "<mxGeometry width='100' height='40'/>";
    let cells = format!(
        r##"<UserObject id="spec" label="&lt;b&gt;Heading&lt;/b&gt;&lt;div data-aexus-spec=&quot;1&quot;&gt;SECRET_SPEC&lt;/div&gt;"><mxCell value="Wrong fallback" vertex="1">{geometry}</mxCell></UserObject>
<UserObject id="unicode" label="&lt;b&gt;{prefix}{family}TAIL&lt;/b&gt;"><mxCell vertex="1">{geometry}</mxCell></UserObject>
<object id="latex" label="Root &amp;amp; body&lt;hr/&gt;$$SECRET_LATEX$$"><mxCell value="Wrong fallback" vertex="1">{geometry}</mxCell></object>
<mxCell id="standalone" value="&lt;custom&gt;Cell fallback&lt;/custom&gt;" vertex="1">{geometry}</mxCell>"##
    );
    let rendered = svg(&model(&cells), false);
    assert!(rendered.contains(">Heading</text>"));
    assert!(rendered.contains(&format!(">{prefix}{family}</text>")));
    assert!(rendered.contains(">Root &amp; body</text>"));
    assert!(rendered.contains(">Cell fallback</text>"));
    assert_eq!(rendered.matches("<text ").count(), 4);
    for absent in ["SECRET_SPEC", "SECRET_LATEX", "TAIL", "Wrong fallback"] {
        assert!(!rendered.contains(absent), "{absent}");
    }
}

#[test]
fn invalid_geometry_and_ambiguous_ids_omit_only_unrepresentable_connectors() {
    let xml = model(
        r##"<mxCell id="duplicate" value="First duplicate" vertex="1"><mxGeometry width="100" height="40"/></mxCell>
<mxCell id="duplicate" value="Second duplicate" vertex="1"><mxGeometry x="120" width="100" height="40"/></mxCell>
<mxCell id="source" value="Source" vertex="1"><mxGeometry y="80" width="100" height="40"/></mxCell>
<mxCell id="target" value="Target" vertex="1"><mxGeometry x="240" y="80" width="100" height="40"/></mxCell>
<mxCell value="Anonymous ID" vertex="1"><mxGeometry x="360" y="80" width="100" height="40"/></mxCell>
<mxCell id="bad-origin" value="Invalid origin" vertex="1"><mxGeometry x="NaN" width="100" height="40"/></mxCell>
<mxCell id="bad-extent" value="Invalid extent" vertex="1"><mxGeometry width="9223372036854775808" height="40"/></mxCell>
<mxCell id="ambiguous-source" edge="1" source="duplicate" target="target"/>
<mxCell id="ambiguous-target" edge="1" source="source" target="duplicate"/>
<mxCell id="missing-target" edge="1" source="source" target="missing"/>
<mxCell id="valid-edge" edge="1" source="source" target="target"/>"##
    );
    let rendered = svg(&xml, false);
    assert_eq!(rendered.matches("<!-- Unrepresentable shape geometry omitted. -->").count(), 1);
    assert_eq!(rendered.matches("<!-- Missing or duplicate cell IDs: ambiguous connectors omitted. -->").count(), 1);
    assert_eq!(rendered.matches("rx=\"10\"").count(), 5);
    assert_eq!(rendered.matches("marker-end=").count(), 1);
    assert!(rendered.contains(r##"<path d="M 100 100 C 170 100, 170 100, 240 100" fill="none" stroke="#475569" stroke-width="2" marker-end="url(#aexusArr)"/>"##));
    for retained in ["First duplicate", "Second duplicate", "Anonymous ID"] {
        assert!(rendered.contains(retained), "{retained}");
    }
    assert!(!rendered.contains("Invalid origin"));
    assert!(!rendered.contains("Invalid extent"));
}

#[test]
fn default_light_preview_matches_native_fractional_geometry_and_complete_svg() {
    let xml = model(
        r##"<mxCell id="a" value="A" vertex="1"><mxGeometry x="-10.75" y="20.25" width="100.9" height="40.5"/></mxCell>
<mxCell id="b" value="B" vertex="1" style="fillColor=#1E293B;strokeColor=#abc;fontColor=none;"><mxGeometry x="200.5" y="80.5" width="80.5" height="60.5"/></mxCell>
<mxCell id="edge" edge="1" source="a" target="b"/>"##
    );
    // Swift Int truncates geometry and connectors; text centers round ties away
    // from zero. Bounds keep fractional extrema until the final ceil/floor.
    let expected = concat!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="340" height="169" viewBox="-35 -4 340 169">"##,
        r##"<defs><marker id="aexusArr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="#475569"/></marker></defs>"##,
        r##"<rect x="-35" y="-4" width="340" height="169" fill="#FFFFFF"/>"##,
        r##"<path d="M 90 40 C 145 40, 145 110, 200 110" fill="none" stroke="#475569" stroke-width="2" marker-end="url(#aexusArr)"/>"##,
        r##"<rect x="-10" y="20" width="100" height="40" rx="10" fill="#EFF6FF" stroke="#2563EB" stroke-width="2"/>"##,
        r##"<text x="40" y="45" text-anchor="middle" fill="#0F172A" font-family="-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif" font-size="13" font-weight="600">A</text>"##,
        r##"<rect x="200" y="80" width="80" height="60" rx="10" fill="#1E293B" stroke="#abc" stroke-width="2"/>"##,
        r##"<text x="241" y="115" text-anchor="middle" fill="#FFFFFF" font-family="-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif" font-size="13" font-weight="600">B</text>"##,
        "</svg>",
    );
    let rendered = execute("canvas.xml.preview", json!({"xml":xml}))
        .expect("isDark is optional and defaults to the light palette");
    assert_eq!(rendered, json!({"svg":expected}));
}

#[test]
fn dark_preview_keeps_native_color_thresholds_transparency_and_dimensions() {
    // Input style, expected fill, expected stroke and expected text color are
    // independently calculated from the original native luminance formulas.
    let cases = [
        ("default", 0, "", "#353E55", "#6F98F2", "#F1F5F9"),
        ("dark", 60, "fillColor=#1E293B;strokeColor=#000;fontColor=#000;", "#1E293B", "#94A3B8", "#F1F5F9"),
        ("text", 120, "text;", "none", "none", "#F1F5F9"),
        ("named", 180, "fillColor=orange;strokeColor=red;fontColor=invalid;", "#282A32", "#60A5FA", "#F1F5F9"),
        ("medium", 240, "fillColor=#888888;strokeColor=#FFF;fontColor=#111111;", "#888888", "#FFF", "#111111"),
        ("no-stroke", 300, "fillColor=#fff;strokeColor=none;fontColor=#ffffff;", "#282A32", "none", "#ffffff"),
    ];
    let mut cells = cases.iter().map(|(id, y, style, _, _, _)| {
        format!("<mxCell id='{id}' value='{id}' vertex='1' style='{style}'><mxGeometry y='{y}' width='100' height='40'/></mxCell>")
    }).collect::<String>();
    cells.push_str("<mxCell id='edge' edge='1' source='default' target='dark'/>");
    let rendered = svg(&model(&cells), true);
    assert!(rendered.contains(r##"width="200" height="388" viewBox="-24 -24 200 388""##));
    assert!(rendered.contains(r##"<rect x="-24" y="-24" width="200" height="388" fill="#1E1E22"/>"##));
    assert!(rendered.contains(r##"<path d="M 0 1 L 10 5 L 0 9 z" fill="#94A3B8"/>"##));
    assert!(rendered.contains(r##"<path d="M 100 20 C 50 20, 50 80, 0 80" fill="none" stroke="#94A3B8" stroke-width="2" marker-end="url(#aexusArr)"/>"##));
    for (id, y, _, fill, stroke, font) in &cases {
        let rectangle = format!(r##"<rect x="0" y="{y}" width="100" height="40" rx="10" fill="{fill}" stroke="{stroke}" stroke-width="2"/>"##);
        assert!(rendered.contains(&rectangle), "{id}: {rectangle}");
        let text = format!(r##"<text x="50" y="{}" text-anchor="middle" fill="{font}""##, *y + 24);
        assert!(rendered.contains(&text), "{id}: {text}");
    }
}

#[test]
fn malformed_xml_after_a_complete_box_keeps_the_native_partial_preview() {
    let cell = "<mxCell id='kept' value='Kept' vertex='1'><mxGeometry width='100' height='40'/></mxCell>";
    let interrupted = format!("<mxGraphModel><root>{cell}<mxCell");
    let rendered = svg(&interrupted, false);
    assert!(rendered.contains(">Kept</text>"));
    assert_eq!(rendered, svg(&model(cell), false));
}

#[test]
fn swift_hexadecimal_numbers_render_and_nan_payloads_are_omitted() {
    let xml = model(
        r##"<mxCell id="hex" value="Hex" vertex="1"><mxGeometry width="0x10" height="16"/></mxCell>
<mxCell id="nan" value="Omitted NaN" vertex="1"><mxGeometry x="nan(0x10)" width="100" height="40"/></mxCell>"##
    );
    let rendered = svg(&xml, false);
    assert!(rendered.contains(r##"width="200" height="120" viewBox="-24 -24 200 120""##));
    assert!(rendered.contains(r##"<rect x="0" y="0" width="16" height="16" rx="10" fill="#EFF6FF" stroke="#2563EB" stroke-width="2"/>"##));
    assert!(rendered.contains(">Hex</text>"));
    assert!(rendered.contains("<!-- Unrepresentable shape geometry omitted. -->"));
    assert_eq!(rendered.matches("rx=\"10\"").count(), 1);
    assert!(!rendered.contains("Omitted NaN"));
}
