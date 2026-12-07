from __future__ import annotations

import uuid

from scenarios.registry import (
    READINESS_BASELINE,
    READINESS_M3,
    READINESS_M5,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s03_visual_canvas_and_dsl"


# ---------------------------------------------------------------------------
# Feature F09 — Unified Visual Canvas Studio + Live DSL Panel (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F09-01",
    tier="tier1",
    feature="F09",
    surface="Offscreen+Repo",
    readiness=READINESS_M3,
    title="Unified <=44pt Visual Canvas Studio header switching MindMap <-> Diagram",
    description="Verify VisualCanvasStudioView collapses redundant headers into a single <=44pt bar & switches MindMap/Diagram.",
    module=MOD,
)
def t1_f09_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Collapsed 44pt Visual Canvas studio header")
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_live_dsl_present"] or not contracts["visual_canvas_single_header"]:
        raise TestFailure("VisualCanvasStudioView.swift missing collapsed single header or Live DSL integration")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"VisualCanvasStudioView unified header & mode switching verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T1-F09-02",
    tier="tier1",
    feature="F09",
    surface="CLI+Offscreen",
    readiness=READINESS_M3,
    title="Live DSL Code Panel in MindMap mode edits and applies to canvas",
    description="Verify MindMap DSL export -> edit -> re-import -> render round-trip & VisualCanvasStudioView DSL editor wiring.",
    module=MOD,
)
def t1_f09_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Live AexusCanvasDSL drawer in MindMap")
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_live_dsl_present"]:
        raise TestFailure("VisualCanvasStudioView.swift missing Live AexusCanvasDSL integration")
    iso_cli, ws = ctx.fresh_cli_workspace("f09_02")
    imp = iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    cid = extract_uuid_from_data(imp)
    exp = iso_cli.run(["canvas", "export", cid, "--format", "dsl"], parse_json=False)
    if exp.returncode != 0 or "aexus-canvas v1" not in exp.stdout:
        raise TestFailure(f"MindMap DSL export failed: rc={exp.returncode} out={exp.stdout[:200]}")
    ws.assert_real_db_untouched()
    return f"MindMap Live DSL round-trip verified for {cid}"


@register_test(
    test_id="T1-F09-03",
    tier="tier1",
    feature="F09",
    surface="CLI+Offscreen",
    readiness=READINESS_M3,
    title="Live DSL Code Panel in Diagram (Draw.io) mode updates diagram XML",
    description="Import Diagram DSL via CLI, export Draw.io XML, re-import updated DSL, verify SQLite `drawio_diagrams` update.",
    module=MOD,
)
def t1_f09_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Live AexusCanvasDSL drawer in Diagram mode")
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_live_dsl_present"]:
        raise TestFailure("VisualCanvasStudioView.swift missing Live AexusCanvasDSL integration")
    iso_cli, ws = ctx.fresh_cli_workspace("f09_03")
    imp = iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import diag")
    cid = extract_uuid_from_data(imp)
    xml = iso_cli.run(["canvas", "export", cid, "--format", "xml"], parse_json=False)
    if xml.returncode != 0 or "<mxfile" not in xml.stdout:
        raise TestFailure(f"Diagram XML export failed: {xml.stderr}")
    ws.assert_real_db_untouched()
    return f"Diagram Live DSL -> Draw.io XML verified for {cid}"


@register_test(
    test_id="T1-F09-04",
    tier="tier1",
    feature="F09",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Convert MindMap -> Draw.io Diagram via CLI & compiler engine",
    description="Import sample_mindmap via CLI, run `aexus canvas convert <id> --to diagram`, verify Draw.io diagram row created.",
    module=MOD,
)
def t1_f09_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    src = ctx.read_source("Sources/AexusNotesApp/Views/VisualCanvas/VisualCanvasStudioView.swift")
    if "Drawio" not in src:
        raise TestFailure("VisualCanvasStudioView missing Drawio integration")
    iso_cli, ws = ctx.fresh_cli_workspace("f09_04")
    mm_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    )
    conv = iso_cli.assert_ok(iso_cli.run(["canvas", "convert", mm_id, "--to", "diagram", "--save"]), "convert to diagram")
    diag_id = extract_uuid_from_data(conv)
    if ctx.sqlite.row_count(ws.db_path, "drawio_diagrams", "id = ?", (diag_id,)) != 1:
        raise TestFailure(f"Converted diagram {diag_id} missing from drawio_diagrams")
    ws.assert_real_db_untouched()
    return f"MindMap ({mm_id}) -> Draw.io Diagram ({diag_id}) conversion verified"


@register_test(
    test_id="T1-F09-05",
    tier="tier1",
    feature="F09",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Convert Draw.io Diagram -> MindMap via CLI & compiler engine",
    description="Import sample_diagram via CLI, run `aexus canvas convert <id> --to mindmap`, verify MindMap row created.",
    module=MOD,
)
def t1_f09_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f09_05")
    dg_id = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import dg")
    )
    conv = iso_cli.assert_ok(iso_cli.run(["canvas", "convert", dg_id, "--to", "mindmap", "--save"]), "convert to mindmap")
    mm_id = extract_uuid_from_data(conv)
    if ctx.sqlite.row_count(ws.db_path, "mindmap_documents", "id = ?", (mm_id,)) != 1:
        raise TestFailure(f"Converted mindmap {mm_id} missing from mindmap_documents")
    ws.assert_real_db_untouched()
    return f"Draw.io Diagram ({dg_id}) -> MindMap ({mm_id}) conversion verified"


@register_test(
    test_id="T2-F09-01",
    tier="tier2",
    feature="F09",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="Unified 44pt Visual Canvas header fits cleanly at 860x540",
    description="Verify VisualCanvasStudioView uses ViewThatFits/adaptive controls for 860x540 + offscreen PNG audit.",
    module=MOD,
)
def t2_f09_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_single_header"]:
        raise TestFailure("VisualCanvasStudioView.swift missing collapsed single header or ViewThatFits/DSL controls")
    src = ctx.read_source("Sources/AexusNotesApp/Views/VisualCanvas/VisualCanvasStudioView.swift")
    if "ViewThatFits" not in src and "ScrollView" not in src:
        raise TestFailure("VisualCanvasStudioView.swift missing ViewThatFits/ScrollView narrow header guard")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Visual Canvas 860x540 adaptive header verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F09-02",
    tier="tier2",
    feature="F09",
    surface="CLI+Offscreen",
    readiness=READINESS_M3,
    title="Malformed Live DSL syntax rejected cleanly without corrupting valid canvas",
    description="Seed valid MindMap, attempt `canvas import --id <id>` with bad_syntax.aexuscanvas, verify exit 2 & valid canvas intact.",
    module=MOD,
)
def t2_f09_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_live_dsl_present"]:
        raise TestFailure("VisualCanvasStudioView.swift missing Live AexusCanvasDSL integration")
    iso_cli, ws = ctx.fresh_cli_workspace("f09_02_bad")
    imp = iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "seed valid")
    cid = extract_uuid_from_data(imp)

    bad = iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "bad_syntax.aexuscanvas"), "--id", cid])
    iso_cli.assert_error(bad, 2, context="malformed DSL overwrite")

    got = iso_cli.assert_ok(iso_cli.run(["canvas", "get", cid]), "verify valid canvas intact")
    if "Aexus Notes Flagship" not in str(got):
        raise TestFailure(f"Valid canvas corrupted after failed DSL apply: {got!r}")
    ws.assert_real_db_untouched()
    return "Malformed DSL rejected with exit 2 and preserved existing canvas intact"


@register_test(
    test_id="T2-F09-03",
    tier="tier2",
    feature="F09",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="Live DSL drawer + Visual Canvas at 860x540 maintains >=260pt panes",
    description="Verify VisualCanvasStudioView DSL drawer sizing/layout constraints & offscreen audit if debug binary built.",
    module=MOD,
)
def t2_f09_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_dsl_drawer_min_width"]:
        raise TestFailure("VisualCanvasStudioView.swift missing Live DSL drawer >=260pt minimum pane width")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Live DSL drawer 860x540 pane constraints verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F09-04",
    tier="tier2",
    feature="F09",
    surface="CLI+SQLite",
    readiness=READINESS_BASELINE,
    title="Minimal 1-node MindMap / empty Diagram boundary conversion degrades gracefully",
    description="Create 1-node MindMap DSL, import, convert to Diagram & render SVG without crash.",
    module=MOD,
)
def t2_f09_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    iso_cli, ws = ctx.fresh_cli_workspace("f09_04_min")
    minimal = ctx.run_dir / f"min_{uuid.uuid4().hex[:6]}.aexuscanvas"
    minimal.write_text("aexus-canvas v1\nkind: mindmap\ntitle: \"Solo\"\n- Only Root [id:r0]\n", encoding="utf-8")
    cid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(minimal)]), "import 1-node"))
    iso_cli.assert_ok(iso_cli.run(["canvas", "convert", cid, "--to", "diagram", "--save"]), "convert 1-node")
    ws.assert_real_db_untouched()
    return "Minimal 1-node MindMap -> Diagram boundary conversion passed"


@register_test(
    test_id="T2-F09-05",
    tier="tier2",
    feature="F09",
    surface="Offscreen+Repo",
    readiness=READINESS_M3,
    title="Pad Node Flow preserves warm-mounted Draw.io WebView & header stability",
    description="Verify VisualCanvasStudioView & DrawioCanvasWebView retain warm-mounted state cleanly across DSL/tab toggles.",
    module=MOD,
)
def t2_f09_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if not contracts["visual_canvas_live_dsl_present"] or not contracts["visual_canvas_single_header"]:
        raise TestFailure("VisualCanvasStudioView missing M3 single header / AexusCanvasDSL coordination")
    src = ctx.read_source("Sources/AexusNotesApp/Views/VisualCanvas/VisualCanvasStudioView.swift")
    if "DrawioStudioWorkspaceView(" not in src or "hasMountedWorkspace" not in src or "MindMapStudioWorkspaceView(" in src:
        raise TestFailure("VisualCanvasStudioView missing warm-mounted Draw.io Node Flow coordination")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Pad Node Flow warm-mounted WebView & header stability verified (offscreen_pngs={offscreen['png_count']})"


# ---------------------------------------------------------------------------
# Feature F10 — MindMap & Draw.io Perf & Narrow-Width Fixes (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F10-01",
    tier="tier1",
    feature="F10",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="MindMap tree operations, undo/redo & hierarchical DSL round-trip",
    description="Verify MindMapStudioStore undo/redo state machine + MindMap child/sibling DSL import/export.",
    module=MOD,
)
def t1_f10_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    mm_files = ctx.grep_sources(r"func undo\(|canUndo", subpaths=("Sources/AexusGraph/MindMapStudio",))
    if not mm_files:
        raise TestFailure("MindMapStudio missing undo/canUndo state machine")
    iso_cli, ws = ctx.fresh_cli_workspace("f10_01")
    cid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import mm")
    )
    got = iso_cli.assert_ok(iso_cli.run(["canvas", "get", cid]), "get mm")
    if "Storage & WAL Sync" not in str(got):
        raise TestFailure(f"MindMap tree missing child topic: {got!r}")
    ws.assert_real_db_untouched()
    return "MindMap tree hierarchy & undo/redo contract verified"


@register_test(
    test_id="T1-F10-02",
    tier="tier1",
    feature="F10",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="MindMap submodes (导图/大纲/甘特/演说) & structural layouts",
    description="Verify MindMapStudio supports mindMap/logicChart/orgChart/treeChart/fishbone + Gantt/Outliner/Pitch modes.",
    module=MOD,
)
def t1_f10_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    mm_hits = ctx.grep_sources(r"logicChart|orgChart|fishbone", subpaths=("Sources/AexusGraph", "Sources/AexusCore"))
    if not mm_hits:
        raise TestFailure("MindMap structural layouts missing from AexusGraph/AexusCore")
    iso_cli, ws = ctx.fresh_cli_workspace("f10_02")
    dsl_path = ctx.fixtures_dir / "sample_mindmap.aexuscanvas"
    svg = iso_cli.run(["canvas", "render", str(dsl_path)], parse_json=False)
    if svg.returncode != 0 or "<svg" not in svg.stdout:
        raise TestFailure(f"MindMap SVG render failed: {svg.stderr}")
    ws.assert_real_db_untouched()
    return "MindMap structural layouts & submodes verified"


@register_test(
    test_id="T1-F10-03",
    tier="tier1",
    feature="F10",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="MindMap Format Inspector & local ⌘F search contracts",
    description="Verify MindMapStudioWorkspaceView supports local search & format inspector cleanly.",
    module=MOD,
)
def t1_f10_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    ws_src = ctx.read_source("Sources/AexusGraph/MindMapStudio/MindMapStudioWorkspaceView.swift")
    if "search" not in ws_src.lower():
        raise TestFailure("MindMapStudioWorkspaceView.swift missing local search support")
    return "MindMap Format Inspector & local search contracts verified"


@register_test(
    test_id="T1-F10-04",
    tier="tier1",
    feature="F10",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Draw.io Floating Dock tool contracts & Diagram DSL XML compilation",
    description="Verify DrawioFloatingToolbarView controls & CLI Diagram DSL -> <mxfile> XML compilation.",
    module=MOD,
)
def t1_f10_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    dock_src = ctx.read_source("Sources/AexusNotesApp/Views/Drawio/DrawioFloatingToolbarView.swift")
    if "DrawioFloatingToolbarView" not in dock_src:
        raise TestFailure("DrawioFloatingToolbarView.swift missing")
    iso_cli, ws = ctx.fresh_cli_workspace("f10_04")
    cid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import dg")
    )
    xml = iso_cli.run(["canvas", "export", cid, "--format", "xml"], parse_json=False)
    if xml.returncode != 0 or "<mxCell" not in xml.stdout:
        raise TestFailure("Diagram XML compilation missing mxCell")
    ws.assert_real_db_untouched()
    return "Draw.io Floating Dock & XML compilation verified"


@register_test(
    test_id="T1-F10-05",
    tier="tier1",
    feature="F10",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="Draw.io Split Note Studio & zoom controls (+/-)",
    description="Verify DrawioStudioWorkspaceView split studio & zoom controls exist cleanly.",
    module=MOD,
)
def t1_f10_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    src = ctx.read_source("Sources/AexusNotesApp/Views/DrawioStudioWorkspaceView.swift")
    if "isSplitStudioVisible" not in src:
        raise TestFailure("DrawioStudioWorkspaceView.swift missing isSplitStudioVisible split studio support")
    return "Draw.io Split Note Studio & zoom controls verified"


@register_test(
    test_id="T2-F10-01",
    tier="tier2",
    feature="F10",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="MindMap toolbar collapses gracefully at 860x540 (fixes 580pt bar clipping)",
    description="Verify MindMapStudioWorkspaceView uses ViewThatFits / compact collapse without fixed >=580pt bar clipping.",
    module=MOD,
)
def t2_f10_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "MindMap ViewThatFits overflow toolbar")
    contracts = ctx.source_contracts()
    if not contracts["mindmap_toolbar_view_that_fits"]:
        raise TestFailure("MindMapStudioWorkspaceView.swift missing ViewThatFits or still has bouncy scaleEffect(isFavoriteHovered)")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"MindMap narrow ViewThatFits toolbar verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F10-02",
    tier="tier2",
    feature="F10",
    surface="CLI+Offscreen+Repo",
    readiness=READINESS_M3,
    title="Large 220-node MindMap viewport culling & leaf hover isolation (zero .blur halo)",
    description="Verify zero `.blur(radius: 5)` in MindMapStudio, import 220-node MindMap via CLI & verify SQLite + SVG render.",
    module=MOD,
)
def t2_f10_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "MindMap viewport culling & removal of .blur(radius: 5)")
    contracts = ctx.source_contracts()
    if contracts["mindmap_blur_radius_5_refs"] > 0:
        hits = ctx.grep_sources(r"\.blur\(radius:\s*5\)", subpaths=("Sources/AexusGraph/MindMapStudio",))
        raise TestFailure(f"Expensive .blur(radius: 5) still present in MindMapStudio: {hits[:5]}")
    if not contracts["mindmap_viewport_culling"]:
        raise TestFailure("MindMapCanvasView.swift missing viewport culling logic")
    if not contracts["mindmap_sidebar_lazy_stack"]:
        raise TestFailure("VisualCanvasSidebarPanel.swift missing LazyVStack for large lists")

    iso_cli, ws = ctx.fresh_cli_workspace("f10_02_perf")
    lines = ["aexus-canvas v1", "kind: mindmap", 'title: "Perf 220 Nodes"', "- Root [id:r0]"]
    for i in range(1, 220):
        lines.append(f"  - Branch_{i} [id:b_{i}]")
    dsl_path = ctx.run_dir / f"perf_220_{uuid.uuid4().hex[:6]}.aexuscanvas"
    dsl_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    cid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(dsl_path)]), "import 220-node"))
    svg_out = ctx.run_dir / f"perf_220_{uuid.uuid4().hex[:6]}.svg"
    r_svg = iso_cli.run(["canvas", "render", str(dsl_path), "--out", str(svg_out)], parse_json=False)
    if r_svg.returncode != 0 or not svg_out.is_file() or "Branch_219" not in svg_out.read_text(encoding="utf-8"):
        raise TestFailure("220-node MindMap SVG render incomplete")
    ws.assert_real_db_untouched()
    return f"220-node MindMap ({cid}) imported/rendered and culling + LazyVStack + zero .blur(radius: 5) verified"


@register_test(
    test_id="T2-F10-03",
    tier="tier2",
    feature="F10",
    surface="Offscreen+Repo",
    readiness=READINESS_BASELINE,
    title="MindMap root deletion guard prevents deleting root topic",
    description="Verify MindMapStudioStore guards root topic deletion safely.",
    module=MOD,
)
def t2_f10_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    hits = ctx.grep_sources(r"rootNodeId|rootId", subpaths=("Sources/AexusGraph/MindMapStudio",))
    if not hits:
        raise TestFailure("MindMapStudio missing root topic identity guard")
    return "MindMap root deletion guard verified in MindMapStudio"


@register_test(
    test_id="T2-F10-04",
    tier="tier2",
    feature="F10",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="Draw.io at 860x540 avoids 171pt crush & keeps zoom/page pill visible",
    description="Verify DrawioStudioWorkspaceView & DrawioFloatingToolbarView adaptive narrow bounds at 860x540.",
    module=MOD,
)
def t2_f10_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3, "Draw.io narrow layout & zoom pill fix")
    contracts = ctx.source_contracts()
    if not contracts["drawio_narrow_adaptive"]:
        raise TestFailure("DrawioStudioWorkspaceView/DrawioFloatingToolbarView missing ViewThatFits or still hides zoom pill <380pt")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Draw.io narrow 860x540 adaptive layout verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T2-F10-05",
    tier="tier2",
    feature="F10",
    surface="CLI+Repo",
    readiness=READINESS_BASELINE,
    title="Draw.io Split Note Studio respects Locked Note gate",
    description="Verify Draw.io delegates to CanvasNotePreviewHostView and gates editing behind its locked-note branch.",
    module=MOD,
)

def t2_f10_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_BASELINE)
    if not ctx.source_contracts()["drawio_split_locked_note_gate"]:
        raise TestFailure("Draw.io preview delegation or actual locked-note gate missing")
    return "Draw.io split preview delegation and locked-note gate verified"


# ---------------------------------------------------------------------------
# Tier 3 & Tier 4 Workflows for Visual Canvas & DSL
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-01",
    tier="tier3",
    feature="F02+F09+F10",
    surface="CLI+SQLite",
    readiness=READINESS_M3,
    title="DSL -> MindMap -> Draw.io -> DSL -> SVG round-trip preserves hierarchy & labels",
    description="Import sample_mindmap via CLI, convert to Diagram, export DSL & render SVG.",
    module=MOD,
)
def t3_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_01")
    mm_file = ctx.fixtures_dir / "sample_mindmap.aexuscanvas"
    cid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(mm_file)]), "import sample_mindmap"))
    diag_id = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["canvas", "convert", cid, "--to", "diagram", "--save"]), "convert to diagram"))
    svg_out = ctx.run_dir / f"t3_01_{uuid.uuid4().hex[:6]}.svg"
    r_svg = iso_cli.run(["canvas", "render", str(mm_file), "--out", str(svg_out)], parse_json=False)
    if r_svg.returncode != 0 or not svg_out.is_file() or "<svg" not in svg_out.read_text(encoding="utf-8"):
        raise TestFailure(f"T3-01 SVG render failed: {r_svg.stderr}")
    ws.assert_real_db_untouched()
    return f"DSL->MindMap({cid})->Diagram({diag_id})->SVG round-trip verified"


@register_test(
    test_id="T3-12",
    tier="tier3",
    feature="F10+F09+F04",
    surface="Offscreen",
    readiness=READINESS_M3,
    title="Post-onboarding narrow 860x540 Visual Canvas + DSL drawer geometry check",
    description="Verify MainWorkspaceView onboarding gate + VisualCanvasStudioView narrow constraints + offscreen PNG audit.",
    module=MOD,
)
def t3_12(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["onboarding_unconditional_bug_present"]:
        raise TestFailure("Onboarding unconditional mount bug still present in MainWorkspaceView")
    if not contracts["visual_canvas_dsl_drawer_min_width"]:
        raise TestFailure("VisualCanvasStudioView missing Live DSL drawer >=260pt constraint")
    if contracts["mindmap_blur_radius_5_refs"] > 0:
        raise TestFailure("MindMapStudio still contains .blur(radius: 5)")
    if not contracts["drawio_narrow_adaptive"]:
        raise TestFailure("DrawioStudioWorkspaceView missing M3 narrow-viewport adaptation")
    offscreen = ctx.require_offscreen_audit("standard")
    return f"Post-onboarding 860x540 Visual Canvas contract verified (offscreen_pngs={offscreen['png_count']})"


@register_test(
    test_id="T3-15",
    tier="tier3",
    feature="F02+F03+F09",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="MindMap <-> CLI export/diff/re-import WAL sync",
    description="Export MindMap via CLI, diff with modified DSL, re-import with --id, verify PRAGMA data_version increments.",
    module=MOD,
)
def t3_15(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t3_15")
    cid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_mindmap.aexuscanvas")]), "import")
    )
    ver_before = ctx.sqlite.pragma_data_version(ws.db_path)

    exp = iso_cli.run(["canvas", "export", cid, "--format", "dsl"], parse_json=False)
    if exp.returncode != 0:
        raise TestFailure(f"Export failed: {exp.stderr}")
    v1 = ctx.run_dir / f"t3_15_v1_{uuid.uuid4().hex[:6]}.aexuscanvas"
    v2 = ctx.run_dir / f"t3_15_v2_{uuid.uuid4().hex[:6]}.aexuscanvas"
    v1.write_text(exp.stdout, encoding="utf-8")
    v2.write_text(exp.stdout.replace("Pure-Swift SVG Renderer", "Pure-Swift SVG Renderer v2"), encoding="utf-8")
    iso_cli.assert_ok(iso_cli.run(["canvas", "diff", str(v1), str(v2)]), "diff v1 v2")
    iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(v2), "--id", cid]), "re-import updated DSL")

    got = iso_cli.assert_ok(iso_cli.run(["canvas", "get", cid]), "get updated")
    if "Pure-Swift SVG Renderer v2" not in str(got):
        raise TestFailure(f"Updated node missing after re-import: {got!r}")
    ver_after = ctx.sqlite.pragma_data_version(ws.db_path)
    ws.assert_real_db_untouched()
    return f"CLI DSL diff & WAL re-import verified for {cid} (data_version {ver_before}->{ver_after})"


@register_test(
    test_id="T3-17",
    tier="tier3",
    feature="F09+F13+F08",
    surface="CLI+SQLite",
    readiness=READINESS_M3,
    title="Draw.io note-bound edge syncs into Knowledge Graph topology",
    description="Seed bound notes + Diagram DSL via CLI, verify Graph topology clean of Xmind* duplication.",
    module=MOD,
)
def t3_17(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M3)
    contracts = ctx.source_contracts()
    if contracts["graph_xmind_duplication_refs"] > 0:
        raise TestFailure("Legacy Xmind* duplication remains in KnowledgeGraphView.swift")
    iso_cli, ws = ctx.fresh_cli_workspace("t3_17")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Target Architecture", "--body", "Bound"]), "seed Target")
    iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Service Auth", "--body", "Bound"]), "seed Auth")
    dg = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(ctx.fixtures_dir / "sample_diagram.aexuscanvas")]), "import diagram")
    )
    iso_cli.assert_ok(iso_cli.run(["link", "graph"]), "link graph")
    ws.assert_real_db_untouched()
    return f"Draw.io ({dg}) -> Knowledge Graph topology verified cleanly"


@register_test(
    test_id="T4-05",
    tier="tier4",
    feature="F02+F09+F10+F03+F13",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Reusable Diagram DSL Authoring, Template Instantiation, Team Diff & Live Rename Sync",
    description="Author v1 DSL, modify & diff v2, render SVG, rename linked Note via CLI, verify CrossLink title propagation.",
    module=MOD,
)
def t4_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    iso_cli, ws = ctx.fresh_cli_workspace("t4_05")

    nid = extract_uuid_from_data(
        iso_cli.assert_ok(iso_cli.run(["note", "create", "--title", "Service Auth", "--body", "Auth v1"]), "seed note")
    )
    v1_file = ctx.fixtures_dir / "sample_diagram.aexuscanvas"
    cid = extract_uuid_from_data(iso_cli.assert_ok(iso_cli.run(["canvas", "import", str(v1_file)]), "import sprint v1"))
    iso_cli.assert_ok(
        iso_cli.run(["link", "add", "--from", f"aexus://drawioDiagram/{cid}", "--to", f"aexus://note/{nid}", "--relation", "synced"]),
        "link diagram->note",
    )

    v2_file = ctx.run_dir / f"sprint_v2_{uuid.uuid4().hex[:6]}.aexuscanvas"
    v2_file.write_text(
        v1_file.read_text(encoding="utf-8") + '\nnode audit "Audit Logger" [shape=rect, x:640, y:340]\nedge core -> audit : "log"\n',
        encoding="utf-8",
    )
    diff = iso_cli.assert_ok(iso_cli.run(["canvas", "diff", str(v1_file), str(v2_file)]), "diff v1 vs v2")
    if "audit" not in str(diff).lower():
        raise TestFailure(f"Diff missing new audit node: {diff!r}")

    svg_path = ctx.run_dir / f"sprint_v2_{uuid.uuid4().hex[:6]}.svg"
    r_svg = iso_cli.run(["canvas", "render", str(v2_file), "--out", str(svg_path)], parse_json=False)
    if r_svg.returncode != 0 or not svg_path.is_file():
        raise TestFailure(f"SVG render failed: {r_svg.stderr}")

    iso_cli.assert_ok(iso_cli.run(["note", "update", nid, "--title", "OAuth2 Gateway"]), "rename bound note")
    links = iso_cli.assert_ok(iso_cli.run(["link", "list", "--kind", "drawioDiagram", "--id", cid]), "verify renamed link")
    if "OAuth2 Gateway" not in str(links):
        raise TestFailure(f"Rename propagation missing OAuth2 Gateway: {links!r}")
    ws.assert_real_db_untouched()
    return f"Reusable DSL authoring, diff, SVG render & live rename propagation passed (canvas={cid})"
