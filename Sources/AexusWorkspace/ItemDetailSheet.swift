import Foundation
import SwiftUI
import AexusCore

/// Full Notion Page / Inspector Modal for viewing and editing a `WorkspaceItem` live.
public struct ItemDetailSheet: View {
    @ObservedObject public var store: WorkspaceStore
    public let itemId: UUID
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    private enum DetailFocusField: Hashable {
        case title
        case notes
    }

    @State private var titleDraft: String = ""
    @State private var notesDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var newSubtaskDraft: String = ""
    @State private var didLoadInitialDrafts = false
    @State private var pendingDraftCommitTask: Task<Void, Never>? = nil
    @FocusState private var focusedField: DetailFocusField?

    public init(
        store: WorkspaceStore,
        itemId: UUID,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color
    ) {
        self.store = store
        self.itemId = itemId
        self.availableNotes = availableNotes
        self.accentColor = accentColor
    }

    private struct NoteChoice: Identifiable {
        let id: UUID
        let title: String
    }

    private var noteChoices: [NoteChoice] {
        availableNotes.map { NoteChoice(id: $0.id, title: $0.title) }
    }

    private var liveItem: WorkspaceItem? {
        store.allItems.first(where: { $0.id == itemId })
    }

    public var body: some View {
        Group {
            if let item = liveItem {
                let database = store.database(for: item)
                VStack(spacing: 0) {
                    if let coverHex = item.coverColorHex, !coverHex.isEmpty {
                        LinearGradient(
                            colors: [Color(wsHex: coverHex).opacity(0.45), Color(wsHex: coverHex).opacity(0.14)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 16)
                    }

                    sheetHeader(item: item, database: database)
                    Divider()

                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 20) {
                            corePropertiesGrid(item: item, database: database)

                            if let database, !database.properties.isEmpty {
                                Divider()
                                customPropertiesSection(item: item, database: database)
                            }

                            Divider()
                            subtasksSection(item: item)

                            Divider()
                            notesDescriptionSection(item: item)
                        }
                        .padding(20)
                    }

                    Divider()
                    sheetFooter(item: item)
                }
                .background(NotionSurfaceStyle.canvasBackground(colorScheme))
                .onAppear {
                    loadDrafts(from: item)
                }
                .onChange(of: itemId) { _, _ in
                    pendingDraftCommitTask?.cancel()
                    pendingDraftCommitTask = nil
                    didLoadInitialDrafts = false
                    if let refreshed = liveItem {
                        loadDrafts(from: refreshed)
                    }
                }
                .onChange(of: focusedField) { oldField, newField in
                    if oldField != nil && oldField != newField {
                        flushDraftsIfNeeded()
                    }
                }
                .onDisappear {
                    flushDraftsIfNeeded()
                }
            } else {
                missingItemFallback
            }
        }
        .frame(minWidth: 560, idealWidth: 630, minHeight: 580, idealHeight: 690)
    }

    // MARK: - Header

    @ViewBuilder
    private func sheetHeader(item: WorkspaceItem, database: WorkspaceDatabase?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                flushDraftsIfNeeded()
                store.toggleItemCompleted(id: item.id)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : accentColor)
            }
            .buttonStyle(.plain)
            .help(item.isCompleted ? "Mark incomplete" : "Mark completed")

            VStack(alignment: .leading, spacing: 2) {
                TextField("Untitled Task", text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    .strikethrough(item.isCompleted)
                    .focused($focusedField, equals: .title)
                    .onSubmit { flushDraftsIfNeeded() }
                    .onChange(of: titleDraft) { _, _ in
                        scheduleDebouncedDraftCommit()
                    }

                if let database {
                    HStack(spacing: 5) {
                        Image(systemName: database.icon)
                            .font(.system(size: 10))
                            .foregroundStyle(Color(wsHex: database.colorHex))
                        Text(database.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                mutateItem { $0.isFlagged.toggle() }
            } label: {
                Image(systemName: item.isFlagged ? "flag.fill" : "flag")
                    .font(.system(size: 15))
                    .foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(item.isFlagged ? Color(wsHex: "#FF9500").opacity(0.14) : NotionSurfaceStyle.subtleFill(colorScheme))
                    )
            }
            .buttonStyle(.plain)
            .help(item.isFlagged ? "Remove flag" : "Flag task")

            Button {
                flushDraftsIfNeeded()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    // MARK: - Core Property Grid

    @ViewBuilder
    private func corePropertiesGrid(item: WorkspaceItem, database: WorkspaceDatabase?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Status Stage
            if let database {
                propertyRow(label: "Status Stage", icon: "circle.dashed") {
                    Picker("Status Stage", selection: Binding(
                        get: { item.columnId },
                        set: { newColId in
                            flushDraftsIfNeeded()
                            store.moveItemToColumn(itemId: item.id, columnId: newColId)
                        }
                    )) {
                        ForEach(database.sortedColumns) { col in
                            Text(col.name).tag(col.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220, alignment: .leading)
                }
            }

            // 2. Priority
            propertyRow(label: "Priority", icon: "exclamationmark.circle") {
                Picker("Priority", selection: Binding(
                    get: { item.priority },
                    set: { newPriority in
                        mutateItem { $0.priority = newPriority }
                    }
                )) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 290)
            }

            // 3. Due Date
            propertyRow(label: "Due Date", icon: "calendar") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Toggle("Has Due Date", isOn: Binding(
                            get: { item.dueDate != nil },
                            set: { enabled in
                                mutateItem { updated in
                                    if enabled {
                                        updated.dueDate = Calendar.current.startOfDay(for: Date())
                                    } else {
                                        updated.dueDate = nil
                                        updated.hasTime = false
                                    }
                                }
                            }
                        ))
                        .toggleStyle(.checkbox)

                        if item.dueDate != nil {
                            Toggle("Include Time", isOn: Binding(
                                get: { item.hasTime },
                                set: { includeTime in
                                    mutateItem { $0.hasTime = includeTime }
                                }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                    .font(.system(size: 12.5))

                    if let dueDate = item.dueDate {
                        HStack(spacing: 8) {
                            DatePicker(
                                "Due",
                                selection: Binding(
                                    get: { dueDate },
                                    set: { newDate in
                                        mutateItem { $0.dueDate = newDate }
                                    }
                                ),
                                displayedComponents: item.hasTime ? [.date, .hourAndMinute] : [.date]
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)

                            if item.isOverdue() {
                                Text("Overdue")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(NotionSurfaceStyle.overdueColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(NotionSurfaceStyle.overdueColor.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                }
            }

            // 4. Cover Color Palette (10 clean colors + Clear)
            propertyRow(label: "Cover Color", icon: "paintpalette") {
                HStack(spacing: 7) {
                    ForEach(NotionSurfaceStyle.swatchHexes, id: \.self) { hex in
                        let isSelected = item.coverColorHex == hex
                        Button {
                            mutateItem { $0.coverColorHex = hex }
                        } label: {
                            Circle()
                                .fill(Color(wsHex: hex))
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: isSelected ? 2 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    Button("Clear") {
                        mutateItem { $0.coverColorHex = nil }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .disabled(item.coverColorHex == nil)
                }
            }

            // 5. Tags
            propertyRow(label: "Tags", icon: "tag") {
                VStack(alignment: .leading, spacing: 8) {
                    if !item.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(item.tags, id: \.self) { tag in
                                    HStack(spacing: 4) {
                                        Text("#\(tag)")
                                            .font(.system(size: 11.5, weight: .medium))
                                        Button {
                                            mutateItem { $0.tags.removeAll { $0 == tag } }
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8.5, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(accentColor.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        TextField("Add tag…", text: $newTagDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 180)
                            .onSubmit { addTag(to: item) }
                        Button("Add") { addTag(to: item) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            // 6. Linked Note
            propertyRow(label: "Linked Note", icon: "doc.text") {
                HStack(spacing: 8) {
                    Picker("Linked Note", selection: Binding<UUID?>(
                        get: { item.linkedNoteId },
                        set: { newNoteId in
                            mutateItem { $0.linkedNoteId = newNoteId }
                        }
                    )) {
                        Text("None").tag(Optional<UUID>.none)
                        ForEach(noteChoices) { note in
                            Text(note.title.isEmpty ? "Untitled Note" : note.title).tag(Optional(note.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 230)

                    if let noteId = item.linkedNoteId {
                        Button {
                            flushDraftsIfNeeded()
                            dismiss()
                            store.onOpenLinkedNote?(noteId)
                        } label: {
                            HStack(spacing: 4) {
                                Text("Open Note")
                                Image(systemName: "arrow.up.right.square")
                            }
                            .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(accentColor)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Custom Database Properties Section

    @ViewBuilder
    private func customPropertiesSection(item: WorkspaceItem, database: WorkspaceDatabase) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom Properties")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)

            ForEach(database.properties) { schema in
                propertyRow(label: schema.name, icon: schema.type.iconName) {
                    DetailCustomPropertyEditor(
                        store: store,
                        item: item,
                        schema: schema,
                        accentColor: accentColor,
                        openURL: openURL
                    )
                }
            }
        }
    }

    // MARK: - Subtasks Checklist Section

    @ViewBuilder
    private func subtasksSection(item: WorkspaceItem) -> some View {
        let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Subtasks")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                if !sortedSubtasks.isEmpty {
                    Text("\(item.completedSubtaskCount)/\(sortedSubtasks.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.12), in: Capsule())
                }
                Spacer()
            }

            if !sortedSubtasks.isEmpty {
                VStack(spacing: 6) {
                    ForEach(sortedSubtasks) { subtask in
                        HStack(spacing: 8) {
                            Button {
                                store.toggleSubtask(itemId: item.id, subtaskId: subtask.id)
                            } label: {
                                Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 15))
                                    .foregroundStyle(subtask.isCompleted ? Color(wsHex: "#34C759") : .secondary)
                            }
                            .buttonStyle(.plain)

                            Text(subtask.title)
                                .font(.system(size: 13))
                                .foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                                .strikethrough(subtask.isCompleted)

                            Spacer()

                            Button(role: .destructive) {
                                store.deleteSubtask(itemId: item.id, subtaskId: subtask.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Delete subtask")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(NotionSurfaceStyle.panelBackground(colorScheme))
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(accentColor)
                TextField("Add subtask…", text: $newSubtaskDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addSubtask(to: item) }
                Button("Add") {
                    addSubtask(to: item)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Notes / Description Section

    @ViewBuilder
    private func notesDescriptionSection(item: WorkspaceItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes & Description")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)

            TextEditor(text: $notesDraft)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 130)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(NotionSurfaceStyle.cardBackground(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1)
                )
                .focused($focusedField, equals: .notes)
                .onChange(of: notesDraft) { _, _ in
                    scheduleDebouncedDraftCommit()
                }
        }
    }

    // MARK: - Footer

    private func sheetFooter(item: WorkspaceItem) -> some View {
        HStack {
            Button(role: .destructive) {
                pendingDraftCommitTask?.cancel()
                pendingDraftCommitTask = nil
                store.deleteItem(id: item.id)
                dismiss()
            } label: {
                Label("Delete Task", systemImage: "trash")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.bordered)

            Spacer()

            Text("Updated \(NotionSurfaceStyle.shortDateText(item.updatedAt, includeTime: true))")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Done") {
                flushDraftsIfNeeded()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(accentColor)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    // MARK: - Helpers

    private func propertyRow<Content: View>(label: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 132, alignment: .leading)
            .padding(.top, 3)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadDrafts(from item: WorkspaceItem) {
        pendingDraftCommitTask?.cancel()
        pendingDraftCommitTask = nil
        titleDraft = item.title
        notesDraft = item.notes
        didLoadInitialDrafts = true
    }

    private func scheduleDebouncedDraftCommit() {
        guard didLoadInitialDrafts else { return }
        pendingDraftCommitTask?.cancel()
        pendingDraftCommitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            flushDraftsIfNeeded()
        }
    }

    private func applyPendingDrafts(to target: inout WorkspaceItem) -> Bool {
        pendingDraftCommitTask?.cancel()
        pendingDraftCommitTask = nil
        guard didLoadInitialDrafts else { return false }
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? target.title : titleDraft
        let changed = target.title != resolvedTitle || target.notes != notesDraft
        if changed {
            target.title = resolvedTitle
            target.notes = notesDraft
        }
        return changed
    }

    private func flushDraftsIfNeeded() {
        guard var current = liveItem else {
            pendingDraftCommitTask?.cancel()
            pendingDraftCommitTask = nil
            return
        }
        if applyPendingDrafts(to: &current) {
            store.saveItem(current)
        }
    }

    private func mutateItem(_ mutation: (inout WorkspaceItem) -> Void) {
        guard var updated = liveItem else { return }
        _ = applyPendingDrafts(to: &updated)
        mutation(&updated)
        store.saveItem(updated)
    }

    private func addTag(to item: WorkspaceItem) {
        let cleaned = newTagDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else { return }
        if !item.tags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            mutateItem { $0.tags.append(cleaned) }
        }
        newTagDraft = ""
    }

    private func addSubtask(to item: WorkspaceItem) {
        let trimmed = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addSubtask(itemId: item.id, title: trimmed)
        newSubtaskDraft = ""
    }

    private var missingItemFallback: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.questionmark")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("Item No Longer Exists")
                .font(.headline)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Detail Sheet Custom Property Editor

private struct DetailCustomPropertyEditor: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem
    let schema: DatabasePropertySchema
    let accentColor: Color
    let openURL: OpenURLAction

    @State private var textDraft: String = ""
    @State private var didSyncDraft: Bool = false
    @State private var pendingCommitTask: Task<Void, Never>? = nil
    @FocusState private var isFieldFocused: Bool

    private var currentValue: PropertyValue? {
        item.propertyValues[schema.id]
    }

    var body: some View {
        Group {
            switch schema.type {
            case .text:
                TextField("Empty", text: $textDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                    .focused($isFieldFocused)
                    .onSubmit { commitDraft(restoreOnInvalidNumber: false) }
                    .onChange(of: textDraft) { _, _ in
                        scheduleDebouncedCommit()
                    }

            case .number:
                TextField("0", text: $textDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(maxWidth: 160)
                    .focused($isFieldFocused)
                    .onSubmit { commitDraft(restoreOnInvalidNumber: true) }
                    .onChange(of: textDraft) { _, _ in
                        scheduleDebouncedCommit()
                    }

            case .select:
                let selectedId: UUID? = {
                    if case .select(let id) = currentValue { return id }
                    return nil
                }()
                Picker(schema.name, selection: Binding<UUID?>(
                    get: { selectedId },
                    set: { nextId in
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        updated.propertyValues[schema.id] = .select(nextId)
                        store.saveItem(updated)
                    }
                )) {
                    Text("None").tag(Optional<UUID>.none)
                    ForEach(schema.options) { opt in
                        Text(opt.label).tag(Optional(opt.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 220)

            case .multiSelect:
                let selectedIds: [UUID] = {
                    if case .multiSelect(let ids) = currentValue { return ids }
                    return []
                }()
                if schema.options.isEmpty {
                    Text("No options configured")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(schema.options) { opt in
                            let isOn = selectedIds.contains(opt.id)
                            let chipColor = Color(wsHex: opt.colorHex)
                            Button {
                                var next = selectedIds
                                if let idx = next.firstIndex(of: opt.id) {
                                    next.remove(at: idx)
                                } else {
                                    next.append(opt.id)
                                }
                                var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                                updated.propertyValues[schema.id] = .multiSelect(next)
                                store.saveItem(updated)
                            } label: {
                                HStack(spacing: 4) {
                                    if isOn {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    Text(opt.label)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .foregroundStyle(isOn ? .white : chipColor)
                                .background(
                                    Capsule().fill(isOn ? chipColor : chipColor.opacity(0.14))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

            case .date:
                let currentDate: Date? = {
                    if case .date(let d) = currentValue { return d }
                    return nil
                }()
                HStack(spacing: 10) {
                    Toggle("Set Date", isOn: Binding(
                        get: { currentDate != nil },
                        set: { enabled in
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues[schema.id] = .date(enabled ? Date() : nil)
                            store.saveItem(updated)
                        }
                    ))
                    .toggleStyle(.checkbox)

                    if let currentDate {
                        DatePicker(
                            schema.name,
                            selection: Binding(
                                get: { currentDate },
                                set: { next in
                                    var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                                    updated.propertyValues[schema.id] = .date(next)
                                    store.saveItem(updated)
                                }
                            ),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                    }
                }

            case .checkbox:
                let isChecked: Bool = {
                    if case .checkbox(let flag) = currentValue { return flag }
                    return false
                }()
                Toggle(isChecked ? "Checked" : "Unchecked", isOn: Binding(
                    get: { isChecked },
                    set: { next in
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        updated.propertyValues[schema.id] = .checkbox(next)
                        store.saveItem(updated)
                    }
                ))
                .toggleStyle(.checkbox)

            case .url:
                HStack(spacing: 8) {
                    TextField("https://example.com", text: $textDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .focused($isFieldFocused)
                        .onSubmit { commitDraft(restoreOnInvalidNumber: false) }
                        .onChange(of: textDraft) { _, _ in
                            scheduleDebouncedCommit()
                        }

                    if let parsed = NotionSurfaceStyle.normalizedURL(from: textDraft) {
                        Button {
                            commitDraft(restoreOnInvalidNumber: false)
                            openURL(parsed)
                        } label: {
                            HStack(spacing: 3) {
                                Text("Open")
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10))
                            }
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(accentColor)
                        .controlSize(.small)
                    }
                }
            }
        }
        .onAppear {
            syncDraft()
            didSyncDraft = true
        }
        .onChange(of: currentValue) { _, _ in
            if !isFieldFocused {
                syncDraft()
            }
        }
        .onChange(of: isFieldFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused {
                commitDraft(restoreOnInvalidNumber: true)
            }
        }
        .onDisappear {
            commitDraft(restoreOnInvalidNumber: false)
        }
    }

    private func syncDraft() {
        switch schema.type {
        case .text:
            if case .text(let val) = currentValue {
                if textDraft != val { textDraft = val }
            } else if !textDraft.isEmpty {
                textDraft = ""
            }
        case .number:
            if case .number(let num) = currentValue {
                let formatted = NotionSurfaceStyle.formatNumber(num)
                if textDraft != formatted { textDraft = formatted }
            } else if !textDraft.isEmpty {
                textDraft = ""
            }
        case .url:
            if case .url(let val) = currentValue {
                if textDraft != val { textDraft = val }
            } else if !textDraft.isEmpty {
                textDraft = ""
            }
        default:
            break
        }
    }

    private func scheduleDebouncedCommit() {
        guard didSyncDraft, isFieldFocused else { return }
        pendingCommitTask?.cancel()
        pendingCommitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            commitDraft(restoreOnInvalidNumber: false)
        }
    }

    private func commitDraft(restoreOnInvalidNumber: Bool) {
        pendingCommitTask?.cancel()
        pendingCommitTask = nil
        guard didSyncDraft else { return }

        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
        let existingValue = updated.propertyValues[schema.id]

        switch schema.type {
        case .text:
            let existing: String
            if case .text(let val) = existingValue { existing = val } else { existing = "" }
            guard textDraft != existing else { return }
            if textDraft.isEmpty {
                updated.propertyValues.removeValue(forKey: schema.id)
            } else {
                updated.propertyValues[schema.id] = .text(textDraft)
            }
            store.saveItem(updated)

        case .number:
            let existing: Double?
            if case .number(let num) = existingValue { existing = num } else { existing = nil }
            let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                guard existing != nil else { return }
                updated.propertyValues.removeValue(forKey: schema.id)
                store.saveItem(updated)
            } else if let num = Double(trimmed) {
                guard existing != num else { return }
                updated.propertyValues[schema.id] = .number(num)
                store.saveItem(updated)
            } else if restoreOnInvalidNumber {
                syncDraft()
            }

        case .url:
            let existing: String
            if case .url(let val) = existingValue { existing = val } else { existing = "" }
            let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != existing else { return }
            if trimmed.isEmpty {
                updated.propertyValues.removeValue(forKey: schema.id)
            } else {
                updated.propertyValues[schema.id] = .url(trimmed)
            }
            store.saveItem(updated)

        default:
            break
        }
    }
}
