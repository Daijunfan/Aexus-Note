import SwiftUI
import AexusCore

// MARK: - Bilingual Starter Blueprint Localization Helper

internal extension BlockWorkspaceStarterBlueprint {
    var localizedForCurrentLanguage: BlockWorkspaceStarterBlueprint {
        guard L10n.isEnglish else {
            return localizedChineseVariant
        }
        return localizedEnglishVariant
    }

    private var localizedChineseVariant: BlockWorkspaceStarterBlueprint {
        switch id {
        case "daily-brief":
            return BlockWorkspaceStarterBlueprint(
                id: id, title: title, subtitle: subtitle, category: category,
                icon: icon, tintHex: tintHex, coverPreset: coverPreset,
                isFullWidth: isFullWidth, createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase, previewBlocks: previewBlocks,
                defaultProperties: ["类型": "今日手记", "状态": "进行中"]
            )
        case "product-sprint":
            return BlockWorkspaceStarterBlueprint(
                id: id, title: title, subtitle: subtitle, category: category,
                icon: icon, tintHex: tintHex, coverPreset: coverPreset,
                isFullWidth: isFullWidth, createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase, previewBlocks: previewBlocks,
                defaultProperties: ["周期": "冲刺 1", "负责人": "核心研发团队"]
            )
        case "paper-deep-read":
            return BlockWorkspaceStarterBlueprint(
                id: id, title: title, subtitle: subtitle, category: category,
                icon: icon, tintHex: tintHex, coverPreset: coverPreset,
                isFullWidth: isFullWidth, createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase, previewBlocks: previewBlocks,
                defaultProperties: ["领域": "AI / 系统", "年份": "2026", "精读状态": "深度精读"]
            )
        case "engineering-rfc":
            return BlockWorkspaceStarterBlueprint(
                id: id, title: title, subtitle: subtitle, category: category,
                icon: icon, tintHex: tintHex, coverPreset: coverPreset,
                isFullWidth: isFullWidth, createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase, previewBlocks: previewBlocks,
                defaultProperties: ["提案编号": "RFC-001", "状态": "草稿"]
            )
        case "weekly-review":
            return BlockWorkspaceStarterBlueprint(
                id: id, title: title, subtitle: subtitle, category: category,
                icon: icon, tintHex: tintHex, coverPreset: coverPreset,
                isFullWidth: isFullWidth, createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase, previewBlocks: previewBlocks,
                defaultProperties: ["节奏": "每周", "状态": "专注"]
            )
        default:
            return self
        }
    }

    private var localizedEnglishVariant: BlockWorkspaceStarterBlueprint {
        switch id {
        case "daily-brief":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Daily Brief & Action Log",
                subtitle: "Bring together your top 3 priorities, study excerpts, and quick reflection for a focused day.",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Focus on high-signal work: capture today's key decisions, to-dos, and study references.", icon: "☀️", tone: .orange),
                    .heading2("Top 3 Priorities Today"),
                    .todo("Advance the most important architecture or research milestone", isChecked: false),
                    .todo("Review MarginNote study excerpts and synthesize takeaways", isChecked: false),
                    .todo("Spend 10 minutes in the evening clearing inbox and planning tomorrow", isChecked: false),
                    .divider(),
                    .columnList(columns: [
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading3("Key Signals & Ideas"),
                            .bulletList("Capture design intuitions and supporting links as they emerge")
                        ]),
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading3("Decisions & Risks"),
                            .bulletList("Document trade-offs and boundary conditions clearly")
                        ])
                    ]),
                    .quote("Less fragmented busywork, more compounding deep output.")
                ],
                defaultProperties: ["Type": "Daily Brief", "Status": "Active"]
            )
        case "product-sprint":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Product Sprint Workspace",
                subtitle: "Multi-column goal alignment plus an inline 6-view task database (Board / Table / Timeline).",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Sprint North Star: unify product goals, release gates, and a live multi-view task board on one page.", icon: "🚀", tone: .blue),
                    .columnList(columns: [
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading2("Core Deliverables"),
                            .bulletList("Complete core user workflows end-to-end"),
                            .bulletList("Maintain 120Hz responsiveness with zero data regressions")
                        ]),
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading2("Release Criteria"),
                            .todo("Core module tests 100% green", isChecked: true),
                            .todo("Light & dark macOS visual polish review passed", isChecked: false)
                        ])
                    ]),
                    .divider(),
                    .heading2("Sprint Multi-View Task Database")
                ],
                defaultProperties: ["Cycle": "Sprint 1", "Owner": "Core Team"]
            )
        case "paper-deep-read":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Paper Deep-Read & Repro Matrix",
                subtitle: "Break down research questions, methods, side-by-side evidence, and a collapsible hypothesis checklist.",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Restate the core mechanism in your own words first, then decide which hypotheses are worth verifying.", icon: "🔬", tone: .purple),
                    .heading2("1. Core Problem & Contributions"),
                    .bulletList("What fundamental bottleneck is being solved, and how does it differ from prior work?"),
                    .heading2("2. Method & Evidence Comparison"),
                    .columnList(columns: [
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading3("Key Algorithm / Architecture"),
                            .bulletList("Input representation and objective formulation"),
                            .equation("\\mathcal{L}_{\\text{total}} = \\mathcal{L}_{\\text{task}} + \\lambda \\|\\theta\\|_2^2")
                        ]),
                        PageColumn(widthRatio: 0.5, blocks: [
                            .heading3("Empirical Gains & Limits"),
                            .bulletList("Ablation improvements and compute overhead"),
                            .bulletList("Potential failure modes and edge cases")
                        ])
                    ]),
                    .toggle("Expand: Reproduction & Follow-up Ideas", isExpanded: true, children: [
                        .todo("Run minimal baseline comparison locally", isChecked: false),
                        .todo("Send key theorems and notes to Study Reader", isChecked: false)
                    ])
                ],
                defaultProperties: ["Domain": "AI / Systems", "Venue": "2026", "Reading Status": "Deep Reading"]
            )
        case "engineering-rfc":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Architecture Design RFC",
                subtitle: "3-column option trade-offs, Swift interface contract, complexity notes, and launch checklist.",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Proposal Summary: define the system bottleneck, data invariants, and backward-compatible migration plan.", icon: "🧭", tone: .purple),
                    .heading2("Architecture Options Comparison"),
                    .columnList(columns: [
                        PageColumn(widthRatio: 0.34, blocks: [
                            .heading3("Option A · Incremental"),
                            .bulletList("Pros: minimal surface area"),
                            .bulletList("Cons: limited extensibility")
                        ]),
                        PageColumn(widthRatio: 0.33, blocks: [
                            .heading3("Option B · Native Refactor (Recommended)"),
                            .bulletList("Pros: zero external deps, strong SQLite WAL consistency"),
                            .bulletList("Cost: add migration test coverage")
                        ]),
                        PageColumn(widthRatio: 0.33, blocks: [
                            .heading3("Risks & Rollback Plan"),
                            .todo("Verify lossless migration from legacy data", isChecked: true),
                            .todo("Benchmark 1k-node render latency < 8ms", isChecked: false)
                        ])
                    ]),
                    .heading2("Core Interface Contract"),
                    .codeBlock("public protocol WorkspaceBridgeProtocol: Sendable {\n    func syncCrossSpaceEntities() async throws\n}", language: "swift"),
                    .divider(),
                    .todo("Complete cross-team review and freeze signatures", isChecked: false)
                ],
                defaultProperties: ["RFC": "RFC-001", "Status": "Draft"]
            )
        case "weekly-review":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Weekly Review & Energy Journal",
                subtitle: "Reflect on weekly highlights, energy boosters vs. drains, and top 3 focus goals for next week.",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Close the loop on this week cleanly to create flow space for next week.", icon: "🌿", tone: .green),
                    .heading2("Three Highlights This Week"),
                    .numberedList("What was the most impactful deliverable shipped?"),
                    .numberedList("Which key insight or method was validated?"),
                    .numberedList("What collaboration moments are worth remembering?"),
                    .heading2("Energy & Rhythm Audit"),
                    .columnList(columns: [
                        PageColumn(widthRatio: 0.5, blocks: [
                            .callout("What energized me and created flow", icon: "⚡", tone: .green),
                            .bulletList("Uninterrupted deep building blocks")
                        ]),
                        PageColumn(widthRatio: 0.5, blocks: [
                            .callout("What drained focus and should be trimmed", icon: "🧹", tone: .yellow),
                            .bulletList("Fragmented context switching")
                        ])
                    ]),
                    .heading2("Top 3 Goals for Next Week"),
                    .todo("Close the #1 milestone", isChecked: false),
                    .todo("Keep up deep reading and synthesis", isChecked: false),
                    .todo("Protect exercise and recovery time", isChecked: false)
                ],
                defaultProperties: ["Cadence": "Weekly", "Mood": "Focused"]
            )
        case "structured-project-db":
            return BlockWorkspaceStarterBlueprint(
                id: id,
                title: "Full-Screen 6-View Project Database",
                subtitle: "Standalone database with Board, Table, Timeline, Calendar, Gallery views and formula rollups.",
                category: category,
                icon: icon,
                tintHex: tintHex,
                coverPreset: coverPreset,
                isFullWidth: isFullWidth,
                createsStandaloneDatabase: createsStandaloneDatabase,
                embedsInlineDatabase: embedsInlineDatabase,
                previewBlocks: [
                    .callout("Includes 6 synced views (Board / Table / Timeline / List / Calendar / Gallery), custom properties, and formula summaries.", icon: "📊", tone: .blue)
                ],
                defaultProperties: defaultProperties
            )
        default:
            return self
        }
    }
}

// MARK: - Notion-Grade Template Gallery Sheet & Trash Recovery Sheet

public struct BlockWorkspaceTemplateGallerySheet: View {
    @ObservedObject public var store: BlockWorkspaceStore
    public let targetPageId: UUID?
    public let accentColor: Color
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @Namespace private var categoryNamespace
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
        return BlockWorkspaceStore.starterBlueprints.compactMap { raw in
            let bp = raw.localizedForCurrentLanguage
            let matchesCat = (selectedCategory == .all) || (bp.category == selectedCategory)
            guard matchesCat else { return nil }
            guard !q.isEmpty else { return bp }
            let matched = bp.title.lowercased().contains(q)
                || bp.subtitle.lowercased().contains(q)
                || bp.category.localizedTitle.lowercased().contains(q)
                || raw.title.lowercased().contains(q)
                || raw.subtitle.lowercased().contains(q)
                || raw.category.title.lowercased().contains(q)
            return matched ? bp : nil
        }
    }

    private var activeBlueprint: BlockWorkspaceStarterBlueprint? {
        filteredBlueprints.first(where: { $0.id == selectedBlueprintId }) ?? filteredBlueprints.first
    }

    public var body: some View {
        let _ = l10n.language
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
                Text(L10n.t("Notion 页面与多视图数据库模板中心", "Page & Multi-View Database Templates"))
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                Text(L10n.t("精选 6 套科研、工程研发与每日复盘结构化工作流蓝图", "6 curated blueprints for research, engineering, and daily reviews"))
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
                TextField(L10n.t("搜索模板名称或场景…", "Search templates or workflows…"), text: $searchQuery)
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
                            withAnimation(AexusMotion.snappySpring) {
                                selectedCategory = cat
                            }
                        } label: {
                            Text(cat.localizedTitle)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : BlockWorkspaceTheme.secondaryText)
                                .padding(.horizontal, 9.5)
                                .padding(.vertical, 4.5)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(accentColor)
                                            .matchedGeometryEffect(id: "tplCategoryPill", in: categoryNamespace)
                                    } else {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(BlockWorkspaceTheme.secondaryChip(colorScheme))
                                    }
                                }
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 6.5))
                        .aexusPointingHand()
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
                                            Text(L10n.t("数据", "DB"))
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
                            Text(L10n.t("我的自定义页面模板", "My Custom Page Templates"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                            Spacer()
                        }
                        ForEach(store.templatePages) { userTpl in
                            HStack(spacing: 8) {
                                BlockWorkspaceIconBadge(icon: userTpl.icon, size: 26, glyphSize: 13, cornerRadius: 6)
                                Text(userTpl.localizedDisplayTitle)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    if let repo = store.pageRepository,
                                       let created = try? repo.instantiateTemplate(templateId: userTpl.id) {
                                        store.reloadAll()
                                        store.selectPage(created.id)
                                        onDismiss()
                                    }
                                } label: {
                                    Text(L10n.t("使用", "Use"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                                .aexusPointingHand()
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
                                    Text(bp.category.localizedTitle.uppercased())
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
                                            Text(L10n.t("6 视图结构化数据库预览（看板 · 表格 · 时间线 · 列表 · 日历 · 画廊）", "6-View Structured Database Preview (Board · Table · Timeline · List · Calendar · Gallery)"))
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                        }
                                        HStack(spacing: 8) {
                                            ForEach([L10n.t("待办", "To Do"), L10n.t("进行中", "In Progress"), L10n.t("已完成", "Done")], id: \.self) { stage in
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
                                                                Text(L10n.t("示例冲刺事项", "Sample sprint task"))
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
                            Label(L10n.t("套用到当前页「\(targetPage.localizedDisplayTitle)」", "Apply to \"\(targetPage.localizedDisplayTitle)\""), systemImage: "arrow.down.doc")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6.5)
                                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 0.85)
                                )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 8))
                        .aexusPointingHand()
                    }

                    Spacer()

                    Button(action: onDismiss) {
                        Text(L10n.t("取消", "Cancel"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6.5)
                            .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 8))
                    .aexusPointingHand()

                    Button {
                        _ = store.instantiateBlueprint(bp, selectImmediately: true)
                        onDismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                            Text(bp.createsStandaloneDatabase ? L10n.t("创建此多视图数据库", "Create Multi-View Database") : L10n.t("使用此模板新建页面", "Create Page from Template"))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 8))
                    .aexusPointingHand()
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
                Text(L10n.t("未找到匹配的模板", "No matching templates"))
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
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var filterQuery: String = ""
    @State private var isEmptyTrashConfirmationPresented: Bool = false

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
        return store.deletedPages.filter { $0.localizedDisplayTitle.lowercased().contains(q) }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            HStack {
                Label(L10n.t("页面回收站 (\(store.deletedPages.count))", "Page Trash (\(store.deletedPages.count))"), systemImage: "trash")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                if !store.deletedPages.isEmpty {
                    Button(role: .destructive) {
                        isEmptyTrashConfirmationPresented = true
                    } label: {
                        Text(L10n.t("清空回收站", "Empty Trash"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                    .aexusPointingHand()
                }
                Button(action: onDismiss) {
                    Text(L10n.t("完成", "Done"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .aexusPointingHand()
            }
            .padding(14)
            .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))

            BlockWorkspaceHairline(.horizontal)

            if store.deletedPages.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 28))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    Text(L10n.t("回收站为空", "Trash is empty"))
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
                        TextField(L10n.t("搜索已删除的页面…", "Search deleted pages…"), text: $filterQuery)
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
                                        Text(page.localizedDisplayTitle)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                        Text(L10n.t("删除于 \(BlockWorkspaceTimeFormatter.relativeUpdatedString(for: page.updatedAt))", "Deleted \(BlockWorkspaceTimeFormatter.relativeUpdatedString(for: page.updatedAt))"))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                    }
                                    Spacer()
                                    Button {
                                        store.restorePage(id: page.id)
                                    } label: {
                                        Label(L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4.5)
                                            .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                    }
                                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                                    .aexusPointingHand()

                                    Button(role: .destructive) {
                                        store.permanentlyDeletePage(id: page.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Color.red)
                                            .frame(width: 28, height: 26)
                                            .background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                    }
                                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                                    .aexusPointingHand()
                                    .help(L10n.t("永久删除", "Delete Permanently"))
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
        .alert(L10n.t("清空页面回收站？", "Empty Page Trash?"), isPresented: $isEmptyTrashConfirmationPresented) {
            Button(L10n.t("永久删除全部", "Delete All Permanently"), role: .destructive) {
                store.emptyPageTrash()
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("将永久删除回收站中的 \(store.deletedPages.count) 个块页面，此操作无法撤销。", "\(store.deletedPages.count) deleted block pages will be permanently removed. This cannot be undone."))
        }
    }
}
