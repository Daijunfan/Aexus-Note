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

    @State private var titleDraft: String = ""
    @State private var notesDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var newSubtaskDraft: String = ""
    @State private var didLoadInitialDrafts = false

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
                    didLoadInitialDrafts = false
                    if let refreshed = liveItem {
                        loadDrafts(from: refreshed)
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
                    .onSubmit { flushDraftsIfNeeded() }
                    .onChange(of: titleDraft) { _, newValue in
                        guard didLoadInitialDrafts, var current = liveItem, current.title != newValue else { return }
                        current.title = newValue
                        store.saveItem(current)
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
                var updated = item
                updated.isFlagged.toggle()
                store.saveItem(updated)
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
            .help("Close")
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
                        var updated = item
                        updated.priority = newPriority
                        store.saveItem(updated)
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
                                var updated = item
                                if enabled {
                                    updated.dueDate = Calendar.current.startOfDay(for: Date())
                                } else {
                                    updated.dueDate = nil
                                    updated.hasTime = false
                                }
                                store.saveItem(updated)
                            }
                        ))
                        .toggleStyle(.checkbox)

                        if item.dueDate != nil {
                            Toggle("Include Time", isOn: Binding(
                                get: { item.hasTime },
                                set: { includeTime in
                                    var updated = item
                                    updated.hasTime = includeTime
                                    store.saveItem(updated)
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
                                        var updated = item
                                        updated.dueDate = newDate
                                        store.saveItem(updated)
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
                            var updated = item
                            updated.coverColorHex = hex
                            store.saveItem(updated)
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
                        var updated = item
                        updated.coverColorHex = nil
                        store.saveItem(updated)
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
                                            var updated = item
                                            updated.tags.removeAll { $0 == tag }
                                            store.saveItem(updated)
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
                            var updated = item
                            updated.linkedNoteId = newNoteId
                            store.saveItem(updated)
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
                .onChange(of: notesDraft) { _, newValue in
                    guard didLoadInitialDrafts, var current = liveItem, current.notes != newValue else { return }
                    current.notes = newValue
                    store.saveItem(current)
                }
        }
    }

    // MARK: - Footer

    private func sheetFooter(item: WorkspaceItem) -> some View {
        HStack {
            Button(role: .destructive) {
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
        titleDraft = item.title
        notesDraft = item.notes
        didLoadInitialDrafts = true
    }

    private func flushDraftsIfNeeded() {
        guard didLoadInitialDrafts, var current = liveItem else { return }
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? current.title : titleDraft
        if current.title != resolvedTitle || current.notes != notesDraft {
            current.title = resolvedTitle
            current.notes = notesDraft
            store.saveItem(current)
        }
    }

    private func addTag(to item: WorkspaceItem) {
        let cleaned = newTagDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else { return }
        if !item.tags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            var updated = item
            updated.tags.append(cleaned)
            store.saveItem(updated)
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
                    .onChange(of: textDraft) { _, newValue in
                        let existing: String
                        if case .text(let val) = currentValue { existing = val } else { existing = "" }
                        if newValue != existing {
                            var updated = item
                            if newValue.isEmpty {
                                updated.propertyValues.removeValue(forKey: schema.id)
                            } else {
                                updated.propertyValues[schema.id] = .text(newValue)
                            }
                            store.saveItem(updated)
                        }
                    }

            case .number:
                TextField("0", text: $textDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(maxWidth: 160)
                    .onSubmit { commitNumber() }
                    .onChange(of: textDraft) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            if currentValue != nil {
                                var updated = item
                                updated.propertyValues.removeValue(forKey: schema.id)
                                store.saveItem(updated)
                            }
                        } else if let num = Double(trimmed) {
                            let existing: Double?
                            if case .number(let old) = currentValue { existing = old } else { existing = nil }
                            if existing != num {
                                var updated = item
                                updated.propertyValues[schema.id] = .number(num)
                                store.saveItem(updated)
                            }
                        }
                    }

            case .select:
                let selectedId: UUID? = {
                    if case .select(let id) = currentValue { return id }
                    return nil
                }()
                Picker(schema.name, selection: Binding<UUID?>(
                    get: { selectedId },
                    set: { nextId in
                        var updated = item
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
                                var updated = item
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
                            var updated = item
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
                                    var updated = item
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
                        var updated = item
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
                        .onChange(of: textDraft) { _, newValue in
                            let existing: String
                            if case .url(let val) = currentValue { existing = val } else { existing = "" }
                            if newValue != existing {
                                var updated = item
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                if trimmed.isEmpty {
                                    updated.propertyValues.removeValue(forKey: schema.id)
                                } else {
                                    updated.propertyValues[schema.id] = .url(trimmed)
                                }
                                store.saveItem(updated)
                            }
                        }

                    if let parsed = NotionSurfaceStyle.normalizedURL(from: textDraft) {
                        Button {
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
        .onAppear { syncDraft() }
        .onChange(of: currentValue) { _, _ in syncDraft() }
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

    private func commitNumber() {
        let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = item
        if trimmed.isEmpty {
            updated.propertyValues.removeValue(forKey: schema.id)
        } else if let num = Double(trimmed) {
            updated.propertyValues[schema.id] = .number(num)
        }
        store.saveItem(updated)
    }
}
