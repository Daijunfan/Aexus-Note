import Foundation
import SwiftUI
import AexusCore

/// Apple Reminders-authentic Light Paper list view supporting both single-database lists
/// and cross-database Smart Lists (`Today`, `Scheduled`, `Flagged`, `All`, `Completed`),
/// as well as full Studio and compact inline Note block modes.
public struct RemindersListView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase?
    public let smartList: ReminderSmartList?
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var quickAddTitle: String = ""
    @State private var quickAddPriority: TaskPriority = .none
    @State private var quickAddFlagged: Bool = false
    @State private var quickAddDueToday: Bool = false
    @FocusState private var isQuickAddFocused: Bool

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase?,
        smartList: ReminderSmartList?,
        compact: Bool = false,
        accentColor: Color
    ) {
        self.store = store
        self.database = database
        self.smartList = smartList
        self.compact = compact
        self.accentColor = accentColor
    }

    private var liveDatabase: WorkspaceDatabase? {
        guard let database else { return nil }
        return store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var displayedItems: [WorkspaceItem] {
        if let smartList {
            return store.items(forSmartList: smartList)
        }
        if let liveDatabase {
            return store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
        }
        return []
    }

    private var effectiveTint: Color {
        if let smartList {
            return Color(wsHex: smartList.colorHex)
        }
        if let liveDatabase {
            return Color(wsHex: liveDatabase.colorHex)
        }
        return accentColor
    }

    public var body: some View {
        VStack(spacing: 0) {
            quickAddBar
                .padding(.horizontal, compact ? 10 : 18)
                .padding(.vertical, compact ? 8 : 12)

            Rectangle()
                .fill(WorkspaceSurfacePalette.hairline(colorScheme))
                .frame(height: 1)

            if displayedItems.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(displayedItems) { item in
                            let itemDb = liveDatabase ?? store.database(for: item)
                            let itemColumn = itemDb?.columns.first(where: { $0.id == item.columnId })
                            ReminderRowView(
                                item: item,
                                database: itemDb,
                                column: itemColumn,
                                showDatabaseBadge: smartList != nil,
                                compact: compact,
                                accentColor: effectiveTint,
                                onToggleComplete: {
                                    store.toggleItemCompleted(id: item.id)
                                },
                                onInspect: {
                                    store.openItemDetail(item)
                                },
                                onToggleFlag: {
                                    var updated = item
                                    updated.isFlagged.toggle()
                                    store.saveItem(updated)
                                },
                                onChangePriority: { newPriority in
                                    var updated = item
                                    updated.priority = newPriority
                                    store.saveItem(updated)
                                },
                                onSetDueDate: { newDate in
                                    var updated = item
                                    updated.dueDate = newDate
                                    updated.hasTime = false
                                    store.saveItem(updated)
                                },
                                onMoveToColumn: { columnId in
                                    store.moveItemToColumn(itemId: item.id, columnId: columnId)
                                },
                                onOpenLinkedNote: { noteId in
                                    store.onOpenLinkedNote?(noteId)
                                },
                                onDelete: {
                                    store.deleteItem(id: item.id)
                                }
                            )

                            Rectangle()
                                .fill(WorkspaceSurfacePalette.hairline(colorScheme))
                                .frame(height: 0.5)
                                .padding(.leading, compact ? 36 : 48)
                        }
                    }
                    .padding(.vertical, compact ? 2 : 6)
                }
                .frame(minHeight: compact ? min(CGFloat(displayedItems.count) * 48 + 12, 240) : 0)
            }
        }
        .background(WorkspaceSurfacePalette.canvas(colorScheme))
    }

    // MARK: - Inline Quick-Add Composer

    private var quickAddBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: compact ? 16 : 19))
                .foregroundStyle(effectiveTint)

            TextField("New Reminder...", text: $quickAddTitle)
                .textFieldStyle(.plain)
                .font(.system(size: compact ? 14 : 15.5))
                .focused($isQuickAddFocused)
                .onSubmit {
                    submitQuickAdd()
                }
                .onExitCommand {
                    quickAddTitle = ""
                    isQuickAddFocused = false
                }

            if !compact {
                HStack(spacing: 6) {
                    if smartList == nil || smartList == .all {
                        Button {
                            quickAddDueToday.toggle()
                        } label: {
                            Label("Today", systemImage: "calendar")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    quickAddDueToday
                                        ? effectiveTint.opacity(0.16)
                                        : WorkspaceSurfacePalette.chipFill(colorScheme),
                                    in: Capsule()
                                )
                                .foregroundStyle(quickAddDueToday ? effectiveTint : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Schedule due today")
                    }

                    if smartList != .flagged {
                        Button {
                            quickAddFlagged.toggle()
                        } label: {
                            Image(systemName: quickAddFlagged ? "flag.fill" : "flag")
                                .font(.system(size: 11.5))
                                .foregroundStyle(quickAddFlagged ? Color(wsHex: "#FF9500") : .secondary)
                                .frame(width: 24, height: 22)
                                .background(
                                    quickAddFlagged
                                        ? Color(wsHex: "#FF9500").opacity(0.14)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Flag new reminder")
                    }

                    Menu {
                        ForEach(TaskPriority.allCases, id: \.self) { level in
                            Button {
                                quickAddPriority = level
                            } label: {
                                if quickAddPriority == level {
                                    Label(level.displayName, systemImage: "checkmark")
                                } else {
                                    Text(level.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: quickAddPriority == .none ? "exclamationmark.circle" : quickAddPriority.symbolName)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(quickAddPriority == .none ? .secondary : quickAddPriority.swiftUIColor)
                        .frame(width: 24, height: 22)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Priority")
                }
            }

            if !quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Add") {
                    submitQuickAdd()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(effectiveTint, in: Capsule())
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .background(
            WorkspaceSurfacePalette.card(colorScheme),
            in: RoundedRectangle(cornerRadius: compact ? 8 : 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 8 : 10)
                .stroke(WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1)
        )
    }

    private func submitQuickAdd() {
        let trimmed = quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let targetDb = liveDatabase
                ?? store.systemRemindersDatabase
                ?? store.databases.first
                ?? store.ensureDefaultRemindersDatabase() else {
            return
        }

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)

        var dueDate: Date? = quickAddDueToday ? now : nil
        var isFlagged = quickAddFlagged
        var columnId: UUID? = nil

        if let smartList {
            switch smartList {
            case .today:
                dueDate = now
            case .scheduled:
                dueDate = calendar.date(byAdding: .day, value: 1, to: startOfToday)
                    ?? now.addingTimeInterval(86_400)
            case .flagged:
                isFlagged = true
            case .completed:
                columnId = targetDb.completedColumn?.id
            case .all:
                break
            }
        }

        store.createItem(
            inDatabase: targetDb.id,
            title: trimmed,
            columnId: columnId,
            dueDate: dueDate,
            hasTime: false,
            priority: quickAddPriority,
            isFlagged: isFlagged
        )

        quickAddTitle = ""
        quickAddPriority = .none
        quickAddFlagged = false
        quickAddDueToday = false
        DispatchQueue.main.async {
            isQuickAddFocused = true
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: smartList?.iconName ?? liveDatabase?.icon ?? "checklist")
                .font(.system(size: compact ? 22 : 30, weight: .light))
                .foregroundStyle(effectiveTint.opacity(0.65))

            Text(emptyTitle)
                .font(.system(size: compact ? 13 : 14, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.82))

            Text(emptySubtitle)
                .font(.system(size: compact ? 11.5 : 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, compact ? 22 : 48)
    }

    private var emptyTitle: String {
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return "No matching reminders"
        }
        if let smartList {
            switch smartList {
            case .today: return "All clear for today"
            case .scheduled: return "No scheduled reminders"
            case .flagged: return "No flagged reminders"
            case .all: return "No active reminders"
            case .completed: return "No completed reminders yet"
            }
        }
        return "No reminders in \(liveDatabase?.title ?? "this list")"
    }

    private var emptySubtitle: String {
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return "Try clearing the search query or filters to see all items."
        }
        return "Type in the bar above and press Return to add one."
    }
}

// MARK: - Reminder Row View

private struct ReminderRowView: View {
    let item: WorkspaceItem
    let database: WorkspaceDatabase?
    let column: KanbanColumn?
    let showDatabaseBadge: Bool
    let compact: Bool
    let accentColor: Color

    let onToggleComplete: () -> Void
    let onInspect: () -> Void
    let onToggleFlag: () -> Void
    let onChangePriority: (TaskPriority) -> Void
    let onSetDueDate: (Date?) -> Void
    let onMoveToColumn: (UUID) -> Void
    let onOpenLinkedNote: (UUID) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false

    private var isOverdue: Bool {
        item.isOverdue()
    }

    private var checkboxStrokeColor: Color {
        if item.isCompleted {
            return accentColor
        }
        if item.priority == .high {
            return item.priority.swiftUIColor
        }
        return Color.secondary.opacity(0.45)
    }

    private var hasMetadataRow: Bool {
        item.dueDate != nil
            || !item.subtasks.isEmpty
            || column != nil
            || (showDatabaseBadge && database != nil)
            || item.linkedNoteId != nil
            || !item.tags.isEmpty
    }

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 9 : 12) {
            // Crisp Apple Reminders circular checkbox
            Button(action: onToggleComplete) {
                ZStack {
                    Circle()
                        .strokeBorder(checkboxStrokeColor, lineWidth: 1.6)
                        .frame(width: compact ? 16 : 18, height: compact ? 16 : 18)

                    if item.isCompleted {
                        Circle()
                            .fill(accentColor)
                            .frame(width: compact ? 16 : 18, height: compact ? 16 : 18)
                        Image(systemName: "checkmark")
                            .font(.system(size: compact ? 9 : 10, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .contentShape(Circle().inset(by: -5))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .help(item.isCompleted ? "Mark as incomplete" : "Mark as completed")

            // Main content (clickable to open inspector)
            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if item.priority != .none {
                        Text(item.priority.badgeText)
                            .font(.system(size: compact ? 12 : 13, weight: .bold))
                            .foregroundStyle(item.priority.swiftUIColor)
                    }

                    Text(item.title)
                        .font(.system(size: compact ? 14 : 15.5, weight: .medium))
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted, color: .secondary)
                        .lineLimit(compact ? 1 : 2)
                }

                if !compact {
                    let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedNotes.isEmpty {
                        Text(trimmedNotes)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if hasMetadataRow {
                    metadataStrip
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                onInspect()
            }

            // Right-side hover & flag controls
            HStack(spacing: 4) {
                if item.isFlagged || isHovering {
                    Button(action: onToggleFlag) {
                        Image(systemName: item.isFlagged ? "flag.fill" : "flag")
                            .font(.system(size: compact ? 11.5 : 12.5))
                            .foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.isFlagged ? "Remove flag" : "Flag reminder")
                }

                if isHovering {
                    Button(action: onInspect) {
                        Image(systemName: "info.circle")
                            .font(.system(size: compact ? 11.5 : 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Inspect details")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: compact ? 11 : 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Delete reminder")
                }
            }
            .padding(.top, 1)
        }
        .padding(.horizontal, compact ? 10 : 18)
        .padding(.vertical, compact ? 7 : 10)
        .background(isHovering ? WorkspaceSurfacePalette.hover(colorScheme) : Color.clear)
        .onHover { hovering in
            isHovering = hovering
        }
        .contextMenu {
            rowContextMenu
        }
    }

    // MARK: - Metadata Strip

    private var metadataStrip: some View {
        HStack(spacing: 6) {
            if let dueDate = item.dueDate {
                let dueLabel = WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)
                HStack(spacing: 3) {
                    Image(systemName: item.hasTime ? "clock" : "calendar")
                        .font(.system(size: 9.5, weight: .medium))
                    Text(dueLabel)
                        .font(.system(size: 11, weight: isOverdue ? .semibold : .medium))
                }
                .foregroundStyle(isOverdue ? Color(wsHex: "#FF3B30") : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    isOverdue
                        ? Color(wsHex: "#FF3B30").opacity(0.11)
                        : WorkspaceSurfacePalette.chipFill(colorScheme),
                    in: Capsule()
                )
            }

            if !item.subtasks.isEmpty {
                let allDone = item.completedSubtaskCount == item.subtasks.count
                HStack(spacing: 3) {
                    Image(systemName: "checklist")
                        .font(.system(size: 9.5))
                    Text("\(item.completedSubtaskCount)/\(item.subtasks.count)")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(allDone ? Color(wsHex: "#34C759") : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    allDone
                        ? Color(wsHex: "#34C759").opacity(0.12)
                        : WorkspaceSurfacePalette.chipFill(colorScheme),
                    in: Capsule()
                )
            }

            if let column {
                let colColor = Color(wsHex: column.colorHex)
                HStack(spacing: 4) {
                    Circle()
                        .fill(colColor)
                        .frame(width: 6, height: 6)
                    Text(column.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(colColor.opacity(0.10), in: Capsule())
            }

            if showDatabaseBadge, let database {
                let dbColor = Color(wsHex: database.colorHex)
                HStack(spacing: 3) {
                    Image(systemName: database.icon)
                        .font(.system(size: 9.5))
                    Text(database.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(dbColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(dbColor.opacity(0.10), in: Capsule())
            }

            if let noteId = item.linkedNoteId {
                Button {
                    onOpenLinkedNote(noteId)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 9.5))
                        Text("Note")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Open linked note")
            }

            if !compact {
                ForEach(Array(item.tags.prefix(3)), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
                }
            }
        }
        .padding(.top, 1)
    }

    // MARK: - Context Menu

    @ViewBuilder
    private var rowContextMenu: some View {
        Button {
            onInspect()
        } label: {
            Label("Open Details", systemImage: "info.circle")
        }

        Button {
            onToggleComplete()
        } label: {
            Label(
                item.isCompleted ? "Mark as Incomplete" : "Mark as Completed",
                systemImage: item.isCompleted ? "circle" : "checkmark.circle"
            )
        }

        Button {
            onToggleFlag()
        } label: {
            Label(item.isFlagged ? "Unflag" : "Flag", systemImage: item.isFlagged ? "flag.slash" : "flag")
        }

        Menu("Priority") {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button {
                    onChangePriority(level)
                } label: {
                    if item.priority == level {
                        Label(level.displayName, systemImage: "checkmark")
                    } else {
                        Text(level.displayName)
                    }
                }
            }
        }

        Menu("Due Date") {
            Button("Today") {
                onSetDueDate(Calendar.current.startOfDay(for: Date()))
            }
            Button("Tomorrow") {
                let tomorrow = Calendar.current.date(
                    byAdding: .day,
                    value: 1,
                    to: Calendar.current.startOfDay(for: Date())
                )
                onSetDueDate(tomorrow)
            }
            Button("Next Week") {
                let nextWeek = Calendar.current.date(
                    byAdding: .day,
                    value: 7,
                    to: Calendar.current.startOfDay(for: Date())
                )
                onSetDueDate(nextWeek)
            }
            if item.dueDate != nil {
                Divider()
                Button("Clear Due Date") {
                    onSetDueDate(nil)
                }
            }
        }

        if let db = database, !db.sortedColumns.isEmpty {
            Menu("Move to Stage") {
                ForEach(db.sortedColumns) { targetColumn in
                    Button {
                        onMoveToColumn(targetColumn.id)
                    } label: {
                        if targetColumn.id == item.columnId {
                            Label(targetColumn.name, systemImage: "checkmark")
                        } else {
                            Text(targetColumn.name)
                        }
                    }
                }
            }
        }

        if let noteId = item.linkedNoteId {
            Divider()
            Button {
                onOpenLinkedNote(noteId)
            } label: {
                Label("Open Linked Note", systemImage: "doc.text")
            }
        }

        Divider()

        Button(role: .destructive, action: onDelete) {
            Label("Delete", systemImage: "trash")
        }
    }
}
