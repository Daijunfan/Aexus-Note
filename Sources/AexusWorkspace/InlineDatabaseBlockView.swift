import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Embedded Notion-like database block rendered inside any Note document.
public struct InlineDatabaseBlockView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID; public let preferredViewType: DatabaseViewType?
    public let availableNotes: [(id: UUID, title: String)]; public let accentColor: Color
    public let onOpenFullStudio: (UUID, DatabaseViewType) -> Void
    public let onDeleteBlock: (() -> Void)?; public let onUpdateBlock: ((UUID, DatabaseViewType) -> Void)?
    public let contextNoteId: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeDatabaseId: UUID; @State private var currentViewType: DatabaseViewType
    @State private var scopeToContextNote: Bool; @State private var didResolveInitialViewType = false
    @State private var localInspectedItem: WorkspaceItem?; @State private var blockInstanceId = UUID()
    @State private var isEditingTitle = false; @State private var titleDraft = ""
    @State private var isTitleHovered = false; @State private var isSelectorHovered = false
    @State private var showQuickNewPopover = false; @State private var quickNewTitle = ""
    @State private var isNewButtonHovered = false; @State private var isMoreHovered = false
    @State private var isDeleteHovered = false; @State private var showDeleteConfirmation = false
    @State private var hoveredScopeThisNote = false; @State private var hoveredScopeAll = false
    @State private var persistedHeight: CGFloat
    @State private var persistedWidth: CGFloat?
    @State private var measuredContainerWidth: CGFloat = 860
    @State private var dragDeltaHeight: CGFloat = 0
    @State private var dragDeltaWidth: CGFloat = 0
    @State private var activeResizeAxis: InlineResizeAxis? = nil
    @State private var hoveredResizeAxis: InlineResizeAxis? = nil
    @State private var activeCursorKind: InlineResizeAxis? = nil

    private static let defaultInlineHeight: CGFloat = 440
    private static let minInlineHeight: CGFloat = 240
    private static let maxInlineHeight: CGFloat = 920
    private static let minInlineWidth: CGFloat = 460

    public init(
        store: WorkspaceStore, databaseId: UUID, preferredViewType: DatabaseViewType?,
        availableNotes: [(id: UUID, title: String)], accentColor: Color,
        onOpenFullStudio: @escaping (UUID, DatabaseViewType) -> Void,
        onDeleteBlock: (() -> Void)? = nil, onUpdateBlock: ((UUID, DatabaseViewType) -> Void)? = nil,
        contextNoteId: UUID? = nil
    ) {
        self.store = store; self.databaseId = databaseId; self.preferredViewType = preferredViewType
        self.availableNotes = availableNotes; self.accentColor = accentColor
        self.onOpenFullStudio = onOpenFullStudio; self.onDeleteBlock = onDeleteBlock
        self.onUpdateBlock = onUpdateBlock; self.contextNoteId = contextNoteId
        _activeDatabaseId = State(initialValue: databaseId)
        _currentViewType = State(initialValue: preferredViewType ?? .board)
        _scopeToContextNote = State(initialValue: contextNoteId != nil && (preferredViewType ?? .board) == .list)
        let saved = UserDefaults.standard.object(forKey: Self.heightDefaultsKey(for: databaseId)) as? Double
        _persistedHeight = State(initialValue: saved.map { Self.clampedHeight(CGFloat($0)) } ?? Self.defaultInlineHeight)
        let savedW = UserDefaults.standard.object(forKey: Self.widthDefaultsKey(for: databaseId)) as? Double
        _persistedWidth = State(initialValue: savedW.map { CGFloat($0) })
    }

    private static func heightDefaultsKey(for databaseId: UUID) -> String { "aexus.inlineDbHeight.\(databaseId.uuidString)" }
    private static func widthDefaultsKey(for databaseId: UUID) -> String { "aexus.inlineDbWidth.\(databaseId.uuidString)" }
    private static func clampedHeight(_ value: CGFloat) -> CGFloat { min(maxInlineHeight, max(minInlineHeight, value)) }

    private var upperWidthBound: CGFloat { max(Self.minInlineWidth, measuredContainerWidth) }
    private func clampedWidth(_ value: CGFloat) -> CGFloat { min(upperWidthBound, max(Self.minInlineWidth, value)) }
    private var baseWidth: CGFloat { persistedWidth.map { clampedWidth($0) } ?? upperWidthBound }
    private var effectiveWidth: CGFloat { clampedWidth(baseWidth + dragDeltaWidth) }
    private var effectiveHeight: CGFloat { Self.clampedHeight(persistedHeight + dragDeltaHeight) }
    private var resolvedBlockAccent: Color { WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) }
    private var activeDatabase: WorkspaceDatabase? { store.databases.first(where: { $0.id == activeDatabaseId }) }
    private var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous) }

    public var body: some View {
        ZStack(alignment: .center) {
            VStack(spacing: 0) {
                blockHeader
                Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5)
                blockContent
                if activeDatabase != nil {
                    Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5)
                    resizeHandleBar
                }
            }
            .background(cardShape.fill(NotionSurfaceStyle.cardBackground(colorScheme)))
            .clipShape(cardShape)
            .overlay(
                cardShape.stroke(
                    activeResizeAxis != nil ? resolvedBlockAccent.opacity(0.65) : NotionSurfaceStyle.border(colorScheme),
                    lineWidth: activeResizeAxis != nil ? 1.25 : 1
                )
            )
            .overlay(alignment: .leading) { if activeDatabase != nil { horizontalEdgeHandle(isTrailing: false) } }
            .overlay(alignment: .trailing) { if activeDatabase != nil { horizontalEdgeHandle(isTrailing: true) } }
            .overlay(alignment: .bottomTrailing) { if activeDatabase != nil { bottomRightCornerHandle } }
            .frame(width: effectiveWidth)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { if geo.size.width > 100 { measuredContainerWidth = geo.size.width } }
                .onChange(of: geo.size.width) { _, w in if w > 100 { measuredContainerWidth = w } }
        })
        .onAppear {
            if preferredViewType == nil, let db = activeDatabase {
                currentViewType = db.defaultViewType
                if !didResolveInitialViewType && contextNoteId != nil && db.defaultViewType == .list { scopeToContextNote = true }
            }
            didResolveInitialViewType = true
        }
        .onChange(of: databaseId) { _, newId in
            if activeDatabaseId != newId { activeDatabaseId = newId }
        }
        .onChange(of: activeDatabaseId) { _, newId in
            isEditingTitle = false
            dragDeltaHeight = 0
            dragDeltaWidth = 0
            let saved = UserDefaults.standard.object(forKey: Self.heightDefaultsKey(for: newId)) as? Double
            persistedHeight = saved.map { Self.clampedHeight(CGFloat($0)) } ?? Self.defaultInlineHeight
            let savedW = UserDefaults.standard.object(forKey: Self.widthDefaultsKey(for: newId)) as? Double
            persistedWidth = savedW.map { CGFloat($0) }
        }
        .onChange(of: preferredViewType) { _, newView in
            if let newView { if currentViewType != newView { currentViewType = newView } }
            else if let db = activeDatabase, currentViewType != db.defaultViewType { currentViewType = db.defaultViewType }
        }
        .onChange(of: store.inspectedItem?.id) { _, _ in
            guard let item = store.inspectedItem else {
                localInspectedItem = nil; WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId); return
            }
            if item.databaseId == activeDatabaseId,
               WorkspaceInlineSheetCoordinator.shared.claimIfAvailable(ownerId: blockInstanceId, itemId: item.id) {
                localInspectedItem = item
            }
        }
        .onDisappear {
            releaseResizeCursor()
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
        }
        .alert(
            L10n.t("删除内嵌数据库？", "Delete Inline Database?"),
            isPresented: $showDeleteConfirmation
        ) {
            Button(L10n.t("删除", "Delete"), role: .destructive) {
                onDeleteBlock?()
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            let dbTitle = activeDatabase?.title ?? L10n.t("此数据库", "this database")
            Text(L10n.t("确定从当前笔记中移除内嵌数据库「\(dbTitle)」吗？", "Remove inline database \"\(dbTitle)\" from this note?"))
        }
        .sheet(item: $localInspectedItem, onDismiss: {
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
            if store.inspectedItem?.databaseId == activeDatabaseId { store.inspectedItem = nil }
        }) { item in
            ItemDetailSheet(store: store, itemId: item.id, availableNotes: availableNotes, accentColor: resolvedBlockAccent)
        }
    }

    private var blockHeader: some View {
        HStack(spacing: 8) {
            if let db = activeDatabase {
                let dbTint = NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme)
                Image(systemName: db.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(dbTint)

                if isEditingTitle {
                    AexusStyledInlineRenameField(
                        initialText: titleDraft.isEmpty ? db.title : titleDraft,
                        placeholder: L10n.t("数据库名称", "Database Title"),
                        fontSize: WorkspaceDesignTokens.compactRowTitle,
                        fontWeight: .semibold,
                        accentColor: resolvedBlockAccent,
                        fillColor: WorkspaceDesignTokens.cardBackground(colorScheme),
                        height: 24,
                        onCommit: { newTitle, _ in
                            commitTitleRename(newTitle, for: db)
                        },
                        onCancel: { _ in
                            isEditingTitle = false
                        }
                    )
                    .frame(minWidth: 120, maxWidth: 260)
                } else {
                    Button {
                        titleDraft = db.title
                        isEditingTitle = true
                    } label: {
                        Text(db.title)
                            .font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isTitleHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isTitleHovered = $0 }
                    .workspacePointingHand()
                    .help(L10n.t("点击重命名数据库", "Click to rename database"))
                }

                let allDbItems = store.items(forDatabase: db.id, applyCurrentFilters: false)
                let itemCount = (scopeToContextNote && contextNoteId != nil)
                    ? allDbItems.filter { $0.linkedNoteId == contextNoteId }.count : allDbItems.count
                Text("\(itemCount)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(dbTint)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(dbTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
            } else {
                WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 210, maxMenuWidth: 280) { isOpen in
                    HStack(spacing: 6) {
                        Image(systemName: "tray").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(L10n.t("选择数据库", "Select Database"))
                            .font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isOpen ? resolvedBlockAccent : .secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill((isSelectorHovered || isOpen) ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
                    .animation(.easeOut(duration: 0.14), value: isSelectorHovered)
                    .contentShape(Rectangle())
                    .onHover { isSelectorHovered = $0 }
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("选择数据库", "Select Database"))
                    ForEach(store.databases) { db in
                        WorkspaceDropdownRow(
                            title: db.title, systemImage: db.icon,
                            iconColor: NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme),
                            trailingBadge: "\(store.items(forDatabase: db.id, applyCurrentFilters: false).count)",
                            isSelected: activeDatabaseId == db.id, accentColor: resolvedBlockAccent
                        ) {
                            if activeDatabaseId != db.id {
                                activeDatabaseId = db.id
                                onUpdateBlock?(db.id, currentViewType)
                            }
                            dismiss()
                        }
                    }
                }
                .fixedSize()
            }

            if contextNoteId != nil && activeDatabase != nil {
                noteScopeSegmentedPill
            }

            Spacer(minLength: 8)

            if let db = activeDatabase {
                Button {
                    quickNewTitle = ""
                    showQuickNewPopover = true
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                        Text(L10n.t("新建", "New")).font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        resolvedBlockAccent.opacity(isNewButtonHovered ? 0.88 : 1.0),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .onHover { isNewButtonHovered = $0 }
                .workspacePointingHand()
                .help(L10n.t("在「\(db.title)」中新建记录", "Create a new record in \"\(db.title)\""))
                .popover(isPresented: $showQuickNewPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("在「\(db.title)」中新建记录", "New Record in \(db.title)"))
                            .font(.system(size: 12.5, weight: .semibold))
                        TextField(L10n.t("记录标题…", "Record title…"), text: $quickNewTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .onSubmit { createQuickRecord(in: db) }
                        HStack {
                            Spacer()
                            Button { createQuickRecord(in: db) } label: {
                                Text(L10n.t("创建", "Create"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(resolvedBlockAccent, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                            .aexusPointingHand()
                        }
                    }
                    .padding(12)
                }
            }

            moreActionsDropdown

            if let onDeleteBlock {
                Button {
                    let count = store.items(forDatabase: activeDatabaseId, applyCurrentFilters: false).count
                    if count > 0 { showDeleteConfirmation = true } else { onDeleteBlock() }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDeleteHovered ? Color.red : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isDeleteHovered ? Color.red.opacity(colorScheme == .dark ? 0.16 : 0.10) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6))
                .workspacePointingHand()
                .onHover { isDeleteHovered = $0 }
                .help(L10n.t("删除此数据库块", "Delete this database block"))
                .accessibilityLabel(L10n.t("删除数据库", "Delete Database"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    private var moreActionsDropdown: some View {
        WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 210, maxMenuWidth: 270) { isOpen in
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOpen || isMoreHovered ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((isOpen || isMoreHovered) ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)
                )
                .contentShape(Rectangle())
                .onHover { isMoreHovered = $0 }
        } content: { dismiss in
            if let db = activeDatabase {
                WorkspaceDropdownRow(
                    title: L10n.t("重命名数据库", "Rename Database"),
                    systemImage: "pencil",
                    accentColor: resolvedBlockAccent
                ) {
                    dismiss()
                    titleDraft = db.title
                    isEditingTitle = true
                }
                WorkspaceDropdownRow(
                    title: L10n.t("重置尺寸", "Reset Size"),
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    accentColor: resolvedBlockAccent
                ) {
                    dismiss()
                    resetHeight()
                }
                WorkspaceDropdownRow(
                    title: L10n.t("全屏查看", "Open Full Screen"),
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    accentColor: resolvedBlockAccent
                ) {
                    dismiss()
                    onOpenFullStudio(activeDatabaseId, currentViewType)
                }
            }
            if !store.databases.isEmpty {
                if activeDatabase != nil {
                    WorkspaceDropdownDivider()
                }
                WorkspaceDropdownSectionHeader(L10n.t("切换数据库", "Switch Database"))
                ForEach(store.databases) { db in
                    WorkspaceDropdownRow(
                        title: db.title, systemImage: db.icon,
                        iconColor: NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme),
                        trailingBadge: "\(store.items(forDatabase: db.id, applyCurrentFilters: false).count)",
                        isSelected: activeDatabaseId == db.id, accentColor: resolvedBlockAccent
                    ) {
                        if activeDatabaseId != db.id {
                            activeDatabaseId = db.id
                            onUpdateBlock?(db.id, currentViewType)
                        }
                        dismiss()
                    }
                }
            }
            if let onDeleteBlock {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: L10n.t("移除嵌入数据库", "Remove Database Block"),
                    systemImage: "trash",
                    isDestructive: true,
                    accentColor: resolvedBlockAccent
                ) {
                    dismiss()
                    onDeleteBlock()
                }
            }
        }
        .fixedSize()
        .help(L10n.t("更多操作", "More actions"))
    }

    private func pillBackground(isSelected: Bool, isHovered: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(
            isSelected ? resolvedBlockAccent.opacity(colorScheme == .dark ? 0.20 : 0.13)
                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)
        )
    }

    private var noteScopeSegmentedPill: some View {
        HStack(spacing: 2) {
            scopePillButton(L10n.t("当前笔记", "This Note"), target: true, hovered: $hoveredScopeThisNote, help: L10n.t("仅显示关联到此笔记的项目", "Show only items linked to this note"))
            scopePillButton(L10n.t("全部视图", "All Views"), target: false, hovered: $hoveredScopeAll, help: L10n.t("显示完整 6 视图数据库", "Show full 6-view database"))
        }
        .padding(2).background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
    }

    private func scopePillButton(_ title: String, target: Bool, hovered: Binding<Bool>, help: String) -> some View {
        let isSelected = scopeToContextNote == target
        return Button {
            #if canImport(AppKit)
            NSApp.keyWindow?.makeFirstResponder(nil)
            #endif
            withAnimation(WorkspaceDesignTokens.microSpring) { scopeToContextNote = target }
        } label: {
            Text(title).font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .padding(.horizontal, 7.5).padding(.vertical, 3.5)
                .foregroundStyle(isSelected ? resolvedBlockAccent : (hovered.wrappedValue ? .primary : .secondary))
                .background(pillBackground(isSelected: isSelected, isHovered: hovered.wrappedValue))
                .animation(.easeOut(duration: 0.14), value: hovered.wrappedValue).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered.wrappedValue = $0 }.workspacePointingHand().help(help)
    }

    @ViewBuilder
    private var blockContent: some View {
        if let db = activeDatabase {
            Group {
                if scopeToContextNote && contextNoteId != nil {
                    DatabaseListView(
                        store: store, database: db, compact: true,
                        accentColor: resolvedBlockAccent, contextNoteId: contextNoteId,
                        scopeToContextNote: true, availableNotes: availableNotes
                    )
                } else {
                    EnhancedDatabaseStudioView(
                        store: store, databaseId: db.id, compact: true,
                        availableNotes: availableNotes, accentColor: resolvedBlockAccent
                    )
                }
            }
            .frame(height: effectiveHeight)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                Text(L10n.t("该嵌入数据库已不可用，请在上方选择其他数据库。", "This embedded database is no longer available. Choose another database above."))
                    .font(.system(size: WorkspaceDesignTokens.pillBadge)).foregroundStyle(.secondary)
                Spacer()
            }.padding(16)
        }
    }

    private var resizeHandleBar: some View {
        let isActive = hoveredResizeAxis == .vertical || activeResizeAxis == .vertical
        return HStack {
            Spacer()
            Capsule()
                .fill(isActive ? resolvedBlockAccent.opacity(0.85) : Color.secondary.opacity(0.32))
                .frame(width: isActive ? 54 : 38, height: 4)
                .animation(AexusMotion.microHover, value: isActive)
            Spacer()
        }
        .frame(height: 14)
        .background(isActive ? WorkspaceDesignTokens.hoverFill(colorScheme) : NotionSurfaceStyle.panelBackground(colorScheme))
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredResizeAxis = hovering ? .vertical : (hoveredResizeAxis == .vertical ? nil : hoveredResizeAxis)
            syncResizeCursor()
        }
        .onTapGesture(count: 2) { resetHeight() }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    activeResizeAxis = .vertical
                    dragDeltaHeight = value.translation.height
                    syncResizeCursor()
                }
                .onEnded { value in
                    let finalHeight = Self.clampedHeight(persistedHeight + value.translation.height)
                    persistedHeight = finalHeight
                    dragDeltaHeight = 0
                    activeResizeAxis = nil
                    UserDefaults.standard.set(Double(finalHeight), forKey: Self.heightDefaultsKey(for: activeDatabaseId))
                    syncResizeCursor()
                }
        )
        .help(L10n.t("上下拖动调整高度，双击重置默认尺寸", "Drag vertically to resize height; double-click to reset"))
    }

    private func horizontalEdgeHandle(isTrailing: Bool) -> some View {
        let axis: InlineResizeAxis = .horizontal
        let isActive = activeResizeAxis == axis || hoveredResizeAxis == axis
        return ZStack {
            Color.clear
            Capsule()
                .fill(isActive ? resolvedBlockAccent.opacity(0.85) : Color.clear)
                .frame(width: 3.5, height: isActive ? 44 : 26)
                .animation(AexusMotion.microHover, value: isActive)
        }
        .frame(width: 10)
        .padding(.vertical, 22)
        .contentShape(Rectangle())
        .offset(x: isTrailing ? 4 : -4)
        .onHover { hovering in
            hoveredResizeAxis = hovering ? axis : (hoveredResizeAxis == axis ? nil : hoveredResizeAxis)
            syncResizeCursor()
        }
        .onTapGesture(count: 2) { resetHeight() }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    activeResizeAxis = axis
                    let signedDelta = isTrailing ? value.translation.width : -value.translation.width
                    dragDeltaWidth = signedDelta * 2
                    syncResizeCursor()
                }
                .onEnded { value in
                    let signedDelta = isTrailing ? value.translation.width : -value.translation.width
                    let finalWidth = clampedWidth(baseWidth + signedDelta * 2)
                    if finalWidth >= upperWidthBound - 6 {
                        persistedWidth = nil
                        UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: activeDatabaseId))
                    } else {
                        persistedWidth = finalWidth
                        UserDefaults.standard.set(Double(finalWidth), forKey: Self.widthDefaultsKey(for: activeDatabaseId))
                    }
                    dragDeltaWidth = 0
                    activeResizeAxis = nil
                    syncResizeCursor()
                }
        )
        .help(L10n.t("左右拖动调整宽度，双击重置为铺满宽度", "Drag horizontally to resize width; double-click to reset"))
    }

    private var bottomRightCornerHandle: some View {
        let isActive = activeResizeAxis == .diagonal || hoveredResizeAxis == .diagonal
        return InlineDatabaseCornerGrip(isActive: isActive, accentColor: resolvedBlockAccent)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
            .onHover { hovering in
                hoveredResizeAxis = hovering ? .diagonal : (hoveredResizeAxis == .diagonal ? nil : hoveredResizeAxis)
                syncResizeCursor()
            }
            .onTapGesture(count: 2) { resetHeight() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        activeResizeAxis = .diagonal
                        dragDeltaWidth = value.translation.width * 2
                        dragDeltaHeight = value.translation.height
                        syncResizeCursor()
                    }
                    .onEnded { value in
                        let finalHeight = Self.clampedHeight(persistedHeight + value.translation.height)
                        let finalWidth = clampedWidth(baseWidth + value.translation.width * 2)
                        persistedHeight = finalHeight
                        UserDefaults.standard.set(Double(finalHeight), forKey: Self.heightDefaultsKey(for: activeDatabaseId))
                        if finalWidth >= upperWidthBound - 6 {
                            persistedWidth = nil
                            UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: activeDatabaseId))
                        } else {
                            persistedWidth = finalWidth
                            UserDefaults.standard.set(Double(finalWidth), forKey: Self.widthDefaultsKey(for: activeDatabaseId))
                        }
                        dragDeltaWidth = 0
                        dragDeltaHeight = 0
                        activeResizeAxis = nil
                        syncResizeCursor()
                    }
            )
            .help(L10n.t("拖拽右下角同时调整宽度与高度，双击重置默认尺寸", "Drag corner to resize width & height together; double-click to reset"))
    }

    private func commitTitleRename(_ rawTitle: String, for database: WorkspaceDatabase) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != database.title {
            var updated = database
            updated.title = trimmed
            store.updateDatabase(updated)
        }
        isEditingTitle = false
    }

    private func createQuickRecord(in database: WorkspaceDatabase) {
        let trimmed = quickNewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = store.createItem(
            inDatabase: database.id,
            title: trimmed.isEmpty ? L10n.t("无标题", "Untitled") : trimmed,
            linkedNoteId: scopeToContextNote ? contextNoteId : nil
        )
        quickNewTitle = ""
        showQuickNewPopover = false
    }

    private func resetHeight() {
        withAnimation(AexusMotion.snappySpring) {
            persistedHeight = Self.defaultInlineHeight
            persistedWidth = nil
            dragDeltaHeight = 0
            dragDeltaWidth = 0
        }
        UserDefaults.standard.removeObject(forKey: Self.heightDefaultsKey(for: activeDatabaseId))
        UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: activeDatabaseId))
    }

    private func syncResizeCursor() {
        let target = activeResizeAxis ?? hoveredResizeAxis
        guard target != activeCursorKind else { return }
        #if canImport(AppKit)
        if activeCursorKind != nil { NSCursor.pop() }
        if let target {
            target.nsCursor.push()
        }
        activeCursorKind = target
        #endif
    }

    private func releaseResizeCursor() {
        #if canImport(AppKit)
        if activeCursorKind != nil {
            NSCursor.pop()
            activeCursorKind = nil
        }
        #endif
    }
}
