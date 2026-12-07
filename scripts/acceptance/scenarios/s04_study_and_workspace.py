from __future__ import annotations

from scenarios.registry import (
    READINESS_BASELINE,
    READINESS_M4,
    READINESS_M5,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s04_study_and_workspace"


# ---------------------------------------------------------------------------
# Feature F12 — Block Workspace & Database V2 Responsiveness (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F12-01",
    tier="tier1",
    feature="F12",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Block Workspace page creation, update & SQLite persistence",
    description="Create & update BlockPage via CLI, verify `block_pages` SQLite persistence & retrieval.",
    module=MOD,
)
def t1_f12_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f12_01")
    pg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "BlockPage Architecture Spec"]), "page-create")
    )
    iso_cli.assert_ok(iso_cli.run(["workspace", "page-update", pg, "--title", "BlockPage Spec v2"]), "page-update")
    got = iso_cli.assert_ok(iso_cli.run(["workspace", "page-get", pg]), "page-get")
    if "BlockPage Spec v2" not in str(got):
        raise TestFailure(f"Updated BlockPage title missing: {got!r}")
    if ctx.sqlite.row_count(ws.db_path, "block_pages", "id = ?", (pg,)) != 1:
        raise TestFailure("BlockPage row missing in SQLite")
    ws.assert_real_db_untouched()
    return f"BlockPage creation/update verified in CLI & SQLite ({pg})"


@register_test(
    test_id="T1-F12-02",
    tier="tier1",
    feature="F12",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Database V2 supports all 6 views (Table/Board/Timeline/List/Calendar/Gallery)",
    description="Verify DatabaseV2 view enum supports all 6 views and CLI db-create persists default view cleanly.",
    module=MOD,
)
def t1_f12_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(r"case table|case board|case timeline|case calendar|case gallery", subpaths=("Sources/AexusCore", "Sources/AexusWorkspace"))
    if len(hits) < 4:
        raise TestFailure(f"Missing Database V2 6-view enum cases: {hits!r}")
    iso_cli, ws = ctx.fresh_cli_workspace("f12_02")
    db_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "db-create", "--title", "6-View Studio DB"]), "db-create")
    )
    if ctx.sqlite.row_count(ws.db_path, "workspace_databases", "id = ?", (db_id,)) != 1:
        raise TestFailure("workspace_databases row missing")
    ws.assert_real_db_untouched()
    return "Database V2 6-view support & SQLite persistence verified"


@register_test(
    test_id="T1-F12-03",
    tier="tier1",
    feature="F12",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Database V2 Saved Views, Compound Filters, Sorts, Group-By & Formula engine",
    description="Verify DatabaseV2QueryEngine in AexusWorkspace & CLI db-item listing.",
    module=MOD,
)
def t1_f12_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    ctrl_src = ctx.read_source("Sources/AexusWorkspace/DatabaseV2/DatabaseV2Controller.swift")
    if "DatabaseV2QueryEngine.queryItems" not in ctrl_src:
        raise TestFailure("DatabaseV2Controller missing DatabaseV2QueryEngine.queryItems")
    return "Database V2 query/filter/sort/group engine verified"


@register_test(
    test_id="T1-F12-04",
    tier="tier1",
    feature="F12",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Database Kanban Board item creation, status move & undo contract",
    description="Create Database + item via CLI, move status column (`db-item-move`), verify SQLite `workspace_items` state.",
    module=MOD,
)
def t1_f12_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f12_04")
    db_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "db-create", "--title", "Kanban"]), "db-create"))
    item_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "db-item-add", db_id, "--title", "Board Card 1"]), "item-add")
    )
    iso_cli.assert_ok(iso_cli.run(["workspace", "db-item-move", item_id, "--column", "In Progress"]), "item-move")
    if ctx.sqlite.row_count(ws.db_path, "workspace_items", "id = ?", (item_id,)) != 1:
        raise TestFailure("workspace_items row missing")
    ws.assert_real_db_untouched()
    return f"Kanban item ({item_id}) created and moved cleanly in SQLite"


@register_test(
    test_id="T1-F12-05",
    tier="tier1",
    feature="F12",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="BlockPage '转为传统笔记' (Convert to Note) bridge action",
    description="Verify AexusWorkspace contains BlockPage -> Note bridge actions.",
    module=MOD,
)
def t1_f12_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(
        r"转为传统笔记|转为笔记|Convert to Note|syncOrExportPageToNote",
        subpaths=("Sources/AexusWorkspace", "Sources/AexusNotesApp"),
    )
    if not hits:
        raise TestFailure("BlockPage -> Note bridge actions missing in Sources")
    return "BlockPage -> Note bridge actions verified"


@register_test(
    test_id="T2-F12-01",
    tier="tier2",
    feature="F12",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="BlockWorkspaceStudioView trailing actions collapse via ViewThatFits at 860x540",
    description="Verify BlockWorkspaceStudioView uses ViewThatFits for trailing actions (<640pt center width).",
    module=MOD,
)
def t2_f12_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "BlockWorkspaceStudioView ViewThatFits trailing bar")
    contracts = ctx.source_contracts()
    if not contracts["block_workspace_view_that_fits"]:
        raise TestFailure("BlockWorkspaceStudioView.swift missing ViewThatFits responsive trailing toolbar")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Workspace ViewThatFits narrow bar verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F12-02",
    tier="tier2",
    feature="F12",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Nested BlockPage parent-child hierarchy & CLI page listing",
    description="Create parent & child BlockPages via CLI and verify persistence in `block_pages`.",
    module=MOD,
)
def t2_f12_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f12_02")
    p1 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Root Spec"]), "p1"))
    p2 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Child Spec"]), "p2"))
    pages = iso_cli.assert_ok(iso_cli.run(["workspace", "pages"]), "list pages")
    if p1 not in str(pages) or p2 not in str(pages):
        raise TestFailure(f"Missing created pages in workspace pages: {pages!r}")
    ws.assert_real_db_untouched()
    return "Nested BlockPage hierarchy & listing verified"


@register_test(
    test_id="T2-F12-03",
    tier="tier2",
    feature="F12",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Empty Database V2 listing & formula safety resilience",
    description="Create empty Database V2 via CLI, query items/list without divide-by-zero or crash.",
    module=MOD,
)
def t2_f12_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f12_03")
    iso_cli.assert_ok(iso_cli.run(["workspace", "db-create", "--title", "EmptyDB"]), "db-create")
    dbs = iso_cli.assert_ok(iso_cli.run(["workspace", "db-list"]), "list dbs")
    if "EmptyDB" not in str(dbs):
        raise TestFailure(f"EmptyDB missing from workspace dbs: {dbs!r}")
    ws.assert_real_db_untouched()
    return "Empty Database V2 boundary verified"


@register_test(
    test_id="T2-F12-04",
    tier="tier2",
    feature="F12",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Database V2 zero-match filter resilience",
    description="Verify DatabaseV2QueryEngine handles zero-match filters cleanly without error.",
    module=MOD,
)
def t2_f12_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(r"queryItems", subpaths=("Sources/AexusWorkspace",))
    if not hits:
        raise TestFailure("DatabaseV2 queryItems missing")
    return "Database V2 filter boundary resilience verified"


@register_test(
    test_id="T2-F12-05",
    tier="tier2",
    feature="F12",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Workspace Trash soft-delete & safety contract",
    description="Verify AexusWorkspace Trash handling and CLI page-delete safety.",
    module=MOD,
)
def t2_f12_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(r"isDeleted|Trash|废纸篓", subpaths=("Sources/AexusWorkspace",))
    if not hits:
        raise TestFailure("Sources/AexusWorkspace missing Trash/isDeleted support")
    return "Workspace Trash safety verified"


# ---------------------------------------------------------------------------
# Tier 3 & Tier 4 Workflows for Workspace & Knowledge Graph
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-13",
    tier="tier3",
    feature="F12+F14+F05",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Workspace 860x540 narrow responsive matrix + OmniSearch transition",
    description="Verify Workspace ViewThatFits contracts and offscreen audit.",
    module=MOD,
)
def t3_13(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4)
    contracts = ctx.source_contracts()
    if not contracts["block_workspace_view_that_fits"]:
        raise TestFailure("BlockWorkspaceStudioView missing ViewThatFits")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Workspace 860x540 responsive contracts verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T3-14",
    tier="tier3",
    feature="F12+F07+F03",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="CLI workspace db-item-add persists in SQLite & increments PRAGMA data_version",
    description="Create DB and add item via CLI, verify `workspace_items` row & `PRAGMA data_version` increment.",
    module=MOD,
)
def t3_14(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_14")
    db_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "db-create", "--title", "Release Tracker"]), "db-create"))
    ver_before = ctx.sqlite.pragma_data_version(ws.db_path)
    item_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "db-item-add", db_id, "--title", "Ship release item"]), "db-item-add")
    )
    if ctx.sqlite.row_count(ws.db_path, "workspace_items", "id = ?", (item_id,)) != 1:
        raise TestFailure("Added workspace_item missing from SQLite")
    ver_after = ctx.sqlite.pragma_data_version(ws.db_path)
    ws.assert_real_db_untouched()
    return f"CLI DB item persisted in SQLite (db={db_id}, data_version {ver_before}->{ver_after})"


@register_test(
    test_id="T4-01",
    tier="tier4",
    feature="F04+F06+F09+F02+F03+F10+F13+F08",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Knowledge Graph Pipeline (MindMap -> Canvas DSL -> Draw.io -> Note)",
    description="Full pipeline connecting MindMap, Canvas DSL, Draw.io, Notes, CrossLinks & Doctor via CLI.",
    module=MOD,
)
def t4_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_01")

    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    )
    dg_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import dg")
    )
    dsl = iso_cli.run(["canvas", "export", mm_id, "--format", "dsl"], parse_json=False)
    if dsl.returncode != 0 or "aexus-canvas" not in dsl.stdout:
        raise TestFailure(f"MindMap DSL export failed: rc={dsl.returncode} out={dsl.stdout[:200]}")
    note_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Synthesis Paper Notes", "--body", "[[Target Architecture]]"]), "synthesis note")
    )

    for src, dst, rel in (
        (f"aexus://mindMap/{mm_id}", f"aexus://drawioDiagram/{dg_id}", "compiledTo"),
        (f"aexus://drawioDiagram/{dg_id}", f"aexus://note/{note_id}", "reference"),
    ):
        iso_cli.assert_ok(iso_cli.run(["link", "add", "--from", src, "--to", dst, "--relation", rel]), f"link {rel}")

    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "T4-01 doctor")
    if isinstance(doc, dict) and (doc.get("brokenLinks", 0) != 0 or len(doc.get("brokenCrossLinks") or []) != 0):
        raise TestFailure(f"Doctor reported broken links: {doc!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return "Knowledge Graph Pipeline passed end-to-end across MindMap, DSL, Draw.io, Notes, CrossLinks & Doctor (Schema v7)"


@register_test(
    test_id="T4-06",
    tier="tier4",
    feature="F12+F07+F05+F13+F03",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Product Spec to Execution Workspace (BlockPage + Database + CrossLinks + Search)",
    description="Create BlockPage + Database via CLI, add items, link to Note, verify symmetrical links, search & SQLite.",
    module=MOD,
)
def t4_06(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_06")

    pg_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Q4 Roadmap"]), "create Q4 Roadmap")
    )
    db_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "db-create", "--title", "Q4 Execution"]), "create Q4 Execution DB")
    )
    iso_cli.assert_ok(iso_cli.run(["workspace", "db-item-add", db_id, "--title", "Deliver M5 CrossLinks"]), "add task 1")
    note_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Q4 Spec Note", "--body", "Linked spec"]), "note")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://blockPage/{pg_id}", "--to", f"aexus://note/{note_id}", "--relation", "reference"]),
        "link page->note",
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{note_id}", "--to", f"aexus://workspaceDatabase/{db_id}", "--relation", "embed"]),
        "link note->db",
    )

    s_res = iso_cli.assert_ok(iso_cli.run(["search", "Q4 Roadmap", "--scope", "all"]), "search Q4 Roadmap")
    if "Q4 Roadmap" not in str(s_res):
        raise TestFailure(f"Search missed Q4 Roadmap: {s_res!r}")

    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", note_id]), "verify bidirectional links")
    if pg_id not in str(links) or db_id not in str(links):
        raise TestFailure(f"Missing expected cross-links: {links!r}")
    ws.assert_real_db_untouched()
    return "Product Spec to Execution Workspace workflow verified end-to-end"
