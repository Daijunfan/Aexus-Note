import Foundation
import SwiftUI
import AexusCore

// MARK: - Internal Light Paper / Dark Mode Surface Helpers

@MainActor
internal enum NotionSurfaceStyle {
    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#1E1E1E") : Color(wsHex: "#FFFFFF")
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#262626") : Color(wsHex: "#FDFDFB")
    }

    static func panelBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#232323") : Color(wsHex: "#F9F8F5")
    }

    static func subtleFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static func strongBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14)
    }

    static let overdueColor: Color = Color(wsHex: "#D93025")

    static let swatchHexes: [String] = [
        "#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#FF3B30",
        "#FF9500", "#E5A900", "#34C759", "#00C7BE", "#8E8E93"
    ]

    static let databaseIcons: [String] = [
        "checklist", "rectangle.split.3x1", "tablecells", "calendar",
        "square.grid.2x2", "tray.full", "folder.fill", "star.fill",
        "bolt.fill", "hammer.fill", "book.fill", "flag.fill"
    ]

    static func shortDateText(_ date: Date, includeTime: Bool = false) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return includeTime ? "Today, \(timeFormatter.string(from: date))" : "Today"
        }
        if calendar.isDateInTomorrow(date) {
            return includeTime ? "Tomorrow, \(timeFormatter.string(from: date))" : "Tomorrow"
        }
        if calendar.isDateInYesterday(date) {
            return includeTime ? "Yesterday, \(timeFormatter.string(from: date))" : "Yesterday"
        }
        return includeTime ? dateTimeFormatter.string(from: date) : dateFormatter.string(from: date)
    }

    static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < Double(Int.max) {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
    }

    static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }

    static func monthYearText(_ date: Date) -> String {
        monthYearFormatter.string(from: date)
    }

    private static let monthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMMM yyyy"
        return df
    }()

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()
}

// MARK: - Sheet Ownership Coordinator (Prevents Duplicate Inline Sheets)

@MainActor
internal final class WorkspaceInlineSheetCoordinator {
    static let shared = WorkspaceInlineSheetCoordinator()

    var studioMountCount: Int = 0
    private var claimedOwnerId: UUID?
    private var claimedItemId: UUID?

    private init() {}

    func claimIfAvailable(ownerId: UUID, itemId: UUID) -> Bool {
        guard studioMountCount == 0 else { return false }
        if claimedOwnerId == nil || claimedOwnerId == ownerId || claimedItemId != itemId {
            claimedOwnerId = ownerId
            claimedItemId = itemId
            return true
        }
        return false
    }

    func release(ownerId: UUID) {
        if claimedOwnerId == ownerId {
            claimedOwnerId = nil
            claimedItemId = nil
        }
    }
}

// MARK: - DatabaseStudioView

/// Full multi-view Workspace Database Studio hosting Apple Reminders Smart Lists
/// and Notion-style Databases across Reminders, Board, Table, Calendar, and Gallery views.
public struct DatabaseStudioView: View {
    @ObservedObject public var store: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String

    @Environment(\.colorScheme) private var colorScheme

    @State private var showRenamePopover = false
    @State private var showSchemaPopover = false
    @State private var showNewItemPopover = false

    public init(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch store.selectionMode {
            case .smartList(let list):
                smartListContent(list)
            case .database(let dbId):
                databaseContent(databaseId: dbId)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
        .onAppear {
            WorkspaceInlineSheetCoordinator.shared.studioMountCount += 1
        }
        .onDisappear {
            WorkspaceInlineSheetCoordinator.shared.studioMountCount = max(
                0,
                WorkspaceInlineSheetCoordinator.shared.studioMountCount - 1
            )
        }
        .sheet(item: $store.inspectedItem) { item in
            ItemDetailSheet(
                store: store,
                itemId: item.id,
                availableNotes: availableNotes,
                accentColor: accentColor
            )
        }
    }

    // MARK: - Smart List Mode

    @ViewBuilder
    private func smartListContent(_ list: ReminderSmartList) -> some View {
        let listColor = Color(wsHex: list.colorHex)
        let count = store.smartListCounts[list] ?? store.items(forSmartList: list).count

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(listColor.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: list.iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(listColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(list.displayName)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.primary)
                        Text("\(count)")
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(listColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 2.5)
                            .background(listColor.opacity(0.12), in: Capsule())
                    }
                    Text("Smart List across all workspace databases")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                studioSearchField(placeholder: "Filter \(list.displayName.lowercased())…")
                    .frame(width: 220)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(NotionSurfaceStyle.panelBackground(colorScheme))

            Divider()

            RemindersListView(
                store: store,
                database: nil,
                smartList: list,
                compact: false,
                accentColor: accentColor
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Database Mode

    @ViewBuilder
    private func databaseContent(databaseId: UUID) -> some View {
        if let database = store.databases.first(where: { $0.id == databaseId }) ?? store.selectedDatabase {
            let visibleCount = store.items(forDatabase: database.id, applyCurrentFilters: true).count
            let totalCount = store.items(forDatabase: database.id, applyCurrentFilters: false).count

            VStack(spacing: 0) {
                databaseHeader(database: database, visibleCount: visibleCount, totalCount: totalCount)
                Divider()
                databaseControlsBar(database: database)
                Divider()
                activeDatabaseCanvas(database: database)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            missingDatabaseView
        }
    }

    @ViewBuilder
    private func databaseHeader(database: WorkspaceDatabase, visibleCount: Int, totalCount: Int) -> some View {
        let dbColor = Color(wsHex: database.colorHex)

        HStack(spacing: 12) {
            Button {
                showRenamePopover = true
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(dbColor.opacity(0.15))
                            .frame(width: 32, height: 32)
                        Image(systemName: database.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(dbColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(database.title)
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(visibleCount == totalCount ? "\(totalCount) items" : "\(visibleCount) of \(totalCount) items")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showRenamePopover, arrowEdge: .bottom) {
                DatabaseIdentityPopover(store: store, database: database)
            }

            Spacer(minLength: 12)

            // 5-View Switcher Bar (Elevated Light Paper Segmented Control)
            HStack(spacing: 3) {
                ForEach(DatabaseViewType.allCases) { viewType in
                    let isSelected = store.activeViewType == viewType
                    Button {
                        store.activeViewType = viewType
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: viewType.iconName)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            Text(viewType.displayName)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? NotionSurfaceStyle.canvasBackground(colorScheme) : Color.clear)
                                .shadow(
                                    color: isSelected ? Color.black.opacity(colorScheme == .dark ? 0.25 : 0.07) : .clear,
                                    radius: 2.5,
                                    x: 0,
                                    y: 1
                                )
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(NotionSurfaceStyle.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1)
            )

            // Primary + New Item Button
            Button {
                showNewItemPopover = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("New")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .foregroundStyle(.white)
                .background(accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Create a new task or database entry")
            .popover(isPresented: $showNewItemPopover, arrowEdge: .bottom) {
                QuickNewItemPopover(store: store, database: database, accentColor: accentColor) {
                    showNewItemPopover = false
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    @ViewBuilder
    private func databaseControlsBar(database: WorkspaceDatabase) -> some View {
        HStack(spacing: 10) {
            studioSearchField(placeholder: "Filter items…")
                .frame(minWidth: 170, maxWidth: 240)

            // Unified Filter & Visibility Menu
            propertyFilterMenu(database: database)

            if store.selectedFilterPropertyId != nil {
                Button {
                    store.selectedFilterPropertyId = nil
                    store.selectedFilterValue = nil
                } label: {
                    HStack(spacing: 4) {
                        Text(activePropertyFilterLabel(database: database))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(accentColor)
                    .background(accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !store.showCompletedItems {
                Button {
                    store.showCompletedItems = true
                } label: {
                    HStack(spacing: 4) {
                        Text("Hiding Completed")
                            .font(.caption.weight(.medium))
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(.secondary)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Click to show completed items")
            }

            Spacer(minLength: 8)

            // Sort Menu
            Menu {
                ForEach(WorkspaceSortKey.allCases) { key in
                    Button {
                        if store.sortKey == key {
                            store.sortAscending.toggle()
                        } else {
                            store.sortKey = key
                            store.sortAscending = true
                        }
                    } label: {
                        HStack {
                            Text(key.displayName)
                            if store.sortKey == key {
                                Image(systemName: store.sortAscending ? "arrow.up" : "arrow.down")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    store.sortAscending.toggle()
                } label: {
                    Label(
                        store.sortAscending ? "Sort Descending" : "Sort Ascending",
                        systemImage: store.sortAscending ? "arrow.down" : "arrow.up"
                    )
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11.5))
                    Text(store.sortKey == .manual ? "Sort" : "Sort: \(store.sortKey.displayName)")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .foregroundStyle(.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(NotionSurfaceStyle.subtleFill(colorScheme))
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Schema & Columns Manager
            Button {
                showSchemaPopover = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5))
                    Text("Schema")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .foregroundStyle(.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(NotionSurfaceStyle.subtleFill(colorScheme))
                )
            }
            .buttonStyle(.plain)
            .help("Manage Custom Properties & Kanban Columns")
            .popover(isPresented: $showSchemaPopover, arrowEdge: .bottom) {
                DatabaseSchemaManagerPopover(store: store, database: database, accentColor: accentColor)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    @ViewBuilder
    private func propertyFilterMenu(database: WorkspaceDatabase) -> some View {
        Menu {
            Button {
                store.showCompletedItems.toggle()
            } label: {
                Label(
                    "Show Completed Items",
                    systemImage: store.showCompletedItems ? "checkmark.circle.fill" : "circle"
                )
            }

            if !database.properties.isEmpty {
                Divider()
                Button("All Items (Clear Property Filter)") {
                    store.selectedFilterPropertyId = nil
                    store.selectedFilterValue = nil
                }
                ForEach(database.properties) { prop in
                    switch prop.type {
                    case .select, .multiSelect:
                        if !prop.options.isEmpty {
                            Menu(prop.name) {
                                ForEach(prop.options) { opt in
                                    Button(opt.label) {
                                        store.selectedFilterPropertyId = prop.id
                                        store.selectedFilterValue = opt.id.uuidString
                                    }
                                }
                            }
                        }
                    case .checkbox:
                        Menu(prop.name) {
                            Button("Checked (Yes)") {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "Yes"
                            }
                            Button("Unchecked (No)") {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "No"
                            }
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 11.5))
                Text("Filter")
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .foregroundStyle(store.selectedFilterPropertyId != nil || !store.showCompletedItems ? accentColor : .primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(store.selectedFilterPropertyId != nil || !store.showCompletedItems ? accentColor.opacity(0.11) : NotionSurfaceStyle.subtleFill(colorScheme))
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func activePropertyFilterLabel(database: WorkspaceDatabase) -> String {
        guard let propId = store.selectedFilterPropertyId,
              let prop = database.properties.first(where: { $0.id == propId }) else {
            return store.selectedFilterValue ?? "Filtered"
        }
        guard let val = store.selectedFilterValue, !val.isEmpty else {
            return prop.name
        }
        switch prop.type {
        case .select, .multiSelect:
            if let optionUUID = UUID(uuidString: val),
               let opt = prop.options.first(where: { $0.id == optionUUID }) {
                return "\(prop.name): \(opt.label)"
            }
            return "\(prop.name): \(val)"
        case .checkbox:
            let lower = val.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return "\(prop.name): Checked"
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return "\(prop.name): Unchecked"
            }
            return "\(prop.name): \(val)"
        default:
            return "\(prop.name): \(val)"
        }
    }

    @ViewBuilder
    private func studioSearchField(placeholder: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $store.filterQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !store.filterQuery.isEmpty {
                Button {
                    store.filterQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NotionSurfaceStyle.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func activeDatabaseCanvas(database: WorkspaceDatabase) -> some View {
        switch store.activeViewType {
        case .reminders:
            RemindersListView(
                store: store,
                database: database,
                smartList: nil,
                compact: false,
                accentColor: accentColor
            )
        case .board:
            KanbanBoardView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .table:
            DatabaseTableView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .calendar:
            DatabaseCalendarView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .gallery:
            DatabaseGalleryView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        }
    }

    private var missingDatabaseView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("No Database Selected")
                .font(.headline)
            Text("Create a new multi-view database or pick one from the Tasks & Databases sidebar.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Create New Database") {
                if let created = store.createDatabase(title: "New Project Database", icon: "tablecells", colorHex: accentHex, defaultView: .table) {
                    store.selectDatabase(created.id, viewType: created.defaultViewType)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(accentColor)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - Database Identity & Rename Popover

private struct DatabaseIdentityPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase

    @State private var titleDraft: String
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var selectedDefaultView: DatabaseViewType

    init(store: WorkspaceStore, database: WorkspaceDatabase) {
        self.store = store
        self.database = database
        _titleDraft = State(initialValue: database.title)
        _selectedIcon = State(initialValue: database.icon)
        _selectedColorHex = State(initialValue: database.colorHex)
        _selectedDefaultView = State(initialValue: database.defaultViewType)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Database Settings")
                .font(.headline)

            TextField("Database title", text: $titleDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { applyChanges() }

            VStack(alignment: .leading, spacing: 6) {
                Text("Default View")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Default View", selection: $selectedDefaultView) {
                    ForEach(DatabaseViewType.allCases) { vt in
                        Text(vt.displayName).tag(vt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Icon")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
                    ForEach(NotionSurfaceStyle.databaseIcons, id: \.self) { icon in
                        Button {
                            selectedIcon = icon
                            applyChanges()
                        } label: {
                            Image(systemName: icon)
                                .font(.system(size: 13))
                                .frame(width: 28, height: 28)
                                .foregroundStyle(selectedIcon == icon ? Color(wsHex: selectedColorHex) : .secondary)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selectedIcon == icon ? Color(wsHex: selectedColorHex).opacity(0.16) : Color.primary.opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(NotionSurfaceStyle.swatchHexes, id: \.self) { hex in
                        Button {
                            selectedColorHex = hex
                            applyChanges()
                        } label: {
                            Circle()
                                .fill(Color(wsHex: hex))
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: selectedColorHex == hex ? 2 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Save Changes") {
                    applyChanges()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    private func applyChanges() {
        var updated = store.databases.first(where: { $0.id == database.id }) ?? database
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            updated.title = trimmed
        }
        updated.icon = selectedIcon
        updated.colorHex = selectedColorHex
        updated.defaultViewType = selectedDefaultView
        store.updateDatabase(updated)
    }
}

// MARK: - Quick New Item Popover

private struct QuickNewItemPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color
    let onDismiss: () -> Void

    @State private var title: String = ""
    @State private var selectedColumnId: UUID
    @State private var priority: TaskPriority = .none
    @State private var hasDueDate: Bool = false
    @State private var dueDate: Date = Date()
    @State private var isFlagged: Bool = false

    init(store: WorkspaceStore, database: WorkspaceDatabase, accentColor: Color, onDismiss: @escaping () -> Void) {
        self.store = store
        self.database = database
        self.accentColor = accentColor
        self.onDismiss = onDismiss
        let defaultCol = database.firstOpenColumn?.id ?? database.sortedColumns.first?.id ?? UUID()
        _selectedColumnId = State(initialValue: defaultCol)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Item in \(database.title)")
                .font(.headline)

            TextField("Task or row title…", text: $title)
                .textFieldStyle(.roundedBorder)
                .onSubmit { create(openDetail: false) }

            HStack(spacing: 10) {
                Picker("Stage", selection: $selectedColumnId) {
                    ForEach(database.sortedColumns) { col in
                        Text(col.name).tag(col.id)
                    }
                }
                .frame(maxWidth: .infinity)

                Picker("Priority", selection: $priority) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .frame(width: 115)
            }

            HStack {
                Toggle("Due Date", isOn: $hasDueDate)
                Spacer()
                Toggle("Flagged", isOn: $isFlagged)
            }
            .font(.subheadline)

            if hasDueDate {
                DatePicker("Due", selection: $dueDate, displayedComponents: .date)
                    .datePickerStyle(.compact)
            }

            HStack {
                Button("Create & Inspect") {
                    create(openDetail: true)
                }
                .buttonStyle(.bordered)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button("Create") {
                    create(openDetail: false)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func create(openDetail: Bool) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let created = store.createItem(
            inDatabase: database.id,
            title: trimmed,
            columnId: selectedColumnId,
            dueDate: hasDueDate ? dueDate : nil,
            hasTime: false,
            priority: priority,
            isFlagged: isFlagged
        )
        onDismiss()
        if openDetail, let created {
            store.openItemDetail(created)
        }
    }
}

// MARK: - Schema & Columns Manager Popover

private struct DatabaseSchemaManagerPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color

    @State private var selectedTab: Int = 0
    @State private var newColumnName: String = ""
    @State private var newColumnColor: String = "#007AFF"
    @State private var newColumnIsDone: Bool = false
    @State private var newColumnWipText: String = ""

    @State private var newPropName: String = ""
    @State private var newPropType: PropertyType = .text
    @State private var newPropOptionsText: String = ""

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Schema Section", selection: $selectedTab) {
                Text("Stages / Columns").tag(0)
                Text("Custom Properties").tag(1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if selectedTab == 0 {
                columnsTab
            } else {
                propertiesTab
            }
        }
        .padding(14)
        .frame(width: 380)
    }

    private var columnsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(liveDatabase.sortedColumns) { col in
                        SchemaColumnRow(store: store, databaseId: liveDatabase.id, column: col, canDelete: liveDatabase.columns.count > 1)
                    }
                }
            }
            .frame(maxHeight: 200)

            Divider()

            Text("Add Stage Column")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("Column name (e.g. QA Review)", text: $newColumnName)
                    .textFieldStyle(.roundedBorder)
                TextField("WIP", text: $newColumnWipText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 48)
            }

            HStack(spacing: 6) {
                ForEach(NotionSurfaceStyle.swatchHexes.prefix(7), id: \.self) { hex in
                    Button {
                        newColumnColor = hex
                    } label: {
                        Circle()
                            .fill(Color(wsHex: hex))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: newColumnColor == hex ? 1.8 : 0)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Toggle("Done stage", isOn: $newColumnIsDone)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Add Column") {
                    let trimmed = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let wip = Int(newColumnWipText.trimmingCharacters(in: .whitespacesAndNewlines))
                    store.addColumn(
                        databaseId: liveDatabase.id,
                        name: trimmed,
                        colorHex: newColumnColor,
                        wipLimit: (wip ?? 0) > 0 ? wip : nil,
                        isCompletedStage: newColumnIsDone
                    )
                    newColumnName = ""
                    newColumnWipText = ""
                    newColumnIsDone = false
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(newColumnName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var propertiesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if liveDatabase.properties.isEmpty {
                Text("No custom properties yet. Add one below to enrich Table, Board, and Gallery views.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(liveDatabase.properties) { prop in
                            HStack(spacing: 8) {
                                Image(systemName: prop.type.iconName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(prop.name)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(prop.type.displayName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    var updated = prop
                                    updated.isVisibleInTable.toggle()
                                    store.updateProperty(databaseId: liveDatabase.id, property: updated)
                                } label: {
                                    Text("Table")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(prop.isVisibleInTable ? accentColor : .secondary)
                                        .background(
                                            Capsule().fill(prop.isVisibleInTable ? accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                        )
                                }
                                .buttonStyle(.plain)

                                Button {
                                    var updated = prop
                                    updated.isVisibleInCard.toggle()
                                    store.updateProperty(databaseId: liveDatabase.id, property: updated)
                                } label: {
                                    Text("Card")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(prop.isVisibleInCard ? accentColor : .secondary)
                                        .background(
                                            Capsule().fill(prop.isVisibleInCard ? accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                        )
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    store.deleteProperty(databaseId: liveDatabase.id, propertyId: prop.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .frame(maxHeight: 185)
            }

            Divider()

            Text("Add Custom Property")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("Property name", text: $newPropName)
                    .textFieldStyle(.roundedBorder)
                Picker("Type", selection: $newPropType) {
                    ForEach(PropertyType.allCases) { pt in
                        Text(pt.displayName).tag(pt)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
            }

            if newPropType == .select || newPropType == .multiSelect {
                TextField("Options (comma-separated, e.g. Low, Medium, High)", text: $newPropOptionsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Add Property") {
                    let trimmed = newPropName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let options: [PropertyOption]
                    if newPropType == .select || newPropType == .multiSelect {
                        let rawLabels = newPropOptionsText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        options = rawLabels.enumerated().map { idx, label in
                            PropertyOption(
                                label: label,
                                colorHex: NotionSurfaceStyle.swatchHexes[idx % NotionSurfaceStyle.swatchHexes.count]
                            )
                        }
                    } else {
                        options = []
                    }
                    store.addProperty(databaseId: liveDatabase.id, name: trimmed, type: newPropType, options: options)
                    newPropName = ""
                    newPropOptionsText = ""
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(newPropName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

private struct SchemaColumnRow: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let column: KanbanColumn
    let canDelete: Bool

    @State private var nameDraft: String

    init(store: WorkspaceStore, databaseId: UUID, column: KanbanColumn, canDelete: Bool) {
        self.store = store
        self.databaseId = databaseId
        self.column = column
        self.canDelete = canDelete
        _nameDraft = State(initialValue: column.name)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(wsHex: column.colorHex))
                .frame(width: 9, height: 9)

            TextField("Stage name", text: $nameDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .onSubmit { commitRename() }

            if column.isCompletedStage {
                Text("Done")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(wsHex: "#34C759"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(wsHex: "#34C759").opacity(0.14), in: Capsule())
            }

            Button {
                var updated = column
                updated.isCompletedStage.toggle()
                store.updateColumn(databaseId: databaseId, column: updated)
            } label: {
                Image(systemName: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(column.isCompletedStage ? Color(wsHex: "#34C759") : .secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle whether moving items here marks them completed")

            if canDelete {
                Button(role: .destructive) {
                    store.deleteColumn(databaseId: databaseId, columnId: column.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
        .onChange(of: column.name) { _, newValue in
            if nameDraft != newValue { nameDraft = newValue }
        }
    }

    private func commitRename() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != column.name else { return }
        var updated = column
        updated.name = trimmed
        store.updateColumn(databaseId: databaseId, column: updated)
    }
}

// MARK: - InlineDatabaseBlockView

/// Embedded Notion-like database block rendered inside any Note document.
public struct InlineDatabaseBlockView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID
    public let preferredViewType: DatabaseViewType?
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let onOpenFullStudio: (UUID, DatabaseViewType) -> Void
    public let onDeleteBlock: (() -> Void)?
    public let onUpdateBlock: ((UUID, DatabaseViewType) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    @State private var activeDatabaseId: UUID
    @State private var currentViewType: DatabaseViewType
    @State private var localInspectedItem: WorkspaceItem?
    @State private var blockInstanceId = UUID()

    public init(
        store: WorkspaceStore,
        databaseId: UUID,
        preferredViewType: DatabaseViewType?,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        onOpenFullStudio: @escaping (UUID, DatabaseViewType) -> Void,
        onDeleteBlock: (() -> Void)? = nil,
        onUpdateBlock: ((UUID, DatabaseViewType) -> Void)? = nil
    ) {
        self.store = store
        self.databaseId = databaseId
        self.preferredViewType = preferredViewType
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.onOpenFullStudio = onOpenFullStudio
        self.onDeleteBlock = onDeleteBlock
        self.onUpdateBlock = onUpdateBlock
        _activeDatabaseId = State(initialValue: databaseId)
        _currentViewType = State(initialValue: preferredViewType ?? .board)
    }

    private var activeDatabase: WorkspaceDatabase? {
        store.databases.first(where: { $0.id == activeDatabaseId })
    }

    public var body: some View {
        VStack(spacing: 0) {
            blockHeader
            Divider()
            blockContent
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(NotionSurfaceStyle.cardBackground(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear {
            if preferredViewType == nil, let db = activeDatabase {
                currentViewType = db.defaultViewType
            }
        }
        .onChange(of: databaseId) { _, newId in
            if activeDatabaseId != newId {
                activeDatabaseId = newId
            }
        }
        .onChange(of: preferredViewType) { _, newView in
            if let newView {
                if currentViewType != newView {
                    currentViewType = newView
                }
            } else if let db = activeDatabase, currentViewType != db.defaultViewType {
                currentViewType = db.defaultViewType
            }
        }
        .onChange(of: store.inspectedItem?.id) { _, _ in
            guard let item = store.inspectedItem else {
                localInspectedItem = nil
                WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
                return
            }
            if item.databaseId == activeDatabaseId,
               WorkspaceInlineSheetCoordinator.shared.claimIfAvailable(ownerId: blockInstanceId, itemId: item.id) {
                localInspectedItem = item
            }
        }
        .onDisappear {
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
        }
        .sheet(item: $localInspectedItem, onDismiss: {
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
            if store.inspectedItem?.databaseId == activeDatabaseId {
                store.inspectedItem = nil
            }
        }) { item in
            ItemDetailSheet(
                store: store,
                itemId: item.id,
                availableNotes: availableNotes,
                accentColor: accentColor
            )
        }
    }

    private var blockHeader: some View {
        HStack(spacing: 8) {
            // Database Selector Dropdown
            Menu {
                ForEach(store.databases) { db in
                    Button {
                        if activeDatabaseId != db.id {
                            activeDatabaseId = db.id
                            onUpdateBlock?(db.id, currentViewType)
                        }
                    } label: {
                        Label(db.title, systemImage: db.icon)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if let db = activeDatabase {
                        Image(systemName: db.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(wsHex: db.colorHex))
                        Text(db.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "tray")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("Select Database")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if let db = activeDatabase {
                let itemCount = store.items(forDatabase: db.id, applyCurrentFilters: false).count
                Text("\(itemCount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
            }

            Spacer(minLength: 8)

            // Compact View Switcher Pills
            HStack(spacing: 2) {
                ForEach(DatabaseViewType.allCases) { viewType in
                    let isSelected = currentViewType == viewType
                    Button {
                        if currentViewType != viewType {
                            currentViewType = viewType
                            onUpdateBlock?(activeDatabaseId, viewType)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewType.iconName)
                                .font(.system(size: 10, weight: .medium))
                            if isSelected {
                                Text(viewType.displayName)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, isSelected ? 8 : 6)
                        .padding(.vertical, 4)
                        .foregroundStyle(isSelected ? accentColor : .secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isSelected ? accentColor.opacity(0.13) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(viewType.displayName)
                }
            }
            .padding(2)
            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button {
                onOpenFullStudio(activeDatabaseId, currentViewType)
            } label: {
                HStack(spacing: 4) {
                    Text("Open Studio")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(accentColor)
                .background(accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)

            if let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("Remove embedded database block")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    @ViewBuilder
    private var blockContent: some View {
        if let db = activeDatabase {
            Group {
                switch currentViewType {
                case .reminders:
                    RemindersListView(
                        store: store,
                        database: db,
                        smartList: nil,
                        compact: true,
                        accentColor: accentColor
                    )
                case .board:
                    KanbanBoardView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: accentColor
                    )
                case .table:
                    DatabaseTableView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: accentColor
                    )
                case .calendar:
                    DatabaseCalendarView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: accentColor
                    )
                case .gallery:
                    DatabaseGalleryView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: accentColor
                    )
                }
            }
            .frame(minHeight: 200, maxHeight: inlineMaxHeight)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text("This embedded database is no longer available. Choose another database above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
        }
    }

    private var inlineMaxHeight: CGFloat {
        switch currentViewType {
        case .reminders: return 290
        case .table: return 320
        case .board: return 350
        case .calendar: return 390
        case .gallery: return 360
        }
    }
}
