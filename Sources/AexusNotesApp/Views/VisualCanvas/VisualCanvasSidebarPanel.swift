import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

// MARK: - Pad (Node Flow) Sidebar Row Model

private struct NodeFlowSidebarItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let subtitle: String
    let systemImage: String
    let badgeHex: String
    let isStarred: Bool
    let updatedAt: Date
    let diagram: DrawioDiagram
}

// MARK: - Pad (Node Flow) Sidebar Panel (`VisualCanvasSidebarPanel`)

/// Dedicated left sidebar for **Pad**, housing ONLY **Node Flow** (`节点流图`, powered by Draw.io):
/// quick import `.drawio/.xml`, `+ New` menu (blank / templates / compile active note), live search,
/// Starred & Node Flow diagram rows with star, inline rename, duplicate, and delete.
public struct VisualCanvasSidebarPanel: View {
    public let appState: AppState

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText: String = ""
    @State private var cachedItems: [NodeFlowSidebarItem] = []
    @State private var renamingDiagramId: UUID? = nil
    @State private var renameDraft: String = ""
    @State private var isNewMenuHovered: Bool = false
    @State private var isImportButtonHovered: Bool = false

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

    private var z: CGFloat {
        min(1.22, max(0.92, sidebarStore.uiZoomScale))
    }

    private func rebuildCachedItems() {
        cachedItems = drawioStore.diagrams.map { diag in
            let subtitle = L10n.t(
                "\(diag.nodeCount) 节点 · \(diag.edgeCount) 连线",
                "\(diag.nodeCount) \(diag.nodeCount == 1 ? "node" : "nodes") · \(diag.edgeCount) \(diag.edgeCount == 1 ? "edge" : "edges")"
            )
            return NodeFlowSidebarItem(
                id: diag.id,
                title: diag.title.isEmpty ? L10n.t("未命名节点流图", "Untitled Node Flow") : diag.title,
                subtitle: subtitle,
                systemImage: diag.icon.isEmpty ? "flowchart" : diag.icon,
                badgeHex: diag.accentHex.isEmpty ? "#0284C7" : diag.accentHex,
                isStarred: diag.isPinned,
                updatedAt: diag.updatedAt,
                diagram: diag
            )
        }
        .sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.title < rhs.title
        }
    }

    private var filteredItems: [NodeFlowSidebarItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cachedItems }
        return cachedItems.filter { item in
            item.title.lowercased().contains(q) || item.subtitle.lowercased().contains(q)
        }
    }

    private var starredItems: [NodeFlowSidebarItem] {
        filteredItems.filter(\.isStarred)
    }

    private var regularItems: [NodeFlowSidebarItem] {
        filteredItems.filter { !$0.isStarred }
    }

    public var body: some View {
        let _ = l10n.language

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            searchFilterField
                .padding(.horizontal, 10)
                .padding(.vertical, 9)

            HairlineDivider(axis: .horizontal)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if filteredItems.isEmpty {
                        emptyLibraryCard
                    } else {
                        if !starredItems.isEmpty {
                            diagramSection(title: L10n.t("已加星标", "Starred"), items: starredItems)
                        }
                        if !regularItems.isEmpty {
                            diagramSection(
                                title: starredItems.isEmpty ? nil : L10n.t("节点流图", "Node Flows"),
                                items: regularItems
                            )
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            drawioStore.bootstrapIfNeeded()
            rebuildCachedItems()
        }
        .onChange(of: drawioStore.diagrams) { _, _ in
            rebuildCachedItems()
        }
        .onChange(of: colorScheme) { _, _ in
            rebuildCachedItems()
        }
        .onChange(of: l10n.language) { _, _ in
            rebuildCachedItems()
        }
    }

    // MARK: - Header & Creation Menu

    private var panelHeader: some View {
        let accent = sidebarStore.accessibleAccentColor

        return HStack(spacing: 6) {
            Image(systemName: "flowchart")
                .font(.system(size: 13.5 * z, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 16)

            Text(L10n.t("画板", "Pad"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .fixedSize()

            Spacer()

            // Direct Import `.drawio / .xml` button
            Button {
                appState.openDrawioStudio()
                drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12.5 * z, weight: .medium))
                    .foregroundStyle(isImportButtonHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(
                        isImportButtonHovered ? AppleNotesTheme.hoverSurface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isImportButtonHovered = $0 }
            .aexusPointingHand()
            .help(L10n.t("导入节点流图 (.drawio / .xml)…", "Import Node Flow (.drawio / .xml)…"))

            // `+ 新建` Menu (Node Flow only)
            Menu {
                Button {
                    _ = drawioStore.createBlankDiagram(
                        title: L10n.t("未命名节点流图", "Untitled Node Flow"),
                        folderId: appState.resolvedCreationFolderId(),
                        isDark: isDarkAppearance
                    )
                    appState.openDrawioStudio()
                } label: {
                    Label(L10n.t("新建空白节点流图 (⌘5)", "New Blank Node Flow (⌘5)"), systemImage: "flowchart")
                }

                Menu(L10n.t("从精选模板新建", "From Templates")) {
                    ForEach(DrawioBuiltInTemplate.allCases.filter { $0 != .blankCanvas }) { tpl in
                        Button {
                            _ = drawioStore.createDiagramFromTemplate(tpl, createLinkedNotes: false, isDark: isDarkAppearance)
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
                            L10n.t("将「\(noteTitle)」转为节点流图", "Convert \"\(noteTitle)\" to Node Flow"),
                            systemImage: "wand.and.stars"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text(L10n.t("新建", "New"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(accent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(accent)
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4.5)
            .background(
                isNewMenuHovered ? accent.opacity(0.24) : accent.opacity(0.15),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(accent.opacity(isNewMenuHovered ? 0.34 : 0.22), lineWidth: 0.75)
            )
            .fixedSize()
            .onHover { isNewMenuHovered = $0 }
            .aexusPointingHand()
            .help(L10n.t("新建节点流图或从模板创建", "Create a Node Flow or start from a template"))
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
    }

    private var searchFilterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppleNotesTheme.tertiaryText)

            TextField(L10n.t("搜索节点流图…", "Search Node Flow…"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * z))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("清空搜索词", "Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Diagram Sections & Rows

    private func diagramSection(title: String?, items: [NodeFlowSidebarItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.system(size: 11 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6)
            }

            ForEach(items) { item in
                NodeFlowSidebarRowView(
                    item: item,
                    isSelected: isDiagramActive(item.id),
                    isRenaming: renamingDiagramId == item.id,
                    renameDraft: $renameDraft,
                    uiZoomScale: z,
                    onOpen: { appState.openDrawioStudio(diagramId: item.id) },
                    onToggleStar: { drawioStore.togglePinDiagram(id: item.id) },
                    onBeginRename: {
                        renameDraft = item.title
                        renamingDiagramId = item.id
                    },
                    onCommitRename: { newTitle in
                        renameDraft = newTitle
                        commitRowRename(diagramId: item.id)
                    },
                    onCancelRename: {
                        if renamingDiagramId == item.id {
                            renamingDiagramId = nil
                        }
                    },
                    onDuplicate: {
                        appState.openDrawioStudio()
                        drawioStore.duplicateDiagram(id: item.id, isDark: isDarkAppearance)
                    },
                    onDelete: {
                        drawioStore.deleteDiagram(id: item.id, isDark: isDarkAppearance)
                    }
                )
            }
        }
    }

    private func isDiagramActive(_ id: UUID) -> Bool {
        let inDiagramMode = (sidebarStore.centerMode == .drawioStudio)
            || (sidebarStore.centerMode != .topologyStudio && sidebarStore.activeSidebarTab == .drawio)
        return inDiagramMode && (drawioStore.activeDiagram?.id == id)
    }

    private var emptyLibraryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                searchText.isEmpty
                    ? L10n.t("暂无节点流图", "No Node Flows yet")
                    : L10n.t("没有匹配的节点流图", "No matching Node Flows")
            )
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(AppleNotesTheme.secondaryText)

            if !searchText.isEmpty {
                Button(L10n.t("清除搜索", "Clear Search")) { searchText = "" }
                    .buttonStyle(.link)
            } else {
                Button {
                    _ = drawioStore.createBlankDiagram(
                        title: L10n.t("未命名节点流图", "Untitled Node Flow"),
                        folderId: appState.resolvedCreationFolderId(),
                        isDark: isDarkAppearance
                    )
                    appState.openDrawioStudio()
                } label: {
                    Label(L10n.t("新建节点流图", "New Node Flow"), systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .aexusPointingHand()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }

    private func commitRowRename(diagramId: UUID) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingDiagramId = nil
        guard !trimmed.isEmpty else { return }
        drawioStore.renameDiagram(id: diagramId, newTitle: trimmed)
    }
}

// MARK: - Isolated Leaf Row View (Zero Sidebar-Wide Hover Invalidation)

private struct NodeFlowSidebarRowView: View {
    let item: NodeFlowSidebarItem
    let isSelected: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let uiZoomScale: CGFloat
    let onOpen: () -> Void
    let onToggleStar: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let z = uiZoomScale
        let itemTint = Color(hex: item.badgeHex)

        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? itemTint.opacity(0.18) : itemTint.opacity(0.11))
                    .frame(width: 26, height: 26)
                Image(systemName: item.systemImage)
                    .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(itemTint)
            }

            if isRenaming {
                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? item.title : renameDraft,
                    placeholder: L10n.t("流图标题", "Title"),
                    fontSize: 13 * z,
                    fontWeight: .medium,
                    accentColor: itemTint,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: 22,
                    onCommit: { newTitle, _ in
                        onCommitRename(newTitle)
                    },
                    onCancel: { _ in
                        onCancelRename()
                    }
                )
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.title)
                            .font(.system(size: 13 * z, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)

                        if item.isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.orange)
                        }
                    }

                    Text(item.subtitle)
                        .font(.system(size: 11.5 * z))
                        .foregroundStyle(AppleNotesTheme.primaryText.opacity(0.76))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isHovered && !isRenaming {
                quickIconButton(
                    icon: item.isStarred ? "star.fill" : "star",
                    tint: item.isStarred ? .orange : AppleNotesTheme.secondaryText,
                    tooltip: item.isStarred ? L10n.t("取消星标", "Unstar") : L10n.t("添加星标", "Star"),
                    action: onToggleStar
                )
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedFill(accent: itemTint)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(
                    isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: itemTint) : Color.clear,
                    lineWidth: 0.85
                )
        )
        .animation(AexusMotion.microHover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .onTapGesture {
            guard !isRenaming else { return }
            onOpen()
        }
        .contextMenu {
            Button(item.isStarred ? L10n.t("取消星标置顶", "Remove Star") : L10n.t("星标置顶", "Star & Pin")) { onToggleStar() }
            Button(L10n.t("重命名…", "Rename…")) { onBeginRename() }
            Button(L10n.t("复制副本", "Duplicate")) { onDuplicate() }
            Divider()
            Button(L10n.t("删除节点流图", "Delete"), role: .destructive) { onDelete() }
        }
    }

    private func quickIconButton(
        icon: String,
        tint: Color,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 21, height: 21)
                .background(AppleNotesTheme.secondarySurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .help(tooltip)
    }
}
