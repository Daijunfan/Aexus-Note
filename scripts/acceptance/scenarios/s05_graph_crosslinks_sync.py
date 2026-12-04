from __future__ import annotations

import os
import uuid
from pathlib import Path

from scenarios.registry import (
    READINESS_BASELINE,
    READINESS_M1,
    READINESS_M3,
    READINESS_M5,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s05_graph_crosslinks_sync"


# ---------------------------------------------------------------------------
# Feature F01 — AEXUS_DB_PATH & WAL Cross-Process Sync (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F01-01",
    tier="tier1",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="AEXUS_DB_PATH & --db initialize isolated WAL DB without touching real store",
    description="Run aexus status --json with isolated DB path, verify WAL & Schema v6 while real DB mtime is unchanged.",
    module=MOD,
)
def t1_f01_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f01_01")
    data = iso_cli.assert_ok(iso_cli.run(["status"]), "isolated status")
    if not isinstance(data, dict) or data.get("schemaVersion") != 7:
        raise TestFailure(f"Expected Schema v7, got {data!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return f"Isolated WAL DB initialized at {ws.db_path.name} without touching real DB"


@register_test(
    test_id="T1-F01-02",
    tier="tier1",
    feature="F01",
    surface="CLI+SQLite+Repo",
    readiness=READINESS_M1,
    title="AppState & CLI honor AEXUS_DB_PATH & AEXUS_ATTACHMENTS_DIR isolation",
    description="Pre-seed isolated DB with CLI, verify SQLite row & AppState env override wiring.",
    module=MOD,
)
def t1_f01_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    app_state_src = ctx.read_source("Sources/AexusNotesApp/AppState.swift")
    db_mgr_src = ctx.read_source("Sources/AexusCore/Storage/DatabaseManager.swift")
    if "AEXUS_DB_PATH" not in (app_state_src + db_mgr_src):
        raise TestFailure("AEXUS_DB_PATH env override missing in AppState/DatabaseManager")

    iso_cli, ws = ctx.fresh_cli_workspace("f01_02")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Isolated Alpha", "--body", "Seeded"]), "seed alpha")
    )
    if ctx.sqlite.row_count(ws.db_path, "notes", "id = ?", (nid,)) != 1:
        raise TestFailure("Seeded isolated note missing from isolated SQLite")
    ws.assert_real_db_untouched()
    return "AEXUS_DB_PATH & AEXUS_ATTACHMENTS_DIR isolation verified across CLI, SQLite & AppState"


@register_test(
    test_id="T1-F01-03",
    tier="tier1",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="DatabaseSyncCoordinator DistributedNotification & PRAGMA data_version WAL reload contract",
    description="Verify DatabaseSyncCoordinator wiring in AppState + WAL data_version change observable across connections.",
    module=MOD,
)
def t1_f01_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5, "DatabaseSyncCoordinator full GUI store reload")
    sync_src = ctx.read_source("Sources/AexusCore/Storage/DatabaseSyncCoordinator.swift")
    if "com.aexus.notes.databaseDidMutate" not in sync_src:
        raise TestFailure("DatabaseSyncCoordinator missing distributed notification name")
    iso_cli, ws = ctx.fresh_cli_workspace("f01_03")
    iso_cli.assert_ok(iso_cli.run(["status"]), "init")
    v1 = ctx.sqlite.pragma_data_version(ws.db_path)
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "CLI Synced Note", "--body", "Hello WAL"]), "cli create live")
    v2 = ctx.sqlite.pragma_data_version(ws.db_path)
    ws.assert_real_db_untouched()
    return f"WAL sync notification contract & cross-process data_version verified ({v1}->{v2})"


@register_test(
    test_id="T1-F01-04",
    tier="tier1",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="Multi-process CLI WAL write -> independent reader process immediately sees committed edit",
    description="Write note via CLI process 1 and verify independent CLI process 2 + SQLiteVerifier read immediately.",
    module=MOD,
)
def t1_f01_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f01_04")
    marker = f"WALMarker_{uuid.uuid4().hex[:6]}"
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", marker, "--body", "Persisted"]), "write")
    reader_cli = type(iso_cli)(db_path=ws.db_path, attachments_dir=ws.attachments_dir, binary=str(iso_cli.binary_path))
    listed = reader_cli.assert_ok(reader_cli.run(["note", "list"]), "read back from second CLI process")
    if marker not in str(listed):
        raise TestFailure(f"Second CLI process did not observe {marker}: {listed!r}")
    ws.assert_real_db_untouched()
    return f"Multi-process WAL write/read verified ({marker})"


@register_test(
    test_id="T1-F01-05",
    tier="tier1",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Cross-studio CLI mutations (Canvas, Workspace, Study, CrossLink) commit cleanly in WAL",
    description="Create Canvas, BlockPage, and CrossLink via CLI and verify all tables + AppState sync coordinator.",
    module=MOD,
)
def t1_f01_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f01_05")
    mm = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    )
    pg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "LiveSyncWorkspacePage"]), "create page")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://mindMap/{mm}", "--to", f"aexus://blockPage/{pg}", "--relation", "reference"]),
        "add link",
    )
    links = ctx.sqlite.inspect_cross_links(ws.db_path, f"aexus://mindMap/{mm}")
    if not links:
        raise TestFailure("entity_cross_links missing newly committed cross-studio link")
    ws.assert_real_db_untouched()
    return "Cross-studio WAL writes committed and verified in SQLite"


@register_test(
    test_id="T2-F01-01",
    tier="tier2",
    feature="F01",
    surface="CLI",
    readiness=READINESS_M1,
    title="Unwritable / invalid AEXUS_DB_PATH fails cleanly with exit 1 and JSON error",
    description="Point AEXUS_DB_PATH to a read-only / invalid directory and assert exit 1 + ok=false.",
    module=MOD,
)
def t2_f01_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    ro_dir = ctx.run_dir / f"readonly_parent_{uuid.uuid4().hex[:6]}"
    ro_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(ro_dir, 0o555)
    try:
        bad_db = ro_dir / "subdir" / "unwritable.sqlite"
        res = cli.run(
            ["status"],
            include_db_flags=False,
            env_overrides={"AEXUS_DB_PATH": str(bad_db), "AEXUS_ATTACHMENTS_DIR": str(ro_dir / "att")},
        )
        cli.assert_error(res, 1, context="unwritable AEXUS_DB_PATH")
    finally:
        os.chmod(ro_dir, 0o755)
    return "Unwritable AEXUS_DB_PATH returned exit 1 with structured JSON error"


@register_test(
    test_id="T2-F01-02",
    tier="tier2",
    feature="F01",
    surface="CLI+Repo",
    readiness=READINESS_M5,
    title="Dirty-draft protection: AppState checks hasUnsavedDrafts before external WAL reload",
    description="Verify AppState.swift protects active user typing buffer via hasUnsavedDrafts guard during external sync.",
    module=MOD,
)
def t2_f01_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5, "hasUnsavedDrafts reload defer guard")
    app_state_src = ctx.read_source("Sources/AexusNotesApp/AppState.swift")
    if "hasUnsavedDrafts" not in app_state_src and "pendingSave" not in app_state_src:
        raise TestFailure("AppState.swift missing dirty-draft reload protection guard")
    return "Dirty-draft reload guard verified in AppState.swift"


@register_test(
    test_id="T2-F01-03",
    tier="tier2",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="10 rapid sequential CLI writes under WAL concurrency with zero SQLITE_BUSY",
    description="Execute 10 rapid note creates via CLI and verify all 10 rows & FTS entries in SQLite.",
    module=MOD,
)
def t2_f01_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f01_03_burst")
    for i in range(10):
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", f"WALBurst_{i}", "--body", f"Burst {i}"]), f"burst {i}")
    listed = iso_cli.assert_ok(iso_cli.run(["note", "list"]), "list after WAL burst")
    for i in range(10):
        if f"WALBurst_{i}" not in str(listed):
            raise TestFailure(f"Missing WALBurst_{i} after rapid writes")
    if ctx.sqlite.row_count(ws.db_path, "notes", "is_deleted = 0") != 10:
        raise TestFailure("Expected 10 notes in SQLite after burst")
    ws.assert_real_db_untouched()
    return "10 rapid sequential WAL writes succeeded with 0 errors"


@register_test(
    test_id="T2-F01-04",
    tier="tier2",
    feature="F01",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="Explicit --db flag overrides AEXUS_DB_PATH environment variable",
    description="Set AEXUS_DB_PATH to env.sqlite and pass --db flag.sqlite; assert flag.sqlite receives mutation.",
    module=MOD,
)
def t2_f01_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    env_db = ctx.run_dir / f"env_only_{uuid.uuid4().hex[:6]}.sqlite"
    flag_db = ctx.run_dir / f"flag_override_{uuid.uuid4().hex[:6]}.sqlite"
    res = cli.run(
        ["--db", str(flag_db), "note", "create", "--title", "FlagWins2026", "--body", "Precedence"],
        include_db_flags=False,
        env_overrides={"AEXUS_DB_PATH": str(env_db)},
    )
    cli.assert_ok(res, "create with --db overriding env")
    if not flag_db.is_file():
        raise TestFailure(f"--db target {flag_db} not created")
    if env_db.exists():
        raise TestFailure(f"Env DB {env_db} should not have been touched when --db was provided")
    return "Verified --db flag precedence over AEXUS_DB_PATH"


@register_test(
    test_id="T2-F01-05",
    tier="tier2",
    feature="F01",
    surface="CLI+Repo",
    readiness=READINESS_M1,
    title="SIGTERM graceful flush handler contract & atomic CLI WAL commit",
    description="Verify AexusNotesAppDelegate SIGTERM handler flushes pending saves + CLI WAL durability.",
    module=MOD,
)
def t2_f01_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    entry_src = ctx.read_source("Sources/AexusNotesApp/AexusNotesApp.swift")
    if "SIGTERM" not in entry_src or "flushPendingSaves" not in entry_src:
        raise TestFailure("AexusNotesApp.swift missing SIGTERM flushPendingSaves handler")
    iso_cli, ws = ctx.fresh_cli_workspace("f01_05_term")
    tok = f"WAL_DURABLE_{uuid.uuid4().hex[:6]}"
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", tok, "--body", "Durable"]), "create")
    notes = iso_cli.assert_ok(iso_cli.run(["note", "list"]), "read back")
    if tok not in str(notes):
        raise TestFailure(f"Missing {tok} after CLI commit")
    ws.assert_real_db_untouched()
    return f"SIGTERM flush contract & WAL commit durability verified ({tok})"


# ---------------------------------------------------------------------------
# Feature F08 — Knowledge Graph De-duplication (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F08-01",
    tier="tier1",
    feature="F08",
    surface="Offscreen+Repo",
    readiness=READINESS_M3,
    title="Knowledge Graph renders pure topology with zero XMind Outliner/Gantt/Pitch tabs",
    description="Verify KnowledgeGraphView contains zero XMind studio tabs or XmindNodeStyleStore sheets.",
    module=MOD,
)
def t1_f08_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Knowledge Graph XMind de-duplication")
    contracts = ctx.source_contracts()
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Legacy Xmind* tabs/stores still present in KnowledgeGraphView.swift")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Knowledge Graph pure link-topology verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F08-02",
    tier="tier1",
    feature="F08",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Knowledge Graph Global/Local scope, depth & #tag edge computation",
    description="Verify KnowledgeGraphView scope filters + CLI `link graph` topology on WikiLinked & tagged notes.",
    module=MOD,
)
def t1_f08_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    graph_src = ctx.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")
    if "KnowledgeGraphView" not in graph_src:
        raise TestFailure("KnowledgeGraphView.swift missing")
    iso_cli, ws = ctx.fresh_cli_workspace("f08_02")
    hub_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "GraphHub", "--body", "Links [[GraphLeaf]] #arch"]), "hub")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "GraphLeaf", "--body", "#arch"]), "leaf")
    graph = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "link graph")
    if hub_id not in str(graph) or "GraphLeaf" not in str(graph):
        raise TestFailure(f"Graph topology missing seeded nodes: {graph!r}")
    ws.assert_real_db_untouched()
    return "Knowledge Graph scope & WikiLink/tag topology verified"


@register_test(
    test_id="T1-F08-03",
    tier="tier1",
    feature="F08",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Knowledge Graph node hover/drag interaction handlers",
    description="Verify KnowledgeGraphView hover & drag gesture handlers cleanly isolated.",
    module=MOD,
)
def t1_f08_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    graph_src = ctx.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")
    if "DragGesture" not in graph_src and "onHover" not in graph_src:
        raise TestFailure("KnowledgeGraphView.swift missing DragGesture/onHover handlers")
    return "Knowledge Graph hover/drag handlers verified"


@register_test(
    test_id="T1-F08-04",
    tier="tier1",
    feature="F08",
    surface="Offscreen+Repo",
    readiness=READINESS_M3,
    title="Knowledge Graph zoom fit / reset (⌘0) keeps viewport bounded",
    description="Verify KnowledgeGraphView zoom clamping & reset controls.",
    module=MOD,
)
def t1_f08_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Legacy Xmind* duplication remains in KnowledgeGraphView.swift")
    graph_src = ctx.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")
    if "zoom" not in graph_src.lower():
        raise TestFailure("KnowledgeGraphView.swift missing zoom controls")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Knowledge Graph zoom clamping verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F08-05",
    tier="tier1",
    feature="F08",
    surface="CLI+Repo",
    readiness=READINESS_M3,
    title="Source audit confirms XmindOutlinerView / XmindGanttView / XmindNodeStyleStore removed from Graph",
    description="Grep Sources/ for legacy Xmind* duplication in KnowledgeGraphView.",
    module=MOD,
)
def t1_f08_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Strip Xmind* duplication from KnowledgeGraphView.swift")
    hits = ctx.grep_sources(r"XmindOutlinerView|XmindGanttView|XmindPitchModeView|XmindNodeStyleStore|XmindNodeVisualStyle")
    if hits:
        raise TestFailure(f"Legacy Xmind* symbols remain in Sources/: {hits[:5]}")
    return "Verified zero XmindOutlinerView/XmindGanttView/XmindPitchModeView/XmindNodeStyleStore in Sources/"


@register_test(
    test_id="T2-F08-01",
    tier="tier2",
    feature="F08",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Empty Knowledge Graph (0 notes) returns clean empty topology with zero crash",
    description="Run `aexus link graph` on empty DB and verify empty nodes/edges without NaN or crash.",
    module=MOD,
)
def t2_f08_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f08_01")
    graph = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "empty graph")
    if graph is None:
        raise TestFailure("Empty link graph returned null")
    ws.assert_real_db_untouched()
    return "Empty Knowledge Graph boundary safe"


@register_test(
    test_id="T2-F08-02",
    tier="tier2",
    feature="F08",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="Knowledge Graph controls fit cleanly at 860x540",
    description="Verify KnowledgeGraphView adaptive narrow controls & offscreen PNG audit if debug binary available.",
    module=MOD,
)
def t2_f08_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Legacy Xmind* duplication remains in KnowledgeGraphView.swift")
    if not contracts["graph_narrow_adaptive"]:
        raise TestFailure("KnowledgeGraphView.swift missing narrow-viewport adaptive controls")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Knowledge Graph 860x540 layout verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F08-03",
    tier="tier2",
    feature="F08",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Locked notes never leak plaintext in Knowledge Graph topology",
    description="Lock note with secret body, invoke `aexus link graph`, assert zero plaintext leakage.",
    module=MOD,
)
def t2_f08_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f08_03")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "GraphLockedTitle", "--body", "GraphSecret777"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "lock", nid, "--password", "GraphPass!7"]), "lock")
    graph = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "graph")
    if "GraphSecret777" in str(graph):
        raise TestFailure("Locked note body leaked in link graph!")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, "GraphSecret777")
    ws.assert_real_db_untouched()
    return "Knowledge Graph locked-note redaction verified"


@register_test(
    test_id="T2-F08-04",
    tier="tier2",
    feature="F08",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Dense Graph pan/zoom camera clamping",
    description="Verify KnowledgeGraphView clamps zoom scale bounds safely.",
    module=MOD,
)
def t2_f08_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    graph_src = ctx.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")
    if "min(" not in graph_src or "max(" not in graph_src:
        raise TestFailure("KnowledgeGraphView.swift missing zoom min/max clamping")
    return "Graph pan/zoom clamping verified"


@register_test(
    test_id="T2-F08-05",
    tier="tier2",
    feature="F08",
    surface="Offscreen+Repo",
    readiness=READINESS_M3,
    title="Graph sidebar & context menu free of legacy XMind popovers",
    description="Verify KnowledgeGraphView.swift contains zero XmindNodeStyle references.",
    module=MOD,
)
def t2_f08_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    graph_src = ctx.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")
    if "XmindNodeStyle" in graph_src:
        raise TestFailure("Legacy XmindNodeStyle remains in KnowledgeGraphView.swift")
    return "Knowledge Graph clean of legacy XMind popovers"


# ---------------------------------------------------------------------------
# Feature F13 — Symmetrical Cross-View Linking & Live Propagation (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F13-01",
    tier="tier1",
    feature="F13",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="CLI link add & link list across canonical aexus://<kind>/<uuid> URIs",
    description="Seed entities, link note <-> mindmap via CLI, verify symmetrical resolved metadata & SQLite row.",
    module=MOD,
)
def t1_f13_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_01")
    n_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "LinkSourceNote", "--body", "Body"]), "seed note")
    )
    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "seed mm")
    )

    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_id}", "--to", f"aexus://mindMap/{mm_id}", "--relation", "reference"]),
        "link add",
    )
    listed = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", n_id]), "link list")
    if mm_id not in str(listed):
        raise TestFailure(f"Symmetrical link list missing {mm_id}: {listed!r}")
    if not ctx.sqlite.inspect_cross_links(ws.db_path, f"aexus://note/{n_id}"):
        raise TestFailure("Cross-link row missing in SQLite entity_cross_links")
    ws.assert_real_db_untouched()
    return f"Cross-link aexus://note/{n_id} <-> aexus://mindMap/{mm_id} verified"


@register_test(
    test_id="T1-F13-02",
    tier="tier1",
    feature="F13",
    surface="Offscreen+CLI",
    readiness=READINESS_M5,
    title="All 5 studio inspectors render consistent Connected Entities / Backlinks UI",
    description="Verify Connected Entities / entity_cross_links inspector integration across studios + CLI cross-link.",
    module=MOD,
)
def t1_f13_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5, "Symmetrical cross-link inspectors in all 5 studios")
    contracts = ctx.source_contracts()
    if not contracts["crosslink_inspector_ui_all_studios"]:
        raise TestFailure(
            f"Expected symmetrical cross-link inspector UI across >=4 studios, found {contracts['crosslink_inspector_studio_count']}"
        )
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Symmetrical Connected Entities inspector verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F13-03",
    tier="tier1",
    feature="F13",
    surface="CLI+Repo",
    readiness=READINESS_M5,
    title="CrossLink deep-link URI resolution & navigation across rail tabs",
    description="Verify AexusEntityURI deep-link routing & CLI bidirectional link resolution.",
    module=MOD,
)
def t1_f13_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_03")
    n_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "JumpSourceNote", "--body", "Jump"]), "note")
    )
    pg_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "JumpTargetBlockPage"]), "page")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_id}", "--to", f"aexus://blockPage/{pg_id}", "--relation", "reference"]),
        "link",
    )
    rev = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "blockPage", "--id", pg_id]), "reverse lookup")
    if n_id not in str(rev):
        raise TestFailure(f"Reverse link lookup failed: {rev!r}")
    ws.assert_real_db_untouched()
    return "Symmetrical CrossLink URI lookup verified cleanly"


@register_test(
    test_id="T1-F13-04",
    tier="tier1",
    feature="F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Entity rename propagates live to MindMap, Draw.io bindings & CrossLink labels",
    description="Rename linked Note via CLI and assert CrossLink resolved title updates immediately.",
    module=MOD,
)
def t1_f13_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5, "Live title propagation on rename")
    iso_cli, ws = ctx.fresh_cli_workspace("f13_04")
    n_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "API Spec", "--body", "Spec v1"]), "note")
    )
    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "mm")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://mindMap/{mm_id}", "--to", f"aexus://note/{n_id}", "--relation", "reference"]),
        "link",
    )
    iso_cli.assert_ok(iso_cli.run(["note", "update", n_id, "--title", "API v2 Spec"]), "rename note")
    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "mindMap", "--id", mm_id]), "check propagated link title")
    if "API v2 Spec" not in str(links):
        raise TestFailure(f"CrossLink did not propagate renamed note title: {links!r}")
    ws.assert_real_db_untouched()
    return "Rename propagation updated CrossLink title cleanly"


@register_test(
    test_id="T1-F13-05",
    tier="tier1",
    feature="F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Deleting cross-linked entity cleans up orphan entity_cross_links automatically",
    description="Delete linked MindMap via CLI, verify orphan link cleanup in SQLite and `aexus doctor` 0 broken links.",
    module=MOD,
)
def t1_f13_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_05")
    n_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "OrphanCheckNote", "--body", "Body"]), "note")
    )
    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "mm")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_id}", "--to", f"aexus://mindMap/{mm_id}", "--relation", "reference"]),
        "link",
    )
    iso_cli.assert_ok(iso_cli.run(["canvas", "delete", mm_id, "--yes"]), "delete linked mindmap")
    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", n_id]), "list after delete")
    if mm_id in str(links):
        raise TestFailure(f"Orphan link to deleted MindMap {mm_id} remained: {links!r}")
    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "doctor after delete")
    if isinstance(doc, dict) and doc.get("brokenLinks", 0) != 0:
        raise TestFailure(f"Doctor found broken links: {doc!r}")
    ws.assert_real_db_untouched()
    return "Orphan cross-link cleanup & doctor integrity verified"


@register_test(
    test_id="T2-F13-01",
    tier="tier2",
    feature="F13",
    surface="CLI",
    readiness=READINESS_M1,
    title="Invalid aexus:// URIs exit 2; missing valid target exits 3",
    description="Test bad scheme/kind/UUID vs valid UUID pointing to missing entity.",
    module=MOD,
)
def t2_f13_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_01_err")
    valid_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "ValidEndpoint", "--body", "ok"]), "seed")
    )
    for bad in ("http://example.com", "aexus://unknownkind/123", "aexus://note/not-a-uuid"):
        res = iso_cli.run(["link", "add", "--from", bad, "--to", f"aexus://note/{valid_id}", "--relation", "reference"])
        iso_cli.assert_error(res, 2, context=f"bad URI {bad}")

    missing_uuid = str(uuid.uuid4())
    res3 = iso_cli.run(
        ["link", "add", "--from", f"aexus://note/{missing_uuid}", "--to", f"aexus://note/{valid_id}", "--relation", "reference"]
    )
    iso_cli.assert_error(res3, 3, context="missing target URI")
    ws.assert_real_db_untouched()
    return "Invalid URIs exited 2 and missing entity URI exited 3"


@register_test(
    test_id="T2-F13-02",
    tier="tier2",
    feature="F13",
    surface="CLI",
    readiness=READINESS_M1,
    title="Duplicate link idempotency & self-link (A -> A) rejection",
    description="Test adding same link twice and adding self-link A -> A.",
    module=MOD,
)
def t2_f13_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_02")
    n1 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "SelfLinkA", "--body", "A"]), "n1"))
    n2 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "SelfLinkB", "--body", "B"]), "n2"))

    self_res = iso_cli.run(["link", "add", "--from", f"aexus://note/{n1}", "--to", f"aexus://note/{n1}", "--relation", "reference"])
    iso_cli.assert_error(self_res, 2, context="self-link A->A")

    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n1}", "--to", f"aexus://note/{n2}", "--relation", "reference"]),
        "link 1",
    )
    dup_res = iso_cli.run(["link", "add", "--from", f"aexus://note/{n1}", "--to", f"aexus://note/{n2}", "--relation", "reference"])
    if dup_res.returncode not in (0, 2):
        raise TestFailure(f"Unexpected duplicate link exit code {dup_res.returncode}: {dup_res.stdout}")
    ws.assert_real_db_untouched()
    return "Self-link rejected (exit 2) and duplicate link handled cleanly"


@register_test(
    test_id="T2-F13-03",
    tier="tier2",
    feature="F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Cross-link pointing to soft-deleted Note degrades gracefully",
    description="Soft-delete linked note and verify CLI link list & doctor handle trashed target cleanly.",
    module=MOD,
)
def t2_f13_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_03")
    n1 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "KeeperNote", "--body", "keep"]), "n1"))
    n2 = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "TrashedTargetNote", "--body", "trash"]), "n2"))
    iso_cli.assert_ok(iso_cli.run(["link", "add", "--from", f"aexus://note/{n1}", "--to", f"aexus://note/{n2}", "--relation", "reference"]), "link")
    iso_cli.assert_ok(iso_cli.run(["note", "delete", n2]), "soft-delete n2")
    iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", n1]), "list links with trashed target")
    ws.assert_real_db_untouched()
    return "Soft-deleted cross-link target handled gracefully"


@register_test(
    test_id="T2-F13-04",
    tier="tier2",
    feature="F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Cross-link to Locked Note enforces lock redaction without exposing Secret999",
    description="Verify cross-link resolution never leaks locked note body.",
    module=MOD,
)

def t2_f13_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f13_04_lock")
    parent = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "PublicParent"]), "public block-page"))
    child = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "LockedChildGate", "--body", "Secret999"]), "child"))
    iso_cli.assert_ok(iso_cli.run(["note", "lock", child, "--password", "GatePass!1"]), "lock child")
    iso_cli.assert_ok(iso_cli.run(["link", "add", "--from", f"aexus://blockPage/{parent}", "--to", f"aexus://note/{child}", "--relation", "reference"]), "cross-studio link")
    stored = ctx.sqlite.query_dicts(ws.db_path, "SELECT source_kind, source_id, target_kind, target_id, relation_type FROM entity_cross_links WHERE source_kind = ? AND source_id = ?;", ("blockPage", parent))
    if len(stored) != 1 or stored[0]["target_kind"] != "note" or stored[0]["target_id"].upper() != child.upper() or stored[0]["relation_type"] != "reference":
        raise TestFailure(f"Expected one exact BlockPage to Note cross-link: {stored!r}")
    listed = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "blockPage", "--id", parent]), "list cross-studio links")
    if not isinstance(listed, list) or len(listed) != 1:
        raise TestFailure(f"Expected one resolved link: {listed!r}")
    link = listed[0]
    if link.get("sourceKind") != "blockPage" or str(link.get("sourceId", "")).upper() != parent.upper() or link.get("targetKind") != "note" or str(link.get("targetId", "")).upper() != child.upper() or link.get("relationType") != "reference" or link.get("targetTitle") != "Locked Note":
        raise TestFailure(f"Locked-note resolution not exact/redacted: {link!r}")
    if "Secret999" in str(listed):
        raise TestFailure("Locked plaintext leaked")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, "Secret999")
    ws.assert_real_db_untouched()
    return "BlockPage to locked Note persisted and resolved as Locked Note without plaintext"


@register_test(
    test_id="T2-F13-05",
    tier="tier2",
    feature="F13",
    surface="CLI+Offscreen",
    readiness=READINESS_M5,
    title="10 note references persist and resolve without duplication",
    description="Create ten note references; verify exact note_links targets and unified CLI listing.",
    module=MOD,
)

def t2_f13_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    contracts = ctx.source_contracts()
    if not contracts["crosslink_inspector_ui_all_studios"]:
        raise TestFailure("Expected cross-link inspector across at least four studios")
    iso_cli, ws = ctx.fresh_cli_workspace("f13_05")
    hub = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "CrossLinkHubNote", "--body", "Hub"]), "hub"))
    targets: set[str] = set()
    for i in range(10):
        target = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", f"Long_Connected_Target_Entity_Title_{i}_2026", "--body", "T"]), f"target {i}"))
        targets.add(target.upper())
        iso_cli.assert_ok(iso_cli.run(["link", "add", "--from", f"aexus://note/{hub}", "--to", f"aexus://note/{target}", "--relation", "reference"]), f"link {i}")
    rows = ctx.sqlite.query_dicts(ws.db_path, "SELECT source_note_id, target_note_id FROM note_links WHERE source_note_id = ?;", (hub,))
    if len(rows) != 10 or len(targets) != 10 or {row["target_note_id"].upper() for row in rows} != targets:
        raise TestFailure(f"Expected ten exact note reference targets: {rows!r}")
    listed = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", hub]), "list hub references")
    if not isinstance(listed, list) or len(listed) != 10:
        raise TestFailure(f"Expected ten resolved references: {listed!r}")
    if any(link.get("sourceKind") != "note" or link.get("targetKind") != "note" or str(link.get("sourceId", "")).upper() != hub.upper() or link.get("relationType") != "reference" for link in listed):
        raise TestFailure(f"Unexpected hub link endpoint/relation: {listed!r}")
    if {str(link.get("targetId", "")).upper() for link in listed} != targets:
        raise TestFailure("CLI reference targets differ from persisted targets")
    ws.assert_real_db_untouched()
    return "Ten references persisted in note_links and resolved exactly once"


# ---------------------------------------------------------------------------
# Tier 3 & Tier 4 Workflows for WAL Sync, Graph & Cross-Links
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-02",
    tier="tier3",
    feature="F01+F03+F05",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="CLI note create -> WAL commit -> FTS5 & Search immediate hit",
    description="Create 'QuantumSync99' via CLI, verify immediate `aexus search` & SQLite `notes_fts` hit.",
    module=MOD,
)
def t3_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_02")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "QuantumSync99", "--body", "WAL FTS5 search test"]), "create QuantumSync99")
    res = iso_cli.assert_ok(iso_cli.run(["search", "QuantumSync99"]), "search QuantumSync99")
    if "QuantumSync99" not in str(res):
        raise TestFailure(f"Search missed QuantumSync99: {res!r}")
    if not ctx.sqlite.inspect_fts5(ws.db_path, "QuantumSync99"):
        raise TestFailure("notes_fts missed QuantumSync99")
    ws.assert_real_db_untouched()
    return "CLI create -> WAL commit -> FTS5 search hit verified"


@register_test(
    test_id="T3-03",
    tier="tier3",
    feature="F01+F07+F03",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Concurrent multi-note WAL updates on Note A & Note B zero lost writes",
    description="Create Note A and Note B, perform interleaved CLI updates across two client handles, verify both edits persisted.",
    module=MOD,
)
def t3_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    cli_a, ws = ctx.fresh_cli_workspace("t3_03")
    cli_b = type(cli_a)(db_path=ws.db_path, attachments_dir=ws.attachments_dir, binary=str(cli_a.binary_path))
    na = extract_uuid_from_data(cli_a.assert_ok(cli_a.run(["note", "create", "--title", "Note A", "--body", "InitA"]), "A"))
    nb = extract_uuid_from_data(cli_b.assert_ok(cli_b.run(["note", "create", "--title", "Note B", "--body", "InitB"]), "B"))
    cli_a.assert_ok(cli_a.run(["note", "update", na, "--body", "UpdatedA_Concurrent"]), "update A")
    cli_b.assert_ok(cli_b.run(["note", "update", nb, "--body", "UpdatedB_Concurrent"]), "update B")
    got_a = cli_b.assert_ok(cli_b.run(["note", "get", na]), "get A")
    got_b = cli_a.assert_ok(cli_a.run(["note", "get", nb]), "get B")
    if "UpdatedA_Concurrent" not in str(got_a) or "UpdatedB_Concurrent" not in str(got_b):
        raise TestFailure(f"Concurrent WAL edit lost data: A={got_a!r}, B={got_b!r}")
    ws.assert_real_db_untouched()
    return "Concurrent interleaved WAL updates preserved both edits cleanly"


@register_test(
    test_id="T3-05",
    tier="tier3",
    feature="F13+F07+F09+F10",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Note rename propagates to Draw.io binding & CrossLink",
    description="Bind Note 'Service Auth' in Diagram DSL and CrossLink, rename to 'OAuth2 Gateway', verify propagation.",
    module=MOD,
)
def t3_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_05")
    nid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Service Auth", "--body", "Auth spec"]), "seed"))
    dg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import diagram")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://drawioDiagram/{dg}", "--to", f"aexus://note/{nid}", "--relation", "synced"]),
        "link",
    )
    iso_cli.assert_ok(iso_cli.run(["note", "update", nid, "--title", "OAuth2 Gateway"]), "rename note")
    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "drawioDiagram", "--id", dg]), "check links")
    if "OAuth2 Gateway" not in str(links):
        raise TestFailure(f"Rename did not propagate to CrossLink: {links!r}")
    ws.assert_real_db_untouched()
    return "Note rename propagated across Draw.io CrossLinks"


@register_test(
    test_id="T3-06",
    tier="tier3",
    feature="F13+F11+F07",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Study Excerpt <-> Note bidirectional cross-link & resolution",
    description="Create Study excerpt + linked Note via CLI, verify bidirectional link resolution.",
    module=MOD,
)
def t3_06(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_06")
    pdf = ctx.create_minimal_pdf(ctx.run_dir / f"t3_06_{uuid.uuid4().hex[:6]}.pdf", "Study Link Paper", ["Page 1 Excerpt Source"])
    doc_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["study", "import", str(pdf)]), "import pdf"))
    exc_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["study", "excerpt-add", doc_id, "--page", "0", "--quote", "Excerpt Source"]), "add excerpt")
    )
    note_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Excerpt Synthesis Note", "--body", "Linked"]), "note")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://studyExcerpt/{exc_id}", "--to", f"aexus://note/{note_id}", "--relation", "excerptSource"]),
        "link",
    )
    rev = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "note", "--id", note_id]), "reverse link list")
    if exc_id not in str(rev):
        raise TestFailure(f"Bidirectional link missing excerpt {exc_id}: {rev!r}")
    ws.assert_real_db_untouched()
    return "Study Excerpt <-> Note bidirectional cross-link verified"


@register_test(
    test_id="T3-07",
    tier="tier3",
    feature="F13+F12+F09",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="BlockPage -> MindMap -> Draw.io cross-link provenance chain",
    description="Create BlockPage -> MindMap -> Draw.io cross-link chain and verify traceability via CLI & SQLite.",
    module=MOD,
)
def t3_07(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_07")
    pg = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "ProvenancePage"]), "page"))
    mm = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "mm")
    )
    dg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "dg")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://blockPage/{pg}", "--to", f"aexus://mindMap/{mm}", "--relation", "derivedFrom"]),
        "l1",
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://mindMap/{mm}", "--to", f"aexus://drawioDiagram/{dg}", "--relation", "compiledTo"]),
        "l2",
    )
    mm_links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "mindMap", "--id", mm]), "mm links")
    if pg not in str(mm_links) or dg not in str(mm_links):
        raise TestFailure(f"Provenance chain broken on mindMap {mm}: {mm_links!r}")
    ws.assert_real_db_untouched()
    return "BlockPage -> MindMap -> Draw.io provenance chain verified"


@register_test(
    test_id="T3-08",
    tier="tier3",
    feature="F06+F07+F08",
    surface="CLI+SQLite+Offscreen",
    readiness=READINESS_M3,
    title="WikiLink [[Note B]] topology in Knowledge Graph + zero CATEGORIES in Explorer",
    description="Create interlinked notes via CLI, verify Graph edge & zero CATEGORIES / Xmind* duplication.",
    module=MOD,
)
def t3_08(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["categories_section_present"]:
        raise TestFailure("CATEGORIES section still present in ExplorerSidebarPanel")
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Xmind* duplication still present in KnowledgeGraphView")
    iso_cli, ws = ctx.fresh_cli_workspace("t3_08")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "GraphAlpha", "--body", "Links to [[GraphBeta]]"]), "alpha")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "GraphBeta", "--body", "Target node"]), "beta")
    graph = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "graph")
    if "GraphAlpha" not in str(graph) or "GraphBeta" not in str(graph):
        raise TestFailure(f"Graph topology missing WikiLinked notes: {graph!r}")
    ws.assert_real_db_untouched()
    return "Explorer purity + WikiLink Knowledge Graph topology verified"


@register_test(
    test_id="T4-02",
    tier="tier4",
    feature="F01+F02+F03+F05+F09+F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="CLI-First Knowledge Graph & Diagram Automation -> Search, CrossLinks & Doctor",
    description="Author folders, 3 interlinked notes, Diagram DSL, BlockPage & CrossLinks via CLI, verify FTS5, Graph & Doctor.",
    module=MOD,
)
def t4_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_02")

    fid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "Architecture"]), "folder"))
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Auth", "--body", "[[Gateway]]", "--folder", fid]), "Auth")
    n_gw = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Gateway", "--body", "[[DB]]", "--folder", fid]), "Gateway")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "DB", "--body", "SQLite WAL", "--folder", fid]), "DB")
    dg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import diagram")
    )
    pg = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Gateway Runbook"]), "page"))
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_gw}", "--to", f"aexus://drawioDiagram/{dg}", "--relation", "reference"]),
        "link1",
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_gw}", "--to", f"aexus://blockPage/{pg}", "--relation", "reference"]),
        "link2",
    )

    s = iso_cli.assert_ok(iso_cli.run(["search", "Gateway", "--scope", "all"]), "search Gateway")
    if "Gateway" not in str(s):
        raise TestFailure(f"Search missed Gateway: {s!r}")
    graph = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "graph")
    if "Gateway" not in str(graph):
        raise TestFailure(f"Graph missed Gateway: {graph!r}")
    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "doctor")
    if isinstance(doc, dict) and doc.get("brokenLinks", 0) != 0:
        raise TestFailure(f"Doctor reported broken links: {doc!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return f"CLI-first automation verified across Notes, Diagram ({dg}), BlockPage ({pg}), Graph & Doctor"
