import Foundation

extension DrawioRepository {
    public func fetchDiagramSummaries() throws -> [DrawioSummary] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, folder_id, title, icon, accent_hex, is_pinned,
                       auto_bind_new_nodes, sync_edges_to_links, node_count, edge_count,
                       page_count, sort_order, created_at, updated_at
                FROM drawio_diagrams
                ORDER BY is_pinned DESC, sort_order ASC, updated_at DESC;
                """
            ) { row in
                DrawioSummary(
                    id: try row.uuid(0), folderId: row.optionalUUID(1),
                    title: row.string(2), icon: row.string(3), accentHex: row.string(4),
                    isPinned: row.bool(5), autoBindNewNodes: row.bool(6),
                    syncEdgesToNoteLinks: row.bool(7), nodeCount: row.int(8),
                    edgeCount: row.int(9), pageCount: max(1, row.int(10)),
                    sortOrder: row.int(11), createdAt: row.date(12), updatedAt: row.date(13)
                )
            }
        }
    }
}
