"""DiagnosticReports watcher and log fatal-error scanner."""

from __future__ import annotations

import re
import time
from pathlib import Path

DIAGNOSTIC_REPORTS_DIR = Path.home() / "Library" / "Logs" / "DiagnosticReports"

_FATAL_PATTERNS = [
    re.compile(r"Fatal error:", re.IGNORECASE),
    re.compile(r"Precondition failed:", re.IGNORECASE),
    re.compile(r"Assertion failed:", re.IGNORECASE),
    re.compile(r"EXC_BAD_ACCESS|EXC_CRASH|SIGABRT|SIGSEGV|SIGILL"),
    re.compile(r"SQLITE_(CORRUPT|IOERR|FULL|CANTOPEN|NOMEM)"),
]


def snapshot_marker() -> float:
    """Return a high-resolution timestamp marker for crash detection."""
    return time.time()


def check_new_crashes(
    since_ts: float,
    reports_dir: Path | None = None,
) -> list[Path]:
    """Scan DiagnosticReports for new AexusNotesApp* or aexus* reports after since_ts."""
    base = reports_dir if reports_dir is not None else DIAGNOSTIC_REPORTS_DIR
    if not base.is_dir():
        return []

    candidates: list[Path] = []

    def _scan_dir(directory: Path, depth: int) -> None:
        try:
            entries = list(directory.iterdir())
        except OSError:
            return
        for entry in entries:
            name = entry.name
            if name.startswith("."):
                continue
            if entry.is_dir():
                if depth < 2:
                    _scan_dir(entry, depth + 1)
                continue
            if not (name.startswith("AexusNotesApp") or name.startswith("aexus")):
                continue
            try:
                mtime = entry.stat().st_mtime
            except OSError:
                continue
            if mtime > since_ts:
                candidates.append(entry)

    _scan_dir(base, 1)
    return sorted(candidates, key=lambda p: p.name)


def scan_fatal_logs(log_text: str) -> list[str]:
    """Extract fatal/crash lines from captured process stdout/stderr."""
    hits: list[str] = []
    for line in log_text.splitlines():
        if any(pat.search(line) for pat in _FATAL_PATTERNS):
            hits.append(line.strip())
    return hits
