import Foundation
import SwiftUI
import AexusCore

// MARK: - 1. Synchronized XMind Outliner View (`MindMapStudioOutlinerView`)

public struct MindMapStudioOutlinerView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color

    @State private var hoveredNodeId: UUID? = nil
    @FocusState private var inlineFocusId: UUID?

    public init(store: MindMapStudioStore, accentColor: Color) {
        self.store = store
        self.accentColor = accentColor
    }

    private struct OutlineItem: Identifiable {
        let id: UUID
        let node: MindMapNodeModel
        let depth: Int
        let hasChildren: Bool
        let branchHex: String
        let numberPrefix: String?
    }

    private var flattenedRows: [OutlineItem] {
        guard let doc = store.activeDocument else { return [] }
        let snap = store.activeLayout
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [OutlineItem] = []

        func walk(_ node: MindMapNodeModel, depth: Int) {
            let kids = doc.children(of: node.id)
            let matchesSearch = q.isEmpty
                || node.title.lowercased().contains(q)
                || node.noteText.lowercased().contains(q)
                || node.labels.contains(where: { $0.lowercased().contains(q) })
            if matchesSearch || q.isEmpty {
                out.append(OutlineItem(
                    id: node.id,
                    node: node,
                    depth: depth,
                    hasChildren: !kids.isEmpty,
                    branchHex: snap.branchColorByNodeId[node.id] ?? "#E5A900",
                    numberPrefix: snap.numberingByNodeId[node.id]
                ))
            }
            guard !node.isCollapsed || !q.isEmpty else { return }
            for k in kids {
                walk(k, depth: depth + 1)
            }
        }

        if let root = doc.rootNode {
            walk(root, depth: 0)
        }
        for fl in doc.floatingTopics {
            walk(fl, depth: 0)
        }
        return out
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(flattenedRows) { row in
                    outlineRowView(row)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(MindMapStudioPalette.editorPaperBackground)
    }

    private func outlineRowView(_ row: OutlineItem) -> some View {
        let isFocused = (store.focusedNodeId == row.id)
        let isEditing = (store.editingNodeId == row.id)
        let isHovered = (hoveredNodeId == row.id)
        let branchColor = GraphTheme.swiftUIColor(hex: row.branchHex)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if row.depth > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<row.depth, id: \.self) { _ in
                            Rectangle()
                                .fill(MindMapStudioPalette.hairline)
                                .frame(width: 1)
                                .padding(.leading, 10)
                                .padding(.trailing, 14)
                        }
                    }
                }

                // Disclosure / Bullet dot
                if row.hasChildren && row.depth > 0 {
                    Button {
                        store.mutateActiveDocument { $0.toggleCollapse(nodeId: row.id) }
                    } label: {
                        Image(systemName: row.node.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(branchColor)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                } else {
                    Circle()
                        .fill(branchColor)
                        .frame(width: row.depth == 0 ? 10 : 7, height: row.depth == 0 ? 10 : 7)
                        .frame(width: 18, height: 18)
                }

                if let marker = row.node.marker {
                    Text(marker.shortBadgeText)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(GraphTheme.swiftUIColor(hex: marker.badgeColorHex), in: Capsule())
                }

                if let num = row.numberPrefix, !num.isEmpty {
                    Text(num)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                }

                if isEditing {
                    TextField("Topic title", text: $store.inlineEditDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: row.depth == 0 ? 20 : (row.depth == 1 ? 15.5 : 14), weight: row.depth <= 1 ? .semibold : .regular))
                        .focused($inlineFocusId, equals: row.id)
                        .onAppear { inlineFocusId = row.id }
                        .onSubmit { store.commitInlineEditing() }
                } else {
                    Text(row.node.displayTitle)
                        .font(.system(size: row.depth == 0 ? 20 : (row.depth == 1 ? 15.5 : 14), weight: row.depth == 0 ? .bold : (row.depth == 1 ? .semibold : .regular)))
                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                }

                ForEach(row.node.labels, id: \.self) { label in
                    Text("#\(label)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(branchColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(branchColor.opacity(0.12), in: Capsule())
                }

                Spacer()

                if isHovered || isFocused {
                    HStack(spacing: 4) {
                        if row.depth > 0 {
                            Button {
                                store.mutateActiveDocument { _ = $0.outdentNode(nodeId: row.id) }
                            } label: {
                                Image(systemName: "decrease.indent")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.plain)
                            .help("Outdent Topic (⇧Tab)")

                            Button {
                                store.mutateActiveDocument { _ = $0.indentNode(nodeId: row.id) }
                            } label: {
                                Image(systemName: "increase.indent")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.plain)
                            .help("Indent Topic (Tab)")
                        }

                        Button {
                            store.selectNode(row.id)
                            store.addChildToFocused()
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .help("Add Subtopic")

                        Button {
                            store.beginInlineEditing(nodeId: row.id)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.plain)
                        .help("Rename Topic")
                    }
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                }
            }

            if !row.node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(row.node.noteText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    .padding(.leading, CGFloat(row.depth) * 25 + 26)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isFocused ? accentColor.opacity(0.12) : (isHovered ? MindMapStudioPalette.hoverSurface : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { hoveredNodeId = $0 ? row.id : (hoveredNodeId == row.id ? nil : hoveredNodeId) }
        .onTapGesture(count: 2) {
            store.beginInlineEditing(nodeId: row.id)
        }
        .onTapGesture(count: 1) {
            store.selectNode(row.id)
        }
    }
}

// MARK: - 2. Interactive XMind Gantt Schedule View (`MindMapStudioGanttView`)

public struct MindMapStudioGanttView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color

    @State private var scale: XmindGanttScale = .day
    @State private var filter: XmindGanttFilter = .all

    public init(store: MindMapStudioStore, accentColor: Color) {
        self.store = store
        self.accentColor = accentColor
    }

    private struct ResolvedTaskRow: Identifiable {
        let id: UUID
        let node: MindMapNodeModel
        let depth: Int
        let isRollup: Bool
        let startDate: Date?
        let endDate: Date?
        let progress: Int
        let isMilestone: Bool
        let isOverdue: Bool
        let branchHex: String
    }

    private var computedSchedule: (rows: [ResolvedTaskRow], spanStart: Date, totalDays: Int) {
        guard let doc = store.activeDocument else {
            return ([], Calendar.current.startOfDay(for: Date()), 14)
        }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let snap = store.activeLayout

        // Rollup parent dates & average progress from scheduled descendants
        var rollupMemo: [UUID: (start: Date, end: Date, progress: Int)] = [:]
        func resolveRollup(_ node: MindMapNodeModel) -> (start: Date, end: Date, progress: Int)? {
            let kids = doc.children(of: node.id)
            var childSchedules: [(start: Date, end: Date, progress: Int)] = []
            for k in kids {
                if let r = resolveRollup(k) { childSchedules.append(r) }
            }
            if let own = node.taskInfo {
                let ownProg = node.marker?.impliedProgress ?? own.progress
                if childSchedules.isEmpty {
                    rollupMemo[node.id] = (own.startDate, own.endDate, ownProg)
                    return rollupMemo[node.id]
                }
            }
            guard !childSchedules.isEmpty else { return nil }
            let minStart = childSchedules.map(\.start).min() ?? today
            let maxEnd = childSchedules.map(\.end).max() ?? today
            let avgProg = Int(round(Double(childSchedules.map(\.progress).reduce(0, +)) / Double(childSchedules.count)))
            rollupMemo[node.id] = (minStart, maxEnd, avgProg)
            return rollupMemo[node.id]
        }

        if let root = doc.rootNode {
            _ = resolveRollup(root)
        }

        var rows: [ResolvedTaskRow] = []
        func emit(_ node: MindMapNodeModel, depth: Int) {
            let kids = doc.children(of: node.id)
            let own = node.taskInfo
            let rolled = rollupMemo[node.id]
            let start = own?.startDate ?? rolled?.start
            let end = own?.endDate ?? rolled?.end
            let prog = node.marker?.impliedProgress ?? own?.progress ?? rolled?.progress ?? 0
            let isOverdue = (end != nil && prog < 100 && end! < today)

            let passesFilter: Bool = {
                switch filter {
                case .all: return true
                case .scheduled: return start != nil
                case .inProgress: return start != nil && prog > 0 && prog < 100
                case .overdue: return isOverdue
                }
            }()

            if passesFilter {
                rows.append(ResolvedTaskRow(
                    id: node.id,
                    node: node,
                    depth: depth,
                    isRollup: own == nil && rolled != nil && !kids.isEmpty,
                    startDate: start,
                    endDate: end,
                    progress: prog,
                    isMilestone: own?.isMilestone ?? false,
                    isOverdue: isOverdue,
                    branchHex: snap.branchColorByNodeId[node.id] ?? "#E5A900"
                ))
            }
            guard !node.isCollapsed else { return }
            for k in kids {
                emit(k, depth: depth + 1)
            }
        }
        if let root = doc.rootNode { emit(root, depth: 0) }

        let allStarts = rows.compactMap(\.startDate)
        let allEnds = rows.compactMap(\.endDate)
        let rawMin = allStarts.min() ?? today
        let rawMax = allEnds.max() ?? (cal.date(byAdding: .day, value: 14, to: today) ?? today)
        let paddedStart = cal.date(byAdding: .day, value: -2, to: rawMin) ?? rawMin
        let paddedEnd = cal.date(byAdding: .day, value: 7, to: rawMax) ?? rawMax
        let days = max(14, (cal.dateComponents([.day], from: paddedStart, to: paddedEnd).day ?? 14) + 1)
        return (rows, paddedStart, days)
    }

    public var body: some View {
        let sched = computedSchedule
        let dayW = scale.pointsPerDay

        VStack(spacing: 0) {
            ganttToolbar
            Divider().opacity(0.5)

            HStack(spacing: 0) {
                // Left Task Tree Column
                VStack(spacing: 0) {
                    HStack {
                        Text("TOPIC")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                        Spacer()
                        Text("PROGRESS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(MindMapStudioPalette.toolbarSurface)

                    Divider().opacity(0.45)

                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(sched.rows) { row in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(GraphTheme.swiftUIColor(hex: row.branchHex))
                                        .frame(width: 7, height: 7)
                                        .padding(.leading, CGFloat(row.depth) * 14)

                                    Text(row.node.displayTitle)
                                        .font(.system(size: 13, weight: row.depth <= 1 ? .semibold : .regular))
                                        .lineLimit(1)

                                    Spacer()

                                    if row.startDate != nil {
                                        Button {
                                            cycleProgress(for: row)
                                        } label: {
                                            Text("\(row.progress)%")
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(row.isOverdue ? Color.red : GraphTheme.swiftUIColor(hex: row.branchHex))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(GraphTheme.swiftUIColor(hex: row.branchHex).opacity(0.13), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Button("+ Schedule") {
                                            scheduleTopicToday(row.id)
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(store.focusedNodeId == row.id ? accentColor.opacity(0.11) : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture { store.selectNode(row.id) }
                                Divider().opacity(0.25)
                            }
                        }
                    }
                }
                .frame(width: 310)

                Divider().opacity(0.5)

                // Right Timeline Canvas
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        timelineDateHeader(spanStart: sched.spanStart, totalDays: sched.totalDays, dayWidth: dayW)
                        Divider().opacity(0.45)

                        ForEach(sched.rows) { row in
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(store.focusedNodeId == row.id ? accentColor.opacity(0.06) : Color.clear)
                                    .frame(width: CGFloat(sched.totalDays) * dayW, height: 38)

                                if let sDate = row.startDate, let eDate = row.endDate {
                                    let startOff = CGFloat(Calendar.current.dateComponents([.day], from: sched.spanStart, to: sDate).day ?? 0)
                                    let durDays = CGFloat(max(1, (Calendar.current.dateComponents([.day], from: sDate, to: eDate).day ?? 0) + 1))
                                    let barX = max(0, startOff * dayW)
                                    let barW = max(18, durDays * dayW - 4)
                                    let barColor = GraphTheme.swiftUIColor(hex: row.branchHex)

                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: row.isRollup ? 4 : 6, style: .continuous)
                                            .fill(barColor.opacity(row.isRollup ? 0.25 : 0.22))
                                            .frame(width: barW, height: row.isRollup ? 12 : 20)

                                        RoundedRectangle(cornerRadius: row.isRollup ? 4 : 6, style: .continuous)
                                            .fill(barColor)
                                            .frame(width: barW * CGFloat(row.progress) / 100.0, height: row.isRollup ? 12 : 20)
                                    }
                                    .offset(x: barX + 2)
                                }
                            }
                            .frame(height: 38)
                            Divider().opacity(0.25)
                        }
                    }
                }
            }
        }
        .background(MindMapStudioPalette.editorPaperBackground)
    }

    private var ganttToolbar: some View {
        HStack(spacing: 12) {
            Picker("Scale", selection: $scale) {
                ForEach(XmindGanttScale.allCases) { sc in
                    Text(sc.displayName).tag(sc)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            Picker("Filter", selection: $filter) {
                ForEach(XmindGanttFilter.allCases) { fl in
                    Text(fl.displayName).tag(fl)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 320)

            Spacer()

            if let focused = store.focusedNode, focused.taskInfo == nil {
                Button {
                    scheduleTopicToday(focused.id)
                } label: {
                    Label("Schedule Selected Topic", systemImage: "calendar.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(MindMapStudioPalette.toolbarSurface)
    }

    private func timelineDateHeader(spanStart: Date, totalDays: Int, dayWidth: CGFloat) -> some View {
        let cal = Calendar.current
        let fmt: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = scale == .month ? "d" : "MMM d"
            return f
        }()

        return HStack(spacing: 0) {
            ForEach(0..<totalDays, id: \.self) { offset in
                let d = cal.date(byAdding: .day, value: offset, to: spanStart) ?? spanStart
                let isToday = cal.isDateInToday(d)
                Text(offset % (scale == .day ? 1 : (scale == .week ? 2 : 5)) == 0 ? fmt.string(from: d) : "")
                    .font(.system(size: 10, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? accentColor : MindMapStudioPalette.tertiaryInk)
                    .frame(width: dayWidth, height: 36)
                    .background(isToday ? accentColor.opacity(0.10) : Color.clear)
            }
        }
    }

    private func scheduleTopicToday(_ nodeId: UUID) {
        let today = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 3, to: today)
        store.mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId) {
                draft.nodes[idx].taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: end, progress: 25)
                draft.nodes[idx].marker = .task25
            }
        }
    }

    private func cycleProgress(for row: ResolvedTaskRow) {
        let nextProg = row.progress >= 100 ? 0 : (row.progress + 25)
        store.mutateActiveDocument { draft in
            guard let idx = draft.indexOfNode(id: row.id) else { return }
            if draft.nodes[idx].taskInfo == nil {
                draft.nodes[idx].taskInfo = MindMapNodeTaskInfo(progress: nextProg)
            } else {
                draft.nodes[idx].taskInfo?.progress = nextProg
            }
            switch nextProg {
            case 100: draft.nodes[idx].marker = .task100
            case 75: draft.nodes[idx].marker = .task75
            case 50: draft.nodes[idx].marker = .task50
            case 25: draft.nodes[idx].marker = .task25
            default: draft.nodes[idx].marker = .task0
            }
        }
    }
}

// MARK: - 3. Full-Screen XMind Pitch Presentation Mode (`MindMapStudioPitchView`)

public struct MindMapStudioPitchView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color

    @State private var pitchTheme: XmindPitchTheme = .editorialPaper
    @State private var currentSlideIndex: Int = 0
    @FocusState private var isPitchFocused: Bool

    public init(store: MindMapStudioStore, accentColor: Color) {
        self.store = store
        self.accentColor = accentColor
    }

    private struct PitchSlideModel: Identifiable {
        let id: String
        let kicker: String
        let title: String
        let subtitle: String
        let bullets: [(title: String, note: String, marker: MindMapMarker?)]
        let accentHex: String
    }

    private var slides: [PitchSlideModel] {
        guard let doc = store.activeDocument, let root = doc.rootNode else { return [] }
        let snap = store.activeLayout
        var built: [PitchSlideModel] = []

        let mainBranches = doc.children(of: root.id)
        built.append(PitchSlideModel(
            id: "hero-\(root.id.uuidString)",
            kicker: "MIND MAP OVERVIEW",
            title: root.displayTitle,
            subtitle: root.noteText.isEmpty ? "\(doc.nodes.count) topics · \(doc.structure.displayName)" : root.noteText,
            bullets: mainBranches.map { ($0.displayTitle, $0.noteText, $0.marker) },
            accentHex: "#E5A900"
        ))

        for (bIdx, branch) in mainBranches.enumerated() {
            let subKids = doc.children(of: branch.id)
            built.append(PitchSlideModel(
                id: "branch-\(branch.id.uuidString)",
                kicker: "SECTION \(bIdx + 1) OF \(mainBranches.count)",
                title: branch.displayTitle,
                subtitle: branch.quoteText ?? branch.noteText,
                bullets: subKids.map { ($0.displayTitle, $0.quoteText ?? $0.noteText, $0.marker) },
                accentHex: snap.branchColorByNodeId[branch.id] ?? "#007AFF"
            ))
        }
        return built
    }

    public var body: some View {
        let deck = slides
        let safeIdx = min(max(0, currentSlideIndex), max(0, deck.count - 1))
        let isDark = pitchTheme.isDark

        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [
                    GraphTheme.swiftUIColor(hex: pitchTheme.bgStartHex),
                    GraphTheme.swiftUIColor(hex: pitchTheme.bgEndHex)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            if !deck.isEmpty {
                let slide = deck[safeIdx]
                VStack(alignment: .leading, spacing: 24) {
                    Text(slide.kicker)
                        .font(.system(size: 12.5, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(GraphTheme.swiftUIColor(hex: slide.accentHex))

                    Text(slide.title)
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .foregroundStyle(isDark ? Color.white : Color.black.opacity(0.88))

                    if !slide.subtitle.isEmpty {
                        Text(slide.subtitle)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(isDark ? Color.white.opacity(0.74) : Color.black.opacity(0.62))
                    }

                    if !slide.bullets.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(slide.bullets.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 12) {
                                    Circle()
                                        .fill(GraphTheme.swiftUIColor(hex: slide.accentHex))
                                        .frame(width: 9, height: 9)
                                        .padding(.top, 7)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 8) {
                                            Text(item.title)
                                                .font(.system(size: 19, weight: .semibold))
                                                .foregroundStyle(isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.86))
                                            if let m = item.marker {
                                                Text(m.shortBadgeText)
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(GraphTheme.swiftUIColor(hex: m.badgeColorHex), in: Capsule())
                                            }
                                        }
                                        if !item.note.isEmpty {
                                            Text(item.note)
                                                .font(.system(size: 14))
                                                .foregroundStyle(isDark ? Color.white.opacity(0.68) : Color.black.opacity(0.58))
                                                .lineLimit(2)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(56)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(slide.id)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            // Bottom Pitch Control Bar
            HStack(spacing: 14) {
                Picker("Theme", selection: $pitchTheme) {
                    ForEach(XmindPitchTheme.allCases) { th in
                        Text(th.displayName).tag(th)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 130)

                Divider().frame(height: 16)

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        currentSlideIndex = max(0, safeIdx - 1)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.plain)
                .disabled(safeIdx == 0)

                Text("\(safeIdx + 1) / \(max(1, deck.count))")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        currentSlideIndex = min(max(0, deck.count - 1), safeIdx + 1)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.plain)
                .disabled(safeIdx >= deck.count - 1)

                Divider().frame(height: 16)

                Button("Exit Pitch") {
                    store.activeSubMode = .map
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 22)
        }
        .focusable()
        .focused($isPitchFocused)
        .focusEffectDisabled()
        .onAppear { isPitchFocused = true }
        .onKeyPress(.leftArrow) {
            currentSlideIndex = max(0, currentSlideIndex - 1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            currentSlideIndex = min(max(0, deck.count - 1), currentSlideIndex + 1)
            return .handled
        }
        .onKeyPress(.space) {
            currentSlideIndex = min(max(0, deck.count - 1), currentSlideIndex + 1)
            return .handled
        }
        .onKeyPress(.escape) {
            store.activeSubMode = .map
            return .handled
        }
    }
}
