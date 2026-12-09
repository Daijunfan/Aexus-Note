import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

fileprivate func resolvedDetailAdaptiveTint(hex: String, colorScheme: ColorScheme) -> Color {
    let n = hex.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
    return n == "007AFF" ? WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) : Color(wsHex: hex)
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
    fileprivate static let pillH: CGFloat = 26

    @State private var titleDraft = ""; @State private var notesDraft = ""; @State private var newTagDraft = ""; @State private var newSubtaskDraft = ""
    @State private var didLoadInitialDrafts = false; @State private var pendingDraftCommitTask: Task<Void, Never>?
    @State private var titleFocusToken = 0; @State private var addTagFocusToken = 0; @State private var addSubtaskFocusToken = 0
    @State private var isTitleFieldFocused = false; @State private var isTagFieldFocused = false; @State private var isSubtaskFieldFocused = false
    @FocusState private var isNotesFocused: Bool; @State private var hoveredControl: String?
    #if canImport(AppKit)
    @StateObject private var keyMonitorController = ItemDetailKeyMonitorController()
    #endif

    public init(store: WorkspaceStore, itemId: UUID, availableNotes: [(id: UUID, title: String)], accentColor: Color) {
        self.store = store; self.itemId = itemId; self.availableNotes = availableNotes; self.accentColor = accentColor
    }

    private var liveItem: WorkspaceItem? { store.allItems.first(where: { $0.id == itemId }) }
    private func isHovered(_ id: String) -> Bool { hoveredControl == id }
    private func hover(_ id: String) -> (Bool) -> Void { { h in withAnimation(.easeOut(duration: 0.14)) { hoveredControl = h ? id : (hoveredControl == id ? nil : hoveredControl) } } }
    private var hairline: some View { Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 1) }

    public var body: some View {
        Group {
            if let item = liveItem {
                let db = store.database(for: item), accent = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
                VStack(spacing: 0) {
                    if let hex = item.coverColorHex, !hex.isEmpty { LinearGradient(colors: [Color(wsHex: hex).opacity(0.46), Color(wsHex: hex).opacity(0.14)], startPoint: .leading, endPoint: .trailing).frame(height: 8) }
                    sheetHeader(item: item, database: db, accent: accent); hairline
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 11) {
                            corePropertiesGrid(item: item, database: db, accent: accent)
                            if let db, !db.properties.isEmpty { hairline; customPropertiesSection(item: item, database: db, accent: accent) }
                            hairline; subtasksSection(item: item, accent: accent)
                            hairline; notesDescriptionSection(accent: accent)
                        }.padding(.horizontal, 20).padding(.vertical, 12)
                    }
                    hairline; sheetFooter(item: item, accent: accent)
                }
                .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
                #if canImport(AppKit)
                .background(DetailSheetWindowObserverRepresentable(controller: keyMonitorController, onKeyDown: handleSheetLocalKeyDown))
                #endif
                .onAppear {
                    loadDrafts(from: item)
                    #if canImport(AppKit)
                    keyMonitorController.update(handleSheetLocalKeyDown)
                    #endif
                }
                .onChange(of: itemId) { _, _ in
                    pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; didLoadInitialDrafts = false; isTitleFieldFocused = false; isTagFieldFocused = false; isSubtaskFieldFocused = false
                    if let refreshed = liveItem { loadDrafts(from: refreshed) }
                }
                .onChange(of: liveItem) { _, u in
                    guard let u, didLoadInitialDrafts else { return }
                    if !isTitleFieldFocused && titleDraft != u.title { pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; titleDraft = u.title }
                    if !isNotesFocused && notesDraft != u.notes { pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; notesDraft = u.notes }
                }
                .onChange(of: isNotesFocused) { was, now in if was && !now { flushDraftsIfNeeded() } }
                .onDisappear {
                    flushDraftsIfNeeded()
                    #if canImport(AppKit)
                    keyMonitorController.tearDown()
                    #endif
                }
            } else { missingItemFallback }
        }.frame(minWidth: 560, idealWidth: 640, minHeight: 580, idealHeight: 740)
    }

    private func sheetHeader(item: WorkspaceItem, database: WorkspaceDatabase?, accent: Color) -> some View {
        let checkTint: Color = item.isCompleted ? WorkspaceDesignTokens.completedColor : (item.priority == .high ? item.priority.swiftUIColor : accent)
        return HStack(spacing: 12) {
            Button { flushDraftsIfNeeded(); resignFocus(); withAnimation(WorkspaceDesignTokens.checkboxSpring) { store.toggleItemCompleted(id: item.id) } } label: {
                ZStack {
                    Circle().fill(isHovered("complete") ? checkTint.opacity(0.13) : Color.clear).frame(width: 30, height: 30)
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 21, weight: .medium)).foregroundStyle(checkTint).scaleEffect(isHovered("complete") ? 1.05 : 1)
                }.contentShape(Circle())
            }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("complete")).help(item.isCompleted ? L10n.t("标记为未完成", "Mark incomplete") : L10n.t("标记为已完成", "Mark completed"))

            VStack(alignment: .leading, spacing: 2) {
                #if canImport(AppKit)
                WorkspaceCommitTextField(text: $titleDraft, placeholder: L10n.t("无标题项目", "Untitled Item"), font: .systemFont(ofSize: WorkspaceDesignTokens.sheetTitle, weight: .bold), textColor: item.isCompleted ? .secondaryLabelColor : .labelColor, focusToken: titleFocusToken, onFocusChange: { isTitleFieldFocused = $0; if !$0 { flushDraftsIfNeeded() } }, onSubmit: flushDraftsIfNeeded)
                    .frame(height: 22).onChange(of: titleDraft) { _, _ in scheduleDebouncedDraftCommit() }
                #else
                TextField(L10n.t("无标题项目", "Untitled Item"), text: $titleDraft).textFieldStyle(.plain).font(.system(size: WorkspaceDesignTokens.sheetTitle, weight: .bold)).foregroundStyle(item.isCompleted ? .secondary : .primary).onSubmit(flushDraftsIfNeeded).onChange(of: titleDraft) { _, _ in scheduleDebouncedDraftCommit() }
                #endif
                if let database {
                    HStack(spacing: 5) {
                        Image(systemName: database.icon).font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold)).foregroundStyle(resolvedDetailAdaptiveTint(hex: database.colorHex, colorScheme: colorScheme))
                        Text(database.title).font(WorkspaceDesignTokens.pillBadgeFont()).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)

            Button { resignFocus(); mutateItem { $0.isFlagged.toggle() } } label: {
                Image(systemName: item.isFlagged ? "flag.fill" : "flag").font(.system(size: WorkspaceDesignTokens.headerIconSymbol, weight: .medium))
                    .foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : (isHovered("flag") ? .primary : .secondary))
                    .frame(width: WorkspaceDesignTokens.headerIconButtonSize, height: WorkspaceDesignTokens.headerIconButtonSize)
                    .background(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).fill(item.isFlagged ? Color(wsHex: "#FF9500").opacity(isHovered("flag") ? 0.22 : 0.14) : (isHovered("flag") ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))))
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("flag")).help(item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗项目", "Flag item"))

            Button { resignFocus(); flushDraftsIfNeeded(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(isHovered("close") ? .primary : .secondary)
                    .frame(width: WorkspaceDesignTokens.headerIconButtonSize, height: WorkspaceDesignTokens.headerIconButtonSize)
                    .background(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).fill(isHovered("close") ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme)))
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("close")).keyboardShortcut(.cancelAction).help(L10n.t("关闭 (Esc)", "Close (Esc)"))
        }.padding(.horizontal, 20).padding(.vertical, 10).background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func corePropertiesGrid(item: WorkspaceItem, database: WorkspaceDatabase?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 7.5) {
            if let database, !database.sortedColumns.isEmpty {
                propertyRow(L10n.t("阶段", "Stage"), "circle.dashed") {
                    if database.sortedColumns.count <= 5 {
                        HStack(spacing: 6) {
                            ForEach(database.sortedColumns) { col in
                                let sel = col.id == item.columnId, c = resolvedDetailAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme)
                                DetailPillBtn(isSelected: sel, tint: c, height: Self.pillH) { flushDraftsIfNeeded(); resignFocus(); withAnimation(WorkspaceDesignTokens.microSpring) { store.moveItemToColumn(itemId: item.id, columnId: col.id) } } label: {
                                    HStack(spacing: 5) { Circle().fill(sel ? Color.white : c).frame(width: 6.5, height: 6.5); Text(col.localizedDisplayName).font(WorkspaceDesignTokens.pillBadgeFont(weight: sel ? .semibold : .medium)).lineLimit(1) }
                                }
                            }
                        }
                    } else {
                        let active = database.sortedColumns.first(where: { $0.id == item.columnId })
                        WorkspaceSelectDropdown(selection: Binding<UUID?>(get: { item.columnId }, set: { guard let id = $0 else { return }; flushDraftsIfNeeded(); resignFocus(); withAnimation(WorkspaceDesignTokens.microSpring) { store.moveItemToColumn(itemId: item.id, columnId: id) } }), options: database.sortedColumns.map { WorkspaceSelectOption(value: Optional($0.id), title: $0.localizedDisplayName, dotColor: resolvedDetailAdaptiveTint(hex: $0.colorHex, colorScheme: colorScheme)) }, style: .pill(height: Self.pillH), placeholder: L10n.t("未分配", "Unassigned"), tintColor: active.map { resolvedDetailAdaptiveTint(hex: $0.colorHex, colorScheme: colorScheme) }, accentColor: accent, searchablePlaceholder: L10n.t("搜索阶段…", "Search stages…"))
                    }
                }
            }
            propertyRow(L10n.t("优先级", "Priority"), "exclamationmark.circle") {
                HStack(spacing: 6) {
                    ForEach(TaskPriority.allCases, id: \.self) { level in
                        let sel = item.priority == level, tint = level == .none ? accent : resolvedDetailAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme)
                        DetailPillBtn(isSelected: sel, tint: tint, height: Self.pillH) { resignFocus(); mutateItem { $0.priority = level } } label: {
                            HStack(spacing: 4) { if level != .none { Text(level.badgeText).font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .bold)) }; Text(level.localizedDisplayName).font(WorkspaceDesignTokens.pillBadgeFont(weight: sel ? .semibold : .medium)) }
                        }
                    }
                }
            }
            dueDateRow(item: item, accent: accent)
            propertyRow(L10n.t("封面颜色", "Cover Color"), "paintpalette") {
                HStack(spacing: 7) {
                    ForEach(WorkspaceDesignTokens.stageColorSwatches, id: \.hex) { s in
                        DetailColorSwatchButton(name: WorkspaceDesignTokens.localizedStageColorName(s.name), hex: s.hex, isSelected: item.coverColorHex == s.hex) { resignFocus(); mutateItem { $0.coverColorHex = s.hex } }
                    }
                    if item.coverColorHex != nil {
                        Button { resignFocus(); mutateItem { $0.coverColorHex = nil } } label: {
                            Text(L10n.t("清除", "Clear")).font(WorkspaceDesignTokens.pillBadgeFont()).foregroundStyle(isHovered("clearSwatch") ? .primary : .secondary).padding(.horizontal, 8).frame(height: Self.pillH)
                                .background(isHovered("clearSwatch") ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule()).contentShape(Capsule())
                        }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("clearSwatch"))
                    }
                }
            }
            tagsRow(item: item, accent: accent)
            linkedNoteRow(item: item)
        }
    }

    private func dueDateRow(item: WorkspaceItem, accent: Color) -> some View {
        let atomicUpdate: (Date?, Bool) -> Void = { d, t in resignFocus(); mutateItem { $0.dueDate = d; $0.hasTime = d != nil ? t : false } }
        let dueBinding = Binding<Date?>(get: { item.dueDate }, set: { d in resignFocus(); mutateItem { $0.dueDate = d; if d == nil { $0.hasTime = false } } })
        let timeBinding = Binding<Bool>(get: { item.hasTime }, set: { inc in
            resignFocus(); mutateItem { u in
                let cal = Calendar.current; u.hasTime = inc
                if let cur = u.dueDate { u.dueDate = inc ? Self.resolvedSmartTimedDate(from: cur, now: Date(), calendar: cal) : cal.startOfDay(for: cur) }
                else if inc { u.dueDate = Self.resolvedSmartTimedDate(from: Date(), now: Date(), calendar: cal) }
            }
        })
        return propertyRow(L10n.t("截止日期", "Due Date"), "calendar") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    duePreset(L10n.t("今天", "Today"), item: item, days: 0, accent: accent)
                    duePreset(L10n.t("明天", "Tomorrow"), item: item, days: 1, accent: accent)
                    duePreset(L10n.t("下周", "Next Week"), item: item, days: 7, accent: accent)
                    if item.dueDate == nil {
                        WorkspaceDueDateDropdownPill(dueDate: dueBinding, hasTime: timeBinding, allowsTimeSelection: true, placeholder: L10n.t("选择日期…", "Pick Date…"), isCompleted: item.isCompleted, height: Self.pillH, accentColor: accent, arrowEdge: .bottom, onDateAndTimeChange: atomicUpdate)
                    } else {
                        DetailPillBtn(isSelected: false, tint: .secondary, height: Self.pillH) { atomicUpdate(nil, false) } label: {
                            HStack(spacing: 3) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)); Text(L10n.t("清除", "Clear")).font(WorkspaceDesignTokens.pillBadgeFont()) }
                        }
                    }
                }
                if item.dueDate != nil {
                    HStack(spacing: 10) {
                        WorkspaceDueDateDropdownPill(dueDate: dueBinding, hasTime: timeBinding, allowsTimeSelection: true, placeholder: L10n.t("选择日期…", "Pick Date…"), isCompleted: item.isCompleted, height: Self.pillH, accentColor: accent, arrowEdge: .bottom, onDateAndTimeChange: atomicUpdate)
                        HStack(spacing: 6) { WorkspaceCapsuleSwitch(label: L10n.t("包含时间", "Include Time"), isOn: timeBinding, accentColor: accent); Text(L10n.t("包含时间", "Include Time")).font(WorkspaceDesignTokens.pillBadgeFont()).foregroundStyle(.secondary) }
                        if item.isOverdue() {
                            let c = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
                            Text(L10n.t("已逾期", "Overdue")).font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).foregroundStyle(c).padding(.horizontal, 8).frame(height: Self.pillH).background(c.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func duePreset(_ label: String, item: WorkspaceItem, days: Int, accent: Color) -> some View {
        let cal = Calendar.current, target = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date()))
        let sel = item.dueDate.flatMap { d in target.map { cal.isDate(d, inSameDayAs: $0) } } ?? false
        return DetailPillBtn(isSelected: sel, tint: accent, height: Self.pillH) {
            resignFocus(); mutateItem { u in
                guard let base = target else { u.dueDate = nil; u.hasTime = false; return }
                if u.hasTime, let ex = u.dueDate { let c = cal.dateComponents([.hour, .minute, .second], from: ex); u.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: c.second ?? 0, of: base) ?? base } else { u.dueDate = base }
            }
        } label: { Text(label).font(WorkspaceDesignTokens.pillBadgeFont(weight: sel ? .semibold : .medium)) }
    }

    private func tagsRow(item: WorkspaceItem, accent: Color) -> some View {
        let hasTag = !newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")).isEmpty
        return propertyRow(L10n.t("标签", "Tags"), "tag") {
            VStack(alignment: .leading, spacing: 6) {
                if !item.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(item.tags, id: \.self) { tag in DetailTagChip(tag: tag, accentColor: accent) { resignFocus(); mutateItem { $0.tags.removeAll { $0 == tag } } } } } }
                }
                HStack(spacing: 6) {
                    DetailInlineInput(text: $newTagDraft, placeholder: L10n.t("添加标签…", "Add tag…"), maxWidth: 190, focusToken: addTagFocusToken, isFocused: $isTagFieldFocused, accentColor: accent, onCancel: { newTagDraft = "" }, onSubmit: { addTag(to: item) })
                    accentSubmitBtn(L10n.t("添加", "Add"), hoverId: "addTag", enabled: hasTag, hPad: 10, accent: accent) { addTag(to: item) }
                }
            }
        }
    }

    private func linkedNoteRow(item: WorkspaceItem) -> some View {
        let blue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        let opts = [WorkspaceSelectOption<UUID?>(value: nil, title: L10n.t("无", "None"), systemImage: "minus.circle", iconColor: .secondary)]
            + availableNotes.enumerated().map { WorkspaceSelectOption(value: Optional($1.id), title: $1.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : $1.title, systemImage: "doc.text", iconColor: blue, isDividerBefore: $0 == 0) }
        return propertyRow(L10n.t("关联笔记", "Linked Note"), "doc.text") {
            HStack(spacing: 8) {
                WorkspaceSelectDropdown(selection: Binding(get: { item.linkedNoteId }, set: { id in resignFocus(); mutateItem { $0.linkedNoteId = id } }), options: opts, style: .field(height: WorkspaceDesignTokens.controlHeight), placeholder: L10n.t("无", "None"), accentColor: blue, fillsWidth: true, searchablePlaceholder: L10n.t("搜索笔记…", "Search notes…"), minMenuWidth: 230, maxMenuWidth: 320).frame(maxWidth: 230, alignment: .leading)
                if let noteId = item.linkedNoteId {
                    Button { flushDraftsIfNeeded(); dismiss(); store.onOpenLinkedNote?(noteId) } label: {
                        HStack(spacing: 4) { Text(L10n.t("打开笔记", "Open Note")); Image(systemName: "arrow.up.right.square").font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold)) }
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).foregroundStyle(blue).padding(.horizontal, 10).frame(height: WorkspaceDesignTokens.controlHeight)
                            .background(blue.opacity(colorScheme == .dark ? (isHovered("openNote") ? 0.25 : 0.17) : (isHovered("openNote") ? 0.20 : 0.12)), in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                    }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("openNote"))
                }
            }
        }
    }

    private func customPropertiesSection(item: WorkspaceItem, database: WorkspaceDatabase, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("自定义属性", "Custom Properties")).font(WorkspaceDesignTokens.sectionHeaderFont()).foregroundStyle(.secondary)
            ForEach(database.properties) { schema in propertyRow(schema.name, schema.type.iconName) { DetailCustomPropertyEditor(store: store, item: item, schema: schema, accentColor: accent, openURL: openURL) } }
        }
    }

    private func subtasksSection(item: WorkspaceItem, accent: Color) -> some View {
        let sorted = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }, hasDraft = !newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(L10n.t("子任务", "Subtasks")).font(WorkspaceDesignTokens.sectionHeaderFont()).foregroundStyle(.secondary)
                if !sorted.isEmpty { Text("\(item.completedSubtaskCount)/\(sorted.count)").font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).monospacedDigit().foregroundStyle(accent).padding(.horizontal, 7).padding(.vertical, 2).background(accent.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule()) }
                Spacer()
            }
            if !sorted.isEmpty {
                VStack(spacing: 5) {
                    ForEach(sorted) { sub in
                        DetailSubtaskRowView(subtask: sub, accentColor: accent,
                                             onToggle: { flushDraftsIfNeeded(); resignFocus(); withAnimation(WorkspaceDesignTokens.microSpring) { store.toggleSubtask(itemId: item.id, subtaskId: sub.id) } },
                                             onRename: { store.updateSubtaskTitle(itemId: item.id, subtaskId: sub.id, title: $0) },
                                             onDelete: { flushDraftsIfNeeded(); resignFocus(); withAnimation(WorkspaceDesignTokens.microSpring) { store.deleteSubtask(itemId: item.id, subtaskId: sub.id) } })
                    }
                }
            }
            HStack(spacing: 8) {
                Button { if hasDraft { addSubtask(to: item) } else { addSubtaskFocusToken &+= 1 } } label: {
                    ZStack { Circle().fill(isHovered("subPlus") ? accent.opacity(0.14) : Color.clear).frame(width: 26, height: 26); Image(systemName: "plus.circle.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(accent).scaleEffect(isHovered("subPlus") ? 1.07 : 1) }.contentShape(Circle())
                }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("subPlus")).help(L10n.t("添加子任务", "Add subtask"))
                DetailInlineInput(text: $newSubtaskDraft, placeholder: L10n.t("添加子任务…", "Add subtask…"), maxWidth: .infinity, focusToken: addSubtaskFocusToken, isFocused: $isSubtaskFieldFocused, accentColor: accent, onCancel: { newSubtaskDraft = "" }, onSubmit: { addSubtask(to: item) })
                accentSubmitBtn(L10n.t("添加", "Add"), hoverId: "addSub", enabled: hasDraft, hPad: 11, accent: accent) { addSubtask(to: item) }
            }
        }
    }

    private func notesDescriptionSection(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.t("备注与描述", "Notes & Description")).font(WorkspaceDesignTokens.sectionHeaderFont()).foregroundStyle(.secondary)
            TextEditor(text: $notesDraft).font(WorkspaceDesignTokens.bodySecondaryFont()).scrollContentBackground(.hidden).padding(8).frame(minHeight: 104)
                .background(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous).fill(WorkspaceDesignTokens.cardBackground(colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous).stroke(isNotesFocused ? accent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme), lineWidth: 1))
                .focused($isNotesFocused).onChange(of: notesDraft) { _, _ in scheduleDebouncedDraftCommit() }
        }
    }

    private func sheetFooter(item: WorkspaceItem, accent: Color) -> some View {
        HStack(spacing: 12) {
            Button(role: .destructive) { pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; store.deleteItem(id: item.id); dismiss() } label: {
                HStack(spacing: 5) { Image(systemName: "trash").font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium)); Text(L10n.t("删除项目", "Delete Item")).font(WorkspaceDesignTokens.bodySecondaryFont(weight: .medium)) }
                    .foregroundStyle(WorkspaceDesignTokens.overdueColor).padding(.horizontal, 11).frame(height: WorkspaceDesignTokens.controlHeight)
                    .background(WorkspaceDesignTokens.overdueColor.opacity(isHovered("delete") ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("delete"))
            Spacer()
            Text(L10n.t("更新于 \(Self.formattedTimestamp(item.updatedAt))", "Updated \(Self.formattedTimestamp(item.updatedAt))")).font(WorkspaceDesignTokens.pillBadgeFont(weight: .regular)).foregroundStyle(.secondary)
            Button { resignFocus(); flushDraftsIfNeeded(); dismiss() } label: {
                HStack(spacing: 5) { Text(L10n.t("完成", "Done")).font(WorkspaceDesignTokens.bodySecondaryFont(weight: .semibold)); Text("⌘↩").font(.system(size: 11, weight: .medium)).opacity(0.82) }
                    .foregroundStyle(.white).padding(.horizontal, 13).frame(height: WorkspaceDesignTokens.controlHeight)
                    .background(isHovered("done") ? accent.opacity(0.88) : accent, in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
            }.buttonStyle(.plain).workspacePointingHand().onHover(perform: hover("done")).keyboardShortcut(.return, modifiers: .command).help(L10n.t("保存并关闭 (⌘Return)", "Save and close (⌘Return)"))
        }.padding(.horizontal, 20).padding(.vertical, 10).background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func accentSubmitBtn(_ title: String, hoverId: String, enabled: Bool, hPad: CGFloat, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).foregroundStyle(enabled ? Color.white : Color.secondary.opacity(colorScheme == .dark ? 0.82 : 0.68)).padding(.horizontal, hPad).frame(height: Self.pillH)
                .background(enabled ? (isHovered(hoverId) ? accent.opacity(0.88) : accent) : WorkspaceDesignTokens.chipFill(colorScheme), in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).strokeBorder(enabled ? Color.clear : WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
                .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
        }.buttonStyle(.plain).disabled(!enabled).workspacePointingHand(enabled).onHover(perform: hover(hoverId))
    }

    private func propertyRow<Content: View>(_ label: String, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium)).foregroundStyle(.secondary).frame(width: 15)
                Text(label).font(WorkspaceDesignTokens.bodySecondaryFont(weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 132, alignment: .leading).frame(minHeight: Self.pillH)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func resignFocus() {
        isNotesFocused = false
        #if canImport(AppKit)
        (keyMonitorController.hostWindow ?? NSApp.keyWindow)?.makeFirstResponder(nil)
        #endif
    }

    #if canImport(AppKit)
    private func handleSheetLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let win = keyMonitorController.hostWindow, win.isKeyWindow, NSApp.keyWindow === win, win.attachedSheet == nil, !isNotesFocused else { return event }
        let tv = win.firstResponder as? NSTextView; if tv?.hasMarkedText() == true { return event }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control]), key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if key == "z" && mods == [.command] {
            if tv != nil { return event }
            if store.canUndo { withAnimation(WorkspaceDesignTokens.microSpring) { store.undoLastAction() } }; return nil
        }
        if (key == "z" && mods == [.command, .shift]) || (key == "y" && mods == [.command]) {
            if tv != nil { return event }
            if store.canRedo { withAnimation(WorkspaceDesignTokens.microSpring) { store.redoLastAction() } }; return nil
        }
        return event
    }
    #endif

    private func loadDrafts(from item: WorkspaceItem) { pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; titleDraft = item.title; notesDraft = item.notes; didLoadInitialDrafts = true }
    private func scheduleDebouncedDraftCommit() {
        guard didLoadInitialDrafts, (isTitleFieldFocused || isNotesFocused) else { return }
        pendingDraftCommitTask?.cancel()
        pendingDraftCommitTask = Task { @MainActor in try? await Task.sleep(nanoseconds: 450_000_000); guard !Task.isCancelled else { return }; flushDraftsIfNeeded() }
    }
    private func applyPendingDrafts(to target: inout WorkspaceItem) -> Bool {
        pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; guard didLoadInitialDrafts else { return false }
        let t = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines), resolved = t.isEmpty ? target.title : t
        if t.isEmpty && titleDraft != target.title { titleDraft = target.title }
        let changed = target.title != resolved || target.notes != notesDraft
        if changed { target.title = resolved; target.notes = notesDraft }; return changed
    }
    private func flushDraftsIfNeeded() { guard var cur = liveItem else { pendingDraftCommitTask?.cancel(); pendingDraftCommitTask = nil; return }; if applyPendingDrafts(to: &cur) { store.saveItem(cur) } }
    private func mutateItem(_ mutation: (inout WorkspaceItem) -> Void) { guard var u = liveItem else { return }; _ = applyPendingDrafts(to: &u); mutation(&u); withAnimation(WorkspaceDesignTokens.microSpring) { store.saveItem(u) } }
    private func addTag(to item: WorkspaceItem) {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else { addTagFocusToken &+= 1; return }
        if !item.tags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) { mutateItem { $0.tags.append(cleaned) } }
        newTagDraft = ""; addTagFocusToken &+= 1
    }
    private func addSubtask(to item: WorkspaceItem) {
        let t = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { addSubtaskFocusToken &+= 1; return }
        withAnimation(WorkspaceDesignTokens.microSpring) { store.addSubtask(itemId: item.id, title: t) }; newSubtaskDraft = ""; addSubtaskFocusToken &+= 1
    }

    private var missingItemFallback: some View {
        VStack(spacing: 14) {
            ZStack { Circle().fill(accentColor.opacity(0.10)).frame(width: 58, height: 58); Image(systemName: "doc.questionmark").font(.system(size: 26, weight: .medium)).foregroundStyle(accentColor) }
            Text(L10n.t("项目已不存在", "Item No Longer Exists")).font(WorkspaceDesignTokens.rowTitleFont(weight: .semibold))
            Button { dismiss() } label: { Text(L10n.t("关闭", "Close")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 6.5).background(accentColor, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)) }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7.5)).workspacePointingHand()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private static func makeFmt(_ locale: String, _ dateStyle: DateFormatter.Style) -> DateFormatter { let df = DateFormatter(); df.locale = Locale(identifier: locale); df.dateStyle = dateStyle; df.timeStyle = .short; return df }
    private static let timeZH = makeFmt("zh_Hans", .none), timeEN = makeFmt("en_US", .none), dateTimeZH = makeFmt("zh_Hans", .short), dateTimeEN = makeFmt("en_US", .short)

    fileprivate static func formattedTimestamp(_ date: Date) -> String {
        let cal = Calendar.current, t = (L10n.isEnglish ? timeEN : timeZH).string(from: date)
        if cal.isDateInToday(date) { return L10n.t("今天 \(t)", "Today, \(t)") }
        if cal.isDateInYesterday(date) { return L10n.t("昨天 \(t)", "Yesterday, \(t)") }
        return (L10n.isEnglish ? dateTimeEN : dateTimeZH).string(from: date)
    }
    fileprivate static func formatNumber(_ v: Double) -> String {
        if v.rounded() == v && abs(v) < Double(Int.max) { return String(Int(v)) }
        return String(format: "%.2f", v).replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression).replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
    }
    fileprivate static func resolvedSmartTimedDate(from dueDate: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let c = calendar.dateComponents([.hour, .minute], from: dueDate); guard (c.hour ?? 0) == 0 && (c.minute ?? 0) == 0 else { return dueDate }
        if calendar.isDate(dueDate, inSameDayAs: now) { let h = calendar.component(.hour, from: now); return calendar.date(bySettingHour: h >= 23 ? 23 : h + 1, minute: h >= 23 ? 59 : 0, second: 0, of: dueDate) ?? dueDate }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dueDate) ?? dueDate
    }
    fileprivate static func normalizedURL(from raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return nil }
        if let u = URL(string: t), u.scheme != nil { return u }; return URL(string: "https://\(t)")
    }
}

private struct DetailSubtaskRowView: View {
    let subtask: TaskSubtask, accentColor: Color, onToggle: () -> Void, onRename: (String) -> Void, onDelete: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoverRow = false
    @State private var hoverCheck = false
    @State private var hoverDel = false
    @State private var isEditing = false
    @State private var titleDraft = ""
    @State private var focusToken = 0
    private var showDelete: Bool { hoverRow || hoverDel || isEditing }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                ZStack {
                    Circle().fill(hoverCheck ? accentColor.opacity(0.13) : Color.clear).frame(width: 22, height: 22)
                    Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(subtask.isCompleted ? WorkspaceDesignTokens.completedColor : (hoverCheck ? accentColor : .secondary)).scaleEffect(hoverCheck ? 1.07 : 1)
                }.contentShape(Circle())
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { hoverCheck = h } }

            if isEditing {
                #if canImport(AppKit)
                WorkspaceCommitTextField(text: $titleDraft, placeholder: L10n.t("子任务标题", "Subtask title"), font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular), focusToken: focusToken, onFocusChange: { if !$0 { commitRename() } }, onCancel: { isEditing = false; titleDraft = subtask.title }, onSubmit: commitRename).frame(height: 20)
                #else
                TextField(L10n.t("子任务标题", "Subtask title"), text: $titleDraft).textFieldStyle(.plain).font(WorkspaceDesignTokens.bodySecondaryFont()).onSubmit(commitRename)
                #endif
            } else {
                Text(subtask.title).font(WorkspaceDesignTokens.bodySecondaryFont()).foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                    .strikethrough(subtask.isCompleted, color: .secondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { titleDraft = subtask.title; isEditing = true; focusToken &+= 1 }
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash").font(.system(size: 11.5, weight: .medium)).foregroundStyle(hoverDel ? WorkspaceDesignTokens.overdueColor : .secondary).frame(width: 24, height: 24)
                    .background(hoverDel ? WorkspaceDesignTokens.overdueColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous)).scaleEffect(hoverDel ? 1.05 : 1).contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }.buttonStyle(.plain).workspacePointingHand(showDelete).onHover { h in withAnimation(.easeOut(duration: 0.14)) { hoverDel = h } }
                .opacity(showDelete ? 1 : 0).allowsHitTesting(showDelete).help(L10n.t("删除子任务", "Delete subtask"))
        }
        .padding(.horizontal, 10).padding(.vertical, 4.5)
        .background(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).fill(hoverRow ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.panelBackground(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).stroke(isEditing ? accentColor.opacity(0.55) : WorkspaceDesignTokens.hairline(colorScheme), lineWidth: 1))
        .animation(.easeOut(duration: 0.14), value: hoverRow).onHover { h in withAnimation(.easeOut(duration: 0.14)) { hoverRow = h } }
    }
    private func commitRename() { guard isEditing else { return }; isEditing = false; let t = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty && t != subtask.title { onRename(t) } }
}

private struct DetailCustomPropertyEditor: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem, schema: DatabasePropertySchema, accentColor: Color, openURL: OpenURLAction
    @Environment(\.colorScheme) private var colorScheme
    @State private var textDraft = ""
    @State private var didSyncDraft = false
    @State private var isFieldFocused = false
    @State private var pendingCommitTask: Task<Void, Never>?
    @State private var isHoveringOpenURL = false

    private var currentValue: PropertyValue? { item.propertyValues[schema.id] }
    private func save(_ v: PropertyValue) { var u = store.allItems.first(where: { $0.id == item.id }) ?? item; u.propertyValues[schema.id] = v; store.saveItem(u) }

    var body: some View {
        Group {
            switch schema.type {
            case .text: propInput(L10n.t("空", "Empty"), maxWidth: 320, isNumber: false)
            case .number: propInput("0", maxWidth: 160, isNumber: true)
            case .select:
                let selId: UUID? = { if case .select(let id) = currentValue { return id }; return nil }()
                let opts = [WorkspaceSelectOption<UUID?>(value: nil, title: L10n.t("无", "None"), systemImage: "minus.circle", iconColor: .secondary)] + schema.options.enumerated().map { WorkspaceSelectOption(value: Optional($1.id), title: $1.label, dotColor: resolvedDetailAdaptiveTint(hex: $1.colorHex, colorScheme: colorScheme), isDividerBefore: $0 == 0) }
                WorkspaceSelectDropdown(selection: Binding(get: { selId }, set: { save(.select($0)) }), options: opts, style: .field(height: WorkspaceDesignTokens.controlHeight), placeholder: L10n.t("无", "None"), accentColor: accentColor, fillsWidth: true, searchablePlaceholder: L10n.t("搜索选项…", "Search options…"), minMenuWidth: 200, maxMenuWidth: 280).frame(maxWidth: 220, alignment: .leading)
            case .multiSelect:
                let ids: [UUID] = { if case .multiSelect(let v) = currentValue { return v }; return [] }()
                if schema.options.isEmpty { Text(L10n.t("尚未配置选项", "No options configured")).font(WorkspaceDesignTokens.pillBadgeFont(weight: .regular)).foregroundStyle(.secondary) }
                else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(schema.options) { opt in
                            let on = ids.contains(opt.id)
                            DetailPillBtn(isSelected: on, tint: resolvedDetailAdaptiveTint(hex: opt.colorHex, colorScheme: colorScheme), height: ItemDetailSheet.pillH) {
                                var next = ids; if let i = next.firstIndex(of: opt.id) { next.remove(at: i) } else { next.append(opt.id) }; save(.multiSelect(next))
                            } label: { HStack(spacing: 4) { if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }; Text(opt.label).font(WorkspaceDesignTokens.pillBadgeFont()).lineLimit(1) } }
                        }
                    }
                }
            case .date:
                let cur: Date? = { if case .date(let d) = currentValue { return d }; return nil }()
                HStack(spacing: 6) {
                    WorkspaceDueDateDropdownPill(dueDate: Binding(get: { cur }, set: { save(.date($0)) }), hasTime: .constant(false), allowsTimeSelection: false, placeholder: L10n.t("设置日期", "Set Date"), isCompleted: true, height: ItemDetailSheet.pillH, accentColor: accentColor, arrowEdge: .bottom, onDateAndTimeChange: { d, _ in save(.date(d)) })
                    if cur != nil { DetailPillBtn(isSelected: false, tint: .secondary, height: ItemDetailSheet.pillH) { save(.date(nil)) } label: { HStack(spacing: 3) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)); Text(L10n.t("清除", "Clear")).font(WorkspaceDesignTokens.pillBadgeFont()) } } }
                }
            case .checkbox:
                let checked: Bool = { if case .checkbox(let f) = currentValue { return f }; return false }()
                HStack(spacing: 8) { WorkspaceCapsuleSwitch(label: schema.name, isOn: Binding(get: { checked }, set: { save(.checkbox($0)) }), accentColor: accentColor); Text(checked ? L10n.t("已勾选", "Checked") : L10n.t("未勾选", "Unchecked")).font(WorkspaceDesignTokens.bodySecondaryFont()).foregroundStyle(checked ? .primary : .secondary) }
            case .url:
                let blue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
                HStack(spacing: 8) {
                    propInput("https://example.com", maxWidth: 260, isNumber: false)
                    if let parsed = ItemDetailSheet.normalizedURL(from: textDraft) {
                        Button { commitDraft(restoreOnInvalidNumber: false); openURL(parsed) } label: {
                            HStack(spacing: 4) { Text(L10n.t("打开", "Open")); Image(systemName: "arrow.up.right").font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold)) }
                                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).foregroundStyle(blue).padding(.horizontal, 10).frame(height: WorkspaceDesignTokens.controlHeight)
                                .background(blue.opacity(colorScheme == .dark ? (isHoveringOpenURL ? 0.25 : 0.17) : (isHoveringOpenURL ? 0.20 : 0.12)), in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                        }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringOpenURL = h } }
                    }
                }
            }
        }.onAppear { syncDraft(); didSyncDraft = true }.onChange(of: currentValue) { _, _ in if !isFieldFocused { syncDraft() } }.onDisappear { commitDraft(restoreOnInvalidNumber: false) }
    }

    private func propInput(_ placeholder: String, maxWidth: CGFloat, isNumber: Bool) -> some View {
        DetailInlineInput(text: $textDraft, placeholder: placeholder, maxWidth: maxWidth, isMonospaced: isNumber, isFocused: $isFieldFocused, accentColor: accentColor, onBlur: { commitDraft(restoreOnInvalidNumber: isNumber) }, onCancel: syncDraft, onSubmit: { commitDraft(restoreOnInvalidNumber: isNumber) })
            .onChange(of: textDraft) { _, _ in
                guard didSyncDraft, isFieldFocused else { return }; pendingCommitTask?.cancel()
                pendingCommitTask = Task { @MainActor in try? await Task.sleep(nanoseconds: 450_000_000); guard !Task.isCancelled else { return }; commitDraft(restoreOnInvalidNumber: false) }
            }
    }

    private func syncDraft() {
        let next: String
        switch (schema.type, currentValue) {
        case (.text, .text(let v)), (.url, .url(let v)): next = v
        case (.number, .number(let n)): next = ItemDetailSheet.formatNumber(n)
        case (.text, _), (.number, _), (.url, _): next = ""
        default: return
        }
        if textDraft != next { textDraft = next }
    }

    private func commitDraft(restoreOnInvalidNumber: Bool) {
        pendingCommitTask?.cancel(); pendingCommitTask = nil; guard didSyncDraft else { return }
        guard var u = store.allItems.first(where: { $0.id == item.id }) else { return }; let ex = u.propertyValues[schema.id]
        switch schema.type {
        case .text:
            let old = { if case .text(let v) = ex { return v }; return "" }(); guard textDraft != old else { return }
            if textDraft.isEmpty { u.propertyValues.removeValue(forKey: schema.id) } else { u.propertyValues[schema.id] = .text(textDraft) }; store.saveItem(u)
        case .number:
            let old: Double? = { if case .number(let n) = ex { return n }; return nil }(), t = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { guard old != nil else { return }; u.propertyValues.removeValue(forKey: schema.id); store.saveItem(u) }
            else if let n = Double(t) { guard old != n else { return }; u.propertyValues[schema.id] = .number(n); store.saveItem(u) }
            else if restoreOnInvalidNumber { syncDraft() }
        case .url:
            let old = { if case .url(let v) = ex { return v }; return "" }(), t = textDraft.trimmingCharacters(in: .whitespacesAndNewlines); guard t != old else { return }
            if t.isEmpty { u.propertyValues.removeValue(forKey: schema.id) } else { u.propertyValues[schema.id] = .url(t) }; store.saveItem(u)
        default: break
        }
    }
}

private struct DetailInlineInput: View {
    @Binding var text: String
    let placeholder: String, maxWidth: CGFloat?
    var isMonospaced = false, focusToken = 0
    @Binding var isFocused: Bool
    let accentColor: Color
    var onBlur: (() -> Void)?
    let onCancel: () -> Void, onSubmit: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            #if canImport(AppKit)
            WorkspaceCommitTextField(text: $text, placeholder: placeholder, font: isMonospaced ? .monospacedDigitSystemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular) : .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular), focusToken: focusToken, onFocusChange: { f in let was = isFocused; isFocused = f; if was && !f { onBlur?() } }, onCancel: onCancel, onSubmit: onSubmit)
            #else
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(isMonospaced ? .system(size: WorkspaceDesignTokens.bodySecondary, design: .monospaced) : WorkspaceDesignTokens.bodySecondaryFont()).onSubmit(onSubmit)
            #endif
        }.frame(height: 19).padding(.horizontal, 9).frame(maxWidth: maxWidth, minHeight: ItemDetailSheet.pillH, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).fill(WorkspaceDesignTokens.cardBackground(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous).stroke(isFocused ? accentColor.opacity(0.60) : WorkspaceDesignTokens.border(colorScheme), lineWidth: 1))
            .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}

private struct DetailPillBtn<LabelContent: View>: View {
    let isSelected: Bool, tint: Color, height: CGFloat, action: () -> Void
    @ViewBuilder let label: () -> LabelContent
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    var body: some View {
        Button(action: action) {
            label().foregroundStyle(isSelected ? Color.white : (isHovering ? Color.primary : Color.secondary)).padding(.horizontal, 10).frame(height: height)
                .background(isSelected ? (isHovering ? tint.opacity(0.88) : tint) : (isHovering ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme)), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }
    }
}
private struct DetailColorSwatchButton: View {
    let name: String, hex: String, isSelected: Bool, action: () -> Void
    @State private var isHovering = false
    var body: some View {
        Button(action: action) {
            Circle().fill(Color(wsHex: hex)).frame(width: 20, height: 20).scaleEffect(isHovering ? 1.12 : 1)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0))
                .overlay(Circle().stroke(Color.primary.opacity(isSelected ? 0.85 : (isHovering ? 0.35 : 0)), lineWidth: 1.5).padding(-2)).contentShape(Circle())
        }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(WorkspaceDesignTokens.microSpring) { isHovering = h } }.help(name)
    }
}
private struct DetailTagChip: View {
    let tag: String, accentColor: Color, onRemove: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    var body: some View {
        HStack(spacing: 4) {
            Text("#\(tag)").font(WorkspaceDesignTokens.pillBadgeFont())
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).frame(width: 16, height: 16)
                    .background(isHovering ? accentColor.opacity(0.24) : Color.clear, in: Circle()).scaleEffect(isHovering ? 1.08 : 1).contentShape(Circle())
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }.help(L10n.t("移除标签 #\(tag)", "Remove tag #\(tag)"))
        }.foregroundStyle(accentColor).padding(.leading, 9).padding(.trailing, 5).frame(height: ItemDetailSheet.pillH).background(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
    }
}
#if canImport(AppKit)
@MainActor private final class ItemDetailKeyMonitorController: ObservableObject {
    var handler: ((NSEvent) -> NSEvent?)?; weak var hostWindow: NSWindow?; nonisolated(unsafe) private var monitor: Any?
    func update(_ h: @escaping (NSEvent) -> NSEvent?) { handler = h; if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.handler?(e) ?? e } } }
    func tearDown() { handler = nil; if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}
private final class DetailSheetWindowObserverView: NSView {
    weak var controller: ItemDetailKeyMonitorController?; var onWindowChange: ((NSWindow?) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); onWindowChange?(window) }
    override func viewWillMove(toWindow newWindow: NSWindow?) { if newWindow == nil { onWindowChange?(nil) }; super.viewWillMove(toWindow: newWindow) }
}
private struct DetailSheetWindowObserverRepresentable: NSViewRepresentable {
    let controller: ItemDetailKeyMonitorController, onKeyDown: (NSEvent) -> NSEvent?
    func makeNSView(context: Context) -> DetailSheetWindowObserverView { let v = DetailSheetWindowObserverView(frame: .zero); bind(v); return v }
    func updateNSView(_ nsView: DetailSheetWindowObserverView, context: Context) { bind(nsView) }
    static func dismantleNSView(_ nsView: DetailSheetWindowObserverView, coordinator: ()) { nsView.onWindowChange = nil; nsView.controller?.tearDown(); nsView.controller = nil }
    private func bind(_ v: DetailSheetWindowObserverView) { v.controller = controller; let c = controller; v.onWindowChange = { [weak c] in c?.hostWindow = $0 }; if let w = v.window { controller.hostWindow = w }; controller.update(onKeyDown) }
}
#endif
