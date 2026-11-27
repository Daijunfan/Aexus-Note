import Foundation
import SwiftUI
import AppKit

// MARK: - MarginNote Hierarchical Outline Notebook Tree View

public struct StudyOutlineTreeView: View {
    public let documentTitle: String
    public let nodes: [StudyTreeNodeInput]
    @Binding public var selectedNodeId: UUID?
    @Binding public var multiSelectedIds: Set<UUID>
    public let accentColor: Color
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
    @State private var isImportDrawerVisible: Bool = false
    @State private var importDraft: String = ""
    @State private var editingNodeId: UUID? = nil
    @State private var editingTitleDraft: String = ""
    @State private var hoveredRowId: UUID? = nil
    @State private var dropTargetRowId: UUID? = nil
    @State private var isRootDropTargeted: Bool = false

    public init(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        selectedNodeId: Binding<UUID?>,
        multiSelectedIds: Binding<Set<UUID>>,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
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
        StudyOutlineTreeEngine.buildFlatOutline(
            nodes: nodes,
            searchQuery: searchQuery,
            colorHexFilter: effectiveColorFilter,
            tagFilter: externalTagFilter
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            outlineToolbar
            StudyHairlineDivider(axis: .horizontal)

            if isImportDrawerVisible {
                markdownImportDrawer
                StudyHairlineDivider(axis: .horizontal)
            }

            if multiSelectedIds.count >= 2 {
                multiSelectActionBar
                StudyHairlineDivider(axis: .horizontal)
            }

            if flatRows.isEmpty {
                emptyOutlinePlaceholder
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(flatRows) { row in
                                outlineRowView(row)
                                    .id(row.id)
                            }

                            rootDropFooterZone
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .onChange(of: selectedNodeId) { _, nextId in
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
    }

    // MARK: - Toolbar

    private var outlineToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    TextField("筛选大纲节点、摘录或批注…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isImportDrawerVisible.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("大纲导入")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        isImportDrawerVisible ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .foregroundStyle(isImportDrawerVisible ? accentColor : StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("粘贴 Markdown 标题 (# / ##) 或缩进列表批量生成层级卡片")

                Button {
                    onAddCard(selectedNodeId)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("新建卡片")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help(selectedNodeId != nil ? "在当前选中节点下新建子卡片" : "新建根级笔记卡片")
            }

            HStack(spacing: 6) {
                Text("高亮筛选")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isSelected = effectiveColorFilter?.caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button {
                        if localColorFilter?.caseInsensitiveCompare(swatch.hex) == .orderedSame {
                            localColorFilter = nil
                        } else {
                            localColorFilter = swatch.hex
                        }
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 13, height: 13)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.12), lineWidth: isSelected ? 1.8 : 0.6)
                            )
                            .scaleEffect(isSelected ? 1.15 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                    .help("按\(swatch.label)筛选")
                }

                if localColorFilter != nil {
                    Button("清除") {
                        localColorFilter = nil
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                Spacer()

                Text("\(flatRows.count)/\(nodes.count) 卡片")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Markdown Batch Import Drawer

    private var markdownImportDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(
                    selectedNodeId != nil
                        ? "粘贴 Markdown 标题 (# / ## / ###) 或两空格缩进列表，批量生成子分支卡片"
                        : "粘贴 Markdown 标题 (# / ## / ###) 或两空格缩进列表，批量生成根级大纲树"
                )
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)
                Spacer()
                Button {
                    isImportDrawerVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            TextEditor(text: $importDraft)
                .font(.system(size: 12.5, design: .monospaced))
                .frame(height: 92)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.8)
                )

            HStack {
                Text("示例：# 第一章 核心概念 \\n ## 1.1 关键机制 #重点 \\n > 原文核心句")
                    .font(.system(size: 11))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button("取消") {
                    isImportDrawerVisible = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .padding(.horizontal, 8)

                Button {
                    let trimmed = importDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    onImportMarkdownOutline(trimmed, selectedNodeId)
                    importDraft = ""
                    isImportDrawerVisible = false
                } label: {
                    Text("生成大纲分支")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: StudyDesignTokens.defaultAccentHex))
                }
                .buttonStyle(.plain)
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
            Text("已多选 \(multiSelectedIds.count) 张卡片")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Spacer()

            Button {
                let ordered = flatRows.map(\.id).filter { multiSelectedIds.contains($0) }
                if ordered.count >= 2 {
                    onMergeNodes(ordered)
                    multiSelectedIds.removeAll()
                }
            } label: {
                Label("合并卡片", systemImage: "arrow.triangle.merge")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .studyPointingHand()

            Button("取消多选") {
                multiSelectedIds.removeAll()
            }
            .font(.system(size: 12))
            .foregroundStyle(StudyDesignTokens.secondaryText)
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(StudyDesignTokens.sidebarBackground)
    }

    // MARK: - Individual Outline Row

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
            // Vertical depth guide lines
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

            // Expand / Collapse chevron
            Group {
                if row.hasChildren {
                    Button {
                        withAnimation(StudyDesignTokens.microSpring) {
                            onToggleCollapse(row.id)
                        }
                    } label: {
                        Image(systemName: item.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .frame(width: 18, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                } else {
                    Circle()
                        .fill(barColor.opacity(0.65))
                        .frame(width: 5, height: 5)
                        .frame(width: 18, height: 22)
                }
            }

            // Card Content Surface
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(barColor)
                    .frame(width: 3.5)
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if editingNodeId == row.id {
                            TextField("卡片标题", text: $editingTitleDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 13.5, weight: .semibold))
                                .onSubmit {
                                    commitInlineRename(for: row.id)
                                }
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
                                .font(.system(size: 10.5, weight: .bold))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(barColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(barColor)
                        }

                        if item.hasSnapshot {
                            Image(systemName: "photo")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                                .help("包含框选图表快照")
                        }

                        if let cloze = item.clozeSource, !cloze.isEmpty {
                            Image(systemName: "rectangle.dashed")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                                .help("已关联 Cloze 挖空闪卡")
                        }

                        Spacer(minLength: 4)

                        // Source Page Jump Pill
                        Button {
                            onSelectNode(row.id)
                            onJumpToSource(row.id)
                        } label: {
                            HStack(spacing: 2.5) {
                                Image(systemName: "arrow.up.backward.circle.fill")
                                    .font(.system(size: 10))
                                Text("P.\(item.pageIndex + 1)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(barColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(StudyDesignTokens.primaryText.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                        .help("回跳至文献第 \(item.pageIndex + 1) 页并高亮定位")
                    }

                    // Quote excerpt preview
                    let cleanQuote = item.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanQuote.isEmpty && cleanQuote != displayTitle {
                        Text(cleanQuote)
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .lineLimit(2)
                            .padding(.leading, 6)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(StudyDesignTokens.subtleBorder)
                                    .frame(width: 2)
                            }
                    }

                    // Comment preview
                    let parsedComment = StudyCommentNoteHelper.parse(item.commentText)
                    if !parsedComment.blocks.isEmpty {
                        HStack(spacing: 6) {
                            if parsedComment.totalTodos > 0 {
                                Label(
                                    "\(parsedComment.completedTodos)/\(parsedComment.totalTodos)",
                                    systemImage: parsedComment.completedTodos == parsedComment.totalTodos ? "checkmark.circle.fill" : "circle.dotted"
                                )
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(parsedComment.completedTodos == parsedComment.totalTodos ? Color.green : StudyDesignTokens.secondaryText)
                            }
                            if !parsedComment.firstCallout.isEmpty {
                                Text(parsedComment.firstCallout)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(StudyDesignTokens.primaryText.opacity(0.86))
                                    .lineLimit(1)
                            } else if !parsedComment.plainPreview.isEmpty {
                                Text(parsedComment.plainPreview)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }

                    // Tags & Hover Quick Actions
                    if !item.tags.isEmpty || isHovered || isSelected {
                        HStack(spacing: 5) {
                            ForEach(item.tags.prefix(4), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                            }

                            Spacer(minLength: 4)

                            if isHovered || isSelected {
                                HStack(spacing: 3) {
                                    rowIconButton("decrease.indent", help: "升级 (Outdent)", enabled: row.canOutdent) {
                                        onOutdent(row.id)
                                    }
                                    rowIconButton("increase.indent", help: "降级为上一项子节点 (Indent)", enabled: row.canIndent) {
                                        onIndent(row.id)
                                    }
                                    rowIconButton("arrow.up", help: "同级上移", enabled: row.canMoveUp) {
                                        onMoveSibling(row.id, -1)
                                    }
                                    rowIconButton("arrow.down", help: "同级下移", enabled: row.canMoveDown) {
                                        onMoveSibling(row.id, 1)
                                    }
                                    rowIconButton("plus", help: "新建子卡片") {
                                        onAddCard(row.id)
                                    }
                                    rowIconButton("slider.horizontal.3", help: "打开卡片详情与批注抽屉") {
                                        onSelectNode(row.id)
                                        onOpenInspector(row.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isDropTarget
                            ? accentColor.opacity(0.22)
                            : (isSelected || isMultiSelected
                                ? StudyDesignTokens.selectedFill(accent: accentColor)
                                : (isHovered ? StudyDesignTokens.hoverSurface : StudyDesignTokens.cardBackground))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .stroke(
                        isDropTarget
                            ? accentColor
                            : (isSelected || isMultiSelected
                                ? StudyDesignTokens.selectedBorder(accent: accentColor)
                                : StudyDesignTokens.subtleBorder),
                        lineWidth: isDropTarget ? 1.6 : (isSelected ? 1.1 : 0.6)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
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
            .onHover { hovered in
                hoveredRowId = hovered ? row.id : (hoveredRowId == row.id ? nil : hoveredRowId)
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
                dropTargetRowId = targeted ? row.id : (dropTargetRowId == row.id ? nil : dropTargetRowId)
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

                Divider()

                Button(role: .destructive) {
                    onDeleteNode(row.id)
                } label: {
                    Label("删除摘录卡片", systemImage: "trash")
                }
            }
        }
    }

    private func rowIconButton(
        _ systemImage: String,
        help: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? StudyDesignTokens.secondaryText : StudyDesignTokens.tertiaryText.opacity(0.45))
                .frame(width: 22, height: 20)
                .background(StudyDesignTokens.secondarySurface.opacity(0.8), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .studyPointingHand(enabled)
        .help(help)
    }

    private var rootDropFooterZone: some View {
        HStack {
            Spacer()
            Text(isRootDropTargeted ? "松开以提升为顶层根卡片" : "拖拽卡片到其他卡片上可挂载为子分支，拖至此处提升为根节点（⌘+点击可多选合并）")
                .font(.system(size: 11))
                .foregroundStyle(isRootDropTargeted ? accentColor : StudyDesignTokens.tertiaryText)
            Spacer()
        }
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(isRootDropTargeted ? accentColor : Color.clear)
        )
        .dropDestination(for: String.self) { items, _ in
            isRootDropTargeted = false
            guard let raw = items.first, let draggedId = UUID(uuidString: raw) else { return false }
            onReparent(draggedId, nil)
            return true
        } isTargeted: { targeted in
            isRootDropTargeted = targeted
        }
    }

    private var emptyOutlinePlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(StudyDesignTokens.tertiaryText)
            Text(nodes.isEmpty ? "尚无精读摘录卡片" : "没有匹配当前筛选条件的卡片")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)
            Text(nodes.isEmpty ? "在左侧文献中划词高亮、框选图表，或点击上方「新建卡片 / 大纲导入」构建结构化精读树。" : "尝试清除搜索词或颜色过滤条件。")
                .font(.system(size: 12))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if nodes.isEmpty {
                Button {
                    onAddCard(nil)
                } label: {
                    Label("新建首张精读卡片", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6.5)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func commitInlineRename(for id: UUID) {
        let trimmed = editingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingNodeId = nil
        if !trimmed.isEmpty {
            onRenameNode(id, trimmed)
        }
    }
}
