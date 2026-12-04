import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusWorkspace

/// Authentic macOS Apple Notes detail pane with Node Flow Back Return Bar, clickable Edited/Created timestamp header,
/// Recently Deleted recovery banner, LockedNoteGateView, NoteEditorView host, and bottom stats/backlinks/focus strip.
public struct NoteDetailView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteContextStore: NoteContextStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteContextStore = ObservedObject(wrappedValue: appState.noteContextStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    private var workspaceAccentBlue: Color {
        WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }

    public var body: some View {
        let _ = l10n.language

        Group {
            if let note = appState.activeNote {
                VStack(spacing: 0) {
                    if let diagramReturn = sidebarStore.activeDiagramReturnTarget {
                        nodeFlowReturnBanner(
                            diagramTarget: diagramReturn,
                            immediateTarget: sidebarStore.activeReturnTarget,
                            hopsSinceDiagram: sidebarStore.returnHopsSinceDiagram
                        )
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if note.isDeleted {
                        recentlyDeletedBanner(for: note)
                    }

                    if note.isLocked && !appState.isNoteUnlocked(note.id) {
                        LockedNoteGateView(
                            noteTitle: note.title.isEmpty ? L10n.t("已锁定笔记", "Locked Note") : note.title,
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
                            uiZoomScale: sidebarStore.uiZoomScale,
                            onLockAll: {
                                appState.lockAllNotes()
                            }
                        )

                        let related = appState.activeCrossLinks.filter {
                            [.mindMap, .mindMapNode, .studyExcerpt].contains($0.counterpart.kind)
                        }
                        if !appState.activeDrawioBacklinks.isEmpty || !related.isEmpty {
                            relatedDocumentsStrip(diagrams: appState.activeDrawioBacklinks, references: related)
                        }

                        NoteEditorView(
                            document: appState.documentBinding(for: note.id),
                            noteId: note.id,
                            settings: editorSettings(for: note.document),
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
                                uiZoomScale: sidebarStore.uiZoomScale,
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
                .animation(AexusMotion.snappySpring, value: sidebarStore.activeDiagramReturnTarget)
                .background(AppleNotesTheme.editorBackground)
            } else {
                emptyDetailState
            }
        }
    }

    // MARK: - Prominent Node Flow Return Bar (`← 返回「节点流图 · ...」`)

    private func nodeFlowReturnBanner(
        diagramTarget: DiagramReturnTarget,
        immediateTarget: NavigationReturnTarget?,
        hopsSinceDiagram: Int
    ) -> some View {
        let accent = workspaceAccentBlue
        let returnLabel = L10n.t(
            "返回「节点流图 · \(diagramTarget.displayLabel)」",
            "Back to Node Flow · \(diagramTarget.displayLabel)"
        )

        return HStack(spacing: 8) {
            Button {
                appState.returnToNodeFlowOrigin()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11.5, weight: .bold))
                    Image(systemName: "flowchart")
                        .font(.system(size: 11.5, weight: .semibold))
                        .opacity(0.92)
                    Text(returnLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    AexusKbdBadge("⌘[", fontSize: 10)
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.11))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accent.opacity(colorScheme == .dark ? 0.42 : 0.28), lineWidth: 0.85)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 999))
            .workspacePointingHand()
            .help(L10n.t("返回来源节点流图并重新聚焦原形状 (⌘[)", "Return to origin Node Flow diagram and highlight shape (⌘[)"))
            .accessibilityLabel(returnLabel)

            if hopsSinceDiagram > 0, case .note(_, let prevTitle) = immediateTarget {
                let cleanPrev = prevTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? L10n.t("上一篇笔记", "Previous Note")
                    : prevTitle
                Button {
                    appState.navigateBack()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(L10n.t("上一篇：\(cleanPrev)", "Previous: \(cleanPrev)"))
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(AexusTokens.subtleControlFill, in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 999, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("返回上一篇浏览的笔记", "Step back to previous note"))
            }

            Spacer(minLength: 6)

            Button {
                withAnimation(AexusMotion.snappySpring) {
                    appState.dismissNavigationReturnTarget()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 11, showHoverBackground: true))
            .workspacePointingHand()
            .help(L10n.t("隐藏返回栏", "Dismiss return bar"))
            .accessibilityLabel(L10n.t("隐藏返回栏", "Dismiss return bar"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7.5)
        .background(
            colorScheme == .dark
                ? accent.opacity(0.08)
                : accent.opacity(0.045)
        )
        .overlay(alignment: .bottom) {
            HairlineDivider(axis: .horizontal)
        }
    }

    // MARK: - Recently Deleted Banner

    private func editorSettings(for document: NoteDocument) -> AppSettings {
        var settings = appState.settings
        if case .richText(_, let paragraphs)? = document.segments.first, paragraphs.first?.style == .title {
            settings.newNoteStartsWith = .title
        }
        return settings
    }

    private func relatedDocumentsStrip(diagrams: [DrawioNoteBacklink], references: [ResolvedCrossLinkSummary]) -> some View {
        let row = HStack(spacing: 8) {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .accessibilityLabel(L10n.t("关联内容", "Related Items"))

            ForEach(diagrams) { link in
                relatedDocumentButton(
                    title: "\(link.diagramTitle) · \(link.pageName)",
                    icon: link.diagramIcon,
                    tint: Color(hex: link.diagramAccentHex),
                    help: L10n.t("打开对应的节点流图形状", "Open bound shape in Node Flow")
                ) {
                    appState.openDrawioStudio(
                        diagramId: link.diagramId,
                        pageId: link.pageId,
                        cellId: link.cellId,
                        spotlightNoteId: link.noteId
                    )
                }
            }
            ForEach(references) { item in
                let isStudy = item.counterpart.kind == .studyExcerpt
                relatedDocumentButton(
                    title: item.title,
                    icon: isStudy ? "book.pages" : "arrow.triangle.branch",
                    tint: sidebarStore.accessibleAccentColor,
                    help: isStudy
                        ? L10n.t("打开阅读器来源", "Open Reader Source")
                        : L10n.t("打开思维导图主题", "Open Mind Map Topic")
                ) { appState.openCrossLink(item) }
            }
        }
        return Group {
            if diagrams.count + references.count == 1 {
                row
            } else {
                ViewThatFits(in: .horizontal) {
                    row.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: false) { row }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26)
        .padding(.vertical, 5)
        .background(AppleNotesTheme.editorBackground)
    }

    private func relatedDocumentButton(
        title: String, icon: String, tint: Color, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(AppleNotesTheme.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint.opacity(0.10), in: Capsule())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12, showHoverBackground: true))
        .workspacePointingHand()
        .accessibilityLabel(title)
        .help(help)
    }

    private func recentlyDeletedBanner(for note: Note) -> some View {
        let elapsed = note.deletedAt.flatMap { Calendar.current.dateComponents([.day], from: $0, to: Date()).day } ?? 0
        let remaining = max(0, 30 - elapsed)
        let primaryInk = AppleNotesTheme.contrastingForeground(forAccentHex: sidebarStore.snapshot.accentHex)

        return HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.orange)

            Text(
                L10n.t(
                    "此笔记位于最近删除中，将在 \(remaining) 天后永久删除。",
                    "This note is in Recently Deleted and will be permanently removed in \(remaining) days."
                )
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppleNotesTheme.primaryText)
            .lineLimit(2)

            Spacer(minLength: 6)

            Button {
                appState.restoreNote(noteId: note.id)
            } label: {
                Text(L10n.t("恢复", "Restore"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(sidebarStore.accentColor, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm))
            .fixedSize()
            .workspacePointingHand()

            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Text(L10n.t("永久删除", "Delete Permanently"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.24), lineWidth: 0.75)
                    )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: true))
            .fixedSize()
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
        let primaryInk = AppleNotesTheme.contrastingForeground(forAccentHex: sidebarStore.snapshot.accentHex)

        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(sidebarStore.accentColor.opacity(colorScheme == .dark ? 0.14 : 0.10))
                    .frame(width: 72, height: 72)
                Image(systemName: "note.text")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(sidebarStore.accentColor)
            }

            VStack(spacing: 6) {
                Text(L10n.t("开始记录灵感", "Capture Your Ideas"))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Text(L10n.t(
                    "在左侧选择一篇笔记，或新建空白笔记，支持富文本、数学公式、表格与双向链接。",
                    "Select a note on the left or create a blank one with rich text, math, tables, and bidirectional links."
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .lineSpacing(2)
            }

            HStack(spacing: 10) {
                Button {
                    _ = appState.createNewNote()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L10n.t("新建笔记", "New Note"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .fill(sidebarStore.accentColor)
                    )
                    .shadow(color: sidebarStore.accentColor.opacity(0.24), radius: 8, x: 0, y: 3)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.md))
                .workspacePointingHand()

                Button {
                    sidebarStore.isTemplatePickerPresented = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                        Text(L10n.t("从模板新建", "From Template"))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .fill(AexusTokens.subtleControlFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .strokeBorder(AexusTokens.hairline, lineWidth: 0.8)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.md, showHoverBackground: true))
                .workspacePointingHand()
            }

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    AexusKbdBadge("⌘N")
                    Text(L10n.t("新建笔记", "New Note"))
                        .font(.system(size: 11))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                HStack(spacing: 5) {
                    AexusKbdBadge("⌘O")
                    Text(L10n.t("快速切换", "Quick Open"))
                        .font(.system(size: 11))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                HStack(spacing: 5) {
                    AexusKbdBadge("/")
                    Text(L10n.t("插入块", "Insert Block"))
                        .font(.system(size: 11))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
            }
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }
}

// MARK: - Isolated Timestamp Header (Observes ONLY EditorStatsStore & AexusLocalization)

private struct NoteTimestampHeaderView: View {
    @ObservedObject var statsStore: EditorStatsStore
    @ObservedObject private var l10n = AexusLocalization.shared
    let isFocusMode: Bool
    let folder: Folder?
    let isLocked: Bool
    let accentColor: Color
    let accentColorHex: String
    let uiZoomScale: CGFloat
    let onLockAll: () -> Void

    @State private var showCreatedDate: Bool = false

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: accentColorHex)
    }

    private var chromeScale: CGFloat {
        min(1.25, max(0.85, uiZoomScale))
    }

    var body: some View {
        let _ = l10n.language

        HStack(spacing: 8) {
            timestampButton
            if isFocusMode, let folder {
                Label(folder.name, systemImage: folder.icon)
                    .font(.system(size: 11 * chromeScale, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isLocked { lockBadgePill }
        }
        .padding(.horizontal, 25)
        .padding(.top, 15)
        .padding(.bottom, 2)
    }

    private var timestampButton: some View {
        Button {
            withAnimation(AexusMotion.snappySpring) {
                showCreatedDate.toggle()
            }
        } label: {
            let prefix = showCreatedDate ? L10n.t("创建于", "Created") : L10n.t("编辑于", "Edited")
            let date = showCreatedDate ? statsStore.createdAt : statsStore.updatedAt
            let formatter = l10n.isEnglish ? Self.headerDateFormatterEN : Self.headerDateFormatterZH
            Text("\(prefix) \(formatter.string(from: date))")
                .font(.system(size: 12 * chromeScale, weight: .medium))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: true))
        .workspacePointingHand()
        .help(L10n.t("切换创建时间与编辑时间", "Toggle created / edited timestamp"))
    }

    private var lockBadgePill: some View {
        HStack(spacing: 6) {
            Label(L10n.t("已解锁", "Unlocked"), systemImage: "lock.open.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accessibleAccent)
            Button(L10n.t("立即锁定", "Lock Now")) {
                onLockAll()
            }
            .font(.system(size: 11, weight: .semibold))
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
            .foregroundStyle(accessibleAccent)
            .workspacePointingHand()
        }
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(accentColor.opacity(0.14)))
    }

    private static let headerDateFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    private static let headerDateFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()
}

// MARK: - Isolated Bottom Stats / Backlinks / Focus Strip (Observes ONLY EditorStatsStore & AexusLocalization)

private struct BottomStatsStripView: View {
    @ObservedObject var statsStore: EditorStatsStore
    @ObservedObject private var l10n = AexusLocalization.shared
    let isFocusMode: Bool
    let accentColor: Color
    let accentColorHex: String
    let zoomPercentage: Int
    let uiZoomScale: CGFloat
    let onZoomOut: () -> Void
    let onResetZoom: () -> Void
    let onZoomIn: () -> Void
    let onSelectTag: (String) -> Void
    let onShowInspector: () -> Void
    let onToggleFocusMode: () -> Void

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: accentColorHex)
    }

    private var chromeScale: CGFloat {
        min(1.22, max(0.86, uiZoomScale))
    }

    var body: some View {
        let _ = l10n.language
        let wordCount = statsStore.wordCount
        let readingMinutes = max(1, Int(ceil(Double(max(1, wordCount)) / 220.0)))

        ViewThatFits(in: .horizontal) {
            // 1. Full desktop strip
            HStack(spacing: 12) {
                fullWordStats(wordCount: wordCount, readingMinutes: readingMinutes)
                tagsStrip(maxWidth: 260)
                Spacer(minLength: 8)
                zoomControlPill
                backlinksButton(compact: false)
                focusModeButton(compact: false)
            }

            // 2. Compact strip for 440–560pt center pane (e.g. 860x540 with sidebar open)
            HStack(spacing: 8) {
                Text(
                    L10n.t(
                        "\(wordCount) 词 · \(statsStore.characterCount) 字符",
                        "\(wordCount) words · \(statsStore.characterCount) chars"
                    )
                )
                .lineLimit(1)
                .fixedSize()
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .monospacedDigit()

                tagsStrip(maxWidth: 140)
                Spacer(minLength: 6)
                zoomControlPill
                backlinksButton(compact: true)
                focusModeButton(compact: true)
            }

            // 3. Ultra-compact strip (< 400pt)
            HStack(spacing: 6) {
                Text(L10n.t("\(wordCount)词", "\(wordCount)w"))
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .monospacedDigit()

                Spacer(minLength: 4)
                zoomControlPill
                backlinksButton(compact: true)
                focusModeButton(compact: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.editorBackground)
    }

    private func fullWordStats(wordCount: Int, readingMinutes: Int) -> some View {
        HStack(spacing: 6) {
            Text(L10n.t("\(wordCount) 词", "\(wordCount) words"))
            Text("·")
            Text(L10n.t("\(statsStore.characterCount) 字符", "\(statsStore.characterCount) chars"))
            if wordCount >= 30 {
                Text("·")
                Text(L10n.t("约 \(readingMinutes) 分钟", "~\(readingMinutes) min read"))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .font(.system(size: 11.5, weight: .regular))
        .foregroundStyle(AppleNotesTheme.tertiaryText)
        .monospacedDigit()
    }

    @ViewBuilder
    private func tagsStrip(maxWidth: CGFloat) -> some View {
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
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accentColor.opacity(0.12)))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 10))
                        .workspacePointingHand()
                    }
                }
            }
            .frame(maxWidth: maxWidth)
        }
    }

    @ViewBuilder
    private var zoomControlPill: some View {
        if zoomPercentage != 100 {
            HStack(spacing: 3) {
                Button(action: onZoomOut) {
                    Image(systemName: "minus")
                        .font(.system(size: 9.5 * chromeScale, weight: .bold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("缩小 (⌘-)", "Zoom Out (⌘-)"))

                Button(action: onResetZoom) {
                    Text("\(zoomPercentage)%")
                        .font(.system(size: 11.5 * chromeScale, weight: .semibold).monospacedDigit())
                        .foregroundStyle(accessibleAccent)
                        .padding(.horizontal, 3)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("重置缩放至 100% (⌘0)", "Reset Zoom to 100% (⌘0)"))

                Button(action: onZoomIn) {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5 * chromeScale, weight: .bold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 6, showHoverBackground: true))
                .workspacePointingHand()
                .help(L10n.t("放大 (⌘+)", "Zoom In (⌘+)"))
            }
            .foregroundStyle(AppleNotesTheme.secondaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(accentColor.opacity(0.14)))
            .fixedSize()
        }
    }

    private func backlinksButton(compact: Bool) -> some View {
        let backlinksLabel = HStack(spacing: 4.5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11))
            if compact {
                Text("\(statsStore.backlinksCount)")
            } else {
                Text(L10n.t("笔记反链 \(statsStore.backlinksCount)", "Backlinks \(statsStore.backlinksCount)"))
                if statsStore.outgoingLinksCount > 0 {
                    Text(L10n.t("· \(statsStore.outgoingLinksCount) 条出链", "· \(statsStore.outgoingLinksCount) out"))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(statsStore.backlinksCount == 0 ? AppleNotesTheme.secondaryText : accessibleAccent)
        .padding(.horizontal, compact ? 7.5 : 9)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(
                statsStore.backlinksCount == 0
                    ? AexusTokens.subtleControlFill
                    : accentColor.opacity(0.14)
            )
        )

        return Button(action: onShowInspector) {
            backlinksLabel
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12, showHoverBackground: statsStore.backlinksCount == 0))
        .fixedSize()
        .workspacePointingHand()
        .help(L10n.t("笔记反链与关联内容 (⌥⌘I)", "Backlinks & Related Items (⌥⌘I)"))
        .accessibilityLabel(L10n.t("笔记反链 \(statsStore.backlinksCount)", "Backlinks \(statsStore.backlinksCount)"))
    }

    private func focusModeButton(compact: Bool) -> some View {
        let focusLabel = HStack(spacing: 4.5) {
            Image(systemName: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11))
            if !compact || isFocusMode {
                Text(isFocusMode ? L10n.t("退出专注", "Exit Focus") : L10n.t("专注", "Focus"))
                    .font(.system(size: 11.5, weight: .medium))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(isFocusMode ? accessibleAccent : AppleNotesTheme.secondaryText)
        .padding(.horizontal, compact && !isFocusMode ? 7.5 : 9)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(isFocusMode ? accentColor.opacity(0.15) : AexusTokens.subtleControlFill)
        )

        return Button(action: onToggleFocusMode) {
            focusLabel
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12, showHoverBackground: !isFocusMode))
        .fixedSize()
        .workspacePointingHand()
        .help(L10n.t("切换专注模式 (⌥⌘D)", "Toggle Focus Mode (⌥⌘D)"))
    }
}
