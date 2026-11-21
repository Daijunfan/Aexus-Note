import SwiftUI
import AexusCore
import AexusWorkspace

/// Compact VS Code-ergonomic Light Paper sidebar panel for Tasks, Reminders Smart Lists,
/// Kanban Boards, and Multi-View Databases.
/// Strictly observes `SidebarStore` and `WorkspaceStore` (never `@ObservedObject var appState`).
public struct WorkspaceSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var workspaceStore: WorkspaceStore

    @State private var isSmartListsExpanded: Bool = true
    @State private var isDatabasesExpanded: Bool = true
    @State private var renameTarget: WorkspaceDatabase? = nil
    @State private var renameDraft: String = ""
    @State private var databasePendingDelete: WorkspaceDatabase? = nil

    private static let primarySmartLists: [ReminderSmartList] = [
        .today,
        .scheduled,
        .flagged,
        .all
    ]

    public init(
        appState: AppState,
        sidebarStore: SidebarStore,
        workspaceStore: WorkspaceStore
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: sidebarStore)
        self._workspaceStore = ObservedObject(wrappedValue: workspaceStore)
    }

    public var body: some View {
        let itemCountsByDatabase = computeItemCountsByDatabase()
        let isStudioActive = sidebarStore.centerMode == .databaseStudio
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    smartListsSection(
                        isStudioActive: isStudioActive,
                        accessibleAccent: accessibleAccent
                    )

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    databasesSection(
                        itemCountsByDatabase: itemCountsByDatabase,
                        isStudioActive: isStudioActive,
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent,
                        accentHex: accentHex
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if sidebarStore.selectedNoteId != nil && isStudioActive {
                HairlineDivider(axis: .horizontal)
                returnToNoteFooter(accessibleAccent: accessibleAccent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .sheet(item: $renameTarget) { target in
            RenameWorkspaceDatabaseSheet(
                currentTitle: target.title,
                draft: $renameDraft,
                accentColor: sidebarStore.accentColor,
                onSave: { newTitle in
                    var updated = target
                    updated.title = newTitle
                    workspaceStore.updateDatabase(updated)
                    renameTarget = nil
                },
                onCancel: {
                    renameTarget = nil
                }
            )
        }
        .alert(
            "Delete \"\(databasePendingDelete?.title ?? "Database")\"?",
            isPresented: Binding(
                get: { databasePendingDelete != nil },
                set: { if !$0 { databasePendingDelete = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                databasePendingDelete = nil
            }
            Button("Delete", role: .destructive) {
                if let db = databasePendingDelete {
                    workspaceStore.deleteDatabase(id: db.id)
                    appState.showToast("Deleted \"\(db.title)\"", icon: "trash")
                }
                databasePendingDelete = nil
            }
        } message: {
            Text("All tasks, cards, and properties inside this database will be permanently deleted.")
        }
    }

    // MARK: - Panel Header

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("TASKS & DATABASES")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Menu {
                Button {
                    createAndOpenDatabase(
                        baseTitle: "Reminders List",
                        icon: "checklist",
                        colorHex: "#007AFF",
                        defaultView: .reminders
                    )
                } label: {
                    Label("New Reminder List", systemImage: "checklist")
                }

                Button {
                    createAndOpenDatabase(
                        baseTitle: "Kanban Board",
                        icon: "rectangle.split.3x1",
                        colorHex: "#AF52DE",
                        defaultView: .board
                    )
                } label: {
                    Label("New Kanban Board", systemImage: "rectangle.split.3x1")
                }

                Button {
                    createAndOpenDatabase(
                        baseTitle: "Database",
                        icon: "tablecells",
                        colorHex: "#FF9500",
                        defaultView: .table
                    )
                } label: {
                    Label("New Multi-View Database", systemImage: "tablecells")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Create Reminder List, Kanban Board, or Database")
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    // MARK: - Smart Lists Grid (Apple Reminders Style)

    private func smartListsSection(
        isStudioActive: Bool,
        accessibleAccent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isSmartListsExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(isSmartListsExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                    Text("SMART LISTS")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSmartListsExpanded {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 7),
                        GridItem(.flexible(), spacing: 7)
                    ],
                    spacing: 7
                ) {
                    ForEach(Self.primarySmartLists) { smartList in
                        SmartListGridTile(
                            smartList: smartList,
                            count: workspaceStore.smartListCounts[smartList] ?? 0,
                            isSelected: isStudioActive && workspaceStore.selectionMode == .smartList(smartList),
                            accessibleAccent: accessibleAccent
                        ) {
                            appState.openWorkspaceStudio(smartList: smartList)
                        }
                        .equatable()
                    }
                }

                // Completed full-width compact pill underneath the 2x2 Smart List grid
                CompletedSmartListRow(
                    count: workspaceStore.smartListCounts[.completed] ?? 0,
                    isSelected: isStudioActive && workspaceStore.selectionMode == .smartList(.completed),
                    accessibleAccent: accessibleAccent
                ) {
                    appState.openWorkspaceStudio(smartList: .completed)
                }
                .equatable()
            }
        }
    }

    // MARK: - Databases & Boards Section

    private func databasesSection(
        itemCountsByDatabase: [UUID: Int],
        isStudioActive: Bool,
        accentColor: Color,
        accessibleAccent: Color,
        accentHex: String
    ) -> some View {
        let databases = workspaceStore.databases

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Button {
                    isDatabasesExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isDatabasesExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("DATABASES & BOARDS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !databases.isEmpty {
                    Text("\(databases.count)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .monospacedDigit()
                }

                Spacer()
            }

            if isDatabasesExpanded {
                if databases.isEmpty {
                    VStack(spacing: 6) {
                        Text("No databases yet")
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Button("Create Reminders List") {
                            createAndOpenDatabase(
                                baseTitle: "Tasks & Reminders",
                                icon: "checklist",
                                colorHex: "#007AFF",
                                defaultView: .reminders
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(databases) { db in
                            let isSelected = isStudioActive && workspaceStore.selectionMode == .database(db.id)
                            WorkspaceDatabaseRow(
                                id: db.id,
                                title: db.title,
                                icon: db.icon,
                                colorHex: db.colorHex,
                                itemCount: itemCountsByDatabase[db.id, default: 0],
                                isSelected: isSelected,
                                accentColor: accentColor,
                                accessibleAccent: accessibleAccent,
                                accentHex: accentHex
                            ) {
                                appState.openWorkspaceStudio(databaseId: db.id)
                            }
                            .equatable()
                            .contextMenu {
                                Button {
                                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .board)
                                } label: {
                                    Label("Open as Board", systemImage: DatabaseViewType.board.iconName)
                                }

                                Button {
                                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .reminders)
                                } label: {
                                    Label("Open as Reminders", systemImage: DatabaseViewType.reminders.iconName)
                                }

                                Button {
                                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .table)
                                } label: {
                                    Label("Open as Table", systemImage: DatabaseViewType.table.iconName)
                                }

                                Button {
                                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .calendar)
                                } label: {
                                    Label("Open as Calendar", systemImage: DatabaseViewType.calendar.iconName)
                                }

                                Button {
                                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .gallery)
                                } label: {
                                    Label("Open as Gallery", systemImage: DatabaseViewType.gallery.iconName)
                                }

                                Divider()

                                Button {
                                    renameDraft = db.title
                                    renameTarget = db
                                } label: {
                                    Label("Rename…", systemImage: "pencil")
                                }

                                if !db.isSystemRemindersList {
                                    Divider()
                                    Button(role: .destructive) {
                                        databasePendingDelete = db
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Footer Quick Link

    private func returnToNoteFooter(accessibleAccent: Color) -> some View {
        let activeNoteTitle: String? = sidebarStore.selectedNoteId.flatMap { noteId in
            let title = appState.notesById[noteId]?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return title.isEmpty ? "Untitled Note" : title
        }

        return Button {
            sidebarStore.centerMode = .noteEditor
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(accessibleAccent)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Return to Active Note")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                    if let activeNoteTitle {
                        Text(activeNoteTitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(AppleNotesTheme.notesListBackground.opacity(0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Return to your currently selected note")
    }

    // MARK: - Helpers

    private func computeItemCountsByDatabase() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        counts.reserveCapacity(workspaceStore.databases.count)
        for item in workspaceStore.allItems {
            counts[item.databaseId, default: 0] += 1
        }
        return counts
    }

    private func createAndOpenDatabase(
        baseTitle: String,
        icon: String,
        colorHex: String,
        defaultView: DatabaseViewType
    ) {
        let existingTitles = Set(workspaceStore.databases.map { $0.title.lowercased() })
        var candidate = baseTitle
        var suffix = 2
        while existingTitles.contains(candidate.lowercased()) {
            candidate = "\(baseTitle) \(suffix)"
            suffix += 1
        }
        if let created = workspaceStore.createDatabase(
            title: candidate,
            icon: icon,
            colorHex: colorHex,
            defaultView: defaultView
        ) {
            appState.openWorkspaceStudio(databaseId: created.id, viewType: defaultView)
            appState.showToast("Created \"\(created.title)\"", icon: icon)
        }
    }
}

// MARK: - Smart List 2x2 Tile (Equatable)

private struct SmartListGridTile: View, Equatable {
    let smartList: ReminderSmartList
    let count: Int
    let isSelected: Bool
    let accessibleAccent: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: SmartListGridTile, rhs: SmartListGridTile) -> Bool {
        lhs.smartList == rhs.smartList
            && lhs.count == rhs.count
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let badgeColor = Color(hex: smartList.colorHex)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    ZStack {
                        Circle()
                            .fill(badgeColor)
                            .frame(width: 24, height: 24)
                        Image(systemName: smartList.iconName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Spacer(minLength: 4)

                    Text("\(count)")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? badgeColor : AppleNotesTheme.primaryText)
                }

                Text(smartList.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? badgeColor.opacity(0.14)
                            : (isHovered ? AppleNotesTheme.hoverSurface : AppleNotesTheme.notesListBackground)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected ? badgeColor.opacity(0.45) : AppleNotesTheme.hairlineDivider,
                        lineWidth: isSelected ? 1.0 : 0.65
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Completed Smart List Compact Tile (Equatable)

private struct CompletedSmartListRow: View, Equatable {
    let count: Int
    let isSelected: Bool
    let accessibleAccent: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: CompletedSmartListRow, rhs: CompletedSmartListRow) -> Bool {
        lhs.count == rhs.count && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let badgeColor = Color(hex: ReminderSmartList.completed.colorHex)

        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 22, height: 22)
                    Image(systemName: ReminderSmartList.completed.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(ReminderSmartList.completed.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)

                Spacer()

                Text("\(count)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? badgeColor : AppleNotesTheme.primaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? badgeColor.opacity(0.14)
                            : (isHovered ? AppleNotesTheme.hoverSurface : AppleNotesTheme.notesListBackground)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        isSelected ? badgeColor.opacity(0.45) : AppleNotesTheme.hairlineDivider,
                        lineWidth: isSelected ? 1.0 : 0.65
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Database / Board Row (Equatable)

private struct WorkspaceDatabaseRow: View, Equatable {
    let id: UUID
    let title: String
    let icon: String
    let colorHex: String
    let itemCount: Int
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let accentHex: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: WorkspaceDatabaseRow, rhs: WorkspaceDatabaseRow) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.icon == rhs.icon
            && lhs.colorHex == rhs.colorHex
            && lhs.itemCount == rhs.itemCount
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    var body: some View {
        let iconColor = Color(hex: colorHex)

        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(iconColor.opacity(isSelected ? 0.22 : 0.14))
                        .frame(width: 22, height: 22)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text("\(itemCount)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.tertiaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Rename Database Sheet

private struct RenameWorkspaceDatabaseSheet: View {
    let currentTitle: String
    @Binding var draft: String
    let accentColor: Color
    let onSave: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Database")
                .font(.headline)

            TextField("Database title", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if !trimmed.isEmpty {
                        onSave(trimmed)
                    }
                }

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    if !trimmed.isEmpty {
                        onSave(trimmed)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(trimmed.isEmpty || trimmed == currentTitle)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
