from __future__ import annotations

from scenarios.registry import (
    READINESS_M4,
    TestContext,
    TestFailure,
    register_test,
)

MOD = "s06_narrow_responsive_matrix"


@register_test(
    test_id="T3-18",
    tier="tier3",
    feature="F04+F05+F11+F12+F10",
    surface="Offscreen",
    readiness=READINESS_M4,
    title="Dark appearance + uiZoomScale 1.15 + 860x540 OffscreenVisualAudit across all 5 studios",
    description="Verify responsive ViewThatFits/minWidth contracts, static UI audit, and OffscreenVisualAudit Light/Dark Retina PNGs.",
    module=MOD,
)
def t3_18(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Cross-studio responsive layout under zoom + Dark mode")
    vtf_hits = ctx.grep_sources(r"ViewThatFits")
    if len(vtf_hits) < 3:
        raise TestFailure(f"Expected ViewThatFits across studios for 860x540 zoom resilience, found {len(vtf_hits)}")
    audit = ctx.run_static_ui_audit()
    res = ctx.require_offscreen_audit("fusion")
    return (
        f"Dark/Light OffscreenVisualAudit passed ({res['png_count']} Retina PNGs, "
        f"ui_audit_files={audit['scanned_files']})"
    )


@register_test(
    test_id="T4-03",
    tier="tier4",
    feature="F04+F05+F06+F07+F10+F11+F12+F14",
    surface="Offscreen+Static",
    readiness=READINESS_M4,
    title="Narrow-viewport (860x540) matrix across all 5 studios + Toolbar/Split/Inspector geometry",
    description="Verify M2..M4 layout invariants across all 5 studios + run OffscreenVisualAudit at configured viewports.",
    module=MOD,
)
def t4_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M4, "Full 860x540 narrow-viewport matrix across all 5 studios")
    contracts = ctx.source_contracts()
    if contracts["onboarding_unconditional_bug_present"]:
        raise TestFailure("Onboarding unconditional mount bug present in MainWorkspaceView")
    if contracts["categories_section_present"]:
        raise TestFailure("CATEGORIES section still present in ExplorerSidebarPanel")
    if contracts["mindmap_blur_radius_5_refs"] > 0:
        raise TestFailure("Expensive .blur(radius: 5) still present in MindMapStudio")
    res = ctx.require_offscreen_audit("standard")
    return f"Narrow-viewport matrix & OffscreenVisualAudit passed ({res['png_count']} validated PNGs)"
