from __future__ import annotations

import re
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

from lib.cli_client import AexusCLI
from lib.diagnostics import check_new_crashes
from lib.offscreen_audit import OffscreenAuditor
from lib.sqlite_verifier import IsolatedSQLiteWorkspace, SQLiteVerifier


class SkipPrereq(Exception):
    """Raised when a test's milestone or binary prerequisite is not satisfied."""


class TestFailure(AssertionError):
    """Raised when a headless acceptance assertion fails."""


READINESS_BASELINE = "BASELINE_READY"
READINESS_M1 = "REQUIRES_M1"
READINESS_M2 = "REQUIRES_M2"
READINESS_M3 = "REQUIRES_M3"
READINESS_M4 = "REQUIRES_M4"
READINESS_M5 = "REQUIRES_M5"

MILESTONE_ALLOWED: dict[str, set[str]] = {
    "baseline": {READINESS_BASELINE},
    "m1": {READINESS_BASELINE, READINESS_M1},
    "m2": {READINESS_BASELINE, READINESS_M1, READINESS_M2},
    "m3": {READINESS_BASELINE, READINESS_M1, READINESS_M2, READINESS_M3},
    "m4": {READINESS_BASELINE, READINESS_M1, READINESS_M2, READINESS_M3, READINESS_M4},
    "m5": {
        READINESS_BASELINE,
        READINESS_M1,
        READINESS_M2,
        READINESS_M3,
        READINESS_M4,
        READINESS_M5,
    },
    "all": {
        READINESS_BASELINE,
        READINESS_M1,
        READINESS_M2,
        READINESS_M3,
        READINESS_M4,
        READINESS_M5,
    },
}

REPO_ROOT = Path(__file__).resolve().parents[3]
FIXTURES_DIR = Path(__file__).resolve().parents[1] / "fixtures"


@dataclass
class TestContext:
    run_dir: Path
    out_dir: Path
    screenshots_dir: Path
    fixtures_dir: Path
    cli: AexusCLI
    sqlite: SQLiteVerifier
    offscreen: OffscreenAuditor
    mode: str
    milestone: str
    sizes: list[tuple[int, int]]
    keep_artifacts: bool = False
    repo_root: Path = REPO_ROOT
    artifacts: dict[str, Any] = field(default_factory=dict)

    def check_milestone(self, readiness: str, reason_hint: str = "") -> None:
        allowed = MILESTONE_ALLOWED.get(self.milestone, MILESTONE_ALLOWED["baseline"])
        if self.mode == "baseline":
            allowed = MILESTONE_ALLOWED["baseline"]
        if readiness not in allowed:
            extra = f" ({reason_hint})" if reason_hint else ""
            raise SkipPrereq(
                f"Requires {readiness}{extra}; current mode={self.mode}, milestone={self.milestone}"
            )

    def require_cli(self) -> AexusCLI:
        if self.cli.binary_path is None:
            raise SkipPrereq(
                "REQUIRES_M1: `aexus` CLI binary not installed "
                "(checked --cli-bin, AEXUS_CLI_BIN, PATH, ~/.local/bin/aexus, bundled app CLI)"
            )
        return self.cli

    def fresh_cli_workspace(self, name: str = "ws") -> tuple[AexusCLI, IsolatedSQLiteWorkspace]:
        """Create an isolated temporary SQLite WAL workspace and matching AexusCLI wrapper."""
        cli = self.require_cli()
        ws_dir = self.run_dir / f"{name}_{uuid.uuid4().hex[:8]}"
        workspace = self.sqlite.create_workspace(ws_dir)
        iso_cli = AexusCLI(
            db_path=workspace.db_path,
            attachments_dir=workspace.attachments_dir,
            binary=str(cli.binary_path),
        )
        return iso_cli, workspace

    def run_static_ui_audit(self) -> dict[str, Any]:
        """Run scripts/ui-consistency-audit.py once per context and cache results."""
        cached = self.artifacts.get("ui_consistency_audit")
        if isinstance(cached, dict):
            return cached
        report_md = self.out_dir / "ui_consistency_audit.md"
        res = self.offscreen.run_ui_consistency_audit(report_md)
        self.artifacts["ui_consistency_audit"] = res
        return res

    def source_contracts(self) -> dict[str, Any]:
        cached = self.artifacts.get("source_contracts")
        if isinstance(cached, dict):
            return cached
        res = self.offscreen.inspect_source_contracts()
        self.artifacts["source_contracts"] = res
        return res

    def require_offscreen_audit(self, audit_mode: str = "standard") -> dict[str, Any]:
        """Verify OffscreenVisualAudit (.prohibited) contract and run debug PNG audit if binary exists."""
        contract = self.offscreen.verify_offscreen_audit_contract()
        if not self.offscreen.has_debug_binary():
            raise SkipPrereq(
                "Debug binary with OffscreenVisualAudit not built "
                "(pass --debug-app-bin or AEXUS_DEBUG_APP_BIN to run offscreen pixel rendering)"
            )
        sizes_key = ",".join(f"{w}x{h}" for w, h in self.sizes)
        cache_key = f"offscreen_audit_{audit_mode}_{sizes_key}"
        cached = self.artifacts.get(cache_key)
        if isinstance(cached, dict):
            return cached
        out_sub = self.screenshots_dir / f"offscreen_{audit_mode}"
        res = self.offscreen.run_debug_offscreen_audit(
            out_dir=out_sub,
            audit_mode=audit_mode,
            sizes=self.sizes,
        )
        res["contract"] = contract
        self.artifacts[cache_key] = res
        return res

    def check_crashes(self, since_ts: float, label: str) -> None:
        crashes = check_new_crashes(since_ts)
        if crashes:
            raise TestFailure(
                f"New DiagnosticReports crash/hang files detected during {label}: "
                + ", ".join(str(p) for p in crashes)
            )

    def sqlite_query(self, db_path: Path, sql: str, params: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        return self.sqlite.query(db_path, sql, params)

    def grep_sources(self, pattern: str, subpaths: tuple[str, ...] = ("Sources",)) -> list[str]:
        return self.offscreen.grep_sources(pattern, subpaths=subpaths)

    def read_source(self, rel_path: str) -> str:
        return self.offscreen.read_source(rel_path)

    @staticmethod
    def create_minimal_pdf(dest: Path, title: str, pages: list[str]) -> Path:
        """Write a valid multi-page PDF 1.4 file with real Helvetica text streams."""
        dest.parent.mkdir(parents=True, exist_ok=True)
        objects: list[bytes] = []

        def add_obj(body: bytes) -> int:
            objects.append(body)
            return len(objects)

        font_id = add_obj(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        pages_placeholder_idx = add_obj(b"")  # id = 2
        page_ids: list[int] = []

        for idx, text in enumerate(pages, start=1):
            safe = (
                text.encode("ascii", errors="replace")
                .decode("ascii")
                .replace("\\", "\\\\")
                .replace("(", "\\(")
                .replace(")", "\\)")
            )
            stream = (
                f"BT /F1 14 Tf 54 720 Td ({title} - Page {idx}) Tj "
                f"0 -28 Td ({safe[:120]}) Tj ET"
            ).encode("ascii")
            content_id = add_obj(
                f"<< /Length {len(stream)} >>\nstream\n".encode("ascii")
                + stream
                + b"\nendstream"
            )
            page_id = add_obj(
                (
                    f"<< /Type /Page /Parent {pages_placeholder_idx} 0 R "
                    f"/MediaBox [0 0 612 792] "
                    f"/Resources << /Font << /F1 {font_id} 0 R >> >> "
                    f"/Contents {content_id} 0 R >>"
                ).encode("ascii")
            )
            page_ids.append(page_id)

        kids = " ".join(f"{pid} 0 R" for pid in page_ids)
        objects[pages_placeholder_idx - 1] = (
            f"<< /Type /Pages /Kids [{kids}] /Count {len(page_ids)} >>"
        ).encode("ascii")
        catalog_id = add_obj(
            f"<< /Type /Catalog /Pages {pages_placeholder_idx} 0 R >>".encode("ascii")
        )

        out = bytearray(b"%PDF-1.4\n")
        offsets: list[int] = [0]
        for obj_num, body in enumerate(objects, start=1):
            offsets.append(len(out))
            out.extend(f"{obj_num} 0 obj\n".encode("ascii"))
            out.extend(body)
            out.extend(b"\nendobj\n")

        xref_offset = len(out)
        out.extend(f"xref\n0 {len(objects) + 1}\n".encode("ascii"))
        out.extend(b"0000000000 65535 f \n")
        for off in offsets[1:]:
            out.extend(f"{off:010d} 00000 n \n".encode("ascii"))
        out.extend(
            (
                f"trailer\n<< /Size {len(objects) + 1} /Root {catalog_id} 0 R >>\n"
                f"startxref\n{xref_offset}\n%%EOF\n"
            ).encode("ascii")
        )
        dest.write_bytes(bytes(out))
        return dest


TestHandler = Callable[[TestContext], str | None]


@dataclass(frozen=True)
class TestCaseSpec:
    test_id: str
    tier: str
    feature: str
    surface: str
    readiness: str
    title: str
    description: str
    handler: TestHandler
    module: str

    def to_metadata(self) -> dict[str, Any]:
        return {
            "test_id": self.test_id,
            "tier": self.tier,
            "feature": self.feature,
            "surface": self.surface,
            "readiness": self.readiness,
            "title": self.title,
            "description": self.description,
            "module": self.module,
        }


_REGISTRY: dict[str, TestCaseSpec] = {}


def register_test(
    test_id: str,
    tier: str,
    feature: str,
    surface: str,
    readiness: str,
    title: str,
    description: str,
    module: str,
) -> Callable[[TestHandler], TestHandler]:
    def decorator(fn: TestHandler) -> TestHandler:
        if test_id in _REGISTRY:
            raise ValueError(f"Duplicate test_id registered: {test_id}")
        _REGISTRY[test_id] = TestCaseSpec(
            test_id=test_id,
            tier=tier,
            feature=feature,
            surface=surface,
            readiness=readiness,
            title=title,
            description=description,
            handler=fn,
            module=module,
        )
        return fn

    return decorator


def load_all_scenarios() -> None:
    from scenarios import (
        s01_onboarding_and_shell,  # noqa: F401
        s02_notes_and_omnisearch,  # noqa: F401
        s03_visual_canvas_and_dsl,  # noqa: F401
        s04_study_and_workspace,  # noqa: F401
        s05_graph_crosslinks_sync,  # noqa: F401
        s06_narrow_responsive_matrix,  # noqa: F401
        s07_cli_dsl_and_workflows,  # noqa: F401
    )


def all_tests() -> list[TestCaseSpec]:
    load_all_scenarios()
    return list(_REGISTRY.values())


def filter_tests(
    suite: str = "all",
    test_id: str | None = None,
) -> list[TestCaseSpec]:
    cases = all_tests()
    if test_id:
        matched = [c for c in cases if c.test_id == test_id]
        if not matched:
            raise KeyError(f"Unknown test_id: {test_id}")
        return matched
    if suite == "all":
        return cases
    return [c for c in cases if c.tier == suite]


def summary_counts(cases: list[TestCaseSpec] | None = None) -> dict[str, Any]:
    items = cases if cases is not None else all_tests()
    by_tier: dict[str, int] = {"tier1": 0, "tier2": 0, "tier3": 0, "tier4": 0}
    by_readiness: dict[str, int] = {}
    tier1_features: dict[str, int] = {}
    tier2_features: dict[str, int] = {}
    for c in items:
        by_tier[c.tier] = by_tier.get(c.tier, 0) + 1
        by_readiness[c.readiness] = by_readiness.get(c.readiness, 0) + 1
        if c.tier == "tier1":
            tier1_features[c.feature] = tier1_features.get(c.feature, 0) + 1
        elif c.tier == "tier2":
            tier2_features[c.feature] = tier2_features.get(c.feature, 0) + 1
    return {
        "total": len(items),
        "by_tier": by_tier,
        "by_readiness": by_readiness,
        "tier1_by_feature": dict(sorted(tier1_features.items())),
        "tier2_by_feature": dict(sorted(tier2_features.items())),
    }


def extract_uuid_from_data(data: Any) -> str:
    """Extract a UUID string from flexible CLI JSON response payloads."""
    if isinstance(data, str):
        m = re.search(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", data)
        if m:
            return m.group(0)
    if isinstance(data, dict):
        for key in ("id", "uuid", "noteId", "folderId", "documentId", "pageId", "databaseId", "itemId", "linkId"):
            val = data.get(key)
            if isinstance(val, str) and val:
                return val
        for nested_key in ("note", "folder", "document", "mindmap", "diagram", "page", "database", "item", "link"):
            nested = data.get(nested_key)
            if isinstance(nested, dict):
                return extract_uuid_from_data(nested)
    raise TestFailure(f"Could not extract entity UUID from CLI payload: {data!r}")
