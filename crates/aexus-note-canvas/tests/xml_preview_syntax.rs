//! XML lexical failures must stop before the corresponding preview callback.
//! The Manager owns execution of these fixtures.
use aexus_note_canvas::execute;
use serde_json::{json, Value};

const KEPT: &str = "<mxCell id='kept' value='Kept' vertex='1'><mxGeometry width='100' height='40'/></mxCell>";
const LATER: &str = "<mxCell id='later' value='Second' vertex='1'><mxGeometry x='200' width='100' height='40'/></mxCell>";

fn document(cells: &str) -> String {
    format!("<mxGraphModel><root>{cells}</root></mxGraphModel>")
}

fn preview(xml: &str) -> Value {
    execute("canvas.xml.preview", json!({"xml":xml})).expect("nullable native preview")
}

fn keeps_only_first(tail: &str) {
    let expected = preview(&document(KEPT));
    let actual = preview(&document(&format!("{KEPT}{tail}")));
    assert_eq!(actual, expected, "invalid tail: {tail:?}");
    assert!(actual["svg"].as_str().expect("the first box survives").contains(">Kept</text>"));
}

#[test]
fn invalid_start_tag_attributes_never_create_their_box() {
    for cell in [
        "<mxCell id='bad' value='<' vertex='1'><mxGeometry width='100' height='40'/></mxCell>",
        "<mxCell id='bad' vertex='1' 1bad='x'><mxGeometry width='100' height='40'/></mxCell>",
        "<mxCell id='bad' vertex='1' bad?='x'><mxGeometry width='100' height='40'/></mxCell>",
        "<mxCell id='bad'vertex='1'><mxGeometry width='100' height='40'/></mxCell>",
        "<mxCell id='bad' vertex=1><mxGeometry width='100' height='40'/></mxCell>",
        "<mxCell id='bad' vertex='1'><mxGeometry junk='<' width='100' height='40'/></mxCell>",
        "<mxCell id='bad' vertex='1'><mxGeometry width='100'height='40'/></mxCell>",
    ] {
        assert_eq!(preview(&document(cell)), json!({"svg":null}), "{cell}");
        keeps_only_first(cell);
    }
}

#[test]
fn invalid_ancestor_names_stop_before_nested_cells() {
    for name in ["1bad", ".bad", "\u{301}bad", "bad?"] {
        let nested = format!("<{name}>{LATER}</{name}>");
        assert_eq!(preview(&document(&nested)), json!({"svg":null}), "{name:?}");
        keeps_only_first(&nested);
    }
}

#[test]
fn legal_unicode_names_escaped_values_and_free_pi_content_remain_accepted() {
    let xml = r##"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<!DOCTYPE 文档>
<?xml-stylesheet href="theme.css"?>
<?指令 arbitrary < & content?>
<文档 xmlns:p="urn:fixture"><mxGraphModel><root><![CDATA[literal < & content]]>
<mxCell id="good" vertex = '1' 属性="metadata" á="combining mark" x·y="middle dot" p:custom="namespace" value="A &lt; B &amp; C">
<mxGeometry width = "100" height = '40' />
</mxCell></root></mxGraphModel></文档>"##;
    let result = preview(xml);
    let rendered = result["svg"].as_str().expect("all lexical forms are valid XML 1.0");
    assert!(rendered.contains(">A &lt; B &amp; C</text>"));
    assert_eq!(rendered.matches("rx=\"10\"").count(), 1);
}

#[test]
fn invalid_processing_instructions_preserve_only_prior_boxes() {
    for instruction in ["<??>", "<?1bad?>", "<?XmL?>", "<?tool \u{1}?>"] {
        let tail = format!("{instruction}{LATER}");
        keeps_only_first(&tail);
        assert_eq!(preview(&document(&tail)), json!({"svg":null}), "{instruction:?}");
    }
}

#[test]
fn malformed_or_misplaced_xml_declarations_stop_before_boxes() {
    for prefix in [
        "<?xml?>",
        "<?xml encoding='UTF-8'?>",
        "<?xml version='1.0' version='1.0'?>",
        "<?xml version='1.0'encoding='UTF-8'?>",
        "<?xml version='1.0' standalone='yes' encoding='UTF-8'?>",
        "<?xml version='1.0' encoding='1bad'?>",
        "<?xml version='1.0' standalone='YES'?>",
        "<?xml version='2.0'?>",
        "<?xml version='1.0' extra='value'?>",
        " <?xml version='1.0'?>",
        "<!--before--><?xml version='1.0'?>",
        "<?xml version='1.0'?><?xml version='1.0'?>",
    ] {
        assert_eq!(preview(&format!("{prefix}{}", document(LATER))), json!({"svg":null}), "{prefix}");
    }
    keeps_only_first(&format!("<?xml version='1.0'?>{LATER}"));
}

#[test]
fn valid_xml_declarations_and_utf8_bom_keep_the_same_preview() {
    let expected = preview(&document(KEPT));
    for prefix in [
        "<?xml version='1.0'?>",
        "<?xml version = '1.0' encoding='UTF-8' standalone='no' ?>",
        "\u{FEFF}<?xml version=\"1.0\"?>",
    ] {
        assert_eq!(preview(&format!("{prefix}{}", document(KEPT))), expected, "{prefix:?}");
    }
}

#[test]
fn forbidden_raw_text_and_control_characters_stop_at_their_position() {
    for malformed in ["]]>", "<!--\u{1}-->", "<?tool \u{1}?>"] {
        keeps_only_first(&format!("{malformed}{LATER}"));
    }
    // Entity expansion may produce ']]>' legally; only its literal spelling in
    // character data is forbidden. Raw '<' and '&' remain legal in PI content.
    let result = preview(&document(&format!("{KEPT}]]&gt;<?tool < & ?>{LATER}")));
    let rendered = result["svg"].as_str().expect("escaped content remains valid");
    assert!(rendered.contains(">Kept</text>"));
    assert!(rendered.contains(">Second</text>"));
    assert_eq!(rendered.matches("rx=\"10\"").count(), 2);
}

#[test]
fn doctype_is_allowed_once_before_the_document_element() {
    let valid = format!("<!DOCTYPE mxGraphModel>{}", document(KEPT));
    assert_eq!(preview(&valid), preview(&document(KEPT)));
    let repeated = format!("<!DOCTYPE mxGraphModel><!DOCTYPE mxGraphModel>{}", document(LATER));
    assert_eq!(preview(&repeated), json!({"svg":null}));
    keeps_only_first(&format!("<!DOCTYPE mxGraphModel>{LATER}"));
}
