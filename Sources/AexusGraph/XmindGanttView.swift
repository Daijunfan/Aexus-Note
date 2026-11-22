import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - Xmind Pro Gantt Chart Engine & Interactive Timeline View (甘特图 — Xmind Pro Exclusive)

/// Timeline zoom resolution for the Xmind Pro Gantt Chart.
public enum XmindGanttScale: String, CaseIterable, Hashable, Sendable, Identifiable {
    case day
    case week
    case month

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }

    public var pointsPerDay: CGFloat {
        switch self {
        case .day: return 34.0
        case .week: return 16.0
        case .month: return 7.5
        }
    }
}

/// Filter options in the Gantt toolbar.
public enum XmindGanttFilter: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all
    case scheduled
    case inProgress
    case overdue

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "All Topics"
        case .scheduled: return "Scheduled"
        case .inProgress: return "In Progress"
        case .overdue: return "Overdue"
        }
    }
}

/// Resolved Gantt row representing either a scheduled leaf task or an auto-rolled-up parent summary bar.
public struct XmindGanttRow: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let node: GraphNode
    public let depth: Int
    public let numberPrefix: String?
    public let hasChildren: Bool
    public let isSummaryRollup: Bool
    public let startDate: Date?
    public let endDate: Date?
    public let progress: Int
    public let assignee: String
    public let isMilestone: Bool
    public let isOverdue: Bool
    public let marker: XmindTopicMarker?
    public let accentHex: String
}

/// Pure, unit-testable Gantt schedule builder computing tree rows, parent summary date/progress rollups, and timeline span.
public enum XmindGanttEngine {
    public struct Schedule: Equatable, Sendable {
        public struct DependencyEdge: Equatable, Hashable, Sendable {
            public let fromId: UUID
            public let toId: UUID
            public init(fromId: UUID, toId: UUID) {
                self.fromId = fromId
                self.toId = toId
            }
        }

        public let rows: [XmindGanttRow]
        public let timelineStart: Date
        public let totalDays: Int
        public let scheduledCount: Int
        public let completedCount: Int
        public let overdueCount: Int
        public let averageProgress: Int
        public let dependencyEdges: [DependencyEdge]
        public let criticalNodeIds: Set<UUID>
    }

    public static func buildSchedule(
        graph: KnowledgeGraph,
        tasks: [UUID: XmindTaskInfo],
        relationships: [XmindRelationship] = [],
        markers: [UUID: XmindTopicMarker],
        customColors: [UUID: String],
        customOrder: [UUID: Int],
        collapsedNodeIds: Set<UUID>,
        theme: XmindColorTheme,
        branchColorMode: XmindBranchColorMode,
        numberingStyle: XmindNumberingStyle,
        filter: XmindGanttFilter = .all,
        referenceDate: Date = Date()
    ) -> Schedule {
        let cal = Calendar.current
        let today = cal.startOfDay(for: referenceDate)
        guard !graph.nodes.isEmpty else {
            let start = cal.date(byAdding: .day, value: -3, to: today) ?? today
            return Schedule(rows: [], timelineStart: start, totalDays: 35, scheduledCount: 0, completedCount: 0, overdueCount: 0, averageProgress: 0, dependencyEdges: [], criticalNodeIds: [])
        }

        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        let numbers = XmindNumberingEngine.computeNumbers(in: graph, style: numberingStyle, customOrder: customOrder)

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        var connected = Set<UUID>()
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
            connected.insert(edge.sourceId)
            connected.insert(edge.targetId)
        }
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                if let lOrd = customOrder[lhs], let rOrd = customOrder[rhs], lOrd != rOrd {
                    return lOrd < rOrd
                }
                return (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }

        var roots = graph.nodes
            .filter { connected.contains($0.id) && inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)
        if roots.isEmpty, let first = graph.nodes.first?.id {
            roots = [first]
        }

        // Compute recursive rollup intervals for every node (if a parent has scheduled descendants, span their full range!)
        var rollupCache: [UUID: (start: Date, end: Date, progress: Int, isRollup: Bool)] = [:]
        var visitingRollup = Set<UUID>()

        func computeRollup(_ id: UUID) -> (start: Date, end: Date, progress: Int, isRollup: Bool)? {
            if let cached = rollupCache[id] { return cached }
            guard visitingRollup.insert(id).inserted else { return nil }
            let kids = (outMap[id] ?? []).filter { nodeById[$0] != nil }
            var childResults: [(start: Date, end: Date, progress: Int, isRollup: Bool)] = []
            for kid in kids {
                if let r = computeRollup(kid) {
                    childResults.append(r)
                }
            }
            if let own = tasks[id] {
                if !childResults.isEmpty {
                    let minS = min(own.startDate, childResults.map(\.start).min() ?? own.startDate)
                    let maxE = max(own.endDate, childResults.map(\.end).max() ?? own.endDate)
                    let res = (minS, maxE, own.progress, false)
                    rollupCache[id] = res
                    return res
                }
                let res = (own.startDate, own.endDate, own.progress, false)
                rollupCache[id] = res
                return res
            } else if !childResults.isEmpty {
                let minS = childResults.map(\.start).min()!
                let maxE = childResults.map(\.end).max()!
                let avgP = Int((Double(childResults.reduce(0) { $0 + $1.progress }) / Double(childResults.count)).rounded())
                let res = (minS, maxE, avgP, true)
                rollupCache[id] = res
                return res
            }
            return nil
        }
        for n in graph.nodes { _ = computeRollup(n.id) }

        func accentHex(for node: GraphNode) -> String {
            if let c = customColors[node.id] { return c }
            switch branchColorMode {
            case .rainbow:
                return (node.layerIndex == 0 && node.outDegree > 0) ? theme.centralTopicHex : theme.branchColorHex(at: node.branchColorIndex)
            case .folder:
                return node.folderColorHex
            case .monochrome:
                return theme.isDark ? "#94A3B8" : "#334155"
            }
        }

        var rows: [XmindGanttRow] = []
        var visited = Set<UUID>()

        func walk(_ id: UUID, depth: Int) {
            guard visited.insert(id).inserted, let node = nodeById[id] else { return }
            let kids = (outMap[id] ?? []).filter { !visited.contains($0) && nodeById[$0] != nil }
            let own = tasks[id]
            let rollup = rollupCache[id]
            let start = rollup?.start
            let end = rollup?.end
            let progress = own?.progress ?? rollup?.progress ?? 0
            let overdue = (end != nil) && progress < 100 && (end! < today)

            let matchesFilter: Bool = {
                switch filter {
                case .all: return true
                case .scheduled: return start != nil
                case .inProgress: return start != nil && progress > 0 && progress < 100
                case .overdue: return overdue
                }
            }()

            if matchesFilter {
                rows.append(
                    XmindGanttRow(
                        id: id,
                        node: node,
                        depth: depth,
                        numberPrefix: numbers[id],
                        hasChildren: !kids.isEmpty,
                        isSummaryRollup: rollup?.isRollup ?? false,
                        startDate: start,
                        endDate: end,
                        progress: progress,
                        assignee: own?.assignee ?? "",
                        isMilestone: own?.isMilestone ?? false,
                        isOverdue: overdue,
                        marker: markers[id],
                        accentHex: accentHex(for: node)
                    )
                )
            }

            if !collapsedNodeIds.contains(id) {
                for kid in kids {
                    walk(kid, depth: depth + 1)
                }
            }
        }

        for r in roots { walk(r, depth: 0) }
        for orphan in graph.nodes where !visited.contains(orphan.id) {
            walk(orphan.id, depth: 0)
        }

        let allStarts = rows.compactMap(\.startDate)
        let allEnds = rows.compactMap(\.endDate)
        let earliest = min(today, allStarts.min() ?? today)
        let latest = max(cal.date(byAdding: .day, value: 24, to: today) ?? today, allEnds.max() ?? today)
        let timelineStart = cal.date(byAdding: .day, value: -4, to: earliest) ?? earliest
        let rawSpan = (cal.dateComponents([.day], from: timelineStart, to: latest).day ?? 30) + 10
        let totalDays = max(35, min(365, rawSpan))

        let ownTasks = Array(tasks.values)
        let scheduledCount = ownTasks.count
        let completedCount = ownTasks.filter { $0.progress >= 100 }.count
        let overdueCount = ownTasks.filter { $0.progress < 100 && $0.endDate < today }.count
        let avgProg = ownTasks.isEmpty ? 0 : Int((Double(ownTasks.reduce(0) { $0 + $1.progress }) / Double(ownTasks.count)).rounded())

        // Compute Dependency Edges (both cross-branch Relationships AND scheduled sibling/parent links) + Critical Path (CPM)!
        let rowById = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var depEdges: [Schedule.DependencyEdge] = []
        var depSet = Set<Schedule.DependencyEdge>()
        for rel in relationships {
            if let sRow = rowById[rel.sourceNodeId], let tRow = rowById[rel.targetNodeId],
               sRow.startDate != nil && tRow.startDate != nil && rel.sourceNodeId != rel.targetNodeId {
                let edge = Schedule.DependencyEdge(fromId: rel.sourceNodeId, toId: rel.targetNodeId)
                if depSet.insert(edge).inserted { depEdges.append(edge) }
            }
        }
        // Also link sequential scheduled explicit-link children where both have own tasks
        for e in graph.edges where e.kind == .explicitLink && e.sourceId != e.targetId {
            if tasks[e.sourceId] != nil && tasks[e.targetId] != nil && rowById[e.sourceId] != nil && rowById[e.targetId] != nil {
                let edge = Schedule.DependencyEdge(fromId: e.sourceId, toId: e.targetId)
                if depSet.insert(edge).inserted { depEdges.append(edge) }
            }
        }

        // Critical Path Method (CPM): find longest-duration chain (or latest-ending tasks if no deps exist)
        var criticalIds = Set<UUID>()
        let leafScheduled = rows.filter { $0.startDate != nil && !$0.isSummaryRollup }
        if !leafScheduled.isEmpty {
            var adj: [UUID: [UUID]] = [:]
            for d in depEdges { adj[d.fromId, default: []].append(d.toId) }
            var memoLen: [UUID: Int] = [:]
            var memoNext: [UUID: UUID] = [:]
            var activeStack = Set<UUID>()

            func longestPath(from id: UUID) -> Int {
                if let cached = memoLen[id] { return cached }
                guard activeStack.insert(id).inserted else { return 0 }
                defer { activeStack.remove(id) }
                let dur = tasks[id]?.durationDays ?? 1
                var bestSub = 0
                var bestChild: UUID? = nil
                for nxt in adj[id] ?? [] {
                    let candidate = longestPath(from: nxt)
                    if candidate > bestSub {
                        bestSub = candidate
                        bestChild = nxt
                    }
                }
                memoLen[id] = dur + bestSub
                if let bestChild { memoNext[id] = bestChild }
                return dur + bestSub
            }

            if !depEdges.isEmpty {
                var bestStart: UUID? = nil
                var bestScore = -1
                for r in leafScheduled {
                    let score = longestPath(from: r.id)
                    if score > bestScore {
                        bestScore = score
                        bestStart = r.id
                    }
                }
                var cur = bestStart
                var safety = 0
                while let id = cur, safety < 512 {
                    criticalIds.insert(id)
                    cur = memoNext[id]
                    safety += 1
                }
            } else if let latestEnd = leafScheduled.compactMap(\.endDate).max() {
                for r in leafScheduled where r.endDate == latestEnd {
                    criticalIds.insert(r.id)
                }
            }
        }

        return Schedule(
            rows: rows,
            timelineStart: timelineStart,
            totalDays: totalDays,
            scheduledCount: scheduledCount,
            completedCount: completedCount,
            overdueCount: overdueCount,
            averageProgress: avgProg,
            dependencyEdges: depEdges,
            criticalNodeIds: criticalIds
        )
    }

    /// Exports the Gantt schedule into standard RFC 4180 CSV (compatible with Excel, Numbers, Jira, Linear).
    public static func exportCSV(schedule: Schedule) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        func csvEsc(_ s: String) -> String {
            let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        var lines: [String] = ["Number,Topic,Start Date,Due Date,Duration (Days),Progress %,Assignee,Milestone,Critical Path"]
        for row in schedule.rows where row.startDate != nil && row.endDate != nil {
            let sStr = df.string(from: row.startDate!)
            let eStr = df.string(from: row.endDate!)
            let dur = max(1, (Calendar.current.dateComponents([.day], from: row.startDate!, to: row.endDate!).day ?? 0) + 1)
            let isCrit = schedule.criticalNodeIds.contains(row.id) ? "Yes" : "No"
            lines.append([
                csvEsc(row.numberPrefix ?? ""),
                csvEsc(row.node.displayTitle),
                sStr,
                eStr,
                "\(dur)",
                "\(row.progress)%",
                csvEsc(row.assignee),
                row.isMilestone ? "Yes" : "No",
                isCrit
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Exports scheduled tasks into standard RFC 5545 iCalendar (`.ics`) for Apple Calendar & Google Calendar!
    public static func exportICS(schedule: Schedule, calendarName: String = "Aexus Mind Map Schedule") -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd"
        df.timeZone = TimeZone(secondsFromGMT: 0)
        func icsEsc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        var lines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Aexus Notes//Xmind SVIP Gantt//EN",
            "X-WR-CALNAME:\(icsEsc(calendarName))"
        ]
        for row in schedule.rows where !row.isSummaryRollup {
            guard let s = row.startDate, let e = row.endDate else { continue }
            let endExclusive = Calendar.current.date(byAdding: .day, value: 1, to: e) ?? e
            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(row.id.uuidString)@aexusnotes.local")
            lines.append("DTSTART;VALUE=DATE:\(df.string(from: s))")
            lines.append("DTEND;VALUE=DATE:\(df.string(from: endExclusive))")
            let prefix = row.isMilestone ? "◆ " : ""
            lines.append("SUMMARY:\(icsEsc("\(prefix)\(row.node.displayTitle) (\(row.progress)%)"))")
            if !row.assignee.isEmpty {
                lines.append("DESCRIPTION:\(icsEsc("Owner: \(row.assignee)"))")
            }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// Interactive Xmind Pro Gantt Chart View integrated into the `Map | Outliner | Gantt` switcher.
struct XmindGanttView: View {
    let graph: KnowledgeGraph
    let theme: XmindColorTheme
    let branchColorMode: XmindBranchColorMode
    let palette: DiagramCanvasPalette
    let fontFamily: XmindFontFamily
    let numberingStyle: XmindNumberingStyle
    @ObservedObject var styleStore: XmindNodeStyleStore
    @Binding var collapsedNodeIds: Set<UUID>
    @Binding var focusedNodeId: UUID?
    let onSelectNote: (UUID) -> Void
    let onPreviewNote: ((UUID) -> Void)?

    @State private var scale: XmindGanttScale = .day
    @State private var filter: XmindGanttFilter = .all
    @State private var showCriticalPath: Bool = true
    @State private var dragDeltaDaysByNodeId: [UUID: Int] = [:]
    @State private var resizeEndDeltaDaysByNodeId: [UUID: Int] = [:]

    private let rowHeight: CGFloat = 38.0
    private let headerHeight: CGFloat = 44.0
    private let treeColumnWidth: CGFloat = 316.0

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM/dd"
        return df
    }()

    private static let monthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM yyyy"
        return df
    }()

    var body: some View {
        let schedule = XmindGanttEngine.buildSchedule(
            graph: graph,
            tasks: styleStore.taskByNodeId,
            relationships: styleStore.relationships(forSheet: styleStore.activeSheetId),
            markers: styleStore.markerByNodeId,
            customColors: styleStore.customColorByNodeId,
            customOrder: styleStore.siblingOrderByNodeId,
            collapsedNodeIds: collapsedNodeIds,
            theme: theme,
            branchColorMode: branchColorMode,
            numberingStyle: numberingStyle,
            filter: filter
        )

        VStack(spacing: 0) {
            ganttTopBar(schedule: schedule)
            Rectangle().fill(palette.hudBorder).frame(height: 0.75)

            if schedule.rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(palette.tertiaryText)
                    Text("No Matching Tasks")
                        .font(.system(size: 15, weight: .semibold, design: fontFamily.swiftUIDesign))
                        .foregroundStyle(palette.primaryText)
                    Text("Switch filter to All Topics or click + Schedule on any topic to build your interactive project Gantt chart.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.canvasBackground)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 0) {
                        // Left Sticky Task Tree Column
                        VStack(spacing: 0) {
                            HStack {
                                Text("TOPIC / TASK")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(palette.tertiaryText)
                                Spacer()
                                Text("PROGRESS")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: headerHeight)
                            .background(palette.toolbarBackground)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(palette.hudBorder).frame(height: 0.75)
                            }

                            ForEach(schedule.rows) { row in
                                treeTaskRow(row, isCritical: showCriticalPath && schedule.criticalNodeIds.contains(row.id))
                            }
                        }
                        .frame(width: treeColumnWidth)
                        .background(palette.cardFill)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(palette.hudBorder).frame(width: 0.75)
                        }

                        // Right Scrollable Interactive Timeline
                        ScrollView(.horizontal, showsIndicators: true) {
                            let dayW = scale.pointsPerDay
                            let totalW = max(620.0, CGFloat(schedule.totalDays) * dayW)
                            VStack(spacing: 0) {
                                timelineHeader(schedule: schedule, dayW: dayW, totalW: totalW)
                                ZStack(alignment: .topLeading) {
                                    timelineGridBackdrop(schedule: schedule, dayW: dayW, totalW: totalW, totalH: CGFloat(schedule.rows.count) * rowHeight)

                                    VStack(spacing: 0) {
                                        ForEach(schedule.rows) { row in
                                            timelineBarRow(row: row, schedule: schedule, dayW: dayW, totalW: totalW)
                                        }
                                    }

                                    // SVIP Dependency Connector Arrows between linked tasks!
                                    if !schedule.dependencyEdges.isEmpty {
                                        dependencyArrowLayer(schedule: schedule, dayW: dayW, totalW: totalW, totalH: CGFloat(schedule.rows.count) * rowHeight)
                                    }

                                    // Today Crimson Vertical Indicator Line
                                    let todayDays = Calendar.current.dateComponents([.day], from: schedule.timelineStart, to: Calendar.current.startOfDay(for: Date())).day ?? 0
                                    if todayDays >= 0 && todayDays < schedule.totalDays {
                                        let todayX = (CGFloat(todayDays) + 0.5) * dayW
                                        Rectangle()
                                            .fill(Color.red.opacity(0.82))
                                            .frame(width: 1.6, height: CGFloat(schedule.rows.count) * rowHeight)
                                            .offset(x: todayX)
                                            .allowsHitTesting(false)
                                    }
                                }
                            }
                            .frame(width: totalW)
                        }
                    }
                }
                .background(palette.canvasBackground)
            }
        }
    }

    private func ganttTopBar(schedule: XmindGanttEngine.Schedule) -> some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // Filter Pills
                    HStack(spacing: 3) {
                        ForEach(XmindGanttFilter.allCases) { f in
                            let active = filter == f
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) { filter = f }
                            } label: {
                                Text(f.displayName)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? palette.cardFill : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .fixedSize()
                    .padding(2.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.chipFill))

                    // Quick Auto-Schedule All Topics Button (1-click Xmind Pro starter!)
                    if schedule.scheduledCount == 0 && !graph.nodes.isEmpty {
                        Button {
                            autoScheduleHierarchy()
                        } label: {
                            Label("Auto-Schedule Timeline", systemImage: "calendar.badge.plus")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.accentColor))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }

                    Spacer(minLength: 8)

                    // Live Task Metrics Pill
                    HStack(spacing: 10) {
                        Label("\(schedule.scheduledCount) Scheduled", systemImage: "calendar")
                        Label("\(schedule.averageProgress)%", systemImage: "chart.pie.fill")
                        if schedule.overdueCount > 0 {
                            Label("\(schedule.overdueCount) Overdue", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(palette.chipFill))

                    // Critical Path Toggle + Export CSV / ICS Menu (Surpasses Xmind SVIP!)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { showCriticalPath.toggle() }
                    } label: {
                        Label("Critical Path", systemImage: "flame.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(showCriticalPath ? .white : palette.secondaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(showCriticalPath ? Color(red: 0.93, green: 0.30, blue: 0.24) : palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Highlight CPM Critical Path tasks on timeline")

                    #if canImport(AppKit)
                    Menu {
                        Button {
                            saveGanttText(XmindGanttEngine.exportCSV(schedule: schedule), ext: "csv", defaultName: "Aexus Gantt Schedule")
                        } label: {
                            Label("Export CSV (Excel / Jira)", systemImage: "tablecells")
                        }
                        Button {
                            saveGanttText(XmindGanttEngine.exportICS(schedule: schedule), ext: "ics", defaultName: "Aexus Mind Map Schedule")
                        } label: {
                            Label("Export iCalendar (.ics)", systemImage: "calendar.badge.plus")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 26, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(palette.chipFill))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Export Gantt to CSV or iCalendar (.ics)")
                    #endif

                    // Day / Week / Month Scale Switcher
                    HStack(spacing: 2) {
                        ForEach(XmindGanttScale.allCases) { s in
                            let active = scale == s
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { scale = s }
                            } label: {
                                Text(s.displayName)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? palette.cardFill : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .fixedSize()
                    .padding(2.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.chipFill))
                }
                .padding(.horizontal, 14)
                .frame(minWidth: geo.size.width, minHeight: 44, alignment: .leading)
            }
        }
        .frame(height: 44)
        .background(palette.toolbarBackground)
    }

    private func treeTaskRow(_ row: XmindGanttRow, isCritical: Bool) -> some View {
        let accent = isCritical ? Color(red: 0.94, green: 0.30, blue: 0.24) : GraphTheme.swiftUIColor(hex: row.accentHex)
        let isFocused = focusedNodeId == row.id
        let isCollapsed = collapsedNodeIds.contains(row.id)

        return HStack(spacing: 6) {
            if row.depth > 0 {
                Spacer().frame(width: CGFloat(min(row.depth, 5)) * 14.0)
            }

            if row.hasChildren {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        if isCollapsed { collapsedNodeIds.remove(row.id) } else { collapsedNodeIds.insert(row.id) }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
            } else {
                Circle()
                    .fill(accent.opacity(0.85))
                    .frame(width: 5.5, height: 5.5)
                    .frame(width: 16, height: 16)
            }

            if let marker = row.marker {
                Image(systemName: marker.systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
            }

            if let num = row.numberPrefix, !num.isEmpty {
                Text(num)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
            }

            Text(row.node.displayTitle)
                .font(.system(size: 12, weight: row.depth == 0 ? .bold : (row.hasChildren ? .semibold : .medium), design: fontFamily.swiftUIDesign))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if row.startDate != nil {
                // Click progress pill to cycle 0 -> 25 -> 50 -> 75 -> 100% instantly!
                Button {
                    cycleProgress(for: row.id)
                } label: {
                    Text("\(row.progress)%")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(row.progress >= 100 ? .white : (row.isOverdue ? .red : accent))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(row.progress >= 100 ? Color.green : (row.isOverdue ? Color.red.opacity(0.14) : accent.opacity(0.14))))
                }
                .buttonStyle(.plain)
                .help("Click to cycle progress (0% → 25% → 50% → 75% → 100%)")
            } else {
                Button {
                    _ = styleStore.ensureDefaultTask(for: row.id)
                } label: {
                    Text("+ Plan")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
        .background(isFocused ? accent.opacity(palette.isDark ? 0.16 : 0.08) : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hudBorder.opacity(0.65)).frame(height: 0.5)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            focusedNodeId = row.id
            onPreviewNote?(row.id)
        }
        .contextMenu {
            Button("Open Note in Editor") { onSelectNote(row.id) }
            if var info = styleStore.task(for: row.id) {
                Button(info.isMilestone ? "Convert to Task Bar" : "Mark as Milestone ◆") {
                    info.isMilestone.toggle()
                    if info.isMilestone { info.endDate = info.startDate }
                    styleStore.setTask(info, for: row.id)
                }
                Button("Remove Schedule", role: .destructive) {
                    styleStore.setTask(nil, for: row.id)
                }
            } else {
                Button("Schedule Task") {
                    _ = styleStore.ensureDefaultTask(for: row.id)
                }
            }
        }
    }

    private func timelineHeader(schedule: XmindGanttEngine.Schedule, dayW: CGFloat, totalW: CGFloat) -> some View {
        let cal = Calendar.current
        return Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.toolbarBackground))
            let today = cal.startOfDay(for: Date())
            var lastMonth = -1
            for d in 0..<schedule.totalDays {
                guard let date = cal.date(byAdding: .day, value: d, to: schedule.timelineStart) else { continue }
                let x = CGFloat(d) * dayW
                let comp = cal.dateComponents([.month, .day, .weekday], from: date)
                if comp.month != lastMonth {
                    lastMonth = comp.month ?? -1
                    let label = Self.monthFormatter.string(from: date)
                    context.draw(
                        Text(label).font(.system(size: 10.5, weight: .bold)).foregroundStyle(palette.primaryText),
                        at: CGPoint(x: x + 6, y: 11),
                        anchor: .leading
                    )
                }
                let isToday = cal.isDate(date, inSameDayAs: today)
                let showTick = (scale == .day) || (scale == .week && comp.weekday == 2) || (scale == .month && comp.day == 1)
                if showTick {
                    let dayText = scale == .day ? "\(comp.day ?? 1)" : Self.shortDateFormatter.string(from: date)
                    context.draw(
                        Text(dayText)
                            .font(.system(size: 9.5, weight: isToday ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(isToday ? Color.red : palette.secondaryText),
                        at: CGPoint(x: x + dayW * 0.5, y: 31),
                        anchor: .center
                    )
                }
            }
        }
        .frame(width: totalW, height: headerHeight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hudBorder).frame(height: 0.75)
        }
    }

    private func timelineGridBackdrop(schedule: XmindGanttEngine.Schedule, dayW: CGFloat, totalW: CGFloat, totalH: CGFloat) -> some View {
        let cal = Calendar.current
        return Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            for d in 0..<schedule.totalDays {
                guard let date = cal.date(byAdding: .day, value: d, to: schedule.timelineStart) else { continue }
                let x = CGFloat(d) * dayW
                let weekday = cal.component(.weekday, from: date)
                if weekday == 1 || weekday == 7 {
                    context.fill(
                        Path(CGRect(x: x, y: 0, width: dayW, height: size.height)),
                        with: .color(palette.isDark ? Color.white.opacity(0.025) : Color.black.opacity(0.022))
                    )
                }
                if scale == .day || weekday == 2 {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(line, with: .color(palette.hudBorder.opacity(0.45)), lineWidth: 0.5)
                }
            }
        }
        .frame(width: totalW, height: totalH)
    }

    private func timelineBarRow(row: XmindGanttRow, schedule: XmindGanttEngine.Schedule, dayW: CGFloat, totalW: CGFloat) -> some View {
        let cal = Calendar.current
        let isCritical = showCriticalPath && schedule.criticalNodeIds.contains(row.id)
        let accent = isCritical ? Color(red: 0.94, green: 0.30, blue: 0.24) : GraphTheme.swiftUIColor(hex: row.accentHex)

        return ZStack(alignment: .leading) {
            Color.clear
            if let start = row.startDate, let end = row.endDate {
                let dragShift = dragDeltaDaysByNodeId[row.id] ?? 0
                let resizeShift = resizeEndDeltaDaysByNodeId[row.id] ?? 0
                let startOffsetDays = (cal.dateComponents([.day], from: schedule.timelineStart, to: start).day ?? 0) + dragShift
                let rawDurationDays = max(1, (cal.dateComponents([.day], from: start, to: end).day ?? 0) + 1 + resizeShift)
                let barX = CGFloat(startOffsetDays) * dayW + 2
                let barW = max(row.isMilestone ? 18 : 22, CGFloat(rawDurationDays) * dayW - 4)

                if row.isMilestone {
                    // Milestone Diamond ◆
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(accent)
                            .frame(width: 14, height: 14)
                            .rotationEffect(.degrees(45))
                            .shadow(color: accent.opacity(0.35), radius: 3)
                        Text(row.node.displayTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                    }
                    .offset(x: barX)
                    .gesture(moveBarGesture(for: row, dayW: dayW))
                } else if row.isSummaryRollup {
                    // Xmind Pro Parent Summary Bracket Bar
                    VStack(spacing: 0) {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accent.opacity(palette.isDark ? 0.30 : 0.22))
                                .frame(width: barW, height: 10)
                            Capsule()
                                .fill(accent)
                                .frame(width: max(6, barW * CGFloat(row.progress) / 100.0), height: 10)
                        }
                    }
                    .offset(x: barX)
                } else {
                    // Interactive Draggable & Resizable Task Bar
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accent.opacity(palette.isDark ? 0.28 : 0.20))
                            .frame(width: barW, height: 22)

                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(row.isOverdue ? Color.red.opacity(0.86) : accent.opacity(0.90))
                            .frame(width: max(row.progress > 0 ? 10 : 0, barW * CGFloat(row.progress) / 100.0), height: 22)

                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(row.isOverdue ? Color.red : accent, lineWidth: 1.1)
                            .frame(width: barW, height: 22)

                        HStack(spacing: 4) {
                            Text(row.node.displayTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(row.progress >= 55 ? Color.white : palette.primaryText)
                                .lineLimit(1)
                            if !row.assignee.isEmpty {
                                Text("· \(row.assignee)")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(row.progress >= 55 ? Color.white.opacity(0.85) : palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 7)
                        .frame(width: max(20, barW - 8), alignment: .leading)

                        // Right-Edge Resize Handle
                        Rectangle()
                            .fill(Color.clear)
                            .frame(width: 10, height: 22)
                            .contentShape(Rectangle())
                            .offset(x: max(0, barW - 10))
                            .gesture(resizeBarGesture(for: row, dayW: dayW))
                    }
                    .offset(x: barX)
                    .gesture(moveBarGesture(for: row, dayW: dayW))
                }
            }
        }
        .frame(width: totalW, height: rowHeight, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hudBorder.opacity(0.55)).frame(height: 0.5)
        }
    }

    private func moveBarGesture(for row: XmindGanttRow, dayW: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                dragDeltaDaysByNodeId[row.id] = Int((value.translation.width / max(4, dayW)).rounded())
            }
            .onEnded { value in
                let delta = Int((value.translation.width / max(4, dayW)).rounded())
                dragDeltaDaysByNodeId.removeValue(forKey: row.id)
                guard delta != 0, var info = styleStore.task(for: row.id) else { return }
                let cal = Calendar.current
                if let ns = cal.date(byAdding: .day, value: delta, to: info.startDate),
                   let ne = cal.date(byAdding: .day, value: delta, to: info.endDate) {
                    info.startDate = ns
                    info.endDate = max(ns, ne)
                    styleStore.setTask(info, for: row.id, syncProgressMarker: false)
                }
            }
    }

    private func resizeBarGesture(for row: XmindGanttRow, dayW: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                resizeEndDeltaDaysByNodeId[row.id] = Int((value.translation.width / max(4, dayW)).rounded())
            }
            .onEnded { value in
                let delta = Int((value.translation.width / max(4, dayW)).rounded())
                resizeEndDeltaDaysByNodeId.removeValue(forKey: row.id)
                guard delta != 0, var info = styleStore.task(for: row.id) else { return }
                if let ne = Calendar.current.date(byAdding: .day, value: delta, to: info.endDate) {
                    info.endDate = max(info.startDate, ne)
                    styleStore.setTask(info, for: row.id, syncProgressMarker: false)
                }
            }
    }

    private func cycleProgress(for nodeId: UUID) {
        var info = styleStore.task(for: nodeId) ?? styleStore.ensureDefaultTask(for: nodeId)
        switch info.progress {
        case 0..<25: info.progress = 25
        case 25..<50: info.progress = 50
        case 50..<75: info.progress = 75
        case 75..<100: info.progress = 100
        default: info.progress = 0
        }
        styleStore.setTask(info, for: nodeId, syncProgressMarker: true)
    }

    private func dependencyArrowLayer(schedule: XmindGanttEngine.Schedule, dayW: CGFloat, totalW: CGFloat, totalH: CGFloat) -> some View {
        let cal = Calendar.current
        let rowIndexById = Dictionary(uniqueKeysWithValues: schedule.rows.enumerated().map { ($0.element.id, $0.offset) })
        let rowById = Dictionary(uniqueKeysWithValues: schedule.rows.map { ($0.id, $0) })

        return Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
            for dep in schedule.dependencyEdges {
                guard let sIdx = rowIndexById[dep.fromId],
                      let tIdx = rowIndexById[dep.toId],
                      let sRow = rowById[dep.fromId],
                      let tRow = rowById[dep.toId],
                      let sEnd = sRow.endDate,
                      let tStart = tRow.startDate else { continue }

                let sEndDays = (cal.dateComponents([.day], from: schedule.timelineStart, to: sEnd).day ?? 0) + 1
                let tStartDays = cal.dateComponents([.day], from: schedule.timelineStart, to: tStart).day ?? 0
                let x1 = CGFloat(sEndDays) * dayW - 2
                let y1 = (CGFloat(sIdx) + 0.5) * rowHeight
                let x2 = CGFloat(tStartDays) * dayW + 2
                let y2 = (CGFloat(tIdx) + 0.5) * rowHeight

                let isCrit = showCriticalPath && schedule.criticalNodeIds.contains(dep.fromId) && schedule.criticalNodeIds.contains(dep.toId)
                let color = isCrit ? Color(red: 0.94, green: 0.30, blue: 0.24) : palette.secondaryText.opacity(0.68)

                var p = Path()
                p.move(to: CGPoint(x: x1, y: y1))
                let jogX = x1 + 10
                p.addLine(to: CGPoint(x: jogX, y: y1))
                if x2 >= jogX + 8 {
                    p.addLine(to: CGPoint(x: jogX, y: y2))
                    p.addLine(to: CGPoint(x: x2, y: y2))
                } else {
                    let midY = (y1 + y2) * 0.5
                    p.addLine(to: CGPoint(x: jogX, y: midY))
                    p.addLine(to: CGPoint(x: x2 - 10, y: midY))
                    p.addLine(to: CGPoint(x: x2 - 10, y: y2))
                    p.addLine(to: CGPoint(x: x2, y: y2))
                }
                context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: isCrit ? 1.8 : 1.25, lineCap: .round, lineJoin: .round))

                // Small crisp arrowhead pointing right into target bar
                var arrow = Path()
                arrow.move(to: CGPoint(x: x2, y: y2))
                arrow.addLine(to: CGPoint(x: x2 - 5, y: y2 - 3.5))
                arrow.addLine(to: CGPoint(x: x2 - 5, y: y2 + 3.5))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(color))
            }
        }
        .frame(width: totalW, height: totalH)
        .allowsHitTesting(false)
    }

    #if canImport(AppKit)
    private func saveGanttText(_ text: String, ext: String, defaultName: String) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(defaultName).\(ext)"
        if let t = UTType(filenameExtension: ext) { panel.allowedContentTypes = [t] }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        }
    }
    #endif

    private func autoScheduleHierarchy() {
        let cal = Calendar.current
        let base = cal.startOfDay(for: Date())
        let sorted = graph.nodes.sorted { lhs, rhs in
            if lhs.layerIndex != rhs.layerIndex { return lhs.layerIndex < rhs.layerIndex }
            return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
        }
        var offset = 0
        for node in sorted where node.layerIndex >= 1 {
            let s = cal.date(byAdding: .day, value: offset, to: base) ?? base
            let e = cal.date(byAdding: .day, value: 3, to: s) ?? s
            styleStore.setTask(XmindTaskInfo(startDate: s, endDate: e, progress: 0), for: node.id, syncProgressMarker: false)
            offset += 2
        }
    }
}
