#!/usr/bin/env python3
"""
Aexus-Notes Commercial UI Consistency & Crash-Risk Static Auditor (Seat M10)

Scans Sources/**/*.swift for:
  1. [P0] Potential Force-Unwrap / Crash Risks (`as!`, `try!`, `.first!`, `.last!`, explicit `!` unwrap)
  2. [P1] Unstyled SwiftUI `Button` in custom views missing `.buttonStyle(...)` (causes ugly macOS system gray bevels)
  3. [P2] Interactive `.onTapGesture` rows/cards missing `.onHover` or pointing-hand cursor feedback
  4. [P3] Hardcoded non-adaptive colors (`NSColor.windowBackgroundColor`, `NSColor.controlBackgroundColor`, raw `Color.white`/`Color.black` on light/dark text without contrast guard)

Outputs a structured Markdown report grouped by Seat Ownership (Manager, M1..M10) with exact file:line locations.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import pathlib
import re
import sys
from collections import defaultdict
from dataclasses import dataclass, asdict
from typing import Dict, List, Optional, Tuple


@dataclass
class AuditIssue:
    severity: str       # P0, P1, P2, P3
    category: str       # FORCE_UNWRAP, UNSTYLED_BUTTON, MISSING_HOVER_CURSOR, HARDCODED_COLOR
    seat: str           # Manager, M1..M10
    rel_path: str
    line: int
    message: str
    snippet: str


def resolve_seat_owner(rel_path: str) -> str:
    if rel_path in {
        "Package.swift",
        "Sources/AexusCore/DesignSystem/AexusDesignSystem.swift",
        "Sources/AexusCore/Storage/DatabaseManager.swift",
        "Sources/AexusNotesApp/AexusNotesApp.swift",
        "Sources/AexusNotesApp/AppState.swift",
        "Sources/AexusNotesApp/SidebarStore.swift",
        "Sources/AexusNotesApp/Theme/AppleNotesTheme.swift",
        "Sources/AexusNotesApp/Views/MainWorkspaceView.swift",
        "Sources/AexusNotesApp/Views/SidebarView.swift",
        "Sources/AexusNotesApp/Views/IntegratedStudiosHostViews.swift",
    }:
        return "Manager"

    if rel_path in {
        "Sources/AexusNotesApp/Views/ActivityRailView.swift",
    } or rel_path.startswith("Sources/AexusNotesApp/Views/TopSearch/"):
        return "M1"

    if rel_path in {
        "Sources/AexusNotesApp/Views/SettingsView.swift",
        "Sources/AexusNotesApp/Views/TemplatePickerSheet.swift",
        "Sources/AexusNotesApp/Views/SmartFolderEditorSheet.swift",
        "Sources/AexusNotesApp/Views/LockNoteViews.swift",
        "Sources/AexusNotesApp/Views/QuickNoteWindowView.swift",
    } or rel_path.startswith("Sources/AexusNotesApp/Components/"):
        return "M2"

    if rel_path in {
        "Sources/AexusGraph/DrawioCanvasWebView.swift",
        "Sources/AexusNotesApp/Views/DrawioStudioWorkspaceView.swift",
        "Sources/AexusNotesApp/DrawioStudioStore.swift",
    } or rel_path.startswith("Sources/AexusNotesApp/Views/Drawio/"):
        return "M3"

    if rel_path.startswith("Sources/AexusStudy/"):
        return "M4"

    if (
        rel_path.startswith("Sources/AexusGraph/MindMapStudio/")
        or rel_path.startswith("Sources/AexusGraph/Xmind")
        or rel_path.startswith("Sources/AexusNotesApp/Views/VisualCanvas/")
    ):
        return "M5"

    if (
        rel_path.startswith("Sources/AexusNotesApp/Views/Onboarding/")
        or rel_path == "Sources/AexusCore/Seed/SampleDataSeeder.swift"
    ):
        return "M6"

    if rel_path.startswith("Sources/AexusEditor/") or rel_path in {
        "Sources/AexusNotesApp/Views/NoteDetailView.swift",
        "Sources/AexusNotesApp/Views/NotesListView.swift",
        "Sources/AexusNotesApp/Views/NotesGalleryView.swift",
        "Sources/AexusNotesApp/Views/ExplorerSidebarPanel.swift",
    }:
        return "M7"

    if (
        rel_path.startswith("Sources/AexusWorkspace/")
        or rel_path in {
            "Sources/AexusGraph/KnowledgeGraphView.swift",
            "Sources/AexusGraph/NoteInspectorView.swift",
            "Sources/AexusGraph/DiagramNoteCardView.swift",
            "Sources/AexusNotesApp/Views/TagsAndSmartSidebarPanel.swift",
            "Sources/AexusNotesApp/Views/AttachmentBrowserView.swift",
            "Sources/AexusNotesApp/Views/UtilitySidebarPanels.swift",
        }
    ):
        return "M8"

    if (
        rel_path.startswith("Sources/AexusCore/Engines/")
        or rel_path.startswith("Sources/AexusCore/Storage/")
        or rel_path.startswith("Sources/AexusCore/Performance/")
    ):
        return "M9"

    if rel_path in {
        "Sources/AexusNotesApp/OffscreenVisualAudit.swift",
    }:
        return "M10"

    return "Shared/Other"


def strip_comments_and_strings(line: str) -> str:
    out = []
    i = 0
    n = len(line)
    in_str = False
    while i < n:
        ch = line[i]
        if not in_str and i + 1 < n and line[i : i + 2] == "//":
            break
        if ch == '"':
            in_str = not in_str
            out.append(" ")
            i += 1
            continue
        if in_str and ch == "\\" and i + 1 < n:
            out.append("  ")
            i += 2
            continue
        out.append(" " if in_str else ch)
        i += 1
    return "".join(out)


NATIVE_MENU_CONTEXT_RE = re.compile(
    r"(\.contextMenu\b|\bMenu\s*[\(\{]|\.alert\s*\(|\.confirmationDialog\s*\(|\bToolbarItem\b|\bToolbarItemGroup\b|\bCommandGroup\b|\bCommandMenu\b|:\s*Commands\b|func\s+\w*(?:ContextMenu|Menu|Alert)\w*)"
)
BUTTON_START_RE = re.compile(r"\bButton\s*(\(|\{)")
HIDDEN_SHORTCUT_BUTTON_RE = re.compile(r'Button\(\s*""\s*\)')
FORCE_CAST_TRY_RE = re.compile(r"\b(try!|as!)\b")
DANGEROUS_UNWRAP_RE = re.compile(
    r"(\.(?:first|last|randomElement\(\)|max\(\)|min\(\))!|\b(?:textStorage|layoutManager|textContainer|window|URL\(string:[^)]+\))!)"
)
TERNARY_SHAPESTYLE_RE = re.compile(
    r"\.foregroundStyle\([^)]*\?\s*\.(?:primary|secondary|tertiary|quaternary)\s*:\s*\.(?:white|black|red|orange|blue|green|purple|pink|yellow|mint|teal|cyan|indigo|brown|gray|clear)\b"
    r"|\.foregroundStyle\([^)]*\?\s*\.(?:white|black|red|orange|blue|green|purple|pink|yellow|mint|teal|cyan|indigo|brown|gray|clear)\s*:\s*\.(?:primary|secondary|tertiary|quaternary)\b"
)
HARDCODED_SYSTEM_BG_RE = re.compile(
    r"Color\(\s*nsColor:\s*\.(?:windowBackgroundColor|controlBackgroundColor|underPageBackgroundColor)\s*\)"
)
TAP_GESTURE_RE = re.compile(r"\.onTapGesture\b")
HOVER_OR_CURSOR_RE = re.compile(
    r"(\.onHover\b|PointingHand\b|pointingHand\b|\.aexusInteractiveHover\b)"
)


def find_matching_block_end(clean_lines: List[str], start_idx: int, max_scan: int = 2500) -> int:
    depth = 0
    started = False
    upper = min(len(clean_lines), start_idx + max_scan)
    idx = start_idx
    while idx < upper:
        line = clean_lines[idx]
        for pos, ch in enumerate(line):
            if ch == "{":
                depth += 1
                started = True
            elif ch == "}":
                if started:
                    depth -= 1
                    if depth <= 0:
                        rest_same_line = line[pos + 1 :]
                        next_line = clean_lines[idx + 1] if idx + 1 < upper else ""
                        if re.search(r"\b(label|message|actions)\s*:\s*\{?", rest_same_line + " " + next_line):
                            started = False
                            continue
                        return idx
        idx += 1
    return min(len(clean_lines) - 1, start_idx + 25)


def scan_swift_file(path: pathlib.Path, repo_root: pathlib.Path) -> List[AuditIssue]:
    rel_path = path.relative_to(repo_root).as_posix()
    seat = resolve_seat_owner(rel_path)
    raw_text = path.read_text(encoding="utf-8", errors="replace")
    raw_lines = raw_text.splitlines()
    clean_lines = [strip_comments_and_strings(ln) for ln in raw_lines]

    issues: List[AuditIssue] = []

    # Precompute native menu/alert/toolbar exclusion line ranges where plain buttonStyle is not needed
    excluded_button_lines = set()
    for idx, cl in enumerate(clean_lines):
        if NATIVE_MENU_CONTEXT_RE.search(cl):
            end_idx = find_matching_block_end(clean_lines, idx, max_scan=2500)
            for k in range(idx, end_idx + 1):
                excluded_button_lines.add(k)

    # Check if parent container applies .buttonStyle(...) at group level
    file_has_container_button_style = False

    for idx, (raw, cl) in enumerate(zip(raw_lines, clean_lines)):
        line_no = idx + 1
        stripped = raw.strip()
        if not cl.strip():
            continue

        # 1. P0: Force unwrap / try! / as! / SwiftUI ternary ShapeStyle compile error
        if TERNARY_SHAPESTYLE_RE.search(cl):
            issues.append(
                AuditIssue(
                    severity="P0",
                    category="COMPILE_SHAPESTYLE",
                    seat=seat,
                    rel_path=rel_path,
                    line=line_no,
                    message="SwiftUI .foregroundStyle ternary mixes HierarchicalShapeStyle (.secondary/.primary) with Color — use Color.secondary / Color.primary",
                    snippet=stripped[:140],
                )
            )
        elif FORCE_CAST_TRY_RE.search(cl) or DANGEROUS_UNWRAP_RE.search(cl):
            issues.append(
                AuditIssue(
                    severity="P0",
                    category="FORCE_UNWRAP",
                    seat=seat,
                    rel_path=rel_path,
                    line=line_no,
                    message="Potential force-unwrap / force-cast crash point in production code",
                    snippet=stripped[:140],
                )
            )

        # 2. P1: Custom View Button without .buttonStyle(...)
        if (
            "SwiftUI" in raw_text
            and BUTTON_START_RE.search(cl)
            and not HIDDEN_SHORTCUT_BUTTON_RE.search(raw)
            and idx not in excluded_button_lines
        ):
            context_up = "\n".join(clean_lines[max(0, idx - 22) : idx + 1])
            if re.search(r"(Menu\s*\{|contextMenu|ToolbarContent|Commands\b|\.alert\(|\.confirmationDialog\(|role:\s*\.(?:cancel|destructive))", context_up):
                pass
            else:
                end_idx = find_matching_block_end(clean_lines, idx, max_scan=120)
                tail_end = min(len(clean_lines), end_idx + 16)
                window_text = "\n".join(clean_lines[idx:tail_end])
                if ".buttonStyle(" not in window_text and ".opacity(0)" not in window_text and not file_has_container_button_style:
                    issues.append(
                        AuditIssue(
                            severity="P1",
                            category="UNSTYLED_BUTTON",
                            seat=seat,
                            rel_path=rel_path,
                            line=line_no,
                            message="SwiftUI Button missing explicit .buttonStyle(.plain / AexusTactileButtonStyle)",
                            snippet=stripped[:140],
                        )
                    )

        # 3. P2: Interactive .onTapGesture without nearby hover / cursor feedback
        if TAP_GESTURE_RE.search(cl):
            # Ignore double-click-only, canvas background deselect, or scrim/spacer dismiss gestures
            window_around = "\n".join(raw_lines[max(0, idx - 18) : min(len(raw_lines), idx + 16)])
            if (
                "count: 2" not in cl
                and "coordinateSpace:" not in cl
                and "isCanvasKeyFocused" not in window_around
                and "Color.black.opacity" not in window_around
                and "Color.clear" not in window_around
                and not HOVER_OR_CURSOR_RE.search(window_around)
            ):
                issues.append(
                    AuditIssue(
                        severity="P2",
                        category="MISSING_HOVER_CURSOR",
                        seat=seat,
                        rel_path=rel_path,
                        line=line_no,
                        message="Interactive .onTapGesture element lacks nearby .onHover or pointing-hand cursor modifier",
                        snippet=stripped[:140],
                    )
                )

        # 4. P3: Non-tokenized system window/control background colors or hardcoded unreadable ink
        if HARDCODED_SYSTEM_BG_RE.search(cl) and rel_path != "Sources/AexusNotesApp/Views/SettingsView.swift":
            issues.append(
                AuditIssue(
                    severity="P3",
                    category="HARDCODED_COLOR",
                    seat=seat,
                    rel_path=rel_path,
                    line=line_no,
                    message="Uses raw NSColor window/control background instead of unified Light Paper & Dark Aqua design tokens",
                    snippet=stripped[:140],
                )
            )
        elif re.search(r"\.foregroundStyle\(\s*(?:Color\.)?black\s*\)", cl):
            issues.append(
                AuditIssue(
                    severity="P3",
                    category="UNREADABLE_DARK_MODE_INK",
                    seat=seat,
                    rel_path=rel_path,
                    line=line_no,
                    message="Hardcoded pure black foreground ink becomes invisible in Dark Aqua mode without contrast guard",
                    snippet=stripped[:140],
                )
            )

    return issues


def render_markdown_report(issues: List[AuditIssue], scanned_files: int) -> str:
    now_str = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    by_sev: Dict[str, List[AuditIssue]] = defaultdict(list)
    by_seat: Dict[str, List[AuditIssue]] = defaultdict(list)
    for item in issues:
        by_sev[item.severity].append(item)
        by_seat[item.seat].append(item)

    lines: List[str] = [
        "# Aexus-Notes 全仓 UI 一致性与稳定性静态巡检报告 (`M10_audit_report.md`)",
        "",
        f"- **生成席位**: `M10` (`scripts/ui-consistency-audit.py`)",
        f"- **更新时间**: `{now_str}`",
        f"- **扫描范围**: `Sources/` 下共 **{scanned_files}** 个 Swift 源文件",
        f"- **总计检出项**: **{len(issues)}** 项（`P0 崩溃风险`: {len(by_sev['P0'])} | `P1 漏加 buttonStyle`: {len(by_sev['P1'])} | `P2 缺少 Hover/手型光标`: {len(by_sev['P2'])} | `P3 非统一背景色阶`: {len(by_sev['P3'])}）",
        "",
        "## 一、按席位归属统计总览（供 Manager 与 M1~M10 精准消缺）",
        "",
        "| 席位 | P0 强解包风险 | P1 缺 buttonStyle | P2 缺 Hover/光标 | P3 色彩令牌偏差 | 合计 |",
        "| :--- | :---: | :---: | :---: | :---: | :---: |",
    ]

    seat_order = ["Manager", "M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "M9", "M10", "Shared/Other"]
    for seat in seat_order:
        seat_items = by_seat.get(seat, [])
        if not seat_items and seat == "Shared/Other":
            continue
        c_p0 = sum(1 for x in seat_items if x.severity == "P0")
        c_p1 = sum(1 for x in seat_items if x.severity == "P1")
        c_p2 = sum(1 for x in seat_items if x.severity == "P2")
        c_p3 = sum(1 for x in seat_items if x.severity == "P3")
        lines.append(f"| **{seat}** | {c_p0} | {c_p1} | {c_p2} | {c_p3} | **{len(seat_items)}** |")

    lines.append("")
    lines.append("## 二、分席位精确到行号问题清单")
    lines.append("")

    for seat in seat_order:
        seat_items = by_seat.get(seat, [])
        if not seat_items:
            continue
        lines.append(f"### 席位 `{seat}`（共 {len(seat_items)} 项）")
        for it in sorted(seat_items, key=lambda x: (x.severity, x.rel_path, x.line)):
            lines.append(
                f"- **[{it.severity} · {it.category}]** `{it.rel_path}:{it.line}` — {it.message}  \n"
                f"  `{it.snippet}`"
            )
        lines.append("")

    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Aexus-Notes UI Consistency Static Auditor")
    parser.add_argument(
        "--repo",
        default=str(pathlib.Path(__file__).resolve().parent.parent),
        help="Path to Aexus-Notes repository root",
    )
    parser.add_argument(
        "--output",
        default="Discussion/status/M10_audit_report.md",
        help="Relative or absolute path to write Markdown report",
    )
    parser.add_argument("--json", action="store_true", help="Print JSON summary to stdout")
    args = parser.parse_args()

    repo_root = pathlib.Path(args.repo).resolve()
    sources_dir = repo_root / "Sources"
    swift_files = sorted(sources_dir.rglob("*.swift"))

    all_issues: List[AuditIssue] = []
    for sf in swift_files:
        all_issues.extend(scan_swift_file(sf, repo_root))

    out_path = pathlib.Path(args.output)
    if not out_path.is_absolute():
        out_path = repo_root / out_path
    out_path.parent.mkdir(parents=True, exist_ok=True)
    report_md = render_markdown_report(all_issues, len(swift_files))
    out_path.write_text(report_md, encoding="utf-8")

    summary = {
        "scanned_files": len(swift_files),
        "total_issues": len(all_issues),
        "by_severity": {
            sev: sum(1 for x in all_issues if x.severity == sev)
            for sev in ("P0", "P1", "P2", "P3")
        },
        "m10_issues": sum(1 for x in all_issues if x.seat == "M10"),
        "report_path": str(out_path),
    }
    if args.json:
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    else:
        print(
            f"[ui-consistency-audit] Scanned {len(swift_files)} files -> "
            f"{len(all_issues)} issues (P0={summary['by_severity']['P0']}, "
            f"P1={summary['by_severity']['P1']}, P2={summary['by_severity']['P2']}, "
            f"P3={summary['by_severity']['P3']}, M10={summary['m10_issues']}). "
            f"Report written to {out_path}"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
