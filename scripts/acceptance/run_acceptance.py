#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import shutil
import sys
import time
import traceback
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from lib.cli_client import AexusCLI  # noqa: E402
from lib.diagnostics import check_new_crashes, snapshot_marker  # noqa: E402
from lib.offscreen_audit import OffscreenAuditor  # noqa: E402
from lib.report import TestOutcome, normalize_status, write_reports  # noqa: E402
from lib.sqlite_verifier import SQLiteVerifier  # noqa: E402
from scenarios.registry import (  # noqa: E402
    FIXTURES_DIR,
    REPO_ROOT,
    SkipPrereq,
    TestCaseSpec,
    TestContext,
    TestFailure,
    filter_tests,
    summary_counts,
)


def parse_sizes(raw: str | None) -> list[tuple[int, int]]:
    if not raw:
        return [(1440, 900), (1220, 780), (1050, 700), (860, 540)]
    parsed: list[tuple[int, int]] = []
    for chunk in raw.split(","):
        item = chunk.strip().lower()
        if not item:
            continue
        if "x" not in item:
            raise ValueError(f"Invalid viewport size {chunk!r}; expected WxH e.g. 860x540")
        w_str, h_str = item.split("x", 1)
        parsed.append((int(w_str), int(h_str)))
    if not parsed:
        raise ValueError("At least one viewport size must be provided")
    return parsed


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="run_acceptance.py",
        description="Aexus-Notes 100% Headless Real-User Acceptance Suite (CLI + SQLite WAL + Offscreen Audit)",
    )
    p.add_argument(
        "--mode",
        choices=["baseline", "full"],
        default=None,
        help="Execution mode: baseline (BASELINE_READY headless checks) or full (milestone-gated up to --milestone)",
    )
    p.add_argument(
        "--milestone",
        choices=["baseline", "m1", "m2", "m3", "m4", "m5", "all"],
        default=None,
        help="Milestone gate filter (baseline, m1..m5, all)",
    )
    p.add_argument(
        "--suite",
        choices=["tier1", "tier2", "tier3", "tier4", "all"],
        default="all",
        help="Tier suite filter",
    )
    p.add_argument(
        "--test-id",
        default=None,
        help="Run a single test case by exact ID (e.g. T1-F02-01)",
    )
    p.add_argument(
        "--list-tests",
        action="store_true",
        help="List all registered test cases and summary counts without executing tests",
    )
    p.add_argument(
        "--json",
        action="store_true",
        help="Emit JSON output (used with --list-tests or summary output)",
    )
    p.add_argument(
        "--sizes",
        default=None,
        help="Comma-separated offscreen viewport sizes e.g. 1440x900,1220x780,860x540",
    )
    p.add_argument(
        "--cli-bin",
        default=None,
        help="Explicit path to compiled `aexus` CLI executable",
    )
    p.add_argument(
        "--debug-app-bin",
        default=None,
        help="Optional path to debug AexusNotesApp binary for headless OffscreenVisualAudit (AEXUS_AUDIT_DIR)",
    )
    p.add_argument(
        "--out-dir",
        default=None,
        help="Directory for acceptance reports and offscreen audit snapshots",
    )
    p.add_argument(
        "--keep-artifacts",
        action="store_true",
        help="Retain temporary run databases, attachments, and scratch files",
    )
    return p


def cmd_list_tests(args: argparse.Namespace) -> int:
    try:
        cases = filter_tests(suite=args.suite, test_id=args.test_id)
    except KeyError as exc:
        if args.json:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        else:
            print(f"Error: {exc}", file=sys.stderr)
        return 2

    counts = summary_counts(cases)
    if args.json:
        payload = {
            "summary": counts,
            "tests": [c.to_metadata() for c in cases],
        }
        print(json.dumps(payload, indent=2, ensure_ascii=False))
    else:
        print(
            f"Registered Tests: total={counts['total']} "
            f"(tier1={counts['by_tier']['tier1']}, tier2={counts['by_tier']['tier2']}, "
            f"tier3={counts['by_tier']['tier3']}, tier4={counts['by_tier']['tier4']})"
        )
        print(f"By Readiness: {counts['by_readiness']}")
        for c in cases:
            print(f"  {c.test_id:10s} | {c.tier:5s} | {c.feature:10s} | {c.surface:8s} | {c.readiness:14s} | {c.title}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.list_tests:
        return cmd_list_tests(args)

    mode = args.mode
    milestone = args.milestone
    if mode is None and milestone is None:
        mode = "baseline"
        milestone = "baseline"
    elif mode is None and milestone is not None:
        mode = "baseline" if milestone == "baseline" else "full"
    elif mode is not None and milestone is None:
        milestone = "baseline" if mode == "baseline" else "all"
    assert mode is not None and milestone is not None

    try:
        sizes = parse_sizes(args.sizes)
        cases: list[TestCaseSpec] = filter_tests(suite=args.suite, test_id=args.test_id)
    except (ValueError, KeyError) as exc:
        print(f"Argument error: {exc}", file=sys.stderr)
        return 2

    run_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "_" + uuid.uuid4().hex[:6]
    cache_root = Path.home() / "Library" / "Caches" / "AexusAcceptance"
    out_dir = Path(args.out_dir).expanduser().resolve() if args.out_dir else (cache_root / "reports" / run_id)
    run_dir = cache_root / "runs" / run_id
    screenshots_dir = out_dir / "offscreen_snapshots"
    out_dir.mkdir(parents=True, exist_ok=True)
    run_dir.mkdir(parents=True, exist_ok=True)
    screenshots_dir.mkdir(parents=True, exist_ok=True)

    sqlite_verifier = SQLiteVerifier()
    real_db_baseline = sqlite_verifier.snapshot_real_db()

    default_ws = sqlite_verifier.create_workspace(run_dir / "default_cli_ws")
    cli = AexusCLI(
        db_path=default_ws.db_path,
        attachments_dir=default_ws.attachments_dir,
        binary=args.cli_bin,
    )
    if args.cli_bin is not None and not cli.is_available():
        shutil.rmtree(run_dir, ignore_errors=True)
        print(
            f"Argument error: --cli-bin path does not exist or is not executable: {args.cli_bin!r}",
            file=sys.stderr,
        )
        return 2

    offscreen = OffscreenAuditor(repo_root=REPO_ROOT, debug_app_bin=args.debug_app_bin)
    if args.debug_app_bin is not None and offscreen.resolve_debug_binary() is None:
        shutil.rmtree(run_dir, ignore_errors=True)
        print(
            f"Argument error: --debug-app-bin path is invalid, blocked, or not executable: {args.debug_app_bin!r}",
            file=sys.stderr,
        )
        return 2

    ctx = TestContext(
        run_dir=run_dir,
        out_dir=out_dir,
        screenshots_dir=screenshots_dir,
        fixtures_dir=FIXTURES_DIR,
        cli=cli,
        sqlite=sqlite_verifier,
        offscreen=offscreen,
        mode=mode,
        milestone=milestone,
        sizes=sizes,
        keep_artifacts=args.keep_artifacts,
    )

    run_marker = snapshot_marker()
    outcomes: list[TestOutcome] = []
    passed = 0
    failed = 0
    skipped = 0
    blocked = 0

    for spec in cases:
        t0 = time.monotonic()
        status = "PASS"
        detail = ""
        shot_path: str | None = None
        try:
            msg = spec.handler(ctx)
            detail = msg or "Passed"
            status = "PASS"
            passed += 1
        except SkipPrereq as exc:
            status = "SKIPPED_PREREQ"
            detail = str(exc)
            skipped += 1
        except (TestFailure, AssertionError) as exc:
            status = "FAIL"
            detail = str(exc)
            failed += 1
        except Exception as exc:
            status = "FAIL"
            detail = f"Unhandled {type(exc).__name__}: {exc}\n{traceback.format_exc(limit=4)}"
            failed += 1

        duration = round(time.monotonic() - t0, 3)
        outcomes.append(
            TestOutcome(
                test_id=spec.test_id,
                tier=spec.tier,
                feature=spec.feature,
                surface=spec.surface,
                readiness=spec.readiness,
                status=status,
                duration_s=duration,
                detail=detail,
                screenshot=shot_path,
                metrics=None,
            )
        )
        print(f"[{status:14s}] {spec.test_id:10s} ({duration:5.2f}s) {detail.splitlines()[0]}")

    # Verify user's real SQLite database was NEVER touched during headless acceptance
    try:
        sqlite_verifier.assert_real_db_unchanged(real_db_baseline)
    except AssertionError as exc:
        failed += 1
        outcomes.append(
            TestOutcome(
                test_id="REAL-DB-ISOLATION",
                tier="harness",
                feature="F01",
                surface="SQLite",
                readiness="BASELINE_READY",
                status="FAIL",
                duration_s=0.0,
                detail=str(exc),
                screenshot=None,
                metrics=None,
            )
        )

    new_crashes = check_new_crashes(run_marker)
    if new_crashes:
        failed += 1
        outcomes.append(
            TestOutcome(
                test_id="CRASH-CHECK",
                tier="harness",
                feature="F14",
                surface="OS",
                readiness="BASELINE_READY",
                status="FAIL",
                duration_s=0.0,
                detail="DiagnosticReports crash/hang detected: " + ", ".join(str(p) for p in new_crashes),
                screenshot=None,
                metrics={"crashes": [str(p) for p in new_crashes]},
            )
        )

    debug_bin = offscreen.resolve_debug_binary()
    meta: dict[str, Any] = {
        "run_id": run_id,
        "execution_model": "100% headless (CLI + isolated SQLite WAL + OffscreenVisualAudit)",
        "mode": mode,
        "milestone": milestone,
        "suite": args.suite,
        "sizes": [f"{w}x{h}" for w, h in sizes],
        "cli_binary": str(cli.binary_path) if cli.binary_path else None,
        "debug_app_binary": str(debug_bin) if debug_bin else None,
        "summary": {
            "total_selected": len(cases),
            "passed": passed,
            "failed": failed,
            "blocked": blocked,
            "skipped_prereq": skipped,
            "crashes": len(new_crashes),
        },
    }
    json_report, md_report = write_reports(outcomes, out_dir, meta)

    if not args.keep_artifacts:
        shutil.rmtree(run_dir, ignore_errors=True)

    # Recompute normalized counts from outcomes
    norm_counts = {"passed": 0, "failed": 0, "skipped": 0, "blocked": 0}
    for o in outcomes:
        norm = normalize_status(o.status)
        norm_counts[norm] = norm_counts.get(norm, 0) + 1

    if args.json:
        print(json.dumps({"meta": meta, "counts": norm_counts, "json_report": str(json_report), "md_report": str(md_report)}, indent=2))
    else:
        print(
            f"\nSummary: passed={norm_counts['passed']}, failed={norm_counts['failed']}, "
            f"blocked={norm_counts['blocked']}, skipped_prereq={norm_counts['skipped']}, "
            f"crashes={len(new_crashes)}\n"
            f"Reports: {json_report} | {md_report}"
        )

    return 0 if (norm_counts["failed"] == 0 and norm_counts["blocked"] == 0 and not new_crashes) else 1


if __name__ == "__main__":
    raise SystemExit(main())
