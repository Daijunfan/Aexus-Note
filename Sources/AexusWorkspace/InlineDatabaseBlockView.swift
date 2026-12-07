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
    @State private var isSelectorHovered = false; @State private var isOpenStudioHovered = false
    @State private var isDeleteBlockHovered = false; @State private var hoveredViewTab: DatabaseViewType?
    @State private var hoveredScopeThisNote = false; @State private var hoveredScopeAll = false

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
    }

    private var resolvedBlockAccent: Color { WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) }
    private var activeDatabase: WorkspaceDatabase? { store.databases.first(where: { $0.id == activeDatabaseId }) }
    private var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous) }

    public var body: some View {
        VStack(spacing: 0) { blockHeader; Divider(); blockContent }
            .background(cardShape.fill(NotionSurfaceStyle.cardBackground(colorScheme)))
            .overlay(cardShape.stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1))
            .clipShape(cardShape)
            .onAppear {
                if preferredViewType == nil, let db = activeDatabase {
                    currentViewType = db.defaultViewType
                    if !didResolveInitialViewType && contextNoteId != nil && db.defaultViewType == .list { scopeToContextNote = true }
                }
                didResolveInitialViewType = true
            }
            .onChange(of: databaseId) { _, newId in if activeDatabaseId != newId { activeDatabaseId = newId } }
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
            .onDisappear { WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId) }
            .sheet(item: $localInspectedItem, onDismiss: {
                WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
                if store.inspectedItem?.databaseId == activeDatabaseId { store.inspectedItem = nil }
            }) { item in
                ItemDetailSheet(store: store, itemId: item.id, availableNotes: availableNotes, accentColor: resolvedBlockAccent)
            }
    }

    private var blockHeader: some View {
        HStack(spacing: 8) {
            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 210, maxMenuWidth: 280) { isOpen in
                HStack(spacing: 6) {
                    if let db = activeDatabase {
                        Image(systemName: db.icon).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme))
                        Text(db.title).font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    } else {
                        Image(systemName: "tray").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(L10n.t("选择数据库", "Select Database")).font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isOpen ? resolvedBlockAccent : .secondary).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill((isSelectorHovered || isOpen) ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
                .animation(.easeOut(duration: 0.14), value: isSelectorHovered).contentShape(Rectangle()).onHover { isSelectorHovered = $0 }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader(L10n.t("切换数据库", "Switch Database"))
                ForEach(store.databases) { db in
                    WorkspaceDropdownRow(
                        title: db.title, systemImage: db.icon,
                        iconColor: NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme),
                        trailingBadge: "\(store.items(forDatabase: db.id, applyCurrentFilters: false).count)",
                        isSelected: activeDatabaseId == db.id, accentColor: resolvedBlockAccent
                    ) { if activeDatabaseId != db.id { activeDatabaseId = db.id; onUpdateBlock?(db.id, currentViewType) }; dismiss() }
                }
            }.fixedSize()

            if let db = activeDatabase {
                let allDbItems = store.items(forDatabase: db.id, applyCurrentFilters: false)
                let itemCount = (currentViewType == .list && scopeToContextNote && contextNoteId != nil)
                    ? allDbItems.filter { $0.linkedNoteId == contextNoteId }.count : allDbItems.count
                Text("\(itemCount)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
            }

            if contextNoteId != nil && currentViewType == .list { noteScopeSegmentedPill }
            Spacer(minLength: 8)
            viewSwitcherPills

            Button { onOpenFullStudio(activeDatabaseId, currentViewType) } label: {
                HStack(spacing: 4) {
                    Text(L10n.t("打开工作台", "Open Studio")).font(.system(size: 11.5, weight: .medium))
                    Image(systemName: "arrow.up.right.square").font(.system(size: WorkspaceDesignTokens.pillSymbol))
                }
                .padding(.horizontal, 8).padding(.vertical, 4).foregroundStyle(resolvedBlockAccent)
                .background(resolvedBlockAccent.opacity(isOpenStudioHovered ? 0.18 : 0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .animation(.easeOut(duration: 0.14), value: isOpenStudioHovered).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { isOpenStudioHovered = $0 }.workspacePointingHand()

            if let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash").font(.system(size: 11.5))
                        .foregroundStyle(isDeleteBlockHovered ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : .secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(isDeleteBlockHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
                        .animation(.easeOut(duration: 0.14), value: isDeleteBlockHovered).contentShape(Circle())
                }
                .buttonStyle(.plain).onHover { isDeleteBlockHovered = $0 }.workspacePointingHand()
                .help(L10n.t("移除嵌入的数据库块", "Remove embedded database block"))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    private var viewSwitcherPills: some View {
        HStack(spacing: 2) {
            ForEach(DatabaseViewType.allCases) { viewType in
                let isSelected = currentViewType == viewType; let isHovered = hoveredViewTab == viewType
                Button {
                    if currentViewType != viewType {
                        withAnimation(WorkspaceDesignTokens.microSpring) { currentViewType = viewType }
                        onUpdateBlock?(activeDatabaseId, viewType)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: viewType.iconName).font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        if isSelected { Text(viewType.localizedDisplayName).font(.system(size: 11.5, weight: .semibold)) }
                    }
                    .padding(.horizontal, isSelected ? 8 : 6).padding(.vertical, 4)
                    .foregroundStyle(isSelected ? resolvedBlockAccent : (isHovered ? .primary : .secondary))
                    .background(pillBackground(isSelected: isSelected, isHovered: isHovered))
                    .animation(.easeOut(duration: 0.14), value: isHovered).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { hoveredViewTab = viewType } else if hoveredViewTab == viewType { hoveredViewTab = nil } }
                .workspacePointingHand().help(viewType.localizedDisplayName)
            }
        }
        .padding(2).background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
            scopePillButton(L10n.t("全部", "All"), target: false, hovered: $hoveredScopeAll, help: L10n.t("显示此列表中的全部项目", "Show all items in this list"))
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
                switch currentViewType {
                case .list: DatabaseListView(store: store, database: db, compact: true, accentColor: resolvedBlockAccent, contextNoteId: contextNoteId, scopeToContextNote: scopeToContextNote, availableNotes: availableNotes)
                case .board: KanbanBoardView(store: store, database: db, compact: true, accentColor: resolvedBlockAccent)
                case .table: DatabaseTableView(store: store, database: db, compact: true, accentColor: resolvedBlockAccent)
                case .calendar: DatabaseCalendarView(store: store, database: db, compact: true, accentColor: resolvedBlockAccent)
                case .gallery: DatabaseGalleryView(store: store, database: db, compact: true, accentColor: resolvedBlockAccent)
                }
            }
            .frame(minHeight: 200, maxHeight: inlineMaxHeight)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                Text(L10n.t("该嵌入数据库已不可用，请在上方选择其他数据库。", "This embedded database is no longer available. Choose another database above."))
                    .font(.system(size: WorkspaceDesignTokens.pillBadge)).foregroundStyle(.secondary)
                Spacer()
            }.padding(16)
        }
    }

    private var inlineMaxHeight: CGFloat {
        switch currentViewType { case .list: 290; case .table: 320; case .board: 350; case .calendar: 390; case .gallery: 360 }
    }
}
