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
        HStack(spacing: 10) {
            // Tool selector: Pen / Highlighter / Eraser
            HStack(spacing: 3) {
                inkToolButton(.pen, title: "钢笔", icon: "pencil.tip")
                inkToolButton(.highlighter, title: "荧光笔", icon: "highlighter")
                inkToolButton(.eraser, title: "橡皮擦", icon: "eraser")
            }
            .padding(3)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            if controller.activeInkTool != .eraser {
                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 18)

                HStack(spacing: 6) {
                    ForEach(StudyInkPalette.swatches) { swatch in
                        let isSelected = swatch.hex.caseInsensitiveCompare(controller.activeInkColorHex) == .orderedSame
                        Button {
                            controller.activeInkColorHex = swatch.hex
                        } label: {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.14), lineWidth: isSelected ? 2 : 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.label)
                        .studyPointingHand()
                    }
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 18)

                HStack(spacing: 4) {
                    ForEach(StudyInkPalette.widthPresets, id: \.label) { preset in
                        let isSelected = abs(controller.activeInkLineWidth - preset.width) < 0.25
                        Button {
                            controller.activeInkLineWidth = preset.width
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(StudyDesignTokens.primaryText)
                                    .frame(width: CGFloat(preset.width * 1.7), height: CGFloat(preset.width * 1.7))
                                Text(preset.label)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
            }

            StudyHairlineDivider(axis: .vertical)
                .frame(height: 18)

            Button {
                onUndoLastStroke()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(pageStrokeCount > 0 ? StudyDesignTokens.primaryText : StudyDesignTokens.tertiaryText)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .disabled(pageStrokeCount == 0)
            .help("撤销本页最后一笔")
            .studyPointingHand(pageStrokeCount > 0)

            Button {
                onClearPageStrokes()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(pageStrokeCount > 0 ? Color.red.opacity(0.85) : StudyDesignTokens.tertiaryText)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .disabled(pageStrokeCount == 0)
            .help("清空本页全部笔迹")
            .studyPointingHand(pageStrokeCount > 0)

            Button {
                onCloseInkMode()
            } label: {
                Text("完成")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.15), radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
    }

    private func inkToolButton(_ tool: StudyInkTool, title: String, icon: String) -> some View {
        let isSelected = controller.activeInkTool == tool
        return Button {
            controller.activeInkTool = tool
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isSelected ? StudyDesignTokens.cardBackground : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
        }
        .buttonStyle(.plain)
        .studyPointingHand()
    }
}
