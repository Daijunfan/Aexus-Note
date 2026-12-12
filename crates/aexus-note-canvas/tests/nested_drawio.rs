use aexus_note_canvas::execute;
use serde_json::{json, Value};

const NESTED: &str = r#"<mxfile custom='preserve'><diagram id='p' name='Nested'><mxGraphModel><root>
<mxCell id='0'/><mxCell id='1' parent='0'/>
<object id="outer/1" label="&lt;b&gt;Outer&lt;/b&gt;" aexusNoteId="11111111-1111-4111-8111-111111111111" aexusNoteTitle="Parent note" custom="keep">
  <mxCell parent="1" vertex="1" style="rounded=1;container=1;fontStyle=1;"><mxGeometry x="200" y="100" width="500" height="300" as="geometry"/></mxCell>
</object>
<mxCell id="outside" vertex="1" parent="1" value="Outside"><mxGeometry x="800" y="185" width="120" height="60" as="geometry"/></mxCell>
<mxCell id="lane" parent="outer/1" value="Lane" style="swimlane;" vertex="1" aexusNoteId="22222222-2222-4222-8222-222222222222">
  <mxGeometry x="30" y="40" width="400" height="200" as="geometry"/>
</mxCell>
<mxCell id="inside" vertex="1" parent="lane" value="Child" style="rounded=0;" aexusNoteId="33333333-3333-4333-8333-333333333333">
  <mxGeometry x="15" y="45" width="120" height="60" as="geometry"/>
</mxCell>
<mxCell id="port" vertex="1" parent="inside" style="ellipse;part=1;"><mxGeometry relative="1" x="1" y="0.375" width="8" height="8" as="geometry"><mxPoint x="-4" y="-4" as="offset"/></mxGeometry></mxCell>
<mxCell id="cross" parent="1" edge="1" source="inside" target="outside"><mxGeometry relative="1" as="geometry"><Array as="points"><mxPoint x="743" y="212"/></Array></mxGeometry></mxCell>
<mxCell id="local" parent="outer/1" edge="1" source="lane" target="inside"><mxGeometry relative="1" as="geometry"/></mxCell>
</root></mxGraphModel></diagram></mxfile>"#;

fn call(operation: &str, payload: Value) -> Value {
    execute(operation, payload).unwrap_or_else(|error| panic!("{operation}: {error}"))
}

fn by_id<'a>(values: &'a Value, id: &str) -> &'a Value {
    values.as_array().unwrap().iter().find(|v| v["id"] == id).unwrap_or_else(|| panic!("Missing {id} in {values}"))
}

#[test]
fn nested_card_survives_dsl_round_trip_and_incremental_edits() {
    let doc = call("canvas.xml.decode", json!({"xml":NESTED}));
    let outer = by_id(&doc["nodes"], "outer_1");
    assert_eq!(outer["shape"], "roundedRect");
    assert_eq!(outer["linkedNoteTitle"], "Parent note");
    assert_eq!(by_id(&doc["groups"], "lane")["parentGroupId"], "outer_1");
    assert_eq!(by_id(&doc["nodes"], "inside")["parentId"], "lane");
    assert_eq!(by_id(&doc["nodes"], "port")["parentId"], "inside");
    let formatted = call("canvas.dsl.format", json!({"document":doc}));
    let source = formatted["dsl"].as_str().unwrap();
    let original = call("canvas.dsl.compile", json!({"source":source,"existingXml":NESTED}));
    assert_eq!(original["xml"], NESTED);

    let output = call("canvas.dsl.compile", json!({"source":source.replace("Child", "Revised"),"existingXml":NESTED}));
    let xml = output["xml"].as_str().unwrap();
    assert!(xml.contains(r#"custom="keep""#));
    assert!(xml.contains(r#"label="&lt;b&gt;Outer&lt;/b&gt;""#));
    assert!(xml.contains(r#"<mxPoint x="743" y="212"/>"#));
    assert_eq!(by_id(&call("canvas.xml.decode", json!({"xml":xml}))["nodes"], "inside")["title"], "Revised");
    assert_eq!(call("canvas.xml.inspect", json!({"xml":xml}))["bindings"].as_array().unwrap().len(), 3);

    let fresh = call("canvas.dsl.compile", json!({"source":source}));
    let xml = fresh["xml"].as_str().unwrap();
    assert!(xml.contains(r#"parent="outer/1" source="lane" target="inside""#));
    assert!(xml.contains(r#"y="0.375" width="8" height="8""#));
    assert!(xml.contains(r#"<mxPoint x="-4" y="-4" as="offset"/>"#));
    let restored = call("canvas.xml.decode", json!({"xml":xml}));
    assert_eq!(by_id(&restored["nodes"], "outer_1")["linkedNoteId"], outer["linkedNoteId"]);
    assert_eq!(by_id(&restored["groups"], "lane")["linkedNoteId"], "22222222-2222-4222-8222-222222222222");
    assert_eq!(by_id(&restored["nodes"], "inside")["frame"], by_id(&doc["nodes"], "inside")["frame"]);
    assert_eq!(by_id(&restored["edges"], "cross")["sourceId"], "inside");
}

#[test]
fn both_previews_use_absolute_child_and_connector_coordinates() {
    for operation in ["canvas.xml.preview", "canvas.dsl.svg"] {
        let result = call(operation, json!({"xml":NESTED}));
        let svg = result["svg"].as_str().unwrap();
        assert!(svg.contains(r#"x="245" y="185" width="120" height="60""#), "{operation}: {svg}");
        assert!(svg.contains(r#"d="M 365 215 C "#), "{operation}: {svg}");
        assert!(svg.find(">Outer</text>").unwrap() < svg.find("M 365 215").unwrap());
    }
}

#[test]
fn node_and_group_cycles_are_rejected_on_the_same_page() {
    let doc = json!({"kind":"diagram","nodes":[{"id":"a","parentId":"g"}],"groups":[{"id":"g","parentGroupId":"a"}]});
    let result = call("canvas.dsl.validate", json!({"document":doc}));
    assert_eq!(result["valid"], false);
    assert!(result["diagnostics"][0]["message"].as_str().unwrap().contains("Cyclic"));
}

#[test]
fn nested_node_blocks_auto_size_children_with_local_frames() {
    let source = r#"aexus-canvas v1
kind: diagram
node card "Card" [shape:rect] {
  node child "Inside"
  node second "Second"
  edge child -> second [id:local]
}"#;
    let compiled = call("canvas.dsl.compile", json!({"source":source}));
    let doc = call("canvas.xml.decode", json!({"xml":compiled["xml"]}));
    let card = &by_id(&doc["nodes"], "card")["frame"];
    let second = &by_id(&doc["nodes"], "second")["frame"];
    assert!(second["x"].as_f64().unwrap() + second["width"].as_f64().unwrap() < card["width"].as_f64().unwrap());
    assert!(second["y"].as_f64().unwrap() + second["height"].as_f64().unwrap() < card["height"].as_f64().unwrap());
    assert_eq!(by_id(&doc["edges"], "local")["parentId"], "card");
}

#[test]
fn reparent_existing_node_preserves_markup_bindings_and_waypoints() {
    let mut doc = call("canvas.xml.decode", json!({"xml":NESTED}));
    let node = doc["nodes"].as_array_mut().unwrap().iter_mut().find(|v| v["id"] == "inside").unwrap();
    node["parentId"] = json!("outer_1");
    node["frame"]["x"] = json!(45);
    node["frame"]["y"] = json!(85);
    let result = call("canvas.xml.encode", json!({"document":doc,"existingXml":NESTED}));
    let xml = result["xml"].as_str().unwrap();
    let reopened = call("canvas.xml.decode", json!({"xml":xml}));
    assert_eq!(by_id(&reopened["nodes"], "inside")["parentId"], "outer_1");
    assert_eq!(by_id(&reopened["nodes"], "port")["parentId"], "inside");
    assert_eq!(by_id(&reopened["nodes"], "port")["title"], "");
    assert!(xml.contains(r#"<mxPoint x="743" y="212"/>"#));
    assert!(xml.contains(r#"label="&lt;b&gt;Outer&lt;/b&gt;""#));
    let old = call("canvas.xml.inspect", json!({"xml":NESTED}));
    assert_eq!(call("canvas.xml.inspect", json!({"xml":xml})), old);
}

#[test]
fn subpixel_children_do_not_move_when_the_source_is_reapplied() {
    let xml = NESTED.replace(r#"x="15" y="45""#, r#"x="15.499" y="45.521""#);
    let doc = call("canvas.xml.decode", json!({"xml":xml}));
    let source = call("canvas.dsl.format", json!({"document":doc}))["dsl"].clone();
    assert_eq!(call("canvas.dsl.compile", json!({"source":source,"existingXml":xml}))["xml"], xml);
    let fresh = call("canvas.dsl.compile", json!({"source":source}));
    let restored = call("canvas.xml.decode", json!({"xml":fresh["xml"]}));
    assert_eq!(by_id(&restored["nodes"], "inside")["frame"], by_id(&doc["nodes"], "inside")["frame"]);
}

const STYLED: &str = r##"<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>
<mxCell id="Host" vertex="1" parent="1" value="Host" style="rounded=1;container=1;verticalAlign=top;whiteSpace=wrap;html=1;"/>
<mxCell id="Child" vertex="1" parent="Host" value="Child" style="rounded=1;fillColor=#AAFF00;whiteSpace=wrap;html=1;custom=keep;"/>
<mxCell id="Lane" vertex="1" parent="1" value="Lane" style="swimlane;fillColor=#123456;strokeColor=#222222;startSize=28;"/>
<mxCell id="Link" edge="1" parent="1" source="Child" target="Lane" style="edgeStyle=orthogonalEdgeStyle;dashed=1;endArrow=block;endFill=1;strokeColor=#777777;exitX=1;"/>
</root></mxGraphModel>"##;

fn project(xml: &str) -> String {
    let document = call("canvas.xml.decode", json!({"xml":xml}));
    call("canvas.dsl.format", json!({"document":document}))["dsl"].as_str().unwrap().to_owned()
}

#[test]
fn projected_shape_and_fill_edits_reach_the_saved_nested_cell() {
    let source =
        project(STYLED).replace("fill:#AAFF00", "fill:#EE00EE").replace("\"Child\" [shape:roundedRect", "\"Updated\" [shape:ellipse");
    let applied = call("canvas.dsl.compile", json!({"source":source,"existingXml":STYLED}));
    let xml = applied["xml"].as_str().unwrap();
    let reopened = call("canvas.xml.decode", json!({"xml":xml}));
    let child = by_id(&reopened["nodes"], "Child");
    assert_eq!(child["parentId"], "Host");
    assert_eq!(child["title"], "Updated");
    assert_eq!(child["shape"], "ellipse");
    assert_eq!(child["fillHex"], "#EE00EE");
    assert!(child["styleRaw"].as_str().unwrap().contains("whiteSpace=wrap;html=1;custom=keep;"));
    assert!(!xml.contains("#AAFF00"));
    let source = project(xml);
    assert!(source.contains("\"Updated\" [shape:ellipse, fill:#EE00EE"));
    assert_eq!(call("canvas.dsl.compile", json!({"source":source,"existingXml":xml}))["xml"], xml);
}

#[test]
fn raw_edits_survive_other_shorthand_edits_on_nodes_groups_and_edges() {
    let source = project(STYLED)
        .replace("fillColor=#AAFF00", "fillColor=#0000FF")
        .replace("custom=keep;", "custom=edited;")
        .replace("shape:roundedRect, fill:", "shape:roundedRect, fontColor:#112233, fill:")
        .replace("fill:#123456", "fill:#ABCDEF")
        .replace("stroke:#222222", "stroke:#888888")
        .replace("color:#777777", "color:#ABCDEF")
        .replace("arrow:block", "arrow:open")
        .replace("dashed:true", "dashed:false");
    let applied = call("canvas.dsl.compile", json!({"source":source,"existingXml":STYLED}));
    let doc = call("canvas.xml.decode", json!({"xml":applied["xml"]}));
    let child = by_id(&doc["nodes"], "Child");
    assert_eq!(child["fillHex"], "#0000FF");
    assert!(child["styleRaw"].as_str().unwrap().contains("custom=edited;"));
    assert_eq!(child["fontColorHex"], "#112233");
    let lane = by_id(&doc["groups"], "Lane");
    assert_eq!(lane["fillHex"], "#ABCDEF");
    assert_eq!(lane["strokeHex"], "#888888");
    assert!(lane["styleRaw"].as_str().unwrap().contains("startSize=28;"));
    let edge = by_id(&doc["edges"], "Link");
    assert_eq!(edge["colorHex"], "#ABCDEF");
    assert_eq!(edge["arrow"], "open");
    assert_eq!(edge["isDashed"], false);
    assert!(edge["styleRaw"].as_str().unwrap().contains("exitX=1;"));
    assert!(edge["styleRaw"].as_str().unwrap().contains("endFill=0;"));
}

#[test]
fn edits_to_raw_style_alone_and_both_fill_forms_are_kept() {
    for shorthand in [false, true] {
        let mut source = project(STYLED).replace("fillColor=#AAFF00", "fillColor=#445566");
        if shorthand {
            source = source.replace("fill:#AAFF00", "fill:#445566");
        }
        let saved = call("canvas.dsl.compile", json!({"source":source,"existingXml":STYLED}));
        let xml = saved["xml"].as_str().unwrap();
        assert!(xml.contains("rounded=1;fillColor=#445566;whiteSpace=wrap;html=1;custom=keep;"));
        assert!(project(xml).contains("shape:roundedRect, fill:#445566"));
    }
}

#[test]
fn node_blocks_reserve_the_title_and_append_below_saved_children() {
    let source = r#"aexus-canvas v1
kind: diagram
node outer "Parent" [shape:rect] {
  node first "First Child"
}"#;
    let first = call("canvas.dsl.compile", json!({"source":source}));
    let original = first["xml"].as_str().unwrap();
    let old = call("canvas.xml.decode", json!({"xml":original}));
    let parent = by_id(&old["nodes"], "outer");
    let style = parent["styleRaw"].as_str().unwrap();
    assert!(style.contains("container=1;") && style.contains("verticalAlign=top;"), "{style}");
    let source = project(original).replace("\n}", "\n  node second \"Second Child\"\n}");
    let result = call("canvas.dsl.compile", json!({"source":source,"existingXml":original}));
    let xml = result["xml"].as_str().unwrap();
    let restored = call("canvas.xml.decode", json!({"xml":xml}));
    let first = &by_id(&restored["nodes"], "first")["frame"];
    let second = &by_id(&restored["nodes"], "second")["frame"];
    let outer = &by_id(&restored["nodes"], "outer")["frame"];
    assert_eq!(first, &by_id(&old["nodes"], "first")["frame"]);
    assert_eq!(outer["x"], parent["frame"]["x"]);
    assert_eq!(outer["y"], parent["frame"]["y"]);
    assert_eq!(second["y"], 132.0);
    assert_eq!(outer["height"], 220.0);
    assert_eq!(outer["width"], 204.0);
    assert_eq!(call("canvas.dsl.compile", json!({"source":project(xml),"existingXml":xml}))["xml"], xml);
}

#[test]
fn adding_to_an_imported_card_keeps_manual_geometry_and_expands_its_ancestors() {
    let original = r#"<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>
<mxCell id="G" vertex="1" parent="1" style="swimlane;"><mxGeometry x="51" y="52" width="250" height="210"/></mxCell>
<mxCell id="P" vertex="1" parent="G" value="Parent" style="rounded=1;custom=keep;"><mxGeometry x="24" y="44" width="200" height="142"/></mxCell>
<mxCell id="A" vertex="1" parent="P" value="First"><mxGeometry x="10" y="58" width="145" height="60"/></mxCell>
</root></mxGraphModel>"#;
    let source = project(original);
    assert_eq!(call("canvas.dsl.compile", json!({"source":source,"existingXml":original}))["xml"], original);
    let source = source.replace("\n  }", "\n    node B \"Second\" [shape:diamond]\n    node C \"Third\"\n  }");
    let applied = call("canvas.dsl.compile", json!({"source":source,"existingXml":original}));
    let doc = call("canvas.xml.decode", json!({"xml":applied["xml"]}));
    let parent = by_id(&doc["nodes"], "P");
    assert_eq!(by_id(&doc["nodes"], "A")["frame"]["y"], 58.0);
    assert_eq!(by_id(&doc["nodes"], "B")["frame"]["y"], 142.0);
    assert_eq!(by_id(&doc["nodes"], "C")["frame"]["y"], 246.0);
    assert_eq!(parent["frame"]["height"], 334.0);
    assert_eq!(doc["groups"][0]["frame"]["height"], 402.0);
    let style = parent["styleRaw"].as_str().unwrap();
    assert!(style.contains("container=1;") && style.contains("verticalAlign=top;") && style.contains("custom=keep;"));
}

#[test]
fn a_new_grandchild_moves_only_the_overlapping_uncle_on_reapply() {
    let initial = r#"aexus-canvas v1
kind: diagram
node outer "Parent" [shape:rect] {
  node first "First Child"
}"#;
    let first = call("canvas.dsl.compile", json!({"source":initial}))["xml"].clone();
    let source = project(first.as_str().unwrap()).replace("\n}", "\n  node second \"Second Child\"\n}");
    let second = call("canvas.dsl.compile", json!({"source":source,"existingXml":first}))["xml"].clone();
    let source = project(second.as_str().unwrap()).replace("\n  node second", " {\n    node deep \"Grandchild\"\n  }\n  node second");
    let third = call("canvas.dsl.compile", json!({"source":source,"existingXml":second}))["xml"].clone();
    let doc = call("canvas.xml.decode", json!({"xml":third}));
    let nodes = &doc["nodes"];
    assert_eq!(by_id(nodes, "first")["frame"]["y"], 44.0);
    assert_eq!(by_id(nodes, "first")["frame"]["height"], 132.0);
    assert_eq!(by_id(nodes, "second")["frame"]["y"], 200.0);
    assert_eq!(by_id(nodes, "outer")["frame"]["height"], 288.0);
    assert_eq!(by_id(nodes, "deep")["parentId"], "first");
    for (id, container) in [("outer", true), ("first", true), ("second", false), ("deep", false)] {
        assert_eq!(by_id(nodes, id)["styleRaw"].as_str().unwrap().contains("container=1;"), container);
    }
    let source = project(third.as_str().unwrap());
    assert_eq!(call("canvas.dsl.compile", json!({"source":source,"existingXml":third}))["xml"], third);
}

#[test]
fn expansion_propagates_through_siblings_without_repacking_manual_layouts() {
    let source = r#"aexus-canvas v1
kind: diagram
node outer "Parent" [x:50,y:60,w:700,h:260] {
  node first "First" [x:24,y:44,w:147,h:64] {
    node deep "Grandchild"
  }
  node right "Right" [x:195,y:44,w:100,h:64]
  node further "Further" [x:312,y:44,w:100,h:64]
  node far "Far" [x:550,y:44,w:100,h:64]
  group below "Below" [x:24,y:132,w:147,h:76] {
    node inner "Inner" [x:9,y:28,w:100,h:28]
  }
  node last "Last" [x:24,y:232,w:100,h:54]
  node manual "Manual" [x:530,y:186,w:80,h:40]
  node overlap "Intentional" [x:550,y:196,w:80,h:40]
  node port "" [x:1,y:0.5,w:8,h:8,relative:true,offsetX:-4,offsetY:-4]
}
node lower "Outside" [x:50,y:344,w:100,h:64]
edge deep -> inner [id:cross]"#;
    let result = call("canvas.dsl.compile", json!({"source":source}));
    let doc = call("canvas.xml.decode", json!({"xml":result["xml"]}));
    let nodes = &doc["nodes"];
    for (id, x, y) in [
        ("first", 24., 44.),
        ("right", 236., 44.),
        ("further", 360., 44.),
        ("far", 550., 44.),
        ("inner", 9., 28.),
        ("last", 24., 300.),
        ("manual", 530., 186.),
        ("overlap", 550., 196.),
        ("port", 1., 0.5),
        ("lower", 50., 462.),
    ] {
        let frame = &by_id(nodes, id)["frame"];
        assert_eq!((frame["x"].as_f64().unwrap(), frame["y"].as_f64().unwrap()), (x, y), "{id}");
    }
    assert_eq!(by_id(nodes, "port")["frame"]["offsetX"], -4.0);
    assert_eq!(by_id(&doc["groups"], "below")["frame"]["y"], 200.0);
    assert_eq!(by_id(nodes, "outer")["frame"]["height"], 378.0);
    assert_eq!(doc["edges"][0]["sourceId"], "deep");
    assert_eq!(doc["edges"][0]["targetId"], "inner");
}

#[test]
fn wrapped_card_titles_reserve_room_only_for_children_without_coordinates() {
    let label = "Research meeting and review of December 2026 dependencies";
    for (title, header) in [(label, "[x:10,y:70,w:168,h:90]"), (label, ""), ("Short name", ""), ("", "")] {
        let source = format!("aexus-canvas v1\nkind: diagram\nnode p \"{title}\" {header} {{\n  node c \"Child\"\n}}");
        let xml = call("canvas.dsl.compile", json!({"source":source}))["xml"].clone();
        let doc = call("canvas.xml.decode", json!({"xml":xml}));
        let child = &by_id(&doc["nodes"], "c")["frame"];
        let parent = &by_id(&doc["nodes"], "p")["frame"];
        let y = child["y"].as_f64().unwrap();
        if title == label {
            assert!(y >= 64., "{header}: {y}");
        } else {
            assert_eq!(y, 44.);
        }
        assert!(y + child["height"].as_f64().unwrap() <= parent["height"].as_f64().unwrap());
    }
    let source = format!(
        "aexus-canvas v1\nkind: diagram\nnode p \"{label}\" [x:10,y:70,w:168,h:90] {{\n  node c \"Child\" [x:9,y:12,w:100,h:60]\n}}"
    );
    let xml = call("canvas.dsl.compile", json!({"source":source}))["xml"].clone();
    let doc = call("canvas.xml.decode", json!({"xml":xml}));
    assert_eq!(by_id(&doc["nodes"], "c")["frame"]["y"], 12.0);
}

#[test]
fn a_displaced_card_does_not_push_a_clear_neighbor_in_the_other_column() {
    let source = r#"aexus-canvas v1
kind: diagram
node parent "Parent" [x:0,y:0,w:520,h:350] {
  node first "First" [x:24,y:44,w:147,h:64] {
    node one "One"
    node two "Two"
    node three "Three"
  }
  node wide "Wide" [x:24,y:132,w:400,h:48]
  node right "Right" [x:300,y:220,w:100,h:30]
}"#;
    let xml = call("canvas.dsl.compile", json!({"source":source}))["xml"].clone();
    let doc = call("canvas.xml.decode", json!({"xml":xml}));
    assert_eq!(by_id(&doc["nodes"], "wide")["frame"]["y"], 376.0);
    assert_eq!(by_id(&doc["nodes"], "right")["frame"]["y"], 220.0);
}

#[test]
fn inserting_a_whole_branch_uses_one_local_slot_after_the_saved_child() {
    let initial = r#"aexus-canvas v1
kind: diagram
node main "Main" [x:300, y:175, w:210, h:156] {
  node a "Existing"
}"#;
    let original = call("canvas.dsl.compile", json!({"source":initial}))["xml"].clone();
    for (kind, field) in [("node", "nodes"), ("group", "groups")] {
        let source = project(original.as_str().unwrap())
            .replace("\n}", &format!("\n  {kind} b \"Branch\" {{\n    node n \"New leaf\"\n  }}\n}}\nedge a -> n [id:cross]"));
        let result = call("canvas.dsl.compile", json!({"source":source,"existingXml":original}));
        let xml = result["xml"].as_str().unwrap();
        let doc = call("canvas.xml.decode", json!({"xml":xml}));
        let nodes = &doc["nodes"];
        assert_eq!(by_id(nodes, "main")["frame"], json!({"x":300.0,"y":175.0,"width":248.0,"height":288.0}));
        assert_eq!(by_id(nodes, "a")["frame"], json!({"x":24.0,"y":44.0,"width":140.0,"height":64.0}));
        assert_eq!(by_id(&doc[field], "b")["frame"], json!({"x":24.0,"y":132.0,"width":200.0,"height":132.0}));
        assert_eq!(by_id(nodes, "n")["parentId"], "b");
        assert_eq!(by_id(nodes, "n")["frame"]["y"], 44.0);
        assert_eq!(doc["edges"][0]["targetId"], "n");
        assert_eq!(call("canvas.dsl.compile", json!({"source":project(xml),"existingXml":xml}))["xml"], xml);
    }
}

#[test]
fn nested_groups_and_cards_fit_their_content_in_all_flow_directions() {
    for direction in ["LR", "RL", "TB", "BT"] {
        let source = format!(
            r#"aexus-canvas v1
kind: diagram
direction: {direction}
group root "Root" {{
  node card "Card" [x:40,y:60,w:210,h:156] {{
    group outer "Outer" {{
      group inner "Inner" {{
        node manual "Pinned" [x:33,y:70,w:120,h:60]
        node leaf "Leaf"
        node next "Next"
      }}
      node other "Other"
    }}
    node sibling "Sibling" {{
      node deep "Deep"
    }}
    node last "Last"
  }}
  group neighbor "Neighbor" {{
    node end "End"
  }}
}}
edge leaf -> deep [id:one]
edge deep -> end [id:two]"#
        );
        let xml = call("canvas.dsl.compile", json!({"source":source}))["xml"].clone();
        let doc = call("canvas.xml.decode", json!({"xml":xml}));
        let rows: Vec<_> = doc["nodes"].as_array().unwrap().iter().chain(doc["groups"].as_array().unwrap()).collect();
        let bounds = |row: &Value| {
            let [x, y, w, h] = ["x", "y", "width", "height"].map(|key| row["frame"][key].as_f64().unwrap());
            (x, y, x + w, y + h)
        };
        fn parent(row: &Value) -> Option<&str> {
            row["parentId"].as_str().or_else(|| row["parentGroupId"].as_str())
        }
        for row in &rows {
            let Some(id) = parent(row) else { continue };
            let container = rows.iter().find(|p| p["id"] == id).unwrap();
            let (x, y, right, bottom) = bounds(row);
            let frame = &container["frame"];
            assert!(
                x >= 0. && y >= 0. && right <= frame["width"].as_f64().unwrap() && bottom <= frame["height"].as_f64().unwrap(),
                "{direction}: {row}"
            );
            for other in rows.iter().filter(|r| r["id"] != row["id"] && parent(r) == Some(id)) {
                let (left, top, r, b) = bounds(other);
                assert!(right <= left || bottom <= top || r <= x || b <= y, "{direction}: {row} and {other}");
            }
        }
        assert_eq!(bounds(by_id(&doc["nodes"], "manual")), (33., 70., 153., 130.));
        assert_eq!(by_id(&doc["nodes"], "card")["frame"]["x"], 40.);
        assert_eq!(by_id(&doc["nodes"], "card")["frame"]["y"], 60.);
    }
}

#[test]
fn two_new_branches_and_a_leaf_share_the_parent_without_overlap() {
    let source = r#"aexus-canvas v1
kind: diagram
node main "Main" {
  node a "Existing" {
    node f "First"
  }
  node b "Branch" {
    node n "New leaf"
  }
  node c "Last"
}"#;
    let xml = call("canvas.dsl.compile", json!({"source":source}))["xml"].clone();
    let doc = call("canvas.xml.decode", json!({"xml":xml}));
    let nodes = &doc["nodes"];
    let mut bottom = 0.0;
    for id in ["a", "b", "c"] {
        let frame = &by_id(nodes, id)["frame"];
        let y = frame["y"].as_f64().unwrap();
        assert!(y > bottom);
        bottom = y + frame["height"].as_f64().unwrap();
    }
    assert!(bottom < by_id(nodes, "main")["frame"]["height"].as_f64().unwrap());
    assert_eq!(by_id(nodes, "f")["parentId"], "a");
    assert_eq!(by_id(nodes, "n")["parentId"], "b");
}
