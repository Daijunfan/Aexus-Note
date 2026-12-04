import Foundation

extension MindMapRepository {
    public func fetchDocumentSummaries() throws -> [MindMapDocumentSummary] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, title, icon, folder_id, structure_raw, theme_id,
                       linked_study_doc_id, linked_note_id, is_favorite,
                       created_at, updated_at, node_count
                FROM mindmap_documents
                ORDER BY is_favorite DESC, updated_at DESC, created_at DESC;
                """
            ) { row in
                let icon = row.string(2)
                let structure = row.string(4)
                let theme = row.string(5)
                return MindMapDocumentSummary(
                    id: try row.uuid(0), title: row.string(1),
                    icon: icon.isEmpty ? "arrow.triangle.branch" : icon,
                    folderId: row.optionalUUID(3),
                    structureRaw: structure.isEmpty ? MindMapStructure.mindMap.rawValue : structure,
                    themeId: theme.isEmpty ? "classicPaper" : theme,
                    linkedStudyDocId: row.optionalUUID(6), linkedNoteId: row.optionalUUID(7),
                    isFavorite: row.bool(8), createdAt: row.date(9), updatedAt: row.date(10),
                    storedNodeCount: row.int(11)
                )
            }
        }
    }
}
