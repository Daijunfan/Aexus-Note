import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AexusCore

// MARK: - Slash Command Definition

public struct SlashCommandItem: Identifiable, Equatable, Sendable {
    public let id: String; public let slashKey: String
    private let titleZh: String; private let titleEn: String
    private let subtitleZh: String; private let subtitleEn: String
    private let searchKeywords: [String]; public let icon: String; public let command: EditorCommand
    public var title: String { L10n.t(titleZh, titleEn) }
    public var subtitle: String { L10n.t(subtitleZh, subtitleEn) }

    public static let all: [SlashCommandItem] = [
        .init(id: "heading", slashKey: "heading", titleZh: "标题", titleEn: "Heading", subtitleZh: "大号章节标题", subtitleEn: "Large section heading", searchKeywords: ["h2"], icon: "list.dash.header.rectangle", command: .heading),
        .init(id: "subheading", slashKey: "subheading", titleZh: "副标题", titleEn: "Subheading", subtitleZh: "中号小节标题", subtitleEn: "Medium subsection heading", searchKeywords: ["h3"], icon: "text.justify.left", command: .subheading),
        .init(id: "title", slashKey: "title", titleZh: "大标题", titleEn: "Title", subtitleZh: "笔记顶级大标题", subtitleEn: "Top-level note title", searchKeywords: ["h1"], icon: "text.alignleft", command: .title),
        .init(id: "checklist", slashKey: "checklist", titleZh: "清单", titleEn: "Checklist", subtitleZh: "支持分类与截止日期的交互式待办清单", subtitleEn: "Interactive to-do list with categories & due dates", searchKeywords: ["check"], icon: "checklist", command: .checklist),
        .init(id: "todo", slashKey: "todo", titleZh: "待办 / 任务", titleEn: "Todo / Task", subtitleZh: "页内原生任务，支持分类、截止日期与优先级", subtitleEn: "Native in-page task with category, due date & priority", searchKeywords: ["task"], icon: "checkmark.circle", command: .checklist),
        .init(id: "bullet", slashKey: "bullet", titleZh: "项目符号列表", titleEn: "Bulleted List", subtitleZh: "简洁的无序项目符号列表", subtitleEn: "Simple bullet points", searchKeywords: ["ul", "list"], icon: "list.bullet", command: .bulletList),
        .init(id: "dashed", slashKey: "dashed", titleZh: "短划线列表", titleEn: "Dashed List", subtitleZh: "短划线列表项", subtitleEn: "Dashed list items", searchKeywords: ["dash"], icon: "minus", command: .dashedList),
        .init(id: "numbered", slashKey: "numbered", titleZh: "编号列表", titleEn: "Numbered List", subtitleZh: "有序编号步骤列表", subtitleEn: "Ordered numbered steps", searchKeywords: ["ol", "order"], icon: "list.number", command: .numberedList),
        .init(id: "table", slashKey: "table", titleZh: "表格", titleEn: "Table", subtitleZh: "结构化可编辑表格", subtitleEn: "Structured editable grid", searchKeywords: ["grid"], icon: "tablecells", command: .insertTable),
        .init(id: "sketch", slashKey: "sketch", titleZh: "手绘涂鸦", titleEn: "Sketch", subtitleZh: "页内手绘涂鸦画布", subtitleEn: "Inline drawing canvas", searchKeywords: ["draw", "canvas"], icon: "scribble.variable", command: .insertSketch),
        .init(id: "audio", slashKey: "audio", titleZh: "语音录音", titleEn: "Audio", subtitleZh: "语音录制与自动转写", subtitleEn: "Voice recording & transcript", searchKeywords: ["voice", "record"], icon: "waveform", command: .insertAudio),
        .init(id: "code", slashKey: "code", titleZh: "代码块", titleEn: "Code Block", subtitleZh: "等宽语法高亮代码块", subtitleEn: "Monostyled syntax-highlighted code", searchKeywords: ["mono"], icon: "chevron.left.forwardslash.chevron.right", command: .monostyled),
        .init(id: "latex", slashKey: "latex", titleZh: "LaTeX 公式", titleEn: "LaTeX Equation", subtitleZh: "独立展示数学公式块 ($$...$$)", subtitleEn: "Display math formula block ($$...$$)", searchKeywords: ["tex", "math", "formula"], icon: "function", command: .insertLaTeX(nil)),
        .init(id: "drawio", slashKey: "pad", titleZh: "节点流图", titleEn: "Node Flow", subtitleZh: "嵌入实时同步的节点流图块", subtitleEn: "Embed a live synced Node Flow diagram block", searchKeywords: ["drawio", "diagram", "flow", "flowchart", "流程图"], icon: "flowchart", command: .insertDrawioDiagram(nil)),
        .init(id: "quote", slashKey: "quote", titleZh: "引用块", titleEn: "Block Quote", subtitleZh: "带强调竖线的缩进引用", subtitleEn: "Indented accented quote", searchKeywords: ["blockquote"], icon: "text.quote", command: .blockQuote),
        .init(id: "divider", slashKey: "divider", titleZh: "分割线", titleEn: "Divider", subtitleZh: "水平视觉分割线", subtitleEn: "Horizontal visual separator", searchKeywords: ["hr", "line"], icon: "minus.rectangle", command: .insertDivider),
        .init(id: "database", slashKey: "database", titleZh: "数据库", titleEn: "Database", subtitleZh: "嵌入结构化数据库视图块", subtitleEn: "Embed a structured database block", searchKeywords: ["db"], icon: "square.grid.2x2", command: .insertDatabase(nil)),
        .init(id: "board", slashKey: "board", titleZh: "看板", titleEn: "Kanban Board", subtitleZh: "嵌入任务看板视图", subtitleEn: "Embed a board view of tasks", searchKeywords: ["kanban"], icon: "rectangle.split.3x1", command: .insertDatabase(.board)),
        .init(id: "link", slashKey: "link", titleZh: "链接", titleEn: "Link", subtitleZh: "链接到笔记或网页", subtitleEn: "Link to a note or webpage", searchKeywords: ["url", "wiki"], icon: "link", command: .insertLink(targetTitle: ""))
    ]

    public static func matching(query: String) -> [SlashCommandItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.slashKey.contains(q) || $0.titleZh.lowercased().contains(q) || $0.titleEn.lowercased().contains(q)
                || $0.subtitleZh.lowercased().contains(q) || $0.subtitleEn.lowercased().contains(q)
                || $0.searchKeywords.contains(where: { $0.contains(q) })
        }
    }
}

private struct EditorFindMatch: Equatable { let segmentId: UUID; let range: NSRange }

// MARK: - NoteEditorView (Hybrid Apple Notes Canvas)

public struct NoteEditorView: View {
    @Binding public var document: NoteDocument
    public let noteId: UUID; public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore; public let availableNotes: [NoteSummary]; public let availableTags: [String]
    public let onOpenNoteLink: (UUID) -> Void; public let onCreateNoteLink: (String) -> UUID?
    public let onSelectTag: (String) -> Void; public let onAttachmentAdded: (Attachment) -> Void
    public let isReadOnly: Bool; public let onQuickLook: ((URL) -> Void)?; public let onAttachmentDeleted: ((UUID) -> Void)?
    public let onChecklistToggled: ((UUID, Bool) -> Void)?; public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((DatabaseViewType?) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID?) -> Void)?

    private struct ActiveTaskInspectorTarget: Identifiable, Equatable { let id: UUID; let segmentId: UUID; let anchorRectInTextView: CGRect }

    @State private var registry = SegmentTextViewRegistry(); @State private var handlerToken = UUID()
    @State private var segmentHeights: [UUID: CGFloat] = [:]; @State private var activeSegmentId: UUID?
    @State private var smartTrigger: SmartTriggerState?; @State private var triggerSelectedIndex = 0
    @State private var showAddLinkSheet = false; @State private var activeTaskInspector: ActiveTaskInspectorTarget?
    @State private var showFindBar = false; @State private var showReplaceRow = false
    @State private var findQuery = ""; @State private var replaceQuery = ""
    @State private var findMatches: [EditorFindMatch] = []; @State private var activeMatchIndex = 0
    @FocusState private var isFindFieldFocused: Bool; @State private var segmentFrames: [UUID: CGRect] = [:]

    public init(
        document: Binding<NoteDocument>, noteId: UUID, settings: AppSettings,
        commandController: EditorCommandController, attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary], availableTags: [String],
        onOpenNoteLink: @escaping (UUID) -> Void, onCreateNoteLink: @escaping (String) -> UUID?,
        onSelectTag: @escaping (String) -> Void, onAttachmentAdded: @escaping (Attachment) -> Void,
        isReadOnly: Bool = false, onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil, onChecklistToggled: ((UUID, Bool) -> Void)? = nil,
        taskCategories: [TaskCategory] = [], onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((DatabaseViewType?) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID?) -> Void)? = nil
    ) {
        self._document = document; self.noteId = noteId; self.settings = settings
        self.commandController = commandController; self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes; self.availableTags = availableTags
        self.onOpenNoteLink = onOpenNoteLink; self.onCreateNoteLink = onCreateNoteLink
        self.onSelectTag = onSelectTag; self.onAttachmentAdded = onAttachmentAdded
        self.isReadOnly = isReadOnly; self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted; self.onChecklistToggled = onChecklistToggled
        self.taskCategories = taskCategories; self.onCreateTaskCategory = onCreateTaskCategory
        self.databaseBlockBuilder = databaseBlockBuilder; self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder; self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    private var accentColor: Color { Color(nsColor: RichNoteConverter.nsColor(fromHex: settings.accentColorHex) ?? RichNoteConverter.defaultGoldenNSColor) }
    private var indexedSegments: [IndexedSegmentItem] { document.segments.enumerated().map { IndexedSegmentItem(index: $0.offset, segment: $0.element) } }
    private var segmentToScrollTo: NoteSegmentScrollTarget? {
        guard let target = commandController.segmentScrollTarget, target.noteId == noteId, document.segments.contains(where: { $0.id == target.segmentId }) else { return nil }
        return target
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showFindBar {
                findAndReplaceBar.transition(.move(edge: .top).combined(with: .opacity))
                Rectangle().fill(AexusTokens.hairline).frame(height: 0.8)
            }

            GeometryReader { canvasGeo in
                ScrollViewReader { scrollProxy in
                    ZStack(alignment: .topLeading) {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 11) {
                                let siblingLinesByIndex = precomputeAllSiblingLines()
                                ForEach(indexedSegments) { item in
                                    VStack(spacing: 0) {
                                        Color.clear.frame(height: 0).id(item.segment.id)
                                        segmentView(segment: item.segment, index: item.index, siblingLines: siblingLinesByIndex[item.index] ?? ([], []))
                                    }
                                    .background {
                                        if smartTrigger?.segmentId == item.segment.id || activeTaskInspector?.segmentId == item.segment.id {
                                            GeometryReader { segGeo in
                                                Color.clear.preference(key: SegmentFramePreferenceKey.self, value: [item.segment.id: segGeo.frame(in: .named("AexusEditorCanvas"))])
                                            }
                                        }
                                    }
                                }
                                Color.clear.frame(minHeight: 196).contentShape(Rectangle())
                                    .onTapGesture { if !isReadOnly { focusOrAppendTrailingRichText() } }
                            }
                            .padding(.leading, 8).padding(.trailing, 20).padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .coordinateSpace(name: "AexusEditorCanvas")
                        .onPreferenceChange(SegmentFramePreferenceKey.self) { if segmentFrames != $0 { segmentFrames = $0 } }
                        .onChange(of: smartTrigger == nil && activeTaskInspector == nil) { _, neither in
                            if neither && !segmentFrames.isEmpty { segmentFrames.removeAll() }
                        }

                        if let trigger = smartTrigger, !isReadOnly {
                            smartTriggerOverlay(for: trigger, canvasSize: canvasGeo.size)
                                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                                .zIndex(50)
                        }
                        taskInspectorPopoverAnchor(canvasSize: canvasGeo.size)
                    }
                    .animation(AexusMotion.snappySpring, value: smartTrigger != nil)
                    .onChange(of: commandController.scrollToParagraphId) { _, targetId in
                        if let targetId { scrollToParagraph(targetId, proxy: scrollProxy) }
                    }
                    .onChange(of: noteId) { _, newNoteId in
                        if commandController.scrollToParagraphId == nil && commandController.segmentScrollTarget?.noteId != newNoteId,
                           let firstId = document.segments.first?.id {
                            scrollProxy.scrollTo(firstId, anchor: .top)
                        }
                    }
                    .onChange(of: segmentToScrollTo, initial: true) { _, target in
                        guard let target else { return }
                        DispatchQueue.main.async {
                            guard segmentToScrollTo == target else { return }
                            scrollProxy.scrollTo(target.segmentId, anchor: .top)
                            commandController.segmentScrollTarget = nil
                        }
                    }
                }
            }
        }
        .animation(AexusMotion.snappySpring, value: showFindBar)
        .onAppear { ensureAtLeastOneSegment(); wireCommandHandler() }
        .onDisappear {
            if commandController.handlerOwnerToken == handlerToken {
                commandController.commandHandler = nil; commandController.handlerOwnerToken = nil
            }
            clearFindHighlights()
        }
        .onChange(of: noteId) { _, newNoteId in handleNoteChange(newNoteId) }
        .onChange(of: isReadOnly) { _, _ in wireCommandHandler() }
        .onChange(of: document) { _, _ in if showFindBar && !findQuery.isEmpty { recomputeFindMatches() } }
        .onChange(of: settings.zoomScale) { _, _ in refreshRegisteredTextViewHeights() }
        .onChange(of: settings.defaultFontSize) { _, _ in refreshRegisteredTextViewHeights() }
        .onChange(of: findQuery) { _, _ in recomputeFindMatches() }
        .onChange(of: showFindBar) { _, visible in
            if visible { recomputeFindMatches(); DispatchQueue.main.async { isFindFieldFocused = true } }
            else { isFindFieldFocused = false; clearFindHighlights() }
        }
        .sheet(isPresented: $showAddLinkSheet) { AddLinkSheet(availableNotes: availableNotes) { insertInlineLinkIntoActiveEditor($0); showAddLinkSheet = false } }
    }

    private func handleNoteChange(_ newNoteId: UUID) {
        if let target = commandController.segmentScrollTarget, target.noteId != newNoteId { commandController.segmentScrollTarget = nil }
        let validIds = Set(document.segments.map(\.id))
        clearFindHighlights()
        segmentHeights = segmentHeights.filter { validIds.contains($0.key) }
        activeSegmentId = nil; commandController.activeSegmentId = nil; commandController.activeParagraphIndex = nil
        smartTrigger = nil; triggerSelectedIndex = 0; activeTaskInspector = nil
        findMatches = []; activeMatchIndex = 0; findQuery = ""; replaceQuery = ""; showFindBar = false; showReplaceRow = false; showAddLinkSheet = false
        ensureAtLeastOneSegment(); wireCommandHandler()
        let refreshedIds = Set(document.segments.map(\.id))
        let resetSel = commandController.scrollToParagraphId == nil
        for (segId, tv) in registry.allTextViews() {
            if !refreshedIds.contains(segId) { registry.unregister(segmentId: segId, textView: tv) }
            tv.undoManager?.removeAllActions()
            if resetSel && tv.noteId == newNoteId { tv.setSelectedRange(NSRange(location: 0, length: 0)) }
        }
    }

    // MARK: - Segment Renderer

    @ViewBuilder
    private func segmentView(segment: DocumentSegment, index: Int, siblingLines: (before: [String], after: [String])) -> some View {
        switch segment {
        case .richText(let segId, let paragraphs):
            let _ = segmentHeights[segId]
            AppleNotesTextViewRepresentable(
                segmentId: segId, noteId: noteId, paragraphs: paragraphs, settings: settings,
                attachmentStore: attachmentStore, availableNotes: availableNotes, taskCategories: taskCategories,
                isReadOnly: isReadOnly, isSmartTriggerActive: smartTrigger?.segmentId == segId,
                siblingLinesBefore: siblingLines.before, siblingLinesAfter: siblingLines.after, registry: registry,
                onParagraphsChange: { updateRichTextSegment(id: segId, paragraphs: $0) },
                onFormattingStateChange: { state in
                    DispatchQueue.main.async {
                        if commandController.activeFormatting != state { commandController.activeFormatting = state }
                        if activeSegmentId == segId || commandController.activeSegmentId == nil {
                            commandController.activeSegmentId = segId
                            commandController.activeParagraphIndex = registry.textView(for: segId)?.currentParagraphIndex()
                        }
                    }
                },
                onHeightChange: { h in if abs(h - (segmentHeights[segId] ?? 0)) > 0.5 { segmentHeights[segId] = h } },
                onFocusChange: { isFocused in
                    guard isFocused else { return }
                    DispatchQueue.main.async {
                        if activeSegmentId != segId { activeSegmentId = segId }
                        commandController.activeSegmentId = segId
                        commandController.activeParagraphIndex = registry.textView(for: segId)?.currentParagraphIndex()
                    }
                },
                onSmartTriggerChange: { newTrigger in
                    DispatchQueue.main.async {
                        if smartTrigger?.kind != newTrigger?.kind || smartTrigger?.segmentId != newTrigger?.segmentId { triggerSelectedIndex = 0 }
                        if smartTrigger != newTrigger { smartTrigger = newTrigger }
                    }
                },
                onTriggerKeyAction: { handleTriggerKeyAction($0) },
                onOpenNoteLink: onOpenNoteLink, onCreateNoteLink: onCreateNoteLink, onSelectTag: onSelectTag,
                onAttachmentAdded: { att in
                    insertBlockSegment(.attachment(id: UUID(), attachmentId: att.id, displaySize: .large))
                    onAttachmentAdded(att)
                },
                onInsertDividerRequested: { insertBlockSegment(.divider(id: UUID())) },
                onInsertBlockCommand: { handleCommand($0) },
                onOpenFindRequested: { showFindBar = true; DispatchQueue.main.async { isFindFieldFocused = true } },
                onOpenAddLinkRequested: { if !isReadOnly { showAddLinkSheet = true } },
                onChecklistToggled: onChecklistToggled,
                onRequestTaskInspector: { pid, rect in
                    if !isReadOnly { activeTaskInspector = ActiveTaskInspectorTarget(id: pid, segmentId: segId, anchorRectInTextView: rect) }
                },
                onPasteParsedDocument: { splicePastedDocument($0, intoSegmentId: segId) },
                onInsertLaTeXBlockRequested: { insertBlockSegment(.latex(id: UUID(), expression: $0)) }
            )
            .clipped()

        case .table(let segId, _):
            TableEditorView(data: tableBinding(for: segId), isReadOnly: isReadOnly, zoomScale: settings.clampedZoomScale, onDeleteBlock: { deleteSegment(id: segId) }, onConvertToText: { convertTableSegmentToText(id: segId, plainText: $0) })
                .padding(EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 22))
        case .sketch(let segId, _):
            SketchCanvasView(sketch: sketchBinding(for: segId), noteId: noteId, attachmentStore: attachmentStore, isReadOnly: isReadOnly, onPreviewSaved: { att in
                if let idx = document.segments.firstIndex(where: { $0.id == segId }), case .sketch(_, var p) = document.segments[idx], p.previewAttachmentId != att.id {
                    p.previewAttachmentId = att.id; document.segments[idx] = .sketch(id: segId, sketchData: p)
                }
                onAttachmentAdded(att)
            }, onDeleteBlock: { deleteSegment(id: segId) }).padding(EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 22))
        case .audio(let segId, _, _, _):
            AudioRecorderView(noteId: noteId, attachmentId: audioAttachmentIdBinding(for: segId), duration: audioDurationBinding(for: segId), transcript: audioTranscriptBinding(for: segId), attachmentStore: attachmentStore, isReadOnly: isReadOnly, onRecordingSaved: { att in
                if let idx = document.segments.firstIndex(where: { $0.id == segId }), case .audio(_, let old, let dur, let tr) = document.segments[idx], old != att.id {
                    document.segments[idx] = .audio(id: segId, attachmentId: att.id, duration: dur, transcript: tr)
                }
                onAttachmentAdded(att)
            }, onDeleteBlock: { deleteSegment(id: segId) }).padding(EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 22))
        case .attachment(let segId, let attachmentId, _):
            AttachmentCardView(attachmentId: attachmentId, noteId: noteId, displaySize: attachmentDisplaySizeBinding(for: segId), attachmentStore: attachmentStore, isReadOnly: isReadOnly, onQuickLook: onQuickLook, onDeleteBlock: { deleteSegment(id: segId) })
                .padding(EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 22))
        case .bookmark(let segId, let url, let title, let descriptionText):
            WebBookmarkCardView(url: url, title: title, descriptionText: descriptionText, isReadOnly: isReadOnly, onDeleteBlock: { deleteSegment(id: segId) })
                .padding(EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 22))
        case .divider(let segId):
            DividerBlockView(isReadOnly: isReadOnly) { deleteSegment(id: segId) }.padding(EdgeInsets(top: 6, leading: 26, bottom: 6, trailing: 22))
        case .latex(let segId, _):
            LaTeXBlockView(expression: latexBinding(for: segId), zoomScale: settings.clampedZoomScale, isReadOnly: isReadOnly, accentColor: accentColor, onDeleteBlock: { deleteSegment(id: segId) })
                .padding(EdgeInsets(top: 6, leading: 26, bottom: 6, trailing: 22))
        case .database(let segId, let databaseId, let preferredViewType):
            Group {
                if let builder = databaseBlockBuilder { builder(databaseId, preferredViewType, { deleteSegment(id: segId) }, { updateDatabaseSegment(id: segId, databaseId: $0, preferredViewType: $1) }) }
                else { DatabasePlaceholderBlockView(databaseId: databaseId, preferredViewType: preferredViewType, isReadOnly: isReadOnly, onDelete: { deleteSegment(id: segId) }) }
            }.padding(EdgeInsets(top: 6, leading: 26, bottom: 6, trailing: 22))
        case .drawioDiagram(let segId, let diagramId, let caption):
            Group {
                if let builder = drawioBlockBuilder { builder(diagramId, caption, { deleteSegment(id: segId) }, { updateDrawioSegment(id: segId, diagramId: $0, caption: $1) }) }
                else {
                    let fallback = (caption?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? L10n.t("嵌入的节点流图", "Embedded Node Flow")
                    HStack(spacing: 10) {
                        Image(systemName: "flowchart.fill").foregroundStyle(.orange)
                        Text(fallback).font(.system(size: 13, weight: .semibold)); Spacer()
                        if !isReadOnly {
                            Button(role: .destructive) { deleteSegment(id: segId) } label: { Image(systemName: "trash").frame(width: 24, height: 24) }
                                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand()
                        }
                    }
                    .padding(12).background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.85))
                }
            }.padding(EdgeInsets(top: 6, leading: 26, bottom: 6, trailing: 22))
        }
    }

    // MARK: - Task Inspector Popover Anchor

    @ViewBuilder
    private func taskInspectorPopoverAnchor(canvasSize: CGSize) -> some View {
        let target = activeTaskInspector
        let segOrigin = target.flatMap { segmentFrames[$0.segmentId]?.origin } ?? CGPoint(x: 40, y: 40)
        let anchorX = max(16, min(segOrigin.x + (target?.anchorRectInTextView.midX ?? 0), max(16, canvasSize.width - 16)))
        let anchorY = max(16, min(segOrigin.y + (target?.anchorRectInTextView.maxY ?? 0), max(16, canvasSize.height - 16)))

        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
            .popover(item: $activeTaskInspector, arrowEdge: .bottom) { t in
                InPageTaskInspectorPopover(
                    initialMetadata: currentTaskMetadata(for: t.id, in: t.segmentId),
                    categories: taskCategories, onCreateCategory: onCreateTaskCategory,
                    onUpdate: { updated in registry.textView(for: t.segmentId)?.updateTaskMetadata(for: t.id) { $0 = updated } },
                    onDismiss: { activeTaskInspector = nil }
                )
            }
            .offset(x: anchorX, y: anchorY)
    }

    private func currentTaskMetadata(for paragraphId: UUID, in segmentId: UUID) -> TaskMetadata {
        if let p = registry.textView(for: segmentId)?.currentParagraphs().first(where: { $0.id == paragraphId }) { return p.taskMeta ?? TaskMetadata() }
        for seg in document.segments {
            if case .richText(let id, let ps) = seg, id == segmentId, let p = ps.first(where: { $0.id == paragraphId }) { return p.taskMeta ?? TaskMetadata() }
        }
        return TaskMetadata()
    }

    // MARK: - Floating Autocomplete Overlays

    @ViewBuilder
    private func smartTriggerOverlay(for trigger: SmartTriggerState, canvasSize: CGSize) -> some View {
        let segOrigin = segmentFrames[trigger.segmentId]?.origin ?? CGPoint(x: 40, y: 40)
        let popoverWidth: CGFloat = 290
        let clampedX = max(16, min(segOrigin.x + trigger.caretRectInTextView.minX, max(16, canvasSize.width - popoverWidth - 16)))
        let clampedY = max(12, min(segOrigin.y + trigger.caretRectInTextView.maxY + 6, max(12, canvasSize.height - 220)))

        Group {
            switch trigger.kind {
            case .noteLink(_, let q): noteLinkPopover(query: q, trigger: trigger)
            case .tag(let q): tagPopover(query: q, trigger: trigger)
            case .slashCommand(let q): slashCommandPopover(query: q, trigger: trigger)
            case .taskCategory(let q): taskCategoryPopover(query: q, trigger: trigger)
            }
        }
        .frame(width: popoverWidth)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AexusTokens.glassBorder, lineWidth: 0.85))
        .shadow(color: Color.black.opacity(0.14), radius: 16, x: 0, y: 8)
        .shadow(color: Color.black.opacity(0.04), radius: 2, x: 0, y: 1)
        .offset(x: clampedX, y: clampedY)
    }

    @ViewBuilder
    private func smartTriggerPopoverShell<Rows: View>(
        title: String, icon: String, kbd: String, query: String, isEmpty: Bool, emptyText: String, maxHeight: CGFloat,
        @ViewBuilder rows: @escaping () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(AexusTokens.secondaryInk)
                Spacer()
                AexusKbdBadge(kbd, fontSize: 9.5)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)

            if isEmpty {
                Text(emptyText).font(.caption).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 10).padding(.vertical, 8)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) { rows() }
                            .padding(.horizontal, 6).padding(.bottom, 6)
                    }
                    .frame(maxHeight: maxHeight)
                    .onChange(of: triggerSelectedIndex) { _, newIdx in withAnimation(.easeOut(duration: 0.1)) { scrollProxy.scrollTo(newIdx, anchor: nil) } }
                    .onChange(of: query) { _, _ in scrollProxy.scrollTo(0, anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder
    private func smartTriggerRowButton<LabelContent: View>(index: Int, action: @escaping () -> Void, @ViewBuilder label: () -> LabelContent) -> some View {
        let isSelected = index == triggerSelectedIndex
        Button(action: action) {
            label().padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).fill(isSelected ? accentColor.opacity(0.16) : .clear))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(isSelected ? accentColor.opacity(0.32) : .clear, lineWidth: 0.7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).aexusPointingHand()
        .onHover { if $0 && triggerSelectedIndex != index { triggerSelectedIndex = index } }
        .id(index)
    }

    private func filteredNotes(for query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = availableNotes.filter { $0.id != noteId }
        return Array((q.isEmpty ? c : c.filter { $0.title.lowercased().contains(q) || $0.folderName.lowercased().contains(q) }).prefix(8))
    }

    private func shouldOfferCreateNote(query: String, matches: [NoteSummary]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !matches.contains { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    @ViewBuilder
    private func noteLinkPopover(query: String, trigger: SmartTriggerState) -> some View {
        let matches = filteredNotes(for: query), offerCreate = shouldOfferCreateNote(query: query, matches: matches)
        smartTriggerPopoverShell(title: L10n.t("链接到笔记", "Link to Note"), icon: "link", kbd: "↵", query: query, isEmpty: matches.isEmpty && !offerCreate, emptyText: L10n.t("输入笔记标题…", "Type a note title…"), maxHeight: 220) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { idx, s in
                smartTriggerRowButton(index: idx, action: { applyNoteLinkSelection(s, trigger: trigger) }) {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text").foregroundStyle(accentColor).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(s.folderName).font(.caption2).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1)
                        }
                        Spacer()
                    }
                }
            }
            if offerCreate {
                let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
                smartTriggerRowButton(index: matches.count, action: { createAndInsertNoteLink(title: title, trigger: trigger) }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill").foregroundStyle(accentColor).frame(width: 16)
                        Text(L10n.t("新建笔记“\(title)”", "Create new note \"\(title)\"")).font(.subheadline.weight(.medium)).lineLimit(1); Spacer()
                    }
                }
            }
        }
    }

    private func filteredTags(for query: String) -> [String] {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines), q = t.lowercased()
        let base = Array((q.isEmpty ? availableTags : availableTags.filter { $0.lowercased().contains(q) }).prefix(8))
        return (!q.isEmpty && !base.contains { $0.lowercased() == q }) ? base + [t] : base
    }

    @ViewBuilder
    private func tagPopover(query: String, trigger: SmartTriggerState) -> some View {
        let tags = filteredTags(for: query)
        smartTriggerPopoverShell(title: L10n.t("标签", "Tags"), icon: "number", kbd: "↵", query: query, isEmpty: tags.isEmpty, emptyText: L10n.t("输入标签名称…", "Type a tag name…"), maxHeight: 200) {
            ForEach(Array(tags.enumerated()), id: \.element) { idx, tag in
                let isNew = !availableTags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                smartTriggerRowButton(index: idx, action: { applyTagSelection(tag, trigger: trigger) }) {
                    HStack(spacing: 8) {
                        Text("#\(tag)").font(.subheadline.weight(.medium)).foregroundStyle(accentColor); Spacer()
                        if isNew { Text(L10n.t("新标签", "New tag")).font(.caption2).foregroundStyle(AexusTokens.secondaryInk) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func slashCommandPopover(query: String, trigger: SmartTriggerState) -> some View {
        let items = SlashCommandItem.matching(query: query)
        smartTriggerPopoverShell(title: L10n.t("快捷命令", "Commands"), icon: "command", kbd: "↑↓ · ↵", query: query, isEmpty: items.isEmpty, emptyText: L10n.t("没有匹配的命令", "No matching command"), maxHeight: 248) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                smartTriggerRowButton(index: idx, action: { applySlashCommand(item, trigger: trigger) }) {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(accentColor)
                            .frame(width: 24, height: 24).background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) { Text(item.title).font(.subheadline.weight(.medium)); Text("/\(item.slashKey)").font(.caption2.monospaced()).foregroundStyle(AexusTokens.tertiaryInk) }
                            Text(item.subtitle).font(.caption2).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func filteredTaskCategories(for query: String) -> [TaskCategory] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array((q.isEmpty ? taskCategories : taskCategories.filter { $0.name.lowercased().contains(q) }).prefix(10))
    }

    private func shouldOfferCreateTaskCategory(query: String, matches: [TaskCategory]) -> Bool {
        guard onCreateTaskCategory != nil else { return false }
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !matches.contains { $0.name.caseInsensitiveCompare(t) == .orderedSame }
    }

    @ViewBuilder
    private func taskCategoryPopover(query: String, trigger: SmartTriggerState) -> some View {
        let matches = filteredTaskCategories(for: query), offerCreate = shouldOfferCreateTaskCategory(query: query, matches: matches)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        smartTriggerPopoverShell(title: L10n.t("任务分类", "Task Category"), icon: "folder.badge.gearshape", kbd: "↵", query: query, isEmpty: matches.isEmpty && !offerCreate, emptyText: L10n.t("输入分类名称…", "Type a category name…"), maxHeight: 220) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { idx, cat in
                let tint = RichNoteConverter.nsColor(fromHex: cat.colorHex).map(Color.init(nsColor:)) ?? accentColor
                smartTriggerRowButton(index: idx, action: { applyTaskCategorySelection(cat, trigger: trigger) }) {
                    HStack(spacing: 8) {
                        Circle().fill(tint).frame(width: 8, height: 8)
                        Image(systemName: cat.icon).font(.caption).foregroundStyle(tint).frame(width: 14)
                        Text(cat.name).font(.subheadline.weight(.medium)).lineLimit(1); Spacer()
                    }
                }
            }
            if offerCreate {
                smartTriggerRowButton(index: matches.count, action: { createAndApplyTaskCategory(name: trimmed, trigger: trigger) }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill").foregroundStyle(accentColor).frame(width: 16)
                        Text(L10n.t("创建“\(trimmed)”", "Create \"\(trimmed)\"")).font(.subheadline.weight(.medium)).lineLimit(1); Spacer()
                    }
                }
            }
        }
    }

    private func handleTriggerKeyAction(_ action: SmartTriggerKeyAction) -> Bool {
        guard let trigger = smartTrigger else { return false }
        let totalCount: Int
        switch trigger.kind {
        case .noteLink(_, let q): let m = filteredNotes(for: q); totalCount = m.count + (shouldOfferCreateNote(query: q, matches: m) ? 1 : 0)
        case .tag(let q): totalCount = filteredTags(for: q).count
        case .slashCommand(let q): totalCount = SlashCommandItem.matching(query: q).count
        case .taskCategory(let q): let m = filteredTaskCategories(for: q); totalCount = m.count + (shouldOfferCreateTaskCategory(query: q, matches: m) ? 1 : 0)
        }

        switch action {
        case .dismiss: smartTrigger = nil; return true
        case .moveUp: guard totalCount > 0 else { return false }; triggerSelectedIndex = (triggerSelectedIndex - 1 + totalCount) % totalCount; return true
        case .moveDown: guard totalCount > 0 else { return false }; triggerSelectedIndex = (triggerSelectedIndex + 1) % totalCount; return true
        case .confirm:
            guard totalCount > 0 else { smartTrigger = nil; return false }
            let idx = min(max(0, triggerSelectedIndex), totalCount - 1)
            switch trigger.kind {
            case .noteLink(_, let q):
                let m = filteredNotes(for: q)
                if idx < m.count { applyNoteLinkSelection(m[idx], trigger: trigger) }
                else { createAndInsertNoteLink(title: q.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger) }
            case .tag(let q):
                let t = filteredTags(for: q); if idx < t.count { applyTagSelection(t[idx], trigger: trigger) }
            case .slashCommand(let q):
                let items = SlashCommandItem.matching(query: q); if idx < items.count { applySlashCommand(items[idx], trigger: trigger) }
            case .taskCategory(let q):
                let m = filteredTaskCategories(for: q)
                if idx < m.count { applyTaskCategorySelection(m[idx], trigger: trigger) }
                else { createAndApplyTaskCategory(name: q.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger) }
            }
            return true
        }
    }

    private func applyNoteLinkSelection(_ summary: NoteSummary, trigger: SmartTriggerState) {
        registry.textView(for: trigger.segmentId)?.insertNoteLink(.note(noteId: summary.id, title: summary.title), replacing: trigger.triggerRange); smartTrigger = nil
    }
    private func createAndInsertNoteLink(title: String, trigger: SmartTriggerState) {
        guard !title.isEmpty else { return }
        if let newId = onCreateNoteLink(title) { registry.textView(for: trigger.segmentId)?.insertNoteLink(.note(noteId: newId, title: title), replacing: trigger.triggerRange) }
        smartTrigger = nil
    }
    private func applyTagSelection(_ tag: String, trigger: SmartTriggerState) {
        registry.textView(for: trigger.segmentId)?.insertTag(tag, replacing: trigger.triggerRange); smartTrigger = nil
    }
    private func applySlashCommand(_ item: SlashCommandItem, trigger: SmartTriggerState) {
        let tv = registry.textView(for: trigger.segmentId); tv?.removeTriggerRange(trigger.triggerRange)
        smartTrigger = nil; activeSegmentId = trigger.segmentId; commandController.activeSegmentId = trigger.segmentId
        commandController.activeParagraphIndex = tv?.currentParagraphIndex(); handleCommand(item.command)
    }
    private func applyTaskCategorySelection(_ category: TaskCategory, trigger: SmartTriggerState) {
        if let tv = registry.textView(for: trigger.segmentId) {
            let pIdx = tv.currentParagraphIndex(), ps = tv.currentParagraphs(), pid = ps.indices.contains(pIdx) ? ps[pIdx].id : nil
            tv.removeTriggerRange(trigger.triggerRange)
            if let pid { tv.updateTaskMetadata(for: pid) { $0.categoryId = category.id } }
        }
        smartTrigger = nil
    }
    private func createAndApplyTaskCategory(name: String, trigger: SmartTriggerState) {
        guard !name.isEmpty else { return }
        if let created = onCreateTaskCategory?(name, "folder.badge.gearshape", "#007AFF") { applyTaskCategorySelection(created, trigger: trigger) } else { smartTrigger = nil }
    }

    // MARK: - In-Note Find & Replace Bar

    private var findAndReplaceBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button { withAnimation(AexusMotion.snappySpring) { showReplaceRow.toggle() } } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(AexusTokens.secondaryInk)
                        .rotationEffect(.degrees(showReplaceRow ? 90 : 0)).frame(width: 22, height: 22)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                .aexusPointingHand().help(L10n.t("展开/收起替换", "Toggle Replace"))

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(AexusTokens.secondaryInk).font(.caption)
                    TextField(L10n.t("在笔记中查找…", "Find in note…"), text: $findQuery)
                        .textFieldStyle(.plain).focused($isFindFieldFocused).onSubmit { stepFindMatch(delta: 1) }
                    if !findQuery.isEmpty {
                        Text(findMatches.isEmpty ? L10n.t("0 项匹配", "0 matches") : L10n.t("第 \(activeMatchIndex + 1) / \(findMatches.count) 项", "\(activeMatchIndex + 1) of \(findMatches.count)"))
                            .font(.caption).foregroundStyle(AexusTokens.secondaryInk).monospacedDigit()
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 5.5)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))

                HStack(spacing: 3) {
                    ForEach([(-1, "chevron.up", L10n.t("上一个匹配项", "Previous Match")), (1, "chevron.down", L10n.t("下一个匹配项", "Next Match"))], id: \.0) { delta, icon, help in
                        Button { stepFindMatch(delta: delta) } label: {
                            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !findMatches.isEmpty))
                        .disabled(findMatches.isEmpty).foregroundStyle(findMatches.isEmpty ? AexusTokens.tertiaryInk : AexusTokens.primaryInk)
                        .aexusPointingHand(!findMatches.isEmpty).help(help)
                    }
                }
                .padding(2).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))

                Button { withAnimation(AexusMotion.snappySpring) { showFindBar = false } } label: {
                    Text(L10n.t("完成", "Done")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: true))
                .aexusPointingHand().keyboardShortcut(.escape, modifiers: [])
            }

            if showReplaceRow && !isReadOnly {
                HStack(spacing: 8) {
                    Spacer().frame(width: 22)
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(AexusTokens.secondaryInk).font(.caption)
                        TextField(L10n.t("替换为…", "Replace with…"), text: $replaceQuery).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5.5)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))

                    ForEach([(L10n.t("替换", "Replace"), Font.Weight.medium, false), (L10n.t("全部替换", "All"), Font.Weight.semibold, true)], id: \.0) { title, weight, isAll in
                        Button { isAll ? replaceAllMatches() : replaceCurrentMatch() } label: {
                            Text(title).font(.system(size: 11.5, weight: weight))
                                .foregroundStyle(findMatches.isEmpty ? AexusTokens.tertiaryInk : AexusTokens.primaryInk)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: !findMatches.isEmpty))
                        .disabled(findMatches.isEmpty).aexusPointingHand(!findMatches.isEmpty)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).background(AexusTokens.sidebarSurface)
    }

    private func recomputeFindMatches() {
        guard !findQuery.isEmpty else { findMatches = []; activeMatchIndex = 0; clearFindHighlights(); return }
        var collected: [EditorFindMatch] = []
        for segment in document.segments {
            guard case .richText(let segId, let paragraphs) = segment else { continue }
            let text: NSString = (registry.textView(for: segId)?.textStorage?.string
                ?? RichNoteConverter.toAttributedString(from: paragraphs, settings: settings).string) as NSString
            var loc = 0
            while loc < text.length {
                let found = text.range(of: findQuery, options: [.caseInsensitive], range: NSRange(location: loc, length: text.length - loc))
                if found.location == NSNotFound || found.length == 0 { break }
                collected.append(EditorFindMatch(segmentId: segId, range: found))
                loc = NSMaxRange(found)
            }
        }
        findMatches = collected
        if activeMatchIndex >= collected.count { activeMatchIndex = 0 }
        applyFindHighlightsToTextViews()
    }

    private func stepFindMatch(delta: Int) {
        guard !findMatches.isEmpty else { return }
        activeMatchIndex = (activeMatchIndex + delta + findMatches.count) % findMatches.count; applyFindHighlightsToTextViews()
    }
    private func applyFindHighlightsToTextViews() {
        let active = findMatches.indices.contains(activeMatchIndex) ? findMatches[activeMatchIndex] : nil
        for (segId, tv) in registry.allTextViews() {
            tv.applyFindHighlights(matches: findMatches.filter { $0.segmentId == segId }.map(\.range), activeMatch: active?.segmentId == segId ? active?.range : nil)
        }
    }
    private func clearFindHighlights() { for (_, tv) in registry.allTextViews() { tv.applyFindHighlights(matches: [], activeMatch: nil) } }
    private func replaceCurrentMatch() {
        guard findMatches.indices.contains(activeMatchIndex) else { return }
        let m = findMatches[activeMatchIndex]; registry.textView(for: m.segmentId)?.replaceFindRange(m.range, with: replaceQuery); recomputeFindMatches()
    }
    private func replaceAllMatches() {
        guard !findMatches.isEmpty else { return }
        for (segId, segMatches) in Dictionary(grouping: findMatches, by: \.segmentId) {
            if let tv = registry.textView(for: segId) { for m in segMatches.reversed() { tv.replaceFindRange(m.range, with: replaceQuery) } }
        }
        recomputeFindMatches()
    }

    // MARK: - Command Dispatch & Document Segment Operations

    private func wireCommandHandler() { commandController.handlerOwnerToken = handlerToken; commandController.commandHandler = { handleCommand($0) } }
    private func handleCommand(_ command: EditorCommand) {
        switch command {
        case .openFind: showFindBar = true; DispatchQueue.main.async { isFindFieldFocused = true }
        case .insertTable: insertBlockSegment(.table(id: UUID(), data: TableData(rows: [["", "", ""], ["", "", ""]], hasHeaderRow: true)))
        case .insertSketch: insertBlockSegment(.sketch(id: UUID(), sketchData: SketchPayload()))
        case .insertAudio: insertBlockSegment(.audio(id: UUID(), attachmentId: UUID(), duration: 0, transcript: nil))
        case .insertLaTeX(let expr): insertBlockSegment(.latex(id: UUID(), expression: expr ?? ""))
        case .insertDivider: insertBlockSegment(.divider(id: UUID()))
        case .insertDatabase(let viewType): guard !isReadOnly else { return }; syncActiveCursorContext(); onRequestInsertDatabase?(viewType)
        case .insertDrawioDiagram(let diagramId): guard !isReadOnly else { return }; syncActiveCursorContext(); onRequestInsertDrawio?(diagramId)
        case .insertAttachment: presentAttachmentOpenPanel()
        case .scrollToParagraph(let pid): commandController.scrollToParagraphId = pid
        case .insertInlineLink(let link): if !isReadOnly { insertInlineLinkIntoActiveEditor(link) }
        case .insertLink(let target): guard !isReadOnly else { return }; if target.isEmpty { showAddLinkSheet = true } else { activeOrFirstTextView()?.applyCommand(.insertLink(targetTitle: target)) }
        case .collapseAllHeadings: for (_, tv) in registry.allTextViews() { tv.setAllHeadingsCollapsed(true) }
        case .expandAllHeadings: for (_, tv) in registry.allTextViews() { tv.setAllHeadingsCollapsed(false) }
        case .focusEditor:
            if let tv = activeOrFirstTextView() ?? registry.allTextViews().first?.1, tv.isEditable {
                (tv.window ?? NSApp.keyWindow)?.makeFirstResponder(tv)
            } else {
                let targetNoteId = noteId
                DispatchQueue.main.async {
                    guard noteId == targetNoteId, !isReadOnly,
                          let tv = activeOrFirstTextView() ?? registry.allTextViews().first?.1, tv.isEditable else { return }
                    (tv.window ?? NSApp.keyWindow)?.makeFirstResponder(tv)
                }
            }
        default: activeOrFirstTextView()?.applyCommand(command)
        }
    }

    private func activeOrFirstTextView() -> AppleNotesTextView? {
        if let activeSegmentId, let tv = registry.textView(for: activeSegmentId) { return tv }
        for seg in document.segments { if case .richText(let id, _) = seg, let tv = registry.textView(for: id) { return tv } }
        return nil
    }
    private func syncActiveCursorContext() {
        let tv = activeOrFirstTextView()
        commandController.activeSegmentId = activeSegmentId ?? tv?.segmentId
        commandController.activeParagraphIndex = tv?.currentParagraphIndex()
    }
    private func insertInlineLinkIntoActiveEditor(_ link: InlineLink) { if !isReadOnly { activeOrFirstTextView()?.insertNoteLink(link) } }
    private func presentAttachmentOpenPanel() {
        guard !isReadOnly else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.prompt = L10n.t("附加", "Attach")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let att = try? attachmentStore.importFile(from: url, noteId: noteId) {
                insertBlockSegment(.attachment(id: UUID(), attachmentId: att.id, displaySize: .large)); onAttachmentAdded(att)
            }
        }
    }
    private func ensureAtLeastOneSegment() {
        if document.segments.isEmpty { document.segments = [.richText(id: UUID(), paragraphs: [RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: "")])])] }
    }
    private func refreshRegisteredTextViewHeights() {
        DispatchQueue.main.async {
            for (segId, tv) in registry.allTextViews() {
                tv.invalidateIntrinsicContentSize(); let m = tv.computeContentHeight()
                if abs((segmentHeights[segId] ?? 0) - m) > 0.5 { segmentHeights[segId] = m }
            }
        }
    }
    private func updateRichTextSegment(id: UUID, paragraphs: [RichParagraph]) {
        guard let idx = document.segments.firstIndex(where: { $0.id == id }) else { return }
        let updated = DocumentSegment.richText(id: id, paragraphs: paragraphs)
        if document.segments[idx] != updated { document.segments[idx] = updated }
    }
    private static func mergeAdjacentRichText(_ segments: [DocumentSegment]) -> [DocumentSegment] {
        var merged: [DocumentSegment] = []
        for seg in segments {
            if case .richText(let prevId, let prevPs) = merged.last, case .richText(_, let nextPs) = seg { merged[merged.count - 1] = .richText(id: prevId, paragraphs: prevPs + nextPs) }
            else { merged.append(seg) }
        }
        return merged
    }
    private static func isRichText(_ seg: DocumentSegment?) -> Bool { if case .richText = seg { return true }; return false }

    @discardableResult
    public static func updateDatabaseSegment(id: UUID, databaseId: UUID, preferredViewType: DatabaseViewType, in document: inout NoteDocument) -> Bool {
        guard let idx = document.segments.firstIndex(where: { $0.id == id }),
              case .database(_, let oldDbId, let oldType) = document.segments[idx],
              oldDbId != databaseId || oldType != preferredViewType else { return false }
        document.segments[idx] = .database(id: id, databaseId: databaseId, preferredViewType: preferredViewType)
        return true
    }

    private func updateDatabaseSegment(id: UUID, databaseId: UUID, preferredViewType: DatabaseViewType) {
        guard !isReadOnly else { return }
        var updated = document
        if Self.updateDatabaseSegment(id: id, databaseId: databaseId, preferredViewType: preferredViewType, in: &updated) { document = updated }
    }

    private func updateDrawioSegment(id: UUID, diagramId: UUID, caption: String?) {
        guard !isReadOnly, let idx = document.segments.firstIndex(where: { $0.id == id }),
              case .drawioDiagram(_, let oldId, let oldCap) = document.segments[idx],
              oldId != diagramId || oldCap != caption else { return }
        document.segments[idx] = .drawioDiagram(id: id, diagramId: diagramId, caption: caption)
    }

    private func insertBlockSegment(_ newSegment: DocumentSegment) {
        guard !isReadOnly else { return }
        var segments = document.segments
        if let targetId = activeSegmentId ?? segments.last(where: { Self.isRichText($0) })?.id,
           let segIdx = segments.firstIndex(where: { $0.id == targetId }),
           case .richText(let existingId, let paragraphs) = segments[segIdx] {
            let clamped = min(max(0, registry.textView(for: targetId)?.currentParagraphIndex() ?? max(0, paragraphs.count - 1)), max(0, paragraphs.count - 1))
            let before = Array(paragraphs.prefix(clamped + 1))
            let after = clamped + 1 < paragraphs.count ? Array(paragraphs.suffix(from: clamped + 1)) : []
            var rep: [DocumentSegment] = []
            if !before.isEmpty { rep.append(.richText(id: existingId, paragraphs: before)) }
            rep.append(newSegment)
            if !after.isEmpty { rep.append(.richText(id: UUID(), paragraphs: after)) }
            else if !(segIdx + 1 < segments.count && Self.isRichText(segments[segIdx + 1])) {
                rep.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
            }
            segments.replaceSubrange(segIdx...segIdx, with: rep)
        } else {
            segments.append(newSegment)
            segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
        }
        document.segments = segments
    }

    public static func spliceDocument(_ pasted: NoteDocument, into document: inout NoteDocument, atSegmentId targetSegId: UUID?, paragraphIndex: Int?) {
        guard !pasted.segments.isEmpty else { return }
        var segments = document.segments
        if let segId = targetSegId ?? segments.last(where: { isRichText($0) })?.id,
           let segIdx = segments.firstIndex(where: { $0.id == segId }),
           case .richText(let existingId, let paragraphs) = segments[segIdx] {
            let clamped = min(max(0, paragraphIndex ?? max(0, paragraphs.count - 1)), max(0, paragraphs.count - 1))
            let isEmpty = paragraphs.indices.contains(clamped) && paragraphs[clamped].plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let before = Array(paragraphs.prefix(isEmpty ? clamped : clamped + 1))
            let after = clamped + 1 < paragraphs.count ? Array(paragraphs.suffix(from: clamped + 1)) : []
            var rep: [DocumentSegment] = []
            if !before.isEmpty { rep.append(.richText(id: existingId, paragraphs: before)) }
            rep.append(contentsOf: pasted.segments)
            if !after.isEmpty { rep.append(.richText(id: UUID(), paragraphs: after)) }
            else if !isRichText(rep.last) && !(segIdx + 1 < segments.count && isRichText(segments[segIdx + 1])) {
                rep.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
            }
            if before.isEmpty, case .richText(_, let firstPs) = rep.first { rep[0] = .richText(id: existingId, paragraphs: firstPs) }
            segments.replaceSubrange(segIdx...segIdx, with: rep)
        } else {
            segments.append(contentsOf: pasted.segments)
            if !isRichText(segments.last) { segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])) }
        }
        document.segments = mergeAdjacentRichText(segments)
    }

    private func splicePastedDocument(_ pasted: NoteDocument, intoSegmentId targetSegId: UUID) {
        guard !isReadOnly else { return }
        var updated = document
        Self.spliceDocument(pasted, into: &updated, atSegmentId: targetSegId, paragraphIndex: registry.textView(for: targetSegId)?.currentParagraphIndex())
        document = updated
    }

    @discardableResult
    public static func removeSegment(id: UUID, from document: inout NoteDocument, fallbackStyle: ParagraphStyle = .body, onAttachmentDeleted: ((UUID) -> Void)? = nil) -> [UUID] {
        var segments = document.segments
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return [] }
        let removed = segments.remove(at: idx)
        var merged = mergeAdjacentRichText(segments)
        if merged.isEmpty { merged = [.richText(id: UUID(), paragraphs: [RichParagraph(style: fallbackStyle, runs: [TextRun(text: "")])])] }
        document.segments = merged

        var deletedIds: [UUID] = []
        switch removed {
        case .attachment(_, let attId, _), .audio(_, let attId, _, _): deletedIds.append(attId)
        case .sketch(_, let sketchData): if let pid = sketchData.previewAttachmentId { deletedIds.append(pid) }
        default: break
        }
        for attId in deletedIds { onAttachmentDeleted?(attId) }
        return deletedIds
    }

    private func deleteSegment(id: UUID) {
        guard !isReadOnly else { return }
        segmentHeights.removeValue(forKey: id)
        var updated = document
        let deletedIds = Self.removeSegment(id: id, from: &updated, fallbackStyle: settings.newNoteStartsWith, onAttachmentDeleted: nil)
        document = updated
        for attId in deletedIds { onAttachmentDeleted?(attId) }
    }
    private func convertTableSegmentToText(id: UUID, plainText: String) {
        guard !isReadOnly, let idx = document.segments.firstIndex(where: { $0.id == id }) else { return }
        var segments = document.segments
        let lines = plainText.split(separator: "\n", omittingEmptySubsequences: false).map { RichParagraph(style: .body, runs: [TextRun(text: String($0))]) }
        segments[idx] = .richText(id: UUID(), paragraphs: lines.isEmpty ? [RichParagraph(style: .body)] : lines)
        document.segments = Self.mergeAdjacentRichText(segments)
    }
    private func focusOrAppendTrailingRichText() {
        if case .richText(let segId, _) = document.segments.last {
            if let tv = registry.textView(for: segId) {
                tv.window?.makeFirstResponder(tv); tv.setSelectedRange(NSRange(location: tv.textStorage?.length ?? 0, length: 0))
            }
            return
        }
        let newId = UUID()
        document.segments.append(.richText(id: newId, paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
        activeSegmentId = newId
        DispatchQueue.main.async { if let tv = registry.textView(for: newId) { tv.window?.makeFirstResponder(tv) } }
    }

    private func scrollToParagraph(_ paragraphId: UUID, proxy: ScrollViewProxy) {
        for segment in document.segments {
            if case .richText(let segId, let ps) = segment, ps.contains(where: { $0.id == paragraphId }) {
                var tx = Transaction(animation: nil); tx.disablesAnimations = true
                withTransaction(tx) { proxy.scrollTo(segId, anchor: .top) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    guard commandController.scrollToParagraphId == paragraphId else { return }
                    if let tv = registry.textView(for: segId) { _ = tv.focusParagraph(id: paragraphId); tv.scrollToParagraph(paragraphId) }
                    commandController.scrollToParagraphId = nil
                }
                return
            }
        }
        commandController.scrollToParagraphId = nil
    }

    private func precomputeAllSiblingLines() -> [Int: (before: [String], after: [String])] {
        guard settings.enableMathNotes else { return [:] }
        var richSegments: [(index: Int, lines: [String])] = []
        richSegments.reserveCapacity(document.segments.count)
        for (idx, seg) in document.segments.enumerated() {
            if case .richText(_, let paragraphs) = seg { richSegments.append((idx, paragraphs.map(\.plainText))) }
        }
        guard richSegments.count > 1 else { return [:] }
        var totalLines: [String] = []
        var offsets: [(index: Int, start: Int, end: Int)] = []
        for entry in richSegments {
            let start = totalLines.count
            totalLines.append(contentsOf: entry.lines)
            offsets.append((entry.index, start, totalLines.count))
        }
        var result: [Int: (before: [String], after: [String])] = [:]
        result.reserveCapacity(offsets.count)
        for item in offsets {
            result[item.index] = (item.start > 0 ? Array(totalLines[0..<item.start]) : [], item.end < totalLines.count ? Array(totalLines[item.end..<totalLines.count]) : [])
        }
        return result
    }

    // MARK: - Segment Bindings

    private func segmentBinding<T>(for segId: UUID, default defaultVal: T, extract: @escaping (DocumentSegment) -> T?, update: @escaping (DocumentSegment, T) -> DocumentSegment?) -> Binding<T> {
        Binding(
            get: { document.segments.first(where: { $0.id == segId }).flatMap(extract) ?? defaultVal },
            set: { val in
                guard let idx = document.segments.firstIndex(where: { $0.id == segId }),
                      let updated = update(document.segments[idx], val) else { return }
                document.segments[idx] = updated
            }
        )
    }

    private func tableBinding(for id: UUID) -> Binding<TableData> { segmentBinding(for: id, default: TableData(), extract: { if case .table(_, let d) = $0 { return d }; return nil }, update: { _, d in .table(id: id, data: d) }) }
    private func latexBinding(for id: UUID) -> Binding<String> { segmentBinding(for: id, default: "", extract: { if case .latex(_, let e) = $0 { return e }; return nil }, update: { _, e in .latex(id: id, expression: e) }) }
    private func sketchBinding(for id: UUID) -> Binding<SketchPayload> { segmentBinding(for: id, default: SketchPayload(), extract: { if case .sketch(_, let p) = $0 { return p }; return nil }, update: { _, p in .sketch(id: id, sketchData: p) }) }
    private func audioAttachmentIdBinding(for id: UUID) -> Binding<UUID?> { segmentBinding(for: id, default: nil, extract: { if case .audio(_, let a, _, _) = $0 { return a }; return nil }, update: { s, v in if case .audio(_, let o, let d, let t) = s { return .audio(id: id, attachmentId: v ?? o, duration: d, transcript: t) }; return nil }) }
    private func audioDurationBinding(for id: UUID) -> Binding<TimeInterval> { segmentBinding(for: id, default: 0, extract: { if case .audio(_, _, let d, _) = $0 { return d }; return nil }, update: { s, v in if case .audio(_, let a, _, let t) = s { return .audio(id: id, attachmentId: a, duration: v, transcript: t) }; return nil }) }
    private func audioTranscriptBinding(for id: UUID) -> Binding<String?> { segmentBinding(for: id, default: nil, extract: { if case .audio(_, _, _, let t) = $0 { return t }; return nil }, update: { s, v in if case .audio(_, let a, let d, _) = s { return .audio(id: id, attachmentId: a, duration: d, transcript: v) }; return nil }) }
    private func attachmentDisplaySizeBinding(for id: UUID) -> Binding<AttachmentDisplaySize> { segmentBinding(for: id, default: .large, extract: { if case .attachment(_, _, let sz) = $0 { return sz }; return nil }, update: { s, v in if case .attachment(_, let a, _) = s { return .attachment(id: id, attachmentId: a, displaySize: v) }; return nil }) }
}

// MARK: - Block Subviews & Preference Keys

private struct DividerBlockView: View {
    let isReadOnly: Bool; let onDelete: () -> Void
    @State private var isHovering = false
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(isHovering ? AexusTokens.glassBorder : AexusTokens.hairline).frame(height: 1)
            if !isReadOnly {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(AexusTokens.secondaryInk)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 8))
                .aexusPointingHand().help(L10n.t("移除分割线", "Remove Divider"))
                .opacity(isHovering ? 1 : 0).allowsHitTesting(isHovering)
            }
        }
        .padding(.vertical, 8).contentShape(Rectangle())
        .animation(AexusMotion.microHover, value: isHovering).onHover { isHovering = $0 }
    }
}

private struct DatabasePlaceholderBlockView: View {
    let databaseId: UUID; let preferredViewType: DatabaseViewType?; let isReadOnly: Bool; let onDelete: () -> Void
    @State private var isHovering = false
    private var iconName: String {
        switch preferredViewType {
        case .list: return "list.bullet"; case .board: return "rectangle.split.3x1"; case .table: return "tablecells"
        case .calendar: return "calendar"; case .gallery: return "square.grid.2x2"; case nil: return "cylinder.split.1x2"
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName).font(.body.weight(.semibold)).foregroundStyle(AexusTokens.secondaryInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(preferredViewType?.localizedBlockLabel ?? L10n.t("嵌入数据库", "Embedded Database")).font(.subheadline.weight(.medium))
                Text(databaseId.uuidString.prefix(8)).font(.caption2.monospaced()).foregroundStyle(AexusTokens.tertiaryInk)
            }
            Spacer()
            if isHovering && !isReadOnly {
                Button(role: .destructive, action: onDelete) { Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(AexusTokens.secondaryInk) }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 8)).aexusPointingHand().help(L10n.t("移除数据库块", "Remove Database Block"))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(isHovering ? AexusTokens.glassBorder : AexusTokens.hairline, lineWidth: 0.85))
        .animation(AexusMotion.microHover, value: isHovering).onHover { isHovering = $0 }
    }
}

private struct IndexedSegmentItem: Identifiable {
    let index: Int; let segment: DocumentSegment
    var id: String { if case .richText = segment { return "richText-\(index)" }; return segment.id.uuidString }
}

private struct SegmentFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { _, new in new } }
}

// MARK: - FormattingPopoverView (Apple Notes `Aa` Popover)

public struct FormattingPopoverView: View {
    @ObservedObject public var controller: EditorCommandController
    public init(controller: EditorCommandController) { self.controller = controller }
    private var state: ActiveFormattingState { controller.activeFormatting }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                stylePill(ParagraphStyle.title.localizedShortLabel, style: .title, font: .system(size: 16, weight: .bold))
                stylePill(ParagraphStyle.heading.localizedShortLabel, style: .heading, font: .system(size: 14, weight: .bold))
                stylePill(ParagraphStyle.subheading.localizedShortLabel, style: .subheading, font: .system(size: 13, weight: .semibold))
                stylePill(ParagraphStyle.body.localizedShortLabel, style: .body, font: .system(size: 13))
                stylePill(ParagraphStyle.monostyled.localizedShortLabel, style: .monostyled, font: .system(size: 12, design: .monospaced))
            }
            Divider()
            HStack(spacing: 6) {
                inlineButton(label: "B", active: state.isBold, font: .system(size: 13, weight: .bold), help: L10n.t("粗体 (⌘B)", "Bold (⌘B)")) { controller.send(.bold) }
                inlineButton(label: "I", active: state.isItalic, font: .system(size: 13).italic(), help: L10n.t("斜体 (⌘I)", "Italic (⌘I)")) { controller.send(.italic) }
                inlineButton(label: "U", active: state.isUnderline, font: .system(size: 13), underline: true, help: L10n.t("下划线 (⌘U)", "Underline (⌘U)")) { controller.send(.underline) }
                inlineButton(label: "S", active: state.isStrikethrough, font: .system(size: 13), strikethrough: true, help: L10n.t("删除线", "Strikethrough")) { controller.send(.strikethrough) }
                Button { controller.send(.inlineCode) } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 11.5, weight: .semibold)).frame(width: 32, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(state.isInlineCode ? Color.accentColor.opacity(0.22) : AexusTokens.subtleControlFill))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 7, showHoverBackground: !state.isInlineCode))
                .aexusPointingHand().help(L10n.t("行内代码", "Inline Code"))
                Spacer()
                HStack(spacing: 3) {
                    alignmentButton(.leading, icon: "text.alignleft")
                    alignmentButton(.center, icon: "text.aligncenter")
                    alignmentButton(.trailing, icon: "text.alignright")
                }
            }
            HStack(spacing: 6) {
                listStyleButton(.checklist, icon: "checklist", help: L10n.t("清单 (⇧⌘L)", "Checklist (⇧⌘L)"))
                listStyleButton(.bulletList, icon: "list.bullet", help: L10n.t("项目符号列表", "Bulleted List"))
                listStyleButton(.dashedList, icon: "minus", help: L10n.t("短划线列表", "Dashed List"))
                listStyleButton(.numberedList, icon: "list.number", help: L10n.t("编号列表", "Numbered List"))
                listStyleButton(.blockQuote, icon: "text.quote", help: L10n.t("引用块 (⌘')", "Block Quote (⌘')"))
                Spacer()
                ForEach([("decrease.indent", EditorCommand.outdent, L10n.t("减少缩进 (⌘[)", "Decrease Indent (⌘[)")), ("increase.indent", EditorCommand.indent, L10n.t("增加缩进 (⌘])", "Increase Indent (⌘])"))], id: \.0) { icon, cmd, help in
                    Button { controller.send(cmd) } label: {
                        Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 30, height: 28)
                            .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 7, showHoverBackground: true))
                    .aexusPointingHand().help(help)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(L10n.t("文字颜色", "Text Color")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button { controller.send(.setTextColor(nil)) } label: {
                        Text(L10n.t("重置", "Reset")).font(.caption.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2.5)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: state.textColorHex != nil))
                    .foregroundStyle(state.textColorHex == nil ? .tertiary : .secondary).disabled(state.textColorHex == nil)
                    .aexusPointingHand(state.textColorHex != nil).help(L10n.t("恢复默认文字颜色", "Reset to Default Text Color"))
                    Button { controller.send(.showCustomColorPanel) } label: {
                        Image(systemName: "paintpalette").font(.caption).frame(width: 24, height: 22)
                            .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                    .aexusPointingHand().help(L10n.t("自定义文字颜色…", "Custom Text Color…"))
                }
                HStack(spacing: 8) {
                    Button { controller.send(.setTextColor(nil)) } label: {
                        ZStack {
                            Circle().fill(Color.primary).frame(width: 18, height: 18)
                            Text("A").font(.system(size: 10, weight: .bold)).foregroundStyle(AexusTokens.canvasPaper)
                        }
                        .overlay(Circle().stroke(Color.accentColor, lineWidth: state.textColorHex == nil ? 2 : 0).padding(-2.5))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 10)).aexusPointingHand().help(L10n.t("默认（重置）", "Default (Reset)"))

                    let activePresetId = state.textColorHex.flatMap { TextColorPreset.preset(matchingHex: $0)?.id }
                    ForEach(TextColorPreset.colorPresets) { preset in
                        let isSelected = activePresetId == preset.id
                        let swatchColor = RichNoteConverter.nsColor(fromHex: preset.swatchHex).map(Color.init(nsColor:)) ?? .primary
                        Button { controller.send(.setTextColor(isSelected ? nil : preset.lightHex)) } label: {
                            Circle().fill(swatchColor).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.75))
                                .overlay(Circle().stroke(Color.primary, lineWidth: isSelected ? 2 : 0).padding(-2.5))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 10)).aexusPointingHand().help(preset.localizedName)
                    }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(L10n.t("高亮", "Highlight")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                ForEach(HighlightColor.allCases, id: \.self) { color in
                    let isSelected = state.highlight == color
                    Button { controller.send(.highlight(isSelected ? nil : color)) } label: {
                        Circle().fill(color.swiftUIColor).frame(width: 20, height: 20)
                            .overlay(Circle().stroke(Color.primary, lineWidth: isSelected ? 2 : 0).padding(-2))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.9, cornerRadius: 10)).aexusPointingHand().help(color.localizedDisplayName)
                }
                Spacer()
                Button { controller.send(.clearFormatting) } label: {
                    Image(systemName: "eraser").font(.caption).frame(width: 26, height: 24)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                .aexusPointingHand().help(L10n.t("清除格式", "Clear Formatting"))
            }
        }
        .padding(16).frame(width: 396)
    }

    @ViewBuilder
    private func togglePill<Content: View>(active: Bool, cornerRadius: CGFloat = 7, showBorder: Bool = true, help: String? = nil, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        let btn = Button(action: action) {
            content()
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(active ? Color.accentColor.opacity(0.22) : AexusTokens.subtleControlFill))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(showBorder && active ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 0.9))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: cornerRadius, showHoverBackground: !active)).aexusPointingHand()
        if let help { btn.help(help) } else { btn }
    }

    @ViewBuilder private func stylePill(_ title: String, style: ParagraphStyle, font: Font) -> some View {
        togglePill(active: state.paragraphStyle == style, action: { controller.send(.setParagraphStyle(style)) }) {
            Text(title).font(font).lineLimit(1).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 8.5).padding(.vertical, 6)
        }
    }
    @ViewBuilder private func inlineButton(label: String, active: Bool, font: Font, underline: Bool = false, strikethrough: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        togglePill(active: active, help: help, action: action) {
            Text(label).font(font).underline(underline).strikethrough(strikethrough).frame(width: 32, height: 28)
        }
    }
    @ViewBuilder private func listStyleButton(_ style: ParagraphStyle, icon: String, help: String) -> some View {
        togglePill(active: state.paragraphStyle == style, showBorder: false, help: help, action: { controller.send(.setParagraphStyle(style)) }) {
            Image(systemName: icon).font(.system(size: 12.5, weight: .medium)).frame(width: 32, height: 28)
        }
    }
    @ViewBuilder private func alignmentButton(_ alignment: ParagraphAlignment, icon: String) -> some View {
        togglePill(active: state.alignment == alignment, cornerRadius: 6, showBorder: false, help: alignment.localizedDisplayName, action: { controller.send(.setAlignment(alignment)) }) {
            Image(systemName: icon).font(.system(size: 11)).frame(width: 26, height: 26)
        }
    }
}

// MARK: - AddLinkSheet (⌘K URL or Internal Note Link Sheet)

public struct AddLinkSheet: View {
    public let availableNotes: [NoteSummary]; public let onInsertLink: (InlineLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""; @State private var selectedTab: LinkTargetTab = .note
    private enum LinkTargetTab: String, CaseIterable {
        case note = "Note", url = "Web URL"
        var localizedTitle: String { self == .note ? L10n.t("笔记", "Note") : L10n.t("网页链接", "Web URL") }
    }
    public init(availableNotes: [NoteSummary], onInsertLink: @escaping (InlineLink) -> Void) { self.availableNotes = availableNotes; self.onInsertLink = onInsertLink }
    private var matchingNotes: [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty ? availableNotes : availableNotes.filter { $0.title.lowercased().contains(q) || $0.folderName.lowercased().contains(q) }
    }
    private var normalizedURLString: String? {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return t.contains("://") ? t : ((t.contains(".") && !t.contains(" ")) ? "https://\(t)" : nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.t("添加链接", "Add Link")).font(.headline); Spacer()
                Picker("", selection: $selectedTab) { ForEach(LinkTargetTab.allCases, id: \.self) { Text($0.localizedTitle).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 170)
            }
            HStack(spacing: 8) {
                Image(systemName: selectedTab == .note ? "doc.text.magnifyingglass" : "globe").foregroundStyle(AexusTokens.secondaryInk)
                TextField(selectedTab == .note ? L10n.t("按标题搜索笔记…", "Search notes by title…") : "https://example.com", text: $query)
                    .textFieldStyle(.plain).onSubmit { submitPrimaryAction() }
            }
            .padding(9).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))

            if selectedTab == .note {
                if matchingNotes.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text").font(.title2).foregroundStyle(.tertiary)
                        Text(L10n.t("没有匹配的笔记", "No matching notes")).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    List(matchingNotes) { summary in
                        Button { onInsertLink(.note(noteId: summary.id, title: summary.title)); dismiss() } label: {
                            HStack {
                                Image(systemName: "doc.text").foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.title).font(.body.weight(.medium))
                                    Text(summary.folderName).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).aexusPointingHand()
                    }.listStyle(.inset).frame(minHeight: 180)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("输入网址（例如 https://apple.com）以插入可点击链接。", "Enter a web address (e.g. https://apple.com) to insert a clickable link.")).font(.caption).foregroundStyle(.secondary)
                    if let url = normalizedURLString { Label(url, systemImage: "link").font(.caption.monospaced()).foregroundStyle(Color.accentColor) }
                }.frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
            }

            HStack(spacing: 8) {
                Spacer()
                Button { dismiss() } label: {
                    Text(L10n.t("取消", "Cancel")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AexusTokens.primaryInk)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: true)).aexusPointingHand().keyboardShortcut(.cancelAction)
                if selectedTab == .url {
                    let canInsert = normalizedURLString != nil
                    Button { submitPrimaryAction() } label: {
                        Text(L10n.t("插入链接", "Insert Link")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(canInsert ? Color.white : AexusTokens.tertiaryInk)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).fill(canInsert ? Color.accentColor : AexusTokens.subtleControlFill))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm)).disabled(!canInsert).aexusPointingHand(canInsert).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(18).frame(width: 420)
    }

    private func submitPrimaryAction() {
        if selectedTab == .note, let first = matchingNotes.first { onInsertLink(.note(noteId: first.id, title: first.title)); dismiss() }
        else if selectedTab == .url, let url = normalizedURLString { onInsertLink(.url(url)); dismiss() }
    }
}
