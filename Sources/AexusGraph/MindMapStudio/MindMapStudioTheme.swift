import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - MindMap Studio Modes, Adaptive AppleNotesTheme Surfaces & 8 SVIP Templates

/// Top-level studio mode switcher matching XMind Pro (`Map` / `Outliner` / `Gantt` / `Pitch`).
public enum MindMapStudioSubMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case map
    case outliner
    case gantt
    case pitch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .map: return "Map"
        case .outliner: return "Outliner"
        case .gantt: return "Gantt"
        case .pitch: return "Pitch"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "arrow.triangle.branch"
        case .outliner: return "list.bullet.indent"
        case .gantt: return "chart.bar.xaxis"
        case .pitch: return "play.rectangle.on.rectangle"
        }
    }
}

/// Interactive drop zone target when dragging topics on the MindMap canvas (inspired by Aexus-Bot `MindMapInteractionController`).
public enum MindMapDropZoneKind: String, Equatable, Hashable, Sendable {
    case child
    case before
    case after
    case merge
}

public struct MindMapDropTarget: Equatable, Sendable {
    public let targetNodeId: UUID
    public let zone: MindMapDropZoneKind

    public init(targetNodeId: UUID, zone: MindMapDropZoneKind) {
        self.targetNodeId = targetNodeId
        self.zone = zone
    }
}

/// Dynamic macOS Sequoia `AppleNotesTheme`-aligned surfaces and curated XMind color themes.
public enum MindMapStudioPalette {
    public static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 1.0) // #F9F8F5
    })

    public static let editorPaperBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0) // #1E1E1F
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let toolbarSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 0.96) // #232325
            : NSColor(srgbRed: 0.992, green: 0.992, blue: 0.984, alpha: 0.96) // #FDFDFB
    })

    public static let elevatedCardSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.180, alpha: 1.0) // #2C2C2E
            : NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1.0) // #F2F2F5
    })

    public static let hoverSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.06)
            : NSColor(white: 0.0, alpha: 0.04)
    })

    public static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    public static let primaryInk = Color(nsColor: .labelColor)
    public static let secondaryInk = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryInk = Color(nsColor: .tertiaryLabelColor)

    public static let quickSwatchHexes: [String] = [
        "#E5A900", "#3B82F6", "#10B981", "#8B5CF6",
        "#F97316", "#EC4899", "#06B6D4", "#EF4444"
    ]
}

/// Curated theme presets bridging `classicPaper` (adaptive AppleNotesTheme) + all 10 XMind palettes.
public struct MindMapThemePreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let branchHexes: [String]
    public let centralFillLightHex: String
    public let centralFillDarkHex: String
    public let canvasLightHex: String
    public let canvasDarkHex: String
    public let forcedDark: Bool?

    public static let allPresets: [MindMapThemePreset] = [
        MindMapThemePreset(
            id: "classicPaper",
            displayName: "Apple Paper",
            branchHexes: ["#E5A900", "#007AFF", "#34C759", "#AF52DE", "#FF9500", "#FF2D55", "#00C7BE", "#5856D6"],
            centralFillLightHex: "#1E293B",
            centralFillDarkHex: "#E5A900",
            canvasLightHex: "#FFFFFF",
            canvasDarkHex: "#1E1E1F",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "rainbow",
            displayName: "XMind Rainbow",
            branchHexes: ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EC4899", "#06B6D4"],
            centralFillLightHex: "#1E293B",
            centralFillDarkHex: "#334155",
            canvasLightHex: "#F9F8F5",
            canvasDarkHex: "#1E1E1F",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "dawnPaper",
            displayName: "Warm Sepia",
            branchHexes: ["#C85A32", "#D49B27", "#3D7A5A", "#4A6FA5", "#8B5A8C", "#2A8C82"],
            centralFillLightHex: "#2C241E",
            centralFillDarkHex: "#D49B27",
            canvasLightHex: "#FAF7F2",
            canvasDarkHex: "#221E1B",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "oceanBreeze",
            displayName: "Ocean Breeze",
            branchHexes: ["#0284C7", "#0EA5E9", "#0D9488", "#2563EB", "#6366F1", "#06B6D4"],
            centralFillLightHex: "#0F4C81",
            centralFillDarkHex: "#0284C7",
            canvasLightHex: "#F4F8FB",
            canvasDarkHex: "#16202A",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "botanicalSage",
            displayName: "Botanical Sage",
            branchHexes: ["#2D6A4F", "#40916C", "#74A57F", "#D4A017", "#3A86A8", "#52B788"],
            centralFillLightHex: "#1B4332",
            centralFillDarkHex: "#40916C",
            canvasLightHex: "#F5F8F6",
            canvasDarkHex: "#18211D",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "sunsetCoral",
            displayName: "Sunset Coral",
            branchHexes: ["#E11D48", "#F97316", "#EC4899", "#D97706", "#9333EA", "#F43F5E"],
            centralFillLightHex: "#9D174D",
            centralFillDarkHex: "#FB7185",
            canvasLightHex: "#FDF7F5",
            canvasDarkHex: "#24191D",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "minimalMono",
            displayName: "Minimal Ink",
            branchHexes: ["#3F3F46", "#52525B", "#27272A", "#4B5563", "#334155", "#64748B"],
            centralFillLightHex: "#18181B",
            centralFillDarkHex: "#E4E4E7",
            canvasLightHex: "#FAFAFA",
            canvasDarkHex: "#18181A",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "midnightAurora",
            displayName: "Midnight Aurora",
            branchHexes: ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"],
            centralFillLightHex: "#4F46E5",
            centralFillDarkHex: "#4F46E5",
            canvasLightHex: "#0F172A",
            canvasDarkHex: "#0D1321",
            forcedDark: true
        )
    ]

    public static func resolve(_ id: String) -> MindMapThemePreset {
        allPresets.first(where: { $0.id == id }) ?? allPresets[0]
    }

    public var mappedXmindTheme: XmindColorTheme {
        XmindColorTheme(rawValue: id) ?? .dawnPaper
    }

    public func isDarkCanvas(systemScheme: ColorScheme) -> Bool {
        if let forcedDark { return forcedDark }
        return systemScheme == .dark
    }

    public func canvasColor(for scheme: ColorScheme) -> Color {
        let dark = isDarkCanvas(systemScheme: scheme)
        return GraphTheme.swiftUIColor(hex: dark ? canvasDarkHex : canvasLightHex)
    }

    public func centralFillHex(for scheme: ColorScheme) -> String {
        let dark = isDarkCanvas(systemScheme: scheme)
        return dark ? centralFillDarkHex : centralFillLightHex
    }
}

// MARK: - 8 Built-in Professional XMind Templates (100% Standalone MindMapDocument)

public enum MindMapBuiltInTemplate: String, CaseIterable, Hashable, Sendable, Identifiable {
    case swotAnalysis
    case quarterlyOKR
    case fiveWOneH
    case productRoadmap
    case systemArchitecture
    case ishikawaFishbone
    case cornellLiterature
    case executiveMeeting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .swotAnalysis: return "SWOT Strategic Analysis"
        case .quarterlyOKR: return "Quarterly OKR & Milestones"
        case .fiveWOneH: return "5W1H Problem Breakdown"
        case .productRoadmap: return "Product Launch Timeline"
        case .systemArchitecture: return "System Architecture Org"
        case .ishikawaFishbone: return "Ishikawa Root Cause"
        case .cornellLiterature: return "Literature Synthesis Brace"
        case .executiveMeeting: return "Executive Meeting & Actions"
        }
    }

    public var subtitle: String {
        switch self {
        case .swotAnalysis: return "Balanced Mind Map · Strengths, Weaknesses, Opportunities, Threats"
        case .quarterlyOKR: return "Logic Chart · Objectives, Key Results & Gantt tasks"
        case .fiveWOneH: return "Mind Map · Who, What, When, Where, Why & How"
        case .productRoadmap: return "Timeline · Phased sprints, release gates & owners"
        case .systemArchitecture: return "Org Chart · Client, core engines, SQLite WAL & sync"
        case .ishikawaFishbone: return "Fishbone · 6M causal diagnosis & corrective actions"
        case .cornellLiterature: return "Brace Map · Thesis, methodology, evidence & open questions"
        case .executiveMeeting: return "Tree Chart · Agenda, decisions, action items & owners"
        }
    }

    public var icon: String {
        switch self {
        case .swotAnalysis: return "square.grid.2x2"
        case .quarterlyOKR: return "target"
        case .fiveWOneH: return "sparkle.magnifyingglass"
        case .productRoadmap: return "calendar.day.timeline.left"
        case .systemArchitecture: return "cpu"
        case .ishikawaFishbone: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .cornellLiterature: return "book.pages"
        case .executiveMeeting: return "person.3.sequence"
        }
    }

    public var structure: MindMapStructure {
        switch self {
        case .swotAnalysis: return .mindMap
        case .quarterlyOKR: return .logicChart
        case .fiveWOneH: return .mindMap
        case .productRoadmap: return .timeline
        case .systemArchitecture: return .orgChart
        case .ishikawaFishbone: return .fishbone
        case .cornellLiterature: return .braceMap
        case .executiveMeeting: return .treeChart
        }
    }

    public var themeId: String {
        switch self {
        case .swotAnalysis: return "oceanBreeze"
        case .quarterlyOKR: return "classicPaper"
        case .fiveWOneH: return "dawnPaper"
        case .productRoadmap: return "rainbow"
        case .systemArchitecture: return "botanicalSage"
        case .ishikawaFishbone: return "sunsetCoral"
        case .cornellLiterature: return "dawnPaper"
        case .executiveMeeting: return "classicPaper"
        }
    }

    /// Instantiates a complete, rich `MindMapDocument` with zero side effects on `notes`.
    public func instantiateDocument(folderId: UUID? = nil) -> MindMapDocument {
        let now = Date()
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let rootId = UUID()
        var doc = MindMapDocument(
            id: UUID(),
            title: title,
            icon: icon,
            folderId: folderId,
            structureRaw: structure.rawValue,
            themeId: themeId,
            rootNodeId: rootId,
            nodes: [
                MindMapNodeModel(
                    id: rootId,
                    parentId: nil,
                    title: title,
                    noteText: subtitle,
                    stickerRaw: "sparkles",
                    createdAt: now,
                    updatedAt: now
                )
            ],
            createdAt: now,
            updatedAt: now
        )

        switch self {
        case .swotAnalysis:
            let s = doc.addChildTopic(to: rootId, title: "Strengths", colorHex: "#10B981", marker: .star, labels: ["Internal"], preferredSide: .right)
            doc.addChildTopic(to: s.id, title: "120Hz Native SwiftUI + AppKit Engine", marker: .check)
            doc.addChildTopic(to: s.id, title: "Local-First SQLite WAL Privacy", marker: .check)

            let w = doc.addChildTopic(to: rootId, title: "Weaknesses", colorHex: "#F97316", marker: .warning, labels: ["Internal"], preferredSide: .right)
            doc.addChildTopic(to: w.id, title: "Cross-Platform Sync Pending")
            doc.addChildTopic(to: w.id, title: "Plugin Marketplace Ecosystem")

            let o = doc.addChildTopic(to: rootId, title: "Opportunities", colorHex: "#3B82F6", marker: .idea, labels: ["External"], preferredSide: .left)
            let o1 = doc.addChildTopic(to: o.id, title: "Integrated Study + Notion + XMind Hub", marker: .priority1)
            doc.addChildTopic(to: o.id, title: "On-Device AI Synthesis Workflows")

            let t = doc.addChildTopic(to: rootId, title: "Threats", colorHex: "#EF4444", marker: .flag, labels: ["External"], preferredSide: .left)
            let t1 = doc.addChildTopic(to: t.id, title: "Feature Bloat if UX Loses Calmness")
            doc.addChildTopic(to: t.id, title: "Format Lock-in Risks")

            doc.annotations.boundaries.append(MindMapBoundary(rootNodeId: o.id, title: "Growth Lever", colorHex: "#3B82F6"))
            doc.annotations.relationships.append(MindMapRelationship(sourceNodeId: o1.id, targetNodeId: t1.id, label: "Balance via AppleNotesTheme", colorHex: "#E5A900"))

        case .quarterlyOKR:
            doc.annotations.numberingStyleRaw = "decimal"
            let o1 = doc.addChildTopic(to: rootId, title: "O1: Deliver Seamless Knowledge Convergence", colorHex: "#E5A900", marker: .priority1)
            var kr1 = doc.addChildTopic(to: o1.id, title: "KR1: MarginNote Deep Reader <16ms Frame Time", marker: .task75, labels: ["Study"])
            var kr2 = doc.addChildTopic(to: o1.id, title: "KR2: Multi-Column Block Pages & Database V2", marker: .task50, labels: ["Workspace"])
            var kr3 = doc.addChildTopic(to: o1.id, title: "KR3: 7-Layout Standalone XMind Studio", marker: .task100, labels: ["MindMap"])

            let o2 = doc.addChildTopic(to: rootId, title: "O2: Zero-Regression Quality & Interop", colorHex: "#007AFF", marker: .priority2)
            var kr4 = doc.addChildTopic(to: o2.id, title: "KR1: 100% Lossless Schema v6 Migration", marker: .task100, labels: ["SQLite"])
            var kr5 = doc.addChildTopic(to: o2.id, title: "KR2: Full .xmind / .opml / Markdown Round-Trip", marker: .task75, labels: ["Interop"])

            if let idx = doc.indexOfNode(id: kr1.id) {
                kr1.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 5, to: today), progress: 75, assignee: "Study Team")
                doc.nodes[idx] = kr1
            }
            if let idx = doc.indexOfNode(id: kr2.id) {
                kr2.taskInfo = MindMapNodeTaskInfo(startDate: cal.date(byAdding: .day, value: 2, to: today) ?? today, endDate: cal.date(byAdding: .day, value: 8, to: today), progress: 50, assignee: "Workspace Team")
                doc.nodes[idx] = kr2
            }
            if let idx = doc.indexOfNode(id: kr3.id) {
                kr3.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 4, to: today), progress: 100, assignee: "Graph Team", isMilestone: true)
                doc.nodes[idx] = kr3
            }
            if let idx = doc.indexOfNode(id: kr4.id) {
                kr4.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 3, to: today), progress: 100, assignee: "Core QA")
                doc.nodes[idx] = kr4
            }
            if let idx = doc.indexOfNode(id: kr5.id) {
                kr5.taskInfo = MindMapNodeTaskInfo(startDate: cal.date(byAdding: .day, value: 3, to: today) ?? today, endDate: cal.date(byAdding: .day, value: 7, to: today), progress: 75, assignee: "Graph Team")
                doc.nodes[idx] = kr5
            }
            doc.annotations.summaries.append(MindMapSummary(parentNodeId: o1.id, title: "Core Product Pillar", colorHex: "#E5A900"))

        case .fiveWOneH:
            let branches: [(String, String, MindMapBranchSide, [String])] = [
                ("Why (Purpose)", "#EF4444", .right, ["Eliminate app-switching friction", "Keep reading, thinking & notes in one vault"]),
                ("What (Scope)", "#F97316", .right, ["PDF/EPUB Study Studio", "Block Pages & Databases", "XMind 7-Structure Maps"]),
                ("Who (Users)", "#10B981", .right, ["Researchers & Students", "Engineers & Architects", "Product Strategists"]),
                ("When (Cadence)", "#3B82F6", .left, ["Daily capture & FSRS review", "Weekly synthesis & planning"]),
                ("Where (Surface)", "#8B5CF6", .left, ["macOS 14+ Native Desktop", "Offline SQLite WAL Storage"]),
                ("How (Execution)", "#06B6D4", .left, ["Zero external dependencies", "EntityCrossLink bidirectional graph"])
            ]
            for (name, hex, side, kids) in branches {
                let b = doc.addChildTopic(to: rootId, title: name, colorHex: hex, preferredSide: side)
                for k in kids {
                    doc.addChildTopic(to: b.id, title: k)
                }
            }

        case .productRoadmap:
            let phases: [(String, Int, Int, Int, [String])] = [
                ("Phase 1 · Architecture", 0, 3, 100, ["Schema v6 & CrossLink Engine", "ActivityRail 3 Primary Tabs"]),
                ("Phase 2 · Core Engines", 3, 8, 75, ["PDFKit Reader & FSRS v5", "7-Layout MindMap & Block Editor"]),
                ("Phase 3 · Deep Polish", 8, 12, 25, ["120Hz Canvas & Theme Audit", "Full .xmind / Anki / MD Export"]),
                ("Phase 4 · Release Gate", 12, 14, 0, ["Stress Benchmarks & Zero Regression", "Signed macOS App Delivery"])
            ]
            for (pTitle, startOff, endOff, prog, items) in phases {
                var p = doc.addChildTopic(to: rootId, title: pTitle, marker: prog == 100 ? .task100 : (prog >= 75 ? .task75 : (prog >= 25 ? .task25 : .task0)))
                if let idx = doc.indexOfNode(id: p.id) {
                    p.taskInfo = MindMapNodeTaskInfo(
                        startDate: cal.date(byAdding: .day, value: startOff, to: today) ?? today,
                        endDate: cal.date(byAdding: .day, value: endOff, to: today),
                        progress: prog,
                        isMilestone: startOff == 12
                    )
                    doc.nodes[idx] = p
                }
                for item in items {
                    doc.addChildTopic(to: p.id, title: item)
                }
            }

        case .systemArchitecture:
            let app = doc.addChildTopic(to: rootId, title: "AexusNotesApp Shell", colorHex: "#0284C7", labels: ["UI Shell"])
            doc.addChildTopic(to: app.id, title: "ActivityRailView (⌘6 / ⌘7 / ⌘8)")
            doc.addChildTopic(to: app.id, title: "MainWorkspaceView & QuickSwitcher")

            let engines = doc.addChildTopic(to: rootId, title: "Domain Studio Engines", colorHex: "#2D6A4F", labels: ["Modules"])
            doc.addChildTopic(to: engines.id, title: "AexusStudy (Reader + FSRS)")
            doc.addChildTopic(to: engines.id, title: "AexusWorkspace (Blocks + DB V2)")
            doc.addChildTopic(to: engines.id, title: "AexusGraph (MindMap + Draw.io)")

            let core = doc.addChildTopic(to: rootId, title: "AexusCore Persistence", colorHex: "#7C3AED", labels: ["SQLite v6"])
            doc.addChildTopic(to: core.id, title: "WAL + FTS5 Serial Queue")
            doc.addChildTopic(to: core.id, title: "EntityCrossLink Bidirectional Bus")

        case .ishikawaFishbone:
            let causes: [(String, [String])] = [
                ("Methods", ["Manual copy-paste across apps", "Unstructured literature highlights"]),
                ("Tools", ["Heavy Electron RAM overhead", "Disconnected mind-map files"]),
                ("Data Silos", ["Orphaned PDF annotations", "Tasks split from meeting notes"]),
                ("Environment", ["Context switching latency", "Inconsistent dark/light contrast"])
            ]
            for (cat, leaves) in causes {
                let b = doc.addChildTopic(to: rootId, title: cat, marker: .warning)
                for leaf in leaves {
                    doc.addChildTopic(to: b.id, title: leaf)
                }
            }

        case .cornellLiterature:
            let thesis = doc.addChildTopic(to: rootId, title: "Core Thesis & Problem", colorHex: "#C85A32", marker: .star)
            doc.addChildTopic(to: thesis.id, title: "Spatial organization boosts recall by linking visual anchors to source pages")

            let method = doc.addChildTopic(to: rootId, title: "Methodology & Architecture", colorHex: "#3D7A5A", marker: .idea)
            doc.addChildTopic(to: method.id, title: "Normalized [0,1] PDF rect excerpts")
            doc.addChildTopic(to: method.id, title: "FSRS v5 memory stability scheduling")

            let synthesis = doc.addChildTopic(to: rootId, title: "Critical Synthesis & Next Steps", colorHex: "#4A6FA5", marker: .question)
            doc.addChildTopic(to: synthesis.id, title: "Verify retention gains across multi-paper review decks")
            doc.annotations.summaries.append(MindMapSummary(parentNodeId: method.id, title: "Key Technical Contribution", colorHex: "#3D7A5A"))

        case .executiveMeeting:
            let agenda = doc.addChildTopic(to: rootId, title: "1. Agenda & Context", marker: .flag)
            doc.addChildTopic(to: agenda.id, title: "Review Q4 architecture convergence milestones")
            let decisions = doc.addChildTopic(to: rootId, title: "2. Key Decisions", marker: .check)
            doc.addChildTopic(to: decisions.id, title: "Adopt pure standalone SQLite tables for MindMaps & BlockPages")
            let actions = doc.addChildTopic(to: rootId, title: "3. Action Items", marker: .priority1)
            doc.addChildTopic(to: actions.id, title: "Ship ⌘6 Study, ⌘7 Workspace, ⌘8 MindMaps with zero regression", marker: .task25)
            doc.addChildTopic(to: actions.id, title: "Complete Schema v5 -> v6 migration verification", marker: .task50)
        }

        doc.normalizeTreeInvariants()
        return doc
    }
}
