import Foundation
import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Studio Layout & Right Pane Enums

public enum StudyStudioLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case readerOnly
    case split
    case boardOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .readerOnly: return "阅读"
        case .split: return "双栏精读"
        case .boardOnly: return "全屏脑图"
        }
    }

    public var systemImage: String {
        switch self {
        case .readerOnly: return "doc.richtext"
        case .split: return "rectangle.split.2x1"
        case .boardOnly: return "rectangle.3.group"
        }
    }
}

public enum StudyRightPaneMode: String, CaseIterable, Identifiable, Sendable {
    case outline
    case cardBoard
    case flashcardReview

    /// Cross-module convenience aliases used by AppState URI routing (`.flashcards`).
    public static var flashcards: StudyRightPaneMode { .flashcardReview }
    public static var review: StudyRightPaneMode { .flashcardReview }
    public static var board: StudyRightPaneMode { .cardBoard }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .outline: return "大纲树"
        case .cardBoard: return "卡片看板"
        case .flashcardReview: return "FSRS 闪卡"
        }
    }

    public var systemImage: String {
        switch self {
        case .outline: return "list.bullet.indent"
        case .cardBoard: return "square.grid.2x2"
        case .flashcardReview: return "rectangle.stack.badge.play"
        }
    }
}

public struct StudyExcerptFlyBurst: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let label: String
    public let colorHex: String

    public init(id: UUID = UUID(), label: String, colorHex: String) {
        self.id = id
        self.label = label
        self.colorHex = colorHex
    }
}

// MARK: - StudyStore (@MainActor Observable Coordinator for MarginNote Study Studio)

@MainActor
public final class StudyStore: ObservableObject {
    public let database: DatabaseManager?
    public let repository: StudyRepository?
    public let crossLinkRepository: CrossLinkRepository?
    public let storageRootURL: URL
    public let documentsDirectoryURL: URL
    public let snapshotsDirectoryURL: URL
    public let readerController = StudyReaderController()

    // MARK: Published State

    @Published public var documents: [StudyDocument] = []
    @Published public var selectedDocumentId: UUID? = nil
    @Published public var excerpts: [StudyExcerpt] = []
    @Published public var selectedExcerptId: UUID? = nil
    @Published public var multiSelectedExcerptIds: Set<UUID> = []
    @Published public var inkStrokes: [StudyInkStroke] = []
    @Published public var allFlashcards: [StudyFlashcard] = []

    @Published public var layoutMode: StudyStudioLayoutMode = .split
    @Published public var rightPaneMode: StudyRightPaneMode = .outline {
        didSet {
            if layoutMode == .readerOnly {
                layoutMode = .split
            }
        }
    }
    @Published public var splitLeftRatio: Double = 0.52
    @Published public var isInspectorVisible: Bool = false
    @Published public var isExportSheetPresented: Bool = false

    @Published public var activeColorFilter: String? = nil
    @Published public var activeTagFilter: String? = nil

    @Published public var pendingReaderJump: StudyReaderJumpRequest? = nil
    @Published public var recentExcerptFlyBurst: StudyExcerptFlyBurst? = nil
    @Published public var statusMessage: String? = nil

    // MARK: Cross-Module Integration Callbacks (Contract in 00_COLLABORATION_SPEC.md)

    public var onSendExcerptToNote: ((StudyExcerpt) -> Void)?
    public var onSendExcerptToMindMap: ((StudyDocument, [StudyExcerpt]) -> Void)?
    public var onOpenLinkedNote: ((UUID) -> Void)?
    public var onOpenLinkedMindMap: ((UUID) -> Void)?
    public var onActivateStudyCenter: (() -> Void)?

    private var hasBootstrapped: Bool = false
    private let scheduler = FSRSScheduler.standard

    public init(
        database: DatabaseManager? = nil,
        storageRootURL: URL? = nil,
        autoSeedSampleIfEmpty: Bool = true
    ) {
        self.database = database
        if let database {
            self.repository = StudyRepository(database: database)
            self.crossLinkRepository = CrossLinkRepository(database: database)
        } else {
            self.repository = nil
            self.crossLinkRepository = nil
        }

        let resolvedRoot = storageRootURL ?? AttachmentStore.defaultBaseURL()
            .appendingPathComponent("StudyLibrary", isDirectory: true)
        self.storageRootURL = resolvedRoot
        self.documentsDirectoryURL = resolvedRoot.appendingPathComponent("Documents", isDirectory: true)
        self.snapshotsDirectoryURL = resolvedRoot.appendingPathComponent("Snapshots", isDirectory: true)
        self.shouldAutoSeedSample = autoSeedSampleIfEmpty

        try? FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: snapshotsDirectoryURL, withIntermediateDirectories: true)

        if let repo = self.repository {
            if let existingDocs = try? repo.fetchAllDocuments(), !existingDocs.isEmpty {
                self.documents = existingDocs
                self.selectedDocumentId = existingDocs.first?.id
            }
            if let existingCards = try? repo.fetchAllFlashcards(), !existingCards.isEmpty {
                self.allFlashcards = existingCards
            }
        }
    }

    private let shouldAutoSeedSample: Bool

    // MARK: - Computed Conveniences

    public var activeDocument: StudyDocument? {
        guard let selectedDocumentId else { return documents.first }
        return documents.first(where: { $0.id == selectedDocumentId }) ?? documents.first
    }

    public var selectedExcerpt: StudyExcerpt? {
        guard let selectedExcerptId else { return nil }
        return excerpts.first(where: { $0.id == selectedExcerptId })
    }

    public var activeDocumentFlashcards: [StudyFlashcard] {
        guard let docId = activeDocument?.id else { return allFlashcards }
        return allFlashcards.filter { $0.documentId == docId }
    }

    public var dueFlashcards: [StudyFlashcard] {
        let now = Date()
        return allFlashcards.filter { $0.dueAt <= now }
    }

    public var dueFlashcardCount: Int {
        dueFlashcards.count
    }

    public var activeDocumentDueFlashcardCount: Int {
        let now = Date()
        return activeDocumentFlashcards.filter { $0.dueAt <= now }.count
    }

    public var masteryBreakdown: FlashcardMasteryBreakdown {
        FlashcardMasteryBreakdown(cards: allFlashcards, asOf: Date())
    }

    public var availableTags: [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for ex in excerpts {
            for t in ex.tags {
                let lower = t.lowercased()
                if seen.insert(lower).inserted {
                    tags.append(t)
                }
            }
        }
        return tags.sorted()
    }

    /// Projected tree inputs for `StudyOutlineTreeView`, `StudyCardBoardView`, and `StudyExportSheet`.
    public var treeNodeInputs: [StudyTreeNodeInput] {
        let clozeByExcerptId: [UUID: String] = Dictionary(
            allFlashcards.compactMap { card in
                guard let eid = card.excerptId else { return nil }
                return (eid, card.clozeSource ?? card.front)
            },
            uniquingKeysWith: { first, _ in first }
        )

        return excerpts.map { ex in
            StudyTreeNodeInput(
                id: ex.id,
                parentId: ex.parentId,
                title: ex.cardTitle,
                quoteText: ex.quoteText,
                commentText: ex.commentText,
                pageIndex: ex.pageIndex,
                colorHex: ex.colorHex,
                tags: ex.tags,
                sortOrder: ex.sortOrder,
                isCollapsed: ex.isCollapsed,
                hasSnapshot: ex.kind == .rectSnapshot || (ex.snapshotImagePath?.isEmpty == false),
                snapshotImagePath: ex.snapshotImagePath,
                clozeSource: clozeByExcerptId[ex.id]
            )
        }
    }

    public var inspectorPayloadForSelectedExcerpt: StudyInspectorCardPayload? {
        guard let ex = selectedExcerpt else { return nil }
        let existingCloze = allFlashcards.first(where: { $0.excerptId == ex.id })?.clozeSource
        return StudyInspectorCardPayload(
            id: ex.id,
            pageIndex: ex.pageIndex,
            title: ex.cardTitle,
            quoteText: ex.quoteText,
            commentText: ex.commentText,
            colorHex: ex.colorHex,
            tags: ex.tags,
            snapshotImagePath: ex.snapshotImagePath,
            clozeSource: existingCloze,
            linkedNoteId: ex.linkedNoteId,
            linkedMindMapNodeId: ex.linkedMindmapNodeId?.uuidString
        )
    }

    public var flashcardExportItemsForActiveDocument: [StudyFlashcardExportItem] {
        let pageByExcerpt = Dictionary(uniqueKeysWithValues: excerpts.map { ($0.id, $0.pageIndex) })
        let tagsByExcerpt = Dictionary(uniqueKeysWithValues: excerpts.map { ($0.id, $0.tags) })
        return activeDocumentFlashcards.map { card in
            StudyFlashcardExportItem(
                front: card.front,
                back: card.back,
                clozeSource: card.clozeSource,
                pageIndex: card.excerptId.flatMap { pageByExcerpt[$0] },
                tags: card.excerptId.flatMap { tagsByExcerpt[$0] } ?? []
            )
        }
    }

    // MARK: - Bootstrap & Reload

    public func bootstrapIfNeeded() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        reloadAll()
        if documents.isEmpty && shouldAutoSeedSample {
            _ = createSampleStudyDocument()
        }
    }

    public func reloadAll() {
        guard let repository else { return }
        do {
            let fetchedDocs = try repository.fetchAllDocuments()
            documents = fetchedDocs
            if selectedDocumentId == nil || !fetchedDocs.contains(where: { $0.id == selectedDocumentId }) {
                selectedDocumentId = fetchedDocs.first?.id
            }
            allFlashcards = try repository.fetchAllFlashcards()
            reloadActiveDocumentDetails()
        } catch {
            postStatus("加载精读书架失败：\(error.localizedDescription)")
        }
    }

    public func reloadActiveDocumentDetails() {
        guard let repository, let doc = activeDocument else {
            excerpts = []
            inkStrokes = []
            return
        }
        do {
            excerpts = try repository.fetchExcerpts(documentId: doc.id)
            inkStrokes = try repository.fetchInkStrokes(documentId: doc.id)
            if let sel = selectedExcerptId, !excerpts.contains(where: { $0.id == sel }) {
                selectedExcerptId = nil
                isInspectorVisible = false
            }
        } catch {
            postStatus("读取文献批注失败：\(error.localizedDescription)")
        }
    }

    public func reloadFlashcards() {
        guard let repository else { return }
        if let cards = try? repository.fetchAllFlashcards() {
            allFlashcards = cards
        }
    }

    public func selectDocument(_ id: UUID?) {
        guard selectedDocumentId != id else {
            onActivateStudyCenter?()
            return
        }
        selectedDocumentId = id
        selectedExcerptId = nil
        multiSelectedExcerptIds.removeAll()
        reloadActiveDocumentDetails()
        if let doc = activeDocument {
            readerController.goToPage(doc.currentPage)
        }
        onActivateStudyCenter?()
    }

    // MARK: - Document Import, Sample Generation & CRUD

    public func importDocumentPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var allowed: [UTType] = [.pdf, .epub, .plainText]
        if let md = UTType(filenameExtension: "md") { allowed.append(md) }
        if let markdown = UTType(filenameExtension: "markdown") { allowed.append(markdown) }
        panel.allowedContentTypes = allowed
        panel.prompt = "导入精读文献"

        guard panel.runModal() == .OK else { return }
        var lastCreated: StudyDocument?
        for url in panel.urls {
            if let doc = try? importDocument(from: url, copyToLibrary: true) {
                lastCreated = doc
            }
        }
        if let lastCreated {
            selectDocument(lastCreated.id)
            postStatus("已导入文献《\(lastCreated.title)》")
        }
    }

    @discardableResult
    public func importDocument(from sourceURL: URL, copyToLibrary: Bool = true) throws -> StudyDocument {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let format = StudyDocumentFormat.infer(from: sourceURL)
        let destinationURL: URL
        if copyToLibrary {
            try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
            let ext = sourceURL.pathExtension.isEmpty ? "pdf" : sourceURL.pathExtension
            let cleanStem = StudyExportFormatter.sanitizeFileName(sourceURL.deletingPathExtension().lastPathComponent)
            let uniqueName = "\(cleanStem)-\(UUID().uuidString.prefix(6)).\(ext)"
            let dst = documentsDirectoryURL.appendingPathComponent(uniqueName)
            if FileManager.default.fileExists(atPath: dst.path) {
                try FileManager.default.removeItem(at: dst)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dst)
            destinationURL = dst
        } else {
            destinationURL = sourceURL
        }

        let pageCount = Self.measurePageCount(for: destinationURL, format: format)
        let rawTitle = sourceURL.deletingPathExtension().lastPathComponent

        if let repository {
            let saved = try repository.createDocument(
                title: rawTitle,
                filePath: destinationURL.path,
                format: format,
                pageCount: pageCount,
                paperTone: .paper
            )
            documents = try repository.fetchAllDocuments()
            selectedDocumentId = saved.id
            reloadActiveDocumentDetails()
            return saved
        } else {
            let transient = StudyDocument(
                title: rawTitle,
                filePath: destinationURL.path,
                format: format,
                pageCount: pageCount
            )
            documents.insert(transient, at: 0)
            selectedDocumentId = transient.id
            return transient
        }
    }

    @discardableResult
    public func createBlankMarkdownStudyDoc(title: String = "未命名精读文稿") -> StudyDocument? {
        do {
            try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
            let fileURL = documentsDirectoryURL.appendingPathComponent("StudyNote-\(UUID().uuidString.prefix(8)).md")
            let template = """
            # \(title)

            ## 1. 核心问题与背景
            在此输入或粘贴需要深度研读的学术段落、技术规范或读书摘抄，使用阅读器划词即可创建右侧大纲摘录卡片与 FSRS 挖空闪卡。

            ## 2. 关键机制与论据
            - 支持多色荧光高亮、下划线与边框批注
            - 支持右侧大纲树无限层级缩进重组与一键导出 Anki 制卡包
            """
            try template.write(to: fileURL, atomically: true, encoding: .utf8)
            let created = try importDocument(from: fileURL, copyToLibrary: false)
            selectDocument(created.id)
            return created
        } catch {
            postStatus("创建精读文稿失败：\(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    public func createSampleStudyDocument() -> StudyDocument? {
        do {
            try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
            let pdfURL = documentsDirectoryURL.appendingPathComponent(StudySamplePDFGenerator.sampleFileName)
            let seeds = try StudySamplePDFGenerator.writeSamplePDF(to: pdfURL)

            let doc: StudyDocument
            if let repository {
                doc = try repository.createDocument(
                    title: StudySamplePDFGenerator.sampleDocumentTitle,
                    filePath: pdfURL.path,
                    format: .pdf,
                    pageCount: 4,
                    paperTone: .paper,
                    metadata: StudyDocumentMetadata(
                        author: "Aexus Research Lab",
                        summary: "涵盖双通道工作记忆、归一化几何锚点与 FSRS v5 记忆动力学公式的交互式示例文献。",
                        tags: ["FSRS", "Cognitive-Science", "MarginNote"]
                    )
                )

                var lastRootId: UUID? = nil
                var createdExcerpts: [StudyExcerpt] = []
                for (idx, seed) in seeds.enumerated() {
                    let parentId = seed.isChildOfPreviousRoot ? lastRootId : nil
                    let rect = StudyNormalizedRect(
                        x: Double(seed.normalizedRect.origin.x),
                        y: Double(seed.normalizedRect.origin.y),
                        width: Double(seed.normalizedRect.size.width),
                        height: Double(seed.normalizedRect.size.height)
                    )
                    let excerpt = StudyExcerpt(
                        documentId: doc.id,
                        parentId: parentId,
                        kind: .text,
                        pageIndex: seed.pageIndex,
                        rect: rect,
                        quoteText: seed.quoteText,
                        cardTitle: seed.title,
                        commentText: seed.commentText,
                        colorHex: seed.colorHex,
                        tags: seed.tags,
                        sortOrder: idx
                    )
                    let savedEx = try repository.createExcerpt(excerpt)
                    createdExcerpts.append(savedEx)
                    if !seed.isChildOfPreviousRoot {
                        lastRootId = savedEx.id
                    }

                    if let cloze = seed.clozeSource, !cloze.isEmpty {
                        let cards = ClozeParser.expandToFlashcards(
                            text: cloze,
                            extraBack: "\(seed.commentText)\n(\(savedEx.pageBadgeText))",
                            documentId: doc.id,
                            excerptId: savedEx.id,
                            deckName: doc.title
                        )
                        try repository.saveFlashcardsBatch(cards, preserveUpdatedAt: true)
                    }
                }

                documents = try repository.fetchAllDocuments()
                selectedDocumentId = doc.id
                excerpts = createdExcerpts
                allFlashcards = try repository.fetchAllFlashcards()
            } else {
                doc = StudyDocument(
                    title: StudySamplePDFGenerator.sampleDocumentTitle,
                    filePath: pdfURL.path,
                    format: .pdf,
                    pageCount: 4
                )
                documents = [doc]
                selectedDocumentId = doc.id
            }
            return doc
        } catch {
            postStatus("生成示例精读文献失败：\(error.localizedDescription)")
            return nil
        }
    }

    public func renameDocument(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var doc = documents.first(where: { $0.id == id }) else { return }
        doc.title = trimmed
        if let repository, let saved = try? repository.saveDocument(doc) {
            if let idx = documents.firstIndex(where: { $0.id == id }) {
                documents[idx] = saved
            }
        } else if let idx = documents.firstIndex(where: { $0.id == id }) {
            documents[idx] = doc
        }
    }

    public func deleteDocument(id: UUID) {
        try? repository?.deleteDocument(id: id)
        documents.removeAll { $0.id == id }
        if selectedDocumentId == id {
            selectedDocumentId = documents.first?.id
        }
        reloadFlashcards()
        reloadActiveDocumentDetails()
    }

    public func updateReadingPosition(currentPage: Int, progress: Double) {
        guard var doc = activeDocument else { return }
        let clampedPage = max(0, min(max(0, doc.pageCount - 1), currentPage))
        let clampedProgress = min(1.0, max(0.0, progress.isFinite ? progress : 0.0))
        guard doc.currentPage != clampedPage || abs(doc.readingProgress - clampedProgress) > 0.005 else { return }

        doc.currentPage = clampedPage
        doc.readingProgress = clampedProgress
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        }
        try? repository?.updateReadingPosition(
            documentId: doc.id,
            currentPage: clampedPage,
            readingProgress: clampedProgress
        )
    }

    public func updatePaperTone(_ tone: StudyPaperTone) {
        guard var doc = activeDocument, doc.paperTone != tone else { return }
        doc.paperTone = tone
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        }
        try? repository?.updateReadingPosition(
            documentId: doc.id,
            currentPage: doc.currentPage,
            readingProgress: doc.readingProgress,
            paperTone: tone
        )
    }

    // MARK: - Excerpt & Outline Tree Operations

    public func handleReaderExcerptDraft(_ draft: StudyExcerptDraft) {
        guard let doc = activeDocument else { return }

        var resolvedSnapshotPath = draft.snapshotImagePath
        if resolvedSnapshotPath == nil, let pngData = draft.snapshotPNGData {
            resolvedSnapshotPath = StudyPDFCoordinateMapper.saveSnapshotPNG(
                pngData,
                documentId: doc.id,
                pageIndex: draft.pageIndex,
                in: snapshotsDirectoryURL
            )
        }

        let parentId = draft.parentExcerptId ?? selectedExcerptId
        let autoTitle = draft.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? StudyReaderClozeHelper.conciseCardTitle(from: draft.quoteText)
            : draft.cardTitle

        let newExcerpt = StudyExcerpt(
            documentId: doc.id,
            parentId: parentId,
            kind: draft.kind,
            pageIndex: draft.pageIndex,
            rect: draft.rect,
            chapterId: draft.chapterId,
            quoteText: draft.quoteText,
            cardTitle: autoTitle,
            commentText: draft.commentText,
            colorHex: draft.colorHex,
            tags: draft.tags,
            snapshotImagePath: resolvedSnapshotPath
        )

        if let repository, let saved = try? repository.createExcerpt(newExcerpt) {
            excerpts = (try? repository.fetchExcerpts(documentId: doc.id)) ?? (excerpts + [saved])
            selectedExcerptId = saved.id

            if draft.createClozeFlashcard {
                let clozeText = draft.clozeSourceText ?? ClozeParser.autoCloze(from: saved.quoteText.isEmpty ? saved.displayTitle : saved.quoteText)
                generateClozeFlashcard(for: saved.id, clozeSource: clozeText)
            }

            triggerFlyBurst(label: saved.displayTitle, colorHex: saved.colorHex)
        } else {
            excerpts.append(newExcerpt)
            selectedExcerptId = newExcerpt.id
            triggerFlyBurst(label: newExcerpt.displayTitle, colorHex: newExcerpt.colorHex)
        }
    }

    @discardableResult
    public func createFreeExcerptCard(parentId: UUID? = nil, title: String = "新建精读卡片") -> StudyExcerpt? {
        guard let doc = activeDocument else { return nil }
        let pageIdx = readerController.currentPageIndex
        let item = StudyExcerpt(
            documentId: doc.id,
            parentId: parentId,
            kind: .noteCard,
            pageIndex: pageIdx,
            cardTitle: title,
            colorHex: readerController.activeHighlightColorHex
        )
        if let repository, let saved = try? repository.createExcerpt(item) {
            excerpts = (try? repository.fetchExcerpts(documentId: doc.id)) ?? (excerpts + [saved])
            selectedExcerptId = saved.id
            isInspectorVisible = true
            return saved
        } else {
            excerpts.append(item)
            selectedExcerptId = item.id
            isInspectorVisible = true
            return item
        }
    }

    public func applyInspectorPayload(_ payload: StudyInspectorCardPayload) {
        guard var target = excerpts.first(where: { $0.id == payload.id }) else { return }
        target.cardTitle = payload.title
        target.quoteText = payload.quoteText
        target.commentText = payload.commentText
        target.colorHex = StudyHighlightPalette.normalizedHex(payload.colorHex)
        target.tags = StudyExcerpt.normalizeTags(payload.tags)

        if let repository, let saved = try? repository.saveExcerpt(target) {
            if let idx = excerpts.firstIndex(where: { $0.id == saved.id }) {
                excerpts[idx] = saved
            }
        } else if let idx = excerpts.firstIndex(where: { $0.id == target.id }) {
            excerpts[idx] = target
        }
    }

    public func renameExcerpt(id: UUID, newTitle: String) {
        guard var target = excerpts.first(where: { $0.id == id }) else { return }
        target.cardTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if let repository, let saved = try? repository.saveExcerpt(target) {
            if let idx = excerpts.firstIndex(where: { $0.id == id }) {
                excerpts[idx] = saved
            }
        } else if let idx = excerpts.firstIndex(where: { $0.id == id }) {
            excerpts[idx] = target
        }
    }

    public func changeExcerptColor(id: UUID, colorHex: String) {
        guard var target = excerpts.first(where: { $0.id == id }) else { return }
        target.colorHex = StudyHighlightPalette.normalizedHex(colorHex)
        if let repository, let saved = try? repository.saveExcerpt(target) {
            if let idx = excerpts.firstIndex(where: { $0.id == id }) {
                excerpts[idx] = saved
            }
        } else if let idx = excerpts.firstIndex(where: { $0.id == id }) {
            excerpts[idx] = target
        }
    }

    public func toggleExcerptCollapse(id: UUID) {
        guard var target = excerpts.first(where: { $0.id == id }) else { return }
        target.isCollapsed.toggle()
        if let repository, let saved = try? repository.saveExcerpt(target, preserveUpdatedAt: true) {
            if let idx = excerpts.firstIndex(where: { $0.id == id }) {
                excerpts[idx] = saved
            }
        } else if let idx = excerpts.firstIndex(where: { $0.id == id }) {
            excerpts[idx] = target
        }
    }

    public func reparentExcerpt(draggedId: UUID, newParentId: UUID?, insertIndex: Int? = nil) {
        guard draggedId != newParentId else { return }
        if let repository {
            if let updated = try? repository.reparentExcerpt(id: draggedId, newParentId: newParentId, insertIndex: insertIndex) {
                excerpts = updated
            }
        } else if let idx = excerpts.firstIndex(where: { $0.id == draggedId }) {
            excerpts[idx].parentId = newParentId
        }
    }

    public func indentExcerpt(id: UUID) {
        let rows = StudyOutlineTreeEngine.buildFlatOutline(nodes: treeNodeInputs)
        guard let rowIdx = rows.firstIndex(where: { $0.id == id }),
              rows[rowIdx].siblingIndex > 0 else { return }
        let currentRow = rows[rowIdx]
        let siblings = rows.filter { $0.resolvedParentId == currentRow.resolvedParentId && $0.depth == currentRow.depth }
        guard currentRow.siblingIndex - 1 >= 0,
              currentRow.siblingIndex - 1 < siblings.count else { return }
        let prevSiblingId = siblings[currentRow.siblingIndex - 1].id
        reparentExcerpt(draggedId: id, newParentId: prevSiblingId)
    }

    public func outdentExcerpt(id: UUID) {
        guard let current = excerpts.first(where: { $0.id == id }),
              let parentId = current.parentId,
              let parent = excerpts.first(where: { $0.id == parentId }) else { return }
        let grandParentId = parent.parentId
        let grandSiblings = excerpts
            .filter { $0.parentId == grandParentId }
            .sorted { $0.sortOrder < $1.sortOrder }
        let parentPos = grandSiblings.firstIndex(where: { $0.id == parent.id }) ?? grandSiblings.count
        reparentExcerpt(draggedId: id, newParentId: grandParentId, insertIndex: parentPos + 1)
    }

    public func moveExcerptSibling(id: UUID, delta: Int) {
        guard let current = excerpts.first(where: { $0.id == id }) else { return }
        let siblings = excerpts
            .filter { $0.parentId == current.parentId }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard let curIndex = siblings.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = curIndex + delta
        guard targetIndex >= 0 && targetIndex < siblings.count else { return }
        reparentExcerpt(draggedId: id, newParentId: current.parentId, insertIndex: targetIndex)
    }

    public func mergeExcerpts(ids: [UUID]) {
        guard ids.count >= 2, let primaryId = ids.first else { return }
        let rest = Array(ids.dropFirst())
        if let repository, let merged = try? repository.mergeExcerpts(primaryId: primaryId, secondaryIds: rest) {
            reloadActiveDocumentDetails()
            reloadFlashcards()
            selectedExcerptId = merged.id
            postStatus("已合并 \(ids.count) 张精读卡片")
        }
    }

    public func importMarkdownOutline(_ markdown: String, parentId: UUID?) {
        guard let doc = activeDocument else { return }
        let parsed = StudyMarkdownOutlineImporter.parse(markdown)
        guard !parsed.isEmpty else { return }

        var idByTempIndex: [Int: UUID] = [:]
        var batch: [StudyExcerpt] = []
        let pageIdx = readerController.currentPageIndex

        for entry in parsed {
            let newId = UUID()
            idByTempIndex[entry.tempIndex] = newId
            let resolvedParent = entry.parentTempIndex.flatMap { idByTempIndex[$0] } ?? parentId
            batch.append(
                StudyExcerpt(
                    id: newId,
                    documentId: doc.id,
                    parentId: resolvedParent,
                    kind: entry.quoteText.isEmpty ? .noteCard : .text,
                    pageIndex: pageIdx,
                    quoteText: entry.quoteText,
                    cardTitle: entry.title,
                    commentText: entry.commentText,
                    colorHex: StudyHighlightPalette.swatches[entry.tempIndex % StudyHighlightPalette.swatches.count].hex,
                    tags: entry.tags,
                    sortOrder: excerpts.count + entry.tempIndex
                )
            )
        }

        if let repository {
            try? repository.saveExcerptsBatch(batch)
            reloadActiveDocumentDetails()
        } else {
            excerpts.append(contentsOf: batch)
        }
        postStatus("已批量生成 \(batch.count) 个大纲分支卡片")
    }

    public func deleteExcerpt(id: UUID, deleteSubtree: Bool = false) {
        try? repository?.deleteExcerpt(id: id, deleteSubtree: deleteSubtree)
        if selectedExcerptId == id {
            selectedExcerptId = nil
            isInspectorVisible = false
        }
        multiSelectedExcerptIds.remove(id)
        if repository != nil {
            reloadActiveDocumentDetails()
            reloadFlashcards()
        } else {
            excerpts.removeAll { $0.id == id }
        }
    }

    // MARK: - Reader Jump & Spotlight Coordination

    public func jumpToExcerpt(id: UUID) {
        guard let excerpt = excerpts.first(where: { $0.id == id }) else {
            // Might belong to another document when jumping from global FSRS review
            if let repository, let crossExcerpt = try? repository.fetchExcerpt(id: id) {
                if selectedDocumentId != crossExcerpt.documentId {
                    selectDocument(crossExcerpt.documentId)
                }
                jumpToExcerpt(crossExcerpt)
            }
            return
        }
        jumpToExcerpt(excerpt)
    }

    public func jumpToExcerpt(_ excerpt: StudyExcerpt) {
        if layoutMode == .boardOnly {
            layoutMode = .split
        }
        selectedExcerptId = excerpt.id
        scrollToPageAndHighlight(
            pageIndex: excerpt.pageIndex,
            rect: excerpt.rect,
            chapterId: excerpt.chapterId,
            quoteText: excerpt.quoteText,
            excerptId: excerpt.id
        )
    }

    public func scrollToPageAndHighlight(
        pageIndex: Int,
        rect: StudyNormalizedRect?,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil
    ) {
        let req = StudyReaderJumpRequest(
            pageIndex: pageIndex,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            excerptId: excerptId
        )
        pendingReaderJump = req
        readerController.scrollToPageAndHighlight(
            pageIndex: pageIndex,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            excerptId: excerptId
        )
    }

    // MARK: - Ink Annotations Persistence

    public func addInkStroke(_ stroke: StudyInkStroke) {
        guard let doc = activeDocument else { return }
        var normalized = stroke
        normalized.documentId = doc.id
        inkStrokes.append(normalized)
        _ = try? repository?.saveInkStroke(normalized)
    }

    public func deleteInkStroke(id: UUID) {
        inkStrokes.removeAll { $0.id == id }
        try? repository?.deleteInkStroke(id: id)
    }

    public func clearPageInkStrokes(pageIndex: Int) {
        guard let doc = activeDocument else { return }
        inkStrokes.removeAll { $0.pageIndex == pageIndex }
        try? repository?.clearInkStrokes(documentId: doc.id, pageIndex: pageIndex)
    }

    // MARK: - FSRS Spaced Repetition Flashcard Coordination

    public func generateClozeFlashcard(for excerptId: UUID, clozeSource: String? = nil) {
        guard let excerpt = excerpts.first(where: { $0.id == excerptId }) else { return }
        let deckName = activeDocument?.title ?? "Default"
        let effectiveSource = clozeSource?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let generated: [StudyFlashcard]
        if !effectiveSource.isEmpty {
            let extra = [excerpt.commentText, "(\(excerpt.pageBadgeText))"]
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
            generated = ClozeParser.expandToFlashcards(
                text: effectiveSource,
                extraBack: extra,
                documentId: excerpt.documentId,
                excerptId: excerpt.id,
                deckName: deckName
            )
        } else {
            generated = ClozeParser.makeFlashcards(from: excerpt, deckName: deckName, autoClozePlainExcerpts: true)
        }

        guard !generated.isEmpty else { return }
        if let repository {
            let existing = (try? repository.fetchFlashcards(excerptId: excerpt.id)) ?? []
            for old in existing {
                try? repository.deleteFlashcard(id: old.id)
            }
            try? repository.saveFlashcardsBatch(generated, preserveUpdatedAt: true)
            reloadFlashcards()
        } else {
            allFlashcards.removeAll { $0.excerptId == excerpt.id }
            allFlashcards.append(contentsOf: generated)
        }
        postStatus("已生成 \(generated.count) 张 FSRS 间隔复习闪卡")
    }

    @discardableResult
    public func batchGenerateFlashcardsForActiveDocument() -> Int {
        guard let repository, let doc = activeDocument else { return 0 }
        let created = (try? repository.generateFlashcardsFromExcerpts(
            excerpts,
            deckName: doc.title,
            autoClozePlainExcerpts: true,
            regenerateExisting: false
        )) ?? []
        reloadFlashcards()
        postStatus(created.isEmpty ? "当前文献摘录已全部制卡" : "已从文献摘录批量生成 \(created.count) 张闪卡")
        return created.count
    }

    public func gradeFlashcard(cardId: UUID, rating: FlashcardRating) {
        guard let card = allFlashcards.first(where: { $0.id == cardId }) else { return }
        if let repository, let result = try? repository.recordFlashcardReview(card: card, rating: rating, scheduler: scheduler) {
            if let idx = allFlashcards.firstIndex(where: { $0.id == cardId }) {
                allFlashcards[idx] = result.card
            }
        } else {
            let next = scheduler.schedule(card: card, rating: rating)
            if let idx = allFlashcards.firstIndex(where: { $0.id == cardId }) {
                allFlashcards[idx] = next
            }
        }
    }

    // MARK: - Cross-Module Bridges (Notes & MindMap)

    public func sendExcerptToNote(id: UUID) {
        guard let excerpt = excerpts.first(where: { $0.id == id }) else { return }
        onSendExcerptToNote?(excerpt)
        postStatus("已将摘录卡片发送至 Apple Notes")
    }

    public func sendSubtreeToMindMap(rootExcerptId: UUID? = nil) {
        guard let doc = activeDocument else { return }
        let subset: [StudyExcerpt]
        if let rootExcerptId {
            let ids = StudyRepository.collectSubtreeIds(rootId: rootExcerptId, excerpts: excerpts)
            subset = excerpts.filter { ids.contains($0.id) }
        } else {
            subset = excerpts
        }
        guard !subset.isEmpty else {
            postStatus("当前文献尚无摘录卡片可推送")
            return
        }
        onSendExcerptToMindMap?(doc, subset)
        postStatus("已推送 \(subset.count) 张精读卡片至 XMind 思维导图")
    }

    public func bindExcerptToNote(excerptId: UUID, noteId: UUID) {
        guard var excerpt = excerpts.first(where: { $0.id == excerptId }) else { return }
        excerpt.linkedNoteId = noteId
        if let repository, let saved = try? repository.saveExcerpt(excerpt) {
            if let idx = excerpts.firstIndex(where: { $0.id == excerptId }) {
                excerpts[idx] = saved
            }
        }
        _ = try? crossLinkRepository?.createLink(
            EntityCrossLink(
                source: CrossLinkEndpoint(kind: .studyExcerpt, id: excerptId),
                target: CrossLinkEndpoint(kind: .note, id: noteId),
                relation: .derivedFrom
            )
        )
    }

    public func bindDocumentToMindMap(documentId: UUID, mindMapId: UUID) {
        guard var doc = documents.first(where: { $0.id == documentId }) else { return }
        doc.linkedMindmapId = mindMapId
        if let repository, let saved = try? repository.saveDocument(doc) {
            if let idx = documents.firstIndex(where: { $0.id == documentId }) {
                documents[idx] = saved
            }
        }
        _ = try? crossLinkRepository?.createLink(
            EntityCrossLink(
                source: CrossLinkEndpoint(kind: .studyDocument, id: documentId),
                target: CrossLinkEndpoint(kind: .mindMap, id: mindMapId),
                relation: .compiledTo
            )
        )
    }

    // MARK: - Helpers

    private func triggerFlyBurst(label: String, colorHex: String) {
        let burst = StudyExcerptFlyBurst(label: String(label.prefix(28)), colorHex: colorHex)
        withAnimation(StudyDesignTokens.cardFlySpring) {
            recentExcerptFlyBurst = burst
        }
        let burstId = burst.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            guard let self, self.recentExcerptFlyBurst?.id == burstId else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.recentExcerptFlyBurst = nil
            }
        }
    }

    private func postStatus(_ text: String) {
        statusMessage = text
        let copy = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.statusMessage == copy {
                self?.statusMessage = nil
            }
        }
    }

    private static func measurePageCount(for url: URL, format: StudyDocumentFormat) -> Int {
        switch format {
        case .pdf:
            return max(1, PDFDocument(url: url)?.pageCount ?? 1)
        case .epub, .markdown, .text:
            if let content = try? String(contentsOf: url, encoding: .utf8) {
                let headings = content.components(separatedBy: .newlines).filter { $0.hasPrefix("#") }.count
                return max(1, headings)
            }
            return 1
        }
    }
}
