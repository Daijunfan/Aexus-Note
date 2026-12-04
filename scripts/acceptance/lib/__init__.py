"""Shared headless acceptance testing utilities for Aexus-Notes."""

from __future__ import annotations

from .cli_client import AexusCLI, CLIAssertionError, CLIResult
from .diagnostics import check_new_crashes, scan_fatal_logs, snapshot_marker
from .offscreen_audit import (
    OffscreenAuditError,
    OffscreenAuditor,
    PNGInspection,
    STANDARD_VIEWPORTS,
    inspect_png,
)
from .report import TestOutcome, normalize_status, write_reports
from .sqlite_verifier import (
    IsolatedSQLiteWorkspace,
    SQLiteVerificationError,
    SQLiteVerifier,
)

__all__ = [
    "AexusCLI",
    "CLIAssertionError",
    "CLIResult",
    "IsolatedSQLiteWorkspace",
    "OffscreenAuditError",
    "OffscreenAuditor",
    "PNGInspection",
    "SQLiteVerificationError",
    "SQLiteVerifier",
    "STANDARD_VIEWPORTS",
    "TestOutcome",
    "check_new_crashes",
    "inspect_png",
    "normalize_status",
    "scan_fatal_logs",
    "snapshot_marker",
    "write_reports",
]
