import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - 120Hz Pressure-Sensitive Smooth Ink Annotation Overlay (Ported from InkAnnotationLayer.tsx)

public struct StudyInkCanvasOverlay: View {
    public let documentId: UUID
    public let pageIndex: Int
    public let strokes: [StudyInkStroke]
    public let isInteractive: Bool
    public let activeTool: StudyInkTool
    public let activeColorHex: String
    public let activeLineWidth: Double
    public let onAddStroke: (StudyInkStroke) -> Void
    public let onDeleteStroke: (UUID) -> Void

    @State private var livePoints: [StudyInkPoint] = []
    @State private var eraserCursorLocation: CGPoint? = nil

    public init(
        documentId: UUID,
        pageIndex: Int,
        strokes: [StudyInkStroke],
        isInteractive: Bool,
        activeTool: StudyInkTool,
        activeColorHex: String,
        activeLineWidth: Double,
        onAddStroke: @escaping (StudyInkStroke) -> Void,
        onDeleteStroke: @escaping (UUID) -> Void
    ) {
        self.documentId = documentId
        self.pageIndex = pageIndex
        self.strokes = strokes
        self.isInteractive = isInteractive
        self.activeTool = activeTool
        self.activeColorHex = activeColorHex
        self.activeLineWidth = activeLineWidth
        self.onAddStroke = onAddStroke
        self.onDeleteStroke = onDeleteStroke
    }

    public var body: some View {
        GeometryReader { geo in
            let canvasSize = geo.size
            ZStack {
                // Static completed-strokes canvas: never redraws during 120Hz live drawing
                Canvas { context, size in
                    for stroke in strokes where stroke.tool != .eraser {
                        drawStroke(
                            points: stroke.points,
                            tool: stroke.tool,
                            colorHex: stroke.colorHex,
                            lineWidth: stroke.lineWidth,
                            opacity: stroke.opacity,
                            in: size,
                            context: &context
                        )
                    }
                }
                .allowsHitTesting(false)

                // Lightweight live-stroke & eraser cursor canvas
                if !livePoints.isEmpty || (isInteractive && activeTool == .eraser && eraserCursorLocation != nil) {
                    Canvas { context, size in
                        if !livePoints.isEmpty && activeTool != .eraser {
                            drawStroke(
                                points: livePoints,
                                tool: activeTool,
                                colorHex: activeColorHex,
                                lineWidth: activeLineWidth,
                                opacity: activeTool == .highlighter ? 0.36 : 1.0,
                                in: size,
                                context: &context
                            )
                        }

                        if isInteractive, activeTool == .eraser, let cursor = eraserCursorLocation {
                            let radius: CGFloat = max(10, CGFloat(activeLineWidth) * 3.2)
                            let rect = CGRect(x: cursor.x - radius, y: cursor.y - radius, width: radius * 2, height: radius * 2)
                            context.fill(Path(ellipseIn: rect), with: .color(Color.red.opacity(0.10)))
                            context.stroke(Path(ellipseIn: rect), with: .color(Color.red.opacity(0.65)), lineWidth: 1.25)
                        }
                    }
                    .allowsHitTesting(false)
                }

                if isInteractive {
                    StudyPressurePointerHost(
                        onPointerDown: { pt, pressure in
                            handlePointerDown(pt: pt, pressure: pressure, in: canvasSize)
                        },
                        onPointerDragged: { pt, pressure in
                            handlePointerDragged(pt: pt, pressure: pressure, in: canvasSize)
                        },
                        onPointerUp: { pt, pressure in
                            handlePointerUp(pt: pt, pressure: pressure, in: canvasSize)
                        },
                        onPointerCancelled: {
                            livePoints.removeAll()
                            eraserCursorLocation = nil
                        }
                    )
                }
            }
        }
        .allowsHitTesting(isInteractive)
    }

    private func drawStroke(
        points: [StudyInkPoint],
        tool: StudyInkTool,
        colorHex: String,
        lineWidth: Double,
        opacity: Double,
        in size: CGSize,
        context: inout GraphicsContext
    ) {
        guard !points.isEmpty, size.width > 1, size.height > 1 else { return }
        let path = StudySplineSmoother.smoothedPath(from: points, in: size)
        let pressureScale = StudySplineSmoother.pressureWidthFactor(for: points)
        let effectiveWidth: CGFloat = tool == .highlighter
            ? CGFloat(lineWidth) * 3.4
            : CGFloat(lineWidth) * pressureScale
        let effectiveAlpha: Double = tool == .highlighter ? min(0.42, opacity * 0.38) : opacity

        var layerCtx = context
        if tool == .highlighter {
            layerCtx.blendMode = .multiply
        }
        layerCtx.stroke(
            path,
            with: .color(Color(studyHex: colorHex).opacity(effectiveAlpha)),
            style: StrokeStyle(
                lineWidth: max(1.0, effectiveWidth),
                lineCap: tool == .highlighter ? .butt : .round,
                lineJoin: .round
            )
        )
    }

    private func handlePointerDown(pt: CGPoint, pressure: Double, in size: CGSize) {
        guard size.width > 2, size.height > 2 else { return }
        if activeTool == .eraser {
            eraserCursorLocation = pt
            eraseIntersectingStrokes(at: pt, in: size)
            return
        }
        let normX = min(1.0, max(0.0, Double(pt.x / size.width)))
        let normY = min(1.0, max(0.0, Double(pt.y / size.height)))
        livePoints = [
            StudyInkPoint(x: normX, y: normY, pressure: max(0.1, min(1.0, pressure)))
        ]
    }

    private func handlePointerDragged(pt: CGPoint, pressure: Double, in size: CGSize) {
        guard size.width > 2, size.height > 2 else { return }
        if activeTool == .eraser {
            eraserCursorLocation = pt
            eraseIntersectingStrokes(at: pt, in: size)
            return
        }
        let normX = min(1.0, max(0.0, Double(pt.x / size.width)))
        let normY = min(1.0, max(0.0, Double(pt.y / size.height)))
        if let last = livePoints.last {
            let dist = hypot(normX - last.x, normY - last.y)
            guard dist >= 0.0022 else { return }
        }
        livePoints.append(
            StudyInkPoint(x: normX, y: normY, pressure: max(0.1, min(1.0, pressure)))
        )
    }

    private func handlePointerUp(pt: CGPoint, pressure: Double, in size: CGSize) {
        defer {
            livePoints.removeAll()
            eraserCursorLocation = nil
        }
        guard size.width > 2, size.height > 2 else { return }
        if activeTool == .eraser {
            eraseIntersectingStrokes(at: pt, in: size)
            return
        }
        let normX = min(1.0, max(0.0, Double(pt.x / size.width)))
        let normY = min(1.0, max(0.0, Double(pt.y / size.height)))
        var finalPoints = livePoints
        if let last = finalPoints.last {
            if hypot(normX - last.x, normY - last.y) >= 0.0008 {
                finalPoints.append(StudyInkPoint(x: normX, y: normY, pressure: max(0.1, min(1.0, pressure))))
            }
        }
        guard finalPoints.count >= 2 else { return }

        let stroke = StudyInkStroke(
            documentId: documentId,
            pageIndex: pageIndex,
            tool: activeTool,
            colorHex: activeColorHex,
            lineWidth: activeLineWidth,
            opacity: activeTool == .highlighter ? 0.36 : 1.0,
            points: finalPoints
        )
        onAddStroke(stroke)
    }

    private func eraseIntersectingStrokes(at pt: CGPoint, in size: CGSize) {
        let radius = max(10.0, CGFloat(activeLineWidth) * 3.2)
        var hitIds: [UUID] = []
        for stroke in strokes {
            if StudySplineSmoother.strokeIntersectsEraser(
                points: stroke.points,
                in: size,
                eraserCenter: pt,
                eraserRadius: radius
            ) {
                hitIds.append(stroke.id)
            }
        }
        for id in hitIds {
            onDeleteStroke(id)
        }
    }
}

// MARK: - AppKit Flipped Pressure-Sensitive Pointer Host

private struct StudyPressurePointerHost: NSViewRepresentable {
    var onPointerDown: (CGPoint, Double) -> Void
    var onPointerDragged: (CGPoint, Double) -> Void
    var onPointerUp: (CGPoint, Double) -> Void
    var onPointerCancelled: () -> Void

    func makeNSView(context: Context) -> StudyFlippedInkInputNSView {
        let v = StudyFlippedInkInputNSView()
        v.onPointerDown = onPointerDown
        v.onPointerDragged = onPointerDragged
        v.onPointerUp = onPointerUp
        v.onPointerCancelled = onPointerCancelled
        return v
    }

    func updateNSView(_ nsView: StudyFlippedInkInputNSView, context: Context) {
        nsView.onPointerDown = onPointerDown
        nsView.onPointerDragged = onPointerDragged
        nsView.onPointerUp = onPointerUp
        nsView.onPointerCancelled = onPointerCancelled
    }
}

private final class StudyFlippedInkInputNSView: NSView {
    var onPointerDown: ((CGPoint, Double) -> Void)?
    var onPointerDragged: ((CGPoint, Double) -> Void)?
    var onPointerUp: ((CGPoint, Double) -> Void)?
    var onPointerCancelled: (() -> Void)?

    private var currentPressure: Double = 0.5
    private var isDraggingStroke: Bool = false

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        isDraggingStroke = true
        let pt = convert(event.locationInWindow, from: nil)
        let pressure = event.pressure > 0 ? Double(event.pressure) : 0.55
        currentPressure = pressure
        onPointerDown?(pt, pressure)
    }

    override func pressureChange(with event: NSEvent) {
        guard isDraggingStroke else { return }
        if event.pressure > 0 {
            currentPressure = Double(event.pressure)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingStroke else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let pressure = event.pressure > 0 ? Double(event.pressure) : currentPressure
        currentPressure = pressure
        onPointerDragged?(pt, pressure)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDraggingStroke else { return }
        isDraggingStroke = false
        let pt = convert(event.locationInWindow, from: nil)
        let pressure = event.pressure > 0 ? Double(event.pressure) : currentPressure
        onPointerUp?(pt, pressure)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && isDraggingStroke {
            isDraggingStroke = false
            onPointerCancelled?()
        }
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

// MARK: - Floating MarginNote Ink Palette Bar

public struct StudyFloatingInkPaletteView: View {
    @ObservedObject public var controller: StudyReaderController
    public let accentColor: Color
    public let pageStrokeCount: Int
    public let onUndoLastStroke: () -> Void
    public let onClearPageStrokes: () -> Void
    public let onCloseInkMode: () -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    public init(
        controller: StudyReaderController,
        accentColor: Color,
        pageStrokeCount: Int,
        onUndoLastStroke: @escaping () -> Void,
        onClearPageStrokes: @escaping () -> Void,
        onCloseInkMode: @escaping () -> Void
    ) {
        self.controller = controller
        self.accentColor = accentColor
        self.pageStrokeCount = pageStrokeCount
        self.onUndoLastStroke = onUndoLastStroke
        self.onClearPageStrokes = onClearPageStrokes
        self.onCloseInkMode = onCloseInkMode
    }

    public var body: some View {
        let _ = i18n.isEnglish
        ViewThatFits(in: .horizontal) {
            paletteRow(labeled: true)
            paletteRow(labeled: false)
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    toolControls(labeled: false)
                    separator
                    pageActions
                }
                if showsStyle {
                    ViewThatFits(in: .horizontal) {
                        styleControls(labeled: false)
                        VStack(spacing: 2) {
                            colorControls
                            widthControls(labeled: false)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75))
    }

    private var showsStyle: Bool { controller.activeInkTool != .eraser }

    private func paletteRow(labeled: Bool) -> some View {
        HStack(spacing: labeled ? 8 : 5) {
            toolControls(labeled: labeled)
            if showsStyle {
                separator
                styleControls(labeled: labeled)
            }
            separator
            pageActions
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func toolControls(labeled: Bool) -> some View {
        HStack(spacing: 2) {
            inkToolButton(.pen, title: L10n.t("钢笔", "Pen"), icon: "pencil.tip", labeled: labeled)
            inkToolButton(.highlighter, title: L10n.t("荧光笔", "Highlighter"), icon: "highlighter", labeled: labeled)
            inkToolButton(.eraser, title: L10n.t("橡皮擦", "Eraser"), icon: "eraser", labeled: labeled)
        }
        .padding(2)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7))
    }

    private func styleControls(labeled: Bool) -> some View {
        HStack(spacing: labeled ? 7 : 4) {
            colorControls
            separator
            widthControls(labeled: labeled)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var colorControls: some View {
        HStack(spacing: 1) {
            ForEach(StudyInkPalette.swatches) { swatch in
                let selected = swatch.hex.caseInsensitiveCompare(controller.activeInkColorHex) == .orderedSame
                Button { controller.activeInkColorHex = swatch.hex } label: {
                    Circle()
                        .fill(swatch.color)
                        .frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(StudyDesignTokens.primaryText.opacity(selected ? 0.88 : 0.18),
                                                       lineWidth: selected ? 1.6 : 0.75))
                        .frame(width: 20, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: !selected))
                .studyPointingHand()
                .accessibilityLabel(swatch.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(swatch.label)
            }
        }
    }

    private func widthControls(labeled: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(StudyInkPalette.widthPresets, id: \.label) { preset in
                let selected = abs(controller.activeInkLineWidth - preset.width) < 0.25
                Button { controller.activeInkLineWidth = preset.width } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(StudyDesignTokens.primaryText)
                            .frame(width: CGFloat(preset.width * 1.7), height: CGFloat(preset.width * 1.7))
                        if labeled {
                            Text(preset.label)
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        }
                    }
                    .padding(.horizontal, labeled ? 5 : 2)
                    .frame(minWidth: 21, minHeight: 24)
                    .background(selected ? StudyDesignTokens.selectedFill(accent: accentColor) : .clear,
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: !selected))
                .studyPointingHand()
                .accessibilityLabel(L10n.t("笔宽 \(preset.label)", "Stroke Width \(preset.label)"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(L10n.t("笔宽 \(preset.label)", "Stroke Width \(preset.label)"))
            }
        }
    }

    private var pageActions: some View {
        HStack(spacing: 3) {
            Button(action: onUndoLastStroke) {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
            .accessibilityLabel(L10n.t("撤销最后一笔", "Undo Last Stroke"))
            .help(L10n.t("撤销最后一笔", "Undo Last Stroke"))
            .studyPointingHand(pageStrokeCount > 0)
            .disabled(pageStrokeCount == 0)

            Button(action: onClearPageStrokes) {
                Image(systemName: "trash")
                    .frame(width: 24, height: 26)
                    .foregroundStyle(pageStrokeCount > 0 ? Color.red.opacity(0.85) : StudyDesignTokens.tertiaryText)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
            .accessibilityLabel(L10n.t("清空本页笔迹", "Clear Page Ink"))
            .help(L10n.t("清空本页笔迹", "Clear Page Ink"))
            .studyPointingHand(pageStrokeCount > 0)
            .disabled(pageStrokeCount == 0)

            Button(action: onCloseInkMode) {
                Text(L10n.t("完成", "Done"))
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(accentColor)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: false))
            .studyPointingHand()
            .help(L10n.t("退出手写模式", "Exit Ink Mode"))
        }
        .font(.system(size: 12, weight: .medium))
    }

    private var separator: some View {
        StudyHairlineDivider(axis: .vertical).frame(height: 16)
    }

    private func inkToolButton(_ tool: StudyInkTool, title: String, icon: String, labeled: Bool) -> some View {
        let selected = controller.activeInkTool == tool
        return Button {
            controller.activeInkTool = tool
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                if labeled {
                    Text(title)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                }
            }
            .fixedSize()
            .padding(.horizontal, labeled ? 6 : 3)
            .frame(minWidth: 24, minHeight: 24)
            .background(selected ? StudyDesignTokens.cardBackground : .clear, in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(selected ? accentColor : StudyDesignTokens.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: !selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
        .studyPointingHand()
    }
}
