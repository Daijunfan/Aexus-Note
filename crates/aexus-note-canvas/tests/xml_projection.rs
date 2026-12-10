//! Persistence-facing XML projection contracts. The Manager owns test execution.
use aexus_note_canvas::execute;
use base64::{engine::general_purpose::STANDARD, Engine};
use flate2::{write::DeflateEncoder, Compression};
use serde_json::{json, Value};
use std::io::Write;

const NOTE_A: &str = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA";
const NOTE_B: &str = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB";
const NOTE_C: &str = "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC";
const GEOMETRY: &str = "<mxGeometry x='20' y='30' width='180' height='64' as='geometry'><mxPoint x='7' y='8' as='offset'/></mxGeometry>";
const UNRELATED_CELL: &str = "<mxCell id='unrelated' value='Public label' vertex='1' parent='1' custom-cell='untouched'><mxGeometry x='4' y='8' width='100' height='40' as='geometry'/></mxCell>";

fn inspect(xml: &str) -> Value {
    execute("canvas.xml.inspect", json!({"xml":xml})).expect("fixture should inspect")
}

fn output_xml(result: &Value) -> &str {
    result["xml"].as_str().expect("XML operation should return a string")
}

fn compressed_page(id: &str, model: &str) -> String {
    let encoded = urlencoding::encode(model);
    let mut compressor = DeflateEncoder::new(Vec::new(), Compression::default());
    compressor.write_all(encoded.as_bytes()).expect("compress fixture");
    let bytes = compressor.finish().expect("finish fixture");
    format!("<diagram id='{id}' name='{id}' custom-page='keep'>\n{}\n</diagram>", STANDARD.encode(bytes))
}

fn projection_fixture() -> (String, String) {
    let target = format!(
        r##"<mxGraphModel custom-model="keep"><root><mxCell id="0"/><mxCell id="1" parent="0"/><object id="private" label="&lt;b&gt;SecretTitle&lt;/b&gt;&lt;hr/&gt;SecretBody SecretTag" aexusNoteId="{NOTE_A}" aexusNoteTitle="SecretTitle" aexusNoteBody="SecretBody" aexusMathSpec="SecretMath" data-aexus-tags="SecretTag" custom-wrapper="keep"><mxCell vertex="1" parent="1" style="rounded=1;customFlag=42;" tooltip="SecretTip">{GEOMETRY}</mxCell><!--SecretComment--><data>SecretText</data></object>{UNRELATED_CELL}</root></mxGraphModel>"##
    );
    let other = format!(
        r##"<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><object id="other" label="Other title" aexusNoteId="{NOTE_B}" aexusNoteTitle="Other title"><mxCell vertex="1" parent="1"/></object></root></mxGraphModel>"##
    );
    let untouched = compressed_page("untouched", &other);
    let xml = format!(
        "<?xml version='1.0'?><mxfile custom-file='keep'><!--file-comment-->{}{untouched}</mxfile>",
        compressed_page("private-page", &target)
    );
    (xml, untouched)
}

#[test]
fn compressed_redaction_clears_private_projection_and_preserves_unrelated_bytes() {
    let (original, untouched) = projection_fixture();
    let result = execute("canvas.xml.redact", json!({
        "xml":original, "noteIds":[NOTE_A.to_ascii_lowercase()]
    })).expect("redaction should succeed");
    assert_eq!(result["changed"], true);
    let xml = output_xml(&result);
    assert!(xml.contains(&untouched), "an unrelated compressed page must be byte-identical");
    assert!(xml.contains(UNRELATED_CELL), "an unrelated cell on the changed page must be byte-identical");
    assert!(xml.contains(GEOMETRY), "shape geometry must survive redaction");
    assert!(xml.contains(r#"custom-wrapper="keep""#));
    assert!(xml.contains("rounded=1;customFlag=42;"));
    assert!(xml.contains("<!--file-comment-->"));
    for secret in ["SecretTitle", "SecretBody", "SecretTag", "SecretMath", "SecretTip", "SecretComment", "SecretText"] {
        assert!(!xml.contains(secret), "private projection escaped redaction: {secret}");
    }
    let inspected = inspect(xml);
    let bindings = inspected["bindings"].as_array().expect("bindings");
    assert_eq!(bindings.len(), 2);
    let private = bindings.iter().find(|binding| binding["cellId"] == "private").expect("retained binding");
    assert_eq!(private["noteId"], NOTE_A);
    assert_eq!(private["cellLabel"], "Locked Note");
    let repeated = execute("canvas.xml.redact", json!({
        "xml":xml, "noteIds":[NOTE_A]
    })).expect("repeated redaction should succeed");
    assert_eq!(repeated["changed"], false);
    assert_eq!(output_xml(&repeated), xml, "redaction must be idempotent");
}

#[test]
fn remove_bindings_only_removes_the_requested_note_references() {
    let (original, untouched) = projection_fixture();
    let result = execute("canvas.xml.redact", json!({
        "xml":original, "noteIds":[NOTE_A], "removeBindings":true
    })).expect("binding removal should succeed");
    let xml = output_xml(&result);
    assert_eq!(result["changed"], true);
    assert!(xml.contains(&untouched));
    assert!(xml.contains(UNRELATED_CELL));
    assert!(xml.contains(GEOMETRY));
    assert!(!xml.contains(NOTE_A));
    assert!(xml.contains("Locked Note"));
    let inspected = inspect(xml);
    let bindings = inspected["bindings"].as_array().expect("bindings");
    assert_eq!(bindings.len(), 1);
    assert_eq!(bindings[0]["noteId"], NOTE_B);
    assert_eq!(bindings[0]["cellLabel"], "Other title");
}

#[test]
fn redaction_with_no_matching_ids_keeps_the_exact_original_document() {
    let (original, _) = projection_fixture();
    for ids in [json!([]), json!([NOTE_C])] {
        let result = execute("canvas.xml.redact", json!({
            "xml":original, "noteIds":ids, "removeBindings":true
        })).expect("unmatched redaction should succeed");
        assert_eq!(result["changed"], false);
        assert_eq!(output_xml(&result), original);
    }
}

#[test]
fn ordinary_cell_binding_and_unbinding_preserve_shape_and_document() {
    let original = format!(
        r##"<?xml version='1.0'?><mxGraphModel custom-model='keep'><root><mxCell id='0'/><mxCell id='1' parent='0'/><mxCell id='n' value='Original &amp; label' vertex='1' parent='1' style='rounded=1;customFlag=42;' custom-cell='keep'>{GEOMETRY}</mxCell>{UNRELATED_CELL}</root></mxGraphModel>"##
    );
    let bound = execute("canvas.xml.bind", json!({
        "xml":original, "pageId":"page-1", "cellId":"n",
        "noteId":NOTE_A.to_ascii_lowercase(), "noteTitle":"A < B & \"quoted\""
    })).expect("ordinary cell should bind");
    let xml = output_xml(&bound);
    assert!(xml.contains("<UserObject "));
    assert!(xml.contains(r#"custom-cell="keep""#));
    assert!(xml.contains("rounded=1;customFlag=42;"));
    assert!(xml.contains(GEOMETRY));
    assert!(xml.contains(UNRELATED_CELL));
    assert!(xml.contains(r#"aexusNoteTitle="A &lt; B &amp; &quot;quoted&quot;""#));
    let inspected = inspect(xml);
    assert_eq!(inspected["bindings"][0]["cellId"], "n");
    assert_eq!(inspected["bindings"][0]["cellLabel"], "Original & label");
    assert_eq!(inspected["bindings"][0]["noteId"], NOTE_A);
    let unbound = execute("canvas.xml.bind", json!({
        "xml":xml, "pageId":"page-1", "cellId":"n", "noteId":null
    })).expect("bound cell should unbind");
    let xml = output_xml(&unbound);
    assert!(!xml.contains("aexusNoteId"));
    assert!(!xml.contains("aexusNoteTitle"));
    assert!(xml.contains(r#"custom-cell="keep""#));
    assert!(xml.contains(GEOMETRY));
    assert!(xml.contains(UNRELATED_CELL));
    assert!(inspect(xml)["bindings"].as_array().expect("bindings").is_empty());
    assert_eq!(inspect(xml)["nodeCount"], 2);
}

#[test]
fn rebinding_a_custom_wrapper_preserves_other_pages_and_attributes() {
    let other_page = format!("<diagram id='other' name='Other'><mxGraphModel><root><mxCell id='0'/><mxCell id='1' parent='0'/>{UNRELATED_CELL}</root></mxGraphModel></diagram>");
    let original = format!(
        r##"<mxfile><diagram id="p" name="P"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><custom-object id="n" label="Kept label" custom-property="original" aexusNoteId="{NOTE_A}" aexusNoteTitle="Stale wrapper"><mxCell vertex="1" parent="1" aexusNoteId="{NOTE_A}" aexusNoteTitle="Stale cell" style="rounded=1;">{GEOMETRY}</mxCell></custom-object></root></mxGraphModel></diagram>{other_page}</mxfile>"##
    );
    let result = execute("canvas.xml.bind", json!({
        "xml":original, "pageId":"p", "cellId":"n", "noteId":NOTE_B, "noteTitle":"Current title"
    })).expect("existing wrapper should rebind");
    let xml = output_xml(&result);
    assert!(xml.contains("<custom-object "));
    assert!(xml.contains(r#"custom-property="original""#));
    assert!(xml.contains(GEOMETRY));
    assert!(xml.contains(&other_page));
    assert!(!xml.contains(NOTE_A));
    assert!(!xml.contains("Stale"));
    assert_eq!(xml.matches("aexusNoteId").count(), 1);
    assert_eq!(xml.matches("aexusNoteTitle").count(), 1);
    let inspected = inspect(xml);
    assert_eq!(inspected["bindings"][0]["noteId"], NOTE_B);
    assert_eq!(inspected["bindings"][0]["cellLabel"], "Kept label");
}

#[test]
fn inspection_counts_shapes_and_deduplicates_note_edges_across_pages() {
    let main = format!(
        r##"<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><object id="a" label="Alpha" aexusNoteId="{NOTE_A}"><mxCell vertex="1" parent="1"/></object><object id="b" label="Beta" aexusNoteId="{NOTE_B}"><mxCell vertex="1" parent="1"/></object><object id="a-copy" label="Alpha copy" aexusNoteId="{NOTE_A}"><mxCell vertex="1" parent="1"/></object><mxCell id="free" value="Free" vertex="1" parent="1"/><mxCell id="caption" value="Caption" vertex="1" parent="a" style="text;strokeColor=none;fillColor=none;"/><mxCell id="port" vertex="1" parent="a"><mxGeometry relative="1" as="geometry"/></mxCell><mxCell id="e1" edge="1" source="a" target="b" value="&lt;b&gt;rel&lt;/b&gt;&lt;br/&gt;A &amp;amp; B"/><mxCell id="e2" edge="1" source="a" target="b" value="rel A &amp;amp; B"/><mxCell id="same-note" edge="1" source="a" target="a-copy"/><mxCell id="unbound-target" edge="1" source="a" target="free"/></root></mxGraphModel>"##
    );
    let second = format!(
        r##"<diagram id="second" name="Second"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><object id="a" label="Again A" aexusNoteId="{NOTE_A}"><mxCell vertex="1" parent="1"/></object><object id="b" label="Again B" aexusNoteId="{NOTE_B}"><mxCell vertex="1" parent="1"/></object><mxCell id="e" edge="1" source="a" target="b" value="rel A &amp;amp; B"/></root></mxGraphModel></diagram>"##
    );
    let xml = format!("<mxfile>{}{second}</mxfile>", compressed_page("main", &main));
    let result = inspect(&xml);
    assert_eq!(result["pageCount"], 2);
    assert_eq!(result["nodeCount"], 6, "relative ports and nested captions are not independent shapes");
    assert_eq!(result["edgeCount"], 5);
    let bindings = result["bindings"].as_array().expect("bindings");
    assert_eq!(bindings.len(), 5);
    assert!(bindings.iter().any(|binding| binding["pageId"] == "main" && binding["cellId"] == "a" && binding["noteId"] == NOTE_A));
    assert!(bindings.iter().any(|binding| binding["pageId"] == "second" && binding["pageName"] == "Second" && binding["cellId"] == "a"));
    assert_eq!(result["directedEdges"], json!([{
        "sourceNoteId":NOTE_A, "targetNoteId":NOTE_B, "label":"rel A & B"
    }]));
}

#[test]
fn inspection_retains_unbound_blank_and_nested_shape_labels() {
    let model = format!(
        r##"<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="blank" vertex="1" parent="1" value="&lt;div&gt;&amp;nbsp;&lt;/div&gt;"/><object id="bound" label="&lt;b&gt;Title&lt;/b&gt;&lt;hr&gt;$$x_1$$" aexusNoteId="{NOTE_A}"><mxCell vertex="1" parent="1"/></object><mxCell id="caption" vertex="1" parent="bound" value="Caption" style="text;strokeColor=none;fillColor=none;"/><mxCell id="port" vertex="1" parent="bound"><mxGeometry relative="1" as="geometry"/></mxCell><mxCell id="edge" edge="1" source="blank" target="bound"/></root></mxGraphModel>"##
    );
    let result = inspect(&format!("<mxfile>{}</mxfile>", compressed_page("p", &model)));
    assert_eq!(result["shapes"], json!([
        {"pageId":"p","pageName":"p","cellId":"blank","cellLabel":""},
        {"pageId":"p","pageName":"p","cellId":"bound","cellLabel":"Title","noteId":NOTE_A},
        {"pageId":"p","pageName":"p","cellId":"caption","cellLabel":"Caption"},
        {"pageId":"p","pageName":"p","cellId":"port","cellLabel":""},
    ]));
    assert_eq!(result["nodeCount"], 2);
    assert_eq!(result["edgeCount"], 1);
    assert_eq!(result["bindings"], json!([
        {"pageId":"p","pageName":"p","cellId":"bound","cellLabel":"Title","noteId":NOTE_A}
    ]));
}
