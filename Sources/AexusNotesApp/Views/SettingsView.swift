import SwiftUI
import AexusCore

public struct SettingsView: View {
    @Binding public var settings: AppSettings
    public let hasMasterPassword: Bool
    public let onOpenSetPassword: () -> Void
    public let onOpenChangePassword: () -> Void
    public let onImportFiles: () -> Void
    public let onImportFolder: () -> Void
    public let onExportAllMarkdown: () -> Void
    public let onCreateBackup: () -> Void
    public let onRestoreBackup: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var selectedTab: SettingsTab

    public enum SettingsTab: String, CaseIterable {
        case general
        case editor
        case lock
        case data

        var title: String {
            switch self {
            case .general: return L10n.t("常规", "General")
            case .editor: return L10n.t("编辑器", "Editor")
            case .lock: return L10n.t("笔记锁定", "Note Lock")
            case .data: return L10n.t("数据与备份", "Data & Backup")
            }
        }

        var shortTitle: String {
            switch self {
            case .general: return L10n.t("常规", "General")
            case .editor: return L10n.t("编辑器", "Editor")
            case .lock: return L10n.t("笔记锁定", "Lock")
            case .data: return L10n.t("数据", "Data")
            }
        }
    }

    private static let accentOrder = ["#E5A900", "#FF9500", "#007AFF", "#AF52DE", "#FF2D55", "#00C7BE", "#34C759", "#636366"]

    private static func accentName(for hex: String) -> String {
        switch hex.uppercased() {
        case "#E5A900": return L10n.t("金色", "Gold")
        case "#FF9500": return L10n.t("琥珀", "Amber")
        case "#007AFF": return L10n.t("蓝色", "Blue")
        case "#AF52DE": return L10n.t("紫色", "Purple")
        case "#FF2D55": return L10n.t("粉色", "Pink")
        case "#00C7BE": return L10n.t("青色", "Teal")
        case "#34C759": return L10n.t("绿色", "Green")
        case "#636366": return L10n.t("石墨", "Graphite")
        default: return hex
        }
    }

    public init(
        settings: Binding<AppSettings>,
        hasMasterPassword: Bool,
        initialTab: SettingsTab = .general,
        onOpenSetPassword: @escaping () -> Void,
        onOpenChangePassword: @escaping () -> Void,
        onImportFiles: @escaping () -> Void,
        onImportFolder: @escaping () -> Void,
        onExportAllMarkdown: @escaping () -> Void,
        onCreateBackup: @escaping () -> Void,
        onRestoreBackup: @escaping () -> Void
    ) {
        self._settings = settings
        self.hasMasterPassword = hasMasterPassword
        self._selectedTab = State(initialValue: initialTab)
        self.onOpenSetPassword = onOpenSetPassword
        self.onOpenChangePassword = onOpenChangePassword
        self.onImportFiles = onImportFiles
        self.onImportFolder = onImportFolder
        self.onExportAllMarkdown = onExportAllMarkdown
        self.onCreateBackup = onCreateBackup
        self.onRestoreBackup = onRestoreBackup
    }

    private var accent: Color { Color(hex: settings.accentColorHex) }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { l10n.language },
            set: { next in
                settings.language = next
                l10n.setLanguage(next)
            }
        )
    }

    public var body: some View {
        let _ = l10n.language

        VStack(spacing: 0) {
            AexusSegmentedControl(
                selection: $selectedTab,
                options: [
                    AexusSegmentOption(value: .general, title: SettingsTab.general.shortTitle, systemImage: "gearshape"),
                    AexusSegmentOption(value: .editor, title: SettingsTab.editor.shortTitle, systemImage: "doc.text"),
                    AexusSegmentOption(value: .lock, title: SettingsTab.lock.shortTitle, systemImage: "lock"),
                    AexusSegmentOption(value: .data, title: SettingsTab.data.shortTitle, systemImage: "externaldrive")
                ],
                accentColor: accent,
                isCompact: true,
                fillsWidth: true
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(AexusTokens.sidebarSurface)
            HairlineDivider(axis: .horizontal)

            Form {
                switch selectedTab {
                case .general: general
                case .editor: editor
                case .lock: lock
                case .data: data
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 14)
            }
            .id("\(selectedTab.rawValue)-\(l10n.language.rawValue)")
        }
        .observeAexusLanguage()
        .frame(minWidth: 500, idealWidth: 620, maxWidth: 680, minHeight: 540, idealHeight: 600, maxHeight: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AexusTokens.warmCanvasBackdrop)
        .background {
            ZStack {
                ForEach(Array(SettingsTab.allCases.enumerated()), id: \.element) { index, tab in
                    Button(tab.title) { selectedTab = tab }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var general: some View {
        Section(L10n.t("语言与地区", "Language")) {
            Picker(L10n.t("界面语言", "Interface Language"), selection: languageBinding) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .pickerStyle(.segmented)
        }

        Section(L10n.t("外观", "Appearance")) {
            Picker(L10n.t("主题", "Theme"), selection: $settings.appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { appearance in
                    Text(appearance.localizedDisplayName).tag(appearance)
                }
            }
            .pickerStyle(.segmented)
            LabeledContent(L10n.t("强调色", "Accent Color")) {
                HStack(spacing: 7) {
                    ForEach(Self.accentOrder, id: \.self) { hex in
                        let selected = settings.accentColorHex.caseInsensitiveCompare(hex) == .orderedSame
                        let name = Self.accentName(for: hex)
                        Button {
                            settings.accentColorHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 20, height: 20)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(AppleNotesTheme.contrastingForeground(forAccentHex: hex))
                                    }
                                }
                                .frame(width: 23, height: 26)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 6, showHoverBackground: true))
                        .aexusPointingHand()
                        .help(name)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }

        Section(L10n.t("笔记列表", "Note List")) {
            Picker(L10n.t("排序方式", "Sort By"), selection: $settings.defaultSort) {
                ForEach(NoteSortOption.allCases, id: \.self) { option in
                    let label: String = switch option {
                    case .manual: L10n.t("手动", "Manual")
                    case .dateEdited: L10n.t("编辑日期", "Date Edited")
                    case .dateCreated: L10n.t("创建日期", "Date Created")
                    case .title: L10n.t("标题", "Title")
                    }
                    Text(label).tag(option)
                }
            }
            Picker(L10n.t("排序方向", "Sort Order"), selection: $settings.sortDirection) {
                ForEach(SortDirection.allCases, id: \.self) { dir in
                    Text(dir == .ascending ? L10n.t("升序", "Ascending") : L10n.t("降序", "Descending")).tag(dir)
                }
            }
            .disabled(settings.defaultSort == .manual)
            Toggle(L10n.t("按日期分组", "Group Notes by Date"), isOn: $settings.groupByDate)
                .toggleStyle(.switch)
        }
    }

    @ViewBuilder private var editor: some View {
        Section(L10n.t("字体与缩放", "Typography & Zoom")) {
            Picker(L10n.t("新笔记的起始样式", "New Notes Start With"), selection: $settings.newNoteStartsWith) {
                ForEach(ParagraphStyle.allCases, id: \.self) { style in
                    let label: String = switch style {
                    case .title: L10n.t("标题", "Title")
                    case .heading: L10n.t("一级标题", "Heading")
                    case .subheading: L10n.t("二级标题", "Subheading")
                    case .body: L10n.t("正文", "Body")
                    case .monostyled: L10n.t("等宽文本", "Monostyled")
                    case .blockQuote: L10n.t("引用", "Block Quote")
                    case .checklist: L10n.t("清单", "Checklist")
                    case .bulletList: L10n.t("项目符号", "Bulleted List")
                    case .dashedList: L10n.t("短横线列表", "Dashed List")
                    case .numberedList: L10n.t("编号列表", "Numbered List")
                    }
                    Text(label).tag(style)
                }
            }
            LabeledContent(L10n.t("正文字号", "Body Font Size")) {
                Slider(value: $settings.defaultFontSize, in: 12...28, step: 1)
                    .frame(width: 126)
                    .accessibilityLabel(L10n.t("正文字号", "Body Font Size"))
                Text("\(Int(settings.defaultFontSize.rounded())) pt")
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            LabeledContent(L10n.t("工作区缩放", "Workspace Zoom")) {
                Slider(
                    value: Binding(get: { settings.clampedZoomScale }, set: { settings.zoomScale = AppSettings.clampedZoomScale($0) }),
                    in: AppSettings.minZoomScale...AppSettings.maxZoomScale, step: 0.05
                )
                .frame(width: 126)
                .accessibilityLabel(L10n.t("工作区缩放", "Workspace Zoom"))
                Text("\(settings.zoomPercentage)%")
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            Text(L10n.t("灵感、想法与观察", "Ideas, thoughts, and observations"))
                .font(.system(size: min(35, settings.defaultFontSize * settings.clampedZoomScale)))
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.t("字体预览", "Font Preview"))
        }

        Section(L10n.t("写作工具", "Writing Tools")) {
            Toggle(L10n.t("已勾选的项目移至底部", "Sort Checked Items to Bottom"), isOn: $settings.sortCheckedItemsToBottom)
            Toggle(L10n.t("Markdown 快捷输入", "Markdown Shortcuts"), isOn: $settings.enableMarkdownShortcuts)
            Toggle(L10n.t("数学笔记", "Math Notes"), isOn: $settings.enableMathNotes)
            Toggle(L10n.t("字数统计栏", "Word Count Bar"), isOn: $settings.showWordCountBar)
        }
        .toggleStyle(.switch)
    }

    @ViewBuilder private var lock: some View {
        Section(L10n.t("密码", "Password")) {
            LabeledContent(
                L10n.t("笔记密码", "Notes Password"),
                value: hasMasterPassword ? L10n.t("已设置", "Set") : L10n.t("未设置", "Not Set")
            )
            Button(
                hasMasterPassword ? L10n.t("更改密码…", "Change Password…") : L10n.t("设置密码…", "Set Password…"),
                action: hasMasterPassword ? onOpenChangePassword : onOpenSetPassword
            )
            .buttonStyle(.bordered)
            .aexusPointingHand()
        }

        Section(L10n.t("解锁", "Unlock")) {
            Toggle(L10n.t("使用触控 ID 解锁", "Unlock with Touch ID"), isOn: $settings.useBiometricsForLockedNotes)
                .toggleStyle(.switch)
            Picker(L10n.t("闲置后自动锁定", "Auto-Lock When Idle"), selection: $settings.autoLockMinutes) {
                let times = Set([0, 1, 5, 15, 30, 60, settings.autoLockMinutes]).sorted()
                ForEach(times, id: \.self) { minutes in
                    Text(
                        minutes == 0
                            ? L10n.t("手动", "Manual")
                            : L10n.t("\(minutes) 分钟", "\(minutes) \(minutes == 1 ? "minute" : "minutes")")
                    )
                    .tag(minutes)
                }
            }
        }
        .disabled(!hasMasterPassword)
    }

    @ViewBuilder private var data: some View {
        Section(L10n.t("导入与导出", "Import & Export")) {
            dataAction(L10n.t("Markdown、纯文本或富文本", "Markdown, Plain Text, or Rich Text"), L10n.t("导入文件…", "Import Files…"), onImportFiles)
            dataAction(L10n.t("保留原有目录层级", "Preserve folder hierarchy"), L10n.t("导入文件夹…", "Import Folder…"), onImportFolder)
            dataAction(L10n.t("导出为 Markdown", "Export all notes as Markdown"), L10n.t("导出笔记…", "Export Notes…"), onExportAllMarkdown)
        }

        Section(L10n.t("工作区备份", "Workspace Backup")) {
            dataAction(L10n.t("保存完整工作区", "Save full workspace snapshot"), L10n.t("创建备份…", "Create Backup…"), onCreateBackup)
            dataAction(L10n.t("从已有备份恢复", "Restore from an existing backup"), L10n.t("恢复备份…", "Restore Backup…"), onRestoreBackup)
        }
    }

    private func dataAction(_ description: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        LabeledContent(description) {
            Button(button, action: action)
                .buttonStyle(.bordered)
                .aexusPointingHand()
        }
    }
}
