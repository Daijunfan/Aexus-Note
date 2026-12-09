import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

public struct VisualCanvasSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @Environment(\.colorScheme) private var colorScheme

    private enum TreeItemID: Hashable { case folder(UUID), diagram(UUID) }
    private struct TreeRow: Identifiable { let id: TreeItemID; let title: String; let depth: Int; let hasChildren: Bool; let isFolder: Bool }

    private struct PendingDeletion: Identifiable {
        let id: TreeItemID
        let title: String
    }

    @State private var expandedFolders: Set<UUID> = []
    @State private var focusedFolderId: UUID? = nil
    @State private var renamingItem: TreeItemID? = nil
    @State private var pendingDeletion: PendingDeletion? = nil
    @State private var isRootBottomDropTargeted: Bool = false
    @State private var targetedFolderId: UUID? = nil
    @State private var hoveredRowId: TreeItemID? = nil
    @State private var commandDeleteOwnerId = UUID()

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var zoom: CGFloat { min(1.22, max(0.92, sidebarStore.uiZoomScale)) }

    private var projectedRows: [TreeRow] {
        var rows: [TreeRow] = []
        func appendLevel(parentId: UUID?, depth: Int) {
            for folder in drawioStore.padFolders where folder.parentId == parentId {
                let hasKids = drawioStore.padFolders.contains(where: { $0.parentId == folder.id }) || drawioStore.diagrams.contains(where: { $0.padFolderId == folder.id })
                rows.append(TreeRow(id: .folder(folder.id), title: folder.name, depth: depth, hasChildren: hasKids, isFolder: true))
                if expandedFolders.contains(folder.id) { appendLevel(parentId: folder.id, depth: depth + 1) }
            }
            for diag in drawioStore.diagrams where diag.padFolderId == parentId {
                let clean = diag.title.trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append(TreeRow(id: .diagram(diag.id), title: clean.isEmpty ? L10n.t("未命名画板", "Untitled Pad") : clean, depth: depth, hasChildren: false, isFolder: false))
            }
        }
        appendLevel(parentId: nil, depth: 0); return rows
    }

    public var body: some View {
        let z = zoom
        VStack(spacing: 0) {
            header
            createActionButton(icon: "plus", title: L10n.t("新建画板", "New Pad"), tooltip: L10n.t("新建空白画板", "New Blank Pad")) { createNewPad(in: focusedFolderId) }
                .padding(.horizontal, 14).padding(.bottom, round(11 * min(1.2, z)))
            HairlineDivider(axis: .horizontal)
            let rows = projectedRows
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("从一张空白画板开始", "Start with a blank pad")).font(.system(size: 13 * z, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("新建画板或文件夹来组织流程图与架构图。", "Create a pad or folder to organize diagrams.")).font(.system(size: 12 * z)).foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                Spacer(minLength: 0)
            } else { treeView(rows: rows) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            drawioStore.bootstrapIfNeeded(); drawioStore.reloadPadFolders(); expandAncestorsOfActiveDiagram()
            sidebarStore.padSidebarCommandDeleteOwnerId = commandDeleteOwnerId
            sidebarStore.canHandlePadSidebarCommandDelete = { [self] in selectedDeletionTarget() != nil }
            sidebarStore.padSidebarCommandDeleteHandler = { [self] in requestCommandDelete() }
        }
        .onDisappear {
            commitActiveRenameIfNeeded()
            if sidebarStore.padSidebarCommandDeleteOwnerId == commandDeleteOwnerId {
                sidebarStore.padSidebarCommandDeleteOwnerId = nil
                sidebarStore.canHandlePadSidebarCommandDelete = nil
                sidebarStore.padSidebarCommandDeleteHandler = nil
            }
        }
        .onChange(of: drawioStore.activeDiagramId) { _, _ in expandAncestorsOfActiveDiagram() }
        .alert(
            pendingDeletionAlertTitle,
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button(L10n.t("删除", "Delete"), role: .destructive) {
                confirmDelete(target)
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {
                pendingDeletion = nil
            }
        } message: { target in
            switch target.id {
            case .folder:
                Text(L10n.t("确定删除文件夹「\(target.title)」吗？子文件夹将被移除，其中的画板将移至上一级。", "Delete folder \"\(target.title)\"? Nested subfolders will be removed and pads inside will be moved up."))
            case .diagram:
                Text(L10n.t("确定要永久删除画板「\(target.title)」吗？此操作无法撤销。", "Are you sure you want to permanently delete the pad \"\(target.title)\"? This action cannot be undone."))
            }
        }
    }

    private var pendingDeletionAlertTitle: String {
        guard let target = pendingDeletion else { return "" }
        switch target.id {
        case .folder: return L10n.t("删除文件夹？", "Delete Folder?")
        case .diagram: return L10n.t("删除画板？", "Delete Pad?")
        }
    }

    private func selectedDeletionTarget() -> PendingDeletion? {
        guard renamingItem == nil, pendingDeletion == nil else { return nil }
        let rows = projectedRows
        if let fid = focusedFolderId, let row = rows.first(where: { $0.id == .folder(fid) }) {
            return PendingDeletion(id: row.id, title: row.title)
        }
        if let did = drawioStore.activeDiagramId, let row = rows.first(where: { $0.id == .diagram(did) }) {
            return PendingDeletion(id: row.id, title: row.title)
        }
        return nil
    }

    private func requestCommandDelete() -> Bool {
        guard let target = selectedDeletionTarget() else { return false }
        pendingDeletion = target
        return true
    }

    private func commitActiveRenameIfNeeded() {
        guard renamingItem != nil else { return }
        for w in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) + NSApp.windows {
            if let tv = w.firstResponder as? NSTextView, tv.isFieldEditor { w.makeFirstResponder(nil); break }
        }
        if renamingItem != nil { renamingItem = nil }
    }

    private func confirmDelete(_ target: PendingDeletion) {
        let rowsBefore = projectedRows
        let orderedIds = rowsBefore.map(\.id)
        let diagramIdsBefore = rowsBefore.compactMap { row -> UUID? in
            if case .diagram(let did) = row.id { return did }; return nil
        }
        pendingDeletion = nil
        switch target.id {
        case .folder(let fid):
            drawioStore.deletePadFolder(id: fid)
            let rowsAfter = projectedRows
            let removed = Set(orderedIds).subtracting(rowsAfter.map(\.id))
            if focusedFolderId == fid {
                if let nextId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: removed, anchorId: .folder(fid)) {
                    switch nextId {
                    case .folder(let nextFid): focusedFolderId = nextFid
                    case .diagram(let nextDid): focusedFolderId = nil; appState.openDrawioStudio(diagramId: nextDid)
                    }
                } else {
                    focusedFolderId = nil
                }
            }
        case .diagram(let did):
            let preferredNextDiagramId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: diagramIdsBefore, deleting: [did], anchorId: did)
            let nextTreeId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: [.diagram(did)], anchorId: .diagram(did))
            drawioStore.deleteDiagram(id: did, isDark: isDarkAppearance, preferredNextId: preferredNextDiagramId)
            if case .folder(let nextFid) = nextTreeId, drawioStore.padFolders.contains(where: { $0.id == nextFid }) {
                focusedFolderId = nextFid
            }
        }
        appState.retainSidebarFocusAfterAction()
    }

    private func headerIconButton(_ systemName: String, size: CGFloat, box: CGFloat, help: String, a11y: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: systemName).font(.system(size: size, weight: .medium)).frame(width: box, height: box) }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(help).accessibilityLabel(a11y)
    }

    private var header: some View {
        let z = zoom, iconBox = round(26 * min(1.2, max(0.9, z)))
        return HStack(spacing: 6) {
            Text(L10n.t("画板", "Pad")).font(AppleNotesTheme.panelHeaderFont(scale: z)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
            Spacer(minLength: 4)
            headerIconButton("folder.badge.plus", size: 13.5 * min(1.25, z), box: iconBox, help: L10n.t("新建文件夹", "New Folder"), a11y: L10n.t("新建文件夹", "New Folder")) { createNewFolder(in: focusedFolderId) }
            headerIconButton("square.and.arrow.down", size: 13 * min(1.25, z), box: iconBox, help: L10n.t("导入画板 (.drawio / .xml)…", "Import Pad (.drawio / .xml)…"), a11y: L10n.t("导入画板", "Import Pad")) {
                appState.openDrawioStudio(); drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
            }
            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 224, maxMenuWidth: 280, maxMenuHeight: 380) { isOpen in
                Image(systemName: "ellipsis").font(.system(size: 14 * min(1.25, z), weight: .semibold))
                    .foregroundStyle(isOpen ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
                    .frame(width: iconBox, height: iconBox)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOpen ? AppleNotesTheme.hoverSurface : Color.clear))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } content: { dismiss in
                WorkspaceDropdownSectionHeader(L10n.t("从精选模板新建", "New from Template"))
                ForEach(DrawioBuiltInTemplate.allCases.filter { $0 != .blankCanvas }) { tpl in
                    WorkspaceDropdownRow(title: tpl.title, systemImage: tpl.icon, accentColor: sidebarStore.accessibleAccentColor) {
                        dismiss()
                        if let created = drawioStore.createDiagramFromTemplate(tpl, createLinkedNotes: false, isDark: isDarkAppearance),
                           let fid = focusedFolderId { drawioStore.moveDiagram(id: created.id, toPadFolder: fid) }
                        appState.openDrawioStudio()
                    }
                }
                if let activeNote = appState.activeNote, !activeNote.isDeleted, !appState.isNoteRedactedLocked(activeNote) {
                    let noteTitle = activeNote.title.isEmpty ? L10n.t("当前笔记", "Current Note") : activeNote.title
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownRow(title: L10n.t("将「\(noteTitle)」转为画板", "Convert \"\(noteTitle)\" to Pad"), systemImage: "wand.and.stars", accentColor: sidebarStore.accessibleAccentColor) {
                        dismiss()
                        _ = drawioStore.compileNoteToDiagram(note: activeNote, direction: .leftToRight, isDark: isDarkAppearance)
                        appState.openDrawioStudio()
                    }
                }
            }
            .fixedSize()
            .help(L10n.t("画板选项", "Pad Options")).accessibilityLabel(L10n.t("画板选项", "Pad Options"))
        }
        .foregroundStyle(AppleNotesTheme.secondaryText).padding(.horizontal, 14).padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in items.first.map { handleDrop(payload: $0, targetFolderId: nil) } ?? false }
    }

    private func createActionButton(icon: String, title: String, tooltip: String, action: @escaping () -> Void) -> some View {
        let z = zoom
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10.5 * min(1.25, z), weight: .semibold)).foregroundStyle(sidebarStore.accessibleAccentColor)
                Text(title).font(.system(size: 12 * z, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.88)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: round(32 * min(1.25, max(0.88, z))))
            .foregroundStyle(AppleNotesTheme.primaryText)
            .background(AppleNotesTheme.primaryText.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AppleNotesTheme.hairlineDivider) }
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: true)).aexusPointingHand().help(tooltip)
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
                Button(L10n.t("新建画板", "New Pad"), systemImage: "flowchart") { createNewPad(in: nil) }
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
        let isActiveDiagram: Bool = { if case .diagram(let did) = row.id { return drawioStore.activeDiagramId == did }; return false }()
        let isSelected: Bool = isFocusedFolder || (focusedFolderId == nil && isActiveDiagram)
        let isSubtleActiveDiagram: Bool = focusedFolderId != nil && isActiveDiagram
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
                Image(systemName: "flowchart").font(.system(size: 12 * z, weight: (isSelected || isSubtleActiveDiagram) ? .semibold : .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : (isSubtleActiveDiagram ? sidebarStore.accessibleAccentColor.opacity(0.8) : AppleNotesTheme.secondaryText)).frame(width: 16)
            }
            if isRenaming {
                AexusStyledInlineRenameField(
                    initialText: row.title,
                    placeholder: row.isFolder ? L10n.t("文件夹名称", "Folder Name") : L10n.t("画板名称", "Pad Name"),
                    fontSize: 12.5 * z,
                    fontWeight: .medium,
                    accentColor: sidebarStore.accentColor,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: max(20, round(28 * z) - 6),
                    onCommit: { newTitle, _ in commitRename(item: row.id, newTitle: newTitle) },
                    onCancel: { _ in cancelRename() }
                )
                .id(row.id)
            } else {
                Text(row.title).font(.system(size: 12.5 * z, weight: isSelected ? .semibold : (isSubtleActiveDiagram ? .medium : .regular)))
                    .foregroundStyle((isSelected || isSubtleActiveDiagram) ? AppleNotesTheme.primaryText : AppleNotesTheme.primaryText.opacity(0.92)).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth) * 14 + 6).padding(.trailing, 8).frame(height: round(28 * z))
        .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(
            isDropTarget
                ? sidebarStore.accentColor.opacity(0.18)
                : (isSelected
                    ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor)
                    : (isSubtleActiveDiagram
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
            case .diagram(let did): focusedFolderId = nil; appState.openDrawioStudio(diagramId: did)
            }
            appState.retainSidebarFocusAfterAction()
        }
        .dropDestination(for: String.self) { items, _ in
            targetedFolderId = nil; guard let payload = items.first else { return false }
            switch row.id {
            case .folder(let fid): expandedFolders.insert(fid); return handleDrop(payload: payload, targetFolderId: fid)
            case .diagram(let did): return handleDrop(payload: payload, targetFolderId: drawioStore.diagrams.first(where: { $0.id == did })?.padFolderId)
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
            Button(L10n.t("在此文件夹新建画板", "New Pad Here"), systemImage: "plus") { expandedFolders.insert(fid); createNewPad(in: fid) }
            Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") { expandedFolders.insert(fid); createNewFolder(in: fid) }
            Divider()
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { beginRename(item: row.id) }
            if drawioStore.padFolders.first(where: { $0.id == fid })?.parentId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") { drawioStore.movePadFolder(id: fid, toParent: nil) }
            }
            Divider()
            Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) { pendingDeletion = PendingDeletion(id: .folder(fid), title: row.title) }
        case .diagram(let did):
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { beginRename(item: row.id) }
            Button(L10n.t("创建副本", "Duplicate"), systemImage: "plus.square.on.square") { drawioStore.duplicateDiagram(id: did, isDark: isDarkAppearance) }
            if drawioStore.diagrams.first(where: { $0.id == did })?.padFolderId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") { drawioStore.moveDiagram(id: did, toPadFolder: nil) }
            }
            Divider()
            Button(L10n.t("删除画板", "Delete Pad"), systemImage: "trash", role: .destructive) { pendingDeletion = PendingDeletion(id: .diagram(did), title: row.title) }
        }
    }

    private func toggleFolder(_ fid: UUID) { withAnimation(AexusMotion.snappySpring) { if expandedFolders.contains(fid) { expandedFolders.remove(fid) } else { expandedFolders.insert(fid) } } }

    private func createNewFolder(in parentId: UUID?) {
        commitActiveRenameIfNeeded()
        if let parentId { expandedFolders.insert(parentId) }
        if let created = drawioStore.createPadFolder(name: L10n.t("新建文件夹", "New Folder"), parentId: parentId) {
            focusedFolderId = created.id; expandedFolders.insert(created.id); beginRename(item: .folder(created.id))
        }
    }

    private func createNewPad(in folderId: UUID?) {
        commitActiveRenameIfNeeded()
        if let folderId { expandedFolders.insert(folderId) }
        if let created = drawioStore.createBlankDiagram(title: L10n.t("未命名画板", "Untitled Pad"), folderId: nil, isDark: isDarkAppearance) {
            if let folderId { drawioStore.moveDiagram(id: created.id, toPadFolder: folderId) }
            focusedFolderId = nil; appState.openDrawioStudio(diagramId: created.id); beginRename(item: .diagram(created.id))
        }
    }

    private func beginRename(item: TreeItemID) { appState.cancelSidebarFocusRetention(); renamingItem = item }
    private func cancelRename() { renamingItem = nil }

    private func commitRename(item: TreeItemID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if renamingItem == item { renamingItem = nil }
        guard !trimmed.isEmpty else { return }
        switch item {
        case .folder(let fid): drawioStore.renamePadFolder(id: fid, name: trimmed)
        case .diagram(let did): drawioStore.renameDiagram(id: did, newTitle: trimmed)
        }
    }

    private func dragPayload(for item: TreeItemID) -> String {
        switch item { case .folder(let id): return "pad-folder:\(id.uuidString)"; case .diagram(let id): return "pad-diagram:\(id.uuidString)" }
    }

    private func handleDrop(payload: String, targetFolderId: UUID?) -> Bool {
        if payload.hasPrefix("pad-diagram:"), let id = UUID(uuidString: String(payload.dropFirst("pad-diagram:".count))) { drawioStore.moveDiagram(id: id, toPadFolder: targetFolderId); return true }
        if payload.hasPrefix("pad-folder:"), let id = UUID(uuidString: String(payload.dropFirst("pad-folder:".count))) { guard id != targetFolderId else { return false }; drawioStore.movePadFolder(id: id, toParent: targetFolderId); return true }
        return false
    }

    private func expandAncestorsOfActiveDiagram() {
        guard let active = drawioStore.activeDiagram else { return }
        var cursor = active.padFolderId, guardCount = 0
        while let fid = cursor, guardCount < 32 { expandedFolders.insert(fid); cursor = drawioStore.padFolders.first(where: { $0.id == fid })?.parentId; guardCount += 1 }
    }
}
