import SwiftUI
import AexusCore

/// Sheet for creating or editing a Smart Folder with SF Symbol selection, Match All/Any logic,
/// and dynamic rules covering every `SmartFolderRule` case.
public struct SmartFolderEditorSheet: View {
    public let existingFolder: SmartFolder?
    public let allFolders: [Folder]
    public let availableTags: [String]
    public let onSave: (SmartFolder) -> Void
    public let onCancel: () -> Void

    @State private var name: String
    @State private var selectedIcon: String
    @State private var matchMode: SmartMatchMode
    @State private var rows: [EditableRuleRow]
    @State private var showIconPicker: Bool = false

    private static let goldenAccent = Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)

    private static let symbolChoices: [String] = [
        "gearshape.fill", "tag.fill", "checklist", "pin.fill",
        "lock.fill", "paperclip", "link", "star.fill",
        "flame.fill", "bolt.fill", "sparkles", "bookmark.fill",
        "calendar", "clock.fill", "doc.text.fill", "folder.fill",
        "briefcase.fill", "lightbulb.fill", "hammer.fill", "tray.full.fill",
        "magnifyingglass", "heart.fill", "flag.fill", "graduationcap.fill"
    ]

    public init(
        existingFolder: SmartFolder?,
        allFolders: [Folder],
        availableTags: [String],
        onSave: @escaping (SmartFolder) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingFolder = existingFolder
        self.allFolders = allFolders
        self.availableTags = availableTags
        self.onSave = onSave
        self.onCancel = onCancel

        _name = State(initialValue: existingFolder?.name ?? "")
        _selectedIcon = State(initialValue: existingFolder?.icon ?? "gearshape.fill")
        _matchMode = State(initialValue: existingFolder?.matchMode ?? .all)

        let defaultFolderId = allFolders.first?.id
        if let existing = existingFolder, !existing.rules.isEmpty {
            _rows = State(initialValue: existing.rules.map { EditableRuleRow(from: $0, fallbackFolderId: defaultFolderId) })
        } else {
            let initialTag = availableTags.first ?? ""
            _rows = State(initialValue: [EditableRuleRow(kind: .tag, tagValue: initialTag, folderId: defaultFolderId)])
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()
            contentSection
            Divider()
            footerSection
        }
        .frame(width: 580)
        .frame(minHeight: 450, maxHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existingFolder == nil ? "New Smart Folder" : "Edit Smart Folder")
                .font(.headline)

            HStack(spacing: 12) {
                Button {
                    showIconPicker.toggle()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Self.goldenAccent.opacity(0.16))
                            .frame(width: 40, height: 40)
                        Image(systemName: selectedIcon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Self.goldenAccent)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Self.goldenAccent.opacity(0.45), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Choose Smart Folder Icon")
                .popover(isPresented: $showIconPicker, arrowEdge: .bottom) {
                    iconPickerPopover
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Name")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Smart Folder Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(18)
    }

    private var iconPickerPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose Icon")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 8), count: 6), spacing: 8) {
                ForEach(Self.symbolChoices, id: \.self) { symbol in
                    Button {
                        selectedIcon = symbol
                        showIconPicker = false
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(selectedIcon == symbol ? Color.black.opacity(0.88) : Self.goldenAccent)
                            .frame(width: 34, height: 34)
                            .background(
                                selectedIcon == symbol
                                    ? Self.goldenAccent
                                    : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 268)
    }

    // MARK: - Rules Content

    private var contentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Include notes matching")
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Picker("", selection: $matchMode) {
                    Text("All").tag(SmartMatchMode.all)
                    Text("Any").tag(SmartMatchMode.any)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 78)

                Text("of the following filters:")
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach($rows) { $row in
                        ruleRowView(row: $row)
                    }

                    HStack {
                        Button {
                            addRule(after: nil)
                        } label: {
                            Label("Add Filter", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Self.goldenAccent)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
            }

            summaryBanner
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
        }
    }

    private func ruleRowView(row: Binding<EditableRuleRow>) -> some View {
        HStack(spacing: 10) {
            Picker("Filter", selection: row.kind) {
                ForEach(EditableRuleKind.allCases) { kind in
                    Label(kind.displayName, systemImage: kind.iconName).tag(kind)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 170)

            ruleValueEditor(row: row)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Button {
                    removeRule(id: row.wrappedValue.id)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(rows.count > 1 ? Color.secondary : Color.secondary.opacity(0.3))
                }
                .buttonStyle(.plain)
                .disabled(rows.count <= 1)
                .help("Remove Filter")

                Button {
                    addRule(after: row.wrappedValue.id)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Self.goldenAccent)
                }
                .buttonStyle(.plain)
                .help("Add Filter Below")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func ruleValueEditor(row: Binding<EditableRuleRow>) -> some View {
        switch row.wrappedValue.kind {
        case .tag:
            HStack(spacing: 6) {
                TextField("#tag", text: row.tagValue)
                    .textFieldStyle(.roundedBorder)

                if !availableTags.isEmpty {
                    Menu {
                        ForEach(availableTags, id: \.self) { tag in
                            Button("#\(tag)") {
                                row.wrappedValue.tagValue = tag
                            }
                        }
                    } label: {
                        Image(systemName: "tag")
                            .foregroundStyle(Self.goldenAccent)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 26)
                    .help("Pick Existing Tag")
                }
            }

        case .createdWithinDays, .editedWithinDays:
            HStack(spacing: 6) {
                Text("Last")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("7", value: row.daysValue, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 58)
                Stepper("", value: row.daysValue, in: 1...3650)
                    .labelsHidden()
                Text("days")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Menu {
                    Button("Today (1 day)") { row.wrappedValue.daysValue = 1 }
                    Button("7 days") { row.wrappedValue.daysValue = 7 }
                    Button("14 days") { row.wrappedValue.daysValue = 14 }
                    Button("30 days") { row.wrappedValue.daysValue = 30 }
                    Button("90 days") { row.wrappedValue.daysValue = 90 }
                    Button("1 year (365 days)") { row.wrappedValue.daysValue = 365 }
                } label: {
                    Image(systemName: "chevron.down.circle")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 22)
            }

        case .checklist:
            Picker("", selection: row.checklistFilter) {
                Text("Any Checklist").tag(ChecklistFilter.any)
                Text("Has Unchecked Items").tag(ChecklistFilter.hasUnchecked)
                Text("All Items Checked").tag(ChecklistFilter.allChecked)
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .hasAttachments:
            Picker("", selection: row.attachmentFilter) {
                ForEach(AttachmentRuleChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .inFolder:
            if allFolders.isEmpty {
                Text("No folders available")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("", selection: Binding<UUID>(
                    get: {
                        if let current = row.wrappedValue.folderId,
                           allFolders.contains(where: { $0.id == current }) {
                            return current
                        }
                        return allFolders[0].id
                    },
                    set: { row.wrappedValue.folderId = $0 }
                )) {
                    ForEach(allFolders) { folder in
                        Label(folder.name, systemImage: folder.icon.isEmpty ? "folder" : folder.icon)
                            .tag(folder.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

        case .isPinned:
            Picker("", selection: row.boolValue) {
                Text("Is Pinned").tag(true)
                Text("Not Pinned").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .isLocked:
            Picker("", selection: row.boolValue) {
                Text("Is Locked").tag(true)
                Text("Not Locked").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .isQuickNote:
            Picker("", selection: row.boolValue) {
                Text("Is Quick Note").tag(true)
                Text("Not Quick Note").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .hasLinks:
            Picker("", selection: row.boolValue) {
                Text("Has Note or Web Links").tag(true)
                Text("No Links").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .textContains:
            TextField("Keyword or phrase…", text: row.textValue)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var summaryBanner: some View {
        let validRules = compiledRules()
        return HStack(spacing: 8) {
            Image(systemName: validRules.isEmpty ? "exclamationmark.triangle.fill" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(validRules.isEmpty ? Color.orange : Self.goldenAccent)
                .font(.system(size: 13))

            if validRules.isEmpty {
                Text("Add at least one complete filter rule (tags and text filters cannot be empty).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let joiner = matchMode == .all ? " AND " : " OR "
                Text("Matches \(matchMode == .all ? "ALL" : "ANY"): \(rows.compactMap { $0.summaryText(folders: allFolders) }.joined(separator: joiner))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Spacer()
            Button("Cancel") {
                onCancel()
            }
            .keyboardShortcut(.cancelAction)

            Button(existingFolder == nil ? "Create Smart Folder" : "Save Changes") {
                saveSmartFolder()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .tint(Self.goldenAccent)
            .disabled(!canSave)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Helpers

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compiledRules().isEmpty
    }

    private func compiledRules() -> [SmartFolderRule] {
        rows.compactMap { $0.toSmartFolderRule(fallbackFolderId: allFolders.first?.id) }
    }

    private func addRule(after id: UUID?) {
        let newRow = EditableRuleRow(
            kind: .textContains,
            tagValue: availableTags.first ?? "",
            folderId: allFolders.first?.id
        )
        if let id, let idx = rows.firstIndex(where: { $0.id == id }) {
            rows.insert(newRow, at: idx + 1)
        } else {
            rows.append(newRow)
        }
    }

    private func removeRule(id: UUID) {
        guard rows.count > 1 else { return }
        rows.removeAll { $0.id == id }
    }

    private func saveSmartFolder() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let builtRules = compiledRules()
        guard !trimmedName.isEmpty, !builtRules.isEmpty else { return }

        let now = Date()
        let folder = SmartFolder(
            id: existingFolder?.id ?? UUID(),
            name: trimmedName,
            icon: selectedIcon,
            matchMode: matchMode,
            rules: builtRules,
            createdAt: existingFolder?.createdAt ?? now,
            updatedAt: now
        )
        onSave(folder)
    }
}

// MARK: - Private Rule Editing Models

private enum EditableRuleKind: String, CaseIterable, Identifiable {
    case tag
    case createdWithinDays
    case editedWithinDays
    case checklist
    case hasAttachments
    case inFolder
    case isPinned
    case isLocked
    case isQuickNote
    case hasLinks
    case textContains

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tag: return "Tag"
        case .createdWithinDays: return "Date Created"
        case .editedWithinDays: return "Date Edited"
        case .checklist: return "Checklists"
        case .hasAttachments: return "Attachments"
        case .inFolder: return "Folder"
        case .isPinned: return "Pinned Notes"
        case .isLocked: return "Locked Notes"
        case .isQuickNote: return "Quick Notes"
        case .hasLinks: return "Links"
        case .textContains: return "Text Contains"
        }
    }

    var iconName: String {
        switch self {
        case .tag: return "number"
        case .createdWithinDays: return "calendar.badge.plus"
        case .editedWithinDays: return "clock"
        case .checklist: return "checklist"
        case .hasAttachments: return "paperclip"
        case .inFolder: return "folder"
        case .isPinned: return "pin"
        case .isLocked: return "lock"
        case .isQuickNote: return "bolt"
        case .hasLinks: return "link"
        case .textContains: return "text.magnifyingglass"
        }
    }
}

private enum AttachmentRuleChoice: String, CaseIterable, Identifiable {
    case any
    case image
    case pdf
    case audio
    case sketch
    case file

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .any: return "Any Attachment"
        case .image: return "Photos & Images"
        case .pdf: return "PDF Documents"
        case .audio: return "Audio Recordings"
        case .sketch: return "Sketches"
        case .file: return "Files"
        }
    }

    var attachmentKind: AttachmentKind? {
        switch self {
        case .any: return nil
        case .image: return .image
        case .pdf: return .pdf
        case .audio: return .audio
        case .sketch: return .sketch
        case .file: return .file
        }
    }

    init(from kind: AttachmentKind?) {
        switch kind {
        case nil: self = .any
        case .image: self = .image
        case .pdf: self = .pdf
        case .audio: self = .audio
        case .sketch: self = .sketch
        case .file: self = .file
        }
    }
}

private struct EditableRuleRow: Identifiable {
    let id: UUID
    var kind: EditableRuleKind
    var tagValue: String
    var daysValue: Int
    var checklistFilter: ChecklistFilter
    var attachmentFilter: AttachmentRuleChoice
    var folderId: UUID?
    var boolValue: Bool
    var textValue: String

    init(
        id: UUID = UUID(),
        kind: EditableRuleKind = .tag,
        tagValue: String = "",
        daysValue: Int = 7,
        checklistFilter: ChecklistFilter = .hasUnchecked,
        attachmentFilter: AttachmentRuleChoice = .any,
        folderId: UUID? = nil,
        boolValue: Bool = true,
        textValue: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.tagValue = tagValue
        self.daysValue = daysValue
        self.checklistFilter = checklistFilter
        self.attachmentFilter = attachmentFilter
        self.folderId = folderId
        self.boolValue = boolValue
        self.textValue = textValue
    }

    init(from rule: SmartFolderRule, fallbackFolderId: UUID?) {
        self.id = UUID()
        self.tagValue = ""
        self.daysValue = 7
        self.checklistFilter = .any
        self.attachmentFilter = .any
        self.folderId = fallbackFolderId
        self.boolValue = true
        self.textValue = ""

        switch rule {
        case .tag(let value):
            self.kind = .tag
            self.tagValue = value
        case .createdWithinDays(let days):
            self.kind = .createdWithinDays
            self.daysValue = max(1, days)
        case .editedWithinDays(let days):
            self.kind = .editedWithinDays
            self.daysValue = max(1, days)
        case .checklist(let filter):
            self.kind = .checklist
            self.checklistFilter = filter
        case .hasAttachments(let kind):
            self.kind = .hasAttachments
            self.attachmentFilter = AttachmentRuleChoice(from: kind)
        case .inFolder(let fid):
            self.kind = .inFolder
            self.folderId = fid
        case .isPinned(let flag):
            self.kind = .isPinned
            self.boolValue = flag
        case .isLocked(let flag):
            self.kind = .isLocked
            self.boolValue = flag
        case .isQuickNote(let flag):
            self.kind = .isQuickNote
            self.boolValue = flag
        case .hasLinks(let flag):
            self.kind = .hasLinks
            self.boolValue = flag
        case .textContains(let needle):
            self.kind = .textContains
            self.textValue = needle
        }
    }

    func toSmartFolderRule(fallbackFolderId: UUID?) -> SmartFolderRule? {
        switch kind {
        case .tag:
            let cleaned = tagValue
                .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
            guard !cleaned.isEmpty else { return nil }
            return .tag(cleaned)
        case .createdWithinDays:
            return .createdWithinDays(max(1, daysValue))
        case .editedWithinDays:
            return .editedWithinDays(max(1, daysValue))
        case .checklist:
            return .checklist(checklistFilter)
        case .hasAttachments:
            return .hasAttachments(attachmentFilter.attachmentKind)
        case .inFolder:
            guard let fid = folderId ?? fallbackFolderId else { return nil }
            return .inFolder(fid)
        case .isPinned:
            return .isPinned(boolValue)
        case .isLocked:
            return .isLocked(boolValue)
        case .isQuickNote:
            return .isQuickNote(boolValue)
        case .hasLinks:
            return .hasLinks(boolValue)
        case .textContains:
            let trimmed = textValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return .textContains(trimmed)
        }
    }

    func summaryText(folders: [Folder]) -> String? {
        guard let rule = toSmartFolderRule(fallbackFolderId: folders.first?.id) else { return nil }
        switch rule {
        case .tag(let t): return "#\(t)"
        case .createdWithinDays(let d): return "Created ≤ \(d)d"
        case .editedWithinDays(let d): return "Edited ≤ \(d)d"
        case .checklist(let f):
            switch f {
            case .any: return "Has checklist"
            case .hasUnchecked: return "Unchecked items"
            case .allChecked: return "Completed checklists"
            }
        case .hasAttachments(let k): return k.map { "Has \($0.displayName)" } ?? "Has attachments"
        case .inFolder(let fid):
            let name = folders.first(where: { $0.id == fid })?.name ?? "Folder"
            return "In \(name)"
        case .isPinned(let v): return v ? "Pinned" : "Not pinned"
        case .isLocked(let v): return v ? "Locked" : "Unlocked"
        case .isQuickNote(let v): return v ? "Quick Note" : "Regular Note"
        case .hasLinks(let v): return v ? "Has links" : "No links"
        case .textContains(let s): return "Contains \"\(s)\""
        }
    }
}
