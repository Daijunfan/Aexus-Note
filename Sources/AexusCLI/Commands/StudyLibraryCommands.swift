import Foundation
import PDFKit
import AexusCore

extension StudyCommands {
    static func runInkAction(_ action: String, args: [String], repo: StudyRepository, ctx: CLIContext) throws {
        let options: Set<String> = action == "ink-add" ? ["page", "points", "file", "tool", "color", "width", "opacity"] : ["page"]
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: options)
        let id = try requiredID(parsed.positionals.first, label: "study document", command: "\(action) <docId> [--page <index>]")
        let doc = try requireDocument(id, repo: repo)
        let page = try pageIndex(parsed.values["page"], count: doc.pageCount)

        switch action {
        case "ink-list":
            let strokes = try repo.fetchInkStrokes(documentId: id, pageIndex: page)
            ctx.emitSuccess(strokes) {
                if strokes.isEmpty { return "No ink strokes." }
                return strokes.map {
                    "\($0.id.uuidString)\tP.\($0.pageIndex + 1)\t\($0.tool.rawValue)\t\($0.colorHex)\t\($0.points.count) points"
                }.joined(separator: "\n")
            }
        case "ink-add":
            let toolName = parsed.values["tool"]?.lowercased() ?? "pen"
            guard let tool = StudyInkTool(rawValue: toolName), tool != .eraser else {
                throw CLIError.usage("--tool must be pen or highlighter.")
            }
            let input = try CLIContext.readTextInput(filePath: parsed.values["file"], inline: parsed.values["points"])
            guard let points = try? JSONDecoder().decode([StudyInkPoint].self, from: Data(input.utf8)),
                  !points.isEmpty, points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else {
                throw CLIError.usage("Provide a nonempty JSON array of points with normalized x and y values between 0 and 1.")
            }
            let width = try parsed.values["width"].map { raw -> Double in
                guard let value = Double(raw), value.isFinite, value >= 0.5 else {
                    throw CLIError.usage("--width must be at least 0.5 points.")
                }
                return value
            }
            let opacity = try parsed.values["opacity"].map { raw -> Double in
                guard let value = Double(raw), (0.05...1).contains(value) else {
                    throw CLIError.usage("--opacity must be between 0.05 and 1.")
                }
                return value
            }
            let stroke = try repo.saveInkStroke(StudyInkStroke(
                documentId: id, pageIndex: page ?? doc.currentPage, tool: tool,
                colorHex: parsed.values["color"].map { StudyHighlightPalette.normalizedHex($0) } ?? "#FF3B30",
                lineWidth: width, opacity: opacity, points: points
            ))
            ctx.notifyMutation(entity: "study_ink")
            ctx.emitSuccess(stroke) { "\(stroke.id.uuidString)\tP.\(stroke.pageIndex + 1)\t\(stroke.tool.rawValue)" }

        case "ink-undo":
            guard let undone = try repo.undoLastInkStroke(documentId: id, pageIndex: page ?? doc.currentPage) else {
                throw CLIError.notFound("There is no ink to undo on this page.")
            }
            ctx.notifyMutation(entity: "study_ink")
            ctx.emitSuccess(undone) { "Removed stroke \(undone.id.uuidString) from page \(undone.pageIndex + 1)." }

        case "ink-clear":
            let targetPage = page ?? doc.currentPage
            let removed = try repo.clearInkStrokes(documentId: id, pageIndex: targetPage)
            if removed > 0 { ctx.notifyMutation(entity: "study_ink") }
            ctx.emitSuccess(InkClearResult(documentId: id, pageIndex: targetPage, removed: removed)) {
                "Removed \(removed) strokes from page \(targetPage + 1)."
            }

        default:
            throw CLIError.usage("Unknown Study ink action.")
        }
    }

    static func runLibraryAction(_ action: String, args: [String], repo: StudyRepository, ctx: CLIContext) throws {
        switch action {
        case "search":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["page"])
            let id = try requiredID(parsed.positionals.first, label: "study document", command: "search <docId> <query> [--page <index>]")
            let doc = try requireDocument(id, repo: repo)
            let query = parsed.positionals.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                throw CLIError.usage("Usage: aexus study search <docId> <query> [--page <index>]")
            }
            let hits: [StudySearchHit]
            if doc.format == .pdf {
                guard let pdf = PDFDocument(url: doc.fileURL), pdf.pageCount > 0 else {
                    throw CLIError.notFound("Could not read the study PDF.")
                }
                hits = StudyPDFSourceGeometry.search(
                    in: pdf, query: query, pageIndex: try pageIndex(parsed.values["page"], count: pdf.pageCount)
                )
            } else {
                guard let book = StudyFlowBook.load(from: doc.fileURL, format: doc.format, fallbackTitle: doc.title) else {
                    throw CLIError.notFound("Could not read the study document.")
                }
                hits = book.search(
                    query: query, pageIndex: try pageIndex(parsed.values["page"], count: book.chapters.count)
                )
            }
            let matches = hits.map { DocumentSearchMatch(hit: $0, documentId: doc.id) }
            ctx.emitSuccess(matches) {
                if matches.isEmpty { return "No text matches." }
                return matches.map { item in
                    let location = item.chapterTitle.map { "\($0) (\(item.pageNumber))" } ?? "P.\(item.pageNumber)"
                    return "\(location)\t\(item.snippet)\t\(item.pageURL)"
                }.joined(separator: "\n")
            }

        case "source":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, boolFlags: ["url"])
            let id = try requiredID(parsed.positionals.first, label: "excerpt", command: "source <excerptId> [--url]")
            let excerpt = try requireExcerpt(id, repo: repo)
            let doc = try requireDocument(excerpt.documentId, repo: repo)
            let url = excerpt.sourceURI.urlString
            if parsed.flags.contains("url") {
                ctx.emitSuccess(["url": url]) { url }
            } else {
                let source = Source(excerpt: excerpt, document: doc)
                ctx.emitSuccess(source) {
                    let location = "\(doc.title) · \(excerpt.pageBadgeText)"
                    let quote = excerpt.quoteText.isEmpty ? "" : "\n\n摘录\n\(excerpt.quoteText)"
                    let selected = source.selectedText.map { "\n\n框选原文\n\($0)" } ?? ""
                    let context = source.sourceText.map { "\n\n页面原文\n\($0)" } ?? ""
                    let rect = source.rect.map { " · [\($0.x), \($0.y), \($0.width), \($0.height)]" } ?? ""
                    return "\(location)\(rect)\n\(source.url)\(quote)\(selected)\(context)"
                }
            }

        case "note":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["folder"], boolFlags: ["existing"])
            let id = try requiredID(parsed.positionals.first, label: "excerpt", command: "note <excerptId> [--existing]")
            _ = try requireExcerpt(id, repo: repo)
            let folder = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let notes = try ctx.noteRepository()
            guard let result = try StudyWorkspaceBridge(study: repo).note(
                excerptId: id, notes: notes, folderId: folder, createIfNeeded: !parsed.flags.contains("existing")
            ) else { throw CLIError.notFound("No note is linked to that excerpt.") }
            let destination = AexusEntityURI(kind: .note, entityId: result.note.id)
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.notifyMutation(entity: result.created ? "note" : "cross_link")
            let data = NoteResult(noteId: result.note.id, title: result.note.title, created: result.created,
                                  url: destination.urlString, sourceURL: result.source.urlString)
            ctx.emitSuccess(data) { "\(data.url)\t\(data.title)\nSource: \(data.sourceURL)" }

        case "mindmap":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["excerpt"], boolFlags: ["existing"])
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "mindmap <docId> [--excerpt <id>] [--existing]")
            let doc = try requireDocument(docId, repo: repo)
            let excerptId = try parsed.values["excerpt"].map { try CLIContext.parseUUID($0, label: "excerpt") }
            let existing = parsed.flags.contains("existing")
            guard let result = try StudyWorkspaceBridge(study: repo).mindMap(documentId: docId, excerptId: excerptId, synchronize: !existing) else {
                throw CLIError.notFound(existing ? "No linked mind map or topic was found." : "No matching excerpts to sync.")
            }
            let topics = result.map.nodes.compactMap { node -> TopicResult? in
                guard let ex = node.linkedStudyExcerptId else { return nil }
                return TopicResult(
                    topicId: node.id, excerptId: ex, parentId: node.parentId, title: node.title,
                    url: AexusEntityURI(kind: .mindMap, entityId: result.map.id, subId: node.id.uuidString).urlString,
                    sourceURL: AexusEntityURI(kind: .studyExcerpt, entityId: ex, pageIndex: node.sourcePageIndex).urlString
                )
            }
            let source = result.topic.flatMap { topic in topics.first { $0.topicId == topic.id }?.sourceURL }
                ?? AexusEntityURI(kind: .studyDocument, entityId: doc.id).urlString
            let payload = MindMapResult(mindMapId: result.map.id, topicId: result.topic?.id, title: result.map.title,
                                        url: result.destination.urlString, sourceURL: source,
                                        synchronizedCount: result.updatedExcerpts.count, topics: topics)
            if !existing {
                ctx.notifyMutation(entity: "mindmap")
                ctx.notifyMutation(entity: "study_document")
            }
            ctx.emitSuccess(payload) { "\(payload.url)\t\(payload.title)\nSource: \(payload.sourceURL)" }

        case "rename":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["title"])
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "rename <docId> --title <title>")
            guard let title = parsed.values["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus study rename <docId> --title <title>")
            }
            guard let saved = try repo.renameDocument(id: docId, title: title) else { throw CLIError.notFound("Study document not found.") }
            ctx.notifyMutation(entity: "study_document")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }

        case "remove":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args)
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "remove <docId>")
            _ = try requireDocument(docId, repo: repo)
            try repo.deleteDocument(id: docId)
            ctx.notifyMutation(entity: "study_document")
            ctx.emitSuccess(["id": docId.uuidString]) { "Removed study document \(docId.uuidString)." }

        case "progress":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["page", "progress", "paper-tone"])
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "progress <docId> [--page <index>] [--progress <0…1>] [--paper-tone paper|sepia|dark]")
            var doc = try requireDocument(docId, repo: repo)
            let page = try pageIndex(parsed.values["page"], count: doc.pageCount)
            let progress: Double?
            if let raw = parsed.values["progress"] {
                guard let value = Double(raw), (0...1).contains(value) else { throw CLIError.usage("--progress must be between 0 and 1.") }
                progress = value
            } else {
                progress = page.map { Double($0 + 1) / Double(doc.pageCount) }
            }
            let tone = try parsed.values["paper-tone"].map { raw -> StudyPaperTone in
                guard let value = StudyPaperTone(rawValue: raw.lowercased()) else {
                    throw CLIError.usage("--paper-tone must be paper, sepia or dark.")
                }
                return value
            }
            if page != nil || progress != nil || tone != nil {
                if let tone, page == nil, progress == nil {
                    try repo.updatePaperTone(documentId: docId, to: tone)
                } else {
                    try repo.updateReadingPosition(documentId: docId, currentPage: page ?? doc.currentPage,
                                                   readingProgress: progress ?? doc.readingProgress, paperTone: tone)
                }
                doc = try requireDocument(docId, repo: repo)
                ctx.notifyMutation(entity: "study_document")
            }
            let payload = Progress(documentId: doc.id, title: doc.title, pageIndex: doc.currentPage, pageNumber: doc.currentPage + 1,
                                   pageCount: doc.pageCount, progress: doc.readingProgress, paperTone: doc.paperTone,
                                   url: AexusEntityURI(kind: .studyDocument, entityId: doc.id, pageIndex: doc.currentPage).urlString)
            ctx.emitSuccess(payload) { "\(payload.title)\t\(payload.pageNumber)/\(payload.pageCount)\t\(doc.progressBadgeText)\t\(payload.paperTone.rawValue)\t\(payload.url)" }

        case "bookmarks", "bookmark-add", "bookmark-remove":
            try runBookmarkAction(action, args: args, repo: repo, ctx: ctx)

        case "excerpt-import":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["page", "parent"])
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "excerpt-import <docId> <outline.md | ->")
            let doc = try requireDocument(docId, repo: repo)
            guard let file = parsed.positionals.dropFirst().first else {
                throw CLIError.usage("Usage: aexus study excerpt-import <docId> <outline.md | -> [--page <index>] [--parent <id>]")
            }
            let page = try pageIndex(parsed.values["page"], count: doc.pageCount) ?? doc.currentPage
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent excerpt") }
            if let parentId, try requireExcerpt(parentId, repo: repo).documentId != docId {
                throw CLIError.usage("The parent excerpt belongs to a different study document.")
            }
            let markdown = try CLIContext.readTextInput(filePath: file)
            let lastOrder = try repo.fetchExcerpts(documentId: docId).map(\.sortOrder).max() ?? -1
            let batch = StudyMarkdownOutlineImporter.makeExcerpts(
                from: markdown, document: doc, pageIndex: page, preferOriginalPage: parsed.values["page"] == nil,
                parentId: parentId, startingSortOrder: lastOrder + 1,
                snapshotDirectory: ctx.attachmentsBaseURL.appendingPathComponent("StudyLibrary/Snapshots", isDirectory: true)
            )
            if !batch.isEmpty {
                try repo.saveExcerptsBatch(batch, preserveUpdatedAt: true)
                ctx.notifyMutation(entity: "study_excerpt")
            }
            ctx.emitSuccess(batch) { "Imported \(batch.count) outline cards." }

        case "excerpt-merge":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args)
            let keep = try requiredID(parsed.positionals.first, label: "excerpt", command: "excerpt-merge <keepExcerptId> <excerptId> [<excerptId> ...]")
            let rest = try parsed.positionals.dropFirst().map { try CLIContext.parseUUID($0, label: "excerpt") }
            guard rest.contains(where: { $0 != keep }) else {
                throw CLIError.usage("Provide at least one other excerpt to merge.")
            }
            let merged = try repo.mergeExcerpts(primaryId: keep, secondaryIds: rest)
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.notifyMutation(entity: "study_flashcard")
            ctx.emitSuccess(merged) { "\(merged.id.uuidString)\t\(merged.displayTitle)" }

        case "excerpt-move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["parent", "index"], boolFlags: ["root"])
            let id = try requiredID(parsed.positionals.first, label: "excerpt", command: "excerpt-move <excerptId> [--parent <id> | --root] [--index <index>]")
            let excerpt = try requireExcerpt(id, repo: repo)
            let root = parsed.flags.contains("root")
            if root && parsed.values["parent"] != nil { throw CLIError.usage("Choose either --parent or --root.") }
            let parent = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent excerpt") }
            let index: Int?
            if let raw = parsed.values["index"] {
                guard let value = Int(raw), value >= 0 else { throw CLIError.usage("--index must be nonnegative.") }
                index = value
            } else {
                index = nil
            }
            let updated = try repo.reparentExcerpt(id: id, newParentId: root ? nil : parent ?? excerpt.parentId, insertIndex: index)
            guard let moved = updated.first(where: { $0.id == id }) else { throw CLIError.notFound("Excerpt not found after move.") }
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.emitSuccess(moved) { "\(moved.id.uuidString)\t\(moved.parentId?.uuidString ?? "root")\t\(moved.sortOrder)" }

        case "flashcard-generate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["deck", "excerpt"])
            let docId = try requiredID(parsed.positionals.first, label: "study document", command: "flashcard-generate <docId> [--excerpt <id>] [--deck <name>]")
            let doc = try requireDocument(docId, repo: repo)
            let excerpts: [StudyExcerpt]
            if let raw = parsed.values["excerpt"] {
                let excerpt = try requireExcerpt(CLIContext.parseUUID(raw, label: "excerpt"), repo: repo)
                guard excerpt.documentId == doc.id else { throw CLIError.usage("The excerpt belongs to a different study document.") }
                excerpts = [excerpt]
            } else {
                excerpts = try repo.fetchExcerpts(documentId: doc.id)
            }
            let cards = try repo.generateFlashcardsFromExcerpts(excerpts, deckName: parsed.values["deck"] ?? doc.title)
            if !cards.isEmpty { ctx.notifyMutation(entity: "study_flashcard") }
            ctx.emitSuccess(cards) { "Generated \(cards.count) new flashcards." }

        case "review-undo":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args)
            let id = try requiredID(parsed.positionals.first, label: "flashcard", command: "review-undo <cardId>")
            guard let restored = try repo.undoLastFlashcardReview(id: id) else {
                throw CLIError.notFound("This flashcard has no review that can be undone.")
            }
            ctx.notifyMutation(entity: "study_flashcard")
            ctx.emitSuccess(restored) { "Undid the last review for \(restored.id.uuidString). State: \(restored.state.displayName)." }

        case "flashcard-update", "flashcard-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: action == "flashcard-update" ? ["front", "back", "cloze", "deck"] : [])
            let id = try requiredID(parsed.positionals.first, label: "flashcard", command: "\(action) <cardId>")
            guard var card = try repo.fetchFlashcard(id: id) else { throw CLIError.notFound("Flashcard not found.") }
            if action == "flashcard-delete" {
                try repo.deleteFlashcard(id: id)
                ctx.notifyMutation(entity: "study_flashcard")
                ctx.emitSuccess(["id": id.uuidString]) { "Deleted flashcard \(id.uuidString)." }
                return
            }

            guard !parsed.values.isEmpty else { throw CLIError.usage("Provide at least one of --front, --back, --cloze or --deck.") }
            if let front = parsed.values["front"] {
                let cleaned = front.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { throw CLIError.usage("--front must contain text.") }
                card.front = cleaned
                if parsed.values["cloze"] == nil { card.clozeSource = nil }
            }
            if let cloze = parsed.values["cloze"] {
                let cleaned = cloze.trimmingCharacters(in: .whitespacesAndNewlines)
                guard cleaned.isEmpty || ClozeParser.parse(cleaned).hasCloze else { throw CLIError.usage("--cloze must contain cloze markup, such as {{c1::answer}}.") }
                card.clozeSource = cleaned.isEmpty ? nil : cleaned
                if !cleaned.isEmpty { card.front = ClozeParser.renderMaskedFront(cleaned) }
            }
            if let back = parsed.values["back"] { card.back = back }
            if let deck = parsed.values["deck"] { card.deckName = deck.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let saved = try repo.updateFlashcardContent(card) else { throw CLIError.notFound("Flashcard not found.") }
            ctx.notifyMutation(entity: "study_flashcard")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t[\(saved.deckName)]\t\(saved.front)" }

        default:
            throw CLIError.usage("Unknown Study library action.")
        }
    }

    private static func runBookmarkAction(_ action: String, args: [String], repo: StudyRepository, ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: action == "bookmark-add" ? ["page", "chapter", "label"] : [])
        let docId = try requiredID(parsed.positionals.first, label: "study document", command: "\(action) <docId>")
        let doc = try requireDocument(docId, repo: repo)
        if action == "bookmark-add" {
            let index = try pageIndex(parsed.values["page"], count: doc.pageCount) ?? doc.currentPage
            let bookmark = try repo.addBookmark(StudyBookmark(
                pageIndex: index, chapterId: parsed.values["chapter"],
                label: parsed.values["label"] ?? "Page \(index + 1)"
            ), documentId: docId)
            ctx.notifyMutation(entity: "study_document")
            ctx.emitSuccess(bookmark) { "\(bookmark.id.uuidString)\tP.\(bookmark.pageIndex + 1)\t\(bookmark.label)" }
        } else if action == "bookmark-remove" {
            let id = try requiredID(parsed.positionals.dropFirst().first, label: "bookmark", command: "bookmark-remove <docId> <bookmarkId>")
            guard try repo.removeBookmark(id: id, documentId: docId) else { throw CLIError.notFound("Bookmark not found in this document.") }
            ctx.notifyMutation(entity: "study_document")
            ctx.emitSuccess(["id": id.uuidString]) { "Removed bookmark \(id.uuidString)." }
        } else {
            let bookmarks = try repo.bookmarks(documentId: docId)
            ctx.emitSuccess(bookmarks) {
                if bookmarks.isEmpty { return "No bookmarks." }
                return bookmarks.map { "\($0.id.uuidString)\tP.\($0.pageIndex + 1)\t\($0.label)" }.joined(separator: "\n")
            }
        }
    }

    private static func requiredID(_ raw: String?, label: String, command: String) throws -> UUID {
        guard let raw else { throw CLIError.usage("Usage: aexus study \(command)") }
        return try CLIContext.parseUUID(raw, label: label)
    }

    private static func requireDocument(_ id: UUID, repo: StudyRepository) throws -> StudyDocument {
        guard let doc = try repo.fetchDocument(id: id) else { throw CLIError.notFound("Study document not found: \(id.uuidString)") }
        return doc
    }

    private static func requireExcerpt(_ id: UUID, repo: StudyRepository) throws -> StudyExcerpt {
        guard let excerpt = try repo.fetchExcerpt(id: id) else { throw CLIError.notFound("Study excerpt not found: \(id.uuidString)") }
        return excerpt
    }

    static func pageIndex(_ raw: String?, count: Int) throws -> Int? {
        guard let raw else { return nil }
        guard let index = Int(raw), (0..<count).contains(index) else {
            throw CLIError.usage("--page must be a zero-based index between 0 and \(max(0, count - 1)).")
        }
        return index
    }

    static func sourceRect(_ raw: String?) throws -> StudyNormalizedRect? {
        guard let raw else { return nil }
        let values = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard values.count == 4, values.allSatisfy({ (0...1).contains($0) }),
              values[2] > 0, values[3] > 0, values[0] + values[2] <= 1.000001, values[1] + values[3] <= 1.000001 else {
            throw CLIError.usage("--rect must be x,y,width,height in normalized top-left page coordinates.")
        }
        return StudyNormalizedRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}

private struct DocumentSearchMatch: Encodable {
    let pageIndex: Int
    let pageNumber: Int
    let chapterId: String?
    let chapterTitle: String?
    let chapterAnchor: String?
    let rect: StudyNormalizedRect?
    let matchedText: String
    let snippet: String
    let pageURL: String

    init(hit: StudySearchHit, documentId: UUID) {
        pageIndex = hit.pageIndex
        pageNumber = hit.pageIndex + 1
        chapterId = hit.chapterId.map(StudyFlowAnchor.init)?.chapterId
        chapterTitle = hit.chapterTitle
        chapterAnchor = hit.chapterId
        rect = hit.normalizedRect
        matchedText = hit.matchedText
        snippet = hit.snippet
        pageURL = AexusEntityURI(kind: .studyDocument, entityId: documentId, pageIndex: hit.pageIndex).urlString
    }
}

private struct Source: Encodable {
    let document: StudyDocument
    let excerpt: StudyExcerpt
    let url: String
    let pageIndex: Int
    let pageNumber: Int
    let chapterId: String?
    let blockId: String?
    let rect: StudyNormalizedRect?
    let sourceText: String?
    let selectedText: String?

    init(excerpt: StudyExcerpt, document: StudyDocument) {
        self.document = document
        self.excerpt = excerpt
        self.url = excerpt.sourceURI.urlString
        self.pageIndex = excerpt.pageIndex
        self.pageNumber = excerpt.pageNumber
        self.rect = excerpt.rect
        if document.format == .pdf {
            let page = PDFDocument(url: document.fileURL)?.page(at: excerpt.pageIndex)
            self.chapterId = nil
            self.blockId = nil
            self.sourceText = Self.nonEmpty(page?.string)
            self.selectedText = Self.nonEmpty(page.flatMap { page in
                excerpt.rect.flatMap { page.selection(for: StudyPDFSourceGeometry.pdfRect(from: $0, on: page))?.string }
            })
        } else {
            let book = StudyFlowBook.load(from: document.fileURL, format: document.format, fallbackTitle: document.title)
            let anchor = excerpt.chapterId.map(StudyFlowAnchor.init)
            let chapter = anchor.flatMap { anchor in book?.chapters.first { $0.id == anchor.chapterId } }
                ?? book?.chapters.first { $0.index == excerpt.pageIndex }
            self.chapterId = chapter?.id ?? anchor?.chapterId
            self.blockId = anchor?.blockId
            self.sourceText = Self.nonEmpty(chapter?.plainText)
            self.selectedText = anchor.flatMap { anchor in
                guard let range = anchor.range,
                      let text = chapter?.blocks.first(where: { $0.id == anchor.blockId })?.searchableText else { return nil }
                let source = text as NSString
                return NSMaxRange(range) <= source.length ? source.substring(with: range) : nil
            }
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

private struct NoteResult: Encodable {
    let noteId: UUID
    let title: String
    let created: Bool
    let url: String
    let sourceURL: String
}

private struct TopicResult: Encodable {
    let topicId: UUID
    let excerptId: UUID
    let parentId: UUID?
    let title: String
    let url: String
    let sourceURL: String
}

private struct MindMapResult: Encodable {
    let mindMapId: UUID
    let topicId: UUID?
    let title: String
    let url: String
    let sourceURL: String
    let synchronizedCount: Int
    let topics: [TopicResult]
}

private struct Progress: Encodable {
    let documentId: UUID
    let title: String
    let pageIndex: Int
    let pageNumber: Int
    let pageCount: Int
    let progress: Double
    let paperTone: StudyPaperTone
    let url: String
}


private struct InkClearResult: Encodable {
    let documentId: UUID
    let pageIndex: Int
    let removed: Int
}
