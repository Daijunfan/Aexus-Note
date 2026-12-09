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

    @State private var expanded: Set<ItemID> = []; @State private var suppressSelfExpandForItem: ItemID?
    @State private var focused: ItemID?; @State private var renaming: ItemID?; @State private var showsTrash = false
    @State private var projectedRows: [Row] = []; @State private var activeDrop: ActiveDropTarget?
    @State private var isRootBottomDropTargeted = false; @State private var dragAutoExpandWorkItem: DispatchWorkItem?
    @State private var openMoreMenuRowId: ItemID? = nil; @State private var openQuickAddRowId: ItemID? = nil
    @State private var commandDeleteOwnerId = UUID()
    @FocusState private var treeFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum DropPlacement: Equatable { case before, inside, after }
    private struct ActiveDropTarget: Equatable { let rowId: ItemID; let placement: DropPlacement }

    init(appState: AppState) {
        self.appState = appState
        _sidebar = ObservedObject(wrappedValue: appState.sidebarStore)
        _workspace = ObservedObject(wrappedValue: appState.blockWorkspaceStore)
        _pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
        _noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    private enum ItemID: Hashable {
        case folder(UUID); case page(PageTreeReference)
        var isNotes: Bool { if case .page(let r) = self { return r.kind == .notes }; return false }
        var isFolder: Bool { if case .folder = self { return true }; return false }
    }

    private struct Row: Identifiable {
        let id: ItemID; let title: String; let icon: String; let depth: Int; let hasChildren: Bool
        var displayTitle: String { LaTeXDisplayFormatter.formatForDisplay(title) }
        var destination: PageTreeDestination { switch id { case .folder(let id): .folder(id); case .page(let ref): .page(ref) } }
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
        return (sidebar.centerMode == .blockWorkspace && workspace.activeSurface == .home) ? appState.pageLibraryFolderId.map(ItemID.folder) : nil
    }
    private var zoom: CGFloat { sidebar.uiZoomScale }

    var body: some View {
        let z = zoom
        VStack(spacing: 0) {
            header
            if !showsTrash {
                HStack(spacing: 8) {
                    createButton(.notes, title: L10n.t("新建笔记", "New Note"))
                    createButton(.notion, title: L10n.t("新建页面", "New Page"))
                }
                .padding(.horizontal, 14).padding(.bottom, round(11 * min(1.2, z)))
            }
            HairlineDivider(axis: .horizontal)
            if projectedRows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(showsTrash ? L10n.t("没有最近删除的页面", "No recently deleted pages") : L10n.t("从一张空白页开始", "Start with a blank page"))
                        .font(.system(size: 13 * z, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
                    if !showsTrash {
                        Text(L10n.t("新建笔记或块页面。", "Create a new Note or Block Page."))
                            .font(.system(size: 12 * z)).foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                Spacer(minLength: 0)
            } else {
                tree(projectedRows)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            if let folderId = appState.pageLibraryFolderId, sidebar.centerMode == .blockWorkspace, workspace.activeSurface == .home { revealFolder(folderId) }
            else { reveal(openReference) }
            refreshProjectedRows(); consumePendingFolderRenameIfNeeded()
            sidebar.pageLibraryCommandDeleteOwnerId = commandDeleteOwnerId
            sidebar.canHandlePageLibraryCommandDelete = { [self] in canDeleteSelectedOrFocusedItem() }
            sidebar.canPermanentlyDeletePageLibraryItem = { [self] in showsTrash && canDeleteSelectedOrFocusedItem() }
            sidebar.pageLibraryCommandDeleteHandler = { [self] in deleteSelectedOrFocusedItem() }
        }
        .onDisappear {
            commitActiveRenameIfNeeded()
            if sidebar.pageLibraryCommandDeleteOwnerId == commandDeleteOwnerId {
                sidebar.pageLibraryCommandDeleteOwnerId = nil
                sidebar.canHandlePageLibraryCommandDelete = nil
                sidebar.canPermanentlyDeletePageLibraryItem = nil
                sidebar.pageLibraryCommandDeleteHandler = nil
            }
        }
        .onChange(of: openReference) { _, ref in
            if let ref {
                if showsTrash, appState.pageTreeEntry(for: ref)?.isDeleted == false { showsTrash = false }
                reveal(ref)
            } else {
                suppressSelfExpandForItem = nil
                if !showsTrash, sidebar.centerMode == .blockWorkspace, workspace.activeSurface == .home, appState.pageLibraryFolderId == nil { focused = nil }
            }
        }
        .onChange(of: appState.pageLibraryFolderId) { _, id in if !showsTrash, let id { revealFolder(id) } }
        .onChange(of: sidebar.pendingFolderRenameId) { _, _ in consumePendingFolderRenameIfNeeded() }
        .onChange(of: appState.pageTreeEntries) { _, _ in refreshProjectedRows() }
        .onChange(of: appState.folders) { _, _ in refreshProjectedRows() }
        .onChange(of: appState.defaultFolderId) { _, _ in refreshProjectedRows() }
        .onChange(of: expanded) { _, _ in refreshProjectedRows() }
        .onChange(of: showsTrash) { _, _ in refreshProjectedRows() }
        .onChange(of: AexusLocalization.shared.isEnglish) { _, _ in refreshProjectedRows() }
    }

    private func headerIconButton(_ systemName: String, fontSize: CGFloat, weight: Font.Weight = .medium, box: CGFloat, help: String, a11y: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: fontSize, weight: weight)).frame(width: box, height: box)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
        .workspacePointingHand().help(help).accessibilityLabel(a11y ?? help)
    }

    private var header: some View {
        let z = zoom, iconBox = round(26 * min(1.2, max(0.9, z)))
        let focusedFolder: Folder? = { if case .folder(let id) = focused { return appState.foldersById[id] }; return nil }()
        return HStack(spacing: 6) {
            if showsTrash {
                headerIconButton("chevron.left", fontSize: 12.5 * min(1.25, z), weight: .semibold, box: iconBox, help: L10n.t("返回页面", "Back to Pages")) {
                    commitActiveRenameIfNeeded(); showsTrash = false
                    if let openReference, appState.pageTreeEntry(for: openReference)?.isDeleted == true {
                        if appState.selectedDestination == .recentlyDeleted { appState.selectedDestination = .allNotes }
                        if openReference.kind == .notes { appState.selectedNoteId = nil; appState.selectedNoteIds.removeAll() }
                        focused = nil
                    } else { reveal(openReference) }
                }
            }
            Text(showsTrash ? L10n.t("最近删除", "Recently Deleted") : L10n.t("笔记 / 页面", "Notes & Pages"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
            Spacer(minLength: 4)
            if !showsTrash {
                headerIconButton("folder.badge.plus", fontSize: 13.5 * min(1.25, z), box: iconBox,
                                 help: L10n.t("新建文件夹  ⇧⌘N", "New Folder  ⇧⌘N"), a11y: L10n.t("新建文件夹", "New Folder")) { createFolder(in: nil) }
                headerIconButton("house", fontSize: 13.5 * min(1.25, z), box: iconBox, help: L10n.t("页面主页", "Pages Home")) {
                    commitActiveRenameIfNeeded(); focused = nil; appState.pageTreeCreationDestination = nil; appState.openBlockWorkspace()
                }
                WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 210, maxMenuWidth: 260) { _ in
                    Image(systemName: "ellipsis").font(.system(size: 14 * min(1.25, z), weight: .semibold)).foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: iconBox, height: iconBox).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } content: { dismiss in
                    if let focusedFolder {
                        WorkspaceDropdownRow(title: L10n.t("在“\(focusedFolder.name)”中新建子文件夹", "New Subfolder in \"\(focusedFolder.name)\""), systemImage: "folder.badge.plus", accentColor: sidebar.accessibleAccentColor) {
                            dismiss(); createFolder(in: focusedFolder.id)
                        }
                        WorkspaceDropdownRow(title: L10n.t("新建顶层文件夹", "New Top-Level Folder"), systemImage: "folder.badge.plus", accentColor: sidebar.accessibleAccentColor) {
                            dismiss(); createFolder(in: nil)
                        }
                    } else {
                        WorkspaceDropdownRow(title: L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus", accentColor: sidebar.accessibleAccentColor) {
                            dismiss(); createFolder(in: nil)
                        }
                    }
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownSectionHeader(L10n.t("笔记筛选", "Notes Filters"))
                    WorkspaceDropdownRow(title: L10n.t("全部笔记", "All Notes"), systemImage: "doc.text", accentColor: sidebar.accessibleAccentColor) {
                        dismiss(); commitActiveRenameIfNeeded(); appState.setExplorerScope(.all)
                    }
                    WorkspaceDropdownRow(title: L10n.t("快速笔记", "Quick Notes"), systemImage: "bolt.fill", accentColor: sidebar.accessibleAccentColor) {
                        dismiss(); commitActiveRenameIfNeeded(); appState.setExplorerScope(.quick)
                    }
                    WorkspaceDropdownRow(title: L10n.t("锁定笔记", "Locked Notes"), systemImage: "lock.fill", accentColor: sidebar.accessibleAccentColor) {
                        dismiss(); commitActiveRenameIfNeeded(); appState.setExplorerScope(.locked)
                    }
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownRow(title: L10n.t("数据库", "Databases"), systemImage: "tablecells", accentColor: sidebar.accessibleAccentColor) {
                        dismiss(); commitActiveRenameIfNeeded(); appState.openWorkspaceStudio()
                    }
                    WorkspaceDropdownRow(title: L10n.t("最近删除", "Recently Deleted"), systemImage: "trash", accentColor: sidebar.accessibleAccentColor) {
                        dismiss(); commitActiveRenameIfNeeded(); showsTrash = true; focused = nil
                    }
                }
                .fixedSize().help(L10n.t("页面选项", "Page Options")).accessibilityLabel(L10n.t("页面选项", "Page Options"))
            }
        }
        .foregroundStyle(AppleNotesTheme.secondaryText).padding(.horizontal, 14).padding(.vertical, round(10 * min(1.2, max(0.88, z))))
        .dropDestination(for: String.self) { items, _ in
            guard !showsTrash, let root = appState.defaultFolderId, let payload = items.first else { return false }
            return move(payload, to: .folder(root))
        }
    }

    private func createButton(_ kind: PageTreeKind, title: String) -> some View {
        let z = zoom
        return Button { create(kind, in: appState.pageTreeCreationDestination) } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 10.5 * min(1.25, z), weight: .semibold)).foregroundStyle(sidebar.accessibleAccentColor)
                Text(title).font(.system(size: 12 * z, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.88)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: round(32 * min(1.25, max(0.88, z))))
            .foregroundStyle(AppleNotesTheme.primaryText)
            .background(AppleNotesTheme.primaryText.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AppleNotesTheme.hairlineDivider) }
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: true))
        .workspacePointingHand().accessibilityLabel(title)
        .help(kind == .notes ? L10n.t("新建笔记  ⌘N", "New Note  ⌘N") : L10n.t("新建页面  ⌥⌘N", "New Page  ⌥⌘N"))
    }

    private var rootDropIndicator: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.to.line").font(.system(size: 11.5, weight: .semibold))
            Text(L10n.t("拖放到此处移至顶层", "Drop here to move to top level")).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(sidebar.accessibleAccentColor).frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(sidebar.accentColor.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(sidebar.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
        .padding(.horizontal, 12).padding(.top, 8)
    }

    private func tree(_ rows: [Row]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(rows) { row in libraryRow(rowWithLiveNoteMetadata(row)).id(row.id) } }
                    .padding(.horizontal, 9).padding(.top, 8).frame(maxWidth: .infinity, alignment: .topLeading)
                if !showsTrash {
                    ZStack(alignment: .top) {
                        Color.clear.frame(maxWidth: .infinity, minHeight: 110)
                        if isRootBottomDropTargeted { rootDropIndicator }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { commitActiveRenameIfNeeded(); focused = nil; appState.pageTreeCreationDestination = nil; treeFocused = true }
                    .contextMenu {
                        Button(L10n.t("新建文件夹", "New Folder"), systemImage: "folder.badge.plus") { createFolder(in: nil) }
                        Button(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil") { create(.notes, in: appState.defaultFolderId.map(PageTreeDestination.folder)) }
                        Button(L10n.t("新建页面", "New Page"), systemImage: "doc.richtext") { create(.notion, in: appState.defaultFolderId.map(PageTreeDestination.folder)) }
                    }
                    .dropDestination(for: String.self) { items, _ in
                        isRootBottomDropTargeted = false; clearDragState()
                        guard let root = appState.defaultFolderId, let payload = items.first else { return false }
                        return move(payload, to: .folder(root))
                    } isTargeted: { targeted in
                        if isRootBottomDropTargeted != targeted { isRootBottomDropTargeted = targeted }
                        if targeted { activeDrop = nil; cancelDragAutoExpand() }
                    }
                }
            }
            .focusable().focusEffectDisabled().focused($treeFocused)
            .onKeyPress(.upArrow) { guard renaming == nil else { return .ignored }; moveFocus(-1, rows: rows); return .handled }
            .onKeyPress(.downArrow) { guard renaming == nil else { return .ignored }; moveFocus(1, rows: rows); return .handled }
            .onKeyPress(.rightArrow) { guard renaming == nil else { return .ignored }; unfold(rows: rows); return .handled }
            .onKeyPress(.leftArrow) { guard renaming == nil else { return .ignored }; fold(rows: rows); return .handled }
            .onKeyPress(.return) { guard renaming == nil, let cur = rows.first(where: { $0.id == focused }) else { return .ignored }; select(cur); return .handled }
            .onKeyPress(keys: [.delete, .deleteForward]) { p in guard renaming == nil, p.modifiers.contains(.command) else { return .ignored }; return deleteSelectedOrFocusedItem() ? .handled : .ignored }
            .onChange(of: focused) { _, id in
                guard let id else { return }
                DispatchQueue.main.async { if focused == id, projectedRows.contains(where: { $0.id == id }) { proxy.scrollTo(id) } }
            }
        }
    }

    private func rowWithLiveNoteMetadata(_ row: Row) -> Row {
        guard case .page(let ref) = row.id, ref.kind == .notes, let note = appState.pageLibraryNoteMetadata(for: ref.id) else { return row }
        return Row(id: row.id, title: note.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : note.title,
                   icon: note.isLocked ? "lock.doc" : row.icon, depth: row.depth, hasChildren: row.hasChildren)
    }

    private func disclosureChevron(for row: Row, width: CGFloat, height: CGFloat, leadingPadding: CGFloat = 0, z: CGFloat) -> some View {
        Button { commitActiveRenameIfNeeded(); toggle(row.id); treeFocused = true } label: {
            Image(systemName: "chevron.right").font(.system(size: 9 * min(1.25, z), weight: .bold))
                .foregroundStyle(AppleNotesTheme.secondaryText).rotationEffect(.degrees(expanded.contains(row.id) ? 90 : 0))
                .frame(width: width, height: height).padding(.leading, leadingPadding).contentShape(Rectangle())
        }
        .buttonStyle(.plain).workspacePointingHand()
        .accessibilityLabel(expanded.contains(row.id) ? L10n.t("折叠 \(row.displayTitle)", "Collapse \(row.displayTitle)") : L10n.t("展开 \(row.displayTitle)", "Expand \(row.displayTitle)"))
    }

    private func libraryRow(_ row: Row) -> some View {
        let selected = row.id == selectedItem, z = zoom, rowHeight = round(30 * min(1.3, max(0.86, z))), rowMinHeight = rowHeight + 1
        let chevronW = round(16 * min(1.2, max(0.88, z))), indentStep = round(14 * min(1.2, max(0.88, z)))
        let leadingIndent = CGFloat(min(row.depth, 8)) * indentStep + 3, isFolderRow = row.id.isFolder
        let dropPlacement = activeDrop?.rowId == row.id ? activeDrop?.placement : nil, isInsideTargeted = (dropPlacement == .inside)

        let rowBody = PageLibraryHoverRowContainer(isSelected: selected, showsQuickAdd: !showsTrash && renaming != row.id) { isHovered in
            let hasOpenMenu = (openMoreMenuRowId == row.id || openQuickAddRowId == row.id)
            let showTrailingActions = !isInsideTargeted && !showsTrash && renaming != row.id && (isHovered || selected || hasOpenMenu)
            let hasTrailing = showTrailingActions || (showsTrash && !isFolderRow)
            HStack(spacing: 0) {
                if renaming == row.id {
                    HStack(spacing: 3) {
                        if row.hasChildren { disclosureChevron(for: row, width: chevronW, height: rowHeight, z: z) } else { Color.clear.frame(width: chevronW, height: 1) }
                        HStack(spacing: 8) {
                            rowIcon(row)
                            AexusStyledInlineRenameField(
                                initialText: row.title, placeholder: isFolderRow ? L10n.t("文件夹名称", "Folder Name") : L10n.t("名称", "Name"),
                                fontSize: 13.5 * z, fontWeight: .medium, accentColor: sidebar.accentColor,
                                fillColor: AppleNotesTheme.editorBackground, height: max(20, rowHeight - 6),
                                onCommit: { commitRename(row, newTitle: $0, restoreTreeFocus: $1) }, onCancel: { cancelRename(restoreTreeFocus: $0) }
                            ).id(row.id)
                        }
                        .frame(height: rowHeight)
                    }
                    .padding(.leading, leadingIndent).padding(.trailing, 5)
                } else {
                    if row.hasChildren { disclosureChevron(for: row, width: chevronW, height: rowMinHeight, leadingPadding: leadingIndent, z: z) }
                    Button { select(row) } label: {
                        HStack(spacing: 8) {
                            rowIcon(row)
                            Text(row.displayTitle).font(AppleNotesTheme.sidebarRowFont(scale: z, weight: selected ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, row.hasChildren ? 3 : (leadingIndent + chevronW + 3)).padding(.trailing, hasTrailing ? 4 : 5)
                        .frame(maxWidth: .infinity, minHeight: rowMinHeight, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.99, cornerRadius: 5, showHoverBackground: false))
                    .workspacePointingHand().accessibilityAddTraits(selected ? .isSelected : [])
                    .help(row.hasChildren ? L10n.t("\(row.displayTitle)（点击展开/折叠）", "\(row.displayTitle) (Click to expand/collapse)") : row.displayTitle)
                }
                if showTrailingActions {
                    HStack(spacing: 2) { rowMoreMenuButton(for: row, z: z); quickAddSubpageMenu(for: row, z: z) }.padding(.trailing, 5).transition(.opacity)
                }
                if showsTrash, case .page(let ref) = row.id {
                    Button { appState.restorePage(ref) } label: {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 11.5 * min(1.25, z), weight: .semibold)).frame(width: rowHeight, height: rowHeight)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true)).workspacePointingHand()
                    .help(L10n.t("恢复 \(row.displayTitle)", "Restore \(row.displayTitle)")).accessibilityLabel(L10n.t("恢复 \(row.displayTitle)", "Restore \(row.displayTitle)")).padding(.trailing, 5)
                }
            }
            .foregroundStyle(selected ? sidebar.accessibleAccentColor : AppleNotesTheme.primaryText).frame(minHeight: rowMinHeight)
            .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isInsideTargeted ? sidebar.accentColor.opacity(0.18) : selected ? sidebar.accentColor.opacity(0.12) : (isHovered || hasOpenMenu) ? AppleNotesTheme.hoverSurface : .clear) }
            .overlay {
                if isInsideTargeted { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(sidebar.accentColor.opacity(0.85), lineWidth: 1.25).allowsHitTesting(false) }
                else if !selected, treeFocused, focused == row.id { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AppleNotesTheme.secondaryText.opacity(0.45)).allowsHitTesting(false) }
            }
            .overlay(alignment: .top) { if dropPlacement == .before { notionInsertionIndicator(depth: row.depth, indentStep: indentStep) } }
            .overlay(alignment: .bottom) { if dropPlacement == .after { notionInsertionIndicator(depth: row.depth, indentStep: indentStep) } }
        }
        .contextMenu { rowMenu(row) }

        return Group {
            if !showsTrash && renaming != row.id {
                rowBody.draggable(dragPayload(for: row.id)) { dragPreview(for: row, z: z) }
                    .onDrop(of: [UTType.utf8PlainText], delegate: PageLibraryRowDropDelegate(
                        row: row, rowHeight: rowHeight + 1, isFolder: isFolderRow,
                        onTargetChanged: { handleRowDragHover(row: row, placement: $0) }, onDropPayload: { handleRowDrop(payload: $0, onto: row, placement: $1) }
                    ))
            } else { rowBody }
        }
    }

    private func notionInsertionIndicator(depth: Int, indentStep: CGFloat) -> some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(sidebar.accentColor, lineWidth: 1.6)
                .background(Circle().fill(AppleNotesTheme.sidebarBackground)).frame(width: 6, height: 6)
            Rectangle().fill(sidebar.accentColor).frame(height: 2)
        }
        .padding(.leading, CGFloat(min(depth, 8)) * indentStep + 18).padding(.trailing, 6).allowsHitTesting(false)
    }

    private func dragPreview(for row: Row, z: CGFloat) -> some View {
        HStack(spacing: 6) {
            rowIcon(row)
            Text(row.displayTitle).font(AppleNotesTheme.sidebarRowFont(scale: min(1.05, z), weight: .medium))
                .foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(AppleNotesTheme.editorBackground.opacity(0.96), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(sidebar.accentColor.opacity(0.65), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
    }

    private func rowActionMenuLabel(_ systemName: String, z: CGFloat) -> some View {
        let btnSize = round(21 * min(1.2, max(0.88, z)))
        return Image(systemName: systemName).font(.system(size: 10.5 * min(1.2, z), weight: .semibold))
            .foregroundStyle(AppleNotesTheme.secondaryText).frame(width: btnSize, height: btnSize)
            .background(AppleNotesTheme.primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func rowMoreMenuButton(for row: Row, z: CGFloat) -> some View {
        let binding = Binding<Bool>(
            get: { openMoreMenuRowId == row.id },
            set: { isOpen in
                if isOpen { openMoreMenuRowId = row.id }
                else if openMoreMenuRowId == row.id { openMoreMenuRowId = nil }
            }
        )
        return WorkspacePopoverDropdown(isPresented: binding, arrowEdge: .trailing, minMenuWidth: 204, maxMenuWidth: 260, maxMenuHeight: 680) { _ in
            rowActionMenuLabel("ellipsis", z: z)
        } content: { dismiss in
            rowCustomDropdownContent(row, dismiss: dismiss)
        }
        .fixedSize()
        .help(L10n.t("更多操作（重命名、添加子页、复制、移动、删除）", "More actions (Rename, Add subpage, Duplicate, Move, Delete)"))
        .accessibilityLabel(L10n.t("\(row.displayTitle) 更多操作", "More actions for \(row.displayTitle)"))
    }

    private func quickAddSubpageMenu(for row: Row, z: CGFloat) -> some View {
        let binding = Binding<Bool>(
            get: { openQuickAddRowId == row.id },
            set: { isOpen in
                if isOpen { openQuickAddRowId = row.id }
                else if openQuickAddRowId == row.id { openQuickAddRowId = nil }
            }
        )
        return WorkspacePopoverDropdown(isPresented: binding, arrowEdge: .trailing, minMenuWidth: 180, maxMenuWidth: 230) { _ in
            rowActionMenuLabel("plus", z: z)
        } content: { dismiss in
            switch row.id {
            case .folder(let id):
                WorkspaceDropdownRow(title: L10n.t("新建笔记", "New Note"), systemImage: "doc.text", accentColor: sidebar.accessibleAccentColor) {
                    dismiss(); expanded.insert(row.id); create(.notes, in: .folder(id))
                }
                WorkspaceDropdownRow(title: L10n.t("新建页面", "New Page"), systemImage: "doc.richtext", accentColor: sidebar.accessibleAccentColor) {
                    dismiss(); expanded.insert(row.id); create(.notion, in: .folder(id))
                }
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus", accentColor: sidebar.accessibleAccentColor) {
                    dismiss(); createFolder(in: id)
                }
            case .page(let ref):
                WorkspaceDropdownRow(title: L10n.t("新建子笔记", "New Subnote"), systemImage: "doc.text", accentColor: sidebar.accessibleAccentColor) {
                    dismiss(); expanded.insert(row.id); create(.notes, in: .page(ref))
                }
                WorkspaceDropdownRow(title: L10n.t("新建子页面", "New Subpage"), systemImage: "doc.richtext", accentColor: sidebar.accessibleAccentColor) {
                    dismiss(); expanded.insert(row.id); create(.notion, in: .page(ref))
                }
            }
        }
        .fixedSize()
        .help(L10n.t("在“\(row.displayTitle)”下新建子页面", "Create subpage under \"\(row.displayTitle)\""))
        .accessibilityLabel(L10n.t("在 \(row.displayTitle) 下新建子页面", "Create subpage under \(row.displayTitle)"))
    }

    @ViewBuilder
    private func rowCustomDropdownContent(_ row: Row, dismiss: @escaping () -> Void) -> some View {
        let accent = sidebar.accessibleAccentColor
        if showsTrash {
            if case .page(let ref) = row.id {
                WorkspaceDropdownRow(title: L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward", accentColor: accent) {
                    dismiss(); appState.restorePage(ref)
                }
            }
        } else {
            WorkspaceDropdownRow(title: L10n.t("重命名", "Rename"), systemImage: "pencil", accentColor: accent) {
                dismiss(); startRename(row)
            }
            switch row.id {
            case .folder(let id):
                WorkspaceDropdownRow(title: L10n.t("打开文件夹主页", "Open Folder Home"), systemImage: "folder", accentColor: accent) {
                    dismiss(); commitActiveRenameIfNeeded(); expanded.insert(row.id); appState.openPageDestination(.folder(id))
                }
                if let folder = appState.foldersById[id], folder.parentId != nil && folder.parentId != appState.defaultFolderId {
                    WorkspaceDropdownRow(title: L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line", accentColor: accent) {
                        dismiss(); commitActiveRenameIfNeeded(); appState.moveFolder(id: id, newParentId: nil)
                    }
                }
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus", accentColor: accent) {
                    dismiss(); createFolder(in: id)
                }
                WorkspaceDropdownRow(title: L10n.t("新建笔记", "New Note"), systemImage: "doc.text", accentColor: accent) {
                    dismiss(); expanded.insert(row.id); create(.notes, in: row.destination)
                }
                WorkspaceDropdownRow(title: L10n.t("新建页面", "New Page"), systemImage: "doc.richtext", accentColor: accent) {
                    dismiss(); expanded.insert(row.id); create(.notion, in: row.destination)
                }
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", isDestructive: true, accentColor: accent) {
                    dismiss(); deleteItem(row.id)
                }
            case .page(let ref):
                WorkspaceDropdownRow(title: L10n.t("新建子笔记", "New Subnote"), systemImage: "doc.text", accentColor: accent) {
                    dismiss(); expanded.insert(row.id); create(.notes, in: row.destination)
                }
                WorkspaceDropdownRow(title: L10n.t("新建子页面", "New Subpage"), systemImage: "doc.richtext", accentColor: accent) {
                    dismiss(); expanded.insert(row.id); create(.notion, in: row.destination)
                }
                let isLockedNote = ref.kind == .notes && appState.pageLibraryNoteMetadata(for: ref.id)?.isLocked == true
                WorkspaceDropdownRow(
                    title: row.hasChildren ? L10n.t("复制页面及子页", "Duplicate Page & Subpages") : L10n.t("复制页面", "Duplicate Page"),
                    systemImage: "plus.square.on.square",
                    isDisabled: isLockedNote,
                    accentColor: accent
                ) {
                    dismiss(); commitActiveRenameIfNeeded(); appState.duplicatePageTree(ref)
                }
                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("移动到", "Move to"))
                if let rootId = appState.defaultFolderId {
                    WorkspaceDropdownRow(title: L10n.t("顶层", "Top Level"), systemImage: "arrow.up.to.line", accentColor: accent) {
                        dismiss(); moveFromMenu(ref, to: .folder(rootId))
                    }
                }
                ForEach(appState.folders.filter { $0.id != appState.defaultFolderId }) { folder in
                    WorkspaceDropdownRow(title: folder.name, systemImage: "folder", accentColor: accent) {
                        dismiss(); moveFromMenu(ref, to: .folder(folder.id))
                    }
                }
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("移到最近删除", "Move to Recently Deleted"), systemImage: "trash", isDestructive: true, accentColor: accent) {
                    dismiss(); deleteItem(row.id)
                }
            }
        }
    }

    @ViewBuilder
    private func rowIcon(_ row: Row) -> some View {
        let z = zoom, iconSize = 14 * min(1.3, z), boxWidth = round(17 * min(1.25, max(0.88, z)))
        let trimmed = row.icon.trimmingCharacters(in: .whitespacesAndNewlines), fallback = row.id.isFolder ? "folder" : "doc.text"
        let tint = row.id.isNotes ? sidebar.accessibleAccentColor : AppleNotesTheme.secondaryText
        if trimmed.isEmpty || trimmed.contains(".") || trimmed.allSatisfy(\.isASCII) {
            Image(systemName: (!trimmed.isEmpty && AexusSymbolCache.isValid(trimmed)) ? trimmed : fallback)
                .font(.system(size: iconSize, weight: .medium)).foregroundStyle(tint).frame(width: boxWidth)
        } else { Text(trimmed).font(.system(size: iconSize)).frame(width: boxWidth) }
    }

    @ViewBuilder
    private func rowMenu(_ row: Row) -> some View {
        if showsTrash {
            if case .page(let ref) = row.id { Button(L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward") { appState.restorePage(ref) } }
        } else {
            Button(L10n.t("重命名", "Rename"), systemImage: "pencil") { startRename(row) }
            switch row.id {
            case .folder(let id):
                Button(L10n.t("打开文件夹主页", "Open Folder Home"), systemImage: "folder") { commitActiveRenameIfNeeded(); expanded.insert(row.id); appState.openPageDestination(.folder(id)) }
                if let folder = appState.foldersById[id], folder.parentId != nil && folder.parentId != appState.defaultFolderId {
                    Button(L10n.t("移至顶层", "Move to Top Level"), systemImage: "arrow.up.to.line") { commitActiveRenameIfNeeded(); appState.moveFolder(id: id, newParentId: nil) }
                }
                Divider()
                Button(L10n.t("新建子文件夹", "New Subfolder"), systemImage: "folder.badge.plus") { createFolder(in: id) }
                Button(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil") { expanded.insert(row.id); create(.notes, in: row.destination) }
                Button(L10n.t("新建页面", "New Page"), systemImage: "doc.richtext") { expanded.insert(row.id); create(.notion, in: row.destination) }
                Divider()
                Button(L10n.t("删除文件夹", "Delete Folder"), systemImage: "trash", role: .destructive) { deleteItem(row.id) }
            case .page(let ref):
                Button(L10n.t("新建子笔记", "New Subnote"), systemImage: "doc.text") { expanded.insert(row.id); create(.notes, in: row.destination) }
                Button(L10n.t("新建子页面", "New Subpage"), systemImage: "doc.richtext") { expanded.insert(row.id); create(.notion, in: row.destination) }
                Button(row.hasChildren ? L10n.t("复制页面及子页", "Duplicate Page & Subpages") : L10n.t("复制页面", "Duplicate Page"), systemImage: "plus.square.on.square") {
                    commitActiveRenameIfNeeded(); appState.duplicatePageTree(ref)
                }
                .disabled(ref.kind == .notes && appState.pageLibraryNoteMetadata(for: ref.id)?.isLocked == true)
                Menu(L10n.t("移动到", "Move to"), systemImage: "arrow.right.circle") {
                    if let rootId = appState.defaultFolderId { Button(L10n.t("顶层", "Top Level")) { moveFromMenu(ref, to: .folder(rootId)) } }
                    ForEach(appState.folders.filter { $0.id != appState.defaultFolderId }) { folder in Button(folder.name) { moveFromMenu(ref, to: .folder(folder.id)) } }
                    let excluded = pageSubtreeReferences(of: ref), candidates = appState.pageTreeEntries.filter { !$0.isDeleted && !excluded.contains($0.reference) }
                    if !candidates.isEmpty {
                        Menu(L10n.t("放入页面", "Nest inside Page")) {
                            let counts = candidates.reduce(into: [String: Int]()) { $0[moveDestinationTitle($1), default: 0] += 1 }
                            ForEach(candidates) { c in Button(moveDestinationTitle(c, titleCounts: counts)) { moveFromMenu(ref, to: .page(c.reference)) } }
                        }
                    }
                }
                Divider()
                Button(L10n.t("移到最近删除", "Move to Recently Deleted"), systemImage: "trash", role: .destructive) { deleteItem(row.id) }
            }
        }
    }

    private func pageSubtreeReferences(of root: PageTreeReference) -> Set<PageTreeReference> {
        let byParent = Dictionary(grouping: appState.pageTreeEntries.filter { !$0.isDeleted }, by: \.parent)
        var visited: Set<PageTreeReference> = [root]; var stack = [root]
        while let cur = stack.popLast() { for c in byParent[cur, default: []] where visited.insert(c.reference).inserted { stack.append(c.reference) } }
        return visited
    }
    private func moveDestinationTitle(_ entry: PageTreeEntry, titleCounts: [String: Int] = [:]) -> String {
        let title = entry.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : LaTeXDisplayFormatter.formatForDisplay(entry.title)
        guard titleCounts[title, default: 0] > 1 else { return title }
        let ancestors = appState.pageBreadcrumbs(for: entry.reference).dropLast().map { LaTeXDisplayFormatter.formatForDisplay($0.title) }
        return "\(title) · \(ancestors.isEmpty ? L10n.t("顶层", "Top Level") : ancestors.joined(separator: " / "))"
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
        let root = appState.defaultFolderId, folders = appState.folders.filter { $0.id != root }, validIds = Set(folders.map(\.id))
        let foldersByParent = Dictionary(grouping: folders) { f -> UUID? in (f.parentId != root && f.parentId.map(validIds.contains) == true) ? f.parentId : nil }
        var rows: [Row] = []; var visitedPages: Set<PageTreeReference> = []; var visitedFolders: Set<UUID> = []
        func appendPage(_ p: PageTreeEntry, depth: Int) {
            guard visitedPages.insert(p.reference).inserted else { return }
            let children = pagesByParent[p.reference, default: []], rowId = ItemID.page(p.reference)
            rows.append(Row(id: rowId, title: p.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : p.title, icon: p.icon, depth: depth, hasChildren: !children.isEmpty))
            if expanded.contains(rowId) || showsTrash { children.forEach { appendPage($0, depth: depth + 1) } }
        }
        func appendFolder(_ f: Folder, depth: Int) {
            guard visitedFolders.insert(f.id).inserted else { return }
            let rowId = ItemID.folder(f.id), cf = foldersByParent[f.id, default: []], cp = rootPagesByFolder[f.id, default: []]
            rows.append(Row(id: rowId, title: f.name, icon: f.icon, depth: depth, hasChildren: !cf.isEmpty || !cp.isEmpty))
            if expanded.contains(rowId) { cf.forEach { appendFolder($0, depth: depth + 1) }; cp.forEach { appendPage($0, depth: depth + 1) } }
        }
        if showsTrash { pagesByParent[nil, default: []].forEach { appendPage($0, depth: 0) } } else {
            foldersByParent[nil, default: []].forEach { appendFolder($0, depth: 0) }
            if let root { rootPagesByFolder[root, default: []].forEach { appendPage($0, depth: 0) } }
        }
        return rows
    }

    private func refreshProjectedRows() {
        projectedRows = visibleRows()
        if let activeRenaming = renaming, !projectedRows.contains(where: { $0.id == activeRenaming }) { renaming = nil }
    }

    private func select(_ row: Row, toggleChildren: Bool = true) {
        commitActiveRenameIfNeeded()
        focused = row.id; treeFocused = true
        let keepTreeFocus: @MainActor @Sendable () -> Void = {
            if renaming == nil && !treeFocused { treeFocused = true }
        }
        if showsTrash {
            if case .page(let ref) = row.id, ref.kind == .notes { appState.openPage(ref) }
            appState.retainSidebarFocusAfterAction(onRetain: keepTreeFocus)
            return
        }
        switch row.id {
        case .folder(let id):
            SidebarTreeDisclosureEngine.applyRowSelection(itemId: row.id, hasChildren: row.hasChildren, willChangeOpenSelection: false, toggleChildren: toggleChildren, expanded: &expanded, suppressedSelfExpand: &suppressSelfExpandForItem)
            appState.pageTreeCreationDestination = .folder(id)
        case .page(let ref):
            SidebarTreeDisclosureEngine.applyRowSelection(itemId: row.id, hasChildren: row.hasChildren, willChangeOpenSelection: openReference != ref, toggleChildren: toggleChildren, expanded: &expanded, suppressedSelfExpand: &suppressSelfExpandForItem)
            if let page = appState.pageTreeEntry(for: ref) { appState.pageTreeCreationDestination = page.parent.map(PageTreeDestination.page) ?? .folder(page.folderId) }
            appState.openPage(ref)
        }
        appState.retainSidebarFocusAfterAction(onRetain: keepTreeFocus)
    }

    private var commandDeleteTarget: ItemID? {
        if treeFocused, let focused, projectedRows.contains(where: { $0.id == focused }) {
            return focused
        }
        return selectedItem ?? focused
    }

    private func canDeleteSelectedOrFocusedItem() -> Bool {
        guard renaming == nil, let target = commandDeleteTarget else { return false }
        if showsTrash {
            guard case .page(let ref) = target else { return false }
            return appState.pageTreeEntry(for: ref)?.isDeleted == true
        }
        switch target {
        case .page(let ref):
            if let entry = appState.pageTreeEntry(for: ref) { return !entry.isDeleted }
            return projectedRows.contains(where: { $0.id == target })
        case .folder(let id):
            return id != appState.defaultFolderId && appState.folders.contains(where: { $0.id == id })
        }
    }

    @discardableResult private func deleteSelectedOrFocusedItem() -> Bool {
        guard canDeleteSelectedOrFocusedItem(), let target = commandDeleteTarget else { return false }
        return deleteItem(target)
    }

    @discardableResult private func deleteItem(_ target: ItemID) -> Bool {
        commitActiveRenameIfNeeded()
        let orderedIds = projectedRows.map(\.id)
        if showsTrash {
            guard case .page(let ref) = target, appState.pageTreeEntry(for: ref)?.isDeleted == true else { return false }
            appState.permanentlyDeletePage(ref); appState.showToast(L10n.t("已永久删除页面", "Page permanently deleted"), icon: "trash.fill")
        } else {
            switch target {
            case .page(let ref): appState.trashPage(ref); appState.showToast(L10n.t("已移至最近删除", "Moved to Recently Deleted"), icon: "trash")
            case .folder(let id):
                guard id != appState.defaultFolderId, appState.foldersById[id] != nil else { return false }
                appState.deleteFolder(id: id)
            }
        }
        let updatedRows = visibleRows(); projectedRows = updatedRows
        let removedIds = Set(orderedIds).subtracting(Set(updatedRows.map(\.id)))
        if let nextId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: removedIds, anchorId: target),
           let nextRow = updatedRows.first(where: { $0.id == nextId }) {
            switch nextRow.id {
            case .folder(let fid):
                focused = nextRow.id; treeFocused = true; appState.pageTreeCreationDestination = .folder(fid)
                appState.retainSidebarFocusAfterAction { if renaming == nil && !treeFocused { treeFocused = true } }
            case .page: select(nextRow, toggleChildren: false)
            }
        } else {
            focused = nil; appState.pageTreeCreationDestination = nil
            appState.retainSidebarFocusAfterAction { if renaming == nil && !treeFocused { treeFocused = true } }
        }
        return true
    }

    private func reveal(_ reference: PageTreeReference?) {
        guard !showsTrash, let reference, let entry = appState.pageTreeEntry(for: reference), !entry.isDeleted else { suppressSelfExpandForItem = nil; return }
        focused = .page(reference)
        appState.pageTreeCreationDestination = entry.parent.map(PageTreeDestination.page) ?? .folder(entry.folderId)
        let hasChildren = appState.pageTreeEntries.contains(where: { $0.parent == reference && !$0.isDeleted })
        var ancestorIds: [ItemID] = []; var visitedPages: Set<PageTreeReference> = [reference]; var page = entry.parent
        while let id = page, visitedPages.insert(id).inserted { ancestorIds.append(.page(id)); page = appState.pageTreeEntry(for: id)?.parent }
        let folders = sidebar.snapshot.foldersById; var folder: UUID? = entry.folderId; var visitedFolders: Set<UUID> = []
        while let cur = folder, visitedFolders.insert(cur).inserted { ancestorIds.append(.folder(cur)); folder = folders[cur]?.parentId }
        SidebarTreeDisclosureEngine.applyReveal(itemId: .page(reference), hasChildren: hasChildren, ancestorIds: ancestorIds, expanded: &expanded, suppressedSelfExpand: &suppressSelfExpandForItem)
    }

    private func revealFolder(_ id: UUID) { focused = .folder(id); expandFolderAncestors(startingAt: id) }
    private func expandFolderAncestors(startingAt id: UUID) {
        let folders = sidebar.snapshot.foldersById; var folder: UUID? = id; var visited: Set<UUID> = []
        while let cur = folder, visited.insert(cur).inserted { expanded.insert(.folder(cur)); folder = folders[cur]?.parentId }
    }
    private func create(_ kind: PageTreeKind, in destination: PageTreeDestination?) {
        commitActiveRenameIfNeeded(); if let ref = appState.createPage(kind, in: destination) { reveal(ref) }
    }
    private func createFolder(in parent: UUID?) {
        commitActiveRenameIfNeeded(); if let parent { expanded.insert(.folder(parent)) }
        if let folder = appState.createFolder(name: L10n.t("未命名文件夹", "Untitled Folder"), parentId: parent, showToast: false) { beginInlineRename(forFolderId: folder.id) }
    }
    private func beginInlineRename(forFolderId folderId: UUID) {
        appState.cancelSidebarFocusRetention()
        showsTrash = false
        if let pid = appState.foldersById[folderId]?.parentId, pid != appState.defaultFolderId { expandFolderAncestors(startingAt: pid) }
        projectedRows = visibleRows(); let itemId = ItemID.folder(folderId)
        appState.pageTreeCreationDestination = .folder(folderId); focused = itemId; renaming = itemId
    }
    private func consumePendingFolderRenameIfNeeded() {
        guard let folderId = sidebar.pendingFolderRenameId else { return }; sidebar.pendingFolderRenameId = nil
        guard appState.foldersById[folderId] != nil else { return }; commitActiveRenameIfNeeded(); beginInlineRename(forFolderId: folderId)
    }
    private func startRename(_ row: Row) { commitActiveRenameIfNeeded(); appState.cancelSidebarFocusRetention(); focused = row.id; renaming = row.id }
    private func commitActiveRenameIfNeeded() {
        guard renaming != nil else { return }
        for w in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) + NSApp.windows {
            if let tv = w.firstResponder as? NSTextView, tv.isFieldEditor { w.makeFirstResponder(nil); break }
        }
        if renaming != nil { renaming = nil }
    }
    private func commitRename(_ row: Row, newTitle: String, restoreTreeFocus: Bool) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if renaming == row.id { renaming = nil }; if restoreTreeFocus { treeFocused = true }
        guard !title.isEmpty, title != row.title else { return }
        switch row.id {
        case .folder(let id): appState.renameFolder(id: id, newName: title)
        case .page(let ref):
            if ref.kind == .notes { appState.renameNoteForDiagram(noteId: ref.id, newTitle: title) }
            else { appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false); appState.blockWorkspaceStore.renamePage(id: ref.id, newTitle: title) }
        }
    }
    private func cancelRename(restoreTreeFocus: Bool) { renaming = nil; if restoreTreeFocus { treeFocused = true } }
    private func toggle(_ id: ItemID) { SidebarTreeDisclosureEngine.toggleExplicitly(id, expanded: &expanded) }
    private func moveFocus(_ offset: Int, rows: [Row]) {
        guard !rows.isEmpty else { return }
        guard let i = rows.firstIndex(where: { $0.id == focused }) else { focused = offset > 0 ? rows.first?.id : rows.last?.id; return }
        focused = rows[min(max(i + offset, 0), rows.count - 1)].id
    }
    private func unfold(rows: [Row]) {
        guard let i = rows.firstIndex(where: { $0.id == focused }), rows[i].hasChildren else { return }
        if expanded.contains(rows[i].id) && rows.indices.contains(i + 1) { focused = rows[i + 1].id } else { expanded.insert(rows[i].id) }
    }
    private func fold(rows: [Row]) {
        guard let i = rows.firstIndex(where: { $0.id == focused }) else { return }
        if rows[i].hasChildren, expanded.remove(rows[i].id) != nil { return }
        focused = rows[..<i].last(where: { $0.depth < rows[i].depth })?.id ?? focused
    }
    private func dragPayload(for id: ItemID) -> String {
        switch id { case .folder(let id): "aexus-folder:\(id.uuidString)"; case .page(let ref): "aexus-page:\(ref.kind.rawValue):\(ref.id.uuidString)" }
    }
    private func handleRowDragHover(row: Row, placement: DropPlacement?) {
        if let placement {
            let next = ActiveDropTarget(rowId: row.id, placement: placement)
            guard activeDrop != next else { return }
            activeDrop = next; isRootBottomDropTargeted = false; cancelDragAutoExpand()
            if placement == .inside && row.hasChildren && !expanded.contains(row.id) {
                let rowId = row.id
                let work = DispatchWorkItem { if activeDrop?.rowId == rowId && activeDrop?.placement == .inside { expanded.insert(rowId) } }
                dragAutoExpandWorkItem = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
        } else if activeDrop?.rowId == row.id { activeDrop = nil; cancelDragAutoExpand() }
    }
    private func cancelDragAutoExpand() { dragAutoExpandWorkItem?.cancel(); dragAutoExpandWorkItem = nil }
    private func clearDragState() { activeDrop = nil; isRootBottomDropTargeted = false; cancelDragAutoExpand() }
    @discardableResult private func handleRowDrop(payload: String, onto row: Row, placement: DropPlacement) -> Bool {
        defer { clearDragState() }; guard !showsTrash else { return false }
        if placement == .inside { return move(payload, onto: row) }
        guard case .page(let sibling) = row.id, let ref = draggedPage(from: payload), ref != sibling else { return move(payload, onto: row) }
        guard appState.movePage(ref, beside: sibling, position: placement == .before ? .before : .after) else { return false }
        reveal(ref); return true
    }
    private func move(_ payload: String, onto row: Row) -> Bool { guard move(payload, to: row.destination) else { return false }; expanded.insert(row.id); return true }
    private func move(_ payload: String, to destination: PageTreeDestination) -> Bool {
        defer { clearDragState() }
        if let ref = draggedPage(from: payload) {
            guard destination != .page(ref), appState.movePage(ref, to: destination) else { return false }
            switch destination { case .page(let p): expanded.insert(.page(p)); case .folder(let f): expanded.insert(.folder(f)) }
            reveal(ref); return true
        }
        let parts = payload.split(separator: ":")
        if parts.count == 2, parts[0] == "aexus-folder", let id = UUID(uuidString: String(parts[1])),
           case .folder(let target) = destination, target != id, !appState.isFolder(target, descendantOf: id) {
            appState.moveFolder(id: id, newParentId: target == appState.defaultFolderId ? nil : target); expanded.insert(.folder(target)); return true
        }
        return false
    }
    private func draggedPage(from payload: String) -> PageTreeReference? {
        let p = payload.split(separator: ":")
        guard p.count == 3, p[0] == "aexus-page", let kind = PageTreeKind(rawValue: String(p[1])), let id = UUID(uuidString: String(p[2])) else { return nil }
        return .init(kind: kind, id: id)
    }

    private struct PageLibraryRowDropDelegate: DropDelegate {
        let row: Row; let rowHeight: CGFloat; let isFolder: Bool
        let onTargetChanged: (DropPlacement?) -> Void; let onDropPayload: (String, DropPlacement) -> Bool
        private func placement(for info: DropInfo) -> DropPlacement {
            if isFolder { return .inside }
            let r = info.location.y / max(1, rowHeight); return r < 0.25 ? .before : r > 0.75 ? .after : .inside
        }
        func dropEntered(info: DropInfo) { onTargetChanged(placement(for: info)) }
        func dropUpdated(info: DropInfo) -> DropProposal? { onTargetChanged(placement(for: info)); return DropProposal(operation: .move) }
        func dropExited(info: DropInfo) { onTargetChanged(nil) }
        func performDrop(info: DropInfo) -> Bool {
            let resolved = placement(for: info)
            guard let provider = info.itemProviders(for: [UTType.utf8PlainText]).first else { onTargetChanged(nil); return false }
            provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                let payload = (item as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? (item as? String) ?? (item as? NSString).map { $0 as String }
                DispatchQueue.main.async { if let payload { _ = onDropPayload(payload, resolved) } else { onTargetChanged(nil) } }
            }
            return true
        }
    }
}

private struct PageLibraryHoverRowContainer<Content: View>: View {
    let isSelected: Bool; let showsQuickAdd: Bool
    @ViewBuilder let content: (Bool) -> Content
    @State private var isHovered = false
    var body: some View { content(isHovered).onHover { if isHovered != $0 { isHovered = $0 } } }
}
