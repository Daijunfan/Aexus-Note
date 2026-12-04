import Foundation
import PDFKit
import AexusCore

enum StudyCommands {
    static let rootHelp = """
    USAGE:
      aexus study <action> [options]

    ACTIONS:
      docs                              List all Study Studio documents
      import <filePath> [--title <t>] [--pages <N>] [--format pdf|epub|markdown|text]
      get <docId>                       Show document details, excerpts & flashcard summary
      rename <docId> --title <title>
      remove <docId>                    Remove the document and its study data from the library
      progress <docId> [--page <index>] [--progress <0…1>] [--paper-tone paper|sepia|dark]
      bookmarks <docId>
      bookmark-add <docId> [--page <index>] [--chapter <id>] [--label <text>]
      bookmark-remove <docId> <bookmarkId>
      ink-list <docId> [--page <index>]
      ink-add <docId> [--page <index>] (--points <JSON> | --file <path|->)
          [--tool pen|highlighter] [--color <hex>] [--width <points>] [--opacity <0.05…1>]
      ink-undo <docId> [--page <index>]
      ink-clear <docId> [--page <index>]
      search <docId> <query> [--page <index>]   Search all matches in the original document text
      excerpts <docId> [--page <zero-based index>] [--query <q>]
      source <excerptId> [--url]        Read the excerpt, page or chapter, and original location
      note <excerptId> [--folder <id>] [--existing]
      mindmap <docId> [--excerpt <id>] [--existing]
      excerpt-add <docId> [--title <t>] [--quote <q>] [--comment <c>] [--page <N>] [--color <#hex>] [--parent <id>] [--tags <a,b>] [--make-card]
      excerpt-update <excerptId> [--title <t>] [--quote <q>] [--comment <c>] [--color <#hex>] [--tags <a,b>] [--collapsed | --expanded]
      excerpt-delete <excerptId> [--subtree]
      excerpt-import <docId> <outline.md | -> [--page <index>] [--parent <excerptId>]
      excerpt-merge <keepExcerptId> <excerptId> [<excerptId> ...]
      excerpt-move <excerptId> [--parent <excerptId> | --root] [--index <zero-based index>]
      flashcards [--doc <docId>] [--deck <name>] [--due] [--add --front <f> [--back <b>] [--excerpt <id>]]
      flashcard-update <cardId> [--front <text>] [--back <text>] [--cloze <text>] [--deck <name>]
      flashcard-delete <cardId>
      flashcard-generate <docId> [--excerpt <excerptId>] [--deck <name>]
      review <cardId> --rating <again|hard|good|easy|1|2|3|4>
      review-undo <cardId>
      export <docId> [--format md|tsv|csv|html|pdf-report|annotated-pdf] [--out <path>]
          PDF formats require --out. With pdf-report, use [--no-comments] [--excerpt <rootId>].

    --page uses zero-based indices. Ink write, undo, and clear default to the current page.
    Search always includes a page link and adds a PDF match rectangle when PDFKit verifies it.
    Ink points are a JSON array such as [{"x":0.2,"y":0.3,"pressure":0.7}].
    Coordinates are normalized from the top-left of the page. Pressure is optional.
    Excerpt add/update also take --chapter <id>, --rect <x,y,width,height>,
    and --kind highlight|underline|strikethrough|box|snapshot|card. Snapshot uses a PDF page and --rect.
    """

    struct StudyDocDetailPayload: Encodable {
        let document: StudyDocument
        let excerpts: [StudyExcerpt]
        let flashcards: [StudyFlashcard]
    }

    struct StudyReviewPayload: Encodable {
        let card: StudyFlashcard
        let rating: String
        let previousState: String
        let newState: String
        let previousStability: Double
        let newStability: Double
        let scheduledDays: Double
        let formattedNextInterval: String
    }

    static func run(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(rootHelp); return }
            throw CLIError.usage("Missing study action. Run 'aexus study --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(rootHelp); return }

        let repo = try ctx.studyRepository()

        switch action {
        case "docs":
            _ = try CLIArgumentParser.parseSubcommandArgs(rest)
            let docs = try repo.fetchAllDocuments()
            ctx.emitSuccess(docs) {
                if docs.isEmpty { return "No study documents." }
                return docs.map { d in
                    "\(d.id.uuidString)\t\(d.title)\t[\(d.format.badgeLabel)]\t\(d.pageCount)p\t\(d.progressBadgeText)"
                }.joined(separator: "\n")
            }

        case "import":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "pages", "format", "folder"],
                boolFlags: ["copy"]
            )
            guard let pathRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study import <filePath> [--title <t>] [--pages <N>] [--format pdf|epub|html|web|markdown|text|richtext|image]")
            }
            let srcURL = DatabaseManager.resolveEnvironmentPath(pathRaw, isDirectory: false)
            guard FileManager.default.fileExists(atPath: srcURL.path) else {
                throw CLIError.notFound("Study document file not found: \(srcURL.path)")
            }

            let format: StudyDocumentFormat
            if let rawFmt = parsed.values["format"] {
                switch rawFmt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "pdf": format = .pdf
                case "epub": format = .epub
                case "html", "htm", "xhtml", "webarchive": format = .html
                case "web", "url", "webpage": format = .web
                case "markdown", "md", "mdown": format = .markdown
                case "text", "txt", "plain", "plaintext": format = .plainText
                case "richtext", "rtf", "rtfd", "docx", "doc": format = .richText
                case "image", "img", "png", "jpg", "jpeg", "webp": format = .image
                default:
                    throw CLIError.usage("Unsupported study import format '\(rawFmt)'. Expected: pdf, epub, html, web, markdown, text, richtext, image.")
                }
            } else {
                format = StudyDocumentFormat.infer(from: srcURL)
            }

            let pageCount: Int
            if format == .pdf {
                guard let pdf = PDFDocument(url: srcURL), pdf.pageCount > 0 else {
                    throw CLIError.usage("Invalid or corrupt PDF file: \(srcURL.lastPathComponent)")
                }
                if let explicitPages = parsed.values["pages"].flatMap(Int.init), explicitPages > 0 {
                    pageCount = explicitPages
                } else {
                    pageCount = pdf.pageCount
                }
            } else if let explicitPages = parsed.values["pages"].flatMap(Int.init), explicitPages > 0 {
                pageCount = explicitPages
            } else {
                let book = StudyFlowBook.load(from: srcURL, format: format, fallbackTitle: srcURL.deletingPathExtension().lastPathComponent)
                pageCount = max(1, book?.chapters.count ?? 0)
            }

            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let title = parsed.values["title"] ?? srcURL.deletingPathExtension().lastPathComponent
            let documentsDir = ctx.attachmentsBaseURL.appendingPathComponent("StudyLibrary/Documents", isDirectory: true)
            try FileManager.default.createDirectory(at: documentsDir, withIntermediateDirectories: true)
            let managedDest = documentsDir.appendingPathComponent("\(UUID().uuidString)-\(srcURL.lastPathComponent)")
            try FileManager.default.copyItem(at: srcURL, to: managedDest)

            let doc: StudyDocument
            do {
                doc = try repo.createDocument(
                    title: title,
                    filePath: managedDest.path,
                    format: format,
                    pageCount: pageCount,
                    folderId: folderId
                )
            } catch {
                try? FileManager.default.removeItem(at: managedDest)
                throw error
            }
            ctx.notifyMutation(entity: "study_document")
            ctx.emitSuccess(doc) { "\(doc.id.uuidString)\t\(doc.title)\t[\(doc.format.badgeLabel)]\t\(doc.pageCount)p" }

        case "get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study get <docId>")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "study document")
            guard let doc = try repo.fetchDocument(id: id) else {
                throw CLIError.notFound("Study document not found: \(id.uuidString)")
            }
            let excerpts = try repo.fetchExcerpts(documentId: id)
            let flashcards = try repo.fetchAllFlashcards(documentId: id)
            let payload = StudyDocDetailPayload(document: doc, excerpts: excerpts, flashcards: flashcards)
            ctx.emitSuccess(payload) {
                [
                    "ID:         \(doc.id.uuidString)",
                    "Title:      \(doc.title)",
                    "Format:     \(doc.format.displayName) (\(doc.pageCount) pages)",
                    "File:       \(doc.filePath)",
                    "Excerpts:   \(excerpts.count)",
                    "Flashcards: \(flashcards.count)"
                ].joined(separator: "\n")
            }

        case "excerpts":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["page", "query"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study excerpts <docId> [--page <N>] [--query <q>]")
            }
            let docId = try CLIContext.parseUUID(idRaw, label: "study document")
            guard try repo.fetchDocument(id: docId) != nil else {
                throw CLIError.notFound("Study document not found: \(docId.uuidString)")
            }
            let excerpts: [StudyExcerpt]
            if let query = parsed.values["query"], !query.isEmpty {
                excerpts = try repo.searchExcerpts(query: query, documentId: docId)
            } else if let pageRaw = parsed.values["page"], let page = Int(pageRaw) {
                excerpts = try repo.fetchExcerpts(documentId: docId, pageIndex: page)
            } else {
                excerpts = try repo.fetchExcerpts(documentId: docId)
            }
            ctx.emitSuccess(excerpts) {
                if excerpts.isEmpty { return "No excerpts." }
                return excerpts.map { ex in
                    "\(ex.id.uuidString)\t[\(ex.pageBadgeText)]\t\(ex.displayTitle)\t(\(ex.colorHex))"
                }.joined(separator: "\n")
            }

        case "ink-list", "ink-add", "ink-undo", "ink-clear":
            try runInkAction(action, args: rest, repo: repo, ctx: ctx)

        case "search", "source", "note", "mindmap", "rename", "remove", "progress", "bookmarks",
             "bookmark-add", "bookmark-remove", "flashcard-update", "flashcard-delete",
             "flashcard-generate", "review-undo", "excerpt-move", "excerpt-import", "excerpt-merge":
            try runLibraryAction(action, args: rest, repo: repo, ctx: ctx)

        case "excerpt-add":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "quote", "comment", "page", "color", "parent", "tags", "deck", "chapter", "rect", "kind", "style"],
                boolFlags: ["make-card"]
            )
            guard let docRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study excerpt-add <docId> [--title <t>] [--quote <q>] [--comment <c>] [--page <N>] [--color <#hex>] [--parent <id>] [--tags <a,b>] [--make-card]")
            }
            let docId = try CLIContext.parseUUID(docRaw, label: "study document")
            guard let document = try repo.fetchDocument(id: docId) else {
                throw CLIError.notFound("Study document not found: \(docId.uuidString)")
            }
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent excerpt") }
            let pageIndex = try pageIndex(parsed.values["page"], count: document.pageCount) ?? 0
            let tags = (parsed.values["tags"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let kind = try excerptKind(parsed.values["kind"] ?? parsed.values["style"]) ?? .text
            var excerpt = StudyExcerpt(
                documentId: docId,
                parentId: parentId,
                kind: kind,
                pageIndex: pageIndex,
                rect: try sourceRect(parsed.values["rect"]),
                chapterId: parsed.values["chapter"],
                quoteText: parsed.values["quote"] ?? "",
                cardTitle: parsed.values["title"] ?? "",
                commentText: parsed.values["comment"] ?? "",
                colorHex: StudyHighlightPalette.normalizedHex(parsed.values["color"]),
                tags: tags
            )
            if kind == .rectSnapshot {
                try captureSnapshot(for: &excerpt, in: document, ctx: ctx, useExtractedQuote: parsed.values["quote"] == nil)
            }
            let saved: StudyExcerpt
            do {
                saved = try repo.createExcerpt(excerpt)
            } catch {
                if let path = excerpt.snapshotImagePath { try? FileManager.default.removeItem(atPath: path) }
                throw error
            }
            if parsed.flags.contains("make-card") {
                let cards = ClozeParser.makeFlashcards(
                    from: saved,
                    deckName: parsed.values["deck"] ?? document.title,
                    autoClozePlainExcerpts: true
                )
                try repo.saveFlashcardsBatch(cards)
                ctx.notifyMutation(entity: "study_flashcard")
            }
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t[\(saved.pageBadgeText)]\t\(saved.displayTitle)" }

        case "excerpt-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "quote", "comment", "color", "tags", "page", "chapter", "rect", "kind", "style"],
                boolFlags: ["collapsed", "expanded"]
            )
            guard let exRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study excerpt-update <excerptId> [--title <t>] [--quote <q>] [--comment <c>] [--color <#hex>] [--tags <a,b>]")
            }
            let exId = try CLIContext.parseUUID(exRaw, label: "excerpt")
            guard var ex = try repo.fetchExcerpt(id: exId) else {
                throw CLIError.notFound("Study excerpt not found: \(exId.uuidString)")
            }
            let original = ex
            if let kind = try excerptKind(parsed.values["kind"] ?? parsed.values["style"]) { ex.kind = kind }
            if parsed.flags.contains("collapsed") && parsed.flags.contains("expanded") {
                throw CLIError.usage("Choose either --collapsed or --expanded.")
            }
            if parsed.flags.contains("collapsed") { ex.isCollapsed = true }
            if parsed.flags.contains("expanded") { ex.isCollapsed = false }
            if let title = parsed.values["title"] { ex.cardTitle = title }
            if let quote = parsed.values["quote"] { ex.quoteText = quote }
            if let comment = parsed.values["comment"] { ex.commentText = comment }
            if let color = parsed.values["color"] { ex.colorHex = StudyHighlightPalette.normalizedHex(color) }
            if let raw = parsed.values["page"], let document = try repo.fetchDocument(id: ex.documentId),
               let page = try pageIndex(raw, count: document.pageCount) { ex.pageIndex = page }
            if let chapter = parsed.values["chapter"] { ex.chapterId = chapter.isEmpty ? nil : chapter }
            if let rect = parsed.values["rect"] { ex.rect = rect.isEmpty ? nil : try sourceRect(rect) }
            if let tagsRaw = parsed.values["tags"] {
                ex.tags = tagsRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            if ex.kind == .rectSnapshot {
                if original.kind != .rectSnapshot || ex.pageIndex != original.pageIndex || ex.rect != original.rect {
                    guard let document = try repo.fetchDocument(id: ex.documentId) else {
                        throw CLIError.notFound("Study document not found: \(ex.documentId.uuidString)")
                    }
                    try captureSnapshot(for: &ex, in: document, ctx: ctx,
                                        useExtractedQuote: parsed.values["quote"] == nil && ex.quoteText.isEmpty)
                }
            } else {
                ex.snapshotImagePath = nil
            }
            let saved: StudyExcerpt
            do {
                saved = try repo.saveExcerpt(ex, preserveUpdatedAt: parsed.values.isEmpty)
            } catch {
                if let path = ex.snapshotImagePath, path != original.snapshotImagePath {
                    try? FileManager.default.removeItem(atPath: path)
                }
                throw error
            }
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.displayTitle)" }

        case "excerpt-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["subtree"])
            guard let exRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study excerpt-delete <excerptId> [--subtree]")
            }
            let exId = try CLIContext.parseUUID(exRaw, label: "excerpt")
            guard try repo.fetchExcerpt(id: exId) != nil else {
                throw CLIError.notFound("Study excerpt not found: \(exId.uuidString)")
            }
            try repo.deleteExcerpt(id: exId, deleteSubtree: parsed.flags.contains("subtree"))
            ctx.notifyMutation(entity: "study_excerpt")
            ctx.emitSuccess(["deletedId": exId.uuidString]) { "Deleted excerpt \(exId.uuidString)" }

        case "flashcards":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["doc", "deck", "front", "back", "excerpt"],
                boolFlags: ["due", "add"]
            )
            var docId = try parsed.values["doc"].map { try CLIContext.parseUUID($0, label: "study document") }
            let excerptId = try parsed.values["excerpt"].map { try CLIContext.parseUUID($0, label: "excerpt") }
            let deck = parsed.values["deck"]

            if parsed.flags.contains("add") || parsed.values["front"] != nil {
                if let excerptId {
                    guard let excerpt = try repo.fetchExcerpt(id: excerptId) else {
                        throw CLIError.notFound("Study excerpt not found: \(excerptId.uuidString)")
                    }
                    guard docId == nil || docId == excerpt.documentId else {
                        throw CLIError.usage("The excerpt belongs to a different study document.")
                    }
                    docId = excerpt.documentId
                }
                let document = try docId.flatMap { try repo.fetchDocument(id: $0) }
                if docId != nil && document == nil {
                    throw CLIError.notFound("Study document not found.")
                }
                guard let front = parsed.values["front"], !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw CLIError.usage("Usage: aexus study flashcards --add --front <text> [--back <text>] [--doc <docId>] [--deck <name>]")
                }
                let cards = ClozeParser.expandToFlashcards(
                    text: front,
                    extraBack: parsed.values["back"] ?? "",
                    documentId: docId,
                    excerptId: excerptId,
                    deckName: deck ?? document?.title ?? "Default"
                )
                try repo.saveFlashcardsBatch(cards)
                ctx.notifyMutation(entity: "study_flashcard")
                ctx.emitSuccess(cards) {
                    cards.map { "\($0.id.uuidString)\t[\($0.deckName)]\t\($0.front)" }.joined(separator: "\n")
                }
                return
            }

            let cards: [StudyFlashcard]
            if parsed.flags.contains("due") {
                cards = try repo.fetchDueFlashcards(asOf: Date(), documentId: docId, deckName: deck, limit: 500)
            } else {
                cards = try repo.fetchAllFlashcards(documentId: docId, deckName: deck)
            }
            let matchingCards = excerptId.map { id in cards.filter { $0.excerptId == id } } ?? cards
            ctx.emitSuccess(matchingCards) {
                if matchingCards.isEmpty { return "No flashcards." }
                return matchingCards.map { c in
                    "\(c.id.uuidString)\t[\(c.state.displayName)] [\(c.deckName)]\t\(c.front)\t->\t\(c.back.replacingOccurrences(of: "\n", with: " "))"
                }.joined(separator: "\n")
            }

        case "review":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["rating"])
            guard let cardRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study review <cardId> --rating <again|hard|good|easy|1|2|3|4>")
            }
            guard let ratingRaw = parsed.values["rating"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil),
                  let rating = parseRating(ratingRaw) else {
                throw CLIError.usage("Missing or invalid --rating. Expected: again|hard|good|easy or 1..4.")
            }
            let cardId = try CLIContext.parseUUID(cardRaw, label: "flashcard")
            guard let card = try repo.fetchFlashcard(id: cardId) else {
                throw CLIError.notFound("Flashcard not found: \(cardId.uuidString)")
            }

            let now = Date()
            let (saved, log) = try repo.recordFlashcardReview(card: card, rating: rating, now: now)
            ctx.notifyMutation(entity: "study_flashcard")

            let nextInterval = FSRSScheduler.formatInterval(from: now, to: saved.dueAt)
            let payload = StudyReviewPayload(
                card: saved,
                rating: rating.displayName,
                previousState: log.previousState.rawValue,
                newState: log.newState.rawValue,
                previousStability: log.previousStability,
                newStability: log.newStability,
                scheduledDays: log.scheduledDays,
                formattedNextInterval: nextInterval
            )
            ctx.emitSuccess(payload) {
                "Reviewed \(saved.id.uuidString) [\(rating.displayName)]: \(log.previousState.displayName) -> \(log.newState.displayName), stability=\(String(format: "%.2f", saved.stability)), next=\(nextInterval)"
            }

        case "export":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format", "out", "excerpt"], boolFlags: ["no-comments"])
            guard let docRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus study export <docId> [--format md|tsv|csv|html|pdf-report|annotated-pdf] [--out <path>]")
            }
            let docId = try CLIContext.parseUUID(docRaw, label: "study document")
            guard let doc = try repo.fetchDocument(id: docId) else {
                throw CLIError.notFound("Study document not found: \(docId.uuidString)")
            }
            let excerpts = try repo.fetchExcerpts(documentId: docId)
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "md").lowercased()
            if fmt == "pdf-report" || fmt == "annotated-pdf" {
                guard let path = parsed.values["out"], !path.isEmpty else {
                    throw CLIError.usage("Usage: aexus study export <docId> --format \(fmt) --out <path>")
                }
                let data: Data
                if fmt == "pdf-report" {
                    var reportExcerpts = excerpts
                    if let raw = parsed.values["excerpt"] {
                        let rootId = try CLIContext.parseUUID(raw, label: "root excerpt")
                        guard excerpts.contains(where: { $0.id == rootId }) else {
                            throw CLIError.notFound("The report root excerpt is not in this document.")
                        }
                        let subtree = StudyRepository.collectSubtreeIds(rootId: rootId, excerpts: excerpts)
                        reportExcerpts = excerpts.filter { subtree.contains($0.id) }
                    }
                    data = StudyPDFReport.renderPDFReportData(
                        documentTitle: doc.title, nodes: reportExcerpts.map { StudyTreeNodeInput(excerpt: $0) },
                        includeComments: !parsed.flags.contains("no-comments")
                    )
                    guard !data.isEmpty else { throw CLIError.runtime("Could not render the study report.") }
                } else {
                    guard doc.format == .pdf,
                          let annotated = StudyPDFSourceGeometry.annotatedPDF(from: doc.fileURL, excerpts: excerpts) else {
                        throw CLIError.usage("Annotated export requires a readable PDF document.")
                    }
                    data = annotated
                }
                let url = DatabaseManager.resolveEnvironmentPath(path, isDirectory: false)
                guard url.resolvingSymlinksInPath() != doc.fileURL.resolvingSymlinksInPath() else {
                    throw CLIError.usage("Use a different output file to preserve the source PDF.")
                }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                ctx.emitSuccess(["documentId": docId.uuidString, "format": fmt, "path": url.path]) { url.path }
                return
            }
            let cards = try repo.fetchAllFlashcards(documentId: docId)
            let output: String
            switch fmt {
            case "md", "markdown":
                output = CLIStudyExporter.buildMarkdown(document: doc, excerpts: excerpts, flashcards: cards)
            case "tsv":
                output = CLIStudyExporter.buildAnkiTSV(flashcards: cards)
            case "csv":
                output = CLIStudyExporter.buildAnkiCSV(flashcards: cards)
            case "html":
                output = CLIStudyExporter.buildHTMLReport(document: doc, excerpts: excerpts, flashcards: cards)
            default:
                throw CLIError.usage("Unsupported study export format '\(fmt)'. Expected: md, tsv, csv, html, pdf-report, annotated-pdf.")
            }
            try CLIContext.writeOutputIfNeeded(output, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: output, jsonPayload: ["documentId": docId.uuidString, "format": fmt, "content": output])

        default:
            throw CLIError.usage("Unknown study action '\(action)'. Run 'aexus study --help'.")
        }
    }

    private static func excerptKind(_ raw: String?) throws -> StudyExcerptKind? {
        guard let raw else { return nil }
        switch raw.lowercased() {
        case "highlight", "text": return .text
        case "underline": return .underline
        case "strikethrough": return .strikethrough
        case "box": return .box
        case "snapshot", "rectsnapshot", "rect_snapshot": return .rectSnapshot
        case "card", "notecard", "note_card": return .noteCard
        default: throw CLIError.usage("--kind must be highlight, underline, strikethrough, box, snapshot or card.")
        }
    }

    private static func captureSnapshot(
        for excerpt: inout StudyExcerpt, in document: StudyDocument, ctx: CLIContext, useExtractedQuote: Bool
    ) throws {
        guard document.format == .pdf, let rect = excerpt.rect else {
            throw CLIError.usage("Snapshot excerpts require a PDF and --rect x,y,width,height.")
        }
        guard let pdf = PDFDocument(url: document.fileURL), let page = pdf.page(at: excerpt.pageIndex),
              let captured = StudyPDFSourceGeometry.captureSnapshotPNG(from: page, normalizedRect: rect) else {
            throw CLIError.usage("Could not capture the specified PDF page and area.")
        }
        let directory = ctx.attachmentsBaseURL.appendingPathComponent("StudyLibrary/Snapshots", isDirectory: true)
        guard let path = StudyPDFSourceGeometry.saveSnapshotPNG(
            captured.pngData, documentId: document.id, pageIndex: excerpt.pageIndex, in: directory
        ) else {
            throw DatabaseError.executionFailed("Could not write the PDF snapshot.")
        }
        excerpt.snapshotImagePath = path
        if useExtractedQuote { excerpt.quoteText = captured.extractedText }
    }

    private static func parseRating(_ raw: String) -> FlashcardRating? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let direct = FlashcardRating(rawValue: lower) { return direct }
        if let num = Int(lower) { return FlashcardRating(gradeValue: num) }
        return nil
    }
}

private enum CLIStudyExporter {
    static func buildMarkdown(document: StudyDocument, excerpts: [StudyExcerpt], flashcards: [StudyFlashcard]) -> String {
        var markdown = StudyMarkdownReport.markdown(
            documentTitle: document.title, nodes: excerpts.map { StudyTreeNodeInput(excerpt: $0) }, excerpts: excerpts
        )
        if let firstLineEnd = markdown.firstIndex(of: "\n") {
            let format = "\n\n- Format: \(document.format.displayName) (\(document.pageCount) pages)"
            markdown.insert(contentsOf: format, at: firstLineEnd)
        }
        if !flashcards.isEmpty {
            markdown += "\n## Flashcards (\(flashcards.count))\n\n"
            for card in flashcards {
                markdown += "- **Q:** \(card.front)\n"
                markdown += "  **A:** \(card.back.replacingOccurrences(of: "\n", with: " "))\n"
            }
        }
        return markdown
    }

    static func buildAnkiTSV(flashcards: [StudyFlashcard]) -> String {
        flashcards.map { c in
            let f = c.front.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "<br>")
            let b = c.back.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "<br>")
            return "\(f)\t\(b)\t\(c.deckName)"
        }.joined(separator: "\n") + (flashcards.isEmpty ? "" : "\n")
    }

    static func buildAnkiCSV(flashcards: [StudyFlashcard]) -> String {
        func csvEscape(_ s: String) -> String {
            "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        let header = "front,back,deck,state,stability,difficulty"
        let rows = flashcards.map { c in
            [csvEscape(c.front), csvEscape(c.back), csvEscape(c.deckName), csvEscape(c.state.rawValue), String(format: "%.2f", c.stability), String(format: "%.2f", c.difficulty)].joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    static func buildHTMLReport(document: StudyDocument, excerpts: [StudyExcerpt], flashcards: [StudyFlashcard]) -> String {
        let esc = DrawioLabelSanitizer.escapeHTMLText
        var body = "<h1>\(esc(document.title))</h1>\n"
        for ex in excerpts {
            body += "<article><h3>[\(esc(ex.pageBadgeText))] \(esc(ex.displayTitle))</h3>"
            if !ex.quoteText.isEmpty { body += "<blockquote>\(esc(ex.quoteText))</blockquote>" }
            if !ex.commentText.isEmpty { body += "<p>\(esc(ex.commentText))</p>" }
            body += "</article>\n"
        }
        if !flashcards.isEmpty {
            body += "<h2>Flashcards</h2><ul>"
            for c in flashcards {
                body += "<li><strong>\(esc(c.front))</strong>: \(esc(c.back))</li>"
            }
            body += "</ul>\n"
        }
        return "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(esc(document.title))</title></head><body>\(body)</body></html>\n"
    }
}
