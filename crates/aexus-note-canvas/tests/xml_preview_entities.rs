//! Darwin preview controls and the bounded, local-only entity policy.
use aexus_note_canvas::execute;
use serde_json::{json, Value};

fn preview(xml: &str) -> Value {
    execute("canvas.xml.preview", json!({ "xml": xml })).expect("nullable XML preview")
}

fn cell(id: &str, value: &str) -> String {
    format!(
        "<mxCell id='{id}' value='{value}' vertex='1'><mxGeometry width='16' height='16'/></mxCell>"
    )
}

#[test]
fn darwin_rejects_bad_doctype_tokens_and_utf16_declared_on_utf8_input() {
    let first = cell("n", "N");
    for prefix in [
        "<!doctype mxCell>",
        "<!DOCTYPE mxCell [BROKEN]>",
        "<?xml version='1.0' encoding='UTF-16'?>",
    ] {
        assert_eq!(preview(&format!("{prefix}{first}")), json!({"svg": null}), "{prefix}");
    }
}

#[test]
fn malformed_attribute_after_complete_dimensions_stops_before_geometry_callback() {
    let malformed = cell("z", "Z").replace("height='16'", "height='16'junk='x'");
    assert_eq!(preview(&malformed), json!({"svg": null}));

    let first = cell("n", "N");
    let xml = format!("<root>{first}{malformed}</root>");
    let actual = preview(&xml);
    assert_eq!(actual, preview(&first));
    assert!(actual["svg"].as_str().expect("completed box").contains(">N</text>"));
}

#[test]
fn darwin_literal_entity_expands_before_the_cell_label_is_rendered() {
    let xml = format!(r#"<!DOCTYPE mxCell [<!ENTITY label "Expanded">]>{}"#, cell("n", "&label;"));
    let result = preview(&xml);
    let svg = result["svg"].as_str().expect("the native preview rendered this entity");
    assert_eq!(svg.matches("<rect").count(), 2);
    assert!(svg.contains(">Expanded</text>"));
    assert_eq!(result, preview(&cell("n", "Expanded")));
}

#[test]
fn unsupported_entity_declarations_stop_before_the_first_cell() {
    // URNs keep the external identifiers independent of files and network resources.
    let first = cell("n", "N");
    let reference = cell("n", "&label;");
    for subset in [
        "<!ENTITY label SYSTEM 'urn:aexus:unavailable'>",
        "<!ENTITY label PUBLIC 'Fixture' 'urn:aexus:unavailable'>",
        "<!ENTITY % space ' '>%space;",
        "<!ENTITY % external SYSTEM 'urn:aexus:unavailable'>%external;",
        "<!ENTITY label '&label;'>",
        "<!ENTITY label '&other;'><!ENTITY other '&label;'>",
        "<!ENTITY base 'Expanded'><!ENTITY label '&base;'>",
    ] {
        // An unreferenced declaration catches parsers that silently discard the DTD.
        for body in [&first, &reference] {
            let xml = format!("<!DOCTYPE mxCell [{subset}]>{body}");
            assert_eq!(preview(&xml), json!({"svg": null}), "{subset}");
        }
    }
}

#[test]
fn undeclared_reference_preserves_only_previously_completed_boxes() {
    let first = cell("n", "&label;");
    let bad = cell("z", "&missing;");
    let later = cell("late", "Later");
    let xml = format!(
        "<!DOCTYPE root [<!ENTITY label 'Expanded'>]><root>{first}{bad}{later}</root>"
    );
    let result = preview(&xml);
    assert_eq!(result, preview(&cell("n", "Expanded")));
    assert!(result["svg"].as_str().expect("prior box").contains(">Expanded</text>"));
}

fn chunk_document(chunk: &str, body: &str) -> String {
    format!("<!DOCTYPE root [<!ENTITY chunk '{chunk}'>]><root>{body}</root>")
}

#[test]
fn first_cell_accepts_exactly_64_kib_but_rejects_the_next_expansion() {
    let chunk = "A".repeat(1024);
    let limit = cell("n", &"&chunk;".repeat(64));
    let result = preview(&chunk_document(&chunk, &limit));
    // The preview truncates the rendered label to 28 graphemes, after parsing.
    let svg = result["svg"].as_str().expect("exactly 64 KiB is allowed");
    assert!(svg.contains(&format!(">{}</text>", "A".repeat(28))));

    let excess = cell("n", &"&chunk;".repeat(65));
    assert_eq!(preview(&chunk_document(&chunk, &excess)), json!({"svg": null}));
}

#[test]
fn expansion_budget_is_shared_by_text_and_attributes_across_elements_in_utf8_bytes() {
    let chunk = "é".repeat(512);
    let text = "&chunk;".repeat(31);
    let metadata = "&chunk;".repeat(32);
    let first = cell("n", "N");
    let prefix = format!("{text}<metadata value='{metadata}'/>{first}");

    let second = cell("z", "&chunk;");
    let result = preview(&chunk_document(&chunk, &format!("{prefix}{second}")));
    let svg = result["svg"].as_str().expect("both boxes fit in the budget");
    assert_eq!(svg.matches("<rect").count(), 3);
    assert!(svg.contains(">N</text>"));
    assert!(svg.contains(&format!(">{}</text>", "é".repeat(28))));

    let excess = cell("z", "&chunk;&chunk;");
    let partial = preview(&chunk_document(&chunk, &format!("{prefix}{excess}")));
    assert_eq!(partial, preview(&first));
}
