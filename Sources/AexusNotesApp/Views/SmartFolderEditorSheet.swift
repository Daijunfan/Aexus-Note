import SwiftUI
import AexusCore
import AexusWorkspace

/// Commercial Smart Folder Rule Builder featuring live sidebar badge preview, matched-geometry
/// Match All / Match Any segmented toggle, animated rule cards, and quick day/tag preset chips.
public struct SmartFolderEditorSheet: View {
    public let existingFolder: SmartFolder?
    public let allFolders: [Folder]
    public let availableTags: [String]
    public let onSave: (SmartFolder) -> Void
    public let onCancel: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var name: String
    @State private var selectedIcon: String
    @State private var matchMode: SmartMatchMode
    @State private var rows: [EditableRuleRow]
    @State private var showIconPicker: Bool = false
    @State private var isIconButtonHovered: Bool = false
    @State private var hoveredRuleRowId: UUID?

    private static let goldenAccentHex = AppleNotesTheme.defaultAccentHex
    private static let goldenAccent = AppleNotesTheme.goldenYellow

    private static let symbolChoices: [String] = [
        "gearshape.fill", "tag.fill", "checklist", "pin.fill",
        "lock.fill", "paperclip", "link", "star.fill",
        "flame.fill", "bolt.fill", "sparkles", "bookmark.fill",
        "calendar", "clock.fill", "doc.text.fill", "folder.fill",
        "briefcase.fill", "lightbulb.fill", "hammer.fill", "tray.full.fill",
        "magnifyingglass", "heart.fill", "flag.fill", "graduationcap.fill"
    ]

    private static let quickDayPresets: [Int] = [1, 7, 30, 90]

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
        _selectedIcon = State(initialValue: existingFolder?.icon ?? "sparkles")
        _matchMode = State(initialValue: existingFolder?.matchMode ?? .all)

        let defaultFolderId = allFolders.first?.id
        if let existing = existingFolder, !existing.rules.isEmpty {
            _rows = State(initialValue: existing.rules.map { EditableRuleRow(from: $0, fallbackFolderId: defaultFolderId) })
        } else {
            _rows = State(initialValue: [EditableRuleRow(kind: .tag, folderId: defaultFolderId)])
        }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            modalHeader
            HairlineDivider(axis: .horizontal)
            identityAndMatchBar
            HairlineDivider(axis: .horizontal)
            rulesScrollSection
            querySummaryStrip
            modalFooter
        }
        .frame(width: 620)
        .frame(minHeight: 480, maxHeight: 650)
        .background(AexusTokens.warmCanvasBackdrop)
    }

    // MARK: - Header with Live Sidebar Pill Preview

    private var modalHeader: some View {
        AexusModalHeaderBar(
            title: existingFolder == nil
                ? L10n.t("新建智能文件夹", "New Smart Folder")
                : L10n.t("编辑智能文件夹", "Edit Smart Folder"),
            subtitle: L10n.t("设定自动收录笔记的条件。", "Automatically collect notes matching your rules."),
            systemImage: "folder.badge.gearshape",
            accentColor: Self.goldenAccent
        )
    }

    // MARK: - Icon + Name + Match All/Any Bar

    private var identityAndMatchBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    showIconPicker.toggle()
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .fill(Self.goldenAccent.opacity(isIconButtonHovered ? 0.24 : 0.16))
                            .frame(width: 42, height: 42)
                            .overlay(
                                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                    .strokeBorder(Self.goldenAccent.opacity(isIconButtonHovered ? 0.65 : 0.38), lineWidth: 1)
                            )

                        Image(systemName: selectedIcon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Self.goldenAccent)
                            .frame(width: 42, height: 42)

                        Image(systemName: "chevron.down.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Self.goldenAccent)
                            .background(Circle().fill(AexusTokens.elevatedCard))
                            .offset(x: 3, y: 3)
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.md))
                .aexusPointingHand()
                .onHover { isIconButtonHovered = $0 }
                .help(L10n.t("选择文件夹图标", "Choose folder icon"))
                .popover(isPresented: $showIconPicker, arrowEdge: .bottom) {
                    iconPickerPopover
                }

                AexusStyledInputField(
                    L10n.t("智能文件夹名称", "Smart Folder Name"),
                    text: $name,
                    leadingIcon: "folder.badge.gearshape",
                    accentColor: Self.goldenAccent
                ) {
                    if canSave {
                        saveSmartFolder()
                    }
                }
            }

            HStack(spacing: 10) {
                Text(L10n.t("匹配方式", "Match"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AexusTokens.secondaryInk)

                AexusSegmentedControl(
                    selection: $matchMode,
                    options: [
                        AexusSegmentOption(value: SmartMatchMode.all, title: L10n.t("满足全部条件", "All Rules"), systemImage: "checkmark.circle"),
                        AexusSegmentOption(value: SmartMatchMode.any, title: L10n.t("满足任一条件", "Any Rule"), systemImage: "circle.grid.cross")
                    ],
                    accentColor: Self.goldenAccent,
                    isCompact: true
                )

                Spacer()

                AexusCapsuleButton(
                    L10n.t("添加条件", "Add Rule"),
                    systemImage: "plus",
                    variant: .tinted(accent: Self.goldenAccent),
                    isCompact: true,
                    tooltip: L10n.t("添加一个筛选条件", "Add a filter rule")
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        addRule()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AexusTokens.elevatedCard.opacity(0.6))
    }

    private var iconPickerPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("选择图标", "CHOOSE ICON"))
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(AexusTokens.secondaryInk)

            AexusSymbolGridPicker(
                symbols: Self.symbolChoices,
                selection: $selectedIcon,
                accentColor: Self.goldenAccent,
                accentHex: Self.goldenAccentHex,
                columnsCount: 6,
                cellSize: 36
            ) {
                showIconPicker = false
            }
        }
        .padding(14)
        .background(AexusTokens.elevatedCard)
    }

    // MARK: - Animated Rules List

    private var rulesScrollSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if existingFolder == nil {
                    quickStarterBlueprintsBar
                        .padding(.bottom, 2)
                }

                ForEach(rows) { rowItem in
                    if let rowBinding = binding(for: rowItem.id) {
                        ruleCardRow(row: rowBinding)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.96).combined(with: .opacity),
                                removal: .scale(scale: 0.95).combined(with: .opacity)
                            ))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private var quickStarterBlueprintsBar: some View {
        HStack(spacing: 6) {
            Text(L10n.t("快速填充", "Presets"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AexusTokens.tertiaryInk)

            AexusCapsuleButton(
                L10n.t("未完成任务", "Open Tasks"),
                systemImage: "checklist",
                variant: .secondary,
                isCompact: true,
                tooltip: L10n.t("筛选含未完成清单项的笔记", "Match notes with unchecked checklist items")
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        name = L10n.t("未完成任务", "Open Tasks")
                    }
                    selectedIcon = "checklist"
                    matchMode = .all
                    rows = [EditableRuleRow(kind: .checklist, checklistFilter: .hasUnchecked, folderId: allFolders.first?.id)]
                }
            }

            AexusCapsuleButton(
                L10n.t("近 7 天编辑", "Edited 7d"),
                systemImage: "clock",
                variant: .secondary,
                isCompact: true,
                tooltip: L10n.t("筛选近 7 天编辑的笔记", "Match notes edited in the last 7 days")
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        name = L10n.t("本周编辑", "Edited This Week")
                    }
                    selectedIcon = "clock.fill"
                    matchMode = .all
                    rows = [EditableRuleRow(kind: .editedWithinDays, daysValue: 7, folderId: allFolders.first?.id)]
                }
            }

            AexusCapsuleButton(
                L10n.t("置顶或含链接", "Pinned / Linked"),
                systemImage: "pin.fill",
                variant: .secondary,
                isCompact: true,
                tooltip: L10n.t("筛选置顶或含链接的笔记", "Match pinned or linked notes")
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        name = L10n.t("重点笔记", "Key Notes")
                    }
                    selectedIcon = "pin.fill"
                    matchMode = .any
                    rows = [
                        EditableRuleRow(kind: .isPinned, folderId: allFolders.first?.id, boolValue: true),
                        EditableRuleRow(kind: .hasLinks, folderId: allFolders.first?.id, boolValue: true)
                    ]
                }
            }

            AexusCapsuleButton(
                L10n.t("附件", "Attachments"),
                systemImage: "paperclip",
                variant: .secondary,
                isCompact: true,
                tooltip: L10n.t("筛选包含附件的笔记", "Match notes with attachments")
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        name = L10n.t("含附件的笔记", "With Attachments")
                    }
                    selectedIcon = "paperclip"
                    matchMode = .all
                    rows = [EditableRuleRow(kind: .hasAttachments, attachmentFilter: .any, folderId: allFolders.first?.id)]
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func binding(for id: UUID) -> Binding<EditableRuleRow>? {
        guard rows.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: {
                rows.first(where: { $0.id == id }) ?? EditableRuleRow()
            },
            set: { updated in
                if let idx = rows.firstIndex(where: { $0.id == id }) {
                    rows[idx] = updated
                }
            }
        )
    }

    private func ruleCardRow(row: Binding<EditableRuleRow>) -> some View {
        let rowId = row.wrappedValue.id
        let isHovered = (hoveredRuleRowId == rowId)

        return HStack(spacing: 10) {
            WorkspaceSelectDropdown(
                selection: row.kind,
                options: EditableRuleKind.allCases.map { kind in
                    WorkspaceSelectOption(
                        value: kind,
                        title: kind.displayName,
                        systemImage: kind.iconName
                    )
                },
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true,
                minMenuWidth: 190
            )
            .frame(width: 168)

            ruleValueEditor(row: row)
                .frame(maxWidth: .infinity, alignment: .leading)

            AexusIconToolbarButton(
                systemImage: "minus.circle",
                tooltip: L10n.t("移除此条件", "Remove rule"),
                isDisabled: rows.count <= 1,
                accentColor: Self.goldenAccent,
                size: CGSize(width: 26, height: 26)
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    removeRule(id: rowId)
                }
            }
            .accessibilityLabel(L10n.t("移除此条件", "Remove rule"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .fill(AexusTokens.elevatedCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .strokeBorder(
                    isHovered ? Self.goldenAccent.opacity(0.42) : AexusTokens.glassBorder,
                    lineWidth: isHovered ? 1.0 : 0.75
                )
        )
        .shadow(color: Color.black.opacity(isHovered ? 0.06 : 0.025), radius: 5, x: 0, y: 2)
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                if hovering {
                    hoveredRuleRowId = rowId
                } else if hoveredRuleRowId == rowId {
                    hoveredRuleRowId = nil
                }
            }
        }
    }

    @ViewBuilder
    private func ruleValueEditor(row: Binding<EditableRuleRow>) -> some View {
        switch row.wrappedValue.kind {
        case .tag:
            HStack(spacing: 6) {
                AexusStyledInputField(
                    L10n.t("输入标签", "Enter tag"),
                    text: row.tagValue,
                    leadingIcon: "number",
                    accentColor: Self.goldenAccent
                )

                if !availableTags.isEmpty {
                    WorkspacePopoverDropdown(
                        arrowEdge: .bottom,
                        minMenuWidth: 180
                    ) { isOpen in
                        HStack(spacing: 4) {
                            Image(systemName: "tag.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Self.goldenAccent)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                                .fill(isOpen ? Self.goldenAccent.opacity(0.20) : Self.goldenAccent.opacity(0.12))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                    } content: { dismiss in
                        WorkspaceDropdownSectionHeader(L10n.t("现有标签", "Existing Tags"))
                        ForEach(availableTags, id: \.self) { tag in
                            WorkspaceDropdownRow(
                                title: "#\(tag)",
                                systemImage: "number",
                                isSelected: row.wrappedValue.tagValue == tag,
                                accentColor: Self.goldenAccent
                            ) {
                                row.wrappedValue.tagValue = tag
                                dismiss()
                            }
                        }
                    }
                    .aexusPointingHand()
                    .help(L10n.t("从现有标签中选择", "Pick from existing tags"))
                }
            }

        case .createdWithinDays, .editedWithinDays:
            HStack(spacing: 6) {
                Text("≤")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AexusTokens.secondaryInk)

                TextField("7", value: row.daysValue, format: .number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .frame(width: 48)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))

                Text(L10n.t("天", "days"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.secondaryInk)

                Spacer(minLength: 2)

                HStack(spacing: 4) {
                    ForEach(Self.quickDayPresets, id: \.self) { preset in
                        let isSelected = row.wrappedValue.daysValue == preset
                        AexusCapsuleButton(
                            L10n.t("\(preset) 天", "\(preset)d"),
                            variant: isSelected ? .tinted(accent: Self.goldenAccent) : .ghost,
                            isCompact: true,
                            tooltip: L10n.t("近 \(preset) 天", "Last \(preset) \(preset == 1 ? "day" : "days")")
                        ) {
                            row.wrappedValue.daysValue = preset
                        }
                    }
                }
            }

        case .checklist:
            WorkspaceSelectDropdown(
                selection: row.checklistFilter,
                options: [
                    WorkspaceSelectOption(value: ChecklistFilter.any, title: L10n.t("任意清单", "Any Checklist"), systemImage: "checklist"),
                    WorkspaceSelectOption(value: ChecklistFilter.hasUnchecked, title: L10n.t("有未完成项", "Has Unchecked"), systemImage: "circle"),
                    WorkspaceSelectOption(value: ChecklistFilter.allChecked, title: L10n.t("全部完成", "All Completed"), systemImage: "checkmark.circle.fill")
                ],
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true
            )

        case .hasAttachments:
            WorkspaceSelectDropdown(
                selection: row.attachmentFilter,
                options: AttachmentRuleChoice.allCases.map { choice in
                    WorkspaceSelectOption(value: choice, title: choice.displayName, systemImage: choice.iconName)
                },
                style: .field(height: 30),
                accentColor: WorkspaceDesignTokens.accentBlue,
                fillsWidth: true
            )

        case .inFolder:
            if allFolders.isEmpty {
                Text(L10n.t("没有可选文件夹", "No folders available"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.tertiaryInk)
            } else {
                WorkspaceSelectDropdown(
                    selection: Binding<UUID>(
                        get: {
                            if let current = row.wrappedValue.folderId,
                               allFolders.contains(where: { $0.id == current }) {
                                return current
                            }
                            return allFolders[0].id
                        },
                        set: { row.wrappedValue.folderId = $0 }
                    ),
                    options: allFolders.map { folder in
                        WorkspaceSelectOption(
                            value: folder.id,
                            title: folder.name,
                            systemImage: folder.icon.isEmpty ? "folder" : folder.icon
                        )
                    },
                    style: .field(height: 30),
                    accentColor: Self.goldenAccent,
                    fillsWidth: true,
                    searchablePlaceholder: L10n.t("查找文件夹…", "Filter folders…")
                )
            }

        case .isPinned:
            WorkspaceSelectDropdown(
                selection: row.boolValue,
                options: [
                    WorkspaceSelectOption(value: true, title: L10n.t("已置顶", "Pinned"), systemImage: "pin.fill"),
                    WorkspaceSelectOption(value: false, title: L10n.t("未置顶", "Not Pinned"), systemImage: "pin.slash")
                ],
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true
            )

        case .isLocked:
            WorkspaceSelectDropdown(
                selection: row.boolValue,
                options: [
                    WorkspaceSelectOption(value: true, title: L10n.t("已锁定", "Locked"), systemImage: "lock.fill"),
                    WorkspaceSelectOption(value: false, title: L10n.t("未锁定", "Unlocked"), systemImage: "lock.open")
                ],
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true
            )

        case .isQuickNote:
            WorkspaceSelectDropdown(
                selection: row.boolValue,
                options: [
                    WorkspaceSelectOption(value: true, title: L10n.t("速记", "Quick Note"), systemImage: "bolt.fill"),
                    WorkspaceSelectOption(value: false, title: L10n.t("普通笔记", "Regular Note"), systemImage: "doc.text")
                ],
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true
            )

        case .hasLinks:
            WorkspaceSelectDropdown(
                selection: row.boolValue,
                options: [
                    WorkspaceSelectOption(value: true, title: L10n.t("包含链接", "Has Links"), systemImage: "link"),
                    WorkspaceSelectOption(value: false, title: L10n.t("不含链接", "No Links"), systemImage: "xmark.circle")
                ],
                style: .field(height: 30),
                accentColor: Self.goldenAccent,
                fillsWidth: true
            )

        case .textContains:
            AexusStyledInputField(
                L10n.t("关键词或短语…", "Keyword or phrase…"),
                text: row.textValue,
                leadingIcon: "magnifyingglass",
                accentColor: Self.goldenAccent
            )
        }
    }

    // MARK: - Live Query Summary Strip

    private var querySummaryStrip: some View {
        let summaries = rows.compactMap { $0.summaryText(folders: allFolders) }
        let isEmptyQuery = summaries.count != rows.count

        return HStack(spacing: 8) {
            Image(systemName: isEmptyQuery ? "info.circle.fill" : "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isEmptyQuery ? Color.orange : Self.goldenAccent)

            if isEmptyQuery {
                Text(L10n.t("请补全或移除未填写的条件。", "Complete or remove any unfinished rules."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AexusTokens.secondaryInk)
            } else {
                Text(matchMode == .all ? L10n.t("全部条件", "ALL") : L10n.t("任一条件", "ANY"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(AexusTokens.tertiaryInk)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(summaries.enumerated()), id: \.offset) { _, chip in
                            Text(chip)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AexusTokens.primaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(AexusTokens.subtleControlFill)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(AexusTokens.hairline, lineWidth: 0.65)
                                )
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(AexusTokens.sidebarSurface)
    }

    // MARK: - Footer

    private var modalFooter: some View {
        AexusModalFooterBar {
            ZStack {
                Button("") { onCancel() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                Button("") { saveSmartFolder() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)

            HStack(spacing: 10) {
                AexusCapsuleButton(
                    L10n.t("取消", "Cancel"),
                    shortcutHint: "Esc",
                    variant: .ghost,
                    tooltip: L10n.t("放弃更改", "Discard changes")
                ) {
                    onCancel()
                }

                AexusCapsuleButton(
                    existingFolder == nil
                        ? L10n.t("创建智能文件夹", "Create Smart Folder")
                        : L10n.t("保存更改", "Save Changes"),
                    systemImage: "checkmark.circle.fill",
                    shortcutHint: "⌘↩",
                    variant: .primary(accent: Self.goldenAccent, accentHex: Self.goldenAccentHex),
                    isDisabled: !canSave,
                    tooltip: L10n.t("保存智能文件夹", "Save Smart Folder")
                ) {
                    saveSmartFolder()
                }
            }
        }
    }

    // MARK: - Rule Logic

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && compiledRules().count == rows.count
    }

    private func compiledRules() -> [SmartFolderRule] {
        rows.compactMap { $0.toSmartFolderRule(fallbackFolderId: allFolders.first?.id) }
    }

    private func addRule() {
        rows.append(EditableRuleRow(
            kind: .textContains,
            folderId: allFolders.first?.id
        ))
    }

    private func removeRule(id: UUID) {
        guard rows.count > 1 else { return }
        rows.removeAll { $0.id == id }
    }

    private func saveSmartFolder() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let builtRules = compiledRules()
        guard canSave else { return }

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
        case .tag: return L10n.t("标签", "Tag")
        case .createdWithinDays: return L10n.t("创建日期", "Date Created")
        case .editedWithinDays: return L10n.t("编辑日期", "Date Edited")
        case .checklist: return L10n.t("清单", "Checklist")
        case .hasAttachments: return L10n.t("附件", "Attachments")
        case .inFolder: return L10n.t("文件夹", "Folder")
        case .isPinned: return L10n.t("置顶笔记", "Pinned")
        case .isLocked: return L10n.t("锁定笔记", "Locked")
        case .isQuickNote: return L10n.t("速记", "Quick Note")
        case .hasLinks: return L10n.t("链接", "Links")
        case .textContains: return L10n.t("正文包含", "Text Contains")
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
        case .any: return L10n.t("任意附件", "Any Attachment")
        case .image: return L10n.t("照片和图像", "Photos & Images")
        case .pdf: return L10n.t("PDF 文档", "PDF Documents")
        case .audio: return L10n.t("录音", "Audio Recordings")
        case .sketch: return L10n.t("手绘", "Sketches")
        case .file: return L10n.t("文件", "Files")
        }
    }

    var iconName: String {
        switch self {
        case .any: return "paperclip"
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .audio: return "waveform"
        case .sketch: return "scribble"
        case .file: return "doc"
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
        case .createdWithinDays(let d): return L10n.t("近 \(d) 天创建", "Created ≤ \(d)d")
        case .editedWithinDays(let d): return L10n.t("近 \(d) 天编辑", "Edited ≤ \(d)d")
        case .checklist(let f):
            switch f {
            case .any: return L10n.t("含清单", "Has checklist")
            case .hasUnchecked: return L10n.t("有未完成项", "Open items")
            case .allChecked: return L10n.t("清单全部完成", "All checked")
            }
        case .hasAttachments(let k):
            if let k {
                let kindLabel = AttachmentRuleChoice(from: k).displayName
                return L10n.t("含 \(kindLabel)", "Has \(kindLabel)")
            }
            return L10n.t("有附件", "Has attachments")
        case .inFolder(let fid):
            let name = folders.first(where: { $0.id == fid })?.name ?? L10n.t("文件夹", "Folder")
            return L10n.t("位于 \(name)", "In \(name)")
        case .isPinned(let v): return v ? L10n.t("已置顶", "Pinned") : L10n.t("未置顶", "Not pinned")
        case .isLocked(let v): return v ? L10n.t("已锁定", "Locked") : L10n.t("未锁定", "Unlocked")
        case .isQuickNote(let v): return v ? L10n.t("速记", "Quick Note") : L10n.t("普通笔记", "Regular Note")
        case .hasLinks(let v): return v ? L10n.t("有链接", "Has links") : L10n.t("无链接", "No links")
        case .textContains(let s): return L10n.t("“\(s)”", "\"\(s)\"")
        }
    }
}
