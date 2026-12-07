import SwiftUI
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AexusCore

// MARK: - Sketch Palette & Rendering Helpers

public struct SketchColorSwatch: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let hex: String

    public init(name: String, hex: String) { self.id = hex; self.name = name; self.hex = hex }

    public var localizedName: String {
        switch hex.uppercased() {
        case "#1C1C1E": return L10n.t("墨黑", "Ink")
        case "#FF3B30": return L10n.t("红色", "Red")
        case "#FF9500": return L10n.t("橙色", "Orange")
        case "#E5A900": return L10n.t("金色", "Gold")
        case "#34C759": return L10n.t("绿色", "Green")
        case "#007AFF": return L10n.t("蓝色", "Blue")
        case "#AF52DE": return L10n.t("紫色", "Purple")
        case "#FF2D55": return L10n.t("粉色", "Pink")
        default: return name
        }
    }
}

public enum SketchActiveTool: String, CaseIterable, Hashable, Sendable {
    case pen, marker, highlighter, eraser

    public var displayName: String {
        switch self { case .pen: return "Pen"; case .marker: return "Marker"; case .highlighter: return "Highlighter"; case .eraser: return "Eraser" }
    }
    public var localizedDisplayName: String {
        switch self {
        case .pen: return L10n.t("钢笔", "Pen")
        case .marker: return L10n.t("马克笔", "Marker")
        case .highlighter: return L10n.t("荧光笔", "Highlighter")
        case .eraser: return L10n.t("橡皮擦", "Eraser")
        }
    }
    public var systemImage: String {
        switch self { case .pen: return "pencil.tip"; case .marker: return "highlighter"; case .highlighter: return "scribble.variable"; case .eraser: return "eraser" }
    }
    public var modelTool: SketchTool? {
        switch self { case .pen: return .pen; case .marker: return .marker; case .highlighter: return .highlighter; case .eraser: return nil }
    }
}

public enum SketchCanvasRenderer {
    public static let palette: [SketchColorSwatch] = [
        SketchColorSwatch(name: "Ink", hex: "#1C1C1E"), SketchColorSwatch(name: "Red", hex: "#FF3B30"),
        SketchColorSwatch(name: "Orange", hex: "#FF9500"), SketchColorSwatch(name: "Gold", hex: "#E5A900"),
        SketchColorSwatch(name: "Green", hex: "#34C759"), SketchColorSwatch(name: "Blue", hex: "#007AFF"),
        SketchColorSwatch(name: "Purple", hex: "#AF52DE"), SketchColorSwatch(name: "Pink", hex: "#FF2D55")
    ]
    public static let minCanvasHeight: CGFloat = 160
    public static let maxCanvasHeight: CGFloat = 720

    public static func rgba(fromHex hex: String) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard let v = UInt64(cleaned, radix: 16) else { return (0.11, 0.11, 0.12, 1.0) }
        switch cleaned.count {
        case 6: return (CGFloat((v & 0xFF0000) >> 16) / 255, CGFloat((v & 0x00FF00) >> 8) / 255, CGFloat(v & 0x0000FF) / 255, 1.0)
        case 8: return (CGFloat((v & 0xFF000000) >> 24) / 255, CGFloat((v & 0x00FF0000) >> 16) / 255, CGFloat((v & 0x0000FF00) >> 8) / 255, CGFloat(v & 0x000000FF) / 255)
        default: return (0.11, 0.11, 0.12, 1.0)
        }
    }

    public static func resolvedRGBA(forHex hex: String, isDarkMode: Bool) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let norm = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if isDarkMode && (norm == "#1C1C1E" || norm == "#000000" || norm == "#111111") { return (0.949, 0.949, 0.969, 1.0) }
        return rgba(fromHex: hex)
    }

    public static func swiftUIColor(forHex hex: String, opacity: Double = 1.0, isDarkMode: Bool = false) -> Color {
        let c = resolvedRGBA(forHex: hex, isDarkMode: isDarkMode)
        return Color(.sRGB, red: Double(c.red), green: Double(c.green), blue: Double(c.blue), opacity: Double(c.alpha) * opacity)
    }

    public static func toolMetrics(for tool: SketchTool, baseWidth: CGFloat) -> (lineWidth: CGFloat, opacity: CGFloat) {
        switch tool {
        case .pen: return (max(1.0, baseWidth), 1.0)
        case .marker: return (max(2.0, baseWidth * 1.85), 0.86)
        case .highlighter: return (max(6.0, baseWidth * 3.2), 0.34)
        }
    }

    public static func buildCGPath(for points: [SketchPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        let p0 = CGPoint(x: first.x, y: first.y)
        path.move(to: p0)
        if points.count == 1 { path.addLine(to: CGPoint(x: p0.x + 0.1, y: p0.y + 0.1)); return path }
        if points.count == 2 { path.addLine(to: CGPoint(x: points[1].x, y: points[1].y)); return path }
        for i in 1..<points.count {
            let prev = CGPoint(x: points[i - 1].x, y: points[i - 1].y), curr = CGPoint(x: points[i].x, y: points[i].y)
            path.addQuadCurve(to: CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5), control: prev)
        }
        if let last = points.last { path.addLine(to: CGPoint(x: last.x, y: last.y)) }
        return path
    }

    public static func distanceFromPoint(_ point: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, lenSq = dx * dx + dy * dy
        if lenSq <= 0.0001 { return hypot(point.x - a.x, point.y - a.y) }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lenSq))
        return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
    }

    public static func strokeIntersects(_ stroke: SketchStroke, at point: CGPoint, eraserRadius: CGFloat) -> Bool {
        guard !stroke.points.isEmpty else { return false }
        let hit = eraserRadius + max(1.5, stroke.lineWidth * 0.5)
        if stroke.points.count == 1 { return hypot(point.x - stroke.points[0].x, point.y - stroke.points[0].y) <= hit }
        for i in 1..<stroke.points.count {
            if distanceFromPoint(point, toSegmentStart: CGPoint(x: stroke.points[i - 1].x, y: stroke.points[i - 1].y),
                                 end: CGPoint(x: stroke.points[i].x, y: stroke.points[i].y)) <= hit { return true }
        }
        return false
    }

    public static func eraseStrokes(_ strokes: [SketchStroke], at point: CGPoint, eraserRadius: CGFloat) -> [SketchStroke] {
        strokes.filter { !strokeIntersects($0, at: point, eraserRadius: eraserRadius) }
    }

    public static func clampedHeight(_ height: CGFloat) -> CGFloat { min(maxCanvasHeight, max(minCanvasHeight, height)) }

    fileprivate static func paperPatternPath(style: SketchPaperStyle, width: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        switch style {
        case .blank: break
        case .lined:
            for y in stride(from: CGFloat(28), to: height, by: 28) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: width, y: y)) }
        case .grid:
            for x in stride(from: CGFloat(24), to: width, by: 24) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: height)) }
            for y in stride(from: CGFloat(24), to: height, by: 24) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: width, y: y)) }
        case .dotted:
            let r: CGFloat = 1.15
            for y in stride(from: CGFloat(20), to: height, by: 20) {
                for x in stride(from: CGFloat(20), to: width, by: 20) { path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
            }
        }
        return path
    }

    public static func renderPNG(payload: SketchPayload, width: CGFloat = 680, scale: CGFloat = 2.0, isDarkMode: Bool = false) -> Data? {
        let canvasW = max(120, width), canvasH = clampedHeight(payload.canvasHeight)
        let pixW = max(1, Int((canvasW * scale).rounded())), pixH = max(1, Int((canvasH * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: pixW, height: pixH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(pixH)); ctx.scaleBy(x: scale, y: -scale)
        if isDarkMode { ctx.setFillColor(red: 0.137, green: 0.137, blue: 0.149, alpha: 1) } else { ctx.setFillColor(red: 1, green: 0.996, blue: 0.984, alpha: 1) }
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let pattern = paperPatternPath(style: payload.paperStyle, width: canvasW, height: canvasH)
        let ruleAlpha: CGFloat = isDarkMode ? 0.18 : 0.14, ruleShade: CGFloat = isDarkMode ? 0.85 : 0.25
        ctx.saveGState()
        if payload.paperStyle == .dotted {
            ctx.setFillColor(red: ruleShade, green: ruleShade, blue: ruleShade + 0.08, alpha: ruleAlpha * 1.8)
            ctx.addPath(pattern); ctx.fillPath()
        } else if payload.paperStyle != .blank {
            ctx.setStrokeColor(red: ruleShade, green: ruleShade, blue: ruleShade + 0.08, alpha: ruleAlpha)
            ctx.setLineWidth(payload.paperStyle == .grid ? 0.75 : 1.0); ctx.addPath(pattern); ctx.strokePath()
        }
        ctx.restoreGState()

        for stroke in payload.strokes where !stroke.points.isEmpty {
            let c = resolvedRGBA(forHex: stroke.colorHex, isDarkMode: isDarkMode)
            ctx.saveGState()
            ctx.setStrokeColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha * stroke.opacity)
            ctx.setLineWidth(max(0.5, stroke.lineWidth)); ctx.setLineJoin(.round)
            ctx.setLineCap(stroke.tool == .highlighter ? .butt : .round)
            ctx.addPath(buildCGPath(for: stroke.points)); ctx.strokePath()
            ctx.restoreGState()
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest) ? (mutableData as Data) : nil
    }

    @discardableResult
    public static func savePreviewSnapshot(
        payload: inout SketchPayload, noteId: UUID, attachmentStore: AttachmentStore,
        width: CGFloat = 680, isDarkMode: Bool = false
    ) throws -> Attachment {
        guard let pngData = renderPNG(payload: payload, width: width, scale: 2.0, isDarkMode: isDarkMode) else {
            throw NSError(domain: "AexusEditor.SketchCanvas", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.t("无法渲染涂鸦 PNG 快照。", "Failed to render sketch PNG snapshot.")])
        }
        let previewId = payload.previewAttachmentId ?? UUID()
        payload.previewAttachmentId = previewId
        let shortId = String(previewId.uuidString.prefix(8)).lowercased()
        return try attachmentStore.saveData(
            pngData, noteId: noteId, filename: "sketch-\(shortId).png", attachmentId: previewId,
            kind: .sketch, mimeType: "image/png", utTypeIdentifier: UTType.png.identifier
        )
    }
}

// MARK: - SketchCanvasView

public struct SketchCanvasView: View {
    @Binding public var sketch: SketchPayload
    public let noteId: UUID
    public let attachmentStore: AttachmentStore
    public let isReadOnly: Bool
    public let onPreviewSaved: ((Attachment) -> Void)?
    public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeTool: SketchActiveTool = .pen
    @State private var selectedColorHex = SketchCanvasRenderer.palette[0].hex
    @State private var baseLineWidth: CGFloat = 3.0
    @State private var activeStroke: SketchStroke?
    @State private var eraserCursor: CGPoint?
    @State private var didEraseInCurrentDrag = false
    @State private var preEraseSnapshot: [SketchStroke]?
    @State private var undoStack: [[SketchStroke]] = []
    @State private var redoStack: [[SketchStroke]] = []
    @State private var measuredWidth: CGFloat = 680
    @State private var dragStartHeight: CGFloat?
    @State private var isHoveringCard = false
    @State private var isHoveringResizeBar = false
    @State private var pushedResizeCursor = false
    @State private var statusFeedback: String?
    @State private var statusTask: DispatchWorkItem?
    @State private var pendingSnapshotTask: DispatchWorkItem?
    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)

    public init(
        sketch: Binding<SketchPayload>, noteId: UUID, attachmentStore: AttachmentStore,
        isReadOnly: Bool = false, onPreviewSaved: ((Attachment) -> Void)? = nil, onDeleteBlock: (() -> Void)? = nil
    ) {
        self._sketch = sketch; self.noteId = noteId; self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly; self.onPreviewSaved = onPreviewSaved; self.onDeleteBlock = onDeleteBlock
    }

    private var isDarkMode: Bool { colorScheme == .dark }
    private var canvasHeight: CGFloat { SketchCanvasRenderer.clampedHeight(sketch.canvasHeight) }
    private var paperBackground: Color { isDarkMode ? Color(red: 0.137, green: 0.137, blue: 0.149) : Color(red: 1, green: 0.996, blue: 0.984) }
    private var currentEraserRadius: CGFloat { max(10, baseLineWidth * 2.2) }

    public var body: some View {
        VStack(spacing: 0) {
            if !isReadOnly { studioToolbar; Rectangle().fill(AexusTokens.hairline).frame(height: 0.8) }
            ZStack(alignment: .bottomTrailing) {
                GeometryReader { geo in
                    drawingCanvas.frame(width: geo.size.width, height: geo.size.height)
                        .background(paperBackground).contentShape(Rectangle())
                        .gesture(isReadOnly ? nil : drawingGesture)
                        .onAppear { if geo.size.width > 40 { measuredWidth = geo.size.width } }
                        .onChange(of: geo.size.width) { _, w in if w > 40 { measuredWidth = w } }
                }.frame(height: canvasHeight)

                if sketch.strokes.isEmpty && activeStroke == nil && !isReadOnly {
                    HStack(spacing: 7) {
                        Image(systemName: "pencil.and.scribble").font(.system(size: 14, weight: .semibold)).foregroundStyle(accentGold.opacity(0.85))
                        Text(L10n.t("自由绘制或批注", "Sketch or annotate freely")).font(.system(size: 12, weight: .medium)).foregroundStyle(AexusTokens.tertiaryInk)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).fill(AexusTokens.subtleControlFill.opacity(0.65)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                }

                if let statusFeedback {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(accentGold)
                        Text(statusFeedback).font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5).background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(AexusTokens.glassBorder, lineWidth: 0.7)).padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            if !isReadOnly { Rectangle().fill(AexusTokens.hairline).frame(height: 0.75); resizeHandleBar }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isHoveringCard ? AexusTokens.glassBorder : AexusTokens.hairline, lineWidth: isHoveringCard ? 1.0 : 0.85))
        .shadow(color: Color.black.opacity(isDarkMode ? (isHoveringCard ? 0.22 : 0.14) : (isHoveringCard ? 0.06 : 0.025)), radius: isHoveringCard ? 8 : 4, x: 0, y: isHoveringCard ? 3 : 1)
        .padding(.vertical, 6).animation(AexusMotion.microHover, value: isHoveringCard).onHover { isHoveringCard = $0 }
        .onDisappear {
            if pushedResizeCursor { NSCursor.pop(); pushedResizeCursor = false }
            pendingSnapshotTask?.cancel(); pendingSnapshotTask = nil; statusTask?.cancel(); statusTask = nil
        }
    }

    // MARK: - Toolbar

    private var studioToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(SketchActiveTool.allCases, id: \.self) { tool in
                    Button { withAnimation(AexusMotion.snappySpring) { activeTool = tool } } label: {
                        Image(systemName: tool.systemImage).font(.system(size: 13, weight: .medium)).frame(width: 28, height: 24)
                            .foregroundStyle(activeTool == tool ? accentGold : AexusTokens.primaryInk)
                            .background(activeTool == tool ? accentGold.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: activeTool != tool)).aexusPointingHand().help(tool.localizedDisplayName)
                }
            }.padding(2.5).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))

            Rectangle().fill(AexusTokens.hairline).frame(width: 1, height: 18)

            HStack(spacing: 5) {
                ForEach(SketchCanvasRenderer.palette) { swatch in
                    let isSel = selectedColorHex == swatch.hex && activeTool != .eraser
                    Button { withAnimation(AexusMotion.snappySpring) { selectedColorHex = swatch.hex; if activeTool == .eraser { activeTool = .pen } } } label: {
                        Circle().fill(SketchCanvasRenderer.swiftUIColor(forHex: swatch.hex, isDarkMode: isDarkMode)).frame(width: 15, height: 15)
                            .overlay(Circle().stroke(Color.primary.opacity(0.22), lineWidth: 0.75))
                            .overlay(Circle().stroke(accentGold, lineWidth: isSel ? 2 : 0).padding(-2.5)).scaleEffect(isSel ? 1.08 : 1.0)
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 10)).aexusPointingHand().help(swatch.localizedName)
                }
            }

            Rectangle().fill(AexusTokens.hairline).frame(width: 1, height: 18)

            HStack(spacing: 6) {
                Circle().fill(activeTool == .eraser ? Color.secondary.opacity(0.5) : SketchCanvasRenderer.swiftUIColor(forHex: selectedColorHex, isDarkMode: isDarkMode))
                    .frame(width: min(14, max(4, baseLineWidth)), height: min(14, max(4, baseLineWidth))).frame(width: 16, height: 16)
                Slider(value: $baseLineWidth, in: 1.5...14.0).frame(width: 72).controlSize(.mini).tint(accentGold).aexusPointingHand()
                    .help(L10n.t("笔触粗细：\(Int(baseLineWidth.rounded())) pt", "Stroke width: \(Int(baseLineWidth.rounded())) pt"))
            }

            Spacer(minLength: 4)

            Menu {
                ForEach(SketchPaperStyle.allCases, id: \.self) { style in
                    Button { sketch.paperStyle = style; schedulePreviewSnapshot() } label: {
                        HStack { Text(style.localizedDisplayName); if sketch.paperStyle == style { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Image(systemName: paperStyleIcon(sketch.paperStyle)).font(.system(size: 13)).foregroundStyle(AexusTokens.secondaryInk).frame(width: 24, height: 24)
            }.menuStyle(.borderlessButton).fixedSize().aexusPointingHand()
            .help(L10n.t("纸张样式：\(sketch.paperStyle.localizedDisplayName)", "Paper Style: \(sketch.paperStyle.localizedDisplayName)"))

            HStack(spacing: 2) {
                historyButton("arrow.uturn.backward", disabled: undoStack.isEmpty, help: L10n.t("撤销", "Undo"), action: undo)
                historyButton("arrow.uturn.forward", disabled: redoStack.isEmpty, help: L10n.t("重做", "Redo"), action: redo)
            }

            Menu {
                Button { saveSnapshotNow(showToast: true) } label: { Label(L10n.t("保存 PNG 快照", "Save PNG Snapshot"), systemImage: "photo") }
                Button(action: clearCanvas) { Label(L10n.t("清空画布", "Clear Canvas"), systemImage: "xmark.bin") }.disabled(sketch.strokes.isEmpty)
                if let onDeleteBlock { Divider(); Button(role: .destructive, action: onDeleteBlock) { Label(L10n.t("删除手绘涂鸦", "Delete Sketch"), systemImage: "trash") } }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 13.5)).foregroundStyle(AexusTokens.secondaryInk).frame(width: 24, height: 24)
            }.menuStyle(.borderlessButton).fixedSize().aexusPointingHand().help(L10n.t("涂鸦操作", "Sketch Actions"))
        }.padding(.horizontal, 10).padding(.vertical, 7).background(AexusTokens.sidebarSurface)
    }

    private func historyButton(_ icon: String, disabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24) }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !disabled))
            .disabled(disabled).foregroundStyle(disabled ? .quaternary : .primary).aexusPointingHand(!disabled).help(help)
    }

    // MARK: - SwiftUI Canvas & Resize Handle

    private var drawingCanvas: some View {
        Canvas { context, size in
            let pattern = Path(SketchCanvasRenderer.paperPatternPath(style: sketch.paperStyle, width: size.width, height: size.height))
            if sketch.paperStyle == .dotted { context.fill(pattern, with: .color(isDarkMode ? Color.white.opacity(0.22) : Color.black.opacity(0.18))) }
            else if sketch.paperStyle != .blank {
                context.stroke(pattern, with: .color(isDarkMode ? Color.white.opacity(0.12) : Color.black.opacity(0.09)), lineWidth: sketch.paperStyle == .grid ? 0.75 : 1)
            }
            for stroke in sketch.strokes { drawStroke(stroke, in: &context) }
            if let activeStroke { drawStroke(activeStroke, in: &context) }
            if let cursor = eraserCursor, activeTool == .eraser {
                let r = currentEraserRadius
                context.stroke(Path(ellipseIn: CGRect(x: cursor.x - r, y: cursor.y - r, width: r * 2, height: r * 2)),
                               with: .color(Color.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
        }
    }

    private func drawStroke(_ stroke: SketchStroke, in context: inout GraphicsContext) {
        guard !stroke.points.isEmpty else { return }
        let color = SketchCanvasRenderer.swiftUIColor(forHex: stroke.colorHex, opacity: Double(stroke.opacity), isDarkMode: isDarkMode)
        context.stroke(Path(SketchCanvasRenderer.buildCGPath(for: stroke.points)), with: .color(color),
                       style: StrokeStyle(lineWidth: max(0.5, stroke.lineWidth), lineCap: stroke.tool == .highlighter ? .butt : .round, lineJoin: .round))
    }

    private var resizeHandleBar: some View {
        HStack {
            Spacer()
            Capsule().fill(isHoveringResizeBar ? accentGold.opacity(0.8) : Color.secondary.opacity(0.32))
                .frame(width: isHoveringResizeBar ? 52 : 42, height: 4).animation(AexusMotion.microHover, value: isHoveringResizeBar)
            Spacer()
        }
        .frame(height: 15).background(isHoveringResizeBar ? AexusTokens.hoverFill : AexusTokens.sidebarSurface).contentShape(Rectangle())
        .onHover { hovering in
            isHoveringResizeBar = hovering
            if hovering && !pushedResizeCursor { NSCursor.resizeUpDown.push(); pushedResizeCursor = true }
            else if !hovering && pushedResizeCursor { NSCursor.pop(); pushedResizeCursor = false }
        }
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { v in
                if dragStartHeight == nil { dragStartHeight = canvasHeight }
                sketch.canvasHeight = SketchCanvasRenderer.clampedHeight((dragStartHeight ?? canvasHeight) + v.translation.height)
            }
            .onEnded { _ in dragStartHeight = nil; schedulePreviewSnapshot() }
        ).help(L10n.t("上下拖动以调整画布高度", "Drag vertically to resize sketch height"))
    }

    // MARK: - Gestures & Actions

    private var drawingGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let loc = value.location
                if activeTool == .eraser {
                    eraserCursor = loc; if preEraseSnapshot == nil { preEraseSnapshot = sketch.strokes }
                    let rem = SketchCanvasRenderer.eraseStrokes(sketch.strokes, at: loc, eraserRadius: currentEraserRadius)
                    if rem.count != sketch.strokes.count { didEraseInCurrentDrag = true; sketch.strokes = rem }
                } else if let modelTool = activeTool.modelTool {
                    let pt = SketchPoint(x: loc.x, y: loc.y, pressure: 1.0)
                    if activeStroke == nil {
                        let m = SketchCanvasRenderer.toolMetrics(for: modelTool, baseWidth: baseLineWidth)
                        activeStroke = SketchStroke(tool: modelTool, colorHex: selectedColorHex, lineWidth: m.lineWidth, opacity: m.opacity, points: [pt])
                    } else { activeStroke?.points.append(pt) }
                }
            }
            .onEnded { _ in
                if activeTool == .eraser {
                    eraserCursor = nil
                    if didEraseInCurrentDrag, let snap = preEraseSnapshot { pushUndoState(snap); schedulePreviewSnapshot() }
                    preEraseSnapshot = nil; didEraseInCurrentDrag = false
                } else if let finished = activeStroke {
                    pushUndoState(sketch.strokes); sketch.strokes.append(finished); activeStroke = nil; schedulePreviewSnapshot()
                }
            }
    }

    private func pushUndoState(_ prev: [SketchStroke]) { undoStack.append(prev); if undoStack.count > 50 { undoStack.removeFirst() }; redoStack.removeAll() }
    private func undo() { guard let prev = undoStack.popLast() else { return }; redoStack.append(sketch.strokes); sketch.strokes = prev; schedulePreviewSnapshot() }
    private func redo() { guard let next = redoStack.popLast() else { return }; undoStack.append(sketch.strokes); sketch.strokes = next; schedulePreviewSnapshot() }
    private func clearCanvas() { guard !sketch.strokes.isEmpty else { return }; pushUndoState(sketch.strokes); sketch.strokes.removeAll(); schedulePreviewSnapshot() }

    private func schedulePreviewSnapshot() {
        pendingSnapshotTask?.cancel()
        let task = DispatchWorkItem { saveSnapshotNow(showToast: false) }
        pendingSnapshotTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: task)
    }

    private func saveSnapshotNow(showToast: Bool) {
        var copy = sketch
        do {
            let att = try SketchCanvasRenderer.savePreviewSnapshot(payload: &copy, noteId: noteId, attachmentStore: attachmentStore, width: max(320, measuredWidth), isDarkMode: isDarkMode)
            sketch.previewAttachmentId = copy.previewAttachmentId; onPreviewSaved?(att)
            if showToast { showStatus(L10n.t("已保存 PNG 快照", "PNG Snapshot Saved")) }
        } catch { if showToast { showStatus(L10n.t("快照保存失败", "Snapshot Failed")) } }
    }

    private func showStatus(_ message: String) {
        statusTask?.cancel(); withAnimation { statusFeedback = message }
        let task = DispatchWorkItem { withAnimation { statusFeedback = nil } }
        statusTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: task)
    }

    private func paperStyleIcon(_ style: SketchPaperStyle) -> String {
        switch style { case .blank: return "rectangle"; case .lined: return "line.3.horizontal"; case .grid: return "squareshape.split.3x3"; case .dotted: return "circle.grid.3x3" }
    }
}
