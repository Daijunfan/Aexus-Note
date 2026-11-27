import SwiftUI
import AexusCore

// MARK: - Notion-Style Home Command Deck (`BlockWorkspaceHomeView`)

public struct BlockWorkspaceHomeView: View {
    @ObservedObject public var store: BlockWorkspaceStore
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var captureText: String = ""
    @State private var captureAsTodo: Bool = true
    @State private var todoFilter: TodoFilterMode = .pending

    public enum TodoFilterMode: String, CaseIterable, Identifiable {
        case pending = "待完成"
        case done = "已完成"
        case all = "全部"
        public var id: String { rawValue }
    }

    public init(
        store: BlockWorkspaceStore,
        accentColor: Color = Color(wsHex: "#007AFF")
    ) {
        self.store = store
        self.accentColor = accentColor
    }

    private var filteredTodos: [BlockWorkspaceTodoItem] {
        switch todoFilter {
        case .pending:
            return store.workspaceTodos.filter { !$0.isChecked }
        case .done:
            return store.workspaceTodos.filter(\.isChecked)
        case .all:
            return store.workspaceTodos
        }
    }

    private var pendingCount: Int {
        store.workspaceTodos.filter { !$0.isChecked }.count
    }

    private var completedCount: Int {
        store.workspaceTodos.filter(\.isChecked).count
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                heroGreetingHeader
                quickCaptureBar
                recentPagesSection
                databasesQuickShelf
                aggregatedTodosSection
                starterBlueprintsSection
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 30)
            .frame(maxWidth: .infinity)
        }
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
    }

    // MARK: 1. Time-Aware Hero Header

    private var heroGreetingHeader: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(BlockWorkspaceTimeFormatter.subtitle())
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text("\(BlockWorkspaceTimeFormatter.greeting())，开始结构化思考与推进")
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    _ = store.openOrCreateTodayDailyBrief()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color(wsHex: "#FF9500"))
                        Text("今日手记")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    _ = store.createPage(title: "无标题页面", icon: "doc.richtext", coverStyle: BlockWorkspaceCoverPreset.paper.rawValue)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("新建页面")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 2. Instant Quick Capture Bar -> Today's Brief

    private var quickCaptureBar: some View {
        HStack(spacing: 10) {
            Button {
                captureAsTodo.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: captureAsTodo ? "checkmark.square.fill" : "lightbulb.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(captureAsTodo ? accentColor : Color(wsHex: "#E5A900"))
                    Text(captureAsTodo ? "速记待办" : "速记灵感")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BlockWorkspaceTheme.primaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("点击切换速记为待办事项或灵感要点")

            TextField(
                captureAsTodo ? "输入待办事项，按回车一键写入「今日手记」…" : "输入关键灵感或线索，按回车沉淀至「今日手记」…",
                text: $captureText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .onSubmit {
                submitQuickCapture()
            }

            if !captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: submitQuickCapture) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
        )
    }

    private func submitQuickCapture() {
        let trimmed = captureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.quickCaptureToDailyBrief(text: trimmed, asTodo: captureAsTodo)
        captureText = ""
    }

    // MARK: 3. Recent Pages Grid

    private var recentPagesSection: some View {
        let items = store.recentPages
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("最近访问页面", systemImage: "clock")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                Spacer()
                Text("\(store.pages.count) 篇页面")
                    .font(.system(size: 12))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
            }

            if items.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 20))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    Text("尚无块级页面，可点击右上角「新建页面」或从下方精选蓝图一键开启。")
                        .font(.system(size: 13))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    Spacer()
                }
                .padding(16)
                .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 215, maximum: 290), spacing: 12)], spacing: 12) {
                    ForEach(items.prefix(6)) { page in
                        RecentBlockPageCard(page: page, accentColor: accentColor) {
                            store.selectPage(page.id)
                        }
                    }
                }
            }
        }
    }

    // MARK: 4. Structured Multi-View Databases Shelf

    private var databasesQuickShelf: some View {
        let dbs = store.allDatabases
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("多视图结构化数据库", systemImage: "tablecells")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                Spacer()
                Button {
                    _ = store.createStructuredDatabase(title: "新建项目数据库", selectImmediately: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("新建数据库")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            }

            if dbs.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.split.3x1")
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    Text("支持 Board 看板、Table 表格、Timeline 时间线、Calendar 日历、Gallery 画廊与公式计算列。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    Spacer()
                }
                .padding(14)
                .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(dbs) { db in
                            Button {
                                store.selectDatabase(db.id)
                            } label: {
                                HStack(spacing: 10) {
                                    BlockWorkspaceIconBadge(
                                        icon: db.icon,
                                        tintHex: db.colorHex,
                                        size: 34,
                                        glyphSize: 15,
                                        cornerRadius: 8
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(db.title)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text("6 视图")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color(wsHex: db.colorHex))
                                            if let host = store.hostPage(forDatabase: db.id) {
                                                Text("· 内嵌于 \(host.displayTitle)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(width: 250, alignment: .leading)
                                .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 5. Cross-Page Aggregated Action Items

    private var aggregatedTodosSection: some View {
        let shown = Array(filteredTodos.prefix(8))
        let total = store.workspaceTodos.count
        let pct = total > 0 ? Int(round(Double(completedCount) / Double(total) * 100.0)) : 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("全局页面待办聚合", systemImage: "checklist")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)

                if total > 0 {
                    Text("\(completedCount)/\(total) · \(pct)%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.12), in: Capsule())
                }

                Spacer()

                HStack(spacing: 4) {
                    ForEach(TodoFilterMode.allCases) { mode in
                        let active = (todoFilter == mode)
                        Button {
                            todoFilter = mode
                        } label: {
                            Text(mode == .pending ? "待完成 (\(pendingCount))" : mode.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.secondaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? BlockWorkspaceTheme.secondaryChip(colorScheme) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(spacing: 0) {
                if shown.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal")
                            .foregroundStyle(Color(wsHex: "#34C759"))
                        Text(todoFilter == .pending ? "当前所有页面待办均已清爽闭环！" : "暂无匹配的页面待办事项。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        Spacer()
                    }
                    .padding(14)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { idx, item in
                        HStack(spacing: 10) {
                            Button {
                                store.toggleWorkspaceTodo(item)
                            } label: {
                                Image(systemName: item.isChecked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(item.isChecked ? accentColor : BlockWorkspaceTheme.secondaryText)
                            }
                            .buttonStyle(.plain)

                            Text(item.text)
                                .font(.system(size: 13))
                                .strikethrough(item.isChecked, color: BlockWorkspaceTheme.tertiaryText)
                                .foregroundStyle(item.isChecked ? BlockWorkspaceTheme.tertiaryText : BlockWorkspaceTheme.primaryText)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Button {
                                store.selectPage(item.pageId)
                            } label: {
                                HStack(spacing: 4) {
                                    BlockWorkspaceIconBadge(icon: item.pageIcon, size: 16, glyphSize: 9.5, cornerRadius: 4)
                                    Text(item.pageTitle)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("跳转到所属页面「\(item.pageTitle)」")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        if idx < shown.count - 1 {
                            BlockWorkspaceHairline(.horizontal)
                                .padding(.leading, 38)
                        }
                    }
                }
            }
            .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
            )
        }
    }

    // MARK: 6. Starter Blueprints Strip

    private var starterBlueprintsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("精选起步蓝图 (Templates)", systemImage: "sparkles")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                Spacer()
                Button {
                    store.templateTargetPageId = nil
                    store.isTemplateGalleryPresented = true
                } label: {
                    HStack(spacing: 4) {
                        Text("浏览全部模板")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 320), spacing: 12)], spacing: 12) {
                ForEach(BlockWorkspaceStore.starterBlueprints) { bp in
                    Button {
                        _ = store.instantiateBlueprint(bp, selectImmediately: true)
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            BlockWorkspaceIconBadge(
                                icon: bp.icon,
                                tintHex: bp.tintHex,
                                size: 36,
                                glyphSize: 17,
                                cornerRadius: 9
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bp.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                    .lineLimit(1)
                                Text(bp.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(BlockWorkspaceTheme.elevatedCard(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Recent Page Card Subview

private struct RecentBlockPageCard: View {
    let page: BlockPage
    let accentColor: Color
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        let stats = page.stats
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                BlockWorkspaceCoverBanner(coverStyle: page.coverStyle, height: 42, cornerRadius: 0)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        BlockWorkspaceIconBadge(icon: page.icon, size: 24, glyphSize: 12.5, cornerRadius: 6)
                        Text(page.displayTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if page.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color(wsHex: "#E5A900"))
                        }
                    }

                    Text(page.snippet.isEmpty ? "空白页面 — 点击进入输入 / 插入块或分栏…" : page.snippet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(height: 30, alignment: .topLeading)

                    HStack(spacing: 6) {
                        Text(BlockWorkspaceTimeFormatter.relativeUpdatedString(for: page.updatedAt))
                            .font(.system(size: 11))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                        Spacer()
                        if stats.todoTotal > 0 {
                            Text("✓ \(stats.todoCompleted)/\(stats.todoTotal)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(accentColor.opacity(0.12), in: Capsule())
                        }
                    }
                }
                .padding(11)
            }
            .background(BlockWorkspaceTheme.elevatedCard(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isHovered ? accentColor.opacity(0.45) : BlockWorkspaceTheme.divider(colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
