"""100% Headless Offscreen SwiftUI/AppKit Audit, PNG Pixel Validation & Source-Contract Checks."""

from __future__ import annotations

import json
import math
import os
import re
import shutil
import struct
import subprocess
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Any


STANDARD_VIEWPORTS: list[tuple[int, int]] = [
    (1440, 900),
    (1220, 780),
    (1050, 700),
    (860, 540),
]


class OffscreenAuditError(AssertionError):
    """Raised when headless offscreen rendering, PNG inspection, or source audit fails."""


@dataclass(frozen=True)
class PNGInspection:
    path: Path
    bytes_size: int
    width: int
    height: int
    bit_depth: int
    color_type: int
    sampled_pixels: int
    luminance_mean: float
    luminance_stddev: float
    non_uniform_ratio: float

    @property
    def is_non_blank(self) -> bool:
        return self.bytes_size > 4096 and self.luminance_stddev > 2.0 and self.non_uniform_ratio > 0.01

    def to_dict(self) -> dict[str, Any]:
        return {
            "path": str(self.path),
            "bytes": self.bytes_size,
            "width": self.width,
            "height": self.height,
            "bit_depth": self.bit_depth,
            "color_type": self.color_type,
            "sampled_pixels": self.sampled_pixels,
            "luminance_mean": round(self.luminance_mean, 2),
            "luminance_stddev": round(self.luminance_stddev, 2),
            "non_uniform_ratio": round(self.non_uniform_ratio, 4),
            "non_blank": self.is_non_blank,
        }


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def inspect_png(png_path: Path) -> PNGInspection:
    """Parse a PNG file purely in stdlib Python and compute dimensions + pixel luminance variance."""
    path = Path(png_path)
    if not path.is_file():
        raise OffscreenAuditError(f"PNG file missing: {path}")
    raw = path.read_bytes()
    if len(raw) < 33 or raw[:8] != b"\x89PNG\r\n\x1a\n":
        raise OffscreenAuditError(f"Invalid PNG signature in {path}")

    pos = 8
    width = height = bit_depth = color_type = 0
    idat_chunks: list[bytes] = []
    ihdr_seen = False

    while pos + 8 <= len(raw):
        length = struct.unpack(">I", raw[pos : pos + 4])[0]
        ctype = raw[pos + 4 : pos + 8]
        data_start = pos + 8
        data_end = data_start + length
        if data_end + 4 > len(raw):
            break
        chunk_data = raw[data_start:data_end]
        if ctype == b"IHDR" and len(chunk_data) == 13:
            width, height, bit_depth, color_type, comp, filt, interlace = struct.unpack(">IIBBBBB", chunk_data)
            ihdr_seen = True
            if comp != 0 or filt != 0 or interlace != 0:
                raise OffscreenAuditError(
                    f"Unsupported PNG encoding (comp={comp}, filt={filt}, interlace={interlace}) in {path}"
                )
        elif ctype == b"IDAT":
            idat_chunks.append(chunk_data)
        elif ctype == b"IEND":
            break
        pos = data_end + 4

    if not ihdr_seen or width <= 0 or height <= 0:
        raise OffscreenAuditError(f"Missing/invalid IHDR in PNG {path}")

    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(color_type)
    if channels is None or bit_depth != 8:
        raise OffscreenAuditError(
            f"Unsupported PNG format bit_depth={bit_depth} color_type={color_type} in {path}"
        )

    decompressed = zlib.decompress(b"".join(idat_chunks))
    stride = width * channels
    expected_min = height * (1 + stride)
    if len(decompressed) < expected_min:
        raise OffscreenAuditError(f"Truncated PNG IDAT payload in {path}")

    # Reconstruct scanlines (sampled stride across height for fast high-confidence pixel variance check)
    prev_row = bytearray(stride)
    row_step = max(1, height // 120)
    col_step = max(1, width // 160)

    luminances: list[float] = []
    # We must decode sequentially up to max sampled row because Up/Average/Paeth depend on prior row.
    max_row_needed = ((height - 1) // row_step) * row_step
    for y in range(max_row_needed + 1):
        row_offset = y * (1 + stride)
        filt_type = decompressed[row_offset]
        src = decompressed[row_offset + 1 : row_offset + 1 + stride]
        cur = bytearray(stride)

        if filt_type == 0:
            cur[:] = src
        elif filt_type == 1:
            for i in range(stride):
                left = cur[i - channels] if i >= channels else 0
                cur[i] = (src[i] + left) & 0xFF
        elif filt_type == 2:
            for i in range(stride):
                cur[i] = (src[i] + prev_row[i]) & 0xFF
        elif filt_type == 3:
            for i in range(stride):
                left = cur[i - channels] if i >= channels else 0
                up = prev_row[i]
                cur[i] = (src[i] + ((left + up) >> 1)) & 0xFF
        elif filt_type == 4:
            for i in range(stride):
                left = cur[i - channels] if i >= channels else 0
                up = prev_row[i]
                up_left = prev_row[i - channels] if i >= channels else 0
                cur[i] = (src[i] + _paeth_predictor(left, up, up_left)) & 0xFF
        else:
            raise OffscreenAuditError(f"Invalid PNG filter {filt_type} at row {y} in {path}")

        if y % row_step == 0:
            for x in range(0, width, col_step):
                idx = x * channels
                if channels == 1:
                    lum = float(cur[idx])
                elif channels == 2:
                    lum = float(cur[idx])
                else:
                    r, g, b = cur[idx], cur[idx + 1], cur[idx + 2]
                    lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                luminances.append(lum)

        prev_row = cur

    n = len(luminances)
    if n == 0:
        raise OffscreenAuditError(f"Zero pixels sampled from PNG {path}")
    mean = sum(luminances) / n
    var = sum((v - mean) ** 2 for v in luminances) / n
    stddev = math.sqrt(var)
    non_uniform = sum(1 for v in luminances if abs(v - mean) > 4.0) / n

    return PNGInspection(
        path=path,
        bytes_size=len(raw),
        width=width,
        height=height,
        bit_depth=bit_depth,
        color_type=color_type,
        sampled_pixels=n,
        luminance_mean=mean,
        luminance_stddev=stddev,
        non_uniform_ratio=non_uniform,
    )


class OffscreenAuditor:
    """Headless static + offscreen SwiftUI/AppKit auditor (zero desktop windows, zero focus theft)."""

    def __init__(
        self,
        repo_root: Path,
        debug_app_bin: str | Path | None = None,
    ) -> None:
        self.repo_root = Path(repo_root).resolve()
        self._explicit_debug_bin_raw: str | None = str(debug_app_bin) if debug_app_bin is not None else None
        self._explicit_debug_bin: Path | None = (
            Path(str(debug_app_bin)).expanduser()
            if (debug_app_bin is not None and str(debug_app_bin).strip())
            else None
        )

    def resolve_debug_binary(self) -> Path | None:
        if self._explicit_debug_bin_raw is not None:
            if self._explicit_debug_bin is None:
                return None
            try:
                resolved = self._explicit_debug_bin.resolve()
            except OSError:
                return None
            # Hard safety ban: NEVER pick an installed /Applications bundle binary.
            if str(resolved).startswith("/Applications/"):
                return None
            if resolved.is_file() and os.access(resolved, os.X_OK):
                return resolved
            return None

        candidates: list[Path] = []
        env_bin = os.environ.get("AEXUS_DEBUG_APP_BIN")
        if env_bin:
            candidates.append(Path(env_bin).expanduser())
        candidates.append(self.repo_root / ".build" / "debug" / "AexusNotesApp")
        candidates.append(self.repo_root / ".build" / "arm64-apple-macosx" / "debug" / "AexusNotesApp")

        for cand in candidates:
            try:
                resolved = cand.resolve()
            except OSError:
                continue
            # Hard safety ban: NEVER pick an installed /Applications bundle binary.
            if str(resolved).startswith("/Applications/"):
                continue
            if resolved.is_file() and os.access(resolved, os.X_OK):
                return resolved
        return None

    def has_debug_binary(self) -> bool:
        return self.resolve_debug_binary() is not None

    def verify_offscreen_audit_contract(self) -> dict[str, Any]:
        """Verify OffscreenVisualAudit.swift & entry-point strictly enforce .prohibited & offscreen bounds."""
        audit_swift = self.repo_root / "Sources" / "AexusNotesApp" / "OffscreenVisualAudit.swift"
        entry_swift = self.repo_root / "Sources" / "AexusNotesApp" / "AexusNotesApp.swift"
        if not audit_swift.is_file():
            raise OffscreenAuditError(f"Missing OffscreenVisualAudit.swift at {audit_swift}")
        if not entry_swift.is_file():
            raise OffscreenAuditError(f"Missing AexusNotesApp.swift at {entry_swift}")

        audit_text = audit_swift.read_text(encoding="utf-8")
        entry_text = entry_swift.read_text(encoding="utf-8")

        if "setActivationPolicy(.prohibited)" not in audit_text:
            raise OffscreenAuditError("OffscreenVisualAudit.swift missing setActivationPolicy(.prohibited)")
        if "activate(ignoringOtherApps" in audit_text:
            raise OffscreenAuditError("OffscreenVisualAudit.swift must NEVER call activate(ignoringOtherApps:)")
        if "makeKeyAndOrderFront" in audit_text or "orderFront(" in audit_text:
            raise OffscreenAuditError("OffscreenVisualAudit.swift must NEVER order windows front")
        if "x: -20000, y: -20000" not in audit_text:
            raise OffscreenAuditError("OffscreenVisualAudit.swift missing offscreen (-20000, -20000) NSWindow frame")
        if "AEXUS_AUDIT_DIR" not in entry_text or "Foundation.exit(0)" not in entry_text:
            raise OffscreenAuditError("AexusNotesApp.swift entry point missing headless AEXUS_AUDIT_DIR exit(0) gate")

        return {
            "activation_policy": "prohibited",
            "offscreen_origin": "(-20000, -20000)",
            "audit_env_vars": ["AEXUS_AUDIT_DIR", "AEXUS_FUSION_AUDIT_DIR"],
            "entry_point_early_exit": True,
        }

    def run_ui_consistency_audit(self, output_md: Path) -> dict[str, Any]:
        """Run scripts/ui-consistency-audit.py headlessly and return parsed JSON summary."""
        script = self.repo_root / "scripts" / "ui-consistency-audit.py"
        if not script.is_file():
            raise OffscreenAuditError(f"Missing scripts/ui-consistency-audit.py at {script}")
        output_md.parent.mkdir(parents=True, exist_ok=True)
        proc = subprocess.run(
            [
                "python3",
                str(script),
                "--repo",
                str(self.repo_root),
                "--output",
                str(output_md),
                "--json",
            ],
            capture_output=True,
            text=True,
            timeout=60.0,
            check=False,
        )
        if proc.returncode != 0:
            raise OffscreenAuditError(
                f"ui-consistency-audit.py exited {proc.returncode}: {proc.stderr.strip() or proc.stdout.strip()}"
            )
        try:
            summary = json.loads(proc.stdout)
        except json.JSONDecodeError as exc:
            raise OffscreenAuditError(f"ui-consistency-audit.py emitted invalid JSON: {exc}") from exc
        if summary.get("scanned_files", 0) <= 0:
            raise OffscreenAuditError(f"ui-consistency-audit.py scanned 0 files: {summary!r}")
        return summary

    def grep_sources(self, pattern: str, subpaths: tuple[str, ...] = ("Sources",)) -> list[str]:
        targets = [str(self.repo_root / p) for p in subpaths if (self.repo_root / p).exists()]
        if not targets:
            return []
        proc = subprocess.run(
            ["rg", "-n", pattern, *targets],
            text=True,
            capture_output=True,
            check=False,
        )
        if proc.returncode not in (0, 1):
            return []
        return [line for line in proc.stdout.splitlines() if line.strip()]

    def read_source(self, rel_path: str) -> str:
        target = self.repo_root / rel_path
        if not target.is_file():
            raise OffscreenAuditError(f"Expected source file missing: {rel_path}")
        return target.read_text(encoding="utf-8", errors="replace")

    def _read_source_if_exists(self, rel_path: str) -> str:
        target = self.repo_root / rel_path
        if not target.is_file():
            return ""
        return target.read_text(encoding="utf-8", errors="replace")

    def inspect_source_contracts(self) -> dict[str, Any]:
        """Inspect static architectural invariants across M1..M5."""
        main_ws = self.read_source("Sources/AexusNotesApp/Views/MainWorkspaceView.swift")
        app_state_models_src = self.read_source("Sources/AexusNotesApp/AppStateModels.swift")
        explorer = self.read_source("Sources/AexusNotesApp/Views/ExplorerSidebarPanel.swift")
        graph = self.read_source("Sources/AexusGraph/KnowledgeGraphView.swift")

        rail = self._read_source_if_exists("Sources/AexusNotesApp/Views/ActivityRailView.swift")
        omni = self._read_source_if_exists("Sources/AexusNotesApp/Views/TopSearch/GlobalOmniSearchOverlay.swift")
        pill = self._read_source_if_exists("Sources/AexusNotesApp/Views/TopSearch/TopToolbarSearchPillView.swift")
        settings = self._read_source_if_exists("Sources/AexusNotesApp/Views/SettingsView.swift")
        gallery = self._read_source_if_exists("Sources/AexusNotesApp/Views/NotesGalleryView.swift")
        onboarding = self._read_source_if_exists(
            "Sources/AexusNotesApp/Views/Onboarding/WelcomeOnboardingOverlayView.swift"
        )

        visual_canvas = self._read_source_if_exists(
            "Sources/AexusNotesApp/Views/VisualCanvas/VisualCanvasStudioView.swift"
        )
        visual_canvas_sidebar = self._read_source_if_exists(
            "Sources/AexusNotesApp/Views/VisualCanvas/VisualCanvasSidebarPanel.swift"
        )
        mindmap_ws = self._read_source_if_exists(
            "Sources/AexusGraph/MindMapStudio/MindMapStudioWorkspaceView.swift"
        )
        mindmap_canvas = self._read_source_if_exists(
            "Sources/AexusGraph/MindMapStudio/MindMapCanvasView.swift"
        )
        drawio_ws = self._read_source_if_exists("Sources/AexusNotesApp/Views/DrawioStudioWorkspaceView.swift")
        drawio_dock = self._read_source_if_exists("Sources/AexusNotesApp/Views/Drawio/DrawioFloatingToolbarView.swift")

        study_ws = self._read_source_if_exists("Sources/AexusStudy/Studio/StudyStudioWorkspaceView.swift")
        study_board = self._read_source_if_exists("Sources/AexusStudy/Studio/StudyCardBoardView.swift")
        study_outline = self._read_source_if_exists("Sources/AexusStudy/Studio/StudyOutlineTreeView.swift")
        study_flashcards = self._read_source_if_exists(
            "Sources/AexusStudy/Flashcards/StudyFlashcardReviewView.swift"
        )
        study_reader = self._read_source_if_exists("Sources/AexusStudy/Reader/StudyDocumentReaderView.swift")
        block_ws = self._read_source_if_exists("Sources/AexusWorkspace/Studio/BlockWorkspaceStudioView.swift")

        preview_host = self.read_source("Sources/AexusNotesApp/Views/CanvasNotePreviewHostView.swift")
        compact = lambda text: re.sub(r"\s+", " ", text)
        split_match = re.search(r"private var splitNoteStudioPane:\s*some View\s*\{.*?(?=\n    private |\n    // MARK:|\Z)", drawio_ws, re.S)
        split_pane = split_match.group(0) if split_match else ""
        preview_flat = compact(preview_host)
        drawio_locked_gate = all((
            "CanvasNotePreviewHostView(" in split_pane,
            "externalCommandController: drawioStore.splitEditorCommandController" in compact(split_pane),
            "NoteEditorView(" not in split_pane,
            "let note = preparedNote ZStack { if let note, !note.isDeleted {" in preview_flat,
            (
                "private var preparedNote: Note? { guard pinnedNoteId == noteId, "
                "presentation.noteId == noteId, presentation.isReady else { return nil } "
                "return appState.cachedNoteBody(for: noteId) }"
            ) in preview_flat,
            "if note.isLocked && !appState.isNoteUnlocked(note.id) { LockedNoteGateView(" in preview_flat,
            "} else { NoteEditorView( document: appState.documentBinding(for: note.id)" in preview_flat,
        ))
        study_flat = compact(study_ws)
        study_split_geometry = all(token in study_flat for token in (
            "minimumPaneWidth: CGFloat = width < 680 ? 240 : 285",
            "dividerWidth: CGFloat = 9", "store.layoutMode == .split && width >= 520",
            "min(width - minimumPaneWidth - dividerWidth",
            "max(minimumPaneWidth", "store.compactShowsReader",
            ".frame(width: split ? leftWidth : width)",
        ))
        study_controls = all((
            all(token in study_outline for token in ("ViewThatFits", "outlineToolbarContent(compact: false)", "outlineToolbarContent(compact: true)")),
            all(token in study_flashcards for token in ("ViewThatFits", "reviewTopBarContent(compact: false", "reviewTopBarContent(compact: true")),
            all(token in study_reader for token in ("readerBottomStrip(width:", "width >= 540", "width < 360", "width >= 430", ".more")),
            all(token in study_board for token in ("floatingTopRightControls", "floatingZoomControls", ".popover(isPresented: $isFilterPopoverPresented", "boardFilterPopover", "presentation == .treeCanvas ? .colorSwimlanes : .treeCanvas", "onAddCard(selectedNodeId)", "zoomAroundCenter(to: baseZoomScale - 0.15)", "zoomAroundCenter(to: baseZoomScale + 0.15)", "setZoomScale(1.0)")),
        ))

        m_col = re.search(r"private var optionalInspectorColumn:.*?(?=\n    @|\n    private )", main_ws, re.S)
        insp_block = m_col.group(0) if m_col else main_ws
        m_layout = re.search(r"private var workspaceLayout:.*?(?=\n    private |\n    @)", main_ws, re.S)
        layout_block = m_layout.group(0) if m_layout else main_ws

        graph_xmind_duplication_refs = len(
            re.findall(
                r"XmindOutlinerView|XmindGanttView|XmindPitchModeView|XmindNodeStyleStore|XmindNodeVisualStyle",
                graph,
            )
        )

        inspector_files = [
            "Sources/AexusGraph/NoteInspectorView.swift",
            "Sources/AexusGraph/MindMapStudio/MindMapFormatInspectorPanel.swift",
            "Sources/AexusStudy/Studio/StudyCardInspectorDrawer.swift",
            "Sources/AexusNotesApp/Views/DrawioStudioWorkspaceView.swift",
            "Sources/AexusWorkspace/Studio/BlockWorkspaceStudioView.swift",
            "Sources/AexusGraph/KnowledgeGraphView.swift",
        ]
        crosslink_studio_count = 0
        for rel in inspector_files:
            txt = self._read_source_if_exists(rel)
            if re.search(r"ResolvedCrossLinkSummary|Connected Entities|关联实体|crossLinks", txt):
                crosslink_studio_count += 1

        m_sidebar_tab = re.search(r"enum\s+SidebarActivityTab\b.*?\{.*?\n\}", app_state_models_src, re.S)
        sidebar_tab_block = m_sidebar_tab.group(0) if m_sidebar_tab else ""
        sidebar_search_case_hits = (
            re.findall(r"\bcase\s+search\b", sidebar_tab_block)
            if sidebar_tab_block
            else ["<missing enum SidebarActivityTab in AppStateModels.swift>"]
        )
        sidebar_search_dot_hits = self.grep_sources(r"SidebarActivityTab\.search")
        sidebar_search_tab_hits = [
            *(f"Sources/AexusNotesApp/AppStateModels.swift:SidebarActivityTab:{m}" for m in sidebar_search_case_hits),
            *sidebar_search_dot_hits,
        ]

        return {
            "drawio_split_locked_note_gate": drawio_locked_gate,
            "study_responsive_controls": study_controls,
            "study_split_baseline_geometry": study_split_geometry,
            "onboarding_unconditional_bug_present": "|| !isAutomatedHeadlessRun" in main_ws,
            "search_sidebar_panel_exists": (
                self.repo_root / "Sources/AexusNotesApp/Views/SearchSidebarPanel.swift"
            ).exists(),
            "drawio_sidebar_panel_exists": (
                self.repo_root / "Sources/AexusNotesApp/Views/DrawioSidebarPanel.swift"
            ).exists(),
            "sidebar_search_tab_refs": len(sidebar_search_tab_hits),
            "sidebar_search_tab_hits": sidebar_search_tab_hits,
            "categories_section_present": ("categoriesSection" in explorer or 'Text("CATEGORIES")' in explorer),
            "graph_xmind_duplication_refs": graph_xmind_duplication_refs,
            "mindmap_blur_radius_5_refs": len(
                self.grep_sources(r"\.blur\(radius:\s*5\)", subpaths=("Sources/AexusGraph/MindMapStudio",))
            ),
            # M2 contracts
            "omnisearch_command_mode_present": ('hasPrefix(">")' in omni or '">"' in omni),
            "rail_duplicate_search_absent": bool(rail) and ("全局搜索中心" not in rail),
            "main_note_inspector_adaptive": (
                "NoteInspectorView" in main_ws
                and (
                    ".sheet(" in insp_block
                    or ".popover(" in insp_block
                    or "GeometryReader" in layout_block
                    or "isCompact" in insp_block
                    or "autoCollapse" in insp_block
                )
            ),
            "settings_adaptive_sizing": (
                bool(settings)
                and ".frame(width: 620, height: 520)" not in settings
                and "minWidth:" in settings
                and ("ScrollView" in settings or "Form" in settings)
            ),
            "notes_gallery_restrained_hover_and_cached": (
                bool(gallery)
                and "scaleEffect(isHovered" not in gallery
                and "offset(y: isHovered" not in gallery
            ),
            "onboarding_narrow_adaptive": (
                bool(onboarding)
                and ("ScrollView" in onboarding or "ViewThatFits" in onboarding)
                and "max(540," not in onboarding
            ),
            "search_pill_restrained": (
                bool(pill)
                and "scaleEffect(isClearHovered" not in pill
                and "ViewThatFits" in pill
            ),
            # M3 contracts
            "graph_narrow_adaptive": (
                graph_xmind_duplication_refs == 0
                and ("ViewThatFits" in graph or "GeometryReader" in graph)
            ),
            "visual_canvas_live_dsl_present": ("AexusCanvasDSL" in visual_canvas),
            "visual_canvas_single_header": (
                "AexusCanvasDSL" in visual_canvas
                and "scaleEffect(isPinHovered" not in visual_canvas
                and "scaleEffect(isConvertHovered" not in visual_canvas
                and ("showsTopHeader: false" in visual_canvas or "topStudioToolbar" not in mindmap_ws)
            ),
            "visual_canvas_dsl_drawer_min_width": (
                "AexusCanvasDSL" in visual_canvas
                and bool(re.search(r"minWidth:\s*(260|270|280|300|320)|\b260\b", visual_canvas))
            ),
            "mindmap_toolbar_view_that_fits": (
                "ViewThatFits" in mindmap_ws and "scaleEffect(isFavoriteHovered" not in mindmap_ws
            ),
            "mindmap_sidebar_lazy_stack": ("LazyVStack" in visual_canvas_sidebar),
            "mindmap_viewport_culling": bool(
                re.search(r"cull|visibleWorld|visibleRect|viewportRect|intersects\(", mindmap_canvas, re.IGNORECASE)
            ),
            "drawio_narrow_adaptive": (
                bool(drawio_ws)
                and "canvasPaneWidth >= 380" not in drawio_ws
                and ("ViewThatFits" in drawio_dock or "ViewThatFits" in drawio_ws)
            ),
            # M4 contracts
            "study_inspector_non_overlapping": (
                "StudyCardInspectorDrawer" in study_ws
                and not re.search(r"ZStack\s*\(\s*alignment:\s*\.trailing\s*\)\s*\{\s*mainStageArea", study_ws)
                and not re.search(
                    r"ZStack\s*\(\s*alignment:\s*\.trailing\s*\)\s*\{[^}]*StudyCardInspectorDrawer",
                    study_ws,
                    re.S,
                )
            ),
            "study_split_min_width_clamped": (
                bool(study_ws)
                and ("280" in study_ws or "minPaneWidth" in study_ws or "minSplitPaneWidth" in study_ws)
            ),
            "study_subtoolbars_view_that_fits": (
                "ViewThatFits" in study_board
                and "ViewThatFits" in study_outline
                and ("ViewThatFits" in study_flashcards or "ViewThatFits" in study_reader)
            ),
            "block_workspace_view_that_fits": ("ViewThatFits" in block_ws),
            # M5 contracts
            "crosslink_inspector_ui_all_studios": (crosslink_studio_count >= 4),
            "crosslink_inspector_studio_count": crosslink_studio_count,
        }

    def run_debug_offscreen_audit(
        self,
        out_dir: Path,
        audit_mode: str = "standard",
        sizes: list[tuple[int, int]] | None = None,
        timeout: float = 90.0,
    ) -> dict[str, Any]:
        """Run debug-only OffscreenVisualAudit (.prohibited policy, zero windows) and validate PNGs + viewport matrix."""
        self.verify_offscreen_audit_contract()
        debug_bin = self.resolve_debug_binary()
        if debug_bin is None:
            raise OffscreenAuditError(
                "Debug AexusNotesApp binary not found (checked --debug-app-bin, AEXUS_DEBUG_APP_BIN, .build/debug/AexusNotesApp)"
            )

        expected_sizes = list(sizes) if sizes is not None else list(STANDARD_VIEWPORTS)
        if not expected_sizes or any(w <= 0 or h <= 0 for w, h in expected_sizes):
            raise OffscreenAuditError(f"Invalid offscreen viewport sizes: {expected_sizes!r}")
        sizes_csv = ",".join(f"{w}x{h}" for w, h in expected_sizes)

        out_path = Path(out_dir).resolve()
        if out_path.exists():
            shutil.rmtree(out_path)
        out_path.mkdir(parents=True, exist_ok=True)

        iso_root = out_path / "_isolated_env"
        iso_db = iso_root / "offscreen_audit.sqlite"
        iso_att = iso_root / "attachments"
        iso_att.mkdir(parents=True, exist_ok=True)

        env = os.environ.copy()
        # A selected acceptance mode owns every audit/benchmark dispatch input.
        # An inherited secondary selector must never redirect a fixture to an
        # unrelated database or bypass the requested audit entry point.
        for key in tuple(env):
            if key.startswith(("AEXUS_AUDIT_", "AEXUS_APPSTATE_BENCH_")) or key in {
                "AEXUS_FUSION_AUDIT_DIR", "AEXUS_COMMERCIAL_AUDIT_DIR",
                "AEXUS_PAGE_LIBRARY_AUDIT_DB",
            }:
                env.pop(key, None)
        env["AEXUS_NO_ACTIVATE"] = "1"
        env["AEXUS_DB_PATH"] = str(iso_db)
        env["AEXUS_ATTACHMENTS_DIR"] = str(iso_att)
        env["AEXUS_AUDIT_SIZES"] = sizes_csv
        if audit_mode == "fusion":
            env["AEXUS_FUSION_AUDIT_DIR"] = str(out_path)
            env.pop("AEXUS_AUDIT_DIR", None)
            expected_marker = "OFFSCREEN_FUSION_AUDIT_DONE"
        else:
            env["AEXUS_AUDIT_DIR"] = str(out_path)
            env.pop("AEXUS_FUSION_AUDIT_DIR", None)
            expected_marker = "OFFSCREEN_VISUAL_AUDIT_DONE"

        proc = subprocess.run(
            [str(debug_bin)],
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        if proc.returncode != 0:
            raise OffscreenAuditError(
                f"OffscreenVisualAudit failed (rc={proc.returncode}): {proc.stderr[:400]} {proc.stdout[:400]}"
            )
        if expected_marker not in proc.stdout:
            raise OffscreenAuditError(
                f"OffscreenVisualAudit did not emit {expected_marker}: stdout={proc.stdout[:400]}"
            )

        pngs = sorted(out_path.glob("*.png"))
        if not pngs:
            raise OffscreenAuditError(f"OffscreenVisualAudit produced 0 PNGs in {out_path}")

        inspections: list[dict[str, Any]] = []
        blank_failures: list[str] = []
        dim_tag_mismatches: list[str] = []
        observed_dimensions: set[tuple[int, int]] = set()

        for png in pngs:
            info = inspect_png(png)
            inspections.append(info.to_dict())
            observed_dimensions.add((info.width, info.height))
            if not info.is_non_blank:
                blank_failures.append(
                    f"{png.name} (stddev={info.luminance_stddev:.2f}, ratio={info.non_uniform_ratio:.4f})"
                )
            tag_match = re.search(r"(\d{3,4})x(\d{3,4})", png.name)
            if tag_match:
                fw, fh = int(tag_match.group(1)), int(tag_match.group(2))
                if (info.width, info.height) not in ((fw, fh), (fw * 2, fh * 2)):
                    dim_tag_mismatches.append(
                        f"{png.name}: tagged {fw}x{fh}, actual IHDR {info.width}x{info.height}"
                    )

        if blank_failures:
            raise OffscreenAuditError(f"OffscreenVisualAudit rendered blank/uniform PNGs: {blank_failures}")
        if dim_tag_mismatches:
            raise OffscreenAuditError(
                f"OffscreenVisualAudit PNG filename/IHDR dimension mismatches: {dim_tag_mismatches}"
            )

        matched_viewports: dict[str, list[dict[str, Any]]] = {}
        missing_viewports: list[str] = []
        for req_w, req_h in expected_sizes:
            key = f"{req_w}x{req_h}"
            hits: list[dict[str, Any]] = []
            for item in inspections:
                iw, ih = item["width"], item["height"]
                if (iw, ih) == (req_w, req_h):
                    hits.append({"file": Path(item["path"]).name, "ihdr": f"{iw}x{ih}", "scale": 1})
                elif (iw, ih) == (req_w * 2, req_h * 2):
                    hits.append({"file": Path(item["path"]).name, "ihdr": f"{iw}x{ih}", "scale": 2})
            if not hits:
                missing_viewports.append(key)
            else:
                matched_viewports[key] = hits

        if missing_viewports:
            observed_list = sorted(f"{w}x{h}" for w, h in observed_dimensions)
            raise OffscreenAuditError(
                f"OffscreenVisualAudit missing requested viewport renders {missing_viewports} "
                f"(AEXUS_AUDIT_SIZES={sizes_csv}, observed IHDR dimensions={observed_list})"
            )

        return {
            "binary": str(debug_bin),
            "mode": audit_mode,
            "requested_sizes": [f"{w}x{h}" for w, h in expected_sizes],
            "matched_viewports": matched_viewports,
            "observed_dimensions": sorted(f"{w}x{h}" for w, h in observed_dimensions),
            "png_count": len(inspections),
            "pngs": inspections,
            "stdout_marker": expected_marker,
        }
