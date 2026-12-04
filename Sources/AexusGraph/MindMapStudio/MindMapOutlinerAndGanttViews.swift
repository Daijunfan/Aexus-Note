import Foundation
import SwiftUI
import AexusCore

// MARK: - 1. Synchronized XMind Outliner View (`MindMapStudioOutlinerView`)

public struct MindMapStudioOutlinerView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color

    @ObservedObject private var l10n = AexusLocalization.shared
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
        let _ = l10n.language
        let rows = flattenedRows

        ScrollView {
            if rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 52, height: 52)
                        .background(accentColor.opacity(0.12), in: Circle())
                    Text(L10n.t("未找到匹配的思维导图主题", "No matching mind map topics"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                    Text(L10n.t("试试更换关键词，或清除过滤条件查看完整大纲。", "Try a different search term or clear filters to see the full outline."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Text(L10n.t("清除搜索过滤", "Clear Search Filter"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("清除搜索词", "Clear search query"))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 96)
            } else {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(rows) { row in
                        outlineRowView(row)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 26)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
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
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            store.mutateActiveDocument { $0.toggleCollapse(nodeId: row.id) }
                        }
                    } label: {
                        Image(systemName: row.node.isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(branchColor)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(row.node.isCollapsed ? L10n.t("展开子项", "Expand subtopics") : L10n.t("折叠子项", "Collapse subtopics"))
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
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(GraphTheme.swiftUIColor(hex: marker.badgeColorHex), in: Capsule())
                }

                if let num = row.numberPrefix, !num.isEmpty {
                    Text(num)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                }

                if isEditing {
                    AexusStyledInlineRenameField(
                        initialText: store.inlineEditDraft.isEmpty ? row.node.displayTitle : store.inlineEditDraft,
                        placeholder: L10n.t("输入主题名称…", "Enter topic title…"),
                        fontSize: row.depth == 0 ? 20 : (row.depth == 1 ? 15.5 : 14),
                        fontWeight: row.depth <= 1 ? .semibold : .regular,
                        accentColor: branchColor,
                        fillColor: MindMapStudioPalette.elevatedCardSurface,
                        height: row.depth == 0 ? 28 : 22,
                        onCommit: { newTitle, _ in
                            store.inlineEditDraft = newTitle
                            store.commitInlineEditing()
                        },
                        onCancel: { _ in
                            store.cancelInlineEditing()
                        }
                    )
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
                                withAnimation(MindMapStudioMotion.snappySpring) {
                                    store.mutateActiveDocument { _ = $0.outdentNode(nodeId: row.id) }
                                }
                            } label: {
                                Image(systemName: "decrease.indent")
                                    .font(.system(size: 11.5))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .mindMapPointingHand()
                            .help(L10n.t("提升层级 (⇧Tab)", "Outdent (⇧Tab)"))

                            Button {
                                withAnimation(MindMapStudioMotion.snappySpring) {
                                    store.mutateActiveDocument { _ = $0.indentNode(nodeId: row.id) }
                                }
                            } label: {
                                Image(systemName: "increase.indent")
                                    .font(.system(size: 11.5))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .mindMapPointingHand()
                            .help(L10n.t("降低层级 (Tab)", "Indent (Tab)"))
                        }

                        Button {
                            withAnimation(MindMapStudioMotion.snappySpring) {
                                store.selectNode(row.id)
                                store.addChildToFocused()
                            }
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 12))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .mindMapPointingHand()
                        .help(L10n.t("添加子主题", "Add Subtopic"))

                        Button {
                            store.beginInlineEditing(nodeId: row.id)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11.5))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .mindMapPointingHand()
                        .help(L10n.t("重命名主题", "Rename Topic"))
                    }
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    .transition(.opacity)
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
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isFocused ? accentColor.opacity(0.13) : (isHovered ? MindMapStudioPalette.hoverSurface : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(isFocused ? accentColor.opacity(0.32) : Color.clear, lineWidth: 0.75)
        )
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { hoveredNodeId = $0 ? row.id : (hoveredNodeId == row.id ? nil : hoveredNodeId) }
        .mindMapPointingHand()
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

    @Namespace private var ganttScaleNS
    @Namespace private var ganttFilterNS
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var scale: XmindGanttScale = .day
    @State private var filter: XmindGanttFilter = .all
    @State private var hoveredRowId: UUID? = nil
    @State private var isScheduleBtnHovered: Bool = false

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
            let isOverdue: Bool = {
                guard let validEnd = end else { return false }
                return prog < 100 && validEnd < today
            }()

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
        let _ = l10n.language
        let sched = computedSchedule
        let dayW = scale.pointsPerDay

        VStack(spacing: 0) {
            ganttToolbar
            Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5)

            if sched.rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 52, height: 52)
                        .background(accentColor.opacity(0.12), in: Circle())
                    Text(L10n.t("当前筛选条件下暂无排期任务", "No scheduled tasks for this filter"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                    Text(L10n.t("切回「全部」视图，点击任意主题右侧「+ 排期」即可生成甘特时间条。", "Switch back to \"All Topics\" and click \"+ Schedule\" on any topic to add it to the Gantt timeline."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            filter = .all
                        }
                    } label: {
                        Text(L10n.t("显示全部导图主题", "Show All Topics"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // Left Task Tree Column
                    VStack(spacing: 0) {
                        HStack {
                            Text(L10n.t("导图主题", "Topic"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                            Spacer()
                            Text(L10n.t("完成度", "Progress"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(MindMapStudioPalette.toolbarSurface)

                        Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5)

                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(sched.rows) { row in
                                    let isFocused = (store.focusedNodeId == row.id)
                                    let isHovered = (hoveredRowId == row.id)
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(GraphTheme.swiftUIColor(hex: row.branchHex))
                                            .frame(width: 7, height: 7)
                                            .padding(.leading, CGFloat(row.depth) * 14)

                                        Text(row.node.displayTitle)
                                            .font(.system(size: 13, weight: row.depth <= 1 ? .semibold : .regular))
                                            .foregroundStyle(MindMapStudioPalette.primaryInk)
                                            .lineLimit(1)

                                        Spacer()

                                        if row.startDate != nil {
                                            Button {
                                                withAnimation(MindMapStudioMotion.snappySpring) {
                                                    cycleProgress(for: row)
                                                }
                                            } label: {
                                                Text("\(row.progress)%")
                                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(row.isOverdue ? Color.red : GraphTheme.swiftUIColor(hex: row.branchHex))
                                                    .padding(.horizontal, 6.5)
                                                    .padding(.vertical, 2)
                                                    .background(GraphTheme.swiftUIColor(hex: row.branchHex).opacity(0.14), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                            .mindMapPointingHand()
                                            .help(L10n.t("点击循环切换完成进度", "Click to cycle task progress"))
                                        } else {
                                            Button {
                                                withAnimation(MindMapStudioMotion.snappySpring) {
                                                    scheduleTopicToday(row.id)
                                                }
                                            } label: {
                                                Text(L10n.t("+ 排期", "+ Schedule"))
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(isHovered ? accentColor : MindMapStudioPalette.tertiaryInk)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(isHovered ? accentColor.opacity(0.12) : Color.clear, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                            .mindMapPointingHand()
                                            .help(L10n.t("从今日起排期 4 天", "Schedule 4 days starting today"))
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 38)
                                    .background(
                                        isFocused
                                            ? accentColor.opacity(0.12)
                                            : (isHovered ? MindMapStudioPalette.hoverSurface : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                    .onHover { inside in hoveredRowId = inside ? row.id : (hoveredRowId == row.id ? nil : hoveredRowId) }
                                    .mindMapPointingHand()
                                    .onTapGesture { store.selectNode(row.id) }
                                    Rectangle().fill(MindMapStudioPalette.hairline.opacity(0.55)).frame(height: 0.5)
                                }
                            }
                        }
                    }
                    .frame(width: 310)

                    Rectangle().fill(MindMapStudioPalette.hairline).frame(width: 0.5)

                    // Right Timeline Canvas
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            timelineDateHeader(spanStart: sched.spanStart, totalDays: sched.totalDays, dayWidth: dayW)
                            Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5)

                            ForEach(sched.rows) { row in
                                ZStack(alignment: .leading) {
                                    Rectangle()
                                        .fill(
                                            store.focusedNodeId == row.id
                                                ? accentColor.opacity(0.06)
                                                : (hoveredRowId == row.id ? MindMapStudioPalette.hoverSurface.opacity(0.5) : Color.clear)
                                        )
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
                                Rectangle().fill(MindMapStudioPalette.hairline.opacity(0.55)).frame(height: 0.5)
                            }
                        }
                    }
                }
            }
        }
        .background(MindMapStudioPalette.editorPaperBackground)
    }

    private var ganttToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(XmindGanttScale.allCases) { sc in
                    let isSelected = (scale == sc)
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            scale = sc
                        }
                    } label: {
                        Text(sc.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(MindMapStudioPalette.activeSegmentSurface)
                                        .matchedGeometryEffect(id: "ganttScaleActive", in: ganttScaleNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("时间粒度：\(sc.displayName)", "Scale: \(sc.displayName)"))
                }
            }
            .padding(2.5)
            .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 2) {
                ForEach(XmindGanttFilter.allCases) { fl in
                    let isSelected = (filter == fl)
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            filter = fl
                        }
                    } label: {
                        Text(fl.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(MindMapStudioPalette.activeSegmentSurface)
                                        .matchedGeometryEffect(id: "ganttFilterActive", in: ganttFilterNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("筛选排期：\(fl.displayName)", "Filter: \(fl.displayName)"))
                }
            }
            .padding(2.5)
            .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            if let focused = store.focusedNode, focused.taskInfo == nil {
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        scheduleTopicToday(focused.id)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L10n.t("为当前选中主题排期", "Schedule Selected Topic"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        isScheduleBtnHovered ? accentColor.opacity(0.22) : accentColor.opacity(0.14),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .onHover { isScheduleBtnHovered = $0 }
                .mindMapPointingHand()
                .help(L10n.t("为当前选中主题创建起止排期", "Create start and due dates for the selected topic"))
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
            f.locale = l10n.effectiveLocale
            f.dateFormat = scale == .month ? "d" : (l10n.isEnglish ? "MMM d" : "M/d")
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

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var pitchTheme: XmindPitchTheme = .editorialPaper
    @State private var currentSlideIndex: Int = 0
    @State private var isExitHovered: Bool = false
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
            kicker: L10n.t("思维导图总览", "MIND MAP OVERVIEW"),
            title: root.displayTitle,
            subtitle: root.noteText.isEmpty
                ? L10n.t("\(doc.nodes.count) 个主题 · \(doc.structure.localizedName)", "\(doc.nodes.count) Topics · \(doc.structure.localizedName)")
                : root.noteText,
            bullets: mainBranches.map { ($0.displayTitle, $0.noteText, $0.marker) },
            accentHex: "#E5A900"
        ))

        for (bIdx, branch) in mainBranches.enumerated() {
            let subKids = doc.children(of: branch.id)
            built.append(PitchSlideModel(
                id: "branch-\(branch.id.uuidString)",
                kicker: L10n.t("第 \(bIdx + 1) 部分 / 共 \(mainBranches.count) 部分", "SECTION \(bIdx + 1) OF \(mainBranches.count)"),
                title: branch.displayTitle,
                subtitle: branch.quoteText ?? branch.noteText,
                bullets: subKids.map { ($0.displayTitle, $0.quoteText ?? $0.noteText, $0.marker) },
                accentHex: snap.branchColorByNodeId[branch.id] ?? "#007AFF"
            ))
        }
        return built
    }

    public var body: some View {
        let _ = l10n.language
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

            // Bottom Frosted Glass Pitch Control Bar
            HStack(spacing: 12) {
                Menu {
                    ForEach(XmindPitchTheme.allCases) { th in
                        Button(pitchTheme == th ? "✓ \(th.displayName)" : th.displayName) {
                            withAnimation(MindMapStudioMotion.snappySpring) {
                                pitchTheme = th
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(pitchTheme.displayName)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(MindMapStudioPalette.primaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
                .menuStyle(.borderlessButton)
                .mindMapPointingHand()
                .help(L10n.t("切换演说舞台主题", "Switch presentation theme"))

                Rectangle().fill(MindMapStudioPalette.hairline).frame(width: 1, height: 15)

                MindMapToolbarIconButton(
                    systemImage: "chevron.left",
                    tooltip: L10n.t("上一页 (←)", "Previous Slide (←)"),
                    isDisabled: safeIdx == 0,
                    accentColor: accentColor,
                    size: CGSize(width: 26, height: 24),
                    iconSize: 11.5
                ) {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        currentSlideIndex = max(0, safeIdx - 1)
                    }
                }

                Text("\(safeIdx + 1) / \(max(1, deck.count))")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MindMapStudioPalette.primaryInk)

                MindMapToolbarIconButton(
                    systemImage: "chevron.right",
                    tooltip: L10n.t("下一页 (→ / Space)", "Next Slide (→ / Space)"),
                    isDisabled: safeIdx >= deck.count - 1,
                    accentColor: accentColor,
                    size: CGSize(width: 26, height: 24),
                    iconSize: 11.5
                ) {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        currentSlideIndex = min(max(0, deck.count - 1), safeIdx + 1)
                    }
                }

                Rectangle().fill(MindMapStudioPalette.hairline).frame(width: 1, height: 15)

                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.activeSubMode = .map
                    }
                } label: {
                    Text(L10n.t("退出演说 (Esc)", "Exit Pitch (Esc)"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            isExitHovered ? accentColor.opacity(0.88) : accentColor,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .onHover { isExitHovered = $0 }
                .mindMapPointingHand()
                .help(L10n.t("退出全屏演说模式 (Esc)", "Exit Pitch Presentation (Esc)"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(MindMapStudioPalette.hairline, lineWidth: 0.8))
            .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
            .padding(.bottom, 22)
        }
        .focusable()
        .focused($isPitchFocused)
        .focusEffectDisabled()
        .onAppear { isPitchFocused = true }
        .onKeyPress(.leftArrow) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                currentSlideIndex = max(0, currentSlideIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                currentSlideIndex = min(max(0, deck.count - 1), currentSlideIndex + 1)
            }
            return .handled
        }
        .onKeyPress(.space) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                currentSlideIndex = min(max(0, deck.count - 1), currentSlideIndex + 1)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            withAnimation(MindMapStudioMotion.snappySpring) {
                store.activeSubMode = .map
            }
            return .handled
        }
    }
}
