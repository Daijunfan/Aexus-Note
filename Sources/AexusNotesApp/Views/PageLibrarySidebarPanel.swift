import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusWorkspace

struct PageLibrarySidebarPanel: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebar: SidebarStore
    @ObservedObject private var workspace: BlockWorkspaceStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var expanded: Set<ItemID> = []
    @State private var suppressSelfExpandForItem: ItemID?
    @State private var focused: ItemID?
    @State private var renaming: ItemID?
    @State private var showsTrash = false
    @State private var projectedRows: [Row] = []
    @State private var activeDrop: ActiveDropTarget?
    @State private var isRootBottomDropTargeted = false
    @State private var dragAutoExpandWorkItem: DispatchWorkItem?
    @FocusState private var treeFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum DropPlacement: Equatable {
        case before
        case inside
        case after
    }

    private struct ActiveDropTarget: Equatable {
        let rowId: ItemID
        let placement: DropPlacement
    }

    init(appState: AppState) {
        self.appState = appState
        _sidebar = ObservedObject(wrappedValue: appState.sidebarStore)
        _workspace = ObservedObject(wrappedValue: appState.blockWorkspaceStore)
        _pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
        _noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    private enum ItemID: Hashable {
        case folder(UUID)
        case page(PageTreeReference)

        var isNotes: Bool {
            if case .page(let reference) = self { return reference.kind == .notes }
            return false
        }
    }

    private struct Row: Identifiable {
        let id: ItemID
        let title: String
        let icon: String
        let depth: Int
        let hasChildren: Bool
        var displayTitle: String {
            LaTeXDisplayFormatter.formatForDisplay(title)
        }
        var destination: PageTreeDestination {
            switch id {
            case .folder(let id): .folder(id)
            case .page(let reference): .page(reference)
            }
        }
    }

    private var openReference: PageTreeReference? {
        switch sidebar.centerMode {
        case .noteEditor: sidebar.selectedNoteId.map { .init(kind: .notes, id: $0) }
        case .blockWorkspace: workspace.activePage.map { .init(kind: .notion, id: $0.id) }
        default: nil
        }
    }

    private var selectedItem: ItemID? {
        if let renaming { return renaming }
        if showsTrash { return focused }
        if case .folder = focused { return focused }
        if let openReference { return .page(openReference) }
        if sidebar.centerMode == .blockWorkspace, workspace.activeSurface == .home {
            return appState.pageLibraryFolderId.map(ItemID.folder)
        }
        return nil
    }

    private var zoom: CGFloat {
        sidebar.uiZoomScale
    }

    var body: some View {
        let _ = l10n.language
        let z = zoom
        VStack(spacing: 0) {
            header
            if !showsTrash {
                HStack(spacing: 8) {
                    createButton(.notes, title: L10n.t("新建笔记", "New Note"))
                    createButton(.notion, title: L10n.t("新建页面", "New Page"))
                }
                .padding(.horizontal, 14)
                .padding(.bottom, round(11 * min(1.2, z)))
            }
            HairlineDivider(axis: .horizontal)
            if projectedRows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(showsTrash ? L10n.t("没有最近删除的页面", "No recently deleted pages") : L10n.t("从一张空白页开始", "Start with a blank page"))
                        .font(.system(size: 13 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    if !showsTrash {
                        Text(L10n.t("新建笔记或块页面。", "Create a new Note or Block Page."))
                            .font(.system(size: 12 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                Spacer(minLength: 0)
            } else {
                tree(projectedRows)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            if let folderId = appState.pageLibraryFolderId, sidebar.centerMode == .blockWorkspace, workspace.activeSurface == .home {
                revealFolder(folderId)
            } else {
                reveal(openReference)
            }
            refreshProjectedRows()
            consumePendingFolderRenameIfNeeded()
            sidebar.canHandlePageLibraryCommandDelete = { [self] in
                canDeleteSelectedOrFocusedItem()
            }
            sidebar.pageLibraryCommandDeleteHandler = { [self] in
                deleteSelectedOrFocusedItem()
            }
        }
        .onDisappear {
            commitActiveRenameIfNeeded()
            sidebar.canHandlePageLibraryCommandDelete = nil
            sidebar.pageLibraryCommandDeleteHandler = nil
        }
        .onChange(of: openReference) { _, reference in
            if let reference {
                if showsTrash, appState.pageTreeEntry(for: reference)?.isDeleted == false {
                    showsTrash = false
                }
                reveal(reference)
            } else {
                suppressSelfExpandForItem = nil
                if !showsTrash, sidebar.centerMode == .blockWorkspace, workspace.activeSurface == .home,
                   appState.pageLibraryFolderId == nil {
                    focused = nil
                }
            }
        }
        .onChange(of: appState.pageLibraryFolderId) { _, folderId in
            if !showsTrash, let folderId { revealFolder(folderId) }
        }
        .onChange(of: sidebar.pendingFolderRenameId) { _, _ in
            consumePendingFolderRenameIfNeeded()
        }
        .onChange(of: appState.pageTreeEntries) { _, _ in refreshProjectedRows() }
        .onChange(of: appState.folders) { _, _ in refreshProjectedRows() }
        .onChange(of: appState.defaultFolderId) { _, _ in refreshProjectedRows() }
        .onChange(of: expanded) { _, _ in refreshProjectedRows() }
        .onChange(of: showsTrash) { _, _ in refreshProjectedRows() }
        .onChange(of: l10n.isEnglish) { _, _ in refreshProjectedRows() }
    }

    private var header: some View {
        let z = zoom
        let iconBox = round(26 * min(1.2, max(0.9, z)))
        let focusedFolder: Folder? = {
            if case .folder(let folderId) = focused {
                return appState.foldersById[folderId]
            }
            return nil
        }()
        return HStack(spacing: 6) {
            if showsTrash {
                Button {
                    commitActiveRenameIfNeeded()
                    showsTrash = false
                    if let openReference,
                       appState.pageTreeEntry(for: openReference)?.isDeleted == true {
                        if appState.selectedDestination == .recentlyDeleted {
                            appState.selectedDestination = .allNotes
                        }
                        if openReference.kind == .notes {
                            appState.selectedNoteId = nil
                            appState.selectedNoteIds.removeAll()
                        }
                        focused = nil
                    } else {
                        reveal(openReference)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12.5 * min(1.25, z), weight: .semibold))
                        .frame(width: iconBox, height: iconBox)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("返回页面", "Back to Pages"))
            }
            Text(showsTrash ? L10n.t("最近删除", "Recently Deleted") : L10n.t("笔记 / 页面", "Notes & Pages"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !showsTrash {
                Button {
                    createFolder(in: nil)
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 13.5 * min(1.25, z), weight: .medium))
                        .frame(width: iconBox, height: iconBox)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("新建文件夹  ⇧⌘N", "New Folder  ⇧⌘N"))
                .accessibilityLabel(L10n.t("新建文件夹", "New Folder"))

                Button {
                    commitActiveRenameIfNeeded()
                    focused = nil
                    appState.pageTreeCreationDestination = nil
                    appState.openBlockWorkspace()
                } label: {
                    Image(systemName: "house")
                        .font(.system(size: 13.5 * min(1.25, z), weight: .medium))
                        .frame(width: iconBox, height: iconBox)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("页面主页", "Pages Home"))
                .accessibilityLabel(L10n.t("页面主页", "Pages Home"))

                Menu {
                    if let focusedFolder {
                        Button(L10n.t("在“\(focusedFolder.name)”中新建子文件夹", "New Subfolder in \"\(focusedFolder.name)\""), systemImage: "folder.badge.plus") {
                            createFolder(in: focusedFolder.id)
                        }
                        Button(L10n.t("新建顶层文件夹", "New Top-Level Folder"), systemImage: "folder.badge.plus") {
                            createFolder(in: nil)
                        }
                    } else {
                        Button(L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus") {
                            createFolder(in: nil)
                        }
                    }
                    Menu(L10n.t("笔记筛选", "Notes Filters"), systemImage: "line.3.horizontal.decrease") {
                        Button(L10n.t("全部笔记", "All Notes")) {
                            commitActiveRenameIfNeeded()
                            appState.setExplorerScope(.all)
                        }
                        Button(L10n.t("快速笔记", "Quick Notes")) {
                            commitActiveRenameIfNeeded()
                            appState.setExplorerScope(.quick)
                        }
                        Button(L10n.t("锁定笔记", "Locked Notes")) {
                            commitActiveRenameIfNeeded()
                            appState.setExplorerScope(.locked)
                        }
                    }
                    Button(L10n.t("数据库", "Databases"), systemImage: "tablecells") {
                        commitActiveRenameIfNeeded()
                        appState.openWorkspaceStudio()
                    }
                    Button(L10n.t("最近删除", "Recently Deleted"), systemImage: "trash") {
                        commitActiveRenameIfNeeded()
                        showsTrash = true
                        focused = nil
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
                .workspacePointingHand()
                .help(L10n.t("页面选项", "Page Options"))
                .accessibilityLabel(L10n.t("页面选项", "Page Options"))
            }
        }
        .foregroundStyle(AppleNotesTheme.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in
            guard !showsTrash, let root = appState.defaultFolderId, let payload = items.first else { return false }
            return move(payload, to: .folder(root))
        }
    }

    private func createButton(_ kind: PageTreeKind, title: String) -> some View {
        let z = zoom
        return Button {
            create(kind, in: appState.pageTreeCreationDestination)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 10.5 * min(1.25, z), weight: .semibold))
                    .foregroundStyle(sidebar.accessibleAccentColor)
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
        .workspacePointingHand()
        .accessibilityLabel(title)
        .help(kind == .notes ? L10n.t("新建笔记  ⌘N", "New Note  ⌘N") : L10n.t("新建页面  ⌥⌘N", "New Page  ⌥⌘N"))
    }

    private var rootDropIndicator: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.to.line")
                .font(.system(size: 11.5, weight: .semibold))
            Text(L10n.t("拖放到此处移至顶层", "Drop here to move to top level"))
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(sidebar.accessibleAccentColor)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(sidebar.accentColor.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(sidebar.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        )
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func tree(_ rows: [Row]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { row in
                        libraryRow(rowWithLiveNoteMetadata(row))
                            .id(row.id)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .topLeading)

                if !showsTrash {
                    ZStack(alignment: .top) {
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 110)

                        if isRootBottomDropTargeted {
                            rootDropIndicator
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        commitActiveRenameIfNeeded()
                        focused = nil
                        appState.pageTreeCreationDestination = nil
                        treeFocused = true
                    }
                    .contextMenu {
                        Button(L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus") {
                            createFolder(in: nil)
                        }
                        Button(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil") {
                            create(.notes, in: appState.defaultFolderId.map(PageTreeDestination.folder))
                        }
                        Button(L10n.t("新建页面", "New Page"), systemImage: "doc.richtext") {
                            create(.notion, in: appState.defaultFolderId.map(PageTreeDestination.folder))
                        }
                    }
                    .dropDestination(for: String.self) { items, _ in
                        isRootBottomDropTargeted = false
                        clearDragState()
                        guard let root = appState.defaultFolderId, let payload = items.first else { return false }
                        return move(payload, to: .folder(root))
                    } isTargeted: { targeted in
                        if isRootBottomDropTargeted != targeted {
                            isRootBottomDropTargeted = targeted
                        }
                        if targeted {
                            activeDrop = nil
                            cancelDragAutoExpand()
                        }
                    }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($treeFocused)
            .onKeyPress(.upArrow) {
                guard renaming == nil else { return .ignored }
                moveFocus(-1, rows: rows)
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard renaming == nil else { return .ignored }
                moveFocus(1, rows: rows)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard renaming == nil else { return .ignored }
                unfold(rows: rows)
                return .handled
            }
            .onKeyPress(.leftArrow) {
                guard renaming == nil else { return .ignored }
                fold(rows: rows)
                return .handled
            }
            .onKeyPress(.return) {
                guard renaming == nil else { return .ignored }
                guard let current = rows.first(where: { $0.id == focused }) else { return .ignored }
                select(current)
                return .handled
            }
            .onKeyPress(keys: [.delete]) { press in
                guard renaming == nil, press.modifiers.contains(.command) else { return .ignored }
                return deleteSelectedOrFocusedItem() ? .handled : .ignored
            }
            .onChange(of: focused) { _, id in
                guard let id else { return }
                DispatchQueue.main.async {
                    guard focused == id, projectedRows.contains(where: { $0.id == id }) else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private func rowWithLiveNoteMetadata(_ row: Row) -> Row {
        guard case .page(let reference) = row.id, reference.kind == .notes,
              let note = appState.pageLibraryNoteMetadata(for: reference.id) else { return row }
        return Row(
            id: row.id, title: note.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : note.title,
            icon: note.isLocked ? "lock.doc" : row.icon,
            depth: row.depth, hasChildren: row.hasChildren
        )
    }

    private func libraryRow(_ row: Row) -> some View {
        let selected = row.id == selectedItem
        let z = zoom
        let rowHeight = round(30 * min(1.3, max(0.86, z)))
        let rowMinHeight = rowHeight + 1
        let chevronW = round(16 * min(1.2, max(0.88, z)))
        let indentStep = round(14 * min(1.2, max(0.88, z)))
        let leadingIndent = CGFloat(min(row.depth, 8)) * indentStep + 3
        let isFolderRow: Bool = {
            if case .folder = row.id { return true }
            return false
        }()
        let dropPlacement = activeDrop?.rowId == row.id ? activeDrop?.placement : nil
        let isInsideTargeted = (dropPlacement == .inside)

        let rowBody = PageLibraryHoverRowContainer(isSelected: selected, showsQuickAdd: !showsTrash && renaming != row.id) { isHovered in
            let hasTrailingAccessory = isInsideTargeted
                || (!showsTrash && renaming != row.id && (isHovered || selected))
                || (showsTrash && !isFolderRow)
            HStack(spacing: 0) {
                if renaming == row.id {
                    HStack(spacing: 3) {
                        if row.hasChildren {
                            Button {
                                commitActiveRenameIfNeeded()
                                toggle(row.id)
                                treeFocused = true
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9 * min(1.25, z), weight: .bold))
                                    .foregroundStyle(AppleNotesTheme.secondaryText)
                                    .rotationEffect(.degrees(expanded.contains(row.id) ? 90 : 0))
                                    .frame(width: chevronW, height: rowHeight)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                            .accessibilityLabel(expanded.contains(row.id) ? L10n.t("折叠 \(row.displayTitle)", "Collapse \(row.displayTitle)") : L10n.t("展开 \(row.displayTitle)", "Expand \(row.displayTitle)"))
                        } else {
                            Color.clear.frame(width: chevronW, height: 1)
                        }
                        HStack(spacing: 8) {
                            rowIcon(row)
                            AexusStyledInlineRenameField(
                                initialText: row.title,
                                placeholder: isFolderRow ? L10n.t("文件夹名称", "Folder Name") : L10n.t("名称", "Name"),
                                fontSize: 13.5 * z,
                                fontWeight: .medium,
                                accentColor: sidebar.accentColor,
                                fillColor: AppleNotesTheme.editorBackground,
                                height: max(20, rowHeight - 6),
                                onCommit: { newName, restoreTreeFocus in
                                    commitRename(row, newTitle: newName, restoreTreeFocus: restoreTreeFocus)
                                },
                                onCancel: { restoreTreeFocus in
                                    cancelRename(restoreTreeFocus: restoreTreeFocus)
                                }
                            )
                            .id(row.id)
                        }
                        .frame(height: rowHeight)
                    }
                    .padding(.leading, leadingIndent)
                    .padding(.trailing, 5)
                } else {
                    if row.hasChildren {
                        Button {
                            commitActiveRenameIfNeeded()
                            toggle(row.id)
                            treeFocused = true
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9 * min(1.25, z), weight: .bold))
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                                .rotationEffect(.degrees(expanded.contains(row.id) ? 90 : 0))
                                .frame(width: chevronW, height: rowMinHeight)
                                .padding(.leading, leadingIndent)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .accessibilityLabel(expanded.contains(row.id) ? L10n.t("折叠 \(row.displayTitle)", "Collapse \(row.displayTitle)") : L10n.t("展开 \(row.displayTitle)", "Expand \(row.displayTitle)"))
                    }
                    Button {
                        select(row)
                    } label: {
                        HStack(spacing: 8) {
                            rowIcon(row)
                            Text(row.displayTitle)
                                .font(AppleNotesTheme.sidebarRowFont(scale: z, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, row.hasChildren ? 3 : (leadingIndent + chevronW + 3))
                        .padding(.trailing, hasTrailingAccessory ? 4 : 5)
                        .frame(maxWidth: .infinity, minHeight: rowMinHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.99, cornerRadius: 5, showHoverBackground: false))
                    .workspacePointingHand()
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(row.hasChildren
                          ? L10n.t("\(row.displayTitle)（点击展开/折叠）", "\(row.displayTitle) (Click to expand/collapse)")
                          : row.displayTitle)
                }
                if isInsideTargeted {
                    Text(isFolderRow ? L10n.t("移入文件夹", "Move into folder") : L10n.t("放入子页", "Nest as subpage"))
                        .font(.system(size: 10 * min(1.15, z), weight: .semibold))
                        .foregroundStyle(sidebar.accessibleAccentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(sidebar.accentColor.opacity(0.16), in: Capsule())
                        .fixedSize()
                        .padding(.trailing, 5)
                } else if !showsTrash, renaming != row.id, (isHovered || selected) {
                    HStack(spacing: 2) {
                        rowMoreMenuButton(for: row, z: z)
                        quickAddSubpageMenu(for: row, rowHeight: rowHeight, z: z)
                    }
                    .padding(.trailing, 5)
                    .transition(.opacity)
                }
                if showsTrash, case .page(let reference) = row.id {
                    Button {
                        appState.restorePage(reference)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11.5 * min(1.25, z), weight: .semibold))
                            .frame(width: rowHeight, height: rowHeight)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                    .workspacePointingHand()
                    .help(L10n.t("恢复 \(row.displayTitle)", "Restore \(row.displayTitle)"))
                    .accessibilityLabel(L10n.t("恢复 \(row.displayTitle)", "Restore \(row.displayTitle)"))
                    .padding(.trailing, 5)
                }
            }
            .foregroundStyle(selected ? sidebar.accessibleAccentColor : AppleNotesTheme.primaryText)
            .frame(minHeight: rowMinHeight)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                    isInsideTargeted ? sidebar.accentColor.opacity(0.18) :
                        selected ? sidebar.accentColor.opacity(0.12) :
                        isHovered ? AppleNotesTheme.hoverSurface : .clear
                )
            }
            .overlay {
                if isInsideTargeted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(sidebar.accentColor.opacity(0.85), lineWidth: 1.25)
                        .allowsHitTesting(false)
                } else if !selected, treeFocused, focused == row.id {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(AppleNotesTheme.secondaryText.opacity(0.45))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if dropPlacement == .before {
                    notionInsertionIndicator(depth: row.depth, indentStep: indentStep)
                }
            }
            .overlay(alignment: .bottom) {
                if dropPlacement == .after {
                    notionInsertionIndicator(depth: row.depth, indentStep: indentStep)
                }
            }
        }
        .contextMenu { rowMenu(row) }

        return Group {
            if !showsTrash && renaming != row.id {
                rowBody
                    .draggable(dragPayload(for: row.id)) {
                        dragPreview(for: row, z: z)
                    }
                    .onDrop(
                        of: [UTType.utf8PlainText],
                        delegate: PageLibraryRowDropDelegate(
                            row: row,
                            rowHeight: rowHeight + 1,
                            isFolder: isFolderRow,
                            onTargetChanged: { placement in
                                handleRowDragHover(row: row, placement: placement)
                            },
                            onDropPayload: { payload, placement in
                                handleRowDrop(payload: payload, onto: row, placement: placement)
                            }
                        )
                    )
            } else {
                rowBody
            }
        }
    }

    private func notionInsertionIndicator(depth: Int, indentStep: CGFloat) -> some View {
        HStack(spacing: 0) {
            Circle()
                .strokeBorder(sidebar.accentColor, lineWidth: 1.6)
                .background(Circle().fill(AppleNotesTheme.sidebarBackground))
                .frame(width: 6, height: 6)
            Rectangle()
                .fill(sidebar.accentColor)
                .frame(height: 2)
        }
        .padding(.leading, CGFloat(min(depth, 8)) * indentStep + 18)
        .padding(.trailing, 6)
        .allowsHitTesting(false)
    }

    private func dragPreview(for row: Row, z: CGFloat) -> some View {
        HStack(spacing: 6) {
            rowIcon(row)
            Text(row.displayTitle)
                .font(AppleNotesTheme.sidebarRowFont(scale: min(1.05, z), weight: .medium))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.editorBackground.opacity(0.96), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(sidebar.accentColor.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
    }

    @ViewBuilder
    private func rowMoreMenuButton(for row: Row, z: CGFloat) -> some View {
        let btnSize = round(21 * min(1.2, max(0.88, z)))
        Menu {
            rowMenu(row)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 10.5 * min(1.2, z), weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .frame(width: btnSize, height: btnSize)
                .background(AppleNotesTheme.primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(AppleNotesTheme.secondaryText)
        .fixedSize()
        .workspacePointingHand()
        .help(L10n.t("更多操作（重命名、添加子页、复制、移动、删除）", "More actions (Rename, Add subpage, Duplicate, Move, Delete)"))
        .accessibilityLabel(L10n.t("\(row.displayTitle) 更多操作", "More actions for \(row.displayTitle)"))
    }

    @ViewBuilder
    private func quickAddSubpageMenu(for row: Row, rowHeight: CGFloat, z: CGFloat) -> some View {
        let btnSize = round(21 * min(1.2, max(0.88, z)))
        Menu {
            switch row.id {
            case .folder(let id):
                Button(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil") {
                    expanded.insert(row.id)
                    create(.notes, in: .folder(id))
                }
                Button(L10n.t("新建页面", "New Page"), systemImage: "doc.richtext") {
                    expanded.insert(row.id)
                    create(.notion, in: .folder(id))
                }
                Divider()
                Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") {
                    createFolder(in: id)
                }
            case .page(let reference):
                Button(L10n.t("新建子笔记", "New Sub-note"), systemImage: "square.and.pencil") {
                    expanded.insert(row.id)
                    create(.notes, in: .page(reference))
                }
                Button(L10n.t("新建子页面", "New Subpage"), systemImage: "doc.richtext") {
                    expanded.insert(row.id)
                    create(.notion, in: .page(reference))
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 10.5 * min(1.2, z), weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .frame(width: btnSize, height: btnSize)
                .background(AppleNotesTheme.primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(AppleNotesTheme.secondaryText)
        .fixedSize()
        .workspacePointingHand()
        .help(L10n.t("在“\(row.displayTitle)”下新建子页面", "Create subpage under \"\(row.displayTitle)\""))
        .accessibilityLabel(L10n.t("在 \(row.displayTitle) 下新建子页面", "Create subpage under \(row.displayTitle)"))
    }

    @ViewBuilder
    private func rowIcon(_ row: Row) -> some View {
        let z = zoom
        let iconSize = 14 * min(1.3, z)
        let boxWidth = round(17 * min(1.25, max(0.88, z)))
        let trimmed = row.icon.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSymbol: String = {
            switch row.id {
            case .folder: return "folder"
            case .page: return "doc.text"
            }
        }()
        let iconTint = row.id.isNotes ? sidebar.accessibleAccentColor : AppleNotesTheme.secondaryText
        if trimmed.isEmpty {
            Image(systemName: fallbackSymbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(iconTint)
                .frame(width: boxWidth)
        } else if trimmed.contains(".") || trimmed.allSatisfy(\.isASCII) {
            let resolvedSymbol = AexusSymbolCache.isValid(trimmed)
                ? trimmed
                : fallbackSymbol
            Image(systemName: resolvedSymbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(iconTint)
                .frame(width: boxWidth)
        } else {
            Text(trimmed).font(.system(size: iconSize)).frame(width: boxWidth)
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: Row) -> some View {
        if showsTrash {
            if case .page(let reference) = row.id {
                Button(L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward") { appState.restorePage(reference) }
            }
        } else {
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { startRename(row) }
            switch row.id {
            case .folder(let id):
                Button(L10n.t("打开文件夹主页", "Open Folder Home"), systemImage: "folder") {
                    commitActiveRenameIfNeeded()
                    expanded.insert(row.id)
                    appState.openPageDestination(.folder(id))
                }
                if let folder = appState.foldersById[id],
                   folder.parentId != nil && folder.parentId != appState.defaultFolderId {
                    Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") {
                        commitActiveRenameIfNeeded()
                        appState.moveFolder(id: id, newParentId: nil)
                    }
                }
                Divider()
                Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") { createFolder(in: id) }
                Button(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil") {
                    expanded.insert(row.id)
                    create(.notes, in: row.destination)
                }
                Button(L10n.t("新建页面", "New Page"), systemImage: "doc.richtext") {
                    expanded.insert(row.id)
                    create(.notion, in: row.destination)
                }
                Divider()
                Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) {
                    deleteItem(row.id)
                }
            case .page(let reference):
                Button(L10n.t("新建子笔记", "New Sub-note"), systemImage: "square.and.pencil") {
                    expanded.insert(row.id)
                    create(.notes, in: row.destination)
                }
                Button(L10n.t("新建子页面", "New Subpage"), systemImage: "doc.richtext") {
                    expanded.insert(row.id)
                    create(.notion, in: row.destination)
                }
                Button(row.hasChildren ? L10n.t("复制页面及子页", "Duplicate Page & Subpages") : L10n.t("复制页面", "Duplicate Page"), systemImage: "plus.square.on.square") {
                    commitActiveRenameIfNeeded()
                    appState.duplicatePageTree(reference)
                }
                .disabled(reference.kind == .notes && appState.pageLibraryNoteMetadata(for: reference.id)?.isLocked == true)
                Menu(L10n.t("移动到", "Move to"), systemImage: "arrow.right.circle") {
                    if let rootId = appState.defaultFolderId {
                        Button(L10n.t("顶层", "Top Level")) { moveFromMenu(reference, to: .folder(rootId)) }
                    }
                    ForEach(appState.folders.filter { $0.id != appState.defaultFolderId }) { folder in
                        Button(folder.name) { moveFromMenu(reference, to: .folder(folder.id)) }
                    }
                    let excluded = pageSubtreeReferences(of: reference)
                    let candidates = appState.pageTreeEntries.filter { !$0.isDeleted && !excluded.contains($0.reference) }
                    if !candidates.isEmpty {
                        Menu(L10n.t("放入页面", "Nest inside Page")) {
                            let titleCounts = candidates.reduce(into: [String: Int]()) { counts, candidate in
                                counts[moveDestinationTitle(candidate), default: 0] += 1
                            }
                            ForEach(candidates) { candidate in
                                Button(moveDestinationTitle(candidate, titleCounts: titleCounts)) {
                                    moveFromMenu(reference, to: .page(candidate.reference))
                                }
                            }
                        }
                    }
                }
                Divider()
                Button(L10n.t("移到最近删除", "Move to Recently Deleted"), systemImage: "trash", role: .destructive) {
                    deleteItem(row.id)
                }
            }
        }
    }

    private func pageSubtreeReferences(of root: PageTreeReference) -> Set<PageTreeReference> {
        let childrenByParent = Dictionary(grouping: appState.pageTreeEntries.filter { !$0.isDeleted }, by: \.parent)
        var visited: Set<PageTreeReference> = [root]
        var stack: [PageTreeReference] = [root]
        while let current = stack.popLast() {
            for child in childrenByParent[current, default: []] where visited.insert(child.reference).inserted {
                stack.append(child.reference)
            }
        }
        return visited
    }

    private func moveDestinationTitle(_ entry: PageTreeEntry, titleCounts: [String: Int] = [:]) -> String {
        let title = entry.title.isEmpty
            ? L10n.t("无标题页面", "Untitled Page")
            : LaTeXDisplayFormatter.formatForDisplay(entry.title)
        guard titleCounts[title, default: 0] > 1 else { return title }
        let ancestors = appState.pageBreadcrumbs(for: entry.reference).dropLast().map {
            LaTeXDisplayFormatter.formatForDisplay($0.title)
        }
        let location = ancestors.isEmpty ? L10n.t("顶层", "Top Level") : ancestors.joined(separator: " / ")
        return "\(title) · \(location)"
    }

    private func moveFromMenu(_ reference: PageTreeReference, to destination: PageTreeDestination) {
        guard appState.movePage(reference, to: destination) else { return }
        if case .page(let parent) = destination { expanded.insert(.page(parent)) }
        reveal(openReference)
    }

    private func visibleRows() -> [Row] {
        let entries = appState.pageTreeEntries.filter { $0.isDeleted == showsTrash }
        let pagesByParent = Dictionary(grouping: entries, by: \.parent)
        let rootPagesByFolder = Dictionary(grouping: pagesByParent[nil, default: []], by: \.folderId)
        let root = appState.defaultFolderId
        let folders = appState.folders.filter { $0.id != root }
        let validFolderIds = Set(folders.map(\.id))
        let foldersByParent = Dictionary(grouping: folders, by: { folder -> UUID? in
            guard let parentId = folder.parentId, parentId != root, validFolderIds.contains(parentId) else {
                return nil
            }
            return parentId
        })
        var rows: [Row] = []
        var visitedPages: Set<PageTreeReference> = []
        var visitedFolders: Set<UUID> = []
        func appendPage(_ page: PageTreeEntry, depth: Int) {
            guard visitedPages.insert(page.reference).inserted else { return }
            let children = pagesByParent[page.reference, default: []]
            let rowId = ItemID.page(page.reference)
            rows.append(Row(id: rowId, title: page.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : page.title,
                            icon: page.icon,
                            depth: depth, hasChildren: !children.isEmpty))
            if expanded.contains(rowId) || showsTrash {
                children.forEach { appendPage($0, depth: depth + 1) }
            }
        }
        func appendFolder(_ folder: Folder, depth: Int) {
            guard visitedFolders.insert(folder.id).inserted else { return }
            let rowId = ItemID.folder(folder.id)
            let childFolders = foldersByParent[folder.id, default: []]
            let childPages = rootPagesByFolder[folder.id, default: []]
            rows.append(Row(id: rowId, title: folder.name, icon: folder.icon, depth: depth,
                            hasChildren: !childFolders.isEmpty || !childPages.isEmpty))
            if expanded.contains(rowId) {
                childFolders.forEach { appendFolder($0, depth: depth + 1) }
                childPages.forEach { appendPage($0, depth: depth + 1) }
            }
        }
        if showsTrash {
            pagesByParent[nil, default: []].forEach { appendPage($0, depth: 0) }
        } else {
            foldersByParent[nil, default: []].forEach { appendFolder($0, depth: 0) }
            if let root {
                rootPagesByFolder[root, default: []].forEach { appendPage($0, depth: 0) }
            }
        }
        return rows
    }

    private func refreshProjectedRows() {
        let updated = visibleRows()
        projectedRows = updated
        if let activeRenaming = renaming, !updated.contains(where: { $0.id == activeRenaming }) {
            renaming = nil
        }
    }

    private func select(_ row: Row, toggleChildren: Bool = true) {
        commitActiveRenameIfNeeded()
        if let keyWindow = NSApp.keyWindow, keyWindow.firstResponder is NSTextView {
            keyWindow.makeFirstResponder(nil)
        }
        focused = row.id
        treeFocused = true
        if showsTrash {
            if case .page(let reference) = row.id, reference.kind == .notes {
                appState.openPage(reference)
            }
            return
        }
        switch row.id {
        case .folder(let id):
            SidebarTreeDisclosureEngine.applyRowSelection(
                itemId: row.id,
                hasChildren: row.hasChildren,
                willChangeOpenSelection: false,
                toggleChildren: toggleChildren,
                expanded: &expanded,
                suppressedSelfExpand: &suppressSelfExpandForItem
            )
            appState.pageTreeCreationDestination = .folder(id)
        case .page(let reference):
            let willChangeOpenReference = (openReference != reference)
            SidebarTreeDisclosureEngine.applyRowSelection(
                itemId: row.id,
                hasChildren: row.hasChildren,
                willChangeOpenSelection: willChangeOpenReference,
                toggleChildren: toggleChildren,
                expanded: &expanded,
                suppressedSelfExpand: &suppressSelfExpandForItem
            )
            if let page = appState.pageTreeEntry(for: reference) {
                appState.pageTreeCreationDestination = page.parent.map(PageTreeDestination.page) ?? .folder(page.folderId)
            }
            appState.openPage(reference)
        }
    }

    private func canDeleteSelectedOrFocusedItem() -> Bool {
        guard renaming == nil else { return false }
        guard let target = selectedItem ?? focused else { return false }
        guard projectedRows.contains(where: { $0.id == target }) else { return false }
        if showsTrash {
            if case .page = target { return true }
            return false
        }
        switch target {
        case .page:
            return true
        case .folder(let id):
            return id != appState.defaultFolderId && appState.folders.contains(where: { $0.id == id })
        }
    }

    @discardableResult
    private func deleteSelectedOrFocusedItem() -> Bool {
        guard canDeleteSelectedOrFocusedItem(),
              let target = selectedItem ?? focused else {
            return false
        }
        return deleteItem(target)
    }

    @discardableResult
    private func deleteItem(_ target: ItemID) -> Bool {
        commitActiveRenameIfNeeded()
        guard projectedRows.contains(where: { $0.id == target }) else {
            return false
        }
        let orderedIds = projectedRows.map(\.id)

        if showsTrash {
            guard case .page(let reference) = target else { return false }
            appState.permanentlyDeletePage(reference)
            appState.showToast(L10n.t("已永久删除页面", "Page permanently deleted"), icon: "trash.fill")
        } else {
            switch target {
            case .page(let reference):
                appState.trashPage(reference)
                appState.showToast(L10n.t("已移至最近删除", "Moved to Recently Deleted"), icon: "trash")
            case .folder(let id):
                appState.deleteFolder(id: id)
            }
        }

        let updatedRows = visibleRows()
        projectedRows = updatedRows
        let survivingIds = Set(updatedRows.map(\.id))
        let removedIds = Set(orderedIds).subtracting(survivingIds)
        let nextItemId = SidebarDeletionSelection.nextItemAfterDeleting(
            orderedIds: orderedIds,
            deleting: removedIds,
            anchorId: target
        )
        if let nextItemId, let nextRow = updatedRows.first(where: { $0.id == nextItemId }) {
            switch nextRow.id {
            case .folder(let folderId):
                focused = nextRow.id
                treeFocused = true
                appState.pageTreeCreationDestination = .folder(folderId)
            case .page:
                select(nextRow, toggleChildren: false)
            }
        } else {
            focused = nil
            appState.pageTreeCreationDestination = nil
            if let keyWindow = NSApp.keyWindow, keyWindow.firstResponder is NSTextView {
                keyWindow.makeFirstResponder(nil)
            }
        }
        return true
    }

    private func reveal(_ reference: PageTreeReference?) {
        guard !showsTrash, let reference, let entry = appState.pageTreeEntry(for: reference), !entry.isDeleted else {
            suppressSelfExpandForItem = nil
            return
        }
        focused = .page(reference)
        appState.pageTreeCreationDestination = entry.parent.map(PageTreeDestination.page) ?? .folder(entry.folderId)

        let hasChildren = appState.pageTreeEntries.contains(where: { $0.parent == reference && !$0.isDeleted })
        var ancestorIds: [ItemID] = []
        var visitedPages: Set<PageTreeReference> = [reference]
        var page = entry.parent
        while let id = page, visitedPages.insert(id).inserted {
            ancestorIds.append(.page(id))
            page = appState.pageTreeEntry(for: id)?.parent
        }
        let folders = sidebar.snapshot.foldersById
        var folder: UUID? = entry.folderId
        var visitedFolders: Set<UUID> = []
        while let current = folder, visitedFolders.insert(current).inserted {
            ancestorIds.append(.folder(current))
            folder = folders[current]?.parentId
        }
        SidebarTreeDisclosureEngine.applyReveal(
            itemId: .page(reference),
            hasChildren: hasChildren,
            ancestorIds: ancestorIds,
            expanded: &expanded,
            suppressedSelfExpand: &suppressSelfExpandForItem
        )
    }

    private func revealFolder(_ id: UUID) {
        focused = .folder(id)
        expandFolderAncestors(startingAt: id)
    }

    private func expandFolderAncestors(startingAt id: UUID) {
        let folders = sidebar.snapshot.foldersById
        var folder: UUID? = id
        var visited: Set<UUID> = []
        while let current = folder, visited.insert(current).inserted {
            expanded.insert(.folder(current))
            folder = folders[current]?.parentId
        }
    }

    private func create(_ kind: PageTreeKind, in destination: PageTreeDestination?) {
        commitActiveRenameIfNeeded()
        guard let reference = appState.createPage(kind, in: destination) else { return }
        reveal(reference)
    }

    private func createFolder(in parent: UUID?) {
        commitActiveRenameIfNeeded()
        if let parent { expanded.insert(.folder(parent)) }
        guard let folder = appState.createFolder(name: L10n.t("未命名文件夹", "Untitled Folder"), parentId: parent, showToast: false) else { return }
        beginInlineRename(forFolderId: folder.id)
    }

    private func beginInlineRename(forFolderId folderId: UUID) {
        showsTrash = false
        if let parentId = appState.foldersById[folderId]?.parentId, parentId != appState.defaultFolderId {
            expandFolderAncestors(startingAt: parentId)
        }
        projectedRows = visibleRows()
        let itemId = ItemID.folder(folderId)
        appState.pageTreeCreationDestination = .folder(folderId)
        focused = itemId
        renaming = itemId
    }

    private func consumePendingFolderRenameIfNeeded() {
        guard let folderId = sidebar.pendingFolderRenameId else { return }
        sidebar.pendingFolderRenameId = nil
        guard appState.foldersById[folderId] != nil else { return }
        commitActiveRenameIfNeeded()
        beginInlineRename(forFolderId: folderId)
    }

    private func startRename(_ row: Row) {
        commitActiveRenameIfNeeded()
        focused = row.id
        renaming = row.id
    }

    private func commitActiveRenameIfNeeded() {
        guard renaming != nil else { return }
        for window in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) + NSApp.windows {
            if let textView = window.firstResponder as? NSTextView,
               textView.isFieldEditor {
                window.makeFirstResponder(nil)
                break
            }
        }
        if renaming != nil {
            renaming = nil
        }
    }

    private func commitRename(_ row: Row, newTitle: String, restoreTreeFocus: Bool) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if renaming == row.id {
            renaming = nil
        }
        if restoreTreeFocus {
            treeFocused = true
        }
        guard !title.isEmpty, title != row.title else { return }
        switch row.id {
        case .folder(let id):
            appState.renameFolder(id: id, newName: title)
        case .page(let reference):
            if reference.kind == .notes {
                appState.renameNoteForDiagram(noteId: reference.id, newTitle: title)
            } else {
                appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
                appState.blockWorkspaceStore.renamePage(id: reference.id, newTitle: title)
            }
        }
    }

    private func cancelRename(restoreTreeFocus: Bool) {
        renaming = nil
        if restoreTreeFocus {
            treeFocused = true
        }
    }

    private func toggle(_ id: ItemID) {
        SidebarTreeDisclosureEngine.toggleExplicitly(id, expanded: &expanded)
    }

    private func moveFocus(_ offset: Int, rows: [Row]) {
        guard !rows.isEmpty else { return }
        guard let index = rows.firstIndex(where: { $0.id == focused }) else {
            focused = offset > 0 ? rows.first?.id : rows.last?.id
            return
        }
        focused = rows[min(max(index + offset, 0), rows.count - 1)].id
    }

    private func unfold(rows: [Row]) {
        guard let index = rows.firstIndex(where: { $0.id == focused }), rows[index].hasChildren else { return }
        if expanded.contains(rows[index].id) && rows.indices.contains(index + 1) {
            focused = rows[index + 1].id
        } else {
            expanded.insert(rows[index].id)
        }
    }

    private func fold(rows: [Row]) {
        guard let index = rows.firstIndex(where: { $0.id == focused }) else { return }
        if rows[index].hasChildren, expanded.remove(rows[index].id) != nil { return }
        let depth = rows[index].depth
        focused = rows[..<index].last(where: { $0.depth < depth })?.id ?? focused
    }

    private func dragPayload(for id: ItemID) -> String {
        switch id {
        case .folder(let id): "aexus-folder:\(id.uuidString)"
        case .page(let ref): "aexus-page:\(ref.kind.rawValue):\(ref.id.uuidString)"
        }
    }

    private func handleRowDragHover(row: Row, placement: DropPlacement?) {
        if let placement {
            let next = ActiveDropTarget(rowId: row.id, placement: placement)
            if activeDrop != next {
                activeDrop = next
                isRootBottomDropTargeted = false
                cancelDragAutoExpand()
                if placement == .inside && row.hasChildren && !expanded.contains(row.id) {
                    let rowId = row.id
                    let work = DispatchWorkItem {
                        guard activeDrop?.rowId == rowId && activeDrop?.placement == .inside else { return }
                        expanded.insert(rowId)
                    }
                    dragAutoExpandWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
                }
            }
        } else {
            if activeDrop?.rowId == row.id {
                activeDrop = nil
                cancelDragAutoExpand()
            }
        }
    }

    private func cancelDragAutoExpand() {
        dragAutoExpandWorkItem?.cancel()
        dragAutoExpandWorkItem = nil
    }

    private func clearDragState() {
        activeDrop = nil
        isRootBottomDropTargeted = false
        cancelDragAutoExpand()
    }

    @discardableResult
    private func handleRowDrop(payload: String, onto row: Row, placement: DropPlacement) -> Bool {
        defer { clearDragState() }
        guard !showsTrash else { return false }
        switch placement {
        case .inside:
            return move(payload, onto: row)
        case .before, .after:
            guard case .page(let sibling) = row.id,
                  let reference = draggedPage(from: payload),
                  reference != sibling else {
                return move(payload, onto: row)
            }
            let pos: PageTreeSiblingPosition = (placement == .before) ? .before : .after
            guard appState.movePage(reference, beside: sibling, position: pos) else { return false }
            reveal(reference)
            return true
        }
    }

    private func move(_ payload: String, onto row: Row) -> Bool {
        guard move(payload, to: row.destination) else { return false }
        expanded.insert(row.id)
        return true
    }

    private func move(_ payload: String, to destination: PageTreeDestination) -> Bool {
        defer { clearDragState() }
        if let reference = draggedPage(from: payload) {
            guard destination != .page(reference), appState.movePage(reference, to: destination) else { return false }
            if case .page(let parent) = destination {
                expanded.insert(.page(parent))
            } else if case .folder(let folderId) = destination {
                expanded.insert(.folder(folderId))
            }
            reveal(reference)
            return true
        }
        let parts = payload.split(separator: ":")
        if parts.count == 2, parts[0] == "aexus-folder", let id = UUID(uuidString: String(parts[1])),
           case .folder(let target) = destination, target != id,
           !appState.isFolder(target, descendantOf: id) {
            appState.moveFolder(id: id, newParentId: target == appState.defaultFolderId ? nil : target)
            expanded.insert(.folder(target))
            return true
        }
        return false
    }

    private func draggedPage(from payload: String) -> PageTreeReference? {
        let parts = payload.split(separator: ":")
        guard parts.count == 3, parts[0] == "aexus-page",
              let kind = PageTreeKind(rawValue: String(parts[1])), let id = UUID(uuidString: String(parts[2])) else { return nil }
        return .init(kind: kind, id: id)
    }

    private struct PageLibraryRowDropDelegate: DropDelegate {
        let row: Row
        let rowHeight: CGFloat
        let isFolder: Bool
        let onTargetChanged: (DropPlacement?) -> Void
        let onDropPayload: (String, DropPlacement) -> Bool

        private func placement(for info: DropInfo) -> DropPlacement {
            if isFolder { return .inside }
            let ratio = info.location.y / max(1, rowHeight)
            if ratio < 0.25 { return .before }
            if ratio > 0.75 { return .after }
            return .inside
        }

        func dropEntered(info: DropInfo) {
            onTargetChanged(placement(for: info))
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            onTargetChanged(placement(for: info))
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) {
            onTargetChanged(nil)
        }

        func performDrop(info: DropInfo) -> Bool {
            let resolvedPlacement = placement(for: info)
            let providers = info.itemProviders(for: [UTType.utf8PlainText])
            guard let provider = providers.first else {
                onTargetChanged(nil)
                return false
            }
            provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                let payload: String?
                if let data = item as? Data {
                    payload = String(data: data, encoding: .utf8)
                } else if let str = item as? String {
                    payload = str
                } else if let nsStr = item as? NSString {
                    payload = nsStr as String
                } else {
                    payload = nil
                }
                DispatchQueue.main.async {
                    if let payload {
                        _ = onDropPayload(payload, resolvedPlacement)
                    } else {
                        onTargetChanged(nil)
                    }
                }
            }
            return true
        }
    }
}

private struct PageLibraryHoverRowContainer<Content: View>: View {
    let isSelected: Bool
    let showsQuickAdd: Bool
    @ViewBuilder let content: (Bool) -> Content
    @State private var isHovered = false

    var body: some View {
        content(isHovered)
            .onHover { hovering in
                if isHovered != hovering {
                    isHovered = hovering
                }
            }
    }
}

