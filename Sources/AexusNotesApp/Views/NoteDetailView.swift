import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusWorkspace

/// Authentic macOS Apple Notes detail pane with clickable Edited/Created timestamp header,
/// Recently Deleted recovery banner, LockedNoteGateView, NoteEditorView host, and bottom stats/backlinks/focus strip.
public struct NoteDetailView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.colorScheme) private var colorScheme

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var workspaceAccentBlue: Color {
        WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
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
                            accentColor: sidebarStore.accentColor,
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
                        NoteTimestampHeaderView(
                            statsStore: appState.editorStatsStore,
                            isFocusMode: appState.isFocusMode,
                            folder: sidebarStore.snapshot.foldersById[note.folderId],
                            isLocked: note.isLocked,
                            accentColor: sidebarStore.accentColor,
                            accentColorHex: sidebarStore.snapshot.accentHex,
                            onLockAll: {
                                appState.lockAllNotes()
                            }
                        )

                        if !appState.activeDrawioBacklinks.isEmpty {
                            drawioReverseBacklinkStrip(backlinks: appState.activeDrawioBacklinks)
                        }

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
                            },
                            taskCategories: appState.taskCategories,
                            onCreateTaskCategory: { name, icon, colorHex in
                                appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                            },
                            databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                                AnyView(
                                    InlineDatabaseBlockView(
                                        store: appState.workspaceStore,
                                        databaseId: dbId,
                                        preferredViewType: preferredView,
                                        availableNotes: appState.availableNoteTuples,
                                        accentColor: workspaceAccentBlue,
                                        onOpenFullStudio: { targetDbId, viewType in
                                            appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                        },
                                        onDeleteBlock: note.isDeleted ? nil : onDelete,
                                        onUpdateBlock: note.isDeleted ? nil : onUpdate,
                                        contextNoteId: note.id
                                    )
                                )
                            },
                            onRequestInsertDatabase: { viewType in
                                appState.insertInlineDatabaseBlock(into: note.id, preferredViewType: viewType)
                            },
                            drawioBlockBuilder: { diagId, caption, onDelete, onUpdate in
                                AnyView(
                                    InlineDrawioDiagramBlockView(
                                        drawioStore: appState.drawioStore,
                                        diagramId: diagId,
                                        caption: caption,
                                        onOpenInStudio: { targetDiagId in
                                            appState.openDrawioStudio(diagramId: targetDiagId, spotlightNoteId: note.id)
                                        },
                                        onDeleteBlock: note.isDeleted ? nil : onDelete,
                                        onUpdateBlock: note.isDeleted ? nil : onUpdate
                                    )
                                )
                            },
                            onRequestInsertDrawio: { explicitDiagId in
                                appState.insertInlineDrawioBlock(into: note.id, diagramId: explicitDiagId)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if appState.settings.showWordCountBar || appState.isFocusMode || appState.settings.zoomPercentage != 100 {
                            HairlineDivider(axis: .horizontal)
                            BottomStatsStripView(
                                statsStore: appState.editorStatsStore,
                                isFocusMode: appState.isFocusMode,
                                accentColor: sidebarStore.accentColor,
                                accentColorHex: sidebarStore.snapshot.accentHex,
                                zoomPercentage: appState.settings.zoomPercentage,
                                onZoomOut: {
                                    appState.zoomOut()
                                },
                                onResetZoom: {
                                    appState.resetZoom()
                                },
                                onZoomIn: {
                                    appState.zoomIn()
                                },
                                onSelectTag: { tag in
                                    appState.selectSingleTag(tag)
                                },
                                onShowInspector: {
                                    appState.isInspectorVisible = true
                                },
                                onToggleFocusMode: {
                                    appState.toggleFocusMode()
                                }
                            )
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

    private func drawioReverseBacklinkStrip(backlinks: [DrawioNoteBacklink]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "flowchart.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: "#F08705"))
                    Text("关联架构图:")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }

                ForEach(backlinks) { link in
                    Button {
                        appState.openDrawioStudio(
                            diagramId: link.diagramId,
                            pageId: link.pageId,
                            cellId: link.cellId,
                            spotlightNoteId: link.noteId
                        )
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: link.diagramIcon)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(hex: link.diagramAccentHex))
                            Text("\(link.diagramTitle) · \(link.pageName)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppleNotesTheme.primaryText)
                                .lineLimit(1)
                            Image(systemName: "scope")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: link.diagramAccentHex))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color(hex: link.diagramAccentHex).opacity(0.12))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color(hex: link.diagramAccentHex).opacity(0.28), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .help("一键切换至 Draw.io 画布并聚光灯聚焦对应节点")
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 5)
        }
        .background(AppleNotesTheme.editorBackground)
    }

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
            .tint(sidebarStore.accentColor)
            .controlSize(.small)
            .workspacePointingHand()

            Button("Delete Permanently", role: .destructive) {
                appState.deleteNote(noteId: note.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .workspacePointingHand()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AppleNotesTheme.bannerBackground)
        .overlay(alignment: .bottom) {
            HairlineDivider(axis: .horizontal)
        }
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
                .tint(sidebarStore.accentColor)
                .workspacePointingHand()

                Button {
                    sidebarStore.isTemplatePickerPresented = true
                } label: {
                    Label("From Template", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
                .workspacePointingHand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }
}

// MARK: - Isolated Timestamp Header (Observes ONLY EditorStatsStore)

private struct NoteTimestampHeaderView: View {
    @ObservedObject var statsStore: EditorStatsStore
    let isFocusMode: Bool
    let folder: Folder?
    let isLocked: Bool
    let accentColor: Color
    let accentColorHex: String
    let onLockAll: () -> Void

    @State private var showCreatedDate: Bool = false

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: accentColorHex)
    }

    var body: some View {
        ZStack {
            Button {
                showCreatedDate.toggle()
            } label: {
                let prefix = showCreatedDate ? "Created" : "Edited"
                let date = showCreatedDate ? statsStore.createdAt : statsStore.updatedAt
                Text("\(prefix) \(Self.headerDateFormatter.string(from: date))")
                    .font(AppleNotesTheme.detailTimestampFont)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .help("Click to toggle between Edited and Created date")

            HStack(spacing: 8) {
                if isFocusMode, let folder {
                    Label(folder.name, systemImage: folder.icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isLocked {
                    HStack(spacing: 6) {
                        Label("Unlocked", systemImage: "lock.open.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accessibleAccent)
                        Button("Lock Now") {
                            onLockAll()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(accessibleAccent)
                        .workspacePointingHand()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accentColor.opacity(0.14)))
                }
            }
            .padding(.horizontal, 24)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private static let headerDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .long
        df.timeStyle = .short
        return df
    }()
}

// MARK: - Isolated Bottom Stats / Backlinks / Focus Strip (Observes ONLY EditorStatsStore)

private struct BottomStatsStripView: View {
    @ObservedObject var statsStore: EditorStatsStore
    let isFocusMode: Bool
    let accentColor: Color
    let accentColorHex: String
    let zoomPercentage: Int
    let onZoomOut: () -> Void
    let onResetZoom: () -> Void
    let onZoomIn: () -> Void
    let onSelectTag: (String) -> Void
    let onShowInspector: () -> Void
    let onToggleFocusMode: () -> Void

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: accentColorHex)
    }

    var body: some View {
        let wordCount = statsStore.wordCount
        let readingMinutes = max(1, Int(ceil(Double(max(1, wordCount)) / 220.0)))

        HStack(spacing: 12) {
            // Word / character counts + reading time
            HStack(spacing: 6) {
                Text("\(wordCount) \(wordCount == 1 ? "word" : "words")")
                Text("·")
                Text("\(statsStore.characterCount) chars")
                if wordCount >= 30 {
                    Text("·")
                    Text("\(readingMinutes) min read")
                }
            }
            .lineLimit(1)
            .fixedSize()
            .font(AppleNotesTheme.statusStripFont)
            .foregroundStyle(AppleNotesTheme.secondaryText)
            .monospacedDigit()

            // Inline clickable tags preview
            if !statsStore.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(statsStore.tags.prefix(4), id: \.self) { tag in
                            Button {
                                onSelectTag(tag)
                            } label: {
                                Text("#\(tag)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(accessibleAccent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(accentColor.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                        }
                    }
                }
                .frame(maxWidth: 260)
            }

            Spacer()

            // Compact live zoom indicator when zoomed (⌘+ / ⌘- / ⌘0)
            if zoomPercentage != 100 {
                HStack(spacing: 3) {
                    Button(action: onZoomOut) {
                        Image(systemName: "minus")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .help("Zoom Out (⌘-)")

                    Button(action: onResetZoom) {
                        Text("\(zoomPercentage)%")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accessibleAccent)
                            .padding(.horizontal, 3)
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .help("Reset Zoom to 100% (⌘0)")

                    Button(action: onZoomIn) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .help("Zoom In (⌘+)")
                }
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(accentColor.opacity(0.14)))
            }

            // Backlinks & outgoing links indicator (opens Inspector)
            Button {
                onShowInspector()
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11.5))
                    Text("\(statsStore.backlinksCount) backlinks")
                    if statsStore.outgoingLinksCount > 0 {
                        Text("· \(statsStore.outgoingLinksCount) out")
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(statsStore.backlinksCount == 0 ? AppleNotesTheme.secondaryText : accessibleAccent)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(
                        statsStore.backlinksCount == 0
                            ? AppleNotesTheme.secondarySurface
                            : accentColor.opacity(0.14)
                    )
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .workspacePointingHand()
            .help("Show Backlinks & Inspector (⌥⌘I)")

            // Focus Mode toggle button
            Button {
                onToggleFocusMode()
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11.5))
                    Text(isFocusMode ? "Exit Focus" : "Focus")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isFocusMode ? accessibleAccent : AppleNotesTheme.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(isFocusMode ? accentColor.opacity(0.15) : AppleNotesTheme.secondarySurface)
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .workspacePointingHand()
            .help("Toggle Focus Mode (⌥⌘D)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.editorBackground)
    }
}
