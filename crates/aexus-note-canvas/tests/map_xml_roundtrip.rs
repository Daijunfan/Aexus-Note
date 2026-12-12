//! Round trips for the Map code panel and incremental Drawio updates.
use aexus_note_canvas::execute;
use serde_json::{json, Value};

fn call(op: &str, payload: Value) -> Value {
    execute(op, payload).unwrap_or_else(|error| panic!("{op}: {error}"))
}

#[test]
fn quoted_connectors_and_case_distinct_ids_keep_their_edges() {
    let source = r#"map "图"
A["源 <-.-> 节点"] -- a["目的 : ->"] : "箭头 <->"
map -> A
node -> map"#;
    let mut original = call("topology.dsl.parse", json!({"source":source}));
    assert_eq!(original["nodes"].as_array().expect("nodes").len(), 4);
    assert_eq!(original["nodes"][0]["title"], "源 <-.-> 节点");
    assert_eq!(original["nodes"][1]["title"], "目的 : ->");
    assert_eq!(original["edges"][0]["arrowStyle"], "undirected");
    assert_eq!(original["edges"][0]["label"], "箭头 <->");
    original["edges"][0]["colorHex"] = json!("#0088FF");
    let code = call("topology.dsl.serialize", json!({"map":original}));
    let result = call("topology.dsl.parse", json!({"source":code["code"],"existingMap":original}));
    assert_eq!(result["nodes"], original["nodes"]);
    assert_eq!(result["edges"], original["edges"]);
}

#[test]
fn duplicate_titles_cannot_redirect_a_map_binding() {
    let id = "11111111-1111-4111-8111-111111111111";
    let other = "22222222-2222-4222-8222-222222222222";
    let code = call("topology.dsl.serialize", json!({
        "nodes":[{"id":"n","code":"n","title":"Node","noteBinding":{"kind":"linkedNote","noteId":id}}],
        "noteTitlesById":{(id):"Duplicate",(other):"Duplicate"}
    }));
    let result = call("topology.dsl.parse", json!({"source":code["code"],"noteIdsByTitle":{"Duplicate":other}}));
    assert_eq!(result["nodes"][0]["noteBinding"]["noteId"], id);
}

#[test]
fn layered_graph_preserves_fixed_nodes_and_counts_skipped_rows() {
    let graph = json!({
        "custom":"keep",
        "nodes":[{"id":"A","isFixed":true,"x":7},{"id":"B","y":42},{"id":"C"},{"id":"D"}],
        "edges":[{"sourceNodeId":"A","targetNodeId":"C"},{"source":"B","target":"C"}]
    });
    let result = call("graph.layout", json!({"graph":graph,"mode":"topology","onlyIndices":[0,2,3]}));
    assert_eq!(result["custom"], "keep");
    assert_eq!(result["edges"], graph["edges"]);
    let nodes = &result["nodes"];
    assert_eq!(nodes[0]["x"], 7.0);
    assert_eq!(nodes[1]["y"], 42.0);
    assert_eq!(nodes[2]["x"], 420.0);
    assert_eq!(nodes[2]["y"], 260.0);
    assert_eq!(nodes[3]["y"], 372.0);
}

const LEGACY: &str = r#"<mxGraphModel><root>
<mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="layer" parent="0"/>
<mxCell id="n" vertex="1" parent="layer" value="&lt;b&gt;Old&lt;/b&gt;" custom="keep"
 aexusNoteId="11111111-1111-4111-8111-111111111111" data-aexus-note-title="Linked">
<mxGeometry x="4" y="5" width="80" height="60" as="geometry"><mxPoint x="8" y="9"/></mxGeometry>
</mxCell></root></mxGraphModel>"#;

fn merged(doc: &Value, xml: &str) -> String {
    call("canvas.xml.encode", json!({"document":doc,"existingXml":xml}))["xml"]
        .as_str().expect("XML").to_owned()
}

#[test]
fn direct_binding_geometry_and_raw_layer_survive_incremental_edits() {
    let mut doc = call("canvas.xml.decode", json!({"xml":LEGACY}));
    assert!(doc["nodes"][0].get("parentId").is_none());
    doc["nodes"][0]["frame"]["width"] = json!(144);
    let output = merged(&doc, LEGACY);
    assert!(output.contains(r#"parent="layer""#));
    assert!(output.contains(r#"custom="keep""#));
    assert!(output.contains("&lt;b&gt;Old&lt;/b&gt;"));
    assert!(output.contains(r#"<mxPoint x="8" y="9"/>"#));
    assert_eq!(output.matches("<mxCell ").count(), 4);
    let result = call("canvas.xml.decode", json!({"xml":output}));
    assert_eq!(result["nodes"][0]["frame"]["width"], 144.0);
    assert_eq!(result["nodes"][0]["linkedNoteTitle"], "Linked");
    doc["nodes"][0]["title"] = json!("Renamed");
    let node = doc["nodes"][0].as_object_mut().expect("node");
    node.remove("linkedNoteId");
    node.remove("linkedNoteTitle");
    let output = merged(&doc, LEGACY);
    assert!(!output.contains("aexusNoteId"));
    assert!(!output.contains("data-aexus-note-title"));
    assert_eq!(call("canvas.xml.decode", json!({"xml":output}))["nodes"][0]["title"], "Renamed");
}

#[test]
fn explicit_equation_metadata_cannot_resurrect_an_old_formula() {
    let original = LEGACY.replace("custom=", r#"aexusLatex="x" custom="#);
    let mut doc = call("canvas.xml.decode", json!({"xml":original}));
    doc["nodes"][0]["equationLatex"] = json!("y^2");
    let output = merged(&doc, &original);
    let mut next = call("canvas.xml.decode", json!({"xml":output}));
    assert_eq!(next["nodes"][0]["equationLatex"], "y^2");
    next["nodes"][0].as_object_mut().expect("node").remove("equationLatex");
    let removed = merged(&next, &output);
    assert!(!removed.contains("aexusLatex"));
    assert!(call("canvas.xml.decode", json!({"xml":removed}))["nodes"][0].get("equationLatex").is_none());
}
