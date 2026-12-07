import SwiftUI
import AexusCore
import AexusEditor

/// Commercial-grade floating, draggable, expandable in-canvas Note mini-window opened
/// whenever a user double-clicks a bound node on the Pad (Draw.io) canvas.
/// Supports BOTH decoupled Pad-owned Notes (`drawio_detached_notes`) and linked Notes-page Notes.
public struct DrawioFloatingNoteWindowView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let target: DrawioFloatingNoteWindowTarget
    public let accentColor: Color
    public let canvasSize: CGSize

    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var dragOffset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var isExpanded: Bool = false

    public init(
        appState: AppState,
        drawioStore: DrawioStudioStore,
        target: DrawioFloatingNoteWindowTarget,
        accentColor: Color,
        canvasSize: CGSize
    ) {
        self.appState = appState
        self.drawioStore = drawioStore
        self.target = target
        self.accentColor = accentColor
        self.canvasSize = canvasSize
    }

    private var isDetachedPadNote: Bool {
        drawioStore.isDetachedPadNote(target.noteId)
    }

    private var displayTitle: String {
        if let detached = drawioStore.detachedNote(for: target.noteId) {
            let t = detached.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        if let live = appState.liveNoteTitle(for: target.noteId)?.trimmingCharacters(in: .whitespacesAndNewlines), !live.isEmpty {
            return LaTeXDisplayFormatter.formatForDisplay(live)
        }
        if let summary = appState.referenceNoteSummary(for: target.noteId) {
            let t = LaTeXDisplayFormatter.formatForDisplay(summary.title).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return target.shapeLabel.isEmpty ? L10n.t("节点笔记", "Node Note") : target.shapeLabel
    }

    private var windowWidth: CGFloat {
        let desired: CGFloat = isExpanded ? 620 : 460
        return min(desired, max(320, canvasSize.width - 48))
    }

    private var windowHeight: CGFloat {
        let desired: CGFloat = isExpanded ? 600 : 480
        return min(desired, max(280, canvasSize.height - 84))
    }

    public var body: some View {
        let _ = l10n.language
        let badgeColor: Color = isDetachedPadNote ? Color.purple : accentColor

        VStack(spacing: 0) {
            // Draggable Frosted Glass Title Bar
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: isDetachedPadNote ? "doc.plaintext" : "doc.text.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(isDetachedPadNote ? L10n.t("Pad 独立笔记", "Pad Note") : L10n.t("Notes 笔记", "Linked Note"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(badgeColor.opacity(0.13), in: Capsule())

                Text(displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                TopBarIconButton(
                    systemImage: "sidebar.right",
                    tooltip: L10n.t("停靠到右侧分屏", "Dock to Right Split Pane")
                ) {
                    drawioStore.dockFloatingNoteToSplitPane()
                }

                TopBarIconButton(
                    systemImage: isExpanded
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right",
                    tooltip: isExpanded ? L10n.t("缩小窗口", "Compact Window") : L10n.t("放大窗口", "Expand Window")
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        isExpanded.toggle()
                    }
                }

                if !isDetachedPadNote {
                    TopBarIconButton(
                        systemImage: "arrow.up.forward.square",
                        tooltip: L10n.t("在 Notes 页面中打开", "Open in Notes")
                    ) {
                        let nid = target.noteId
                        let cid = target.cellId
                        let label = target.shapeLabel
                        drawioStore.closeFloatingNoteWindow()
                        drawioStore.jumpToBoundNoteFromActiveCanvas(
                            noteId: nid,
                            cellId: cid,
                            shapeLabel: label
                        )
                    }
                }

                TopBarIconButton(
                    systemImage: "xmark",
                    tooltip: L10n.t("关闭笔记小窗 (Esc)", "Close Note Window (Esc)")
                ) {
                    drawioStore.closeFloatingNoteWindow()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(AexusTokens.sidebarSurface.opacity(0.92))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let maxDx = max(40, (canvasSize.width - windowWidth) / 2 - 12)
                        let maxDy = max(30, (canvasSize.height - windowHeight) / 2 - 16)
                        let nextW = min(maxDx, max(-maxDx, baseOffset.width + value.translation.width))
                        let nextH = min(maxDy, max(-maxDy, baseOffset.height + value.translation.height))
                        dragOffset = CGSize(width: nextW, height: nextH)
                    }
                    .onEnded { _ in
                        baseOffset = dragOffset
                    }
            )

            HairlineDivider(axis: .horizontal)

            // Full Rich Note Editor Body
            if isDetachedPadNote {
                NoteEditorView(
                    document: drawioStore.detachedDocumentBinding(for: target.noteId),
                    noteId: target.noteId,
                    settings: appState.settings,
                    commandController: drawioStore.floatingEditorCommandController,
                    attachmentStore: appState.attachmentStore,
                    availableNotes: appState.availableNoteSummaries,
                    availableTags: appState.availableTagNames,
                    onOpenNoteLink: { linkedId in
                        drawioStore.closeFloatingNoteWindow()
                        appState.navigateToNote(id: linkedId)
                    },
                    onCreateNoteLink: { title in
                        appState.openOrCreateNoteLink(title: title)
                    },
                    onSelectTag: { tag in
                        drawioStore.closeFloatingNoteWindow()
                        appState.selectSingleTag(tag)
                    },
                    onAttachmentAdded: { attachment in
                        appState.handleAttachmentAdded(attachment)
                    },
                    isReadOnly: false,
                    onQuickLook: { url in
                        WindowManager.shared.previewFile(at: url)
                    },
                    onAttachmentDeleted: { attachmentId in
                        appState.deleteAttachment(id: attachmentId)
                    }
                )
                .id(target.noteId)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            } else {
                CanvasNotePreviewHostView(
                    appState: appState,
                    noteId: target.noteId,
                    externalCommandController: drawioStore.floatingEditorCommandController,
                    onSwitchPreviewNote: { nextId in
                        drawioStore.openFloatingNoteWindow(noteId: nextId)
                    },
                    onClosePreview: {
                        drawioStore.closeFloatingNoteWindow()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: windowWidth, height: windowHeight)
        .background(AppleNotesTheme.editorBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.11),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.48 : 0.18),
            radius: 26,
            x: 0,
            y: 12
        )
        .offset(dragOffset)
        .onExitCommand {
            drawioStore.closeFloatingNoteWindow()
        }
    }
}
