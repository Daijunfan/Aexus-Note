import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

// MARK: - Pad Center Studio Container (`VisualCanvasStudioView` — Node Flow Only)

/// Dedicated center studio for **Pad**, hosting warm-mounted **Node Flow** (`DrawioStudioWorkspaceView`)
/// under one calm 42pt header bar alongside an optional live bidirectional Canvas DSL code drawer.
public struct VisualCanvasStudioView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var drawioController: DrawioCanvasController
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var isEditingTitle: Bool = false
    @State private var titleDraft: String = ""

    // Live Bidirectional DSL Panel State
    @State private var dslText: String = ""
    @State private var dslDiagnostics: [CanvasDSLDiagnostic] = []
    @State private var isDSLDirty: Bool = false
    @State private var hasNewCanvasChangesChip: Bool = false
    @State private var dslParseTask: Task<Void, Never>? = nil

    public init(
        appState: AppState,
        isWorkspaceActive: Bool = true
    ) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._drawioController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var activeTitle: String {
        drawioStore.activeDiagram?.title ?? L10n.t("节点流图", "Node Flow")
    }

    private var activeDiagramId: UUID? {
        drawioStore.activeDiagramId
    }

    private var diagramDSLTemplates: [CanvasDSLBuiltInTemplate] {
        AexusCanvasDSL.availableTemplates().filter { $0.kind == .diagram }
    }

    public var body: some View {
        let _ = l10n.language

        VStack(spacing: 0) {
            if isWorkspaceActive {
                nodeFlowHeaderBar
                HairlineDivider(axis: .horizontal)
            }

            GeometryReader { geo in
                let useInlineDSL = geo.size.width >= 780
                let showDSL = isWorkspaceActive && sidebarStore.isVisualCanvasDSLPaneVisible

                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        ZStack {
                            // Keep Node Flow (Draw.io) WKWebView warm-mounted once visited so switching tabs takes 0ms
                            if drawioStore.hasMountedWorkspace || isWorkspaceActive {
                                DrawioStudioWorkspaceView(
                                    appState: appState,
                                    isWorkspaceActive: isWorkspaceActive
                                )
                                .opacity(isWorkspaceActive ? 1 : 0)
                                .allowsHitTesting(isWorkspaceActive)
                                .accessibilityHidden(!isWorkspaceActive)
                            }
                        }
                        .frame(minWidth: showDSL && useInlineDSL ? 280 : 0, maxWidth: .infinity, maxHeight: .infinity)

                        if showDSL && useInlineDSL {
                            HairlineDivider(axis: .vertical)
                            liveDSLCodePanel
                                .frame(minWidth: 260, idealWidth: 330, maxWidth: 460)
                                .frame(maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    if showDSL && !useInlineDSL {
                        Color.black.opacity(0.16)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(AexusMotion.panelSpring) {
                                    sidebarStore.isVisualCanvasDSLPaneVisible = false
                                }
                            }

                        let drawerWidth = geo.size.width >= 296
                            ? min(330, max(260, geo.size.width - 36))
                            : max(180, geo.size.width - 16)
                        HStack(spacing: 0) {
                            HairlineDivider(axis: .vertical)
                            liveDSLCodePanel
                        }
                        .frame(width: drawerWidth)
                        .frame(minWidth: geo.size.width >= 296 ? 260 : 180, maxHeight: .infinity)
                        .shadow(color: Color.black.opacity(0.18), radius: 14, x: -4)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(AexusMotion.panelSpring, value: sidebarStore.isVisualCanvasDSLPaneVisible)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
        .onAppear {
            if isWorkspaceActive {
                drawioStore.bootstrapIfNeeded()
                if sidebarStore.isVisualCanvasDSLPaneVisible && dslText.isEmpty {
                    refreshDSLFromActiveCanvas(force: true)
                }
            }
        }
        .onChange(of: isWorkspaceActive) { _, active in
            if active {
                drawioStore.bootstrapIfNeeded()
            } else {
                isEditingTitle = false
            }
        }
        .onChange(of: sidebarStore.isVisualCanvasDSLPaneVisible) { _, open in
            if open {
                refreshDSLFromActiveCanvas(force: true)
            }
            if isWorkspaceActive {
                drawioController.scheduleViewportRefit(delayMs: 140)
            }
        }
        .onChange(of: drawioStore.diagrams) { _, _ in
            guard sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            if !isDSLDirty {
                refreshDSLFromActiveCanvas(force: true)
            } else {
                hasNewCanvasChangesChip = true
            }
        }
        .onChange(of: drawioStore.activeDiagramId) { _, _ in
            isEditingTitle = false
            guard sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            refreshDSLFromActiveCanvas(force: true)
        }
    }

    // MARK: - Single Calm Node Flow Header Bar

    private var nodeFlowHeaderBar: some View {
        HStack(spacing: 8) {
            if isEditingTitle {
                AexusStyledInlineRenameField(
                    initialText: titleDraft.isEmpty ? activeTitle : titleDraft,
                    placeholder: L10n.t("流图名称", "Node Flow Title"),
                    fontSize: 13,
                    fontWeight: .semibold,
                    accentColor: sidebarStore.accentColor,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: 24,
                    onCommit: { newTitle, _ in
                        titleDraft = newTitle
                        commitHeaderRename()
                    },
                    onCancel: { _ in
                        isEditingTitle = false
                    }
                )
                .frame(maxWidth: 220)
            } else {
                Text(activeTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        beginRename()
                    }
                    .help(activeTitle)
            }

            Spacer(minLength: 4)

            if activeDiagramId != nil {
                TopBarIconButton(
                    systemImage: "sidebar.right",
                    isActive: drawioStore.isSplitStudioVisible,
                    tooltip: L10n.t("笔记分屏", "Split Note Pane")
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        drawioStore.isSplitStudioVisible.toggle()
                    }
                }

                TopBarIconButton(
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    isActive: sidebarStore.isVisualCanvasDSLPaneVisible,
                    tooltip: L10n.t("画布代码 (DSL)", "Canvas Code (DSL)")
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        sidebarStore.isVisualCanvasDSLPaneVisible.toggle()
                    }
                }

                nodeFlowOverflowMenu
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(AppleNotesTheme.editorBackground)
    }

    private var nodeFlowOverflowMenu: some View {
        Menu {
            Button(L10n.t("重命名…", "Rename…")) { beginRename() }
            Divider()
            Button(L10n.t("撤销", "Undo")) { drawioController.performCommand("undo") }
            Button(L10n.t("重做", "Redo")) { drawioController.performCommand("redo") }
            Divider()
            if let diagram = drawioStore.activeDiagram {
                Button(
                    diagram.autoBindNewNodes
                        ? L10n.t("关闭自动创建笔记", "Disable Auto-Create Notes")
                        : L10n.t("开启自动创建笔记", "Enable Auto-Create Notes")
                ) {
                    drawioStore.toggleAutoBindNewNodes(id: diagram.id)
                }
            }
            Button(
                drawioController.isHeatmapEnabled
                    ? L10n.t("隐藏节点状态", "Hide Node Status")
                    : L10n.t("显示节点状态", "Show Node Status")
            ) {
                drawioController.isHeatmapEnabled.toggle()
            }
            Button(
                drawioController.isWalkthroughActive
                    ? L10n.t("退出演示", "Exit Walkthrough")
                    : L10n.t("演示流程", "Start Walkthrough")
            ) {
                if drawioController.isWalkthroughActive {
                    drawioController.stopWalkthrough()
                } else {
                    drawioController.startWalkthrough { step in
                        if let id = step.noteId, drawioStore.containsActiveNote(id: id) {
                            drawioStore.splitStudioNoteId = id
                        }
                    }
                }
            }
            Button(
                drawioController.showCanvasGrid
                    ? L10n.t("隐藏网格", "Hide Grid")
                    : L10n.t("显示网格", "Show Grid")
            ) {
                drawioController.toggleCanvasGrid()
            }
            Menu(L10n.t("导出", "Export")) {
                Button(L10n.t("节点流图 (.drawio)…", "Node Flow (.drawio)…")) { drawioController.performCommand("exportDrawio") }
                Button("SVG…") { drawioController.performCommand("exportSvg") }
                Button("PDF…") { drawioController.performCommand("exportPdf") }
                Button("PNG…") { drawioController.exportRetinaPNG(scale: 2, transparent: false) }
                Button(L10n.t("生成综合笔记", "Synthesize to Note")) { drawioStore.requestSynthesizeDiagramToNote() }
            }
            Button(L10n.t("为未绑定形状创建笔记", "Create Notes for Unbound Shapes")) { drawioStore.batchBindUnboundNodesOnActiveCanvas() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(AexusTokens.secondaryInk)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("更多节点流图操作", "More Node Flow Actions"))
    }

    // MARK: - Live Bidirectional `AexusCanvasDSL` Code Panel

    private var liveDSLCodePanel: some View {
        let accent = sidebarStore.accessibleAccentColor
        let ctaFill = sidebarStore.accentColor
        let ctaInk = sidebarStore.accentForegroundColor
        let errorCount = dslDiagnostics.filter { $0.severity == .error }.count
        let templates = diagramDSLTemplates

        return VStack(spacing: 0) {
            // Header
            HStack(spacing: 5) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Canvas DSL")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if isDSLDirty {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .help(L10n.t("DSL 代码已修改，尚未应用到画布", "DSL modified, not yet applied"))
                }

                Spacer(minLength: 4)

                Menu {
                    ForEach(templates) { tpl in
                        Button {
                            loadDSLTemplate(tpl)
                        } label: {
                            Label(tpl.rawValue, systemImage: "flowchart")
                        }
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 10.5))
                        Text(L10n.t("模板 (\(templates.count))", "Templates (\(templates.count))"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(AexusTokens.primaryInk)
                }
                .menuStyle(.borderlessButton)
                .tint(AexusTokens.primaryInk)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3.5)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(AexusTokens.hairline, lineWidth: 0.7)
                )
                .fixedSize()
                .aexusPointingHand()
                .help(L10n.t("载入内置节点流图 DSL 模板", "Load built-in Node Flow DSL templates"))

                Button {
                    refreshDSLFromActiveCanvas(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("从当前画布刷新 DSL", "Refresh DSL from active canvas"))

                Button {
                    withAnimation(AexusMotion.panelSpring) {
                        sidebarStore.isVisualCanvasDSLPaneVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.sidebarBackground)

            HairlineDivider(axis: .horizontal)

            if hasNewCanvasChangesChip {
                HStack(spacing: 6) {
                    Text(L10n.t("画布有新更改", "Canvas has new changes"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.orange)
                    Spacer()
                    Button(L10n.t("点击刷新", "Refresh")) {
                        refreshDSLFromActiveCanvas(force: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.10))
                HairlineDivider(axis: .horizontal)
            }

            // Code Editor
            TextEditor(text: Binding(
                get: { dslText },
                set: { next in
                    dslText = next
                    isDSLDirty = true
                    scheduleLiveDSLParse(next)
                }
            ))
            .font(.system(size: 11.5, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppleNotesTheme.editorBackground)

            // Diagnostics Strip
            if !dslDiagnostics.isEmpty {
                HairlineDivider(axis: .horizontal)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(dslDiagnostics.prefix(8).enumerated()), id: \.offset) { _, diag in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(diag.severity == .error ? Color.red : Color.orange)
                                Text(L10n.t("第 \(diag.line):\(diag.column) 行: \(diag.message)", "Line \(diag.line):\(diag.column): \(diag.message)"))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 84)
                .background((errorCount > 0 ? Color.red : Color.orange).opacity(0.08))
            }

            HairlineDivider(axis: .horizontal)

            // Action Bar
            HStack(spacing: 6) {
                Button {
                    applyDSLToActiveCanvas()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                        Text(L10n.t("应用到画布", "Apply to Canvas"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(errorCount > 0 ? Color.white : ctaInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(errorCount > 0 ? Color.gray : ctaFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(errorCount > 0)
                .aexusPointingHand()

                Spacer(minLength: 4)

                Menu {
                    Button(L10n.t("复制 DSL 代码", "Copy DSL Code")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(dslText, forType: .string)
                        appState.showToast(L10n.t("已复制 AexusCanvasDSL 代码", "Copied AexusCanvasDSL"), icon: "doc.on.doc")
                    }
                    Button(L10n.t("复制渲染 SVG", "Copy Rendered SVG")) {
                        if case .success(let doc) = AexusCanvasDSL.parse(dslText) {
                            let svg = AexusCanvasDSL.renderSVG(doc, isDark: isDarkAppearance)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(svg, forType: .string)
                            appState.showToast(L10n.t("已复制 DSL 矢量 SVG", "Copied Vector SVG"), icon: "photo.artframe")
                        }
                    }
                    Divider()
                    Button(L10n.t("导出 .aexuscanvas 文件…", "Export .aexuscanvas File…")) {
                        exportDSLPayload(ext: "aexuscanvas", content: dslText)
                    }
                    Button(L10n.t("导出 SVG 文件…", "Export SVG File…")) {
                        if case .success(let doc) = AexusCanvasDSL.parse(dslText) {
                            let svg = AexusCanvasDSL.renderSVG(doc, isDark: isDarkAppearance)
                            exportDSLPayload(ext: "svg", content: svg)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11))
                        Text(L10n.t("导出", "Export"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(AppleNotesTheme.primaryText)
                }
                .menuStyle(.borderlessButton)
                .tint(AexusTokens.primaryInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(AexusTokens.hairline, lineWidth: 0.7)
                )
                .fixedSize()
                .aexusPointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.sidebarBackground)
        }
        .background(AppleNotesTheme.sidebarBackground)
    }

    // MARK: - Actions & Lifecycle Helpers

    private func beginRename() {
        guard activeDiagramId != nil else { return }
        titleDraft = activeTitle
        isEditingTitle = true
    }

    private func refreshDSLFromActiveCanvas(force: Bool) {
        guard force || !isDSLDirty else { return }
        dslText = drawioStore.exportDSL()
        isDSLDirty = false
        hasNewCanvasChangesChip = false
        validateDSLTextImmediately(dslText)
    }

    private func loadDSLTemplate(_ tpl: CanvasDSLBuiltInTemplate) {
        if case .success(let source) = AexusCanvasDSL.templateSource(tpl.rawValue) {
            dslText = source
            isDSLDirty = true
            validateDSLTextImmediately(source)
        }
    }

    private func scheduleLiveDSLParse(_ text: String) {
        dslParseTask?.cancel()
        dslParseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            validateDSLTextImmediately(text)
        }
    }

    private func validateDSLTextImmediately(_ text: String) {
        switch AexusCanvasDSL.parse(text) {
        case .success:
            dslDiagnostics = []
        case .failure(let diags):
            dslDiagnostics = diags
        }
    }

    private func applyDSLToActiveCanvas() {
        switch drawioStore.applyDSL(dslText, isDark: isDarkAppearance) {
        case .success:
            dslDiagnostics = []
            isDSLDirty = false
            hasNewCanvasChangesChip = false
        case .failure(let diags):
            dslDiagnostics = diags
        }
    }

    private func exportDSLPayload(ext: String, content: String) {
        let panel = NSSavePanel()
        let baseName = activeTitle.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(baseName.isEmpty ? "canvas" : baseName).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            try? content.data(using: .utf8)?.write(to: url)
            appState.showToast(L10n.t("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"), icon: "square.and.arrow.up")
        }
    }

    private func commitHeaderRename() {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingTitle = false
        guard !trimmed.isEmpty, let diag = drawioStore.activeDiagram else { return }
        drawioStore.renameDiagram(id: diag.id, newTitle: trimmed)
    }
}

// MARK: - Convenience Host Wrapper (`VisualCanvasStudioHostView`)

public struct VisualCanvasStudioHostView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool

    public init(appState: AppState, isWorkspaceActive: Bool = true) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
    }

    public var body: some View {
        VisualCanvasStudioView(appState: appState, isWorkspaceActive: isWorkspaceActive)
    }
}
