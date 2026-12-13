//! Exact five-note bundle from AexusCore/Seed/SampleDataSeeder.swift.
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

use crate::{document, notes, util, Result};

pub(super) const WELCOME_TITLE: &str = "Welcome to Aexus Notes";

pub(super) fn seed(conn: &Connection) -> Result<(String, bool)> {
    let existing = conn.query_row(
        "SELECT id FROM notes WHERE is_deleted=0 AND title=?1 ORDER BY is_pinned DESC,updated_at DESC LIMIT 1",
        [WELCOME_TITLE], |row| row.get::<_, String>(0),
    ).optional()?;
    if let Some(id) = existing { return Ok((id, false)); }
    notes::default_folder(conn)?;
    let work = folder(conn, "Work", "briefcase.fill", "#E5A900")?;
    let personal = folder(conn, "Personal", "person.fill", "#34C759")?;
    let ideas = folder(conn, "Ideas", "lightbulb.fill", "#AF52DE")?;
    smart_folder(conn, json!({"name":"Open Checklists","icon":"checklist","matchMode":"all",
        "rules":[{"checklist":{"_0":"hasUnchecked"}}]}))?;
    smart_folder(conn, json!({"name":"Work & Engineering","icon":"hammer.fill","matchMode":"any",
        "rules":[{"tag":{"_0":"architecture"}},{"tag":{"_0":"work"}},{"tag":{"_0":"roadmap"}}]}))?;
    let welcome = notes::execute(conn, "note.create", &json!({
        "folderId":personal,"document":welcome(),"isPinned":true
    }))?;
    for (folder, document, quick) in [
        (&work, roadmap(), false), (&personal, budget(), false),
        (&work, architecture(), false), (&ideas, quick_idea(), true),
    ] {
        notes::execute(conn, "note.create", &json!({
            "folderId":folder,"document":document,"isQuickNote":quick
        }))?;
    }
    // Native seeding resolves wiki targets again after every note has been created.
    let mut statement = conn.prepare("SELECT id FROM notes WHERE is_deleted=0")?;
    let ids = statement.query_map([], |row| row.get::<_, String>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    for id in ids { notes::refresh_indexes(conn, &id)?; }
    Ok((util::required_str(&welcome, "id")?.to_owned(), true))
}

fn folder(conn: &Connection, name: &str, icon: &str, color: &str) -> Result<String> {
    if let Some(id) = conn.query_row(
        "SELECT id FROM folders WHERE name=?1 ORDER BY sort_order,created_at,id LIMIT 1",
        [name], |row| row.get::<_, String>(0),
    ).optional()? { return Ok(id); }
    let folder = notes::execute(conn, "folder.create", &json!({"name":name,"icon":icon,"colorHex":color}))?;
    Ok(util::required_str(&folder, "id")?.to_owned())
}

fn smart_folder(conn: &Connection, folder: Value) -> Result<()> {
    let exists: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM smart_folders WHERE name=?1)",
        [util::required_str(&folder, "name")?], |row| row.get(0),
    )?;
    if !exists { notes::execute(conn, "smart-folder.create", &folder)?; }
    Ok(())
}

fn run(text: &str) -> Value {
    json!({"id":util::new_id(),"text":text,"isBold":false,"isItalic":false,
        "isUnderline":false,"isStrikethrough":false,"isInlineCode":false,"fontSizeDelta":0})
}
fn marked(text: &str, key: &str, value: Value) -> Value {
    let mut run = run(text); run[key] = value; run
}
fn paragraph(style: &str, runs: Vec<Value>) -> Value {
    let mut p = document::paragraph("", style); p["runs"] = json!(runs); p
}
fn plain(style: &str, text: &str) -> Value { paragraph(style, vec![run(text)]) }
fn title(text: &str) -> Value { paragraph("body", vec![marked(text, "isBold", json!(true))]) }
fn tag(text: &str) -> Value { marked(&format!("#{text}"), "tagName", json!(text)) }
fn checklist(text: &str, checked: bool) -> Value {
    let mut p = plain("checklist", text); p["isChecked"] = json!(checked); p
}
fn rich(paragraphs: Vec<Value>) -> Value {
    json!({"richText":{"id":util::new_id(),"paragraphs":paragraphs}})
}
fn doc(paragraphs: Vec<Value>) -> Value { json!({"schemaVersion":1,"segments":[rich(paragraphs)]}) }

fn welcome() -> Value {
    doc(vec![
        title(WELCOME_TITLE),
        paragraph("body", vec![
            run("Native 120Hz writing, live Math Notes, Node Flow Pad, and Note Topology Map — crafted for local-first clarity. "),
            tag("welcome"), run(" "), tag("guide"),
        ]),
        plain("heading", "Highlights & Expressive Typography"),
        paragraph("body", vec![
            run("Five Sequoia highlight tints: "), marked("Purple", "highlight", json!("purple")),
            run(" · "), marked("Pink", "highlight", json!("pink")),
            run(" · "), marked("Orange", "highlight", json!("orange")),
            run(" · "), marked("Mint", "highlight", json!("mint")),
            run(" · "), marked("Blue", "highlight", json!("blue")),
            run(" — type / anywhere for tables, LaTeX, sketches, and embedded blocks."),
        ]),
        plain("heading", "Five-Minute Interactive Tour"),
        checklist(if cfg!(target_os = "macos") {
            "Press ⌘K to search notes, #tags, and OCR text in under 5ms"
        } else {
            "Press Ctrl+K to search notes, #tags, and OCR text in under 5ms"
        }, true),
        checklist("Open [[Monthly Budget (Math Notes)]] and edit any number before =", false),
        checklist("Explore [[Architecture & Knowledge Graph]] and [[Product Roadmap & Sprint Table]]", false),
        checklist(if cfg!(target_os = "macos") {
            "Switch to Pad · Node Flow (⌘5), Map · Note Topology (⌘4), or Workspace (⌘7)"
        } else {
            "Switch to Pad · Node Flow (Ctrl+5), Map · Note Topology (Ctrl+4), or Workspace (Ctrl+7)"
        }, false),
    ])
}

fn roadmap() -> Value {
    json!({"schemaVersion":1,"segments":[
        rich(vec![
            title("Product Roadmap & Sprint Table"),
            paragraph("body", vec![
                run("Unified execution milestones across Core Storage, Rich Editor, Pad Node Flow, and Map Topology. "),
                tag("roadmap"),run(" "),tag("work"),
            ]),
            plain("subheading","Active Delivery Matrix"),
        ]),
        {"table":{"id":util::new_id(),"data":{"rows":[
            ["Workstream","Engine","Status","Shortcut"],
            ["Rich Notes & Math Canvas","Native Editor + Math AST","Complete",if cfg!(target_os = "macos") {"⌃1 / ⌘N"} else {"Ctrl+Alt+1 / Ctrl+N"}],
            ["Block Pages & 6-View DB","Workspace V2 + Formula","Complete",if cfg!(target_os = "macos") {"⌘7"} else {"Ctrl+7"}],
            ["Pad · Node Flow","Aexus Pad + Shape-Note Sync","Complete",if cfg!(target_os = "macos") {"⌘5"} else {"Ctrl+5"}],
            ["Map · Note Topology","Interactive Knowledge Graph","Complete",if cfg!(target_os = "macos") {"⌘4"} else {"Ctrl+4"}]
        ],"hasHeaderRow":true}}},
        rich(vec![checklist("Review linked specs in [[Architecture & Knowledge Graph]]",false)]),
    ]})
}

fn budget() -> Value {
    doc(vec![
        title("Monthly Budget (Math Notes)"),
        paragraph("body",vec![
            run("Assign variables and end any expression with = to evaluate live inline. "),
            tag("finance"),run(" "),tag("math"),
        ]),
        plain("heading","Monthly Cashflow Model"),
        plain("body","rent = 2400"),plain("body","utilities = 185"),plain("body","living = 650"),
        paragraph("body",vec![marked("total = rent + utilities + living =","mathResult",json!("3235"))]),
        plain("heading","Savings & Annual Reserve"),
        paragraph("body",vec![marked("monthlyReserve = 15% of 3235 =","mathResult",json!("485.25"))]),
        paragraph("body",vec![marked("annualReserve = 485.25 * 12 =","mathResult",json!("5823"))]),
    ])
}

fn architecture() -> Value {
    let mut code = plain("monostyled","let snapshot = LinkAndTagParser.analyze(document: note.document)");
    code["codeLanguage"] = json!("swift");
    doc(vec![
        title("Architecture & Knowledge Graph"),
        paragraph("body",vec![
            run("Bi-directional links connect [[Welcome to Aexus Notes]], [[Product Roadmap & Sprint Table]], and [[Quick Idea Scratchpad]] into a live graph. "),
            tag("architecture"),run(" "),tag("swift"),
        ]),
        plain("blockQuote","Zero external dependencies: SQLite WAL concurrency, FTS5 full-text + OCR search, and 120Hz native SwiftUI & AppKit surfaces."),
        plain("subheading","Live Link & Tag Indexing Pipeline"),code,
    ])
}

fn quick_idea() -> Value {
    doc(vec![
        title("Quick Idea Scratchpad"),
        paragraph("body",vec![
            run(if cfg!(target_os = "macos") {
                "Capture fleeting thoughts instantly via ⌃⌥⌘N before distilling them into [[Welcome to Aexus Notes]] or a Visual Canvas. "
            } else {
                "Capture fleeting thoughts instantly via Ctrl+Alt+Shift+N before distilling them into [[Welcome to Aexus Notes]] or a Visual Canvas. "
            }),
            tag("ideas"),
        ]),
        plain("bulletList",if cfg!(target_os = "macos") {
            "Press ⌘/ anytime to view the full keyboard shortcut cheat sheet"
        } else {
            "Press Ctrl+/ anytime to view the full keyboard shortcut cheat sheet"
        }),
        plain("bulletList","Drop PDFs or images into any note for automatic offline OCR indexing"),
        plain("bulletList","Compile structured outlines directly into Pad Node Flow diagrams"),
    ])
}
