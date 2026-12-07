import SwiftUI
import AppKit
import Combine
import AexusCore
import AexusEditor

public struct QuickNoteWindowView: View {
    @Binding public var note: Note?; public let settings: AppSettings; @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore; public let availableNotes: [AexusEditor.NoteSummary]; public let availableTags: [String]
    public let taskCategories: [TaskCategory]; public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let onDocumentChange: (NoteDocument) -> Void; public let onCreateNewQuickNote: () -> Void
    public let onOpenInMainWindow: (UUID) -> Void; public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?; public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool; public let onUnlockWithPassword: ((String) -> Bool)?; public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?; public let onQuickLook: ((URL) -> Void)?; public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?
    @State private var isFloatingOnTop = true; @State private var showFormattingPopover = false; @State private var showAddLinkSheet = false

    public init(
        note: Binding<Note?>, settings: AppSettings, commandController: EditorCommandController,
        attachmentStore: AttachmentStore, availableNotes: [AexusEditor.NoteSummary], availableTags: [String],
        taskCategories: [TaskCategory] = [], onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void, onCreateNewQuickNote: @escaping () -> Void,
        onOpenInMainWindow: @escaping (UUID) -> Void, onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?, onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false, onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil, onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil, onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note; self.settings = settings; self.commandController = commandController
        self.attachmentStore = attachmentStore; self.availableNotes = availableNotes; self.availableTags = availableTags
        self.taskCategories = taskCategories; self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange; self.onCreateNewQuickNote = onCreateNewQuickNote
        self.onOpenInMainWindow = onOpenInMainWindow; self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink; self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted; self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics; self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook; self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder; self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder; self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    private var env: SecondaryNoteEnv {
        SecondaryNoteEnv(settings: settings, attachmentStore: attachmentStore, availableNotes: availableNotes, availableTags: availableTags, taskCategories: taskCategories, onCreateTaskCategory: onCreateTaskCategory, onDocumentChange: onDocumentChange, onOpenNoteLink: onOpenNoteLink, onCreateNoteLink: onCreateNoteLink, onAttachmentAdded: onAttachmentAdded, isLockedRedacted: isLockedRedacted, onUnlockWithPassword: onUnlockWithPassword, onUnlockWithBiometrics: onUnlockWithBiometrics, onSelectTag: onSelectTag, onQuickLook: onQuickLook, onAttachmentDeleted: onAttachmentDeleted, databaseBlockBuilder: databaseBlockBuilder, onRequestInsertDatabase: onRequestInsertDatabase, drawioBlockBuilder: drawioBlockBuilder, onRequestInsertDrawio: onRequestInsertDrawio)
    }

    public var body: some View {
        let accent = Color(hex: settings.accentColorHex)
        let canEdit = note != nil && !isLockedRedacted && note?.isDeleted != true
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.18)).frame(width: 22, height: 22)
                        Image(systemName: "bolt.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                    }
                    Text(L10n.t("快速笔记", "Quick Note")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                }
                Spacer(minLength: 6)
                if canEdit {
                    SecondaryFormattingBar(commandController: commandController, availableNotes: availableNotes, accent: accent, isDisabled: false, includeSketch: false, buttonHeight: 24, showFormatting: $showFormattingPopover, showAddLink: $showAddLinkSheet)
                    HairlineDivider(axis: .vertical).frame(height: 15).padding(.horizontal, 2)
                }
                HStack(spacing: 3) {
                    AexusIconToolbarButton(systemImage: isFloatingOnTop ? "pin.fill" : "pin", tooltip: isFloatingOnTop ? L10n.t("已窗口置顶（点击取消）", "Pinned Above Windows (Click to Unpin)") : L10n.t("保持窗口置顶", "Keep Floating on Top"), isActive: isFloatingOnTop, accentColor: accent, size: CGSize(width: 26, height: 24)) { withAnimation(AexusMotion.snappySpring) { isFloatingOnTop.toggle() } }
                    AexusIconToolbarButton(systemImage: "square.and.pencil", tooltip: L10n.t("新建快速笔记", "New Quick Note"), accentColor: accent, size: CGSize(width: 26, height: 24), action: onCreateNewQuickNote)
                    if let active = note {
                        AexusIconToolbarButton(systemImage: "arrow.up.left.and.arrow.down.right", tooltip: L10n.t("在主工作区打开", "Open in Main Workspace"), accentColor: accent, size: CGSize(width: 26, height: 24)) { onOpenInMainWindow(active.id) }
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 7).background(.ultraThinMaterial).background(AexusTokens.sidebarSurface)
            HairlineDivider(axis: .horizontal)

            if let activeNote = note {
                SecondaryNoteBody(note: $note, activeNote: activeNote, env: env, commandController: commandController, accent: accent, showTopTimestamp: true) {
                    if settings.showWordCountBar {
                        HairlineDivider(axis: .horizontal)
                        HStack(spacing: 8) {
                            Text(L10n.t("\(activeNote.wordCount) 词", "\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")")).monospacedDigit()
                            Text("·").foregroundStyle(AexusTokens.tertiaryInk)
                            Text(L10n.t("\(activeNote.characterCount) 字", "\(activeNote.characterCount) chars")).monospacedDigit()
                            if activeNote.wordCount >= 30 {
                                let m = max(1, (activeNote.wordCount + 199) / 200)
                                Text("·").foregroundStyle(AexusTokens.tertiaryInk); Text(L10n.t("约 \(m) 分钟阅读", "~\(m) min read")).monospacedDigit()
                            }
                            Spacer()
                            if isFloatingOnTop {
                                HStack(spacing: 4) { Image(systemName: "pin.fill").font(.system(size: 9.5, weight: .semibold)); Text(L10n.t("已置顶", "Floating")).font(.system(size: 10.5, weight: .semibold)) }
                                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: settings.accentColorHex))
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(accent.opacity(0.14)))
                            }
                        }.font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 12).padding(.vertical, 5.5).background(.ultraThinMaterial).background(AexusTokens.sidebarSurface)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    AexusHeroIconBadge(systemImage: "bolt.horizontal.circle.fill", accentColor: accent, size: 54, iconSize: 24)
                    VStack(spacing: 4) {
                        Text(L10n.t("随时捕捉闪念灵感", "Instant Quick Capture")).font(.system(size: 16.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                        Text(L10n.t("无需离开当前窗口，即刻记录灵感、行内公式、链接或待办任务。", "Jot down fleeting thoughts, inline equations, links, or tasks without leaving your current window.")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk).multilineTextAlignment(.center).frame(maxWidth: 270)
                    }
                    AexusCapsuleButton(L10n.t("新建快速笔记", "New Quick Note"), systemImage: "square.and.pencil", variant: .primary(accent: accent, accentHex: settings.accentColorHex), tooltip: L10n.t("创建一篇新的快速笔记", "Start a fresh Quick Note"), action: onCreateNewQuickNote)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(AexusTokens.canvasPaper)
            }
        }
        .frame(minWidth: 380, minHeight: 340).background(AexusTokens.canvasPaper)
        .focusedSceneValue(\.editorCommandController, canEdit ? commandController : nil)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(QuickWindowFloatingBridge(isFloating: $isFloatingOnTop, windowTitle: note.map { $0.title.isEmpty ? L10n.t("快速笔记", "Quick Note") : L10n.t("快速笔记 — \($0.title)", "Quick Note — \($0.title)") } ?? L10n.t("快速笔记", "Quick Note")))
    }
}

public struct DetachedNoteWindowView: View {
    @Binding public var note: Note?; public let settings: AppSettings; public let attachmentStore: AttachmentStore
    public let availableNotes: [AexusEditor.NoteSummary]; public let availableTags: [String]; public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?; public let onDocumentChange: (NoteDocument) -> Void
    public let onOpenNoteLink: (UUID) -> Void; public let onCreateNoteLink: (String) -> UUID?; public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool; public let onUnlockWithPassword: ((String) -> Bool)?; public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?; public let onQuickLook: ((URL) -> Void)?; public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?
    @StateObject private var commandController = EditorCommandController()
    @State private var isFloatingOnTop = false; @State private var showFormattingPopover = false; @State private var showAddLinkSheet = false; @State private var showCreatedDate = false

    public init(
        note: Binding<Note?>, settings: AppSettings, attachmentStore: AttachmentStore,
        availableNotes: [AexusEditor.NoteSummary], availableTags: [String],
        taskCategories: [TaskCategory] = [], onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void, onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?, onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false, onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil, onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil, onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note; self.settings = settings; self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes; self.availableTags = availableTags
        self.taskCategories = taskCategories; self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange; self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink; self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted; self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics; self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook; self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder; self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder; self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    private var env: SecondaryNoteEnv {
        SecondaryNoteEnv(settings: settings, attachmentStore: attachmentStore, availableNotes: availableNotes, availableTags: availableTags, taskCategories: taskCategories, onCreateTaskCategory: onCreateTaskCategory, onDocumentChange: onDocumentChange, onOpenNoteLink: onOpenNoteLink, onCreateNoteLink: onCreateNoteLink, onAttachmentAdded: onAttachmentAdded, isLockedRedacted: isLockedRedacted, onUnlockWithPassword: onUnlockWithPassword, onUnlockWithBiometrics: onUnlockWithBiometrics, onSelectTag: onSelectTag, onQuickLook: onQuickLook, onAttachmentDeleted: onAttachmentDeleted, databaseBlockBuilder: databaseBlockBuilder, onRequestInsertDatabase: onRequestInsertDatabase, drawioBlockBuilder: drawioBlockBuilder, onRequestInsertDrawio: onRequestInsertDrawio)
    }

    public var body: some View {
        let accent = Color(hex: settings.accentColorHex)
        let disabled = note == nil || isLockedRedacted || note?.isDeleted == true
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SecondaryFormattingBar(commandController: commandController, availableNotes: availableNotes, accent: accent, isDisabled: disabled, includeSketch: true, buttonHeight: 25, showFormatting: $showFormattingPopover, showAddLink: $showAddLinkSheet)
                Spacer(minLength: 8)
                if let active = note {
                    AexusCapsuleButton(showCreatedDate ? L10n.t("创建于 \(quickFmtDate(active.createdAt))", "Created \(quickFmtDate(active.createdAt))") : L10n.t("编辑于 \(quickFmtDate(active.updatedAt))", "Edited \(quickFmtDate(active.updatedAt))"), variant: .ghost, isCompact: true, tooltip: L10n.t("点击切换显示编辑时间或创建时间", "Click to toggle between Edited and Created timestamp")) { showCreatedDate.toggle() }
                }
                Spacer(minLength: 8)
                AexusCapsuleButton(isFloatingOnTop ? L10n.t("已置顶", "Pinned") : L10n.t("置顶", "Float"), systemImage: isFloatingOnTop ? "pin.fill" : "pin", variant: isFloatingOnTop ? .tinted(accent: accent) : .secondary, isCompact: true, tooltip: isFloatingOnTop ? L10n.t("取消窗口置顶", "Disable Float on Top") : L10n.t("保持窗口置顶", "Keep Window Floating on Top")) { withAnimation(AexusMotion.snappySpring) { isFloatingOnTop.toggle() } }
            }.padding(.horizontal, 14).padding(.vertical, 7.5).background(.ultraThinMaterial).background(AexusTokens.sidebarSurface)
            HairlineDivider(axis: .horizontal)

            if let activeNote = note {
                SecondaryNoteBody(note: $note, activeNote: activeNote, env: env, commandController: commandController, accent: accent, showTopTimestamp: false) {
                    if settings.showWordCountBar {
                        HairlineDivider(axis: .horizontal)
                        HStack(spacing: 8) {
                            Text(L10n.t("\(activeNote.wordCount) 词", "\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")")).monospacedDigit()
                            Text("·").foregroundStyle(AexusTokens.tertiaryInk)
                            Text(L10n.t("\(activeNote.characterCount) 字符", "\(activeNote.characterCount) \(activeNote.characterCount == 1 ? "character" : "characters")")).monospacedDigit()
                            if !activeNote.tags.isEmpty {
                                Text("·").foregroundStyle(AexusTokens.tertiaryInk)
                                HStack(spacing: 4) {
                                    ForEach(Array(activeNote.tags.prefix(4)), id: \.self) { tag in
                                        Text("#\(tag)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(AppleNotesTheme.accessibleAccentText(for: settings.accentColorHex))
                                            .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(accent.opacity(0.13)))
                                    }
                                }
                            }
                            Spacer()
                        }.font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 14).padding(.vertical, 6).background(.ultraThinMaterial).background(AexusTokens.sidebarSurface)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    AexusHeroIconBadge(systemImage: "doc.questionmark", accentColor: accent, size: 50, iconSize: 22)
                    Text(L10n.t("无法访问此笔记", "Note Unavailable")).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                    Text(L10n.t("该笔记可能已被删除或移动。", "This note may have been deleted or moved.")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(AexusTokens.canvasPaper)
            }
        }
        .frame(minWidth: 460, minHeight: 400).background(AexusTokens.canvasPaper)
        .focusedSceneValue(\.editorCommandController, disabled ? nil : commandController)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(QuickWindowFloatingBridge(isFloating: $isFloatingOnTop, windowTitle: note.map { $0.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : $0.title } ?? L10n.t("笔记", "Note")))
    }
}

private func quickFmtDate(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: L10n.effectiveLanguageCode))) }

private struct SecondaryNoteEnv {
    let settings: AppSettings; let attachmentStore: AttachmentStore; let availableNotes: [AexusEditor.NoteSummary]; let availableTags: [String]
    let taskCategories: [TaskCategory]; let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?; let onDocumentChange: (NoteDocument) -> Void
    let onOpenNoteLink: (UUID) -> Void; let onCreateNoteLink: (String) -> UUID?; let onAttachmentAdded: (Attachment) -> Void
    let isLockedRedacted: Bool; let onUnlockWithPassword: ((String) -> Bool)?; let onUnlockWithBiometrics: (() async -> Bool)?
    let onSelectTag: ((String) -> Void)?; let onQuickLook: ((URL) -> Void)?; let onAttachmentDeleted: ((UUID) -> Void)?
    let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?
}

private struct SecondaryFormattingBar: View {
    @ObservedObject var commandController: EditorCommandController
    let availableNotes: [AexusEditor.NoteSummary]; let accent: Color; let isDisabled: Bool; let includeSketch: Bool; let buttonHeight: CGFloat
    @Binding var showFormatting: Bool; @Binding var showAddLink: Bool
    var body: some View {
        HStack(spacing: 2) {
            AexusIconToolbarButton(textLabel: "Aa", tooltip: L10n.t("文本格式", "Format Text"), isActive: showFormatting, isDisabled: isDisabled, accentColor: accent, size: CGSize(width: 28, height: buttonHeight)) { showFormatting.toggle() }
                .popover(isPresented: $showFormatting, arrowEdge: .bottom) { FormattingPopoverView(controller: commandController) }
            AexusIconToolbarButton(systemImage: "checklist", tooltip: L10n.t("待办清单 (⇧⌘L)", "Checklist (⇧⌘L)"), isDisabled: isDisabled, accentColor: accent, size: CGSize(width: 26, height: buttonHeight)) { commandController.send(.toggleChecklist) }
            AexusIconToolbarButton(systemImage: "tablecells", tooltip: L10n.t("插入表格", "Insert Table"), isDisabled: isDisabled, accentColor: accent, size: CGSize(width: 26, height: buttonHeight)) { commandController.send(.insertTable) }
            if includeSketch { AexusIconToolbarButton(systemImage: "scribble.variable", tooltip: L10n.t("插入手绘草图", "Insert Inline Sketch"), isDisabled: isDisabled, accentColor: accent, size: CGSize(width: 26, height: buttonHeight)) { commandController.send(.insertSketch) } }
            AexusIconToolbarButton(systemImage: "link", tooltip: L10n.t("添加链接", "Add Link"), isActive: showAddLink, isDisabled: isDisabled, accentColor: accent, size: CGSize(width: 26, height: buttonHeight)) { showAddLink.toggle() }
                .popover(isPresented: $showAddLink, arrowEdge: .bottom) { AddLinkSheet(availableNotes: availableNotes) { commandController.send(.insertInlineLink($0)); showAddLink = false }.frame(minWidth: 340, minHeight: 280) }
        }.padding(.horizontal, includeSketch ? 4 : 3).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).fill(AexusTokens.subtleControlFill.opacity(0.75)))
    }
}

private struct SecondaryNoteBody<Footer: View>: View {
    @Binding var note: Note?; let activeNote: Note; let env: SecondaryNoteEnv; @ObservedObject var commandController: EditorCommandController
    let accent: Color; let showTopTimestamp: Bool; @ViewBuilder let footer: () -> Footer
    var body: some View {
        if env.isLockedRedacted {
            LockedNoteGateView(noteTitle: activeNote.title, passwordHint: nil, biometricsEnabled: env.settings.useBiometricsForLockedNotes && env.onUnlockWithBiometrics != nil, accentColor: accent, onUnlockWithPassword: { env.onUnlockWithPassword?($0) ?? false }, onUnlockWithBiometrics: { await env.onUnlockWithBiometrics?() ?? false })
        } else {
            VStack(spacing: 0) {
                if activeNote.isDeleted {
                    HStack(spacing: 6) { Image(systemName: "trash").font(.system(size: 11, weight: .semibold)); Text(L10n.t("最近删除 — 只读模式", "Recently Deleted — Read Only")).font(.system(size: 11.5, weight: .medium)) }
                        .foregroundStyle(AexusTokens.secondaryInk).frame(maxWidth: .infinity).padding(.vertical, 6).background(AppleNotesTheme.bannerBackground)
                }
                if showTopTimestamp {
                    Text(L10n.t("编辑于 \(quickFmtDate(activeNote.updatedAt))", "Edited \(quickFmtDate(activeNote.updatedAt))")).font(.system(size: 11, weight: .medium)).foregroundStyle(AexusTokens.tertiaryInk).frame(maxWidth: .infinity).padding(.top, 7).padding(.bottom, 2).background(AexusTokens.canvasPaper)
                }
                NoteEditorView(
                    document: Binding(get: { note?.document ?? activeNote.document }, set: { doc in guard var cur = note, !env.isLockedRedacted, !cur.isDeleted else { return }; cur.document = doc; note = cur; env.onDocumentChange(doc) }),
                    noteId: activeNote.id, settings: env.settings, commandController: commandController, attachmentStore: env.attachmentStore,
                    availableNotes: env.availableNotes, availableTags: env.availableTags, onOpenNoteLink: env.onOpenNoteLink,
                    onCreateNoteLink: env.onCreateNoteLink, onSelectTag: { env.onSelectTag?($0) }, onAttachmentAdded: env.onAttachmentAdded,
                    isReadOnly: activeNote.isDeleted, onQuickLook: env.onQuickLook, onAttachmentDeleted: env.onAttachmentDeleted,
                    taskCategories: env.taskCategories, onCreateTaskCategory: env.onCreateTaskCategory, databaseBlockBuilder: env.databaseBlockBuilder,
                    onRequestInsertDatabase: env.onRequestInsertDatabase.map { h in { h(activeNote.id, $0, commandController) } },
                    drawioBlockBuilder: env.drawioBlockBuilder, onRequestInsertDrawio: env.onRequestInsertDrawio.map { h in { h(activeNote.id, $0, commandController) } }
                ).id(activeNote.id)
                footer()
            }
        }
    }
}

private final class QuickWindowObserverNSView: NSView {
    var onMoveToWindow: ((NSWindow) -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let window { onMoveToWindow?(window) } }
}

private struct QuickWindowFloatingBridge: NSViewRepresentable {
    @Binding var isFloating: Bool; let windowTitle: String
    final class Coordinator {
        var lastAppliedFloating: Bool?; var cancellable: AnyCancellable?; weak var hostedView: QuickWindowObserverNSView?; var syncBinding: ((Bool) -> Void)?
        @MainActor func syncFromExternalWindowChange() {
            guard let w = hostedView?.window else { return }; let actual = w.level == .floating
            if let last = lastAppliedFloating, last != actual { lastAppliedFloating = actual; syncBinding?(actual) }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> QuickWindowObserverNSView {
        let view = QuickWindowObserverNSView(frame: .zero), c = context.coordinator, b = _isFloating, f = isFloating, t = windowTitle
        c.hostedView = view; c.syncBinding = { if b.wrappedValue != $0 { b.wrappedValue = $0 } }
        view.onMoveToWindow = { [weak c] w in Task { @MainActor in guard let c else { return }; w.identifier = NSUserInterfaceItemIdentifier("aexus.secondaryNoteWindow"); if !t.isEmpty && w.title != t { w.title = t }; if c.lastAppliedFloating == nil { c.lastAppliedFloating = f; WindowManager.shared.setWindowFloating(w, floating: f) } } }
        c.cancellable = WindowManager.shared.$isKeyWindowFloating.receive(on: RunLoop.main).sink { [weak c] _ in Task { @MainActor in c?.syncFromExternalWindowChange() } }
        return view
    }
    func updateNSView(_ nsView: QuickWindowObserverNSView, context: Context) {
        let c = context.coordinator, b = _isFloating, f = isFloating, t = windowTitle
        c.hostedView = nsView; c.syncBinding = { if b.wrappedValue != $0 { b.wrappedValue = $0 } }
        Task { @MainActor [weak nsView, weak c] in
            guard let w = nsView?.window, let c else { return }
            if !t.isEmpty && w.title != t { w.title = t }
            let actual = w.level == .floating
            if c.lastAppliedFloating != f { c.lastAppliedFloating = f; WindowManager.shared.setWindowFloating(w, floating: f) }
            else if actual != f { c.lastAppliedFloating = actual; c.syncBinding?(actual) }
        }
    }
}
