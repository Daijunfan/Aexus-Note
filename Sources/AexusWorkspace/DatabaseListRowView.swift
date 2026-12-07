import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

internal struct DatabaseListRowView: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem; let database: WorkspaceDatabase?; let column: KanbanColumn?
    let showDatabaseBadge: Bool; let hideStagePill: Bool; let hideLinkedNoteBadge: Bool
    let linkedNoteTitle: String?; let compact: Bool; let accentColor: Color; let isSelected: Bool; let isEditingTitle: Bool
    @Binding var editingTitleDraft: String
    let editingFocusToken: Int; let isSubtasksExpanded: Bool; let subtaskFocusToken: Int
    let onSelectRow: () -> Void; let onTitleTap: () -> Void; let onBlurInlineTitle: () -> Void
    let onCommitInlineTitle: () -> Void; let onCancelInlineTitle: () -> Void; let onToggleComplete: () -> Void
    let onInspect: () -> Void; let onToggleFlag: () -> Void; let onChangePriority: (TaskPriority) -> Void
    let onSetDueDate: (Date?) -> Void; let onUpdateDueDateAndTime: (Date?, Bool) -> Void; let onMoveToColumn: (UUID) -> Void
    let onToggleSubtaskDrawer: (Bool) -> Void; let onRequestSubtaskInputRefocus: () -> Void
    let onOpenDatabase: (UUID) -> Void; let onOpenLinkedNote: (UUID) -> Void; let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringRow = false; @State private var isHoveringCheckbox = false; @State private var isHoveringSubtaskAddPlus = false
    @State private var isHoveringExtraTags = false; @State private var isSubtaskInputFocused = false; @State private var newSubtaskDraft = ""; @State private var isDatePopoverOpen = false

    private var effectiveIsCompleted: Bool { item.isCompleted }
    private var isOverdue: Bool { !effectiveIsCompleted && item.isOverdue() }
    private var checkboxDiameter: CGFloat { compact ? WorkspaceDesignTokens.compactCheckboxSize : WorkspaceDesignTokens.checkboxSize }
    private var checkboxStrokeColor: Color { (effectiveIsCompleted || isHoveringCheckbox) ? accentColor : (item.priority == .high ? item.priority.swiftUIColor : Color.secondary.opacity(0.50)) }
    private var shouldShowStagePill: Bool { !hideStagePill && column != nil && (database?.columns.count ?? 0) > 1 }
    private var shouldShowLinkedNotePill: Bool { item.linkedNoteId != nil && !hideLinkedNoteBadge }
    private var hasMetadataRow: Bool { item.dueDate != nil || !item.subtasks.isEmpty || shouldShowStagePill || (showDatabaseBadge && database != nil) || shouldShowLinkedNotePill || (!compact && !item.tags.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: compact ? 9 : 12) {
                checkboxButton
                VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                    titleRow
                    if !compact {
                        let notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !notes.isEmpty { Text(notes).font(WorkspaceDesignTokens.bodySecondaryFont()).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    if hasMetadataRow { metadataStrip }
                }.frame(maxWidth: .infinity, alignment: .leading)
                hoverActionStrip
            }
            .padding(.horizontal, compact ? 10 : 18).padding(.vertical, compact ? 7 : 9)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { onSelectRow() })
            if isSubtasksExpanded {
                inlineSubtasksDrawer.padding(.leading, compact ? 35 : 48).padding(.trailing, compact ? 10 : 18).padding(.bottom, 9)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(isSelected ? WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor) : (isHoveringRow ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
        .animation(.easeOut(duration: 0.14), value: isHoveringRow).animation(.easeOut(duration: 0.14), value: isSelected)
        .onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringRow = h } }
        .contextMenu { rowContextMenu() }
    }

    private var checkboxButton: some View {
        Button(action: onToggleComplete) {
            ZStack {
                Circle().strokeBorder(checkboxStrokeColor, lineWidth: 1.65).frame(width: checkboxDiameter, height: checkboxDiameter)
                if isHoveringCheckbox && !effectiveIsCompleted { Circle().fill(accentColor.opacity(0.12)).frame(width: checkboxDiameter, height: checkboxDiameter) }
                if effectiveIsCompleted {
                    Circle().fill(accentColor).frame(width: checkboxDiameter, height: checkboxDiameter).transition(.scale(scale: 0.72).combined(with: .opacity))
                    Image(systemName: "checkmark").font(.system(size: compact ? 9 : 10, weight: .bold)).foregroundStyle(.white).transition(.scale(scale: 0.45).combined(with: .opacity))
                }
            }.frame(width: checkboxDiameter, height: checkboxDiameter).contentShape(Circle().inset(by: -5))
        }
        .buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringCheckbox = h } }
        .padding(.top, 2).help(effectiveIsCompleted ? L10n.t("标记为未完成", "Mark as incomplete") : L10n.t("标记为已完成", "Mark as completed"))
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if item.priority != .none {
                Text(item.priority.badgeText).font(.system(size: compact ? 12.5 : 13.5, weight: .bold))
                    .foregroundStyle(resolvedAdaptiveTint(hex: item.priority.colorHex, colorScheme: colorScheme))
            }
            if isEditingTitle {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $editingTitleDraft, placeholder: L10n.t("项目标题", "Item title"),
                    font: .systemFont(ofSize: compact ? WorkspaceDesignTokens.compactRowTitle : WorkspaceDesignTokens.rowTitle, weight: .medium),
                    focusToken: editingFocusToken, onFocusChange: { if !$0 { onBlurInlineTitle() } }, onCancel: onCancelInlineTitle, onSubmit: onCommitInlineTitle
                ).frame(height: compact ? 19 : 21).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(WorkspaceDesignTokens.cardBackground(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(accentColor.opacity(0.6), lineWidth: 1))
                #else
                TextField(L10n.t("项目标题", "Item title"), text: $editingTitleDraft).textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium)).onSubmit(onCommitInlineTitle)
                #endif
            } else {
                Text(item.title).font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium))
                    .foregroundStyle(effectiveIsCompleted ? .secondary : .primary).strikethrough(effectiveIsCompleted, color: .secondary)
                    .lineLimit(compact ? 1 : 2).contentShape(Rectangle()).workspacePointingHand().onTapGesture(perform: onTitleTap)
            }
        }
    }

    private var hoverActionStrip: some View {
        let show = isHoveringRow || isSelected
        return HStack(spacing: 3) {
            if item.isFlagged || show {
                RowHoverIconButton(icon: item.isFlagged ? "flag.fill" : "flag", tint: item.isFlagged ? Color(wsHex: "#FF9500") : .secondary,
                    compact: compact, helpText: item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗项目", "Flag item"), action: onToggleFlag)
            }
            if show && !compact {
                RowHoverIconButton(icon: "checklist", tint: isSubtasksExpanded ? accentColor : .secondary, compact: compact,
                    helpText: L10n.t("添加或展开子任务", "Add or toggle subtasks"), action: { onToggleSubtaskDrawer(true) })
            }
            if show {
                RowHoverIconButton(icon: "info.circle", tint: .secondary, compact: compact, helpText: L10n.t("查看详情", "Inspect details"), action: onInspect)
                RowHoverIconButton(icon: "trash", tint: .secondary, destructiveHover: true, compact: compact, helpText: L10n.t("删除项目 (⌫)", "Delete item (⌫)"), action: onDelete)
            }
        }.animation(.easeOut(duration: 0.14), value: show)
    }

    private var metadataStrip: some View {
        let h: CGFloat = compact ? 22 : WorkspaceDesignTokens.pillHeight; let isDark = colorScheme == .dark
        let blue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme); let overdue = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme); let completed = WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme)
        return HStack(spacing: 6) {
            if let dueDate = item.dueDate {
                RowInteractiveMenuPill(
                    isPresented: $isDatePopoverOpen, foreground: isOverdue ? overdue : .secondary,
                    fill: isOverdue ? overdue.opacity(isDark ? 0.18 : 0.11) : WorkspaceDesignTokens.chipFill(colorScheme),
                    hoverFill: isOverdue ? overdue.opacity(isDark ? 0.26 : 0.18) : WorkspaceDesignTokens.hoverFill(colorScheme),
                    strokeColor: isOverdue ? overdue.opacity(isDark ? 0.30 : 0.18) : .clear, height: h,
                    helpText: L10n.t("更改截止日期", "Change due date"), minMenuWidth: 268, maxMenuWidth: 268, maxMenuHeight: 540
                ) { isOpen in
                    HStack(spacing: 4) {
                        Image(systemName: item.hasTime ? "clock" : "calendar").font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)).font(WorkspaceDesignTokens.pillBadgeFont(weight: isOverdue ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceCustomDatePopover(
                        dueDate: Binding(get: { item.dueDate }, set: { onUpdateDueDateAndTime($0, $0 != nil ? item.hasTime : false) }),
                        hasTime: Binding(get: { item.hasTime }, set: { applyHasTimeToggle($0) }),
                        allowsTimeSelection: true, showsClearOption: true, accentColor: accentColor,
                        onDateAndTimeChange: { onUpdateDueDateAndTime($0, ($0 != nil) ? $1 : false) }, onDismiss: dismiss
                    )
                }
            }
            if !item.subtasks.isEmpty {
                let allDone = item.completedSubtaskCount == item.subtasks.count
                RowInteractiveButtonPill(
                    foreground: allDone ? completed : (isSubtasksExpanded ? accentColor : .secondary),
                    fill: allDone ? completed.opacity(isDark ? 0.18 : 0.12) : (isSubtasksExpanded ? accentColor.opacity(isDark ? 0.20 : 0.13) : WorkspaceDesignTokens.chipFill(colorScheme)),
                    hoverFill: allDone ? completed.opacity(isDark ? 0.25 : 0.19) : WorkspaceDesignTokens.hoverFill(colorScheme),
                    height: h, helpText: isSubtasksExpanded ? L10n.t("收起子任务", "Hide subtasks") : L10n.t("展开子任务", "Show subtasks"), action: { onToggleSubtaskDrawer(false) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist").font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text("\(item.completedSubtaskCount)/\(item.subtasks.count)").font(WorkspaceDesignTokens.pillBadgeFont()).monospacedDigit()
                        Image(systemName: isSubtasksExpanded ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold)).opacity(0.75)
                    }
                }
            }
            if shouldShowStagePill, let column, let db = database {
                let colColor = resolvedAdaptiveTint(hex: column.colorHex, colorScheme: colorScheme)
                RowInteractiveMenuPill(foreground: colColor, fill: colColor.opacity(isDark ? 0.17 : 0.11), hoverFill: colColor.opacity(isDark ? 0.25 : 0.20),
                    strokeColor: colColor.opacity(isDark ? 0.26 : 0.14), height: h, helpText: L10n.t("切换阶段", "Switch stage"), minMenuWidth: 188, maxMenuWidth: 256) { isOpen in
                    HStack(spacing: 4.5) {
                        Circle().fill(colColor).frame(width: 6.5, height: 6.5)
                        Text(column.localizedDisplayName).font(WorkspaceDesignTokens.pillBadgeFont()).lineLimit(1).workspacePillMaxWidth(108)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("切换阶段", "Switch Stage"))
                    ForEach(db.sortedColumns) { targetCol in
                        WorkspaceDropdownRow(title: targetCol.localizedDisplayName, dotColor: resolvedAdaptiveTint(hex: targetCol.colorHex, colorScheme: colorScheme),
                            trailingBadge: targetCol.isCompletedStage ? L10n.t("完成", "Done") : nil, trailingBadgeColor: completed,
                            isSelected: targetCol.id == item.columnId, accentColor: accentColor) { dismiss(); onMoveToColumn(targetCol.id) }
                    }
                }
            }
            if showDatabaseBadge, let database {
                tintedBadgePill(tint: resolvedAdaptiveTint(hex: database.colorHex, colorScheme: colorScheme), icon: database.icon, title: database.title, maxW: 128, height: h, help: L10n.t("打开「\(database.title)」", "Open \(database.title)")) { onOpenDatabase(database.id) }
            }
            if shouldShowLinkedNotePill, let noteId = item.linkedNoteId {
                let trimmed = (linkedNoteTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                tintedBadgePill(tint: blue, icon: "doc.text", title: trimmed.isEmpty ? L10n.t("笔记", "Note") : trimmed, maxW: 130, height: h,
                    help: trimmed.isEmpty ? L10n.t("打开关联笔记", "Open linked note") : L10n.t("打开笔记：\(trimmed)", "Open note: \(trimmed)")) { onOpenLinkedNote(noteId) }
            }
            if !compact && !item.tags.isEmpty { tagsPillCluster(pillHeight: h) }
        }.padding(.top, 1)
    }

    private func tintedBadgePill(tint: Color, icon: String, title: String, maxW: CGFloat, height: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        let isDark = colorScheme == .dark
        return RowInteractiveButtonPill(foreground: tint, fill: tint.opacity(isDark ? 0.18 : 0.11), hoverFill: tint.opacity(isDark ? 0.26 : 0.19),
            strokeColor: tint.opacity(isDark ? 0.28 : 0.14), height: height, helpText: help, action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                Text(title).font(WorkspaceDesignTokens.pillBadgeFont()).lineLimit(1).workspacePillMaxWidth(maxW)
            }
        }
    }

    private func applyHasTimeToggle(_ enabled: Bool) {
        let cal = Calendar.current
        if enabled {
            let base = item.dueDate ?? cal.startOfDay(for: Date()); let comps = cal.dateComponents([.hour, .minute], from: base); let timed: Date
            if (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0 { timed = base }
            else if cal.isDate(base, inSameDayAs: Date()) { timed = cal.date(bySettingHour: min(max(cal.component(.hour, from: Date()) + 1, 9), 23), minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base }
            else { timed = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base }
            onUpdateDueDateAndTime(timed, true)
        } else { onUpdateDueDateAndTime(item.dueDate.map { cal.startOfDay(for: $0) }, false) }
    }

    private func tagsPillCluster(pillHeight: CGFloat) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(item.tags.prefix(2)), id: \.self) { tag in
                Text("#\(tag)").font(.system(size: 11)).foregroundStyle(Color.secondary.opacity(colorScheme == .dark ? 0.86 : 0.78))
                    .lineLimit(1).padding(.horizontal, 6.5).frame(height: pillHeight - 2)
                    .overlay(Capsule().strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
            }
            if item.tags.count > 2 {
                let hidden = item.tags.dropFirst(2).map { "#\($0)" }.joined(separator: ", ")
                Button(action: onInspect) {
                    Text("+\(item.tags.count - 2)").font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(isHoveringExtraTags ? .primary : .secondary).padding(.horizontal, 6).frame(height: pillHeight - 2)
                        .background(isHoveringExtraTags ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule())
                        .overlay(Capsule().strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)).contentShape(Capsule())
                }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringExtraTags = h } }
                    .help(L10n.t("更多标签：\(hidden)", "More tags: \(hidden)"))
            }
        }
    }

    private var inlineSubtasksDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(item.subtasks.sorted { $0.sortOrder < $1.sortOrder }) { subtask in
                InlineSubtaskItemRow(subtask: subtask, accentColor: accentColor,
                    onToggle: { blurKeyWindow(); withAnimation(WorkspaceDesignTokens.microSpring) { store.toggleSubtask(itemId: item.id, subtaskId: subtask.id) } },
                    onRename: { store.updateSubtaskTitle(itemId: item.id, subtaskId: subtask.id, title: $0) },
                    onDelete: { blurKeyWindow(); withAnimation(WorkspaceDesignTokens.microSpring) { store.deleteSubtask(itemId: item.id, subtaskId: subtask.id) } }
                )
            }
            HStack(spacing: 7) {
                Button(action: submitInlineSubtask) {
                    ZStack {
                        Circle().fill(isHoveringSubtaskAddPlus ? accentColor.opacity(0.14) : .clear).frame(width: 22, height: 22)
                        Image(systemName: "plus.circle.fill").font(.system(size: 14, weight: .medium)).foregroundStyle(accentColor).scaleEffect(isHoveringSubtaskAddPlus ? 1.08 : 1.0)
                    }.contentShape(Circle())
                }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringSubtaskAddPlus = h } }.help(L10n.t("添加子任务", "Add subtask"))
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $newSubtaskDraft, placeholder: L10n.t("添加子任务…", "Add subtask…"),
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular), focusToken: subtaskFocusToken,
                    onFocusChange: { isSubtaskInputFocused = $0 },
                    onCancel: { if !newSubtaskDraft.isEmpty { newSubtaskDraft = "" } else { onToggleSubtaskDrawer(false) } }, onSubmit: submitInlineSubtask
                ).frame(height: 19)
                #else
                TextField(L10n.t("添加子任务…", "Add subtask…"), text: $newSubtaskDraft).textFieldStyle(.plain).font(WorkspaceDesignTokens.bodySecondaryFont()).onSubmit(submitInlineSubtask)
                #endif
            }
            .padding(.horizontal, 8).padding(.vertical, 5).background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(isSubtaskInputFocused ? accentColor.opacity(0.55) : .clear, lineWidth: 1))
        }
        .padding(7).background(WorkspaceDesignTokens.panelBackground(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(WorkspaceDesignTokens.hairline(colorScheme), lineWidth: 1))
    }

    private func blurKeyWindow() {
        #if canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    private func submitInlineSubtask() {
        let trimmed = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { onRequestSubtaskInputRefocus(); return }
        withAnimation(WorkspaceDesignTokens.microSpring) { store.addSubtask(itemId: item.id, title: trimmed) }
        newSubtaskDraft = ""; onRequestSubtaskInputRefocus()
    }

    @ViewBuilder
    private func rowContextMenu() -> some View {
        Button(action: onInspect) { Label(L10n.t("打开详情", "Open Details"), systemImage: "info.circle") }
        if !compact { Button(action: onTitleTap) { Label(L10n.t("行内重命名", "Rename Inline"), systemImage: "pencil") } }
        Button(action: onToggleComplete) {
            Label(effectiveIsCompleted ? L10n.t("标记为未完成", "Mark as Incomplete") : L10n.t("标记为已完成", "Mark as Completed"), systemImage: effectiveIsCompleted ? "circle" : "checkmark.circle")
        }
        Button(action: onToggleFlag) { Label(item.isFlagged ? L10n.t("取消标旗", "Unflag") : L10n.t("标旗", "Flag"), systemImage: item.isFlagged ? "flag.slash" : "flag") }
        Button { onToggleSubtaskDrawer(true) } label: { Label(L10n.t("子任务", "Subtasks"), systemImage: "checklist") }
        Menu(L10n.t("优先级", "Priority")) {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button { onChangePriority(level) } label: { if item.priority == level { Label(level.localizedDisplayName, systemImage: "checkmark") } else { Text(level.localizedDisplayName) } }
            }
        }
        Menu(L10n.t("截止日期", "Due Date")) {
            Button(L10n.t("今天", "Today")) { onSetDueDate(Self.resolvedPresetDueDate(daysOffset: 0, for: item)) }
            Button(L10n.t("明天", "Tomorrow")) { onSetDueDate(Self.resolvedPresetDueDate(daysOffset: 1, for: item)) }
            Button(L10n.t("下周", "Next Week")) { onSetDueDate(Self.resolvedPresetDueDate(daysOffset: 7, for: item)) }
            if item.dueDate != nil { Divider(); Button(L10n.t("清除截止日期", "Clear Due Date")) { onSetDueDate(nil) } }
        }
        if let db = database, !db.sortedColumns.isEmpty {
            Menu(L10n.t("移动至阶段", "Move to Stage")) {
                ForEach(db.sortedColumns) { col in
                    Button { onMoveToColumn(col.id) } label: { if col.id == item.columnId { Label(col.localizedDisplayName, systemImage: "checkmark") } else { Text(col.localizedDisplayName) } }
                }
            }
        }
        if let db = database, showDatabaseBadge { Button { onOpenDatabase(db.id) } label: { Label(L10n.t("打开「\(db.title)」", "Open \(db.title)"), systemImage: db.icon) } }
        if let noteId = item.linkedNoteId { Divider(); Button { onOpenLinkedNote(noteId) } label: { Label(L10n.t("打开关联笔记", "Open Linked Note"), systemImage: "doc.text") } }
        Divider(); Button(role: .destructive, action: onDelete) { Label(L10n.t("删除", "Delete"), systemImage: "trash") }
    }

    private static func resolvedPresetDueDate(daysOffset: Int, for item: WorkspaceItem, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: now)
        guard let targetDay = daysOffset == 0 ? start : calendar.date(byAdding: .day, value: daysOffset, to: start) else { return nil }
        guard item.hasTime, let existingDue = item.dueDate else { return targetDay }
        let c = calendar.dateComponents([.hour, .minute, .second], from: existingDue)
        return calendar.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: c.second ?? 0, of: targetDay) ?? targetDay
    }
}

private struct InlineSubtaskItemRow: View {
    let subtask: TaskSubtask; let accentColor: Color; let onToggle: () -> Void; let onRename: (String) -> Void; let onDelete: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringRow = false; @State private var isHoveringCheck = false; @State private var isHoveringDelete = false
    @State private var isEditing = false; @State private var titleDraft = ""; @State private var focusToken = 0

    var body: some View {
        let showDelete = isHoveringRow || isHoveringDelete || isEditing
        HStack(spacing: 7) {
            Button(action: onToggle) {
                ZStack {
                    Circle().fill(isHoveringCheck ? accentColor.opacity(0.13) : .clear).frame(width: 20, height: 20)
                    Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 14, weight: .medium))
                        .foregroundStyle(subtask.isCompleted ? WorkspaceDesignTokens.completedColor : (isHoveringCheck ? accentColor : .secondary)).scaleEffect(isHoveringCheck ? 1.07 : 1.0)
                }.contentShape(Circle())
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringCheck = h } }
            if isEditing {
                #if canImport(AppKit)
                WorkspaceCommitTextField(text: $titleDraft, placeholder: L10n.t("子任务标题", "Subtask title"),
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular), focusToken: focusToken,
                    onFocusChange: { if !$0 { commitRename() } }, onCancel: { isEditing = false; titleDraft = subtask.title }, onSubmit: commitRename).frame(height: 18)
                #else
                TextField(L10n.t("子任务标题", "Subtask title"), text: $titleDraft).textFieldStyle(.plain).font(WorkspaceDesignTokens.bodySecondaryFont()).onSubmit(commitRename)
                #endif
            } else {
                Text(subtask.title).font(WorkspaceDesignTokens.bodySecondaryFont()).foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                    .strikethrough(subtask.isCompleted, color: .secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).workspacePointingHand().onTapGesture { titleDraft = subtask.title; isEditing = true; focusToken &+= 1 }
            }
            Button(action: onDelete) {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isHoveringDelete ? WorkspaceDesignTokens.overdueColor : .secondary).frame(width: 20, height: 20)
                    .background(isHoveringDelete ? WorkspaceDesignTokens.overdueColor.opacity(0.14) : WorkspaceDesignTokens.hoverFill(colorScheme), in: Circle())
                    .scaleEffect(isHoveringDelete ? 1.06 : 1.0).contentShape(Circle())
            }.buttonStyle(.plain).workspacePointingHand(showDelete).opacity(showDelete ? 1 : 0).allowsHitTesting(showDelete)
                .onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringDelete = h } }.help(L10n.t("删除子任务", "Delete subtask"))
        }
        .padding(.horizontal, 8).padding(.vertical, 4).background(isHoveringRow ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .animation(.easeOut(duration: 0.14), value: isHoveringRow).onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringRow = h } }
    }

    private func commitRename() {
        guard isEditing else { return }; isEditing = false
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != subtask.title { onRename(trimmed) }
    }
}

private struct RowHoverIconButton: View {
    let icon: String; let tint: Color; var destructiveHover = false; let compact: Bool; let helpText: String; let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme; @State private var isHovering = false
    var body: some View {
        let size: CGFloat = compact ? 22 : 26
        Button(action: action) {
            Image(systemName: icon).font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(isHovering ? (destructiveHover ? WorkspaceDesignTokens.overdueColor : .primary) : tint)
                .scaleEffect(isHovering ? 1.05 : 1.0).frame(width: size, height: size)
                .background(isHovering ? (destructiveHover ? WorkspaceDesignTokens.overdueColor.opacity(0.12) : WorkspaceDesignTokens.hoverFill(colorScheme)) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }.help(helpText)
    }
}

private struct RowInteractiveMenuPill<LabelContent: View, MenuItems: View>: View {
    var isPresented: Binding<Bool>? = nil; let foreground: Color; let fill: Color; let hoverFill: Color; var strokeColor: Color = .clear
    let height: CGFloat; let helpText: String; var minMenuWidth: CGFloat = 180; var maxMenuWidth: CGFloat = 260; var maxMenuHeight: CGFloat = 340
    @ViewBuilder let label: (_ isOpen: Bool) -> LabelContent; @ViewBuilder let menuItems: (_ dismiss: @escaping () -> Void) -> MenuItems
    @State private var internalPresented = false; @State private var isHovering = false
    var body: some View {
        WorkspacePopoverDropdown(isPresented: isPresented ?? $internalPresented, arrowEdge: .bottom, minMenuWidth: minMenuWidth, maxMenuWidth: maxMenuWidth, maxMenuHeight: maxMenuHeight) { isOpen in
            label(isOpen).foregroundStyle(foreground).padding(.horizontal, 8).frame(height: height)
                .background((isHovering || isOpen) ? hoverFill : fill, in: Capsule())
                .overlay(Capsule().strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)).contentShape(Capsule())
                .onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }
        } content: { menuItems($0) }.help(helpText)
    }
}

private struct RowInteractiveButtonPill<Content: View>: View {
    let foreground: Color; let fill: Color; let hoverFill: Color; var strokeColor: Color = .clear
    let height: CGFloat; let helpText: String; let action: () -> Void; @ViewBuilder let content: () -> Content
    @State private var isHovering = false
    var body: some View {
        Button(action: action) {
            content().foregroundStyle(foreground).padding(.horizontal, 8).frame(height: height)
                .background(isHovering ? hoverFill : fill, in: Capsule())
                .overlay(Capsule().strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)).contentShape(Capsule())
        }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }.help(helpText)
    }
}
