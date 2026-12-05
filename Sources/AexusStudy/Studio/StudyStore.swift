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
        case .readerOnly: return L10n.t("阅读", "Read")
        case .split: return L10n.t("双栏", "Split")
        case .boardOnly: return L10n.t("思维导图", "Mind Map")
        }
    }

    public var systemImage: String {
        switch self {
        case .readerOnly: return "doc.text"
        case .split: return "rectangle.split.2x1"
        case .boardOnly: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public enum StudyRightPaneMode: String, CaseIterable, Identifiable, Sendable {
    case outline
    case cardBoard
    case flashcardReview

    /// Cross-module convenience aliases preserved for AppState URI routing compatibility.
    public static var flashcards: StudyRightPaneMode { .flashcardReview }
    public static var review: StudyRightPaneMode { .flashcardReview }
    public static var board: StudyRightPaneMode { .cardBoard }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .outline: return L10n.t("大纲", "Outline")
        case .cardBoard: return L10n.t("思维导图", "Mind Map")
        case .flashcardReview: return L10n.t("复习", "Review")
        }
    }

    public var systemImage: String {
        switch self {
        case .outline: return "list.bullet.indent"
        case .cardBoard: return "point.3.connected.trianglepath.dotted"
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

// MARK: - StudyStore (@MainActor Observable Coordinator for Super Reader & Mind Map Studio)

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
    @Published public var excerpts: [StudyExcerpt] = [] {
        didSet {
            rebuildDerivedExcerptCaches()
        }
    }
    @Published public var selectedExcerptId: UUID? = nil
    @Published public var multiSelectedExcerptIds: Set<UUID> = []
    @Published public var inkStrokes: [StudyInkStroke] = [] {
        didSet {
            inkStrokesByPage = Dictionary(grouping: inkStrokes, by: \.pageIndex)
        }
    }
    @Published public var allFlashcards: [StudyFlashcard] = [] {
        didSet {
            rebuildTreeNodeInputs()
        }
    }
    @Published public var linkedFlashcardId: UUID?

    public private(set) var treeNodeInputs: [StudyTreeNodeInput] = []
    public private(set) var excerptsByPage: [Int: [StudyExcerpt]] = [:]
    public private(set) var inkStrokesByPage: [Int: [StudyInkStroke]] = [:]

    @Published public var layoutMode: StudyStudioLayoutMode = .split
    @Published public var rightPaneMode: StudyRightPaneMode = .cardBoard
    @Published public var compactShowsReader = true
    @Published public var reviewScopeAllDocuments = false
    @Published public var splitLeftRatio: Double = 0.52
    @Published public var boardZoomScale: CGFloat = 1.0
    @Published public var isInspectorVisible: Bool = false
    @Published public var isExportSheetPresented: Bool = false
    @Published public var isWebImportSheetPresented: Bool = false
    @Published public var isImportingWebDocument: Bool = false

    @Published public var activeColorFilter: String? = nil
    @Published public var activeTagFilter: String? = nil

    @Published public var pendingReaderJump: StudyReaderJumpRequest? = nil
    @Published public var recentExcerptFlyBurst: StudyExcerptFlyBurst? = nil
    @Published public var statusMessage: String? = nil

    // MARK: Cross-Module Integration Callbacks

    public var onSendExcerptToNote: ((StudyExcerpt) -> Void)?
    public var onSendExcerptToMindMap: ((StudyDocument, UUID?) -> Void)?
    public var onOpenLinkedNote: ((UUID) -> Void)?
    public var onOpenLinkedMindMap: ((UUID) -> Void)?
    public var onOpenLinkedMindMapNode: ((UUID, UUID) -> Void)?
    public var onActivateStudyCenter: (() -> Void)?

    private struct PendingExcerptSave {
        let token: UUID
        let task: Task<Void, Never>
        let excerpt: StudyExcerpt
        let preserveUpdatedAt: Bool
    }

    private var hasBootstrapped: Bool = false
    private let scheduler = FSRSScheduler.standard
    private var pendingPositionSaveWorkItem: DispatchWorkItem? = nil
    private var pendingExcerptSaves: [UUID: PendingExcerptSave] = [:]
    private let shouldAutoSeedSample: Bool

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
    }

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
        let now = Date()
        var count = 0
        for card in allFlashcards where card.dueAt <= now { count += 1 }
        return count
    }

    public var activeDocumentDueFlashcardCount: Int {
        let now = Date()
        let docId = activeDocument?.id
        var count = 0
        for card in allFlashcards where (docId == nil || card.documentId == docId) && card.dueAt <= now {
            count += 1
        }
        return count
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
                if seen.insert(lower).inserted { tags.append(t) }
            }
        }
        return tags.sorted()
    }

    private func rebuildDerivedExcerptCaches() {
        excerptsByPage = Dictionary(grouping: excerpts, by: \.pageIndex)
        rebuildTreeNodeInputs()
    }

    private func rebuildTreeNodeInputs() {
        guard !excerpts.isEmpty else {
            treeNodeInputs = []
            return
        }
        treeNodeInputs = excerpts.map { ex in
            StudyTreeNodeInput(excerpt: ex, clozeSource: nil)
        }
    }

    public var inspectorPayloadForSelectedExcerpt: StudyInspectorCardPayload? {
        guard let ex = selectedExcerpt else { return nil }
        return StudyInspectorCardPayload(
            id: ex.id,
            pageIndex: ex.pageIndex,
            title: ex.cardTitle,
            quoteText: ex.quoteText,
            commentText: ex.commentText,
            colorHex: ex.colorHex,
            tags: ex.tags,
            snapshotImagePath: ex.snapshotImagePath,
            clozeSource: nil,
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
        try? FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: snapshotsDirectoryURL, withIntermediateDirectories: true)
        reloadAll()
        if documents.isEmpty && shouldAutoSeedSample {
            _ = createSampleStudyDocument()
        }
    }

    public func reloadAll() {
        flushPendingExcerptSaves()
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
            postStatus(L10n.t("加载阅读库失败：\(error.localizedDescription)", "Failed to load library: \(error.localizedDescription)"))
        }
    }

    public func reloadActiveDocumentDetails() {
        guard let repository, let doc = activeDocument else {
            excerpts = []
            inkStrokes = []
            return
        }
        do {
            refreshBookmarks(documentId: doc.id)
            excerpts = try repository.fetchExcerpts(documentId: doc.id)
            inkStrokes = try repository.fetchInkStrokes(documentId: doc.id)
            if let sel = selectedExcerptId, !excerpts.contains(where: { $0.id == sel }) {
                selectedExcerptId = nil
                isInspectorVisible = false
            }
        } catch {
            postStatus(L10n.t("读取批注失败：\(error.localizedDescription)", "Failed to load excerpts: \(error.localizedDescription)"))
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
        flushPendingExcerptSaves()
        selectedDocumentId = id
        selectedExcerptId = nil
        multiSelectedExcerptIds.removeAll()
        pendingReaderJump = nil
        isInspectorVisible = false
        activeColorFilter = nil
        activeTagFilter = nil
        reloadActiveDocumentDetails()
        onActivateStudyCenter?()
    }

    public func showReading() {
        rightPaneMode = .cardBoard
        if layoutMode == .boardOnly {
            layoutMode = .split
        }
        compactShowsReader = true
    }

    public func showExcerpts(_ mode: StudyRightPaneMode? = nil) {
        rightPaneMode = .cardBoard
        if layoutMode == .readerOnly {
            layoutMode = .split
        }
        compactShowsReader = false
    }

    public func showMindMapOnly() {
        rightPaneMode = .cardBoard
        layoutMode = .boardOnly
        compactShowsReader = false
    }

    public func presentWebImportSheet() {
        isWebImportSheetPresented = true
    }

    public func zoomInBoard() {
        boardZoomScale = min(2.0, round((boardZoomScale + 0.15) * 100) / 100)
    }

    public func zoomOutBoard() {
        boardZoomScale = max(0.20, round((boardZoomScale - 0.15) * 100) / 100)
    }

    public func resetBoardZoom() {
        boardZoomScale = 1.0
    }

    public func zoomIn() {
        if layoutMode == .boardOnly {
            zoomInBoard()
        } else {
            readerController.zoomIn()
        }
    }

    public func zoomOut() {
        if layoutMode == .boardOnly {
            zoomOutBoard()
        } else {
            readerController.zoomOut()
        }
    }

    public func resetZoom() {
        if layoutMode == .boardOnly {
            resetBoardZoom()
        } else {
            readerController.resetZoom()
        }
    }

    /// Retained for compatibility with legacy URI routing; focuses Reading + Mind Map cleanly.
    public func beginReview(allDocuments: Bool) {
        linkedFlashcardId = nil
        reviewScopeAllDocuments = allDocuments
        rightPaneMode = .cardBoard
        layoutMode = .split
    }

    // MARK: - Super Reader Multi-Format Import (Local Files, Web URL, Raw HTML, Blank Mind Map)

    public func importDocumentPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true

        var allowedTypes: [UTType] = [
            .pdf, .epub, .html, .plainText, .rtf, .rtfd,
            .image, .png, .jpeg, .tiff, .gif, .bmp, .json, .xml, .sourceCode
        ]
        for ext in StudyDocumentFormat.allSupportedFileExtensions {
            if let ut = UTType(filenameExtension: ext), !allowedTypes.contains(ut) {
                allowedTypes.append(ut)
            }
        }
        panel.allowedContentTypes = allowedTypes
        panel.prompt = L10n.t("导入到阅读器", "Import to Reader")

        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }

        var lastCreated: StudyDocument?
        for url in urls {
            if let doc = try? importDocument(from: url, copyToLibrary: true) {
                lastCreated = doc
            }
        }
        if let lastCreated {
            selectDocument(lastCreated.id)
            postStatus(L10n.t("已导入《\(lastCreated.title)》", "Imported \"\(lastCreated.title)\""))
        }
    }

    /// Handles drag-and-drop of both local files and remote `http(s)://` web URLs.
    @discardableResult
    public func importDroppedURLs(_ urls: [URL]) -> Bool {
        var handled = false
        var localFiles: [URL] = []
        var webURLs: [URL] = []

        for url in urls {
            if url.isFileURL {
                localFiles.append(url)
            } else if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                webURLs.append(url)
            }
        }

        for fileURL in localFiles {
            if (try? importDocument(from: fileURL, copyToLibrary: true)) != nil {
                handled = true
            }
        }

        if !webURLs.isEmpty {
            handled = true
            for webURL in webURLs {
                Task { [weak self] in
                    guard let self else { return }
                    self.isImportingWebDocument = true
                    self.postStatus(L10n.t("正在抓取网页 \(webURL.host ?? "")…", "Fetching \(webURL.host ?? webURL.absoluteString)…"))
                    do {
                        let doc = try await self.importWebPage(urlString: webURL.absoluteString)
                        self.postStatus(L10n.t("已离线保存网页《\(doc.title)》", "Saved web page \"\(doc.title)\""))
                    } catch {
                        self.postStatus(L10n.t("导入网页失败：\(error.localizedDescription)", "Web import failed: \(error.localizedDescription)"))
                    }
                    self.isImportingWebDocument = false
                }
            }
        }

        return handled
    }

    @discardableResult
    public func importDocument(from sourceURL: URL, copyToLibrary: Bool = true) throws -> StudyDocument {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let format = StudyDocumentFormat.from(url: sourceURL)
        let ext = sourceURL.pathExtension.lowercased()
        let destinationURL: URL
        if copyToLibrary {
            try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
            let safeExt = ext.isEmpty ? (format.fileExtensions.first ?? "txt") : ext
            let cleanStem = StudyExportFormatter.sanitizeFileName(sourceURL.deletingPathExtension().lastPathComponent)
            let uniqueName = "\(cleanStem)-\(UUID().uuidString.prefix(6)).\(safeExt)"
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
        let resolvedExt = destinationURL.pathExtension.lowercased()

        if let repository {
            let saved = try repository.createDocument(
                title: rawTitle,
                filePath: destinationURL.path,
                format: format,
                pageCount: pageCount,
                paperTone: .paper,
                fileExtension: resolvedExt.isEmpty ? nil : resolvedExt
            )
            documents = try repository.fetchAllDocuments()
            selectDocument(saved.id)
            showReading()
            return saved
        } else {
            let transient = StudyDocument(
                title: rawTitle,
                filePath: destinationURL.path,
                format: format,
                pageCount: pageCount,
                fileExtension: resolvedExt.isEmpty ? nil : resolvedExt
            )
            documents.insert(transient, at: 0)
            selectDocument(transient.id)
            showReading()
            return transient
        }
    }

    @discardableResult
    public func importWebPage(urlString: String, customTitle: String? = nil) async throws -> StudyDocument {
        isImportingWebDocument = true
        defer { isImportingWebDocument = false }

        let snapshot = try await StudyWebImporter.fetchWebPage(from: urlString, customTitle: customTitle)
        return try persistOfflineHTMLSnapshot(snapshot, format: .web)
    }

    @discardableResult
    public func importRawHTML(html: String, title: String, sourceURL: String? = nil) async throws -> StudyDocument {
        let parsedBaseURL = sourceURL.flatMap { StudyWebImporter.normalizedWebURL(from: $0) }
        let snapshot = await Task.detached(priority: .userInitiated) {
            StudyWebImporter.packageOfflineSnapshot(rawHTML: html, sourceURL: parsedBaseURL, customTitle: title)
        }.value
        let format: StudyDocumentFormat = parsedBaseURL != nil ? .web : .html
        return try persistOfflineHTMLSnapshot(snapshot, format: format)
    }

    public func refreshActiveWebDocument() async {
        guard let doc = activeDocument,
              let sourceURL = doc.sourceURL ?? doc.metadata.sourceURL,
              !sourceURL.isEmpty else { return }
        isImportingWebDocument = true
        postStatus(L10n.t("正在刷新网页快照…", "Refreshing web snapshot…"))
        defer { isImportingWebDocument = false }
        do {
            let snapshot = try await StudyWebImporter.fetchWebPage(from: sourceURL, customTitle: doc.title)
            let fileURL = URL(fileURLWithPath: doc.filePath)
            try snapshot.offlineHTML.write(to: fileURL, atomically: true, encoding: .utf8)
            await StudyDocumentContentCache.shared.invalidate(documentId: doc.id)
            reloadAll()
            postStatus(L10n.t("网页快照已更新", "Web snapshot refreshed"))
        } catch {
            postStatus(L10n.t("刷新网页失败：\(error.localizedDescription)", "Refresh failed: \(error.localizedDescription)"))
        }
    }

    private func persistOfflineHTMLSnapshot(
        _ snapshot: StudyFetchedWebSnapshot,
        format: StudyDocumentFormat
    ) throws -> StudyDocument {
        try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
        let cleanStem = StudyExportFormatter.sanitizeFileName(snapshot.title)
        let fileURL = documentsDirectoryURL.appendingPathComponent("\(cleanStem)-\(UUID().uuidString.prefix(6)).html")
        try snapshot.offlineHTML.write(to: fileURL, atomically: true, encoding: .utf8)

        let source = snapshot.sourceURL.isEmpty ? nil : snapshot.sourceURL
        let meta = StudyDocumentMetadata(
            author: snapshot.author,
            sourceURL: source,
            fileExtension: "html"
        )

        if let repository {
            let saved = try repository.createDocument(
                title: snapshot.title,
                filePath: fileURL.path,
                format: format,
                pageCount: 1,
                paperTone: .paper,
                metadata: meta,
                sourceURL: source,
                fileExtension: "html"
            )
            documents = try repository.fetchAllDocuments()
            selectDocument(saved.id)
            showReading()
            postStatus(L10n.t("已导入网页《\(saved.title)》", "Imported web page \"\(saved.title)\""))
            return saved
        } else {
            let doc = StudyDocument(
                title: snapshot.title,
                filePath: fileURL.path,
                format: format,
                pageCount: 1,
                sourceURL: source,
                fileExtension: "html"
            )
            documents.insert(doc, at: 0)
            selectDocument(doc.id)
            showReading()
            return doc
        }
    }

    @discardableResult
    public func createBlankMarkdownStudyDoc(title: String? = nil) -> StudyDocument? {
        let resolvedTitle = title ?? L10n.t("未命名阅读文稿", "Untitled Reading Note")
        do {
            try FileManager.default.createDirectory(at: documentsDirectoryURL, withIntermediateDirectories: true)
            let fileURL = documentsDirectoryURL.appendingPathComponent("StudyNote-\(UUID().uuidString.prefix(8)).md")
            let template = L10n.t(
                """
                # \(resolvedTitle)

                ## 核心议题
                在此记录需要研读的段落或文献摘录，划词即可一键发送到右侧思维导图。

                ## 关键要点
                - 支持多色高亮与批注
                - 支持思维导图拖拽连线、行内编辑与原文回跳
                """,
                """
                # \(resolvedTitle)

                ## Core Topic
                Capture passages or notes here. Highlight any text to create a linked card in your Mind Map.

                ## Key Points
                - Color-coded semantic tags and notes
                - Drag-to-reparent cards, inline editing, and instant jump-to-source
                """
            )
            try template.write(to: fileURL, atomically: true, encoding: .utf8)
            let created = try importDocument(from: fileURL, copyToLibrary: false)
            renameDocument(id: created.id, newTitle: resolvedTitle)
            selectDocument(created.id)
            return created
        } catch {
            postStatus(L10n.t("创建文稿失败：\(error.localizedDescription)", "Failed to create document: \(error.localizedDescription)"))
            return nil
        }
    }

    /// Creates a blank Mind Map study document with a ready central card and opens focused Mind Map mode.
    @discardableResult
    public func createBlankMindMapStudyDoc(title: String? = nil) -> StudyDocument? {
        let resolvedTitle = title ?? L10n.t("新建思维导图", "Untitled Mind Map")
        guard let doc = createBlankMarkdownStudyDoc(title: resolvedTitle) else { return nil }
        _ = createFreeExcerptCard(parentId: nil, title: resolvedTitle, openInspector: false)
        showMindMapOnly()
        postStatus(L10n.t("已新建思维导图", "Created new Mind Map"))
        return doc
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
                        summary: L10n.t(
                            "涵盖双通道阅读记忆、归一化几何锚点与知识结构化整理的交互式示例文献。",
                            "Interactive sample paper covering dual-channel reading, normalized anchors, and structured mind mapping."
                        ),
                        tags: ["Cognitive-Science", "MindMap", "Reader"]
                    ),
                    fileExtension: "pdf"
                )

                var createdIdsBySeedIndex: [Int: UUID] = [:]
                var lastRootId: UUID? = nil
                var createdExcerpts: [StudyExcerpt] = []
                for (idx, seed) in seeds.enumerated() {
                    let parentId: UUID? = {
                        if let pIdx = seed.parentSeedIndex {
                            return createdIdsBySeedIndex[pIdx]
                        }
                        return seed.isChildOfPreviousRoot ? lastRootId : nil
                    }()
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
                    createdIdsBySeedIndex[idx] = savedEx.id
                    if parentId == nil {
                        lastRootId = savedEx.id
                    }

                    // Retain Core FSRS seed compatibility for backend unit tests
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
            postStatus(L10n.t("生成示例文献失败：\(error.localizedDescription)", "Failed to create sample document: \(error.localizedDescription)"))
            return nil
        }
    }

    public func renameDocument(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = documents.firstIndex(where: { $0.id == id }) else { return }
        if let repository {
            do {
                if let saved = try repository.renameDocument(id: id, title: trimmed) { documents[index] = saved }
            } catch {
                postStatus(L10n.t("无法重命名：\(error.localizedDescription)", "Unable to rename: \(error.localizedDescription)"))
            }
        } else {
            documents[index].title = trimmed
        }
    }

    func updateBookmark(_ bookmark: StudyBookmark, remove: Bool, documentId: UUID) {
        guard let repository else { return }
        do {
            if remove { try repository.removeBookmark(id: bookmark.id, documentId: documentId) }
            else { try repository.addBookmark(bookmark, documentId: documentId) }
            refreshBookmarks(documentId: documentId)
        } catch {
            postStatus(L10n.t("无法保存书签：\(error.localizedDescription)", "Unable to save bookmark: \(error.localizedDescription)"))
        }
    }

    private func refreshBookmarks(documentId: UUID) {
        guard let repository, let index = documents.firstIndex(where: { $0.id == documentId }),
              let bookmarks = try? repository.bookmarks(documentId: documentId) else { return }
        var metadata = documents[index].metadata
        guard metadata.bookmarks != bookmarks else { return }
        if let current = try? repository.fetchDocument(id: documentId) { metadata = current.metadata }
        metadata.bookmarks = bookmarks
        documents[index].metadata = metadata
    }

    public func deleteDocument(id: UUID) {
        Task { await StudyDocumentContentCache.shared.invalidate(documentId: id) }
        try? repository?.deleteDocument(id: id)
        documents.removeAll { $0.id == id }
        if selectedDocumentId == id {
            selectedDocumentId = documents.first?.id
        }
        reloadFlashcards()
        reloadActiveDocumentDetails()
    }

    public func updateReadingPosition(currentPage: Int, progress: Double, documentId: UUID? = nil, pageCount: Int? = nil) {
        guard var doc = activeDocument, documentId == nil || documentId == doc.id else { return }
        let resolvedCount = max(1, pageCount ?? doc.pageCount)
        let countChanged = resolvedCount != doc.pageCount
        let clampedPage = max(0, min(resolvedCount - 1, currentPage))
        let clampedProgress = min(1.0, max(0.0, progress.isFinite ? progress : 0.0))
        guard countChanged || doc.currentPage != clampedPage || abs(doc.readingProgress - clampedProgress) > 0.005 else { return }

        doc.pageCount = resolvedCount
        doc.currentPage = clampedPage
        doc.readingProgress = clampedProgress
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        }
        let repo = repository
        let docSnapshot = doc
        if countChanged {
            pendingPositionSaveWorkItem?.cancel()
            pendingPositionSaveWorkItem = nil
            Task.detached(priority: .utility) {
                _ = try? repo?.saveDocument(docSnapshot)
            }
        } else {
            let docId = doc.id
            pendingPositionSaveWorkItem?.cancel()
            let work = DispatchWorkItem {
                Task.detached(priority: .utility) {
                    try? repo?.updateReadingPosition(
                        documentId: docId,
                        currentPage: clampedPage,
                        readingProgress: clampedProgress
                    )
                }
            }
            pendingPositionSaveWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
    }

    public func updatePaperTone(_ tone: StudyPaperTone) {
        guard var doc = activeDocument, doc.paperTone != tone else { return }
        doc.paperTone = tone
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        }
        let repo = repository
        let docId = doc.id
        Task.detached(priority: .utility) {
            try? repo?.updatePaperTone(documentId: docId, to: tone)
        }
    }

    // MARK: - Excerpt & Mind Map Card Operations (Debounced Off-Main-Thread SQLite Persistence)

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

        let autoTitle = draft.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? StudyReaderClozeHelper.conciseCardTitle(from: draft.quoteText)
            : draft.cardTitle

        let newExcerpt = StudyExcerpt(
            documentId: doc.id,
            parentId: draft.parentExcerptId,
            kind: draft.kind == .text ? draft.annotationStyle.excerptKind : draft.kind,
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

        guard let saved = insertExcerpt(newExcerpt) else { return }
        if layoutMode == .readerOnly {
            // Keep reading undisturbed; subtle toast confirms card arrived in Mind Map
        }
        triggerFlyBurst(label: saved.displayTitle, colorHex: saved.colorHex)
    }

    @discardableResult
    public func createFreeExcerptCard(
        parentId: UUID? = nil,
        title: String? = nil,
        openInspector: Bool = false
    ) -> StudyExcerpt? {
        guard let doc = activeDocument else { return nil }
        let pageIdx = readerController.currentPageIndex
        let resolvedTitle = title ?? L10n.t("新建导图卡片", "New Card")
        let item = StudyExcerpt(
            documentId: doc.id,
            parentId: parentId,
            kind: .noteCard,
            pageIndex: pageIdx,
            cardTitle: resolvedTitle,
            colorHex: readerController.activeHighlightColorHex
        )
        guard let saved = insertExcerpt(item) else { return nil }
        if openInspector {
            isInspectorVisible = true
        }
        return saved
    }

    @discardableResult
    public func createSiblingCard(of excerptId: UUID) -> StudyExcerpt? {
        let parentId = excerpts.first(where: { $0.id == excerptId })?.parentId
        return createFreeExcerptCard(parentId: parentId, openInspector: false)
    }

    private func insertExcerpt(_ excerpt: StudyExcerpt) -> StudyExcerpt? {
        var saved = excerpt
        saved.sortOrder = (excerpts.filter { $0.parentId == excerpt.parentId }.map(\.sortOrder).max() ?? -1) + 1
        let index = excerpts.firstIndex { $0.sortOrder > saved.sortOrder } ?? excerpts.endIndex
        excerpts.insert(saved, at: index)
        focusExcerpt(saved)

        if let repository {
            _ = try? repository.createExcerpt(saved, assignNextSortOrder: false)
        }
        return saved
    }

    private func scheduleDebouncedExcerptSave(_ excerpt: StudyExcerpt, preserveUpdatedAt: Bool = false) {
        pendingExcerptSaves[excerpt.id]?.task.cancel()
        guard let repo = repository else { return }
        let snapshot = excerpt
        let saveToken = UUID()
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.pendingExcerptSaves[snapshot.id]?.token == saveToken else { return }
            let latest = self.excerpts.first(where: { $0.id == snapshot.id }) ?? snapshot
            _ = try? repo.saveExcerpt(latest, preserveUpdatedAt: preserveUpdatedAt)
            if self.pendingExcerptSaves[snapshot.id]?.token == saveToken {
                self.pendingExcerptSaves.removeValue(forKey: snapshot.id)
            }
        }
        pendingExcerptSaves[excerpt.id] = PendingExcerptSave(
            token: saveToken,
            task: task,
            excerpt: snapshot,
            preserveUpdatedAt: preserveUpdatedAt
        )
    }

    public func flushPendingExcerptSaves() {
        guard !pendingExcerptSaves.isEmpty else { return }
        let pending = pendingExcerptSaves
        pendingExcerptSaves.removeAll()
        for (id, entry) in pending {
            entry.task.cancel()
            let latest = excerpts.first(where: { $0.id == id }) ?? entry.excerpt
            _ = try? repository?.saveExcerpt(latest, preserveUpdatedAt: entry.preserveUpdatedAt)
        }
    }

    public func applyInspectorPayload(_ payload: StudyInspectorCardPayload) {
        guard let idx = excerpts.firstIndex(where: { $0.id == payload.id }) else { return }
        var target = excerpts[idx]
        target.cardTitle = payload.title
        target.quoteText = payload.quoteText
        target.commentText = payload.commentText
        target.colorHex = StudyHighlightPalette.normalizedHex(payload.colorHex)
        target.tags = StudyExcerpt.normalizeTags(payload.tags)
        excerpts[idx] = target
        scheduleDebouncedExcerptSave(target)
    }

    public func updateExcerptInline(id: UUID, title: String, comment: String) {
        guard let idx = excerpts.firstIndex(where: { $0.id == id }) else { return }
        var target = excerpts[idx]
        target.cardTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        target.commentText = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        excerpts[idx] = target
        scheduleDebouncedExcerptSave(target)
    }

    public func renameExcerpt(id: UUID, newTitle: String) {
        guard let idx = excerpts.firstIndex(where: { $0.id == id }) else { return }
        var target = excerpts[idx]
        target.cardTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        excerpts[idx] = target
        scheduleDebouncedExcerptSave(target)
    }

    public func changeExcerptColor(id: UUID, colorHex: String) {
        guard let idx = excerpts.firstIndex(where: { $0.id == id }) else { return }
        var target = excerpts[idx]
        target.colorHex = StudyHighlightPalette.normalizedHex(colorHex)
        excerpts[idx] = target
        scheduleDebouncedExcerptSave(target)
    }

    public func toggleExcerptCollapse(id: UUID) {
        guard let idx = excerpts.firstIndex(where: { $0.id == id }) else { return }
        var target = excerpts[idx]
        target.isCollapsed.toggle()
        excerpts[idx] = target
        scheduleDebouncedExcerptSave(target, preserveUpdatedAt: true)
    }

    private func ancestorIndices(startingAt parentId: UUID?, excluding excerptId: UUID) -> (indices: [Int], hasCycle: Bool) {
        guard let parentId else { return ([], false) }
        let indexByID = Dictionary(
            excerpts.enumerated().lazy.map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        var visited: Set<UUID> = [excerptId]
        var indices: [Int] = []
        var cursor: UUID? = parentId
        while let id = cursor {
            guard visited.insert(id).inserted else { return (indices, true) }
            guard let index = indexByID[id] else { break }
            indices.append(index)
            cursor = excerpts[index].parentId
        }
        return (indices, false)
    }

    public func reparentExcerpt(draggedId: UUID, newParentId: UUID?, insertIndex: Int? = nil) {
        guard draggedId != newParentId,
              !ancestorIndices(startingAt: newParentId, excluding: draggedId).hasCycle else { return }
        if let idx = excerpts.firstIndex(where: { $0.id == draggedId }) {
            excerpts[idx].parentId = newParentId
        }
        if let repo = repository {
            _ = try? repo.reparentExcerpt(id: draggedId, newParentId: newParentId, insertIndex: insertIndex)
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
        flushPendingExcerptSaves()
        guard ids.count >= 2, let primaryId = ids.first else { return }
        let rest = Array(ids.dropFirst())
        if let repository, let merged = try? repository.mergeExcerpts(primaryId: primaryId, secondaryIds: rest) {
            reloadActiveDocumentDetails()
            selectedExcerptId = merged.id
            postStatus(L10n.t("已合并 \(ids.count) 张卡片", "Merged \(ids.count) cards"))
        }
    }

    public func importMarkdownOutline(_ markdown: String, parentId: UUID?) {
        guard let doc = activeDocument else { return }
        let batch = StudyMarkdownOutlineImporter.makeExcerpts(
            from: markdown, document: doc, pageIndex: readerController.currentPageIndex,
            parentId: parentId, startingSortOrder: (excerpts.map(\.sortOrder).max() ?? -1) + 1,
            snapshotDirectory: snapshotsDirectoryURL
        )
        guard !batch.isEmpty else { return }
        do {
            if let repository {
                try repository.saveExcerptsBatch(batch)
                reloadActiveDocumentDetails()
            } else {
                excerpts.append(contentsOf: batch)
            }
            postStatus(L10n.t("已导入 \(batch.count) 张导图卡片", "Imported \(batch.count) cards"))
        } catch {
            postStatus(L10n.t("导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)"))
        }
    }

    public func deleteExcerpt(id: UUID, deleteSubtree: Bool = false) {
        pendingExcerptSaves[id]?.task.cancel()
        pendingExcerptSaves.removeValue(forKey: id)
        if selectedExcerptId == id {
            selectedExcerptId = nil
            isInspectorVisible = false
        }
        multiSelectedExcerptIds.remove(id)
        if !deleteSubtree, let targetParent = excerpts.first(where: { $0.id == id })?.parentId {
            for idx in excerpts.indices where excerpts[idx].parentId == id {
                excerpts[idx].parentId = targetParent
            }
        }
        excerpts.removeAll { $0.id == id }

        if let repo = repository {
            try? repo.deleteExcerpt(id: id, deleteSubtree: deleteSubtree)
        }
    }

    // MARK: - Reader Jump & Spotlight Coordination

    public func jumpToExcerpt(id: UUID) {
        guard let excerpt = excerpts.first(where: { $0.id == id }) else {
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
        showReading()
        focusExcerpt(excerpt)
        scrollToPageAndHighlight(
            pageIndex: excerpt.pageIndex,
            rect: excerpt.rect,
            chapterId: excerpt.chapterId,
            quoteText: excerpt.quoteText,
            excerptId: excerpt.id
        )
    }

    func focusExcerpt(_ excerpt: StudyExcerpt) {
        if let filter = activeColorFilter, filter != excerpt.colorHex {
            activeColorFilter = nil
        }
        if let filter = activeTagFilter, !excerpt.tags.contains(filter) {
            activeTagFilter = nil
        }
        let ancestors = ancestorIndices(startingAt: excerpt.parentId, excluding: excerpt.id)
        let collapsed = ancestors.indices.filter { excerpts[$0].isCollapsed }
        if !collapsed.isEmpty {
            var expanded = excerpts
            for index in collapsed { expanded[index].isCollapsed = false }
            excerpts = expanded
            for index in collapsed {
                scheduleDebouncedExcerptSave(expanded[index], preserveUpdatedAt: true)
            }
        }
        selectedExcerptId = excerpt.id
    }

    public func scrollToPageAndHighlight(
        pageIndex: Int,
        rect: StudyNormalizedRect?,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil
    ) {
        showReading()
        pendingReaderJump = StudyReaderJumpRequest(
            pageIndex: pageIndex,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            excerptId: excerptId
        )
    }

    func finishReaderJump(id: UUID) {
        if pendingReaderJump?.id == id { pendingReaderJump = nil }
    }

    // MARK: - Ink Annotations Persistence (Background Writes)

    public func addInkStroke(_ stroke: StudyInkStroke) {
        guard let doc = activeDocument else { return }
        var normalized = stroke
        normalized.documentId = doc.id
        inkStrokes.append(normalized)
        if let repo = repository {
            let copy = normalized
            Task.detached(priority: .utility) {
                _ = try? repo.saveInkStroke(copy)
            }
        }
    }

    public func deleteInkStroke(id: UUID) {
        inkStrokes.removeAll { $0.id == id }
        if let repo = repository {
            Task.detached(priority: .utility) {
                try? repo.deleteInkStroke(id: id)
            }
        }
    }

    public func clearPageInkStrokes(pageIndex: Int) {
        guard let doc = activeDocument else { return }
        inkStrokes.removeAll { $0.pageIndex == pageIndex }
        if let repo = repository {
            let docId = doc.id
            Task.detached(priority: .utility) {
                _ = try? repo.clearInkStrokes(documentId: docId, pageIndex: pageIndex)
            }
        }
    }

    // MARK: - Legacy FSRS API Compatibility (Backend / Unit Tests Only — Not Exposed in Reader UI)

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
            for old in existing { try? repository.deleteFlashcard(id: old.id) }
            try? repository.saveFlashcardsBatch(generated, preserveUpdatedAt: true)
            reloadFlashcards()
        } else {
            allFlashcards.removeAll { $0.excerptId == excerpt.id }
            allFlashcards.append(contentsOf: generated)
        }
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

    // MARK: - Cross-Module Bridges (Notes & Pad MindMap)

    public func sendExcerptToNote(id: UUID) {
        flushPendingExcerptSaves()
        guard let excerpt = excerpts.first(where: { $0.id == id }) else { return }
        if let noteId = excerpt.linkedNoteId, let openNote = onOpenLinkedNote {
            openNote(noteId)
        } else {
            onSendExcerptToNote?(excerpt)
        }
    }

    public func sendSubtreeToMindMap(rootExcerptId: UUID? = nil) {
        flushPendingExcerptSaves()
        guard let doc = activeDocument else { return }
        guard !excerpts.isEmpty else {
            postStatus(L10n.t("当前文档暂无导图卡片可推送", "No mind map cards to export yet"))
            return
        }
        onSendExcerptToMindMap?(doc, rootExcerptId)
    }

    func openMindMapTopic(for excerptId: UUID) {
        if let mapId = activeDocument?.linkedMindmapId,
           let nodeId = excerpts.first(where: { $0.id == excerptId })?.linkedMindmapNodeId,
           let openTopic = onOpenLinkedMindMapNode {
            openTopic(mapId, nodeId)
        } else {
            sendSubtreeToMindMap(rootExcerptId: excerptId)
        }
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

    public func bindDocumentToMindMap(documentId: UUID, mindMapId: UUID, nodeIdsByExcerptId: [UUID: UUID] = [:]) {
        guard var doc = documents.first(where: { $0.id == documentId }) else { return }
        if doc.linkedMindmapId != mindMapId {
            doc.linkedMindmapId = mindMapId
            if let repository, let saved = try? repository.saveDocument(doc) {
                if let idx = documents.firstIndex(where: { $0.id == documentId }) {
                    documents[idx] = saved
                }
            }
        }
        let updatedExcerpts = excerpts.compactMap { excerpt -> StudyExcerpt? in
            guard excerpt.documentId == documentId,
                  let nodeId = nodeIdsByExcerptId[excerpt.id],
                  excerpt.linkedMindmapNodeId != nodeId else { return nil }
            var updated = excerpt
            updated.linkedMindmapNodeId = nodeId
            return updated
        }
        if !updatedExcerpts.isEmpty {
            do {
                try repository?.saveExcerptsBatch(updatedExcerpts, preserveUpdatedAt: true)
                let byId = Dictionary(uniqueKeysWithValues: updatedExcerpts.map { ($0.id, $0) })
                excerpts = excerpts.map { byId[$0.id] ?? $0 }
            } catch {
                postStatus(L10n.t("无法保存导图关联：\(error.localizedDescription)", "Failed to save link: \(error.localizedDescription)"))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.recentExcerptFlyBurst?.id == burstId else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.recentExcerptFlyBurst = nil
            }
        }
    }

    private func postStatus(_ text: String) {
        statusMessage = text
        let copy = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            if self?.statusMessage == copy {
                self?.statusMessage = nil
            }
        }
    }

    private static func measurePageCount(for url: URL, format: StudyDocumentFormat) -> Int {
        switch format {
        case .pdf:
            return max(1, PDFDocument(url: url)?.pageCount ?? 1)
        case .epub, .html, .web, .markdown, .plainText, .richText, .image:
            return 1
        }
    }
}
