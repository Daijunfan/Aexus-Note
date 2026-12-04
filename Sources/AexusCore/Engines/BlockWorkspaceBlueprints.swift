import Foundation

public enum BlockWorkspaceTemplateCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all = "all"
    case essentials = "essentials"
    case engineering = "engineering"
    case research = "research"
    case reflection = "reflection"
    case databases = "databases"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .essentials: return "每日效率"
        case .engineering: return "研发与项目"
        case .research: return "学术精读"
        case .reflection: return "复盘手记"
        case .databases: return "多视图数据库"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .essentials: return "sun.max"
        case .engineering: return "hammer"
        case .research: return "sparkles.rectangle.stack"
        case .reflection: return "leaf"
        case .databases: return "tablecells"
        }
    }
}

public struct BlockWorkspaceStarterBlueprint: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: BlockWorkspaceTemplateCategory
    public let icon: String
    public let tintHex: String
    public let coverPreset: BlockPageCoverPreset
    public let isFullWidth: Bool
    public let createsStandaloneDatabase: Bool
    public let embedsInlineDatabase: Bool
    public let previewBlocks: [PageBlock]
    public let defaultProperties: [String: String]

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: BlockWorkspaceTemplateCategory,
        icon: String,
        tintHex: String,
        coverPreset: BlockPageCoverPreset,
        isFullWidth: Bool = false,
        createsStandaloneDatabase: Bool = false,
        embedsInlineDatabase: Bool = false,
        previewBlocks: [PageBlock],
        defaultProperties: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.icon = icon
        self.tintHex = tintHex
        self.coverPreset = coverPreset
        self.isFullWidth = isFullWidth
        self.createsStandaloneDatabase = createsStandaloneDatabase
        self.embedsInlineDatabase = embedsInlineDatabase
        self.previewBlocks = previewBlocks
        self.defaultProperties = defaultProperties
    }
}

public extension BlockWorkspaceBridge {
    static let starterBlueprints: [BlockWorkspaceStarterBlueprint] = [
        BlockWorkspaceStarterBlueprint(
            id: "daily-brief",
            title: "今日情报与行动手记",
            subtitle: "聚合每日三要事、跨模块精读摘录与快速复盘，让一天专注有序。",
            category: .essentials,
            icon: "sun.max.fill",
            tintHex: "#FF9500",
            coverPreset: .sand,
            isFullWidth: false,
            previewBlocks: [
                .callout("聚焦高价值信号：记录今日最关键的判断、待办与文献溯源。", icon: "☀️", tone: .orange),
                .heading2("今日关键三要事"),
                .todo("推进最核心的架构或研究突破", isChecked: false),
                .todo("审阅 MarginNote 精读摘录并沉淀结论", isChecked: false),
                .todo("晚间 10 分钟清空收件箱与明日排期", isChecked: false),
                .divider(),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("关键线索与灵感"),
                        .bulletList("记录随时浮现的设计直觉与证据链接")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("决策与风险备忘"),
                        .bulletList("明确取舍依据与边界条件")
                    ])
                ]),
                .quote("少一点碎片忙碌，多一点可复利的深度产出。")
            ],
            defaultProperties: ["Type": "Daily Brief", "Status": "Active"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "product-sprint",
            title: "产品研发冲刺工作台",
            subtitle: "多列目标对齐 + 页面内直接嵌入 6 视图任务数据库（看板/表格/甘特时间线）。",
            category: .engineering,
            icon: "rocket.fill",
            tintHex: "#007AFF",
            coverPreset: .ocean,
            isFullWidth: true,
            embedsInlineDatabase: true,
            previewBlocks: [
                .callout("冲刺北极星：用一页统合产品目标、验收红线与实时多视图研发看板。", icon: "🚀", tone: .blue),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("核心交付目标"),
                        .bulletList("端到端打通核心用户工作流"),
                        .bulletList("保持 120Hz 丝滑帧率与零数据回归")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("发布验收标准"),
                        .todo("核心模块单元测试 100% 绿灯", isChecked: true),
                        .todo("深浅色 Apple Notes 质感走查通过", isChecked: false)
                    ])
                ]),
                .divider(),
                .heading2("冲刺任务多视图数据库")
            ],
            defaultProperties: ["Cycle": "Sprint 1", "Owner": "Core Team"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "paper-deep-read",
            title: "学术论文精读与复现矩阵",
            subtitle: "结构化拆解研究问题、核心方法、双栏证据对照与可折叠假设验证清单。",
            category: .research,
            icon: "sparkles.rectangle.stack",
            tintHex: "#AF52DE",
            coverPreset: .dusk,
            isFullWidth: false,
            previewBlocks: [
                .callout("先用自己的话复述核心机制，再判断哪些假设值得动手实验验证。", icon: "🔬", tone: .purple),
                .heading2("1. 核心问题与核心贡献"),
                .bulletList("作者试图解决什么本质瓶颈？与既有范式的边界差异是什么？"),
                .heading2("2. 方法机制与证据对照"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("关键算法 / 架构设计"),
                        .bulletList("输入表征与目标函数构造"),
                        .equation("\\mathcal{L}_{\\text{total}} = \\mathcal{L}_{\\text{task}} + \\lambda \\|\\theta\\|_2^2")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("实验增益与适用边界"),
                        .bulletList("主实验消融增益与算力开销"),
                        .bulletList("潜在失效场景与极端条件")
                    ])
                ]),
                .toggle("展开：待复现实验与延伸 Idea", isExpanded: true, children: [
                    .todo("在本地跑通最小基线对比实验", isChecked: false),
                    .todo("将核心定理与批注推送至 Study 闪卡复习", isChecked: false)
                ])
            ],
            defaultProperties: ["Domain": "AI / Systems", "Venue": "2026", "Reading Status": "Deep Reading"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "engineering-rfc",
            title: "系统架构设计提案 (RFC)",
            subtitle: "含三列备选方案权衡分栏、代码接口契约、复杂度公式与上线检查单。",
            category: .engineering,
            icon: "cpu.fill",
            tintHex: "#5856D6",
            coverPreset: .midnight,
            isFullWidth: true,
            previewBlocks: [
                .callout("提案摘要：明确要解决的系统瓶颈、数据不变量与向后兼容迁移策略。", icon: "🧭", tone: .purple),
                .heading2("备选架构方案对比"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.34, blocks: [
                        .heading3("方案 A · 保守演进"),
                        .bulletList("优点：改动面最小"),
                        .bulletList("局限：扩展性受限")
                    ]),
                    PageColumn(widthRatio: 0.33, blocks: [
                        .heading3("方案 B · 纯原生重构（推荐）"),
                        .bulletList("优点：零外部依赖、SQLite WAL 强一致"),
                        .bulletList("代价：需补齐迁移单测")
                    ]),
                    PageColumn(widthRatio: 0.33, blocks: [
                        .heading3("风险与回滚预案"),
                        .todo("验证老版本数据无损升级", isChecked: true),
                        .todo("压测千级节点渲染延迟 < 8ms", isChecked: false)
                    ])
                ]),
                .heading2("核心接口契约示例"),
                .codeBlock("public protocol WorkspaceBridgeProtocol: Sendable {\n    func syncCrossSpaceEntities() async throws\n}", language: "swift"),
                .divider(),
                .todo("完成跨团队架构评审并冻结签名", isChecked: false)
            ],
            defaultProperties: ["RFC": "RFC-001", "Status": "Draft"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "weekly-review",
            title: "每周复盘与能量手账",
            subtitle: "盘点本周高光成果、能量充放电对照与下周聚焦目标。",
            category: .reflection,
            icon: "leaf.fill",
            tintHex: "#34C759",
            coverPreset: .sage,
            isFullWidth: false,
            previewBlocks: [
                .callout("给过去一周清晰的收尾，为下一周腾出心流空间。", icon: "🌿", tone: .green),
                .heading2("本周三个高光收获"),
                .numberedList("完成了哪项最有价值的核心交付？"),
                .numberedList("验证了哪一个关键认知或方法？"),
                .numberedList("有哪些值得记录的协作瞬间？"),
                .heading2("精力与节奏审计"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .callout("让我进入心流与充电的事", icon: "⚡", tone: .green),
                        .bulletList("大块无打扰的深度构建时间")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .callout("消耗注意力且需精简的事", icon: "🧹", tone: .yellow),
                        .bulletList("碎片化上下文切换")
                    ])
                ]),
                .heading2("下周只抓三件事"),
                .todo("头号里程碑闭环", isChecked: false),
                .todo("保持深度阅读与闪卡巩固", isChecked: false),
                .todo("留出运动与恢复空间", isChecked: false)
            ],
            defaultProperties: ["Cadence": "Weekly", "Mood": "Focused"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "structured-project-db",
            title: "全屏 6 视图项目数据库",
            subtitle: "独立创建支持 Board 看板、Table 表格、Timeline 甘特图、Calendar 日历、Gallery 画廊与公式汇总的数据库。",
            category: .databases,
            icon: "tablecells.fill",
            tintHex: "#00C7BE",
            coverPreset: .aurora,
            isFullWidth: true,
            createsStandaloneDatabase: true,
            previewBlocks: [
                .callout("包含 6 种实时联动视图（Board / Table / Timeline / List / Calendar / Gallery）、自定义属性列与自动公式汇总。", icon: "📊", tone: .blue)
            ]
        )
    ]
}
