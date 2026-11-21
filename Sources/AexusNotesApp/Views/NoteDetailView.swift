import SwiftUI
import AexusCore
import AexusEditor

/// Authentic macOS Apple Notes detail pane with clickable Edited/Created timestamp header,
/// Recently Deleted recovery banner, LockedNoteGateView, NoteEditorView host, and bottom stats/backlinks/focus strip.
public struct NoteDetailView: View {
    @ObservedObject public var appState: AppState

    @State private var showCreatedDate: Bool = false

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        Group {
            if let note = appState.activeNote {
                VStack(spacing: 0) {
                    if note.isDeleted {
                        recentlyDeletedBanner(for: note)
                    }

                    if note.isLocked && !appState.isNoteUnlocked(note.id) {
                        LockedNoteGateView(
                            noteTitle: note.title.isEmpty ? "Locked Note" : note.title,
                            passwordHint: appState.passwordHint,
                            biometricsEnabled: appState.settings.useBiometricsForLockedNotes,
                            accentColor: appState.accentColor,
                            onUnlockWithPassword: { password in
                                appState.unlockNote(id: note.id, password: password)
                            },
                            onUnlockWithBiometrics: {
                                await appState.unlockNoteWithBiometrics(id: note.id)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppleNotesTheme.editorBackground)
                    } else {
                        noteTimestampHeader(for: note)

                        NoteEditorView(
                            document: appState.documentBinding(for: note.id),
                            noteId: note.id,
                            settings: appState.settings,
                            commandController: appState.editorCommandController,
                            attachmentStore: appState.attachmentStore,
                            availableNotes: appState.availableNoteSummaries,
                            availableTags: appState.availableTagNames,
                            onOpenNoteLink: { targetId in
                                appState.navigateToNote(id: targetId)
                            },
                            onCreateNoteLink: { title in
                                appState.openOrCreateNoteLink(title: title)
                            },
                            onSelectTag: { tag in
                                appState.selectSingleTag(tag)
                            },
                            onAttachmentAdded: { attachment in
                                appState.handleAttachmentAdded(attachment)
                            },
                            isReadOnly: note.isDeleted,
                            onQuickLook: { url in
                                WindowManager.shared.previewFile(at: url)
                            },
                            onAttachmentDeleted: { attachmentId in
                                appState.deleteAttachment(id: attachmentId)
                            }
                        )
                        .id(note.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if appState.settings.showWordCountBar || appState.isFocusMode {
                            HairlineDivider(axis: .horizontal)
                            bottomStatsAndBacklinksStrip(for: note)
                        }
                    }
                }
                .background(AppleNotesTheme.editorBackground)
            } else {
                emptyDetailState
            }
        }
    }

    // MARK: - Recently Deleted Banner

    private func recentlyDeletedBanner(for note: Note) -> some View {
        let elapsed = note.deletedAt.flatMap { Calendar.current.dateComponents([.day], from: $0, to: Date()).day } ?? 0
        let remaining = max(0, 30 - elapsed)

        return HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.orange)

            Text("This note is in Recently Deleted and will be permanently removed in \(remaining) \(remaining == 1 ? "day" : "days").")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppleNotesTheme.primaryText)

            Spacer()

            Button("Restore") {
                appState.restoreNote(noteId: note.id)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.accentColor)
            .controlSize(.small)

            Button("Delete Permanently", role: .destructive) {
                appState.deleteNote(noteId: note.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AppleNotesTheme.bannerBackground)
        .overlay(alignment: .bottom) {
            HairlineDivider(axis: .horizontal)
        }
    }

    // MARK: - Clickable Edited / Created Timestamp Header

    private func noteTimestampHeader(for note: Note) -> some View {
        ZStack {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showCreatedDate.toggle()
                }
            } label: {
                let prefix = showCreatedDate ? "Created" : "Edited"
                let date = showCreatedDate ? note.createdAt : note.updatedAt
                Text("\(prefix) \(Self.headerDateFormatter.string(from: date))")
                    .font(AppleNotesTheme.detailTimestampFont)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to toggle between Edited and Created date")

            HStack {
                if appState.isFocusMode, let folder = appState.foldersById[note.folderId] {
                    Label(folder.name, systemImage: folder.icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }

                Spacer()

                if note.isLocked {
                    HStack(spacing: 6) {
                        Label("Unlocked", systemImage: "lock.open.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(appState.accentColor)
                        Button("Lock Now") {
                            appState.lockAllNotes()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(appState.accentColor)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(appState.accentColor.opacity(0.14)))
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: - Bottom Stats / Backlinks / Focus Strip

    private func bottomStatsAndBacklinksStrip(for note: Note) -> some View {
        let readingMinutes = max(1, Int(ceil(Double(max(1, note.wordCount)) / 220.0)))

        return HStack(spacing: 12) {
            // Word / character counts + reading time
            HStack(spacing: 6) {
                Text("\(note.wordCount) \(note.wordCount == 1 ? "word" : "words")")
                Text("·")
                Text("\(note.characterCount) chars")
                if note.wordCount >= 30 {
                    Text("·")
                    Text("\(readingMinutes) min read")
                }
            }
            .font(AppleNotesTheme.statusStripFont)
            .foregroundStyle(AppleNotesTheme.secondaryText)
            .monospacedDigit()

            // Inline clickable tags preview
            if !note.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(note.tags.prefix(4), id: \.self) { tag in
                            Button {
                                appState.selectSingleTag(tag)
                            } label: {
                                Text("#\(tag)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(appState.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(appState.accentColor.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: 260)
            }

            Spacer()

            // Backlinks & outgoing links indicator (opens Inspector)
            Button {
                appState.isInspectorVisible = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10.5))
                    Text("\(appState.activeBacklinks.count) backlinks")
                    if !appState.activeOutgoingLinks.isEmpty {
                        Text("· \(appState.activeOutgoingLinks.count) out")
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(appState.activeBacklinks.isEmpty ? AppleNotesTheme.secondaryText : appState.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(
                        appState.activeBacklinks.isEmpty
                            ? AppleNotesTheme.secondarySurface
                            : appState.accentColor.opacity(0.14)
                    )
                )
            }
            .buttonStyle(.plain)
            .help("Show Backlinks & Inspector (⌥⌘I)")

            // Focus Mode toggle button
            Button {
                appState.toggleFocusMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: appState.isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5))
                    Text(appState.isFocusMode ? "Exit Focus" : "Focus")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(appState.isFocusMode ? appState.accentColor : AppleNotesTheme.secondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(appState.isFocusMode ? appState.accentColor.opacity(0.15) : AppleNotesTheme.secondarySurface)
                )
            }
            .buttonStyle(.plain)
            .help("Toggle Focus Mode (⌥⌘D)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.editorBackground)
    }

    // MARK: - Empty State

    private var emptyDetailState: some View {
        VStack(spacing: 14) {
            Image(systemName: "note.text")
                .font(.system(size: 46, weight: .ultraLight))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            Text("No Note Selected")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            Text("Select a note from the list or press ⌘N to start writing.")
                .font(.system(size: 12.5))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            HStack(spacing: 10) {
                Button {
                    _ = appState.createNewNote()
                } label: {
                    Label("New Note", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.accentColor)

                Button {
                    appState.isTemplatePickerPresented = true
                } label: {
                    Label("From Template", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }

    private static let headerDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .long
        df.timeStyle = .short
        return df
    }()
}
