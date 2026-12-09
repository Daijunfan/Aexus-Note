import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

public struct NoteTopologySidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var mapStore: TopologyMapStore

    private enum TreeItemID: Hashable { case folder(UUID), map(UUID) }
    private struct TreeRow: Identifiable { let id: TreeItemID; let title: String; let depth: Int; let hasChildren: Bool; let isFolder: Bool }

    @State private var expandedFolders: Set<UUID> = []
    @State private var focusedFolderId: UUID? = nil
    @State private var renamingItem: TreeItemID? = nil
    @State private var renameDraft = ""
    @State private var isRootBottomDropTargeted = false
    @State private var targetedFolderId: UUID? = nil
    @State private var hoveredRowId: TreeItemID? = nil
    @State private var pendingDeleteItem: TreeRow? = nil
    @State private var commandDeleteOwnerId = UUID()

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._mapStore = ObservedObject(wrappedValue: appState.topologyMapStore)
    }

    private var zoom: CGFloat { min(1.22, max(0.92, sidebarStore.uiZoomScale)) }

    private var projectedRows: [TreeRow] {
        var rows: [TreeRow] = []
        func appendLevel(parentId: UUID?, depth: Int) {
            for folder in mapStore.folders where folder.parentId == parentId {
                let hasKids = mapStore.folders.contains(where: { $0.parentId == folder.id }) || mapStore.maps.contains(where: { $0.folderId == folder.id })
                rows.append(TreeRow(id: .folder(folder.id), title: folder.name, depth: depth, hasChildren: hasKids, isFolder: true))
                if expandedFolders.contains(folder.id) { appendLevel(parentId: folder.id, depth: depth + 1) }
            }
            for map in mapStore.maps where map.folderId == parentId {
                rows.append(TreeRow(id: .map(map.id), title: map.title, depth: depth, hasChildren: false, isFolder: false))
            }
        }
        appendLevel(parentId: nil, depth: 0); return rows
    }

    public var body: some View {
        let z = zoom
        VStack(spacing: 0) {
            header
            Button { createNewMap(in: focusedFolderId) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 10.5 * min(1.25, z), weight: .semibold)).foregroundStyle(sidebarStore.accessibleAccentColor)
                    Text(L10n.t("新建图谱", "New Map")).font(.system(size: 12 * z, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: round(32 * min(1.25, max(0.88, z))))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .background(AppleNotesTheme.primaryText.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AppleNotesTheme.hairlineDivider) }
                .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: true))
            .aexusPointingHand().padding(.horizontal, 14).padding(.bottom, round(11 * min(1.2, z))).help(L10n.t("新建图谱", "Create New Map"))

            HairlineDivider(axis: .horizontal)

            let rows = projectedRows
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("从一张空白图谱开始", "Start with a blank map")).font(.system(size: 13 * z, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("新建图谱或文件夹来组织拓扑关系。", "Create a map or folder to organize topologies.")).font(.system(size: 12 * z)).foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                Spacer(minLength: 0)
            } else { treeView(rows: rows) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            mapStore.bootstrapIfNeeded(); expandAncestorsOfActiveMap()
            sidebarStore.mapSidebarCommandDeleteOwnerId = commandDeleteOwnerId
            sidebarStore.canHandleMapSidebarCommandDelete = { [self] in selectedDeletionTarget() != nil }
            sidebarStore.mapSidebarCommandDeleteHandler = { [self] in requestCommandDelete() }
        }
        .onDisappear {
            commitActiveRenameIfNeeded()
            if sidebarStore.mapSidebarCommandDeleteOwnerId == commandDeleteOwnerId {
                sidebarStore.mapSidebarCommandDeleteOwnerId = nil
                sidebarStore.canHandleMapSidebarCommandDelete = nil
                sidebarStore.mapSidebarCommandDeleteHandler = nil
            }
        }
        .onChange(of: mapStore.activeMapId) { _, _ in expandAncestorsOfActiveMap() }
        .alert(
            L10n.t("确认删除？", "Confirm Delete?"),
            isPresented: Binding(get: { pendingDeleteItem != nil }, set: { if !$0 { pendingDeleteItem = nil } }),
            presenting: pendingDeleteItem
        ) { row in
            Button(L10n.t("删除", "Delete"), role: .destructive) {
                confirmDelete(row)
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) { pendingDeleteItem = nil }
        } message: { row in
            Text(row.isFolder
                 ? L10n.t("确定删除文件夹「\(row.title)」吗？其中的图谱将移至上一级。", "Delete folder \"\(row.title)\"? Maps inside will be moved up.")
                 : L10n.t("确定永久删除图谱「\(row.title)」及其独立 Map 笔记吗？", "Permanently delete map \"\(row.title)\" and its detached Map notes?"))
        }
    }

    private var header: some View {
        let z = zoom, iconBox = round(26 * min(1.2, max(0.9, z)))
        return HStack(spacing: 6) {
            Text(L10n.t("图谱", "Maps")).font(AppleNotesTheme.panelHeaderFont(scale: z)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
            Spacer(minLength: 4)
            Button { createNewFolder(in: focusedFolderId) } label: {
                Image(systemName: "folder.badge.plus").font(.system(size: 13.5 * min(1.25, z), weight: .medium)).frame(width: iconBox, height: iconBox)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("新建文件夹", "New Folder")).accessibilityLabel(L10n.t("新建文件夹", "New Folder"))
        }
        .foregroundStyle(AppleNotesTheme.secondaryText).padding(.horizontal, 14).padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in items.first.map { handleDrop(payload: $0, targetFolderId: nil) } ?? false }
    }

    private func treeView(rows: [TreeRow]) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) { ForEach(rows) { treeRowView($0) } }
                .padding(.horizontal, 9).padding(.top, 8).frame(maxWidth: .infinity, alignment: .topLeading)
            ZStack(alignment: .top) {
                Color.clear.frame(maxWidth: .infinity, minHeight: 120)
                if isRootBottomDropTargeted {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.to.line").font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.t("拖放到此处移至顶层", "Drop here to move to top level")).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(sidebarStore.accessibleAccentColor).frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(sidebarStore.accentColor.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(sidebarStore.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                    .padding(.horizontal, 12).padding(.top, 8)
                }
            }
            .contentShape(Rectangle()).onTapGesture { commitActiveRenameIfNeeded(); focusedFolderId = nil; appState.retainSidebarFocusAfterAction() }
            .contextMenu {
                Button(L10n.t("新建图谱", "New Map"), systemImage: "point.3.connected.trianglepath.dotted") { createNewMap(in: nil) }
                Button(L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus") { createNewFolder(in: nil) }
            }
            .dropDestination(for: String.self) { items, _ in
                isRootBottomDropTargeted = false; return items.first.map { handleDrop(payload: $0, targetFolderId: nil) } ?? false
            } isTargeted: { isRootBottomDropTargeted = $0 }
        }
    }

    @ViewBuilder
    private func treeRowView(_ row: TreeRow) -> some View {
        let z = zoom
        let isFocusedFolder: Bool = { if case .folder(let fid) = row.id { return focusedFolderId == fid }; return false }()
        let isActiveMap: Bool = { if case .map(let mid) = row.id { return mapStore.activeMapId == mid }; return false }()
        let isSelected: Bool = isFocusedFolder || (focusedFolderId == nil && isActiveMap)
        let isSubtleActiveMap: Bool = focusedFolderId != nil && isActiveMap
        let isHovered = hoveredRowId == row.id, isRenaming = renamingItem == row.id
        let isDropTarget: Bool = { if case .folder(let fid) = row.id { return targetedFolderId == fid }; return false }()

        let rowContent = HStack(spacing: 5) {
            if row.isFolder, case .folder(let fid) = row.id {
                let isExpanded = expandedFolders.contains(fid)
                Button { toggleFolder(fid) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(AppleNotesTheme.tertiaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 14, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).aexusPointingHand()
                Image(systemName: isExpanded ? "folder.fill" : "folder").font(.system(size: 12.5 * z, weight: .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText).frame(width: 16)
            } else {
                Spacer().frame(width: 14)
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 12 * z, weight: (isSelected || isSubtleActiveMap) ? .semibold : .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : (isSubtleActiveMap ? sidebarStore.accessibleAccentColor.opacity(0.8) : AppleNotesTheme.secondaryText)).frame(width: 16)
            }
            if isRenaming {
                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? row.title : renameDraft,
                    placeholder: row.isFolder ? L10n.t("文件夹名称", "Folder Name") : L10n.t("图谱名称", "Map Name"),
                    fontSize: 12.5 * z,
                    fontWeight: .medium,
                    accentColor: sidebarStore.accentColor,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: max(20, round(28 * z) - 6),
                    onCommit: { newTitle, _ in renameDraft = newTitle; commitRename() },
                    onCancel: { _ in cancelRename() }
                )
                .id(row.id)
            } else {
                Text(row.title).font(.system(size: 12.5 * z, weight: isSelected ? .semibold : (isSubtleActiveMap ? .medium : .regular)))
                    .foregroundStyle((isSelected || isSubtleActiveMap) ? AppleNotesTheme.primaryText : AppleNotesTheme.primaryText.opacity(0.92)).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth) * 14 + 6).padding(.trailing, 8).frame(height: round(28 * z))
        .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(
            isDropTarget
                ? sidebarStore.accentColor.opacity(0.18)
                : (isSelected
                    ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor)
                    : (isSubtleActiveMap
                        ? sidebarStore.accentColor.opacity(0.08)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)))
        ))
        .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(isDropTarget ? sidebarStore.accentColor.opacity(0.7) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { if $0 { hoveredRowId = row.id } else if hoveredRowId == row.id { hoveredRowId = nil } }
        .aexusPointingHand()
        .onTapGesture {
            if renamingItem != nil && renamingItem != row.id { commitActiveRenameIfNeeded() }
            guard !isRenaming else { return }
            switch row.id {
            case .folder(let fid): focusedFolderId = fid; toggleFolder(fid)
            case .map(let mid): focusedFolderId = nil; mapStore.selectMap(id: mid)
            }
            appState.retainSidebarFocusAfterAction()
        }
        .dropDestination(for: String.self) { items, _ in
            targetedFolderId = nil; guard let payload = items.first else { return false }
            switch row.id {
            case .folder(let fid): expandedFolders.insert(fid); return handleDrop(payload: payload, targetFolderId: fid)
            case .map(let mid): return handleDrop(payload: payload, targetFolderId: mapStore.maps.first(where: { $0.id == mid })?.folderId)
            }
        } isTargeted: { targeted in
            if case .folder(let fid) = row.id { targetedFolderId = targeted ? fid : (targetedFolderId == fid ? nil : targetedFolderId) }
        }
        .contextMenu { rowContextMenu(for: row) }

        if isRenaming {
            rowContent
        } else {
            rowContent.draggable(dragPayload(for: row.id))
        }
    }

    @ViewBuilder
    private func rowContextMenu(for row: TreeRow) -> some View {
        switch row.id {
        case .folder(let fid):
            Button(L10n.t("在此文件夹新建图谱", "New Map Here"), systemImage: "plus") { expandedFolders.insert(fid); createNewMap(in: fid) }
            Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") { expandedFolders.insert(fid); createNewFolder(in: fid) }
            Divider()
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { beginRename(item: row.id, currentTitle: row.title) }
            if mapStore.folders.first(where: { $0.id == fid })?.parentId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") { mapStore.moveFolder(id: fid, toParent: nil) }
            }
            Divider()
            Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) { pendingDeleteItem = row }
        case .map(let mid):
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { beginRename(item: row.id, currentTitle: row.title) }
            Button(L10n.t("创建副本", "Duplicate"), systemImage: "plus.square.on.square") { _ = mapStore.duplicateMap(id: mid) }
            if mapStore.maps.first(where: { $0.id == mid })?.folderId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") { mapStore.moveMap(id: mid, toFolder: nil) }
            }
            Divider()
            Button(L10n.t("删除图谱", "Delete Map"), systemImage: "trash", role: .destructive) { pendingDeleteItem = row }
        }
    }

    private func toggleFolder(_ fid: UUID) { withAnimation(AexusMotion.snappySpring) { if expandedFolders.contains(fid) { expandedFolders.remove(fid) } else { expandedFolders.insert(fid) } } }

    private func selectedDeletionTarget() -> TreeRow? {
        guard renamingItem == nil, pendingDeleteItem == nil else { return nil }
        let rows = projectedRows
        if let fid = focusedFolderId, let row = rows.first(where: { $0.id == .folder(fid) }) { return row }
        if let mid = mapStore.activeMapId, let row = rows.first(where: { $0.id == .map(mid) }) { return row }
        return nil
    }

    private func requestCommandDelete() -> Bool {
        guard let target = selectedDeletionTarget() else { return false }
        pendingDeleteItem = target
        return true
    }

    private func confirmDelete(_ row: TreeRow) {
        let rowsBefore = projectedRows
        let orderedIds = rowsBefore.map(\.id)
        let mapIdsBefore = rowsBefore.compactMap { item -> UUID? in
            if case .map(let mid) = item.id { return mid }; return nil
        }
        pendingDeleteItem = nil
        switch row.id {
        case .folder(let fid):
            mapStore.deleteFolder(id: fid)
            let rowsAfter = projectedRows
            let removed = Set(orderedIds).subtracting(rowsAfter.map(\.id))
            if focusedFolderId == fid {
                if let nextId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: removed, anchorId: .folder(fid)) {
                    switch nextId {
                    case .folder(let nextFid): focusedFolderId = nextFid
                    case .map(let nextMid): focusedFolderId = nil; mapStore.selectMap(id: nextMid)
                    }
                } else {
                    focusedFolderId = nil
                }
            }
        case .map(let mid):
            let preferredNextMapId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: mapIdsBefore, deleting: [mid], anchorId: mid)
            let nextTreeId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: [.map(mid)], anchorId: .map(mid))
            mapStore.deleteMap(id: mid, preferredNextId: preferredNextMapId)
            if case .folder(let nextFid) = nextTreeId, mapStore.folders.contains(where: { $0.id == nextFid }) {
                focusedFolderId = nextFid
            }
        }
        appState.retainSidebarFocusAfterAction()
    }

    private func commitActiveRenameIfNeeded() {
        guard renamingItem != nil else { return }
        for w in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) + NSApp.windows {
            if let tv = w.firstResponder as? NSTextView, tv.isFieldEditor { w.makeFirstResponder(nil); break }
        }
        if renamingItem != nil { renamingItem = nil }
    }

    private func createNewFolder(in parentId: UUID?) {
        commitActiveRenameIfNeeded(); if let parentId { expandedFolders.insert(parentId) }
        if let created = mapStore.createFolder(name: L10n.t("新建文件夹", "New Folder"), parentId: parentId) {
            focusedFolderId = created.id; expandedFolders.insert(created.id); beginRename(item: .folder(created.id), currentTitle: created.name)
        }
    }

    private func createNewMap(in folderId: UUID?) {
        commitActiveRenameIfNeeded(); if let folderId { expandedFolders.insert(folderId) }
        if let created = mapStore.createMap(title: L10n.t("未命名图谱", "Untitled Map"), folderId: folderId) {
            focusedFolderId = nil; beginRename(item: .map(created.id), currentTitle: created.title)
        }
    }

    private func beginRename(item: TreeItemID, currentTitle: String) { appState.cancelSidebarFocusRetention(); renamingItem = item; renameDraft = currentTitle }
    private func cancelRename() { renamingItem = nil }

    private func commitRename() {
        guard let item = renamingItem else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingItem = nil
        guard !trimmed.isEmpty else { return }
        switch item {
        case .folder(let fid): mapStore.renameFolder(id: fid, name: trimmed)
        case .map(let mid): mapStore.renameMap(id: mid, title: trimmed)
        }
    }

    private func dragPayload(for item: TreeItemID) -> String {
        switch item { case .folder(let id): return "folder:\(id.uuidString)"; case .map(let id): return "map:\(id.uuidString)" }
    }

    private func handleDrop(payload: String, targetFolderId: UUID?) -> Bool {
        if payload.hasPrefix("map:"), let id = UUID(uuidString: String(payload.dropFirst(4))) { mapStore.moveMap(id: id, toFolder: targetFolderId); return true }
        if payload.hasPrefix("folder:"), let id = UUID(uuidString: String(payload.dropFirst(7))) { guard id != targetFolderId else { return false }; mapStore.moveFolder(id: id, toParent: targetFolderId); return true }
        return false
    }

    private func expandAncestorsOfActiveMap() {
        guard let active = mapStore.activeMap else { return }
        var cursor = active.folderId, guardCount = 0
        while let fid = cursor, guardCount < 32 { expandedFolders.insert(fid); cursor = mapStore.folders.first(where: { $0.id == fid })?.parentId; guardCount += 1 }
    }
}

public struct NoteTopologyStudioView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var mapStore: TopologyMapStore
    private let graphPreviewCommandController: EditorCommandController?
    private let onGraphPreviewNoteChanged: ((UUID?) -> Void)?

    public init(appState: AppState, graphPreviewCommandController: EditorCommandController? = nil, onGraphPreviewNoteChanged: ((UUID?) -> Void)? = nil) {
        self.appState = appState; self._mapStore = ObservedObject(wrappedValue: appState.topologyMapStore)
        self.graphPreviewCommandController = graphPreviewCommandController; self.onGraphPreviewNoteChanged = onGraphPreviewNoteChanged
    }

    public var body: some View {
        TopologyMapCanvasStudioView(appState: appState, mapStore: mapStore, previewCommandController: graphPreviewCommandController, onPreviewNoteChanged: onGraphPreviewNoteChanged)
            .onAppear { mapStore.bootstrapIfNeeded() }
    }
}
