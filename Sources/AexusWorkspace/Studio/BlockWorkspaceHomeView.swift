import SwiftUI
import AexusCore

public struct BlockWorkspaceFolderContents {
    public let title: String
    public let pages: [PageTreeEntry]
    public let subfolders: [Folder]

    public init(title: String, pages: [PageTreeEntry], subfolders: [Folder]) {
        self.title = title
        self.pages = pages
        self.subfolders = subfolders
    }
}

public struct BlockWorkspaceHomeView: View {
    @ObservedObject public var store: BlockWorkspaceStore
    public let accentColor: Color
    public let uiZoomScale: CGFloat
    public let recentNotes: [(id: UUID, title: String, updatedAt: Date)]
    public let folder: BlockWorkspaceFolderContents?
    public let openFolder: ((UUID) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var showsTasks = false

    public init(
        store: BlockWorkspaceStore,
        accentColor: Color = Color(wsHex: "#007AFF"),
        uiZoomScale: CGFloat = 1.0,
        recentNotes: [(id: UUID, title: String, updatedAt: Date)] = [],
        folder: BlockWorkspaceFolderContents? = nil,
        openFolder: ((UUID) -> Void)? = nil
    ) {
        self.store = store
        self.accentColor = accentColor
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale))
        self.recentNotes = recentNotes
        self.folder = folder
        self.openFolder = openFolder
    }

    private var z: CGFloat {
        min(1.4, max(0.8, uiZoomScale))
    }

    public var body: some View {
        let _ = l10n.language
        ScrollView {
            VStack(alignment: .leading, spacing: 24 * z) {
                HStack(alignment: .center, spacing: 12) {
                    Text(folder?.title ?? L10n.t("页面", "Pages"))
                        .font(.system(size: 26 * z, weight: .semibold))
                        .tracking(-0.5)
                        .foregroundStyle(BlockWorkspaceTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if folder == nil { toolsMenu }
                }
                if let folder {
                    section(L10n.t("页面", "Pages")) {
                        if folder.pages.isEmpty && folder.subfolders.isEmpty {
                            Text(L10n.t("此文件夹暂无页面。", "No pages in this folder yet."))
                                .font(.system(size: 13))
                                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        ForEach(folder.subfolders) { child in
                            libraryRow(child.name, icon: child.icon, detail: nil) { openFolder?(child.id) }
                        }
                        ForEach(folder.pages) { page in
                            let pageTitle = page.title.isEmpty
                                ? L10n.t("无标题页面", "Untitled Page")
                                : LaTeXDisplayFormatter.formatForDisplay(page.title)
                            libraryRow(pageTitle, icon: page.icon,
                                       detail: page.kind == .notes ? L10n.t("笔记", "Notes") : L10n.t("块页面", "Page")) {
                                if page.kind == .notes { store.onOpenNote?(page.reference.id) }
                                else { store.selectPage(page.reference.id) }
                            }
                        }
                    }
                } else {
                    recentSection
                    if !store.standaloneDatabases.isEmpty {
                        section(L10n.t("数据库", "Databases")) {
                            ForEach(store.standaloneDatabases) { database in
                                libraryRow(database.title, icon: database.icon, detail: nil) {
                                    store.selectDatabase(database.id)
                                }
                            }
                        }
                    }
                    if showsTasks {
                        section(L10n.t("页面待办", "Page To-dos")) { taskList }
                    }
                }
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
    }

    private var toolsMenu: some View {
        Menu {
            Button(L10n.t("今日手记", "Daily Brief"), systemImage: "sun.max") { _ = store.openOrCreateTodayDailyBrief() }
            Button(L10n.t("页面模板", "Templates"), systemImage: "rectangle.on.rectangle") { store.isTemplateGalleryPresented = true }
            Button(L10n.t("新建数据库", "New Database"), systemImage: "tablecells.badge.plus") {
                _ = store.createStructuredDatabase(title: L10n.t("未命名数据库", "Untitled Database"), selectImmediately: true)
            }
            Toggle(L10n.t("显示页面待办", "Show Page To-dos"), systemImage: "checklist", isOn: $showsTasks)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12, weight: .medium))
                Text(L10n.t("页面工具", "Page Tools"))
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
            }
            .foregroundStyle(BlockWorkspaceTheme.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 0.75)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(BlockWorkspaceTheme.primaryText)
        .fixedSize()
    }

    private struct Recent: Identifiable {
        let id: UUID
        let title: String
        let updatedAt: Date
        let icon: String
        let kind: PageTreeKind
    }

    private var recentSection: some View {
        let notes = recentNotes.map {
            Recent(
                id: $0.id,
                title: LaTeXDisplayFormatter.formatForDisplay($0.title),
                updatedAt: $0.updatedAt,
                icon: "note.text",
                kind: .notes
            )
        }
        let pages = store.recentPages.map {
            Recent(
                id: $0.id,
                title: LaTeXDisplayFormatter.formatForDisplay($0.localizedDisplayTitle),
                updatedAt: $0.updatedAt,
                icon: $0.icon,
                kind: .notion
            )
        }
        let recent = (notes + pages).sorted { $0.updatedAt > $1.updatedAt }.prefix(8)
        return section(L10n.t("最近编辑", "Recently Edited")) {
            if recent.isEmpty {
                Text(L10n.t("新建笔记或块页面后会显示在这里。", "New notes or block pages will appear here."))
                    .font(.system(size: 13))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else {
                ForEach(recent) { item in
                    libraryRow(
                        item.title, icon: item.icon,
                        detail: "\(item.kind == .notes ? L10n.t("笔记", "Notes") : L10n.t("块页面", "Page")) · \(BlockWorkspaceTimeFormatter.relativeUpdatedString(for: item.updatedAt))"
                    ) {
                        if item.kind == .notes { store.onOpenNote?(item.id) }
                        else { store.selectPage(item.id) }
                    }
                }
            }
        }
    }

    private var taskList: some View {
        VStack(spacing: 2) {
            if store.workspaceTodos.isEmpty {
                Text(L10n.t("暂无页面待办。", "No page to-dos yet."))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            ForEach(store.workspaceTodos.prefix(12)) { item in
                HStack(spacing: 8) {
                    Button {
                        store.toggleWorkspaceTodo(item)
                    } label: {
                        Image(systemName: item.isChecked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(item.isChecked ? accentColor : BlockWorkspaceTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isChecked ? L10n.t("标为未完成", "Mark as Incomplete") : L10n.t("标为已完成", "Mark as Completed"))
                    Button {
                        store.selectPage(item.pageId)
                    } label: {
                        Text(item.text)
                            .lineLimit(1)
                            .strikethrough(item.isChecked)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12 * z, weight: .semibold))
                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                .padding(.bottom, 3)
            VStack(spacing: 1, content: content)
        }
    }

    private func libraryRow(_ title: String, icon: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                BlockWorkspaceIconBadge(icon: icon, size: round(25 * z), glyphSize: 13 * z, cornerRadius: 6)
                Text(LaTeXDisplayFormatter.formatForDisplay(title))
                    .font(.system(size: 13.5 * z, weight: .medium))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5 * z))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9 * z, weight: .semibold))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
            }
            .padding(.horizontal, 9)
            .frame(height: round(38 * z))
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 7, showHoverBackground: true))
        .aexusPointingHand()
    }
}
