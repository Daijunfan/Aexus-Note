import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Center Primary Workspace for Standalone XMind MindMap Studio (`.mindmapStudio`)

public struct MindMapStudioWorkspaceView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var availableNotes: [Note]
    public var accentColor: Color
    public var accentHex: String
    public var showsTopHeader: Bool
    public var hidesDocumentHeaderInToolbar: Bool

    @Namespace private var subModeNamespace
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isEditingDocTitle: Bool = false
    @State private var docTitleDraft: String = ""
    @State private var hoveredSubMode: MindMapStudioSubMode? = nil
    @State private var isStructureMenuHovered: Bool = false
    @State private var isMoreMenuHovered: Bool = false
    @State private var isFavoriteHovered: Bool = false
    @State private var isCancelRelHovered: Bool = false
    @State private var isClearSearchHovered: Bool = false

    public init(
        store: MindMapStudioStore,
        availableNotes: [Note] = [],
        accentColor: Color = Color(red: 0.898, green: 0.663, blue: 0.0),
        accentHex: String = "#E5A900",
        showsTopHeader: Bool = true,
        hidesDocumentHeaderInToolbar: Bool = false
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.showsTopHeader = showsTopHeader
        self.hidesDocumentHeaderInToolbar = hidesDocumentHeaderInToolbar
    }

    public var body: some View {
        let _ = l10n.language
        GeometryReader { geo in
            let useInlineInspector = geo.size.width >= 700
            let showInspector = store.isFormatInspectorVisible && store.activeSubMode != .pitch

            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if showsTopHeader && store.activeSubMode != .pitch {
                        topStudioToolbar
                        Rectangle()
                            .fill(MindMapStudioPalette.hairline)
                            .frame(height: 0.5)
                    }

                    if let relSourceId = store.relationshipSourceNodeId,
                       let srcNode = store.activeDocument?.node(id: relSourceId) {
                        relationshipLinkingBanner(sourceTitle: srcNode.displayTitle)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if store.isSearchBarVisible && store.activeSubMode != .pitch {
                        inlineSearchStrip
                            .transition(.move(edge: .top).combined(with: .opacity))
                        Rectangle()
                            .fill(MindMapStudioPalette.hairline)
                            .frame(height: 0.5)
                    }

                    ZStack(alignment: .trailing) {
                        HStack(spacing: 0) {
                            centerStageView
                                .coordinateSpace(name: "MindMapCanvasSpace")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .animation(MindMapStudioMotion.snappySpring, value: store.activeSubMode)

                            if showInspector && useInlineInspector {
                                Rectangle()
                                    .fill(MindMapStudioPalette.hairline)
                                    .frame(width: 0.5)
                                MindMapFormatInspectorPanel(
                                    store: store,
                                    availableNotes: availableNotes,
                                    accentColor: accentColor
                                )
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }

                        if showInspector && !useInlineInspector {
                            Color.black.opacity(0.16)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(MindMapStudioMotion.panelSpring) {
                                        store.isFormatInspectorVisible = false
                                    }
                                }

                            HStack(spacing: 0) {
                                Rectangle()
                                    .fill(MindMapStudioPalette.hairline)
                                    .frame(width: 0.5)
                                MindMapFormatInspectorPanel(
                                    store: store,
                                    availableNotes: availableNotes,
                                    accentColor: accentColor
                                )
                            }
                            .frame(maxHeight: .infinity)
                            .shadow(color: Color.black.opacity(0.18), radius: 14, x: -4)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(MindMapStudioMotion.panelSpring, value: store.isFormatInspectorVisible)
                }

                if let toast = store.statusToastMessage {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text(toast)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MindMapStudioPalette.primaryInk)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(MindMapStudioPalette.hairline, lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, 61)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MindMapStudioPalette.editorPaperBackground)
        .background(
            ZStack {
                Button("") { store.toggleCollapseFocused() }
                    .buttonStyle(.plain)
                    .keyboardShortcut("/", modifiers: [.command])
                Button("") {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.isSearchBarVisible.toggle()
                        if !store.isSearchBarVisible { store.searchQuery = "" }
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: [.command])
            }
            .opacity(0)
            .allowsHitTesting(false)
        )
        .onAppear {
            store.bootstrapIfNeeded()
        }
    }

    // MARK: - Top Studio Toolbar

    private var topStudioToolbar: some View {
        let doc = store.activeDocument

        return ViewThatFits(in: .horizontal) {
            // Wide tier: full inline controls
            HStack(spacing: 10) {
                if !hidesDocumentHeaderInToolbar {
                    toolbarDocumentHeader(doc: doc)
                    Spacer(minLength: 6)
                }
                subModeGlassSwitcher
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    topicCreationButtons
                    toolbarDivider
                    structureMenuButton(doc: doc)
                    undoRedoButtons
                    searchButton
                    moreActionsMenu(doc: doc, includePrimaryTopicActions: false)
                    inspectorToggleButton
                }
            }

            // Compact tier: sub-mode switcher + structure + undo/redo + overflow + inspector
            HStack(spacing: 8) {
                if !hidesDocumentHeaderInToolbar {
                    toolbarDocumentHeader(doc: doc)
                }
                subModeGlassSwitcher
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    structureMenuButton(doc: doc)
                    undoRedoButtons
                    moreActionsMenu(doc: doc, includePrimaryTopicActions: true)
                    inspectorToggleButton
                }
            }

            // Narrow tier: sub-mode menu + overflow + inspector
            HStack(spacing: 6) {
                Menu {
                    ForEach(MindMapStudioSubMode.allCases) { mode in
                        Button {
                            withAnimation(MindMapStudioMotion.snappySpring) {
                                store.activeSubMode = mode
                            }
                        } label: {
                            Label(mode.displayName, systemImage: mode.systemImage)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.activeSubMode.systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(store.activeSubMode.displayName)
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .mindMapPointingHand()

                Spacer(minLength: 4)
                moreActionsMenu(doc: doc, includePrimaryTopicActions: true)
                inspectorToggleButton
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(MindMapStudioPalette.toolbarSurface)
    }

    @ViewBuilder
    private func toolbarDocumentHeader(doc: MindMapDocument?) -> some View {
        HStack(spacing: 7) {
            Image(systemName: doc?.structure.systemImage ?? "arrow.triangle.branch")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 24, height: 24)
                .background(accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))

            if isEditingDocTitle, let d = doc {
                AexusStyledInlineRenameField(
                    initialText: docTitleDraft.isEmpty ? d.title : docTitleDraft,
                    placeholder: L10n.t("输入导图标题…", "Enter mind map title…"),
                    fontSize: 14,
                    fontWeight: .semibold,
                    accentColor: accentColor,
                    fillColor: MindMapStudioPalette.elevatedCardSurface,
                    height: 24,
                    onCommit: { newTitle, _ in
                        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.renameDocument(id: d.id, newTitle: trimmed)
                        }
                        isEditingDocTitle = false
                    },
                    onCancel: { _ in
                        isEditingDocTitle = false
                    }
                )
                .frame(width: 200)
            } else {
                Text(doc?.title ?? L10n.t("思维导图", "Mind Map"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MindMapStudioPalette.primaryInk)
                    .lineLimit(1)
                    .mindMapPointingHand()
                    .help(L10n.t("双击重命名导图标题", "Double-click to rename mind map"))
                    .onTapGesture(count: 2) {
                        if let d = doc {
                            docTitleDraft = d.title
                            isEditingDocTitle = true
                        }
                    }
            }

            if let d = doc {
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.toggleFavorite(id: d.id)
                    }
                } label: {
                    Image(systemName: d.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(
                            d.isFavorite
                                ? Color.orange
                                : (isFavoriteHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.tertiaryInk)
                        )
                        .frame(width: 24, height: 24)
                        .background(
                            isFavoriteHovered ? MindMapStudioPalette.hoverSurface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .animation(MindMapStudioMotion.microHover, value: isFavoriteHovered)
                .onHover { isFavoriteHovered = $0 }
                .mindMapPointingHand()
                .help(d.isFavorite ? L10n.t("取消星标收藏", "Remove from Favorites") : L10n.t("加入星标收藏", "Add to Favorites"))

                if let studyDocId = d.linkedStudyDocId,
                   let firstExcerptNode = d.nodes.first(where: { $0.linkedStudyExcerptId != nil }),
                   let excerptId = firstExcerptNode.linkedStudyExcerptId,
                   let onJumpStudy = store.onNavigateToStudyExcerpt {
                    Button {
                        onJumpStudy(studyDocId, excerptId, firstExcerptNode.sourcePageIndex)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "book.pages")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.t("返回精读", "Back to Reader"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
                    .mindMapPointingHand()
                    .help(L10n.t("跳回关联的精读文献", "Jump back to linked Reader document"))
                } else if let noteId = d.linkedNoteId, let onJumpNote = store.onNavigateToNote {
                    Button {
                        onJumpNote(noteId)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "note.text")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.t("关联笔记", "Linked Note"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
                    .mindMapPointingHand()
                    .help(L10n.t("打开关联的笔记", "Open linked note"))
                }
            }
        }
    }

    @ViewBuilder
    private var topicCreationButtons: some View {
        MindMapToolbarIconButton(
            systemImage: "plus.rectangle.on.rectangle",
            tooltip: L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)"),
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.addChildToFocused()
            }
        }

        MindMapToolbarIconButton(
            systemImage: "return",
            tooltip: L10n.t("添加同级主题 (Return)", "Add Sibling Topic (Return)"),
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.addSiblingToFocused()
            }
        }

        MindMapToolbarIconButton(
            systemImage: "square.dashed",
            tooltip: L10n.t("添加分组外框", "Add Boundary"),
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.addBoundaryForSelection()
            }
        }

        MindMapToolbarIconButton(
            systemImage: "curlybraces",
            tooltip: L10n.t("添加大括号概要", "Add Summary"),
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.addSummaryForFocused()
            }
        }

        MindMapToolbarIconButton(
            systemImage: "point.topleft.down.curvedto.point.bottomright.up",
            tooltip: L10n.t("建立跨分支关联线", "Add Relationship"),
            isHighlighted: store.relationshipSourceNodeId != nil,
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.beginRelationshipLinking()
            }
        }
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(MindMapStudioPalette.hairline)
            .frame(width: 1, height: 15)
            .padding(.horizontal, 3)
    }

    private func structureMenuButton(doc: MindMapDocument?) -> some View {
        Menu {
            ForEach(MindMapStructure.allCases) { st in
                Button {
                    withAnimation(MindMapStudioMotion.panelSpring) {
                        store.setStructure(st)
                    }
                } label: {
                    Label(
                        doc?.structure == st ? "✓ \(st.localizedName)" : st.localizedName,
                        systemImage: st.systemImage
                    )
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: doc?.structure.systemImage ?? "square.3.layers.3d")
                    .font(.system(size: 12.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(MindMapStudioPalette.tertiaryInk)
            }
            .foregroundStyle(isStructureMenuHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isStructureMenuHovered ? MindMapStudioPalette.hoverSurface : Color.clear)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .onHover { isStructureMenuHovered = $0 }
        .mindMapPointingHand()
        .help(L10n.t("切换 7 大思维导图结构布局", "Switch between 7 Mind Map layouts"))
    }

    @ViewBuilder
    private var undoRedoButtons: some View {
        MindMapToolbarIconButton(
            systemImage: "arrow.uturn.backward",
            tooltip: L10n.t("撤销 (⌘Z)", "Undo (⌘Z)"),
            isDisabled: !store.canUndo,
            accentColor: accentColor
        ) {
            store.undo()
        }

        MindMapToolbarIconButton(
            systemImage: "arrow.uturn.forward",
            tooltip: L10n.t("重做 (⇧⌘Z)", "Redo (⇧⌘Z)"),
            isDisabled: !store.canRedo,
            accentColor: accentColor
        ) {
            store.redo()
        }
    }

    private var searchButton: some View {
        MindMapToolbarIconButton(
            systemImage: "magnifyingglass",
            tooltip: L10n.t("图内查找主题 (⌘F)", "Find Topics (⌘F)"),
            isHighlighted: store.isSearchBarVisible,
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.isSearchBarVisible.toggle()
                if !store.isSearchBarVisible { store.searchQuery = "" }
            }
        }
    }

    private func moreActionsMenu(doc: MindMapDocument?, includePrimaryTopicActions: Bool) -> some View {
        Menu {
            if includePrimaryTopicActions {
                Section(L10n.t("主题与标注", "Topics & Annotations")) {
                    Button { store.addChildToFocused() } label: { Label(L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)"), systemImage: "plus.rectangle.on.rectangle") }
                    Button { store.addSiblingToFocused() } label: { Label(L10n.t("添加同级主题 (Return)", "Add Sibling Topic (Return)"), systemImage: "return") }
                    Button { store.addBoundaryForSelection() } label: { Label(L10n.t("添加分组外框", "Add Boundary"), systemImage: "square.dashed") }
                    Button { store.addSummaryForFocused() } label: { Label(L10n.t("添加概要", "Add Summary"), systemImage: "curlybraces") }
                    Button { store.beginRelationshipLinking() } label: { Label(L10n.t("建立跨分支关联线", "Add Relationship"), systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            store.isSearchBarVisible.toggle()
                            if !store.isSearchBarVisible { store.searchQuery = "" }
                        }
                    } label: { Label(L10n.t("图内查找主题 (⌘F)", "Find Topics (⌘F)"), systemImage: "magnifyingglass") }
                }
                Divider()
            }
            if let d = doc, let convertHandler = store.onConvertMindMapToDiagram {
                Button {
                    convertHandler(d)
                } label: {
                    Label(L10n.t("一键编译为节点流图", "Convert to Node Flow"), systemImage: "flowchart")
                }
                Divider()
            }
            Section(L10n.t("精选导图模板 (8 套)", "Curated Templates (8)")) {
                ForEach(MindMapBuiltInTemplate.allCases) { tpl in
                    Button {
                        _ = store.createFromTemplate(tpl)
                    } label: {
                        Label(tpl.title, systemImage: tpl.icon)
                    }
                }
            }
            Section(L10n.t("导入与导出", "Import & Export")) {
                Button(L10n.t("导入 (.xmind / .opml / .md / .drawio)…", "Import (.xmind / .opml / .md / .drawio)…")) { store.presentImportPanel() }
                ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                    Button(L10n.t("导出 \(kind.title)…", "Export \(kind.title)…")) { store.presentExportPanel(kind: kind) }
                }
                Button(L10n.t("汇编整张导图为富文本笔记", "Compile Mind Map to Note")) { store.exportActiveMindMapToNote() }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isMoreMenuHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isMoreMenuHovered ? MindMapStudioPalette.hoverSurface : Color.clear)
                )
        }
        .menuStyle(.borderlessButton)
        .frame(width: 28)
        .onHover { isMoreMenuHovered = $0 }
        .mindMapPointingHand()
        .help(L10n.t("模板库、导入导出与跨画布转换", "Templates, Import/Export & Canvas Conversion"))
    }

    private var inspectorToggleButton: some View {
        MindMapToolbarIconButton(
            systemImage: "paintbrush.pointed",
            tooltip: store.isFormatInspectorVisible
                ? L10n.t("收起右侧格式检查器", "Hide Format Inspector")
                : L10n.t("展开右侧格式与样式检查器", "Show Format & Style Inspector"),
            isHighlighted: store.isFormatInspectorVisible,
            accentColor: accentColor
        ) {
            withAnimation(MindMapStudioMotion.panelSpring) {
                store.isFormatInspectorVisible.toggle()
            }
        }
    }

    private var subModeGlassSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(MindMapStudioSubMode.allCases) { mode in
                let isSelected = (store.activeSubMode == mode)
                let isHovered = (hoveredSubMode == mode)

                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.activeSubMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        Text(mode.displayName)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(
                        isSelected
                            ? accentColor
                            : (isHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(MindMapStudioPalette.activeSegmentSurface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.75)
                                )
                                .shadow(color: Color.black.opacity(0.06), radius: 2.5, y: 1)
                                .matchedGeometryEffect(id: "mindmapSubModeActivePill", in: subModeNamespace)
                        } else if isHovered {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(MindMapStudioPalette.hoverSurface)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        hoveredSubMode = mode
                    } else if hoveredSubMode == mode {
                        hoveredSubMode = nil
                    }
                }
                .mindMapPointingHand()
                .help(mode.tooltipHint)
            }
        }
        .padding(2.5)
        .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(MindMapStudioPalette.hairline, lineWidth: 0.65)
        )
    }

    private func relationshipLinkingBanner(sourceTitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.orange)
            Text(L10n.t("请点击任意目标主题，建立来自「\(sourceTitle)」的跨分支关联线（Esc 取消）", "Click any target topic to connect from \"\(sourceTitle)\" (Esc to cancel)"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(MindMapStudioPalette.primaryInk)
            Spacer()
            Button {
                withAnimation(MindMapStudioMotion.microHover) {
                    store.relationshipSourceNodeId = nil
                }
            } label: {
                Text(L10n.t("取消", "Cancel"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        isCancelRelHovered ? accentColor.opacity(0.16) : accentColor.opacity(0.10),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .onHover { isCancelRelHovered = $0 }
            .mindMapPointingHand()
            .help(L10n.t("取消建立关联线 (Esc)", "Cancel relationship linking (Esc)"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.10))
    }

    private var inlineSearchStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MindMapStudioPalette.tertiaryInk)

            TextField(L10n.t("搜索当前导图中的主题、备注、引用或 #标签…", "Search topics, notes, quotes, or #labels…"), text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))

            if !store.searchQuery.isEmpty {
                let matchCount = store.searchMatchingNodeIds.count
                Text(L10n.t("\(matchCount) 处匹配", "\(matchCount) \(matchCount == 1 ? "match" : "matches")"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.13), in: Capsule())
            }

            Button {
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.searchQuery = ""
                    store.isSearchBarVisible = false
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(isClearSearchHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.tertiaryInk)
            }
            .buttonStyle(.plain)
            .onHover { isClearSearchHovered = $0 }
            .mindMapPointingHand()
            .help(L10n.t("关闭导图内搜索", "Close search bar"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(MindMapStudioPalette.toolbarSurface)
        .onExitCommand {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.searchQuery = ""
                store.isSearchBarVisible = false
            }
        }
    }

    // MARK: - Center Mode Router

    @ViewBuilder
    private var centerStageView: some View {
        switch store.activeSubMode {
        case .map:
            MindMapCanvasView(store: store, accentColor: accentColor)
                .transition(.opacity)
        case .outliner:
            MindMapStudioOutlinerView(store: store, accentColor: accentColor)
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
        case .gantt:
            MindMapStudioGanttView(store: store, accentColor: accentColor)
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
        case .pitch:
            MindMapStudioPitchView(store: store, accentColor: accentColor)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
    }
}
