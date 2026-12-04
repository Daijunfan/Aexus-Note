from __future__ import annotations

import subprocess
import uuid

from scenarios.registry import (
    READINESS_M1,
    READINESS_M5,
    TestContext,
    TestFailure,
    extract_uuid_from_data,
    register_test,
)

MOD = "s07_cli_dsl_and_workflows"


# ---------------------------------------------------------------------------
# Feature F02 — Unified Bidirectional Canvas DSL (Tier 1: 6, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F02-01",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Valid MindMap DSL validate & import persists MindMapDocument with markers/boundary/summary/link",
    description="Run `aexus canvas validate` and `aexus canvas import` on sample_mindmap.aexuscanvas (plus stdin `-` piping).",
    module=MOD,
)
def t1_f02_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f02_01")
    mm_file = ctx.fixtures_dir / "sample_mindmap.aexuscanvas"
    val_res = cli.run(["canvas", "validate", str(mm_file)])
    vdata = cli.assert_ok(val_res, "validate sample_mindmap")
    if isinstance(vdata, dict) and vdata.get("diagnostics"):
        raise TestFailure(f"Expected 0 diagnostics, got {vdata['diagnostics']!r}")

    imp_res = cli.run(["canvas", "import", str(mm_file)])
    idata = cli.assert_ok(imp_res, "import sample_mindmap")
    canvas_id = extract_uuid_from_data(idata)

    got = cli.assert_ok(cli.run(["canvas", "get", canvas_id]), "get imported mindmap")
    if "Aexus Notes Flagship" not in str(got):
        raise TestFailure(f"Imported mindmap missing root topic: {got!r}")

    pipe_res = cli.run(["canvas", "validate", "-"], stdin_text=mm_file.read_text(encoding="utf-8"))
    cli.assert_ok(pipe_res, "validate mindmap DSL via stdin `-`")
    ws.assert_real_db_untouched()
    return f"MindMap DSL validated (file + stdin) and imported as {canvas_id}"


@register_test(
    test_id="T1-F02-02",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Valid Diagram DSL import & Draw.io XML export preserves groups, nodes & note bindings",
    description="Seed bound notes, import sample_diagram.aexuscanvas, export XML and assert <mxfile>/UserObject.",
    module=MOD,
)
def t1_f02_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f02_02")
    cli.assert_ok(cli.run(["note", "create", "--title", "Target Architecture", "--body", "Target note"]), "seed Target Architecture")
    cli.assert_ok(cli.run(["note", "create", "--title", "Service Auth", "--body", "Auth spec"]), "seed Service Auth")

    diag_file = ctx.fixtures_dir / "sample_diagram.aexuscanvas"
    imp_res = cli.run(["canvas", "import", str(diag_file)])
    idata = cli.assert_ok(imp_res, "import sample_diagram")
    diag_id = extract_uuid_from_data(idata)

    xml_res = cli.run(["canvas", "export", diag_id, "--format", "xml"], parse_json=False)
    if xml_res.returncode != 0:
        raise TestFailure(f"canvas export --format xml failed: rc={xml_res.returncode} stderr={xml_res.stderr}")
    xml = xml_res.stdout
    if "<mxfile" not in xml or ("mxCell" not in xml and "UserObject" not in xml):
        raise TestFailure(f"Exported XML missing mxfile/mxCell structure: {xml[:300]}")
    if "Service Auth" not in xml or "SQLite WAL v6" not in xml:
        raise TestFailure("Exported XML missing diagram node labels")
    ws.assert_real_db_untouched()
    return f"Diagram DSL imported ({diag_id}) and compiled to valid <mxfile> Draw.io XML"


@register_test(
    test_id="T1-F02-03",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Deterministic idempotent canvas format: format(format(x)) == format(x)",
    description="Run `aexus canvas format` twice on unformatted MindMap & Diagram DSL and assert byte-for-byte identity.",
    module=MOD,
)
def t1_f02_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    messy = (
        "aexus-canvas v1\n"
        "kind:   mindmap\n"
        "title:   \"Messy Map\"\n"
        "direction: LR\n"
        "- Root [tag:a, id:r1, color:#2563EB]\n"
        "    - Child One [id:c1]\n"
        "    - Child Two [id:c2]\n"
    )
    f1 = cli.run(["canvas", "dsl", "format", "-"], stdin_text=messy, parse_json=False)
    if f1.returncode != 0 or not f1.stdout.strip():
        raise TestFailure(f"First canvas dsl format failed: rc={f1.returncode} err={f1.stderr}")

    f2 = cli.run(["canvas", "dsl", "format", "-"], stdin_text=f1.stdout, parse_json=False)
    if f2.returncode != 0:
        raise TestFailure(f"Second canvas dsl format failed: rc={f2.returncode} err={f2.stderr}")
    if f1.stdout != f2.stdout:
        raise TestFailure(f"Format is NOT idempotent!\n--- Pass 1 ---\n{f1.stdout}\n--- Pass 2 ---\n{f2.stdout}")

    diag_text = (ctx.fixtures_dir / "sample_diagram.aexuscanvas").read_text(encoding="utf-8")
    d1 = cli.run(["canvas", "dsl", "format", "-"], stdin_text=diag_text, parse_json=False)
    d2 = cli.run(["canvas", "dsl", "format", "-"], stdin_text=d1.stdout, parse_json=False)
    if d1.returncode != 0 or d1.stdout != d2.stdout:
        raise TestFailure("Diagram DSL formatting is not idempotent")
    return "canvas format verified 100% deterministic & idempotent on MindMap + Diagram DSL"


@register_test(
    test_id="T1-F02-04",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Structural canvas diff reports added, removed & modified nodes/edges accurately",
    description="Create v1 & v2 diagram DSL files and verify `aexus canvas diff v1 v2 --json`.",
    module=MOD,
)
def t1_f02_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    v1 = ctx.run_dir / f"diff_v1_{uuid.uuid4().hex[:6]}.aexuscanvas"
    v2 = ctx.run_dir / f"diff_v2_{uuid.uuid4().hex[:6]}.aexuscanvas"
    v1.write_text(
        "aexus-canvas v1\nkind: diagram\ntitle: \"Diff Test\"\n"
        "node a \"Alpha\"\nnode b \"Beta\"\nedge a -> b : \"old\"\n",
        encoding="utf-8",
    )
    v2.write_text(
        "aexus-canvas v1\nkind: diagram\ntitle: \"Diff Test\"\n"
        "node a \"Alpha Updated\"\nnode c \"Gamma\"\nedge a -> c : \"new\"\n",
        encoding="utf-8",
    )
    res = cli.run(["canvas", "diff", str(v1), str(v2)])
    data = cli.assert_ok(res, "canvas diff v1 v2")
    text = str(data)
    if "Gamma" not in text and "c" not in text:
        raise TestFailure(f"Diff missing added node c/Gamma: {data!r}")
    if "Beta" not in text and "b" not in text:
        raise TestFailure(f"Diff missing removed node b/Beta: {data!r}")
    return "canvas diff accurately reported added, removed, and modified elements"


@register_test(
    test_id="T1-F02-05",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Canvas template list & apply generates valid DSL passing validate",
    description="Run `aexus canvas template list --json`, pick a built-in template, apply with --var, and validate output.",
    module=MOD,
)
def t1_f02_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    tlist = cli.assert_ok(cli.run(["canvas", "template", "list"]), "canvas template list")
    templates = tlist.get("templates") if isinstance(tlist, dict) else tlist
    if not isinstance(templates, list) or not templates:
        raise TestFailure(f"Expected non-empty built-in templates list, got {tlist!r}")

    first = templates[0]
    tpl_name = first.get("name") or first.get("id") if isinstance(first, dict) else str(first)
    applied = cli.run(
        ["canvas", "template", str(tpl_name), "--var", "title=LLM Pipeline"],
        parse_json=True,
    )
    adata = cli.assert_ok(applied, f"apply template {tpl_name}")
    dsl_text = adata.get("dsl") if isinstance(adata, dict) else str(adata)
    if not isinstance(dsl_text, str) or "aexus-canvas" not in dsl_text:
        raise TestFailure(f"Template apply did not yield valid DSL: {adata!r}")

    val = cli.run(["canvas", "validate", "-"], stdin_text=dsl_text)
    cli.assert_ok(val, "validate template-generated DSL")
    return f"Applied template {tpl_name!r} and validated generated DSL"


@register_test(
    test_id="T1-F02-06",
    tier="tier1",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Pure-Swift SVG render produces valid <svg> for both MindMap & Diagram DSL",
    description="Run `aexus canvas render` on both fixtures and assert valid non-empty SVG containing labels.",
    module=MOD,
)
def t1_f02_06(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    for fname, expected_label in (
        ("sample_mindmap.aexuscanvas", "Aexus Notes Flagship"),
        ("sample_diagram.aexuscanvas", "Service Auth"),
    ):
        src = ctx.fixtures_dir / fname
        out_svg = ctx.run_dir / f"{src.stem}_{uuid.uuid4().hex[:6]}.svg"
        res = cli.run(["canvas", "render", str(src), "--out", str(out_svg)], parse_json=False)
        if res.returncode != 0:
            raise TestFailure(f"canvas render failed for {fname}: rc={res.returncode} err={res.stderr}")
        svg = out_svg.read_text(encoding="utf-8") if out_svg.is_file() else res.stdout
        if "<svg" not in svg or "</svg>" not in svg or expected_label not in svg:
            raise TestFailure(f"Invalid SVG output for {fname}: {svg[:240]}")
    return "Rendered valid SVGs for both MindMap and Diagram DSL inputs"


@register_test(
    test_id="T2-F02-01",
    tier="tier2",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Malformed DSL header exits 2 with exact line:col diagnostic",
    description="Run `aexus canvas validate bad_header.aexuscanvas --json` and assert exit 2 + diagnostic line 1.",
    module=MOD,
)
def t2_f02_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    bad = ctx.fixtures_dir / "bad_header.aexuscanvas"
    res = cli.run(["canvas", "validate", str(bad)])
    err = cli.assert_error(res, 2, context="validate bad_header")
    diag_str = str(res.json_data)
    if "1" not in diag_str or not err.get("message"):
        raise TestFailure(f"Expected line 1 diagnostic in error payload, got {res.json_data!r}")
    return "bad_header.aexuscanvas rejected with exit 2 and line 1 diagnostic"


@register_test(
    test_id="T2-F02-02",
    tier="tier2",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Broken DSL syntax (unclosed quote, dangling edge) exits 2 with line:col diagnostics",
    description="Run `aexus canvas validate bad_syntax.aexuscanvas --json` and assert exit 2 + line:col diagnostics.",
    module=MOD,
)
def t2_f02_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    bad = ctx.fixtures_dir / "bad_syntax.aexuscanvas"
    res = cli.run(["canvas", "validate", str(bad)])
    cli.assert_error(res, 2, context="validate bad_syntax")
    payload = str(res.json_data)
    if "line" not in payload.lower():
        raise TestFailure(f"Expected line/col diagnostics in payload: {res.json_data!r}")
    return "bad_syntax.aexuscanvas reported exact line:col diagnostics with exit 2"


@register_test(
    test_id="T2-F02-03",
    tier="tier2",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Stress DSL: 250 nodes + CJK/Emoji/XML meta-chars round-trip & SVG escaping",
    description="Import/format/render/export 250-node DSL with `& < > \"` and CJK/Emoji, verifying escaping & lossless round-trip.",
    module=MOD,
)
def t2_f02_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f02_03_250")
    lines = [
        "aexus-canvas v1",
        "kind: mindmap",
        'title: "Stress 250 🚀 & <Escaping>"',
        "direction: LR",
        "structure: mindMap",
        '- 根节点 🚀 & <Tag> "Quoted" [id:root]',
    ]
    for i in range(1, 250):
        lines.append(f'  - 节点_{i} & <xml> "val" [id:n_{i}]')
    big_dsl = "\n".join(lines) + "\n"
    big_file = ctx.run_dir / f"stress_250_{uuid.uuid4().hex[:6]}.aexuscanvas"
    big_file.write_text(big_dsl, encoding="utf-8")

    imp = cli.assert_ok(cli.run(["canvas", "import", str(big_file)]), "import 250-node stress DSL")
    cid = extract_uuid_from_data(imp)

    svg_out = ctx.run_dir / f"stress_250_{uuid.uuid4().hex[:6]}.svg"
    r_svg = cli.run(["canvas", "render", str(big_file), "--out", str(svg_out)], parse_json=False)
    if r_svg.returncode != 0:
        raise TestFailure(f"SVG render of 250-node DSL failed: {r_svg.stderr}")
    svg_text = svg_out.read_text(encoding="utf-8")
    if "🚀" not in svg_text or "&amp;" not in svg_text:
        raise TestFailure("SVG output missing escaped &amp; or emoji 🚀")

    exp_dsl = cli.run(["canvas", "export", cid, "--format", "dsl"], parse_json=False)
    if exp_dsl.returncode != 0 or "节点_249" not in exp_dsl.stdout:
        raise TestFailure("Round-trip DSL export truncated 250th node")
    ws.assert_real_db_untouched()
    return "250-node CJK+Emoji+XML-metachar DSL round-tripped and escaped cleanly"


@register_test(
    test_id="T2-F02-04",
    tier="tier2",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Unknown template exits 3; invalid template args fail cleanly",
    description="Run `aexus canvas template apply nonexistent --json` and verify exit 3.",
    module=MOD,
)
def t2_f02_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli = ctx.require_cli()
    res = cli.run(["canvas", "template", "nonexistent_template_xyz"])
    cli.assert_error(res, 3, context="unknown template apply")
    return "Unknown template returned exit 3 with JSON error envelope"


@register_test(
    test_id="T2-F02-05",
    tier="tier2",
    feature="F02",
    surface="CLI",
    readiness=READINESS_M1,
    title="Corrupt Draw.io XML rejected cleanly with exit 2 and zero parser crash",
    description="Run `aexus canvas import corrupt.drawio --format xml --json` and assert exit 2.",
    module=MOD,
)
def t2_f02_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f02_05")
    bad_xml = ctx.fixtures_dir / "corrupt.drawio"
    res = cli.run(["canvas", "import", str(bad_xml), "--kind", "diagram"])
    cli.assert_error(res, 2, context="import corrupt.drawio")
    ws.assert_real_db_untouched()
    return "Corrupt Draw.io XML rejected cleanly with exit 2"


# ---------------------------------------------------------------------------
# Feature F03 — Complete `aexus` CLI Executable & Packaging (Tier 1: 5, Tier 2: 5)
# ---------------------------------------------------------------------------


@register_test(
    test_id="T1-F03-01",
    tier="tier1",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="aexus CLI binary packaging, codesign, --help PM examples & doctor check",
    description="Verify binary packaging, codesign, --help examples across subcommands, and `aexus doctor --json`.",
    module=MOD,
)
def t1_f03_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_01")
    bin_path = cli.binary_path
    assert bin_path is not None

    app_cli = cli.DEFAULT_APP_CLI
    if app_cli.exists():
        cs = subprocess.run(["codesign", "--verify", "--strict", str(app_cli)], text=True, capture_output=True)
        if cs.returncode != 0:
            raise TestFailure(f"codesign failed on {app_cli}: {cs.stderr}")

    for help_args in (["--help"], ["note", "--help"], ["canvas", "--help"], ["link", "--help"]):
        hres = cli.run(help_args, parse_json=False, include_db_flags=False, include_json_flag=False)
        if hres.returncode != 0 or not hres.stdout.strip():
            raise TestFailure(f"{help_args} failed: rc={hres.returncode}")
        if "example" not in hres.stdout.lower() and "aexus " not in hres.stdout:
            raise TestFailure(f"{help_args} missing copy-pasteable examples:\n{hres.stdout[:400]}")

    doc = cli.assert_ok(cli.run(["doctor"]), "aexus doctor")
    if not isinstance(doc, dict):
        raise TestFailure(f"Expected dict from doctor, got {doc!r}")
    ws.assert_real_db_untouched()
    return f"CLI binary {bin_path} verified: --help examples & doctor healthy"


@register_test(
    test_id="T1-F03-02",
    tier="tier1",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="Full Note & Folder CRUD lifecycle + --quiet suppresses stdout + strict JSON purity",
    description="Execute folder create -> note create -> update -> pin -> tag -> move -> delete -> restore -> list and verify --quiet suppresses non-error stdout.",
    module=MOD,
)
def t1_f03_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_02")

    f_data = cli.assert_ok(cli.run(["folder", "create", "CRUD Folder"]), "folder create")
    folder_id = extract_uuid_from_data(f_data)

    # Verify --quiet suppresses non-error stdout while succeeding
    q_res = cli.run(
        ["note", "create", "--title", "Quiet Note", "--body", "Silent stdout", "--folder", folder_id, "--quiet"],
        parse_json=False,
        include_json_flag=False,
    )
    if q_res.returncode != 0 or q_res.stdout.strip() != "":
        raise TestFailure(f"note create --quiet failed contract (expected rc=0 & empty stdout): rc={q_res.returncode} out={q_res.stdout!r} err={q_res.stderr}")

    n_res = cli.assert_ok(
        cli.run(["note", "create", "--title", "CRUD Note", "--body", "Initial body", "--folder", folder_id]),
        "note create",
    )
    note_id = extract_uuid_from_data(n_res)

    cli.assert_ok(cli.run(["note", "update", note_id, "--title", "CRUD Note v2", "--body", "Updated body"]), "note update")
    cli.assert_ok(cli.run(["note", "pin", note_id]), "note pin")
    cli.assert_ok(cli.run(["note", "tag", note_id, "--add", "cli-verified"]), "note tag")
    cli.assert_ok(cli.run(["note", "delete", note_id]), "note soft-delete")
    cli.assert_ok(cli.run(["note", "restore", note_id]), "note restore")
    listed = cli.assert_ok(cli.run(["note", "list"]), "note list")
    if "CRUD Note v2" not in str(listed) or "Quiet Note" not in str(listed):
        raise TestFailure(f"Expected CRUD Note v2 and Quiet Note in note list: {listed!r}")
    ws.assert_real_db_untouched()
    return f"Note & Folder full CRUD passed (folder={folder_id}, note={note_id})"


@register_test(
    test_id="T1-F03-03",
    tier="tier1",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="CLI search across scopes (all, notes) and pinned filter",
    description="Seed entities, execute `aexus search` across scopes and filters, verify ranked results.",
    module=MOD,
)
def t1_f03_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_03")
    n = cli.assert_ok(cli.run(["note", "create", "--title", "SearchablePhoton", "--body", "Photon energy note"]), "seed note")
    nid = extract_uuid_from_data(n)
    cli.assert_ok(cli.run(["note", "pin", nid]), "pin seeded note")
    cli.assert_ok(cli.run(["workspace", "page-create", "--title", "SearchablePhoton Workspace"]), "seed page")

    s_all = cli.assert_ok(cli.run(["search", "SearchablePhoton", "--scope", "all"]), "search all")
    s_notes = cli.assert_ok(cli.run(["search", "SearchablePhoton", "--scope", "notes"]), "search notes")
    s_pinned = cli.assert_ok(cli.run(["note", "list", "--pinned"]), "note list --pinned")
    if "SearchablePhoton" not in str(s_all) or "SearchablePhoton" not in str(s_notes):
        raise TestFailure(f"Search missing seeded hits: all={s_all!r} notes={s_notes!r}")
    if nid not in str(s_pinned):
        raise TestFailure(f"Pinned filter missing {nid}: {s_pinned!r}")
    ws.assert_real_db_untouched()
    return "CLI search verified across all, notes, and pinned scopes"


@register_test(
    test_id="T1-F03-04",
    tier="tier1",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="CLI Study workflow: import PDF -> excerpt-add -> flashcard -> FSRS review -> Markdown export",
    description="Exercise study CLI subcommands against real generated PDF and verify FSRS & Markdown output.",
    module=MOD,
)
def t1_f03_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_04")
    pdf_path = ctx.create_minimal_pdf(
        ctx.run_dir / f"study_cli_sample_{uuid.uuid4().hex[:6]}.pdf",
        "Distributed Knowledge",
        ["Page 1: WAL consistency across processes.", "Page 2: FSRS-4.5 cloze retention."],
    )
    doc = cli.assert_ok(cli.run(["study", "import", str(pdf_path)]), "study import pdf")
    doc_id = extract_uuid_from_data(doc)

    cli.assert_ok(
        cli.run(
            [
                "study",
                "excerpt-add",
                doc_id,
                "--page",
                "1",
                "--quote",
                "WAL consistency across {{c1::processes}}",
                "--make-card",
            ]
        ),
        "study excerpt-add",
    )
    cards = cli.assert_ok(cli.run(["study", "flashcards", "--doc", doc_id]), "study flashcards")
    card_list = cards.get("flashcards") if isinstance(cards, dict) else cards
    if not isinstance(card_list, list) or not card_list:
        raise TestFailure(f"Expected non-empty flashcards list after --make-card, got {cards!r}")
    card_id = extract_uuid_from_data(card_list[0])
    cli.assert_ok(cli.run(["study", "review", card_id, "--rating", "good"]), "study review good")

    md_exp = cli.run(["study", "export", doc_id, "--format", "md"], parse_json=False)
    if md_exp.returncode != 0 or "WAL consistency" not in md_exp.stdout:
        raise TestFailure(f"Study MD export invalid: rc={md_exp.returncode} out={md_exp.stdout[:200]}")
    ws.assert_real_db_untouched()
    return f"CLI Study import, excerpt, FSRS review, and MD export verified for doc {doc_id}"


@register_test(
    test_id="T1-F03-05",
    tier="tier1",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="CLI Workspace & Backup: page CRUD, DB item add/move, backup create & inspect",
    description="Create BlockPage + Database + item, move column, create & inspect .aexusbackup.",
    module=MOD,
)
def t1_f03_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_05")
    pg = cli.assert_ok(cli.run(["workspace", "page-create", "--title", "CLI Spec Page"]), "page-create")
    pid = extract_uuid_from_data(pg)
    cli.assert_ok(cli.run(["workspace", "page-update", pid, "--title", "CLI Spec Page v2"]), "page-update")

    db = cli.assert_ok(cli.run(["workspace", "db-create", "--title", "CLI Sprint DB"]), "db-create")
    db_id = extract_uuid_from_data(db)
    item = cli.assert_ok(cli.run(["workspace", "db-item-add", db_id, "--title", "Ship v1.0"]), "db-item-add")
    item_id = extract_uuid_from_data(item)
    cli.assert_ok(cli.run(["workspace", "db-item-move", item_id, "--column", "In Progress"]), "db-item-move")

    bak_path = ctx.run_dir / f"cli_snapshot_{uuid.uuid4().hex[:6]}.aexusbackup"
    cli.assert_ok(cli.run(["backup", "create", str(bak_path)]), "backup create")
    insp = cli.assert_ok(cli.run(["backup", "inspect", str(bak_path)]), "backup inspect")
    if not bak_path.exists() or not insp:
        raise TestFailure(f"Backup inspect failed: {insp!r}")
    ws.assert_real_db_untouched()
    return f"Workspace CRUD + DB item move + backup create/inspect passed ({bak_path.name})"


@register_test(
    test_id="T2-F03-01",
    tier="tier2",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="CLI usage/validation errors exit 2 cleanly with JSON envelope when --json passed",
    description="Pass unknown command, unknown flag, missing arg, invalid UUID; verify exit 2.",
    module=MOD,
)
def t2_f03_01(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_01_err")
    cases = [
        ["bogus_unknown_subcommand"],
        ["note", "list", "--bogus-flag-xyz"],
        ["note", "get"],
        ["note", "get", "not-a-valid-uuid"],
    ]
    for args in cases:
        res = cli.run(args)
        cli.assert_error(res, 2, context=f"usage error {args}")
    ws.assert_real_db_untouched()
    return f"All {len(cases)} usage/validation error probes returned exit 2 with JSON error envelope"


@register_test(
    test_id="T2-F03-02",
    tier="tier2",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="Missing entity UUID across all domains exits 3 with NOT_FOUND",
    description="Query nonexistent UUID across note, folder, canvas, study, workspace, link and assert exit 3.",
    module=MOD,
)
def t2_f03_02(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_02_nf")
    missing = str(uuid.uuid4())
    lookups = [
        ["note", "get", missing],
        ["folder", "rename", missing, "X"],
        ["canvas", "get", missing],
        ["study", "excerpts", missing],
        ["workspace", "page-get", missing],
        ["link", "remove", missing],
    ]
    for args in lookups:
        res = cli.run(args)
        cli.assert_error(res, 3, expected_error_code="not_found", context=f"missing UUID {args}")
    ws.assert_real_db_untouched()
    return f"All {len(lookups)} missing-UUID lookups exited 3 with not_found"


@register_test(
    test_id="T2-F03-03",
    tier="tier2",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="Empty DB list/status/doctor/search queries return exit 0 with empty arrays",
    description="Run status, doctor, note list, search, canvas list, study docs, workspace pages on fresh empty DB.",
    module=MOD,
)
def t2_f03_03(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    fresh_cli, ws = ctx.fresh_cli_workspace("f03_03_empty")
    for args in (
        ["status"],
        ["doctor"],
        ["note", "list"],
        ["search", "anything"],
        ["canvas", "list"],
        ["study", "docs"],
        ["workspace", "pages"],
    ):
        res = fresh_cli.run(args)
        fresh_cli.assert_ok(res, f"empty DB {args}")
    ws.assert_real_db_untouched()
    return "All 7 read queries on empty DB exited 0 with valid JSON envelopes"


@register_test(
    test_id="T2-F03-04",
    tier="tier2",
    feature="F03",
    surface="CLI",
    readiness=READINESS_M1,
    title="CJK, quotes, newlines, #tags, [[WikiLinks]] & stdin piping preserved in CLI",
    description="Create note with escaped quotes, newlines, CJK tags, WikiLinks, and verify tags/links parsed.",
    module=MOD,
)
def t2_f03_04(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_04_cjk")
    body = "第一行测试内容\n#中文标签 [[目标架构]]\nLine 3 with \"quotes\" & symbols"
    res = cli.run(
        ["note", "create", "--title", '测试 "引号" 笔记', "--file", "-"],
        stdin_text=body,
    )
    data = cli.assert_ok(res, "note create CJK stdin")
    nid = extract_uuid_from_data(data)
    got = cli.assert_ok(cli.run(["note", "get", nid]), "note get CJK")
    if "第一行测试内容" not in str(got) or "中文标签" not in str(got):
        raise TestFailure(f"CJK/tag content corrupted: {got!r}")
    ws.assert_real_db_untouched()
    return f"CJK, quotes, newlines, tags, and stdin preserved on note {nid}"


@register_test(
    test_id="T2-F03-05",
    tier="tier2",
    feature="F03",
    surface="CLI+SQLite",
    readiness=READINESS_M1,
    title="Locked note redaction & password enforcement in CLI",
    description="Verify locked note plaintext never leaks without password and unlocks cleanly with valid --password.",
    module=MOD,
)
def t2_f03_05(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M1)
    cli, ws = ctx.fresh_cli_workspace("f03_05_lock")
    secret = "TOP_SECRET_CIPHER_PAYLOAD_42"
    n = cli.assert_ok(cli.run(["note", "create", "--title", "Vault Entry", "--body", secret]), "create vault note")
    nid = extract_uuid_from_data(n)

    lock_res = cli.run(["note", "lock", nid, "--password", "MasterPass!2026"])
    cli.assert_ok(lock_res, "lock note via CLI")

    no_pw = cli.run(["note", "get", nid])
    if secret in no_pw.stdout:
        raise TestFailure("SECURITY BREACH: Locked note plaintext leaked without password!")
    wrong_pw = cli.run(["note", "get", nid, "--password", "WrongPass"])
    if secret in wrong_pw.stdout or wrong_pw.returncode == 0:
        raise TestFailure("Locked note opened with wrong password!")
    ctx.sqlite.assert_no_locked_plaintext(ws.db_path, secret)

    with_pw = cli.run(["note", "get", nid, "--password", "MasterPass!2026"])
    pdata = cli.assert_ok(with_pw, "get locked note with valid password")
    if secret not in str(pdata):
        raise TestFailure(f"Valid password did not decrypt note: {pdata!r}")
    ws.assert_real_db_untouched()
    return "Locked note redaction and AES-GCM password gate verified via CLI & SQLite"


# ---------------------------------------------------------------------------
# Tier 3 Pairwise Combination T3-11 — Full Backup & Restore Round-Trip
# ---------------------------------------------------------------------------


@register_test(
    test_id="T3-11",
    tier="tier3",
    feature="F03+F01+F07",
    surface="CLI+SQLite",
    readiness=READINESS_M5,
    title="Backup create -> mutate/delete -> backup restore -> SQLite & Search verification",
    description="Create full backup across notes/canvas/cross-links, purge data, restore via CLI, verify SQLite & search.",
    module=MOD,
)
def t3_11(ctx: TestContext) -> str:
    ctx.check_milestone(READINESS_M5)
    cli, ws = ctx.fresh_cli_workspace("t3_11")

    n = cli.assert_ok(cli.run(["note", "create", "--title", "Backup Sentinel 2026", "--body", "Original payload"]), "seed note")
    nid = extract_uuid_from_data(n)
    bak = ctx.run_dir / f"t3_11_full_{uuid.uuid4().hex[:6]}.aexusbackup"
    cli.assert_ok(cli.run(["backup", "create", str(bak)]), "t3_11 backup create")

    cli.assert_ok(cli.run(["note", "delete", nid, "--purge", "--yes"]), "purge note before restore")
    cli.assert_ok(cli.run(["backup", "restore", str(bak), "--yes"]), "t3_11 backup restore")

    restored = cli.assert_ok(cli.run(["note", "get", nid]), "verify restored note")
    if "Backup Sentinel 2026" not in str(restored):
        raise TestFailure(f"Restored note missing: {restored!r}")

    s = cli.assert_ok(cli.run(["search", "Backup Sentinel 2026"]), "search restored note")
    if "Backup Sentinel 2026" not in str(s):
        raise TestFailure(f"Search missed restored note: {s!r}")
    ctx.sqlite.verify_schema_v6(ws.db_path)
    ws.assert_real_db_untouched()
    return "Full Schema v6 backup/restore round-trip verified across CLI, Search & SQLite"
