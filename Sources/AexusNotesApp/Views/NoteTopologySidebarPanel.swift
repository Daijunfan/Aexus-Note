import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

// MARK: - VS Code-Style Map Sidebar Panel (`NoteTopologySidebarPanel`)

/// Minimalist VS Code-style Explorer sidebar for **Map**, matching `PageLibrarySidebarPanel`:
/// clean folder & map tree, inline rename, drag-and-drop reparenting, and zero visual clutter.
public struct NoteTopologySidebarPanel: View {
    public let appState: AppState

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var mapStore: TopologyMapStore
    @ObservedObject private var l10n = AexusLocalization.shared

    private enum TreeItemID: Hashable {
        case folder(UUID)
        case map(UUID)
    }

    private struct TreeRow: Identifiable {
        let id: TreeItemID
        let title: String
        let depth: Int
        let hasChildren: Bool
        let isFolder: Bool
    }

    @State private var expandedFolders: Set<UUID> = []
    @State private var focusedFolderId: UUID? = nil
    @State private var renamingItem: TreeItemID? = nil
    @State private var renameDraft: String = ""
    @State private var isRootBottomDropTargeted: Bool = false
    @State private var targetedFolderId: UUID? = nil
    @State private var hoveredRowId: TreeItemID? = nil
    @FocusState private var isRenameFieldFocused: Bool

    public init(appState: AppState, graphSession: KnowledgeGraphSession? = nil) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._mapStore = ObservedObject(wrappedValue: appState.topologyMapStore)
    }

    private var zoom: CGFloat {
        min(1.22, max(0.92, sidebarStore.uiZoomScale))
    }

    private var projectedRows: [TreeRow] {
        var rows: [TreeRow] = []

        func appendLevel(parentId: UUID?, depth: Int) {
            let childFolders = mapStore.folders.filter { $0.parentId == parentId }
            let childMaps = mapStore.maps.filter { $0.folderId == parentId }

            for folder in childFolders {
                let hasKids = mapStore.folders.contains(where: { $0.parentId == folder.id })
                    || mapStore.maps.contains(where: { $0.folderId == folder.id })
                rows.append(TreeRow(
                    id: .folder(folder.id),
                    title: folder.name,
                    depth: depth,
                    hasChildren: hasKids,
                    isFolder: true
                ))
                if expandedFolders.contains(folder.id) {
                    appendLevel(parentId: folder.id, depth: depth + 1)
                }
            }

            for map in childMaps {
                rows.append(TreeRow(
                    id: .map(map.id),
                    title: map.title,
                    depth: depth,
                    hasChildren: false,
                    isFolder: false
                ))
            }
        }

        appendLevel(parentId: nil, depth: 0)
        return rows
    }

    public var body: some View {
        let _ = l10n.language
        let z = zoom

        VStack(spacing: 0) {
            header

            HStack(spacing: 8) {
                Button {
                    createNewMap(in: focusedFolderId)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5 * min(1.25, z), weight: .semibold))
                            .foregroundStyle(sidebarStore.accessibleAccentColor)
                        Text(L10n.t("新建图谱", "New Map"))
                            .font(.system(size: 12 * z, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: round(32 * min(1.25, max(0.88, z))))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .background(AppleNotesTheme.primaryText.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(AppleNotesTheme.hairlineDivider)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: true))
                .aexusPointingHand()
                .help(L10n.t("新建图谱", "Create New Map"))

                Button {
                    mapStore.isCodeDrawerPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10.5 * min(1.25, z), weight: .semibold))
                            .foregroundStyle(sidebarStore.accessibleAccentColor)
                        Text(L10n.t("代码", "Code"))
                            .font(.system(size: 12 * z, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: round(32 * min(1.25, max(0.88, z))))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .background(AppleNotesTheme.primaryText.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(AppleNotesTheme.hairlineDivider)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: true))
                .aexusPointingHand()
                .help(L10n.t("导出或从代码渲染图谱", "Export or render map from code"))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, round(11 * min(1.2, z)))

            HairlineDivider(axis: .horizontal)

            let rows = projectedRows
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("从一张空白图谱开始", "Start with a blank map"))
                        .font(.system(size: 13 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("新建图谱或文件夹来组织拓扑关系。", "Create a map or folder to organize topologies."))
                        .font(.system(size: 12 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                Spacer(minLength: 0)
            } else {
                treeView(rows: rows)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            mapStore.bootstrapIfNeeded()
            expandAncestorsOfActiveMap()
        }
        .onChange(of: mapStore.activeMapId) { _, _ in
            expandAncestorsOfActiveMap()
        }
    }

    // MARK: - Header

    private var header: some View {
        let z = zoom
        let iconBox = round(26 * min(1.2, max(0.9, z)))

        return HStack(spacing: 6) {
            Text(L10n.t("图谱", "Maps"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                createNewFolder(in: focusedFolderId)
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 13.5 * min(1.25, z), weight: .medium))
                    .frame(width: iconBox, height: iconBox)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("新建文件夹", "New Folder"))
            .accessibilityLabel(L10n.t("新建文件夹", "New Folder"))
        }
        .foregroundStyle(AppleNotesTheme.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first else { return false }
            return handleDrop(payload: payload, targetFolderId: nil)
        }
    }

    // MARK: - Tree View

    private func treeView(rows: [TreeRow]) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(rows) { row in
                    treeRowView(row)
                }
            }
            .padding(.horizontal, 9)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .topLeading)

            // Bottom empty root drop zone (matches PageLibrarySidebarPanel)
            ZStack(alignment: .top) {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 120)

                if isRootBottomDropTargeted {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.to.line")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.t("拖放到此处移至顶层", "Drop here to move to top level"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(sidebarStore.accessibleAccentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(sidebarStore.accentColor.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(sidebarStore.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                commitRename()
                focusedFolderId = nil
            }
            .contextMenu {
                Button(L10n.t("新建图谱", "New Map"), systemImage: "point.3.connected.trianglepath.dotted") {
                    createNewMap(in: nil)
                }
                Button(L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus") {
                    createNewFolder(in: nil)
                }
            }
            .dropDestination(for: String.self) { items, _ in
                isRootBottomDropTargeted = false
                guard let payload = items.first else { return false }
                return handleDrop(payload: payload, targetFolderId: nil)
            } isTargeted: { targeted in
                isRootBottomDropTargeted = targeted
            }
        }
    }

    @ViewBuilder
    private func treeRowView(_ row: TreeRow) -> some View {
        let z = zoom
        let isSelected: Bool = {
            switch row.id {
            case .folder(let fid):
                return focusedFolderId == fid
            case .map(let mid):
                return focusedFolderId == nil && mapStore.activeMapId == mid
            }
        }()
        let isHovered = hoveredRowId == row.id
        let isRenaming = renamingItem == row.id
        let isDropTarget: Bool = {
            if case .folder(let fid) = row.id {
                return targetedFolderId == fid
            }
            return false
        }()

        HStack(spacing: 5) {
            if row.isFolder, case .folder(let fid) = row.id {
                let isExpanded = expandedFolders.contains(fid)
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        if isExpanded {
                            expandedFolders.remove(fid)
                        } else {
                            expandedFolders.insert(fid)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 14, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aexusPointingHand()

                Image(systemName: isExpanded ? "folder.fill" : "folder")
                    .font(.system(size: 12.5 * z, weight: .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 16)
            } else {
                Spacer()
                    .frame(width: 14)

                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 12 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 16)
            }

            if isRenaming {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5 * z, weight: .medium))
                    .focused($isRenameFieldFocused)
                    .onSubmit {
                        commitRename()
                    }
                    .onExitCommand {
                        cancelRename()
                    }
            } else {
                Text(row.title)
                    .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.primaryText.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth) * 14 + 6)
        .padding(.trailing, 8)
        .frame(height: round(28 * z))
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(
                    isDropTarget
                        ? sidebarStore.accentColor.opacity(0.18)
                        : (isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(isDropTarget ? sidebarStore.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredRowId = row.id
            } else if hoveredRowId == row.id {
                hoveredRowId = nil
            }
        }
        .aexusPointingHand()
        .onTapGesture(count: 2) {
            beginRename(item: row.id, currentTitle: row.title)
        }
        .onTapGesture(count: 1) {
            if renamingItem != nil && renamingItem != row.id {
                commitRename()
            }
            switch row.id {
            case .folder(let fid):
                focusedFolderId = fid
                withAnimation(AexusMotion.snappySpring) {
                    if expandedFolders.contains(fid) {
                        expandedFolders.remove(fid)
                    } else {
                        expandedFolders.insert(fid)
                    }
                }
            case .map(let mid):
                focusedFolderId = nil
                mapStore.selectMap(id: mid)
            }
        }
        .draggable(dragPayload(for: row.id))
        .dropDestination(for: String.self) { items, _ in
            targetedFolderId = nil
            guard let payload = items.first else { return false }
            switch row.id {
            case .folder(let fid):
                expandedFolders.insert(fid)
                return handleDrop(payload: payload, targetFolderId: fid)
            case .map(let mid):
                let parentFolder = mapStore.maps.first(where: { $0.id == mid })?.folderId
                return handleDrop(payload: payload, targetFolderId: parentFolder)
            }
        } isTargeted: { targeted in
            if case .folder(let fid) = row.id {
                targetedFolderId = targeted ? fid : (targetedFolderId == fid ? nil : targetedFolderId)
            }
        }
        .contextMenu {
            rowContextMenu(for: row)
        }
    }

    @ViewBuilder
    private func rowContextMenu(for row: TreeRow) -> some View {
        switch row.id {
        case .folder(let fid):
            Button(L10n.t("在此文件夹新建图谱", "New Map Here"), systemImage: "plus") {
                expandedFolders.insert(fid)
                createNewMap(in: fid)
            }
            Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") {
                expandedFolders.insert(fid)
                createNewFolder(in: fid)
            }
            Divider()
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") {
                beginRename(item: row.id, currentTitle: row.title)
            }
            if mapStore.folders.first(where: { $0.id == fid })?.parentId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") {
                    mapStore.moveFolder(id: fid, toParent: nil)
                }
            }
            Divider()
            Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) {
                if focusedFolderId == fid { focusedFolderId = nil }
                mapStore.deleteFolder(id: fid)
            }

        case .map(let mid):
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") {
                beginRename(item: row.id, currentTitle: row.title)
            }
            Button(L10n.t("创建副本", "Duplicate"), systemImage: "plus.square.on.square") {
                _ = mapStore.duplicateMap(id: mid)
            }
            if mapStore.maps.first(where: { $0.id == mid })?.folderId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") {
                    mapStore.moveMap(id: mid, toFolder: nil)
                }
            }
            Divider()
            Button(L10n.t("删除图谱", "Delete Map"), systemImage: "trash", role: .destructive) {
                mapStore.deleteMap(id: mid)
            }
        }
    }

    // MARK: - Actions

    private func createNewFolder(in parentId: UUID?) {
        commitRename()
        if let parentId {
            expandedFolders.insert(parentId)
        }
        if let created = mapStore.createFolder(name: L10n.t("新建文件夹", "New Folder"), parentId: parentId) {
            focusedFolderId = created.id
            expandedFolders.insert(created.id)
            beginRename(item: .folder(created.id), currentTitle: created.name)
        }
    }

    private func createNewMap(in folderId: UUID?) {
        commitRename()
        if let folderId {
            expandedFolders.insert(folderId)
        }
        if let created = mapStore.createMap(title: L10n.t("未命名图谱", "Untitled Map"), folderId: folderId) {
            focusedFolderId = nil
            beginRename(item: .map(created.id), currentTitle: created.title)
        }
    }

    private func beginRename(item: TreeItemID, currentTitle: String) {
        renamingItem = item
        renameDraft = currentTitle
        DispatchQueue.main.async {
            isRenameFieldFocused = true
        }
    }

    private func commitRename() {
        guard let item = renamingItem else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingItem = nil
        isRenameFieldFocused = false
        guard !trimmed.isEmpty else { return }
        switch item {
        case .folder(let fid):
            mapStore.renameFolder(id: fid, name: trimmed)
        case .map(let mid):
            mapStore.renameMap(id: mid, title: trimmed)
        }
    }

    private func cancelRename() {
        renamingItem = nil
        isRenameFieldFocused = false
    }

    private func dragPayload(for item: TreeItemID) -> String {
        switch item {
        case .folder(let id): return "folder:\(id.uuidString)"
        case .map(let id): return "map:\(id.uuidString)"
        }
    }

    private func handleDrop(payload: String, targetFolderId: UUID?) -> Bool {
        if payload.hasPrefix("map:"),
           let id = UUID(uuidString: String(payload.dropFirst(4))) {
            mapStore.moveMap(id: id, toFolder: targetFolderId)
            return true
        }
        if payload.hasPrefix("folder:"),
           let id = UUID(uuidString: String(payload.dropFirst(7))) {
            guard id != targetFolderId else { return false }
            mapStore.moveFolder(id: id, toParent: targetFolderId)
            return true
        }
        return false
    }

    private func expandAncestorsOfActiveMap() {
        guard let active = mapStore.activeMap else { return }
        var cursor = active.folderId
        var guardCount = 0
        while let fid = cursor, guardCount < 32 {
            expandedFolders.insert(fid)
            cursor = mapStore.folders.first(where: { $0.id == fid })?.parentId
            guardCount += 1
        }
    }
}

// MARK: - Standalone Map Studio View (`NoteTopologyStudioView`)

/// Dedicated center workspace for **Map**, pairing a minimalist header bar with the
/// interactive `TopologyMapCanvasStudioView`, split Note editor (for both Notes-page notes
/// and completely decoupled Map-owned notes), and Topology Code Export/Render Studio.
public struct NoteTopologyStudioView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var mapStore: TopologyMapStore

    private let graphPreviewCommandController: EditorCommandController?
    private let onGraphPreviewNoteChanged: ((UUID?) -> Void)?

    public init(
        appState: AppState,
        graphSession: KnowledgeGraphSession? = nil,
        graphPreviewCommandController: EditorCommandController? = nil,
        onGraphPreviewNoteChanged: ((UUID?) -> Void)? = nil
    ) {
        self.appState = appState
        self._mapStore = ObservedObject(wrappedValue: appState.topologyMapStore)
        self.graphPreviewCommandController = graphPreviewCommandController
        self.onGraphPreviewNoteChanged = onGraphPreviewNoteChanged
    }

    public var body: some View {
        TopologyMapCanvasStudioView(
            appState: appState,
            mapStore: mapStore,
            previewCommandController: graphPreviewCommandController,
            onPreviewNoteChanged: onGraphPreviewNoteChanged
        )
        .onAppear {
            mapStore.bootstrapIfNeeded()
        }
    }
}
