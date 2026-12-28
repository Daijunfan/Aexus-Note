//! Permanent pstack regression suite for canonical GFM + ChatGPT-Math tables.
use aexus_note_core::{AexusStore, Result};
use serde_json::{json, Value};

fn strip_ids(value: &Value) -> Value {
    match value {
        Value::Array(items) => Value::Array(items.iter().map(strip_ids).collect()),
        Value::Object(map) => {
            let mut out = serde_json::Map::new();
            for (k, v) in map {
                if k == "id" {
                    continue;
                }
                out.insert(k.clone(), strip_ids(v));
            }
            Value::Object(out)
        }
        other => other.clone(),
    }
}

#[test]
fn gfm_table_corpus_imports_renders_indexes_and_round_trips_idempotently() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let markdown = concat!(
        "# 个人安全研究计划\n\n",
        "| 阶段 | 核心方向 | 关键目标与细节 | 公式与链接 |\n",
        "|--|--|--|--|\n",
        "| **后渗透** | CVE_2026_001 & foo_bar_baz | ① **权限提升**<br>② 持久化<br/>③ 横向移动<br />④ `code|<br>` | $x_1 = e_1$ 与 \\(y_1 = 2x_1\\) |\n",
        "| **漏洞挖掘** | 2 * 3 * 4 & a \\| b | ==关键== ***粗斜体*** ~~过期~~ <script>alert(1)</script> | [**安全指南**](https://example.com) \\[z_1 + z_2\\] |\n"
    );

    let note = store.execute("note.create", json!({"markdown": markdown}))?;
    assert_eq!(note["hasTables"], true);
    assert_eq!(note["hasMath"], true);
    assert_eq!(note["hasLinks"], true);

    // Clean FTS / plainText: zero raw ** or <br> tags outside inline code.
    let plain = note["plainText"].as_str().unwrap();
    assert!(plain.contains("后渗透"), "{plain}");
    assert!(plain.contains("权限提升"), "{plain}");
    assert!(plain.contains("CVE_2026_001"), "{plain}");
    assert!(!plain.contains("**后渗透**"), "raw bold leaked into plainText: {plain}");
    assert!(!plain.contains("① **权限提升**<br>"), "raw <br> leaked into plainText: {plain}");

    // Verify FTS search hits clean Chinese + identifier tokens.
    for query in ["后渗透", "权限提升", "CVE_2026_001", "安全指南"] {
        let search = store.execute("search", json!({"scope": "notes", "query": query}))?;
        assert!(
            search["results"].as_array().unwrap().iter().any(|r| r["id"] == note["id"]),
            "expected search hit for {query}"
        );
    }

    // Locate the table segment and inspect clean rows mirror + richRows runs.
    let table = note["document"]["segments"]
        .as_array()
        .unwrap()
        .iter()
        .find_map(|s| s.get("table"))
        .expect("table segment");
    let rows = table["data"]["rows"].as_array().unwrap();
    let rich_rows = table["data"]["richRows"].as_array().unwrap();
    assert_eq!(rows.len(), 3);
    assert_eq!(rich_rows.len(), 3);

    // Row 1: **后渗透**, CVE_2026_001 & foo_bar_baz, multiline ①..④ with code|<br>, math
    assert_eq!(rows[1][0], "后渗透");
    assert_eq!(rich_rows[1][0][0]["text"], "后渗透");
    assert_eq!(rich_rows[1][0][0]["isBold"], true);

    assert_eq!(rows[1][1], "CVE_2026_001 & foo_bar_baz");
    assert!(
        rich_rows[1][1]
            .as_array()
            .unwrap()
            .iter()
            .all(|r| r["isItalic"] != true && r["isBold"] != true),
        "snake_case/CVE identifier must not become italic/bold: {}",
        rich_rows[1][1]
    );

    assert_eq!(
        rows[1][2],
        "① 权限提升\n② 持久化\n③ 横向移动\n④ code|<br>"
    );
    let cell_1_2 = rich_rows[1][2].as_array().unwrap();
    assert!(cell_1_2.iter().any(|r| r["text"] == "权限提升" && r["isBold"] == true));
    assert_eq!(cell_1_2.iter().filter(|r| r["text"] == "\n").count(), 3);
    assert!(cell_1_2.iter().any(|r| r["text"] == "code|<br>" && r["isInlineCode"] == true));

    let cell_1_3 = rich_rows[1][3].as_array().unwrap();
    assert!(cell_1_3.iter().any(|r| r["latexExpression"] == "x_1 = e_1"));
    assert!(cell_1_3.iter().any(|r| r["latexExpression"] == "y_1 = 2x_1"));

    // Row 2: arithmetic 2 * 3 * 4, escaped pipe a | b, highlight, bold+italic, strike, XSS literal, styled link, \[...\]
    assert_eq!(rows[2][0], "漏洞挖掘");
    assert_eq!(rows[2][1], "2 * 3 * 4 & a | b");
    assert!(rich_rows[2][1].as_array().unwrap().iter().all(|r| r["isItalic"] != true));
    let cell_2_2 = rich_rows[2][2].as_array().unwrap();
    assert!(cell_2_2.iter().any(|r| r["text"] == "关键" && r["highlight"] == "orange"));
    assert!(cell_2_2.iter().any(|r| r["text"] == "粗斜体" && r["isBold"] == true && r["isItalic"] == true));
    assert!(cell_2_2.iter().any(|r| r["text"] == "过期" && r["isStrikethrough"] == true));
    assert!(rows[2][2].as_str().unwrap().contains("<script>alert(1)</script>"));
    let cell_2_3 = rich_rows[2][3].as_array().unwrap();
    assert!(cell_2_3.iter().any(|r| {
        r["text"] == "安全指南"
            && r["isBold"] == true
            && r["link"]["url"]["_0"] == "https://example.com"
    }));
    assert!(cell_2_3.iter().any(|r| r["latexExpression"] == "z_1 + z_2"));

    // Export Markdown: lossless, pipes escaped, newlines as <br>, marks + styled links preserved.
    let exported_md = store.execute(
        "note.export",
        json!({"id": note["id"], "format": "markdown"}),
    )?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(exported_md.contains("| **后渗透** |"), "{exported_md}");
    assert!(exported_md.contains("① **权限提升**<br>② 持久化<br>③ 横向移动<br>④ `code\\|<br>`"), "{exported_md}");
    assert!(exported_md.contains("a \\| b"), "{exported_md}");
    assert!(exported_md.contains("==关键=="), "{exported_md}");
    assert!(exported_md.contains("[**安全指南**](https://example.com)"), "{exported_md}");
    assert!(exported_md.contains("$x_1 = e_1$"), "{exported_md}");

    // Idempotent round-trip: from_markdown(to_markdown(doc)) matches structurally and exports identically.
    let reimported = store.execute("note.create", json!({"markdown": exported_md}))?;
    let reimported_table = reimported["document"]["segments"]
        .as_array()
        .unwrap()
        .iter()
        .find_map(|s| s.get("table"))
        .expect("reimported table");
    assert_eq!(reimported_table["data"]["rows"], table["data"]["rows"]);
    assert_eq!(
        strip_ids(&reimported_table["data"]["richRows"]),
        strip_ids(&table["data"]["richRows"])
    );
    let reexported_md = store.execute(
        "note.export",
        json!({"id": reimported["id"], "format": "markdown"}),
    )?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert_eq!(reexported_md, exported_md);

    // Export HTML: renders marks, <br>, inline code, links, math, and escapes <script> safely.
    let exported_html = store.execute(
        "note.export",
        json!({"id": note["id"], "format": "html"}),
    )?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(exported_html.contains("<strong>后渗透</strong>"), "{exported_html}");
    assert!(exported_html.contains("① <strong>权限提升</strong><br>② 持久化<br>③ 横向移动<br>④ <code>code|&lt;br&gt;</code>"), "{exported_html}");
    assert!(exported_html.contains("<a href=\"https://example.com\"><strong>安全指南</strong></a>"), "{exported_html}");
    assert!(exported_html.contains("<span class=\"math-inline\">$x_1 = e_1$</span>"), "{exported_html}");
    assert!(exported_html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"), "{exported_html}");
    assert!(!exported_html.contains("<script>alert(1)</script>"), "{exported_html}");
    Ok(())
}

#[test]
fn legacy_table_without_rich_rows_self_heals_on_analyze_and_export() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let legacy_doc = json!({
        "schemaVersion": 1,
        "segments": [
            {
                "richText": {
                    "id": "rt-1",
                    "paragraphs": [{
                        "id": "p-1",
                        "style": "title",
                        "runs": [{"id": "r-1", "text": "旧版表格笔记"}]
                    }]
                }
            },
            {
                "table": {
                    "id": "tbl-1",
                    "data": {
                        "hasHeaderRow": true,
                        "rows": [
                            ["阶段", "内容"],
                            ["**后渗透**", "① 提权<br>② 持久化 | 备注 <script>x</script>"]
                        ]
                    }
                }
            }
        ]
    });

    let note = store.execute("note.create", json!({"document": legacy_doc}))?;
    // Clean plainText & FTS indexing without raw ** or <br>.
    let plain = note["plainText"].as_str().unwrap();
    assert!(plain.contains("后渗透"), "{plain}");
    assert!(plain.contains("① 提权\n② 持久化"), "{plain}");
    assert!(!plain.contains("**后渗透**"), "{plain}");
    assert!(!plain.contains("<br>"), "{plain}");

    // HTML export hydrates legacy cells cleanly while escaping raw HTML tags.
    let html = store.execute("note.export", json!({"id": note["id"], "format": "html"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(html.contains("<strong>后渗透</strong>"), "{html}");
    assert!(html.contains("① 提权<br>② 持久化 | 备注 &lt;script&gt;x&lt;/script&gt;"), "{html}");
    assert!(!html.contains("<script>x</script>"), "{html}");

    // Markdown export escapes pipes and uses <br> cleanly.
    let md = store.execute("note.export", json!({"id": note["id"], "format": "markdown"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(md.contains("① 提权<br>② 持久化 \\| 备注"), "{md}");

    // Invalid richRows shape is rejected by document validation.
    let bad_doc = json!({
        "schemaVersion": 1,
        "segments": [{
            "table": {
                "id": "tbl-bad",
                "data": {
                    "rows": [["a"]],
                    "richRows": [["not-an-array-of-runs"]]
                }
            }
        }]
    });
    assert!(store.execute("note.create", json!({"document": bad_doc})).is_err());
    Ok(())
}

#[test]
fn unsafe_href_schemes_are_blocked_in_markdown_import_and_html_export() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let md = concat!(
        "# Security Links\n\n",
        "[evil](javascript:alert(1)) and [data](data:text/html,<script>1</script>) and [safe](https://example.com)\n\n",
        "| Link | Safe |\n",
        "|--|--|\n",
        "| [click](javascript:alert(2)) | [mail](mailto:sec@example.com) |\n"
    );
    let note = store.execute("note.create", json!({"markdown": md}))?;
    let doc_json = note["document"].to_string();
    assert!(!doc_json.contains("javascript:"), "unsafe scheme leaked into document: {doc_json}");
    assert!(!doc_json.contains("data:text/html"), "data scheme leaked into document: {doc_json}");
    assert!(doc_json.contains("https://example.com"));
    assert!(doc_json.contains("mailto:sec@example.com"));

    // Even if a pre-existing document or bookmark carries javascript:, to_html must refuse href.
    let crafted = json!({
        "schemaVersion": 1,
        "segments": [
            {
                "richText": {
                    "id": "rt",
                    "paragraphs": [{
                        "id": "p",
                        "style": "body",
                        "runs": [{
                            "id": "r",
                            "text": "XSS",
                            "link": {"url": {"_0": "JaVaScRiPt:alert(1)"}}
                        }]
                    }]
                }
            },
            {
                "bookmark": {
                    "id": "bm",
                    "url": "javascript:alert(2)",
                    "title": "Bad Bookmark"
                }
            }
        ]
    });
    let crafted_note = store.execute("note.create", json!({"document": crafted}))?;
    let html = store.execute("note.export", json!({"id": crafted_note["id"], "format": "html"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(!html.to_ascii_lowercase().contains("href=\"javascript:"), "{html}");
    assert!(html.contains("XSS"), "{html}");
    assert!(html.contains("Bad Bookmark"), "{html}");
    Ok(())
}

#[test]
fn multiline_styled_runs_and_shift_enter_paragraphs_export_without_corruption() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let doc = json!({
        "schemaVersion": 1,
        "segments": [
            {
                "richText": {
                    "id": "rt-1",
                    "paragraphs": [
                        {
                            "id": "p-h",
                            "style": "heading",
                            "runs": [{"id": "r-h", "text": "Heading Line 1\nHeading Line 2"}]
                        },
                        {
                            "id": "p-q",
                            "style": "blockQuote",
                            "runs": [{"id": "r-q", "text": "Quote 1\nQuote 2"}]
                        },
                        {
                            "id": "p-l",
                            "style": "bulletList",
                            "runs": [{"id": "r-l", "text": "Bullet 1\nBullet 2"}]
                        },
                        {
                            "id": "p-c",
                            "style": "checklist",
                            "isChecked": true,
                            "runs": [{"id": "r-c", "text": "Task 1\nTask 2"}]
                        }
                    ]
                }
            },
            {
                "table": {
                    "id": "tbl-ml",
                    "data": {
                        "hasHeaderRow": true,
                        "rows": [["Col"], ["a\nb\nc"]],
                        "richRows": [
                            [[{"id": "h1", "text": "Col"}]],
                            [[
                                {"id": "r1", "text": "a\nb", "isBold": true},
                                {"id": "r2", "text": "\n", "link": {"url": {"_0": "https://example.com"}}},
                                {"id": "r3", "text": "c\nd", "link": {"url": {"_0": "https://example.com"}}}
                            ]]
                        ]
                    }
                }
            }
        ]
    });
    let note = store.execute("note.create", json!({"document": doc}))?;
    let md = store.execute("note.export", json!({"id": note["id"], "format": "markdown"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(md.contains("## Heading Line 1<br>Heading Line 2"), "{md}");
    assert!(md.contains("> Quote 1\n> Quote 2"), "{md}");
    assert!(md.contains("- Bullet 1<br>Bullet 2"), "{md}");
    assert!(md.contains("- [x] Task 1<br>Task 2"), "{md}");
    assert!(md.contains("**a**<br>**b**<br>[c](https://example.com)<br>[d](https://example.com)"), "{md}");
    assert!(!md.contains("[<br>]("), "newline run must never wrap into link: {md}");
    assert!(!md.contains("**a<br>b**"), "bold must split per line: {md}");

    // Round-trip re-import stays valid and structured.
    let reimported = store.execute("note.create", json!({"markdown": md}))?;
    let table = reimported["document"]["segments"]
        .as_array()
        .unwrap()
        .iter()
        .find_map(|s| s.get("table"))
        .expect("reimported table");
    assert_eq!(table["data"]["rows"][1][0], "a\nb\nc\nd");
    let runs = table["data"]["richRows"][1][0].as_array().unwrap();
    assert!(runs.iter().any(|r| r["text"] == "a" && r["isBold"] == true));
    assert!(runs.iter().any(|r| r["text"] == "b" && r["isBold"] == true));
    assert!(runs.iter().any(|r| r["text"] == "c" && r["link"]["url"]["_0"] == "https://example.com"));
    assert!(runs.iter().any(|r| r["text"] == "d" && r["link"]["url"]["_0"] == "https://example.com"));
    Ok(())
}

#[test]
fn backtick_code_spans_handle_trailing_backslash_and_dynamic_fences_idempotently() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let md = concat!(
        "# Code Spans\n\n",
        "| Path | Nested Backticks |\n",
        "|--|--|\n",
        "| `C:\\`<br>`D:\\` | ```a `` b``` |\n"
    );
    let note = store.execute("note.create", json!({"markdown": md}))?;
    let table = note["document"]["segments"]
        .as_array()
        .unwrap()
        .iter()
        .find_map(|s| s.get("table"))
        .expect("table");
    assert_eq!(table["data"]["rows"][1][0], "C:\\\nD:\\");
    assert_eq!(table["data"]["rows"][1][1], "a `` b");
    let cell0 = table["data"]["richRows"][1][0].as_array().unwrap();
    assert!(cell0.iter().any(|r| r["text"] == "C:\\" && r["isInlineCode"] == true));
    assert!(cell0.iter().any(|r| r["text"] == "\n"));
    assert!(cell0.iter().any(|r| r["text"] == "D:\\" && r["isInlineCode"] == true));
    let cell1 = table["data"]["richRows"][1][1].as_array().unwrap();
    assert!(cell1.iter().any(|r| r["text"] == "a `` b" && r["isInlineCode"] == true));

    // Export -> re-import -> re-export must be 100% idempotent without space drift.
    let exp1 = store.execute("note.export", json!({"id": note["id"], "format": "markdown"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(exp1.contains("`C:\\`<br>`D:\\`"), "{exp1}");
    assert!(exp1.contains("```a `` b```"), "{exp1}");
    let re = store.execute("note.create", json!({"markdown": exp1}))?;
    let exp2 = store.execute("note.export", json!({"id": re["id"], "format": "markdown"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert_eq!(exp1, exp2);

    // CommonMark symmetric single-space stripping on code containing edge backticks.
    let edge = store.execute("note.create", json!({"markdown": "`` `x` ``"}))?;
    let edge_run = &edge["document"]["segments"][0]["richText"]["paragraphs"][0]["runs"][0];
    assert_eq!(edge_run["text"], "`x`");
    assert_eq!(edge_run["isInlineCode"], true);
    let edge_md = store.execute("note.export", json!({"id": edge["id"], "format": "markdown"}))?["content"]
        .as_str()
        .unwrap()
        .to_owned();
    assert_eq!(edge_md, "`` `x` ``");
    let edge_re = store.execute("note.create", json!({"markdown": edge_md}))?;
    assert_eq!(
        edge_re["document"]["segments"][0]["richText"]["paragraphs"][0]["runs"][0]["text"],
        "`x`"
    );
    Ok(())
}
