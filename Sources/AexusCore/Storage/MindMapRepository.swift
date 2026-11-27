import Foundation

/// Thread-safe SQLite repository managing standalone XMind `MindMapDocument` workbooks in Schema v6 (`mindmap_documents`).
/// Completely decoupled from `notes` so mind-map brainstorming never pollutes the Note library.
public final class MindMapRepository: @unchecked Sendable {
    public static let studioPreferencesMetadataKey = "mindmap.studio_preferences.v1"

    public let database: DatabaseManager

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            if let isoString = try? container.decode(String.self),
               let parsed = ISO8601DateFormatter().date(from: isoString) {
                return parsed
            }
            return Date()
        }
        return decoder
    }

    public init(database: DatabaseManager) {
        self.database = database
        try? ensureSchemaExists()
    }

    /// Idempotent table safety guard so isolated in-memory test harnesses always have `mindmap_documents`.
    public func ensureSchemaExists() throws {
        try database.perform { conn in
            try conn.execute("""
            CREATE TABLE IF NOT EXISTS mindmap_documents (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                icon TEXT NOT NULL DEFAULT 'arrow.triangle.branch',
                folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                structure_raw TEXT NOT NULL DEFAULT 'mindMap',
                theme_id TEXT NOT NULL DEFAULT 'classicPaper',
                root_node_id TEXT NOT NULL,
                nodes_json TEXT NOT NULL DEFAULT '[]',
                annotations_json TEXT NOT NULL DEFAULT '{}',
                linked_study_doc_id TEXT REFERENCES study_documents(id) ON DELETE SET NULL,
                linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                node_count INTEGER NOT NULL DEFAULT 1,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_mindmap_docs_updated
                ON mindmap_documents(updated_at DESC);
            """)
        }
    }

    // MARK: - Queries

    private static let selectColumns = """
    SELECT id, title, icon, folder_id, structure_raw, theme_id, root_node_id,
           nodes_json, annotations_json, linked_study_doc_id, linked_note_id,
           is_favorite, node_count, created_at, updated_at
    FROM mindmap_documents
    """

    public func fetchAllDocuments() throws -> [MindMapDocument] {
        try database.perform { conn in
            try conn.query(
                """
                \(Self.selectColumns)
                ORDER BY is_favorite DESC, updated_at DESC, created_at DESC;
                """,
                map: Self.mapDocument
            )
        }
    }

    public func fetchFavoriteDocuments() throws -> [MindMapDocument] {
        try database.perform { conn in
            try conn.query(
                """
                \(Self.selectColumns)
                WHERE is_favorite = 1
                ORDER BY updated_at DESC;
                """,
                map: Self.mapDocument
            )
        }
    }

    public func fetchDocuments(folderId: UUID?) throws -> [MindMapDocument] {
        try database.perform { conn in
            if let folderId {
                return try conn.query(
                    """
                    \(Self.selectColumns)
                    WHERE folder_id = ?
                    ORDER BY is_favorite DESC, updated_at DESC;
                    """,
                    params: [.uuid(folderId)],
                    map: Self.mapDocument
                )
            } else {
                return try conn.query(
                    """
                    \(Self.selectColumns)
                    WHERE folder_id IS NULL
                    ORDER BY is_favorite DESC, updated_at DESC;
                    """,
                    map: Self.mapDocument
                )
            }
        }
    }

    public func fetchDocuments(linkedStudyDocId: UUID) throws -> [MindMapDocument] {
        try database.perform { conn in
            try conn.query(
                """
                \(Self.selectColumns)
                WHERE linked_study_doc_id = ?
                ORDER BY updated_at DESC;
                """,
                params: [.uuid(linkedStudyDocId)],
                map: Self.mapDocument
            )
        }
    }

    public func fetchDocuments(linkedNoteId: UUID) throws -> [MindMapDocument] {
        try database.perform { conn in
            let direct = try conn.query(
                """
                \(Self.selectColumns)
                ORDER BY updated_at DESC;
                """,
                map: Self.mapDocument
            )
            return direct.filter { doc in
                doc.linkedNoteId == linkedNoteId
                    || doc.nodes.contains(where: { $0.linkedNoteId == linkedNoteId })
            }
        }
    }

    public func fetchDocument(id: UUID) throws -> MindMapDocument? {
        try database.perform { conn in
            try conn.queryOne(
                """
                \(Self.selectColumns)
                WHERE id = ?;
                """,
                params: [.uuid(id)],
                map: Self.mapDocument
            )
        }
    }

    public func documentCount() throws -> Int {
        try database.perform { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM mindmap_documents;")
        }
    }

    public func searchDocuments(query: String) throws -> [MindMapDocument] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try fetchAllDocuments()
        guard !trimmed.isEmpty else { return all }
        return all.filter { doc in
            if doc.title.lowercased().contains(trimmed) { return true }
            for node in doc.nodes {
                if node.title.lowercased().contains(trimmed) { return true }
                if node.noteText.lowercased().contains(trimmed) { return true }
                if let quote = node.quoteText, quote.lowercased().contains(trimmed) { return true }
                if node.labels.contains(where: { $0.lowercased().contains(trimmed) }) { return true }
            }
            return false
        }
    }

    // MARK: - Mutations

    @discardableResult
    public func createDocument(
        title: String = "Untitled Mind Map",
        icon: String = "arrow.triangle.branch",
        folderId: UUID? = nil,
        structure: MindMapStructure = .mindMap,
        themeId: String = "classicPaper",
        rootTitle: String? = nil,
        nodes: [MindMapNodeModel]? = nil,
        annotations: MindMapAnnotationsPayload = MindMapAnnotationsPayload(),
        linkedStudyDocId: UUID? = nil,
        linkedNoteId: UUID? = nil,
        isFavorite: Bool = false
    ) throws -> MindMapDocument {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleanTitle.isEmpty ? "Untitled Mind Map" : cleanTitle
        let now = Date()
        let rootId = UUID()
        let initialNodes: [MindMapNodeModel] = nodes ?? [
            MindMapNodeModel(
                id: rootId,
                parentId: nil,
                title: (rootTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? effectiveTitle,
                sortOrder: 0,
                createdAt: now,
                updatedAt: now
            )
        ]

        let doc = MindMapDocument(
            id: UUID(),
            title: effectiveTitle,
            icon: icon,
            folderId: folderId,
            structureRaw: structure.rawValue,
            themeId: themeId,
            rootNodeId: initialNodes.first(where: { $0.parentId == nil })?.id ?? rootId,
            nodes: initialNodes,
            annotations: annotations,
            linkedStudyDocId: linkedStudyDocId,
            linkedNoteId: linkedNoteId,
            isFavorite: isFavorite,
            nodeCount: initialNodes.count,
            createdAt: now,
            updatedAt: now
        )
        return try saveDocument(doc, preserveUpdatedAt: true)
    }

    @discardableResult
    public func saveDocument(
        _ document: MindMapDocument,
        preserveUpdatedAt: Bool = false
    ) throws -> MindMapDocument {
        var normalized = document
        normalized.normalizeTreeInvariants()
        if !preserveUpdatedAt {
            normalized.updatedAt = Date()
        }

        try database.inTransaction { conn in
            if let folderId = normalized.folderId {
                let exists = try Self.rowExists(table: "folders", id: folderId, on: conn)
                if !exists { normalized.folderId = nil }
            }
            if let studyDocId = normalized.linkedStudyDocId {
                let exists = try Self.rowExists(table: "study_documents", id: studyDocId, on: conn)
                if !exists { normalized.linkedStudyDocId = nil }
            }
            if let noteId = normalized.linkedNoteId {
                let exists = try Self.rowExists(table: "notes", id: noteId, on: conn)
                if !exists { normalized.linkedNoteId = nil }
            }
            try Self.upsertDocument(normalized, on: conn)
        }
        return normalized
    }

    @discardableResult
    public func duplicateDocument(id: UUID) throws -> MindMapDocument? {
        guard let original = try fetchDocument(id: id) else { return nil }
        let now = Date()
        var idRemap: [UUID: UUID] = [:]
        for node in original.nodes {
            idRemap[node.id] = UUID()
        }

        let clonedNodes: [MindMapNodeModel] = original.nodes.map { node in
            var copy = node
            copy.id = idRemap[node.id] ?? UUID()
            copy.parentId = node.parentId.flatMap { idRemap[$0] }
            copy.createdAt = now
            copy.updatedAt = now
            return copy
        }

        var clonedAnnotations = original.annotations
        clonedAnnotations.boundaries = original.annotations.boundaries.compactMap { b in
            guard let mappedRoot = idRemap[b.rootNodeId] else { return nil }
            return MindMapBoundary(
                id: UUID(),
                rootNodeId: mappedRoot,
                nodeIds: b.nodeIds.compactMap { idRemap[$0] },
                title: b.title,
                colorHex: b.colorHex,
                isDashed: b.isDashed
            )
        }
        clonedAnnotations.summaries = original.annotations.summaries.compactMap { s in
            guard let mappedParent = idRemap[s.parentNodeId] else { return nil }
            return MindMapSummary(
                id: UUID(),
                parentNodeId: mappedParent,
                targetNodeIds: s.targetNodeIds.compactMap { idRemap[$0] },
                title: s.title,
                colorHex: s.colorHex
            )
        }
        clonedAnnotations.relationships = original.annotations.relationships.compactMap { r in
            guard let src = idRemap[r.sourceNodeId], let dst = idRemap[r.targetNodeId] else { return nil }
            return MindMapRelationship(
                id: UUID(),
                sourceNodeId: src,
                targetNodeId: dst,
                label: r.label,
                colorHex: r.colorHex,
                bendOffset: r.bendOffset,
                isDashed: r.isDashed
            )
        }

        let clone = MindMapDocument(
            id: UUID(),
            title: "\(original.title) Copy",
            icon: original.icon,
            folderId: original.folderId,
            structureRaw: original.structureRaw,
            themeId: original.themeId,
            rootNodeId: idRemap[original.rootNodeId] ?? clonedNodes.first?.id,
            nodes: clonedNodes,
            annotations: clonedAnnotations,
            linkedStudyDocId: original.linkedStudyDocId,
            linkedNoteId: original.linkedNoteId,
            isFavorite: false,
            nodeCount: clonedNodes.count,
            createdAt: now,
            updatedAt: now
        )
        return try saveDocument(clone, preserveUpdatedAt: true)
    }

    @discardableResult
    public func toggleFavorite(id: UUID) throws -> MindMapDocument? {
        guard var doc = try fetchDocument(id: id) else { return nil }
        doc.isFavorite.toggle()
        return try saveDocument(doc)
    }

    @discardableResult
    public func renameDocument(id: UUID, title: String) throws -> MindMapDocument? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var doc = try fetchDocument(id: id) else { return nil }
        doc.title = trimmed
        return try saveDocument(doc)
    }

    public func deleteDocument(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run("DELETE FROM mindmap_documents WHERE id = ?;", params: [.uuid(id)])
            // Clean up cross-links referencing this mindmap document if entity_cross_links table exists
            let hasCrossLinks = (try? conn.scalarInt(
                "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'entity_cross_links';"
            )) ?? 0
            if hasCrossLinks > 0 {
                _ = try? conn.run(
                    """
                    DELETE FROM entity_cross_links
                    WHERE (source_kind IN ('mindMap', 'mindMapNode') AND source_id = ?)
                       OR (target_kind IN ('mindMap', 'mindMapNode') AND target_id = ?);
                    """,
                    params: [.uuid(id), .uuid(id)]
                )
            }
        }
    }

    // MARK: - Internal SQLite Mapping

    private static func rowExists(table: String, id: UUID, on conn: DatabaseConnection) throws -> Bool {
        let tableExists = try conn.scalarInt(
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?;",
            params: [.text(table)]
        ) > 0
        guard tableExists else { return false }
        return try conn.scalarInt("SELECT COUNT(*) FROM \(table) WHERE id = ?;", params: [.uuid(id)]) > 0
    }

    private static func upsertDocument(_ doc: MindMapDocument, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let nodesData = try encoder.encode(doc.nodes)
        let nodesJSON = String(data: nodesData, encoding: .utf8) ?? "[]"
        let annotationsData = try encoder.encode(doc.annotations)
        let annotationsJSON = String(data: annotationsData, encoding: .utf8) ?? "{}"

        try conn.run(
            """
            INSERT INTO mindmap_documents (
                id, title, icon, folder_id, structure_raw, theme_id, root_node_id,
                nodes_json, annotations_json, linked_study_doc_id, linked_note_id,
                is_favorite, node_count, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                icon = excluded.icon,
                folder_id = excluded.folder_id,
                structure_raw = excluded.structure_raw,
                theme_id = excluded.theme_id,
                root_node_id = excluded.root_node_id,
                nodes_json = excluded.nodes_json,
                annotations_json = excluded.annotations_json,
                linked_study_doc_id = excluded.linked_study_doc_id,
                linked_note_id = excluded.linked_note_id,
                is_favorite = excluded.is_favorite,
                node_count = excluded.node_count,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(doc.id),
                .text(doc.title),
                .text(doc.icon),
                .optionalUUID(doc.folderId),
                .text(doc.structureRaw),
                .text(doc.themeId),
                .uuid(doc.rootNodeId),
                .text(nodesJSON),
                .text(annotationsJSON),
                .optionalUUID(doc.linkedStudyDocId),
                .optionalUUID(doc.linkedNoteId),
                .bool(doc.isFavorite),
                .int(Int64(doc.nodes.count)),
                .date(doc.createdAt),
                .date(doc.updatedAt)
            ]
        )
    }

    private static func mapDocument(row: SQLiteRow) throws -> MindMapDocument {
        let id = try row.uuid(0)
        let title = row.string(1)
        let icon = row.string(2)
        let folderId = row.optionalUUID(3)
        let structureRaw = row.string(4)
        let themeId = row.string(5)
        let rootNodeId = (try? row.uuid(6)) ?? UUID()
        let nodesJSON = row.string(7)
        let annotationsJSON = row.string(8)
        let linkedStudyDocId = row.optionalUUID(9)
        let linkedNoteId = row.optionalUUID(10)
        let isFavorite = row.bool(11)
        let storedNodeCount = row.int(12)
        let createdAt = row.date(13)
        let updatedAt = row.date(14)

        let decoder = makeDecoder()
        let decodedNodes: [MindMapNodeModel] = {
            guard let data = nodesJSON.data(using: .utf8),
                  let parsed = try? decoder.decode([MindMapNodeModel].self, from: data),
                  !parsed.isEmpty else {
                return [
                    MindMapNodeModel(
                        id: rootNodeId,
                        parentId: nil,
                        title: title.isEmpty ? "Central Topic" : title,
                        createdAt: createdAt,
                        updatedAt: updatedAt
                    )
                ]
            }
            return parsed
        }()

        let decodedAnnotations: MindMapAnnotationsPayload = {
            guard let data = annotationsJSON.data(using: .utf8),
                  let parsed = try? decoder.decode(MindMapAnnotationsPayload.self, from: data) else {
                return MindMapAnnotationsPayload()
            }
            return parsed
        }()

        return MindMapDocument(
            id: id,
            title: title,
            icon: icon.isEmpty ? "arrow.triangle.branch" : icon,
            folderId: folderId,
            structureRaw: structureRaw.isEmpty ? MindMapStructure.mindMap.rawValue : structureRaw,
            themeId: themeId.isEmpty ? "classicPaper" : themeId,
            rootNodeId: rootNodeId,
            nodes: decodedNodes,
            annotations: decodedAnnotations,
            linkedStudyDocId: linkedStudyDocId,
            linkedNoteId: linkedNoteId,
            isFavorite: isFavorite,
            nodeCount: max(storedNodeCount, decodedNodes.count),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}
