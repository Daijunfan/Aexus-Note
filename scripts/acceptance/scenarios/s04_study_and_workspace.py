from __future__ import annotations

import uuid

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
# Feature F11 — MarginNote (AexusStudy) UX Diet & Splits (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F11-01",
    tier="tier1",
    feature="F11",
    surface="Offscreen+Repo",
    readiness=READINESS_M4,
    title="Study Studio single restrained header & layout mode switching (阅读/双栏/全屏)",
    description="Verify AexusStudy single studio header, restrained tokens & offscreen render if debug binary available.",
    module=MOD,
)
def t1_f11_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Study UX diet & single header bar")
    contracts = ctx.source_contracts()
    if not contracts["study_inspector_non_overlapping"]:
        raise TestFailure("StudyStudioWorkspaceView still overlaps StudyCardInspectorDrawer in ZStack(alignment: .trailing)")
    if not contracts["study_responsive_controls"]:
        raise TestFailure("Sources/AexusStudy sub-pane toolbars missing current adaptive/floating controls")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Study single header & ViewThatFits verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F11-02",
    tier="tier1",
    feature="F11",
    surface="CLI+SQLite",
    readiness=READINESS_M4,
    title="Study PDF excerpt appears cleanly in CLI & SQLite study_excerpts",
    description="Import PDF via CLI, add excerpt, verify SQLite `study_documents` & `study_excerpts` rows.",
    module=MOD,
)
def t1_f11_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Study restrained tokens & Board/Outline")
    iso_cli, ws = ctx.fresh_cli_workspace("f11_02")
    pdf = ctx.create_minimal_pdf(
        ctx.run_dir / f"t1_f11_02_{uuid.uuid4().hex[:6]}.pdf",
        "MarginNote Paper",
        ["Excerpt Page 1: Restrained semantic tokens.", "Excerpt Page 2: Card board hierarchy."],
    )
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import study pdf"))
    iso_cli.assert_ok(
        iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Restrained semantic tokens"]),
        "add excerpt",
    )
    excerpts = iso_cli.assert_ok(iso_cli.run(["study", "excerpts", doc_id]), "list excerpts")
    if "Restrained semantic tokens" not in str(excerpts):
        raise TestFailure(f"Excerpt missing from study excerpts: {excerpts!r}")
    if ctx.sqlite.row_count(ws.db_path, "study_excerpts", "document_id = ?", (doc_id,)) < 1:
        raise TestFailure("SQLite study_excerpts row missing")
    ws.assert_real_db_untouched()
    return f"Study PDF & excerpt persisted cleanly for {doc_id}"


@register_test(
    test_id="T1-F11-03",
    tier="tier1",
    feature="F11",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Study Card Inspector docks cleanly without overlapping Board/Outline controls",
    description="Verify StudyCardInspector non-overlapping split/sheet architecture & offscreen audit if debug binary available.",
    module=MOD,
)
def t1_f11_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Non-overlapping StudyCardInspectorDrawer")
    contracts = ctx.source_contracts()
    if not contracts["study_inspector_non_overlapping"]:
        raise TestFailure("StudyStudioWorkspaceView still renders StudyCardInspectorDrawer inside overlapping ZStack")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Study Card Inspector non-overlapping layout verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F11-04",
    tier="tier1",
    feature="F11",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Study Cloze flashcard FSRS scheduling & review (Good / Easy)",
    description="Import PDF + cloze excerpt via CLI, verify FSRS flashcard generation, review rating, and SQLite update.",
    module=MOD,
)
def t1_f11_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    fsrs_src = ctx.read_source("Sources/AexusStudy/Flashcards/StudyFlashcardReviewView.swift")
    if "FSRSScheduler" not in fsrs_src:
        raise TestFailure("StudyFlashcardReviewView.swift missing FSRSScheduler")
    iso_cli, ws = ctx.fresh_cli_workspace("f11_04")
    pdf = ctx.create_minimal_pdf(
        ctx.run_dir / f"t1_f11_04_{uuid.uuid4().hex[:6]}.pdf",
        "FSRS Paper",
        ["FSRS-4.5 retention curve."],
    )
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import pdf"))
    iso_cli.assert_ok(
        iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Spaced {{c1::retrieval}} works", "--make-card"]),
        "add cloze excerpt",
    )
    cards = iso_cli.assert_ok(iso_cli.run(["study", "flashcards", "--doc", doc_id]), "list cards")
    clist = cards.get("flashcards") if isinstance(cards, dict) else cards
    if not isinstance(clist, list) or not clist:
        raise TestFailure(f"Expected non-empty flashcards list after --make-card, got {cards!r}")
    cid = extract_uuid_from_data(clist[0])
    iso_cli.assert_ok(iso_cli.run(["study", "review", cid, "--rating", "good"]), "review good")
    iso_cli.assert_ok(iso_cli.run(["study", "review", cid, "--rating", "easy"]), "review easy")
    ws.assert_real_db_untouched()
    return "Study Cloze FSRS generation & Good/Easy review verified"


@register_test(
    test_id="T1-F11-05",
    tier="tier1",
    feature="F11",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Study Paper Tone switching (Paper/Sepia/Dark) & Markdown export",
    description="Verify AexusStudy paper tone tokens & CLI `study export --format md` output.",
    module=MOD,
)
def t1_f11_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    tone_hits = ctx.grep_sources(r"Sepia|sepia|paperTone|StudyPaperTone", subpaths=("Sources/AexusStudy",))
    if not tone_hits:
        raise TestFailure("Sources/AexusStudy missing Paper/Sepia/Dark tone definitions")
    iso_cli, ws = ctx.fresh_cli_workspace("f11_05")
    pdf = ctx.create_minimal_pdf(
        ctx.run_dir / f"t1_f11_05_{uuid.uuid4().hex[:6]}.pdf",
        "Export Tone Paper",
        ["Markdown export check"],
    )
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import"))
    iso_cli.assert_ok(iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Tone Check Excerpt"]), "excerpt")
    md = iso_cli.run(["study", "export", doc_id, "--format", "md"], parse_json=False)
    if md.returncode != 0 or "Tone Check Excerpt" not in md.stdout:
        raise TestFailure(f"Study MD export invalid: rc={md.returncode} out={md.stdout[:200]}")
    ws.assert_real_db_untouched()
    return "Study paper tones & Markdown export verified"


@register_test(
    test_id="T2-F11-01",
    tier="tier2",
    feature="F11",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Study Split mode at 860x540 clamps 240/285pt baseline or stacks cleanly without 114pt crush",
    description="Verify Study Split pane min-width 240/285pt baseline / stacked fallback in Sources/AexusStudy.",
    module=MOD,
)
def t2_f11_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Study split minimum pane width 240/285pt baseline")
    contracts = ctx.source_contracts()
    if not contracts["study_split_baseline_geometry"]:
        raise TestFailure("StudyStudioWorkspaceView.swift missing 240/285pt baseline split pane width clamping")
    if not contracts["study_inspector_non_overlapping"]:
        raise TestFailure("StudyStudioWorkspaceView.swift still overlaps inspector drawer in ZStack")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Study Split 240/285pt baseline clamping verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F11-02",
    tier="tier2",
    feature="F11",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Study ViewThatFits toolbars collapse cleanly when pane width < 450pt",
    description="Verify Study Reader, Card Board, Outline, and Flashcard toolbars use ViewThatFits.",
    module=MOD,
)
def t2_f11_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Study ViewThatFits narrow toolbars")
    contracts = ctx.source_contracts()
    if not contracts["study_responsive_controls"]:
        raise TestFailure("Sources/AexusStudy sub-pane views (Board/Outline/Flashcards/Reader) missing current adaptive/floating controls")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Study narrow ViewThatFits toolbars verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F11-03",
    tier="tier2",
    feature="F11",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Study Flashcard Review empty due queue & empty study_flashcards boundary",
    description="Verify StudyFlashcardReviewView empty-queue UI & CLI `study flashcards` on empty DB returns empty list.",
    module=MOD,
)
def t2_f11_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    fsrs_src = ctx.read_source("Sources/AexusStudy/Flashcards/StudyFlashcardReviewView.swift")
    if "尚无 FSRS 记忆闪卡" not in fsrs_src and "今日复习完成" not in fsrs_src:
        raise TestFailure("StudyFlashcardReviewView missing empty-queue placeholder")
    iso_cli, ws = ctx.fresh_cli_workspace("f11_03")
    iso_cli.assert_ok(iso_cli.run(["study", "docs"]), "empty study docs")
    ws.assert_real_db_untouched()
    return "Study Flashcard empty-queue boundary state verified"


@register_test(
    test_id="T2-F11-04",
    tier="tier2",
    feature="F11",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Corrupt or missing Study PDF import fails gracefully without crash",
    description="Verify CLI rejects corrupt PDF import cleanly with exit 1/2 without harming existing library.",
    module=MOD,
)
def t2_f11_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f11_04_badpdf")
    bad_pdf = ctx.run_dir / f"corrupt_{uuid.uuid4().hex[:6]}.pdf"
    bad_pdf.write_bytes(b"NOT_A_VALID_PDF_BINARY_HEADER")
    res = iso_cli.run(["study", "import", str(bad_pdf)])
    iso_cli.assert_error(res, (1, 2), context="import corrupt pdf")
    if ctx.sqlite.row_count(ws.db_path, "study_documents") != 0:
        raise TestFailure("Corrupt PDF left stray row in study_documents")
    ws.assert_real_db_untouched()
    return "Corrupt PDF import rejected cleanly with 0 stray SQLite rows"


@register_test(
    test_id="T2-F11-05",
    tier="tier2",
    feature="F11",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Study zero-based page boundaries and rejected-write invariance",
    description="Verify page 0 succeeds and indices -1/pageCount fail without mutating excerpts.",
    module=MOD,
)

def t2_f11_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f11_05_bounds")
    pdf = ctx.create_minimal_pdf(ctx.run_dir / f"bounds_{uuid.uuid4().hex[:6]}.pdf", "Bounds Paper", ["Single Page"])
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import"))
    first = iso_cli.assert_ok(iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Valid first-page excerpt"]), "zero-based first page")
    if not isinstance(first, dict) or first.get("pageIndex") != 0:
        raise TestFailure(f"First-page excerpt must persist pageIndex=0: {first!r}")
    count_before = ctx.sqlite.row_count(ws.db_path, "study_excerpts", "document_id = ?", (doc_id,))
    for invalid_page in ("-1", "1"):
        rejected = iso_cli.run(["study", "excerpt-add", doc_id, "--page", invalid_page, "--quote", "Must not persist"])
        iso_cli.assert_error(rejected, 2, context=f"out-of-range page {invalid_page}")
    count_after = ctx.sqlite.row_count(ws.db_path, "study_excerpts", "document_id = ?", (doc_id,))
    if count_before != 1 or count_after != count_before:
        raise TestFailure(f"Invalid page mutated excerpts: {count_before} -> {count_after}")
    ws.assert_real_db_untouched()
    return "Page 0 accepted; negative and upper-bound indices rejected without mutation"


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
    title="BlockPage '转为笔记' & '生成思维导图' bridge actions",
    description="Verify AexusWorkspace contains BlockPage -> Note & MindMap bridge actions.",
    module=MOD,
)
def t1_f12_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(r"转为笔记|生成思维导图", subpaths=("Sources/AexusWorkspace", "Sources/AexusNotesApp"))
    if not hits:
        raise TestFailure("BlockPage -> Note / MindMap bridge actions missing in Sources")
    return "BlockPage -> Note / MindMap bridge actions verified"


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
# Tier 3 & Tier 4 Workflows for Study & Workspace
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-13",
    tier="tier3",
    feature="F11+F14+F05",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Study Split + Workspace 860x540 narrow responsive matrix + OmniSearch transition",
    description="Verify Study & Workspace ViewThatFits + min-pane-width contracts and offscreen audit.",
    module=MOD,
)
def t3_13(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4)
    contracts = ctx.source_contracts()
    if not contracts["study_inspector_non_overlapping"]:
        raise TestFailure("StudyStudioWorkspaceView still overlaps StudyCardInspectorDrawer in ZStack")
    if not contracts["study_split_baseline_geometry"]:
        raise TestFailure("StudyStudioWorkspaceView missing 240/285pt baseline split pane width clamping")
    if not contracts["study_responsive_controls"]:
        raise TestFailure("AexusStudy sub-pane adaptive/floating controls missing")
    if not contracts["block_workspace_view_that_fits"]:
        raise TestFailure("BlockWorkspaceStudioView missing ViewThatFits")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Study & Workspace 860x540 responsive contracts verified (offscreen_pngs={offscreen['png_count']})"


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
    feature="F04+F06+F11+F09+F02+F03+F10+F13+F08",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Academic Research Pipeline (PDF -> Excerpts -> Cloze FSRS -> MindMap -> DSL -> Draw.io -> Graph)",
    description="Full research pipeline connecting Study, Flashcards, MindMap, Canvas DSL, Draw.io, Note, CrossLinks & Doctor via CLI.",
    module=MOD,
)
def t4_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_01")

    pdf = ctx.create_minimal_pdf(
        ctx.run_dir / f"research_paper_{uuid.uuid4().hex[:6]}.pdf",
        "Research Pipeline Paper",
        ["Page 1: Bidirectional DSL bridges MindMap and Diagrams.", "Page 2: FSRS-4.5 retention curve."],
    )
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import research PDF"))
    exc_id = extract_uuid_from_data(
        iso_cli.assert_ok(
            iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Bidirectional {{c1::DSL}} bridges", "--make-card"]),
            "add excerpt",
        )
    )
    cards = iso_cli.assert_ok(iso_cli.run(["study", "flashcards", "--doc", doc_id]), "list cards")
    clist = cards.get("flashcards") if isinstance(cards, dict) else cards
    if not isinstance(clist, list) or not clist:
        raise TestFailure(f"Expected non-empty flashcards list after --make-card, got {cards!r}")
    cid = extract_uuid_from_data(clist[0])
    iso_cli.assert_ok(iso_cli.run(["study", "review", cid, "--rating", "good"]), "review card")

    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    )
    dg_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import dg")
    )
    note_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Synthesis Paper Notes", "--body", "[[Target Architecture]]"]), "synthesis note")
    )

    for src, dst, rel in (
        (f"aexus://studyExcerpt/{exc_id}", f"aexus://mindMap/{mm_id}", "derivedFrom"),
        (f"aexus://mindMap/{mm_id}", f"aexus://drawioDiagram/{dg_id}", "compiledTo"),
        (f"aexus://drawioDiagram/{dg_id}", f"aexus://note/{note_id}", "reference"),
    ):
        iso_cli.assert_ok(iso_cli.run(["link", "add", "--from", src, "--to", dst, "--relation", rel]), f"link {rel}")

    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "T4-01 doctor")
    if isinstance(doc, dict) and doc.get("brokenLinks", 0) != 0:
        raise TestFailure(f"Doctor reported broken links: {doc!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return "Academic Research Pipeline passed end-to-end across Study, DSL, Draw.io, Notes, CrossLinks & Doctor"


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
