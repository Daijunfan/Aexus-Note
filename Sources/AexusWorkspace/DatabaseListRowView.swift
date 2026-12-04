import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Database List Row View

internal struct DatabaseListRowView: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem
    let database: WorkspaceDatabase?
    let column: KanbanColumn?
    let showDatabaseBadge: Bool
    let hideStagePill: Bool
    let hideLinkedNoteBadge: Bool
    let linkedNoteTitle: String?
    let compact: Bool
    let accentColor: Color
    let isSelected: Bool
    let isEditingTitle: Bool
    @Binding var editingTitleDraft: String
    let editingFocusToken: Int
    let isSubtasksExpanded: Bool
    let subtaskFocusToken: Int

    let onSelectRow: () -> Void
    let onTitleTap: () -> Void
    let onBlurInlineTitle: () -> Void
    let onCommitInlineTitle: () -> Void
    let onCancelInlineTitle: () -> Void
    let onToggleComplete: () -> Void
    let onInspect: () -> Void
    let onToggleFlag: () -> Void
    let onChangePriority: (TaskPriority) -> Void
    let onSetDueDate: (Date?) -> Void
    let onUpdateDueDateAndTime: (Date?, Bool) -> Void
    let onMoveToColumn: (UUID) -> Void
    let onToggleSubtaskDrawer: (Bool) -> Void
    let onRequestSubtaskInputRefocus: () -> Void
    let onOpenDatabase: (UUID) -> Void
    let onOpenLinkedNote: (UUID) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHoveringRow: Bool = false
    @State private var isHoveringCheckbox: Bool = false
    @State private var isHoveringSubtaskAddPlus: Bool = false
    @State private var isHoveringExtraTags: Bool = false
    @State private var isSubtaskInputFocused: Bool = false
    @State private var newSubtaskDraft: String = ""
    @State private var isDatePopoverOpen: Bool = false

    private var effectiveIsCompleted: Bool {
        item.isCompleted
    }

    private var isOverdue: Bool {
        !effectiveIsCompleted && item.isOverdue()
    }

    private var checkboxDiameter: CGFloat {
        compact ? WorkspaceDesignTokens.compactCheckboxSize : WorkspaceDesignTokens.checkboxSize
    }

    private var checkboxStrokeColor: Color {
        if effectiveIsCompleted {
            return accentColor
        }
        if isHoveringCheckbox {
            return accentColor
        }
        if item.priority == .high {
            return item.priority.swiftUIColor
        }
        return Color.secondary.opacity(0.50)
    }

    private var shouldShowDueDatePill: Bool {
        item.dueDate != nil
    }

    private var shouldShowStagePill: Bool {
        guard !hideStagePill, column != nil else { return false }
        return (database?.columns.count ?? 0) > 1
    }

    private var shouldShowLinkedNotePill: Bool {
        item.linkedNoteId != nil && !hideLinkedNoteBadge
    }

    private var hasMetadataRow: Bool {
        shouldShowDueDatePill
            || !item.subtasks.isEmpty
            || shouldShowStagePill
            || (showDatabaseBadge && database != nil)
            || shouldShowLinkedNotePill
            || (!compact && !item.tags.isEmpty)
    }

    private var inspectTooltipText: String {
        L10n.t("查看详情", "Inspect details")
    }

    private var flagTooltipText: String {
        item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗项目", "Flag item")
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: compact ? 9 : 12) {
                // Crisp 18x18 (16x16 compact) circular checkbox with spring fill
                Button(action: onToggleComplete) {
                    ZStack {
                        Circle()
                            .strokeBorder(checkboxStrokeColor, lineWidth: 1.65)
                            .frame(width: checkboxDiameter, height: checkboxDiameter)

                        if isHoveringCheckbox && !effectiveIsCompleted {
                            Circle()
                                .fill(accentColor.opacity(0.12))
                                .frame(width: checkboxDiameter, height: checkboxDiameter)
                        }

                        if effectiveIsCompleted {
                            Circle()
                                .fill(accentColor)
                                .frame(width: checkboxDiameter, height: checkboxDiameter)
                                .transition(.scale(scale: 0.72).combined(with: .opacity))

                            Image(systemName: "checkmark")
                                .font(.system(size: compact ? 9 : 10, weight: .bold))
                                .foregroundStyle(.white)
                                .transition(.scale(scale: 0.45).combined(with: .opacity))
                        }
                    }
                    .frame(width: checkboxDiameter, height: checkboxDiameter)
                    .contentShape(Circle().inset(by: -5))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringCheckbox = hovering
                    }
                }
                .padding(.top, 2)
                .help(effectiveIsCompleted ? L10n.t("标记为未完成", "Mark as incomplete") : L10n.t("标记为已完成", "Mark as completed"))

                // Title, optional notes preview, and interactive metadata pills
                VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                    titleRow

                    if !compact {
                        let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedNotes.isEmpty {
                            Text(trimmedNotes)
                                .font(WorkspaceDesignTokens.bodySecondaryFont())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    if hasMetadataRow {
                        metadataStrip
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right-side hover / selection action buttons (26x26 crisp rounded targets)
                hoverActionStrip
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, compact ? 7 : 9)
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onSelectRow()
                    }
            )

            // Inline expandable subtasks drawer
            if isSubtasksExpanded {
                inlineSubtasksDrawer
                    .padding(.leading, compact ? 35 : 48)
                    .padding(.trailing, compact ? 10 : 18)
                    .padding(.bottom, 9)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(rowBackgroundFill)
        .animation(.easeOut(duration: 0.14), value: isHoveringRow)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHoveringRow = hovering
            }
        }
        .contextMenu {
            rowContextMenu()
        }
    }

    private var rowBackgroundFill: Color {
        if isSelected {
            return WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
        }
        if isHoveringRow {
            return WorkspaceDesignTokens.hoverFill(colorScheme)
        }
        return Color.clear
    }

    // MARK: - Title Row & Inline Editor

    @ViewBuilder
    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if item.priority != .none {
                Text(item.priority.badgeText)
                    .font(.system(size: compact ? 12.5 : 13.5, weight: .bold))
                    .foregroundStyle(resolvedAdaptiveTint(hex: item.priority.colorHex, colorScheme: colorScheme))
            }

            if isEditingTitle {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $editingTitleDraft,
                    placeholder: L10n.t("项目标题", "Item title"),
                    font: .systemFont(
                        ofSize: compact ? WorkspaceDesignTokens.compactRowTitle : WorkspaceDesignTokens.rowTitle,
                        weight: .medium
                    ),
                    focusToken: editingFocusToken,
                    onFocusChange: { focused in
                        if !focused {
                            onBlurInlineTitle()
                        }
                    },
                    onCancel: {
                        onCancelInlineTitle()
                    },
                    onSubmit: {
                        onCommitInlineTitle()
                    }
                )
                .frame(height: compact ? 19 : 21)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    WorkspaceDesignTokens.cardBackground(colorScheme),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(accentColor.opacity(0.6), lineWidth: 1)
                )
                #else
                TextField(L10n.t("项目标题", "Item title"), text: $editingTitleDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium))
                    .onSubmit { onCommitInlineTitle() }
                #endif
            } else {
                Text(item.title)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium))
                    .foregroundStyle(effectiveIsCompleted ? .secondary : .primary)
                    .strikethrough(effectiveIsCompleted, color: .secondary)
                    .lineLimit(compact ? 1 : 2)
                    .contentShape(Rectangle())
                    .workspacePointingHand()
                    .onTapGesture {
                        onTitleTap()
                    }
            }
        }
    }

    // MARK: - Hover Action Strip

    @ViewBuilder
    private var hoverActionStrip: some View {
        let showActions = isHoveringRow || isSelected
        HStack(spacing: 3) {
            if item.isFlagged || showActions {
                RowHoverIconButton(
                    icon: item.isFlagged ? "flag.fill" : "flag",
                    tint: item.isFlagged ? Color(wsHex: "#FF9500") : .secondary,
                    compact: compact,
                    helpText: flagTooltipText,
                    action: onToggleFlag
                )
            }

            if showActions && !compact {
                RowHoverIconButton(
                    icon: "checklist",
                    tint: isSubtasksExpanded ? accentColor : .secondary,
                    compact: compact,
                    helpText: L10n.t("添加或展开子任务", "Add or toggle subtasks"),
                    action: { onToggleSubtaskDrawer(true) }
                )
            }

            if showActions {
                RowHoverIconButton(
                    icon: "info.circle",
                    tint: .secondary,
                    compact: compact,
                    helpText: inspectTooltipText,
                    action: onInspect
                )

                RowHoverIconButton(
                    icon: "trash",
                    tint: .secondary,
                    destructiveHover: true,
                    compact: compact,
                    helpText: L10n.t("删除项目 (⌫)", "Delete item (⌫)"),
                    action: onDelete
                )
            }
        }
        .animation(.easeOut(duration: 0.14), value: showActions)
    }

    // MARK: - Direct 1-Click Interactive Metadata Strip

    private var metadataStrip: some View {
        let pillHeight: CGFloat = compact ? 22 : WorkspaceDesignTokens.pillHeight
        let adaptiveBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        let adaptiveOverdue = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
        let adaptiveCompleted = WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme)

        return HStack(spacing: 6) {
            // 1. Direct 1-Click Due Date Custom Popover Pill (preserves crisp Apple Red overdue styling!)
            if shouldShowDueDatePill, let dueDate = item.dueDate {
                let dueLabel = WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)
                RowInteractiveMenuPill(
                    isPresented: $isDatePopoverOpen,
                    foreground: isOverdue ? adaptiveOverdue : .secondary,
                    fill: isOverdue
                        ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.18 : 0.11)
                        : WorkspaceDesignTokens.chipFill(colorScheme),
                    hoverFill: isOverdue
                        ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.26 : 0.18)
                        : WorkspaceDesignTokens.hoverFill(colorScheme),
                    strokeColor: isOverdue ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.30 : 0.18) : .clear,
                    height: pillHeight,
                    helpText: L10n.t("更改截止日期", "Change due date"),
                    minMenuWidth: 268,
                    maxMenuWidth: 268,
                    maxMenuHeight: 540
                ) { isOpen in
                    HStack(spacing: 4) {
                        Image(systemName: item.hasTime ? "clock" : "calendar")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(dueLabel)
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: isOverdue ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceCustomDatePopover(
                        dueDate: Binding<Date?>(
                            get: { item.dueDate },
                            set: { newDate in
                                onUpdateDueDateAndTime(newDate, newDate != nil ? item.hasTime : false)
                            }
                        ),
                        hasTime: Binding<Bool>(
                            get: { item.hasTime },
                            set: { enabled in
                                let cal = Calendar.current
                                if enabled {
                                    let base = item.dueDate ?? cal.startOfDay(for: Date())
                                    let comps = cal.dateComponents([.hour, .minute], from: base)
                                    let timed: Date
                                    if (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0 {
                                        timed = base
                                    } else if cal.isDate(base, inSameDayAs: Date()) {
                                        let nextHour = min(max(cal.component(.hour, from: Date()) + 1, 9), 23)
                                        timed = cal.date(bySettingHour: nextHour, minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base
                                    } else {
                                        timed = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base
                                    }
                                    onUpdateDueDateAndTime(timed, true)
                                } else if let existing = item.dueDate {
                                    onUpdateDueDateAndTime(cal.startOfDay(for: existing), false)
                                } else {
                                    onUpdateDueDateAndTime(nil, false)
                                }
                            }
                        ),
                        allowsTimeSelection: true,
                        showsClearOption: true,
                        accentColor: accentColor,
                        onDateAndTimeChange: { newDate, newHasTime in
                            onUpdateDueDateAndTime(newDate, (newDate != nil) ? newHasTime : false)
                        },
                        onDismiss: dismiss
                    )
                }
            }

            // 2. Direct 1-Click Subtasks Disclosure Pill
            if !item.subtasks.isEmpty {
                let allDone = item.completedSubtaskCount == item.subtasks.count
                RowInteractiveButtonPill(
                    foreground: allDone
                        ? adaptiveCompleted
                        : (isSubtasksExpanded ? accentColor : .secondary),
                    fill: allDone
                        ? adaptiveCompleted.opacity(colorScheme == .dark ? 0.18 : 0.12)
                        : (isSubtasksExpanded ? accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13) : WorkspaceDesignTokens.chipFill(colorScheme)),
                    hoverFill: allDone
                        ? adaptiveCompleted.opacity(colorScheme == .dark ? 0.25 : 0.19)
                        : WorkspaceDesignTokens.hoverFill(colorScheme),
                    height: pillHeight,
                    helpText: isSubtasksExpanded ? L10n.t("收起子任务", "Hide subtasks") : L10n.t("展开子任务", "Show subtasks"),
                    action: { onToggleSubtaskDrawer(false) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text("\(item.completedSubtaskCount)/\(item.subtasks.count)")
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .monospacedDigit()
                        Image(systemName: isSubtasksExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .opacity(0.75)
                    }
                }
            }

            // 3. Direct 1-Click Stage Custom Popover Pill (renders colored stage dot + trailing chevron cleanly!)
            if shouldShowStagePill, let column, let db = database {
                let colColor = resolvedAdaptiveTint(hex: column.colorHex, colorScheme: colorScheme)
                RowInteractiveMenuPill(
                    foreground: colColor,
                    fill: colColor.opacity(colorScheme == .dark ? 0.17 : 0.11),
                    hoverFill: colColor.opacity(colorScheme == .dark ? 0.25 : 0.20),
                    strokeColor: colColor.opacity(colorScheme == .dark ? 0.26 : 0.14),
                    height: pillHeight,
                    helpText: L10n.t("切换阶段", "Switch stage"),
                    minMenuWidth: 188,
                    maxMenuWidth: 256
                ) { isOpen in
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(colColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(column.localizedDisplayName)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(108)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("切换阶段", "Switch Stage"))
                    ForEach(db.sortedColumns) { targetCol in
                        let targetTint = resolvedAdaptiveTint(hex: targetCol.colorHex, colorScheme: colorScheme)
                        WorkspaceDropdownRow(
                            title: targetCol.localizedDisplayName,
                            dotColor: targetTint,
                            trailingBadge: targetCol.isCompletedStage ? L10n.t("完成", "Done") : nil,
                            trailingBadgeColor: adaptiveCompleted,
                            isSelected: targetCol.id == item.columnId,
                            accentColor: accentColor
                        ) {
                            dismiss()
                            onMoveToColumn(targetCol.id)
                        }
                    }
                }
            }

            // 4. Clickable Contextual List Badge (only when >1 database in Smart Lists)
            if showDatabaseBadge, let database {
                let dbColor = resolvedAdaptiveTint(hex: database.colorHex, colorScheme: colorScheme)
                RowInteractiveButtonPill(
                    foreground: dbColor,
                    fill: dbColor.opacity(colorScheme == .dark ? 0.18 : 0.11),
                    hoverFill: dbColor.opacity(colorScheme == .dark ? 0.26 : 0.19),
                    strokeColor: dbColor.opacity(colorScheme == .dark ? 0.28 : 0.14),
                    height: pillHeight,
                    helpText: L10n.t("打开「\(database.title)」", "Open \(database.title)"),
                    action: { onOpenDatabase(database.id) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: database.icon)
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(database.title)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(128)
                    }
                }
            }

            // 5. Direct 1-Click Linked Note Pill (`WorkspaceDesignTokens.adaptiveAccentBlue`)
            if shouldShowLinkedNotePill, let noteId = item.linkedNoteId {
                let trimmedNoteTitle = (linkedNoteTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let notePillLabel = trimmedNoteTitle.isEmpty ? L10n.t("笔记", "Note") : trimmedNoteTitle
                RowInteractiveButtonPill(
                    foreground: adaptiveBlue,
                    fill: adaptiveBlue.opacity(colorScheme == .dark ? 0.18 : 0.11),
                    hoverFill: adaptiveBlue.opacity(colorScheme == .dark ? 0.26 : 0.19),
                    strokeColor: adaptiveBlue.opacity(colorScheme == .dark ? 0.28 : 0.14),
                    height: pillHeight,
                    helpText: trimmedNoteTitle.isEmpty ? L10n.t("打开关联笔记", "Open linked note") : L10n.t("打开笔记：\(trimmedNoteTitle)", "Open note: \(trimmedNoteTitle)"),
                    action: { onOpenLinkedNote(noteId) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(notePillLabel)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(130)
                    }
                }
            }

            // 6. Quiet `#tags` (subtle border & secondary text, capped at 2 + `+N` overflow badge)
            if !compact && !item.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(item.tags.prefix(2)), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color.secondary.opacity(colorScheme == .dark ? 0.86 : 0.78))
                            .lineLimit(1)
                            .padding(.horizontal, 6.5)
                            .frame(height: pillHeight - 2)
                            .overlay(
                                Capsule()
                                    .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
                            )
                    }

                    if item.tags.count > 2 {
                        let extraCount = item.tags.count - 2
                        let hiddenTagsSummary = item.tags.dropFirst(2).map { "#\($0)" }.joined(separator: ", ")
                        Button(action: onInspect) {
                            Text("+\(extraCount)")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(isHoveringExtraTags ? .primary : .secondary)
                                .padding(.horizontal, 6)
                                .frame(height: pillHeight - 2)
                                .background(
                                    isHoveringExtraTags
                                        ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                        : WorkspaceDesignTokens.subtleFill(colorScheme),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringExtraTags = hovering
                            }
                        }
                        .help(L10n.t("更多标签：\(hiddenTagsSummary)", "More tags: \(hiddenTagsSummary)"))
                    }
                }
            }
        }
        .padding(.top, 1)
    }

    // MARK: - Inline Expandable Subtasks Drawer

    private var inlineSubtasksDrawer: some View {
        let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }

        return VStack(alignment: .leading, spacing: 4) {
            ForEach(sortedSubtasks) { subtask in
                InlineSubtaskItemRow(
                    subtask: subtask,
                    accentColor: accentColor,
                    onToggle: {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.toggleSubtask(itemId: item.id, subtaskId: subtask.id)
                        }
                    },
                    onRename: { newTitle in
                        store.updateSubtaskTitle(itemId: item.id, subtaskId: subtask.id, title: newTitle)
                    },
                    onDelete: {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.deleteSubtask(itemId: item.id, subtaskId: subtask.id)
                        }
                    }
                )
            }

            // Rapid-fire inline "Add subtask…" composer with hover & focus feedback
            HStack(spacing: 7) {
                Button {
                    submitInlineSubtask()
                } label: {
                    ZStack {
                        Circle()
                            .fill(isHoveringSubtaskAddPlus ? accentColor.opacity(0.14) : Color.clear)
                            .frame(width: 22, height: 22)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(accentColor)
                            .scaleEffect(isHoveringSubtaskAddPlus ? 1.08 : 1.0)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringSubtaskAddPlus = hovering
                    }
                }
                .help(L10n.t("添加子任务", "Add subtask"))

                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $newSubtaskDraft,
                    placeholder: L10n.t("添加子任务…", "Add subtask…"),
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                    focusToken: subtaskFocusToken,
                    onFocusChange: { focused in
                        isSubtaskInputFocused = focused
                    },
                    onCancel: {
                        if !newSubtaskDraft.isEmpty {
                            newSubtaskDraft = ""
                        } else {
                            onToggleSubtaskDrawer(false)
                        }
                    },
                    onSubmit: {
                        submitInlineSubtask()
                    }
                )
                .frame(height: 19)
                #else
                TextField(L10n.t("添加子任务…", "Add subtask…"), text: $newSubtaskDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .onSubmit { submitInlineSubtask() }
                #endif
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                WorkspaceDesignTokens.subtleFill(colorScheme),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isSubtaskInputFocused ? accentColor.opacity(0.55) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .padding(7)
        .background(
            WorkspaceDesignTokens.panelBackground(colorScheme),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(WorkspaceDesignTokens.hairline(colorScheme), lineWidth: 1)
        )
    }

    private func submitInlineSubtask() {
        let trimmed = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onRequestSubtaskInputRefocus()
            return
        }
        withAnimation(WorkspaceDesignTokens.microSpring) {
            store.addSubtask(itemId: item.id, title: trimmed)
        }
        newSubtaskDraft = ""
        onRequestSubtaskInputRefocus()
    }

    // MARK: - Row Context Menu

    @ViewBuilder
    private func rowContextMenu() -> some View {
        Button {
            onInspect()
        } label: {
            Label(L10n.t("打开详情", "Open Details"), systemImage: "info.circle")
        }

        if !compact {
            Button {
                onTitleTap()
            } label: {
                Label(L10n.t("行内重命名", "Rename Inline"), systemImage: "pencil")
            }
        }

        Button {
            onToggleComplete()
        } label: {
            Label(
                effectiveIsCompleted ? L10n.t("标记为未完成", "Mark as Incomplete") : L10n.t("标记为已完成", "Mark as Completed"),
                systemImage: effectiveIsCompleted ? "circle" : "checkmark.circle"
            )
        }

        Button {
            onToggleFlag()
        } label: {
            Label(item.isFlagged ? L10n.t("取消标旗", "Unflag") : L10n.t("标旗", "Flag"), systemImage: item.isFlagged ? "flag.slash" : "flag")
        }

        Button {
            onToggleSubtaskDrawer(true)
        } label: {
            Label(L10n.t("子任务", "Subtasks"), systemImage: "checklist")
        }

        Menu(L10n.t("优先级", "Priority")) {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button {
                    onChangePriority(level)
                } label: {
                    if item.priority == level {
                        Label(level.localizedDisplayName, systemImage: "checkmark")
                    } else {
                        Text(level.localizedDisplayName)
                    }
                }
            }
        }

        Menu(L10n.t("截止日期", "Due Date")) {
            Button(L10n.t("今天", "Today")) {
                onSetDueDate(Self.resolvedPresetDueDate(.today, for: item))
            }
            Button(L10n.t("明天", "Tomorrow")) {
                onSetDueDate(Self.resolvedPresetDueDate(.tomorrow, for: item))
            }
            Button(L10n.t("下周", "Next Week")) {
                onSetDueDate(Self.resolvedPresetDueDate(.nextWeek, for: item))
            }
            if item.dueDate != nil {
                Divider()
                Button(L10n.t("清除截止日期", "Clear Due Date")) {
                    onSetDueDate(nil)
                }
            }
        }

        if let db = database, !db.sortedColumns.isEmpty {
            Menu(L10n.t("移动至阶段", "Move to Stage")) {
                ForEach(db.sortedColumns) { targetColumn in
                    Button {
                        onMoveToColumn(targetColumn.id)
                    } label: {
                        if targetColumn.id == item.columnId {
                            Label(targetColumn.localizedDisplayName, systemImage: "checkmark")
                        } else {
                            Text(targetColumn.localizedDisplayName)
                        }
                    }
                }
            }
        }

        if let db = database, showDatabaseBadge {
            Button {
                onOpenDatabase(db.id)
            } label: {
                Label(L10n.t("打开「\(db.title)」", "Open \(db.title)"), systemImage: db.icon)
            }
        }

        if let noteId = item.linkedNoteId {
            Divider()
            Button {
                onOpenLinkedNote(noteId)
            } label: {
                Label(L10n.t("打开关联笔记", "Open Linked Note"), systemImage: "doc.text")
            }
        }

        Divider()

        Button(role: .destructive, action: onDelete) {
            Label(L10n.t("删除", "Delete"), systemImage: "trash")
        }
    }

    private enum QuickDuePreset {
        case today
        case tomorrow
        case nextWeek

        func resolvedDate(from now: Date, calendar: Calendar) -> Date? {
            let start = calendar.startOfDay(for: now)
            switch self {
            case .today: return start
            case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: start)
            case .nextWeek: return calendar.date(byAdding: .day, value: 7, to: start)
            }
        }
    }

    private static func resolvedPresetDueDate(
        _ preset: QuickDuePreset,
        for item: WorkspaceItem,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        guard let targetDay = preset.resolvedDate(from: now, calendar: calendar) else {
            return nil
        }
        guard item.hasTime, let existingDue = item.dueDate else {
            return targetDay
        }
        let timeComps = calendar.dateComponents([.hour, .minute, .second], from: existingDue)
        return calendar.date(
            bySettingHour: timeComps.hour ?? 9,
            minute: timeComps.minute ?? 0,
            second: timeComps.second ?? 0,
            of: targetDay
        ) ?? targetDay
    }
}

// MARK: - Inline Subtask Row (Check/Uncheck, Inline Rename, Delete with Smooth Hover States)

private struct InlineSubtaskItemRow: View {
    let subtask: TaskSubtask
    let accentColor: Color
    let onToggle: () -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHoveringRow: Bool = false
    @State private var isHoveringCheck: Bool = false
    @State private var isHoveringDelete: Bool = false
    @State private var isEditing: Bool = false
    @State private var titleDraft: String = ""
    @State private var focusToken: Int = 0

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 7) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(isHoveringCheck ? accentColor.opacity(0.13) : Color.clear)
                        .frame(width: 20, height: 20)
                    Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(
                            subtask.isCompleted
                                ? WorkspaceDesignTokens.completedColor
                                : (isHoveringCheck ? accentColor : .secondary)
                        )
                        .scaleEffect(isHoveringCheck ? 1.07 : 1.0)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringCheck = hovering
                }
            }

            if isEditing {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $titleDraft,
                    placeholder: L10n.t("子任务标题", "Subtask title"),
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                    focusToken: focusToken,
                    onFocusChange: { focused in
                        if !focused {
                            commitRename()
                        }
                    },
                    onCancel: {
                        isEditing = false
                        titleDraft = subtask.title
                    },
                    onSubmit: {
                        commitRename()
                    }
                )
                .frame(height: 18)
                #else
                TextField(L10n.t("子任务标题", "Subtask title"), text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .onSubmit { commitRename() }
                #endif
            } else {
                Text(subtask.title)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                    .strikethrough(subtask.isCompleted, color: .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .workspacePointingHand()
                    .onTapGesture {
                        titleDraft = subtask.title
                        isEditing = true
                        focusToken &+= 1
                    }
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isHoveringDelete ? WorkspaceDesignTokens.overdueColor : .secondary)
                    .frame(width: 20, height: 20)
                    .background(
                        isHoveringDelete
                            ? WorkspaceDesignTokens.overdueColor.opacity(0.14)
                            : WorkspaceDesignTokens.hoverFill(colorScheme),
                        in: Circle()
                    )
                    .scaleEffect(isHoveringDelete ? 1.06 : 1.0)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand(isHoveringRow || isHoveringDelete || isEditing)
            .opacity(isHoveringRow || isHoveringDelete || isEditing ? 1.0 : 0.0)
            .allowsHitTesting(isHoveringRow || isHoveringDelete || isEditing)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringDelete = hovering
                }
            }
            .help(L10n.t("删除子任务", "Delete subtask"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isHoveringRow ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .animation(.easeOut(duration: 0.14), value: isHoveringRow)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHoveringRow = hovering
            }
        }
    }

    private func commitRename() {
        guard isEditing else { return }
        isEditing = false
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != subtask.title else { return }
        onRename(trimmed)
    }
}

// MARK: - Row Interactive Pill & Hover Button Primitives

private struct RowHoverIconButton: View {
    let icon: String
    let tint: Color
    var destructiveHover: Bool = false
    let compact: Bool
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    private var buttonSize: CGFloat {
        compact ? 22 : 26
    }

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(
                    isHovering
                        ? (destructiveHover ? WorkspaceDesignTokens.overdueColor : .primary)
                        : tint
                )
                .scaleEffect(isHovering ? 1.05 : 1.0)
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    isHovering
                        ? (destructiveHover
                            ? WorkspaceDesignTokens.overdueColor.opacity(0.12)
                            : WorkspaceDesignTokens.hoverFill(colorScheme))
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}

private struct RowInteractiveMenuPill<LabelContent: View, MenuItems: View>: View {
    var isPresented: Binding<Bool>? = nil
    let foreground: Color
    let fill: Color
    let hoverFill: Color
    var strokeColor: Color = .clear
    let height: CGFloat
    let helpText: String
    var minMenuWidth: CGFloat = 180
    var maxMenuWidth: CGFloat = 260
    var maxMenuHeight: CGFloat = 340
    @ViewBuilder let label: (_ isOpen: Bool) -> LabelContent
    @ViewBuilder let menuItems: (_ dismiss: @escaping () -> Void) -> MenuItems

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var internalPresented: Bool = false
    @State private var isHovering: Bool = false

    private var activeBinding: Binding<Bool> {
        isPresented ?? $internalPresented
    }

    var body: some View {
        let _ = l10n.language
        WorkspacePopoverDropdown(
            isPresented: activeBinding,
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: maxMenuHeight
        ) { isOpen in
            label(isOpen)
                .foregroundStyle(foreground)
                .padding(.horizontal, 8)
                .frame(height: height)
                .background((isHovering || isOpen) ? hoverFill : fill, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)
                )
                .contentShape(Capsule())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        } content: { dismiss in
            menuItems(dismiss)
        }
        .help(helpText)
    }
}

private struct RowInteractiveButtonPill<Content: View>: View {
    let foreground: Color
    let fill: Color
    let hoverFill: Color
    var strokeColor: Color = .clear
    let height: CGFloat
    let helpText: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            content()
                .foregroundStyle(foreground)
                .padding(.horizontal, 8)
                .frame(height: height)
                .background(isHovering ? hoverFill : fill, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}
