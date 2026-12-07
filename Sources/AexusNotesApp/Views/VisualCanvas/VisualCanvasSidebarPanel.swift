import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

// MARK: - Unified VS Code-Style Pad Sidebar Panel (`VisualCanvasSidebarPanel`)

/// Minimalist VS Code-style Explorer sidebar for **Pad** (`画板`), 100% visually and ergonomically unified
/// with Notes (`PageLibrarySidebarPanel`) and Map (`NoteTopologySidebarPanel`):
/// dedicated folder & diagram tree, inline rename, drag-and-drop reparenting, and zero visual clutter.
public struct VisualCanvasSidebarPanel: View {
    public let appState: AppState

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    private enum TreeItemID: Hashable {
        case folder(UUID)
        case diagram(UUID)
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

    private var zoom: CGFloat {
        min(1.22, max(0.92, sidebarStore.uiZoomScale))
    }

    private var projectedRows: [TreeRow] {
        var rows: [TreeRow] = []

        func appendLevel(parentId: UUID?, depth: Int) {
            let childFolders = drawioStore.padFolders.filter { $0.parentId == parentId }
            let childDiagrams = drawioStore.diagrams.filter { $0.padFolderId == parentId }

            for folder in childFolders {
                let hasKids = drawioStore.padFolders.contains(where: { $0.parentId == folder.id })
                    || drawioStore.diagrams.contains(where: { $0.padFolderId == folder.id })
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

            for diag in childDiagrams {
                let cleanTitle = diag.title.trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append(TreeRow(
                    id: .diagram(diag.id),
                    title: cleanTitle.isEmpty ? L10n.t("未命名画板", "Untitled Pad") : cleanTitle,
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
                createActionButton(
                    icon: "plus",
                    title: L10n.t("新建画板", "New Pad"),
                    tooltip: L10n.t("新建空白画板 (⌘5)", "New Blank Pad (⌘5)")
                ) {
                    createNewPad(in: focusedFolderId)
                }

                createActionButton(
                    icon: "square.grid.2x2",
                    title: L10n.t("模板", "Templates"),
                    tooltip: L10n.t("从精选模板新建画板", "Create Pad from Templates")
                ) {
                    appState.openDrawioStudio()
                    drawioStore.isTemplateGalleryPresented = true
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, round(11 * min(1.2, z)))

            HairlineDivider(axis: .horizontal)

            let rows = projectedRows
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("从一张空白画板开始", "Start with a blank pad"))
                        .font(.system(size: 13 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("新建画板或文件夹来组织流程图与架构图。", "Create a pad or folder to organize diagrams."))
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
            drawioStore.bootstrapIfNeeded()
            drawioStore.reloadPadFolders()
            expandAncestorsOfActiveDiagram()
        }
        .onChange(of: drawioStore.activeDiagramId) { _, _ in
            expandAncestorsOfActiveDiagram()
        }
    }

    // MARK: - Unified Header (Exact Match to Notes & Map)

    private var header: some View {
        let z = zoom
        let iconBox = round(26 * min(1.2, max(0.9, z)))

        return HStack(spacing: 6) {
            Text(L10n.t("画板", "Pad"))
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

            Button {
                appState.openDrawioStudio()
                drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 13 * min(1.25, z), weight: .medium))
                    .frame(width: iconBox, height: iconBox)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("导入画板 (.drawio / .xml)…", "Import Pad (.drawio / .xml)…"))
            .accessibilityLabel(L10n.t("导入画板", "Import Pad"))

            Menu {
                Menu(L10n.t("从精选模板新建", "New from Template")) {
                    ForEach(DrawioBuiltInTemplate.allCases.filter { $0 != .blankCanvas }) { tpl in
                        Button {
                            if let created = drawioStore.createDiagramFromTemplate(tpl, createLinkedNotes: false, isDark: isDarkAppearance),
                               let fid = focusedFolderId {
                                drawioStore.moveDiagram(id: created.id, toPadFolder: fid)
                            }
                            appState.openDrawioStudio()
                        } label: {
                            Label(tpl.title, systemImage: tpl.icon)
                        }
                    }
                }
                if let activeNote = appState.activeNote, !activeNote.isDeleted, !appState.isNoteRedactedLocked(activeNote) {
                    let noteTitle = activeNote.title.isEmpty ? L10n.t("当前笔记", "Current Note") : activeNote.title
                    Divider()
                    Button {
                        _ = drawioStore.compileNoteToDiagram(note: activeNote, direction: .leftToRight, isDark: isDarkAppearance)
                        appState.openDrawioStudio()
                    } label: {
                        Label(
                            L10n.t("将「\(noteTitle)」转为画板", "Convert \"\(noteTitle)\" to Pad"),
                            systemImage: "wand.and.stars"
                        )
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14 * min(1.25, z), weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: iconBox, height: iconBox)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(AppleNotesTheme.secondaryText)
            .fixedSize()
            .aexusPointingHand()
            .help(L10n.t("画板选项", "Pad Options"))
            .accessibilityLabel(L10n.t("画板选项", "Pad Options"))
        }
        .foregroundStyle(AppleNotesTheme.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first else { return false }
            return handleDrop(payload: payload, targetFolderId: nil)
        }
    }

    private func createActionButton(
        icon: String,
        title: String,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        let z = zoom
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5 * min(1.25, z), weight: .semibold))
                    .foregroundStyle(sidebarStore.accessibleAccentColor)
                Text(title)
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
        .help(tooltip)
    }

    // MARK: - Unified VS Code Folder & File Tree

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

            // Bottom empty root drop zone (identical to Notes & Map)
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
                Button(L10n.t("新建画板", "New Pad"), systemImage: "flowchart") {
                    createNewPad(in: nil)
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
            case .diagram(let did):
                return focusedFolderId == nil && drawioStore.activeDiagramId == did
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

                Image(systemName: "flowchart")
                    .font(.system(size: 12 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 16)
            }

            if isRenaming {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5 * z, weight: .medium))
                    .focused($isRenameFieldFocused)
                    .onSubmit { commitRename() }
                    .onExitCommand { cancelRename() }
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
            case .diagram(let did):
                focusedFolderId = nil
                drawioStore.selectDiagram(id: did, isDark: isDarkAppearance)
                appState.openDrawioStudio(diagramId: did)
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
            case .diagram(let did):
                let parentFolder = drawioStore.diagrams.first(where: { $0.id == did })?.padFolderId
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
            Button(L10n.t("在此文件夹新建画板", "New Pad Here"), systemImage: "plus") {
                expandedFolders.insert(fid)
                createNewPad(in: fid)
            }
            Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") {
                expandedFolders.insert(fid)
                createNewFolder(in: fid)
            }
            Divider()
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") {
                beginRename(item: row.id, currentTitle: row.title)
            }
            if drawioStore.padFolders.first(where: { $0.id == fid })?.parentId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") {
                    drawioStore.movePadFolder(id: fid, toParent: nil)
                }
            }
            Divider()
            Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) {
                if focusedFolderId == fid { focusedFolderId = nil }
                drawioStore.deletePadFolder(id: fid)
            }

        case .diagram(let did):
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") {
                beginRename(item: row.id, currentTitle: row.title)
            }
            Button(L10n.t("创建副本", "Duplicate"), systemImage: "plus.square.on.square") {
                drawioStore.duplicateDiagram(id: did, isDark: isDarkAppearance)
            }
            if drawioStore.diagrams.first(where: { $0.id == did })?.padFolderId != nil {
                Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") {
                    drawioStore.moveDiagram(id: did, toPadFolder: nil)
                }
            }
            Divider()
            Button(L10n.t("删除画板", "Delete Pad"), systemImage: "trash", role: .destructive) {
                drawioStore.deleteDiagram(id: did, isDark: isDarkAppearance)
            }
        }
    }

    // MARK: - Actions

    private func createNewFolder(in parentId: UUID?) {
        commitRename()
        if let parentId {
            expandedFolders.insert(parentId)
        }
        if let created = drawioStore.createPadFolder(name: L10n.t("新建文件夹", "New Folder"), parentId: parentId) {
            focusedFolderId = created.id
            expandedFolders.insert(created.id)
            beginRename(item: .folder(created.id), currentTitle: created.name)
        }
    }

    private func createNewPad(in folderId: UUID?) {
        commitRename()
        if let folderId {
            expandedFolders.insert(folderId)
        }
        if let created = drawioStore.createBlankDiagram(
            title: L10n.t("未命名画板", "Untitled Pad"),
            folderId: nil,
            isDark: isDarkAppearance
        ) {
            if let folderId {
                drawioStore.moveDiagram(id: created.id, toPadFolder: folderId)
            }
            focusedFolderId = nil
            appState.openDrawioStudio(diagramId: created.id)
            beginRename(item: .diagram(created.id), currentTitle: created.title)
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
            drawioStore.renamePadFolder(id: fid, name: trimmed)
        case .diagram(let did):
            drawioStore.renameDiagram(id: did, newTitle: trimmed)
        }
    }

    private func cancelRename() {
        renamingItem = nil
        isRenameFieldFocused = false
    }

    private func dragPayload(for item: TreeItemID) -> String {
        switch item {
        case .folder(let id): return "pad-folder:\(id.uuidString)"
        case .diagram(let id): return "pad-diagram:\(id.uuidString)"
        }
    }

    private func handleDrop(payload: String, targetFolderId: UUID?) -> Bool {
        if payload.hasPrefix("pad-diagram:"),
           let id = UUID(uuidString: String(payload.dropFirst("pad-diagram:".count))) {
            drawioStore.moveDiagram(id: id, toPadFolder: targetFolderId)
            return true
        }
        if payload.hasPrefix("pad-folder:"),
           let id = UUID(uuidString: String(payload.dropFirst("pad-folder:".count))) {
            guard id != targetFolderId else { return false }
            drawioStore.movePadFolder(id: id, toParent: targetFolderId)
            return true
        }
        return false
    }

    private func expandAncestorsOfActiveDiagram() {
        guard let active = drawioStore.activeDiagram else { return }
        var cursor = active.padFolderId
        var guardCount = 0
        while let fid = cursor, guardCount < 32 {
            expandedFolders.insert(fid)
            cursor = drawioStore.padFolders.first(where: { $0.id == fid })?.parentId
            guardCount += 1
        }
    }
}
