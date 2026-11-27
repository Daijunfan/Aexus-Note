import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AexusCore

// MARK: - Slash Command Definition

public struct SlashCommandItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let slashKey: String
    public let title: String
    public let subtitle: String
    public let icon: String
    public let command: EditorCommand

    public static let all: [SlashCommandItem] = [
        SlashCommandItem(id: "heading", slashKey: "heading", title: "Heading", subtitle: "Large section heading", icon: "textformat.size.larger", command: .heading),
        SlashCommandItem(id: "subheading", slashKey: "subheading", title: "Subheading", subtitle: "Medium subsection heading", icon: "textformat.size", command: .subheading),
        SlashCommandItem(id: "title", slashKey: "title", title: "Title", subtitle: "Top-level note title", icon: "text.alignleft", command: .title),
        SlashCommandItem(id: "checklist", slashKey: "checklist", title: "Checklist", subtitle: "Interactive to-do list with categories & due dates", icon: "checklist", command: .checklist),
        SlashCommandItem(id: "todo", slashKey: "todo", title: "Todo / Task", subtitle: "Native in-page task with category, due date & priority", icon: "checkmark.circle", command: .checklist),
        SlashCommandItem(id: "bullet", slashKey: "bullet", title: "Bulleted List", subtitle: "Simple bullet points", icon: "list.bullet", command: .bulletList),
        SlashCommandItem(id: "dashed", slashKey: "dashed", title: "Dashed List", subtitle: "Dashed list items", icon: "minus", command: .dashedList),
        SlashCommandItem(id: "numbered", slashKey: "numbered", title: "Numbered List", subtitle: "Ordered numbered steps", icon: "list.number", command: .numberedList),
        SlashCommandItem(id: "table", slashKey: "table", title: "Table", subtitle: "Structured editable grid", icon: "tablecells", command: .insertTable),
        SlashCommandItem(id: "sketch", slashKey: "sketch", title: "Sketch", subtitle: "Inline drawing canvas", icon: "scribble.variable", command: .insertSketch),
        SlashCommandItem(id: "audio", slashKey: "audio", title: "Audio", subtitle: "Voice recording & transcript", icon: "waveform", command: .insertAudio),
        SlashCommandItem(id: "code", slashKey: "code", title: "Code Block", subtitle: "Monostyled syntax-highlighted code", icon: "chevron.left.forwardslash.chevron.right", command: .monostyled),
        SlashCommandItem(id: "latex", slashKey: "latex", title: "LaTeX Equation", subtitle: "Display math formula block ($$...$$)", icon: "function", command: .insertLaTeX(nil)),
        SlashCommandItem(id: "drawio", slashKey: "drawio", title: "Draw.io Diagram", subtitle: "Embed a live synced Draw.io diagram block", icon: "flowchart", command: .insertDrawioDiagram(nil)),
        SlashCommandItem(id: "quote", slashKey: "quote", title: "Block Quote", subtitle: "Indented accented quote", icon: "text.quote", command: .blockQuote),
        SlashCommandItem(id: "divider", slashKey: "divider", title: "Divider", subtitle: "Horizontal visual separator", icon: "minus.rectangle", command: .insertDivider),
        SlashCommandItem(id: "database", slashKey: "database", title: "Database", subtitle: "Embed a structured database block", icon: "square.grid.2x2", command: .insertDatabase(nil)),
        SlashCommandItem(id: "board", slashKey: "board", title: "Kanban Board", subtitle: "Embed a board view of tasks", icon: "rectangle.split.3x1", command: .insertDatabase(.board)),
        SlashCommandItem(id: "link", slashKey: "link", title: "Link", subtitle: "Link to a note or webpage", icon: "link", command: .insertLink(targetTitle: ""))
    ]

    public static func matching(query: String) -> [SlashCommandItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.slashKey.contains(q) || $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }
}

// MARK: - In-Note Find Match

private struct EditorFindMatch: Equatable {
    let segmentId: UUID
    let range: NSRange
}

// MARK: - NoteEditorView (Hybrid Apple Notes Canvas)

public struct NoteEditorView: View {
    @Binding public var document: NoteDocument
    public let noteId: UUID
    public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onSelectTag: (String) -> Void
    public let onAttachmentAdded: (Attachment) -> Void
    public let isReadOnly: Bool
    public let onQuickLook: ((URL) -> Void)?
    public let onAttachmentDeleted: ((UUID) -> Void)?
    public let onChecklistToggled: ((UUID, Bool) -> Void)?
    public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((DatabaseViewType?) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID?) -> Void)?

    private struct ActiveTaskInspectorTarget: Identifiable, Equatable {
        let id: UUID // paragraphId
        let segmentId: UUID
        let anchorRectInTextView: CGRect
    }

    @State private var registry = SegmentTextViewRegistry()
    @State private var handlerToken = UUID()
    @State private var segmentHeights: [UUID: CGFloat] = [:]
    @State private var activeSegmentId: UUID?
    @State private var smartTrigger: SmartTriggerState?
    @State private var triggerSelectedIndex: Int = 0
    @State private var showAddLinkSheet: Bool = false
    @State private var activeTaskInspector: ActiveTaskInspectorTarget?

    // Find & Replace Bar State
    @State private var showFindBar: Bool = false
    @State private var showReplaceRow: Bool = false
    @State private var findQuery: String = ""
    @State private var replaceQuery: String = ""
    @State private var findMatches: [EditorFindMatch] = []
    @State private var activeMatchIndex: Int = 0
    @FocusState private var isFindFieldFocused: Bool

    // Coordinate space for floating autocomplete popover positioning
    @State private var segmentFrames: [UUID: CGRect] = [:]

    public init(
        document: Binding<NoteDocument>,
        noteId: UUID,
        settings: AppSettings,
        commandController: EditorCommandController,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onSelectTag: @escaping (String) -> Void,
        onAttachmentAdded: @escaping (Attachment) -> Void,
        isReadOnly: Bool = false,
        onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil,
        onChecklistToggled: ((UUID, Bool) -> Void)? = nil,
        taskCategories: [TaskCategory] = [],
        onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((DatabaseViewType?) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID?) -> Void)? = nil
    ) {
        self._document = document
        self.noteId = noteId
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onSelectTag = onSelectTag
        self.onAttachmentAdded = onAttachmentAdded
        self.isReadOnly = isReadOnly
        self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted
        self.onChecklistToggled = onChecklistToggled
        self.taskCategories = taskCategories
        self.onCreateTaskCategory = onCreateTaskCategory
        self.databaseBlockBuilder = databaseBlockBuilder
        self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder
        self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    private var accentColor: Color {
        if let ns = RichNoteConverter.nsColor(fromHex: settings.accentColorHex) {
            return Color(nsColor: ns)
        }
        return Color(nsColor: RichNoteConverter.defaultGoldenNSColor)
    }

    private var indexedSegments: [IndexedSegmentItem] {
        document.segments.enumerated().map { IndexedSegmentItem(index: $0.offset, segment: $0.element) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showFindBar {
                findAndReplaceBar
                Divider()
            }

            GeometryReader { canvasGeo in
                ScrollViewReader { scrollProxy in
                    ZStack(alignment: .topLeading) {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(indexedSegments) { item in
                                    VStack(spacing: 0) {
                                        Color.clear
                                            .frame(height: 0)
                                            .id(item.segment.id)
                                        segmentView(segment: item.segment, index: item.index)
                                    }
                                    .background(
                                        GeometryReader { segGeo in
                                            Color.clear.preference(
                                                key: SegmentFramePreferenceKey.self,
                                                value: [item.segment.id: segGeo.frame(in: .named("AexusEditorCanvas"))]
                                            )
                                        }
                                    )
                                }

                                // Tappable breathing space below last block to continue writing
                                Color.clear
                                    .frame(minHeight: 180)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        guard !isReadOnly else { return }
                                        focusOrAppendTrailingRichText()
                                    }
                            }
                            .padding(.leading, 6)
                            .padding(.trailing, 18)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .coordinateSpace(name: "AexusEditorCanvas")
                        .onPreferenceChange(SegmentFramePreferenceKey.self) { frames in
                            segmentFrames = frames
                        }

                        if let trigger = smartTrigger, !isReadOnly {
                            smartTriggerOverlay(for: trigger, canvasSize: canvasGeo.size)
                                .zIndex(50)
                        }

                        taskInspectorPopoverAnchor(canvasSize: canvasGeo.size)
                    }
                    .onChange(of: commandController.scrollToParagraphId) { _, targetId in
                        guard let targetId else { return }
                        scrollToParagraph(targetId, proxy: scrollProxy)
                    }
                }
            }
        }
        .onAppear {
            ensureAtLeastOneSegment()
            wireCommandHandler()
        }
        .onDisappear {
            if commandController.handlerOwnerToken == handlerToken {
                commandController.commandHandler = nil
                commandController.handlerOwnerToken = nil
            }
            clearFindHighlights()
        }
        .onChange(of: noteId) { _, newNoteId in
            let validSegmentIds = Set(document.segments.map(\.id))
            clearFindHighlights()
            segmentHeights = segmentHeights.filter { validSegmentIds.contains($0.key) }
            activeSegmentId = nil
            commandController.activeSegmentId = nil
            commandController.activeParagraphIndex = nil
            smartTrigger = nil
            triggerSelectedIndex = 0
            activeTaskInspector = nil
            findMatches = []
            activeMatchIndex = 0
            findQuery = ""
            showFindBar = false
            showReplaceRow = false
            ensureAtLeastOneSegment()
            wireCommandHandler()

            let refreshedValidIds = Set(document.segments.map(\.id))
            let shouldResetSelection = commandController.scrollToParagraphId == nil
            for (segId, tv) in registry.allTextViews() {
                if !refreshedValidIds.contains(segId) {
                    registry.unregister(segmentId: segId, textView: tv)
                }
                tv.undoManager?.removeAllActions()
                if shouldResetSelection && tv.noteId == newNoteId {
                    tv.setSelectedRange(NSRange(location: 0, length: 0))
                }
            }

            DispatchQueue.main.async {
                guard noteId == newNoteId else { return }
                for segment in document.segments {
                    if case .richText(let segId, _) = segment,
                       let tv = registry.textView(for: segId) {
                        let measured = tv.computeContentHeight()
                        if abs((segmentHeights[segId] ?? 0) - measured) > 0.5 {
                            segmentHeights[segId] = measured
                        }
                    }
                }
            }
        }
        .onChange(of: settings.zoomScale) { _, _ in
            refreshRegisteredTextViewHeights()
        }
        .onChange(of: settings.defaultFontSize) { _, _ in
            refreshRegisteredTextViewHeights()
        }
        .onChange(of: findQuery) { _, _ in
            recomputeFindMatches()
        }
        .onChange(of: showFindBar) { _, visible in
            if visible {
                recomputeFindMatches()
                DispatchQueue.main.async {
                    isFindFieldFocused = true
                }
            } else {
                isFindFieldFocused = false
                clearFindHighlights()
            }
        }
        .sheet(isPresented: $showAddLinkSheet) {
            AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                insertInlineLinkIntoActiveEditor(inlineLink)
                showAddLinkSheet = false
            }
        }
    }

    // MARK: - Segment Renderer

    @ViewBuilder
    private func segmentView(segment: DocumentSegment, index: Int) -> some View {
        switch segment {
        case .richText(let segId, let paragraphs):
            let siblingLines = computeSiblingLines(forSegmentIndex: index)
            let _ = segmentHeights[segId]

            AppleNotesTextViewRepresentable(
                segmentId: segId,
                noteId: noteId,
                paragraphs: paragraphs,
                settings: settings,
                attachmentStore: attachmentStore,
                availableNotes: availableNotes,
                taskCategories: taskCategories,
                isReadOnly: isReadOnly,
                isSmartTriggerActive: smartTrigger?.segmentId == segId,
                siblingLinesBefore: siblingLines.before,
                siblingLinesAfter: siblingLines.after,
                registry: registry,
                onParagraphsChange: { updatedParagraphs in
                    updateRichTextSegment(id: segId, paragraphs: updatedParagraphs)
                },
                onFormattingStateChange: { formattingState in
                    DispatchQueue.main.async {
                        if commandController.activeFormatting != formattingState {
                            commandController.activeFormatting = formattingState
                        }
                        if activeSegmentId == segId || commandController.activeSegmentId == nil {
                            commandController.activeSegmentId = segId
                            commandController.activeParagraphIndex = registry.textView(for: segId)?.currentParagraphIndex()
                        }
                    }
                },
                onHeightChange: { newHeight in
                    let current = segmentHeights[segId] ?? 0
                    if abs(newHeight - current) > 0.5 {
                        segmentHeights[segId] = newHeight
                    }
                },
                onFocusChange: { isFocused in
                    if isFocused {
                        DispatchQueue.main.async {
                            if activeSegmentId != segId {
                                activeSegmentId = segId
                            }
                            commandController.activeSegmentId = segId
                            commandController.activeParagraphIndex = registry.textView(for: segId)?.currentParagraphIndex()
                        }
                    }
                },
                onSmartTriggerChange: { newTrigger in
                    DispatchQueue.main.async {
                        if smartTrigger?.kind != newTrigger?.kind || smartTrigger?.segmentId != newTrigger?.segmentId {
                            triggerSelectedIndex = 0
                        }
                        if smartTrigger != newTrigger {
                            smartTrigger = newTrigger
                        }
                    }
                },
                onTriggerKeyAction: { action in
                    handleTriggerKeyAction(action)
                },
                onOpenNoteLink: onOpenNoteLink,
                onCreateNoteLink: onCreateNoteLink,
                onSelectTag: onSelectTag,
                onAttachmentAdded: { attachment in
                    insertBlockSegment(.attachment(id: UUID(), attachmentId: attachment.id, displaySize: .large))
                    onAttachmentAdded(attachment)
                },
                onInsertDividerRequested: {
                    insertBlockSegment(.divider(id: UUID()))
                },
                onInsertBlockCommand: { cmd in
                    handleCommand(cmd)
                },
                onOpenFindRequested: {
                    showFindBar = true
                    DispatchQueue.main.async {
                        isFindFieldFocused = true
                    }
                },
                onOpenAddLinkRequested: {
                    guard !isReadOnly else { return }
                    showAddLinkSheet = true
                },
                onChecklistToggled: onChecklistToggled,
                onRequestTaskInspector: { paragraphId, anchorRect in
                    guard !isReadOnly else { return }
                    activeTaskInspector = ActiveTaskInspectorTarget(
                        id: paragraphId,
                        segmentId: segId,
                        anchorRectInTextView: anchorRect
                    )
                },
                onPasteParsedDocument: { parsed in
                    splicePastedDocument(parsed, intoSegmentId: segId)
                },
                onInsertLaTeXBlockRequested: { expr in
                    insertBlockSegment(.latex(id: UUID(), expression: expr))
                }
            )
            .clipped()

        case .table(let segId, _):
            TableEditorView(
                data: tableBinding(for: segId),
                isReadOnly: isReadOnly,
                zoomScale: settings.clampedZoomScale,
                onDeleteBlock: {
                    deleteSegment(id: segId)
                },
                onConvertToText: { plainText in
                    convertTableSegmentToText(id: segId, plainText: plainText)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 4)

        case .sketch(let segId, _):
            SketchCanvasView(
                sketch: sketchBinding(for: segId),
                noteId: noteId,
                attachmentStore: attachmentStore,
                isReadOnly: isReadOnly,
                onPreviewSaved: { attachment in
                    if let idx = document.segments.firstIndex(where: { $0.id == segId }),
                       case .sketch(_, var payload) = document.segments[idx],
                       payload.previewAttachmentId != attachment.id {
                        payload.previewAttachmentId = attachment.id
                        document.segments[idx] = .sketch(id: segId, sketchData: payload)
                    }
                    onAttachmentAdded(attachment)
                },
                onDeleteBlock: {
                    deleteSegment(id: segId)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 4)

        case .audio(let segId, _, _, _):
            AudioRecorderView(
                noteId: noteId,
                attachmentId: audioAttachmentIdBinding(for: segId),
                duration: audioDurationBinding(for: segId),
                transcript: audioTranscriptBinding(for: segId),
                attachmentStore: attachmentStore,
                isReadOnly: isReadOnly,
                onRecordingSaved: { attachment in
                    if let idx = document.segments.firstIndex(where: { $0.id == segId }),
                       case .audio(_, let existingId, let dur, let transcript) = document.segments[idx],
                       existingId != attachment.id {
                        document.segments[idx] = .audio(id: segId, attachmentId: attachment.id, duration: dur, transcript: transcript)
                    }
                    onAttachmentAdded(attachment)
                },
                onDeleteBlock: {
                    deleteSegment(id: segId)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 4)

        case .attachment(let segId, let attachmentId, _):
            AttachmentCardView(
                attachmentId: attachmentId,
                noteId: noteId,
                displaySize: attachmentDisplaySizeBinding(for: segId),
                attachmentStore: attachmentStore,
                isReadOnly: isReadOnly,
                onQuickLook: onQuickLook,
                onDeleteBlock: {
                    deleteSegment(id: segId)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 4)

        case .bookmark(let segId, let url, let title, let descriptionText):
            WebBookmarkCardView(
                url: url,
                title: title,
                descriptionText: descriptionText,
                isReadOnly: isReadOnly,
                onDeleteBlock: {
                    deleteSegment(id: segId)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 4)

        case .divider(let segId):
            DividerBlockView(isReadOnly: isReadOnly) {
                deleteSegment(id: segId)
            }
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 6)

        case .latex(let segId, _):
            LaTeXBlockView(
                expression: latexBinding(for: segId),
                zoomScale: settings.clampedZoomScale,
                isReadOnly: isReadOnly,
                accentColor: accentColor,
                onDeleteBlock: {
                    deleteSegment(id: segId)
                }
            )
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 6)

        case .database(let segId, let databaseId, let preferredViewType):
            Group {
                if let builder = databaseBlockBuilder {
                    builder(
                        databaseId,
                        preferredViewType,
                        {
                            deleteSegment(id: segId)
                        },
                        { updatedDatabaseId, updatedViewType in
                            updateDatabaseSegment(
                                id: segId,
                                databaseId: updatedDatabaseId,
                                preferredViewType: updatedViewType
                            )
                        }
                    )
                } else {
                    DatabasePlaceholderBlockView(
                        databaseId: databaseId,
                        preferredViewType: preferredViewType,
                        isReadOnly: isReadOnly,
                        onDelete: {
                            deleteSegment(id: segId)
                        }
                    )
                }
            }
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 6)

        case .drawioDiagram(let segId, let diagramId, let caption):
            Group {
                if let builder = drawioBlockBuilder {
                    builder(
                        diagramId,
                        caption,
                        {
                            deleteSegment(id: segId)
                        },
                        { updatedDiagramId, updatedCaption in
                            updateDrawioSegment(
                                id: segId,
                                diagramId: updatedDiagramId,
                                caption: updatedCaption
                            )
                        }
                    )
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "flowchart.fill")
                            .foregroundStyle(.orange)
                        Text((caption?.isEmpty == false) ? caption! : "Embedded Draw.io Diagram")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if !isReadOnly {
                            Button(role: .destructive) {
                                deleteSegment(id: segId)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.leading, 26)
            .padding(.trailing, 22)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Task Inspector Popover Anchor

    @ViewBuilder
    private func taskInspectorPopoverAnchor(canvasSize: CGSize) -> some View {
        let target = activeTaskInspector
        let segOrigin = target.flatMap { segmentFrames[$0.segmentId]?.origin } ?? CGPoint(x: 40, y: 40)
        let anchorX = max(16, min(segOrigin.x + (target?.anchorRectInTextView.midX ?? 0), max(16, canvasSize.width - 16)))
        let anchorY = max(16, min(segOrigin.y + (target?.anchorRectInTextView.maxY ?? 0), max(16, canvasSize.height - 16)))

        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .popover(item: $activeTaskInspector, arrowEdge: .bottom) { inspectorTarget in
                InPageTaskInspectorPopover(
                    initialMetadata: currentTaskMetadata(for: inspectorTarget.id, in: inspectorTarget.segmentId),
                    categories: taskCategories,
                    onCreateCategory: onCreateTaskCategory,
                    onUpdate: { updatedMeta in
                        registry.textView(for: inspectorTarget.segmentId)?.updateTaskMetadata(for: inspectorTarget.id) { meta in
                            meta = updatedMeta
                        }
                    },
                    onDismiss: {
                        activeTaskInspector = nil
                    }
                )
            }
            .offset(x: anchorX, y: anchorY)
    }

    private func currentTaskMetadata(for paragraphId: UUID, in segmentId: UUID) -> TaskMetadata {
        if let tv = registry.textView(for: segmentId),
           let p = tv.currentParagraphs().first(where: { $0.id == paragraphId }) {
            return p.taskMeta ?? TaskMetadata()
        }
        for segment in document.segments {
            if case .richText(let segId, let paragraphs) = segment, segId == segmentId,
               let p = paragraphs.first(where: { $0.id == paragraphId }) {
                return p.taskMeta ?? TaskMetadata()
            }
        }
        return TaskMetadata()
    }

    // MARK: - Floating Autocomplete Overlays

    @ViewBuilder
    private func smartTriggerOverlay(for trigger: SmartTriggerState, canvasSize: CGSize) -> some View {
        let segOrigin = segmentFrames[trigger.segmentId]?.origin ?? CGPoint(x: 40, y: 40)
        let rawX = segOrigin.x + trigger.caretRectInTextView.minX
        let rawY = segOrigin.y + trigger.caretRectInTextView.maxY + 6
        let popoverWidth: CGFloat = 290
        let clampedX = max(16, min(rawX, max(16, canvasSize.width - popoverWidth - 16)))
        let clampedY = max(12, min(rawY, max(12, canvasSize.height - 220)))

        Group {
            switch trigger.kind {
            case .noteLink(_, let query):
                noteLinkPopover(query: query, trigger: trigger)
            case .tag(let query):
                tagPopover(query: query, trigger: trigger)
            case .slashCommand(let query):
                slashCommandPopover(query: query, trigger: trigger)
            case .taskCategory(let query):
                taskCategoryPopover(query: query, trigger: trigger)
            }
        }
        .frame(width: popoverWidth)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 6)
        .offset(x: clampedX, y: clampedY)
    }

    private func filteredNotes(for query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidates = availableNotes.filter { $0.id != noteId }
        guard !q.isEmpty else { return Array(candidates.prefix(8)) }
        return Array(candidates.filter {
            $0.title.lowercased().contains(q) || $0.folderName.lowercased().contains(q)
        }.prefix(8))
    }

    private func shouldOfferCreateNote(query: String, matches: [NoteSummary]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !matches.contains { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    @ViewBuilder
    private func noteLinkPopover(query: String, trigger: SmartTriggerState) -> some View {
        let matches = filteredNotes(for: query)
        let offerCreate = shouldOfferCreateNote(query: query, matches: matches)

        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Link to Note", systemImage: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("↵ to insert")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if matches.isEmpty && !offerCreate {
                Text("Type a note title…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { idx, summary in
                                Button {
                                    applyNoteLinkSelection(summary, trigger: trigger)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.text")
                                            .foregroundStyle(accentColor)
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(summary.title)
                                                .font(.subheadline.weight(.medium))
                                                .lineLimit(1)
                                            Text(summary.folderName)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }

                            if offerCreate {
                                let createIdx = matches.count
                                Button {
                                    createAndInsertNoteLink(title: query.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(accentColor)
                                            .frame(width: 16)
                                        Text("Create new note \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(createIdx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(createIdx)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: triggerSelectedIndex) { _, newIdx in
                        withAnimation(.easeOut(duration: 0.1)) {
                            scrollProxy.scrollTo(newIdx, anchor: nil)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        scrollProxy.scrollTo(0, anchor: .top)
                    }
                }
            }
        }
    }

    private func filteredTags(for query: String) -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty
            ? Array(availableTags.prefix(8))
            : Array(availableTags.filter { $0.lowercased().contains(q) }.prefix(8))
        if !q.isEmpty && !base.contains(where: { $0.lowercased() == q }) {
            return base + [query.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        return base
    }

    @ViewBuilder
    private func tagPopover(query: String, trigger: SmartTriggerState) -> some View {
        let tags = filteredTags(for: query)

        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Tags", systemImage: "number")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("↵ to tag")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if tags.isEmpty {
                Text("Type a tag name…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(tags.enumerated()), id: \.element) { idx, tag in
                                let isNew = !availableTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame })
                                Button {
                                    applyTagSelection(tag, trigger: trigger)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text("#\(tag)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(accentColor)
                                        Spacer()
                                        if isNew {
                                            Text("New tag")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 200)
                    .onChange(of: triggerSelectedIndex) { _, newIdx in
                        withAnimation(.easeOut(duration: 0.1)) {
                            scrollProxy.scrollTo(newIdx, anchor: nil)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        scrollProxy.scrollTo(0, anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func slashCommandPopover(query: String, trigger: SmartTriggerState) -> some View {
        let items = SlashCommandItem.matching(query: query)

        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Commands", systemImage: "command")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("↑↓ · ↵")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if items.isEmpty {
                Text("No matching command")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    applySlashCommand(item, trigger: trigger)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .foregroundStyle(accentColor)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 4) {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.medium))
                                                Text("/\(item.slashKey)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.tertiary)
                                            }
                                            Text(item.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 240)
                    .onChange(of: triggerSelectedIndex) { _, newIdx in
                        withAnimation(.easeOut(duration: 0.1)) {
                            scrollProxy.scrollTo(newIdx, anchor: nil)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        scrollProxy.scrollTo(0, anchor: .top)
                    }
                }
            }
        }
    }

    private func filteredTaskCategories(for query: String) -> [TaskCategory] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(taskCategories.prefix(10)) }
        return Array(taskCategories.filter { $0.name.lowercased().contains(q) }.prefix(10))
    }

    private func shouldOfferCreateTaskCategory(query: String, matches: [TaskCategory]) -> Bool {
        guard onCreateTaskCategory != nil else { return false }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !matches.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    @ViewBuilder
    private func taskCategoryPopover(query: String, trigger: SmartTriggerState) -> some View {
        let matches = filteredTaskCategories(for: query)
        let offerCreate = shouldOfferCreateTaskCategory(query: query, matches: matches)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Task Category", systemImage: "folder.badge.gearshape")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("↵ to set")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if matches.isEmpty && !offerCreate {
                Text("Type a category name…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { idx, category in
                                let tint = RichNoteConverter.nsColor(fromHex: category.colorHex).map(Color.init(nsColor:)) ?? accentColor
                                Button {
                                    applyTaskCategorySelection(category, trigger: trigger)
                                } label: {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(tint)
                                            .frame(width: 8, height: 8)
                                        Image(systemName: category.icon)
                                            .font(.caption)
                                            .foregroundStyle(tint)
                                            .frame(width: 14)
                                        Text(category.name)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(idx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }

                            if offerCreate {
                                let createIdx = matches.count
                                Button {
                                    createAndApplyTaskCategory(name: trimmed, trigger: trigger)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(accentColor)
                                            .frame(width: 16)
                                        Text("Create \"\(trimmed)\"")
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(createIdx == triggerSelectedIndex ? accentColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(createIdx)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: triggerSelectedIndex) { _, newIdx in
                        withAnimation(.easeOut(duration: 0.1)) {
                            scrollProxy.scrollTo(newIdx, anchor: nil)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        scrollProxy.scrollTo(0, anchor: .top)
                    }
                }
            }
        }
    }

    private func handleTriggerKeyAction(_ action: SmartTriggerKeyAction) -> Bool {
        guard let trigger = smartTrigger else { return false }
        let totalCount: Int
        switch trigger.kind {
        case .noteLink(_, let query):
            let matches = filteredNotes(for: query)
            totalCount = matches.count + (shouldOfferCreateNote(query: query, matches: matches) ? 1 : 0)
        case .tag(let query):
            totalCount = filteredTags(for: query).count
        case .slashCommand(let query):
            totalCount = SlashCommandItem.matching(query: query).count
        case .taskCategory(let query):
            let matches = filteredTaskCategories(for: query)
            totalCount = matches.count + (shouldOfferCreateTaskCategory(query: query, matches: matches) ? 1 : 0)
        }

        switch action {
        case .dismiss:
            smartTrigger = nil
            return true
        case .moveUp:
            guard totalCount > 0 else { return false }
            triggerSelectedIndex = (triggerSelectedIndex - 1 + totalCount) % totalCount
            return true
        case .moveDown:
            guard totalCount > 0 else { return false }
            triggerSelectedIndex = (triggerSelectedIndex + 1) % totalCount
            return true
        case .confirm:
            guard totalCount > 0 else {
                smartTrigger = nil
                return false
            }
            let idx = min(max(0, triggerSelectedIndex), totalCount - 1)
            switch trigger.kind {
            case .noteLink(_, let query):
                let matches = filteredNotes(for: query)
                if idx < matches.count {
                    applyNoteLinkSelection(matches[idx], trigger: trigger)
                } else {
                    createAndInsertNoteLink(title: query.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger)
                }
            case .tag(let query):
                let tags = filteredTags(for: query)
                if idx < tags.count {
                    applyTagSelection(tags[idx], trigger: trigger)
                }
            case .slashCommand(let query):
                let items = SlashCommandItem.matching(query: query)
                if idx < items.count {
                    applySlashCommand(items[idx], trigger: trigger)
                }
            case .taskCategory(let query):
                let matches = filteredTaskCategories(for: query)
                if idx < matches.count {
                    applyTaskCategorySelection(matches[idx], trigger: trigger)
                } else {
                    createAndApplyTaskCategory(name: query.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger)
                }
            }
            return true
        }
    }

    private func applyNoteLinkSelection(_ summary: NoteSummary, trigger: SmartTriggerState) {
        registry.textView(for: trigger.segmentId)?.insertNoteLink(
            .note(noteId: summary.id, title: summary.title),
            replacing: trigger.triggerRange
        )
        smartTrigger = nil
    }

    private func createAndInsertNoteLink(title: String, trigger: SmartTriggerState) {
        guard !title.isEmpty else { return }
        if let newId = onCreateNoteLink(title) {
            registry.textView(for: trigger.segmentId)?.insertNoteLink(
                .note(noteId: newId, title: title),
                replacing: trigger.triggerRange
            )
        }
        smartTrigger = nil
    }

    private func applyTagSelection(_ tag: String, trigger: SmartTriggerState) {
        registry.textView(for: trigger.segmentId)?.insertTag(tag, replacing: trigger.triggerRange)
        smartTrigger = nil
    }

    private func applySlashCommand(_ item: SlashCommandItem, trigger: SmartTriggerState) {
        let targetTextView = registry.textView(for: trigger.segmentId)
        targetTextView?.removeTriggerRange(trigger.triggerRange)
        smartTrigger = nil
        activeSegmentId = trigger.segmentId
        commandController.activeSegmentId = trigger.segmentId
        commandController.activeParagraphIndex = targetTextView?.currentParagraphIndex()
        handleCommand(item.command)
    }

    private func applyTaskCategorySelection(_ category: TaskCategory, trigger: SmartTriggerState) {
        if let tv = registry.textView(for: trigger.segmentId) {
            let pIdx = tv.currentParagraphIndex()
            let paragraphs = tv.currentParagraphs()
            let targetParagraphId = paragraphs.indices.contains(pIdx) ? paragraphs[pIdx].id : nil
            tv.removeTriggerRange(trigger.triggerRange)
            if let targetParagraphId {
                tv.updateTaskMetadata(for: targetParagraphId) { meta in
                    meta.categoryId = category.id
                }
            }
        }
        smartTrigger = nil
    }

    private func createAndApplyTaskCategory(name: String, trigger: SmartTriggerState) {
        guard !name.isEmpty else { return }
        if let created = onCreateTaskCategory?(name, "folder.badge.gearshape", "#007AFF") {
            applyTaskCategorySelection(created, trigger: trigger)
        } else {
            smartTrigger = nil
        }
    }

    // MARK: - In-Note Find & Replace Bar

    private var findAndReplaceBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showReplaceRow.toggle()
                    }
                } label: {
                    Image(systemName: showReplaceRow ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                }
                .buttonStyle(.plain)
                .help("Toggle Replace")

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    TextField("Find in note…", text: $findQuery)
                        .textFieldStyle(.plain)
                        .focused($isFindFieldFocused)
                        .onSubmit {
                            stepFindMatch(delta: 1)
                        }
                    if !findQuery.isEmpty {
                        Text(findMatches.isEmpty ? "0 matches" : "\(activeMatchIndex + 1) of \(findMatches.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                HStack(spacing: 2) {
                    Button { stepFindMatch(delta: -1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(findMatches.isEmpty)
                    Button { stepFindMatch(delta: 1) } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(findMatches.isEmpty)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") {
                    showFindBar = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.escape, modifiers: [])
            }

            if showReplaceRow && !isReadOnly {
                HStack(spacing: 8) {
                    Spacer().frame(width: 16)
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        TextField("Replace with…", text: $replaceQuery)
                            .textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                    Button("Replace") {
                        replaceCurrentMatch()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(findMatches.isEmpty)

                    Button("All") {
                        replaceAllMatches()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(findMatches.isEmpty)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func recomputeFindMatches() {
        let needle = findQuery
        guard !needle.isEmpty else {
            findMatches = []
            activeMatchIndex = 0
            clearFindHighlights()
            return
        }

        var collected: [EditorFindMatch] = []
        for segment in document.segments {
            guard case .richText(let segId, let paragraphs) = segment else { continue }
            let text: NSString
            if let tv = registry.textView(for: segId), let storage = tv.textStorage {
                text = storage.string as NSString
            } else {
                text = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings).string as NSString
            }
            var searchLoc = 0
            while searchLoc < text.length {
                let remaining = NSRange(location: searchLoc, length: text.length - searchLoc)
                let found = text.range(of: needle, options: [.caseInsensitive], range: remaining)
                if found.location == NSNotFound || found.length == 0 { break }
                collected.append(EditorFindMatch(segmentId: segId, range: found))
                searchLoc = NSMaxRange(found)
            }
        }

        findMatches = collected
        if activeMatchIndex >= collected.count {
            activeMatchIndex = 0
        }
        applyFindHighlightsToTextViews()
    }

    private func stepFindMatch(delta: Int) {
        guard !findMatches.isEmpty else { return }
        activeMatchIndex = (activeMatchIndex + delta + findMatches.count) % findMatches.count
        applyFindHighlightsToTextViews()
    }

    private func applyFindHighlightsToTextViews() {
        let activeMatch = findMatches.indices.contains(activeMatchIndex) ? findMatches[activeMatchIndex] : nil
        for (segId, tv) in registry.allTextViews() {
            let segRanges = findMatches.filter { $0.segmentId == segId }.map(\.range)
            let activeRange = (activeMatch?.segmentId == segId) ? activeMatch?.range : nil
            tv.applyFindHighlights(matches: segRanges, activeMatch: activeRange)
        }
    }

    private func clearFindHighlights() {
        for (_, tv) in registry.allTextViews() {
            tv.applyFindHighlights(matches: [], activeMatch: nil)
        }
    }

    private func replaceCurrentMatch() {
        guard findMatches.indices.contains(activeMatchIndex) else { return }
        let match = findMatches[activeMatchIndex]
        if let tv = registry.textView(for: match.segmentId) {
            tv.replaceFindRange(match.range, with: replaceQuery)
        }
        recomputeFindMatches()
    }

    private func replaceAllMatches() {
        guard !findMatches.isEmpty else { return }
        let grouped = Dictionary(grouping: findMatches, by: \.segmentId)
        for (segId, segMatches) in grouped {
            if let tv = registry.textView(for: segId) {
                for m in segMatches.reversed() {
                    tv.replaceFindRange(m.range, with: replaceQuery)
                }
            }
        }
        recomputeFindMatches()
    }

    // MARK: - Command Dispatch & Document Segment Operations

    private func wireCommandHandler() {
        commandController.handlerOwnerToken = handlerToken
        commandController.commandHandler = { command in
            handleCommand(command)
        }
    }

    private func handleCommand(_ command: EditorCommand) {
        switch command {
        case .openFind:
            showFindBar = true
            DispatchQueue.main.async {
                isFindFieldFocused = true
            }
        case .insertTable:
            insertBlockSegment(.table(id: UUID(), data: TableData(rows: [["", "", ""], ["", "", ""]], hasHeaderRow: true)))
        case .insertSketch:
            insertBlockSegment(.sketch(id: UUID(), sketchData: SketchPayload()))
        case .insertAudio:
            insertBlockSegment(.audio(id: UUID(), attachmentId: UUID(), duration: 0, transcript: nil))
        case .insertLaTeX(let expr):
            insertBlockSegment(.latex(id: UUID(), expression: expr ?? ""))
        case .insertDivider:
            insertBlockSegment(.divider(id: UUID()))
        case .insertDatabase(let viewType):
            guard !isReadOnly else { return }
            syncActiveCursorContext()
            onRequestInsertDatabase?(viewType)
        case .insertDrawioDiagram(let diagramId):
            guard !isReadOnly else { return }
            syncActiveCursorContext()
            onRequestInsertDrawio?(diagramId)
        case .insertAttachment:
            presentAttachmentOpenPanel()
        case .setTextColor, .showCustomColorPanel, .editActiveTaskMetadata:
            activeOrFirstTextView()?.applyCommand(command)
        case .scrollToParagraph(let paragraphId):
            commandController.scrollToParagraphId = paragraphId
        case .insertInlineLink(let inlineLink):
            guard !isReadOnly else { return }
            insertInlineLinkIntoActiveEditor(inlineLink)
        case .insertLink(let targetTitle):
            guard !isReadOnly else { return }
            if targetTitle.isEmpty {
                showAddLinkSheet = true
            } else {
                activeOrFirstTextView()?.applyCommand(.insertLink(targetTitle: targetTitle))
            }
        case .collapseAllHeadings:
            for (_, tv) in registry.allTextViews() {
                tv.setAllHeadingsCollapsed(true)
            }
        case .expandAllHeadings:
            for (_, tv) in registry.allTextViews() {
                tv.setAllHeadingsCollapsed(false)
            }
        case .focusEditor:
            if let tv = activeOrFirstTextView() {
                (tv.window ?? NSApp.keyWindow)?.makeFirstResponder(tv)
            }
        default:
            activeOrFirstTextView()?.applyCommand(command)
        }
    }

    private func activeOrFirstTextView() -> AppleNotesTextView? {
        if let activeSegmentId, let tv = registry.textView(for: activeSegmentId) {
            return tv
        }
        for segment in document.segments {
            if case .richText(let segId, _) = segment, let tv = registry.textView(for: segId) {
                return tv
            }
        }
        return nil
    }

    private func syncActiveCursorContext() {
        let targetTextView = activeOrFirstTextView()
        let focusedSegId = activeSegmentId ?? targetTextView?.segmentId
        commandController.activeSegmentId = focusedSegId
        commandController.activeParagraphIndex = targetTextView?.currentParagraphIndex()
    }

    private func insertInlineLinkIntoActiveEditor(_ link: InlineLink) {
        guard !isReadOnly, let tv = activeOrFirstTextView() else { return }
        tv.insertNoteLink(link)
    }

    private func presentAttachmentOpenPanel() {
        guard !isReadOnly else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let attachment = try? attachmentStore.importFile(from: url, noteId: noteId) {
                insertBlockSegment(.attachment(id: UUID(), attachmentId: attachment.id, displaySize: .large))
                onAttachmentAdded(attachment)
            }
        }
    }

    private func ensureAtLeastOneSegment() {
        if document.segments.isEmpty {
            document.segments = [
                .richText(id: UUID(), paragraphs: [RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: "")])])
            ]
        }
    }

    private func refreshRegisteredTextViewHeights() {
        DispatchQueue.main.async {
            for (segId, tv) in registry.allTextViews() {
                tv.invalidateIntrinsicContentSize()
                let measured = tv.computeContentHeight()
                if abs((segmentHeights[segId] ?? 0) - measured) > 0.5 {
                    segmentHeights[segId] = measured
                }
            }
        }
    }

    private func updateRichTextSegment(id: UUID, paragraphs: [RichParagraph]) {
        guard let idx = document.segments.firstIndex(where: { $0.id == id }) else { return }
        let updated = DocumentSegment.richText(id: id, paragraphs: paragraphs)
        if document.segments[idx] != updated {
            document.segments[idx] = updated
        }
    }

    /// Updates a `.database` segment's target database ID and preferred view type when either actually changed.
    @discardableResult
    public static func updateDatabaseSegment(
        id: UUID,
        databaseId: UUID,
        preferredViewType: DatabaseViewType,
        in document: inout NoteDocument
    ) -> Bool {
        guard let idx = document.segments.firstIndex(where: { $0.id == id }),
              case .database(_, let existingDatabaseId, let existingViewType) = document.segments[idx] else {
            return false
        }
        guard existingDatabaseId != databaseId || existingViewType != preferredViewType else {
            return false
        }
        document.segments[idx] = .database(
            id: id,
            databaseId: databaseId,
            preferredViewType: preferredViewType
        )
        return true
    }

    private func updateDatabaseSegment(id: UUID, databaseId: UUID, preferredViewType: DatabaseViewType) {
        guard !isReadOnly else { return }
        var updated = document
        if Self.updateDatabaseSegment(
            id: id,
            databaseId: databaseId,
            preferredViewType: preferredViewType,
            in: &updated
        ) {
            document = updated
        }
    }

    private func updateDrawioSegment(id: UUID, diagramId: UUID, caption: String?) {
        guard !isReadOnly else { return }
        guard let idx = document.segments.firstIndex(where: { $0.id == id }),
              case .drawioDiagram(_, let existingDiagramId, let existingCaption) = document.segments[idx] else {
            return
        }
        guard existingDiagramId != diagramId || existingCaption != caption else { return }
        document.segments[idx] = .drawioDiagram(id: id, diagramId: diagramId, caption: caption)
    }

    private func insertBlockSegment(_ newSegment: DocumentSegment) {
        guard !isReadOnly else { return }
        var segments = document.segments

        // Split active richText segment at current paragraph so block lands right where the user is typing
        if let targetSegId = activeSegmentId ?? segments.last(where: {
            if case .richText = $0 { return true }
            return false
        })?.id,
           let segIdx = segments.firstIndex(where: { $0.id == targetSegId }),
           case .richText(let existingId, let paragraphs) = segments[segIdx] {

            let splitIndex = registry.textView(for: targetSegId)?.currentParagraphIndex() ?? max(0, paragraphs.count - 1)
            let clamped = min(max(0, splitIndex), max(0, paragraphs.count - 1))

            let before = Array(paragraphs.prefix(clamped + 1))
            let after = clamped + 1 < paragraphs.count ? Array(paragraphs.suffix(from: clamped + 1)) : []

            var replacement: [DocumentSegment] = []
            if !before.isEmpty {
                replacement.append(.richText(id: existingId, paragraphs: before))
            }
            replacement.append(newSegment)
            if !after.isEmpty {
                replacement.append(.richText(id: UUID(), paragraphs: after))
            } else {
                // Ensure a trailing richText segment exists after the inserted block
                let hasFollowingRichText = (segIdx + 1 < segments.count) && {
                    if case .richText = segments[segIdx + 1] { return true }
                    return false
                }()
                if !hasFollowingRichText {
                    replacement.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
                }
            }
            segments.replaceSubrange(segIdx...segIdx, with: replacement)
        } else {
            segments.append(newSegment)
            segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
        }

        document.segments = segments
    }

    /// Splices a parsed multi-segment `NoteDocument` (e.g. from pasting Markdown/LaTeX) at the target segment & paragraph,
    /// replacing an empty placeholder paragraph cleanly and merging adjacent `.richText` segments.
    public static func spliceDocument(
        _ pasted: NoteDocument,
        into document: inout NoteDocument,
        atSegmentId targetSegId: UUID?,
        paragraphIndex: Int?
    ) {
        guard !pasted.segments.isEmpty else { return }
        var segments = document.segments

        if let segId = targetSegId ?? segments.last(where: {
            if case .richText = $0 { return true }
            return false
        })?.id,
           let segIdx = segments.firstIndex(where: { $0.id == segId }),
           case .richText(let existingId, let paragraphs) = segments[segIdx] {

            let splitIndex = paragraphIndex ?? max(0, paragraphs.count - 1)
            let clamped = min(max(0, splitIndex), max(0, paragraphs.count - 1))

            let currentIsEmpty = paragraphs.indices.contains(clamped)
                && paragraphs[clamped].plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            let before: [RichParagraph]
            let after: [RichParagraph]
            if currentIsEmpty {
                before = Array(paragraphs.prefix(clamped))
                after = clamped + 1 < paragraphs.count ? Array(paragraphs.suffix(from: clamped + 1)) : []
            } else {
                before = Array(paragraphs.prefix(clamped + 1))
                after = clamped + 1 < paragraphs.count ? Array(paragraphs.suffix(from: clamped + 1)) : []
            }

            var replacement: [DocumentSegment] = []
            if !before.isEmpty {
                replacement.append(.richText(id: existingId, paragraphs: before))
            }
            replacement.append(contentsOf: pasted.segments)
            if !after.isEmpty {
                replacement.append(.richText(id: UUID(), paragraphs: after))
            } else {
                let endsWithRichText: Bool = {
                    if case .richText = replacement.last { return true }
                    return false
                }()
                let hasFollowingRichText = (segIdx + 1 < segments.count) && {
                    if case .richText = segments[segIdx + 1] { return true }
                    return false
                }()
                if !endsWithRichText && !hasFollowingRichText {
                    replacement.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
                }
            }

            // Preserve the active segment ID on the first richText block when `before` was empty so the view updates in-place
            if before.isEmpty, case .richText(_, let firstParas) = replacement.first {
                replacement[0] = .richText(id: existingId, paragraphs: firstParas)
            }

            segments.replaceSubrange(segIdx...segIdx, with: replacement)
        } else {
            segments.append(contentsOf: pasted.segments)
            if case .richText = segments.last {
                // Already ends with rich text
            } else {
                segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
            }
        }

        // Merge any adjacent `.richText` segments cleanly
        var merged: [DocumentSegment] = []
        for seg in segments {
            if case .richText(let prevId, let prevParagraphs) = merged.last,
               case .richText(_, let nextParagraphs) = seg {
                merged[merged.count - 1] = .richText(id: prevId, paragraphs: prevParagraphs + nextParagraphs)
            } else {
                merged.append(seg)
            }
        }
        document.segments = merged
    }

    private func splicePastedDocument(_ pasted: NoteDocument, intoSegmentId targetSegId: UUID) {
        guard !isReadOnly else { return }
        let paraIdx = registry.textView(for: targetSegId)?.currentParagraphIndex()
        var updated = document
        Self.spliceDocument(pasted, into: &updated, atSegmentId: targetSegId, paragraphIndex: paraIdx)
        document = updated
    }

    /// Removes a segment by ID, merges adjacent `.richText` blocks, and returns any owned attachment IDs to clean up.
    @discardableResult
    public static func removeSegment(
        id: UUID,
        from document: inout NoteDocument,
        fallbackStyle: ParagraphStyle = .body,
        onAttachmentDeleted: ((UUID) -> Void)? = nil
    ) -> [UUID] {
        var segments = document.segments
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return [] }
        let removed = segments.remove(at: idx)

        // Merge adjacent richText segments cleanly after deleting a block between them
        var merged: [DocumentSegment] = []
        for seg in segments {
            if case .richText(let prevId, let prevParagraphs) = merged.last,
               case .richText(_, let nextParagraphs) = seg {
                merged[merged.count - 1] = .richText(id: prevId, paragraphs: prevParagraphs + nextParagraphs)
            } else {
                merged.append(seg)
            }
        }

        if merged.isEmpty {
            merged = [.richText(id: UUID(), paragraphs: [RichParagraph(style: fallbackStyle, runs: [TextRun(text: "")])])]
        }
        // Mutate document BEFORE notifying host so pending saves never resurrect the deleted block
        document.segments = merged

        var deletedIds: [UUID] = []
        switch removed {
        case .attachment(_, let attachmentId, _):
            deletedIds.append(attachmentId)
        case .audio(_, let attachmentId, _, _):
            deletedIds.append(attachmentId)
        case .sketch(_, let sketchData):
            if let previewId = sketchData.previewAttachmentId {
                deletedIds.append(previewId)
            }
        case .richText, .table, .bookmark, .divider, .database, .drawioDiagram, .latex:
            break
        }
        for attId in deletedIds {
            onAttachmentDeleted?(attId)
        }
        return deletedIds
    }

    private func deleteSegment(id: UUID) {
        guard !isReadOnly else { return }
        segmentHeights.removeValue(forKey: id)
        var updated = document
        let deletedIds = Self.removeSegment(
            id: id,
            from: &updated,
            fallbackStyle: settings.newNoteStartsWith,
            onAttachmentDeleted: nil
        )
        // Update SwiftUI @Binding BEFORE notifying host to delete DB rows / disk files
        document = updated
        for attId in deletedIds {
            onAttachmentDeleted?(attId)
        }
    }

    private func convertTableSegmentToText(id: UUID, plainText: String) {
        guard !isReadOnly else { return }
        var segments = document.segments
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let lines = plainText.split(separator: "\n", omittingEmptySubsequences: false).map {
            RichParagraph(style: .body, runs: [TextRun(text: String($0))])
        }
        segments[idx] = .richText(id: UUID(), paragraphs: lines.isEmpty ? [RichParagraph(style: .body)] : lines)

        // Merge with adjacent richText segments
        var merged: [DocumentSegment] = []
        for seg in segments {
            if case .richText(let prevId, let prevParagraphs) = merged.last,
               case .richText(_, let nextParagraphs) = seg {
                merged[merged.count - 1] = .richText(id: prevId, paragraphs: prevParagraphs + nextParagraphs)
            } else {
                merged.append(seg)
            }
        }
        document.segments = merged
    }

    private func focusOrAppendTrailingRichText() {
        if let last = document.segments.last {
            if case .richText(let segId, _) = last {
                if let tv = registry.textView(for: segId) {
                    tv.window?.makeFirstResponder(tv)
                    let end = tv.textStorage?.length ?? 0
                    tv.setSelectedRange(NSRange(location: end, length: 0))
                }
                return
            }
        }
        let newId = UUID()
        document.segments.append(.richText(id: newId, paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
        activeSegmentId = newId
        DispatchQueue.main.async {
            if let tv = registry.textView(for: newId) {
                tv.window?.makeFirstResponder(tv)
            }
        }
    }

    private func scrollToParagraph(_ paragraphId: UUID, proxy: ScrollViewProxy) {
        for segment in document.segments {
            if case .richText(let segId, let paragraphs) = segment,
               paragraphs.contains(where: { $0.id == paragraphId }) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(segId, anchor: .top)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    if let tv = registry.textView(for: segId) {
                        _ = tv.focusParagraph(id: paragraphId)
                        tv.scrollToParagraph(paragraphId)
                    }
                    commandController.scrollToParagraphId = nil
                }
                return
            }
        }
        commandController.scrollToParagraphId = nil
    }

    private func computeSiblingLines(forSegmentIndex targetIndex: Int) -> (before: [String], after: [String]) {
        var before: [String] = []
        var after: [String] = []
        for (idx, seg) in document.segments.enumerated() where idx != targetIndex {
            if case .richText(_, let paragraphs) = seg {
                let lines = paragraphs.map(\.plainText)
                if idx < targetIndex {
                    before.append(contentsOf: lines)
                } else {
                    after.append(contentsOf: lines)
                }
            }
        }
        return (before, after)
    }

    // MARK: - Segment Bindings

    private func tableBinding(for segId: UUID) -> Binding<TableData> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .table(_, let data) = seg else { return TableData() }
                return data
            },
            set: { newData in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }) else { return }
                document.segments[idx] = .table(id: segId, data: newData)
            }
        )
    }

    private func latexBinding(for segId: UUID) -> Binding<String> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .latex(_, let expr) = seg else { return "" }
                return expr
            },
            set: { newExpr in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }) else { return }
                document.segments[idx] = .latex(id: segId, expression: newExpr)
            }
        )
    }

    private func sketchBinding(for segId: UUID) -> Binding<SketchPayload> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .sketch(_, let payload) = seg else { return SketchPayload() }
                return payload
            },
            set: { newPayload in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }) else { return }
                document.segments[idx] = .sketch(id: segId, sketchData: newPayload)
            }
        )
    }

    private func audioAttachmentIdBinding(for segId: UUID) -> Binding<UUID?> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .audio(_, let attId, _, _) = seg else { return nil }
                return attId
            },
            set: { newId in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }),
                      case .audio(_, let oldId, let dur, let transcript) = document.segments[idx] else { return }
                document.segments[idx] = .audio(id: segId, attachmentId: newId ?? oldId, duration: dur, transcript: transcript)
            }
        )
    }

    private func audioDurationBinding(for segId: UUID) -> Binding<TimeInterval> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .audio(_, _, let dur, _) = seg else { return 0 }
                return dur
            },
            set: { newDur in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }),
                      case .audio(_, let attId, _, let transcript) = document.segments[idx] else { return }
                document.segments[idx] = .audio(id: segId, attachmentId: attId, duration: newDur, transcript: transcript)
            }
        )
    }

    private func audioTranscriptBinding(for segId: UUID) -> Binding<String?> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .audio(_, _, _, let transcript) = seg else { return nil }
                return transcript
            },
            set: { newTranscript in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }),
                      case .audio(_, let attId, let dur, _) = document.segments[idx] else { return }
                document.segments[idx] = .audio(id: segId, attachmentId: attId, duration: dur, transcript: newTranscript)
            }
        )
    }

    private func attachmentDisplaySizeBinding(for segId: UUID) -> Binding<AttachmentDisplaySize> {
        Binding(
            get: {
                guard let seg = document.segments.first(where: { $0.id == segId }),
                      case .attachment(_, _, let size) = seg else { return .large }
                return size
            },
            set: { newSize in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }),
                      case .attachment(_, let attId, _) = document.segments[idx] else { return }
                document.segments[idx] = .attachment(id: segId, attachmentId: attId, displaySize: newSize)
            }
        )
    }
}

// MARK: - Divider Block View

private struct DividerBlockView: View {
    let isReadOnly: Bool
    let onDelete: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(height: 1)
            if isHovering && !isReadOnly {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove Divider")
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

// MARK: - Database Placeholder Block View

private struct DatabasePlaceholderBlockView: View {
    let databaseId: UUID
    let preferredViewType: DatabaseViewType?
    let isReadOnly: Bool
    let onDelete: () -> Void
    @State private var isHovering = false

    private var viewLabel: String {
        switch preferredViewType {
        case .list: return "List View"
        case .board: return "Kanban Board"
        case .table: return "Table Database"
        case .calendar: return "Calendar View"
        case .gallery: return "Gallery View"
        case nil: return "Embedded Database"
        }
    }

    private var iconName: String {
        switch preferredViewType {
        case .list: return "list.bullet"
        case .board: return "rectangle.split.3x1"
        case .table: return "tablecells"
        case .calendar: return "calendar"
        case .gallery: return "square.grid.2x2"
        case nil: return "cylinder.split.1x2"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewLabel)
                    .font(.subheadline.weight(.medium))
                Text(databaseId.uuidString.prefix(8))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if isHovering && !isReadOnly {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove Database Block")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .onHover { isHovering = $0 }
    }
}

// MARK: - Indexed Segment Slot (Reuses TextKit 1 NSTextView Across Note Switches)

private struct IndexedSegmentItem: Identifiable {
    let index: Int
    let segment: DocumentSegment

    var id: String {
        switch segment {
        case .richText:
            return "richText-\(index)"
        default:
            return segment.id.uuidString
        }
    }
}

// MARK: - Segment Frame Preference Key

private struct SegmentFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

// MARK: - FormattingPopoverView (Apple Notes `Aa` Popover)

public struct FormattingPopoverView: View {
    @ObservedObject public var controller: EditorCommandController

    public init(controller: EditorCommandController) {
        self.controller = controller
    }

    private var state: ActiveFormattingState {
        controller.activeFormatting
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Paragraph Styles
            HStack(spacing: 6) {
                stylePill("Title", style: .title, font: .system(size: 16, weight: .bold))
                stylePill("Heading", style: .heading, font: .system(size: 14, weight: .bold))
                stylePill("Subheading", style: .subheading, font: .system(size: 13, weight: .semibold))
                stylePill("Body", style: .body, font: .system(size: 13, weight: .regular))
                stylePill("Mono", style: .monostyled, font: .system(size: 12, weight: .regular, design: .monospaced))
            }

            Divider()

            // 2. Inline Text Formatting (B / I / U / S / Code) + Alignment
            HStack(spacing: 6) {
                inlineButton(label: "B", active: state.isBold, font: .system(size: 13, weight: .bold)) {
                    controller.send(.bold)
                }
                inlineButton(label: "I", active: state.isItalic, font: .system(size: 13).italic()) {
                    controller.send(.italic)
                }
                inlineButton(label: "U", active: state.isUnderline, font: .system(size: 13), underline: true) {
                    controller.send(.underline)
                }
                inlineButton(label: "S", active: state.isStrikethrough, font: .system(size: 13), strikethrough: true) {
                    controller.send(.strikethrough)
                }
                Button {
                    controller.send(.inlineCode)
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 32, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(state.isInlineCode ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help("Inline Code")

                Spacer()

                // Alignment Controls
                HStack(spacing: 3) {
                    alignmentButton(.leading, icon: "text.alignleft")
                    alignmentButton(.center, icon: "text.aligncenter")
                    alignmentButton(.trailing, icon: "text.alignright")
                }
            }

            // 3. Lists & Block Quote & Indent
            HStack(spacing: 6) {
                listStyleButton(.checklist, icon: "checklist", help: "Checklist (⇧⌘L)")
                listStyleButton(.bulletList, icon: "list.bullet", help: "Bulleted List")
                listStyleButton(.dashedList, icon: "minus", help: "Dashed List")
                listStyleButton(.numberedList, icon: "list.number", help: "Numbered List")
                listStyleButton(.blockQuote, icon: "text.quote", help: "Block Quote (⌘')")

                Spacer()

                Button { controller.send(.outdent) } label: {
                    Image(systemName: "decrease.indent")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 28)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Decrease Indent (⌘[)")

                Button { controller.send(.indent) } label: {
                    Image(systemName: "increase.indent")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 28)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Increase Indent (⌘])")
            }

            Divider()

            // 4. Text Color Swatches + Reset + Custom Color Picker
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Text Color")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("Reset") {
                        controller.send(.setTextColor(nil))
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(state.textColorHex == nil ? .tertiary : .secondary)
                    .disabled(state.textColorHex == nil)
                    .help("Reset to Default Text Color")

                    Button {
                        controller.send(.showCustomColorPanel)
                    } label: {
                        Image(systemName: "paintpalette")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Custom Text Color…")
                }

                HStack(spacing: 8) {
                    let isDefaultSelected = state.textColorHex == nil
                    Button {
                        controller.send(.setTextColor(nil))
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.primary)
                                .frame(width: 18, height: 18)
                            Text("A")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        }
                        .overlay(
                            Circle()
                                .stroke(Color.accentColor, lineWidth: isDefaultSelected ? 2 : 0)
                                .padding(-2.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Default (Reset)")

                    let activePresetId = state.textColorHex.flatMap { TextColorPreset.preset(matchingHex: $0)?.id }
                    ForEach(TextColorPreset.colorPresets) { preset in
                        let isSelected = activePresetId == preset.id
                        let swatchColor: Color = RichNoteConverter.nsColor(fromHex: preset.swatchHex)
                            .map { Color(nsColor: $0) } ?? Color.primary
                        Button {
                            controller.send(.setTextColor(isSelected ? nil : preset.lightHex))
                        } label: {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(0.18), lineWidth: 0.75)
                                )
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: isSelected ? 2 : 0)
                                        .padding(-2.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(preset.name)
                    }
                }
            }

            Divider()

            // 5. Five Apple Notes Sequoia Highlight Colors + Clear
            HStack(spacing: 10) {
                Text("Highlight")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                ForEach(HighlightColor.allCases, id: \.self) { color in
                    let isSelected = state.highlight == color
                    Button {
                        controller.send(.highlight(isSelected ? nil : color))
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: isSelected ? 2 : 0)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(color.displayName)
                }

                Spacer()

                Button {
                    controller.send(.clearFormatting)
                } label: {
                    Image(systemName: "eraser")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Clear Formatting")
            }
        }
        .padding(16)
        .frame(width: 368)
    }

    @ViewBuilder
    private func stylePill(_ title: String, style: ParagraphStyle, font: Font) -> some View {
        let active = state.paragraphStyle == style
        Button {
            controller.send(.setParagraphStyle(style))
        } label: {
            Text(title)
                .font(font)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(active ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineButton(
        label: String,
        active: Bool,
        font: Font,
        underline: Bool = false,
        strikethrough: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(font)
                .underline(underline)
                .strikethrough(strikethrough)
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(active ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func listStyleButton(_ style: ParagraphStyle, icon: String, help: String) -> some View {
        let active = state.paragraphStyle == style
        Button {
            controller.send(.setParagraphStyle(style))
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func alignmentButton(_ alignment: ParagraphAlignment, icon: String) -> some View {
        let active = state.alignment == alignment
        Button {
            controller.send(.setAlignment(alignment))
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11))
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - AddLinkSheet (⌘K URL or Internal Note Link Sheet)

public struct AddLinkSheet: View {
    public let availableNotes: [NoteSummary]
    public let onInsertLink: (InlineLink) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedTab: LinkTargetTab = .note

    private enum LinkTargetTab: String, CaseIterable {
        case note = "Note"
        case url = "Web URL"
    }

    public init(availableNotes: [NoteSummary], onInsertLink: @escaping (InlineLink) -> Void) {
        self.availableNotes = availableNotes
        self.onInsertLink = onInsertLink
    }

    private var matchingNotes: [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return availableNotes }
        return availableNotes.filter {
            $0.title.lowercased().contains(q) || $0.folderName.lowercased().contains(q)
        }
    }

    private var normalizedURLString: String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            return trimmed
        }
        if trimmed.contains(".") && !trimmed.contains(" ") {
            return "https://\(trimmed)"
        }
        return nil
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add Link")
                    .font(.headline)
                Spacer()
                Picker("", selection: $selectedTab) {
                    ForEach(LinkTargetTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            HStack(spacing: 8) {
                Image(systemName: selectedTab == .note ? "doc.text.magnifyingglass" : "globe")
                    .foregroundStyle(.secondary)
                TextField(
                    selectedTab == .note ? "Search notes by title…" : "https://example.com",
                    text: $query
                )
                .textFieldStyle(.plain)
                .onSubmit {
                    submitPrimaryAction()
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            if selectedTab == .note {
                if matchingNotes.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                        Text("No matching notes")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    List(matchingNotes) { summary in
                        Button {
                            onInsertLink(.note(noteId: summary.id, title: summary.title))
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.title)
                                        .font(.body.weight(.medium))
                                    Text(summary.folderName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.inset)
                    .frame(minHeight: 180)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Enter a web address (e.g. https://apple.com) to insert a clickable link.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let url = normalizedURLString {
                        Label(url, systemImage: "link")
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if selectedTab == .url {
                    Button("Insert Link") {
                        submitPrimaryAction()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(normalizedURLString == nil)
                }
            }
        }
        .padding(18)
        .frame(width: 420)
    }

    private func submitPrimaryAction() {
        switch selectedTab {
        case .note:
            if let first = matchingNotes.first {
                onInsertLink(.note(noteId: first.id, title: first.title))
                dismiss()
            }
        case .url:
            if let url = normalizedURLString {
                onInsertLink(.url(url))
                dismiss()
            }
        }
    }
}
