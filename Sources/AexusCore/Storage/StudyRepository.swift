import Foundation

/// Thread-safe SQLite repository managing Study Studio documents (`study_documents`),
/// hierarchical excerpts & area snapshots (`study_excerpts`), pressure-sensitive ink strokes (`study_ink_strokes`),
/// and FSRS spaced-repetition flashcards (`study_flashcards`).
public final class StudyRepository: @unchecked Sendable {
    public let database: DatabaseManager

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    public init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - 1. Study Documents CRUD (`study_documents`)

    public func fetchAllDocuments() throws -> [StudyDocument] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, title, file_path, format, page_count, current_page,
                       reading_progress, paper_tone, folder_id, linked_mindmap_id,
                       linked_note_id, metadata_json, created_at, updated_at,
                       source_url, file_extension
                FROM study_documents
                ORDER BY updated_at DESC, created_at DESC;
                """,
                map: Self.mapDocument
            )
        }
    }

    public func fetchDocument(id: UUID) throws -> StudyDocument? {
        try database.read { conn in
            try conn.queryOne(
                """
                SELECT id, title, file_path, format, page_count, current_page,
                       reading_progress, paper_tone, folder_id, linked_mindmap_id,
                       linked_note_id, metadata_json, created_at, updated_at,
                       source_url, file_extension
                FROM study_documents
                WHERE id = ?;
                """,
                params: [.uuid(id)],
                map: Self.mapDocument
            )
        }
    }

    @discardableResult
    public func createDocument(
        title: String,
        filePath: String,
        format: StudyDocumentFormat? = nil,
        pageCount: Int = 1,
        paperTone: StudyPaperTone = .paper,
        folderId: UUID? = nil,
        linkedMindmapId: UUID? = nil,
        linkedNoteId: UUID? = nil,
        metadata: StudyDocumentMetadata? = nil,
        sourceURL: String? = nil,
        fileExtension: String? = nil
    ) throws -> StudyDocument {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
        let effectiveTitle = trimmedTitle.isEmpty ? (fallbackTitle.isEmpty ? "Untitled Document" : fallbackTitle) : trimmedTitle
        let now = Date()

        let resolvedSourceURL = sourceURL ?? metadata?.sourceURL
        let resolvedExt = fileExtension ?? metadata?.fileExtension

        var doc = StudyDocument(
            id: UUID(),
            title: effectiveTitle,
            filePath: filePath,
            format: format ?? StudyDocumentFormat.infer(fromPath: filePath),
            pageCount: max(1, pageCount),
            currentPage: 0,
            readingProgress: 0.0,
            paperTone: paperTone,
            folderId: folderId,
            linkedMindmapId: linkedMindmapId,
            linkedNoteId: linkedNoteId,
            createdAt: now,
            updatedAt: now,
            sourceURL: resolvedSourceURL,
            fileExtension: resolvedExt
        )
        if var metadata {
            if metadata.sourceURL == nil { metadata.sourceURL = doc.sourceURL }
            if metadata.fileExtension == nil { metadata.fileExtension = doc.fileExtension }
            doc.metadata = metadata
        }
        return try saveDocument(doc, preserveUpdatedAt: true)
    }

    @discardableResult
    public func saveDocument(_ document: StudyDocument, preserveUpdatedAt: Bool = false) throws -> StudyDocument {
        var updated = document
        let cleanTitle = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.title = cleanTitle.isEmpty ? "Untitled Document" : cleanTitle
        updated.pageCount = max(1, updated.pageCount)
        updated.currentPage = min(max(0, updated.currentPage), max(0, updated.pageCount - 1))
        updated.readingProgress = min(1.0, max(0.0, updated.readingProgress.isFinite ? updated.readingProgress : 0.0))
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }

        try database.inTransaction { conn in
            updated.folderId = try Self.validatedFolderId(updated.folderId, on: conn)
            updated.linkedNoteId = try Self.validatedNoteId(updated.linkedNoteId, on: conn)
            try Self.upsertDocument(updated, on: conn)
        }
        return updated
    }

    public func updateReadingPosition(
        documentId: UUID,
        currentPage: Int,
        readingProgress: Double,
        paperTone: StudyPaperTone? = nil
    ) throws {
        let clampedPage = max(0, currentPage)
        let clampedProgress = min(1.0, max(0.0, readingProgress.isFinite ? readingProgress : 0.0))
        let now = Date()

        try database.perform { conn in
            if let paperTone {
                try conn.run(
                    """
                    UPDATE study_documents
                    SET current_page = ?, reading_progress = ?, paper_tone = ?, updated_at = ?
                    WHERE id = ?;
                    """,
                    params: [
                        .int(Int64(clampedPage)),
                        .double(clampedProgress),
                        .text(paperTone.rawValue),
                        .date(now),
                        .uuid(documentId)
                    ]
                )
            } else {
                try conn.run(
                    """
                    UPDATE study_documents
                    SET current_page = ?, reading_progress = ?, updated_at = ?
                    WHERE id = ?;
                    """,
                    params: [
                        .int(Int64(clampedPage)),
                        .double(clampedProgress),
                        .date(now),
                        .uuid(documentId)
                    ]
                )
            }
        }
    }

    public func updatePaperTone(documentId: UUID, to tone: StudyPaperTone) throws {
        _ = try database.perform { conn in
            try conn.run("UPDATE study_documents SET paper_tone = ?, updated_at = ? WHERE id = ?;",
                         params: [.text(tone.rawValue), .date(Date()), .uuid(documentId)])
        }
    }

    public func updateSourceURL(documentId: UUID, sourceURL: String?) throws {
        let normalized = sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = (normalized?.isEmpty == false) ? normalized : nil
        _ = try database.perform { conn in
            try conn.run(
                "UPDATE study_documents SET source_url = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalText(clean), .date(Date()), .uuid(documentId)]
            )
        }
    }

    public func deleteDocument(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run(
                """
                WITH removed(kind, entity_id) AS (
                    SELECT 'studyDocument', ?
                    UNION ALL SELECT 'studyExcerpt', id FROM study_excerpts WHERE document_id = ?
                    UNION ALL SELECT 'studyFlashcard', id FROM study_flashcards WHERE document_id = ?
                )
                DELETE FROM entity_cross_links WHERE EXISTS (
                    SELECT 1 FROM removed
                    WHERE (entity_cross_links.source_kind = removed.kind AND entity_cross_links.source_id = removed.entity_id)
                       OR (entity_cross_links.target_kind = removed.kind AND entity_cross_links.target_id = removed.entity_id)
                );
                """,
                params: [.uuid(id), .uuid(id), .uuid(id)]
            )
            try conn.run(
                "DELETE FROM metadata WHERE key IN (SELECT ? || id FROM study_flashcards WHERE document_id = ?);",
                params: [.text(Self.lastReviewPrefix), .uuid(id)]
            )
            try conn.run("DELETE FROM study_documents WHERE id = ?;", params: [.uuid(id)])
        }
    }

    public func renameDocument(id: UUID, title: String) throws -> StudyDocument? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        _ = try database.perform { conn in
            try conn.run("UPDATE study_documents SET title = ?, updated_at = ? WHERE id = ?;",
                         params: [.text(clean), .date(Date()), .uuid(id)])
        }
        return try fetchDocument(id: id)
    }

    func bindMindMap(_ mapId: UUID, to documentId: UUID, topics: [UUID: UUID]) throws {
        try database.inTransaction { conn in
            try conn.run("UPDATE study_documents SET linked_mindmap_id = ? WHERE id = ?;",
                         params: [.uuid(mapId), .uuid(documentId)])
            for (excerptId, topicId) in topics {
                try conn.run("UPDATE study_excerpts SET linked_mindmap_node_id = ? WHERE id = ? AND document_id = ?;",
                             params: [.uuid(topicId), .uuid(excerptId), .uuid(documentId)])
            }
        }
    }

    public func bookmarks(documentId: UUID) throws -> [StudyBookmark] {
        try editBookmarks(documentId: documentId) { _ in }
    }

    @discardableResult
    public func addBookmark(_ bookmark: StudyBookmark, documentId: UUID) throws -> StudyBookmark {
        let bookmarks = try editBookmarks(documentId: documentId) { bookmarks in
            if let index = bookmarks.firstIndex(where: { $0.pageIndex == bookmark.pageIndex }) {
                bookmarks[index].label = bookmark.label
                if let chapterId = bookmark.chapterId { bookmarks[index].chapterId = chapterId }
            } else {
                bookmarks.append(bookmark)
            }
        }
        return bookmarks.first(where: { $0.pageIndex == bookmark.pageIndex }) ?? bookmark
    }

    @discardableResult
    public func removeBookmark(id: UUID, documentId: UUID) throws -> Bool {
        var removed = false
        _ = try editBookmarks(documentId: documentId) { bookmarks in
            if let index = bookmarks.firstIndex(where: { $0.id == id }) {
                bookmarks.remove(at: index)
                removed = true
            }
        }
        return removed
    }

    private func editBookmarks(documentId: UUID, _ edit: (inout [StudyBookmark]) -> Void) throws -> [StudyBookmark] {
        let key = "aexus.study.reader.bookmarks.\(documentId.uuidString)"
        let legacyData = UserDefaults.standard.data(forKey: key)
            ?? UserDefaults(suiteName: "com.aexus.notes")?.data(forKey: key)
        let legacy = legacyData.flatMap { try? JSONDecoder().decode([StudyBookmark].self, from: $0) }
        let migratedKey = "readerBookmarksMigrated"
        return try database.inTransaction { conn in
            guard let raw = try conn.queryOne("SELECT metadata_json FROM study_documents WHERE id = ?;",
                                             params: [.uuid(documentId)], map: { $0.string(0) }) else {
                throw DatabaseError.invalidData("Study document not found: \(documentId.uuidString)")
            }
            var metadata = (try? Self.makeDecoder().decode(StudyDocumentMetadata.self, from: Data(raw.utf8))) ?? StudyDocumentMetadata()
            let original = metadata
            if metadata.customValues[migratedKey] == nil, let legacy {
                var byPage = Dictionary(metadata.bookmarks.map { ($0.pageIndex, $0) }, uniquingKeysWith: { first, _ in first })
                for bookmark in legacy { byPage[bookmark.pageIndex] = bookmark }
                metadata.bookmarks = Array(byPage.values)
                metadata.customValues[migratedKey] = "1"
            }
            edit(&metadata.bookmarks)
            metadata.bookmarks.sort { $0.pageIndex < $1.pageIndex }
            if metadata != original {
                let raw = String(decoding: try Self.makeEncoder().encode(metadata), as: UTF8.self)
                try conn.run("UPDATE study_documents SET metadata_json = ? WHERE id = ?;",
                             params: [.text(raw), .uuid(documentId)])
            }
            return metadata.bookmarks
        }
    }

    // MARK: - 2. Excerpts & Hierarchical Outline Tree (`study_excerpts`)

    public func fetchExcerpts(documentId: UUID) throws -> [StudyExcerpt] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                """
                SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                       quote_text, card_title, comment_text, color_hex, tags_json,
                       snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                       linked_mindmap_node_id, created_at, updated_at
                FROM study_excerpts
                WHERE document_id = ?
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.uuid(documentId)]
            ) { try Self.mapExcerpt($0, decoder: decoder) }
        }
    }

    public func fetchExcerpts(documentId: UUID, pageIndex: Int) throws -> [StudyExcerpt] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                """
                SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                       quote_text, card_title, comment_text, color_hex, tags_json,
                       snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                       linked_mindmap_node_id, created_at, updated_at
                FROM study_excerpts
                WHERE document_id = ? AND page_index = ?
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.uuid(documentId), .int(Int64(max(0, pageIndex)))]
            ) { try Self.mapExcerpt($0, decoder: decoder) }
        }
    }

    public func fetchAllExcerpts() throws -> [StudyExcerpt] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                """
                SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                       quote_text, card_title, comment_text, color_hex, tags_json,
                       snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                       linked_mindmap_node_id, created_at, updated_at
                FROM study_excerpts
                ORDER BY document_id ASC, sort_order ASC, created_at ASC;
                """
            ) { try Self.mapExcerpt($0, decoder: decoder) }
        }
    }

    public func fetchExcerpt(id: UUID) throws -> StudyExcerpt? {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.queryOne(
                """
                SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                       quote_text, card_title, comment_text, color_hex, tags_json,
                       snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                       linked_mindmap_node_id, created_at, updated_at
                FROM study_excerpts
                WHERE id = ?;
                """,
                params: [.uuid(id)]
            ) { try Self.mapExcerpt($0, decoder: decoder) }
        }
    }

    /// Creates a new excerpt and appends it cleanly to the end of its sibling group when `assignNextSortOrder` is true.
    @discardableResult
    public func createExcerpt(
        _ excerpt: StudyExcerpt,
        assignNextSortOrder: Bool = true
    ) throws -> StudyExcerpt {
        var item = excerpt
        let now = Date()
        item.updatedAt = now
        return try database.inTransaction { conn in
            item.parentId = try Self.validatedParentExcerptId(
                item.parentId,
                excerptId: item.id,
                documentId: item.documentId,
                on: conn
            )
            item.linkedNoteId = try Self.validatedNoteId(item.linkedNoteId, on: conn)
            if assignNextSortOrder {
                if let pid = item.parentId {
                    item.sortOrder = try conn.scalarInt(
                        "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM study_excerpts WHERE document_id = ? AND parent_id = ?;",
                        params: [.uuid(item.documentId), .uuid(pid)]
                    )
                } else {
                    item.sortOrder = try conn.scalarInt(
                        "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM study_excerpts WHERE document_id = ? AND parent_id IS NULL;",
                        params: [.uuid(item.documentId)]
                    )
                }
            }
            try Self.upsertExcerpt(item, on: conn)
            return item
        }
    }

    @discardableResult
    public func saveExcerpt(_ excerpt: StudyExcerpt, preserveUpdatedAt: Bool = false) throws -> StudyExcerpt {
        var updated = excerpt
        updated.tags = StudyExcerpt.normalizeTags(updated.tags)
        updated.colorHex = StudyHighlightPalette.normalizedHex(updated.colorHex)
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }
        try database.inTransaction { conn in
            updated.parentId = try Self.validatedParentExcerptId(
                updated.parentId,
                excerptId: updated.id,
                documentId: updated.documentId,
                on: conn
            )
            updated.linkedNoteId = try Self.validatedNoteId(updated.linkedNoteId, on: conn)
            try Self.upsertExcerpt(updated, on: conn)
        }
        return updated
    }

    public func saveExcerptsBatch(_ excerpts: [StudyExcerpt], preserveUpdatedAt: Bool = false) throws {
        guard !excerpts.isEmpty else { return }
        let now = Date()
        try database.inTransaction { conn in
            var validatedNotes: [UUID: Bool] = [:]
            for raw in excerpts {
                var item = raw
                item.tags = StudyExcerpt.normalizeTags(item.tags)
                item.colorHex = StudyHighlightPalette.normalizedHex(item.colorHex)
                if !preserveUpdatedAt {
                    item.updatedAt = now
                }
                if let noteId = item.linkedNoteId {
                    let exists: Bool
                    if let cached = validatedNotes[noteId] {
                        exists = cached
                    } else {
                        exists = try Self.validatedNoteId(noteId, on: conn) != nil
                        validatedNotes[noteId] = exists
                    }
                    item.linkedNoteId = exists ? noteId : nil
                }
                var firstPass = item
                firstPass.parentId = nil
                try Self.upsertExcerpt(firstPass, on: conn)
            }
            for raw in excerpts where raw.parentId != nil {
                if let validParent = try Self.validatedParentExcerptId(
                    raw.parentId,
                    excerptId: raw.id,
                    documentId: raw.documentId,
                    on: conn
                ) {
                    try conn.run(
                        "UPDATE study_excerpts SET parent_id = ? WHERE id = ?;",
                        params: [.uuid(validParent), .uuid(raw.id)]
                    )
                }
            }
        }
    }

    /// Atomically updates `parent_id`, `sort_order`, and optional `is_collapsed` across an outline tree,
    /// preventing cycles before committing.
    public func reorderExcerpts(_ updates: [StudyExcerptOrderUpdate]) throws {
        guard !updates.isEmpty else { return }
        let now = Date()
        try database.inTransaction { conn in
            var touchedDocIds = Set<UUID>()
            for patch in updates {
                guard patch.parentId != patch.id else {
                    throw DatabaseError.invalidData("An excerpt cannot be its own parent: \(patch.id)")
                }
                if let docId = try conn.queryOne(
                    "SELECT document_id FROM study_excerpts WHERE id = ?;",
                    params: [.uuid(patch.id)],
                    map: { try $0.uuid(0) }
                ) {
                    touchedDocIds.insert(docId)
                }
                if let collapsed = patch.isCollapsed {
                    try conn.run(
                        """
                        UPDATE study_excerpts
                        SET parent_id = ?, sort_order = ?, is_collapsed = ?, updated_at = ?
                        WHERE id = ?;
                        """,
                        params: [
                            .optionalUUID(patch.parentId),
                            .int(Int64(patch.sortOrder)),
                            .bool(collapsed),
                            .date(now),
                            .uuid(patch.id)
                        ]
                    )
                } else {
                    try conn.run(
                        """
                        UPDATE study_excerpts
                        SET parent_id = ?, sort_order = ?, updated_at = ?
                        WHERE id = ?;
                        """,
                        params: [
                            .optionalUUID(patch.parentId),
                            .int(Int64(patch.sortOrder)),
                            .date(now),
                            .uuid(patch.id)
                        ]
                    )
                }
            }

            for docId in touchedDocIds {
                let pairs: [(id: UUID, parentId: UUID?)] = try conn.query(
                    "SELECT id, parent_id FROM study_excerpts WHERE document_id = ?;",
                    params: [.uuid(docId)]
                ) { (try $0.uuid(0), $0.optionalUUID(1)) }
                try Self.verifyNoCycles(pairs: pairs)
            }
        }
    }

    /// Reparents `id` under `newParentId` at `insertIndex` (or at the end of siblings) while preventing cycles.
    @discardableResult
    public func reparentExcerpt(
        id: UUID,
        newParentId: UUID?,
        insertIndex: Int? = nil
    ) throws -> [StudyExcerpt] {
        guard let target = try fetchExcerpt(id: id) else {
            throw DatabaseError.invalidData("Excerpt not found: \(id)")
        }
        let docId = target.documentId
        let all = try fetchExcerpts(documentId: docId)
        let descendants = Self.collectSubtreeIds(rootId: id, excerpts: all)
        if let newParentId {
            guard all.contains(where: { $0.id == newParentId }) else {
                throw DatabaseError.invalidData("Parent excerpt not found in document: \(newParentId)")
            }
            guard !descendants.contains(newParentId) else {
                throw DatabaseError.invalidData("Cannot move an excerpt into itself or its own descendant.")
            }
        }

        var siblings = all
            .filter { $0.parentId == newParentId && $0.id != id }
            .sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.createdAt < $1.createdAt
            }

        var moved = target
        moved.parentId = newParentId
        let idx = min(max(0, insertIndex ?? siblings.count), siblings.count)
        siblings.insert(moved, at: idx)

        let patches = siblings.enumerated().map { offset, item in
            StudyExcerptOrderUpdate(id: item.id, parentId: newParentId, sortOrder: offset)
        }
        try reorderExcerpts(patches)
        return try fetchExcerpts(documentId: docId)
    }

    /// Merges `secondaryIds` into `primaryId` (combining quotes, comments, tags, children, and linked flashcards).
    @discardableResult
    public func mergeExcerpts(
        primaryId: UUID,
        secondaryIds: [UUID],
        separator: String = "\n\n"
    ) throws -> StudyExcerpt {
        var seen = Set([primaryId])
        let uniqueSecondaries = secondaryIds.filter { seen.insert($0).inserted }
        guard !uniqueSecondaries.isEmpty else {
            guard let existing = try fetchExcerpt(id: primaryId) else {
                throw DatabaseError.invalidData("Primary excerpt not found: \(primaryId)")
            }
            return existing
        }

        return try database.inTransaction { conn in
            guard var primary = try conn.queryOne(
                """
                SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                       quote_text, card_title, comment_text, color_hex, tags_json,
                       snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                       linked_mindmap_node_id, created_at, updated_at
                FROM study_excerpts WHERE id = ?;
                """,
                params: [.uuid(primaryId)],
                map: Self.mapExcerpt
            ) else {
                throw DatabaseError.invalidData("Primary excerpt not found: \(primaryId)")
            }

            var quotes: [String] = primary.quoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [primary.quoteText]
            var comments: [String] = primary.commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [primary.commentText]
            var mergedTags: [String] = primary.tags
            let now = Date()
            let parents = try conn.query(
                "SELECT id, parent_id FROM study_excerpts WHERE document_id = ? AND parent_id IS NOT NULL;",
                params: [.uuid(primary.documentId)]
            ) { (try $0.uuid(0), try $0.uuid(1)) }
            let parentById = Dictionary(uniqueKeysWithValues: parents)
            let removedIds = Set(uniqueSecondaries)
            var visitedAncestors: Set<UUID> = [primaryId]
            var ancestor = primary.parentId
            while let id = ancestor {
                guard visitedAncestors.insert(id).inserted else {
                    throw DatabaseError.invalidData("Cycle detected in study_excerpts hierarchy involving \(id)")
                }
                ancestor = parentById[id]
                if removedIds.contains(id) { primary.parentId = ancestor }
            }

            for secId in uniqueSecondaries {
                guard let sec = try conn.queryOne(
                    """
                    SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                           quote_text, card_title, comment_text, color_hex, tags_json,
                           snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                           linked_mindmap_node_id, created_at, updated_at
                    FROM study_excerpts WHERE id = ?;
                    """,
                    params: [.uuid(secId)],
                    map: Self.mapExcerpt
                ), sec.documentId == primary.documentId else {
                    throw DatabaseError.invalidData("Excerpts must belong to the same study document.")
                }
                let q = sec.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !q.isEmpty && !quotes.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == q }) {
                    quotes.append(sec.quoteText)
                }
                let c = sec.commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !c.isEmpty && !comments.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == c }) {
                    comments.append(sec.commentText)
                }
                mergedTags.append(contentsOf: sec.tags)
                if primary.snapshotImagePath == nil, let snap = sec.snapshotImagePath {
                    primary.snapshotImagePath = snap
                }

                try conn.run(
                    "UPDATE study_excerpts SET parent_id = ?, updated_at = ? WHERE parent_id = ? AND id != ?;",
                    params: [.uuid(primaryId), .date(now), .uuid(secId), .uuid(primaryId)]
                )
                try conn.run(
                    "UPDATE study_flashcards SET excerpt_id = ?, updated_at = ? WHERE excerpt_id = ?;",
                    params: [.uuid(primaryId), .date(now), .uuid(secId)]
                )
                try conn.run("DELETE FROM study_excerpts WHERE id = ?;", params: [.uuid(secId)])
            }

            primary.quoteText = quotes.joined(separator: separator)
            primary.commentText = comments.joined(separator: separator)
            primary.tags = StudyExcerpt.normalizeTags(mergedTags)
            primary.updatedAt = now
            try Self.upsertExcerpt(primary, on: conn)
            return primary
        }
    }

    /// Searches excerpts across title, quote text, markdown comment, tags, and optional document/color filters.
    public func searchExcerpts(
        query rawQuery: String,
        documentId: UUID? = nil,
        colorHex: String? = nil,
        tag: String? = nil
    ) throws -> [StudyExcerpt] {
        try AexusPerfMetrics.shared.measure(.studyQuery) {
            let normalizedColor: String? = {
                guard let colorHex, !colorHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return StudyHighlightPalette.normalizedHex(colorHex).lowercased()
            }()
            let normalizedTag = tag?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .lowercased()
            let tokens = rawQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)

            let candidates: [StudyExcerpt] = try database.read { conn in
                let decoder = Self.makeDecoder()
                var clauses: [String] = []
                var params: [SQLiteValue] = []
                if let documentId {
                    clauses.append("document_id = ?")
                    params.append(.uuid(documentId))
                }
                if let normalizedColor {
                    clauses.append("LOWER(color_hex) = ?")
                    params.append(.text(normalizedColor))
                }
                if let normalizedTag, !normalizedTag.isEmpty {
                    clauses.append("tags_json != '[]'")
                }
                let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
                let orderSQL = documentId != nil
                    ? "ORDER BY sort_order ASC, created_at ASC"
                    : "ORDER BY document_id ASC, sort_order ASC, created_at ASC"
                return try conn.query(
                    """
                    SELECT id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                           quote_text, card_title, comment_text, color_hex, tags_json,
                           snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                           linked_mindmap_node_id, created_at, updated_at
                    FROM study_excerpts
                    \(whereSQL)
                    \(orderSQL);
                    """,
                    params: params
                ) { try Self.mapExcerpt($0, decoder: decoder) }
            }

            return candidates.filter { item in
                if let normalizedTag, !normalizedTag.isEmpty {
                    let hasTag = item.tags.contains { $0.lowercased() == normalizedTag }
                    if !hasTag { return false }
                }
                guard !tokens.isEmpty else { return true }
                let tagsJoined = item.tags.isEmpty ? "" : item.tags.joined(separator: " ")
                return tokens.allSatisfy { token in
                    item.cardTitle.localizedCaseInsensitiveContains(token)
                        || item.quoteText.localizedCaseInsensitiveContains(token)
                        || item.commentText.localizedCaseInsensitiveContains(token)
                        || (!tagsJoined.isEmpty && tagsJoined.localizedCaseInsensitiveContains(token))
                }
            }
        }
    }

    public func deleteExcerpt(id: UUID, deleteSubtree: Bool = false) throws {
        try database.inTransaction { conn in
            guard let targetParent: UUID? = try conn.queryOne(
                "SELECT parent_id FROM study_excerpts WHERE id = ?;",
                params: [.uuid(id)],
                map: { $0.optionalUUID(0) }
            ) else {
                return
            }

            if deleteSubtree {
                let docId = try conn.queryOne(
                    "SELECT document_id FROM study_excerpts WHERE id = ?;",
                    params: [.uuid(id)],
                    map: { try $0.uuid(0) }
                )
                if let docId {
                    let pairs: [(id: UUID, parentId: UUID?)] = try conn.query(
                        "SELECT id, parent_id FROM study_excerpts WHERE document_id = ?;",
                        params: [.uuid(docId)]
                    ) { (try $0.uuid(0), $0.optionalUUID(1)) }
                    let subtreeIds = Array(Self.collectSubtreeIdsFromPairs(rootId: id, pairs: pairs))
                    let chunkSize = 450
                    var start = 0
                    while start < subtreeIds.count {
                        let end = min(start + chunkSize, subtreeIds.count)
                        let slice = subtreeIds[start..<end]
                        let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                        try conn.run(
                            "DELETE FROM study_excerpts WHERE id IN (\(placeholders));",
                            params: slice.map { .uuid($0) }
                        )
                        start = end
                    }
                    return
                }
            } else {
                try conn.run(
                    "UPDATE study_excerpts SET parent_id = ?, updated_at = ? WHERE parent_id = ?;",
                    params: [.optionalUUID(targetParent), .date(Date()), .uuid(id)]
                )
            }
            try conn.run("DELETE FROM study_excerpts WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - 3. Pressure-Sensitive Ink Strokes (`study_ink_strokes`)

    public func fetchInkStrokes(documentId: UUID, pageIndex: Int? = nil) throws -> [StudyInkStroke] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            if let pageIndex {
                return try conn.query(
                    """
                    SELECT id, document_id, page_index, tool, color_hex, line_width, opacity, points_json, created_at
                    FROM study_ink_strokes
                    WHERE document_id = ? AND page_index = ?
                    ORDER BY created_at ASC, rowid ASC;
                    """,
                    params: [.uuid(documentId), .int(Int64(max(0, pageIndex)))]
                ) { try Self.mapInkStroke($0, decoder: decoder) }
            } else {
                return try conn.query(
                    """
                    SELECT id, document_id, page_index, tool, color_hex, line_width, opacity, points_json, created_at
                    FROM study_ink_strokes
                    WHERE document_id = ?
                    ORDER BY page_index ASC, created_at ASC, rowid ASC;
                    """,
                    params: [.uuid(documentId)]
                ) { try Self.mapInkStroke($0, decoder: decoder) }
            }
        }
    }

    @discardableResult
    public func saveInkStroke(_ stroke: StudyInkStroke) throws -> StudyInkStroke {
        try database.inTransaction { conn in
            try Self.upsertInkStroke(stroke, on: conn)
        }
        return stroke
    }

    public func saveInkStrokesBatch(_ strokes: [StudyInkStroke]) throws {
        guard !strokes.isEmpty else { return }
        try database.inTransaction { conn in
            for stroke in strokes {
                try Self.upsertInkStroke(stroke, on: conn)
            }
        }
    }

    public func replacePageInkStrokes(
        documentId: UUID,
        pageIndex: Int,
        strokes: [StudyInkStroke]
    ) throws {
        let clampedPage = max(0, pageIndex)
        try database.inTransaction { conn in
            try conn.run(
                "DELETE FROM study_ink_strokes WHERE document_id = ? AND page_index = ?;",
                params: [.uuid(documentId), .int(Int64(clampedPage))]
            )
            for var stroke in strokes {
                stroke.documentId = documentId
                stroke.pageIndex = clampedPage
                try Self.upsertInkStroke(stroke, on: conn)
            }
        }
    }

    public func deleteInkStroke(id: UUID) throws {
        try database.perform { conn in
            _ = try conn.run("DELETE FROM study_ink_strokes WHERE id = ?;", params: [.uuid(id)])
        }
    }

    @discardableResult
    public func undoLastInkStroke(documentId: UUID, pageIndex: Int) throws -> StudyInkStroke? {
        try database.inTransaction { conn in
            let decoder = Self.makeDecoder()
            let stroke = try conn.queryOne(
                """
                SELECT id, document_id, page_index, tool, color_hex, line_width, opacity, points_json, created_at
                FROM study_ink_strokes
                WHERE document_id = ? AND page_index = ?
                ORDER BY created_at DESC, rowid DESC
                LIMIT 1;
                """,
                params: [.uuid(documentId), .int(Int64(max(0, pageIndex)))]
            ) { try Self.mapInkStroke($0, decoder: decoder) }
            if let stroke {
                try conn.run("DELETE FROM study_ink_strokes WHERE id = ?;", params: [.uuid(stroke.id)])
            }
            return stroke
        }
    }

    @discardableResult
    public func clearInkStrokes(documentId: UUID, pageIndex: Int? = nil) throws -> Int {
        try database.inTransaction { conn in
            if let pageIndex {
                return try conn.run(
                    "DELETE FROM study_ink_strokes WHERE document_id = ? AND page_index = ?;",
                    params: [.uuid(documentId), .int(Int64(max(0, pageIndex)))]
                )
            } else {
                return try conn.run(
                    "DELETE FROM study_ink_strokes WHERE document_id = ?;",
                    params: [.uuid(documentId)]
                )
            }
        }
    }

    // MARK: - 4. FSRS Spaced-Repetition Flashcards (`study_flashcards`)

    public func fetchAllFlashcards(
        documentId: UUID? = nil,
        deckName: String? = nil
    ) throws -> [StudyFlashcard] {
        try database.read { conn in
            var clauses: [String] = []
            var params: [SQLiteValue] = []
            if let documentId {
                clauses.append("document_id = ?")
                params.append(.uuid(documentId))
            }
            if let deckName, !deckName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clauses.append("deck_name = ?")
                params.append(.text(deckName.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
            return try conn.query(
                """
                SELECT id, document_id, excerpt_id, front, back, cloze_source, deck_name,
                       state, stability, difficulty, elapsed_days, scheduled_days,
                       reps, lapses, due_at, last_review_at, created_at, updated_at
                FROM study_flashcards
                \(whereSQL)
                ORDER BY due_at ASC, created_at ASC;
                """,
                params: params,
                map: Self.mapFlashcard
            )
        }
    }

    public func fetchFlashcard(id: UUID) throws -> StudyFlashcard? {
        try database.read { try Self.fetchFlashcard(id: id, on: $0) }
    }

    private static func fetchFlashcard(id: UUID, on conn: DatabaseConnection) throws -> StudyFlashcard? {
        try conn.queryOne(
            """
            SELECT id, document_id, excerpt_id, front, back, cloze_source, deck_name,
                   state, stability, difficulty, elapsed_days, scheduled_days,
                   reps, lapses, due_at, last_review_at, created_at, updated_at
            FROM study_flashcards WHERE id = ?;
            """,
            params: [.uuid(id)],
            map: Self.mapFlashcard
        )
    }

    static let lastReviewPrefix = "study.last_review."

    private struct UndoableReview: Codable {
        let priorCard: StudyFlashcard
        let reviewedAt: Date
    }

    @discardableResult
    public func recordFlashcardReview(
        card: StudyFlashcard,
        rating: FlashcardRating,
        scheduler: FSRSScheduler = .standard,
        now: Date = Date()
    ) throws -> (card: StudyFlashcard, log: FSRSReviewLogEntry) {
        try database.inTransaction { conn in
            guard let current = try Self.fetchFlashcard(id: card.id, on: conn) else {
                throw DatabaseError.invalidData("Flashcard not found: \(card.id.uuidString)")
            }
            let outcome = scheduler.scheduleWithLog(card: current, rating: rating, now: now)
            let undo = try Self.makeEncoder().encode(UndoableReview(priorCard: current, reviewedAt: outcome.log.reviewedAt))
            try Self.upsertFlashcard(outcome.card, on: conn)
            try conn.run(
                "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                params: [.text(Self.lastReviewPrefix + card.id.uuidString), .blob(undo)]
            )
            return (outcome.card, outcome.log)
        }
    }

    public func undoLastFlashcardReview(
        id: UUID, sessionReview: (reviewed: StudyFlashcard, previous: StudyFlashcard)? = nil
    ) throws -> StudyFlashcard? {
        try database.inTransaction { conn in
            let key = SQLiteValue.text(Self.lastReviewPrefix + id.uuidString)
            guard var current = try Self.fetchFlashcard(id: id, on: conn),
                  let reviewedAt = current.lastReviewAt else { return nil }
            if let sessionReview {
                guard let expectedDate = sessionReview.reviewed.lastReviewAt,
                      abs(reviewedAt.timeIntervalSince(expectedDate)) < 0.001,
                      current.reps == sessionReview.reviewed.reps else { return nil }
            }
            let record = try conn.queryOne("SELECT value FROM metadata WHERE key = ?;", params: [key], map: { $0.blob(0) }) ?? nil
            let savedUndo = record.flatMap { try? Self.makeDecoder().decode(UndoableReview.self, from: $0) }
            // The review session can still undo an earlier grade after consuming the stored undo record.
            let prior = savedUndo.flatMap { undo in
                abs(reviewedAt.timeIntervalSince(undo.reviewedAt)) < 0.001 ? undo.priorCard : nil
            } ?? sessionReview?.previous
            guard let prior, current.reps == prior.reps + 1 else { return nil }
            current.state = prior.state
            current.stability = prior.stability
            current.difficulty = prior.difficulty
            current.elapsedDays = prior.elapsedDays
            current.scheduledDays = prior.scheduledDays
            current.reps = prior.reps
            current.lapses = prior.lapses
            current.dueAt = prior.dueAt
            current.lastReviewAt = prior.lastReviewAt
            current.updatedAt = Date()
            try Self.upsertFlashcard(current, on: conn)
            try conn.run("DELETE FROM metadata WHERE key = ?;", params: [key])
            return current
        }
    }

    public func fetchFlashcards(excerptId: UUID) throws -> [StudyFlashcard] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, document_id, excerpt_id, front, back, cloze_source, deck_name,
                       state, stability, difficulty, elapsed_days, scheduled_days,
                       reps, lapses, due_at, last_review_at, created_at, updated_at
                FROM study_flashcards
                WHERE excerpt_id = ?
                ORDER BY created_at ASC;
                """,
                params: [.uuid(excerptId)],
                map: Self.mapFlashcard
            )
        }
    }

    public func fetchDueFlashcards(
        asOf date: Date = Date(),
        documentId: UUID? = nil,
        deckName: String? = nil,
        limit: Int? = nil
    ) throws -> [StudyFlashcard] {
        try database.read { conn in
            var clauses: [String] = ["due_at <= ?"]
            var params: [SQLiteValue] = [.date(date)]
            if let documentId {
                clauses.append("document_id = ?")
                params.append(.uuid(documentId))
            }
            if let deckName, !deckName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clauses.append("deck_name = ?")
                params.append(.text(deckName.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            let limitSQL: String
            if let limit, limit > 0 {
                limitSQL = "LIMIT \(limit)"
            } else {
                limitSQL = ""
            }
            return try conn.query(
                """
                SELECT id, document_id, excerpt_id, front, back, cloze_source, deck_name,
                       state, stability, difficulty, elapsed_days, scheduled_days,
                       reps, lapses, due_at, last_review_at, created_at, updated_at
                FROM study_flashcards
                WHERE \(clauses.joined(separator: " AND "))
                ORDER BY due_at ASC, created_at ASC
                \(limitSQL);
                """,
                params: params,
                map: Self.mapFlashcard
            )
        }
    }

    public func dueFlashcardCount(
        asOf date: Date = Date(),
        documentId: UUID? = nil,
        deckName: String? = nil
    ) throws -> Int {
        try database.read { conn in
            var clauses: [String] = ["due_at <= ?"]
            var params: [SQLiteValue] = [.date(date)]
            if let documentId {
                clauses.append("document_id = ?")
                params.append(.uuid(documentId))
            }
            if let deckName, !deckName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clauses.append("deck_name = ?")
                params.append(.text(deckName.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            return try conn.scalarInt(
                "SELECT COUNT(*) FROM study_flashcards WHERE \(clauses.joined(separator: " AND "));",
                params: params
            )
        }
    }

    public func fetchMasteryBreakdown(
        documentId: UUID? = nil,
        deckName: String? = nil,
        asOf date: Date = Date()
    ) throws -> FlashcardMasteryBreakdown {
        let cards = try fetchAllFlashcards(documentId: documentId, deckName: deckName)
        return FlashcardMasteryBreakdown(cards: cards, asOf: date)
    }

    public func fetchDeckSummaries(asOf date: Date = Date()) throws -> [StudyDeckSummary] {
        try AexusPerfMetrics.shared.measure(.studyQuery) {
            try database.read { conn in
                try conn.query(
                    """
                    SELECT deck_name,
                           COUNT(*),
                           COALESCE(SUM(CASE WHEN due_at <= ? THEN 1 ELSE 0 END), 0),
                           COALESCE(SUM(CASE WHEN state IN ('learning', 'relearning') THEN 1 ELSE 0 END), 0),
                           COALESCE(SUM(CASE WHEN state = 'review' THEN 1 ELSE 0 END), 0)
                    FROM study_flashcards
                    GROUP BY deck_name
                    ORDER BY deck_name ASC;
                    """,
                    params: [.date(date)]
                ) { row in
                    let total = row.int(1)
                    let due = row.int(2)
                    let learning = row.int(3)
                    let review = row.int(4)
                    let newCount = max(0, total - learning - review)
                    return StudyDeckSummary(
                        deckName: row.string(0),
                        totalCount: total,
                        dueCount: due,
                        newCount: newCount,
                        learningCount: learning,
                        reviewCount: review
                    )
                }
            }
        }
    }

    @discardableResult
    public func saveFlashcard(_ card: StudyFlashcard, preserveUpdatedAt: Bool = false) throws -> StudyFlashcard {
        var updated = card
        let cleanDeck = updated.deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.deckName = cleanDeck.isEmpty ? "Default" : cleanDeck
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }
        try database.inTransaction { conn in
            updated.documentId = try Self.validatedDocumentId(updated.documentId, on: conn)
            updated.excerptId = try Self.validatedExcerptId(updated.excerptId, on: conn)
            try Self.upsertFlashcard(updated, on: conn)
        }
        return updated
    }

    public func saveFlashcardsBatch(_ cards: [StudyFlashcard], preserveUpdatedAt: Bool = false) throws {
        try saveFlashcardsBatch(cards, preserveUpdatedAt: preserveUpdatedAt, restoringReviewUndos: [:])
    }

    func saveFlashcardsBatch(
        _ cards: [StudyFlashcard], preserveUpdatedAt: Bool, restoringReviewUndos: [UUID: Data]
    ) throws {
        guard !cards.isEmpty else { return }
        let now = Date()
        try database.inTransaction { conn in
            var validatedDocs: [UUID: Bool] = [:]
            var validatedExcerpts: [UUID: Bool] = [:]
            for raw in cards {
                var card = raw
                let cleanDeck = card.deckName.trimmingCharacters(in: .whitespacesAndNewlines)
                card.deckName = cleanDeck.isEmpty ? "Default" : cleanDeck
                if !preserveUpdatedAt {
                    card.updatedAt = now
                }
                if let docId = card.documentId {
                    let exists: Bool
                    if let cached = validatedDocs[docId] {
                        exists = cached
                    } else {
                        exists = try Self.validatedDocumentId(docId, on: conn) != nil
                        validatedDocs[docId] = exists
                    }
                    card.documentId = exists ? docId : nil
                }
                if let exId = card.excerptId {
                    let exists: Bool
                    if let cached = validatedExcerpts[exId] {
                        exists = cached
                    } else {
                        exists = try Self.validatedExcerptId(exId, on: conn) != nil
                        validatedExcerpts[exId] = exists
                    }
                    card.excerptId = exists ? exId : nil
                }
                try Self.upsertFlashcard(card, on: conn)
                if let undo = restoringReviewUndos[card.id] {
                    try conn.run(
                        "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                        params: [.text(Self.lastReviewPrefix + card.id.uuidString), .blob(undo)]
                    )
                }
            }
        }
    }

    public func updateFlashcardContent(_ card: StudyFlashcard) throws -> StudyFlashcard? {
        let deckName = card.deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try database.perform { conn in
            try conn.run(
                "UPDATE study_flashcards SET front = ?, back = ?, cloze_source = ?, deck_name = ?, updated_at = ? WHERE id = ?;",
                params: [.text(card.front), .text(card.back), .optionalText(card.clozeSource),
                         .text(deckName.isEmpty ? "Default" : deckName), .date(Date()), .uuid(card.id)]
            )
        }
        return try fetchFlashcard(id: card.id)
    }

    public func deleteFlashcard(id: UUID) throws {
        try database.inTransaction { conn in
            _ = try conn.run("DELETE FROM study_flashcards WHERE id = ?;", params: [.uuid(id)])
            _ = try conn.run("DELETE FROM metadata WHERE key = ?;", params: [.text(Self.lastReviewPrefix + id.uuidString)])
            _ = try conn.run(
                """
                DELETE FROM entity_cross_links
                WHERE (source_kind = 'studyFlashcard' AND source_id = ?)
                   OR (target_kind = 'studyFlashcard' AND target_id = ?);
                """,
                params: [.uuid(id), .uuid(id)]
            )
        }
    }

    public func deleteFlashcards(documentId: UUID) throws {
        try database.inTransaction { conn in
            try conn.run("DELETE FROM study_flashcards WHERE document_id = ?;", params: [.uuid(documentId)])
        }
    }

    // MARK: - Tree Helpers

    public static func collectSubtreeIds(rootId: UUID, excerpts: [StudyExcerpt]) -> Set<UUID> {
        let pairs = excerpts.map { (id: $0.id, parentId: $0.parentId) }
        return collectSubtreeIdsFromPairs(rootId: rootId, pairs: pairs)
    }

    private static func collectSubtreeIdsFromPairs(
        rootId: UUID,
        pairs: [(id: UUID, parentId: UUID?)]
    ) -> Set<UUID> {
        var childrenByParent: [UUID: [UUID]] = [:]
        for p in pairs {
            if let pid = p.parentId {
                childrenByParent[pid, default: []].append(p.id)
            }
        }
        var visited: Set<UUID> = [rootId]
        var queue: [UUID] = [rootId]
        while let current = queue.popLast() {
            for child in childrenByParent[current] ?? [] where visited.insert(child).inserted {
                queue.append(child)
            }
        }
        return visited
    }

    private static func verifyNoCycles(pairs: [(id: UUID, parentId: UUID?)]) throws {
        let parentById = Dictionary(uniqueKeysWithValues: pairs.map { ($0.id, $0.parentId) })
        for (startId, _) in pairs {
            var seen: Set<UUID> = [startId]
            var cursor = parentById[startId] ?? nil
            while let current = cursor {
                if !seen.insert(current).inserted {
                    throw DatabaseError.invalidData("Cycle detected in study_excerpts hierarchy involving \(current)")
                }
                cursor = parentById[current] ?? nil
            }
        }
    }

    // MARK: - Private SQLite Row Mappers & Upsert Helpers

    private static func validatedFolderId(_ id: UUID?, on conn: DatabaseConnection) throws -> UUID? {
        guard let id else { return nil }
        let exists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(id)]) > 0
        return exists ? id : nil
    }

    private static func validatedNoteId(_ id: UUID?, on conn: DatabaseConnection) throws -> UUID? {
        guard let id else { return nil }
        let exists = try conn.scalarInt("SELECT COUNT(*) FROM notes WHERE id = ?;", params: [.uuid(id)]) > 0
        return exists ? id : nil
    }

    private static func validatedDocumentId(_ id: UUID?, on conn: DatabaseConnection) throws -> UUID? {
        guard let id else { return nil }
        let exists = try conn.scalarInt("SELECT COUNT(*) FROM study_documents WHERE id = ?;", params: [.uuid(id)]) > 0
        return exists ? id : nil
    }

    private static func validatedExcerptId(_ id: UUID?, on conn: DatabaseConnection) throws -> UUID? {
        guard let id else { return nil }
        let exists = try conn.scalarInt("SELECT COUNT(*) FROM study_excerpts WHERE id = ?;", params: [.uuid(id)]) > 0
        return exists ? id : nil
    }

    private static func validatedParentExcerptId(
        _ parentId: UUID?,
        excerptId: UUID,
        documentId: UUID,
        on conn: DatabaseConnection
    ) throws -> UUID? {
        guard let parentId, parentId != excerptId else { return nil }
        let exists = try conn.scalarInt(
            "SELECT COUNT(*) FROM study_excerpts WHERE id = ? AND document_id = ?;",
            params: [.uuid(parentId), .uuid(documentId)]
        ) > 0
        guard exists else { return nil }

        let pairs: [(id: UUID, parentId: UUID?)] = try conn.query(
            "SELECT id, parent_id FROM study_excerpts WHERE document_id = ?;",
            params: [.uuid(documentId)]
        ) { (try $0.uuid(0), $0.optionalUUID(1)) }
        let descendants = collectSubtreeIdsFromPairs(rootId: excerptId, pairs: pairs)
        if descendants.contains(parentId) {
            throw DatabaseError.invalidData("Excerpt \(excerptId) cannot be reparented under its own descendant \(parentId)")
        }
        return parentId
    }

    private static func upsertDocument(_ doc: StudyDocument, on conn: DatabaseConnection) throws {
        let effectiveSourceURL = doc.sourceURL ?? doc.metadata.sourceURL
        let effectiveExtension = doc.resolvedFileExtension
        try conn.run(
            """
            INSERT INTO study_documents (
                id, title, file_path, format, page_count, current_page,
                reading_progress, paper_tone, folder_id, linked_mindmap_id,
                linked_note_id, metadata_json, created_at, updated_at,
                source_url, file_extension
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                file_path = excluded.file_path,
                format = excluded.format,
                page_count = excluded.page_count,
                current_page = excluded.current_page,
                reading_progress = excluded.reading_progress,
                paper_tone = excluded.paper_tone,
                folder_id = excluded.folder_id,
                linked_mindmap_id = excluded.linked_mindmap_id,
                linked_note_id = excluded.linked_note_id,
                metadata_json = excluded.metadata_json,
                updated_at = excluded.updated_at,
                source_url = excluded.source_url,
                file_extension = excluded.file_extension;
            """,
            params: [
                .uuid(doc.id),
                .text(doc.title),
                .text(doc.filePath),
                .text(doc.format.rawValue),
                .int(Int64(doc.pageCount)),
                .int(Int64(doc.currentPage)),
                .double(doc.readingProgress),
                .text(doc.paperTone.rawValue),
                .optionalUUID(doc.folderId),
                .optionalUUID(doc.linkedMindmapId),
                .optionalUUID(doc.linkedNoteId),
                .text(doc.metadataJSON),
                .date(doc.createdAt),
                .date(doc.updatedAt),
                .optionalText(effectiveSourceURL),
                .optionalText(effectiveExtension)
            ]
        )
    }

    private static func mapDocument(_ row: SQLiteRow) throws -> StudyDocument {
        let metadataJSON = row.string(11)
        let colSourceURL = row.optionalString(14)
        let colFileExtension = row.optionalString(15)
        var doc = StudyDocument(
            id: try row.uuid(0),
            title: row.string(1),
            filePath: row.string(2),
            format: StudyDocumentFormat.fromStorageString(row.string(3)),
            pageCount: row.int(4),
            currentPage: row.int(5),
            readingProgress: row.double(6),
            paperTone: StudyPaperTone.fromStorageString(row.string(7)),
            folderId: row.optionalUUID(8),
            linkedMindmapId: row.optionalUUID(9),
            linkedNoteId: row.optionalUUID(10),
            metadataJSON: metadataJSON,
            createdAt: row.date(12),
            updatedAt: row.date(13),
            sourceURL: colSourceURL,
            fileExtension: colFileExtension
        )
        if doc.sourceURL == nil, let metaSource = doc.metadata.sourceURL {
            doc.sourceURL = metaSource
        }
        return doc
    }

    private static func upsertExcerpt(_ excerpt: StudyExcerpt, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let rectJSON: String? = try excerpt.rect.flatMap { rect in
            let data = try encoder.encode(rect)
            return String(data: data, encoding: .utf8)
        }
        let tagsData = try encoder.encode(excerpt.tags)
        let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"

        try conn.run(
            """
            INSERT INTO study_excerpts (
                id, document_id, parent_id, kind, page_index, rect_json, chapter_id,
                quote_text, card_title, comment_text, color_hex, tags_json,
                snapshot_image_path, sort_order, is_collapsed, linked_note_id,
                linked_mindmap_node_id, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                document_id = excluded.document_id,
                parent_id = excluded.parent_id,
                kind = excluded.kind,
                page_index = excluded.page_index,
                rect_json = excluded.rect_json,
                chapter_id = excluded.chapter_id,
                quote_text = excluded.quote_text,
                card_title = excluded.card_title,
                comment_text = excluded.comment_text,
                color_hex = excluded.color_hex,
                tags_json = excluded.tags_json,
                snapshot_image_path = excluded.snapshot_image_path,
                sort_order = excluded.sort_order,
                is_collapsed = excluded.is_collapsed,
                linked_note_id = excluded.linked_note_id,
                linked_mindmap_node_id = excluded.linked_mindmap_node_id,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(excerpt.id),
                .uuid(excerpt.documentId),
                .optionalUUID(excerpt.parentId),
                .text(excerpt.kind.rawValue),
                .int(Int64(excerpt.pageIndex)),
                .optionalText(rectJSON),
                .optionalText(excerpt.chapterId),
                .text(excerpt.quoteText),
                .text(excerpt.cardTitle),
                .text(excerpt.commentText),
                .text(excerpt.colorHex),
                .text(tagsJSON),
                .optionalText(excerpt.snapshotImagePath),
                .int(Int64(excerpt.sortOrder)),
                .bool(excerpt.isCollapsed),
                .optionalUUID(excerpt.linkedNoteId),
                .optionalUUID(excerpt.linkedMindmapNodeId),
                .date(excerpt.createdAt),
                .date(excerpt.updatedAt)
            ]
        )
    }

    private static func mapExcerpt(_ row: SQLiteRow) throws -> StudyExcerpt {
        try mapExcerpt(row, decoder: makeDecoder())
    }

    private static func mapExcerpt(_ row: SQLiteRow, decoder: JSONDecoder) throws -> StudyExcerpt {
        let rect: StudyNormalizedRect? = row.optionalString(5).flatMap { raw in
            guard let data = raw.data(using: .utf8) else { return nil }
            if let single = try? decoder.decode(StudyNormalizedRect.self, from: data) {
                return single
            }
            if let array = try? decoder.decode([StudyNormalizedRect].self, from: data), let first = array.first {
                return first
            }
            return nil
        }
        let tags: [String] = {
            let raw = row.string(11)
            guard let data = raw.data(using: .utf8),
                  let decoded = try? decoder.decode([String].self, from: data) else {
                return []
            }
            return decoded
        }()

        return StudyExcerpt(
            id: try row.uuid(0),
            documentId: try row.uuid(1),
            parentId: row.optionalUUID(2),
            kind: StudyExcerptKind.fromStorageString(row.string(3)),
            pageIndex: row.int(4),
            rect: rect,
            chapterId: row.optionalString(6),
            quoteText: row.string(7),
            cardTitle: row.string(8),
            commentText: row.string(9),
            colorHex: row.string(10),
            tags: tags,
            snapshotImagePath: row.optionalString(12),
            sortOrder: row.int(13),
            isCollapsed: row.bool(14),
            linkedNoteId: row.optionalUUID(15),
            linkedMindmapNodeId: row.optionalUUID(16),
            createdAt: row.date(17),
            updatedAt: row.date(18)
        )
    }

    private static func upsertInkStroke(_ stroke: StudyInkStroke, on conn: DatabaseConnection) throws {
        let pointsData = try makeEncoder().encode(stroke.points)
        let pointsJSON = String(data: pointsData, encoding: .utf8) ?? "[]"

        try conn.run(
            """
            INSERT INTO study_ink_strokes (
                id, document_id, page_index, tool, color_hex, line_width, opacity, points_json, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                document_id = excluded.document_id,
                page_index = excluded.page_index,
                tool = excluded.tool,
                color_hex = excluded.color_hex,
                line_width = excluded.line_width,
                opacity = excluded.opacity,
                points_json = excluded.points_json;
            """,
            params: [
                .uuid(stroke.id),
                .uuid(stroke.documentId),
                .int(Int64(stroke.pageIndex)),
                .text(stroke.tool.rawValue),
                .text(stroke.colorHex),
                .double(stroke.lineWidth),
                .double(stroke.opacity),
                .text(pointsJSON),
                .date(stroke.createdAt)
            ]
        )
    }

    private static func mapInkStroke(_ row: SQLiteRow) throws -> StudyInkStroke {
        try mapInkStroke(row, decoder: makeDecoder())
    }

    private static func mapInkStroke(_ row: SQLiteRow, decoder: JSONDecoder) throws -> StudyInkStroke {
        let pointsRaw = row.string(7)
        let points: [StudyInkPoint] = {
            guard !pointsRaw.isEmpty, pointsRaw != "[]",
                  let data = pointsRaw.data(using: .utf8),
                  let decoded = try? decoder.decode([StudyInkPoint].self, from: data) else {
                return []
            }
            return decoded
        }()
        return StudyInkStroke(
            id: try row.uuid(0),
            documentId: try row.uuid(1),
            pageIndex: row.int(2),
            tool: StudyInkTool.fromStorageString(row.string(3)),
            colorHex: row.string(4),
            lineWidth: row.double(5),
            opacity: row.double(6),
            points: points,
            createdAt: row.date(8)
        )
    }

    private static func upsertFlashcard(_ card: StudyFlashcard, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO study_flashcards (
                id, document_id, excerpt_id, front, back, cloze_source, deck_name,
                state, stability, difficulty, elapsed_days, scheduled_days,
                reps, lapses, due_at, last_review_at, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                document_id = excluded.document_id,
                excerpt_id = excluded.excerpt_id,
                front = excluded.front,
                back = excluded.back,
                cloze_source = excluded.cloze_source,
                deck_name = excluded.deck_name,
                state = excluded.state,
                stability = excluded.stability,
                difficulty = excluded.difficulty,
                elapsed_days = excluded.elapsed_days,
                scheduled_days = excluded.scheduled_days,
                reps = excluded.reps,
                lapses = excluded.lapses,
                due_at = excluded.due_at,
                last_review_at = excluded.last_review_at,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(card.id),
                .optionalUUID(card.documentId),
                .optionalUUID(card.excerptId),
                .text(card.front),
                .text(card.back),
                .optionalText(card.clozeSource),
                .text(card.deckName),
                .text(card.state.rawValue),
                .double(card.stability),
                .double(card.difficulty),
                .double(card.elapsedDays),
                .double(card.scheduledDays),
                .int(Int64(card.reps)),
                .int(Int64(card.lapses)),
                .date(card.dueAt),
                .optionalDate(card.lastReviewAt),
                .date(card.createdAt),
                .date(card.updatedAt)
            ]
        )
    }

    private static func mapFlashcard(_ row: SQLiteRow) throws -> StudyFlashcard {
        StudyFlashcard(
            id: try row.uuid(0),
            documentId: row.optionalUUID(1),
            excerptId: row.optionalUUID(2),
            front: row.string(3),
            back: row.string(4),
            clozeSource: row.optionalString(5),
            deckName: row.string(6),
            state: FlashcardState.fromStorageString(row.string(7)),
            stability: row.double(8),
            difficulty: row.double(9),
            elapsedDays: row.double(10),
            scheduledDays: row.double(11),
            reps: row.int(12),
            lapses: row.int(13),
            dueAt: row.date(14),
            lastReviewAt: row.optionalDate(15),
            createdAt: row.date(16),
            updatedAt: row.date(17)
        )
    }
}
