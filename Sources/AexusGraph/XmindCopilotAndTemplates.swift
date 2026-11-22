import Foundation
import SwiftUI
import AexusCore

// MARK: - Xmind SVIP Executive Template Gallery (8 One-Click Pro/SVIP Templates)

/// Curated Xmind SVIP templates that instantiate rich, linked Notes + ideal Structure, Theme, Markers, Labels, Boundaries & Gantt Schedules.
public enum XmindSVIPTemplate: String, CaseIterable, Hashable, Sendable, Identifiable {
    case swotMatrix
    case quarterlyOKR
    case fiveWOneH
    case productRoadmap
    case systemArchitecture
    case ishikawaRootCause
    case cornellStudy
    case executiveMeeting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .swotMatrix: return "SWOT Strategic Matrix"
        case .quarterlyOKR: return "Quarterly OKR Plan"
        case .fiveWOneH: return "5W1H Problem Analysis"
        case .productRoadmap: return "Product Launch Roadmap"
        case .systemArchitecture: return "System Architecture"
        case .ishikawaRootCause: return "Ishikawa Root Cause"
        case .cornellStudy: return "Cornell Study Map"
        case .executiveMeeting: return "Executive Meeting & Actions"
        }
    }

    public var subtitle: String {
        switch self {
        case .swotMatrix: return "Strengths, Weaknesses, Opportunities & Threats"
        case .quarterlyOKR: return "Objectives, Key Results & Gantt milestone tracking"
        case .fiveWOneH: return "Who, What, When, Where, Why & How breakdown"
        case .productRoadmap: return "Timeline milestones, sprints & launch readiness"
        case .systemArchitecture: return "Layered services, data stores & security flows"
        case .ishikawaRootCause: return "6M Fishbone cause-and-effect diagnostic chart"
        case .cornellStudy: return "Core concepts, formulas, cues & synthesis summary"
        case .executiveMeeting: return "Agenda, key decisions, owners & action items"
        }
    }

    public var category: String {
        switch self {
        case .swotMatrix, .quarterlyOKR: return "Strategy"
        case .fiveWOneH, .ishikawaRootCause: return "Analysis"
        case .productRoadmap, .executiveMeeting: return "Planning"
        case .systemArchitecture: return "Engineering"
        case .cornellStudy: return "Learning"
        }
    }

    public var recommendedDirection: DiagramFlowDirection {
        switch self {
        case .swotMatrix: return .matrix
        case .quarterlyOKR: return .leftToRight
        case .fiveWOneH: return .mindMap
        case .productRoadmap: return .timeline
        case .systemArchitecture: return .topToBottom
        case .ishikawaRootCause: return .fishbone
        case .cornellStudy: return .braceMap
        case .executiveMeeting: return .treeChart
        }
    }

    public var recommendedTheme: XmindColorTheme {
        switch self {
        case .swotMatrix: return .oceanBreeze
        case .quarterlyOKR: return .rainbow
        case .fiveWOneH: return .paperSketch
        case .productRoadmap: return .executiveSlate
        case .systemArchitecture: return .midnightAurora
        case .ishikawaRootCause: return .dawnPaper
        case .cornellStudy: return .botanicalSage
        case .executiveMeeting: return .sunsetCoral
        }
    }

    public var sticker: XmindSticker {
        switch self {
        case .swotMatrix: return .compass
        case .quarterlyOKR: return .target
        case .fiveWOneH: return .lightbulb
        case .productRoadmap: return .rocket
        case .systemArchitecture: return .gear
        case .ishikawaRootCause: return .bug
        case .cornellStudy: return .book
        case .executiveMeeting: return .team
        }
    }

    /// Generates a rich, ready-to-import `XmindImportedWorkbook` populated with authentic hierarchical topics, markers, labels, boundaries & summaries.
    public func buildWorkbook() -> XmindImportedWorkbook {
        switch self {
        case .swotMatrix:
            let s = XmindImportedTopic(title: "Strengths (优势)", marker: .star, labels: ["Internal"], boundaryTitle: "Core Moats", children: [
                XmindImportedTopic(title: "Native 120Hz performance", noteText: "Zero Electron overhead on Apple Silicon."),
                XmindImportedTopic(title: "Offline-first encrypted SQLite", noteText: "AES-GCM + WAL + FTS5 local speed.")
            ])
            let w = XmindImportedTopic(title: "Weaknesses (劣势)", marker: .warning, labels: ["Internal"], children: [
                XmindImportedTopic(title: "Mobile companion pending"),
                XmindImportedTopic(title: "Plugin ecosystem still growing")
            ])
            let o = XmindImportedTopic(title: "Opportunities (机会)", marker: .idea, labels: ["External"], children: [
                XmindImportedTopic(title: "Local-first AI knowledge synthesis"),
                XmindImportedTopic(title: "Cross-tool .xmind / OPML migration")
            ])
            let t = XmindImportedTopic(title: "Threats (威胁)", marker: .flag, labels: ["External"], children: [
                XmindImportedTopic(title: "Cloud lock-in competitors"),
                XmindImportedTopic(title: "Feature bloat diluting simplicity")
            ])
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "SWOT Strategic Analysis", noteText: "Quarterly competitive positioning review.", summaryTitle: "Double down on local speed + AI", children: [s, w, o, t]),
                relationships: [.init(sourceTopicId: s.sourceId, targetTopicId: o.sourceId, title: "Leverage for growth")]
            )

        case .quarterlyOKR:
            let o1 = XmindImportedTopic(title: "O1: Delight Power Users", marker: .priority1, labels: ["Q1", "Product"], boundaryTitle: "Product Pillar", summaryTitle: "Ship SVIP Parity", children: [
                XmindImportedTopic(title: "KR1: Pitch & Gantt adoption > 65%", marker: .task75, labels: ["Metric"]),
                XmindImportedTopic(title: "KR2: Zero-lag 120Hz canvas with 500+ nodes", marker: .task50, labels: ["Perf"])
            ])
            let o2 = XmindImportedTopic(title: "O2: Expand Ecosystem Interop", marker: .priority2, labels: ["Q1", "Growth"], children: [
                XmindImportedTopic(title: "KR1: 100% round-trip .xmind & OPML fidelity", marker: .task100),
                XmindImportedTopic(title: "KR2: Publish 8 SVIP executive templates", marker: .task75)
            ])
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "2026 Q1 OKRs", calloutText: "Review weekly in Gantt!", children: [o1, o2])
            )

        case .fiveWOneH:
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "5W1H Problem Breakdown", children: [
                    XmindImportedTopic(title: "Why (核心动机)", marker: .idea, children: [XmindImportedTopic(title: "Eliminate fragmented notes & mind maps")]),
                    XmindImportedTopic(title: "What (解决目标)", marker: .priority1, children: [XmindImportedTopic(title: "Unified SVIP thinking workspace")]),
                    XmindImportedTopic(title: "Who (核心用户)", marker: .star, children: [XmindImportedTopic(title: "Architects, PMs, researchers & founders")]),
                    XmindImportedTopic(title: "When (关键节点)", marker: .task50, children: [XmindImportedTopic(title: "Milestone reviews & live presentations")]),
                    XmindImportedTopic(title: "Where (使用场景)", children: [XmindImportedTopic(title: "Desktop focus sessions & pitch rooms")]),
                    XmindImportedTopic(title: "How (执行路径)", marker: .check, children: [XmindImportedTopic(title: "Iterative design + headless visual audits")])
                ])
            )

        case .productRoadmap:
            let p1 = XmindImportedTopic(title: "Phase 1: Core Engine", marker: .task100, labels: ["Shipped"], children: [
                XmindImportedTopic(title: "10 Structures & Dynamic Sizing", marker: .task100),
                XmindImportedTopic(title: "Boundaries, Summaries & Callouts", marker: .task100)
            ])
            let p2 = XmindImportedTopic(title: "Phase 2: Pro & SVIP", marker: .task75, labels: ["Active"], calloutText: "Current Sprint", children: [
                XmindImportedTopic(title: "Pitch Mode & HTML5 Deck", marker: .task100),
                XmindImportedTopic(title: "Gantt + Critical Path + Copilot", marker: .task75)
            ])
            let p3 = XmindImportedTopic(title: "Phase 3: Global Launch", marker: .task25, labels: ["Upcoming"], children: [
                XmindImportedTopic(title: "Public Launch & Case Studies", marker: .task0),
                XmindImportedTopic(title: "Enterprise Team Templates", marker: .task0)
            ])
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "2026 Product Roadmap", children: [p1, p2, p3])
            )

        case .systemArchitecture:
            let ui = XmindImportedTopic(title: "Presentation Layer (SwiftUI + AppKit)", labels: ["120Hz"], children: [
                XmindImportedTopic(title: "Hybrid Canvas & GPU Nodes"),
                XmindImportedTopic(title: "Pitch, Gantt & Outliner Views")
            ])
            let engine = XmindImportedTopic(title: "Core Layout & AI Engines", labels: ["Pure Swift"], boundaryTitle: "Zero-Dep Core", children: [
                XmindImportedTopic(title: "10-Structure Geometry & Routing"),
                XmindImportedTopic(title: "Local Copilot & CPM Scheduler")
            ])
            let storage = XmindImportedTopic(title: "Persistence & Interop", labels: ["SQLite WAL"], children: [
                XmindImportedTopic(title: "FTS5 Search & AES-GCM Vault"),
                XmindImportedTopic(title: ".xmind / OPML / Vector PDF / SVG")
            ])
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "System Architecture", children: [ui, engine, storage]),
                relationships: [.init(sourceTopicId: ui.sourceId, targetTopicId: storage.sourceId, title: "Reactive snapshots")]
            )

        case .ishikawaRootCause:
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "Release Latency Spike", calloutText: "Target < 16ms", children: [
                    XmindImportedTopic(title: "Code & Rendering", marker: .priority1, children: [
                        XmindImportedTopic(title: "Unbatched state publishes"),
                        XmindImportedTopic(title: "Excessive shadow blurs")
                    ]),
                    XmindImportedTopic(title: "Data & Queries", marker: .priority2, children: [
                        XmindImportedTopic(title: "Unindexed joins"),
                        XmindImportedTopic(title: "Synchronous disk flushes")
                    ]),
                    XmindImportedTopic(title: "Process & QA", children: [
                        XmindImportedTopic(title: "Missing automated perf benchmarks")
                    ]),
                    XmindImportedTopic(title: "Environment", children: [
                        XmindImportedTopic(title: "Large 500+ node canvas zoom")
                    ])
                ])
            )

        case .cornellStudy:
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "Deep Learning Foundations", summaryTitle: "Master gradients, attention & scaling laws", children: [
                    XmindImportedTopic(title: "Key Concepts", marker: .star, children: [
                        XmindImportedTopic(title: "Scaled Dot-Product Attention", noteText: "Attention(Q,K,V) = softmax(QK^T / sqrt(d_k))V"),
                        XmindImportedTopic(title: "Residual Connections & LayerNorm")
                    ]),
                    XmindImportedTopic(title: "Exam Cues & Questions", marker: .question, children: [
                        XmindImportedTopic(title: "Why divide by sqrt(d_k)?"),
                        XmindImportedTopic(title: "Pre-LN vs Post-LN stability")
                    ]),
                    XmindImportedTopic(title: "Practice Problems", marker: .task50, children: [
                        XmindImportedTopic(title: "Derive backpropagation through Softmax")
                    ])
                ])
            )

        case .executiveMeeting:
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "Weekly Executive Sync", children: [
                    XmindImportedTopic(title: "Wins & Highlights", marker: .check, children: [
                        XmindImportedTopic(title: "150+ unit tests green with zero warnings")
                    ]),
                    XmindImportedTopic(title: "Key Decisions", marker: .flag, boundaryTitle: "Signed Off", children: [
                        XmindImportedTopic(title: "Adopt local-first AI Copilot architecture")
                    ]),
                    XmindImportedTopic(title: "Action Items", marker: .priority1, children: [
                        XmindImportedTopic(title: "Finalize Q1 release notes", marker: .task25, labels: ["Owner: PM"]),
                        XmindImportedTopic(title: "Record 60s Pitch Mode demo", marker: .task0, labels: ["Owner: Design"])
                    ])
                ])
            )
        }
    }
}

// MARK: - Xmind SVIP AI Copilot Engine (100% Local Offline Intelligence + Optional BYOK LLM API)

/// Supported Xmind SVIP AI Copilot actions.
public enum XmindCopilotAction: String, CaseIterable, Identifiable, Sendable {
    case expandIdeas
    case summarizeBranch
    case actionPlanGantt
    case enrichTopic
    case recommendStructure
    case mapDigest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .expandIdeas: return "Expand Ideas (脑暴扩展)"
        case .summarizeBranch: return "Auto-Summarize (分支概要)"
        case .actionPlanGantt: return "Action Plan → Gantt (任务拆解)"
        case .enrichTopic: return "Enrich & Callout (提炼标注)"
        case .recommendStructure: return "Smart Structure (结构诊断)"
        case .mapDigest: return "Executive Digest (全图洞察)"
        }
    }

    public var subtitle: String {
        switch self {
        case .expandIdeas: return "Generate 4 structured child topics under the focused topic"
        case .summarizeBranch: return "Synthesize a crisp Xmind Summary brace for all descendants"
        case .actionPlanGantt: return "Create sequenced action tasks with Gantt dates & priorities"
        case .enrichTopic: return "Generate an executive Callout badge + key tags for the topic"
        case .recommendStructure: return "Analyze graph shape and recommend the ideal Xmind structure"
        case .mapDigest: return "Audit map balance, bottlenecks, overdue tasks & orphan ideas"
        }
    }

    public var systemImage: String {
        switch self {
        case .expandIdeas: return "sparkles"
        case .summarizeBranch: return "curlybraces"
        case .actionPlanGantt: return "chart.bar.xaxis"
        case .enrichTopic: return "bubble.left.and.text.bubble.right.fill"
        case .recommendStructure: return "wand.and.stars"
        case .mapDigest: return "doc.text.magnifyingglass"
        }
    }

    public var accentHex: String {
        switch self {
        case .expandIdeas: return "#8B5CF6"
        case .summarizeBranch: return "#3B82F6"
        case .actionPlanGantt: return "#10B981"
        case .enrichTopic: return "#F59E0B"
        case .recommendStructure: return "#EC4899"
        case .mapDigest: return "#06B6D4"
        }
    }
}

/// Result produced by `XmindCopilotEngine` ready for 1-click preview & application to the live mind map.
public struct XmindCopilotResult: Equatable, Sendable {
    public let action: XmindCopilotAction
    public let headline: String
    public let generatedTopics: [(title: String, note: String, daysDuration: Int, priority: XmindTopicMarker?)]
    public let summaryText: String?
    public let calloutText: String?
    public let suggestedLabels: [String]
    public let recommendedDirection: DiagramFlowDirection?
    public let digestBullets: [String]
    public let usedRemoteLLM: Bool

    public static func == (lhs: XmindCopilotResult, rhs: XmindCopilotResult) -> Bool {
        lhs.action == rhs.action
            && lhs.headline == rhs.headline
            && lhs.generatedTopics.map(\.title) == rhs.generatedTopics.map(\.title)
            && lhs.summaryText == rhs.summaryText
            && lhs.calloutText == rhs.calloutText
            && lhs.suggestedLabels == rhs.suggestedLabels
            && lhs.recommendedDirection == rhs.recommendedDirection
            && lhs.digestBullets == rhs.digestBullets
            && lhs.usedRemoteLLM == rhs.usedRemoteLLM
    }
}

/// Optional BYOK OpenAI-compatible LLM configuration (works with OpenAI, DeepSeek, or local Ollama — zero external deps!).
public struct XmindCopilotAPIConfig: Equatable, Codable, Sendable {
    public var endpointURL: String
    public var apiKey: String
    public var modelName: String

    public init(
        endpointURL: String = "https://api.deepseek.com/chat/completions",
        apiKey: String = "",
        modelName: String = "deepseek-chat"
    ) {
        self.endpointURL = endpointURL
        self.apiKey = apiKey
        self.modelName = modelName
    }

    public var isConfigured: Bool {
        !endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || endpointURL.contains("localhost") || endpointURL.contains("127.0.0.1"))
    }
}

/// Pure, unit-testable Xmind SVIP AI Copilot supporting both instant local synthesis AND optional BYOK remote LLM!
public enum XmindCopilotEngine {
    /// Executes an SVIP AI Copilot action locally (guaranteed instant, offline, zero-crash) or via configured BYOK LLM if available.
    public static func run(
        action: XmindCopilotAction,
        focusNode: GraphNode?,
        graph: KnowledgeGraph,
        existingTasks: [UUID: XmindTaskInfo] = [:],
        customInstruction: String = "",
        apiConfig: XmindCopilotAPIConfig? = nil
    ) async -> XmindCopilotResult {
        if let cfg = apiConfig, cfg.isConfigured, action == .expandIdeas || action == .actionPlanGantt {
            if let remote = await fetchRemoteTopics(action: action, focusNode: focusNode, graph: graph, customInstruction: customInstruction, config: cfg) {
                return remote
            }
        }
        return runLocal(action: action, focusNode: focusNode, graph: graph, existingTasks: existingTasks, customInstruction: customInstruction)
    }

    /// Instant deterministic local synthesis engine (100% offline, domain-aware bilingual CJK + English).
    public static func runLocal(
        action: XmindCopilotAction,
        focusNode: GraphNode?,
        graph: KnowledgeGraph,
        existingTasks: [UUID: XmindTaskInfo] = [:],
        customInstruction: String = ""
    ) -> XmindCopilotResult {
        let target = focusNode ?? graph.nodes.first(where: { $0.layerIndex == 0 }) ?? graph.nodes.first
        let title = target?.displayTitle ?? "Mind Map"
        let isCJK = title.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        let lower = (title + " " + (target?.snippet ?? "") + " " + customInstruction).lowercased()

        // Gather existing child titles to avoid duplicating ideas
        var childTitles: [String] = []
        if let tid = target?.id {
            let childIds = graph.edges.filter { $0.kind == .explicitLink && $0.sourceId == tid }.map(\.targetId)
            childTitles = childIds.compactMap { graph.node(for: $0)?.displayTitle }
        }
        let existingLower = Set(childTitles.map { $0.lowercased() })

        switch action {
        case .expandIdeas:
            let candidates: [(String, String)] = {
                if lower.contains("product") || lower.contains("产品") || lower.contains("战略") || lower.contains("roadmap") {
                    return isCJK
                        ? [("核心用户痛点与场景", "聚焦高频刚需与转化漏斗"), ("差异化竞争壁垒", "构建长期护城河与体验优势"), ("关键里程碑与交付物", "明确阶段性可验收目标"), ("增长飞轮与留存指标", "定义北极星指标与反馈闭环")]
                        : [("Core User Pain Points", "Validate top friction points and jobs-to-be-done"), ("Differentiation & Moat", "Define unfair technical or UX advantages"), ("Key Milestones & Deliverables", "Lock concrete shippable checkpoints"), ("Growth & Retention Metrics", "Define North Star KPI and feedback loops")]
                } else if lower.contains("arch") || lower.contains("system") || lower.contains("架构") || lower.contains("性能") || lower.contains("api") {
                    return isCJK
                        ? [("模块边界与数据流", "解耦核心计算与视图渲染"), ("性能基准与 120Hz 优化", "消除主线程阻塞与冗余重绘"), ("容错、备份与安全加密", "保障数据完整性与本地隐私"), ("自动化测试与回归守护", "覆盖边界条件与视觉快照验收")]
                        : [("Module Boundaries & Data Flow", "Decouple core engines from presentation"), ("Latency & 120Hz Budgets", "Eliminate main-thread stalls and overdraw"), ("Security, Persistence & Recovery", "Protect state integrity and offline resilience"), ("Automated Verification & Audits", "Guard edge cases and visual regressions")]
                } else if lower.contains("study") || lower.contains("learn") || lower.contains("学习") || lower.contains("研究") || lower.contains("算法") {
                    return isCJK
                        ? [("第一性原理与核心定义", "厘清底层假设与边界条件"), ("关键公式与推导脉络", "建立直觉理解与数学表达"), ("经典案例与反例对比", "识别常见误区与适用范围"), ("实践练习与知识迁移", "通过项目输出验证掌握程度")]
                        : [("First Principles & Definitions", "Clarify core assumptions and invariants"), ("Key Proofs & Intuition", "Connect formal math to mental models"), ("Worked Examples & Edge Cases", "Contrast canonical wins and failure modes"), ("Synthesis & Practice Drills", "Test recall via applied exercises")]
                } else {
                    return isCJK
                        ? [("\(title) · 核心目标", "明确期望成果与成功标准"), ("\(title) · 关键方案", "拆解核心路径与备选策略"), ("\(title) · 风险与对策", "前置识别阻塞点并准备预案"), ("\(title) · 落地与复盘", "定义下一步行动与验收标准")]
                        : [("\(title) · Core Objectives", "Clarify desired outcome and definition of done"), ("\(title) · Key Approaches", "Explore primary execution tracks and trade-offs"), ("\(title) · Risks & Mitigations", "Surface blockers early with contingency plans"), ("\(title) · Next Steps & Review", "Identify immediate actions and success metrics")]
                }
            }()
            let filtered = candidates.filter { !existingLower.contains($0.0.lowercased()) }
            let chosen = filtered.isEmpty ? candidates : filtered
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "为「\(title)」生成了 \(chosen.count) 个结构化扩展分支" : "Generated \(chosen.count) structured ideas for \"\(title)\"",
                generatedTopics: chosen.map { ($0.0, $0.1, 3, nil) },
                summaryText: nil,
                calloutText: nil,
                suggestedLabels: isCJK ? ["AI扩展"] : ["Brainstorm"],
                recommendedDirection: nil,
                digestBullets: [],
                usedRemoteLLM: false
            )

        case .summarizeBranch:
            let descendantCount = target.map { max(0, XmindAnnotationsEngine.visibleSubtreeIds(rootId: $0.id, in: graph).count - 1) } ?? 0
            let topKeywords = childTitles.prefix(3).joined(separator: isCJK ? "、" : " · ")
            let summary: String = {
                if childTitles.isEmpty {
                    return isCJK ? "\(title) 核心要点" : "Core takeaway: \(title)"
                }
                if isCJK {
                    return "聚焦 \(topKeywords) 等 \(descendantCount) 项"
                }
                return "\(descendantCount) pillars: \(topKeywords)"
            }()
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "已为「\(title)」提炼分支概要" : "Synthesized branch summary for \"\(title)\"",
                generatedTopics: [],
                summaryText: summary,
                calloutText: nil,
                suggestedLabels: [],
                recommendedDirection: nil,
                digestBullets: [],
                usedRemoteLLM: false
            )

        case .actionPlanGantt:
            let tasks: [(String, String, Int, XmindTopicMarker?)] = isCJK
                ? [
                    ("1. 需求梳理与方案定稿", "明确范围、边界与关键指标", 2, .priority1),
                    ("2. 核心开发与原型联调", "实现主流程并完成单元测试", 4, .priority1),
                    ("3. 验收评审与性能打磨", "覆盖视觉验收与边界回归", 2, .priority2),
                    ("4. 正式发布与复盘归档", "输出发布日志并沉淀模板", 1, .priority3)
                ]
                : [
                    ("1. Scope & Architecture Spec", "Lock requirements, constraints & acceptance bar", 2, .priority1),
                    ("2. Core Implementation", "Build primary workflow with automated tests", 4, .priority1),
                    ("3. QA Audit & Polish", "Verify edge cases, 120Hz smoothness & exports", 2, .priority2),
                    ("4. Launch & Retrospective", "Ship release build and document takeaways", 1, .priority3)
                ]
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "已将「\(title)」拆解为 4 个带排期的甘特行动任务" : "Broke \"\(title)\" into 4 sequenced Gantt action tasks",
                generatedTopics: tasks,
                summaryText: nil,
                calloutText: nil,
                suggestedLabels: ["ActionPlan"],
                recommendedDirection: nil,
                digestBullets: [],
                usedRemoteLLM: false
            )

        case .enrichTopic:
            let callout = isCJK
                ? "核心聚焦：围绕「\(title)」优先推进高杠杆动作"
                : "Key Insight: Prioritize highest-leverage win for \(title)"
            let labels = isCJK ? ["核心重点", "已提炼"] : ["KeyInsight", "Reviewed"]
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "已为「\(title)」生成标注气泡与标签" : "Generated Callout insight & labels for \"\(title)\"",
                generatedTopics: [],
                summaryText: nil,
                calloutText: callout,
                suggestedLabels: labels,
                recommendedDirection: nil,
                digestBullets: [],
                usedRemoteLLM: false
            )

        case .recommendStructure:
            let maxDepth = graph.nodes.map(\.layerIndex).max() ?? 0
            let rootKids = graph.nodes.filter { $0.layerIndex == 1 }.count
            let rec: DiagramFlowDirection
            let reason: String
            if lower.contains("cause") || lower.contains("bug") || lower.contains("根因") || lower.contains("问题") {
                rec = .fishbone
                reason = isCJK ? "检测到问题诊断/根因关键词，推荐使用石川鱼骨图清晰归因。" : "Root-cause vocabulary detected — Ishikawa Fishbone highlights causal pillars clearly."
            } else if lower.contains("roadmap") || lower.contains("phase") || lower.contains("里程碑") || lower.contains("路线") || !existingTasks.isEmpty {
                rec = .timeline
                reason = isCJK ? "检测到阶段排期/任务时间线，推荐使用时间轴视图呈现先后节奏。" : "Sequential milestone/task schedule detected — Timeline makes chronology effortless."
            } else if rootKids >= 4 && maxDepth <= 2 {
                rec = .mindMap
                reason = isCJK ? "一级分支均衡（\(rootKids) 支）且层级精炼，双向思维导图视觉张力最佳。" : "Balanced \(rootKids)-branch topology — Balanced Mind Map maximizes visual clarity."
            } else if maxDepth >= 3 {
                rec = .leftToRight
                reason = isCJK ? "导图纵深达到 \(maxDepth + 1) 层，向右逻辑图最利于从左到右阅读复杂推导。" : "Deep \(maxDepth + 1)-level hierarchy — Logic Chart (L→R) optimizes left-to-right scanning."
            } else {
                rec = .topToBottom
                reason = isCJK ? "层级结构清晰，组织架构图可直观展示归属与汇报关系。" : "Clean hierarchical grouping — Org Chart clarifies ownership top-down."
            }
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "推荐结构：\(rec.displayName)" : "Recommended Structure: \(rec.displayName)",
                generatedTopics: [],
                summaryText: nil,
                calloutText: nil,
                suggestedLabels: [],
                recommendedDirection: rec,
                digestBullets: [reason],
                usedRemoteLLM: false
            )

        case .mapDigest:
            let total = graph.nodes.count
            let orphans = graph.nodes.filter { $0.degree == 0 }.count
            let maxDepth = (graph.nodes.map(\.layerIndex).max() ?? 0) + 1
            let scheduled = existingTasks.count
            let overdue = existingTasks.values.filter(\.isOverdue).count
            let avgProg = scheduled == 0 ? 0 : Int((Double(existingTasks.values.reduce(0) { $0 + $1.progress }) / Double(scheduled)).rounded())
            var bullets: [String] = [
                isCJK ? "规模概览：共 \(total) 个主题、\(graph.edges.count) 条连线，最大层级深度 \(maxDepth) 层。" : "Topology: \(total) topics, \(graph.edges.count) links, max depth \(maxDepth) levels.",
                orphans > 0
                    ? (isCJK ? "孤立灵感：发现 \(orphans) 个未连线自由主题，可拖拽挂载到主分支形成完整体系。" : "Floating Ideas: \(orphans) unlinked topic(s) ready to drag onto a main branch.")
                    : (isCJK ? "连接完整度：100% 主题已纳入思维导图主网络，结构紧凑无断层。" : "Connectivity: 100% of topics are connected cleanly into the hierarchy."),
                scheduled > 0
                    ? (isCJK ? "甘特进度：\(scheduled) 项排期任务平均进度 \(avgProg)%\(overdue > 0 ? "（⚠️ \(overdue) 项逾期）" : "（全部按期推进）")。" : "Gantt Health: \(scheduled) scheduled tasks at \(avgProg)% avg progress\(overdue > 0 ? " (\(overdue) overdue)" : " — all on track").")
                    : (isCJK ? "执行建议：可对关键分支运行「任务拆解」自动生成甘特图排期。" : "Tip: Run Action Plan → Gantt on a branch to auto-generate scheduled project tasks.")
            ]
            if let hub = graph.nodes.max(by: { $0.outDegree < $1.outDegree }), hub.outDegree > 0 {
                bullets.append(isCJK ? "核心枢纽：「\(hub.displayTitle)」直接辐射 \(hub.outDegree) 条子分支。" : "Primary Hub: \"\(hub.displayTitle)\" anchors \(hub.outDegree) direct sub-branches.")
            }
            return XmindCopilotResult(
                action: action,
                headline: isCJK ? "思维导图健康度与洞察报告" : "Mind Map Executive Health Digest",
                generatedTopics: [],
                summaryText: nil,
                calloutText: nil,
                suggestedLabels: [],
                recommendedDirection: nil,
                digestBullets: bullets,
                usedRemoteLLM: false
            )
        }
    }

    private static func fetchRemoteTopics(
        action: XmindCopilotAction,
        focusNode: GraphNode?,
        graph: KnowledgeGraph,
        customInstruction: String,
        config: XmindCopilotAPIConfig
    ) async -> XmindCopilotResult? {
        guard let url = URL(string: config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let topicTitle = focusNode?.displayTitle ?? graph.nodes.first?.displayTitle ?? "Mind Map"
        let prompt = action == .actionPlanGantt
            ? "Return ONLY a JSON array of 4 concise actionable sub-tasks for '\(topicTitle)' (\(customInstruction)). Each item: {\"title\":\"...\",\"note\":\"...\",\"days\":2}."
            : "Return ONLY a JSON array of 4 concise, insightful mind-map subtopics expanding '\(topicTitle)' (\(customInstruction)). Each item: {\"title\":\"...\",\"note\":\"...\"}."

        let payload: [String: Any] = [
            "model": config.modelName,
            "temperature": 0.6,
            "messages": [
                ["role": "system", "content": "You are Xmind AI Copilot. Output strict raw JSON array only, matching the user's language."],
                ["role": "user", "content": prompt]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 14.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            req.setValue("Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = root["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String else {
                return nil
            }
            let cleaned = content
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let jsonData = cleaned.data(using: .utf8),
                  let arr = try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
                return nil
            }
            let parsed: [(String, String, Int, XmindTopicMarker?)] = arr.prefix(6).enumerated().compactMap { idx, obj in
                guard let t = obj["title"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let n = (obj["note"] as? String) ?? ""
                let days = max(1, min(30, (obj["days"] as? Int) ?? 3))
                let pri: XmindTopicMarker? = action == .actionPlanGantt ? (idx == 0 ? .priority1 : (idx == 1 ? .priority2 : .priority3)) : nil
                return (t.trimmingCharacters(in: .whitespacesAndNewlines), n, days, pri)
            }
            guard !parsed.isEmpty else { return nil }
            return XmindCopilotResult(
                action: action,
                headline: "AI generated \(parsed.count) items via \(config.modelName)",
                generatedTopics: parsed,
                summaryText: nil,
                calloutText: nil,
                suggestedLabels: ["AI"],
                recommendedDirection: nil,
                digestBullets: [],
                usedRemoteLLM: true
            )
        } catch {
            return nil
        }
    }
}

// MARK: - Xmind SVIP AI Copilot Floating Studio Sheet

struct XmindCopilotStudioView: View {
    let focusNode: GraphNode?
    let graph: KnowledgeGraph
    let palette: DiagramCanvasPalette
    @ObservedObject var styleStore: XmindNodeStyleStore
    let onApplyResult: (XmindCopilotResult, UUID?) -> Void
    let onClose: () -> Void

    @AppStorage("aexus.xmindCopilotEndpoint") private var apiEndpoint: String = "https://api.deepseek.com/chat/completions"
    @AppStorage("aexus.xmindCopilotAPIKey") private var apiKey: String = ""
    @AppStorage("aexus.xmindCopilotModel") private var apiModel: String = "deepseek-chat"

    @State private var customInstruction: String = ""
    @State private var isRunning: Bool = false
    @State private var result: XmindCopilotResult? = nil
    @State private var showAPISettings: Bool = false

    private var activeConfig: XmindCopilotAPIConfig {
        XmindCopilotAPIConfig(endpointURL: apiEndpoint, apiKey: apiKey, modelName: apiModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(red: 0.55, green: 0.36, blue: 0.96))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Xmind SVIP AI Copilot")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    Text(focusNode.map { "Target: \($0.displayTitle)" } ?? "Target: Whole Mind Map (\(graph.nodes.count) topics)")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showAPISettings.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(activeConfig.isConfigured ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(activeConfig.isConfigured ? "BYOK API" : "Local Offline")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.chipFill))
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }

            if showAPISettings {
                VStack(alignment: .leading, spacing: 6) {
                    Text("OPTIONAL BYOK LLM (OpenAI / DeepSeek / Local Ollama)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.tertiaryText)
                    TextField("Endpoint URL", text: $apiEndpoint).textFieldStyle(.roundedBorder).font(.system(size: 11))
                    HStack(spacing: 6) {
                        SecureField("API Key (leave blank for Local Offline)", text: $apiKey).textFieldStyle(.roundedBorder).font(.system(size: 11))
                        TextField("Model", text: $apiModel).textFieldStyle(.roundedBorder).font(.system(size: 11)).frame(width: 120)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.chipFill))
            }

            TextField("Optional focus context (e.g. 'focus on Q2 growth' or 'academic rigor')…", text: $customInstruction)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))

            // 6 SVIP AI Action Cards
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(XmindCopilotAction.allCases) { act in
                    let accent = GraphTheme.swiftUIColor(hex: act.accentHex)
                    Button {
                        runAction(act)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: act.systemImage)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(accent)
                                .frame(width: 26, height: 26)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(act.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                Text(act.subtitle)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.chipFill))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(result?.action == act ? accent : palette.hudBorder, lineWidth: result?.action == act ? 1.4 : 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunning)
                }
            }

            if isRunning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Synthesizing mind map intelligence…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
                .padding(.vertical, 8)
            } else if let res = result {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(res.headline)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text(res.usedRemoteLLM ? "Cloud AI" : "Instant Local")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    }

                    if !res.generatedTopics.isEmpty {
                        ForEach(Array(res.generatedTopics.enumerated()), id: \.offset) { _, item in
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.accentColor)
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                if !item.note.isEmpty {
                                    Text("— \(item.note)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(palette.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    if let sum = res.summaryText {
                        Text("Summary: \(sum)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    if let callout = res.calloutText {
                        Text("Callout: \(callout)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                    ForEach(res.digestBullets, id: \.self) { b in
                        Text("• \(b)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.primaryText)
                    }

                    if !res.generatedTopics.isEmpty || res.summaryText != nil || res.calloutText != nil || res.recommendedDirection != nil {
                        HStack {
                            Spacer()
                            Button {
                                onApplyResult(res, focusNode?.id)
                                onClose()
                            } label: {
                                Label("Apply to Mind Map", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(Color.accentColor))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 0.9))
            }
        }
        .padding(18)
        .frame(width: 540)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.toolbarBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.18), radius: 28, y: 10)
    }

    private func runAction(_ action: XmindCopilotAction) {
        isRunning = true
        let cfg = activeConfig
        let tasks = styleStore.taskByNodeId
        Task {
            let res = await XmindCopilotEngine.run(
                action: action,
                focusNode: focusNode,
                graph: graph,
                existingTasks: tasks,
                customInstruction: customInstruction,
                apiConfig: cfg
            )
            await MainActor.run {
                self.result = res
                self.isRunning = false
            }
        }
    }
}
