import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Monthly calendar grid + collapsible Unscheduled drawer for a `WorkspaceDatabase`.
public struct DatabaseCalendarView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color
    private let queriedItems: [WorkspaceItem]?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var displayedMonth: Date
    @State private var isUnscheduledExpanded: Bool
    @State private var quickAddTargetDay: Date?
    @State private var quickAddTitle: String = ""
    @State private var overflowDay: Date?

    private let calendar = Calendar.current

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color,
        queriedItems: [WorkspaceItem]? = nil
    ) {
        self.store = store
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
        self.queriedItems = queriedItems

        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: Date())
        _displayedMonth = State(initialValue: cal.date(from: comps) ?? Date())
        _isUnscheduledExpanded = State(initialValue: !compact)
    }

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var databaseItems: [WorkspaceItem] {
        queriedItems ?? store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
    }

    private var unscheduledItems: [WorkspaceItem] {
        databaseItems.filter { $0.dueDate == nil }
    }

    private var scheduledItemsByDay: [Date: [WorkspaceItem]] {
        var map: [Date: [WorkspaceItem]] = [:]
        for item in databaseItems {
            guard let dueDate = item.dueDate else { continue }
            let dayStart = calendar.startOfDay(for: dueDate)
            map[dayStart, default: []].append(item)
        }
        return map
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            calendarTopBar
            Divider()
            weekdayHeaderRow
            Divider()

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    monthGrid
                    Divider()
                    unscheduledSection
                }
            }
        }
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    // MARK: - Top Navigation Bar

    private var calendarTopBar: some View {
        HStack(spacing: 10) {
            Text(monthTitle(for: displayedMonth))
                .font(.system(size: compact ? 14 : 16, weight: .bold))
                .foregroundStyle(.primary)

            let scheduledCount = databaseItems.count - unscheduledItems.count
            Text(L10n.t("已排期 \(scheduledCount) 项", "\(scheduledCount) scheduled"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())

            Spacer()

            HStack(spacing: 4) {
                Button {
                    shiftMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 24)
                        .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("上个月", "Previous Month"))

                Button(L10n.t("今天", "Today")) {
                    let comps = calendar.dateComponents([.year, .month], from: Date())
                    displayedMonth = calendar.date(from: comps) ?? Date()
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
                .workspacePointingHand()

                Button {
                    shiftMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 24)
                        .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("下个月", "Next Month"))
            }
        }
        .padding(.horizontal, compact ? 12 : 18)
        .padding(.vertical, compact ? 8 : 10)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    // MARK: - Weekday Header

    private var weekdayHeaderRow: some View {
        let symbols = orderedWeekdaySymbols()
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                Text(L10n.isEnglish ? symbol.uppercased() : symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
        }
        .background(NotionSurfaceStyle.panelBackground(colorScheme).opacity(0.65))
    }

    // MARK: - Monthly Grid

    private var monthGrid: some View {
        let days = calendarGridDays(for: displayedMonth)
        let itemsMap = scheduledItemsByDay
        let cellMinHeight: CGFloat = compact ? 74 : 112
        let maxVisibleChips = compact ? 2 : 4

        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7),
            spacing: 1
        ) {
            ForEach(days, id: \.self) { day in
                let dayStart = calendar.startOfDay(for: day)
                let dayItems = itemsMap[dayStart] ?? []
                let inCurrentMonth = calendar.isDate(day, equalTo: displayedMonth, toGranularity: .month)
                let isToday = calendar.isDateInToday(day)

                CalendarDayCell(
                    store: store,
                    database: liveDatabase,
                    day: day,
                    items: dayItems,
                    inCurrentMonth: inCurrentMonth,
                    isToday: isToday,
                    compact: compact,
                    maxVisibleChips: maxVisibleChips,
                    minHeight: cellMinHeight,
                    accentColor: accentColor,
                    isAddingHere: quickAddTargetDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false,
                    quickAddTitle: $quickAddTitle,
                    isShowingOverflow: overflowDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false,
                    onRequestAdd: {
                        quickAddTitle = ""
                        quickAddTargetDay = day
                    },
                    onCommitAdd: {
                        let trimmed = quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            _ = store.createItem(
                                inDatabase: liveDatabase.id,
                                title: trimmed,
                                dueDate: dayStart,
                                hasTime: false
                            )
                        }
                        quickAddTitle = ""
                        quickAddTargetDay = nil
                    },
                    onCancelAdd: {
                        quickAddTitle = ""
                        quickAddTargetDay = nil
                    },
                    onToggleOverflow: {
                        if let current = overflowDay, calendar.isDate(current, inSameDayAs: day) {
                            overflowDay = nil
                        } else {
                            overflowDay = day
                        }
                    }
                )
            }
        }
        .background(NotionSurfaceStyle.border(colorScheme))
    }

    // MARK: - Unscheduled Drawer

    private var unscheduledSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isUnscheduledExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isUnscheduledExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("未排期", "Unscheduled"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(unscheduledItems.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
                    Spacer()
                    if !unscheduledItems.isEmpty && !isUnscheduledExpanded {
                        Text(L10n.t("点击安排日期", "Click to schedule"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, compact ? 12 : 18)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .background(NotionSurfaceStyle.panelBackground(colorScheme))

            if isUnscheduledExpanded {
                if unscheduledItems.isEmpty {
                    Text(L10n.t("「\(liveDatabase.title)」中的所有项目均已设置截止日期。", "All items in \(liveDatabase.title) have due dates."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, compact ? 12 : 18)
                        .padding(.vertical, 12)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(unscheduledItems) { item in
                            unscheduledRow(item)
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func unscheduledRow(_ item: WorkspaceItem) -> some View {
        let column = liveDatabase.columns.first(where: { $0.id == item.columnId })
        let stageColor = Color(wsHex: column?.colorHex ?? "#8E8E93")

        HStack(spacing: 10) {
            Button {
                store.toggleItemCompleted(id: item.id)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : .secondary)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            Button {
                store.openItemDetail(item)
            } label: {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted)
                        .lineLimit(1)
                    if let column {
                        Text(column.localizedDisplayName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(stageColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(stageColor.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            Button {
                var updated = item
                updated.dueDate = calendar.startOfDay(for: Date())
                updated.hasTime = false
                store.saveItem(updated)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 10))
                    Text(L10n.t("排到今天", "Schedule Today"))
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(accentColor)
                .background(accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
        .padding(.horizontal, compact ? 12 : 18)
        .padding(.vertical, 8)
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    // MARK: - Date Math Helpers

    private func shiftMonth(by delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
        }
    }

    private func monthTitle(for date: Date) -> String {
        NotionSurfaceStyle.monthYearText(date)
    }

    private func orderedWeekdaySymbols() -> [String] {
        var localizedCalendar = calendar
        localizedCalendar.locale = Locale(identifier: L10n.isEnglish ? "en_US" : "zh_Hans")
        let symbols = localizedCalendar.shortWeekdaySymbols
        let firstIdx = max(0, min(symbols.count - 1, calendar.firstWeekday - 1))
        return Array(symbols[firstIdx...]) + Array(symbols[..<firstIdx])
    }

    private func calendarGridDays(for monthDate: Date) -> [Date] {
        let comps = calendar.dateComponents([.year, .month], from: monthDate)
        guard let firstOfMonth = calendar.date(from: comps),
              let monthRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }

        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingEmpty = (firstWeekday - calendar.firstWeekday + 7) % 7
        let totalMonthDays = monthRange.count
        let rawCount = leadingEmpty + totalMonthDays
        let totalCells = rawCount % 7 == 0 ? rawCount : rawCount + (7 - rawCount % 7)

        return (0..<totalCells).compactMap { offset in
            calendar.date(byAdding: .day, value: offset - leadingEmpty, to: firstOfMonth)
        }
    }
}

// MARK: - Individual Calendar Day Cell

private struct CalendarDayCell: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let day: Date
    let items: [WorkspaceItem]
    let inCurrentMonth: Bool
    let isToday: Bool
    let compact: Bool
    let maxVisibleChips: Int
    let minHeight: CGFloat
    let accentColor: Color
    let isAddingHere: Bool
    @Binding var quickAddTitle: String
    let isShowingOverflow: Bool
    let onRequestAdd: () -> Void
    let onCommitAdd: () -> Void
    let onCancelAdd: () -> Void
    let onToggleOverflow: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering = false
    @State private var quickAddFocusToken: Int = 1

    private var dayNumber: Int {
        Calendar.current.component(.day, from: day)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 4) {
            // Day Header
            HStack(spacing: 4) {
                Text("\(dayNumber)")
                    .font(.system(size: 11.5, weight: isToday ? .bold : .medium, design: .rounded))
                    .foregroundStyle(isToday ? .white : (inCurrentMonth ? .primary : .secondary.opacity(0.5)))
                    .frame(minWidth: 22, minHeight: 20)
                    .padding(.horizontal, isToday ? 4 : 0)
                    .background(
                        Capsule()
                            .fill(isToday ? accentColor : Color.clear)
                    )

                Spacer()

                if isHovering || isAddingHere {
                    Button {
                        quickAddFocusToken &+= 1
                        onRequestAdd()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accentColor)
                            .frame(width: 18, height: 18)
                            .background(accentColor.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .help(L10n.t("添加此日到期的任务", "Add task due on this day"))
                }
            }
            .popover(isPresented: Binding(
                get: { isAddingHere },
                set: { if !$0 { onCancelAdd() } }
            ), arrowEdge: .bottom) {
                let canAdd = !quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("为 \(NotionSurfaceStyle.shortDateText(day)) 添加任务", "Add Task for \(NotionSurfaceStyle.shortDateText(day))"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 0) {
                        #if canImport(AppKit)
                        WorkspaceCommitTextField(
                            text: $quickAddTitle,
                            placeholder: L10n.t("任务标题…", "Task title…"),
                            font: .systemFont(ofSize: 12.5, weight: .regular),
                            focusToken: quickAddFocusToken,
                            onCancel: { onCancelAdd() },
                            onSubmit: { onCommitAdd() }
                        )
                        .frame(height: 19)
                        #else
                        TextField(L10n.t("任务标题…", "Task title…"), text: $quickAddTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .onSubmit { onCommitAdd() }
                        #endif
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.6), lineWidth: 0.8)
                    )

                    HStack {
                        Button(L10n.t("取消", "Cancel")) { onCancelAdd() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .workspacePointingHand()
                        Spacer()
                        Button {
                            onCommitAdd()
                        } label: {
                            Text(L10n.t("添加", "Add"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(canAdd ? Color.white : .secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background(
                                    canAdd ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAdd)
                        .workspacePointingHand(canAdd)
                    }
                }
                .padding(10)
                .frame(width: 236)
            }

            // Task Chips
            ForEach(items.prefix(maxVisibleChips)) { item in
                CalendarTaskChip(store: store, database: database, item: item, accentColor: accentColor)
            }

            if items.count > maxVisibleChips {
                Button {
                    onToggleOverflow()
                } label: {
                    Text(L10n.t("另有 \(items.count - maxVisibleChips) 项", "+\(items.count - maxVisibleChips) more"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .popover(isPresented: Binding(
                    get: { isShowingOverflow },
                    set: { if !$0 { onToggleOverflow() } }
                ), arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(NotionSurfaceStyle.shortDateText(day))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(items) { item in
                            CalendarTaskChip(store: store, database: database, item: item, accentColor: accentColor)
                        }
                    }
                    .padding(10)
                    .frame(width: 230)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(cellBackground)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }

    private var cellBackground: Color {
        if isToday {
            return accentColor.opacity(colorScheme == .dark ? 0.08 : 0.04)
        }
        return inCurrentMonth
            ? NotionSurfaceStyle.canvasBackground(colorScheme)
            : NotionSurfaceStyle.panelBackground(colorScheme).opacity(0.65)
    }
}

private struct CalendarTaskChip: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let item: WorkspaceItem
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering = false

    private var barColor: Color {
        if item.isOverdue() {
            return NotionSurfaceStyle.overdueColor
        }
        if let col = database.columns.first(where: { $0.id == item.columnId }) {
            return Color(wsHex: col.colorHex)
        }
        return accentColor
    }

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(barColor)
                .frame(width: 3)

            Button {
                store.toggleItemCompleted(id: item.id)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10))
                    .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : barColor)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            Button {
                store.openItemDetail(item)
            } label: {
                HStack(spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if item.priority != .none {
                        Text(item.priority.badgeText)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(item.priority.swiftUIColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(barColor.opacity(colorScheme == .dark ? (isHovering ? 0.24 : 0.16) : (isHovering ? 0.15 : 0.09)))
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button(L10n.t("打开详情", "Open Details")) { store.openItemDetail(item) }
            Button(item.isCompleted ? L10n.t("标记为未完成", "Mark Incomplete") : L10n.t("标记为已完成", "Mark Completed")) {
                store.toggleItemCompleted(id: item.id)
            }
            Button(L10n.t("移至次日", "Move to Tomorrow")) {
                var updated = item
                let base = item.dueDate ?? Date()
                updated.dueDate = Calendar.current.date(byAdding: .day, value: 1, to: base)
                store.saveItem(updated)
            }
            Button(L10n.t("移除截止日期", "Remove Due Date")) {
                var updated = item
                updated.dueDate = nil
                updated.hasTime = false
                store.saveItem(updated)
            }
            Divider()
            Button(L10n.t("删除", "Delete"), role: .destructive) {
                store.deleteItem(id: item.id)
            }
        }
    }
}
