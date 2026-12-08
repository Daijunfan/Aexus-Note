import Foundation

/// SQLite repository for standalone Topology Maps, Map folders, and decoupled Map-owned notes.
public final class TopologyMapRepository: @unchecked Sendable {
    public let db: DatabaseManager

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return dec
    }()

    public init(database: DatabaseManager) {
        self.db = database
    }

    // MARK: - Folders

    public func fetchAllFolders() throws -> [TopologyFolder] {
        try db.read { conn in
            try conn.query(
                """
                SELECT id, name, parent_id, sort_order, created_at, updated_at
                FROM topology_folders
                ORDER BY sort_order ASC, created_at ASC;
                """
            ) { row in
                TopologyFolder(
                    id: try row.uuid(0),
                    name: row.string(1),
                    parentId: row.optionalUUID(2),
                    sortOrder: row.int(3),
                    createdAt: row.date(4),
                    updatedAt: row.date(5)
                )
            }
        }
    }

    @discardableResult
    public func createFolder(name: String, parentId: UUID? = nil) throws -> TopologyFolder {
        let now = Date()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? L10n.t("新建文件夹", "New Folder") : trimmed
        return try db.inTransaction { conn in
            let nextOrder = try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM topology_folders WHERE parent_id IS ?;",
                params: [.optionalUUID(parentId)]
            )
            let folder = TopologyFolder(
                id: UUID(),
                name: resolvedName,
                parentId: parentId,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try conn.run(
                """
                INSERT INTO topology_folders (id, name, parent_id, sort_order, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(folder.id),
                    .text(folder.name),
                    .optionalUUID(folder.parentId),
                    .int(Int64(folder.sortOrder)),
                    .date(folder.createdAt),
                    .date(folder.updatedAt)
                ]
            )
            return folder
        }
    }

    public func renameFolder(id: UUID, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try db.perform { conn in
            try conn.run(
                "UPDATE topology_folders SET name = ?, updated_at = ? WHERE id = ?;",
                params: [.text(trimmed), .date(Date()), .uuid(id)]
            )
        }
    }

    public func moveFolder(id: UUID, toParent parentId: UUID?) throws {
        guard id != parentId else { return }
        try db.inTransaction { conn in
            // Guard against cycles
            var cursor = parentId
            while let current = cursor {
                if current == id { return }
                cursor = try conn.queryOne(
                    "SELECT parent_id FROM topology_folders WHERE id = ?;",
                    params: [.uuid(current)]
                ) { $0.optionalUUID(0) } ?? nil
            }
            try conn.run(
                "UPDATE topology_folders SET parent_id = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalUUID(parentId), .date(Date()), .uuid(id)]
            )
        }
    }

    public func deleteFolder(id: UUID) throws {
        try db.inTransaction { conn in
            // Reparent maps inside this folder (or any descendant folder) to the deleted folder's parent so no maps are lost
            let parentId: UUID? = try conn.queryOne(
                "SELECT parent_id FROM topology_folders WHERE id = ?;",
                params: [.uuid(id)]
            ) { $0.optionalUUID(0) } ?? nil

            var allIds: [UUID] = [id]
            var queue: [UUID] = [id]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                let children: [UUID] = try conn.query(
                    "SELECT id FROM topology_folders WHERE parent_id = ?;",
                    params: [.uuid(current)]
                ) { try $0.uuid(0) }
                allIds.append(contentsOf: children)
                queue.append(contentsOf: children)
            }

            for fid in allIds {
                try conn.run(
                    "UPDATE topology_maps SET folder_id = ?, updated_at = ? WHERE folder_id = ?;",
                    params: [.optionalUUID(parentId), .date(Date()), .uuid(fid)]
                )
            }
            try conn.run("DELETE FROM topology_folders WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Maps

    public func fetchAllMaps() throws -> [TopologyMapDocument] {
        try db.read { conn in
            try conn.query(
                """
                SELECT id, title, folder_id, nodes_json, edges_json, sort_order, created_at, updated_at
                FROM topology_maps
                ORDER BY sort_order ASC, updated_at DESC;
                """
            ) { row in
                try decodeMapRow(row)
            }
        }
    }

    public func fetchMap(id: UUID) throws -> TopologyMapDocument? {
        try db.read { conn in
            try conn.queryOne(
                """
                SELECT id, title, folder_id, nodes_json, edges_json, sort_order, created_at, updated_at
                FROM topology_maps
                WHERE id = ?;
                """,
                params: [.uuid(id)]
            ) { row in
                try decodeMapRow(row)
            }
        }
    }

    @discardableResult
    public func createMap(
        title: String,
        folderId: UUID? = nil,
        nodes: [TopologyNode] = [],
        edges: [TopologyEdge] = []
    ) throws -> TopologyMapDocument {
        let now = Date()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("未命名图谱", "Untitled Map") : trimmed
        let nodesJSON = try encodeJSON(nodes)
        let edgesJSON = try encodeJSON(edges)
        return try db.inTransaction { conn in
            let nextOrder = try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM topology_maps WHERE folder_id IS ?;",
                params: [.optionalUUID(folderId)]
            )
            let map = TopologyMapDocument(
                id: UUID(),
                title: resolvedTitle,
                folderId: folderId,
                nodes: nodes,
                edges: edges,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try conn.run(
                """
                INSERT INTO topology_maps (id, title, folder_id, nodes_json, edges_json, sort_order, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(map.id),
                    .text(map.title),
                    .optionalUUID(map.folderId),
                    .text(nodesJSON),
                    .text(edgesJSON),
                    .int(Int64(map.sortOrder)),
                    .date(map.createdAt),
                    .date(map.updatedAt)
                ]
            )
            return map
        }
    }

    @discardableResult
    public func saveMap(_ map: TopologyMapDocument) throws -> TopologyMapDocument {
        var updated = map
        updated.updatedAt = Date()
        let nodesJSON = try encodeJSON(updated.nodes)
        let edgesJSON = try encodeJSON(updated.edges)
        try db.perform { conn in
            try conn.run(
                """
                UPDATE topology_maps
                SET title = ?, folder_id = ?, nodes_json = ?, edges_json = ?, sort_order = ?, updated_at = ?
                WHERE id = ?;
                """,
                params: [
                    .text(updated.title),
                    .optionalUUID(updated.folderId),
                    .text(nodesJSON),
                    .text(edgesJSON),
                    .int(Int64(updated.sortOrder)),
                    .date(updated.updatedAt),
                    .uuid(updated.id)
                ]
            )
        }
        return updated
    }

    public func renameMap(id: UUID, title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try db.perform { conn in
            try conn.run(
                "UPDATE topology_maps SET title = ?, updated_at = ? WHERE id = ?;",
                params: [.text(trimmed), .date(Date()), .uuid(id)]
            )
        }
    }

    public func moveMap(id: UUID, toFolder folderId: UUID?) throws {
        try db.perform { conn in
            try conn.run(
                "UPDATE topology_maps SET folder_id = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalUUID(folderId), .date(Date()), .uuid(id)]
            )
        }
    }

    @discardableResult
    public func duplicateMap(id: UUID) throws -> TopologyMapDocument? {
        guard let original = try fetchMap(id: id) else { return nil }
        let now = Date()
        let newMapId = UUID()

        var oldToNewNodeId: [UUID: UUID] = [:]
        var oldToNewDetachedId: [UUID: UUID] = [:]
        var clonedNodes: [TopologyNode] = []

        for node in original.nodes {
            let newNodeId = UUID()
            oldToNewNodeId[node.id] = newNodeId
            var binding = node.noteBinding
            if case .detachedMapNote(let oldDetachedId) = binding {
                let newDetachedId = UUID()
                oldToNewDetachedId[oldDetachedId] = newDetachedId
                binding = .detachedMapNote(mapNoteId: newDetachedId)
            }
            clonedNodes.append(TopologyNode(
                id: newNodeId,
                code: node.code,
                title: node.title,
                x: node.x,
                y: node.y,
                colorHex: node.colorHex,
                noteBinding: binding
            ))
        }

        let clonedEdges: [TopologyEdge] = original.edges.compactMap { edge in
            guard let src = oldToNewNodeId[edge.sourceNodeId],
                  let dst = oldToNewNodeId[edge.targetNodeId] else { return nil }
            return TopologyEdge(id: UUID(), sourceNodeId: src, targetNodeId: dst, label: edge.label)
        }

        let originalDetached = try fetchDetachedNotes(forMap: original.id)
        let copyTitle = original.title + L10n.t(" 副本", " Copy")
        let nodesJSON = try encodeJSON(clonedNodes)
        let edgesJSON = try encodeJSON(clonedEdges)

        return try db.inTransaction { conn in
            let nextOrder = try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM topology_maps WHERE folder_id IS ?;",
                params: [.optionalUUID(original.folderId)]
            )
            let created = TopologyMapDocument(
                id: newMapId,
                title: copyTitle,
                folderId: original.folderId,
                nodes: clonedNodes,
                edges: clonedEdges,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try conn.run(
                """
                INSERT INTO topology_maps (id, title, folder_id, nodes_json, edges_json, sort_order, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(created.id),
                    .text(created.title),
                    .optionalUUID(created.folderId),
                    .text(nodesJSON),
                    .text(edgesJSON),
                    .int(Int64(created.sortOrder)),
                    .date(created.createdAt),
                    .date(created.updatedAt)
                ]
            )
            for detached in originalDetached {
                guard let newDetachedId = oldToNewDetachedId[detached.id] else { continue }
                let docJSON = try encodeJSON(detached.document)
                try conn.run(
                    """
                    INSERT INTO topology_detached_notes (id, map_id, title, document_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .uuid(newDetachedId),
                        .uuid(newMapId),
                        .text(detached.title),
                        .text(docJSON),
                        .date(now),
                        .date(now)
                    ]
                )
            }
            return created
        }
    }

    public func deleteMap(id: UUID) throws {
        try db.inTransaction { conn in
            try conn.run("DELETE FROM topology_detached_notes WHERE map_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM topology_maps WHERE id = ?;", params: [.uuid(id)])
        }
    }

    @discardableResult
    public func pruneOrphanedDetachedNotes() throws -> Int {
        let allMaps = try fetchAllMaps()
        var referencedIds = Set<UUID>()
        for map in allMaps {
            for node in map.nodes {
                if case .detachedMapNote(let detachedId) = node.noteBinding {
                    referencedIds.insert(detachedId)
                }
            }
        }
        return try db.inTransaction { conn in
            let existingIds: [UUID] = try conn.query("SELECT id FROM topology_detached_notes;") { row in
                try row.uuid(0)
            }
            var deletedCount = 0
            for id in existingIds where !referencedIds.contains(id) {
                try conn.run("DELETE FROM topology_detached_notes WHERE id = ?;", params: [.uuid(id)])
                deletedCount += 1
            }
            return deletedCount
        }
    }

    // MARK: - Decoupled Map-Owned Notes

    public func fetchDetachedNote(id: UUID) throws -> TopologyDetachedNote? {
        try db.read { conn in
            try conn.queryOne(
                """
                SELECT id, map_id, title, document_json, created_at, updated_at
                FROM topology_detached_notes
                WHERE id = ?;
                """,
                params: [.uuid(id)]
            ) { row in
                try decodeDetachedNoteRow(row)
            }
        }
    }

    public func fetchDetachedNotes(forMap mapId: UUID) throws -> [TopologyDetachedNote] {
        try db.read { conn in
            try conn.query(
                """
                SELECT id, map_id, title, document_json, created_at, updated_at
                FROM topology_detached_notes
                WHERE map_id = ?
                ORDER BY created_at ASC;
                """,
                params: [.uuid(mapId)]
            ) { row in
                try decodeDetachedNoteRow(row)
            }
        }
    }

    @discardableResult
    public func createDetachedNote(mapId: UUID, title: String, initialBody: String = "") throws -> TopologyDetachedNote {
        let now = Date()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("节点笔记", "Node Note") : trimmed
        let initialText = initialBody.isEmpty ? resolvedTitle + "\n" : "\(resolvedTitle)\n\(initialBody)"
        let document = NoteDocument.fromPlainText(initialText)
        let note = TopologyDetachedNote(
            id: UUID(),
            mapId: mapId,
            title: resolvedTitle,
            document: document,
            createdAt: now,
            updatedAt: now
        )
        try saveDetachedNote(note)
        return note
    }

    @discardableResult
    public func saveDetachedNote(_ note: TopologyDetachedNote) throws -> TopologyDetachedNote {
        var updated = note
        updated.updatedAt = Date()
        let extractedTitle = updated.document.extractedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extractedTitle.isEmpty {
            updated.title = extractedTitle
        }
        let docJSON = try encodeJSON(updated.document)
        try db.perform { conn in
            try conn.run(
                """
                INSERT INTO topology_detached_notes (id, map_id, title, document_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    document_json = excluded.document_json,
                    updated_at = excluded.updated_at;
                """,
                params: [
                    .uuid(updated.id),
                    .uuid(updated.mapId),
                    .text(updated.title),
                    .text(docJSON),
                    .date(updated.createdAt),
                    .date(updated.updatedAt)
                ]
            )
        }
        return updated
    }

    public func deleteDetachedNote(id: UUID) throws {
        try db.perform { conn in
            try conn.run("DELETE FROM topology_detached_notes WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Helpers

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    private func decodeMapRow(_ row: SQLiteRow) throws -> TopologyMapDocument {
        let nodesJSON = row.string(3)
        let edgesJSON = row.string(4)
        let nodes = (try? decoder.decode([TopologyNode].self, from: Data(nodesJSON.utf8))) ?? []
        let edges = (try? decoder.decode([TopologyEdge].self, from: Data(edgesJSON.utf8))) ?? []
        return TopologyMapDocument(
            id: try row.uuid(0),
            title: row.string(1),
            folderId: row.optionalUUID(2),
            nodes: nodes,
            edges: edges,
            sortOrder: row.int(5),
            createdAt: row.date(6),
            updatedAt: row.date(7)
        )
    }

    private func decodeDetachedNoteRow(_ row: SQLiteRow) throws -> TopologyDetachedNote {
        let docJSON = row.string(3)
        let doc = (try? decoder.decode(NoteDocument.self, from: Data(docJSON.utf8))) ?? NoteDocument.fromPlainText("")
        return TopologyDetachedNote(
            id: try row.uuid(0),
            mapId: try row.uuid(1),
            title: row.string(2),
            document: doc,
            createdAt: row.date(4),
            updatedAt: row.date(5)
        )
    }
}
