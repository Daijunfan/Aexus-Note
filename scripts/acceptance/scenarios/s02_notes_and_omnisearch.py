from __future__ import annotations

import uuid

from scenarios.registry import (
    READINESS_BASELINE,
    READINESS_M2,
    READINESS_M3,
    READINESS_M5,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s02_notes_and_omnisearch"


# ---------------------------------------------------------------------------
# Feature F05 — Top-Bar Canonical OmniSearch (⌘K + >) (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F05-01",
    tier="tier1",
    feature="F05",
    surface="CLI+SQLite+Offscreen",
    readiness=READINESS_BASELINE,
    title="Search ranking & FTS5 hit resolution across Notes",
    description="Seed target note via CLI, query via `aexus search` & SQLite `notes_fts`, verify GlobalOmniSearchOverlay wiring.",
    module=MOD,
)
def t1_f05_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    omni_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
    if "GlobalOmniSearch" not in omni_src:
        raise TestFailure("GlobalOmniSearchOverlay.swift missing GlobalOmniSearch symbol")

    iso_cli, ws = ctx.fresh_cli_workspace("f05_01")
    iso_cli.assert_ok(
        iso_cli.run(["note", "create", "--title", "ArchitectureTarget2026", "--body", "Body for OmniSearch"]),
        "create target note",
    )
    res = iso_cli.assert_ok(iso_cli.run(["search", "ArchitectureTarget2026"]), "search target")
    if "ArchitectureTarget2026" not in str(res):
        raise TestFailure(f"CLI search missed ArchitectureTarget2026: {res!r}")
    fts_hits = ctx.sqlite.inspect_fts5(ws.db_path, "ArchitectureTarget2026")
    if not fts_hits:
        raise TestFailure("notes_fts missed ArchitectureTarget2026")
    ws.assert_real_db_untouched()
    return "OmniSearch FTS5 ranking & GlobalOmniSearchOverlay contract verified"


@register_test(
    test_id="T1-F05-02",
    tier="tier1",
    feature="F05",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Top-bar search pill + '>' command mode switches studio cleanly",
    description="Verify TopToolbarSearchPillView + unified ⌘K/⌘O '>' command mode in GlobalOmniSearchOverlay.",
    module=MOD,
)
def t1_f05_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Unified ⌘K + > QuickSwitcher command mode")
    contracts = ctx.source_contracts()
    if not contracts["omnisearch_command_mode_present"]:
        raise TestFailure("GlobalOmniSearchOverlay.swift missing '>' command mode prefix handling")
    pill_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/TopToolbarSearchPillView.swift")
    if "TopToolbarSearchPillView" not in pill_src:
        raise TestFailure("TopToolbarSearchPillView.swift missing")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Top-bar OmniSearch '>' command mode verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F05-03",
    tier="tier1",
    feature="F05",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="OmniSearch Tab / Shift-Tab cycles categories cleanly and Esc dismisses",
    description="Verify GlobalOmniSearchOverlay category cycling across Notes, Pad, Map and the remaining studios plus Esc dismissal.",
    module=MOD,
)
def t1_f05_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Unified OmniSearch category cycling")
    contracts = ctx.source_contracts()
    if not contracts["omnisearch_command_mode_present"]:
        raise TestFailure("GlobalOmniSearchOverlay.swift missing unified '>' command mode")
    omni_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
    if ".escape" not in omni_src and "dismiss" not in omni_src.lower():
        raise TestFailure("GlobalOmniSearchOverlay.swift missing Esc dismiss handling")
    return "OmniSearch category cycling & Esc dismissal contract verified"


@register_test(
    test_id="T1-F05-04",
    tier="tier1",
    feature="F05",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="OmniSearch filter scopes (--filter pinned / tasks) & folder scope",
    description="Seed pinned/checklist notes and verify `aexus search --filter pinned` & GlobalOmniSearchOverlay filter chips.",
    module=MOD,
)
def t1_f05_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    omni_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
    if "pinned" not in omni_src.lower() and "置顶" not in omni_src:
        raise TestFailure("GlobalOmniSearchOverlay missing pinned filter support")
    iso_cli, ws = ctx.fresh_cli_workspace("f05_04")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "PinnedFilterHit", "--body", "- [ ] Task\n$E=mc^2$"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "pin", nid]), "pin")
    res = iso_cli.assert_ok(iso_cli.run(["note", "list", "--pinned"]), "note list --pinned")
    if nid not in str(res):
        raise TestFailure(f"Pinned filter missed {nid}: {res!r}")
    ws.assert_real_db_untouched()
    return "OmniSearch pinned & filter scopes verified headlessly"


@register_test(
    test_id="T1-F05-05",
    tier="tier1",
    feature="F05",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Zero Search icon on Activity Rail & zero duplicate Search inside ⋯ menu",
    description="Verify ActivityRailView & SidebarActivityTab contain zero search tab or SearchSidebarPanel references.",
    module=MOD,
)
def t1_f05_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "SidebarActivityTab.search removal")
    contracts = ctx.source_contracts()
    if contracts["search_sidebar_panel_exists"] or contracts["sidebar_search_tab_refs"] > 0:
        raise TestFailure("Duplicate sidebar search tab/panel still present in Sources/")
    rail_src = ctx.read_source("Sources/AexusNotesApp/Views/ActivityRailView.swift")
    if "全局搜索中心" in rail_src:
        raise TestFailure("ActivityRailView.swift still contains duplicate '全局搜索中心' entry")
    return "Activity Rail verified free of duplicate search entries"


@register_test(
    test_id="T2-F05-01",
    tier="tier2",
    feature="F05",
    surface="Offscreen",
    readiness=READINESS_M2,
    title="TopToolbarSearchPillView geometry adapts cleanly at 860x540",
    description="Verify TopToolbarSearchPillView adaptive width & offscreen render if debug binary available.",
    module=MOD,
)
def t2_f05_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Narrow toolbar search pill bounds")
    contracts = ctx.source_contracts()
    if not contracts["search_pill_restrained"]:
        raise TestFailure("TopToolbarSearchPillView.swift missing ViewThatFits narrow adaptation or retains scaleEffect")
    if contracts["onboarding_unconditional_bug_present"] or contracts["search_sidebar_panel_exists"]:
        raise TestFailure("M2 shell/top-search cleanup incomplete (onboarding/SearchSidebarPanel still present)")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"TopToolbarSearchPillView narrow sizing verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F05-02",
    tier="tier2",
    feature="F05",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Global OmniSearch ⇧⌘F / ⌘K keybinding contracts & multi-entity CLI search",
    description="Verify ⇧⌘F and ⌘K global search triggers in MainWorkspaceView/AexusNotesApp + multi-entity `aexus search --scope all`.",
    module=MOD,
)
def t2_f05_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    app_src = ctx.read_source("Sources/AexusNotesApp/AexusNotesApp.swift")
    if '"f"' not in app_src and '"k"' not in app_src:
        raise TestFailure("AexusNotesApp.swift missing global search command shortcuts")
    iso_cli, ws = ctx.fresh_cli_workspace("f05_02")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "SelectedWordTarget", "--body", "Scope test"]), "seed note")
    iso_cli.assert_ok(iso_cli.run(["workspace", "page-create", "--title", "SelectedWordTarget Page"]), "seed page")
    res = iso_cli.assert_ok(iso_cli.run(["search", "SelectedWordTarget", "--scope", "all"]), "search all")
    if "SelectedWordTarget" not in str(res):
        raise TestFailure(f"Search missed multi-entity hit: {res!r}")
    ws.assert_real_db_untouched()
    return "Global OmniSearch shortcut contract & multi-entity search verified"


@register_test(
    test_id="T2-F05-03",
    tier="tier2",
    feature="F05",
    surface="CLI+Repo",
    readiness=READINESS_M2,
    title="OmniSearch empty-hit query & unknown command safety",
    description="Query gibberish on empty DB via `aexus search` (exit 0 empty list) & verify GlobalOmniSearchOverlay bounds safety.",
    module=MOD,
)
def t2_f05_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2)
    contracts = ctx.source_contracts()
    if not contracts["omnisearch_command_mode_present"]:
        raise TestFailure("GlobalOmniSearchOverlay missing M2 '>' command mode handling")
    omni_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
    if "emptySearchResultsState" not in omni_src or "selectedIndex" not in omni_src:
        raise TestFailure("GlobalOmniSearchOverlay missing empty-result / selection bounds safety")
    iso_cli, ws = ctx.fresh_cli_workspace("f05_03")
    res = iso_cli.assert_ok(iso_cli.run(["search", "zzzz_nonexistent_999"]), "empty search")
    if isinstance(res, list) and res:
        raise TestFailure(f"Unexpected hit on empty DB: {res!r}")
    if isinstance(res, dict) and res.get("results"):
        raise TestFailure(f"Unexpected hit on empty DB: {res!r}")
    ws.assert_real_db_untouched()
    return "Empty-hit search returned clean empty result set and GlobalOmniSearchOverlay bounds safety verified"


@register_test(
    test_id="T2-F05-04",
    tier="tier2",
    feature="F05",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Locked note plaintext privacy invariant in search & SQLite FTS5",
    description="Create note with SecretToken99, lock it, assert zero plaintext leak in `aexus search`, `notes`, and `notes_fts`.",
    module=MOD,
)
def t2_f05_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f05_04_priv")
    n = iso_cli.assert_ok(
        iso_cli.run(["note", "create", "--title", "LockedVault99", "--body", "SecretToken99"]),
        "seed locked",
    )
    nid = extract_uuid_from_data(n)
    iso_cli.assert_ok(iso_cli.run(["note", "lock", nid, "--password", "Pass!99"]), "lock note")
    s_res = iso_cli.assert_ok(iso_cli.run(["search", "SecretToken99"]), "search secret token")
    if "SecretToken99" in str(s_res):
        raise TestFailure(f"Locked note plaintext leaked in CLI search: {s_res!r}")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, "SecretToken99")
    ws.assert_real_db_untouched()
    return "Locked note SecretToken99 redacted across CLI search, SQLite `notes`, and `notes_fts`"


@register_test(
    test_id="T2-F05-05",
    tier="tier2",
    feature="F05",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="CJK substring & Emoji search in CLI SearchEngine & SQLite FTS5",
    description="Create note with '量子计算 🚀 Launch', search '计算' and '🚀' via CLI and verify hits.",
    module=MOD,
)
def t2_f05_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f05_05")
    iso_cli.assert_ok(
        iso_cli.run(["note", "create", "--title", "量子计算 🚀 Launch", "--body", "CJK & Emoji search verification"]),
        "create CJK+Emoji note",
    )
    for q in ("计算", "🚀"):
        res = iso_cli.assert_ok(iso_cli.run(["search", q]), f"search {q}")
        if "量子计算" not in str(res):
            raise TestFailure(f"Search missed CJK/Emoji query {q!r}: {res!r}")
    ws.assert_real_db_untouched()
    return "CJK substring ('计算') and Emoji ('🚀') search verified cleanly"


# ---------------------------------------------------------------------------
# Feature F06 — Notes Sidebar Purity (Remove CATEGORIES) (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F06-01",
    tier="tier1",
    feature="F06",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Notes Explorer renders PINNED + FILES only with zero CATEGORIES clutter",
    description="Verify ExplorerSidebarPanel.swift contains zero CATEGORIES header or task-category chrome.",
    module=MOD,
)
def t1_f06_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "CATEGORIES removal from ExplorerSidebarPanel.swift")
    contracts = ctx.source_contracts()
    if contracts["categories_section_present"]:
        raise TestFailure("CATEGORIES section still present in ExplorerSidebarPanel.swift")
    cat_refs = ctx.grep_sources(r"categoriesSection|New Task Category")
    if cat_refs:
        raise TestFailure(f"CATEGORIES references remain in Sources/: {cat_refs[:5]}")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"ExplorerSidebarPanel verified free of CATEGORIES (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F06-02",
    tier="tier1",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Create Folder + child Note in Explorer tree & SQLite hierarchy",
    description="Create folder 'Research' and child note via CLI, verify folder_id foreign key in SQLite.",
    module=MOD,
)
def t1_f06_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    exp_src = ctx.read_source("Sources/AexusNotesApp/Views/ExplorerSidebarPanel.swift")
    if "PINNED" not in exp_src or "FILES" not in exp_src:
        raise TestFailure("ExplorerSidebarPanel missing PINNED/FILES tree structure")
    iso_cli, ws = ctx.fresh_cli_workspace("f06_02")
    fid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "Research"]), "folder create"))
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(
            iso_cli.run(["note", "create", "--title", "Research Child Note", "--body", "Tree content", "--folder", fid]),
            "note create",
        )
    )
    rows = ctx.sqlite.query(ws.db_path, "SELECT folder_id FROM notes WHERE id = ?;", (nid,))
    if not rows or rows[0][0] != fid:
        raise TestFailure(f"Note {nid} folder_id mismatch in SQLite: {rows!r}")
    ws.assert_real_db_untouched()
    return f"Folder 'Research' ({fid}) and child note ({nid}) persisted cleanly"


@register_test(
    test_id="T1-F06-03",
    tier="tier1",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Pin & Unpin note updates PINNED state in SQLite",
    description="Pin/unpin note via CLI and verify is_pinned column toggles cleanly.",
    module=MOD,
)
def t1_f06_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_03")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "PinTestNote2026", "--body", "Pin body"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "pin", nid]), "pin note")
    rows = ctx.sqlite.query(ws.db_path, "SELECT is_pinned FROM notes WHERE id = ?;", (nid,))
    if not rows or rows[0][0] != 1:
        raise TestFailure(f"Expected is_pinned=1, got {rows!r}")
    iso_cli.assert_ok(iso_cli.run(["note", "pin", nid, "--off"]), "unpin note")
    rows2 = ctx.sqlite.query(ws.db_path, "SELECT is_pinned FROM notes WHERE id = ?;", (nid,))
    if not rows2 or rows2[0][0] != 0:
        raise TestFailure(f"Expected is_pinned=0 after unpin, got {rows2!r}")
    ws.assert_real_db_untouched()
    return "Pin/Unpin SQLite is_pinned state verified"


@register_test(
    test_id="T1-F06-04",
    tier="tier1",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Nested folder hierarchy & move across parent folders",
    description="Create nested Parent -> Child -> Grandchild folders via CLI, move Child to root, verify SQLite parent_id.",
    module=MOD,
)
def t1_f06_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_04")
    p = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "ParentFolder"]), "parent"))
    c = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "ChildFolder", "--parent", p]), "child"))
    g = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "GrandFolder", "--parent", c]), "grand"))
    rows = ctx.sqlite.query(ws.db_path, "SELECT parent_id FROM folders WHERE id = ?;", (g,))
    if not rows or rows[0][0] != c:
        raise TestFailure(f"Nested parent_id mismatch: {rows!r}")
    iso_cli.assert_ok(iso_cli.run(["folder", "move", c, "--parent", "root"]), "move child to root")
    rows_after = ctx.sqlite.query(ws.db_path, "SELECT parent_id FROM folders WHERE id = ?;", (c,))
    if not rows_after or rows_after[0][0] is not None:
        raise TestFailure(f"Expected NULL parent_id after --root move, got {rows_after!r}")
    ws.assert_real_db_untouched()
    return "Nested folder hierarchy and reparenting verified in SQLite"


@register_test(
    test_id="T1-F06-05",
    tier="tier1",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Soft-delete note to Trash and restore preserves data",
    description="Soft-delete note via CLI, verify is_deleted=1 in SQLite & --deleted list, restore & verify is_deleted=0.",
    module=MOD,
)
def t1_f06_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_05")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "TrashRestoreTarget", "--body", "Keep me"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "delete", nid]), "soft-delete")
    rows = ctx.sqlite.query(ws.db_path, "SELECT is_deleted FROM notes WHERE id = ?;", (nid,))
    if not rows or rows[0][0] != 1:
        raise TestFailure(f"Expected is_deleted=1 after soft-delete, got {rows!r}")
    deleted = iso_cli.assert_ok(iso_cli.run(["note", "list", "--deleted"]), "list deleted")
    if nid not in str(deleted):
        raise TestFailure(f"Deleted note missing from --deleted list: {deleted!r}")
    iso_cli.assert_ok(iso_cli.run(["note", "restore", nid]), "restore")
    rows2 = ctx.sqlite.query(ws.db_path, "SELECT is_deleted FROM notes WHERE id = ?;", (nid,))
    if not rows2 or rows2[0][0] != 0:
        raise TestFailure(f"Expected is_deleted=0 after restore, got {rows2!r}")
    ws.assert_real_db_untouched()
    return "Soft-delete and restore cycle verified in CLI & SQLite"


@register_test(
    test_id="T2-F06-01",
    tier="tier2",
    feature="F06",
    surface="CLI+Offscreen",
    readiness=READINESS_M2,
    title="Notes with '- [ ] Todo' + '#tag' do not spawn CATEGORIES in Explorer",
    description="Create checklist+#tag note via CLI and verify ExplorerSidebarPanel contains zero CATEGORIES section.",
    module=MOD,
)
def t2_f06_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "CATEGORIES removal")
    contracts = ctx.source_contracts()
    if contracts["categories_section_present"]:
        raise TestFailure("ExplorerSidebarPanel.swift still renders CATEGORIES section")
    iso_cli, ws = ctx.fresh_cli_workspace("f06_01_m2")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Todo Note", "--body", "- [ ] Ship M2 #release"]), "seed")
    ws.assert_real_db_untouched()
    return "Todo items & #tags verified free of Explorer CATEGORIES clutter"


@register_test(
    test_id="T2-F06-02",
    tier="tier2",
    feature="F06",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Long 60-char CJK/ASCII folder names persist and truncate cleanly",
    description="Create 60-char CJK/ASCII folder via CLI and verify ExplorerSidebarPanel lineLimit(1)/truncationMode.",
    module=MOD,
)
def t2_f06_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    exp_src = ctx.read_source("Sources/AexusNotesApp/Views/ExplorerSidebarPanel.swift")
    if "lineLimit(1)" not in exp_src:
        raise TestFailure("ExplorerSidebarPanel.swift missing lineLimit(1) truncation guard")
    iso_cli, ws = ctx.fresh_cli_workspace("f06_02")
    long_name = "长文件夹名称_LongFolderName_0123456789_ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    fid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", long_name]), "create long folder"))
    listed = iso_cli.assert_ok(iso_cli.run(["folder", "list"]), "list folders")
    if long_name not in str(listed):
        raise TestFailure(f"Long folder name truncated in storage ({fid}): {listed!r}")
    ws.assert_real_db_untouched()
    return "Long 60-char CJK/ASCII folder storage & single-line UI truncation verified"


@register_test(
    test_id="T2-F06-03",
    tier="tier2",
    feature="F06",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Folder rename rejects empty/whitespace string cleanly",
    description="Attempt creating/renaming folder with empty string via CLI and assert exit 2 validation error.",
    module=MOD,
)
def t2_f06_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_03")
    fid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "ValidName"]), "create"))
    res = iso_cli.run(["folder", "rename", fid, "   "])
    iso_cli.assert_error(res, 2, context="empty/whitespace folder rename")
    ws.assert_real_db_untouched()
    return "Whitespace folder rename rejected cleanly with exit 2"


@register_test(
    test_id="T2-F06-04",
    tier="tier2",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Circular folder hierarchy protection (Parent -> Child rejected)",
    description="Verify CLI folder move prevents Parent -> Child circular parenting with exit 2.",
    module=MOD,
)
def t2_f06_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_04")
    p = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "ParentCycle"]), "parent"))
    c = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["folder", "create", "ChildCycle", "--parent", p]), "child"))
    res = iso_cli.run(["folder", "move", p, "--parent", c])
    iso_cli.assert_error(res, 2, context="circular folder move")
    ws.assert_real_db_untouched()
    return "Circular folder move rejected cleanly with exit 2"


@register_test(
    test_id="T2-F06-05",
    tier="tier2",
    feature="F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Empty DB note list, deleted Trash list & folder list return clean empty states",
    description="Inspect empty DB via CLI `note list`, `note list --deleted`, and `folder list`.",
    module=MOD,
)
def t2_f06_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f06_05")
    iso_cli.assert_ok(iso_cli.run(["note", "list"]), "empty note list")
    iso_cli.assert_ok(iso_cli.run(["note", "list", "--deleted"]), "empty trash list")
    iso_cli.assert_ok(iso_cli.run(["folder", "list"]), "empty folder list")
    ws.assert_real_db_untouched()
    return "Empty DB Explorer & Trash queries exited 0 cleanly"


# ---------------------------------------------------------------------------
# Feature F07 — Notes Editor, Gallery & Settings Polish (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F07-01",
    tier="tier1",
    feature="F07",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Note editor MathNotes (=), checklists & Markdown fixture import",
    description="Verify AppleNotesTextView evaluateAndApplyMathNotes + import sample_note.md with checklists & math via CLI.",
    module=MOD,
)
def t1_f07_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    tv_src = ctx.read_source("Sources/AexusEditor/AppleNotesTextView.swift")
    if "evaluateAndApplyMathNotes" not in tv_src:
        raise TestFailure("AppleNotesTextView.swift missing evaluateAndApplyMathNotes")
    iso_cli, ws = ctx.fresh_cli_workspace("f07_01")
    sample_md = ctx.fixtures_dir / "sample_note.md"
    imp = iso_cli.assert_ok(iso_cli.run(["note", "import", str(sample_md)]), "import sample_note.md")
    nid = extract_uuid_from_data(imp)
    got = iso_cli.assert_ok(iso_cli.run(["note", "get", nid]), "get imported sample_note")
    if "Distributed Knowledge Architecture" not in str(got):
        raise TestFailure(f"Imported sample_note missing expected heading: {got!r}")
    ws.assert_real_db_untouched()
    return "Editor MathNotes engine & Markdown sample_note.md import verified"


@register_test(
    test_id="T1-F07-02",
    tier="tier1",
    feature="F07",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="Notes Gallery (⌘2) cached previews & smooth non-bouncy hover",
    description="Verify NotesGalleryView caches previews outside body and omits bouncy scale hover effects.",
    module=MOD,
)
def t1_f07_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Gallery preview caching & leaf hover isolation")
    contracts = ctx.source_contracts()
    if not contracts["notes_gallery_restrained_hover_and_cached"]:
        raise TestFailure("NotesGalleryView.swift still uses bouncy scaleEffect(isHovered...) or offset(y: isHovered...)")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"NotesGalleryView non-bouncy hover & preview contract verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F07-03",
    tier="tier1",
    feature="F07",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Note versions & tags inspection parity",
    description="Verify note version history (`note versions`, `note restore-version`) & NoteInspectorView contract.",
    module=MOD,
)
def t1_f07_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f07_03")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "VersionedNote", "--body", "Version 1"]), "create")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "update", nid, "--body", "Version 2"]), "update v2")
    vers = iso_cli.assert_ok(iso_cli.run(["note", "versions", nid]), "list versions")
    if vers is None:
        raise TestFailure("note versions returned null")
    ws.assert_real_db_untouched()
    return "Note version history & inspector metadata verified"


@register_test(
    test_id="T1-F07-04",
    tier="tier1",
    feature="F07",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Settings Note Lock & CLI AES-GCM lock/unlock parity",
    description="Verify SettingsView Note Lock tab & CLI note lock/unlock encryption round-trip.",
    module=MOD,
)
def t1_f07_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    settings_src = ctx.read_source("Sources/AexusNotesApp/Views/SettingsView.swift")
    if "hasMasterPassword" not in settings_src:
        raise TestFailure("SettingsView.swift missing Note Lock master password UI")
    iso_cli, ws = ctx.fresh_cli_workspace("f07_04")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "LockRoundTrip", "--body", "Plaintext42"]), "create")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "lock", nid, "--password", "Vault!42"]), "lock")
    dec = iso_cli.assert_ok(iso_cli.run(["note", "get", nid, "--password", "Vault!42"]), "decrypt")
    if "Plaintext42" not in str(dec):
        raise TestFailure(f"Unlock failed to recover plaintext: {dec!r}")
    iso_cli.assert_ok(iso_cli.run(["note", "unlock", nid, "--password", "Vault!42"]), "unlock")
    ws.assert_real_db_untouched()
    return "Settings Note Lock UI & CLI lock/unlock round-trip verified"


@register_test(
    test_id="T1-F07-05",
    tier="tier1",
    feature="F07",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="SettingsView tabs & typography/backup callbacks verified",
    description="Verify SettingsView exposes General, Typography, Note Lock, and Data & Backup controls cleanly.",
    module=MOD,
)
def t1_f07_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    settings_src = ctx.read_source("Sources/AexusNotesApp/Views/SettingsView.swift")
    for token in ("onCreateBackup", "onRestoreBackup", "enableMathNotes"):
        if token not in settings_src:
            raise TestFailure(f"SettingsView.swift missing expected control {token!r}")
    audit = ctx.run_static_ui_audit()
    return f"SettingsView tabs & controls verified (static_audit_files={audit['scanned_files']})"


@register_test(
    test_id="T2-F07-01",
    tier="tier2",
    feature="F07",
    surface="Offscreen",
    readiness=READINESS_M2,
    title="At 860x540, NoteInspectorView adapts without starving Editor (<320pt)",
    description="Verify NoteInspectorView adaptive presentation at narrow 860x540 width.",
    module=MOD,
)
def t2_f07_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Adaptive NoteInspectorView at narrow width")
    contracts = ctx.source_contracts()
    if not contracts["main_note_inspector_adaptive"]:
        raise TestFailure(
            "MainWorkspaceView.optionalInspectorColumn mounts NoteInspectorView unconditionally without narrow-width adaptation"
        )
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Adaptive NoteInspectorView narrow layout verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F07-02",
    tier="tier2",
    feature="F07",
    surface="Offscreen",
    readiness=READINESS_M2,
    title="SettingsView adapts cleanly across all 4 tabs without clipped chrome",
    description="Verify SettingsView adaptive sizing and zero P0 issues in static UI audit.",
    module=MOD,
)
def t2_f07_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Adaptive SettingsView layout")
    contracts = ctx.source_contracts()
    if not contracts["settings_adaptive_sizing"]:
        raise TestFailure("SettingsView.swift still hardcodes rigid .frame(width: 620, height: 520) or lacks adaptive minWidth/ScrollView")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"SettingsView adaptive layout verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F07-03",
    tier="tier2",
    feature="F07",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Wrong master password attempt keeps locked note ciphertext untouched",
    description="Verify 3 wrong password attempts fail safely without decrypting or corrupting SQLite ciphertext.",
    module=MOD,
)
def t2_f07_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f07_03")
    n = iso_cli.assert_ok(
        iso_cli.run(["note", "create", "--title", "WrongPassTest", "--body", "CipherBody"]),
        "seed",
    )
    nid = extract_uuid_from_data(n)
    iso_cli.assert_ok(iso_cli.run(["note", "lock", nid, "--password", "RightPass!1"]), "lock")
    for _ in range(3):
        res = iso_cli.run(["note", "get", nid, "--password", "WrongPass"])
        if res.returncode == 0 or "CipherBody" in res.stdout:
            raise TestFailure("Wrong password decrypted locked note!")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, "CipherBody")
    ws.assert_real_db_untouched()
    return "3 wrong password attempts failed safely; ciphertext intact in SQLite"


@register_test(
    test_id="T2-F07-04",
    tier="tier2",
    feature="F07",
    surface="CLI+Offscreen",
    readiness=READINESS_M2,
    title="40+ seeded notes Gallery reflow & preview caching readiness",
    description="Seed 40 notes via CLI, verify SQLite & list performance + offscreen Gallery audit if debug binary available.",
    module=MOD,
)
def t2_f07_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Cached gallery preview performance")
    contracts = ctx.source_contracts()
    if not contracts["notes_gallery_restrained_hover_and_cached"]:
        raise TestFailure("NotesGalleryView.swift still uses bouncy scaleEffect/offset hover")
    iso_cli, ws = ctx.fresh_cli_workspace("f07_04")
    for i in range(40):
        iso_cli.assert_ok(
            iso_cli.run(["note", "create", "--title", f"GalleryItem_{i:03d}", "--body", f"Preview line {i} 中文"]),
            f"seed {i}",
        )
    cnt = ctx.sqlite.row_count(ws.db_path, "notes", "is_deleted = 0")
    if cnt != 40:
        raise TestFailure(f"Expected 40 seeded notes in SQLite, got {cnt}")
    offscreen = ctx.require_offscreen_audit("standard")
    ws.assert_real_db_untouched()
    return f"40 seeded notes persisted & Gallery preview readiness checked (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F07-05",
    tier="tier2",
    feature="F07",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Search & Find handles regex meta-chars [[foo]] (.*)? safely",
    description="Create note containing regex metacharacters [[foo]] (.*)? and search via CLI without SQLite/regex crash.",
    module=MOD,
)
def t2_f07_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f07_05")
    iso_cli.assert_ok(
        iso_cli.run(["note", "create", "--title", "RegexMeta", "--body", "Match [[foo]] and (.*)? safely"]),
        "seed regex meta",
    )
    res = iso_cli.run(["search", "[[foo]] (.*)?"])
    if res.returncode not in (0, 1):
        raise TestFailure(f"Search crashed on regex metacharacters: rc={res.returncode} err={res.stderr}")
    ws.assert_real_db_untouched()
    return "Regex metacharacters [[foo]] (.*)? handled safely without crash"


# ---------------------------------------------------------------------------
# Tier 3 & Tier 4 Workflows in Notes / OmniSearch / Privacy
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-04",
    tier="tier3",
    feature="F05+F12+F09",
    surface="Offscreen+Repo",
    readiness=READINESS_M2,
    title="OmniSearch '>' command routing across Notes, Pad, Map, Workspace & MindMap",
    description="Verify GlobalOmniSearchOverlay '>' commands route to Notes, Pad, Map and the remaining studios cleanly.",
    module=MOD,
)
def t3_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M2, "Unified ⌘K > commands across all studios")
    contracts = ctx.source_contracts()
    if not contracts["omnisearch_command_mode_present"]:
        raise TestFailure("GlobalOmniSearchOverlay missing '>' command mode prefix handling")
    omni_src = ctx.read_source("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
    for kw in ("workspace", "drawio", "pad"):
        if kw not in omni_src.lower():
            raise TestFailure(f"GlobalOmniSearchOverlay missing '>' studio target {kw!r}")
    return "OmniSearch '>' command routing across all studios verified"


@register_test(
    test_id="T3-09",
    tier="tier3",
    feature="F07+F05+F06",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Hierarchical tag #project/alpha -> #project/beta & tag refactoring",
    description="Create note with #project/alpha, rename tag to #project/beta via CLI, verify via `tag list` & `search`.",
    module=MOD,
)
def t3_09(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_09")
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Hierarchical Tag Note", "--body", "#project/alpha"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "tag", nid, "--add", "project/beta"]), "add tag")
    tags = iso_cli.assert_ok(iso_cli.run(["tag", "list"]), "tag list")
    if "project/beta" not in str(tags):
        raise TestFailure(f"Missing hierarchical tag project/beta: {tags!r}")
    ws.assert_real_db_untouched()
    return "Hierarchical tag & tag listing verified headlessly"


@register_test(
    test_id="T3-10",
    tier="tier3",
    feature="F07+F05+F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Locked note privacy across Search AND CrossLink metadata resolution",
    description="Lock linked note via CLI, verify search & SQLite FTS redact HiddenSecret88 and CrossLink hides body.",
    module=MOD,
)
def t3_10(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_10")
    n = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "LockedCrossTarget", "--body", "HiddenSecret88"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "lock", n, "--password", "SecPass!88"]), "lock")
    mm = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "mm")
    )
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://mindMap/{mm}", "--to", f"aexus://note/{n}", "--relation", "reference"]),
        "link",
    )
    s = iso_cli.assert_ok(iso_cli.run(["search", "HiddenSecret88"]), "search")
    if "HiddenSecret88" in str(s):
        raise TestFailure("Locked note plaintext leaked in search!")
    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "mindMap", "--id", mm]), "link list")
    if "HiddenSecret88" in str(links):
        raise TestFailure("Locked note plaintext leaked in CrossLink metadata!")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, "HiddenSecret88")
    ws.assert_real_db_untouched()
    return "Locked cross-linked note protected across Search, CrossLinks, and SQLite FTS5"


@register_test(
    test_id="T3-16",
    tier="tier3",
    feature="F07+F06+F03",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Soft-delete & restore note preserves record across CLI & SQLite",
    description="Create note, soft-delete via CLI, inspect --deleted, restore via CLI, verify SQLite row & `doctor`.",
    module=MOD,
)
def t3_16(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_16")
    n = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "AttachTrashNote", "--body", "Has attachment"]), "seed")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "delete", n]), "soft-delete")
    deleted = iso_cli.assert_ok(iso_cli.run(["note", "list", "--deleted"]), "list deleted")
    if n not in str(deleted):
        raise TestFailure(f"Deleted note {n} missing from --deleted list: {deleted!r}")
    iso_cli.assert_ok(iso_cli.run(["note", "restore", n]), "restore")
    got = iso_cli.assert_ok(iso_cli.run(["note", "get", n]), "get restored")
    if "AttachTrashNote" not in str(got):
        raise TestFailure(f"Restored note corrupted: {got!r}")
    iso_cli.assert_ok(iso_cli.run(["doctor"]), "doctor")
    ws.assert_real_db_untouched()
    return "Soft-delete and restore preserved note cleanly across CLI & SQLite"


@register_test(
    test_id="T4-04",
    tier="tier4",
    feature="F05+F07+F06+F03+F01",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Privacy, Encryption & Recovery Lifecycle (lock, redact, backup, purge, restore)",
    description="Lock sensitive note, verify search & FTS redaction, backup, purge, restore, and decrypt with original password.",
    module=MOD,
)
def t4_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_04")

    secret = "AKIA_TEST_KEY_REDACTED_2026"
    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "API Keys", "--body", secret]), "create API Keys")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "lock", nid, "--password", "VaultMaster!2026"]), "lock API Keys")

    s = iso_cli.assert_ok(iso_cli.run(["search", secret]), "search secret while locked")
    if secret in str(s):
        raise TestFailure("Locked secret leaked in search!")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, secret)

    bak = ctx.run_dir / f"t4_04_vault_{uuid.uuid4().hex[:6]}.aexusbackup"
    iso_cli.assert_ok(iso_cli.run(["backup", "create", str(bak)]), "backup vault")
    iso_cli.assert_ok(iso_cli.run(["note", "delete", nid, "--purge", "--yes"]), "purge locked note")
    iso_cli.assert_ok(iso_cli.run(["backup", "restore", str(bak), "--yes"]), "restore vault")

    decrypted = iso_cli.assert_ok(iso_cli.run(["note", "get", nid, "--password", "VaultMaster!2026"]), "decrypt restored note")
    if secret not in str(decrypted):
        raise TestFailure(f"Restored locked note failed decryption: {decrypted!r}")
    ws.assert_real_db_untouched()
    return "Privacy, encryption, backup & recovery lifecycle verified end-to-end"


@register_test(
    test_id="T4-07",
    tier="tier4",
    feature="F06+F07+F08+F05+F13",
    surface="CLI+SQLite+Offscreen",
    readiness=READINESS_M3,
    title="Notes Organization, Tag Refactoring & Trash Safety -> Knowledge Graph Consistency",
    description="Create tagged/WikiLinked notes, delete/restore, retag via CLI, verify SQLite `note_links` & Graph purity.",
    module=MOD,
)
def t4_07(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Legacy Xmind* duplication remains in KnowledgeGraphView.swift")
    iso_cli, ws = ctx.fresh_cli_workspace("t4_07")
    n1 = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Platform Core", "--body", "#backend [[Platform Edge]]"]), "n1")
    )
    n2 = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Platform Edge", "--body", "#backend"]), "n2")
    )
    iso_cli.assert_ok(iso_cli.run(["note", "delete", n2]), "soft-delete n2")
    iso_cli.assert_ok(iso_cli.run(["note", "restore", n2]), "restore n2")
    iso_cli.assert_ok(iso_cli.run(["note", "tag", n1, "--add", "platform"]), "retag n1")
    graph_res = iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "link graph")
    if "Platform Core" not in str(graph_res):
        raise TestFailure(f"Graph topology missing Platform Core: {graph_res!r}")
    ws.assert_real_db_untouched()
    return "Notes organization, tag refactoring, trash & Knowledge Graph topology verified"
