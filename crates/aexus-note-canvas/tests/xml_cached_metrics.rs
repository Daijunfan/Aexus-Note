//! Swift DrawioRepository.countXMLVerticesAndEdges fixtures through the public API.
use aexus_note_canvas::execute;
use base64::{engine::general_purpose::STANDARD, Engine};
use flate2::{write::{DeflateEncoder, ZlibEncoder}, Compression};
use serde_json::{json, Value};
use std::io::Write;

fn metrics(xml: &str) -> Value {
    execute("canvas.xml.cachedMetrics", json!({ "xml": xml })).expect("Metrics request")
}

#[test]
fn unavailable_counts_are_distinct_from_a_valid_empty_graph() {
    for xml in [
        "", "\t \r\n", "<mxfile/>", "<mxfile><diagram/></mxfile>",
        "<mxGraphModel><root></mxGraphModel>", "<mxGraphModel><root/>",
        "<root><mxCell vertex=\"1\"/></root>",
    ] {
        assert_eq!(metrics(xml), Value::Null, "{xml:?}");
    }
    assert_eq!(metrics("<mxGraphModel><root/></mxGraphModel>"),
        json!({ "nodeCount": 0, "edgeCount": 0 }));
    assert!(execute("canvas.xml.cachedMetrics", json!({ "xml": 42 })).is_err());
}

#[test]
fn reload_counts_geometric_modules_even_when_the_template_creates_no_notes() {
    let compiled = execute("canvas.template.build", json!({ "name": "scientificPipeline" }))
        .expect("The native pipeline template");
    assert_eq!(compiled["bindings"], json!([]));
    assert_eq!(metrics(compiled["xml"].as_str().expect("Template XML")),
        json!({ "nodeCount": 4, "edgeCount": 3 }));
}

#[test]
fn groups_count_but_reserved_cells_ports_and_decorations_do_not() {
    let xml = r#"<mxGraphModel><root>
        <mxCell id="0" vertex="1"/>
        <mxCell id="1" vertex="1"/>
        <mxCell id="__figure_title__" parent="1" vertex="1"/>
        <mxCell id="layer" parent="0" vertex="1"/>
        <mxCell id="group" parent="layer" vertex="1" style="group;"/>
        <mxCell id="lane" parent="group" vertex="1" style="swimlane;"/>
        <mxCell id="node" parent="lane" vertex="1"/>
        <mxCell id="part" vertex="1" style="part=1;"/>
        <mxCell id="layout" vertex="1" style="childLayout=stackLayout;"/>
        <mxCell id="port" vertex="1" style="portConstraint=west;"/>
        <mxCell id="line" vertex="1" style="shape=line;"/>
        <mxCell id="border" vertex="1" style="shape=partialRectangle;"/>
        <UserObject aexusNoteId="bound">
            <mxCell vertex="1"><mxGeometry relative="1"/></mxCell>
        </UserObject>
        <object aexusNoteId="bound"><mxCell vertex="1" style="part=1;"/></object>
    </root></mxGraphModel>"#;
    assert_eq!(metrics(xml), json!({ "nodeCount": 3, "edgeCount": 0 }));
}

#[test]
fn caption_layer_ids_are_scoped_to_each_root_and_do_not_require_document_order() {
    let xml = r#"<mxfile>
        <diagram><mxGraphModel><root>
            <mxCell vertex="1" parent="layer-A" style="text;strokeColor=none;fillColor=none;"/>
            <mxCell vertex="1" parent="1" style="rounded=1;text;strokeColor=none;fillColor=none;"/>
            <mxCell vertex="1" style="text=1;strokeColor=none;fillColor=none;"/>
            <mxCell vertex="1" parent="group" style="text;strokeColor=none;fillColor=none;"/>
            <mxCell id="layer-A" parent="0"/>
        </root></mxGraphModel></diagram>
        <diagram><mxGraphModel><root>
            <mxCell vertex="1" parent="layer-A" style="text;strokeColor=none;fillColor=none;"/>
            <mxCell vertex="1" parent="group" style="text;strokeColor=none;fillColor=blue;"/>
        </root></mxGraphModel></diagram>
    </mxfile>"#;
    assert_eq!(metrics(xml), json!({ "nodeCount": 4, "edgeCount": 0 }));
}

#[test]
fn wrapper_binding_is_a_nonempty_marker_and_reserved_ids_use_the_inner_cell() {
    let xml = r#"<mxGraphModel><root>
        <UserObject aexusNoteId="not-a-uuid" id="__figure_title__">
            <mxCell vertex="1" parent="group" style="text;strokeColor=none;fillColor=none;"/>
            <mxCell edge="1"/>
        </UserObject>
        <object aexusNoteId="  "><mxCell vertex="1" parent="group" style="text;strokeColor=none;fillColor=none;"/></object>
        <object id="outer" aexusNoteId="bound"><mxCell id="__figure_title__" vertex="1"/></object>
        <mxCell vertex="1" aexusNoteId="01234567-89AB-4CDE-8FAB-0123456789AB" parent="group" style="text;strokeColor=none;fillColor=none;"/>
        <object><mxCell edge="1"/></object>
        <custom><mxCell vertex="1"/><mxCell edge="1"/></custom>
    </root></mxGraphModel>"#;
    assert_eq!(metrics(xml), json!({ "nodeCount": 2, "edgeCount": 2 }));
}

#[test]
fn repeated_ids_and_dangling_edges_are_counted_without_building_a_dsl_graph() {
    let xml = r#"<mxGraphModel><root>
        <mxCell id="same" vertex="1"/>
        <mxCell id="same" vertex="1"/>
        <mxCell vertex="1" edge="1"/>
        <mxCell edge="1"/>
        <mxCell id="0" edge="1" source="missing"/>
        <mxCell id="edge" edge="1" source="same" target="same"/>
    </root></mxGraphModel>"#;
    assert_eq!(metrics(xml), json!({ "nodeCount": 3, "edgeCount": 3 }));
}

fn compressed(content: &str, zlib: bool) -> String {
    let escaped = urlencoding::encode(content);
    let bytes = if zlib {
        let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(escaped.as_bytes()).expect("Compress the fixture");
        encoder.finish().expect("Finish zlib")
    } else {
        let mut encoder = DeflateEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(escaped.as_bytes()).expect("Compress the fixture");
        encoder.finish().expect("Finish deflate")
    };
    format!("<diagram>{}</diagram>", STANDARD.encode(bytes))
}

#[test]
fn compressed_pages_are_visible_only_with_a_case_insensitive_binding_marker() {
    let unbound = r#"<mxGraphModel><root><mxCell id="n" vertex="1"/></root></mxGraphModel>"#;
    let marked = r#"<mxGraphModel><root><mxCell vertex="1" AEXUSNOTEID="any"/><mxCell edge="1"/></root></mxGraphModel>"#;
    let inline = r#"<diagram><mxGraphModel><root><mxCell vertex="1"/></root></mxGraphModel></diagram>"#;
    for zlib in [false, true] {
        let hidden = compressed(unbound, zlib);
        let visible = compressed(marked, zlib);
        assert_eq!(metrics(&format!("<mxfile>{hidden}</mxfile>")), Value::Null);
        assert_eq!(metrics(&format!("<mxfile>{visible}</mxfile>")),
            json!({ "nodeCount": 1, "edgeCount": 1 }));
        let mixed = format!("<mxfile>{inline}{hidden}{visible}<diagram>broken!</diagram></mxfile>");
        assert_eq!(metrics(&mixed), json!({ "nodeCount": 2, "edgeCount": 1 }));
    }
}
