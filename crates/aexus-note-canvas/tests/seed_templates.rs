//! Native gallery/Drawio fixtures taken from the Swift reference, through public IPC.
use aexus_note_canvas::execute;
use serde_json::{json, Value};

fn call(operation: &str, payload: Value) -> Value {
    execute(operation, payload).unwrap_or_else(|error| panic!("{operation}: {error}"))
}

// DrawioDiagram.blankXML, not an XML string produced by the implementation under test.
const BLANK_XML: &str = r#"<mxfile host="AexusNotes" version="32.7.4" type="device">
  <diagram id="page-1" name="Page-1">
    <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1600" pageHeight="1000" math="1" shadow="0">
      <root>
        <mxCell id="0" />
        <mxCell id="1" parent="0" />
      </root>
    </mxGraphModel>
  </diagram>
</mxfile>"#;

#[test]
fn blank_xml_and_chinese_creation_metadata_match_the_native_store() {
    let blank = call("canvas.template.build", json!({
        "name": "blankCanvas", "language": "zhHans", "isDark": true
    }));
    assert_eq!(blank["xml"], BLANK_XML);
    assert_eq!(blank["title"], "未命名节点流图");
    assert_eq!(blank["icon"], "square.on.circle");
    assert_eq!(blank["accentHex"], "#F08705");
    assert_eq!(blank["modules"], json!([]));
    assert_eq!(blank["bindings"], json!([]));
    assert!(blank["svg"].is_null(), "An empty canvas has no native SVG preview.");
    assert_eq!(blank["nodeCount"], 0);
    assert_eq!(blank["edgeCount"], 0);

    let gallery = call("canvas.template.list", json!({ "language": "zhHans" }));
    assert_eq!(gallery[0]["title"], "空白节点流图");
    assert_eq!(gallery[0]["subtitle"], "纯净点阵节点流图画布，任意形状均可绑定笔记");
    assert_eq!(gallery[0]["icon"], "square.dashed");
    assert_eq!(gallery[0]["accentHex"], blank["accentHex"]);

    let english = call("canvas.template.list", json!({ "language": "en" }));
    assert_eq!(english[0]["title"], "Blank Node Flow");
    assert_eq!(english[4]["subtitle"], "Problem formulation, core methodology, and evaluation matrix");
}

#[test]
fn the_six_native_kinds_keep_their_order_and_reference_topology_counts() {
    let gallery = call("canvas.template.list", json!({ "language": "en" }));
    let ids: Vec<&str> = gallery.as_array().expect("A gallery array").iter()
        .map(|entry| entry["id"].as_str().expect("A template ID")).collect();
    assert_eq!(ids.as_slice(), &[
        "blankCanvas", "scientificPipeline", "multiAgentDAG",
        "layeredSystemArchitecture", "researchPaperMethodology", "swimlaneProtocol",
    ]);
    let fixtures = [
        ("blankCanvas", 0usize, 0usize, "Page-1", "Untitled Node Flow"),
        ("scientificPipeline", 4, 3, "Scientific Pipeline", "Scientific Paper Pipeline (MathJax)"),
        ("multiAgentDAG", 5, 6, "Multi-Agent DAG", "Multi-Agent Orchestrator DAG"),
        ("layeredSystemArchitecture", 3, 2, "System Architecture", "Layered System Architecture"),
        ("researchPaperMethodology", 4, 4, "Paper Methodology", "Research Methodology & Ablation"),
        ("swimlaneProtocol", 3, 2, "Protocol Flow", "Cross-Module Swimlane Flow"),
    ];
    let (mut nodes, mut edges) = (0, 0);
    for (name, expected_nodes, expected_edges, page_name, persisted_title) in fixtures {
        let built = call("canvas.template.build", json!({ "name": name, "language": "en" }));
        let xml = built["xml"].as_str().expect("Template XML");
        let module_count = built["modules"].as_array().expect("Module descriptions").len();
        let vertex_count = xml.matches(" vertex=\"1\"").count();
        let edge_count = xml.matches(" edge=\"1\"").count();
        assert_eq!(module_count, expected_nodes, "{name}");
        assert_eq!(vertex_count, expected_nodes, "{name}");
        assert_eq!(edge_count, expected_edges, "{name}");
        assert_eq!(built["nodeCount"].as_u64(), Some(expected_nodes as u64), "{name}");
        assert_eq!(built["edgeCount"].as_u64(), Some(expected_edges as u64), "{name}");
        assert_eq!(built["pageName"], page_name, "{name}");
        assert_eq!(built["title"], persisted_title, "{name}");
        assert_eq!(built["bindingPageName"], persisted_title, "{name}");
        assert!(xml.contains(&format!("<diagram id=\"page-1\" name=\"{page_name}\">")), "{name}");
        nodes += module_count;
        edges += edge_count;
    }
    assert_eq!((nodes, edges), (19, 17));
}

#[test]
fn scientific_mathjax_binding_preserves_html_body_and_visual_preview() {
    let unbound = call("canvas.template.build", json!({ "name": "scientificPipeline" }));
    let bound = call("canvas.template.build", json!({
        "name": "scientificPipeline", "language": "zhHans",
        "noteIdsByCellId": { "s1": "01234567-89ab-4cde-8fab-0123456789ab" }
    }));
    let unbound_xml = unbound["xml"].as_str().expect("Unbound XML");
    let bound_xml = bound["xml"].as_str().expect("Bound XML");
    // The HTML entity must survive XML parsing as &amp;, and TeX backslashes
    // must remain single literal backslashes inside the HTML label.
    let expected_label = r##"&lt;b&gt;Data Ingestion &amp;amp; Representation&lt;/b&gt;&lt;div data-aexus-spec=&quot;1&quot; style=&quot;margin-top:3px;&quot;&gt;$$\mathcal{X} \in \mathbb{R}^{B \times T \times D}$$&lt;/div&gt;"##;
    assert!(unbound_xml.contains(&format!("value=\"{expected_label}\"")));
    assert!(bound_xml.contains(&format!(
        "<UserObject label=\"{expected_label}\" aexusNoteId=\"01234567-89AB-4CDE-8FAB-0123456789AB\" id=\"s1\">"
    )));
    assert!(!unbound_xml.contains("<UserObject "));
    assert_eq!(bound_xml.matches("<UserObject ").count(), 1);
    assert!(bound_xml.contains(r#"<mxCell id="s2" value="&lt;b&gt;Backbone Encoder"#));
    assert!(bound_xml.contains(r#"<mxGeometry x="70" y="170" width="220" height="96" as="geometry" />"#));
    assert!(bound_xml.contains(
        r#"$$\mathcal{L}_{total} = \mathcal{L}_{task} + \lambda \mathcal{L}_{reg}$$"#
    ));
    assert_eq!(bound["modules"][0], json!({
        "cellId": "s1", "title": "Data Ingestion & Representation",
        "body": "Raw multimodal corpus preprocessing, tokenization, and tensor normalization."
    }));
    assert_eq!(bound["modules"], unbound["modules"], "Binding must not rewrite native note text.");
    assert_eq!(bound["title"], "Scientific Paper Pipeline (MathJax)");
    assert_eq!(bound["pageName"], "Scientific Pipeline");
    assert_eq!(bound["bindingPageName"], "Scientific Paper Pipeline (MathJax)");
    assert_eq!(bound["bindings"], json!([{
        "cellId": "s1", "label": "Data Ingestion & Representation",
        "noteId": "01234567-89AB-4CDE-8FAB-0123456789AB",
        "pageId": "page-1", "pageName": "Scientific Paper Pipeline (MathJax)"
    }]));
    assert!(unbound["svg"].is_string(), "A populated template has a native SVG preview.");
    assert_eq!(bound["svg"], unbound["svg"], "A note binding changes no visible geometry or label.");
}

#[test]
fn explicit_chinese_aliases_and_unresolved_language_have_stable_pure_behavior() {
    for language in ["zhHans", " ZH-HANS ", "zh_cn", "zh-hant", "chinese", "cn"] {
        let listed = call("canvas.template.list", json!({ "language": language }));
        assert_eq!(listed[1]["title"], "科研方法流水线 (MathJax)", "{language}");
    }
    for payload in [
        json!({}), json!({ "language": "en" }), json!({ "language": "English" }),
        json!({ "language": "system" }), json!({ "language": "auto" }),
        json!({ "language": "default" }), json!({ "language": "unknown-language" }),
    ] {
        let listed = call("canvas.template.list", payload);
        assert_eq!(listed[0]["title"], "Blank Node Flow");
    }
}

#[test]
fn invalid_template_bindings_fail_before_producing_a_document() {
    for (payload, expected_message) in [
        (json!({ "name": "not-a-template" }), "Unknown Pad template"),
        (json!({
            "name": "scientificPipeline", "noteIdsByCellId": { "s1": "not-a-uuid" }
        }), "Invalid note UUID for s1"),
        (json!({
            "name": "scientificPipeline",
            "noteIdsByCellId": { "s99": "01234567-89ab-4cde-8fab-0123456789ab" }
        }), "Unknown template module cell ID: s99"),
        (json!({ "name": "scientificPipeline", "noteIdsByCellId": [] }), "noteIdsByCellId must be an object"),
    ] {
        let error = execute("canvas.template.build", payload).expect_err("Invalid input must fail.");
        assert!(error.contains(expected_message), "{error}");
    }
}
