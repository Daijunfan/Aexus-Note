import Foundation
import SwiftUI
import AppKit
import AexusCore

/// Lightweight SwiftUI popover for editing an in-page checklist task's category, due date/time, priority, and flag.
public struct InPageTaskInspectorPopover: View {
    public let categories: [TaskCategory]
    public let onCreateCategory: ((String, String, String) -> TaskCategory?)?
    public let onUpdate: (TaskMetadata) -> Void
    public let onDismiss: (() -> Void)?

    @State private var metadata: TaskMetadata
    @State private var localCategories: [TaskCategory]
    @State private var pickerDate: Date
    @State private var showDatePicker: Bool
    @State private var showCreateCategory: Bool = false
    @State private var newCategoryName: String = ""
    @State private var newCategoryColorHex: String = "#007AFF"
    @State private var newCategoryIcon: String = "folder.badge.gearshape"

    private static let presetColors: [String] = [
        "#007AFF", "#5856D6", "#AF52DE", "#FF2D55",
        "#FF3B30", "#FF9500", "#34C759", "#00C7BE"
    ]

    private static let presetIcons: [String] = [
        "folder.badge.gearshape", "sparkles", "hammer.fill", "bolt.shield.fill",
        "tray.full.fill", "bookmark.fill", "star.fill", "flag.fill"
    ]

    public init(
        initialMetadata: TaskMetadata,
        categories: [TaskCategory],
        onCreateCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onUpdate: @escaping (TaskMetadata) -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.categories = categories
        self.onCreateCategory = onCreateCategory
        self.onUpdate = onUpdate
        self.onDismiss = onDismiss
        self._metadata = State(initialValue: initialMetadata)
        self._localCategories = State(initialValue: categories)
        self._pickerDate = State(initialValue: initialMetadata.dueDate ?? Self.defaultDueDate(daysFromToday: 0))
        self._showDatePicker = State(initialValue: initialMetadata.dueDate != nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider()
            categorySection
            Divider()
            dueDateSection
            Divider()
            priorityAndFlagSection
        }
        .padding(14)
        .frame(width: 288)
        .onChange(of: categories) { _, updated in
            localCategories = updated
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Label("Task Details", systemImage: "checklist")
                .font(.subheadline.weight(.semibold))
            Spacer()
            if metadata.hasVisibleChips {
                Button("Reset") {
                    var cleared = metadata
                    cleared.categoryId = nil
                    cleared.dueDate = nil
                    cleared.hasTime = false
                    cleared.priority = .none
                    cleared.isFlagged = false
                    commit(cleared)
                    showDatePicker = false
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            if let onDismiss {
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Category Section

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Category")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if onCreateCategory != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showCreateCategory.toggle()
                        }
                    } label: {
                        Label(showCreateCategory ? "Cancel" : "New", systemImage: showCreateCategory ? "xmark" : "plus")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryPill(
                        title: "None",
                        colorHex: nil,
                        isSelected: metadata.categoryId == nil
                    ) {
                        var next = metadata
                        next.categoryId = nil
                        commit(next)
                    }

                    ForEach(localCategories) { cat in
                        categoryPill(
                            title: cat.name,
                            colorHex: cat.colorHex,
                            isSelected: metadata.categoryId == cat.id
                        ) {
                            var next = metadata
                            next.categoryId = cat.id
                            commit(next)
                        }
                    }
                }
                .padding(.vertical, 1)
            }

            if showCreateCategory, let onCreateCategory {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        TextField("Category name…", text: $newCategoryName)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .onSubmit {
                                createCategoryNow(using: onCreateCategory)
                            }
                        Button("Add") {
                            createCategoryNow(using: onCreateCategory)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.presetColors, id: \.self) { hex in
                            let color = Self.swiftUIColor(fromHex: hex)
                            Button {
                                newCategoryColorHex = hex
                            } label: {
                                Circle()
                                    .fill(color)
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: newCategoryColorHex == hex ? 2 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.presetIcons, id: \.self) { icon in
                            Button {
                                newCategoryIcon = icon
                            } label: {
                                Image(systemName: icon)
                                    .font(.caption)
                                    .frame(width: 22, height: 22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(newCategoryIcon == icon ? Color.accentColor.opacity(0.18) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    @ViewBuilder
    private func categoryPill(
        title: String,
        colorHex: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let tint: Color = colorHex.map(Self.swiftUIColor(fromHex:)) ?? .secondary
        Button(action: action) {
            HStack(spacing: 4) {
                if colorHex != nil {
                    Circle()
                        .fill(tint)
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.20) : Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? tint.opacity(0.75) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Due Date Section

    private var dueDateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Due Date")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(showDatePicker ? "Hide Calendar" : "Calendar…") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showDatePicker.toggle()
                    }
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 6) {
                quickDatePill("Today", isSelected: isDueDateMatching(daysFromToday: 0)) {
                    applyQuickDate(daysFromToday: 0)
                }
                quickDatePill("Tomorrow", isSelected: isDueDateMatching(daysFromToday: 1)) {
                    applyQuickDate(daysFromToday: 1)
                }
                quickDatePill("Next Week", isSelected: isDueDateMatching(daysFromToday: 7)) {
                    applyQuickDate(daysFromToday: 7)
                }
                if metadata.dueDate != nil {
                    Button {
                        var next = metadata
                        next.dueDate = nil
                        next.hasTime = false
                        commit(next)
                        showDatePicker = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear due date")
                }
            }

            if showDatePicker {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { metadata.dueDate ?? pickerDate },
                        set: { newDate in
                            pickerDate = newDate
                            var next = metadata
                            next.dueDate = newDate
                            commit(next)
                        }
                    ),
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
            }

            if metadata.dueDate != nil {
                HStack(spacing: 8) {
                    Toggle("Include Time", isOn: Binding(
                        get: { metadata.hasTime },
                        set: { enabled in
                            var next = metadata
                            next.hasTime = enabled
                            if enabled, let existing = next.dueDate {
                                // Ensure a sensible default time (09:00) if currently midnight
                                let cal = Calendar.current
                                let comps = cal.dateComponents([.hour, .minute], from: existing)
                                if comps.hour == 0 && comps.minute == 0,
                                   let nineAM = cal.date(bySettingHour: 9, minute: 0, second: 0, of: existing) {
                                    next.dueDate = nineAM
                                    pickerDate = nineAM
                                }
                            }
                            commit(next)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)

                    Spacer()

                    if metadata.hasTime {
                        DatePicker(
                            "",
                            selection: Binding(
                                get: { metadata.dueDate ?? pickerDate },
                                set: { newTime in
                                    pickerDate = newTime
                                    var next = metadata
                                    next.dueDate = newTime
                                    next.hasTime = true
                                    commit(next)
                                }
                            ),
                            displayedComponents: [.hourAndMinute]
                        )
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func quickDatePill(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Priority & Flagged

    private var priorityAndFlagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Priority")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        let isSelected = metadata.priority == level
                        let tint = Self.swiftUIColor(fromHex: level.colorHex)
                        Button {
                            var next = metadata
                            next.priority = level
                            commit(next)
                        } label: {
                            Text(Self.priorityLabel(level))
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? tint : .primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isSelected ? tint.opacity(0.18) : Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isSelected ? tint.opacity(0.75) : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { metadata.isFlagged },
                set: { flagged in
                    var next = metadata
                    next.isFlagged = flagged
                    commit(next)
                }
            )) {
                Label("Flagged", systemImage: metadata.isFlagged ? "flag.fill" : "flag")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(metadata.isFlagged ? Color.orange : Color.primary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: - Helpers

    private func commit(_ next: TaskMetadata) {
        metadata = next
        onUpdate(next)
    }

    private func createCategoryNow(using creator: (String, String, String) -> TaskCategory?) {
        let trimmed = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let created = creator(trimmed, newCategoryIcon, newCategoryColorHex) {
            if !localCategories.contains(where: { $0.id == created.id }) {
                localCategories.append(created)
            }
            var next = metadata
            next.categoryId = created.id
            commit(next)
            newCategoryName = ""
            showCreateCategory = false
        }
    }

    private func applyQuickDate(daysFromToday: Int) {
        let target = Self.defaultDueDate(daysFromToday: daysFromToday, preservingTimeFrom: metadata.hasTime ? metadata.dueDate : nil)
        pickerDate = target
        var next = metadata
        next.dueDate = target
        commit(next)
    }

    private func isDueDateMatching(daysFromToday: Int) -> Bool {
        guard let dueDate = metadata.dueDate else { return false }
        let cal = Calendar.current
        guard let expected = cal.date(byAdding: .day, value: daysFromToday, to: cal.startOfDay(for: Date())) else {
            return false
        }
        return cal.isDate(dueDate, inSameDayAs: expected)
    }

    private static func defaultDueDate(daysFromToday: Int, preservingTimeFrom existing: Date? = nil) -> Date {
        let cal = Calendar.current
        let baseDay = cal.date(byAdding: .day, value: daysFromToday, to: cal.startOfDay(for: Date())) ?? Date()
        if let existing {
            let comps = cal.dateComponents([.hour, .minute], from: existing)
            return cal.date(bySettingHour: comps.hour ?? 9, minute: comps.minute ?? 0, second: 0, of: baseDay) ?? baseDay
        }
        return baseDay
    }

    private static func priorityLabel(_ priority: TaskPriority) -> String {
        switch priority {
        case .none: return "None"
        case .low: return "! Low"
        case .medium: return "!! Med"
        case .high: return "!!! High"
        }
    }

    private static func swiftUIColor(fromHex hex: String) -> Color {
        if let ns = RichNoteConverter.nsColor(fromHex: hex) {
            return Color(nsColor: ns)
        }
        return .accentColor
    }
}
