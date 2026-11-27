import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// Full-featured native Draw.io Workspace + Live Side-by-Side Split Note Studio,
/// 1:1 Node-Note Quick Fusion Bar, 120Hz Topological Walkthrough HUD, and Drag-to-Canvas Drop Zone.
public struct DrawioStudioWorkspaceView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var canvasController: DrawioCanvasController
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("aexus.drawio.splitNoteWidth.v1") private var persistedSplitWidth: Double = 410
    @State private var liveSplitWidth: CGFloat? = nil
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringSplitDivider: Bool = false
    @State private var isRenamingHeaderTitle: Bool = false
    @State private var headerTitleDraft: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var notePickerFilter: String = ""

    private let minSplitWidth: CGFloat = 320
    private let maxSplitWidth: CGFloat = 680

    public init(appState: AppState, isWorkspaceActive: Bool = true) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._canvasController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var effectiveSplitNoteId: UUID? {
        drawioStore.resolvedEffectiveSplitNoteId
    }

    private var clampedSplitWidth: CGFloat {
        let raw = liveSplitWidth ?? CGFloat(persistedSplitWidth)
        return min(max(raw, minSplitWidth), maxSplitWidth)
    }

    public var body: some View {
        VStack(spacing: 0) {
            fusionTopToolbar
            HairlineDivider(axis: .horizontal)

            GeometryReader { geo in
                HStack(spacing: 0) {
                    // Left / Main: Full Offline Draw.io v32.7.4 Canvas + Walkthrough HUD + Drop Overlay
                    ZStack(alignment: .bottom) {
                        DrawioWebCanvasRepresentable(
                            controller: canvasController,
                            isDark: isDarkAppearance,
                            isActive: isWorkspaceActive,
                            onDropIdentifierString: { rawToken, dropPoint in
                                drawioStore.handleCanvasDropToken(rawToken, at: dropPoint)
                            },
                            onDropTargetChanged: { targeted in
                                if isDropTargeted != targeted {
                                    isDropTargeted = targeted
                                }
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onDrop(of: [.plainText, .text], isTargeted: $isDropTargeted) { providers, location in
                            handleDropProviders(providers, at: location)
                        }

                        if isDropTargeted {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color(hex: "#F08705"), style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                                .background(Color(hex: "#F08705").opacity(0.06))
                                .padding(10)
                                .allowsHitTesting(false)
                        }

                        if canvasController.isWalkthroughActive {
                            walkthroughFloatingHUD
                                .padding(.bottom, 18)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Right: Resizable Split Note Studio ("左图右文" Real-Time Paired Note Editor)
                    // Unmount when leaving `.drawioStudio` so `AppleNotesTextView` detaches `firstResponder` cleanly.
                    if isWorkspaceActive && drawioStore.isSplitStudioVisible {
                        splitResizeDivider(totalWidth: geo.size.width)
                        splitNoteStudioPane
                            .frame(width: min(clampedSplitWidth, max(minSplitWidth, geo.size.width * 0.46)))
                    }
                }
            }
        }
        .background(AppleNotesTheme.editorBackground)
        .onAppear {
            drawioStore.bootstrapIfNeeded()
            drawioStore.markWorkspaceMounted()
            if let active = drawioStore.activeDiagram {
                if canvasController.activeDiagramId != active.id {
                    drawioStore.selectDiagram(id: active.id, isDark: isDarkAppearance)
                } else {
                    drawioStore.pushAllNoteMetadataOverlays()
                }
            }
        }
        .onChange(of: isWorkspaceActive) { _, active in
            if !active {
                if isRenamingHeaderTitle {
                    if let id = drawioStore.activeDiagram?.id {
                        drawioStore.renameDiagram(id: id, newTitle: headerTitleDraft)
                    }
                    isRenamingHeaderTitle = false
                }
                appState.flushPendingSaves(flushDrawioCanvas: false)
            } else {
                drawioStore.pushAllNoteMetadataOverlays()
            }
        }
        .onChange(of: isDarkAppearance) { _, nextDark in
            canvasController.pushPreferences(darkMode: nextDark)
        }
        .onDisappear {
            canvasController.flushSnapshotNow()
        }
        .sheet(isPresented: $drawioStore.isTemplateGalleryPresented) {
            DrawioTemplateGallerySheet(
                accentColor: sidebarStore.accentColor,
                onSelectTemplate: { template, createLinkedNotes in
                    drawioStore.isTemplateGalleryPresented = false
                    _ = drawioStore.createDiagramFromTemplate(
                        template,
                        createLinkedNotes: createLinkedNotes,
                        isDark: isDarkAppearance
                    )
                },
                onCancel: {
                    drawioStore.isTemplateGalleryPresented = false
                }
            )
        }
        .sheet(isPresented: $drawioStore.isNotePickerPresented) {
            existingNotePickerSheet
        }
    }

    // MARK: - Top Single-Line Fusion Command Bar

    private var fusionTopToolbar: some View {
        let diagram = drawioStore.activeDiagram
        let accent = Color(hex: diagram?.accentHex ?? "#F08705")
        let boundCount = drawioStore.liveActiveDiagramBindings.count

        return HStack(spacing: 10) {
            // 1. Diagram Icon & Inline Title
            HStack(spacing: 7) {
                Image(systemName: diagram?.icon ?? "flowchart")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)

                if isRenamingHeaderTitle {
                    TextField("Diagram Title", text: $headerTitleDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 200)
                        .onSubmit {
                            if let id = diagram?.id {
                                drawioStore.renameDiagram(id: id, newTitle: headerTitleDraft)
                            }
                            isRenamingHeaderTitle = false
                        }
                } else {
                    Button {
                        headerTitleDraft = diagram?.title ?? ""
                        isRenamingHeaderTitle = true
                    } label: {
                        Text(diagram?.title ?? "Draw.io Studio")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .help("Click to rename diagram")
                }

                Text("\(canvasController.currentPageName) · \(boundCount) linked")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }

            // 2. 1:1 Auto-Note Binding Toggle Pill
            if let diag = diagram {
                Button {
                    drawioStore.toggleAutoBindNewNodes(id: diag.id)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(diag.autoBindNewNodes ? Color.green : AppleNotesTheme.tertiaryText)
                            .frame(width: 6.5, height: 6.5)
                        Text(diag.autoBindNewNodes ? "新节点自动建笔记" : "手动绑定模式")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(diag.autoBindNewNodes ? Color.green.opacity(0.12) : AppleNotesTheme.secondarySurface)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(diag.autoBindNewNodes ? Color.green.opacity(0.35) : AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("开启后，画布上每新增一个实体节点都会自动创建并 1:1 绑定一篇专属 Aexus 笔记（保持单步 ⌘Z 撤销）")
            }

            Spacer(minLength: 6)

            // 3. Contextual Selected Vertex Fusion Actions
            selectedCellContextualActions

            // 4. Auto-Layout & Heatmap & Walkthrough & Compiler Menu
            Menu {
                Section("Auto Layout (Hierarchical / ELK)") {
                    Button {
                        canvasController.runAutoLayout(direction: .leftToRight)
                    } label: {
                        Label("Auto-Layout Left → Right (LR)", systemImage: "arrow.right.square")
                    }
                    Button {
                        canvasController.runAutoLayout(direction: .topToBottom)
                    } label: {
                        Label("Auto-Layout Top → Bottom (TB)", systemImage: "arrow.down.square")
                    }
                }

                Divider()

                Section("Bi-Directional Compiler") {
                    Button {
                        drawioStore.batchBindUnboundNodesOnActiveCanvas()
                    } label: {
                        Label("为画布全部未绑定节点生成关联笔记 (1:1)", systemImage: "link.badge.plus")
                    }

                    Button {
                        drawioStore.requestSynthesizeDiagramToNote()
                    } label: {
                        Label("汇编整张架构图为综述笔记 (Topological Spec)", systemImage: "doc.richtext")
                    }

                    if let activeNote = effectiveSplitNoteId.flatMap({ drawioStore.activeNote(for: $0) }),
                       !appState.isNoteRedactedLocked(activeNote) {
                        Button {
                            _ = drawioStore.compileNoteToDiagram(
                                note: activeNote,
                                direction: .leftToRight,
                                splitHeadingsIntoSubNotes: true,
                                isDark: isDarkAppearance
                            )
                        } label: {
                            Label("将当前笔记大纲编译为新 Draw.io 架构图", systemImage: "wand.and.stars")
                        }
                    }
                }

                Divider()

                Section("Import & Export") {
                    Button {
                        drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
                    } label: {
                        Label("Import Local .drawio / .xml…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        canvasController.performCommand("exportDrawio")
                    } label: {
                        Label("Export as .drawio…", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        canvasController.performCommand("exportSvg")
                    } label: {
                        Label("Export as Vector .svg…", systemImage: "photo.artframe")
                    }
                    Button {
                        canvasController.performCommand("exportPng")
                    } label: {
                        Label("Export as High-DPI .png…", systemImage: "photo")
                    }
                    Button {
                        canvasController.performCommand("exportPdf")
                    } label: {
                        Label("Export as Vector .pdf…", systemImage: "doc.richtext")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                    Text("融合工具")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("自动排版、拓扑综述汇编、笔记大纲转架构图及导入导出")

            // 5. Status Heatmap Toggle
            Button {
                canvasController.isHeatmapEnabled.toggle()
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Image(systemName: canvasController.isHeatmapEnabled ? "flame.fill" : "flame")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(canvasController.isHeatmapEnabled ? Color.orange : AppleNotesTheme.secondaryText)
                        Text("状态热力")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    Image(systemName: canvasController.isHeatmapEnabled ? "flame.fill" : "flame")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canvasController.isHeatmapEnabled ? Color.orange : AppleNotesTheme.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(canvasController.isHeatmapEnabled ? Color.orange.opacity(0.15) : AppleNotesTheme.secondarySurface)
                )
            }
            .buttonStyle(.plain)
            .help("按关联笔记的待办进度与内容充实度在节点右上角渲染实时语义热力徽章")

            // 6. 120Hz Topological Walkthrough Mode
            Button {
                if canvasController.isWalkthroughActive {
                    canvasController.stopWalkthrough()
                } else {
                    canvasController.startWalkthrough { step in
                        if let nid = step.noteId, drawioStore.activeNote(for: nid) != nil {
                            drawioStore.splitStudioNoteId = nid
                            drawioStore.isSplitStudioVisible = true
                        }
                    }
                }
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Image(systemName: canvasController.isWalkthroughActive ? "stop.fill" : "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(canvasController.isWalkthroughActive ? "退出路演" : "拓扑路演")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    Image(systemName: canvasController.isWalkthroughActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(canvasController.isWalkthroughActive ? accent.opacity(0.20) : AppleNotesTheme.secondarySurface)
                )
            }
            .buttonStyle(.plain)
            .help("按架构图上下游拓扑连线顺序逐节点聚光灯运镜，并在右侧同步展示关联笔记")

            // 7. Toggle Split Note Studio ("左图右文")
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    drawioStore.isSplitStudioVisible.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("关联笔记分屏")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(drawioStore.isSplitStudioVisible ? sidebarStore.accessibleAccentColor : AppleNotesTheme.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(drawioStore.isSplitStudioVisible ? sidebarStore.accentColor.opacity(0.16) : AppleNotesTheme.secondarySurface)
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("开启/收起右侧关联笔记实时富文本工作台 (支持 LaTeX 公式、表格、待办清单)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(AppleNotesTheme.sidebarBackground)
    }

    @ViewBuilder
    private var selectedCellContextualActions: some View {
        if canvasController.selectionCount > 0 && canvasController.isSelectedVertex {
            if let noteId = canvasController.selectedNoteId,
               let boundNote = drawioStore.activeNote(for: noteId) {
                HStack(spacing: 6) {
                    Button {
                        drawioStore.splitStudioNoteId = noteId
                        drawioStore.isSplitStudioVisible = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(hex: "#F08705"))
                            Text(boundNote.title.isEmpty ? "Untitled Note" : boundNote.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                                .frame(maxWidth: 135)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#F08705").opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("在分屏编辑器定位此节点的关联笔记")

                    Button {
                        drawioStore.projectNoteSpecToCanvasCell(noteId: noteId, cellId: canvasController.selectedCellId)
                    } label: {
                        Image(systemName: "function")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("将笔记标题、待办摘要或首条 LaTeX 公式投射至当前图形卡片")

                    if let cellId = canvasController.selectedCellId {
                        Button {
                            drawioStore.expandNoteOutlineDownstreamOnCanvas(noteId: noteId, cellId: cellId)
                        } label: {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("将该笔记中的各级标题/清单一键展开为下游关联子节点")
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Button {
                        canvasController.createAndBindNoteForSelectedOrSpecificCell(cellId: canvasController.selectedCellId)
                    } label: {
                        Label("新建关联笔记", systemImage: "plus.square.on.square")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(hex: "#F08705").opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        drawioStore.pendingCellIdForBinding = canvasController.selectedCellId
                        drawioStore.pendingCellTitleForBinding = canvasController.selectedCellTitle
                        drawioStore.isNotePickerPresented = true
                    } label: {
                        Text("绑定已有…")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AppleNotesTheme.secondarySurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Split Note Studio Pane (Right Side of Draw.io Canvas)

    private func splitResizeDivider(totalWidth: CGFloat) -> some View {
        ZStack {
            HairlineDivider(axis: .vertical)
            Color.clear
                .frame(width: 7)
                .contentShape(Rectangle())
        }
        .frame(width: 7)
        .onHover { hovering in
            if hovering && !isHoveringSplitDivider {
                NSCursor.resizeLeftRight.push()
            } else if !hovering && isHoveringSplitDivider {
                NSCursor.pop()
            }
            isHoveringSplitDivider = hovering
        }
        .onDisappear {
            if isHoveringSplitDivider {
                NSCursor.pop()
                isHoveringSplitDivider = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = clampedSplitWidth
                    }
                    let base = dragStartWidth ?? clampedSplitWidth
                    let proposed = base - value.translation.width
                    let maxAllowed = min(maxSplitWidth, max(minSplitWidth, totalWidth * 0.46))
                    liveSplitWidth = min(max(proposed, minSplitWidth), maxAllowed)
                }
                .onEnded { _ in
                    if let finalW = liveSplitWidth {
                        persistedSplitWidth = Double(finalW)
                    }
                    liveSplitWidth = nil
                    dragStartWidth = nil
                }
        )
    }

    private var splitNoteStudioPane: some View {
        VStack(spacing: 0) {
            // Split Studio Header Bar
            HStack(spacing: 8) {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "#F08705"))

                if let noteId = effectiveSplitNoteId, let note = drawioStore.activeNote(for: noteId) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title.isEmpty ? "Untitled Node Note" : note.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)
                        Text(sidebarStore.snapshot.foldersById[note.folderId]?.name ?? "Notes")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    }
                } else {
                    Text("Node Linked Note")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }

                Spacer(minLength: 4)

                Toggle(isOn: $drawioStore.followCanvasSelection) {
                    Text("跟随选中")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("在 Draw.io 画布点击任意节点时自动切换到其关联笔记")

                if let noteId = effectiveSplitNoteId {
                    Button {
                        canvasController.spotlight(noteId: noteId)
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("在 Draw.io 画布中聚焦高亮此笔记对应的节点")

                    Button {
                        appState.flushPendingSaves()
                        appState.navigateToNote(id: noteId)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("切换至全屏笔记编辑器打开")
                }

                Button {
                    drawioStore.isSplitStudioVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("收起分屏笔记栏")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.sidebarBackground)

            HairlineDivider(axis: .horizontal)

            if let noteId = effectiveSplitNoteId {
                CanvasNotePreviewHostView(
                    appState: appState,
                    noteId: noteId,
                    externalCommandController: drawioStore.splitEditorCommandController,
                    onSwitchPreviewNote: { nextId in
                        drawioStore.splitStudioNoteId = nextId
                        canvasController.spotlight(noteId: nextId)
                    },
                    onClosePreview: {
                        drawioStore.isSplitStudioVisible = false
                    }
                )
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "square.on.circle")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(Color(hex: "#F08705"))
                    Text("在左侧画布添加或点击任意节点")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Text("新增图形节点会自动创建并绑定一篇 Aexus 笔记，\n在此处直接编写正文、LaTeX 公式、表格与待办清单。")
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            }
        }
        .background(SplitStudioResponderAnchor(drawioStore: drawioStore))
    }

    // MARK: - 120Hz Topological Walkthrough Floating HUD

    private var walkthroughFloatingHUD: some View {
        let steps = canvasController.walkthroughSteps
        let idx = canvasController.walkthroughIndex
        let current = (idx >= 0 && idx < steps.count) ? steps[idx] : nil

        return HStack(spacing: 12) {
            Button {
                canvasController.stepWalkthrough(delta: -1) { step in
                    if let nid = step.noteId, drawioStore.activeNote(for: nid) != nil {
                        drawioStore.splitStudioNoteId = nid
                        drawioStore.isSplitStudioVisible = true
                    }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12.5, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .center, spacing: 1) {
                Text("Step \(min(idx + 1, max(1, steps.count))) / \(max(1, steps.count))")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color(hex: "#F08705"))
                Text(current?.plainTitle ?? "Node")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 240)
            }

            Button {
                canvasController.stepWalkthrough(delta: 1) { step in
                    if let nid = step.noteId, drawioStore.activeNote(for: nid) != nil {
                        drawioStore.splitStudioNoteId = nid
                        drawioStore.isSplitStudioVisible = true
                    }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12.5, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)

            Divider()
                .frame(height: 18)

            Button("退出") {
                canvasController.stopWalkthrough()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 5)
    }

    // MARK: - Existing Note Picker Modal (Bind Shape to Existing Note)

    private var existingNotePickerSheet: some View {
        let candidates = appState.readableActiveNotes.filter { note in
            let q = notePickerFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return note.title.lowercased().contains(q) || note.snippet.lowercased().contains(q)
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("绑定节点至已有笔记")
                .font(.system(size: 15, weight: .semibold))

            TextField("搜索笔记标题或正文…", text: $notePickerFilter)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(candidates.prefix(80)) { note in
                        let displayTitle = note.title.isEmpty ? "Untitled Note" : note.title
                        Button {
                            canvasController.bindCellToExistingNote(
                                cellId: drawioStore.pendingCellIdForBinding,
                                noteId: note.id,
                                noteTitle: displayTitle
                            )
                            drawioStore.splitStudioNoteId = note.id
                            drawioStore.isNotePickerPresented = false
                        } label: {
                            HStack {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(Color(hex: "#F08705"))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayTitle)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(AppleNotesTheme.primaryText)
                                    if !note.snippet.isEmpty {
                                        Text(note.snippet)
                                            .font(.system(size: 11))
                                            .foregroundStyle(AppleNotesTheme.secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(AppleNotesTheme.secondarySurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 280)

            HStack {
                Spacer()
                Button("取消") {
                    drawioStore.isNotePickerPresented = false
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 420)
    }

    // MARK: - Drag-and-Drop Handler

    private func handleDropProviders(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let raw = item as? String else { return }
            Task { @MainActor in
                _ = drawioStore.handleCanvasDropToken(raw, at: location)
            }
        }
        return true
    }
}

// MARK: - Scientific & System Architecture Template Gallery Sheet

public struct DrawioTemplateGallerySheet: View {
    public let accentColor: Color
    public let onSelectTemplate: (DrawioBuiltInTemplate, Bool) -> Void
    public let onCancel: () -> Void

    @State private var autoCreateModuleNotes: Bool = true

    private let columns = [
        GridItem(.flexible(minimum: 220), spacing: 12),
        GridItem(.flexible(minimum: 220), spacing: 12)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("新建 Draw.io 科研与系统架构图")
                        .font(.system(size: 16, weight: .bold))
                    Text("从出版级科研流水线、多智能体 DAG 或分层架构模板起步，所有模块自动关联专属笔记。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Toggle("自动为模板中的每个核心模块创建并绑定独立笔记 (1:1 融合)", isOn: $autoCreateModuleNotes)
                .font(.system(size: 12.5, weight: .medium))

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(DrawioBuiltInTemplate.allCases) { tpl in
                    Button {
                        onSelectTemplate(tpl, autoCreateModuleNotes)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color(hex: tpl.accentHex).opacity(0.14))
                                    .frame(width: 38, height: 38)
                                Image(systemName: tpl.icon)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Color(hex: tpl.accentHex))
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(tpl.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .lineLimit(1)
                                Text(tpl.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(AppleNotesTheme.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 580)
    }
}

// MARK: - Inline Live Synced Draw.io Diagram Card (Embedded Inside Any Aexus Note via `/drawio`)

public struct InlineDrawioDiagramBlockView: View {
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let diagramId: UUID
    public let caption: String?
    public let onOpenInStudio: (UUID) -> Void
    public let onDeleteBlock: (() -> Void)?
    public let onUpdateBlock: ((UUID, String?) -> Void)?

    public init(
        drawioStore: DrawioStudioStore,
        diagramId: UUID,
        caption: String?,
        onOpenInStudio: @escaping (UUID) -> Void,
        onDeleteBlock: (() -> Void)? = nil,
        onUpdateBlock: ((UUID, String?) -> Void)? = nil
    ) {
        self.drawioStore = drawioStore
        self.diagramId = diagramId
        self.caption = caption
        self.onOpenInStudio = onOpenInStudio
        self.onDeleteBlock = onDeleteBlock
        self.onUpdateBlock = onUpdateBlock
    }

    private var diagram: DrawioDiagram? {
        drawioStore.diagrams.first(where: { $0.id == diagramId })
    }

    private var effectivePreviewSVG: String? {
        guard let resolved = diagram else { return nil }
        if let svg = resolved.svgPreview, !svg.isEmpty {
            return svg
        }
        return DrawioCompilerEngine.generatePreviewSVG(fromXML: resolved.xmlContent)
    }

    public var body: some View {
        let resolved = diagram
        let accent = Color(hex: resolved?.accentHex ?? "#F08705")

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: resolved?.icon ?? "flowchart")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(resolved != nil ? accent : AppleNotesTheme.secondaryText)

                if !drawioStore.diagrams.isEmpty, let onUpdateBlock {
                    Menu {
                        ForEach(drawioStore.diagrams) { item in
                            Button(item.title) {
                                onUpdateBlock(item.id, item.title)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(resolved?.title ?? (caption ?? "Diagram Deleted (Select Replacement)"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(resolved != nil ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Text(resolved?.title ?? (caption ?? "Diagram Unavailable"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(resolved != nil ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                }

                if let resolved {
                    Text("\(resolved.nodeCount) 节点 · \(resolved.pageCount) 页")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }

                Spacer(minLength: 4)

                if let targetId = resolved?.id {
                    Button {
                        onOpenInStudio(targetId)
                    } label: {
                        Label("在 Draw.io 中编辑", systemImage: "arrow.up.right.square")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("从笔记移除此内嵌架构图块（不会删除原画布）")
                }
            }

            if resolved != nil {
                DrawioSVGThumbnailView(
                    svgMarkup: effectivePreviewSVG,
                    fallbackIcon: resolved?.icon ?? "flowchart",
                    accentColor: accent
                )
                .frame(height: 185)
                .onTapGesture(count: 2) {
                    if let targetId = resolved?.id {
                        onOpenInStudio(targetId)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Text("关联的 Draw.io 画布已被删除，可点击上方菜单重新绑定其他画布或移除此内嵌块。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(AppleNotesTheme.secondarySurface.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(12)
        .background(AppleNotesTheme.secondarySurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 1)
        )
        .onAppear {
            drawioStore.bootstrapIfNeeded()
            drawioStore.markWorkspaceMounted()
        }
    }
}

// MARK: - Responder Hierarchy Anchor for Split Note Studio (`⌘P` & `⌘F` Routing)

private struct SplitStudioResponderAnchor: NSViewRepresentable {
    let drawioStore: DrawioStudioStore

    func makeNSView(context: Context) -> SplitStudioAnchorNSView {
        let view = SplitStudioAnchorNSView()
        view.onSuperviewChanged = { [weak drawioStore] host in
            drawioStore?.splitStudioHostView = host
        }
        return view
    }

    func updateNSView(_ nsView: SplitStudioAnchorNSView, context: Context) {
        drawioStore.splitStudioHostView = nsView.superview
    }

    static func dismantleNSView(_ nsView: SplitStudioAnchorNSView, coordinator: ()) {
        nsView.onSuperviewChanged?(nil)
        nsView.onSuperviewChanged = nil
    }
}

private final class SplitStudioAnchorNSView: NSView {
    var onSuperviewChanged: ((NSView?) -> Void)?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        onSuperviewChanged?(superview)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onSuperviewChanged?(window != nil ? superview : nil)
    }
}
