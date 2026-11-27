import SwiftUI
import AexusCore
import AexusWorkspace

/// Tabbed macOS Preferences / Settings window covering General, Editor, Security, and Backup & Import.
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

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: SettingsTab = .general

    private static let accentSwatches: [(name: String, hex: String)] = [
        ("Apple Notes Gold", "#E5A900"),
        ("Amber", "#FF9500"),
        ("Blue", "#007AFF"),
        ("Purple", "#AF52DE"),
        ("Pink", "#FF2D55"),
        ("Mint", "#00C7BE"),
        ("Graphite", "#636366")
    ]

    private static let newNoteStartStyles: [ParagraphStyle] = [
        .body, .title, .heading, .subheading
    ]

    private static let autoLockChoices: [(minutes: Int, label: String)] = [
        (1, "1 minute"),
        (5, "5 minutes"),
        (15, "15 minutes"),
        (30, "30 minutes"),
        (60, "1 hour"),
        (0, "Never (Manual Lock Only)")
    ]

    public init(
        settings: Binding<AppSettings>,
        hasMasterPassword: Bool,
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
        self.onOpenSetPassword = onOpenSetPassword
        self.onOpenChangePassword = onOpenChangePassword
        self.onImportFiles = onImportFiles
        self.onImportFolder = onImportFolder
        self.onExportAllMarkdown = onExportAllMarkdown
        self.onCreateBackup = onCreateBackup
        self.onRestoreBackup = onRestoreBackup
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            editorTab
                .tabItem {
                    Label("Editor", systemImage: "textformat")
                }
                .tag(SettingsTab.editor)

            securityTab
                .tabItem {
                    Label("Security", systemImage: "lock.shield")
                }
                .tag(SettingsTab.security)

            backupAndImportTab
                .tabItem {
                    Label("Backup & Import", systemImage: "externaldrive")
                }
                .tag(SettingsTab.backupAndImport)
        }
        .frame(width: 550, height: 430)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        let dropdownAccent = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)

        return Form {
            Section("Appearance") {
                HStack {
                    Text("Theme")
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(AppAppearance.allCases, id: \.self) { appearance in
                            let isChosen = settings.appearance == appearance
                            Button {
                                withAnimation(.snappy(duration: 0.18)) {
                                    settings.appearance = appearance
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: appearanceIcon(appearance))
                                        .font(.system(size: 11, weight: isChosen ? .semibold : .medium))
                                    Text(appearance.displayName)
                                        .font(.system(size: 12.5, weight: isChosen ? .semibold : .medium))
                                }
                                .foregroundStyle(isChosen ? Color.white : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isChosen ? dropdownAccent : Color.clear)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                        }
                    }
                    .padding(3)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
                    )
                }

                HStack {
                    Text("Accent Color")
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach(Self.accentSwatches, id: \.hex) { swatch in
                            let isSelected = settings.accentColorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                            Button {
                                settings.accentColorHex = swatch.hex
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(SettingsColorHelper.color(fromHex: swatch.hex))
                                        .frame(width: 20, height: 20)
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: 2)
                                            .frame(width: 26, height: 26)
                                    }
                                }
                                .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                            .help(swatch.name)
                        }
                    }
                }
            }

            Section("Note List & Sorting") {
                HStack {
                    Text("Sort Notes By")
                    Spacer()
                    WorkspaceSelectDropdown(
                        selection: $settings.defaultSort,
                        options: NoteSortOption.allCases.map { option in
                            WorkspaceSelectOption(
                                value: option,
                                title: option.displayName,
                                systemImage: sortOptionIcon(option)
                            )
                        },
                        style: .field(height: 28),
                        accentColor: dropdownAccent,
                        minMenuWidth: 195
                    )
                }

                HStack {
                    Text("Sort Order")
                    Spacer()
                    WorkspaceSelectDropdown(
                        selection: $settings.sortDirection,
                        options: [
                            WorkspaceSelectOption(
                                value: SortDirection.descending,
                                title: "Newest First (Descending)",
                                systemImage: "arrow.down"
                            ),
                            WorkspaceSelectOption(
                                value: SortDirection.ascending,
                                title: "Oldest First (Ascending)",
                                systemImage: "arrow.up"
                            )
                        ],
                        style: .field(height: 28),
                        accentColor: dropdownAccent,
                        minMenuWidth: 220
                    )
                }

                Toggle("Group Notes by Date", isOn: $settings.groupByDate)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Editor Tab

    private var editorTab: some View {
        let dropdownAccent = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        let startOptions: [ParagraphStyle] = Self.newNoteStartStyles.contains(settings.newNoteStartsWith)
            ? Self.newNoteStartStyles
            : (Self.newNoteStartStyles + [settings.newNoteStartsWith])

        return Form {
            Section("Typography & New Notes") {
                HStack {
                    Text("New Notes Start With")
                    Spacer()
                    WorkspaceSelectDropdown(
                        selection: $settings.newNoteStartsWith,
                        options: startOptions.map { style in
                            WorkspaceSelectOption(
                                value: style,
                                title: style.displayName,
                                systemImage: paragraphStyleIcon(style)
                            )
                        },
                        style: .field(height: 28),
                        accentColor: dropdownAccent,
                        minMenuWidth: 185
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Default Body Font Size")
                        Spacer()
                        Text("\(Int(settings.defaultFontSize.rounded())) pt")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Text("A")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding<Double>(
                                get: { Double(settings.defaultFontSize) },
                                set: { settings.defaultFontSize = CGFloat($0.rounded()) }
                            ),
                            in: 12...28,
                            step: 1
                        )
                        Text("A")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }

                    Text("The quick brown fox jumps over the lazy dog.")
                        .font(.system(size: settings.defaultFontSize * settings.clampedZoomScale))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Display Zoom (⌘+ / ⌘− / ⌘0)")
                        Spacer()
                        Text("\(settings.zoomPercentage)%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if settings.zoomPercentage != 100 {
                            Button("Reset") {
                                settings.zoomScale = 1.0
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                        }
                    }

                    Slider(
                        value: Binding<Double>(
                            get: { Double(settings.clampedZoomScale) },
                            set: { settings.zoomScale = AppSettings.clampedZoomScale(CGFloat($0)) }
                        ),
                        in: Double(AppSettings.minZoomScale)...Double(AppSettings.maxZoomScale),
                        step: 0.05
                    )
                }
            }

            Section("Smart Writing & Checklists") {
                Toggle(isOn: $settings.sortCheckedItemsToBottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatically Sort Checked Items")
                        Text("Move completed checklist items to the bottom of their list.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $settings.enableMarkdownShortcuts) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Markdown Shortcuts")
                        Text("Convert # headings, - lists, [] checklists, and **bold** as you type.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $settings.enableMathNotes) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Math Notes")
                        Text("Evaluate inline equations, variables, percentages, and units ending with '='.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Show Word & Character Count Bar", isOn: $settings.showWordCountBar)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Security Tab

    private var securityTab: some View {
        let accent = SettingsColorHelper.color(fromHex: settings.accentColorHex)

        return Form {
            Section("Locked Notes Password") {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill((hasMasterPassword ? Color.green : Color.orange).opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: hasMasterPassword ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(hasMasterPassword ? Color.green : Color.orange)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasMasterPassword ? "Master Password Configured" : "No Master Password Set")
                            .font(.subheadline.weight(.semibold))
                        Text("AES-256-GCM encryption with PBKDF2-HMAC-SHA256 (100,000 rounds).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if hasMasterPassword {
                        Button("Change Password…") {
                            onOpenChangePassword()
                        }
                    } else {
                        Button("Set Password…") {
                            onOpenSetPassword()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Unlock & Auto-Lock") {
                Toggle(isOn: $settings.useBiometricsForLockedNotes) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use Touch ID to Unlock Notes")
                        Text("Unlock encrypted notes with Touch ID when available on this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!hasMasterPassword)

                HStack {
                    Text("Auto-Lock Unlocked Notes After")
                        .foregroundStyle(hasMasterPassword ? .primary : .secondary)
                    Spacer()
                    WorkspaceSelectDropdown(
                        selection: $settings.autoLockMinutes,
                        options: autoLockOptions,
                        style: .field(height: 28),
                        accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
                        minMenuWidth: 225
                    )
                    .disabled(!hasMasterPassword)
                    .opacity(hasMasterPassword ? 1.0 : 0.5)
                }
            }

            Section {
                Label(
                    "Locked notes never store plaintext on disk and are automatically excluded from full-text search.",
                    systemImage: "lock.doc"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Backup & Import Tab

    private var backupAndImportTab: some View {
        let accent = SettingsColorHelper.color(fromHex: settings.accentColorHex)

        return Form {
            Section("Import Notes") {
                settingsActionRow(
                    title: "Import Files",
                    subtitle: "Import .md, .txt, .rtf, .rtfd, or .html files into your notes.",
                    buttonTitle: "Import Files…",
                    icon: "doc.badge.plus",
                    accent: accent,
                    action: onImportFiles
                )

                settingsActionRow(
                    title: "Import Folder Hierarchy",
                    subtitle: "Recursively import folders and subfolders as Aexus Notes folders.",
                    buttonTitle: "Import Folder…",
                    icon: "folder.badge.plus",
                    accent: accent,
                    action: onImportFolder
                )
            }

            Section("Portable Export") {
                settingsActionRow(
                    title: "Export All Notes as Markdown",
                    subtitle: "Write every folder and unlocked note as clean, portable .md files.",
                    buttonTitle: "Export Markdown…",
                    icon: "square.and.arrow.up",
                    accent: accent,
                    action: onExportAllMarkdown
                )
            }

            Section("Library Backup (.aexusbackup)") {
                settingsActionRow(
                    title: "Create Full Backup",
                    subtitle: "Archive all folders, notes, smart folders, templates, versions, and attachments.",
                    buttonTitle: "Create Backup…",
                    icon: "externaldrive.badge.plus",
                    accent: accent,
                    prominent: true,
                    action: onCreateBackup
                )

                settingsActionRow(
                    title: "Restore from Backup",
                    subtitle: "Restore a previously exported .aexusbackup library bundle.",
                    buttonTitle: "Restore Backup…",
                    icon: "clock.arrow.circlepath",
                    accent: accent,
                    action: onRestoreBackup
                )
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func settingsActionRow(
        title: String,
        subtitle: String,
        buttonTitle: String,
        icon: String,
        accent: Color,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if prominent {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .workspacePointingHand()
            } else {
                Button(buttonTitle, action: action)
                    .workspacePointingHand()
            }
        }
        .padding(.vertical, 2)
    }

    private var autoLockOptions: [WorkspaceSelectOption<Int>] {
        var options = Self.autoLockChoices.map { choice in
            WorkspaceSelectOption(
                value: choice.minutes,
                title: choice.label,
                systemImage: choice.minutes == 0 ? "lock.open" : "timer"
            )
        }
        if !Self.autoLockChoices.contains(where: { $0.minutes == settings.autoLockMinutes }) {
            options.append(
                WorkspaceSelectOption(
                    value: settings.autoLockMinutes,
                    title: "\(settings.autoLockMinutes) minutes",
                    systemImage: "timer"
                )
            )
        }
        return options
    }

    private func appearanceIcon(_ appearance: AppAppearance) -> String {
        switch appearance {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.fill"
        }
    }

    private func sortOptionIcon(_ option: NoteSortOption) -> String {
        switch option {
        case .manual: return "hand.draw"
        case .dateEdited: return "clock"
        case .dateCreated: return "calendar.badge.plus"
        case .title: return "textformat.abc"
        }
    }

    private func paragraphStyleIcon(_ style: ParagraphStyle) -> String {
        switch style {
        case .title: return "textformat.size.larger"
        case .heading: return "textformat.size"
        case .subheading: return "textformat"
        default: return "text.alignleft"
        }
    }
}

// MARK: - Private Settings Helpers

private enum SettingsTab: Hashable {
    case general
    case editor
    case security
    case backupAndImport
}

private enum SettingsColorHelper {
    static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}
