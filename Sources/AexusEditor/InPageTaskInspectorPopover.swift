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
    @State private var showCreateCategory = false
    @State private var newCategoryName = ""
    @State private var newCategoryColorHex = "#007AFF"
    @State private var newCategoryIcon = "folder.badge.gearshape"

    private static let presetColors = ["#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#FF3B30", "#FF9500", "#34C759", "#00C7BE"]
    private static let presetIcons = ["folder.badge.gearshape", "sparkles", "hammer.fill", "bolt.shield.fill", "tray.full.fill", "bookmark.fill", "star.fill", "flag.fill"]

    public init(
        initialMetadata: TaskMetadata, categories: [TaskCategory],
        onCreateCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onUpdate: @escaping (TaskMetadata) -> Void, onDismiss: (() -> Void)? = nil
    ) {
        self.categories = categories; self.onCreateCategory = onCreateCategory
        self.onUpdate = onUpdate; self.onDismiss = onDismiss
        self._metadata = State(initialValue: initialMetadata)
        self._localCategories = State(initialValue: categories)
        self._pickerDate = State(initialValue: initialMetadata.dueDate ?? Self.defaultDueDate(daysFromToday: 0))
        self._showDatePicker = State(initialValue: initialMetadata.dueDate != nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection; Divider(); categorySection; Divider(); dueDateSection; Divider(); priorityAndFlagSection
        }
        .padding(14).frame(width: 288)
        .environment(\.locale, AexusLocalization.shared.effectiveLocale)
        .onChange(of: categories) { _, updated in localCategories = updated }
    }

    private var headerSection: some View {
        HStack {
            Label(L10n.t("任务详情", "Task Details"), systemImage: "checklist").font(.subheadline.weight(.semibold))
            Spacer()
            if metadata.hasVisibleChips {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        mutate { $0.categoryId = nil; $0.dueDate = nil; $0.hasTime = false; $0.priority = .none; $0.isFlagged = false }
                        showDatePicker = false
                    }
                } label: {
                    Text(L10n.t("重置", "Reset")).font(.caption.weight(.medium)).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 7).padding(.vertical, 3)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand()
            }
            if let onDismiss {
                Button(action: onDismiss) { Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.tertiary) }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 10)).aexusPointingHand().help(L10n.t("关闭", "Close"))
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("分类", "Category")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if onCreateCategory != nil {
                    Button { withAnimation(AexusMotion.snappySpring) { showCreateCategory.toggle() } } label: {
                        Label(showCreateCategory ? L10n.t("取消", "Cancel") : L10n.t("新建", "New"), systemImage: showCreateCategory ? "xmark" : "plus")
                            .font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2.5)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                    .foregroundStyle(Color.accentColor).aexusPointingHand()
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    selectablePill(L10n.t("无", "None"), tint: .secondary, showDot: false, isSelected: metadata.categoryId == nil) { mutate { $0.categoryId = nil } }
                    ForEach(localCategories) { cat in
                        selectablePill(cat.name, tint: Self.swiftUIColor(fromHex: cat.colorHex), showDot: true, isSelected: metadata.categoryId == cat.id) {
                            mutate { $0.categoryId = cat.id }
                        }
                    }
                }.padding(.vertical, 1)
            }
            if showCreateCategory, let onCreateCategory {
                let isEmpty = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        TextField(L10n.t("分类名称…", "Category name…"), text: $newCategoryName)
                            .textFieldStyle(.roundedBorder).font(.caption).onSubmit { createCategoryNow(using: onCreateCategory) }
                        Button { createCategoryNow(using: onCreateCategory) } label: {
                            Text(L10n.t("添加", "Add")).font(.caption.weight(.semibold))
                                .foregroundStyle(isEmpty ? AexusTokens.tertiaryInk : Color.white)
                                .padding(.horizontal, 10).padding(.vertical, 4.5)
                                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(isEmpty ? AexusTokens.subtleControlFill : Color.accentColor))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs))
                        .disabled(isEmpty).aexusPointingHand(!isEmpty)
                    }
                    HStack(spacing: 6) {
                        ForEach(Self.presetColors, id: \.self) { hex in
                            Button { withAnimation(AexusMotion.snappySpring) { newCategoryColorHex = hex } } label: {
                                Circle().fill(Self.swiftUIColor(fromHex: hex)).frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: newCategoryColorHex == hex ? 2 : 0))
                            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 8)).aexusPointingHand()
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(Self.presetIcons, id: \.self) { icon in
                            Button { withAnimation(AexusMotion.snappySpring) { newCategoryIcon = icon } } label: {
                                Image(systemName: icon).font(.caption).frame(width: 22, height: 22)
                                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(newCategoryIcon == icon ? Color.accentColor.opacity(0.18) : Color.clear))
                            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 5, showHoverBackground: newCategoryIcon != icon)).aexusPointingHand()
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).fill(AexusTokens.subtleControlFill))
            }
        }
    }

    private var dueDateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("截止日期", "Due Date")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { withAnimation(AexusMotion.snappySpring) { showDatePicker.toggle() } } label: {
                    Text(showDatePicker ? L10n.t("收起日历", "Hide Calendar") : L10n.t("选择日期…", "Calendar…"))
                        .font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2.5)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                .foregroundStyle(Color.accentColor).aexusPointingHand()
            }
            HStack(spacing: 6) {
                ForEach([(L10n.t("今天", "Today"), 0), (L10n.t("明天", "Tomorrow"), 1), (L10n.t("下周", "Next Week"), 7)], id: \.1) { title, days in
                    selectablePill(title, tint: .accentColor, showDot: false, isSelected: isDueDateMatching(daysFromToday: days)) { applyQuickDate(daysFromToday: days) }
                }
                if metadata.dueDate != nil {
                    Button { withAnimation(AexusMotion.snappySpring) { mutate { $0.dueDate = nil; $0.hasTime = false }; showDatePicker = false } } label: {
                        Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 8))
                    .aexusPointingHand().help(L10n.t("清除截止日期", "Clear due date"))
                }
            }
            if showDatePicker {
                DatePicker("", selection: Binding(get: { metadata.dueDate ?? pickerDate }, set: { d in pickerDate = d; mutate { $0.dueDate = d } }), displayedComponents: [.date])
                    .datePickerStyle(.graphical).labelsHidden()
            }
            if metadata.dueDate != nil {
                HStack(spacing: 8) {
                    Toggle(L10n.t("包含时间", "Include Time"), isOn: Binding(get: { metadata.hasTime }, set: { enabled in
                        mutate { next in
                            next.hasTime = enabled
                            if enabled, let existing = next.dueDate {
                                let cal = Calendar.current; let c = cal.dateComponents([.hour, .minute], from: existing)
                                if c.hour == 0 && c.minute == 0, let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: existing) {
                                    next.dueDate = nine; pickerDate = nine
                                }
                            }
                        }
                    })).toggleStyle(.switch).controlSize(.mini).font(.caption)
                    Spacer()
                    if metadata.hasTime {
                        DatePicker("", selection: Binding(get: { metadata.dueDate ?? pickerDate }, set: { t in pickerDate = t; mutate { $0.dueDate = t; $0.hasTime = true } }), displayedComponents: [.hourAndMinute])
                            .labelsHidden().controlSize(.small)
                    }
                }
            }
        }
    }

    private var priorityAndFlagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("优先级", "Priority")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        selectablePill(level.localizedBadgeLabel, tint: Self.swiftUIColor(fromHex: level.colorHex), showDot: false,
                                       isSelected: metadata.priority == level, fullWidth: true, tintText: true) { mutate { $0.priority = level } }
                    }
                }
            }
            Toggle(isOn: Binding(get: { metadata.isFlagged }, set: { f in mutate { $0.isFlagged = f } })) {
                Label(L10n.t("旗标", "Flagged"), systemImage: metadata.isFlagged ? "flag.fill" : "flag")
                    .font(.caption.weight(.medium)).foregroundStyle(metadata.isFlagged ? Color.orange : Color.primary)
            }.toggleStyle(.switch).controlSize(.small).aexusPointingHand()
        }
    }

    private func selectablePill(_ title: String, tint: Color, showDot: Bool, isSelected: Bool, fullWidth: Bool = false, tintText: Bool = false, action: @escaping () -> Void) -> some View {
        Button { withAnimation(AexusMotion.snappySpring) { action() } } label: {
            HStack(spacing: 4) {
                if showDot { Circle().fill(tint).frame(width: 7, height: 7) }
                Text(title).font(.caption.weight(isSelected ? .semibold : .regular)).lineLimit(1).foregroundStyle(tintText && isSelected ? tint : .primary)
            }
            .frame(maxWidth: fullWidth ? .infinity : nil).padding(.horizontal, fullWidth ? 0 : 8.5).padding(.vertical, fullWidth ? 5 : 4)
            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(isSelected ? tint.opacity(fullWidth ? 0.18 : 0.20) : AexusTokens.subtleControlFill))
            .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(isSelected ? tint.opacity(0.75) : AexusTokens.hairline, lineWidth: isSelected ? 1 : 0.65))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isSelected)).aexusPointingHand()
    }

    private func mutate(_ transform: (inout TaskMetadata) -> Void) { var next = metadata; transform(&next); metadata = next; onUpdate(next) }

    private func createCategoryNow(using creator: (String, String, String) -> TaskCategory?) {
        let trimmed = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let created = creator(trimmed, newCategoryIcon, newCategoryColorHex) else { return }
        if !localCategories.contains(where: { $0.id == created.id }) { localCategories.append(created) }
        mutate { $0.categoryId = created.id }; newCategoryName = ""; showCreateCategory = false
    }

    private func applyQuickDate(daysFromToday: Int) {
        let target = Self.defaultDueDate(daysFromToday: daysFromToday, preservingTimeFrom: metadata.hasTime ? metadata.dueDate : nil)
        pickerDate = target; mutate { $0.dueDate = target }
    }

    private func isDueDateMatching(daysFromToday: Int) -> Bool {
        guard let due = metadata.dueDate, let exp = Calendar.current.date(byAdding: .day, value: daysFromToday, to: Calendar.current.startOfDay(for: Date())) else { return false }
        return Calendar.current.isDate(due, inSameDayAs: exp)
    }

    private static func defaultDueDate(daysFromToday: Int, preservingTimeFrom existing: Date? = nil) -> Date {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: daysFromToday, to: cal.startOfDay(for: Date())) ?? Date()
        guard let existing else { return base }
        let c = cal.dateComponents([.hour, .minute], from: existing)
        return cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: base) ?? base
    }

    private static func swiftUIColor(fromHex hex: String) -> Color {
        RichNoteConverter.nsColor(fromHex: hex).map(Color.init(nsColor:)) ?? .accentColor
    }
}
