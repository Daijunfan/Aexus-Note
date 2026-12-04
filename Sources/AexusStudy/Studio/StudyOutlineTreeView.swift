import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - MarginNote Hierarchical Outline Notebook Tree View (Slim 38pt Chrome + High-Breathing Cards)

public struct StudyOutlineTreeView: View {
    public let documentTitle: String
    public let nodes: [StudyTreeNodeInput]
    @Binding public var selectedNodeId: UUID?
    @Binding public var multiSelectedIds: Set<UUID>
    public let accentColor: Color
    public let accentHex: String
    public let externalColorFilter: String?
    public let externalTagFilter: String?

    public var onSelectNode: (UUID) -> Void
    public var onOpenInspector: (UUID) -> Void
    public var onJumpToSource: (UUID) -> Void
    public var onToggleCollapse: (UUID) -> Void
    public var onAddCard: (_ parentId: UUID?) -> Void
    public var onRenameNode: (_ id: UUID, _ newTitle: String) -> Void
    public var onChangeColor: (_ id: UUID, _ colorHex: String) -> Void
    public var onIndent: (UUID) -> Void
    public var onOutdent: (UUID) -> Void
    public var onMoveSibling: (_ id: UUID, _ delta: Int) -> Void
    public var onReparent: (_ draggedId: UUID, _ newParentId: UUID?) -> Void
    public var onMergeNodes: ([UUID]) -> Void
    public var onImportMarkdownOutline: (_ markdown: String, _ parentId: UUID?) -> Void
    public var onCreateFlashcard: (UUID) -> Void
    public var onSendToNote: ((UUID) -> Void)?
    public var onSendToMindMap: ((UUID) -> Void)?
    public var onDeleteNode: (UUID) -> Void

    @State private var searchQuery: String = ""
    @State private var localColorFilter: String? = nil
    @State private var isColorFilterPopoverPresented: Bool = false
    @State private var isOverflowPopoverPresented: Bool = false
    @State private var isImportDrawerVisible: Bool = false
    @State private var importDraft: String = ""
    @State private var editingNodeId: UUID? = nil
    @State private var editingTitleDraft: String = ""
    @State private var hoveredRowId: UUID? = nil
    @State private var dropTargetRowId: UUID? = nil
    @State private var isRootDropTargeted: Bool = false
    @State private var cachedFlatRows: [StudyFlatOutlineRow] = []
    @State private var cachedParsedComments: [UUID: ParsedStudyComment] = [:]
    @State private var hasComputedOutline: Bool = false

    public init(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        selectedNodeId: Binding<UUID?>,
        multiSelectedIds: Binding<Set<UUID>>,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        externalColorFilter: String? = nil,
        externalTagFilter: String? = nil,
        onSelectNode: @escaping (UUID) -> Void = { _ in },
        onOpenInspector: @escaping (UUID) -> Void = { _ in },
        onJumpToSource: @escaping (UUID) -> Void = { _ in },
        onToggleCollapse: @escaping (UUID) -> Void = { _ in },
        onAddCard: @escaping (_ parentId: UUID?) -> Void = { _ in },
        onRenameNode: @escaping (_ id: UUID, _ newTitle: String) -> Void = { _, _ in },
        onChangeColor: @escaping (_ id: UUID, _ colorHex: String) -> Void = { _, _ in },
        onIndent: @escaping (UUID) -> Void = { _ in },
        onOutdent: @escaping (UUID) -> Void = { _ in },
        onMoveSibling: @escaping (_ id: UUID, _ delta: Int) -> Void = { _, _ in },
        onReparent: @escaping (_ draggedId: UUID, _ newParentId: UUID?) -> Void = { _, _ in },
        onMergeNodes: @escaping ([UUID]) -> Void = { _ in },
        onImportMarkdownOutline: @escaping (_ markdown: String, _ parentId: UUID?) -> Void = { _, _ in },
        onCreateFlashcard: @escaping (UUID) -> Void = { _ in },
        onSendToNote: ((UUID) -> Void)? = nil,
        onSendToMindMap: ((UUID) -> Void)? = nil,
        onDeleteNode: @escaping (UUID) -> Void = { _ in }
    ) {
        self.documentTitle = documentTitle
        self.nodes = nodes
        self._selectedNodeId = selectedNodeId
        self._multiSelectedIds = multiSelectedIds
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.externalColorFilter = externalColorFilter
        self.externalTagFilter = externalTagFilter
        self.onSelectNode = onSelectNode
        self.onOpenInspector = onOpenInspector
        self.onJumpToSource = onJumpToSource
        self.onToggleCollapse = onToggleCollapse
        self.onAddCard = onAddCard
        self.onRenameNode = onRenameNode
        self.onChangeColor = onChangeColor
        self.onIndent = onIndent
        self.onOutdent = onOutdent
        self.onMoveSibling = onMoveSibling
        self.onReparent = onReparent
        self.onMergeNodes = onMergeNodes
        self.onImportMarkdownOutline = onImportMarkdownOutline
        self.onCreateFlashcard = onCreateFlashcard
        self.onSendToNote = onSendToNote
        self.onSendToMindMap = onSendToMindMap
        self.onDeleteNode = onDeleteNode
    }

    private var effectiveColorFilter: String? {
        localColorFilter ?? externalColorFilter
    }

    private var flatRows: [StudyFlatOutlineRow] {
        if hasComputedOutline {
            return cachedFlatRows
        }
        return StudyOutlineTreeEngine.buildFlatOutline(
            nodes: nodes,
            searchQuery: searchQuery,
            colorHexFilter: effectiveColorFilter,
            tagFilter: externalTagFilter
        )
    }

    private func recomputeOutlineCache() {
        let rows = StudyOutlineTreeEngine.buildFlatOutline(
            nodes: nodes,
            searchQuery: searchQuery,
            colorHexFilter: effectiveColorFilter,
            tagFilter: externalTagFilter
        )
        var parsed: [UUID: ParsedStudyComment] = [:]
        parsed.reserveCapacity(rows.count)
        for row in rows where !row.node.commentText.isEmpty {
            parsed[row.id] = StudyCommentNoteHelper.parse(row.node.commentText)
        }
        cachedFlatRows = rows
        cachedParsedComments = parsed
        hasComputedOutline = true
    }

    public var body: some View {
        VStack(spacing: 0) {
            outlineSingleRowToolbar
            StudyHairlineDivider(axis: .horizontal)

            if isImportDrawerVisible {
                markdownImportDrawer
                    .transition(.move(edge: .top).combined(with: .opacity))
                StudyHairlineDivider(axis: .horizontal)
            }

            if multiSelectedIds.count >= 2 {
                multiSelectActionBar
                    .transition(.move(edge: .top).combined(with: .opacity))
                StudyHairlineDivider(axis: .horizontal)
            }

            if flatRows.isEmpty {
                emptyOutlinePlaceholder
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(flatRows) { row in
                                outlineRowView(row)
                                    .id(row.id)
                                    .transition(.asymmetric(
                                        insertion: .scale(scale: 0.97, anchor: .leading).combined(with: .opacity),
                                        removal: .opacity
                                    ))
                            }

                            rootDropSensorZone
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .animation(StudyDesignTokens.cardFlySpring, value: flatRows.map(\.id))
                    }
                    .onChange(of: selectedNodeId, initial: true) { _, nextId in
                        if let nextId {
                            withAnimation(StudyDesignTokens.microSpring) {
                                proxy.scrollTo(nextId, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.listBackground)
        .onAppear { recomputeOutlineCache() }
        .onChange(of: nodes) { _, _ in recomputeOutlineCache() }
        .onChange(of: searchQuery) { _, _ in recomputeOutlineCache() }
        .onChange(of: localColorFilter) { _, _ in recomputeOutlineCache() }
        .onChange(of: externalColorFilter) { _, _ in recomputeOutlineCache() }
        .onChange(of: externalTagFilter) { _, _ in recomputeOutlineCache() }
    }

    // MARK: - Single 38pt Clean Toolbar (Search + Color Filter Dot + `+ 新建` + `⋯`)

    private var outlineSingleRowToolbar: some View {
        ViewThatFits(in: .horizontal) {
            outlineToolbarContent(compact: false)
            outlineToolbarContent(compact: true)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(StudyDesignTokens.listBackground)
    }

    private func outlineToolbarContent(compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 7) {
            // 1. Compact Search Field
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextField(compact ? "搜索…" : "搜索大纲或批注…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchQuery.isEmpty {
                    Button(action: { searchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.horizontal, 8.5)
            .frame(minWidth: compact ? 72 : 120)
            .frame(height: 26)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            // 2. Highlight Color Filter Dot Popover
            Button(action: { isColorFilterPopoverPresented.toggle() }) {
                outlineColorFilterButtonLabel
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: false))
            .studyPointingHand()
            .help("按语义高亮颜色筛选卡片")
            .popover(isPresented: $isColorFilterPopoverPresented, arrowEdge: .bottom) {
                colorFilterPopoverContent
            }

            // 3. `+ 新建` Card Pill
            Button(action: {
                withAnimation(StudyDesignTokens.cardFlySpring) {
                    onAddCard(selectedNodeId)
                }
            }) {
                HStack(spacing: 3.5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .bold))
                    if !compact {
                        Text("新建")
                            .font(.system(size: 11.5, weight: .semibold))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, compact ? 7 : 9)
                .frame(height: 26)
                .background(accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .foregroundStyle(accentColor)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: false))
            .studyPointingHand()
            .help(selectedNodeId != nil ? "在当前选中节点下新建子卡片" : "新建根级精读卡片")

            // 4. `⋯` Overflow Actions Popover (Markdown Import, MindMap Sync, Multi-Merge)
            Button(action: { isOverflowPopoverPresented.toggle() }) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isImportDrawerVisible ? accentColor : StudyDesignTokens.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(
                        isImportDrawerVisible ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: false))
            .studyPointingHand()
            .help("批量导入 Markdown 大纲与同步选项")
            .popover(isPresented: $isOverflowPopoverPresented, arrowEdge: .bottom) {
                overflowActionsPopoverContent
            }
        }
    }

    private var outlineColorFilterButtonLabel: some View {
        HStack(spacing: 4) {
            if let activeHex = effectiveColorFilter {
                Circle()
                    .fill(Color(studyHex: activeHex))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
            } else {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }
            if !nodes.isEmpty {
                Text("\(flatRows.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(effectiveColorFilter != nil ? accentColor : StudyDesignTokens.tertiaryText)
            }
        }
        .padding(.horizontal, 7.5)
        .frame(height: 26)
        .background(
            effectiveColorFilter != nil ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private var colorFilterPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("高亮色彩筛选")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                if localColorFilter != nil {
                    Button(action: { localColorFilter = nil }) {
                        Text("显示全部")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 5, showHoverBackground: false))
                    .studyPointingHand()
                }
            }

            HStack(spacing: 8) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isSelected = effectiveColorFilter?.caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button(action: {
                        if localColorFilter?.caseInsensitiveCompare(swatch.hex) == .orderedSame {
                            localColorFilter = nil
                        } else {
                            localColorFilter = swatch.hex
                        }
                    }) {
                        VStack(spacing: 3) {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 19, height: 19)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.14), lineWidth: isSelected ? 2 : 0.7)
                                )
                            Text(swatch.label)
                                .font(.system(size: 9.5))
                                .foregroundStyle(isSelected ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                        }
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 7, showHoverBackground: false))
                    .studyPointingHand()
                }
            }

            Text("共显示 \(flatRows.count) / \(nodes.count) 张精读卡（按住 ⌘ 点击可多选合并）")
                .font(.system(size: 10.5))
                .foregroundStyle(StudyDesignTokens.tertiaryText)
        }
        .padding(12)
    }

    private var overflowActionsPopoverContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            overflowMenuItem(
                title: isImportDrawerVisible ? "收起 Markdown 批量导入栏" : "粘贴 Markdown 批量生成大纲…",
                icon: "text.badge.plus"
            ) {
                isOverflowPopoverPresented = false
                withAnimation(StudyDesignTokens.panelSpring) {
                    isImportDrawerVisible.toggle()
                }
            }

            if let onSendToMindMap, let rootOrSelected = selectedNodeId ?? nodes.first?.id {
                overflowMenuItem(
                    title: selectedNodeId != nil ? "推送当前子树至 XMind 导图" : "推送整棵大纲至 XMind 导图",
                    icon: "arrow.triangle.branch"
                ) {
                    isOverflowPopoverPresented = false
                    onSendToMindMap(rootOrSelected)
                }
            }

            if multiSelectedIds.count >= 2 {
                StudyHairlineDivider(axis: .horizontal)
                    .padding(.vertical, 2)
                overflowMenuItem(
                    title: "合并已选中的 \(multiSelectedIds.count) 张卡片",
                    icon: "arrow.triangle.merge"
                ) {
                    isOverflowPopoverPresented = false
                    let ordered = flatRows.map(\.id).filter { multiSelectedIds.contains($0) }
                    if ordered.count >= 2 {
                        onMergeNodes(ordered)
                        multiSelectedIds.removeAll()
                    }
                }
            }
        }
        .padding(7)
        .frame(width: 236)
    }

    private func overflowMenuItem(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 7, showHoverBackground: true))
        .studyPointingHand()
    }

    // MARK: - Markdown Batch Import Drawer

    private var markdownImportDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(selectedNodeId != nil ? "批量导入 Markdown 子分支" : "批量导入 Markdown 根级大纲")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Spacer()
                Button(action: {
                    withAnimation(StudyDesignTokens.panelSpring) {
                        isImportDrawerVisible = false
                    }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 5))
                .studyPointingHand()
            }

            TextEditor(text: $importDraft)
                .scrollContentBackground(.hidden)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 84)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
                )

            HStack {
                Text("支持 # / ## 标题、两空格缩进列表与 #标签")
                    .font(.system(size: 11))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button(action: {
                    withAnimation(StudyDesignTokens.panelSpring) {
                        isImportDrawerVisible = false
                    }
                }) {
                    Text("取消")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .studyPointingHand()

                Button(action: {
                    let trimmed = importDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    withAnimation(StudyDesignTokens.cardFlySpring) {
                        onImportMarkdownOutline(trimmed, selectedNodeId)
                        importDraft = ""
                        isImportDrawerVisible = false
                    }
                }) {
                    Text("生成卡片树")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5, showHoverBackground: false))
                .disabled(importDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .studyPointingHand()
            }
        }
        .padding(12)
        .background(StudyDesignTokens.sidebarBackground)
    }

    // MARK: - Multi-Selection Merge Bar

    private var multiSelectActionBar: some View {
        HStack(spacing: 10) {
            Text("已选择 \(multiSelectedIds.count) 张卡片")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Spacer()

            Button(action: {
                let ordered = flatRows.map(\.id).filter { multiSelectedIds.contains($0) }
                if ordered.count >= 2 {
                    onMergeNodes(ordered)
                    multiSelectedIds.removeAll()
                }
            }) {
                Label("合并卡片", systemImage: "arrow.triangle.merge")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(accentColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 10, showHoverBackground: false))
            .studyPointingHand()

            Button(action: { multiSelectedIds.removeAll() }) {
                Text("取消")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
            .studyPointingHand()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6.5)
        .background(StudyDesignTokens.sidebarBackground)
    }

    // MARK: - High-Breathing-Room Excerpt Card Row

    private func outlineRowView(_ row: StudyFlatOutlineRow) -> some View {
        let item = row.node
        let isSelected = selectedNodeId == row.id
        let isMultiSelected = multiSelectedIds.contains(row.id)
        let isHovered = hoveredRowId == row.id
        let isDropTarget = dropTargetRowId == row.id
        let barColor = Color(studyHex: StudyDesignTokens.normalizedHighlightHex(item.colorHex))
        let displayTitle = item.title.isEmpty
            ? (item.quoteText.isEmpty ? "未命名摘录卡" : String(item.quoteText.prefix(46)))
            : item.title

        return HStack(alignment: .top, spacing: 0) {
            // Subtle vertical tree indentation guides
            if row.depth > 0 {
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { _ in
                        Rectangle()
                            .fill(StudyDesignTokens.treeGuideLine)
                            .frame(width: 1)
                            .padding(.leading, 10)
                            .padding(.trailing, 9)
                    }
                }
            }

            // Expand / Collapse chevron or calm semantic dot
            Group {
                if row.hasChildren {
                    Button(action: {
                        withAnimation(StudyDesignTokens.microSpring) {
                            onToggleCollapse(row.id)
                        }
                    }) {
                        Image(systemName: item.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .frame(width: 18, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                } else {
                    Circle()
                        .fill(barColor.opacity(0.55))
                        .frame(width: 4.5, height: 4.5)
                        .frame(width: 18, height: 24)
                }
            }

            // Breathable Card Body with Left 3pt Semantic Highlight Color Bar
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(barColor)
                    .frame(width: 3)
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 5) {
                    // Header Line: Title + Collapsed Badge + Resting Subtle Page Label / Hover Locator Capsule
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if editingNodeId == row.id {
                            AexusStyledInlineRenameField(
                                initialText: editingTitleDraft.isEmpty ? displayTitle : editingTitleDraft,
                                placeholder: L10n.t("卡片标题", "Card Title"),
                                fontSize: 13.5,
                                fontWeight: .semibold,
                                accentColor: barColor,
                                fillColor: StudyDesignTokens.cardBackground,
                                height: 22,
                                onCommit: { newTitle, _ in
                                    editingTitleDraft = newTitle
                                    commitInlineRename(for: row.id)
                                },
                                onCancel: { _ in
                                    if editingNodeId == row.id {
                                        editingNodeId = nil
                                    }
                                }
                            )
                        } else {
                            Text(displayTitle)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                                .lineLimit(2)
                                .onTapGesture(count: 2) {
                                    editingNodeId = row.id
                                    editingTitleDraft = item.title.isEmpty ? displayTitle : item.title
                                }
                        }

                        if item.isCollapsed && row.totalDescendantCount > 0 {
                            Text("+\(row.totalDescendantCount)")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(barColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(barColor)
                        }

                        if item.hasSnapshot {
                            Image(systemName: "photo")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                                .help("包含图表框选快照")
                        }

                        if let cloze = item.clozeSource, !cloze.isEmpty {
                            Image(systemName: "rectangle.dashed")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                                .help("已绑定 Cloze 挖空闪卡")
                        }

                        Spacer(minLength: 4)

                        if isHovered || isSelected {
                            StudyMicroActionCapsule(
                                title: "定位 P.\(item.pageIndex + 1)",
                                systemImage: "arrow.up.backward.circle.fill",
                                tintColor: barColor,
                                tooltip: "回跳至文献第 \(item.pageIndex + 1) 页并脉冲高亮定位"
                            ) {
                                onSelectNode(row.id)
                                onJumpToSource(row.id)
                            }
                        } else {
                            Text("P.\(item.pageIndex + 1)")
                                .font(.system(size: 10.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                        }
                    }

                    // Clean Quote Excerpt Preview
                    let cleanQuote = item.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanQuote.isEmpty && cleanQuote != displayTitle {
                        Text(cleanQuote)
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .lineSpacing(2)
                            .lineLimit(2)
                    }

                    // Rich Comment Preview
                    let parsedComment = cachedParsedComments[row.id] ?? StudyCommentNoteHelper.parse(item.commentText)
                    if !parsedComment.blocks.isEmpty {
                        HStack(spacing: 6) {
                            if parsedComment.totalTodos > 0 {
                                Label(
                                    "\(parsedComment.completedTodos)/\(parsedComment.totalTodos)",
                                    systemImage: parsedComment.completedTodos == parsedComment.totalTodos ? "checkmark.circle.fill" : "circle.dotted"
                                )
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(parsedComment.completedTodos == parsedComment.totalTodos ? Color.green : StudyDesignTokens.secondaryText)
                            }
                            if !parsedComment.firstCallout.isEmpty {
                                Text(parsedComment.firstCallout)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(StudyDesignTokens.primaryText.opacity(0.84))
                                    .lineLimit(1)
                            } else if !parsedComment.plainPreview.isEmpty {
                                Text(parsedComment.plainPreview)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                                    .lineLimit(1)
                            }
                        }
                    }

                    // Tags + Hover-Only Micro-Action Capsules
                    if !item.tags.isEmpty || isHovered || isSelected {
                        HStack(spacing: 5) {
                            ForEach(item.tags.prefix(3), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(StudyDesignTokens.secondarySurface, in: Capsule())
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                            }

                            Spacer(minLength: 4)

                            if isHovered || isSelected {
                                HStack(spacing: 4) {
                                    StudyMicroActionCapsule(
                                        title: "闪卡",
                                        systemImage: "sparkles.rectangle.stack",
                                        tintColor: accentColor,
                                        tooltip: "一键生成 FSRS 记忆闪卡"
                                    ) {
                                        onCreateFlashcard(row.id)
                                    }

                                    StudyMicroActionCapsule(
                                        systemImage: "decrease.indent",
                                        isEnabled: row.canOutdent,
                                        tooltip: "提升层级 (Outdent)"
                                    ) {
                                        onOutdent(row.id)
                                    }

                                    StudyMicroActionCapsule(
                                        systemImage: "increase.indent",
                                        isEnabled: row.canIndent,
                                        tooltip: "缩进为子卡片 (Indent)"
                                    ) {
                                        onIndent(row.id)
                                    }

                                    StudyMicroActionCapsule(
                                        systemImage: "plus",
                                        tooltip: "添加子卡片"
                                    ) {
                                        onAddCard(row.id)
                                    }

                                    StudyMicroActionCapsule(
                                        title: "详情",
                                        systemImage: "slider.horizontal.3",
                                        tooltip: "打开卡片批注与属性抽屉"
                                    ) {
                                        onSelectNode(row.id)
                                        onOpenInspector(row.id)
                                    }
                                }
                                .transition(.opacity)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isDropTarget
                            ? accentColor.opacity(0.20)
                            : (isSelected || isMultiSelected
                                ? StudyDesignTokens.selectedFill(accent: accentColor)
                                : StudyDesignTokens.cardBackground)
                    )
                    .shadow(
                        color: Color.black.opacity(isHovered || isSelected ? 0.06 : 0.02),
                        radius: isHovered || isSelected ? 6 : 2,
                        x: 0,
                        y: isHovered || isSelected ? 2 : 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .stroke(
                        isDropTarget
                            ? accentColor
                            : (isSelected || isMultiSelected
                                ? StudyDesignTokens.selectedBorder(accent: accentColor)
                                : (isHovered ? barColor.opacity(0.45) : StudyDesignTokens.subtleBorder)),
                        lineWidth: isDropTarget ? 1.6 : (isSelected ? 1.15 : 0.7)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
            .onHover { hovered in
                withAnimation(StudyDesignTokens.hoverAnimation) {
                    hoveredRowId = hovered ? row.id : (hoveredRowId == row.id ? nil : hoveredRowId)
                }
            }
            .studyPointingHand()
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    if multiSelectedIds.contains(row.id) {
                        multiSelectedIds.remove(row.id)
                    } else {
                        if let current = selectedNodeId {
                            multiSelectedIds.insert(current)
                        }
                        multiSelectedIds.insert(row.id)
                    }
                } else {
                    multiSelectedIds.removeAll()
                    selectedNodeId = row.id
                    onSelectNode(row.id)
                }
            }
            .draggable(row.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                dropTargetRowId = nil
                guard let raw = items.first, let draggedId = UUID(uuidString: raw), draggedId != row.id else {
                    return false
                }
                onReparent(draggedId, row.id)
                return true
            } isTargeted: { targeted in
                withAnimation(StudyDesignTokens.microSpring) {
                    dropTargetRowId = targeted ? row.id : (dropTargetRowId == row.id ? nil : dropTargetRowId)
                }
            }
            .contextMenu {
                Button {
                    onSelectNode(row.id)
                    onOpenInspector(row.id)
                } label: {
                    Label("编辑卡片与批注…", systemImage: "slider.horizontal.3")
                }

                Button {
                    onJumpToSource(row.id)
                } label: {
                    Label("回跳原文页码 (P.\(item.pageIndex + 1))", systemImage: "arrow.up.backward.square")
                }

                Button {
                    editingNodeId = row.id
                    editingTitleDraft = item.title
                } label: {
                    Label("重命名卡片标题", systemImage: "pencil")
                }

                Button {
                    onAddCard(row.id)
                } label: {
                    Label("新建子卡片", systemImage: "plus")
                }

                Divider()

                Menu("切换高亮颜色") {
                    ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                        Button(swatch.label) {
                            onChangeColor(row.id, swatch.hex)
                        }
                    }
                }

                Button {
                    onCreateFlashcard(row.id)
                } label: {
                    Label("生成 FSRS 挖空闪卡", systemImage: "rectangle.stack.badge.plus")
                }

                if let onSendToNote {
                    Button {
                        onSendToNote(row.id)
                    } label: {
                        Label("发送到 Apple Notes 笔记", systemImage: "note.text.badge.plus")
                    }
                }

                if let onSendToMindMap {
                    Button {
                        onSendToMindMap(row.id)
                    } label: {
                        Label("推送分支到 XMind 导图", systemImage: "arrow.triangle.branch")
                    }
                }

                Divider()

                Button("升级层级 (Outdent)") { onOutdent(row.id) }
                    .disabled(!row.canOutdent)
                Button("降级为子节点 (Indent)") { onIndent(row.id) }
                    .disabled(!row.canIndent)
                Button("同级上移") { onMoveSibling(row.id, -1) }
                    .disabled(!row.canMoveUp)
                Button("同级下移") { onMoveSibling(row.id, 1) }
                    .disabled(!row.canMoveDown)

                Divider()

                Button(role: .destructive) {
                    onDeleteNode(row.id)
                } label: {
                    Label("删除摘录卡片", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Hidden-Until-Targeted Root Drop Zone

    private var rootDropSensorZone: some View {
        ZStack {
            if isRootDropTargeted {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.to.line.compact")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("松手提升为顶层根卡片")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(accentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                        .fill(accentColor.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.4, dash: [5, 4]))
                        .foregroundStyle(accentColor)
                )
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                Color.clear
                    .frame(height: 28)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            isRootDropTargeted = false
            guard let raw = items.first, let draggedId = UUID(uuidString: raw) else { return false }
            onReparent(draggedId, nil)
            return true
        } isTargeted: { targeted in
            withAnimation(StudyDesignTokens.microSpring) {
                isRootDropTargeted = targeted
            }
        }
    }

    // MARK: - Inviting Empty State

    private var emptyOutlinePlaceholder: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.12))
                    .frame(width: 54, height: 54)
                Image(systemName: nodes.isEmpty ? "text.quote" : "magnifyingglass")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            Text(nodes.isEmpty ? "尚无精读摘录卡片" : "没有匹配当前筛选条件的卡片")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Text(
                nodes.isEmpty
                    ? "在左屏文献中划词高亮、按住 ⌥ 框选图表，或直接新建卡片，即可在此沉淀结构化精读大纲。"
                    : "尝试清空搜索关键词或重置高亮色彩筛选。"
            )
            .font(.system(size: 12))
            .foregroundStyle(StudyDesignTokens.secondaryText)
            .multilineTextAlignment(.center)
            .lineSpacing(2.5)
            .frame(maxWidth: 310)

            if nodes.isEmpty {
                HStack(spacing: 8) {
                    Button(action: { onAddCard(nil) }) {
                        Label("新建首张卡片", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6.5)
                            .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: false))
                    .studyPointingHand()

                    Button(action: {
                        withAnimation(StudyDesignTokens.panelSpring) {
                            isImportDrawerVisible = true
                        }
                    }) {
                        Label("导入大纲", systemImage: "text.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: false))
                    .studyPointingHand()
                }
            } else if localColorFilter != nil || !searchQuery.isEmpty {
                Button(action: {
                    localColorFilter = nil
                    searchQuery = ""
                }) {
                    Text("重置筛选条件")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StudyDesignTokens.secondarySurface, in: Capsule())
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 10, showHoverBackground: false))
                .studyPointingHand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    private func commitInlineRename(for id: UUID) {
        let trimmed = editingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingNodeId = nil
        guard !trimmed.isEmpty else { return }
        onRenameNode(id, trimmed)
    }
}
