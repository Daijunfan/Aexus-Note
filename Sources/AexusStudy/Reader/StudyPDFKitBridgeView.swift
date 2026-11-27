import Foundation
import SwiftUI
import AppKit
import PDFKit
import QuartzCore
import AexusCore

// MARK: - Visible PDF Page Geometry Snapshot

private struct VisiblePDFPageGeometry: Identifiable, Equatable {
    var id: Int { pageIndex }
    let pageIndex: Int
    /// Frame of this `PDFPage` converted into the flipped top-left coordinate space of the overlay container.
    let frameInOverlay: CGRect
}

private struct PendingPDFSelectionState: Equatable {
    let pageIndex: Int
    let text: String
    let boundingNormalizedRect: StudyNormalizedRect
    let lineRects: [StudyNormalizedRect]
    /// Anchor rect in top-left overlay coordinates.
    let anchorOverlayRect: CGRect
}

private struct PendingRectSnapshotState: Equatable {
    let pageIndex: Int
    let normalizedRect: StudyNormalizedRect
    let overlayRect: CGRect
    let pngData: Data
    let extractedText: String
}

// MARK: - Native AppKit PDFKit Bridge + MarginNote Interactive Overlays

public struct StudyPDFKitBridgeView: View {
    public let document: StudyDocument
    public let pdfDocument: PDFDocument
    public let excerpts: [StudyExcerpt]
    public let inkStrokes: [StudyInkStroke]
    public let selectedExcerptId: UUID?
    @ObservedObject public var controller: StudyReaderController
    public let paperTone: StudyPaperTone
    public let snapshotDirectoryURL: URL?
    public let accentColor: Color
    public let showHighlights: Bool
    public let showMarginNotes: Bool
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onDeleteExcerpt: ((UUID) -> Void)?
    public let onAddInkStroke: (StudyInkStroke) -> Void
    public let onDeleteInkStroke: (UUID) -> Void
    public let onUpdateReadingPosition: (_ pageIndex: Int, _ progress: Double) -> Void

    @State private var visiblePages: [VisiblePDFPageGeometry] = []
    @State private var overlaySize: CGSize = .zero
    @State private var pendingTextSelection: PendingPDFSelectionState? = nil
    @State private var liveMarqueePageIndex: Int? = nil
    @State private var liveMarqueeOverlayRect: CGRect? = nil
    @State private var pendingSnapshot: PendingRectSnapshotState? = nil
    @State private var commentDraft: String = ""
    @State private var isCommentInputVisible: Bool = false

    public init(
        document: StudyDocument,
        pdfDocument: PDFDocument,
        excerpts: [StudyExcerpt],
        inkStrokes: [StudyInkStroke],
        selectedExcerptId: UUID?,
        controller: StudyReaderController,
        paperTone: StudyPaperTone,
        snapshotDirectoryURL: URL?,
        accentColor: Color,
        showHighlights: Bool = true,
        showMarginNotes: Bool = true,
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void,
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void,
        onDeleteExcerpt: ((UUID) -> Void)? = nil,
        onAddInkStroke: @escaping (StudyInkStroke) -> Void,
        onDeleteInkStroke: @escaping (UUID) -> Void,
        onUpdateReadingPosition: @escaping (_ pageIndex: Int, _ progress: Double) -> Void
    ) {
        self.document = document
        self.pdfDocument = pdfDocument
        self.excerpts = excerpts
        self.inkStrokes = inkStrokes
        self.selectedExcerptId = selectedExcerptId
        self.controller = controller
        self.paperTone = paperTone
        self.snapshotDirectoryURL = snapshotDirectoryURL
        self.accentColor = accentColor
        self.showHighlights = showHighlights
        self.showMarginNotes = showMarginNotes
        self.onCreateExcerpt = onCreateExcerpt
        self.onSelectExcerpt = onSelectExcerpt
        self.onDeleteExcerpt = onDeleteExcerpt
        self.onAddInkStroke = onAddInkStroke
        self.onDeleteInkStroke = onDeleteInkStroke
        self.onUpdateReadingPosition = onUpdateReadingPosition
    }

    private var excerptsByPage: [Int: [StudyExcerpt]] {
        Dictionary(grouping: excerpts, by: \.pageIndex)
    }

    private var inkByPage: [Int: [StudyInkStroke]] {
        Dictionary(grouping: inkStrokes, by: \.pageIndex)
    }

    public var body: some View {
        let tonePalette = StudyPaperTonePalette.palette(for: paperTone)

        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                StudyPDFViewRepresentable(
                    pdfDocument: pdfDocument,
                    excerpts: showHighlights ? excerpts : [],
                    controller: controller,
                    paperTone: paperTone,
                    onVisibleGeometryChanged: { pages, containerSize in
                        if visiblePages != pages {
                            visiblePages = pages
                        }
                        if overlaySize != containerSize {
                            overlaySize = containerSize
                        }
                    },
                    onPageAndProgressChanged: { pageIdx, progress in
                        onUpdateReadingPosition(pageIdx, progress)
                    },
                    onTextSelectionChanged: { selectionState in
                        handlePDFTextSelection(selectionState)
                    },
                    onSelectExcerpt: onSelectExcerpt,
                    onDeleteExcerpt: onDeleteExcerpt,
                    onQuickShortcutKey: { shortcut in
                        handleReaderShortcut(shortcut)
                    },
                    onOptionMarqueeDrag: { phase in
                        handleMarqueeDragPhase(phase)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Per-visible-page synchronized vector & interactive overlays
                ForEach(visiblePages) { vp in
                    pageOverlayLayer(for: vp, tonePalette: tonePalette)
                }

                // Dedicated full-viewport rectangle snapshot drag host when `.rectSnapshot` is active
                if controller.interactionMode == .rectSnapshot {
                    StudyRectMarqueeInputOverlay(
                        visiblePages: visiblePages,
                        onDragChanged: { pageIdx, rectInOverlay in
                            liveMarqueePageIndex = pageIdx
                            liveMarqueeOverlayRect = rectInOverlay
                            pendingSnapshot = nil
                        },
                        onDragEnded: { pageIdx, rectInOverlay in
                            finalizeRectSnapshot(pageIndex: pageIdx, overlayRect: rectInOverlay)
                        },
                        onDragCancelled: {
                            liveMarqueePageIndex = nil
                            liveMarqueeOverlayRect = nil
                        }
                    )
                }

                // Live marquee selection preview rectangle
                if let mRect = liveMarqueeOverlayRect, mRect.width > 2, mRect.height > 2 {
                    let activeColor = Color(studyHex: controller.activeHighlightColorHex)
                    Rectangle()
                        .fill(activeColor.opacity(0.14))
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    style: StrokeStyle(lineWidth: 1.75, dash: [6, 4])
                                )
                                .foregroundStyle(activeColor)
                        )
                        .frame(width: mRect.width, height: mRect.height)
                        .position(x: mRect.midX, y: mRect.midY)
                        .allowsHitTesting(false)
                }

                // Floating confirmation popover for rectangle snapshot (when Auto-Excerpt is off)
                if let snap = pendingSnapshot {
                    rectSnapshotPopover(for: snap, containerSize: geo.size)
                }

                // Floating MarginNote color & Cloze popover for text selection
                if let sel = pendingTextSelection {
                    textSelectionPopover(for: sel, containerSize: geo.size)
                }
            }
            .background(tonePalette.backgroundColor)
        }
    }

    // MARK: - Synchronized Per-Page Overlay Layer

    @ViewBuilder
    private func pageOverlayLayer(for vp: VisiblePDFPageGeometry, tonePalette: StudyPaperTonePalette) -> some View {
        let pageFrame = vp.frameInOverlay
        let pageExcerpts = excerptsByPage[vp.pageIndex] ?? []
        let pageStrokes = inkByPage[vp.pageIndex] ?? []

        ZStack(alignment: .topLeading) {
            // 1. Existing Excerpt Highlights & Rect Snapshot Anchors (120Hz Vector Canvas — never blocks scroll or selection)
            if showHighlights && !pageExcerpts.isEmpty {
                excerptHighlightsCanvas(excerpts: pageExcerpts)
                    .frame(width: pageFrame.width, height: pageFrame.height)
                    .allowsHitTesting(false)
            }

            // 2. Greedy Anti-Collision Margin Note Pills along the right margin (ported from PdfCanvasViewport.tsx)
            if showMarginNotes {
                marginNotePillsColumn(excerpts: pageExcerpts, pageSize: pageFrame.size)
            }

            // 3. Smooth Pressure-Sensitive Ink Layer (Normalized [0, 1] per page)
            if controller.interactionMode == .inkAnnotation || !pageStrokes.isEmpty {
                StudyInkCanvasOverlay(
                    documentId: document.id,
                    pageIndex: vp.pageIndex,
                    strokes: pageStrokes,
                    isInteractive: controller.interactionMode == .inkAnnotation,
                    activeTool: controller.activeInkTool,
                    activeColorHex: controller.activeInkColorHex,
                    activeLineWidth: controller.activeInkLineWidth,
                    onAddStroke: onAddInkStroke,
                    onDeleteStroke: onDeleteInkStroke
                )
                .frame(width: pageFrame.width, height: pageFrame.height)
            }

            // 4. External Jump Pulse Spotlight Ring (`scrollToPageAndHighlight`)
            if let pulse = controller.pulseTarget, pulse.pageIndex == vp.pageIndex {
                let resolvedPulseRect: StudyNormalizedRect? = pulse.rect ?? resolveQuoteRectOnPage(
                    pageIndex: vp.pageIndex,
                    quoteText: pulse.quoteText
                )
                StudyPulseLocatorOverlay(
                    rect: resolvedPulseRect,
                    pageSize: pageFrame.size,
                    accentColor: accentColor
                )
                .id(pulse.id)
                .allowsHitTesting(false)
            }
        }
        .frame(width: max(1, pageFrame.width), height: max(1, pageFrame.height), alignment: .topLeading)
        .offset(x: pageFrame.minX, y: pageFrame.minY)
    }

    private func resolveQuoteRectOnPage(pageIndex: Int, quoteText: String?) -> StudyNormalizedRect? {
        guard let quote = quoteText?.trimmingCharacters(in: .whitespacesAndNewlines),
              quote.count >= 2,
              pageIndex >= 0,
              pageIndex < pdfDocument.pageCount,
              let page = pdfDocument.page(at: pageIndex) else {
            return nil
        }
        let needle = String(quote.prefix(48))
        let matches = pdfDocument.findString(needle, withOptions: [.caseInsensitive, .diacriticInsensitive])
        if let onThisPage = matches.first(where: { $0.pages.contains(page) }) {
            let b = onThisPage.bounds(for: page)
            if b.width > 1, b.height > 1 {
                return StudyPDFCoordinateMapper.normalizedRect(from: b, on: page)
            }
        }
        return nil
    }

    private func excerptHighlightsCanvas(excerpts pageExcerpts: [StudyExcerpt]) -> some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            for excerpt in pageExcerpts {
                guard let normRect = excerpt.rect, normRect.width > 0.002, normRect.height > 0.002 else { continue }
                let localRect = CGRect(
                    x: CGFloat(normRect.x) * size.width,
                    y: CGFloat(normRect.y) * size.height,
                    width: max(12, CGFloat(normRect.width) * size.width),
                    height: max(10, CGFloat(normRect.height) * size.height)
                )
                let isSelected = excerpt.id == selectedExcerptId
                let color = Color(studyHex: excerpt.colorHex)

                if excerpt.kind == .rectSnapshot {
                    let boxPath = Path(roundedRect: localRect, cornerRadius: 4)
                    context.fill(boxPath, with: .color(color.opacity(isSelected ? 0.20 : 0.08)))
                    context.stroke(
                        boxPath,
                        with: .color(color.opacity(isSelected ? 0.96 : 0.75)),
                        style: StrokeStyle(lineWidth: isSelected ? 2.0 : 1.3, dash: isSelected ? [] : [5, 3])
                    )
                    let badgeRect = CGRect(x: localRect.maxX - 9, y: max(1, localRect.minY - 9), width: 18, height: 18)
                    context.fill(Path(ellipseIn: badgeRect), with: .color(color))
                    if let resolvedIcon = context.resolveSymbol(id: "snap-icon") {
                        context.draw(resolvedIcon, at: CGPoint(x: badgeRect.midX, y: badgeRect.midY))
                    }
                } else {
                    let highlightPath = Path(roundedRect: localRect, cornerRadius: 3)
                    var fillCtx = context
                    fillCtx.blendMode = paperTone == .dark ? .plusLighter : .multiply
                    fillCtx.fill(highlightPath, with: .color(color.opacity(isSelected ? 0.44 : 0.30)))
                    if isSelected {
                        context.stroke(highlightPath, with: .color(color), lineWidth: 1.5)
                    } else {
                        let underline = Path { p in
                            p.move(to: CGPoint(x: localRect.minX + 1, y: localRect.maxY - 0.5))
                            p.addLine(to: CGPoint(x: localRect.maxX - 1, y: localRect.maxY - 0.5))
                        }
                        context.stroke(underline, with: .color(color.opacity(0.65)), lineWidth: 1.0)
                    }
                }
            }
        } symbols: {
            Image(systemName: "camera.fill")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Color.white)
                .tag("snap-icon")
        }
    }

    @ViewBuilder
    private func marginNotePillsColumn(excerpts pageExcerpts: [StudyExcerpt], pageSize: CGSize) -> some View {
        let annotated = pageExcerpts
            .filter { !$0.commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { ($0.rect?.y ?? 0) < ($1.rect?.y ?? 0) }

        if !annotated.isEmpty && pageSize.width > 220 {
            let placed = computeGreedyNonOverlappingOffsets(for: annotated, pageHeight: pageSize.height)
            ForEach(placed, id: \.excerpt.id) { entry in
                let color = Color(studyHex: entry.excerpt.colorHex)
                let isSelected = entry.excerpt.id == selectedExcerptId
                let pillWidth: CGFloat = 126
                let pillCenterX = max(pillWidth * 0.5 + 4, pageSize.width - pillWidth * 0.5 - 6)
                Button {
                    onSelectExcerpt(entry.excerpt)
                } label: {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(color)
                            .frame(width: 3, height: 14)
                        Text(entry.excerpt.commentText.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(StudyDesignTokens.primaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: pillWidth, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudyDesignTokens.cardBackground.opacity(0.95))
                            .shadow(color: Color.black.opacity(0.10), radius: 4, x: 0, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(isSelected ? color : StudyDesignTokens.subtleBorder, lineWidth: isSelected ? 1.4 : 0.6)
                    )
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .contextMenu {
                    Button("查看卡片详情") {
                        onSelectExcerpt(entry.excerpt)
                    }
                    if let onDeleteExcerpt {
                        Divider()
                        Button("删除此摘录", role: .destructive) {
                            onDeleteExcerpt(entry.excerpt.id)
                        }
                    }
                }
                .position(x: pillCenterX, y: entry.yOffset + 11)
            }
        }
    }

    private func computeGreedyNonOverlappingOffsets(
        for items: [StudyExcerpt],
        pageHeight: CGFloat
    ) -> [(excerpt: StudyExcerpt, yOffset: CGFloat)] {
        var output: [(StudyExcerpt, CGFloat)] = []
        var lastY: CGFloat = -30
        let minSpacing: CGFloat = max(24, pageHeight * 0.045)
        for item in items {
            let rawY = CGFloat(item.rect?.y ?? 0.08) * pageHeight
            let resolvedY = min(max(8, max(rawY, lastY + minSpacing)), max(8, pageHeight - 28))
            output.append((item, resolvedY))
            lastY = resolvedY
        }
        return output
    }

    // MARK: - Selection & Snapshot Popovers

    private func textSelectionPopover(for sel: PendingPDFSelectionState, containerSize: CGSize) -> some View {
        let placeBelow = sel.anchorOverlayRect.minY < 76
        let clampedX = min(max(185, sel.anchorOverlayRect.midX), max(185, containerSize.width - 185))
        let targetY = placeBelow
            ? min(containerSize.height - 48, sel.anchorOverlayRect.maxY + 34)
            : max(42, sel.anchorOverlayRect.minY - (isCommentInputVisible ? 54 : 30))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ForEach(Array(StudyDesignTokens.highlightSwatches.enumerated()), id: \.element.id) { idx, swatch in
                    let isCurrent = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                    Button {
                        controller.activeHighlightColorHex = swatch.hex
                        commitTextSelectionExcerpt(
                            sel,
                            colorHex: swatch.hex,
                            createCloze: false,
                            comment: commentDraft
                        )
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 17, height: 17)
                            .overlay(
                                Circle()
                                    .stroke(isCurrent ? StudyDesignTokens.primaryText : Color.black.opacity(0.16), lineWidth: isCurrent ? 2 : 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("\(swatch.label)高亮摘录 (快捷键 \(idx + 1))")
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 18)

                Button {
                    commitTextSelectionExcerpt(
                        sel,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: false,
                        comment: commentDraft
                    )
                } label: {
                    Label("摘录卡", systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .help("创建摘录卡片 (E)")
                .studyPointingHand()

                Button {
                    commitTextSelectionExcerpt(
                        sel,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: true,
                        comment: commentDraft
                    )
                } label: {
                    Label("挖空 Cloze", systemImage: "rectangle.dashed")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .help("一键生成 {{c1::...}} 闪卡 (C)")
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isCommentInputVisible.toggle()
                    }
                } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCommentInputVisible ? accentColor : StudyDesignTokens.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("添加读书批注")
                .studyPointingHand()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sel.text, forType: .string)
                    pendingTextSelection = nil
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("复制文本")
                .studyPointingHand()
            }

            if isCommentInputVisible {
                HStack(spacing: 6) {
                    TextField("输入批注并回车制卡…", text: $commentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit {
                            commitTextSelectionExcerpt(
                                sel,
                                colorHex: controller.activeHighlightColorHex,
                                createCloze: false,
                                comment: commentDraft
                            )
                        }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
        .position(x: clampedX, y: targetY)
    }

    private func rectSnapshotPopover(for snap: PendingRectSnapshotState, containerSize: CGSize) -> some View {
        let clampedX = min(max(170, snap.overlayRect.midX), max(170, containerSize.width - 170))
        let targetY = min(containerSize.height - 46, snap.overlayRect.maxY + 32)

        return HStack(spacing: 8) {
            if let nsImg = NSImage(data: snap.pngData) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.5))
            }

            ForEach(StudyDesignTokens.highlightSwatches.prefix(5)) { swatch in
                Button {
                    controller.activeHighlightColorHex = swatch.hex
                    commitRectSnapshot(snap, colorHex: swatch.hex, createCloze: false)
                } label: {
                    Circle()
                        .fill(swatch.color)
                        .frame(width: 15, height: 15)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            Button {
                commitRectSnapshot(snap, colorHex: controller.activeHighlightColorHex, createCloze: false)
            } label: {
                Label("保存截图摘录卡", systemImage: "camera.viewfinder")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .studyPointingHand()

            Button {
                pendingSnapshot = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
        .position(x: clampedX, y: targetY)
    }

    // MARK: - Selection & Snapshot Handlers

    private func handlePDFTextSelection(_ state: PendingPDFSelectionState?) {
        guard controller.interactionMode == .selectText else {
            pendingTextSelection = nil
            return
        }
        guard let state, !state.text.isEmpty else {
            pendingTextSelection = nil
            isCommentInputVisible = false
            commentDraft = ""
            return
        }
        if controller.isAutoExcerptEnabled {
            commitTextSelectionExcerpt(
                state,
                colorHex: controller.activeHighlightColorHex,
                createCloze: false,
                comment: ""
            )
        } else {
            pendingTextSelection = state
        }
    }

    private func handleReaderShortcut(_ shortcut: PDFReaderQuickShortcut) {
        guard let sel = pendingTextSelection else { return }
        switch shortcut {
        case .colorIndex(let idx):
            let swatches = StudyDesignTokens.highlightSwatches
            guard idx >= 0, idx < swatches.count else { return }
            let hex = swatches[idx].hex
            controller.activeHighlightColorHex = hex
            commitTextSelectionExcerpt(sel, colorHex: hex, createCloze: false, comment: commentDraft)
        case .excerptInstant:
            commitTextSelectionExcerpt(sel, colorHex: controller.activeHighlightColorHex, createCloze: false, comment: commentDraft)
        case .clozeInstant:
            commitTextSelectionExcerpt(sel, colorHex: controller.activeHighlightColorHex, createCloze: true, comment: commentDraft)
        }
    }

    private func commitTextSelectionExcerpt(
        _ sel: PendingPDFSelectionState,
        colorHex: String,
        createCloze: Bool,
        comment: String
    ) {
        let draft = StudyExcerptDraft(
            kind: .text,
            pageIndex: sel.pageIndex,
            rect: sel.boundingNormalizedRect,
            lineRects: sel.lineRects,
            quoteText: sel.text,
            cardTitle: StudyReaderClozeHelper.conciseCardTitle(from: sel.text),
            commentText: comment,
            colorHex: colorHex,
            annotationStyle: controller.activeAnnotationStyle,
            createClozeFlashcard: createCloze,
            clozeSourceText: createCloze ? StudyReaderClozeHelper.makeInstantCloze(from: sel.text) : nil
        )
        onCreateExcerpt(draft)
        pendingTextSelection = nil
        commentDraft = ""
        isCommentInputVisible = false
    }

    private func handleMarqueeDragPhase(_ phase: OptionMarqueePhase) {
        switch phase {
        case .changed(let pageIdx, let overlayRect):
            liveMarqueePageIndex = pageIdx
            liveMarqueeOverlayRect = overlayRect
            pendingTextSelection = nil
        case .ended(let pageIdx, let overlayRect):
            finalizeRectSnapshot(pageIndex: pageIdx, overlayRect: overlayRect)
        case .cancelled:
            liveMarqueePageIndex = nil
            liveMarqueeOverlayRect = nil
        }
    }

    private func finalizeRectSnapshot(pageIndex: Int, overlayRect: CGRect) {
        liveMarqueePageIndex = nil
        liveMarqueeOverlayRect = nil

        guard let vp = visiblePages.first(where: { $0.pageIndex == pageIndex }),
              pageIndex >= 0,
              pageIndex < pdfDocument.pageCount,
              let pdfPage = pdfDocument.page(at: pageIndex) else {
            return
        }

        let norm = StudyPDFCoordinateMapper.normalizedRect(fromOverlayRect: overlayRect, in: vp.frameInOverlay)
        // Enforce 1.5% minimum box threshold matching Aexus-Bot
        guard norm.width >= 0.015, norm.height >= 0.015 else { return }

        guard let captured = StudyPDFCoordinateMapper.captureSnapshotPNG(from: pdfPage, normalizedRect: norm, scale: 2.0) else {
            return
        }

        let snapState = PendingRectSnapshotState(
            pageIndex: pageIndex,
            normalizedRect: norm,
            overlayRect: overlayRect.standardized,
            pngData: captured.pngData,
            extractedText: captured.extractedText
        )

        if controller.isAutoExcerptEnabled {
            commitRectSnapshot(snapState, colorHex: controller.activeHighlightColorHex, createCloze: false)
        } else {
            pendingSnapshot = snapState
        }
    }

    private func commitRectSnapshot(
        _ snap: PendingRectSnapshotState,
        colorHex: String,
        createCloze: Bool
    ) {
        let savedPath = StudyPDFCoordinateMapper.saveSnapshotPNG(
            snap.pngData,
            documentId: document.id,
            pageIndex: snap.pageIndex,
            in: snapshotDirectoryURL
        )
        let autoTitle = snap.extractedText.isEmpty
            ? "图表摘录 · P.\(snap.pageIndex + 1)"
            : StudyReaderClozeHelper.conciseCardTitle(from: snap.extractedText)

        let draft = StudyExcerptDraft(
            kind: .rectSnapshot,
            pageIndex: snap.pageIndex,
            rect: snap.normalizedRect,
            quoteText: snap.extractedText,
            cardTitle: autoTitle,
            commentText: "",
            colorHex: colorHex,
            annotationStyle: .box,
            createClozeFlashcard: createCloze,
            snapshotPNGData: snap.pngData,
            snapshotImagePath: savedPath
        )
        onCreateExcerpt(draft)
        pendingSnapshot = nil
    }
}

// MARK: - Concentric Pulse Spotlight Locator Overlay (`scrollToPageAndHighlight`)

public struct StudyPulseLocatorOverlay: View {
    public let rect: StudyNormalizedRect?
    public let pageSize: CGSize
    public let accentColor: Color

    @State private var isPulsing: Bool = false

    public var body: some View {
        let norm = rect ?? StudyNormalizedRect(x: 0.06, y: 0.08, width: 0.88, height: 0.14)
        let box = CGRect(
            x: CGFloat(norm.x) * pageSize.width,
            y: CGFloat(norm.y) * pageSize.height,
            width: max(48, CGFloat(norm.width) * pageSize.width),
            height: max(24, CGFloat(norm.height) * pageSize.height)
        ).insetBy(dx: -6, dy: -5)

        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accentColor.opacity(isPulsing ? 0.10 : 0.28))

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(accentColor, lineWidth: isPulsing ? 1.5 : 3.0)
                .scaleEffect(isPulsing ? 1.04 : 0.98)
        }
        .frame(width: max(20, box.width), height: max(18, box.height))
        .position(x: box.midX, y: box.midY)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.55).repeatCount(3, autoreverses: true)) {
                isPulsing = true
            }
        }
    }
}

// MARK: - Dedicated Rect Marquee Drag Host View

private struct StudyRectMarqueeInputOverlay: NSViewRepresentable {
    let visiblePages: [VisiblePDFPageGeometry]
    var onDragChanged: (Int, CGRect) -> Void
    var onDragEnded: (Int, CGRect) -> Void
    var onDragCancelled: () -> Void

    func makeNSView(context: Context) -> StudyFlippedMarqueeNSView {
        let v = StudyFlippedMarqueeNSView()
        v.visiblePages = visiblePages
        v.onDragChanged = onDragChanged
        v.onDragEnded = onDragEnded
        v.onDragCancelled = onDragCancelled
        return v
    }

    func updateNSView(_ nsView: StudyFlippedMarqueeNSView, context: Context) {
        nsView.visiblePages = visiblePages
        nsView.onDragChanged = onDragChanged
        nsView.onDragEnded = onDragEnded
        nsView.onDragCancelled = onDragCancelled
    }
}

private final class StudyFlippedMarqueeNSView: NSView {
    var visiblePages: [VisiblePDFPageGeometry] = []
    var onDragChanged: ((Int, CGRect) -> Void)?
    var onDragEnded: ((Int, CGRect) -> Void)?
    var onDragCancelled: (() -> Void)?

    private var dragPageIndex: Int?
    private var dragPageFrame: CGRect = .zero
    private var dragStart: CGPoint = .zero

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = visiblePages.first(where: { $0.frameInOverlay.contains(pt) }) else { return }
        dragPageIndex = hit.pageIndex
        dragPageFrame = hit.frameInOverlay
        dragStart = pt
        onDragChanged?(hit.pageIndex, CGRect(origin: pt, size: .zero))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pageIdx = dragPageIndex else { return }
        let rawPt = convert(event.locationInWindow, from: nil)
        let clampedPt = CGPoint(
            x: min(dragPageFrame.maxX, max(dragPageFrame.minX, rawPt.x)),
            y: min(dragPageFrame.maxY, max(dragPageFrame.minY, rawPt.y))
        )
        let rect = CGRect(
            x: min(dragStart.x, clampedPt.x),
            y: min(dragStart.y, clampedPt.y),
            width: abs(clampedPt.x - dragStart.x),
            height: abs(clampedPt.y - dragStart.y)
        )
        onDragChanged?(pageIdx, rect)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pageIdx = dragPageIndex else { return }
        defer { dragPageIndex = nil }
        let rawPt = convert(event.locationInWindow, from: nil)
        let clampedPt = CGPoint(
            x: min(dragPageFrame.maxX, max(dragPageFrame.minX, rawPt.x)),
            y: min(dragPageFrame.maxY, max(dragPageFrame.minY, rawPt.y))
        )
        let rect = CGRect(
            x: min(dragStart.x, clampedPt.x),
            y: min(dragStart.y, clampedPt.y),
            width: abs(clampedPt.x - dragStart.x),
            height: abs(clampedPt.y - dragStart.y)
        )
        onDragEnded?(pageIdx, rect)
    }

    override func scrollWheel(with event: NSEvent) {
        if let root = window?.contentView,
           let targetScroll = findUnderlyingScrollView(at: event.locationInWindow, in: root) {
            targetScroll.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if let root = window?.contentView,
           let targetScroll = findUnderlyingScrollView(at: event.locationInWindow, in: root) {
            targetScroll.magnify(with: event)
            return
        }
        super.magnify(with: event)
    }

    private func findUnderlyingScrollView(at windowPoint: CGPoint, in view: NSView) -> NSScrollView? {
        guard !view.isHidden, view !== self else { return nil }
        let ptInView = view.convert(windowPoint, from: nil)
        guard view.bounds.contains(ptInView) else { return nil }
        for sub in view.subviews.reversed() {
            if let found = findUnderlyingScrollView(at: windowPoint, in: sub) {
                return found
            }
        }
        return view as? NSScrollView
    }
}

// MARK: - AppKit PDFView Subclass & NSViewRepresentable Coordinator

private enum PDFReaderQuickShortcut {
    case colorIndex(Int)
    case excerptInstant
    case clozeInstant
}

private enum OptionMarqueePhase {
    case changed(Int, CGRect)
    case ended(Int, CGRect)
    case cancelled
}

private struct StudyPDFViewRepresentable: NSViewRepresentable {
    let pdfDocument: PDFDocument
    let excerpts: [StudyExcerpt]
    @ObservedObject var controller: StudyReaderController
    let paperTone: StudyPaperTone
    let onVisibleGeometryChanged: ([VisiblePDFPageGeometry], CGSize) -> Void
    let onPageAndProgressChanged: (Int, Double) -> Void
    let onTextSelectionChanged: (PendingPDFSelectionState?) -> Void
    let onSelectExcerpt: (StudyExcerpt) -> Void
    let onDeleteExcerpt: ((UUID) -> Void)?
    let onQuickShortcutKey: (PDFReaderQuickShortcut) -> Void
    let onOptionMarqueeDrag: (OptionMarqueePhase) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> StudyInteractivePDFView {
        let pdfView = StudyInteractivePDFView()
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.displayDirection = .vertical
        pdfView.displayMode = controller.pageLayout == .twoPageSpread ? .twoUpContinuous : .singlePageContinuous
        pdfView.document = pdfDocument
        pdfView.coordinator = context.coordinator
        context.coordinator.attach(to: pdfView)

        let startPage = min(max(0, controller.currentPageIndex), max(0, pdfDocument.pageCount - 1))
        if startPage > 0, let target = pdfDocument.page(at: startPage) {
            pdfView.go(to: target)
        }
        applyPaperToneFilter(to: pdfView, tone: paperTone)
        return pdfView
    }

    func updateNSView(_ pdfView: StudyInteractivePDFView, context: Context) {
        context.coordinator.parent = self

        if pdfView.document !== pdfDocument {
            pdfView.document = pdfDocument
            context.coordinator.lastHandledNavToken = -1
            context.coordinator.publishGeometryAndPage()
        }

        let desiredDisplay: PDFDisplayMode = controller.pageLayout == .twoPageSpread ? .twoUpContinuous : .singlePageContinuous
        if pdfView.displayMode != desiredDisplay {
            pdfView.displayMode = desiredDisplay
            context.coordinator.publishGeometryAndPage()
        }

        if context.coordinator.appliedRotation != controller.pageRotationDegrees {
            context.coordinator.appliedRotation = controller.pageRotationDegrees
            for idx in 0..<pdfDocument.pageCount {
                pdfDocument.page(at: idx)?.rotation = controller.pageRotationDegrees
            }
            pdfView.layoutDocumentView()
            context.coordinator.publishGeometryAndPage()
        }

        if context.coordinator.lastZoomResetToken != controller.zoomResetToken {
            context.coordinator.lastZoomResetToken = controller.zoomResetToken
            pdfView.autoScales = true
        } else if context.coordinator.lastZoomCommandToken != controller.zoomCommandToken {
            context.coordinator.lastZoomCommandToken = controller.zoomCommandToken
            let baseScale = pdfView.scaleFactorForSizeToFit > 0 ? pdfView.scaleFactorForSizeToFit : 1.0
            pdfView.autoScales = false
            pdfView.scaleFactor = max(pdfView.minScaleFactor, min(pdfView.maxScaleFactor, baseScale * controller.zoomScale))
        }

        if context.coordinator.lastHandledNavToken != controller.navigationRequestToken {
            context.coordinator.lastHandledNavToken = controller.navigationRequestToken
            if let reqPage = controller.requestedPageIndex,
               reqPage >= 0,
               reqPage < pdfDocument.pageCount,
               let targetPage = pdfDocument.page(at: reqPage) {
                if let pulseRect = controller.pulseTarget?.rect, pulseRect.width > 0.002 {
                    let pdfRect = StudyPDFCoordinateMapper.pdfRect(from: pulseRect, on: targetPage)
                    pdfView.go(to: pdfRect, on: targetPage)
                } else if let quote = controller.pulseTarget?.quoteText?.trimmingCharacters(in: .whitespacesAndNewlines),
                          quote.count >= 2,
                          let hitSel = pdfDocument.findString(String(quote.prefix(48)), withOptions: [.caseInsensitive, .diacriticInsensitive])
                            .first(where: { $0.pages.contains(targetPage) }) {
                    let pdfRect = hitSel.bounds(for: targetPage)
                    if pdfRect.width > 1, pdfRect.height > 1 {
                        pdfView.go(to: pdfRect, on: targetPage)
                    } else {
                        pdfView.go(to: targetPage)
                    }
                } else {
                    pdfView.go(to: targetPage)
                }
            }
            DispatchQueue.main.async {
                context.coordinator.publishGeometryAndPage()
            }
        }

        if context.coordinator.appliedPaperTone != paperTone {
            context.coordinator.appliedPaperTone = paperTone
            applyPaperToneFilter(to: pdfView, tone: paperTone)
        }
    }

    private func applyPaperToneFilter(to pdfView: PDFView, tone: StudyPaperTone) {
        let palette = StudyPaperTonePalette.palette(for: tone)
        pdfView.backgroundColor = palette.nsBackgroundColor
        pdfView.wantsLayer = true

        switch tone {
        case .paper:
            pdfView.contentFilters = []
        case .sepia:
            if let sepia = CIFilter(name: "CISepiaTone") {
                sepia.setValue(0.26, forKey: kCIInputIntensityKey)
                pdfView.contentFilters = [sepia]
            }
        case .dark:
            var filters: [CIFilter] = []
            if let invert = CIFilter(name: "CIColorInvert") {
                filters.append(invert)
            }
            if let controls = CIFilter(name: "CIColorControls") {
                controls.setValue(0.88, forKey: kCIInputContrastKey)
                controls.setValue(-0.03, forKey: kCIInputBrightnessKey)
                filters.append(controls)
            }
            pdfView.contentFilters = filters
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: StudyPDFViewRepresentable
        weak var pdfView: StudyInteractivePDFView?
        var lastHandledNavToken: Int = 0
        var lastZoomResetToken: Int = 0
        var lastZoomCommandToken: Int = 0
        var appliedRotation: Int = 0
        var appliedPaperTone: StudyPaperTone?

        init(parent: StudyPDFViewRepresentable) {
            self.parent = parent
        }

        func attach(to view: StudyInteractivePDFView) {
            self.pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handleViewChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleViewChanged(_:)), name: .PDFViewScaleChanged, object: view)
            nc.addObserver(self, selector: #selector(handleViewChanged(_:)), name: .PDFViewVisiblePagesChanged, object: view)
            nc.addObserver(self, selector: #selector(handleFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: view)

            if let scrollView = view.enclosingScrollView ?? view.subviews.compactMap({ $0 as? NSScrollView }).first {
                scrollView.contentView.postsBoundsChangedNotifications = true
                nc.addObserver(
                    self,
                    selector: #selector(handleScrollBoundsChanged(_:)),
                    name: NSView.boundsDidChangeNotification,
                    object: scrollView.contentView
                )
            }

            DispatchQueue.main.async { [weak self] in
                self?.publishGeometryAndPage()
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func handleViewChanged(_ note: Notification) {
            publishGeometryAndPage()
        }

        @objc private func handleFrameChanged(_ note: Notification) {
            publishGeometryAndPage()
        }

        @objc private func handleScrollBoundsChanged(_ note: Notification) {
            publishGeometryAndPage()
        }

        func publishGeometryAndPage() {
            guard let pdfView, let doc = pdfView.document, doc.pageCount > 0 else { return }
            let viewBounds = pdfView.bounds
            guard viewBounds.width > 1, viewBounds.height > 1 else { return }

            let visible = pdfView.visiblePages
            var geometries: [VisiblePDFPageGeometry] = []
            geometries.reserveCapacity(visible.count)

            for page in visible {
                let idx = doc.index(for: page)
                guard idx != NSNotFound else { continue }
                let pageBounds = page.bounds(for: .cropBox)
                let rectInPDFView = pdfView.convert(pageBounds, from: page)
                // Flip from AppKit bottom-left (`PDFView`) to SwiftUI top-left!
                let flippedRect = CGRect(
                    x: rectInPDFView.minX,
                    y: viewBounds.height - rectInPDFView.maxY,
                    width: rectInPDFView.width,
                    height: rectInPDFView.height
                )
                geometries.append(VisiblePDFPageGeometry(pageIndex: idx, frameInOverlay: flippedRect))
            }
            geometries.sort { $0.pageIndex < $1.pageIndex }
            parent.onVisibleGeometryChanged(geometries, viewBounds.size)

            let fit = pdfView.scaleFactorForSizeToFit
            if fit > 0.05 && pdfView.scaleFactor > 0.05 {
                let liveZoom = min(3.0, max(0.35, (pdfView.scaleFactor / fit * 100).rounded() / 100))
                if abs(parent.controller.zoomScale - liveZoom) >= 0.03 {
                    parent.controller.zoomScale = liveZoom
                }
            }

            if let current = pdfView.currentPage {
                let pageIdx = doc.index(for: current)
                if pageIdx != NSNotFound {
                    let progress = doc.pageCount > 1
                        ? Double(pageIdx + 1) / Double(doc.pageCount)
                        : 1.0
                    if parent.controller.currentPageIndex != pageIdx {
                        parent.controller.currentPageIndex = pageIdx
                    }
                    if abs(parent.controller.readingProgress - progress) > 0.002 {
                        parent.controller.readingProgress = progress
                    }
                    parent.onPageAndProgressChanged(pageIdx, progress)
                }
            }
        }

        func publishMouseUpSelection() {
            guard let pdfView, let doc = pdfView.document else { return }
            guard let selection = pdfView.currentSelection,
                  let rawString = selection.string?.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawString.isEmpty,
                  let firstPage = selection.pages.first else {
                parent.onTextSelectionChanged(nil)
                return
            }

            let pageIdx = doc.index(for: firstPage)
            guard pageIdx != NSNotFound else { return }

            let fullBoundsOnPage = selection.bounds(for: firstPage)
            let normBounding = StudyPDFCoordinateMapper.normalizedRect(from: fullBoundsOnPage, on: firstPage)

            let lineSelections = selection.selectionsByLine()
            let lineRects: [StudyNormalizedRect] = lineSelections.compactMap { lineSel in
                guard lineSel.pages.contains(firstPage) else { return nil }
                let b = lineSel.bounds(for: firstPage)
                guard b.width > 0.5, b.height > 0.5 else { return nil }
                return StudyPDFCoordinateMapper.normalizedRect(from: b, on: firstPage)
            }

            let rectInPDFView = pdfView.convert(fullBoundsOnPage, from: firstPage)
            let flippedAnchor = CGRect(
                x: rectInPDFView.minX,
                y: pdfView.bounds.height - rectInPDFView.maxY,
                width: rectInPDFView.width,
                height: rectInPDFView.height
            )

            parent.onTextSelectionChanged(
                PendingPDFSelectionState(
                    pageIndex: pageIdx,
                    text: rawString,
                    boundingNormalizedRect: normBounding,
                    lineRects: lineRects,
                    anchorOverlayRect: flippedAnchor
                )
            )
        }
    }
}

private final class StudyInteractivePDFView: PDFView {
    weak var coordinator: StudyPDFViewRepresentable.Coordinator?
    private var optionDragPage: PDFPage?
    private var optionDragPageIndex: Int?
    private var optionDragStartFlipped: CGPoint = .zero
    private var mouseDownLocationInView: CGPoint = .zero
    private var contextTargetExcerpt: StudyExcerpt?

    override func mouseDown(with event: NSEvent) {
        let ptInView = convert(event.locationInWindow, from: nil)
        mouseDownLocationInView = ptInView

        if event.modifierFlags.contains(.option), let doc = document {
            if let page = page(for: ptInView, nearest: true) {
                let idx = doc.index(for: page)
                if idx != NSNotFound {
                    optionDragPage = page
                    optionDragPageIndex = idx
                    let flipped = CGPoint(x: ptInView.x, y: bounds.height - ptInView.y)
                    optionDragStartFlipped = flipped
                    coordinator?.parent.onOptionMarqueeDrag(.changed(idx, CGRect(origin: flipped, size: .zero)))
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let idx = optionDragPageIndex {
            let ptInView = convert(event.locationInWindow, from: nil)
            let flipped = CGPoint(x: ptInView.x, y: bounds.height - ptInView.y)
            let rect = CGRect(
                x: min(optionDragStartFlipped.x, flipped.x),
                y: min(optionDragStartFlipped.y, flipped.y),
                width: abs(flipped.x - optionDragStartFlipped.x),
                height: abs(flipped.y - optionDragStartFlipped.y)
            )
            coordinator?.parent.onOptionMarqueeDrag(.changed(idx, rect))
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if let idx = optionDragPageIndex {
            optionDragPage = nil
            optionDragPageIndex = nil
            let ptInView = convert(event.locationInWindow, from: nil)
            let flipped = CGPoint(x: ptInView.x, y: bounds.height - ptInView.y)
            let rect = CGRect(
                x: min(optionDragStartFlipped.x, flipped.x),
                y: min(optionDragStartFlipped.y, flipped.y),
                width: abs(flipped.x - optionDragStartFlipped.x),
                height: abs(flipped.y - optionDragStartFlipped.y)
            )
            coordinator?.parent.onOptionMarqueeDrag(.ended(idx, rect))
            return
        }
        super.mouseUp(with: event)
        coordinator?.publishMouseUpSelection()

        let ptInView = convert(event.locationInWindow, from: nil)
        let dragDist = hypot(ptInView.x - mouseDownLocationInView.x, ptInView.y - mouseDownLocationInView.y)
        let hasTextSelection = !(currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if dragDist < 4.5, !hasTextSelection, let hit = hitTestExcerpt(atViewPoint: ptInView) {
            coordinator?.parent.onSelectExcerpt(hit)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let ptInView = convert(event.locationInWindow, from: nil)
        if let hit = hitTestExcerpt(atViewPoint: ptInView) {
            contextTargetExcerpt = hit
            let menu = NSMenu(title: "Excerpt")
            let inspectItem = NSMenuItem(title: "查看卡片详情", action: #selector(handleInspectContextExcerpt), keyEquivalent: "")
            inspectItem.target = self
            menu.addItem(inspectItem)

            if !hit.quoteText.isEmpty {
                let copyItem = NSMenuItem(title: "复制摘录内容", action: #selector(handleCopyContextExcerpt), keyEquivalent: "")
                copyItem.target = self
                menu.addItem(copyItem)
            }

            if coordinator?.parent.onDeleteExcerpt != nil {
                menu.addItem(.separator())
                let deleteItem = NSMenuItem(title: "删除此摘录", action: #selector(handleDeleteContextExcerpt), keyEquivalent: "")
                deleteItem.target = self
                menu.addItem(deleteItem)
            }
            return menu
        }
        return super.menu(for: event)
    }

    @objc private func handleInspectContextExcerpt() {
        guard let target = contextTargetExcerpt else { return }
        coordinator?.parent.onSelectExcerpt(target)
    }

    @objc private func handleCopyContextExcerpt() {
        guard let target = contextTargetExcerpt, !target.quoteText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(target.quoteText, forType: .string)
    }

    @objc private func handleDeleteContextExcerpt() {
        guard let target = contextTargetExcerpt else { return }
        coordinator?.parent.onDeleteExcerpt?(target.id)
    }

    private func hitTestExcerpt(atViewPoint ptInView: CGPoint) -> StudyExcerpt? {
        guard let doc = document,
              let page = page(for: ptInView, nearest: false) else {
            return nil
        }
        let pageIdx = doc.index(for: page)
        guard pageIdx != NSNotFound else { return nil }
        let pageBounds = page.bounds(for: .cropBox)
        guard pageBounds.width > 1, pageBounds.height > 1 else { return nil }

        let ptOnPage = convert(ptInView, to: page)
        let normX = Double((ptOnPage.x - pageBounds.minX) / pageBounds.width)
        let normY = Double(1.0 - ((ptOnPage.y - pageBounds.minY) / pageBounds.height))

        let candidates = (coordinator?.parent.excerpts ?? []).filter { $0.pageIndex == pageIdx }
        for excerpt in candidates.reversed() {
            guard let r = excerpt.rect, r.width > 0.002, r.height > 0.002 else { continue }
            if normX >= r.x - 0.006, normX <= r.x + r.width + 0.006,
               normY >= r.y - 0.005, normY <= r.y + r.height + 0.005 {
                return excerpt
            }
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.isEmpty, currentSelection?.string?.isEmpty == false, let chars = event.charactersIgnoringModifiers?.lowercased() {
            if let num = Int(chars), (1...8).contains(num) {
                coordinator?.parent.onQuickShortcutKey(.colorIndex(num - 1))
                clearSelection()
                return
            }
            if chars == "e" {
                coordinator?.parent.onQuickShortcutKey(.excerptInstant)
                clearSelection()
                return
            }
            if chars == "c" {
                coordinator?.parent.onQuickShortcutKey(.clozeInstant)
                clearSelection()
                return
            }
        }
        super.keyDown(with: event)
    }
}
