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

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var visiblePages: [VisiblePDFPageGeometry] = []
    @State private var overlaySize: CGSize = .zero
    @State private var pendingTextSelection: PendingPDFSelectionState? = nil
    @State private var liveMarqueePageIndex: Int? = nil
    @State private var liveMarqueeOverlayRect: CGRect? = nil
    @State private var pendingSnapshot: PendingRectSnapshotState? = nil
    @State private var commentDraft: String = ""
    @State private var isCommentInputVisible: Bool = false
    @State private var cachedExcerptsByPage: [Int: [StudyExcerpt]] = [:]
    @State private var cachedInkByPage: [Int: [StudyInkStroke]] = [:]
    @State private var hasGroupedOverlays: Bool = false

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

    private func rebuildOverlayPageCaches() {
        cachedExcerptsByPage = Dictionary(grouping: excerpts, by: \.pageIndex)
        cachedInkByPage = Dictionary(grouping: inkStrokes, by: \.pageIndex)
        hasGroupedOverlays = true
    }

    public var body: some View {
        let _ = i18n.isEnglish
        let tonePalette = StudyPaperTonePalette.palette(for: paperTone)
        let groupedExcerpts = hasGroupedOverlays ? cachedExcerptsByPage : Dictionary(grouping: excerpts, by: \.pageIndex)
        let groupedInk = hasGroupedOverlays ? cachedInkByPage : Dictionary(grouping: inkStrokes, by: \.pageIndex)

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
                    pageOverlayLayer(
                        for: vp,
                        pageExcerpts: groupedExcerpts[vp.pageIndex] ?? [],
                        pageStrokes: groupedInk[vp.pageIndex] ?? [],
                        tonePalette: tonePalette
                    )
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
        .onAppear { rebuildOverlayPageCaches() }
        .onChange(of: excerpts) { _, _ in
            cachedExcerptsByPage = Dictionary(grouping: excerpts, by: \.pageIndex)
            hasGroupedOverlays = true
        }
        .onChange(of: inkStrokes) { _, _ in
            cachedInkByPage = Dictionary(grouping: inkStrokes, by: \.pageIndex)
            hasGroupedOverlays = true
        }
    }

    // MARK: - Synchronized Per-Page Overlay Layer

    @ViewBuilder
    private func pageOverlayLayer(
        for vp: VisiblePDFPageGeometry,
        pageExcerpts: [StudyExcerpt],
        pageStrokes: [StudyInkStroke],
        tonePalette: StudyPaperTonePalette
    ) -> some View {
        let pageFrame = vp.frameInOverlay

        ZStack(alignment: .topLeading) {
            // 1. Existing Excerpt Highlights & Rect Snapshot Anchors (120Hz Vector Canvas — never blocks scroll or selection)
            if showHighlights && !pageExcerpts.isEmpty {
                excerptHighlightsCanvas(excerpts: pageExcerpts)
                    .frame(width: pageFrame.width, height: pageFrame.height)
                    .allowsHitTesting(false)
            }

            // 2. Non-Overlapping Margin Note Indicators (sleek margin pins in narrow/split panes, harmonized with active paper tone)
            if showMarginNotes {
                marginNotePillsColumn(excerpts: pageExcerpts, pageSize: pageFrame.size, tonePalette: tonePalette)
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
                Group {
                    if pulse.isSearchMatch {
                        if let rect = pulse.rect, rect.isValid {
                            searchMatchOutline(rect, pageSize: pageFrame.size)
                        }
                    } else {
                        StudyPulseLocatorOverlay(
                            rect: pulse.rect ?? resolveQuoteRectOnPage(pageIndex: vp.pageIndex, quoteText: pulse.quoteText),
                            pageSize: pageFrame.size,
                            accentColor: accentColor
                        )
                    }
                }
                .id(pulse.id)
                .allowsHitTesting(false)
            }
        }
        .frame(width: max(1, pageFrame.width), height: max(1, pageFrame.height), alignment: .topLeading)
        .offset(x: pageFrame.minX, y: pageFrame.minY)
    }

    private func searchMatchOutline(_ rect: StudyNormalizedRect, pageSize: CGSize) -> some View {
        let box = CGRect(
            x: CGFloat(rect.x) * pageSize.width,
            y: CGFloat(rect.y) * pageSize.height,
            width: CGFloat(rect.width) * pageSize.width,
            height: CGFloat(rect.height) * pageSize.height
        ).insetBy(dx: -1.5, dy: -1.5)
        let shape = RoundedRectangle(cornerRadius: 2.5)
        return shape.fill(accentColor.opacity(0.16))
            .overlay(shape.strokeBorder(accentColor, lineWidth: 1.2))
            .frame(width: box.width, height: box.height)
            .position(x: box.midX, y: box.midY)
    }

    private func resolveQuoteRectOnPage(pageIndex: Int, quoteText: String?) -> StudyNormalizedRect? {
        guard let page = pdfDocument.page(at: pageIndex),
              let bounds = StudyPDFSourceGeometry.quoteBounds(quoteText, on: page) else { return nil }
        return StudyPDFCoordinateMapper.normalizedRect(from: bounds, on: page)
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
                    let outline = Path(roundedRect: localRect, cornerRadius: 3)
                    switch excerpt.kind {
                    case .underline, .strikethrough:
                        let y = excerpt.kind == .underline ? localRect.maxY - 1 : localRect.midY
                        let line = Path { path in
                            path.move(to: CGPoint(x: localRect.minX, y: y))
                            path.addLine(to: CGPoint(x: localRect.maxX, y: y))
                        }
                        context.stroke(line, with: .color(color), lineWidth: isSelected ? 2.5 : 1.5)
                    case .box:
                        context.stroke(outline, with: .color(color), lineWidth: isSelected ? 2.5 : 1.5)
                    default:
                        var fillContext = context
                        if paperTone == .dark {
                            // Normal-blended translucent tint preserves >= 6.5:1 WCAG text legibility on deep charcoal paper
                            fillContext.blendMode = .normal
                            fillContext.fill(outline, with: .color(color.opacity(isSelected ? 0.24 : 0.19)))
                            context.stroke(
                                outline,
                                with: .color(color.opacity(isSelected ? 0.85 : 0.34)),
                                lineWidth: isSelected ? 1.5 : 0.75
                            )
                        } else {
                            fillContext.blendMode = .multiply
                            fillContext.fill(outline, with: .color(color.opacity(isSelected ? 0.44 : 0.30)))
                            if isSelected {
                                context.stroke(outline, with: .color(color), lineWidth: 1.5)
                            }
                        }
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
    private func marginNotePillsColumn(
        excerpts pageExcerpts: [StudyExcerpt],
        pageSize: CGSize,
        tonePalette: StudyPaperTonePalette
    ) -> some View {
        let annotated = pageExcerpts
            .filter { !plainMarginPreview(from: $0.commentText).isEmpty }
            .sorted { ($0.rect?.y ?? 0) < ($1.rect?.y ?? 0) }

        if !annotated.isEmpty && pageSize.width > 200 {
            let placed = computeGreedyNonOverlappingOffsets(for: annotated, pageHeight: pageSize.height)
            let showCompactPin = pageSize.width < 700

            ForEach(placed, id: \.excerpt.id) { entry in
                let color = Color(studyHex: entry.excerpt.colorHex)
                let isSelected = entry.excerpt.id == selectedExcerptId
                let cleanPreview = plainMarginPreview(from: entry.excerpt.commentText)

                Button {
                    onSelectExcerpt(entry.excerpt)
                } label: {
                    if showCompactPin {
                        // Sleek non-overlapping right-gutter pin (never covers PDF sentences or clips at split divider)
                        ZStack {
                            Circle()
                                .fill(tonePalette.surfaceColor.opacity(0.96))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? color : tonePalette.borderColor, lineWidth: isSelected ? 1.5 : 0.75)
                                )
                            Image(systemName: "text.bubble.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(color)
                        }
                        .shadow(color: Color.black.opacity(paperTone == .dark ? 0.25 : 0.08), radius: 2.5, x: 0, y: 1)
                    } else {
                        let pillWidth: CGFloat = 108
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(color)
                                .frame(width: 2.5, height: 12)
                            Text(cleanPreview)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                                .foregroundStyle(tonePalette.foregroundColor)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .frame(width: pillWidth, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(tonePalette.surfaceColor.opacity(0.95))
                                .shadow(color: Color.black.opacity(paperTone == .dark ? 0.24 : 0.07), radius: 3, x: 0, y: 1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isSelected ? color : tonePalette.borderColor, lineWidth: isSelected ? 1.3 : 0.65)
                        )
                    }
                }
                .buttonStyle(.plain)
                .help(cleanPreview)
                .studyPointingHand()
                .contextMenu {
                    Button(L10n.t("查看卡片详情", "Card Details")) {
                        onSelectExcerpt(entry.excerpt)
                    }
                    if let onDeleteExcerpt {
                        Divider()
                        Button(L10n.t("删除此摘录", "Delete Excerpt"), role: .destructive) {
                            onDeleteExcerpt(entry.excerpt.id)
                        }
                    }
                }
                .position(
                    x: showCompactPin ? max(14, pageSize.width - 15) : max(60, pageSize.width - 60),
                    y: entry.yOffset + 11
                )
            }
        }
    }

    private func plainMarginPreview(from raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        var cleanedParts: [String] = []
        for line in lines {
            var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, s != "---", s != "----" else { continue }
            // Strip heading hashes, list/task bullets, blockquote markers, and inline markdown punctuation
            s = s.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: #"^[-*+]\s+\[[xX\s]\]\s*"#, with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: #"^[-*+]\s+"#, with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: #"^>\s*(?:💡\s*)?"#, with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "$1", options: .regularExpression)
            s = s.replacingOccurrences(of: #"`([^`]+)`"#, with: "$1", options: .regularExpression)
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { cleanedParts.append(trimmed) }
        }
        return cleanedParts.joined(separator: " · ")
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
        let safeBottomMaxY = max(56, containerSize.height - 96)
        let placeBelow = sel.anchorOverlayRect.minY < 76
        let clampedX = min(max(190, sel.anchorOverlayRect.midX), max(190, containerSize.width - 190))
        let targetY = placeBelow
            ? min(safeBottomMaxY, sel.anchorOverlayRect.maxY + 34)
            : min(safeBottomMaxY, max(44, sel.anchorOverlayRect.minY - (isCommentInputVisible ? 56 : 32)))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ForEach(Array(StudyDesignTokens.highlightSwatches.prefix(6).enumerated()), id: \.element.id) { idx, swatch in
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
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(isCurrent ? StudyDesignTokens.primaryText : Color.black.opacity(0.16), lineWidth: isCurrent ? 1.8 : 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("\(swatch.localizedLabel)高亮摘录 (快捷键 \(idx + 1))", "Highlight in \(swatch.localizedLabel) (\(idx + 1))"))
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 16)

                Button {
                    commitTextSelectionExcerpt(
                        sel,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: false,
                        comment: commentDraft
                    )
                } label: {
                    Label(L10n.t("摘录到思维导图", "Add to Mind Map"), systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .help(L10n.t("创建导图摘录卡片 (E)", "Send excerpt to Mind Map (E)"))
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
                .help(L10n.t("添加批注", "Add Note"))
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
                .help(L10n.t("复制文本", "Copy Text"))
                .studyPointingHand()
            }

            if isCommentInputVisible {
                HStack(spacing: 6) {
                    TextField(L10n.t("输入批注并回车摘录到思维导图…", "Add a note and press Return…"), text: $commentDraft)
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
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .stroke(AexusTokens.glassBorder, lineWidth: 0.75)
        )
        .position(x: clampedX, y: targetY)
        .transition(.scale(scale: 0.95).combined(with: .opacity))
    }

    private func rectSnapshotPopover(for snap: PendingRectSnapshotState, containerSize: CGSize) -> some View {
        let safeBottomMaxY = max(56, containerSize.height - 96)
        let clampedX = min(max(176, snap.overlayRect.midX), max(176, containerSize.width - 176))
        let preferredBelowY = snap.overlayRect.maxY + 32
        let targetY = preferredBelowY <= safeBottomMaxY
            ? preferredBelowY
            : max(44, snap.overlayRect.minY - 30)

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
                Label(L10n.t("摘录截图到思维导图", "Add Crop to Mind Map"), systemImage: "camera.viewfinder")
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
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .stroke(AexusTokens.glassBorder, lineWidth: 0.75)
        )
        .position(x: clampedX, y: targetY)
        .transition(.scale(scale: 0.95).combined(with: .opacity))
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
            ? L10n.t("图表摘录 · P.\(snap.pageIndex + 1)", "Figure Excerpt · P.\(snap.pageIndex + 1)")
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
        controller.captureViewportBeforeDrawerResize = { [weak pdfView] width in
            pdfView?.captureDrawerViewport(for: width)
        }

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
            context.coordinator.scheduleViewportUpdate()
        }

        let desiredDisplay: PDFDisplayMode = controller.pageLayout == .twoPageSpread ? .twoUpContinuous : .singlePageContinuous
        if pdfView.displayMode != desiredDisplay {
            pdfView.displayMode = desiredDisplay
            context.coordinator.scheduleViewportUpdate()
        }

        if context.coordinator.appliedRotation != controller.pageRotationDegrees {
            context.coordinator.appliedRotation = controller.pageRotationDegrees
            for idx in 0..<pdfDocument.pageCount {
                pdfDocument.page(at: idx)?.rotation = controller.pageRotationDegrees
            }
            pdfView.layoutDocumentView()
            context.coordinator.scheduleViewportUpdate()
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
                    if controller.pulseTarget?.excerptId != nil, pdfView.currentPage !== targetPage {
                        pdfView.go(to: targetPage)
                        pdfView.centerViewport(on: targetPage)
                    }
                    let pdfRect = StudyPDFCoordinateMapper.pdfRect(from: pulseRect, on: targetPage)
                    pdfView.go(to: pdfRect, on: targetPage)
                } else if controller.pulseTarget?.isSearchMatch != true,
                          let bounds = StudyPDFSourceGeometry.quoteBounds(controller.pulseTarget?.quoteText, on: targetPage) {
                    pdfView.go(to: bounds, on: targetPage)
                } else {
                    pdfView.go(to: targetPage)
                    pdfView.centerViewport(on: targetPage)
                }
            }
            context.coordinator.scheduleViewportUpdate()
        }

        if context.coordinator.appliedPaperTone != paperTone {
            context.coordinator.appliedPaperTone = paperTone
            applyPaperToneFilter(to: pdfView, tone: paperTone)
        }
        pdfView.restoreDrawerViewportAfterLayout()
    }

    private func applyPaperToneFilter(to pdfView: PDFView, tone: StudyPaperTone) {
        let palette = StudyPaperTonePalette.palette(for: tone)
        pdfView.wantsLayer = true

        switch tone {
        case .paper:
            pdfView.backgroundColor = palette.nsBackgroundColor
            pdfView.contentFilters = []
            (pdfView as? StudyInteractivePDFView)?.setWarmTintOverlay(enabled: false)
        case .sepia:
            // Hardware-composited translucent parchment tint (zero CoreImage scroll lag!)
            pdfView.backgroundColor = palette.nsBackgroundColor
            pdfView.contentFilters = []
            (pdfView as? StudyInteractivePDFView)?.setWarmTintOverlay(enabled: true)
        case .dark:
            (pdfView as? StudyInteractivePDFView)?.setWarmTintOverlay(enabled: false)
            // Pure white backdrop inverts cleanly to calm deep charcoal (#1D1E22) matching adjacent dark Mind Map
            pdfView.backgroundColor = NSColor.white
            var filters: [CIFilter] = []
            // Convert linear CA working space -> sRGB perceptual space before inverting & compressing tone range
            if let toSRGB = CIFilter(name: "CILinearToSRGBToneCurve") {
                filters.append(toSRGB)
            }
            if let invert = CIFilter(name: "CIColorInvert") {
                filters.append(invert)
            }
            if let hue = CIFilter(name: "CIHueAdjust") {
                hue.setValue(Float.pi, forKey: kCIInputAngleKey)
                filters.append(hue)
            }
            if let matrix = CIFilter(name: "CIColorMatrix") {
                matrix.setValue(CIVector(x: 0.84, y: 0, z: 0, w: 0), forKey: "inputRVector")
                matrix.setValue(CIVector(x: 0, y: 0.85, z: 0, w: 0), forKey: "inputGVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: 0.87, w: 0), forKey: "inputBVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                matrix.setValue(CIVector(x: 0.112, y: 0.118, z: 0.135, w: 0), forKey: "inputBiasVector")
                filters.append(matrix)
            }
            if let toLinear = CIFilter(name: "CISRGBToneCurveToLinear") {
                filters.append(toLinear)
            }
            pdfView.contentFilters = filters
        }
        pdfView.needsDisplay = true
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
        var lastPublishedGeometries: [VisiblePDFPageGeometry] = []
        var lastPublishedContainerSize: CGSize = .zero
        var lastReportedPageIndex: Int = -1
        var lastReportedProgress: Double = -1.0
        private var viewportUpdateScheduled = false

        init(parent: StudyPDFViewRepresentable) {
            self.parent = parent
        }

        func attach(to view: StudyInteractivePDFView) {
            self.pdfView = view
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(handleViewportChanged(_:)), name: .PDFViewPageChanged, object: view)
            nc.addObserver(self, selector: #selector(handleViewportChanged(_:)), name: .PDFViewScaleChanged, object: view)
            nc.addObserver(self, selector: #selector(handleViewportChanged(_:)), name: .PDFViewVisiblePagesChanged, object: view)
            nc.addObserver(self, selector: #selector(handleViewportChanged(_:)), name: NSView.frameDidChangeNotification, object: view)

            if let scrollView = view.documentView?.enclosingScrollView {
                scrollView.automaticallyAdjustsContentInsets = false
                scrollView.contentInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
                scrollView.contentView.postsBoundsChangedNotifications = true
                nc.addObserver(
                    self,
                    selector: #selector(handleViewportChanged(_:)),
                    name: NSView.boundsDidChangeNotification,
                    object: scrollView.contentView
                )
            }

            scheduleViewportUpdate()
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func handleViewportChanged(_ note: Notification) {
            scheduleViewportUpdate()
        }

        func scheduleViewportUpdate() {
            guard !viewportUpdateScheduled else { return }
            viewportUpdateScheduled = true
            // PDFKit sends viewport notifications synchronously during updateNSView.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                viewportUpdateScheduled = false
                publishGeometryAndPage()
            }
        }

        private func publishGeometryAndPage() {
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
                // Flip from AppKit bottom-left (`PDFView`) to SwiftUI top-left, quantized to 0.5pt to avoid subpixel layout churn
                let flippedRect = CGRect(
                    x: (rectInPDFView.minX * 2).rounded() / 2,
                    y: ((viewBounds.height - rectInPDFView.maxY) * 2).rounded() / 2,
                    width: (rectInPDFView.width * 2).rounded() / 2,
                    height: (rectInPDFView.height * 2).rounded() / 2
                )
                geometries.append(VisiblePDFPageGeometry(pageIndex: idx, frameInOverlay: flippedRect))
            }
            geometries.sort { $0.pageIndex < $1.pageIndex }
            if geometries != lastPublishedGeometries || viewBounds.size != lastPublishedContainerSize {
                lastPublishedGeometries = geometries
                lastPublishedContainerSize = viewBounds.size
                parent.onVisibleGeometryChanged(geometries, viewBounds.size)
            }

            guard !pdfView.isResizingViewport else { return }
            let fit = pdfView.scaleFactorForSizeToFit
            if fit > 0.05 && pdfView.scaleFactor > 0.05 {
                let liveZoom = min(3.0, max(0.35, (pdfView.scaleFactor / fit * 100).rounded() / 100))
                if abs(parent.controller.zoomScale - liveZoom) >= 0.03 {
                    parent.controller.zoomScale = liveZoom
                }
            }

            if let visibleIndex = geometries.first(where: {
                $0.frameInOverlay.minY <= viewBounds.midY && $0.frameInOverlay.maxY >= viewBounds.midY
            })?.pageIndex ?? pdfView.currentPage.map({ doc.index(for: $0) }) {
                let pageIdx = visibleIndex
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
                    if lastReportedPageIndex != pageIdx || abs(lastReportedProgress - progress) > 0.005 {
                        lastReportedPageIndex = pageIdx
                        lastReportedProgress = progress
                        parent.onPageAndProgressChanged(pageIdx, progress)
                    }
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
    private var isChangingFrame = false
    private var drawerViewport: DrawerViewport?
    private var warmTintLayer: CALayer?
    var isResizingViewport: Bool { isChangingFrame || drawerViewport != nil }

    func setWarmTintOverlay(enabled: Bool) {
        wantsLayer = true
        if enabled {
            let tint = warmTintLayer ?? {
                let layer = CALayer()
                layer.backgroundColor = NSColor(srgbRed: 0.94, green: 0.85, blue: 0.67, alpha: 0.20).cgColor
                layer.zPosition = 999
                warmTintLayer = layer
                return layer
            }()
            tint.frame = bounds
            if tint.superlayer == nil {
                layer?.addSublayer(tint)
            }
        } else {
            warmTintLayer?.removeFromSuperlayer()
        }
    }

    override func layout() {
        super.layout()
        if let tint = warmTintLayer, tint.superlayer != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tint.frame = bounds
            CATransaction.commit()
        }
    }

    private struct DrawerViewport {
        let page: PDFPage
        let centerFraction: CGFloat
        let width: CGFloat
        let navigationToken: Int
    }

    func captureDrawerViewport(for width: CGFloat) {
        guard let controller = coordinator?.parent.controller,
              let page = document?.page(at: controller.currentPageIndex),
              let view = documentView, let scroll = view.enclosingScrollView,
              view.bounds.height > 1 else { return }
        drawerViewport = DrawerViewport(
            page: page,
            centerFraction: (scroll.documentVisibleRect.midY - view.bounds.minY) / view.bounds.height,
            width: width,
            navigationToken: controller.navigationRequestToken
        )
    }

    func restoreDrawerViewportAfterLayout() {
        guard drawerViewport != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let anchor = self.drawerViewport, let coordinator = self.coordinator else { return }
            guard coordinator.parent.controller.navigationRequestToken == anchor.navigationToken,
                  let index = self.document?.index(for: anchor.page), index != NSNotFound else {
                self.drawerViewport = nil
                return
            }
            // PDFKit can report an intermediate width before the drawer finishes laying out.
            guard abs(self.bounds.width - anchor.width) < 1,
                  let view = self.documentView, let scroll = view.enclosingScrollView else { return }
            self.isChangingFrame = true
            self.layoutDocumentView()
            let center = view.bounds.minY + anchor.centerFraction * view.bounds.height
            self.centerViewport(atDocumentY: center, in: scroll)
            if self.currentPage !== anchor.page {
                self.go(to: anchor.page)
                self.centerViewport(on: anchor.page)
            }
            self.drawerViewport = nil
            self.isChangingFrame = false
            coordinator.scheduleViewportUpdate()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size, frame.width > 1, frame.height > 1,
              let view = documentView, let scroll = view.enclosingScrollView,
              view.bounds.height > 1 else {
            super.setFrameSize(newSize)
            return
        }
        if drawerViewport != nil {
            super.setFrameSize(newSize)
            restoreDrawerViewportAfterLayout()
            return
        }
        let centerFraction = (scroll.documentVisibleRect.midY - view.bounds.minY) / view.bounds.height
        isChangingFrame = true
        super.setFrameSize(newSize)
        if let updatedView = documentView, let updatedScroll = updatedView.enclosingScrollView {
            let center = updatedView.bounds.minY + centerFraction * updatedView.bounds.height
            centerViewport(atDocumentY: center, in: updatedScroll)
        }
        isChangingFrame = false
        coordinator?.scheduleViewportUpdate()
    }

    func centerViewport(on page: PDFPage) {
        guard let view = documentView, let scroll = view.enclosingScrollView else { return }
        let pageRect = convert(page.bounds(for: .cropBox), from: page)
        centerViewport(atDocumentY: view.convert(pageRect, from: self).midY, in: scroll)
    }

    private func centerViewport(atDocumentY center: CGFloat, in scroll: NSScrollView) {
        let clip = scroll.contentView
        let rect = clip.bounds.offsetBy(dx: 0, dy: center - scroll.documentVisibleRect.midY)
        clip.scroll(to: clip.constrainBoundsRect(rect).origin)
        scroll.reflectScrolledClipView(clip)
    }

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
            let inspectItem = NSMenuItem(title: L10n.t("查看卡片详情", "Card Details"), action: #selector(handleInspectContextExcerpt), keyEquivalent: "")
            inspectItem.target = self
            menu.addItem(inspectItem)

            if !hit.quoteText.isEmpty {
                let copyItem = NSMenuItem(title: L10n.t("复制摘录内容", "Copy Excerpt"), action: #selector(handleCopyContextExcerpt), keyEquivalent: "")
                copyItem.target = self
                menu.addItem(copyItem)
            }

            if coordinator?.parent.onDeleteExcerpt != nil {
                menu.addItem(.separator())
                let deleteItem = NSMenuItem(title: L10n.t("删除此摘录", "Delete Excerpt"), action: #selector(handleDeleteContextExcerpt), keyEquivalent: "")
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
        }
        super.keyDown(with: event)
    }
}
