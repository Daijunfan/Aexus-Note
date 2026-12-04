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

    @ObservedObject private var l10n = AexusLocalization.shared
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
        let _ = l10n.language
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
        .environment(\.locale, l10n.effectiveLocale)
        .onChange(of: categories) { _, updated in
            localCategories = updated
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Label(L10n.t("任务详情", "Task Details"), systemImage: "checklist")
                .font(.subheadline.weight(.semibold))
            Spacer()
            if metadata.hasVisibleChips {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        var cleared = metadata
                        cleared.categoryId = nil
                        cleared.dueDate = nil
                        cleared.hasTime = false
                        cleared.priority = .none
                        cleared.isFlagged = false
                        commit(cleared)
                        showDatePicker = false
                    }
                } label: {
                    Text(L10n.t("重置", "Reset"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                .aexusPointingHand()
            }
            if let onDismiss {
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 10))
                .aexusPointingHand()
                .help(L10n.t("关闭", "Close"))
            }
        }
    }

    // MARK: - Category Section

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("分类", "Category"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if onCreateCategory != nil {
                    Button {
                        withAnimation(AexusMotion.snappySpring) {
                            showCreateCategory.toggle()
                        }
                    } label: {
                        Label(
                            showCreateCategory ? L10n.t("取消", "Cancel") : L10n.t("新建", "New"),
                            systemImage: showCreateCategory ? "xmark" : "plus"
                        )
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                    .foregroundStyle(Color.accentColor)
                    .aexusPointingHand()
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryPill(
                        title: L10n.t("无", "None"),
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
                let isNameEmpty = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        TextField(L10n.t("分类名称…", "Category name…"), text: $newCategoryName)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .onSubmit {
                                createCategoryNow(using: onCreateCategory)
                            }
                        Button {
                            createCategoryNow(using: onCreateCategory)
                        } label: {
                            Text(L10n.t("添加", "Add"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isNameEmpty ? AexusTokens.tertiaryInk : Color.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                        .fill(isNameEmpty ? AexusTokens.subtleControlFill : Color.accentColor)
                                )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs))
                        .disabled(isNameEmpty)
                        .aexusPointingHand(!isNameEmpty)
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.presetColors, id: \.self) { hex in
                            let color = Self.swiftUIColor(fromHex: hex)
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    newCategoryColorHex = hex
                                }
                            } label: {
                                Circle()
                                    .fill(color)
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: newCategoryColorHex == hex ? 2 : 0)
                                    )
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 8))
                            .aexusPointingHand()
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.presetIcons, id: \.self) { icon in
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    newCategoryIcon = icon
                                }
                            } label: {
                                Image(systemName: icon)
                                    .font(.caption)
                                    .frame(width: 22, height: 22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(newCategoryIcon == icon ? Color.accentColor.opacity(0.18) : Color.clear)
                                    )
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 5, showHoverBackground: newCategoryIcon != icon))
                            .aexusPointingHand()
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                        .fill(AexusTokens.subtleControlFill)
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
        Button {
            withAnimation(AexusMotion.snappySpring) {
                action()
            }
        } label: {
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
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.20) : AexusTokens.subtleControlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                    .strokeBorder(isSelected ? tint.opacity(0.75) : AexusTokens.hairline, lineWidth: isSelected ? 1 : 0.65)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isSelected))
        .aexusPointingHand()
    }

    // MARK: - Due Date Section

    private var dueDateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("截止日期", "Due Date"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        showDatePicker.toggle()
                    }
                } label: {
                    Text(showDatePicker ? L10n.t("收起日历", "Hide Calendar") : L10n.t("选择日期…", "Calendar…"))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                .foregroundStyle(Color.accentColor)
                .aexusPointingHand()
            }

            HStack(spacing: 6) {
                quickDatePill(L10n.t("今天", "Today"), isSelected: isDueDateMatching(daysFromToday: 0)) {
                    applyQuickDate(daysFromToday: 0)
                }
                quickDatePill(L10n.t("明天", "Tomorrow"), isSelected: isDueDateMatching(daysFromToday: 1)) {
                    applyQuickDate(daysFromToday: 1)
                }
                quickDatePill(L10n.t("下周", "Next Week"), isSelected: isDueDateMatching(daysFromToday: 7)) {
                    applyQuickDate(daysFromToday: 7)
                }
                if metadata.dueDate != nil {
                    Button {
                        withAnimation(AexusMotion.snappySpring) {
                            var next = metadata
                            next.dueDate = nil
                            next.hasTime = false
                            commit(next)
                            showDatePicker = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 8))
                    .aexusPointingHand()
                    .help(L10n.t("清除截止日期", "Clear due date"))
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
                    Toggle(L10n.t("包含时间", "Include Time"), isOn: Binding(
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
        Button {
            withAnimation(AexusMotion.snappySpring) {
                action()
            }
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : AexusTokens.subtleControlFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : AexusTokens.hairline, lineWidth: isSelected ? 1 : 0.65)
                )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isSelected))
        .aexusPointingHand()
    }

    // MARK: - Priority & Flagged

    private var priorityAndFlagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("优先级", "Priority"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        let isSelected = metadata.priority == level
                        let tint = Self.swiftUIColor(fromHex: level.colorHex)
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                var next = metadata
                                next.priority = level
                                commit(next)
                            }
                        } label: {
                            Text(Self.priorityLabel(level))
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? tint : .primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                        .fill(isSelected ? tint.opacity(0.18) : AexusTokens.subtleControlFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                        .strokeBorder(isSelected ? tint.opacity(0.75) : AexusTokens.hairline, lineWidth: isSelected ? 1 : 0.65)
                                )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isSelected))
                        .aexusPointingHand()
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
                Label(L10n.t("旗标", "Flagged"), systemImage: metadata.isFlagged ? "flag.fill" : "flag")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(metadata.isFlagged ? Color.orange : Color.primary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .aexusPointingHand()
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
        priority.localizedBadgeLabel
    }

    private static func swiftUIColor(fromHex hex: String) -> Color {
        if let ns = RichNoteConverter.nsColor(fromHex: hex) {
            return Color(nsColor: ns)
        }
        return .accentColor
    }
}
