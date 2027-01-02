use super::{codec, persist, presentation, pure};
use crate::args::{validate_uuid, GlobalArgs, Options};
use crate::error::{CliError, Result};
use crate::{input, output::Output, session::Session};
use serde_json::{json, Value};

pub fn run(verb: &str, rest: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    match verb {
        "list" => list(rest, session),
        "get" | "export" => export(verb, rest, globals, session),
        "create" => create(rest, session),
        "update" => update(rest, session),
        "reorder" => reorder(rest, session),
        "duplicate" | "delete" => {
            let flags: &[&str] = if verb == "delete" { &["yes", "y", "force"] } else { &[] };
            let options = Options::parse(rest, &[], &[], flags)?;
            let loaded = codec::load_stored(options.required(0, "canvas ID")?, session)?;
            let prefix = if loaded.kind == "mindmap" { "mindmap" } else { "canvas" };
            let mut data = json!({ "id": loaded.entity["id"] });
            if verb == "delete" { data["expectedUpdatedAt"] = loaded.entity["updatedAt"].clone(); }
            let result = session.request(&format!("{prefix}.{verb}"), data)?;
            if verb == "delete" {
                let id = loaded.entity["id"].as_str().unwrap_or("");
                Ok(Output::raw(json!({ "deletedId": id, "kind": loaded.kind }),
                    format!("Deleted {} {id}.", loaded.kind)))
            } else {
                Ok(presentation::saved(presentation::summary(&result, &loaded.document, loaded.kind), ""))
            }
        }
        "import" => import(rest, session),
        "convert" => convert(rest, session),
        _ => Err(CliError::usage(format!("Unknown canvas action '{verb}'."))),
    }
}

fn list(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["kind"], &[], &[])?;
    let filter = options.value("kind").unwrap_or("all").to_lowercase();
    let mut items = Vec::new();
    for (kind, operation) in [("mindmap", "mindmap.list"), ("diagram", "canvas.list")] {
        let include = filter == "all" || filter == kind || (kind == "diagram" && filter == "drawio");
        if !include { continue; }
        let result = session.request(operation, json!({}))?;
        for item in result.as_array().ok_or_else(|| CliError::runtime("Expected canvas summaries."))? {
            let entity = session.request(if kind == "mindmap" { "mindmap.get" } else { "canvas.get" },
                json!({ "id": item["id"] }))?;
            let mut summary = presentation::summary(&entity, &Value::Null, kind);
            if kind == "diagram" && entity["padKind"].as_str() != Some("code") {
                // Swift's list uses its cached counts if a legacy XML document cannot be decoded.
                if let Ok(document) = session.request("canvas.xml.decode", json!({ "xml": entity["xmlContent"] })) {
                    for (field, collection) in [("nodeCount", "nodes"), ("edgeCount", "edges")] {
                        let parsed = document[collection].as_array().map_or(0, |values| values.len() as u64);
                        summary[field] = json!(summary[field].as_u64().unwrap_or(0).max(parsed));
                    }
                }
            }
            items.push(summary);
        }
    }
    items.sort_by(|a, b| {
        a["sortOrder"].as_i64().unwrap_or(i64::MAX)
            .cmp(&b["sortOrder"].as_i64().unwrap_or(i64::MAX))
            .then_with(|| b["updatedAt"].as_f64().unwrap_or(0.0).total_cmp(&a["updatedAt"].as_f64().unwrap_or(0.0)))
    });
    Ok(presentation::listed(items))
}

fn export(verb: &str, rest: &[String], globals: &GlobalArgs, session: &mut Session) -> Result<Output> {
    let value_options: &[&str] = if verb == "get" { &["format"] } else { &["format", "out"] };
    let options = Options::parse(rest, value_options, &[], &[])?;
    let loaded = codec::load_stored(options.required(0, "canvas ID")?, session)?;
    if verb == "get" && globals.json {
        if loaded.kind == "diagram" && loaded.entity["padKind"].as_str() == Some("code") {
            return Ok(Output::data(loaded.entity));
        }
        return Ok(Output::data(loaded.document));
    }
    let inferred = options.value("out").map(input::file_extension)
        .filter(|extension| matches!(extension.as_str(), "drawio" | "xmind" | "opml"));
    let format = options.value("format").or(inferred.as_deref()).or(globals.format.as_deref()).unwrap_or("dsl").to_lowercase();
    if verb == "export" && format == "xmind" {
        return Err(CliError::usage("Legacy binary mind map export has been retired. Use --format dsl, drawio, json, svg, or md."));
    }
    if loaded.kind == "diagram" && loaded.entity["padKind"].as_str() == Some("code") {
        if format == "json" {
            let text = serde_json::to_string_pretty(&loaded.entity).map_err(|error| CliError::runtime(error.to_string()))?;
            input::write_text(options.value("out"), &text, Some(session.db_path()))?;
            return Ok(Output::raw(loaded.entity, text));
        }
        if matches!(format.as_str(), "code" | "dsl" | "text") {
            let code = loaded.entity["codeSource"].as_str().unwrap_or("").to_owned();
            input::write_text(options.value("out"), &code, Some(session.db_path()))?;
            if verb == "get" {
                return Ok(Output::raw(loaded.entity, code));
            }
            return Ok(Output::raw(json!({ "id": loaded.entity["id"], "format": format, "content": code }), code));
        }
        if format == "svg" {
            let svg = loaded.entity["svgPreview"]
                .as_str()
                .filter(|preview| !preview.trim().is_empty())
                .ok_or_else(|| {
                    CliError::runtime(
                        "Code diagram has no rendered SVG preview stored yet. Open it in Aexus-Note to render SVG, or export with --format code or --format json.",
                    )
                })?
                .to_owned();
            input::write_text(options.value("out"), &svg, Some(session.db_path()))?;
            if verb == "get" {
                return Ok(Output::raw(loaded.entity, svg));
            }
            return Ok(Output::raw(json!({ "id": loaded.entity["id"], "format": format, "content": svg }), svg));
        }
        if matches!(format.as_str(), "md" | "markdown") {
            let title = loaded.entity["title"].as_str().unwrap_or("Untitled Diagram");
            let lang = loaded.entity["diagramType"].as_str().unwrap_or("text");
            let code = loaded.entity["codeSource"].as_str().unwrap_or("");
            let md = format!("# {title}\n\n```{lang}\n{code}\n```\n");
            input::write_text(options.value("out"), &md, Some(session.db_path()))?;
            if verb == "get" {
                return Ok(Output::raw(loaded.entity, md));
            }
            return Ok(Output::raw(json!({ "id": loaded.entity["id"], "format": format, "content": md }), md));
        }
        return Err(CliError::usage(format!(
            "Unsupported export format '{format}' for code diagram. Expected: code, dsl, json, svg, md."
        )));
    }
    let text = if format == "json" && loaded.kind == "mindmap" {
        serde_json::to_string_pretty(&presentation::mindmap(&loaded.entity)).map_err(|error| CliError::runtime(error.to_string()))?
    } else {
        codec::export(&loaded.document, &format, loaded.xml.as_deref(), session)?
    };
    input::write_text(options.value("out"), &text, Some(session.db_path()))?;
    if verb == "get" { Ok(Output::raw(loaded.document, text)) }
    else { Ok(Output::raw(json!({ "id": loaded.entity["id"], "format": format, "content": text }), text)) }
}

fn create(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["kind", "title", "dsl", "template", "folder", "pad-kind", "diagram-type", "code", "code-file", "parent"], &["var"], &["pin", "favorite"])?;
    let folder = options.value("folder").map(|id| validate_uuid(id, "folder")).transpose()?;
    let parent = options.value("parent").map(|id| validate_uuid(id, "parent diagram")).transpose()?;
    let pad_kind = options.value("pad-kind").map(str::to_lowercase);
    if let Some(pk) = pad_kind.as_deref() {
        if !matches!(pk, "drawio" | "code") {
            return Err(CliError::usage("Unknown --pad-kind. Expected: drawio or code."));
        }
    }
    if pad_kind.as_deref() == Some("code") || options.value("diagram-type").is_some() || options.value("code").is_some() || options.value("code-file").is_some() {
        if options.value("kind").is_some_and(|k| !k.eq_ignore_ascii_case("diagram") && !k.eq_ignore_ascii_case("drawio")) {
            return Err(CliError::usage("--pad-kind code / --diagram-type / --code require --kind diagram."));
        }
        let title = options.value("title").or_else(|| options.positionals.first().map(String::as_str)).unwrap_or("Untitled Diagram");
        let diagram_type = options.value("diagram-type").unwrap_or("sequence");
        let code_source = if let Some(path) = options.value("code-file") {
            input::read_text(path)?
        } else if let Some(inline) = options.value("code") {
            inline.to_owned()
        } else {
            String::new()
        };
        let saved = session.request("canvas.create", json!({
            "title": title,
            "folderId": folder,
            "parentDiagramId": parent,
            "padKind": "code",
            "diagramType": diagram_type,
            "codeSource": code_source,
            "isPinned": options.has("pin") || options.has("favorite"),
        }))?;
        return Ok(presentation::saved(presentation::summary(&saved, &Value::Null, "diagram"), ""));
    }
    let default_kind = "diagram";
    let mut document = if let Some(name) = options.value("template") {
        pure::apply_template(name, &options, session)?
    } else if let Some(path) = options.value("dsl") {
        codec::parse(&input::read_text(path)?, session)?
    } else {
        let kind = codec::kind(options.value("kind").unwrap_or(default_kind))?;
        let title = options.value("title").or_else(|| options.positionals.first().map(String::as_str)).unwrap_or("Untitled Canvas");
        let nodes = if kind == "mindmap" { json!([{ "id": "root", "title": title }]) } else { json!([]) };
        json!({ "version": 1, "kind": kind, "title": title, "direction": "LR", "structure": "mindMap",
            "themeId": "classicPaper", "lineStyleRaw": "tapered", "branchColorModeRaw": "rainbow",
            "numberingStyleRaw": "none", "nodes": nodes, "groups": [], "edges": [], "boundaries": [],
            "summaries": [], "pages": [{ "id": "page-1", "name": "Page-1", "index": 0 }] })
    };
    if let Some(kind) = options.value("kind") { document = codec::convert(&document, codec::kind(kind)?, session)?; }
    if parent.is_some() && document["kind"].as_str() != Some("diagram") {
        return Err(CliError::usage("--parent is only supported for Pad diagrams (--kind diagram)."));
    }
    if let Some(title) = options.value("title").filter(|title| !title.is_empty()) { document["title"] = json!(title); }
    let summary = persist::save_new(&document, folder.as_deref(), options.has("pin") || options.has("favorite"), None, parent.as_deref(), session)?;
    Ok(presentation::saved(summary, ""))
}

fn update(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["title", "dsl", "xml", "structure", "diagram-type", "code", "code-file", "parent"], &[], &["pin", "favorite"])?;
    let loaded = codec::load_stored(options.required(0, "canvas ID")?, session)?;
    let structure = options.value("structure").map(|value| {
        if loaded.kind != "mindmap" { return Err(CliError::usage("--structure is available for mind maps.")); }
        codec::structure(value)
    }).transpose()?;
    let mut data = json!({ "id": loaded.entity["id"] });
    let mut document = loaded.document.clone();
    let replaces_dsl = options.value("dsl").is_some();
    if loaded.kind != "diagram" && options.value("xml").is_some() {
        return Err(CliError::usage("--xml is only valid for Pad diagrams."));
    }
    let replaces_xml = loaded.kind == "diagram" && options.value("xml").is_some();
    if let Some(path) = options.value("dsl") {
        document = codec::parse(&input::read_text(path)?, session)?;
        if options.value("title").is_none() && document["title"] == "Untitled Canvas" {
            document["title"] = loaded.entity["title"].clone();
        }
        if let Some(title) = options.value("title") { document["title"] = json!(title); }
        data = persist::encode_update(&loaded, &document, None, session)?;
        if loaded.kind == "diagram" { data["padKind"] = json!("drawio"); }
    } else if loaded.kind == "diagram" {
        if let Some(path) = options.value("xml") {
            let xml = input::read_text(path)?;
            document = codec::parse_xml(&xml, session)?;
            data = persist::diagram_data(&document, &xml, session)?;
            data["id"] = loaded.entity["id"].clone();
            data["title"] = loaded.entity["title"].clone();
            data["padKind"] = json!("drawio");
        }
    }
    if let Some(title) = options.value("title") { data["title"] = json!(title); document["title"] = json!(title); }
    if let Some(structure) = structure { data["structureRaw"] = json!(structure); }
    if loaded.kind != "diagram" && (options.value("diagram-type").is_some() || options.value("code").is_some() || options.value("code-file").is_some() || options.value("parent").is_some()) {
        return Err(CliError::usage("--diagram-type, --code, --code-file, and --parent are only valid for Pad diagrams."));
    }
    if let Some(dt) = options.value("diagram-type") { data["diagramType"] = json!(dt); data["padKind"] = json!("code"); }
    if let Some(path) = options.value("code-file") { data["codeSource"] = json!(input::read_text(path)?); data["padKind"] = json!("code"); }
    else if let Some(inline) = options.value("code") { data["codeSource"] = json!(inline); data["padKind"] = json!("code"); }
    if let Some(parent_raw) = options.value("parent") {
        if parent_raw.eq_ignore_ascii_case("root") || parent_raw.eq_ignore_ascii_case("none") {
            data["parentDiagramId"] = Value::Null;
        } else {
            data["parentDiagramId"] = json!(validate_uuid(parent_raw, "parent diagram")?);
        }
    }
    if options.has("pin") || options.has("favorite") {
        let flag = if loaded.kind == "mindmap" { "isFavorite" } else { "isPinned" };
        if replaces_dsl || replaces_xml {
            data[flag] = json!(true);
        } else {
            data[flag] = json!(!loaded.entity[flag].as_bool().unwrap_or(false));
        }
    }
    if loaded.kind == "diagram" && (replaces_xml || !replaces_dsl) {
        // Explicit XML forces indexing even if its bytes match the stored page.
        // A DSL-only update already set this from the actual merged XML.
        data["indexBindings"] = json!(replaces_xml);
    }
    data["expectedUpdatedAt"] = loaded.entity["updatedAt"].clone();
    let saved = session.request(if loaded.kind == "mindmap" { "mindmap.update" } else { "canvas.update" }, data)?;
    Ok(presentation::saved(presentation::summary(&saved, &document, loaded.kind), ""))
}

fn import(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["kind", "title", "folder", "id"], &[], &[])?;
    let path = options.required(0, "canvas path or '-'")?;
    let id = options.value("id").map(|id| validate_uuid(id, "canvas")).transpose()?;
    let folder = options.value("folder").map(|id| validate_uuid(id, "folder")).transpose()?;
    let extension = input::file_extension(path);
    if matches!(extension.as_str(), "xmind" | "opml") {
        return Err(CliError::usage(format!("Legacy .{extension} import has been retired. Import .drawio, .dsl, or JSON instead.")));
    }
    let text = input::read_text(path)?;
    let original_xml = (codec::is_xml(&text) || matches!(extension.as_str(), "xml" | "drawio")).then_some(text.as_str());
    let mut document = if original_xml.is_some() { codec::parse_xml(&text, session)? }
        else { codec::from_text(&text, session)? };
    if let Some(kind) = options.value("kind") { document = codec::convert(&document, codec::kind(kind)?, session)?; }
    if let Some(title) = options.value("title").filter(|title| !title.is_empty()) { document["title"] = json!(title); }
    let summary = if let Some(id) = id {
        let loaded = codec::load_stored(&id, session)?;
        let mut data = persist::encode_update(&loaded, &document, original_xml, session)?;
        if loaded.kind == "diagram" { data["padKind"] = json!("drawio"); }
        if let Some(folder) = folder { data["folderId"] = json!(folder); }
        let saved = session.request(if loaded.kind == "mindmap" { "mindmap.update" } else { "canvas.update" }, data)?;
        presentation::summary(&saved, &document, loaded.kind)
    } else {
        persist::save_new(&document, folder.as_deref(), false, original_xml, None, session)?
    };
    Ok(presentation::saved(summary, "Imported "))
}

fn convert(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &["to", "title", "out"], &[], &["save"])?;
    let input = options.required(0, "canvas ID or path")?;
    let target = codec::kind(options.required_value("to")?)?;
    // Keep only the source metadata needed for --save. The conversion, folder
    // and cross-link should all refer to the same snapshot.
    let (source, origin) = if validate_uuid(input, "canvas").is_ok() {
        let mut loaded = codec::load_stored(input, session)?;
        let id = loaded.entity["id"].take();
        let folder = loaded.entity["folderId"].take();
        (loaded.document, Some((loaded.kind, id, folder)))
    } else {
        (codec::from_text(&input::read_text(input)?, session)?, None)
    };
    let mut document = codec::convert(&source, target, session)?;
    if let Some(title) = options.value("title").filter(|title| !title.is_empty()) { document["title"] = json!(title); }
    let text = codec::format(&document, session)?;
    input::write_text(options.value("out"), &text, Some(session.db_path()))?;
    if !options.has("save") { return Ok(Output::raw(document, text)); }
    let folder = origin.as_ref().and_then(|(_, _, folder)| folder.as_str());
    let saved = persist::save_new(&document, folder, false, None, None, session)?;
    if let Some((kind, id, _)) = origin.filter(|(kind, _, _)| *kind != target) {
        let from_mindmap = kind == "mindmap";
        session.request("cross-link.create", json!({
            "sourceKind": "mindMap", "sourceId": if from_mindmap { &id } else { &saved["id"] },
            "targetKind": "drawioDiagram", "targetId": if from_mindmap { &saved["id"] } else { &id },
            "relationType": if from_mindmap { "compiledTo" } else { "derivedFrom" }
        }))?;
    }
    Ok(presentation::saved(saved, "Saved converted "))
}

fn reorder(rest: &[String], session: &mut Session) -> Result<Output> {
    let options = Options::parse(rest, &[], &[], &[])?;
    if options.positionals.is_empty() {
        return Err(CliError::usage("Provide at least one diagram UUID to reorder."));
    }
    let mut ids = Vec::with_capacity(options.positionals.len());
    for raw in &options.positionals {
        ids.push(validate_uuid(raw, "diagram")?);
    }
    let res = session.request("canvas.reorder", json!({ "orderedIds": ids }))?;
    Ok(Output::data(res))
}
