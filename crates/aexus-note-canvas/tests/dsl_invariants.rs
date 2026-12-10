use aexus_note_canvas::execute;
use chrono::{Local, Timelike};
use serde_json::{json, Value};

fn call(operation: &str, payload: Value) -> Value {
    execute(operation, payload).unwrap_or_else(|error| panic!("{operation}: {error}"))
}

fn parse(source: &str) -> Value {
    let result = call("canvas.dsl.parse", json!({ "source": source }));
    assert_eq!(result["valid"], true, "{}", result["diagnostics"]);
    result["document"].clone()
}

fn format(document: &Value) -> String {
    call("canvas.dsl.format", json!({ "document": document }))["dsl"]
        .as_str().expect("formatted DSL").to_owned()
}

fn find_node<'a>(document: &'a Value, id: &str) -> &'a Value {
    let mut pending: Vec<&Value> = document["nodes"].as_array().expect("nodes").iter().collect();
    while let Some(node) = pending.pop() {
        if node["id"].as_str() == Some(id) { return node; }
        if let Some(children) = node["children"].as_array() { pending.extend(children); }
    }
    panic!("Missing node {id}");
}

fn diagnostic_contains(result: &Value, fragment: &str) -> bool {
    result["diagnostics"].as_array().expect("diagnostics").iter()
        .any(|diagnostic| diagnostic["message"].as_str().is_some_and(|message| message.contains(fragment)))
}

#[test]
fn quoted_wiki_and_pipe_attributes_preserve_semantic_values() {
    let source = r##"aexus-canvas v1
kind: mindmap
title: "结构 \"A\""
direction: LR

- "Root [literal]" [id:root, note:[[笔记, A | B]] | noteId:01234567-89ab-4cde-8fab-0123456789ab, url:"https://example.com/?a=1|b=2", tag:"zeta, one", tag:"alpha:two", style:"rounded=1;custom=a|b;", callout:"line1\nline2"]
  > A plain note
  > A second line
  >> "Quoted \"text\"\nnext" [page:3]
  - "Child" [id:child, collapsed, side:left]
  - Child [draft]"##;
    let document = parse(source);
    assert_eq!(document["title"], "结构 \"A\"");
    let root = find_node(&document, "root");
    assert_eq!(root["linkedNoteTitle"], "笔记, A | B");
    assert_eq!(root["linkedNoteId"], "01234567-89AB-4CDE-8FAB-0123456789AB");
    assert_eq!(root["hyperlinkURL"], "https://example.com/?a=1|b=2");
    assert_eq!(root["styleRaw"], "rounded=1;custom=a|b;");
    assert_eq!(root["calloutText"], "line1\nline2");
    assert_eq!(root["noteText"], "A plain note\nA second line");
    assert_eq!(root["quoteText"], "Quoted \"text\"\nnext");
    assert_eq!(root["sourcePageIndex"], 3);
    assert_eq!(root["labels"], json!(["zeta, one", "alpha:two"]));
    assert_eq!(find_node(&document, "child")["isCollapsed"], true);
    assert_eq!(find_node(&document, "child")["preferredSide"], "left");
    assert_eq!(find_node(&document, "n1")["title"], "Child [draft]");
    let canonical = format(&document);
    let reparsed = parse(&canonical);
    assert_eq!(find_node(&reparsed, "root")["linkedNoteTitle"], "笔记, A | B");
    assert_eq!(find_node(&reparsed, "root")["labels"], json!(["alpha:two", "zeta, one"]));
    assert_eq!(format(&reparsed), canonical);
}

#[test]
fn canonical_output_matches_the_swift_golden_layout() {
    let document = parse(
        "aexus-canvas v1\nkind: MINDMAP\ntitle:X\ndirection:lr\ntheme:classicPaper\n\n- Root [id:r, tag:b, tag:a]\n    - Kid [id:k]\n",
    );
    let expected = "aexus-canvas v1\nkind: mindmap\ntitle: \"X\"\ndirection: LR\n\n- \"Root\" [id:r, tag:a, tag:b]\n  - \"Kid\" [id:k]\n";
    assert_eq!(format(&document), expected);
    assert_eq!(format(&parse(expected)), expected);
}

const PAGES: &str = r##"aexus-canvas v1
kind: diagram
page p1 "First" {
  node one "A" [cellId:"same"]
  node two "B" [cellId:"target"]
  edge one -> two [id:link1, cellId:"edge"]
}
page p2 "Second" {
  node three "C" [cellId:"same"]
  node four "D" [cellId:"target"]
  edge three -> four [id:link2, cellId:"edge"]
}"##;

#[test]
fn page_local_cells_can_repeat_but_aliases_and_endpoints_are_scoped_correctly() {
    let document = parse(PAGES);
    assert_eq!(document["pages"].as_array().expect("pages").len(), 2);
    assert_eq!(find_node(&document, "one")["cellId"], "same");
    assert_eq!(find_node(&document, "three")["cellId"], "same");
    assert_eq!(find_node(&document, "three")["pageId"], "p2");
    assert_eq!(format(&parse(&format(&document))), format(&document));

    let cross_page = PAGES.replace("edge three -> four", "edge three -> one");
    let result = call("canvas.dsl.validate", json!({ "dsl": cross_page }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "target 'one'"));
    assert_eq!(result["diagnostics"][0]["line"], 11);
    assert_eq!(result["diagnostics"][0]["column"], 3);

    let duplicate_alias = PAGES.replace("node three", "node one");
    let result = call("canvas.dsl.parse", json!({ "text": duplicate_alias }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "Duplicate identifier 'one'"));

    let duplicate_cell = PAGES.replacen("cellId:\"target\"", "cellId:\"same\"", 1);
    let result = call("canvas.dsl.parse", json!(duplicate_cell));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "cell ID 'same' on page 'p1'"));
}

#[test]
fn malformed_strings_and_unknown_annotations_report_source_locations() {
    let source = "aexus-canvas v1\nkind: mindmap\n- \"Unclosed [id:r]\n";
    let result = call("canvas.dsl.parse", json!({ "source": source }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "Unclosed"));
    assert_eq!(result["diagnostics"][0]["line"], 3);
    let source = "aexus-canvas v1\nkind: mindmap\n- Root [id:r]\nboundary b \"Missing\" nodes:[absent]\n";
    let result = call("canvas.dsl.validate", json!({ "source": source }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "Boundary references unknown node 'absent'"));
    assert_eq!(result["diagnostics"][0]["line"], 4);
}

#[test]
fn direct_ast_cycles_duplicates_and_dangling_references_are_rejected() {
    let group_cycle = json!({
        "kind": "diagram", "nodes": [],
        "groups": [
            { "id": "g1", "label": "A", "parentGroupId": "g2" },
            { "id": "g2", "label": "B", "parentGroupId": "g1" }
        ]
    });
    let result = call("canvas.dsl.validate", json!({ "document": group_cycle }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "Cyclic group"));
    assert!(execute("canvas.dsl.format", json!({ "document": group_cycle })).is_err());

    let node_cycle = json!({
        "kind": "mindmap",
        "nodes": [{ "id": "a", "parentId": "b" }, { "id": "b", "parentId": "a" }]
    });
    let result = call("canvas.dsl.validate", json!({ "document": node_cycle }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "Cyclic node"));

    let duplicate = json!({ "kind": "diagram", "nodes": [{ "id": "n" }, { "id": "n" }] });
    assert!(execute("canvas.dsl.format", json!({ "document": duplicate })).is_err());

    let dangling = json!({
        "kind": "diagram", "nodes": [{ "id": "n" }],
        "edges": [{ "id": "e", "sourceId": "n", "targetId": "missing" }]
    });
    let result = call("canvas.dsl.validate", json!({ "document": dangling }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "target 'missing'"));

    let unknown_page = json!({ "kind": "diagram", "nodes": [{ "id": "n", "pageId": "absent" }] });
    let result = call("canvas.dsl.validate", json!({ "document": unknown_page }));
    assert_eq!(result["valid"], false);
    assert!(diagnostic_contains(&result, "unknown page 'absent'"));
}

#[test]
fn every_mainline_template_is_real_parseable_dsl() {
    let expected = [
        ("architecture", "diagram"), ("flowchart", "diagram"), ("product-mindmap", "mindmap"),
        ("study-tree", "mindmap"), ("sequence", "diagram"), ("erd", "diagram"),
        ("swot", "mindmap"), ("okr", "mindmap"), ("roadmap", "mindmap"),
    ];
    let listed = call("canvas.dsl.template", json!({}));
    let names: Vec<_> = listed["templates"].as_array().expect("templates").iter()
        .map(|template| template["name"].as_str().expect("template name")).collect();
    assert_eq!(names, expected.iter().map(|(name, _)| *name).collect::<Vec<_>>());
    for (name, kind) in expected {
        let generated = call("canvas.dsl.template", json!({
            "name": name, "variables": { "title": "Release \"旗舰\"", "owner": "Team A" }
        }));
        assert_eq!(generated["document"]["kind"], kind);
        assert_eq!(generated["document"]["title"], "Release \"旗舰\"");
        let source = generated["dsl"].as_str().expect("template DSL");
        assert!(!source.contains("{{"));
        let document = parse(source);
        assert!(!document["nodes"].as_array().expect("template nodes").is_empty());
        assert_eq!(format(&document), source);
    }
    assert!(execute("canvas.dsl.template", json!({ "name": "missing" })).is_err());
}

#[test]
fn diff_ignores_label_order_and_reports_only_changed_entities() {
    let before = parse("aexus-canvas v1\nkind: mindmap\ntitle: Before\n- Root [id:r, tag:b, tag:a]\n  - Child [id:c]\n");
    let mut after = before.clone();
    after["title"] = json!("After");
    after["nodes"][0]["labels"] = json!(["a", "b"]);
    after["nodes"][0]["children"][0]["title"] = json!("Renamed");
    after["edges"] = json!([{ "id": "rel", "sourceId": "r", "targetId": "c", "label": "Related", "isDashed": true }]);
    let diff = call("canvas.dsl.diff", json!({ "before": before, "after": after }));
    assert_eq!(diff["headerChanges"], json!(["title: \"Before\" -> \"After\""]));
    assert_eq!(diff["modifiedNodeIds"], json!(["c"]));
    assert_eq!(diff["addedEdgeIds"], json!(["rel"]));
    assert_eq!(diff["addedNodeIds"], json!([]));
    assert_eq!(diff["removedNodeIds"], json!([]));
    assert_eq!(diff["annotationChanges"], json!([]));
}

#[test]
fn mindmap_ids_namespaces_annotations_and_local_dates_survive_conversion() {
    let source = r##"aexus-canvas v1
kind: mindmap
title: Workbook
- Root [id:root]
  - Child [id:topic, start:2026-12-10, end:2026-12-09, progress:180, assignee:"Team A", milestone:true]
floating Loose [id:01234567-89AB-4CDE-8FAB-0123456789AB, x:360, y:-220]
boundary shared "Boundary" nodes:[topic] [root:root]
summary shared "Summary" parent:root nodes:[topic]
link root -> topic : "Related" [id:shared, bendX:11, bendY:-22]"##;
    let document = parse(source);
    let existing = "11111111-2222-4333-8444-555555555555";
    let first = call("canvas.mindmap.encode", json!({ "document": document, "existingId": existing }))["mindmap"].clone();
    let mut renamed = document.clone();
    renamed["title"] = json!("Renamed workbook");
    renamed["nodes"][0]["title"] = json!("Renamed root");
    let second = call("canvas.mindmap.encode", json!({ "document": renamed, "existingId": existing }))["mindmap"].clone();
    assert_eq!(first["id"], existing);
    assert_eq!(first["rootNodeId"], second["rootNodeId"]);
    let root_id = first["rootNodeId"].as_str().expect("stable root ID");
    assert_eq!(root_id.len(), 36);
    assert_eq!(root_id.as_bytes()[14], b'5');
    assert!(matches!(root_id.as_bytes()[19], b'8' | b'9' | b'A' | b'B'));

    let raw_nodes = first["nodes"].as_array().expect("MindMap nodes");
    let child = raw_nodes.iter().find(|node| node["title"] == "Child").expect("child");
    let loose = raw_nodes.iter().find(|node| node["title"] == "Loose").expect("floating node");
    assert_eq!(loose["id"], "01234567-89AB-4CDE-8FAB-0123456789AB");
    assert_eq!(loose["floatingPosition"], json!({ "x": 360.0, "y": -220.0 }));
    assert_eq!(child["parentId"], first["rootNodeId"]);
    assert_eq!(child["id"], second["nodes"][1]["id"]);
    assert_eq!(child["taskInfo"]["progress"], 100);
    assert_eq!(child["taskInfo"]["isMilestone"], true);
    assert_eq!(child["taskInfo"]["assignee"], "Team A");
    assert_eq!(child["taskInfo"]["startDate"], child["taskInfo"]["endDate"]);
    let timestamp = child["taskInfo"]["startDate"].as_f64().expect("epoch seconds");
    let local = chrono::DateTime::from_timestamp(timestamp as i64, 0).expect("date").with_timezone(&Local);
    assert_eq!(local.format("%Y-%m-%d").to_string(), "2026-12-10");
    assert_eq!((local.hour(), local.minute(), local.second()), (0, 0, 0));

    let boundary = &first["annotations"]["boundaries"][0];
    let summary = &first["annotations"]["summaries"][0];
    let relation = &first["annotations"]["relationships"][0];
    assert_eq!(boundary["rootNodeId"], first["rootNodeId"]);
    assert_eq!(boundary["nodeIds"][0], child["id"]);
    assert_eq!(summary["parentNodeId"], first["rootNodeId"]);
    assert_eq!(summary["targetNodeIds"][0], child["id"]);
    assert_eq!(relation["sourceNodeId"], first["rootNodeId"]);
    assert_eq!(relation["targetNodeId"], child["id"]);
    assert_eq!(relation["bendOffset"], json!({ "x": 11.0, "y": -22.0 }));
    assert_ne!(boundary["id"], summary["id"]);
    assert_ne!(summary["id"], relation["id"]);
    assert_ne!(boundary["id"], relation["id"]);
    assert_eq!(first["annotations"], second["annotations"]);

    let decoded = call("canvas.mindmap.decode", json!({ "mindmap": first }));
    let decoded_child = find_node(&decoded, child["id"].as_str().expect("mapped child ID"));
    assert_eq!(decoded_child["schedule"]["startDateISO"], "2026-12-10");
    assert_eq!(decoded_child["schedule"]["endDateISO"], "2026-12-10");
    assert_eq!(decoded_child["schedule"]["progress"], 100);
    assert_eq!(decoded["boundaries"][0]["nodeIds"][0], child["id"]);
    assert_eq!(decoded["summaries"][0]["targetNodeIds"][0], child["id"]);
}
