"""Structured JSON and Markdown acceptance report generation."""

from __future__ import annotations

import json
from collections import Counter
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


@dataclass
class TestOutcome:
    test_id: str
    tier: str
    feature: str
    surface: str
    readiness: str
    status: str
    duration_s: float
    detail: str
    screenshot: str | None = None
    metrics: dict[str, Any] | None = None


_STATUS_ALIASES: dict[str, str] = {
    "pass": "passed",
    "passed": "passed",
    "ok": "passed",
    "fail": "failed",
    "failed": "failed",
    "error": "failed",
    "skip": "skipped",
    "skipped": "skipped",
    "skipped_prereq": "skipped",
    "skipped-prereq": "skipped",
    "skip_prereq": "skipped",
    "block": "blocked",
    "blocked": "blocked",
    "blocked_prereq": "blocked",
}


def normalize_status(status: str) -> str:
    """Normalize emitted status strings (PASS/FAIL/SKIPPED_PREREQ/BLOCKED) to canonical buckets."""
    key = status.strip().lower()
    norm = _STATUS_ALIASES.get(key)
    if norm is not None:
        return norm
    if "skip" in key:
        return "skipped"
    if "block" in key:
        return "blocked"
    if "pass" in key:
        return "passed"
    return "failed"


def write_reports(
    outcomes: list[TestOutcome],
    out_dir: Path,
    meta: dict[str, Any],
) -> tuple[Path, Path]:
    """Write acceptance_report.json and acceptance_report.md into out_dir."""
    target_dir = Path(out_dir)
    target_dir.mkdir(parents=True, exist_ok=True)

    status_counts: Counter[str] = Counter()
    tier_counts: dict[str, dict[str, int]] = {}
    serialized_outcomes: list[dict[str, Any]] = []

    for o in outcomes:
        norm = normalize_status(o.status)
        status_counts[norm] += 1
        bucket = tier_counts.setdefault(
            o.tier,
            {"total": 0, "passed": 0, "failed": 0, "skipped": 0, "blocked": 0},
        )
        bucket["total"] += 1
        bucket[norm] = bucket.get(norm, 0) + 1
        row = asdict(o)
        row["normalized_status"] = norm
        serialized_outcomes.append(row)

    total = len(outcomes)
    passed = status_counts.get("passed", 0)
    failed = status_counts.get("failed", 0)
    skipped = status_counts.get("skipped", 0)
    blocked = status_counts.get("blocked", 0)
    total_duration = round(sum(o.duration_s for o in outcomes), 3)
    executed = total - skipped
    pass_rate = round((passed / executed) * 100.0, 2) if executed > 0 else 0.0

    summary = {
        "total": total,
        "executed": executed,
        "passed": passed,
        "failed": failed,
        "skipped": skipped,
        "blocked": blocked,
        "pass_rate_pct": pass_rate,
        "duration_s": total_duration,
        "by_tier": tier_counts,
    }

    payload = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "meta": meta,
        "summary": summary,
        "outcomes": serialized_outcomes,
    }

    json_path = target_dir / "acceptance_report.json"
    json_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    lines: list[str] = [
        "# Aexus-Notes Headless Real-User Acceptance Report",
        "",
        f"- **Generated (UTC)**: `{payload['generated_at']}`",
        f"- **Total**: {total} | **Executed**: {executed} | **Passed**: {passed} | **Failed**: {failed} | **Blocked**: {blocked} | **Skipped**: {skipped} | **Pass Rate**: {pass_rate}%",
        f"- **Total Duration**: {total_duration:.3f}s",
        "",
        "## Run Metadata",
        "",
    ]
    for k, v in sorted(meta.items()):
        lines.append(f"- **{k}**: `{v}`")

    lines.extend([
        "",
        "## Tier Breakdown",
        "",
        "| Tier | Total | Passed | Failed | Blocked | Skipped |",
        "|---|---:|---:|---:|---:|---:|",
    ])
    for tier in sorted(tier_counts):
        b = tier_counts[tier]
        lines.append(
            f"| {tier} | {b['total']} | {b.get('passed', 0)} | {b.get('failed', 0)} | {b.get('blocked', 0)} | {b.get('skipped', 0)} |"
        )

    failures = [o for o in outcomes if normalize_status(o.status) in ("failed", "blocked")]
    if failures:
        lines.extend([
            "",
            "## Failures & Blocked Cases",
            "",
        ])
        for o in failures:
            lines.append(f"- **{o.test_id}** (`{o.status}`, {o.tier}, {o.feature}, {o.surface}): {o.detail}")
            if o.screenshot:
                lines.append(f"  - Offscreen Snapshot: `{o.screenshot}`")

    lines.extend([
        "",
        "## All Test Outcomes",
        "",
        "| ID | Tier | Feature | Surface | Readiness | Status | Duration | Detail |",
        "|---|---|---|---|---|---|---:|---|",
    ])
    for o in outcomes:
        safe_detail = o.detail.replace("\n", " ").replace("|", "\\|")
        if len(safe_detail) > 140:
            safe_detail = safe_detail[:137] + "..."
        lines.append(
            f"| {o.test_id} | {o.tier} | {o.feature} | {o.surface} | {o.readiness} | {o.status} | {o.duration_s:.2f}s | {safe_detail} |"
        )

    md_path = target_dir / "acceptance_report.md"
    md_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

    return json_path, md_path
