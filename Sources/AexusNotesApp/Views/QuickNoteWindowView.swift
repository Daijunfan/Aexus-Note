import SwiftUI
import AppKit
import Combine
import AexusCore
import AexusEditor

// MARK: - Quick Note Floating Capture Window

/// Tactile macOS Sequoia floating Quick Note window (`⌃⌥⌘N`) with frosted glass header strip,
/// spring-responsive toolbar controls, whisper-quiet paper metadata, and live pin-on-top indicator.
public struct QuickNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore
    public let availableNotes: [AexusEditor.NoteSummary]
    public let availableTags: [String]
    public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let onDocumentChange: (NoteDocument) -> Void
    public let onCreateNewQuickNote: () -> Void
    public let onOpenInMainWindow: (UUID) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool
    public let onUnlockWithPassword: ((String) -> Bool)?
    public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?
    public let onQuickLook: ((URL) -> Void)?
    public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isFloatingOnTop: Bool = true
    @State private var showFormattingPopover: Bool = false
    @State private var showAddLinkSheet: Bool = false

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        commandController: EditorCommandController,
        attachmentStore: AttachmentStore,
        availableNotes: [AexusEditor.NoteSummary],
        availableTags: [String],
        taskCategories: [TaskCategory] = [],
        onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onCreateNewQuickNote: @escaping () -> Void,
        onOpenInMainWindow: @escaping (UUID) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false,
        onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil,
        onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.taskCategories = taskCategories
        self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange
        self.onCreateNewQuickNote = onCreateNewQuickNote
        self.onOpenInMainWindow = onOpenInMainWindow
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
        self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder
        self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder
        self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    public var body: some View {
        let _ = l10n.language
        let accent = Color(hex: settings.accentColorHex)

        VStack(spacing: 0) {
            quickNoteGlassToolbar(accent: accent)
            HairlineDivider(axis: .horizontal)

            if let activeNote = note {
                if isLockedRedacted {
                    LockedNoteGateView(
                        noteTitle: activeNote.title,
                        passwordHint: nil,
                        biometricsEnabled: settings.useBiometricsForLockedNotes && onUnlockWithBiometrics != nil,
                        accentColor: accent,
                        onUnlockWithPassword: { password in
                            onUnlockWithPassword?(password) ?? false
                        },
                        onUnlockWithBiometrics: {
                            await onUnlockWithBiometrics?() ?? false
                        }
                    )
                } else {
                    VStack(spacing: 0) {
                        if activeNote.isDeleted {
                            readOnlyTrashBanner
                        }

                        // Calm editorial timestamp strip
                        HStack(spacing: 6) {
                            Spacer()
                            Text(L10n.t("编辑于 \(QuickWindowHelpers.formattedDate(activeNote.updatedAt))", "Edited \(QuickWindowHelpers.formattedDate(activeNote.updatedAt))"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                            Spacer()
                        }
                        .padding(.top, 7)
                        .padding(.bottom, 2)
                        .background(AexusTokens.canvasPaper)

                        NoteEditorView(
                            document: documentBinding(fallback: activeNote.document),
                            noteId: activeNote.id,
                            settings: settings,
                            commandController: commandController,
                            attachmentStore: attachmentStore,
                            availableNotes: availableNotes,
                            availableTags: availableTags,
                            onOpenNoteLink: onOpenNoteLink,
                            onCreateNoteLink: onCreateNoteLink,
                            onSelectTag: { onSelectTag?($0) },
                            onAttachmentAdded: onAttachmentAdded,
                            isReadOnly: activeNote.isDeleted,
                            onQuickLook: onQuickLook,
                            onAttachmentDeleted: onAttachmentDeleted,
                            taskCategories: taskCategories,
                            onCreateTaskCategory: onCreateTaskCategory,
                            databaseBlockBuilder: databaseBlockBuilder,
                            onRequestInsertDatabase: onRequestInsertDatabase.map { handler in
                                { viewType in
                                    handler(activeNote.id, viewType, commandController)
                                }
                            },
                            drawioBlockBuilder: drawioBlockBuilder,
                            onRequestInsertDrawio: onRequestInsertDrawio.map { handler in
                                { explicitDiagId in
                                    handler(activeNote.id, explicitDiagId, commandController)
                                }
                            }
                        )
                        .id(activeNote.id)

                        if settings.showWordCountBar {
                            quickNoteTelemetryFooter(activeNote: activeNote, accent: accent)
                        }
                    }
                }
            } else {
                emptyQuickNoteCanvas(accent: accent)
            }
        }
        .frame(minWidth: 380, minHeight: 340)
        .background(AexusTokens.canvasPaper)
        .focusedSceneValue(\.editorCommandController, (note != nil && !isLockedRedacted && note?.isDeleted != true) ? commandController : nil)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(
            QuickWindowFloatingBridge(
                isFloating: $isFloatingOnTop,
                windowTitle: note.map {
                    $0.title.isEmpty
                        ? L10n.t("快速笔记", "Quick Note")
                        : L10n.t("快速笔记 — \($0.title)", "Quick Note — \($0.title)")
                } ?? L10n.t("快速笔记", "Quick Note")
            )
        )
    }

    // MARK: - Quick Note Top Frosted Bar

    private func quickNoteGlassToolbar(accent: Color) -> some View {
        let canFormat = (note != nil && !isLockedRedacted && note?.isDeleted != true)

        return HStack(spacing: 6) {
            // Identity Pill
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accent.opacity(0.18))
                        .frame(width: 22, height: 22)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                }

                Text(L10n.t("快速笔记", "Quick Note"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
            }

            Spacer(minLength: 6)

            if canFormat {
                HStack(spacing: 2) {
                    AexusIconToolbarButton(
                        textLabel: "Aa",
                        tooltip: L10n.t("字体与排版格式", "Typography & Formatting"),
                        isActive: showFormattingPopover,
                        accentColor: accent,
                        size: CGSize(width: 28, height: 24)
                    ) {
                        showFormattingPopover.toggle()
                    }
                    .popover(isPresented: $showFormattingPopover, arrowEdge: .bottom) {
                        FormattingPopoverView(controller: commandController)
                    }

                    AexusIconToolbarButton(
                        systemImage: "checklist",
                        tooltip: L10n.t("切换待办清单 (⇧⌘L)", "Toggle Checklist (⇧⌘L)"),
                        accentColor: accent,
                        size: CGSize(width: 26, height: 24)
                    ) {
                        commandController.send(.toggleChecklist)
                    }

                    AexusIconToolbarButton(
                        systemImage: "tablecells",
                        tooltip: L10n.t("插入表格", "Insert Table"),
                        accentColor: accent,
                        size: CGSize(width: 26, height: 24)
                    ) {
                        commandController.send(.insertTable)
                    }

                    AexusIconToolbarButton(
                        systemImage: "link",
                        tooltip: L10n.t("插入链接", "Insert Link"),
                        isActive: showAddLinkSheet,
                        accentColor: accent,
                        size: CGSize(width: 26, height: 24)
                    ) {
                        showAddLinkSheet.toggle()
                    }
                    .popover(isPresented: $showAddLinkSheet, arrowEdge: .bottom) {
                        AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                            commandController.send(.insertInlineLink(inlineLink))
                            showAddLinkSheet = false
                        }
                        .frame(minWidth: 340, minHeight: 280)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                        .fill(AexusTokens.subtleControlFill.opacity(0.75))
                )

                HairlineDivider(axis: .vertical)
                    .frame(height: 15)
                    .padding(.horizontal, 2)
            }

            // Window & Pin Actions
            HStack(spacing: 3) {
                AexusIconToolbarButton(
                    systemImage: isFloatingOnTop ? "pin.fill" : "pin",
                    tooltip: isFloatingOnTop
                        ? L10n.t("已窗口置顶（点击取消）", "Pinned Above Windows (Click to Unpin)")
                        : L10n.t("保持窗口置顶", "Keep Floating on Top"),
                    isActive: isFloatingOnTop,
                    accentColor: accent,
                    size: CGSize(width: 26, height: 24)
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        isFloatingOnTop.toggle()
                    }
                }

                AexusIconToolbarButton(
                    systemImage: "square.and.pencil",
                    tooltip: L10n.t("新建快速笔记", "New Quick Note"),
                    accentColor: accent,
                    size: CGSize(width: 26, height: 24)
                ) {
                    onCreateNewQuickNote()
                }

                if let activeNote = note {
                    AexusIconToolbarButton(
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        tooltip: L10n.t("在主工作区打开", "Open in Main Workspace"),
                        accentColor: accent,
                        size: CGSize(width: 26, height: 24)
                    ) {
                        onOpenInMainWindow(activeNote.id)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .background(AexusTokens.sidebarSurface)
    }

    private func quickNoteTelemetryFooter(activeNote: Note, accent: Color) -> some View {
        VStack(spacing: 0) {
            HairlineDivider(axis: .horizontal)

            HStack(spacing: 8) {
                Text(L10n.t("\(activeNote.wordCount) 词", "\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")"))
                    .monospacedDigit()
                Text("·")
                    .foregroundStyle(AexusTokens.tertiaryInk)
                Text(L10n.t("\(activeNote.characterCount) 字", "\(activeNote.characterCount) chars"))
                    .monospacedDigit()

                if activeNote.wordCount >= 30 {
                    let readMinutes = max(1, (activeNote.wordCount + 199) / 200)
                    Text("·")
                        .foregroundStyle(AexusTokens.tertiaryInk)
                    Text(L10n.t("约 \(readMinutes) 分钟阅读", "~\(readMinutes) min read"))
                        .monospacedDigit()
                }

                Spacer()

                if isFloatingOnTop {
                    HStack(spacing: 4) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L10n.t("已置顶", "Floating"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: settings.accentColorHex))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.14)))
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(AexusTokens.secondaryInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background(.ultraThinMaterial)
            .background(AexusTokens.sidebarSurface)
        }
    }

    private func emptyQuickNoteCanvas(accent: Color) -> some View {
        VStack(spacing: 14) {
            AexusHeroIconBadge(
                systemImage: "bolt.horizontal.circle.fill",
                accentColor: accent,
                size: 54,
                iconSize: 24
            )

            VStack(spacing: 4) {
                Text(L10n.t("随时捕捉闪念灵感", "Instant Quick Capture"))
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)

                Text(L10n.t("无需离开当前窗口，即刻记录灵感、行内公式、链接或待办任务。", "Jot down fleeting thoughts, inline equations, links, or tasks without leaving your current window."))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.secondaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 270)
            }

            AexusCapsuleButton(
                L10n.t("新建快速笔记", "New Quick Note"),
                systemImage: "square.and.pencil",
                variant: .primary(accent: accent, accentHex: settings.accentColorHex),
                tooltip: L10n.t("创建一篇新的快速笔记", "Start a fresh Quick Note")
            ) {
                onCreateNewQuickNote()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AexusTokens.canvasPaper)
    }

    private var readOnlyTrashBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .semibold))
            Text(L10n.t("最近删除 — 只读模式", "Recently Deleted — Read Only"))
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(AexusTokens.secondaryInk)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.bannerBackground)
    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                guard var current = note, !isLockedRedacted, !current.isDeleted else { return }
                current.document = updatedDoc
                note = current
                onDocumentChange(updatedDoc)
            }
        )
    }
}

// MARK: - Detached Standalone Note Window

/// Standalone side-by-side note window with tactile frosted formatting bar and Float-on-Top capsule.
public struct DetachedNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    public let attachmentStore: AttachmentStore
    public let availableNotes: [AexusEditor.NoteSummary]
    public let availableTags: [String]
    public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let onDocumentChange: (NoteDocument) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool
    public let onUnlockWithPassword: ((String) -> Bool)?
    public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?
    public let onQuickLook: ((URL) -> Void)?
    public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?

    @ObservedObject private var l10n = AexusLocalization.shared
    @StateObject private var commandController = EditorCommandController()
    @State private var isFloatingOnTop: Bool = false
    @State private var showFormattingPopover: Bool = false
    @State private var showAddLinkSheet: Bool = false
    @State private var showCreatedDate: Bool = false

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        attachmentStore: AttachmentStore,
        availableNotes: [AexusEditor.NoteSummary],
        availableTags: [String],
        taskCategories: [TaskCategory] = [],
        onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false,
        onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil,
        onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note
        self.settings = settings
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.taskCategories = taskCategories
        self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
        self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder
        self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder
        self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    public var body: some View {
        let _ = l10n.language
        let accent = Color(hex: settings.accentColorHex)
        let isEditingDisabled = note == nil || isLockedRedacted || note?.isDeleted == true

        VStack(spacing: 0) {
            detachedGlassToolbar(accent: accent, isEditingDisabled: isEditingDisabled)
            HairlineDivider(axis: .horizontal)

            if let activeNote = note {
                if isLockedRedacted {
                    LockedNoteGateView(
                        noteTitle: activeNote.title,
                        passwordHint: nil,
                        biometricsEnabled: settings.useBiometricsForLockedNotes && onUnlockWithBiometrics != nil,
                        accentColor: accent,
                        onUnlockWithPassword: { password in
                            onUnlockWithPassword?(password) ?? false
                        },
                        onUnlockWithBiometrics: {
                            await onUnlockWithBiometrics?() ?? false
                        }
                    )
                } else {
                    if activeNote.isDeleted {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L10n.t("最近删除 — 只读模式", "Recently Deleted — Read Only"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(AppleNotesTheme.bannerBackground)
                    }

                    NoteEditorView(
                        document: documentBinding(fallback: activeNote.document),
                        noteId: activeNote.id,
                        settings: settings,
                        commandController: commandController,
                        attachmentStore: attachmentStore,
                        availableNotes: availableNotes,
                        availableTags: availableTags,
                        onOpenNoteLink: onOpenNoteLink,
                        onCreateNoteLink: onCreateNoteLink,
                        onSelectTag: { onSelectTag?($0) },
                        onAttachmentAdded: onAttachmentAdded,
                        isReadOnly: activeNote.isDeleted,
                        onQuickLook: onQuickLook,
                        onAttachmentDeleted: onAttachmentDeleted,
                        taskCategories: taskCategories,
                        onCreateTaskCategory: onCreateTaskCategory,
                        databaseBlockBuilder: databaseBlockBuilder,
                        onRequestInsertDatabase: onRequestInsertDatabase.map { handler in
                            { viewType in
                                handler(activeNote.id, viewType, commandController)
                            }
                        },
                        drawioBlockBuilder: drawioBlockBuilder,
                        onRequestInsertDrawio: onRequestInsertDrawio.map { handler in
                            { explicitDiagId in
                                handler(activeNote.id, explicitDiagId, commandController)
                            }
                        }
                    )
                    .id(activeNote.id)

                    if settings.showWordCountBar {
                        HairlineDivider(axis: .horizontal)
                        HStack(spacing: 8) {
                            Text(L10n.t("\(activeNote.wordCount) 词", "\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")"))
                                .monospacedDigit()
                            Text("·")
                                .foregroundStyle(AexusTokens.tertiaryInk)
                            Text(L10n.t("\(activeNote.characterCount) 字符", "\(activeNote.characterCount) \(activeNote.characterCount == 1 ? "character" : "characters")"))
                                .monospacedDigit()

                            if !activeNote.tags.isEmpty {
                                Text("·")
                                    .foregroundStyle(AexusTokens.tertiaryInk)
                                HStack(spacing: 4) {
                                    ForEach(Array(activeNote.tags.prefix(4)), id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: settings.accentColorHex))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(accent.opacity(0.13)))
                                    }
                                }
                            }
                            Spacer()
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .background(AexusTokens.sidebarSurface)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    AexusHeroIconBadge(
                        systemImage: "doc.questionmark",
                        accentColor: accent,
                        size: 50,
                        iconSize: 22
                    )
                    Text(L10n.t("无法访问此笔记", "Note Unavailable"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                    Text(L10n.t("该笔记可能已被删除或移动。", "This note may have been deleted or moved."))
                        .font(.system(size: 12))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AexusTokens.canvasPaper)
            }
        }
        .frame(minWidth: 460, minHeight: 400)
        .background(AexusTokens.canvasPaper)
        .focusedSceneValue(\.editorCommandController, (note != nil && !isLockedRedacted && note?.isDeleted != true) ? commandController : nil)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(
            QuickWindowFloatingBridge(
                isFloating: $isFloatingOnTop,
                windowTitle: note.map { $0.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : $0.title } ?? L10n.t("笔记", "Note")
            )
        )
    }

    private func detachedGlassToolbar(accent: Color, isEditingDisabled: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                AexusIconToolbarButton(
                    textLabel: "Aa",
                    tooltip: L10n.t("文本格式", "Format Text"),
                    isActive: showFormattingPopover,
                    isDisabled: isEditingDisabled,
                    accentColor: accent,
                    size: CGSize(width: 28, height: 25)
                ) {
                    showFormattingPopover.toggle()
                }
                .popover(isPresented: $showFormattingPopover, arrowEdge: .bottom) {
                    FormattingPopoverView(controller: commandController)
                }

                AexusIconToolbarButton(
                    systemImage: "checklist",
                    tooltip: L10n.t("待办清单 (⇧⌘L)", "Checklist (⇧⌘L)"),
                    isDisabled: isEditingDisabled,
                    accentColor: accent,
                    size: CGSize(width: 26, height: 25)
                ) {
                    commandController.send(.toggleChecklist)
                }

                AexusIconToolbarButton(
                    systemImage: "tablecells",
                    tooltip: L10n.t("插入表格", "Insert Table"),
                    isDisabled: isEditingDisabled,
                    accentColor: accent,
                    size: CGSize(width: 26, height: 25)
                ) {
                    commandController.send(.insertTable)
                }

                AexusIconToolbarButton(
                    systemImage: "scribble.variable",
                    tooltip: L10n.t("插入手绘草图", "Insert Inline Sketch"),
                    isDisabled: isEditingDisabled,
                    accentColor: accent,
                    size: CGSize(width: 26, height: 25)
                ) {
                    commandController.send(.insertSketch)
                }

                AexusIconToolbarButton(
                    systemImage: "link",
                    tooltip: L10n.t("添加链接", "Add Link"),
                    isActive: showAddLinkSheet,
                    isDisabled: isEditingDisabled,
                    accentColor: accent,
                    size: CGSize(width: 26, height: 25)
                ) {
                    showAddLinkSheet.toggle()
                }
                .popover(isPresented: $showAddLinkSheet, arrowEdge: .bottom) {
                    AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                        commandController.send(.insertInlineLink(inlineLink))
                        showAddLinkSheet = false
                    }
                    .frame(minWidth: 340, minHeight: 280)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .fill(AexusTokens.subtleControlFill.opacity(0.75))
            )

            Spacer(minLength: 8)

            if let activeNote = note {
                AexusCapsuleButton(
                    showCreatedDate
                        ? L10n.t("创建于 \(QuickWindowHelpers.formattedDate(activeNote.createdAt))", "Created \(QuickWindowHelpers.formattedDate(activeNote.createdAt))")
                        : L10n.t("编辑于 \(QuickWindowHelpers.formattedDate(activeNote.updatedAt))", "Edited \(QuickWindowHelpers.formattedDate(activeNote.updatedAt))"),
                    variant: .ghost,
                    isCompact: true,
                    tooltip: L10n.t("点击切换显示编辑时间或创建时间", "Click to toggle between Edited and Created timestamp")
                ) {
                    withAnimation(AexusMotion.microHover) {
                        showCreatedDate.toggle()
                    }
                }
            }

            Spacer(minLength: 8)

            AexusCapsuleButton(
                isFloatingOnTop ? L10n.t("已置顶", "Pinned") : L10n.t("置顶", "Float"),
                systemImage: isFloatingOnTop ? "pin.fill" : "pin",
                variant: isFloatingOnTop ? .tinted(accent: accent) : .secondary,
                isCompact: true,
                tooltip: isFloatingOnTop
                    ? L10n.t("取消窗口置顶", "Disable Float on Top")
                    : L10n.t("保持窗口置顶", "Keep Window Floating on Top")
            ) {
                withAnimation(AexusMotion.snappySpring) {
                    isFloatingOnTop.toggle()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7.5)
        .background(.ultraThinMaterial)
        .background(AexusTokens.sidebarSurface)
    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                guard var current = note, !isLockedRedacted, !current.isDeleted else { return }
                current.document = updatedDoc
                note = current
                onDocumentChange(updatedDoc)
            }
        )
    }
}

// MARK: - Private Window Helpers & NSWindow Level Bridge

private enum QuickWindowHelpers {
    static func formattedDate(_ date: Date) -> String {
        let locale = Locale(identifier: L10n.effectiveLanguageCode)
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }
}

private final class QuickWindowObserverNSView: NSView {
    var onMoveToWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onMoveToWindow?(window)
        }
    }
}

private struct QuickWindowFloatingBridge: NSViewRepresentable {
    @Binding var isFloating: Bool
    let windowTitle: String

    final class Coordinator {
        var lastAppliedFloating: Bool?
        var cancellable: AnyCancellable?
        weak var hostedView: QuickWindowObserverNSView?
        var syncBinding: ((Bool) -> Void)?

        @MainActor
        func syncFromExternalWindowChange() {
            guard let window = hostedView?.window else { return }
            let actualFloating = (window.level == .floating)
            if let last = lastAppliedFloating, last != actualFloating {
                lastAppliedFloating = actualFloating
                syncBinding?(actualFloating)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> QuickWindowObserverNSView {
        let view = QuickWindowObserverNSView(frame: .zero)
        let coordinator = context.coordinator
        let floatingBinding = _isFloating
        coordinator.hostedView = view
        coordinator.syncBinding = { newValue in
            if floatingBinding.wrappedValue != newValue {
                floatingBinding.wrappedValue = newValue
            }
        }

        let initialFloating = isFloating
        let initialTitle = windowTitle
        view.onMoveToWindow = { [weak coordinator] window in
            Task { @MainActor in
                guard let coordinator else { return }
                window.identifier = NSUserInterfaceItemIdentifier("aexus.secondaryNoteWindow")
                if !initialTitle.isEmpty && window.title != initialTitle {
                    window.title = initialTitle
                }
                if coordinator.lastAppliedFloating == nil {
                    coordinator.lastAppliedFloating = initialFloating
                    WindowManager.shared.setWindowFloating(window, floating: initialFloating)
                }
            }
        }

        coordinator.cancellable = WindowManager.shared.$isKeyWindowFloating
            .receive(on: RunLoop.main)
            .sink { [weak coordinator] _ in
                Task { @MainActor in
                    coordinator?.syncFromExternalWindowChange()
                }
            }

        return view
    }

    func updateNSView(_ nsView: QuickWindowObserverNSView, context: Context) {
        let coordinator = context.coordinator
        let floatingBinding = _isFloating
        coordinator.hostedView = nsView
        coordinator.syncBinding = { newValue in
            if floatingBinding.wrappedValue != newValue {
                floatingBinding.wrappedValue = newValue
            }
        }

        let desiredFloating = isFloating
        let desiredTitle = windowTitle
        Task { @MainActor [weak nsView, weak coordinator] in
            guard let window = nsView?.window, let coordinator else { return }
            if !desiredTitle.isEmpty && window.title != desiredTitle {
                window.title = desiredTitle
            }

            let actualFloating = (window.level == .floating)
            if coordinator.lastAppliedFloating == nil {
                coordinator.lastAppliedFloating = desiredFloating
                WindowManager.shared.setWindowFloating(window, floating: desiredFloating)
            } else if coordinator.lastAppliedFloating != desiredFloating {
                coordinator.lastAppliedFloating = desiredFloating
                WindowManager.shared.setWindowFloating(window, floating: desiredFloating)
            } else if actualFloating != desiredFloating {
                coordinator.lastAppliedFloating = actualFloating
                coordinator.syncBinding?(actualFloating)
            }
        }
    }
}
