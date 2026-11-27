import SwiftUI
import AexusCore

// MARK: - Notion-Grade Template Gallery Sheet & Trash Recovery Sheet

public struct BlockWorkspaceTemplateGallerySheet: View {
    @ObservedObject public var store: BlockWorkspaceStore
    public let targetPageId: UUID?
    public let accentColor: Color
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchQuery: String = ""
    @State private var selectedCategory: BlockWorkspaceTemplateCategory = .all
    @State private var selectedBlueprintId: String = BlockWorkspaceStore.starterBlueprints.first?.id ?? "daily-brief"

    public init(
        store: BlockWorkspaceStore,
        targetPageId: UUID? = nil,
        accentColor: Color = Color(wsHex: "#007AFF"),
        onDismiss: @escaping () -> Void
    ) {
        self.store = store
        self.targetPageId = targetPageId
        self.accentColor = accentColor
        self.onDismiss = onDismiss
    }

    private var filteredBlueprints: [BlockWorkspaceStarterBlueprint] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return BlockWorkspaceStore.starterBlueprints.filter { bp in
            let matchesCat = (selectedCategory == .all) || (bp.category == selectedCategory)
            guard matchesCat else { return false }
            guard !q.isEmpty else { return true }
            return bp.title.lowercased().contains(q)
                || bp.subtitle.lowercased().contains(q)
                || bp.category.title.lowercased().contains(q)
        }
    }

    private var activeBlueprint: BlockWorkspaceStarterBlueprint? {
        filteredBlueprints.first(where: { $0.id == selectedBlueprintId }) ?? filteredBlueprints.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            BlockWorkspaceHairline(.horizontal)

            HStack(spacing: 0) {
                leftCatalogPane
                    .frame(width: 300)
                BlockWorkspaceHairline(.vertical)
                rightPreviewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 860, height: 580)
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            BlockWorkspaceIconBadge(icon: "sparkles", tintHex: "#E5A900", size: 28, glyphSize: 14, cornerRadius: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text("Notion 页面与多视图数据库模板中心")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                Text("精选 6 套科研、工程研发与每日复盘结构化工作流蓝图")
                    .font(.system(size: 12))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
            }
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))
    }

    private var leftCatalogPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                TextField("搜索模板名称或场景…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(BlockWorkspaceTemplateCategory.allCases) { cat in
                        let selected = (selectedCategory == cat)
                        Button {
                            selectedCategory = cat
                        } label: {
                            Text(cat.title)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : BlockWorkspaceTheme.secondaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? accentColor : BlockWorkspaceTheme.secondaryChip(colorScheme))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filteredBlueprints) { bp in
                        let isSelected = (activeBlueprint?.id == bp.id)
                        Button {
                            selectedBlueprintId = bp.id
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                BlockWorkspaceIconBadge(
                                    icon: bp.icon,
                                    tintHex: bp.tintHex,
                                    size: 32,
                                    glyphSize: 15,
                                    cornerRadius: 8
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        Text(bp.title)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                            .lineLimit(1)
                                        if bp.embedsInlineDatabase || bp.createsStandaloneDatabase {
                                            Text("DB")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(Color(wsHex: bp.tintHex))
                                                .padding(.horizontal, 4.5)
                                                .padding(.vertical, 1)
                                                .background(Color(wsHex: bp.tintHex).opacity(0.14), in: Capsule())
                                        }
                                    }
                                    Text(bp.subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(9)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSelected ? BlockWorkspaceTheme.selectedRowFill(colorScheme, accent: accentColor) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(isSelected ? BlockWorkspaceTheme.selectedRowBorder(accent: accentColor) : Color.clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if !store.templatePages.isEmpty {
                        BlockWorkspaceHairline(.horizontal)
                            .padding(.vertical, 6)
                        HStack {
                            Text("我的自定义页面模板")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                            Spacer()
                        }
                        ForEach(store.templatePages) { userTpl in
                            HStack(spacing: 8) {
                                BlockWorkspaceIconBadge(icon: userTpl.icon, size: 26, glyphSize: 13, cornerRadius: 6)
                                Text(userTpl.displayTitle)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                Button("使用") {
                                    if let repo = store.pageRepository,
                                       let created = try? repo.instantiateTemplate(templateId: userTpl.id) {
                                        store.reloadAll()
                                        store.selectPage(created.id)
                                        onDismiss()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))
    }

    @ViewBuilder
    private var rightPreviewPane: some View {
        if let bp = activeBlueprint {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        BlockWorkspaceCoverBanner(coverStyle: bp.coverPreset.rawValue, height: 108, cornerRadius: 0)

                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                BlockWorkspaceIconBadge(
                                    icon: bp.icon,
                                    tintHex: bp.tintHex,
                                    size: 44,
                                    glyphSize: 22,
                                    cornerRadius: 11
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bp.category.title.uppercased())
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Color(wsHex: bp.tintHex))
                                    Text(bp.title)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                }
                            }

                            Text(bp.subtitle)
                                .font(.system(size: 13.5))
                                .foregroundStyle(BlockWorkspaceTheme.secondaryText)

                            if !bp.defaultProperties.isEmpty {
                                HStack(spacing: 8) {
                                    ForEach(bp.defaultProperties.sorted(by: { $0.key < $1.key }), id: \.key) { key, val in
                                        HStack(spacing: 4) {
                                            Text("\(key):")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                            Text(val)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
                                    }
                                }
                            }

                            BlockWorkspaceHairline(.horizontal)

                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(bp.previewBlocks) { block in
                                    templatePreviewBlockRow(block)
                                }

                                if bp.embedsInlineDatabase || bp.createsStandaloneDatabase {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "tablecells.fill")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Color(wsHex: bp.tintHex))
                                            Text("6 视图结构化数据库预览（Board · Table · Timeline · List · Calendar · Gallery）")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                        }
                                        HStack(spacing: 8) {
                                            ForEach(["To Do", "In Progress", "Done"], id: \.self) { stage in
                                                VStack(alignment: .leading, spacing: 5) {
                                                    Text(stage)
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .fill(BlockWorkspaceTheme.editorCanvas(colorScheme))
                                                        .frame(height: 32)
                                                        .overlay(
                                                            HStack {
                                                                Circle()
                                                                    .fill(Color(wsHex: bp.tintHex))
                                                                    .frame(width: 6, height: 6)
                                                                Text("示例冲刺事项")
                                                                    .font(.system(size: 11))
                                                                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                                                Spacer()
                                                            }
                                                            .padding(.horizontal, 8)
                                                        )
                                                }
                                                .padding(8)
                                                .frame(maxWidth: .infinity)
                                                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            }
                                        }
                                    }
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
                                    )
                                }
                            }
                        }
                        .padding(24)
                    }
                }

                BlockWorkspaceHairline(.horizontal)

                HStack(spacing: 10) {
                    if let targetId = targetPageId,
                       !bp.createsStandaloneDatabase,
                       let targetPage = store.pages.first(where: { $0.id == targetId }) {
                        Button {
                            _ = store.instantiateBlueprint(
                                bp,
                                applyToExistingPageId: targetPage.id,
                                selectImmediately: true
                            )
                            onDismiss()
                        } label: {
                            Label("套用到当前页「\(targetPage.displayTitle)」", systemImage: "arrow.down.doc")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                    }

                    Spacer()

                    Button("取消", action: onDismiss)
                        .buttonStyle(.bordered)

                    Button {
                        _ = store.instantiateBlueprint(bp, selectImmediately: true)
                        onDismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                            Text(bp.createsStandaloneDatabase ? "创建此多视图数据库" : "使用此模板新建页面")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                Text("未找到匹配的模板")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func templatePreviewBlockRow(_ block: PageBlock) -> some View {
        switch block.type {
        case .callout:
            HStack(alignment: .top, spacing: 8) {
                Text(block.calloutIcon)
                    .font(.system(size: 14))
                Text(block.ownPlainText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                Color(wsHex: colorScheme == .dark ? block.colorTone.darkBackgroundHex : block.colorTone.lightBackgroundHex),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )

        case .heading1, .heading2, .heading3:
            Text(block.ownPlainText)
                .font(.system(size: block.type == .heading1 ? 17 : (block.type == .heading2 ? 15 : 13.5), weight: .bold))
                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                .padding(.top, 4)

        case .todo:
            HStack(spacing: 7) {
                Image(systemName: block.isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(block.isChecked ? accentColor : BlockWorkspaceTheme.secondaryText)
                Text(block.ownPlainText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
            }

        case .columnList:
            HStack(alignment: .top, spacing: 10) {
                ForEach(block.columns) { col in
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(col.blocks) { inner in
                            Text("• \(inner.ownPlainText)")
                                .font(.system(size: 12))
                                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 0.75)
                    )
                }
            }

        case .divider:
            BlockWorkspaceHairline(.horizontal)
                .padding(.vertical, 3)

        case .codeBlock:
            Text(block.ownPlainText)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

        default:
            Text(block.ownPlainText)
                .font(.system(size: 12.5))
                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
        }
    }
}

// MARK: - Deleted Pages Trash Recovery Sheet

public struct BlockWorkspaceTrashSheet: View {
    @ObservedObject public var store: BlockWorkspaceStore
    public let accentColor: Color
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var filterQuery: String = ""

    public init(
        store: BlockWorkspaceStore,
        accentColor: Color = Color(wsHex: "#007AFF"),
        onDismiss: @escaping () -> Void
    ) {
        self.store = store
        self.accentColor = accentColor
        self.onDismiss = onDismiss
    }

    private var filteredTrash: [BlockPage] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.deletedPages }
        return store.deletedPages.filter { $0.displayTitle.lowercased().contains(q) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("页面回收站 (\(store.deletedPages.count))", systemImage: "trash")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                if !store.deletedPages.isEmpty {
                    Button(role: .destructive) {
                        store.emptyPageTrash()
                    } label: {
                        Text("清空回收站")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("完成", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .controlSize(.small)
            }
            .padding(14)
            .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))

            BlockWorkspaceHairline(.horizontal)

            if store.deletedPages.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 28))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    Text("回收站为空")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        TextField("搜索已删除的页面…", text: $filterQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.top, 10)

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(filteredTrash) { page in
                                HStack(spacing: 10) {
                                    BlockWorkspaceIconBadge(icon: page.icon, size: 26, glyphSize: 13, cornerRadius: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(page.displayTitle)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                        Text("删除于 \(BlockWorkspaceTimeFormatter.relativeUpdatedString(for: page.updatedAt))")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                    }
                                    Spacer()
                                    Button {
                                        store.restorePage(id: page.id)
                                    } label: {
                                        Label("恢复", systemImage: "arrow.uturn.backward")
                                            .font(.system(size: 12, weight: .medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button(role: .destructive) {
                                        store.permanentlyDeletePage(id: page.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }
        }
        .frame(width: 520, height: 420)
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
    }
}
