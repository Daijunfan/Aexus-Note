//! Render both externally tagged Note segments and flat editor blocks.
use super::{escape_html, html_run, markdown_run, paragraph_text, view_name, Value};

fn text(s: &str, html: bool) -> String {
    if html {
        escape_html(s)
    } else {
        s.to_owned()
    }
}

fn link(label: &str, href: &str, html: bool) -> String {
    if html {
        format!(
            "<a href=\"{}\">{}</a>",
            escape_html(href),
            escape_html(label)
        )
    } else {
        let label = escape_html(label).replace('[', "\\[").replace(']', "\\]");
        format!(
            "[{label}]({})",
            href.replace('(', "%28").replace(')', "%29")
        )
    }
}

pub(super) fn visual_link(v: &Value, inline: Option<&str>, html: bool) -> String {
    let kind = v["targetKind"].as_str().unwrap_or("note");
    let id = v["targetId"].as_str().unwrap_or("");
    let label = inline
        .filter(|s| !s.is_empty())
        .or_else(|| v["title"].as_str())
        .unwrap_or(kind);
    let valid = |s: &str| {
        !s.is_empty()
            && s.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
    };
    let mut result = if valid(kind) && valid(id) {
        link(label, &format!("aexus://{kind}/{id}"), html)
    } else {
        text(label, html)
    };
    if inline.is_none() {
        if let Some(sub) = v["subtitle"].as_str().filter(|s| !s.is_empty()) {
            result.push_str(&format!(" — {}", text(sub, html)));
        }
    }
    result
}

fn contents(doc: &Value, html: bool) -> String {
    let headings = doc["segments"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|s| s["richText"]["paragraphs"].as_array().into_iter().flatten())
        .filter(|p| matches!(p["style"].as_str(), Some("heading" | "subheading")))
        .map(paragraph_text)
        .collect::<Vec<_>>();
    if html {
        let items = headings
            .iter()
            .map(|s| format!("<li>{}</li>", escape_html(s)))
            .collect::<String>();
        format!("<nav><strong>Table of Contents</strong><ul>{items}</ul></nav>")
    } else {
        format!(
            "**Table of Contents**{}",
            headings
                .iter()
                .map(|s| format!("\n- {s}"))
                .collect::<String>()
        )
    }
}

fn parts(node: &Value) -> (&str, &Value) {
    if let Some(kind) = node["type"].as_str() {
        return (kind, node);
    }
    if let Some(fields) = node.as_object().filter(|fields| fields.len() == 1) {
        for key in [
            "toggle",
            "callout",
            "columns",
            "toc",
            "noteBlocks",
            "database",
            "visualLink",
            "richText",
            "bookmark",
        ] {
            if let Some(value) = fields.get(key) {
                return (key, value);
            }
        }
    }
    ("", node)
}

pub(super) fn extension(segment: &Value, doc: &Value, html: bool) -> Option<String> {
    let (kind, value) = parts(segment);
    match kind {
        "toggle" | "callout" | "columns" | "toc" | "noteBlocks" | "database" | "visualLink" => (),
        "bookmark" if segment["type"].is_string() => (),
        _ => return None,
    }
    Some(render(kind, value, doc, html))
}

fn child(node: &Value, doc: &Value, html: bool) -> String {
    let (kind, value) = parts(node);
    render(kind, value, doc, html)
}

fn render(kind: &str, v: &Value, doc: &Value, html: bool) -> String {
    if matches!(kind, "toc" | "tableOfContents") {
        return contents(doc, html);
    }
    match v {
        Value::String(s) => return text(s, html),
        Value::Array(list) => {
            return list
                .iter()
                .map(|item| child(item, doc, html))
                .collect::<Vec<_>>()
                .join("\n")
        }
        Value::Object(_) => (),
        _ => return String::new(),
    }
    match kind {
        "visualLink" => return visual_link(v, None, html),
        "database" | "inlineDatabase" => {
            let view = view_name(
                v["viewType"]
                    .as_str()
                    .or_else(|| v["preferredViewType"].as_str()),
            );
            let id = v["databaseId"]
                .as_str()
                .or_else(|| v["inlineDatabaseId"].as_str())
                .unwrap_or("");
            let title = v["title"].as_str().unwrap_or("Embedded Database");
            return if html {
                format!(
                    "<div class=\"embedded-database\" data-database-id=\"{}\">[{}: {view}]</div>",
                    escape_html(id),
                    escape_html(title)
                )
            } else {
                format!("_[{title} ({view}): {id}]_")
            };
        }
        "bookmark" => {
            let url = v["url"]
                .as_str()
                .or_else(|| v["bookmarkURL"].as_str())
                .unwrap_or("");
            let name = v["title"]
                .as_str()
                .or_else(|| v["text"].as_str())
                .unwrap_or(url);
            return if url.starts_with("https://") || url.starts_with("http://") {
                link(name, url, html)
            } else {
                text(name, html)
            };
        }
        _ => {}
    }

    let raw = crate::pages::blocks::own_text(v);
    let runs = v["richRuns"].as_array().or_else(|| v["runs"].as_array());
    let mut body = match runs.filter(|r| !r.is_empty()) {
        Some(runs) if kind != "codeBlock" => runs
            .iter()
            .map(if html { html_run } else { markdown_run })
            .collect(),
        _ => text(&raw, html),
    };
    let title = text(
        v["title"]
            .as_str()
            .or_else(|| v["summary"].as_str())
            .unwrap_or(""),
        html,
    );
    let mut children = Vec::new();
    for key in [
        "content",
        "body",
        "paragraphs",
        "blocks",
        "children",
        "segments",
        "columns",
    ] {
        if let Some(item) = v.get(key) {
            let rendered = child(item, doc, html);
            if !rendered.is_empty() {
                children.push(rendered);
            }
        }
    }
    let nested = children.join("\n");
    if kind == "toggle" {
        let (summary, detail) = if title.is_empty() {
            (body, nested)
        } else {
            (title, join(&body, &nested))
        };
        return if html {
            format!("<details open><summary>{summary}</summary>{detail}</details>")
        } else {
            format!("**{summary}**\n{detail}")
        };
    }
    if !title.is_empty() {
        body = join(&format_title(&title, html), &body);
    }
    let line = match kind {
        "callout" | "quote" => {
            let icon = text(
                v["calloutIcon"]
                    .as_str()
                    .or_else(|| v["icon"].as_str())
                    .unwrap_or(""),
                html,
            );
            let content = join(format!("{icon} {body}").trim(), &nested);
            return if html {
                format!("<blockquote>{content}</blockquote>")
            } else {
                format!("> {}", content.replace('\n', "\n> "))
            };
        }
        "codeBlock" => {
            if html {
                format!("<pre><code>{body}</code></pre>")
            } else {
                let language = v["codeLanguage"].as_str().unwrap_or("");
                let fence = if body.contains("```") { "~~~~" } else { "```" };
                format!("{fence}{language}\n{body}\n{fence}")
            }
        }
        "columns" | "columnList" if html => {
            return format!(
                "<section style=\"display:grid;grid-auto-flow:column;gap:1em\">{nested}</section>"
            )
        }
        "heading1" | "heading2" | "heading3" => format_title(&body, html),
        _ if html && !body.is_empty() => format!("<p>{body}</p>"),
        _ => body,
    };
    let result = join(&line, &nested);
    if html && kind.is_empty() && v["blocks"].is_array() {
        format!("<div>{result}</div>")
    } else {
        result
    }
}

fn format_title(title: &str, html: bool) -> String {
    if html {
        format!("<strong>{title}</strong>")
    } else {
        format!("**{title}**")
    }
}

fn join(first: &str, second: &str) -> String {
    [first, second]
        .into_iter()
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
}

#[cfg(test)]
mod tests {
    use crate::document::{analyze, to_html, to_markdown};
    use serde_json::json;

    #[test]
    fn exports_and_indexes_flat_and_tagged_blocks() {
        let doc = json!({"schemaVersion":1, "segments":[
            {"richText":{"paragraphs":[{"style":"heading","runs":[{"text":"Overview"}]},
                {"runs":[{"text":"Map label","visualLink":{"targetKind":"map","targetId":"abc"}}]}]}},
            {"type":"toggle","id":"a","title":"Fold","children":[{"text":"Deep"}]},
            {"callout":{"text":"Attention <x>","body":null}},
            {"columns":{"columns":[{"blocks":[{"text":"Left"}]},{"text":"Right"}]}},
            {"type":"toc","id":"b"},
            {"type":"bookmark","id":"c","title":"Docs","url":"https://example.org"},
            {"type":"noteBlocks","id":"d","blocks":[{"type":"codeBlock","codeLanguage":"rust","text":"let x = 1;"}]},
            {"noteBlocks":{"id":"e","blocks":[{"type":"syncedBlock","children":[
                {"richRuns":[{"text":"Synced"},{"text":"Content"}]},
                {"text":"Mirror","richRuns":[{"text":"Mirror"}]}]}]}},
            {"type":"database","id":"f","viewType":"timeline","databaseId":"db"},
            {"type":"visualLink","id":"g","targetKind":"note","targetId":"def","title":"Linked","subtitle":"Detail"}
        ]});
        let metrics = analyze(&doc).unwrap();
        let plain = metrics["plainText"].as_str().unwrap();
        assert!(metrics["wordCount"].as_u64().unwrap() > 5);
        assert!(metrics["snippet"]
            .as_str()
            .unwrap()
            .contains("SyncedContent"));
        assert_eq!(plain.matches("Mirror").count(), 1);
        let md = to_markdown(&doc).unwrap();
        let html = to_html(&doc, "Test").unwrap();
        for value in [
            "Fold",
            "Deep",
            "Attention",
            "Left",
            "Right",
            "Docs",
            "let x = 1;",
            "SyncedContent",
            "Map label",
            "Linked",
            "Detail",
        ] {
            assert!(
                plain.contains(value) && md.contains(value) && html.contains(value),
                "{value}"
            );
        }
        for value in [
            "Table of Contents",
            "Timeline",
            "aexus://map/abc",
            "aexus://note/def",
        ] {
            assert!(md.contains(value) && html.contains(value), "{value}");
        }
        assert!(
            html.contains("<details") && html.contains("<pre><code>") && html.contains("&lt;x&gt;")
        );
        assert!(md.contains("```rust") && md.contains("> Attention"));
    }
}
