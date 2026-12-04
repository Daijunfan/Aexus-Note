import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Notion-style 6th database view: Horizontal Gantt / Timeline with Day/Week/Month/Quarter zoom,
/// Today indicator line, collapsible group swimlanes, interactive drag-to-move & drag-to-resize bars,
/// 1-click unscheduled row scheduling, and finish-to-start Bezier dependency connectors.
public struct DatabaseTimelineView: View {
    @ObservedObject public var store: WorkspaceStore
    @ObservedObject public var controller: DatabaseV2Controller
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private enum DragMode: Equatable {
        case move
        case resizeEnd
    }

    private struct ActiveBarDrag: Equatable {
        let itemId: UUID
        let mode: DragMode
        let originalSpan: TimelineScheduleSpan
        var dayDelta: Int
    }

    @State private var activeDrag: ActiveBarDrag? = nil
    @State private var newTimelineRowTitle: String = ""
    @State private var hoveredRowId: UUID? = nil
    @State private var hoveredScale: TimelineZoomScale? = nil
    @Namespace private var timelineZoomNamespace

    public init(
        store: WorkspaceStore,
        controller: DatabaseV2Controller,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color = Color(wsHex: "#007AFF")
    ) {
        self.store = store
        self.controller = controller
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
    }

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var config: DatabaseAdvancedConfig {
        controller.config(for: liveDatabase)
    }

    private var scale: TimelineZoomScale {
        config.timelineScale
    }

    private var dayWidth: CGFloat {
        scale.dayColumnWidth
    }

    private var nameColumnWidth: CGFloat {
        compact ? 186 : 242
    }

    private var rowHeight: CGFloat {
        compact ? 38 : 44
    }

    private var groupHeaderHeight: CGFloat {
        34
    }

    private var calendar: Calendar { .current }

    private var anchorDate: Date {
        if let explicit = controller.timelineAnchorDateByDatabaseId[liveDatabase.id] {
            return calendar.startOfDay(for: explicit)
        }
        let base = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: -5, to: base) ?? base
    }

    private var visibleDays: [Date] {
        let start = anchorDate
        return (0..<scale.visibleDayCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start)
        }
    }

    private var totalGridWidth: CGFloat {
        CGFloat(visibleDays.count) * dayWidth
    }

    private var dateProperties: [DatabasePropertySchema] {
        liveDatabase.properties.filter { $0.type == .date }
    }

    private enum FlatTimelineRow: Identifiable {
        case groupHeader(DatabaseItemGroup)
        case itemRow(WorkspaceItem)

        var id: String {
            switch self {
            case .groupHeader(let g): return "grp:\(g.key)"
            case .itemRow(let item): return "row:\(item.id.uuidString)"
            }
        }
    }

    private var flatRows: [FlatTimelineRow] {
        if config.groupBy.field.isEnabled {
            let groups = controller.groupedItems(for: liveDatabase)
            var out: [FlatTimelineRow] = []
            for group in groups {
                out.append(.groupHeader(group))
                if !group.isCollapsed {
                    for item in group.items {
                        out.append(.itemRow(item))
                    }
                }
            }
            return out
        } else {
            return controller.queriedItems(for: liveDatabase).map { .itemRow($0) }
        }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            timelineControlHeader
            Rectangle()
                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                .frame(height: 0.5)

            GeometryReader { _ in
                ScrollView(.vertical, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 0) {
                        // Left Sticky-Style Task Title Column
                        leftTaskColumn
                            .frame(width: nameColumnWidth)
                            .background(WorkspaceDesignTokens.panelBackground(colorScheme))

                        Rectangle()
                            .fill(WorkspaceDesignTokens.border(colorScheme))
                            .frame(width: 0.75)

                        // Right Horizontal Scrollable Gantt Grid
                        ScrollView(.horizontal, showsIndicators: true) {
                            ZStack(alignment: .topLeading) {
                                ganttBackgroundGrid
                                ganttTodayLine
                                ganttBarsAndSwimlanesLayer
                                dependencyOverlayLayer
                            }
                            .frame(width: totalGridWidth, height: max(totalTimelineHeight, 220))
                        }
                    }
                }
            }

            if !compact {
                timelineFooterComposer
            }
        }
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private var totalTimelineHeight: CGFloat {
        let axisHeight: CGFloat = 46
        let rowsHeight = flatRows.reduce(CGFloat(0)) { acc, entry in
            switch entry {
            case .groupHeader: return acc + groupHeaderHeight
            case .itemRow: return acc + rowHeight
            }
        }
        return axisHeight + rowsHeight + 12
    }

    // MARK: - Top Timeline Controls

    private var timelineControlHeader: some View {
        let items = controller.queriedItems(for: liveDatabase)
        let scheduledCount = items.filter {
            DatabaseV2QueryEngine.resolvedTimelineSpan(for: $0, database: liveDatabase, config: config) != nil
        }.count

        return ViewThatFits(in: .horizontal) {
            timelineControls(scheduledCount: scheduledCount, totalCount: items.count, expandedScale: true)
            timelineControls(scheduledCount: scheduledCount, totalCount: items.count, expandedScale: false)
        }
        .frame(height: 38)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func timelineControls(scheduledCount: Int, totalCount: Int, expandedScale: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    shiftPeriod(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("上一周期", "Previous period"))
                .accessibilityLabel(L10n.t("上一周期", "Previous period"))

                Button {
                    let todayAnchor = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: Date())) ?? Date()
                    withAnimation(AexusMotion.snappySpring) {
                        controller.timelineAnchorDateByDatabaseId[liveDatabase.id] = todayAnchor
                    }
                } label: {
                    Text(L10n.t("今天", "Today"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()

                Button {
                    shiftPeriod(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("下一周期", "Next period"))
                .accessibilityLabel(L10n.t("下一周期", "Next period"))
            }

            Text(periodTitleText)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)

            Text(expandedScale ? L10n.t("已排期 \(scheduledCount)/\(totalCount)", "\(scheduledCount)/\(totalCount) scheduled") : "\(scheduledCount)/\(totalCount)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule())
                .fixedSize()
                .accessibilityLabel(L10n.t("已排期 \(scheduledCount) / 共 \(totalCount) 项", "\(scheduledCount) of \(totalCount) scheduled"))

            Spacer()

            if !dateProperties.isEmpty && !compact {
                Menu {
                    Button(L10n.t("默认（截止日期）", "Default (Due Date)")) {
                        controller.updateConfig(for: liveDatabase.id) { cfg in
                            cfg.timelineStartPropertyId = nil
                            cfg.timelineEndPropertyId = nil
                        }
                    }
                    Divider()
                    ForEach(dateProperties) { dp in
                        Button(L10n.t("起始字段：\(dp.name)", "Start by: \(dp.name)")) {
                            controller.updateConfig(for: liveDatabase.id) { cfg in
                                cfg.timelineStartPropertyId = dp.id
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 11))
                        Text(L10n.t("日期字段", "Dates"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if expandedScale {
                timelineScaleButtons
            } else {
                timelineScaleMenu
            }
        }
        .padding(.horizontal, compact ? 10 : 18)
    }

    private var timelineScaleButtons: some View {
        HStack(spacing: 2) {
            ForEach(TimelineZoomScale.allCases) { s in
                let isSelected = (scale == s)
                let isHovered = (hoveredScale == s)
                Button {
                    selectScale(s)
                } label: {
                    Text(s.localizedDisplayName)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, compact ? 7 : 9)
                        .frame(height: 22)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "timelineZoomPill", in: timelineZoomNamespace)
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(WorkspaceDesignTokens.hoverFill(colorScheme))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 5.5))
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(AexusMotion.microHover) {
                        if hovering { hoveredScale = s }
                        else if hoveredScale == s { hoveredScale = nil }
                    }
                }
            }
        }
        .padding(2)
        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }

    private var timelineScaleMenu: some View {
        Menu {
            ForEach(TimelineZoomScale.allCases) { option in
                Button {
                    selectScale(option)
                } label: {
                    if option == scale {
                        Label(option.localizedDisplayName, systemImage: "checkmark")
                    } else {
                        Text(option.localizedDisplayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(scale.localizedDisplayName)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11.5, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("时间轴缩放粒度", "Timeline scale"))
    }

    private func selectScale(_ scale: TimelineZoomScale) {
        withAnimation(AexusMotion.snappySpring) {
            controller.updateConfig(for: liveDatabase.id) { $0.timelineScale = scale }
        }
    }

    private static let fullMonthFormatterZH: DateFormatter = {
        let mf = DateFormatter()
        mf.locale = Locale(identifier: "zh_Hans")
        mf.dateFormat = "yyyy年M月"
        return mf
    }()

    private static let fullMonthFormatterEN: DateFormatter = {
        let mf = DateFormatter()
        mf.locale = Locale(identifier: "en_US")
        mf.dateFormat = "MMMM yyyy"
        return mf
    }()

    private static let shortMonthFormatterZH: DateFormatter = {
        let shortM = DateFormatter()
        shortM.locale = Locale(identifier: "zh_Hans")
        shortM.dateFormat = "yyyy年M月"
        return shortM
    }()

    private static let shortMonthFormatterEN: DateFormatter = {
        let shortM = DateFormatter()
        shortM.locale = Locale(identifier: "en_US")
        shortM.dateFormat = "MMM yyyy"
        return shortM
    }()

    private var periodTitleText: String {
        guard let first = visibleDays.first, let last = visibleDays.last else {
            return ""
        }
        let fullFmt = L10n.isEnglish ? Self.fullMonthFormatterEN : Self.fullMonthFormatterZH
        let shortFmt = L10n.isEnglish ? Self.shortMonthFormatterEN : Self.shortMonthFormatterZH
        if calendar.component(.month, from: first) == calendar.component(.month, from: last),
           calendar.component(.year, from: first) == calendar.component(.year, from: last) {
            return fullFmt.string(from: first)
        }
        return "\(shortFmt.string(from: first)) – \(shortFmt.string(from: last))"
    }

    private func shiftPeriod(by multiplier: Int) {
        let stepDays: Int
        switch scale {
        case .day: stepDays = 7
        case .week: stepDays = 14
        case .month: stepDays = 30
        case .quarter: stepDays = 60
        }
        if let shifted = calendar.date(byAdding: .day, value: stepDays * multiplier, to: anchorDate) {
            withAnimation(WorkspaceDesignTokens.microSpring) {
                controller.timelineAnchorDateByDatabaseId[liveDatabase.id] = shifted
            }
        }
    }

    // MARK: - Left Task Name Column

    private var leftTaskColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.t("任务", "TASK"))
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.t("周期", "SPAN"))
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(WorkspaceDesignTokens.panelBackground(colorScheme))

            Rectangle()
                .fill(WorkspaceDesignTokens.border(colorScheme))
                .frame(height: 0.75)

            ForEach(flatRows) { entry in
                switch entry {
                case .groupHeader(let group):
                    Button {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            controller.toggleGroupCollapsed(databaseId: liveDatabase.id, groupKey: group.key)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: group.isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            Circle()
                                .fill(Color(wsHex: group.colorHex))
                                .frame(width: 7.5, height: 7.5)
                            Text(group.localizedTitle(in: liveDatabase))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text("\(group.items.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule())
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: groupHeaderHeight)
                        .background(WorkspaceDesignTokens.columnBackground(colorScheme))
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()

                case .itemRow(let item):
                    let span = effectiveSpan(for: item)
                    HStack(spacing: 7) {
                        Button {
                            withAnimation(WorkspaceDesignTokens.checkboxSpring) {
                                store.toggleItemCompleted(id: item.id)
                            }
                        } label: {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(
                                    item.isCompleted
                                        ? WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme)
                                        : Color.secondary.opacity(0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()

                        Button {
                            store.inspectedItem = item
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .strikethrough(item.isCompleted, color: .secondary)
                                .foregroundStyle(item.isCompleted ? .secondary : .primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()

                        if let span {
                            let days = span.durationDays(calendar: calendar)
                            Text(L10n.t("\(days)天", "\(days)d"))
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        } else {
                            Button {
                                let today = calendar.startOfDay(for: Date())
                                let end = calendar.date(byAdding: .day, value: 2, to: today) ?? today
                                controller.updateTimelineSpan(database: liveDatabase, item: item, startDate: today, endDate: end)
                            } label: {
                                Text(L10n.t("+ 排期", "+ Set"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                            .help(L10n.t("从今天开始排期（3 天）", "Schedule starting today (3 days)"))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: rowHeight)
                    .background(
                        hoveredRowId == item.id
                            ? WorkspaceDesignTokens.hoverFill(colorScheme)
                            : Color.clear
                    )
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(WorkspaceDesignTokens.hairline(colorScheme))
                            .frame(height: 0.5)
                    }
                    .onHover { hovering in
                        if hovering { hoveredRowId = item.id }
                        else if hoveredRowId == item.id { hoveredRowId = nil }
                    }
                }
            }
        }
    }

    // MARK: - Gantt Grid, Today Marker & Swimlanes

    private var ganttBackgroundGrid: some View {
        let days = visibleDays
        return VStack(spacing: 0) {
            // 2-tier Axis Header (Month Banner + Day Numbers)
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                    let isWeekend = calendar.isDateInWeekend(day)
                    let isToday = calendar.isDateInToday(day)
                    let dayNum = calendar.component(.day, from: day)
                    let showMonth = (idx == 0 || dayNum == 1)

                    VStack(spacing: 2) {
                        if showMonth {
                            Text(L10n.isEnglish ? shortMonthString(day).uppercased() : shortMonthString(day))
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(accentColor)
                                .lineLimit(1)
                        } else {
                            Text(scale == .quarter ? "" : shortWeekdayInitial(day))
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }

                        if scale != .quarter || dayNum == 1 || dayNum == 15 {
                            Text("\(dayNum)")
                                .font(.system(size: 10.5, weight: isToday ? .bold : .medium, design: .rounded))
                                .foregroundStyle(isToday ? Color.white : (isWeekend ? Color.secondary : Color.primary))
                                .padding(.horizontal, isToday ? 4.5 : 0)
                                .padding(.vertical, isToday ? 1 : 0)
                                .background(
                                    Capsule()
                                        .fill(isToday ? WorkspaceDesignTokens.overdueColor : Color.clear)
                                )
                        }
                    }
                    .frame(width: dayWidth, height: 46)
                    .background(isWeekend ? WorkspaceDesignTokens.subtleFill(colorScheme).opacity(0.6) : Color.clear)
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(WorkspaceDesignTokens.hairline(colorScheme))
                            .frame(width: 0.5)
                    }
                }
            }
            .background(WorkspaceDesignTokens.panelBackground(colorScheme))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(WorkspaceDesignTokens.border(colorScheme))
                    .frame(height: 0.75)
            }

            // Vertical day columns background
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    let isWeekend = calendar.isDateInWeekend(day)
                    Rectangle()
                        .fill(isWeekend ? WorkspaceDesignTokens.subtleFill(colorScheme).opacity(0.45) : Color.clear)
                        .frame(width: dayWidth)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(WorkspaceDesignTokens.hairline(colorScheme).opacity(0.75))
                                .frame(width: 0.5)
                        }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var ganttTodayLine: some View {
        let today = calendar.startOfDay(for: Date())
        let dayOffset = calendar.dateComponents([.day], from: anchorDate, to: today).day ?? -999
        if dayOffset >= 0 && dayOffset < visibleDays.count {
            let xPos = CGFloat(dayOffset) * dayWidth + dayWidth * 0.5
            Rectangle()
                .fill(WorkspaceDesignTokens.overdueColor.opacity(0.78))
                .frame(width: 1.5)
                .frame(maxHeight: .infinity)
                .offset(x: xPos, y: 46)
                .allowsHitTesting(false)
        }
    }

    private var ganttBarsAndSwimlanesLayer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 46)

            ForEach(flatRows) { entry in
                switch entry {
                case .groupHeader:
                    HStack {
                        Spacer()
                    }
                    .frame(width: totalGridWidth, height: groupHeaderHeight)
                    .background(WorkspaceDesignTokens.columnBackground(colorScheme).opacity(0.65))
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(WorkspaceDesignTokens.hairline(colorScheme))
                            .frame(height: 0.5)
                    }

                case .itemRow(let item):
                    timelineItemLane(for: item)
                        .frame(width: totalGridWidth, height: rowHeight, alignment: .leading)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                                .frame(height: 0.5)
                        }
                }
            }
        }
    }

    private func timelineItemLane(for item: WorkspaceItem) -> some View {
        let resolvedSpan = effectiveSpan(for: item)
        let stageColorHex = liveDatabase.columns.first(where: { $0.id == item.columnId })?.colorHex ?? liveDatabase.colorHex
        let barColor = Color(wsHex: stageColorHex)

        return ZStack(alignment: .leading) {
            // Click-to-schedule tap slots when unscheduled
            if resolvedSpan == nil {
                HStack(spacing: 0) {
                    ForEach(Array(visibleDays.enumerated()), id: \.offset) { _, day in
                        Color.clear
                            .frame(width: dayWidth, height: rowHeight)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                let end = calendar.date(byAdding: .day, value: 2, to: day) ?? day
                                controller.updateTimelineSpan(
                                    database: liveDatabase,
                                    item: item,
                                    startDate: day,
                                    endDate: end
                                )
                            }
                    }
                }
            }

            if let span = resolvedSpan,
               let geom = barGeometry(for: span) {
                let isDraggingThis = (activeDrag?.itemId == item.id)

                ZStack(alignment: .trailing) {
                    HStack(spacing: 5) {
                        if item.priority != .none, let badge = item.priority.badgeSymbol {
                            Text(badge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        Text(item.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 12)
                    .frame(width: geom.width, height: compact ? 24 : 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        barColor.opacity(item.isCompleted ? 0.52 : 0.92),
                                        barColor.opacity(item.isCompleted ? 0.42 : 0.78)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .strokeBorder(
                                isDraggingThis ? Color.white : Color.white.opacity(0.22),
                                lineWidth: isDraggingThis ? 1.5 : 0.75
                            )
                    )
                    .shadow(color: Color.black.opacity(isDraggingThis ? 0.22 : 0.08), radius: isDraggingThis ? 5 : 2, y: 1)
                    .workspacePointingHand()
                    .gesture(
                        DragGesture(minimumDistance: 3)
                            .onChanged { value in
                                let baseSpan = (activeDrag?.itemId == item.id) ? (activeDrag?.originalSpan ?? span) : span
                                let deltaDays = Int((value.translation.width / dayWidth).rounded())
                                activeDrag = ActiveBarDrag(
                                    itemId: item.id,
                                    mode: .move,
                                    originalSpan: baseSpan,
                                    dayDelta: deltaDays
                                )
                            }
                            .onEnded { _ in
                                commitActiveDragIfNeeded(for: item)
                            }
                    )
                    .onTapGesture {
                        store.inspectedItem = item
                    }

                    // Right-edge duration resize handle
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(0.65))
                        .frame(width: 3.5, height: 14)
                        .padding(.trailing, 4)
                        .contentShape(Rectangle().inset(by: -6))
                        .workspacePointingHand()
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    let baseSpan = (activeDrag?.itemId == item.id) ? (activeDrag?.originalSpan ?? span) : span
                                    let deltaDays = Int((value.translation.width / dayWidth).rounded())
                                    activeDrag = ActiveBarDrag(
                                        itemId: item.id,
                                        mode: .resizeEnd,
                                        originalSpan: baseSpan,
                                        dayDelta: deltaDays
                                    )
                                }
                                .onEnded { _ in
                                    commitActiveDragIfNeeded(for: item)
                                }
                        )
                }
                .overlay(alignment: .topLeading) {
                    if isDraggingThis {
                        let durationDays = span.durationDays(calendar: calendar)
                        Text(L10n.t(
                            "\(shortMonthDay(span.startDate)) → \(shortMonthDay(span.endDate)) · \(durationDays)天",
                            "\(shortMonthDay(span.startDate)) → \(shortMonthDay(span.endDate)) · \(durationDays)d"
                        ))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(WorkspaceDesignTokens.cardBackground(colorScheme), in: Capsule())
                            .overlay(Capsule().strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
                            .offset(y: -24)
                            .fixedSize()
                    }
                }
                .offset(x: geom.x)
                .contextMenu {
                    Button(L10n.t("打开项目详情", "Open Item Details")) {
                        store.inspectedItem = item
                    }
                    Divider()
                    Button(L10n.t("后移 (+1 天)", "Shift Later (+1 Day)")) {
                        if let s = calendar.date(byAdding: .day, value: 1, to: span.startDate),
                           let e = calendar.date(byAdding: .day, value: 1, to: span.endDate) {
                            controller.updateTimelineSpan(database: liveDatabase, item: item, startDate: s, endDate: e)
                        }
                    }
                    Button(L10n.t("前移 (-1 天)", "Shift Earlier (-1 Day)")) {
                        if let s = calendar.date(byAdding: .day, value: -1, to: span.startDate),
                           let e = calendar.date(byAdding: .day, value: -1, to: span.endDate) {
                            controller.updateTimelineSpan(database: liveDatabase, item: item, startDate: s, endDate: e)
                        }
                    }
                    Button(L10n.t("延长周期 (+3 天)", "Extend Duration (+3 Days)")) {
                        if let e = calendar.date(byAdding: .day, value: 3, to: span.endDate) {
                            controller.updateTimelineSpan(database: liveDatabase, item: item, startDate: span.startDate, endDate: e)
                        }
                    }
                    Divider()
                    Menu(L10n.t("添加依赖至…", "Add Dependency To…")) {
                        ForEach(controller.queriedItems(for: liveDatabase).filter { $0.id != item.id }) { target in
                            Button(target.title) {
                                _ = controller.addDependency(
                                    databaseId: liveDatabase.id,
                                    fromItemId: item.id,
                                    toItemId: target.id
                                )
                            }
                        }
                    }
                    if config.dependencies.contains(where: { $0.fromItemId == item.id || $0.toItemId == item.id }) {
                        Button(L10n.t("清除此项的依赖关系", "Clear Dependencies on Item"), role: .destructive) {
                            controller.updateConfig(for: liveDatabase.id) { cfg in
                                cfg.dependencies.removeAll { $0.fromItemId == item.id || $0.toItemId == item.id }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Dependency Bezier Connector Layer

    private var dependencyOverlayLayer: some View {
        let edges = config.dependencies
        return Canvas { context, _ in
            guard !edges.isEmpty else { return }
            let coords = computeBarCoordinatesByItemId()
            for edge in edges {
                guard let src = coords[edge.fromItemId],
                      let dst = coords[edge.toItemId] else {
                    continue
                }
                let startPt = CGPoint(x: src.maxX, y: src.midY)
                let endPt = CGPoint(x: dst.minX, y: dst.midY)
                let ctrlOffset = max(18, abs(endPt.x - startPt.x) * 0.42)

                var path = Path()
                path.move(to: startPt)
                path.addCurve(
                    to: endPt,
                    control1: CGPoint(x: startPt.x + ctrlOffset, y: startPt.y),
                    control2: CGPoint(x: endPt.x - ctrlOffset, y: endPt.y)
                )
                context.stroke(
                    path,
                    with: .color(accentColor.opacity(0.65)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 2])
                )

                // Arrowhead at destination
                var arrow = Path()
                arrow.move(to: endPt)
                arrow.addLine(to: CGPoint(x: endPt.x - 5.5, y: endPt.y - 3.5))
                arrow.addLine(to: CGPoint(x: endPt.x - 5.5, y: endPt.y + 3.5))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(accentColor.opacity(0.85)))
            }
        }
        .allowsHitTesting(false)
    }

    private func computeBarCoordinatesByItemId() -> [UUID: CGRect] {
        var result: [UUID: CGRect] = [:]
        var yOffset: CGFloat = 46
        for entry in flatRows {
            switch entry {
            case .groupHeader:
                yOffset += groupHeaderHeight
            case .itemRow(let item):
                if let span = effectiveSpan(for: item),
                   let geom = barGeometry(for: span) {
                    let barH: CGFloat = compact ? 24 : 28
                    let rect = CGRect(
                        x: geom.x,
                        y: yOffset + (rowHeight - barH) * 0.5,
                        width: geom.width,
                        height: barH
                    )
                    result[item.id] = rect
                }
                yOffset += rowHeight
            }
        }
        return result
    }

    // MARK: - Footer Quick Composer

    private var timelineFooterComposer: some View {
        GeometryReader { viewport in
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(accentColor)
                TextField(L10n.t("新建时间轴项目…", "New timeline item…"), text: $newTimelineRowTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit { submitNewTimelineItem() }
                if viewport.size.width >= 620 {
                    Text(L10n.t("拖动以移动或调整周期 · 双击空白行即可排期", "Drag to move or resize · Double-click an empty lane to schedule"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 34)
        }
        .frame(height: 34)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                .frame(height: 0.5)
        }
    }

    private func submitNewTimelineItem() {
        let trimmed = newTimelineRowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let start = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 3, to: start) ?? start
        if let created = store.createItem(
            inDatabase: liveDatabase.id,
            title: trimmed,
            dueDate: end
        ) {
            controller.updateTimelineSpan(database: liveDatabase, item: created, startDate: start, endDate: end)
        }
        newTimelineRowTitle = ""
    }

    // MARK: - Geometry & Date Helpers

    private func effectiveSpan(for item: WorkspaceItem) -> TimelineScheduleSpan? {
        if let drag = activeDrag, drag.itemId == item.id {
            switch drag.mode {
            case .move:
                if let s = calendar.date(byAdding: .day, value: drag.dayDelta, to: drag.originalSpan.startDate),
                   let e = calendar.date(byAdding: .day, value: drag.dayDelta, to: drag.originalSpan.endDate) {
                    return TimelineScheduleSpan(startDate: s, endDate: e)
                }
            case .resizeEnd:
                let proposedEnd = calendar.date(byAdding: .day, value: drag.dayDelta, to: drag.originalSpan.endDate) ?? drag.originalSpan.endDate
                let clampedEnd = max(calendar.startOfDay(for: drag.originalSpan.startDate), calendar.startOfDay(for: proposedEnd))
                return TimelineScheduleSpan(startDate: drag.originalSpan.startDate, endDate: clampedEnd)
            }
        }
        return DatabaseV2QueryEngine.resolvedTimelineSpan(for: item, database: liveDatabase, config: config)
    }

    private func commitActiveDragIfNeeded(for item: WorkspaceItem) {
        guard let drag = activeDrag, drag.itemId == item.id else { return }
        defer { activeDrag = nil }
        guard drag.dayDelta != 0, let finalSpan = effectiveSpan(for: item) else { return }
        controller.updateTimelineSpan(
            database: liveDatabase,
            item: item,
            startDate: finalSpan.startDate,
            endDate: finalSpan.endDate
        )
    }

    private func barGeometry(for span: TimelineScheduleSpan) -> (x: CGFloat, width: CGFloat)? {
        let startOffset = calendar.dateComponents([.day], from: anchorDate, to: calendar.startOfDay(for: span.startDate)).day ?? 0
        let duration = span.durationDays(calendar: calendar)
        let rawLeft = CGFloat(startOffset) * dayWidth + 2
        let rawRight = CGFloat(startOffset + duration) * dayWidth - 2
        let clampedLeft = max(0, rawLeft)
        let clampedRight = min(totalGridWidth, rawRight)
        guard clampedRight > clampedLeft else { return nil }
        return (x: clampedLeft, width: max(18, clampedRight - clampedLeft))
    }

    private static let monthAbbrevFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "M月"
        return df
    }()

    private static let monthAbbrevFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateFormat = "MMM"
        return df
    }()

    private static let monthDayFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "M月d日"
        return df
    }()

    private static let monthDayFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateFormat = "MMM d"
        return df
    }()

    private static let weekdayInitialFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "EEEEE"
        return df
    }()

    private static let weekdayInitialFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateFormat = "EEEEE"
        return df
    }()

    private func shortMonthString(_ date: Date) -> String {
        (L10n.isEnglish ? Self.monthAbbrevFormatterEN : Self.monthAbbrevFormatterZH).string(from: date)
    }

    private func shortMonthDay(_ date: Date) -> String {
        (L10n.isEnglish ? Self.monthDayFormatterEN : Self.monthDayFormatterZH).string(from: date)
    }

    private func shortWeekdayInitial(_ date: Date) -> String {
        (L10n.isEnglish ? Self.weekdayInitialFormatterEN : Self.weekdayInitialFormatterZH).string(from: date)
    }
}
