import Foundation
import Darwin

public struct StudyWorkspaceBridge {
    public struct NoteDestination {
        public let note: Note
        public let source: AexusEntityURI
        public let created: Bool
    }

    public struct MindMapDestination {
        public let map: MindMapDocument
        public let topic: MindMapNodeModel?
        public let updatedExcerpts: [StudyExcerpt]

        public var destination: AexusEntityURI {
            AexusEntityURI(kind: .mindMap, entityId: map.id, subId: topic?.id.uuidString)
        }
    }

    private let study: StudyRepository
    private let links: CrossLinkRepository

    public init(study: StudyRepository) {
        self.study = study
        self.links = CrossLinkRepository(database: study.database)
    }

    public func note(excerptId: UUID, notes: NoteRepository, folderId: UUID? = nil, createIfNeeded: Bool = true) throws -> NoteDestination? {
        try withWriteLock {
            guard var excerpt = try study.fetchExcerpt(id: excerptId) else { return nil }
            let source = excerpt.sourceURI
            if let linkedId = excerpt.linkedNoteId,
               let existing = try notes.fetchNote(id: linkedId), !existing.isDeleted {
                try linkNote(existing.id, to: excerptId)
                return NoteDestination(note: existing, source: source, created: false)
            }

            let recoveryId = CrossLinkIDCodec.resolveUUID("study-excerpt-note:\(excerptId.uuidString)")
            let prior = try notes.fetchNote(id: recoveryId)
            if let prior, !prior.isDeleted {
                excerpt.linkedNoteId = prior.id
                _ = try study.saveExcerpt(excerpt, preserveUpdatedAt: true)
                try linkNote(prior.id, to: excerptId)
                return NoteDestination(note: prior, source: source, created: false)
            }
            guard createIfNeeded else { return nil }

            let title = excerpt.displayTitle
            let quote = excerpt.quoteText.isEmpty ? "" : "> " + excerpt.quoteText.replacingOccurrences(of: "\n", with: "\n> ")
            let content = ["# \(title)", quote, excerpt.commentText].filter { !$0.isEmpty }.joined(separator: "\n\n")
            var document = ImportExportService().parseMarkdown(content)
            document.segments.append(.richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "打开来源 · 第 \(excerpt.pageNumber) 页", link: .url(source.urlString))
                ])
            ]))
            let note = try notes.createNote(
                inFolder: folderId, title: title, document: document, id: prior == nil ? recoveryId : UUID()
            )
            excerpt.linkedNoteId = note.id
            _ = try study.saveExcerpt(excerpt, preserveUpdatedAt: true)
            try linkNote(note.id, to: excerptId)
            return NoteDestination(note: note, source: source, created: true)
        }
    }

    public func mindMap(documentId: UUID, excerptId: UUID? = nil, synchronize: Bool = true) throws -> MindMapDestination? {
        let maps = MindMapRepository(database: study.database)
        return try withWriteLock {
            guard let document = try study.fetchDocument(id: documentId) else { return nil }
            let excerpts = try study.fetchExcerpts(documentId: documentId)
            if let excerptId, !excerpts.contains(where: { $0.id == excerptId }) { return nil }

            let bound = try document.linkedMindmapId.flatMap { try maps.fetchDocument(id: $0) }
            let existing = try bound ?? maps.fetchDocuments(linkedStudyDocId: documentId).first
            if !synchronize {
                guard let existing else { return nil }
                let topic = excerptId.flatMap { id in existing.nodes.first { $0.linkedStudyExcerptId == id } }
                guard excerptId == nil || topic != nil else { return nil }
                return MindMapDestination(map: existing, topic: topic, updatedExcerpts: [])
            }

            let subset: [StudyExcerpt]
            if let excerptId {
                let ids = StudyRepository.collectSubtreeIds(rootId: excerptId, excerpts: excerpts)
                subset = excerpts.filter { ids.contains($0.id) }
            } else {
                subset = excerpts
            }
            guard !subset.isEmpty else { return nil }

            let rootId = UUID()
            var map = existing ?? MindMapDocument(
                id: CrossLinkIDCodec.resolveUUID("study-document-mind-map:\(documentId.uuidString)"),
                title: document.title, icon: "book.pages", structureRaw: MindMapStructure.mindMap.rawValue,
                themeId: "dawnPaper", rootNodeId: rootId,
                nodes: [MindMapNodeModel(id: rootId, parentId: nil, title: document.title)],
                linkedStudyDocId: documentId
            )
            let topicByExcerpt = map.mergeStudyExcerpts(subset.map(MindMapExcerptImportItem.init(excerpt:)), documentId: documentId)
            let saved = try maps.saveDocument(map)
            try study.bindMindMap(saved.id, to: documentId, topics: topicByExcerpt)
            _ = try links.link(sourceKind: .studyDocument, sourceId: documentId,
                               targetKind: .mindMap, targetId: saved.id, relation: .compiledTo)
            for excerpt in subset {
                guard let topicId = topicByExcerpt[excerpt.id] else { continue }
                _ = try links.link(sourceKind: .mindMap, sourceId: saved.id, sourceSubId: topicId.uuidString,
                                   targetKind: .studyExcerpt, targetId: excerpt.id, relation: .reference)
            }
            let topic = excerptId.flatMap { id in saved.nodes.first { $0.linkedStudyExcerptId == id } }
            return MindMapDestination(map: saved, topic: topic, updatedExcerpts: subset)
        }
    }

    private func linkNote(_ noteId: UUID, to excerptId: UUID) throws {
        _ = try links.link(sourceKind: .studyExcerpt, sourceId: excerptId,
                           targetKind: .note, targetId: noteId, relation: .derivedFrom)
    }

    // Both the desktop app and the CLI may compose these records in the same library.
    private func withWriteLock<T>(_ body: () throws -> T) throws -> T {
        let path = study.database.databaseURL.resolvingSymlinksInPath().path
        guard !path.contains(":memory:") else { return try body() }
        let descriptor = open(path + ".study-links.lock", O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw DatabaseError.executionFailed("Could not lock the Study library.") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw DatabaseError.executionFailed("Could not lock the Study library.")
        }
        return try body()
    }
}

public extension StudyExcerpt {
    var sourceURI: AexusEntityURI {
        AexusEntityURI(kind: .studyExcerpt, entityId: id, pageIndex: pageIndex)
    }
}


public extension MindMapExcerptImportItem {
    init(excerpt: StudyExcerpt) {
        self.init(
            excerptId: excerpt.id, parentExcerptId: excerpt.parentId, title: excerpt.displayTitle,
            quoteText: excerpt.quoteText, commentText: excerpt.commentText, pageIndex: excerpt.pageIndex,
            colorHex: excerpt.colorHex, tags: excerpt.tags, linkedNoteId: excerpt.linkedNoteId
        )
    }
}

public extension MindMapDocument {
    mutating func mergeStudyExcerpts(_ excerpts: [MindMapExcerptImportItem], documentId: UUID?) -> [UUID: UUID] {
        var topicByExcerpt = Dictionary(nodes.compactMap { node in
            node.linkedStudyExcerptId.map { ($0, node.id) }
        }, uniquingKeysWith: { first, _ in first })

        for excerpt in excerpts {
            let quote = excerpt.quoteText.isEmpty ? nil : excerpt.quoteText
            if let topicId = topicByExcerpt[excerpt.excerptId], let index = indexOfNode(id: topicId) {
                nodes[index].title = excerpt.title
                nodes[index].quoteText = quote
                nodes[index].noteText = excerpt.commentText
                nodes[index].sourcePageIndex = excerpt.pageIndex
                nodes[index].colorHex = excerpt.colorHex
                nodes[index].labels = excerpt.tags
                if let documentId { nodes[index].linkedStudyDocumentId = documentId }
                if let noteId = excerpt.linkedNoteId { nodes[index].linkedNoteId = noteId }
            } else {
                let topic = addChildTopic(
                    to: rootNodeId, title: excerpt.title, noteText: excerpt.commentText,
                    colorHex: excerpt.colorHex, labels: excerpt.tags, linkedNoteId: excerpt.linkedNoteId,
                    linkedStudyDocumentId: documentId, linkedStudyExcerptId: excerpt.excerptId,
                    sourcePageIndex: excerpt.pageIndex, quoteText: quote
                )
                topicByExcerpt[excerpt.excerptId] = topic.id
            }
        }
        for excerpt in excerpts {
            guard let topicId = topicByExcerpt[excerpt.excerptId], let index = indexOfNode(id: topicId) else { continue }
            let desiredParent = excerpt.parentExcerptId.flatMap { topicByExcerpt[$0] }
            let parent = desiredParent ?? rootNodeId
            if nodes[index].parentId != parent {
                _ = reparentNode(nodeId: topicId, newParentId: parent)
            }
        }
        normalizeTreeInvariants()
        return topicByExcerpt
    }
}
