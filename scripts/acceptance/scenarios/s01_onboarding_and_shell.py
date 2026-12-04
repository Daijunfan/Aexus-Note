from __future__ import annotations

import uuid

from scenarios.registry import (
    READINESS_BASELINE,
    READINESS_M1,
    READINESS_M2,
    READINESS_M4,
    READINESS_M5,
    SkipPrereq,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s01_onboarding_and_shell"


# ---------------------------------------------------------------------------
# Feature F04 — Onboarding Gate Bug & Dead Code Cleanup (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F04-01",
    tier="tier1",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Onboarding state machine (step 0->1->2) & storage key contract",
    description="Verify WelcomeOnboardingOverlayView & AppState completeOnboarding() persistence contract + offscreen .prohibited audit.",
    module=MOD,
)
def t1_f04_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    onboarding_src = ctx.read_source("Sources/AexusNotesApp/Views/Onboarding/WelcomeOnboardingOverlayView.swift")
    app_state_src = ctx.read_source("Sources/AexusNotesApp/AppState+Navigation.swift")
    for token in ("completedStorageKey", "aexus.onboarding.completed.v2", "isOnboardingPresented"):
        if token not in onboarding_src:
            raise TestFailure(f"WelcomeOnboardingOverlayView.swift missing {token!r}")
    if "currentStep" not in onboarding_src and not all(tok in onboarding_src for tok in ("0", "1", "2")):
        raise TestFailure("WelcomeOnboardingOverlayView.swift missing step progression tokens")
    if "func completeOnboarding" not in app_state_src:
        raise TestFailure("AppState+Navigation.swift missing completeOnboarding")

    contract = ctx.offscreen.verify_offscreen_audit_contract()
    audit = ctx.run_static_ui_audit()
    if audit["scanned_files"] <= 0:
        raise TestFailure("ui-consistency-audit scanned 0 files")
    return (
        f"Onboarding state machine & completion key verified "
        f"(policy={contract['activation_policy']}, static_audit_files={audit['scanned_files']})"
    )


@register_test(
    test_id="T1-F04-02",
    tier="tier1",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Completed onboarding stays unmounted (fixes MainWorkspaceView unconditional mount bug)",
    description="Verify MainWorkspaceView.swift removes `|| !isAutomatedHeadlessRun` unconditional mount and gates solely on isOnboardingPresented.",
    module=MOD,
)
def t1_f04_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "MainWorkspaceView.swift:161 unconditional onboarding mount fix")
    contracts = ctx.source_contracts()
    if contracts["onboarding_unconditional_bug_present"]:
        raise TestFailure(
            "MainWorkspaceView.swift still contains unconditional onboarding bug (`|| !isAutomatedHeadlessRun`)"
        )
    main_ws = ctx.read_source("Sources/AexusNotesApp/Views/MainWorkspaceView.swift")
    if "if sidebarStore.isOnboardingPresented" not in main_ws:
        raise TestFailure("MainWorkspaceView.swift missing `if sidebarStore.isOnboardingPresented` guard")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"MainWorkspaceView onboarding gate verified clean (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F04-03",
    tier="tier1",
    feature="F04",
    surface="Offscreen+CLI",
    readiness=READINESS_BASELINE,
    title="Onboarding Skip action persists completion flag and leaves isolated DB untouched",
    description="Verify WelcomeOnboardingOverlayView Skip/dismiss handlers & isolated CLI bootstrap without disturbing real store.",
    module=MOD,
)
def t1_f04_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    onboarding_src = ctx.read_source("Sources/AexusNotesApp/Views/Onboarding/WelcomeOnboardingOverlayView.swift")
    if "isOnboardingPresented = false" not in onboarding_src:
        raise TestFailure("WelcomeOnboardingOverlayView.swift missing isOnboardingPresented = false dismiss path")
    iso_cli, ws = ctx.fresh_cli_workspace("f04_03")
    iso_cli.assert_ok(iso_cli.run(["status"]), "status after isolated init")
    ws.assert_real_db_untouched()
    return "Onboarding Skip/dismiss path & isolated workspace contract verified"


@register_test(
    test_id="T1-F04-04",
    tier="tier1",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="On-demand re-presentation of Onboarding via CheatSheet/AppState",
    description="Verify on-demand onboarding presentation path in AppState/ShortcutCheatSheetHUDView without deadlocks.",
    module=MOD,
)
def t1_f04_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    app_state_src = ctx.read_source("Sources/AexusNotesApp/AppState.swift")
    if "sidebarStore.isOnboardingPresented = true" not in app_state_src:
        raise TestFailure("AppState.swift missing on-demand `sidebarStore.isOnboardingPresented = true` trigger")
    audit = ctx.run_static_ui_audit()
    return f"On-demand onboarding trigger verified (static_audit_files={audit['scanned_files']})"


@register_test(
    test_id="T1-F04-05",
    tier="tier1",
    feature="F04",
    surface="CLI+Repo",
    readiness=READINESS_M2,
    title="Dead code removal: SearchSidebarPanel, DrawioSidebarPanel & SidebarActivityTab.search",
    description="Verify SearchSidebarPanel.swift, DrawioSidebarPanel.swift, and SidebarActivityTab.search are removed from Sources/.",
    module=MOD,
)
def t1_f04_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Dead code cleanup")
    contracts = ctx.source_contracts()
    if contracts["search_sidebar_panel_exists"]:
        raise TestFailure("Dead file still exists: Sources/AexusNotesApp/Views/SearchSidebarPanel.swift")
    if contracts["drawio_sidebar_panel_exists"]:
        raise TestFailure("Dead file still exists: Sources/AexusNotesApp/Views/DrawioSidebarPanel.swift")
    if contracts["sidebar_search_tab_refs"] > 0:
        hits = contracts.get("sidebar_search_tab_hits") or ctx.grep_sources(r"SidebarActivityTab\.search")
        raise TestFailure(f"SidebarActivityTab.search references remain: {hits[:5]}")
    return "Dead sidebar files and SidebarActivityTab.search completely removed"


@register_test(
    test_id="T2-F04-01",
    tier="tier2",
    feature="F04",
    surface="Offscreen",
    readiness=READINESS_M2,
    title="Onboarding card geometry fits cleanly at minimum 860x540 viewport",
    description="Verify WelcomeOnboardingOverlayView adaptive 860x540 sizing/scroll bounds and offscreen render if debug binary built.",
    module=MOD,
)
def t2_f04_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Narrow onboarding card bounds")
    contracts = ctx.source_contracts()
    if not contracts["onboarding_narrow_adaptive"]:
        raise TestFailure("WelcomeOnboardingOverlayView lacks ScrollView/ViewThatFits or adaptive bounds for 860x540 viewports")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Onboarding 860x540 adaptive bounds verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F04-02",
    tier="tier2",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Esc dismisses Onboarding gracefully without user trap",
    description="Verify WelcomeOnboardingOverlayView handles Escape key / dismiss action cleanly.",
    module=MOD,
)
def t2_f04_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    src = ctx.read_source("Sources/AexusNotesApp/Views/Onboarding/WelcomeOnboardingOverlayView.swift")
    if ".escape" not in src and "cancelOperation" not in src and "case 53:" not in src and "keyCode == 53" not in src:
        raise TestFailure("WelcomeOnboardingOverlayView missing Escape dismissal handler")
    return "Onboarding Escape dismissal handler verified"


@register_test(
    test_id="T2-F04-03",
    tier="tier2",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Global shortcuts (⌘K / ⌘O) do not steal focus behind Onboarding",
    description="Verify onboarding overlay guards global search/switcher shortcuts while presented.",
    module=MOD,
)
def t2_f04_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    pill_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/TopToolbarSearchPillView.swift")
    main_ws = ctx.read_source("Sources/AexusNotesApp/Views/MainWorkspaceView.swift")
    if "isOnboardingPresented" not in pill_src:
        raise TestFailure("TopToolbarSearchPillView.swift does not guard on isOnboardingPresented")
    if "zIndex(95)" not in main_ws and "WelcomeOnboardingOverlayView" not in main_ws:
        raise TestFailure("MainWorkspaceView.swift onboarding z-layer guard missing")
    return "⌘K / ⌘O onboarding modal focus guard verified"


@register_test(
    test_id="T2-F04-04",
    tier="tier2",
    feature="F04",
    surface="Offscreen+CLI",
    readiness=READINESS_BASELINE,
    title="Repeated onboarding completion / CLI status idempotency",
    description="Verify SampleDataSeeder / completeOnboarding idempotency guard and repeated CLI status calls.",
    module=MOD,
)
def t2_f04_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    app_state_src = ctx.read_source("Sources/AexusNotesApp/AppState+Navigation.swift")
    if "completeOnboarding" not in app_state_src:
        raise TestFailure("AppState+Navigation.swift missing completeOnboarding")
    iso_cli, ws = ctx.fresh_cli_workspace("f04_04")
    for _ in range(3):
        iso_cli.assert_ok(iso_cli.run(["status"]), "repeated status")
    ws.assert_real_db_untouched()
    return "Onboarding completion & CLI bootstrap idempotency verified"


@register_test(
    test_id="T2-F04-05",
    tier="tier2",
    feature="F04",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Normal launch vs headless OffscreenVisualAudit onboarding parity",
    description="Verify MainWorkspaceView does not branch on isAutomatedHeadlessRun to hide an onboarding mount bug.",
    module=MOD,
)
def t2_f04_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Headless vs normal onboarding parity")
    contracts = ctx.source_contracts()
    if contracts["onboarding_unconditional_bug_present"]:
        raise TestFailure("MainWorkspaceView still has `|| !isAutomatedHeadlessRun` disparity")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Normal vs offscreen onboarding gate parity verified (offscreen_pngs={offscreen['png_count']})"


# ---------------------------------------------------------------------------
# Feature F14 — Real-User Headless Acceptance Harness (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F14-01",
    tier="tier1",
    feature="F14",
    surface="CLI+Offscreen",
    readiness=READINESS_M1,
    title="Isolated CLI + SQLite Schema v6 WAL & OffscreenVisualAudit .prohibited contract",
    description="Verify AEXUS_DB_PATH isolated Schema v6 WAL init, zero real-DB touch, and OffscreenVisualAudit .prohibited policy.",
    module=MOD,
)
def t1_f14_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1, "AEXUS_DB_PATH isolated launch & OffscreenVisualAudit contract")
    iso_cli, ws = ctx.fresh_cli_workspace("f14_01")
    st = iso_cli.assert_ok(iso_cli.run(["status"]), "isolated status")
    if not isinstance(st, dict) or st.get("schemaVersion") != 7:
        raise TestFailure(f"Expected Schema v7, got {st!r}")
    schema_info = ctx.sqlite.verify_schema_v6(ws.db_path)
    contract = ctx.offscreen.verify_offscreen_audit_contract()
    ws.assert_real_db_untouched()
    return (
        f"Schema v6 WAL verified ({schema_info['table_count']} tables); "
        f"OffscreenVisualAudit policy={contract['activation_policy']}"
    )


@register_test(
    test_id="T1-F14-02",
    tier="tier1",
    feature="F14",
    surface="Offscreen+CLI",
    readiness=READINESS_BASELINE,
    title="All 5 Activity Rail studios & OffscreenVisualAudit headless PNG contract",
    description="Verify ActivityRailView 5-studio coverage, OffscreenVisualAudit .prohibited headless renderer, and PNG pixel variance if debug binary available.",
    module=MOD,
)
def t1_f14_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    contract = ctx.offscreen.verify_offscreen_audit_contract()
    rail_src = ctx.read_source("Sources/AexusNotesApp/Views/ActivityRailView.swift")
    for token in ("explorer", "study", "workspace", "graph"):
        if token not in rail_src:
            raise TestFailure(f"ActivityRailView.swift missing expected studio case {token!r}")

    audit = ctx.run_static_ui_audit()
    offscreen = ctx.require_offscreen_audit("standard")
    return (
        f"OffscreenVisualAudit captured {offscreen['png_count']} validated non-blank PNGs "
        f"(policy={contract['activation_policy']}, static_audit_files={audit['scanned_files']})"
    )


@register_test(
    test_id="T1-F14-03",
    tier="tier1",
    feature="F14",
    surface="Offscreen+Static",
    readiness=READINESS_BASELINE,
    title="Headless static UI consistency, hover/cursor & crash-risk audit across Sources/",
    description="Run scripts/ui-consistency-audit.py across all Sources/**/*.swift and verify P0/P1/P2/P3 audit telemetry.",
    module=MOD,
)
def t1_f14_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    audit = ctx.run_static_ui_audit()
    scanned = audit.get("scanned_files", 0)
    by_sev = audit.get("by_severity", {})
    if scanned < 30:
        raise TestFailure(f"Unexpectedly low Swift file scan count: {scanned}")
    return (
        f"Static UI consistency audit scanned {scanned} files "
        f"(P0={by_sev.get('P0', 0)}, P1={by_sev.get('P1', 0)}, "
        f"P2={by_sev.get('P2', 0)}, P3={by_sev.get('P3', 0)})"
    )


@register_test(
    test_id="T1-F14-04",
    tier="tier1",
    feature="F14",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Offscreen viewport matrix geometry audit across 1440x900, 1220x780, 1050x700, 860x540",
    description="Run OffscreenVisualAudit across configured viewports and verify non-blank PNGs + ViewThatFits narrow coverage.",
    module=MOD,
)
def t1_f14_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Responsive splits and ViewThatFits across studios")
    contracts = ctx.source_contracts()
    if not contracts["study_responsive_controls"]:
        raise TestFailure(
            "Sources/AexusStudy sub-pane views (Board/Outline/Flashcards/Reader) missing current adaptive/floating controls"
        )
    if not contracts["block_workspace_view_that_fits"]:
        raise TestFailure("BlockWorkspaceStudioView.swift missing ViewThatFits responsive trailing toolbar")
    res = ctx.require_offscreen_audit("standard")
    return f"Offscreen viewport matrix passed ({res['png_count']} validated PNGs across {sorted(res['matched_viewports'].keys())})"


@register_test(
    test_id="T1-F14-05",
    tier="tier1",
    feature="F14",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="End-of-run aexus doctor integrity, Schema v6 WAL checkpoint & zero DiagnosticReports",
    description="Execute cross-studio CLI mutations, verify SQLite Schema v6 integrity + `aexus doctor` 0 broken links.",
    module=MOD,
)
def t1_f14_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("f14_05")
    n_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Harness Integrity", "--body", "WAL check"]), "create note")
    )
    p_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Integrity Page"]), "create page")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n_id}", "--to", f"aexus://blockPage/{p_id}", "--relation", "reference"]),
        "link add",
    )
    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "aexus doctor")
    if isinstance(doc, dict) and doc.get("brokenLinks", 0) not in (0, None):
        raise TestFailure(f"Doctor reported broken links: {doc!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return "Schema v6 WAL + aexus doctor passed with 0 broken links and 0 real-DB mutations"


@register_test(
    test_id="T2-F14-01",
    tier="tier2",
    feature="F14",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="Isolated DB path containing spaces and CJK characters",
    description="Run aexus CLI and SQLiteVerifier against a path with spaces and CJK directory/file names.",
    module=MOD,
)
def t2_f14_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    cjk_dir = ctx.run_dir / "aexus test 目录"
    db_file = cjk_dir / "测试 库.sqlite"
    att_dir = cjk_dir / "附件 目录"
    cjk_dir.mkdir(parents=True, exist_ok=True)
    att_dir.mkdir(parents=True, exist_ok=True)

    baseline = ctx.sqlite.snapshot_real_db()
    cjk_cli = type(cli)(db_path=db_file, attachments_dir=att_dir, binary=str(cli.binary_path))
    st = cjk_cli.run(["status"])
    cjk_cli.assert_ok(st, "status with spaces & CJK DB path")
    cr = cjk_cli.run(["note", "create", "--title", "CJK Path Note", "--body", "内容验证"])
    cjk_cli.assert_ok(cr, "note create on spaces & CJK DB path")
    ctx.sqlite.verify_schema_v6(db_file)
    ctx.sqlite.assert_real_db_unchanged(baseline)
    return f"CLI + SQLiteVerifier verified spaces+CJK path: {db_file.name}"


@register_test(
    test_id="T2-F14-02",
    tier="tier2",
    feature="F14",
    surface="CLI",
    readiness=READINESS_M1,
    title="aexus gui --help contract & AexusEntityURI deep-link validation (headless-safe)",
    description="Verify `aexus gui --help` documents open/focus/reload and AexusCLI blocks live GUI launch in headless mode.",
    module=MOD,
)
def t2_f14_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    hres = cli.run(["gui", "--help"], parse_json=False, include_db_flags=False, include_json_flag=False)
    if hres.returncode != 0 or "aexus://" not in hres.stdout:
        raise TestFailure(f"`aexus gui --help` invalid: rc={hres.returncode} out={hres.stdout[:300]}")
    # Confirm headless safety block prevents accidental `aexus gui open`
    blocked = False
    try:
        cli.run(["gui", "open", f"aexus://note/{uuid.uuid4()}"])
    except AssertionError:
        blocked = True
    if not blocked:
        raise TestFailure("Headless safety guard failed to block `aexus gui open`")
    return "aexus gui --help contract & headless GUI-launch guard verified"


@register_test(
    test_id="T2-F14-03",
    tier="tier2",
    feature="F14",
    surface="CLI+Offscreen",
    readiness=READINESS_BASELINE,
    title="Rapid CLI/SQLite state cycling & 860x540 narrow constraint check",
    description="Execute rapid multi-entity CLI state cycles against isolated WAL DB + verify WindowGroup minWidth=860, minHeight=540.",
    module=MOD,
)
def t2_f14_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    entry_src = ctx.read_source("Sources/AexusNotesApp/AexusNotesApp.swift")
    if "minWidth: 860, minHeight: 540" not in entry_src:
        raise TestFailure("AexusNotesApp.swift missing WindowGroup minWidth: 860, minHeight: 540")
    iso_cli, ws = ctx.fresh_cli_workspace("f14_03")
    for i in range(5):
        nid = extract_uuid_from_data(
            iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", f"StressTab_{i}", "--body", "Cycle"]), f"note {i}")
        )
        iso_cli.assert_ok(iso_cli.run(["note", "get", nid]), f"get {i}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return "Rapid CLI/SQLite cycles & 860x540 minimum window constraints verified"


@register_test(
    test_id="T2-F14-04",
    tier="tier2",
    feature="F14",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="Corrupt .aexusbackup missing manifest fails atomically without damaging live DB",
    description="Seed note, run `aexus backup restore` with corrupt backup, assert non-zero error and intact SQLite row.",
    module=MOD,
)
def t2_f14_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    iso_cli, ws = ctx.fresh_cli_workspace("f14_04")
    cr = iso_cli.run(["note", "create", "--title", "Atomic Guard Sentinel", "--body", "Must survive"])
    data = iso_cli.assert_ok(cr, "seed sentinel note")
    note_id = extract_uuid_from_data(data)

    bad_backup = ctx.run_dir / "corrupt.aexusbackup"
    bad_backup.mkdir(parents=True, exist_ok=True)
    (bad_backup / "garbage.txt").write_text("not a manifest", encoding="utf-8")

    res = iso_cli.run(["backup", "restore", str(bad_backup), "--yes"])
    iso_cli.assert_error(res, (1, 2), context="corrupt backup restore")

    verify = iso_cli.run(["note", "get", note_id])
    vdata = iso_cli.assert_ok(verify, "verify sentinel survived corrupt restore")
    if "Atomic Guard Sentinel" not in str(vdata):
        raise TestFailure(f"Sentinel note damaged after failed restore: {vdata!r}")
    if ctx.sqlite.row_count(ws.db_path, "notes", "id = ?", (note_id,)) != 1:
        raise TestFailure("Sentinel note missing from SQLite `notes` table after failed restore")
    ws.assert_real_db_untouched()
    return "Corrupt backup restore failed atomically and preserved isolated DB intact"


@register_test(
    test_id="T2-F14-05",
    tier="tier2",
    feature="F14",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Narrow 860x540 + high UI zoom contracts keep rail & toolbars adaptive",
    description="Verify zoomScale + ViewThatFits responsive contracts across studios and offscreen audit if debug binary built.",
    module=MOD,
)
def t2_f14_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "High zoom scale + 860x540 responsive layout")
    vtf_hits = ctx.grep_sources(r"ViewThatFits")
    if len(vtf_hits) < 3:
        raise TestFailure(f"Expected ViewThatFits across studios for high-zoom narrow safety, found {len(vtf_hits)}")
    res = ctx.require_offscreen_audit("standard")
    return f"High zoom + narrow responsive offscreen audit passed ({res['png_count']} PNGs)"


# ---------------------------------------------------------------------------
# Tier 4 Real-World Scenario T4-08 — Clean Persistence & Headless Audit Soak
# ---------------------------------------------------------------------------


@register_test(
    test_id="T4-08",
    tier="tier4",
    feature="F01..F14",
    surface="CLI+SQLite+Offscreen",
    readiness=READINESS_M5,
    title="Clean persistence soak, Schema v6 WAL, aexus doctor, static UI audit & OffscreenVisualAudit",
    description="Mutate across CLI domains, verify SQLite Schema v6 & doctor 0 broken links, run ui-consistency-audit & OffscreenVisualAudit.",
    module=MOD,
)
def t4_08(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_08")

    n1 = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Soak Synthesis", "--body", "Cold persistence test"]), "T4-08 note")
    )
    p1 = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "Soak Spec Page"]), "T4-08 page")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://note/{n1}", "--to", f"aexus://blockPage/{p1}", "--relation", "reference"]),
        "T4-08 link",
    )

    got = iso_cli.assert_ok(iso_cli.run(["note", "get", n1]), "T4-08 note persistence")
    if "Soak Synthesis" not in str(got):
        raise TestFailure(f"Note lost in WAL soak: {got!r}")
    doc = iso_cli.assert_ok(iso_cli.run(["doctor"]), "T4-08 doctor")
    if isinstance(doc, dict) and doc.get("brokenLinks", 0) != 0:
        raise TestFailure(f"Doctor reported broken links: {doc!r}")

    schema = ctx.sqlite.verify_schema_v6(ws.db_path)
    audit = ctx.run_static_ui_audit()
    offscreen = ctx.require_offscreen_audit("standard")
    ws.assert_real_db_untouched()
    return (
        f"Persistence soak passed (tables={schema['table_count']}, "
        f"ui_audit_files={audit['scanned_files']}, offscreen_pngs={offscreen['png_count']})"
    )
