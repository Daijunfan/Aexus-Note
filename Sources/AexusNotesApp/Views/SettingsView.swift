import SwiftUI
import AexusCore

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
        .title, .heading, .subheading, .body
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
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)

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
                            .help(swatch.name)
                        }
                    }
                }
            }

            Section("Note List & Sorting") {
                Picker("Sort Notes By", selection: $settings.defaultSort) {
                    ForEach(NoteSortOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker("Sort Order", selection: $settings.sortDirection) {
                    Text("Newest First (Descending)").tag(SortDirection.descending)
                    Text("Oldest First (Ascending)").tag(SortDirection.ascending)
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
        Form {
            Section("Typography & New Notes") {
                Picker("New Notes Start With", selection: $settings.newNoteStartsWith) {
                    ForEach(Self.newNoteStartStyles, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                    if !Self.newNoteStartStyles.contains(settings.newNoteStartsWith) {
                        Text(settings.newNoteStartsWith.displayName).tag(settings.newNoteStartsWith)
                    }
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

                Picker("Auto-Lock Unlocked Notes After", selection: $settings.autoLockMinutes) {
                    ForEach(Self.autoLockChoices, id: \.minutes) { choice in
                        Text(choice.label).tag(choice.minutes)
                    }
                    if !Self.autoLockChoices.contains(where: { $0.minutes == settings.autoLockMinutes }) {
                        Text("\(settings.autoLockMinutes) minutes").tag(settings.autoLockMinutes)
                    }
                }
                .disabled(!hasMasterPassword)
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
            } else {
                Button(buttonTitle, action: action)
            }
        }
        .padding(.vertical, 2)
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
