import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

fileprivate func resolvedDetailAdaptiveTint(hex: String, colorScheme: ColorScheme) -> Color {
    let normalized = hex
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        .uppercased()
    if normalized == "007AFF" {
        return WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }
    return Color(wsHex: hex)
}

/// Full Notion Page / Apple-grade Inspector Modal for viewing and editing a `WorkspaceItem` live.
public struct ItemDetailSheet: View {
    @ObservedObject public var store: WorkspaceStore
    public let itemId: UUID
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @ObservedObject private var l10n = AexusLocalization.shared

    fileprivate static let unifiedPillHeight: CGFloat = 26

    @State private var titleDraft: String = ""
    @State private var notesDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var newSubtaskDraft: String = ""
    @State private var didLoadInitialDrafts: Bool = false
    @State private var pendingDraftCommitTask: Task<Void, Never>? = nil

    @State private var titleFocusToken: Int = 0
    @State private var addTagFocusToken: Int = 0
    @State private var addSubtaskFocusToken: Int = 0
    @State private var isTitleFieldFocused: Bool = false
    @State private var isTagFieldFocused: Bool = false
    @State private var isSubtaskFieldFocused: Bool = false
    @FocusState private var isNotesFocused: Bool

    #if canImport(AppKit)
    @StateObject private var keyMonitorController = ItemDetailKeyMonitorController()
    #endif

    @State private var isHoveringComplete: Bool = false
    @State private var isHoveringFlag: Bool = false
    @State private var isHoveringClose: Bool = false
    @State private var isHoveringClearSwatch: Bool = false
    @State private var isHoveringAddTag: Bool = false
    @State private var isHoveringOpenNote: Bool = false
    @State private var isHoveringAddSubtaskPlus: Bool = false
    @State private var isHoveringAddSubtaskButton: Bool = false
    @State private var isHoveringDeleteTask: Bool = false
    @State private var isHoveringDone: Bool = false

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

    private func effectiveAccent(for database: WorkspaceDatabase?) -> Color {
        _ = database
        return WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }

    public var body: some View {
        let _ = l10n.language
        Group {
            if let item = liveItem {
                let database = store.database(for: item)
                let resolvedAccent = effectiveAccent(for: database)

                VStack(spacing: 0) {
                    if let coverHex = item.coverColorHex, !coverHex.isEmpty {
                        LinearGradient(
                            colors: [
                                Color(wsHex: coverHex).opacity(0.46),
                                Color(wsHex: coverHex).opacity(0.14)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 8)
                    }

                    sheetHeader(item: item, database: database, resolvedAccent: resolvedAccent)

                    Rectangle()
                        .fill(WorkspaceDesignTokens.hairline(colorScheme))
                        .frame(height: 1)

                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 11) {
                            corePropertiesGrid(item: item, database: database, resolvedAccent: resolvedAccent)

                            if let database, !database.properties.isEmpty {
                                Rectangle()
                                    .fill(WorkspaceDesignTokens.hairline(colorScheme))
                                    .frame(height: 1)
                                customPropertiesSection(item: item, database: database, resolvedAccent: resolvedAccent)
                            }

                            Rectangle()
                                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                                .frame(height: 1)
                            subtasksSection(item: item, resolvedAccent: resolvedAccent)

                            Rectangle()
                                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                                .frame(height: 1)
                            notesDescriptionSection(resolvedAccent: resolvedAccent)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    }

                    Rectangle()
                        .fill(WorkspaceDesignTokens.hairline(colorScheme))
                        .frame(height: 1)
                    sheetFooter(item: item, resolvedAccent: resolvedAccent)
                }
                .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
                #if canImport(AppKit)
                .background(
                    DetailSheetWindowObserverRepresentable(
                        controller: keyMonitorController,
                        onKeyDown: { event in
                            handleSheetLocalKeyDown(event)
                        }
                    )
                )
                #endif
                .onAppear {
                    loadDrafts(from: item)
                    #if canImport(AppKit)
                    keyMonitorController.update { event in
                        handleSheetLocalKeyDown(event)
                    }
                    #endif
                }
                .onChange(of: itemId) { _, _ in
                    pendingDraftCommitTask?.cancel()
                    pendingDraftCommitTask = nil
                    didLoadInitialDrafts = false
                    isTitleFieldFocused = false
                    isTagFieldFocused = false
                    isSubtaskFieldFocused = false
                    if let refreshed = liveItem {
                        loadDrafts(from: refreshed)
                    }
                }
                .onChange(of: liveItem) { _, updatedItem in
                    guard let updatedItem, didLoadInitialDrafts else { return }
                    if !isTitleFieldFocused && titleDraft != updatedItem.title {
                        pendingDraftCommitTask?.cancel()
                        pendingDraftCommitTask = nil
                        titleDraft = updatedItem.title
                    }
                    if !isNotesFocused && notesDraft != updatedItem.notes {
                        pendingDraftCommitTask?.cancel()
                        pendingDraftCommitTask = nil
                        notesDraft = updatedItem.notes
                    }
                }
                .onChange(of: isNotesFocused) { wasFocused, focused in
                    if wasFocused && !focused {
                        flushDraftsIfNeeded()
                    }
                }
                .onDisappear {
                    flushDraftsIfNeeded()
                    #if canImport(AppKit)
                    keyMonitorController.tearDown()
                    #endif
                }
            } else {
                missingItemFallback
            }
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 580, idealHeight: 740)
    }

    // MARK: - Header

    @ViewBuilder
    private func sheetHeader(
        item: WorkspaceItem,
        database: WorkspaceDatabase?,
        resolvedAccent: Color
    ) -> some View {
        let checkboxTint: Color = {
            if item.isCompleted {
                return WorkspaceDesignTokens.completedColor
            }
            if item.priority == .high {
                return item.priority.swiftUIColor
            }
            return resolvedAccent
        }()

        HStack(alignment: .center, spacing: 12) {
            // Complete toggle circle (tints red when priority == .high and incomplete)
            Button {
                flushDraftsIfNeeded()
                resignSheetTextInputFocus()
                withAnimation(WorkspaceDesignTokens.checkboxSpring) {
                    store.toggleItemCompleted(id: item.id)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(isHoveringComplete ? checkboxTint.opacity(0.13) : Color.clear)
                        .frame(width: 30, height: 30)
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(checkboxTint)
                        .scaleEffect(isHoveringComplete ? 1.05 : 1.0)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringComplete = hovering
                }
            }
            .help(item.isCompleted ? L10n.t("标记为未完成", "Mark incomplete") : L10n.t("标记为已完成", "Mark completed"))

            VStack(alignment: .leading, spacing: 2) {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $titleDraft,
                    placeholder: L10n.t("无标题项目", "Untitled Item"),
                    font: .systemFont(ofSize: WorkspaceDesignTokens.sheetTitle, weight: .bold),
                    textColor: item.isCompleted ? .secondaryLabelColor : .labelColor,
                    focusToken: titleFocusToken,
                    onFocusChange: { focused in
                        isTitleFieldFocused = focused
                        if !focused {
                            flushDraftsIfNeeded()
                        }
                    },
                    onSubmit: {
                        flushDraftsIfNeeded()
                    }
                )
                .frame(height: 22)
                .onChange(of: titleDraft) { _, _ in
                    scheduleDebouncedDraftCommit()
                }
                #else
                TextField(L10n.t("无标题项目", "Untitled Item"), text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: WorkspaceDesignTokens.sheetTitle, weight: .bold))
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    .onSubmit { flushDraftsIfNeeded() }
                    .onChange(of: titleDraft) { _, _ in
                        scheduleDebouncedDraftCommit()
                    }
                #endif

                if let database {
                    let dbColor = resolvedDetailAdaptiveTint(hex: database.colorHex, colorScheme: colorScheme)
                    HStack(spacing: 5) {
                        Image(systemName: database.icon)
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                            .foregroundStyle(dbColor)
                        Text(database.title)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Flag toggle button
            Button {
                resignSheetTextInputFocus()
                mutateItem { $0.isFlagged.toggle() }
            } label: {
                Image(systemName: item.isFlagged ? "flag.fill" : "flag")
                    .font(.system(size: WorkspaceDesignTokens.headerIconSymbol, weight: .medium))
                    .foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : (isHoveringFlag ? .primary : .secondary))
                    .frame(
                        width: WorkspaceDesignTokens.headerIconButtonSize,
                        height: WorkspaceDesignTokens.headerIconButtonSize
                    )
                    .background(
                        RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                            .fill(
                                item.isFlagged
                                    ? Color(wsHex: "#FF9500").opacity(isHoveringFlag ? 0.22 : 0.14)
                                    : (isHoveringFlag
                                        ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                        : WorkspaceDesignTokens.subtleFill(colorScheme))
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringFlag = hovering
                }
            }
            .help(item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗项目", "Flag item"))

            // Close `×` button
            Button {
                flushDraftsIfNeeded()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isHoveringClose ? .primary : .secondary)
                    .frame(
                        width: WorkspaceDesignTokens.headerIconButtonSize,
                        height: WorkspaceDesignTokens.headerIconButtonSize
                    )
                    .background(
                        RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                            .fill(
                                isHoveringClose
                                    ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                    : WorkspaceDesignTokens.subtleFill(colorScheme)
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringClose = hovering
                }
            }
            .keyboardShortcut(.cancelAction)
            .help(L10n.t("关闭 (Esc)", "Close (Esc)"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    // MARK: - Core Properties Grid

    @ViewBuilder
    private func corePropertiesGrid(
        item: WorkspaceItem,
        database: WorkspaceDatabase?,
        resolvedAccent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7.5) {
            // 1. Status Stage pills (unified 26pt height; auto-switches to custom pill dropdown if > 5 stages)
            if let database, !database.sortedColumns.isEmpty {
                propertyRow(label: L10n.t("阶段", "Stage"), icon: "circle.dashed") {
                    if database.sortedColumns.count <= 5 {
                        HStack(spacing: 6) {
                            ForEach(database.sortedColumns) { col in
                                let isSelected = col.id == item.columnId
                                let colColor = resolvedDetailAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme)
                                DetailInteractivePillButton(
                                    isSelected: isSelected,
                                    tint: colColor,
                                    height: Self.unifiedPillHeight
                                ) {
                                    flushDraftsIfNeeded()
                                    resignSheetTextInputFocus()
                                    withAnimation(WorkspaceDesignTokens.microSpring) {
                                        store.moveItemToColumn(itemId: item.id, columnId: col.id)
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(isSelected ? Color.white : colColor)
                                            .frame(width: 6.5, height: 6.5)
                                        Text(col.localizedDisplayName)
                                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    } else {
                        let activeCol = database.sortedColumns.first(where: { $0.id == item.columnId })
                        let stageOptions: [WorkspaceSelectOption<UUID?>] = database.sortedColumns.map { col in
                            WorkspaceSelectOption(
                                value: Optional(col.id),
                                title: col.localizedDisplayName,
                                dotColor: resolvedDetailAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme)
                            )
                        }
                        WorkspaceSelectDropdown(
                            selection: Binding<UUID?>(
                                get: { item.columnId },
                                set: { nextColId in
                                    guard let nextColId else { return }
                                    flushDraftsIfNeeded()
                                    resignSheetTextInputFocus()
                                    withAnimation(WorkspaceDesignTokens.microSpring) {
                                        store.moveItemToColumn(itemId: item.id, columnId: nextColId)
                                    }
                                }
                            ),
                            options: stageOptions,
                            style: .pill(height: Self.unifiedPillHeight),
                            placeholder: L10n.t("未分配", "Unassigned"),
                            tintColor: activeCol.map { resolvedDetailAdaptiveTint(hex: $0.colorHex, colorScheme: colorScheme) },
                            accentColor: resolvedAccent,
                            searchablePlaceholder: L10n.t("搜索阶段…", "Search stages…")
                        )
                    }
                }
            }

            // 2. Priority pills (unified 26pt height)
            propertyRow(label: L10n.t("优先级", "Priority"), icon: "exclamationmark.circle") {
                HStack(spacing: 6) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        let isSelected = item.priority == level
                        let pillTint = level == .none
                            ? resolvedAccent
                            : resolvedDetailAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme)
                        DetailInteractivePillButton(
                            isSelected: isSelected,
                            tint: pillTint,
                            height: Self.unifiedPillHeight
                        ) {
                            resignSheetTextInputFocus()
                            mutateItem { $0.priority = level }
                        } label: {
                            HStack(spacing: 4) {
                                if level != .none {
                                    Text(level.badgeText)
                                        .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .bold))
                                }
                                Text(level.localizedDisplayName)
                                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: isSelected ? .semibold : .medium))
                            }
                        }
                    }
                }
            }

            // 3. Due Date presets (unified 26pt height) + zero-bezel WorkspaceDueDateDropdownPill
            propertyRow(label: L10n.t("截止日期", "Due Date"), icon: "calendar") {
                let atomicDueUpdate: (Date?, Bool) -> Void = { nextDate, nextHasTime in
                    resignSheetTextInputFocus()
                    mutateItem { updated in
                        updated.dueDate = nextDate
                        updated.hasTime = (nextDate != nil) ? nextHasTime : false
                    }
                }
                let dueBinding = Binding<Date?>(
                    get: { item.dueDate },
                    set: { nextDate in
                        resignSheetTextInputFocus()
                        mutateItem { updated in
                            updated.dueDate = nextDate
                            if nextDate == nil {
                                updated.hasTime = false
                            }
                        }
                    }
                )
                let hasTimeBinding = Binding<Bool>(
                    get: { item.hasTime },
                    set: { includeTime in
                        resignSheetTextInputFocus()
                        mutateItem { updated in
                            let cal = Calendar.current
                            updated.hasTime = includeTime
                            if let currentDue = updated.dueDate {
                                if includeTime {
                                    updated.dueDate = Self.resolvedSmartTimedDate(from: currentDue, now: Date(), calendar: cal)
                                } else {
                                    updated.dueDate = cal.startOfDay(for: currentDue)
                                }
                            } else if includeTime {
                                updated.dueDate = Self.resolvedSmartTimedDate(from: Date(), now: Date(), calendar: cal)
                            }
                        }
                    }
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        dueDatePresetButton(label: L10n.t("今天", "Today"), item: item, preset: .today, resolvedAccent: resolvedAccent)
                        dueDatePresetButton(label: L10n.t("明天", "Tomorrow"), item: item, preset: .tomorrow, resolvedAccent: resolvedAccent)
                        dueDatePresetButton(label: L10n.t("下周", "Next Week"), item: item, preset: .nextWeek, resolvedAccent: resolvedAccent)

                        if item.dueDate == nil {
                            WorkspaceDueDateDropdownPill(
                                dueDate: dueBinding,
                                hasTime: hasTimeBinding,
                                allowsTimeSelection: true,
                                placeholder: L10n.t("选择日期…", "Pick Date…"),
                                isCompleted: item.isCompleted,
                                height: Self.unifiedPillHeight,
                                accentColor: resolvedAccent,
                                arrowEdge: .bottom,
                                onDateAndTimeChange: atomicDueUpdate
                            )
                        } else {
                            DetailInteractivePillButton(
                                isSelected: false,
                                tint: .secondary,
                                height: Self.unifiedPillHeight
                            ) {
                                atomicDueUpdate(nil, false)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                    Text(L10n.t("清除", "Clear"))
                                        .font(WorkspaceDesignTokens.pillBadgeFont())
                                }
                            }
                        }
                    }

                    if item.dueDate != nil {
                        HStack(spacing: 10) {
                            WorkspaceDueDateDropdownPill(
                                dueDate: dueBinding,
                                hasTime: hasTimeBinding,
                                allowsTimeSelection: true,
                                placeholder: L10n.t("选择日期…", "Pick Date…"),
                                isCompleted: item.isCompleted,
                                height: Self.unifiedPillHeight,
                                accentColor: resolvedAccent,
                                arrowEdge: .bottom,
                                onDateAndTimeChange: atomicDueUpdate
                            )

                            HStack(spacing: 6) {
                                WorkspaceCapsuleSwitch(
                                    label: L10n.t("包含时间", "Include Time"),
                                    isOn: hasTimeBinding,
                                    accentColor: resolvedAccent
                                )
                                Text(L10n.t("包含时间", "Include Time"))
                                    .font(WorkspaceDesignTokens.pillBadgeFont())
                                    .foregroundStyle(.secondary)
                            }

                            if item.isOverdue() {
                                let overdueTint = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
                                Text(L10n.t("已逾期", "Overdue"))
                                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                                    .foregroundStyle(overdueTint)
                                    .padding(.horizontal, 8)
                                    .frame(height: Self.unifiedPillHeight)
                                    .background(overdueTint.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                }
            }

            // 4. Cover Color Swatches (10 unified WorkspaceDesignTokens swatches + Clear)
            propertyRow(label: L10n.t("封面颜色", "Cover Color"), icon: "paintpalette") {
                HStack(spacing: 7) {
                    ForEach(WorkspaceDesignTokens.stageColorSwatches, id: \.hex) { swatch in
                        DetailColorSwatchButton(
                            name: WorkspaceDesignTokens.localizedStageColorName(swatch.name),
                            hex: swatch.hex,
                            isSelected: item.coverColorHex == swatch.hex
                        ) {
                            resignSheetTextInputFocus()
                            mutateItem { $0.coverColorHex = swatch.hex }
                        }
                    }

                    if item.coverColorHex != nil {
                        Button {
                            resignSheetTextInputFocus()
                            mutateItem { $0.coverColorHex = nil }
                        } label: {
                            Text(L10n.t("清除", "Clear"))
                                .font(WorkspaceDesignTokens.pillBadgeFont())
                                .foregroundStyle(isHoveringClearSwatch ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .frame(height: Self.unifiedPillHeight)
                                .background(
                                    isHoveringClearSwatch
                                        ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                        : WorkspaceDesignTokens.subtleFill(colorScheme),
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringClearSwatch = hovering
                            }
                        }
                    }
                }
            }

            // 5. Tags (with IME-safe WorkspaceCommitTextField, clean focus ring & pointing-hand remove `×`)
            propertyRow(label: L10n.t("标签", "Tags"), icon: "tag") {
                VStack(alignment: .leading, spacing: 6) {
                    if !item.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(item.tags, id: \.self) { tag in
                                    DetailTagChip(tag: tag, accentColor: resolvedAccent) {
                                        resignSheetTextInputFocus()
                                        mutateItem { $0.tags.removeAll { $0 == tag } }
                                    }
                                }
                            }
                        }
                    }

                    let hasTagText = !newTagDraft
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        .isEmpty

                    HStack(spacing: 6) {
                        DetailTextFieldContainer(
                            maxWidth: 190,
                            isFocused: isTagFieldFocused,
                            accentColor: resolvedAccent
                        ) {
                            #if canImport(AppKit)
                            WorkspaceCommitTextField(
                                text: $newTagDraft,
                                placeholder: L10n.t("添加标签…", "Add tag…"),
                                font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                                focusToken: addTagFocusToken,
                                onFocusChange: { focused in
                                    isTagFieldFocused = focused
                                },
                                onCancel: { newTagDraft = "" },
                                onSubmit: { addTag(to: item) }
                            )
                            #else
                            TextField(L10n.t("添加标签…", "Add tag…"), text: $newTagDraft)
                                .textFieldStyle(.plain)
                                .font(WorkspaceDesignTokens.bodySecondaryFont())
                                .onSubmit { addTag(to: item) }
                            #endif
                        }

                        Button {
                            addTag(to: item)
                        } label: {
                            Text(L10n.t("添加", "Add"))
                                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                                .foregroundStyle(
                                    hasTagText
                                        ? Color.white
                                        : Color.secondary.opacity(colorScheme == .dark ? 0.82 : 0.68)
                                )
                                .padding(.horizontal, 10)
                                .frame(height: Self.unifiedPillHeight)
                                .background(
                                    hasTagText
                                        ? (isHoveringAddTag ? resolvedAccent.opacity(0.88) : resolvedAccent)
                                        : WorkspaceDesignTokens.chipFill(colorScheme),
                                    in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                                        .strokeBorder(
                                            hasTagText ? Color.clear : WorkspaceDesignTokens.border(colorScheme),
                                            lineWidth: 0.75
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasTagText)
                        .workspacePointingHand(hasTagText)
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringAddTag = hovering
                            }
                        }
                    }
                }
            }

            // 6. Linked Note (`alignment: .leading` flush with Stage/Priority/Due Date/Tags)
            propertyRow(label: L10n.t("关联笔记", "Linked Note"), icon: "doc.text") {
                let adaptiveBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
                let linkedNoteOptions: [WorkspaceSelectOption<UUID?>] = [
                    WorkspaceSelectOption(
                        value: nil,
                        title: L10n.t("无", "None"),
                        systemImage: "minus.circle",
                        iconColor: .secondary
                    )
                ] + noteChoices.enumerated().map { index, note in
                    WorkspaceSelectOption(
                        value: Optional(note.id),
                        title: note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title,
                        systemImage: "doc.text",
                        iconColor: adaptiveBlue,
                        isDividerBefore: index == 0
                    )
                }

                HStack(spacing: 8) {
                    WorkspaceSelectDropdown(
                        selection: Binding<UUID?>(
                            get: { item.linkedNoteId },
                            set: { newNoteId in
                                resignSheetTextInputFocus()
                                mutateItem { $0.linkedNoteId = newNoteId }
                            }
                        ),
                        options: linkedNoteOptions,
                        style: .field(height: WorkspaceDesignTokens.controlHeight),
                        placeholder: L10n.t("无", "None"),
                        accentColor: adaptiveBlue,
                        fillsWidth: true,
                        searchablePlaceholder: L10n.t("搜索笔记…", "Search notes…"),
                        minMenuWidth: 230,
                        maxMenuWidth: 320
                    )
                    .frame(maxWidth: 230, alignment: .leading)

                    if let noteId = item.linkedNoteId {
                        Button {
                            flushDraftsIfNeeded()
                            dismiss()
                            store.onOpenLinkedNote?(noteId)
                        } label: {
                            HStack(spacing: 4) {
                                Text(L10n.t("打开笔记", "Open Note"))
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                            }
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                            .foregroundStyle(adaptiveBlue)
                            .padding(.horizontal, 10)
                            .frame(height: WorkspaceDesignTokens.controlHeight)
                            .background(
                                adaptiveBlue.opacity(colorScheme == .dark ? (isHoveringOpenNote ? 0.25 : 0.17) : (isHoveringOpenNote ? 0.20 : 0.12)),
                                in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringOpenNote = hovering
                            }
                        }
                    }
                }
            }
        }
    }

    private enum DueDateQuickPreset {
        case today
        case tomorrow
        case nextWeek

        func resolvedDate(from referenceDate: Date = Date(), calendar: Calendar = .current) -> Date? {
            let start = calendar.startOfDay(for: referenceDate)
            switch self {
            case .today:
                return start
            case .tomorrow:
                return calendar.date(byAdding: .day, value: 1, to: start)
            case .nextWeek:
                return calendar.date(byAdding: .day, value: 7, to: start)
            }
        }
    }

    @ViewBuilder
    private func dueDatePresetButton(
        label: String,
        item: WorkspaceItem,
        preset: DueDateQuickPreset,
        resolvedAccent: Color
    ) -> some View {
        let cal = Calendar.current
        let targetDate = preset.resolvedDate(from: Date(), calendar: cal)
        let isSelected: Bool = {
            guard let due = item.dueDate, let targetDate else { return false }
            return cal.isDate(due, inSameDayAs: targetDate)
        }()

        DetailInteractivePillButton(
            isSelected: isSelected,
            tint: resolvedAccent,
            height: Self.unifiedPillHeight
        ) {
            resignSheetTextInputFocus()
            mutateItem { updated in
                guard let baseDate = targetDate else {
                    updated.dueDate = nil
                    updated.hasTime = false
                    return
                }
                if updated.hasTime, let existingDue = updated.dueDate {
                    let timeComps = cal.dateComponents([.hour, .minute, .second], from: existingDue)
                    updated.dueDate = cal.date(
                        bySettingHour: timeComps.hour ?? 9,
                        minute: timeComps.minute ?? 0,
                        second: timeComps.second ?? 0,
                        of: baseDate
                    ) ?? baseDate
                } else {
                    updated.dueDate = baseDate
                }
            }
        } label: {
            Text(label)
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: isSelected ? .semibold : .medium))
        }
    }

    // MARK: - Custom Database Properties Section

    @ViewBuilder
    private func customPropertiesSection(
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        resolvedAccent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("自定义属性", "Custom Properties"))
                .font(WorkspaceDesignTokens.sectionHeaderFont())
                .foregroundStyle(.secondary)

            ForEach(database.properties) { schema in
                propertyRow(label: schema.name, icon: schema.type.iconName) {
                    DetailCustomPropertyEditor(
                        store: store,
                        item: item,
                        schema: schema,
                        accentColor: resolvedAccent,
                        openURL: openURL
                    )
                }
            }
        }
    }

    // MARK: - Subtasks Checklist Section (Inline Rename + Rapid-Fire Add + Focus Ring)

    @ViewBuilder
    private func subtasksSection(item: WorkspaceItem, resolvedAccent: Color) -> some View {
        let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }
        let hasSubtaskDraft = !newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(L10n.t("子任务", "Subtasks"))
                    .font(WorkspaceDesignTokens.sectionHeaderFont())
                    .foregroundStyle(.secondary)

                if !sortedSubtasks.isEmpty {
                    Text("\(item.completedSubtaskCount)/\(sortedSubtasks.count)")
                        .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(resolvedAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(resolvedAccent.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                }
                Spacer()
            }

            if !sortedSubtasks.isEmpty {
                VStack(spacing: 5) {
                    ForEach(sortedSubtasks) { subtask in
                        DetailSubtaskRowView(
                            subtask: subtask,
                            accentColor: resolvedAccent,
                            onToggle: {
                                flushDraftsIfNeeded()
                                resignSheetTextInputFocus()
                                withAnimation(WorkspaceDesignTokens.microSpring) {
                                    store.toggleSubtask(itemId: item.id, subtaskId: subtask.id)
                                }
                            },
                            onRename: { newTitle in
                                store.updateSubtaskTitle(itemId: item.id, subtaskId: subtask.id, title: newTitle)
                            },
                            onDelete: {
                                flushDraftsIfNeeded()
                                resignSheetTextInputFocus()
                                withAnimation(WorkspaceDesignTokens.microSpring) {
                                    store.deleteSubtask(itemId: item.id, subtaskId: subtask.id)
                                }
                            }
                        )
                    }
                }
            }

            // Rapid-fire IME-safe Add Subtask row (retains focus across Return presses + clean focus ring!)
            HStack(spacing: 8) {
                Button {
                    if hasSubtaskDraft {
                        addSubtask(to: item)
                    } else {
                        addSubtaskFocusToken &+= 1
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isHoveringAddSubtaskPlus ? resolvedAccent.opacity(0.14) : Color.clear)
                            .frame(width: 26, height: 26)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(resolvedAccent)
                            .scaleEffect(isHoveringAddSubtaskPlus ? 1.07 : 1.0)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringAddSubtaskPlus = hovering
                    }
                }
                .help(L10n.t("添加子任务", "Add subtask"))

                DetailTextFieldContainer(
                    maxWidth: .infinity,
                    isFocused: isSubtaskFieldFocused,
                    accentColor: resolvedAccent
                ) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(
                        text: $newSubtaskDraft,
                        placeholder: L10n.t("添加子任务…", "Add subtask…"),
                        font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                        focusToken: addSubtaskFocusToken,
                        onFocusChange: { focused in
                            isSubtaskFieldFocused = focused
                        },
                        onCancel: { newSubtaskDraft = "" },
                        onSubmit: { addSubtask(to: item) }
                    )
                    #else
                    TextField(L10n.t("添加子任务…", "Add subtask…"), text: $newSubtaskDraft)
                        .textFieldStyle(.plain)
                        .font(WorkspaceDesignTokens.bodySecondaryFont())
                        .onSubmit { addSubtask(to: item) }
                    #endif
                }

                Button {
                    addSubtask(to: item)
                } label: {
                    Text(L10n.t("添加", "Add"))
                        .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                        .foregroundStyle(
                            hasSubtaskDraft
                                ? Color.white
                                : Color.secondary.opacity(colorScheme == .dark ? 0.82 : 0.68)
                        )
                        .padding(.horizontal, 11)
                        .frame(height: Self.unifiedPillHeight)
                        .background(
                            hasSubtaskDraft
                                ? (isHoveringAddSubtaskButton ? resolvedAccent.opacity(0.88) : resolvedAccent)
                                : WorkspaceDesignTokens.chipFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                                .strokeBorder(
                                    hasSubtaskDraft ? Color.clear : WorkspaceDesignTokens.border(colorScheme),
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!hasSubtaskDraft)
                .workspacePointingHand(hasSubtaskDraft)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringAddSubtaskButton = hovering
                    }
                }
            }
        }
    }

    // MARK: - Notes & Description Section

    @ViewBuilder
    private func notesDescriptionSection(resolvedAccent: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.t("备注与描述", "Notes & Description"))
                .font(WorkspaceDesignTokens.sectionHeaderFont())
                .foregroundStyle(.secondary)

            TextEditor(text: $notesDraft)
                .font(WorkspaceDesignTokens.bodySecondaryFont())
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 104)
                .background(
                    RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                        .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                        .stroke(
                            isNotesFocused ? resolvedAccent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme),
                            lineWidth: 1
                        )
                )
                .focused($isNotesFocused)
                .onChange(of: notesDraft) { _, _ in
                    scheduleDebouncedDraftCommit()
                }
        }
    }

    // MARK: - Footer (`Done` uses `⌘Return`, NEVER hijacking plain `Return`!)

    private func sheetFooter(item: WorkspaceItem, resolvedAccent: Color) -> some View {
        HStack(spacing: 12) {
            Button(role: .destructive) {
                pendingDraftCommitTask?.cancel()
                pendingDraftCommitTask = nil
                store.deleteItem(id: item.id)
                dismiss()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium))
                    Text(L10n.t("删除项目", "Delete Item"))
                        .font(WorkspaceDesignTokens.bodySecondaryFont(weight: .medium))
                }
                .foregroundStyle(WorkspaceDesignTokens.overdueColor)
                .padding(.horizontal, 11)
                .frame(height: WorkspaceDesignTokens.controlHeight)
                .background(
                    WorkspaceDesignTokens.overdueColor.opacity(isHoveringDeleteTask ? 0.16 : 0.09),
                    in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringDeleteTask = hovering
                }
            }

            Spacer()

            Text(L10n.t("更新于 \(Self.formattedTimestamp(item.updatedAt))", "Updated \(Self.formattedTimestamp(item.updatedAt))"))
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .regular))
                .foregroundStyle(.secondary)

            Button {
                flushDraftsIfNeeded()
                dismiss()
            } label: {
                HStack(spacing: 5) {
                    Text(L10n.t("完成", "Done"))
                        .font(WorkspaceDesignTokens.bodySecondaryFont(weight: .semibold))
                    Text("⌘↩")
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.82)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: WorkspaceDesignTokens.controlHeight)
                .background(
                    isHoveringDone ? resolvedAccent.opacity(0.88) : resolvedAccent,
                    in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringDone = hovering
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .help(L10n.t("保存并关闭 (⌘Return)", "Save and close (⌘Return)"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    // MARK: - Helpers

    private func resignSheetTextInputFocus() {
        isNotesFocused = false
        #if canImport(AppKit)
        (keyMonitorController.hostWindow ?? NSApp.keyWindow)?.makeFirstResponder(nil)
        #endif
    }

    #if canImport(AppKit)
    private func handleSheetLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window = keyMonitorController.hostWindow,
              window.isKeyWindow,
              NSApp.keyWindow === window,
              window.attachedSheet == nil else {
            return event
        }

        if let activeTextView = window.firstResponder as? NSTextView,
           activeTextView.hasMarkedText() {
            return event
        }

        guard !isNotesFocused else {
            return event
        }

        let activeTextView = window.firstResponder as? NSTextView
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if key == "z" && modifiers == [.command] {
            if let tv = activeTextView {
                guard tv.string.isEmpty && tv.undoManager?.canUndo != true else {
                    return event
                }
            }
            if store.canUndo {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    store.undoLastAction()
                }
            }
            return nil
        }

        if (key == "z" && modifiers == [.command, .shift])
            || (key == "y" && modifiers == [.command]) {
            if let tv = activeTextView {
                guard tv.string.isEmpty && tv.undoManager?.canRedo != true else {
                    return event
                }
            }
            if store.canRedo {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    store.redoLastAction()
                }
            }
            return nil
        }

        return event
    }
    #endif

    private func propertyRow<Content: View>(
        label: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 15)
                Text(label)
                    .font(WorkspaceDesignTokens.bodySecondaryFont(weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 132, alignment: .leading)
            .frame(minHeight: Self.unifiedPillHeight)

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
        guard didLoadInitialDrafts, (isTitleFieldFocused || isNotesFocused) else { return }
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
        let resolvedTitle = trimmedTitle.isEmpty ? target.title : trimmedTitle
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
        withAnimation(WorkspaceDesignTokens.microSpring) {
            store.saveItem(updated)
        }
    }

    private func addTag(to item: WorkspaceItem) {
        let cleaned = newTagDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else {
            addTagFocusToken &+= 1
            return
        }
        if !item.tags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            mutateItem { $0.tags.append(cleaned) }
        }
        newTagDraft = ""
        addTagFocusToken &+= 1
    }

    private func addSubtask(to item: WorkspaceItem) {
        let trimmed = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addSubtaskFocusToken &+= 1
            return
        }
        withAnimation(WorkspaceDesignTokens.microSpring) {
            store.addSubtask(itemId: item.id, title: trimmed)
        }
        newSubtaskDraft = ""
        addSubtaskFocusToken &+= 1
    }

    private var missingItemFallback: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.10))
                    .frame(width: 58, height: 58)
                Image(systemName: "doc.questionmark")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(accentColor)
            }
            Text(L10n.t("项目已不存在", "Item No Longer Exists"))
                .font(WorkspaceDesignTokens.rowTitleFont(weight: .semibold))
            Button {
                dismiss()
            } label: {
                Text(L10n.t("关闭", "Close"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6.5)
                    .background(accentColor, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7.5))
            .workspacePointingHand()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    // MARK: - Self-Contained Formatting Helpers

    private static let shortTimeFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    private static let shortTimeFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    private static let shortDateTimeFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private static let shortDateTimeFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    fileprivate static func formattedTimestamp(_ date: Date) -> String {
        let calendar = Calendar.current
        let timeString = (L10n.isEnglish ? shortTimeFormatterEN : shortTimeFormatterZH).string(from: date)
        if calendar.isDateInToday(date) {
            return L10n.t("今天 \(timeString)", "Today, \(timeString)")
        }
        if calendar.isDateInYesterday(date) {
            return L10n.t("昨天 \(timeString)", "Yesterday, \(timeString)")
        }
        return (L10n.isEnglish ? shortDateTimeFormatterEN : shortDateTimeFormatterZH).string(from: date)
    }

    fileprivate static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < Double(Int.max) {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
    }

    fileprivate static func resolvedSmartTimedDate(
        from dueDate: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let comps = calendar.dateComponents([.hour, .minute], from: dueDate)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        guard hour == 0 && minute == 0 else {
            return dueDate
        }
        if calendar.isDate(dueDate, inSameDayAs: now) {
            let nowHour = calendar.component(.hour, from: now)
            if nowHour >= 23 {
                return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: dueDate) ?? dueDate
            }
            return calendar.date(bySettingHour: nowHour + 1, minute: 0, second: 0, of: dueDate) ?? dueDate
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dueDate) ?? dueDate
    }

    fileprivate static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }
}

// MARK: - Subtask Row (Check/Uncheck, Inline Rename via WorkspaceCommitTextField, Hover-Revealed Delete)

private struct DetailSubtaskRowView: View {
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

    private var showDeleteButton: Bool {
        isHoveringRow || isHoveringDelete || isEditing
    }

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 8) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(isHoveringCheck ? accentColor.opacity(0.13) : Color.clear)
                        .frame(width: 22, height: 22)
                    Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15.5, weight: .medium))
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
                .frame(height: 20)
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        titleDraft = subtask.title
                        isEditing = true
                        focusToken &+= 1
                    }
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isHoveringDelete ? WorkspaceDesignTokens.overdueColor : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        isHoveringDelete
                            ? WorkspaceDesignTokens.overdueColor.opacity(0.12)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .scaleEffect(isHoveringDelete ? 1.05 : 1.0)
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand(showDeleteButton)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringDelete = hovering
                }
            }
            .opacity(showDeleteButton ? 1.0 : 0.0)
            .allowsHitTesting(showDeleteButton)
            .help(L10n.t("删除子任务", "Delete subtask"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(
                    isHoveringRow
                        ? WorkspaceDesignTokens.hoverFill(colorScheme)
                        : WorkspaceDesignTokens.panelBackground(colorScheme)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .stroke(
                    isEditing ? accentColor.opacity(0.55) : WorkspaceDesignTokens.hairline(colorScheme),
                    lineWidth: 1
                )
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

// MARK: - Detail Sheet Custom Property Editor (IME-Safe WorkspaceCommitTextField)

private struct DetailCustomPropertyEditor: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem
    let schema: DatabasePropertySchema
    let accentColor: Color
    let openURL: OpenURLAction

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var textDraft: String = ""
    @State private var didSyncDraft: Bool = false
    @State private var isFieldFocused: Bool = false
    @State private var pendingCommitTask: Task<Void, Never>? = nil
    @State private var isHoveringOpenURL: Bool = false

    private var currentValue: PropertyValue? {
        item.propertyValues[schema.id]
    }

    var body: some View {
        let _ = l10n.language
        Group {
            switch schema.type {
            case .text:
                DetailTextFieldContainer(maxWidth: 320, isFocused: isFieldFocused, accentColor: accentColor) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(
                        text: $textDraft,
                        placeholder: L10n.t("空", "Empty"),
                        font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                        onFocusChange: { handleFocusChanged($0, restoreOnInvalidNumber: false) },
                        onCancel: { syncDraft() },
                        onSubmit: { commitDraft(restoreOnInvalidNumber: false) }
                    )
                    #else
                    TextField(L10n.t("空", "Empty"), text: $textDraft)
                        .textFieldStyle(.plain)
                        .font(WorkspaceDesignTokens.bodySecondaryFont())
                        .onSubmit { commitDraft(restoreOnInvalidNumber: false) }
                    #endif
                }
                .onChange(of: textDraft) { _, _ in
                    scheduleDebouncedCommit()
                }

            case .number:
                DetailTextFieldContainer(maxWidth: 160, isFocused: isFieldFocused, accentColor: accentColor) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(
                        text: $textDraft,
                        placeholder: "0",
                        font: .monospacedDigitSystemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                        onFocusChange: { handleFocusChanged($0, restoreOnInvalidNumber: true) },
                        onCancel: { syncDraft() },
                        onSubmit: { commitDraft(restoreOnInvalidNumber: true) }
                    )
                    #else
                    TextField("0", text: $textDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: WorkspaceDesignTokens.bodySecondary, design: .monospaced))
                        .onSubmit { commitDraft(restoreOnInvalidNumber: true) }
                    #endif
                }
                .onChange(of: textDraft) { _, _ in
                    scheduleDebouncedCommit()
                }

            case .select:
                let selectedId: UUID? = {
                    if case .select(let id) = currentValue { return id }
                    return nil
                }()
                let selectOptions: [WorkspaceSelectOption<UUID?>] = [
                    WorkspaceSelectOption(
                        value: nil,
                        title: L10n.t("无", "None"),
                        systemImage: "minus.circle",
                        iconColor: .secondary
                    )
                ] + schema.options.enumerated().map { index, opt in
                    WorkspaceSelectOption(
                        value: Optional(opt.id),
                        title: opt.label,
                        dotColor: resolvedDetailAdaptiveTint(hex: opt.colorHex, colorScheme: colorScheme),
                        isDividerBefore: index == 0
                    )
                }

                WorkspaceSelectDropdown(
                    selection: Binding<UUID?>(
                        get: { selectedId },
                        set: { nextId in
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues[schema.id] = .select(nextId)
                            store.saveItem(updated)
                        }
                    ),
                    options: selectOptions,
                    style: .field(height: WorkspaceDesignTokens.controlHeight),
                    placeholder: L10n.t("无", "None"),
                    accentColor: accentColor,
                    fillsWidth: true,
                    searchablePlaceholder: L10n.t("搜索选项…", "Search options…"),
                    minMenuWidth: 200,
                    maxMenuWidth: 280
                )
                .frame(maxWidth: 220, alignment: .leading)

            case .multiSelect:
                let selectedIds: [UUID] = {
                    if case .multiSelect(let ids) = currentValue { return ids }
                    return []
                }()
                if schema.options.isEmpty {
                    Text(L10n.t("尚未配置选项", "No options configured"))
                        .font(WorkspaceDesignTokens.pillBadgeFont(weight: .regular))
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(schema.options) { opt in
                            let isOn = selectedIds.contains(opt.id)
                            let chipColor = resolvedDetailAdaptiveTint(hex: opt.colorHex, colorScheme: colorScheme)
                            DetailInteractivePillButton(
                                isSelected: isOn,
                                tint: chipColor,
                                height: ItemDetailSheet.unifiedPillHeight
                            ) {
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
                                        .font(WorkspaceDesignTokens.pillBadgeFont())
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }

            case .date:
                let currentDate: Date? = {
                    if case .date(let d) = currentValue { return d }
                    return nil
                }()
                HStack(spacing: 6) {
                    WorkspaceDueDateDropdownPill(
                        dueDate: Binding<Date?>(
                            get: { currentDate },
                            set: { next in
                                var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                                updated.propertyValues[schema.id] = .date(next)
                                store.saveItem(updated)
                            }
                        ),
                        hasTime: .constant(false),
                        allowsTimeSelection: false,
                        placeholder: L10n.t("设置日期", "Set Date"),
                        isCompleted: true,
                        height: ItemDetailSheet.unifiedPillHeight,
                        accentColor: accentColor,
                        arrowEdge: .bottom,
                        onDateAndTimeChange: { next, _ in
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues[schema.id] = .date(next)
                            store.saveItem(updated)
                        }
                    )

                    if currentDate != nil {
                        DetailInteractivePillButton(
                            isSelected: false,
                            tint: .secondary,
                            height: ItemDetailSheet.unifiedPillHeight
                        ) {
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues[schema.id] = .date(nil)
                            store.saveItem(updated)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                Text(L10n.t("清除", "Clear"))
                                    .font(WorkspaceDesignTokens.pillBadgeFont())
                            }
                        }
                    }
                }

            case .checkbox:
                let isChecked: Bool = {
                    if case .checkbox(let flag) = currentValue { return flag }
                    return false
                }()
                HStack(spacing: 8) {
                    WorkspaceCapsuleSwitch(
                        label: schema.name,
                        isOn: Binding(
                            get: { isChecked },
                            set: { next in
                                var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                                updated.propertyValues[schema.id] = .checkbox(next)
                                store.saveItem(updated)
                            }
                        ),
                        accentColor: accentColor
                    )
                    Text(isChecked ? L10n.t("已勾选", "Checked") : L10n.t("未勾选", "Unchecked"))
                        .font(WorkspaceDesignTokens.bodySecondaryFont())
                        .foregroundStyle(isChecked ? .primary : .secondary)
                }

            case .url:
                let adaptiveBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
                HStack(spacing: 8) {
                    DetailTextFieldContainer(maxWidth: 260, isFocused: isFieldFocused, accentColor: accentColor) {
                        #if canImport(AppKit)
                        WorkspaceCommitTextField(
                            text: $textDraft,
                            placeholder: "https://example.com",
                            font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                            onFocusChange: { handleFocusChanged($0, restoreOnInvalidNumber: false) },
                            onCancel: { syncDraft() },
                            onSubmit: { commitDraft(restoreOnInvalidNumber: false) }
                        )
                        #else
                        TextField("https://example.com", text: $textDraft)
                            .textFieldStyle(.plain)
                            .font(WorkspaceDesignTokens.bodySecondaryFont())
                            .onSubmit { commitDraft(restoreOnInvalidNumber: false) }
                        #endif
                    }
                    .onChange(of: textDraft) { _, _ in
                        scheduleDebouncedCommit()
                    }

                    if let parsed = ItemDetailSheet.normalizedURL(from: textDraft) {
                        Button {
                            commitDraft(restoreOnInvalidNumber: false)
                            openURL(parsed)
                        } label: {
                            HStack(spacing: 4) {
                                Text(L10n.t("打开", "Open"))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                            }
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                            .foregroundStyle(adaptiveBlue)
                            .padding(.horizontal, 10)
                            .frame(height: WorkspaceDesignTokens.controlHeight)
                            .background(
                                adaptiveBlue.opacity(colorScheme == .dark ? (isHoveringOpenURL ? 0.25 : 0.17) : (isHoveringOpenURL ? 0.20 : 0.12)),
                                in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringOpenURL = hovering
                            }
                        }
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
        .onDisappear {
            commitDraft(restoreOnInvalidNumber: false)
        }
    }

    private func handleFocusChanged(_ focused: Bool, restoreOnInvalidNumber: Bool) {
        let wasFocused = isFieldFocused
        isFieldFocused = focused
        if wasFocused && !focused {
            commitDraft(restoreOnInvalidNumber: restoreOnInvalidNumber)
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
                let formatted = ItemDetailSheet.formatNumber(num)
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

// MARK: - Reusable Detail Sheet Controls

private struct DetailTextFieldContainer<Content: View>: View {
    let maxWidth: CGFloat?
    var isFocused: Bool = false
    var accentColor: Color = .accentColor
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some View {
        let _ = l10n.language
        content()
            .frame(height: 19)
            .padding(.horizontal, 9)
            .frame(maxWidth: maxWidth, minHeight: ItemDetailSheet.unifiedPillHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        isFocused ? accentColor.opacity(0.60) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: 1
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}

private struct DetailInteractivePillButton<LabelContent: View>: View {
    let isSelected: Bool
    let tint: Color
    let height: CGFloat
    let action: () -> Void
    @ViewBuilder let label: () -> LabelContent

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            label()
                .foregroundStyle(isSelected ? Color.white : (isHovering ? .primary : .secondary))
                .padding(.horizontal, 10)
                .frame(height: height)
                .background(
                    backgroundFill,
                    in: Capsule()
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
    }

    private var backgroundFill: Color {
        if isSelected {
            return isHovering ? tint.opacity(0.88) : tint
        }
        return isHovering
            ? WorkspaceDesignTokens.hoverFill(colorScheme)
            : WorkspaceDesignTokens.chipFill(colorScheme)
    }
}

private struct DetailColorSwatchButton: View {
    let name: String
    let hex: String
    let isSelected: Bool
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Circle()
                .fill(Color(wsHex: hex))
                .frame(width: 20, height: 20)
                .scaleEffect(isHovering ? 1.12 : 1.0)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0)
                )
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(isSelected ? 0.85 : (isHovering ? 0.35 : 0)), lineWidth: 1.5)
                        .padding(-2)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(WorkspaceDesignTokens.microSpring) {
                isHovering = hovering
            }
        }
        .help(name)
    }
}

private struct DetailTagChip: View {
    let tag: String
    let accentColor: Color
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHoveringRemove: Bool = false

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 4) {
            Text("#\(tag)")
                .font(WorkspaceDesignTokens.pillBadgeFont())
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .frame(width: 16, height: 16)
                    .background(
                        isHoveringRemove ? accentColor.opacity(0.24) : Color.clear,
                        in: Circle()
                    )
                    .scaleEffect(isHoveringRemove ? 1.08 : 1.0)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringRemove = hovering
                }
            }
            .help(L10n.t("移除标签 #\(tag)", "Remove tag #\(tag)"))
        }
        .foregroundStyle(accentColor)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: ItemDetailSheet.unifiedPillHeight)
        .background(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
    }
}

// MARK: - Sheet-Scoped Undo/Redo Key Monitor & Zero-Hit Window Observer

#if canImport(AppKit)
@MainActor
private final class ItemDetailKeyMonitorController: ObservableObject {
    var handler: ((NSEvent) -> NSEvent?)?
    weak var hostWindow: NSWindow?
    nonisolated(unsafe) private var keyEventMonitor: Any?

    func update(_ newHandler: @escaping (NSEvent) -> NSEvent?) {
        self.handler = newHandler
        if keyEventMonitor == nil {
            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handler?(event) ?? event
            }
        }
    }

    func tearDown() {
        handler = nil
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
    }

    deinit {
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

private final class DetailSheetWindowObserverView: NSView {
    weak var controller: ItemDetailKeyMonitorController?
    var onWindowChange: ((NSWindow?) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            onWindowChange?(nil)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct DetailSheetWindowObserverRepresentable: NSViewRepresentable {
    let controller: ItemDetailKeyMonitorController
    let onKeyDown: (NSEvent) -> NSEvent?

    func makeNSView(context: Context) -> DetailSheetWindowObserverView {
        let view = DetailSheetWindowObserverView(frame: .zero)
        view.controller = controller
        let targetController = controller
        view.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
        }
        controller.hostWindow = view.window
        controller.update(onKeyDown)
        return view
    }

    func updateNSView(_ nsView: DetailSheetWindowObserverView, context: Context) {
        nsView.controller = controller
        let targetController = controller
        nsView.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
        }
        if let currentWindow = nsView.window {
            controller.hostWindow = currentWindow
        }
        controller.update(onKeyDown)
    }

    static func dismantleNSView(_ nsView: DetailSheetWindowObserverView, coordinator: ()) {
        nsView.onWindowChange = nil
        nsView.controller?.tearDown()
        nsView.controller = nil
    }
}
#endif
