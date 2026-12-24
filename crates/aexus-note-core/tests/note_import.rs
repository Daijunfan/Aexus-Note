use aexus_note_core::{AexusStore, Result};
use serde_json::{json, Value};
use std::{fs, path::Path};

fn paragraphs(note: &Value) -> &[Value] {
    note["document"]["segments"][0]["richText"]["paragraphs"]
        .as_array()
        .unwrap()
}

#[test]
fn markdown_paths_preserve_first_line_and_structure() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let mut store = AexusStore::open(tmp.path().join("test.sqlite"))?;
    for (name, source, text, style) in [
        ("Design.v2.md", "First line", "First line", "body"),
        ("Tasks.markdown", "- First task", "First task", "bulletList"),
        (
            "Report.MD",
            "# DifferentHeading",
            "DifferentHeading",
            "heading",
        ),
        ("Same.md", "Same", "Same", "body"),
    ] {
        let path = tmp.path().join(name);
        let stem = path.file_stem().unwrap().to_str().unwrap();
        fs::write(&path, format!("{source}\nNext line"))?;
        let imported = store.execute("note.import", json!({"path":path}))?;
        let note = store.execute("note.get", json!({"id":imported["id"]}))?;
        assert_eq!(note["title"], stem);
        assert_eq!(note["plainText"], format!("{stem}\n{text}\nNext line"));
        let ps = paragraphs(&note);
        assert_eq!(ps[0]["style"], "title");
        assert_eq!(ps[1]["style"], style);
        assert_eq!(ps[1]["runs"][0]["text"], text);
    }
    Ok(())
}

#[test]
fn matching_markdown_title_is_not_duplicated_or_reformatted() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    for (heading, expected) in [
        ("# ExactFilename", "ExactFilename\nBody"),
        ("\u{feff}# ExactFilename", "ExactFilename\nBody"),
        ("\n# **Exact**Filename", "\nExactFilename\nBody"),
    ] {
        let note = store.execute(
            "note.import",
            json!({
                "filename":"ExactFilename.md","content":format!("{heading}\nBody")
            }),
        )?;
        assert_eq!(note["plainText"], expected);
        assert_eq!(note["title"], "ExactFilename");
        assert_eq!(
            paragraphs(&note)
                .iter()
                .filter(|p| p["style"] == "title")
                .count(),
            1
        );
    }
    let doc = json!({"schemaVersion":1,"segments":[
        {"richText":{"paragraphs":[]}},
        {"richText":{"paragraphs":[{"style":"title","runs":[{"text":"  ÉTUDE ","isBold":true}]}]}}
    ]});
    let note = store.execute(
        "note.import",
        json!({"filename":"étude.rtf","convertedDocument":doc}),
    )?;
    assert_eq!(note["document"], doc);
    Ok(())
}

#[test]
fn title_precedes_frontmatter_tables_math_and_empty_documents() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    for (source, block) in [
        ("---\nauthor: Lin\n---\nFirst paragraph", "divider"),
        (
            "\u{feff}---\r\nauthor: Lin\r\n---\r\nFirst paragraph",
            "divider",
        ),
        ("| A | B |\n| --- | --- |\n| x | y |", "table"),
        ("$$x^2$$", "latex"),
    ] {
        let note = store.execute(
            "note.import",
            json!({"filename":"Paper.md","content":source}),
        )?;
        assert_eq!(note["title"], "Paper");
        let segments = &note["document"]["segments"];
        assert!(segments[1][block].is_object(), "{segments}");
        match block {
            "divider" => {
                assert_eq!(
                    segments[2]["richText"]["paragraphs"][0]["runs"][0]["text"],
                    "author: Lin"
                );
                assert!(segments[3]["divider"].is_object());
                assert!(note["plainText"]
                    .as_str()
                    .unwrap()
                    .ends_with("First paragraph"));
            }
            "table" => assert_eq!(segments[1]["table"]["data"]["rows"][1], json!(["x", "y"])),
            _ => assert_eq!(segments[1]["latex"]["expression"], "x^2"),
        }
    }
    let note = store.execute(
        "note.import",
        json!({"filename":"Blank.rtf",
        "convertedDocument":{"schemaVersion":1,"segments":[]}}),
    )?;
    assert_eq!(note["title"], "Blank");
    assert_eq!(paragraphs(&note).len(), 1);
    Ok(())
}

#[test]
fn inline_names_and_explicit_titles_preserve_text_html_and_rtf() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    for (ext, content) in [
        ("txt", "Hello\nWorld"),
        ("txt", "Hello\rWorld"),
        ("text", "Hello\r\nWorld"),
        ("html", "<h1>Hello</h1><p>World</p>"),
        ("htm", "<p>Hello<br>World</p>"),
        ("rtf", r"{\rtf1\ansi Hello\par World}"),
    ] {
        let note = store.execute(
            "note.import",
            json!({
                "filename":format!("  会议.v2.{ext}  "),"content":content, "title":" "
            }),
        )?;
        assert_eq!(note["title"], "会议.v2");
        assert_eq!(note["plainText"], "会议.v2\nHello\nWorld", "{ext}");
        assert_eq!(paragraphs(&note)[1]["style"], "body");
    }
    let note = store.execute(
        "note.import",
        json!({
            "title":"  Override  ","filename":"Name.txt","path":"Path.txt","content":"Keep me"
        }),
    )?;
    assert_eq!(note["plainText"], "Override\nKeep me");
    let note = store.execute(
        "note.import",
        json!({"content":"Untitled\nBody","format":"txt"}),
    )?;
    assert_eq!(paragraphs(&note)[0]["style"], "title");
    assert_eq!(note["plainText"], "Untitled\nBody");
    Ok(())
}

#[test]
fn json_import_strips_only_the_leading_utf8_bom() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let note = store.execute(
        "note.import",
        json!({"content":"Title\nKeep\u{feff}this","format":"txt"}),
    )?;
    for prefix in ["", "\u{feff}"] {
        let copy = store.execute(
            "note.import",
            json!({"filename":"Backup.json","content":format!("{prefix}{}", note["document"])}),
        )?;
        assert_eq!(copy["document"], note["document"]);
    }
    Ok(())
}

#[test]
fn recursive_folder_and_cli_package_import_use_each_files_own_stem() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let mut store = AexusStore::open(tmp.path().join("test.sqlite"))?;
    let root = tmp.path().join("Notes");
    let package = root.join("nested/Bundle.rtfd");
    fs::create_dir_all(root.join("nested/deep"))?;
    fs::create_dir(&package)?;
    fs::write(package.join("TXT.rtf"), r"{\rtf1\ansi Body}")?;
    for file in ["Top.md", "nested/下层.md", "nested/deep/Notes.v3.markdown"] {
        fs::write(root.join(file), "# Body")?;
    }
    fs::write(root.join("nested/Native.rtf"), "native conversion required")?;
    let run = json!({"text":"Body","isItalic":true});
    let result = store.execute(
        "note.importFolder",
        json!({"path":root,"convertedDocuments":{
            "nested/Native.rtf":{"document":{"schemaVersion":1,"segments":[{"richText":{
                "paragraphs":[{"style":"title","runs":[run]}]}}]}}
        }}),
    )?;
    assert_eq!(result["foldersCreated"], 3);
    assert_eq!(result["notesImported"], 5);
    for item in result["notes"].as_array().unwrap() {
        let name = Path::new(item["sourcePath"].as_str().unwrap())
            .file_stem()
            .unwrap()
            .to_str()
            .unwrap();
        let note = store.execute("note.get", json!({"id":item["id"]}))?;
        assert_eq!(item["title"], name);
        assert_eq!(note["plainText"], format!("{name}\nBody"));
        if name == "Native" {
            assert_eq!(paragraphs(&note)[1]["runs"][0], run);
            assert_eq!(paragraphs(&note)[1]["style"], "body");
        }
    }
    let single = store.execute("note.importFolder", json!({"path":package}))?;
    assert_eq!(single["foldersCreated"], 0);
    assert_eq!(single["notes"][0]["title"], "Bundle");
    Ok(())
}
