import SwiftUI
import AexusCore
import AexusWorkspace

public struct SmartFolderEditorSheet: View {
    public let existingFolder: SmartFolder?; public let allFolders: [Folder]; public let availableTags: [String]
    public let onSave: (SmartFolder) -> Void; public let onCancel: () -> Void
    @State private var name: String; @State private var selectedIcon: String; @State private var matchMode: SmartMatchMode
    @State private var rows: [EditableRuleRow]; @State private var showIconPicker = false
    private static let accentHex = AppleNotesTheme.defaultAccentHex; private static let accent = AppleNotesTheme.goldenYellow
    private static let symbolChoices = [
        "gearshape.fill", "tag.fill", "checklist", "pin.fill", "lock.fill", "paperclip", "link", "star.fill",
        "flame.fill", "bolt.fill", "sparkles", "bookmark.fill", "calendar", "clock.fill", "doc.text.fill", "folder.fill",
        "briefcase.fill", "lightbulb.fill", "hammer.fill", "tray.full.fill", "magnifyingglass", "heart.fill", "flag.fill", "graduationcap.fill"
    ]

    public init(
        existingFolder: SmartFolder?, allFolders: [Folder], availableTags: [String],
        onSave: @escaping (SmartFolder) -> Void, onCancel: @escaping () -> Void
    ) {
        self.existingFolder = existingFolder; self.allFolders = allFolders; self.availableTags = availableTags
        self.onSave = onSave; self.onCancel = onCancel
        _name = State(initialValue: existingFolder?.name ?? "")
        _selectedIcon = State(initialValue: existingFolder?.icon ?? "sparkles")
        _matchMode = State(initialValue: existingFolder?.matchMode ?? .all)
        let fid = allFolders.first?.id
        _rows = State(initialValue: existingFolder.flatMap { $0.rules.isEmpty ? nil : $0.rules.map { EditableRuleRow(from: $0, fallback: fid) } }
            ?? [EditableRuleRow(kind: .tag, folderId: fid)])
    }

    public var body: some View {
        VStack(spacing: 0) {
            AexusModalHeaderBar(
                title: existingFolder == nil ? L10n.t("新建智能文件夹", "New Smart Folder") : L10n.t("编辑智能文件夹", "Edit Smart Folder"),
                subtitle: L10n.t("设定自动收录笔记的条件。", "Automatically collect notes matching your rules."),
                systemImage: "folder.badge.gearshape", accentColor: Self.accent
            )
            HairlineDivider(axis: .horizontal)
            identityAndMatchBar
            HairlineDivider(axis: .horizontal)
            rulesScrollSection
            querySummaryStrip
            modalFooter
        }
        .frame(width: 620).frame(minHeight: 480, maxHeight: 650).background(AexusTokens.warmCanvasBackdrop)
    }

    private var identityAndMatchBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { showIconPicker.toggle() } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).fill(Self.accent.opacity(0.16)).frame(width: 42, height: 42)
                            .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(Self.accent.opacity(0.38), lineWidth: 1))
                        Image(systemName: selectedIcon).font(.system(size: 18, weight: .semibold)).foregroundStyle(Self.accent).frame(width: 42, height: 42)
                        Image(systemName: "chevron.down.circle.fill").font(.system(size: 11)).foregroundStyle(Self.accent)
                            .background(Circle().fill(AexusTokens.elevatedCard)).offset(x: 3, y: 3)
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.md))
                .aexusPointingHand().help(L10n.t("选择文件夹图标", "Choose folder icon"))
                .popover(isPresented: $showIconPicker, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("选择图标", "CHOOSE ICON")).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(AexusTokens.secondaryInk)
                        AexusSymbolGridPicker(symbols: Self.symbolChoices, selection: $selectedIcon, accentColor: Self.accent, accentHex: Self.accentHex, columnsCount: 6, cellSize: 36) { showIconPicker = false }
                    }.padding(14).background(AexusTokens.elevatedCard)
                }
                AexusStyledInputField(L10n.t("智能文件夹名称", "Smart Folder Name"), text: $name, leadingIcon: "folder.badge.gearshape", accentColor: Self.accent) { if canSave { saveSmartFolder() } }
            }
            HStack(spacing: 10) {
                Text(L10n.t("匹配方式", "Match")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                AexusSegmentedControl(
                    selection: $matchMode,
                    options: [
                        AexusSegmentOption(value: SmartMatchMode.all, title: L10n.t("满足全部条件", "All Rules"), systemImage: "checkmark.circle"),
                        AexusSegmentOption(value: SmartMatchMode.any, title: L10n.t("满足任一条件", "Any Rule"), systemImage: "circle.grid.cross")
                    ], accentColor: Self.accent, isCompact: true
                )
                Spacer()
                AexusCapsuleButton(L10n.t("添加条件", "Add Rule"), systemImage: "plus", variant: .tinted(accent: Self.accent), isCompact: true, tooltip: L10n.t("添加一个筛选条件", "Add a filter rule")) {
                    withAnimation(AexusMotion.snappySpring) { rows.append(EditableRuleRow(kind: .textContains, folderId: allFolders.first?.id)) }
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, 14).background(AexusTokens.elevatedCard.opacity(0.6))
    }

    private var rulesScrollSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if existingFolder == nil { presetsBar.padding(.bottom, 2) }
                ForEach($rows) { $row in
                    HStack(spacing: 10) {
                        WorkspaceSelectDropdown(
                            selection: $row.kind,
                            options: EditableRuleKind.allCases.map { WorkspaceSelectOption(value: $0, title: $0.displayName, systemImage: $0.iconName) },
                            style: .field(height: 30), accentColor: Self.accent, fillsWidth: true, minMenuWidth: 190
                        ).frame(width: 168)
                        ruleValueEditor(row: $row).frame(maxWidth: .infinity, alignment: .leading)
                        AexusIconToolbarButton(systemImage: "minus.circle", tooltip: L10n.t("移除此条件", "Remove rule"), isDisabled: rows.count <= 1, accentColor: Self.accent, size: CGSize(width: 26, height: 26)) {
                            let id = row.id; withAnimation(AexusMotion.snappySpring) { if rows.count > 1 { rows.removeAll { $0.id == id } } }
                        }.accessibilityLabel(L10n.t("移除此条件", "Remove rule"))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).fill(AexusTokens.elevatedCard))
                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
                }
            }.padding(.horizontal, 20).padding(.vertical, 16)
        }
    }

    private var presetsBar: some View {
        let fid = allFolders.first?.id
        return HStack(spacing: 6) {
            Text(L10n.t("快速填充", "Presets")).font(.system(size: 11, weight: .semibold)).foregroundStyle(AexusTokens.tertiaryInk)
            presetBtn(L10n.t("未完成任务", "Open Tasks"), "checklist", L10n.t("筛选含未完成清单项的笔记", "Match notes with unchecked checklist items"), L10n.t("未完成任务", "Open Tasks"), "checklist", .all, [EditableRuleRow(kind: .checklist, checklist: .hasUnchecked, folderId: fid)])
            presetBtn(L10n.t("近 7 天编辑", "Edited 7d"), "clock", L10n.t("筛选近 7 天编辑的笔记", "Match notes edited in the last 7 days"), L10n.t("本周编辑", "Edited This Week"), "clock.fill", .all, [EditableRuleRow(kind: .editedWithinDays, days: 7, folderId: fid)])
            presetBtn(L10n.t("置顶或含链接", "Pinned / Linked"), "pin.fill", L10n.t("筛选置顶或含链接的笔记", "Match pinned or linked notes"), L10n.t("重点笔记", "Key Notes"), "pin.fill", .any, [EditableRuleRow(kind: .isPinned, folderId: fid), EditableRuleRow(kind: .hasLinks, folderId: fid)])
            presetBtn(L10n.t("附件", "Attachments"), "paperclip", L10n.t("筛选包含附件的笔记", "Match notes with attachments"), L10n.t("含附件的笔记", "With Attachments"), "paperclip", .all, [EditableRuleRow(kind: .hasAttachments, folderId: fid)])
            Spacer(minLength: 0)
        }
    }

    private func presetBtn(_ title: String, _ icon: String, _ tip: String, _ defName: String, _ fIcon: String, _ mode: SmartMatchMode, _ rules: [EditableRuleRow]) -> some View {
        AexusCapsuleButton(title, systemImage: icon, variant: .secondary, isCompact: true, tooltip: tip) {
            withAnimation(AexusMotion.snappySpring) {
                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = defName }
                selectedIcon = fIcon; matchMode = mode; rows = rules
            }
        }
    }

    @ViewBuilder
    private func ruleValueEditor(row: Binding<EditableRuleRow>) -> some View {
        switch row.wrappedValue.kind {
        case .tag:
            HStack(spacing: 6) {
                AexusStyledInputField(L10n.t("输入标签", "Enter tag"), text: row.tagValue, leadingIcon: "number", accentColor: Self.accent)
                if !availableTags.isEmpty {
                    WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 180) { isOpen in
                        HStack(spacing: 4) { Image(systemName: "tag.fill").font(.system(size: 11, weight: .semibold)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                            .foregroundStyle(Self.accent).padding(.horizontal, 8).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).fill(Self.accent.opacity(isOpen ? 0.20 : 0.12)))
                    } content: { dismiss in
                        WorkspaceDropdownSectionHeader(L10n.t("现有标签", "Existing Tags"))
                        ForEach(availableTags, id: \.self) { tag in
                            WorkspaceDropdownRow(title: "#\(tag)", systemImage: "number", isSelected: row.wrappedValue.tagValue == tag, accentColor: Self.accent) { row.wrappedValue.tagValue = tag; dismiss() }
                        }
                    }.aexusPointingHand().help(L10n.t("从现有标签中选择", "Pick from existing tags"))
                }
            }
        case .createdWithinDays, .editedWithinDays:
            HStack(spacing: 6) {
                Text("≤").font(.system(size: 12, weight: .semibold)).foregroundStyle(AexusTokens.secondaryInk)
                TextField("7", value: row.daysValue, format: .number).textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center)
                    .padding(.horizontal, 6).padding(.vertical, 5).frame(width: 48)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))
                Text(L10n.t("天", "days")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk)
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    ForEach([1, 7, 30, 90], id: \.self) { d in
                        AexusCapsuleButton(L10n.t("\(d) 天", "\(d)d"), variant: row.wrappedValue.daysValue == d ? .tinted(accent: Self.accent) : .ghost, isCompact: true, tooltip: L10n.t("近 \(d) 天", "Last \(d) \(d == 1 ? "day" : "days")")) { row.wrappedValue.daysValue = d }
                    }
                }
            }
        case .checklist:
            WorkspaceSelectDropdown(selection: row.checklistFilter, options: [
                WorkspaceSelectOption(value: ChecklistFilter.any, title: L10n.t("任意清单", "Any Checklist"), systemImage: "checklist"),
                WorkspaceSelectOption(value: ChecklistFilter.hasUnchecked, title: L10n.t("有未完成项", "Has Unchecked"), systemImage: "circle"),
                WorkspaceSelectOption(value: ChecklistFilter.allChecked, title: L10n.t("全部完成", "All Completed"), systemImage: "checkmark.circle.fill")
            ], style: .field(height: 30), accentColor: Self.accent, fillsWidth: true)
        case .hasAttachments:
            WorkspaceSelectDropdown(selection: row.attachmentFilter, options: AttachmentRuleChoice.allCases.map { WorkspaceSelectOption(value: $0, title: $0.displayName, systemImage: $0.iconName) }, style: .field(height: 30), accentColor: WorkspaceDesignTokens.accentBlue, fillsWidth: true)
        case .inFolder:
            if allFolders.isEmpty {
                Text(L10n.t("没有可选文件夹", "No folders available")).font(.system(size: 12)).foregroundStyle(AexusTokens.tertiaryInk)
            } else {
                WorkspaceSelectDropdown(
                    selection: Binding<UUID>(get: { row.wrappedValue.folderId.flatMap { id in allFolders.contains { $0.id == id } ? id : nil } ?? allFolders[0].id }, set: { row.wrappedValue.folderId = $0 }),
                    options: allFolders.map { WorkspaceSelectOption(value: $0.id, title: $0.name, systemImage: $0.icon.isEmpty ? "folder" : $0.icon) },
                    style: .field(height: 30), accentColor: Self.accent, fillsWidth: true, searchablePlaceholder: L10n.t("查找文件夹…", "Filter folders…")
                )
            }
        case .isPinned: boolDropdown(row.boolValue, L10n.t("已置顶", "Pinned"), "pin.fill", L10n.t("未置顶", "Not Pinned"), "pin.slash")
        case .isLocked: boolDropdown(row.boolValue, L10n.t("已锁定", "Locked"), "lock.fill", L10n.t("未锁定", "Unlocked"), "lock.open")
        case .isQuickNote: boolDropdown(row.boolValue, L10n.t("速记", "Quick Note"), "bolt.fill", L10n.t("普通笔记", "Regular Note"), "doc.text")
        case .hasLinks: boolDropdown(row.boolValue, L10n.t("包含链接", "Has Links"), "link", L10n.t("不含链接", "No Links"), "xmark.circle")
        case .textContains: AexusStyledInputField(L10n.t("关键词或短语…", "Keyword or phrase…"), text: row.textValue, leadingIcon: "magnifyingglass", accentColor: Self.accent)
        }
    }

    private func boolDropdown(_ b: Binding<Bool>, _ tT: String, _ tI: String, _ fT: String, _ fI: String) -> some View {
        WorkspaceSelectDropdown(selection: b, options: [WorkspaceSelectOption(value: true, title: tT, systemImage: tI), WorkspaceSelectOption(value: false, title: fT, systemImage: fI)], style: .field(height: 30), accentColor: Self.accent, fillsWidth: true)
    }

    private var querySummaryStrip: some View {
        let summaries = rows.compactMap { $0.summaryText(folders: allFolders) }, incomplete = summaries.count != rows.count
        return HStack(spacing: 8) {
            Image(systemName: incomplete ? "info.circle.fill" : "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(incomplete ? .orange : Self.accent)
            if incomplete { Text(L10n.t("请补全或移除未填写的条件。", "Complete or remove any unfinished rules.")).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk) }
            else {
                Text(matchMode == .all ? L10n.t("全部条件", "ALL") : L10n.t("任一条件", "ANY")).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(AexusTokens.tertiaryInk)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(summaries.enumerated()), id: \.offset) { _, chip in
                            Text(chip).font(.system(size: 11, weight: .medium)).foregroundStyle(AexusTokens.primaryInk).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(AexusTokens.subtleControlFill)).overlay(Capsule().strokeBorder(AexusTokens.hairline, lineWidth: 0.65))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 20).padding(.vertical, 10).background(AexusTokens.sidebarSurface)
    }

    private var modalFooter: some View {
        AexusModalFooterBar {
            ZStack { Button("") { onCancel() }.buttonStyle(.plain).keyboardShortcut(.cancelAction); Button("") { saveSmartFolder() }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command).disabled(!canSave) }.opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
            HStack(spacing: 10) {
                AexusCapsuleButton(L10n.t("取消", "Cancel"), shortcutHint: "Esc", variant: .ghost, tooltip: L10n.t("放弃更改", "Discard changes"), action: onCancel)
                AexusCapsuleButton(existingFolder == nil ? L10n.t("创建智能文件夹", "Create Smart Folder") : L10n.t("保存更改", "Save Changes"), systemImage: "checkmark.circle.fill", shortcutHint: "⌘↩", variant: .primary(accent: Self.accent, accentHex: Self.accentHex), isDisabled: !canSave, tooltip: L10n.t("保存智能文件夹", "Save Smart Folder"), action: saveSmartFolder)
            }
        }
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rows.compactMap { $0.toRule(fallback: allFolders.first?.id) }.count == rows.count }

    private func saveSmartFolder() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines), built = rows.compactMap { $0.toRule(fallback: allFolders.first?.id) }
        guard !trimmed.isEmpty, built.count == rows.count else { return }
        let now = Date()
        onSave(SmartFolder(id: existingFolder?.id ?? UUID(), name: trimmed, icon: selectedIcon, matchMode: matchMode, rules: built, createdAt: existingFolder?.createdAt ?? now, updatedAt: now))
    }
}

private enum EditableRuleKind: String, CaseIterable, Identifiable {
    case tag, createdWithinDays, editedWithinDays, checklist, hasAttachments, inFolder, isPinned, isLocked, isQuickNote, hasLinks, textContains
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .tag: L10n.t("标签", "Tag"); case .createdWithinDays: L10n.t("创建日期", "Date Created"); case .editedWithinDays: L10n.t("编辑日期", "Date Edited")
        case .checklist: L10n.t("清单", "Checklist"); case .hasAttachments: L10n.t("附件", "Attachments"); case .inFolder: L10n.t("文件夹", "Folder")
        case .isPinned: L10n.t("置顶笔记", "Pinned"); case .isLocked: L10n.t("锁定笔记", "Locked"); case .isQuickNote: L10n.t("速记", "Quick Note")
        case .hasLinks: L10n.t("链接", "Links"); case .textContains: L10n.t("正文包含", "Text Contains")
        }
    }
    var iconName: String {
        switch self {
        case .tag: "number"; case .createdWithinDays: "calendar.badge.plus"; case .editedWithinDays: "clock"; case .checklist: "checklist"
        case .hasAttachments: "paperclip"; case .inFolder: "folder"; case .isPinned: "pin"; case .isLocked: "lock"
        case .isQuickNote: "bolt"; case .hasLinks: "link"; case .textContains: "text.magnifyingglass"
        }
    }
}

private enum AttachmentRuleChoice: String, CaseIterable, Identifiable {
    case any, image, pdf, audio, sketch, file
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .any: L10n.t("任意附件", "Any Attachment"); case .image: L10n.t("照片和图像", "Photos & Images"); case .pdf: L10n.t("PDF 文档", "PDF Documents")
        case .audio: L10n.t("录音", "Audio Recordings"); case .sketch: L10n.t("手绘", "Sketches"); case .file: L10n.t("文件", "Files")
        }
    }
    var iconName: String { switch self { case .any: "paperclip"; case .image: "photo"; case .pdf: "doc.richtext"; case .audio: "waveform"; case .sketch: "scribble"; case .file: "doc" } }
    var attachmentKind: AttachmentKind? { switch self { case .any: nil; case .image: .image; case .pdf: .pdf; case .audio: .audio; case .sketch: .sketch; case .file: .file } }
    init(from k: AttachmentKind?) { switch k { case nil: self = .any; case .image: self = .image; case .pdf: self = .pdf; case .audio: self = .audio; case .sketch: self = .sketch; case .file: self = .file } }
}

private struct EditableRuleRow: Identifiable {
    var id = UUID(); var kind: EditableRuleKind = .tag; var tagValue = ""; var daysValue = 7
    var checklistFilter: ChecklistFilter = .hasUnchecked; var attachmentFilter: AttachmentRuleChoice = .any
    var folderId: UUID? = nil; var boolValue = true; var textValue = ""

    init(from rule: SmartFolderRule, fallback: UUID?) {
        self.folderId = fallback; self.checklistFilter = .any
        switch rule {
        case .tag(let v): kind = .tag; tagValue = v; case .createdWithinDays(let d): kind = .createdWithinDays; daysValue = max(1, d)
        case .editedWithinDays(let d): kind = .editedWithinDays; daysValue = max(1, d); case .checklist(let f): kind = .checklist; checklistFilter = f
        case .hasAttachments(let k): kind = .hasAttachments; attachmentFilter = AttachmentRuleChoice(from: k); case .inFolder(let fid): kind = .inFolder; folderId = fid
        case .isPinned(let v): kind = .isPinned; boolValue = v; case .isLocked(let v): kind = .isLocked; boolValue = v
        case .isQuickNote(let v): kind = .isQuickNote; boolValue = v; case .hasLinks(let v): kind = .hasLinks; boolValue = v
        case .textContains(let s): kind = .textContains; textValue = s
        }
    }

    init(kind: EditableRuleKind = .tag, days: Int = 7, checklist: ChecklistFilter = .hasUnchecked, folderId: UUID? = nil) {
        self.kind = kind; self.daysValue = days; self.checklistFilter = checklist; self.folderId = folderId
    }

    func toRule(fallback: UUID?) -> SmartFolderRule? {
        switch kind {
        case .tag: let t = tagValue.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)); return t.isEmpty ? nil : .tag(t)
        case .createdWithinDays: return .createdWithinDays(max(1, daysValue)); case .editedWithinDays: return .editedWithinDays(max(1, daysValue))
        case .checklist: return .checklist(checklistFilter); case .hasAttachments: return .hasAttachments(attachmentFilter.attachmentKind)
        case .inFolder: return (folderId ?? fallback).map { .inFolder($0) }; case .isPinned: return .isPinned(boolValue)
        case .isLocked: return .isLocked(boolValue); case .isQuickNote: return .isQuickNote(boolValue); case .hasLinks: return .hasLinks(boolValue)
        case .textContains: let s = textValue.trimmingCharacters(in: .whitespacesAndNewlines); return s.isEmpty ? nil : .textContains(s)
        }
    }

    func summaryText(folders: [Folder]) -> String? {
        guard let rule = toRule(fallback: folders.first?.id) else { return nil }
        switch rule {
        case .tag(let t): return "#\(t)"; case .createdWithinDays(let d): return L10n.t("近 \(d) 天创建", "Created ≤ \(d)d")
        case .editedWithinDays(let d): return L10n.t("近 \(d) 天编辑", "Edited ≤ \(d)d")
        case .checklist(let f): switch f { case .any: return L10n.t("含清单", "Has checklist"); case .hasUnchecked: return L10n.t("有未完成项", "Open items"); case .allChecked: return L10n.t("清单全部完成", "All checked") }
        case .hasAttachments(let k): return k.map { let l = AttachmentRuleChoice(from: $0).displayName; return L10n.t("含 \(l)", "Has \(l)") } ?? L10n.t("有附件", "Has attachments")
        case .inFolder(let fid): let n = folders.first { $0.id == fid }?.name ?? L10n.t("文件夹", "Folder"); return L10n.t("位于 \(n)", "In \(n)")
        case .isPinned(let v): return v ? L10n.t("已置顶", "Pinned") : L10n.t("未置顶", "Not pinned")
        case .isLocked(let v): return v ? L10n.t("已锁定", "Locked") : L10n.t("未锁定", "Unlocked")
        case .isQuickNote(let v): return v ? L10n.t("速记", "Quick Note") : L10n.t("普通笔记", "Regular Note")
        case .hasLinks(let v): return v ? L10n.t("有链接", "Has links") : L10n.t("无链接", "No links")
        case .textContains(let s): return L10n.t("“\(s)”", "\"\(s)\"")
        }
    }
}
