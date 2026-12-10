//! Data-preservation cases derived from the original Drawio codec contract.
use aexus_note_canvas::execute;
use base64::{engine::general_purpose::STANDARD, Engine};
use flate2::{write::{DeflateEncoder, ZlibEncoder}, Compression};
use serde_json::{json, Value};
use std::io::Write;

const MODEL: &str = r##"<mxGraphModel grid="1" custom-model="keep"><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="n" value="Original" vertex="1" parent="1" style="rounded=1;customFlag=42;" custom-cell="keep"><mxGeometry x="20" y="30" width="180" height="64" as="geometry"><Array as="points"><mxPoint x="91" y="27"/></Array></mxGeometry></mxCell><mxCell id="opaque" custom-unknown="keep"/></root></mxGraphModel>"##;
const SECOND_PAGE: &str = r##"<diagram id="second" name="Other" custom-page="untouched"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="n" value="Second page" vertex="1" parent="1"><mxGeometry x="4" y="8" width="100" height="40" as="geometry"/></mxCell></root></mxGraphModel></diagram>"##;

fn decode(xml: &str) -> Value {
    execute("canvas.xml.decode", json!({"xml":xml})).expect("reference XML should decode")
}

fn encode(document: &Value, original: &str) -> String {
    execute("canvas.xml.encode", json!({"document":document,"existingXml":original}))
        .expect("incremental edit should encode")["xml"].as_str().expect("XML result").to_owned()
}

fn fixture() -> String {
    format!(r##"<?xml version="1.0"?><mxfile custom-file="keep"><!--preserve-comment--><diagram id="first" name="Main">{MODEL}</diagram>{SECOND_PAGE}</mxfile>"##)
}

#[test]
fn unchanged_projection_returns_the_original_xml_bytes() {
    let original = fixture();
    let document = decode(&original);
    assert_eq!(encode(&document,&original),original);
}

#[test]
fn editing_one_label_preserves_unknown_cell_geometry_and_other_page() {
    let original = fixture();
    let mut document = decode(&original);
    document["nodes"][0]["title"] = json!("Renamed <safe>");
    let changed = encode(&document,&original);
    assert!(changed.contains(SECOND_PAGE),"untouched page must retain its original serialization");
    assert!(changed.contains(r#"custom-file="keep""#));
    assert!(changed.contains(r#"custom-cell="keep""#));
    assert!(changed.contains("customFlag=42;"));
    assert!(changed.contains(r#"<mxPoint x="91" y="27"/>"#));
    assert!(changed.contains(r#"<mxCell id="opaque" custom-unknown="keep"/>"#));
    assert!(changed.contains("<!--preserve-comment-->"));
    let decoded = decode(&changed);
    assert_eq!(decoded["nodes"][0]["title"],"Renamed <safe>");
    assert_eq!(decoded["nodes"][1]["title"],"Second page");
}

#[test]
fn identical_cell_ids_on_separate_pages_get_distinct_dsl_aliases() {
    let document = decode(&fixture());
    let nodes = document["nodes"].as_array().expect("nodes");
    assert_eq!(nodes.len(),2);
    assert_ne!(nodes[0]["id"],nodes[1]["id"]);
    assert_eq!(nodes[1]["cellId"],"n");
    assert_eq!(nodes[0]["pageId"],"first");
    assert_eq!(nodes[1]["pageId"],"second");
}

fn compressed_page(zlib: bool) -> (String,Vec<u8>) {
    let encoded = urlencoding::encode(MODEL);
    let bytes = if zlib {
        let mut compressor = ZlibEncoder::new(Vec::new(),Compression::default());
        compressor.write_all(encoded.as_bytes()).expect("compress fixture");
        compressor.finish().expect("finish fixture")
    } else {
        let mut compressor = DeflateEncoder::new(Vec::new(),Compression::default());
        compressor.write_all(encoded.as_bytes()).expect("compress fixture");
        compressor.finish().expect("finish fixture")
    };
    let xml = format!("<mxfile><diagram id=\"compressed\" name=\"Compressed\">{}</diagram></mxfile>",STANDARD.encode(&bytes));
    (xml,bytes)
}

#[test]
fn raw_deflate_and_zlib_pages_decode_and_preserve_untouched_payload() {
    for zlib in [false,true] {
        let (xml,_) = compressed_page(zlib);
        let mut document = decode(&xml);
        assert_eq!(document["nodes"][0]["title"],"Original");
        assert_eq!(encode(&document,&xml),xml);
        document["nodes"][0]["title"] = json!("Edited");
        let edited = encode(&document,&xml);
        assert_eq!(decode(&edited)["nodes"][0]["title"],"Edited");
        assert!(edited.contains(r#"custom-cell="keep""#));
    }
}

#[test]
fn corrupted_zlib_checksum_is_not_accepted_as_an_empty_canvas() {
    let (_,mut bytes) = compressed_page(true);
    let last = bytes.last_mut().expect("nonempty compressed stream");
    *last ^= 0xff;
    let xml = format!("<mxfile><diagram id=\"bad\">{}</diagram></mxfile>",STANDARD.encode(bytes));
    assert!(execute("canvas.xml.decode",json!({"xml":xml})).is_err());
}

#[test]
fn new_dsl_id_cannot_overwrite_an_unprojected_original_cell() {
    let original = fixture();
    let mut document = decode(&original);
    document["nodes"].as_array_mut().expect("nodes").push(json!({
        "id":"opaque","title":"Collision","pageId":"first","children":[]
    }));
    let result = execute("canvas.xml.encode",json!({"document":document,"existingXml":original}));
    assert!(result.is_err());
    assert!(result.unwrap_err().contains("already exists"));
}

#[test]
fn removing_a_binding_keeps_custom_wrapper_and_geometry() {
    let xml = r##"<mxfile><diagram id="p" name="P"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><object id="n" label="Title" aexusNoteId="11111111-1111-4111-8111-111111111111" custom="original"><mxCell vertex="1" parent="1" style="rounded=1;"><mxGeometry x="1" y="2" width="80" height="40" as="geometry"><mxPoint x="7" y="8" as="offset"/></mxGeometry></mxCell></object></root></mxGraphModel></diagram></mxfile>"##;
    let mut document = decode(xml);
    let node = document["nodes"][0].as_object_mut().expect("node");
    node.remove("linkedNoteId");
    node.remove("linkedNoteTitle");
    let output = encode(&document,xml);
    assert!(!output.contains("aexusNoteId"));
    assert!(output.contains(r#"custom="original""#));
    assert!(output.contains(r#"<mxPoint x="7" y="8" as="offset"/>"#));
    assert!(decode(&output)["nodes"][0].get("linkedNoteId").is_none());
}

#[test]
fn malformed_xml_does_not_return_a_successful_blank_document() {
    for xml in ["", "<html/>", "<mxfile><diagram></mxfile>", "trailing<mxfile/>"] {
        assert!(execute("canvas.xml.decode",json!({"xml":xml})).is_err(),"{xml:?}");
    }
}

#[test]
fn geometry_uses_swift_rounding_without_negative_zero() {
    let result = execute("canvas.xml.encode", json!({
        "document": {
            "kind":"diagram", "nodes":[{
                "id":"n","title":"Fractional geometry",
                "frame":{"x":-0.4,"y":-0.5,"width":180.5,"height":64.5}
            }]
        }
    })).expect("fractional geometry");
    let xml = result["xml"].as_str().expect("XML");
    assert!(xml.contains(r#"<mxGeometry x="0" y="-1" width="181" height="65""#));
}

#[test]
fn generated_attribute_whitespace_matches_the_original_swift_xml_semantics() {
    let result = execute("canvas.xml.encode", json!({
        "document": {
            "kind":"diagram",
            "pages":[{"id":"p","name":"Page\r\nTwo","index":0}],
            "nodes":[{"id":"n","pageId":"p","title":"First\nSecond\rThird\tEnd",
                "styleRaw":"rounded=1;\ncustom=kept;"}]
        }
    })).expect("generated whitespace");
    let xml = result["xml"].as_str().expect("XML");
    assert!(xml.contains(r#"name="Page Two""#));
    assert!(xml.contains(r#"value="First Second Third End""#));
    assert!(xml.contains(r#"style="rounded=1; custom=kept;""#));
}

#[test]
fn editing_a_label_does_not_normalize_unknown_imported_attribute_entities() {
    let original = r##"<mxfile><diagram id="p" name="P" custom-page="Page&#10;metadata"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="n" value="Original" vertex="1" parent="1" custom-cell="First&#10;Second&#13;Third&#9;End"><mxGeometry x="1" y="2" width="180" height="64" as="geometry"/></mxCell></root></mxGraphModel></diagram></mxfile>"##;
    let mut document = decode(original);
    assert_eq!(encode(&document,original),original);
    document["nodes"][0]["title"] = json!("Changed\nlabel");
    let edited = encode(&document,original);
    assert!(edited.contains(r#"value="Changed label""#));
    assert!(edited.contains(r#"custom-page="Page&#10;metadata""#));
    assert!(edited.contains(r#"custom-cell="First&#10;Second&#13;Third&#9;End""#));
}
