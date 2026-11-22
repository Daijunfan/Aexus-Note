import Foundation
import AexusCore

// MARK: - Xmind SVIP Executive Template Gallery (8 One-Click Offline Local Templates)

/// Curated 100% offline local Xmind SVIP templates that instantiate rich, linked Notes
/// with ideal Structure, Theme, Stickers, Markers, Labels, Boundaries, Summaries & Relationships.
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
                XmindImportedTopic(title: "100% offline privacy-first workspace"),
                XmindImportedTopic(title: "Cross-tool .xmind / OPML migration")
            ])
            let t = XmindImportedTopic(title: "Threats (威胁)", marker: .flag, labels: ["External"], children: [
                XmindImportedTopic(title: "Cloud lock-in competitors"),
                XmindImportedTopic(title: "Feature bloat diluting simplicity")
            ])
            return XmindImportedWorkbook(
                sheetTitle: title,
                rootTopic: XmindImportedTopic(title: "SWOT Strategic Analysis", noteText: "Quarterly competitive positioning review.", summaryTitle: "Double down on local speed + craft", children: [s, w, o, t]),
                relationships: [.init(sourceTopicId: s.sourceId, targetTopicId: o.sourceId, title: "Leverage for growth")]
            )

        case .quarterlyOKR:
            let o1 = XmindImportedTopic(title: "O1: Delight Power Users", marker: .priority1, labels: ["Q1", "Product"], boundaryTitle: "Product Pillar", summaryTitle: "Ship SVIP Craft", children: [
                XmindImportedTopic(title: "KR1: Pitch & Gantt adoption > 65%", marker: .task75, labels: ["Metric"]),
                XmindImportedTopic(title: "KR2: Zero-lag 120Hz canvas with 500+ nodes", marker: .task50, labels: ["Perf"])
            ])
            let o2 = XmindImportedTopic(title: "O2: Expand Ecosystem Interop", marker: .priority2, labels: ["Q1", "Growth"], children: [
                XmindImportedTopic(title: "KR1: 100% round-trip .xmind & OPML fidelity", marker: .task100),
                XmindImportedTopic(title: "KR2: Publish 8 executive templates", marker: .task75)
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
                    XmindImportedTopic(title: "What (解决目标)", marker: .priority1, children: [XmindImportedTopic(title: "Unified local thinking workspace")]),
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
                XmindImportedTopic(title: "Gantt + Critical Path + Multi-Sheet", marker: .task75)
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
            let engine = XmindImportedTopic(title: "Core Layout & Geometry Engines", labels: ["Pure Swift"], boundaryTitle: "Zero-Dep Core", children: [
                XmindImportedTopic(title: "10-Structure Geometry & Routing"),
                XmindImportedTopic(title: "CPM Scheduler & Sketch Renderer")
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
                        XmindImportedTopic(title: "Ship 100% offline native desktop craft")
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
