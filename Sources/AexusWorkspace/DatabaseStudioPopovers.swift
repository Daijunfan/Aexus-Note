import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Shared Hover Swatch, Icon Cell & Focus-Aware Input Box

private struct HoverColorSwatchButton: View {
    let hex: String
    let isSelected: Bool
    var size: CGFloat = 19
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Circle()
                .fill(Color(wsHex: hex))
                .frame(width: size, height: size)
                .overlay(
                    Circle()
                        .stroke(Color.primary, lineWidth: isSelected ? 2 : (isHovered ? 1 : 0))
                        .padding(-2)
                )
                .scaleEffect(isHovered ? 1.12 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}

private struct HoverIconGridButton: View {
    let icon: String
    let isSelected: Bool
    let tintColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(isSelected ? tintColor : (isHovered ? .primary : .secondary))
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            isSelected
                                ? tintColor.opacity(0.16)
                                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                )
                .scaleEffect(isHovered ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}

private struct WorkspaceStyledCommitField: View {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = WorkspaceDesignTokens.bodySecondary
    var height: CGFloat = 30
    var accentColor: Color = Color(wsHex: "#007AFF")
    var focusToken: Int = 0
    var onCancel: (() -> Void)? = nil
    let onSubmit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isFocused = false

    var body: some View {
        let _ = l10n.language
        WorkspaceCommitTextField(
            text: $text,
            placeholder: placeholder,
            font: .systemFont(ofSize: fontSize, weight: .regular),
            focusToken: focusToken,
            onFocusChange: { focused in
                withAnimation(.easeOut(duration: 0.14)) {
                    isFocused = focused
                }
            },
            onCancel: onCancel,
            onSubmit: onSubmit
        )
        .padding(.horizontal, 9)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .stroke(
                    isFocused ? accentColor : WorkspaceDesignTokens.border(colorScheme),
                    lineWidth: isFocused ? 1.2 : 0.9
                )
        )
    }
}

// MARK: - Database Identity & Rename Popover (Transactional Save / Cancel, CJK IME-Safe)

internal struct DatabaseIdentityPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var titleDraft: String
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var selectedDefaultView: DatabaseViewType
    @State private var selectedDefaultColumnId: UUID?
    @State private var focusToken: Int = 1

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    init(store: WorkspaceStore, database: WorkspaceDatabase, accentColor: Color) {
        self.store = store
        self.database = database
        self.accentColor = accentColor
        _titleDraft = State(initialValue: database.title)
        _selectedIcon = State(initialValue: database.icon)
        _selectedColorHex = State(initialValue: database.colorHex)
        _selectedDefaultView = State(initialValue: database.defaultViewType)
        _selectedDefaultColumnId = State(initialValue: database.explicitDefaultNewItemColumn?.id)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("数据库设置", "Database Settings"))
                .font(.system(size: 15, weight: .semibold))

            WorkspaceStyledCommitField(
                text: $titleDraft,
                placeholder: L10n.t("数据库标题", "Database title"),
                fontSize: WorkspaceDesignTokens.rowTitle,
                accentColor: accentColor,
                focusToken: focusToken,
                onCancel: { dismiss() },
                onSubmit: { saveAndDismiss() }
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.t("默认视图", "Default View"))
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    ForEach(DatabaseViewType.allCases) { vt in
                        StudioSegmentedOptionPill(
                            title: vt.compactLabel,
                            isChosen: selectedDefaultView == vt,
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                selectedDefaultView = vt
                            }
                        }
                    }
                }
                .padding(2)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
                )
            }

            if !liveDatabase.sortedColumns.isEmpty {
                let stageOptions: [WorkspaceSelectOption<UUID?>] = [
                    WorkspaceSelectOption(
                        value: nil,
                        title: L10n.t("自动", "Automatic"),
                        systemImage: "sparkles",
                        iconColor: accentColor
                    )
                ] + liveDatabase.sortedColumns.enumerated().map { idx, col in
                    WorkspaceSelectOption(
                        value: Optional(col.id),
                        title: col.localizedDisplayName,
                        dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme),
                        trailingBadge: col.isCompletedStage ? L10n.t("完成", "Done") : "★",
                        trailingBadgeColor: col.isCompletedStage
                            ? WorkspaceDesignTokens.completedColor
                            : Color(wsHex: "#FF9500"),
                        isDividerBefore: idx == 0
                    )
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("新建项目的默认阶段", "Default Stage for New Items"))
                        .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                        .foregroundStyle(.secondary)
                    WorkspaceSelectDropdown(
                        selection: $selectedDefaultColumnId,
                        options: stageOptions,
                        style: .field(height: 28),
                        placeholder: L10n.t("自动", "Automatic"),
                        accentColor: accentColor,
                        fillsWidth: true,
                        minMenuWidth: 260,
                        maxMenuWidth: 300
                    )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("图标", "Icon"))
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 6), spacing: 6) {
                    ForEach(NotionSurfaceStyle.databaseIcons, id: \.self) { icon in
                        HoverIconGridButton(
                            icon: icon,
                            isSelected: selectedIcon == icon,
                            tintColor: Color(wsHex: selectedColorHex)
                        ) {
                            selectedIcon = icon
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("颜色", "Color"))
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    ForEach(NotionSurfaceStyle.swatchHexes, id: \.self) { hex in
                        HoverColorSwatchButton(
                            hex: hex,
                            isSelected: selectedColorHex == hex,
                            size: 19
                        ) {
                            selectedColorHex = hex
                        }
                    }
                }
            }

            HStack {
                Button {
                    dismiss()
                } label: {
                    Text(L10n.t("取消", "Cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .workspacePointingHand()

                Spacer()

                Button {
                    saveAndDismiss()
                } label: {
                    Text(L10n.t("保存更改", "Save Changes"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5.5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .keyboardShortcut(.return, modifiers: .command)
                .workspacePointingHand()
            }
        }
        .padding(14)
        .frame(width: 312)
        .onAppear {
            focusToken &+= 1
        }
    }

    private func saveAndDismiss() {
        var updated = store.databases.first(where: { $0.id == database.id }) ?? database
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            updated.title = trimmed
        }
        updated.icon = selectedIcon
        updated.colorHex = selectedColorHex
        updated.defaultViewType = selectedDefaultView
        store.updateDatabase(updated)

        let currentExplicitId = liveDatabase.explicitDefaultNewItemColumn?.id
        if selectedDefaultColumnId != currentExplicitId {
            if let chosenId = selectedDefaultColumnId,
               liveDatabase.columns.contains(where: { $0.id == chosenId }) {
                store.setDefaultColumn(databaseId: database.id, columnId: chosenId)
            } else if selectedDefaultColumnId == nil {
                store.setDefaultColumn(databaseId: database.id, columnId: nil)
            }
        }
        dismiss()
    }
}

// MARK: - Quick New Item Popover (CJK IME-Safe Return, ⌘↩ Shortcut)

internal struct QuickNewItemPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var title: String = ""
    @State private var selectedColumnId: UUID
    @State private var priority: TaskPriority
    @State private var dueDate: Date?
    @State private var hasTime: Bool = false
    @State private var isFlagged: Bool
    @State private var focusToken: Int = 1

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    init(store: WorkspaceStore, database: WorkspaceDatabase, accentColor: Color, onDismiss: @escaping () -> Void) {
        self.store = store
        self.database = database
        self.accentColor = accentColor
        self.onDismiss = onDismiss

        let resolvedCol = store.resolvedDefaultColumn(for: database)
            ?? database.defaultNewItemColumn
            ?? database.sortedColumns.first
        _selectedColumnId = State(initialValue: resolvedCol?.id ?? UUID())

        _priority = State(initialValue: .none)
        _dueDate = State(initialValue: nil)
        _isFlagged = State(initialValue: false)
    }

    private var isTitleEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let _ = l10n.language
        let stageOptions: [WorkspaceSelectOption<UUID>] = liveDatabase.sortedColumns.map { col in
            WorkspaceSelectOption(
                value: col.id,
                title: col.localizedDisplayName,
                dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme),
                trailingBadge: col.isCompletedStage ? L10n.t("完成", "Done") : nil,
                trailingBadgeColor: WorkspaceDesignTokens.completedColor
            )
        }
        let priorityOptions: [WorkspaceSelectOption<TaskPriority>] = TaskPriority.allCases.map { level in
            WorkspaceSelectOption(
                value: level,
                title: level.localizedDisplayName,
                systemImage: level == .none ? "minus.circle" : level.symbolName,
                iconColor: level == .none
                    ? .secondary
                    : NotionSurfaceStyle.adaptiveColor(forHex: level.colorHex, scheme: colorScheme),
                trailingBadge: level.badgeText.isEmpty ? nil : level.badgeText,
                trailingBadgeColor: NotionSurfaceStyle.adaptiveColor(forHex: level.colorHex, scheme: colorScheme)
            )
        }

        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("在「\(liveDatabase.title)」中新建项目", "New Item in \(liveDatabase.title)"))
                .font(.system(size: 15, weight: .semibold))

            WorkspaceStyledCommitField(
                text: $title,
                placeholder: L10n.t("任务或条目名称…", "Task or row title…"),
                fontSize: WorkspaceDesignTokens.rowTitle,
                accentColor: accentColor,
                focusToken: focusToken,
                onCancel: onDismiss,
                onSubmit: { create(openDetail: false) }
            )

            HStack(spacing: 8) {
                WorkspaceSelectDropdown(
                    selection: $selectedColumnId,
                    options: stageOptions,
                    style: .field(height: 28),
                    placeholder: L10n.t("阶段", "Stage"),
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 190
                ) { _ in
                    DispatchQueue.main.async { focusToken &+= 1 }
                }

                WorkspaceSelectDropdown(
                    selection: $priority,
                    options: priorityOptions,
                    style: .field(height: 28),
                    placeholder: L10n.t("优先级", "Priority"),
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 168
                ) { _ in
                    DispatchQueue.main.async { focusToken &+= 1 }
                }
                .frame(width: 126)
            }

            HStack(spacing: 10) {
                WorkspaceDueDateDropdownPill(
                    dueDate: $dueDate,
                    hasTime: $hasTime,
                    allowsTimeSelection: true,
                    placeholder: L10n.t("添加截止日期", "Add Due Date"),
                    height: 26,
                    accentColor: accentColor
                )

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: isFlagged ? "flag.fill" : "flag")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                    Text(L10n.t("已标旗", "Flagged"))
                        .font(WorkspaceDesignTokens.bodySecondaryFont())
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: L10n.t("已标旗", "Flagged"),
                        isOn: $isFlagged,
                        accentColor: Color(wsHex: "#FF9500")
                    )
                }
            }

            HStack {
                Button {
                    create(openDetail: true)
                } label: {
                    Text(L10n.t("创建并查看详情", "Create & Inspect"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isTitleEmpty ? .tertiary : .primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .disabled(isTitleEmpty)
                .workspacePointingHand(!isTitleEmpty)

                Spacer()

                Button {
                    create(openDetail: false)
                } label: {
                    Text(L10n.t("创建", "Create"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isTitleEmpty ? Color.secondary : Color.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5.5)
                        .background(
                            isTitleEmpty ? WorkspaceDesignTokens.subtleFill(colorScheme) : accentColor,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .disabled(isTitleEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                .workspacePointingHand(!isTitleEmpty)
            }
        }
        .padding(14)
        .frame(width: 334)
        .onAppear {
            focusToken &+= 1
        }
    }

    private func create(openDetail: Bool) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let created = store.createItem(
            inDatabase: liveDatabase.id,
            title: trimmed,
            columnId: selectedColumnId,
            dueDate: dueDate,
            hasTime: dueDate != nil ? hasTime : false,
            priority: priority,
            isFlagged: isFlagged,
            inheritActiveFilter: true
        )
        onDismiss()
        if openDetail, let created {
            store.openItemDetail(created)
        }
    }
}

// MARK: - Schema & Columns Manager Popover

internal struct DatabaseSchemaManagerPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var selectedTab: Int = 0
    @State private var newColumnName: String = ""
    @State private var newColumnColor: String = "#007AFF"
    @State private var newColumnIsDone: Bool = false
    @State private var newColumnIsDefault: Bool = false
    @State private var newColumnWipText: String = ""
    @State private var newColumnFocusToken: Int = 0

    @State private var newPropName: String = ""
    @State private var newPropType: PropertyType = .text
    @State private var newPropOptionsText: String = ""
    @State private var newPropFocusToken: Int = 0

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                StudioSegmentedOptionPill(
                    title: L10n.t("阶段 / 分列", "Stages / Columns"),
                    isChosen: selectedTab == 0,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        selectedTab = 0
                    }
                }
                StudioSegmentedOptionPill(
                    title: L10n.t("自定义属性", "Custom Properties"),
                    isChosen: selectedTab == 1,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        selectedTab = 1
                    }
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
            )

            if selectedTab == 0 {
                columnsTab
            } else {
                propertiesTab
            }
        }
        .padding(14)
        .frame(width: 396)
    }

    private var columnsTab: some View {
        let effectiveDefaultId = liveDatabase.defaultNewItemColumn?.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("点击 ★ 可设置新建项目的默认阶段。", "Click ★ to set the default stage for new items."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(liveDatabase.sortedColumns) { col in
                        SchemaColumnRow(
                            store: store,
                            databaseId: liveDatabase.id,
                            column: col,
                            isEffectiveDefault: effectiveDefaultId == col.id,
                            canDelete: liveDatabase.columns.count > 1
                        )
                    }
                }
            }
            .frame(maxHeight: 210)

            Divider()

            Text(L10n.t("添加阶段列", "Add Stage Column"))
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                WorkspaceStyledCommitField(
                    text: $newColumnName,
                    placeholder: L10n.t("列名称（如：待评审）", "Column name (e.g. In Review)"),
                    accentColor: accentColor,
                    focusToken: newColumnFocusToken,
                    onSubmit: submitNewColumn
                )

                WorkspaceStyledCommitField(
                    text: $newColumnWipText,
                    placeholder: L10n.t("上限", "WIP"),
                    accentColor: accentColor,
                    onSubmit: submitNewColumn
                )
                .frame(width: 58)
            }

            HStack(spacing: 7) {
                ForEach(NotionSurfaceStyle.swatchHexes.prefix(7), id: \.self) { hex in
                    HoverColorSwatchButton(
                        hex: hex,
                        isSelected: newColumnColor == hex,
                        size: 16
                    ) {
                        newColumnColor = hex
                    }
                }
                Spacer()
                HStack(spacing: 5) {
                    Text(L10n.t("默认", "Default"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: L10n.t("默认", "Default"),
                        isOn: $newColumnIsDefault,
                        accentColor: Color(wsHex: "#FF9500")
                    )
                }
                HStack(spacing: 5) {
                    Text(L10n.t("完成", "Done"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: L10n.t("完成", "Done"),
                        isOn: $newColumnIsDone,
                        accentColor: WorkspaceDesignTokens.completedColor
                    )
                }
            }

            HStack {
                Spacer()
                let canAdd = !newColumnName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    submitNewColumn()
                } label: {
                    Text(L10n.t("添加阶段", "Add Column"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canAdd ? Color.white : Color.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(
                            canAdd ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .disabled(!canAdd)
                .workspacePointingHand(canAdd)
            }
        }
    }

    private func submitNewColumn() {
        let trimmed = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let wip = Int(newColumnWipText.trimmingCharacters(in: .whitespacesAndNewlines))
        store.addColumn(
            databaseId: liveDatabase.id,
            name: trimmed,
            colorHex: newColumnColor,
            wipLimit: (wip ?? 0) > 0 ? wip : nil,
            isCompletedStage: newColumnIsDone,
            isDefaultNewItemStage: newColumnIsDefault
        )
        newColumnName = ""
        newColumnWipText = ""
        newColumnIsDone = false
        newColumnIsDefault = false
        newColumnFocusToken &+= 1
    }

    private var propertiesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if liveDatabase.properties.isEmpty {
                Text(L10n.t("暂无自定义属性。在下方添加即可丰富表格、看板和画廊视图。", "No custom properties yet. Add one below to enrich Table, Board, and Gallery views."))
                    .font(.system(size: WorkspaceDesignTokens.pillBadge))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(liveDatabase.properties) { prop in
                            SchemaPropertyRow(
                                store: store,
                                databaseId: liveDatabase.id,
                                prop: prop,
                                accentColor: accentColor
                            )
                        }
                    }
                }
                .frame(maxHeight: 190)
            }

            Divider()

            Text(L10n.t("添加自定义属性", "Add Custom Property"))
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                WorkspaceStyledCommitField(
                    text: $newPropName,
                    placeholder: L10n.t("属性名称", "Property name"),
                    accentColor: accentColor,
                    focusToken: newPropFocusToken,
                    onSubmit: submitNewProperty
                )

                let propTypeOptions: [WorkspaceSelectOption<PropertyType>] = PropertyType.allCases.map { pt in
                    WorkspaceSelectOption(
                        value: pt,
                        title: pt.localizedDisplayName,
                        systemImage: pt.iconName,
                        iconColor: accentColor
                    )
                }
                WorkspaceSelectDropdown(
                    selection: $newPropType,
                    options: propTypeOptions,
                    style: .field(height: 30),
                    placeholder: L10n.t("类型", "Type"),
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 175
                )
                .frame(width: 142)
            }

            if newPropType == .select || newPropType == .multiSelect {
                WorkspaceStyledCommitField(
                    text: $newPropOptionsText,
                    placeholder: L10n.t("选项（以逗号分隔，如：低, 中, 高）", "Options (comma-separated, e.g. Low, Medium, High)"),
                    fontSize: WorkspaceDesignTokens.pillBadge,
                    accentColor: accentColor,
                    onSubmit: submitNewProperty
                )
            }

            HStack {
                Spacer()
                let canAdd = !newPropName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    submitNewProperty()
                } label: {
                    Text(L10n.t("添加属性", "Add Property"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canAdd ? Color.white : Color.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(
                            canAdd ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .disabled(!canAdd)
                .workspacePointingHand(canAdd)
            }
        }
    }

    private func submitNewProperty() {
        let trimmed = newPropName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let options: [PropertyOption]
        if newPropType == .select || newPropType == .multiSelect {
            let rawLabels = newPropOptionsText
                .split(whereSeparator: { $0 == "," || $0 == "，" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            options = rawLabels.enumerated().map { idx, label in
                PropertyOption(
                    label: label,
                    colorHex: NotionSurfaceStyle.swatchHexes[idx % NotionSurfaceStyle.swatchHexes.count]
                )
            }
        } else {
            options = []
        }
        store.addProperty(databaseId: liveDatabase.id, name: trimmed, type: newPropType, options: options)
        newPropName = ""
        newPropOptionsText = ""
        newPropFocusToken &+= 1
    }
}

private struct SchemaPropertyRow: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let prop: DatabasePropertySchema
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isTableHovered = false
    @State private var isCardHovered = false
    @State private var isDeleteHovered = false

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 8) {
            Image(systemName: prop.type.iconName)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(prop.name)
                    .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .medium))
                Text(prop.type.localizedDisplayName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                var updated = prop
                updated.isVisibleInTable.toggle()
                store.updateProperty(databaseId: databaseId, property: updated)
            } label: {
                Text(L10n.t("表格", "Table"))
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .foregroundStyle(prop.isVisibleInTable ? accentColor : (isTableHovered ? .primary : .secondary))
                    .background(
                        Capsule().fill(
                            prop.isVisibleInTable
                                ? accentColor.opacity(isTableHovered ? 0.20 : 0.14)
                                : (isTableHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                    )
            }
            .buttonStyle(.plain)
            .onHover { isTableHovered = $0 }
            .workspacePointingHand()

            Button {
                var updated = prop
                updated.isVisibleInCard.toggle()
                store.updateProperty(databaseId: databaseId, property: updated)
            } label: {
                Text(L10n.t("卡片", "Card"))
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .foregroundStyle(prop.isVisibleInCard ? accentColor : (isCardHovered ? .primary : .secondary))
                    .background(
                        Capsule().fill(
                            prop.isVisibleInCard
                                ? accentColor.opacity(isCardHovered ? 0.20 : 0.14)
                                : (isCardHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                    )
            }
            .buttonStyle(.plain)
            .onHover { isCardHovered = $0 }
            .workspacePointingHand()

            Button(role: .destructive) {
                store.deleteProperty(databaseId: databaseId, propertyId: prop.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isDeleteHovered ? WorkspaceDesignTokens.overdueColor : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isDeleteHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("删除属性", "Delete property"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            WorkspaceDesignTokens.subtleFill(colorScheme),
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
    }
}

private struct SchemaColumnRow: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let column: KanbanColumn
    let isEffectiveDefault: Bool
    let canDelete: Bool

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var nameDraft: String
    @State private var isStarHovered = false
    @State private var isDoneHovered = false
    @State private var isDeleteHovered = false

    init(
        store: WorkspaceStore,
        databaseId: UUID,
        column: KanbanColumn,
        isEffectiveDefault: Bool,
        canDelete: Bool
    ) {
        self.store = store
        self.databaseId = databaseId
        self.column = column
        self.isEffectiveDefault = isEffectiveDefault
        self.canDelete = canDelete
        _nameDraft = State(initialValue: column.name)
    }

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 8) {
            Circle()
                .fill(Color(wsHex: column.colorHex))
                .frame(width: 9, height: 9)

            WorkspaceCommitTextField(
                text: $nameDraft,
                placeholder: L10n.t("阶段名称", "Stage name"),
                font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .medium),
                onFocusChange: { focused in
                    if !focused {
                        commitRename()
                    }
                },
                onCancel: {
                    nameDraft = column.name
                    #if canImport(AppKit)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #endif
                },
                onSubmit: commitRename
            )
            .frame(maxWidth: .infinity)

            if isEffectiveDefault {
                Text(L10n.t("默认", "Default"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(wsHex: "#FF9500"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(wsHex: "#FF9500").opacity(0.14), in: Capsule())
            }

            if column.isCompletedStage {
                Text(L10n.t("完成", "Done"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WorkspaceDesignTokens.completedColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WorkspaceDesignTokens.completedColor.opacity(0.14), in: Capsule())
            }

            // Default Stage Star Toggle
            Button {
                if column.isDefaultNewItemStage {
                    store.setDefaultColumn(databaseId: databaseId, columnId: nil)
                } else {
                    store.setDefaultColumn(databaseId: databaseId, columnId: column.id)
                }
            } label: {
                Image(systemName: isEffectiveDefault ? "star.fill" : "star")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(
                        isEffectiveDefault
                            ? Color(wsHex: "#FF9500")
                            : (isStarHovered ? Color(wsHex: "#FF9500") : .secondary)
                    )
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(isStarHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isStarHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("设为新建项目的默认阶段", "Default stage for new items"))

            // Completed Stage Toggle
            Button {
                var updated = column
                updated.isCompletedStage.toggle()
                store.updateColumn(databaseId: databaseId, column: updated)
            } label: {
                Image(systemName: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(
                        column.isCompletedStage
                            ? WorkspaceDesignTokens.completedColor
                            : (isDoneHovered ? .primary : .secondary)
                    )
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(isDoneHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDoneHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("切换将项目移入此阶段时是否自动标记为已完成", "Toggle whether moving items here marks them completed"))

            if canDelete {
                Button(role: .destructive) {
                    store.deleteColumn(databaseId: databaseId, columnId: column.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isDeleteHovered ? WorkspaceDesignTokens.overdueColor : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isDeleteHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .onHover { isDeleteHovered = $0 }
                .workspacePointingHand()
                .help(L10n.t("删除阶段", "Delete stage"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            WorkspaceDesignTokens.subtleFill(colorScheme),
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
        .onChange(of: column.name) { _, newValue in
            if nameDraft != newValue {
                nameDraft = newValue
            }
        }
        .onDisappear {
            commitRename()
        }
    }

    private func commitRename() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if nameDraft != column.name {
                nameDraft = column.name
            }
            return
        }
        guard trimmed != column.name else { return }
        var updated = column
        updated.name = trimmed
        store.updateColumn(databaseId: databaseId, column: updated)
    }
}

// MARK: - Segmented Option Pill

private struct StudioSegmentedOptionPill: View {
    let title: String
    let isChosen: Bool
    let accentColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isChosen ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(isChosen ? accentColor : (isHovered ? .primary : .secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(
                            isChosen
                                ? WorkspaceDesignTokens.cardBackground(colorScheme)
                                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                        )
                )
                .shadow(
                    color: isChosen ? WorkspaceDesignTokens.cardShadow(colorScheme) : .clear,
                    radius: isChosen ? 1.5 : 0,
                    y: isChosen ? 0.5 : 0
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}
