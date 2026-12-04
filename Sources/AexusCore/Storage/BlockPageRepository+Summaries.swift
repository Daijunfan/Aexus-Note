import Foundation

extension BlockPageRepository {
    public func fetchPageSummaries(
        includeDeleted: Bool = false,
        includeTemplates: Bool = false,
        includeSyncedSources: Bool = false
    ) throws -> [BlockPageSummary] {
        try database.read { conn in
            var conditions: [String] = []
            if !includeDeleted { conditions.append("is_deleted = 0") }
            if !includeTemplates { conditions.append("is_template = 0") }
            let predicate = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
            let decoder = JSONDecoder()
            let summaries = try conn.query(
                """
                SELECT id, parent_page_id, folder_id, title, icon, cover_style,
                       is_favorite, is_template, is_full_width, is_deleted,
                       linked_note_id, sort_order, created_at, updated_at, properties_json
                FROM block_pages \(predicate)
                ORDER BY sort_order ASC, created_at ASC;
                """
            ) { row -> BlockPageSummary in
                let raw = row.string(14)
                let properties: [String: String]
                if !raw.isEmpty, raw != "{}",
                   let decoded = try? decoder.decode([String: String].self, from: Data(raw.utf8)) {
                    properties = decoded
                } else {
                    properties = [:]
                }
                return BlockPageSummary(
                    id: try row.uuid(0), parentPageId: row.optionalUUID(1),
                    folderId: row.optionalUUID(2), title: row.string(3),
                    icon: row.string(4).trimmingCharacters(in: .whitespacesAndNewlines),
                    coverStyle: row.optionalString(5), isFavorite: row.bool(6),
                    isTemplate: row.bool(7), isFullWidth: row.bool(8),
                    isDeleted: row.bool(9),
                    isSyncedSource: properties[BlockPage.syncedSourcePropertyKey] == "true",
                    linkedNoteId: row.optionalUUID(10), sortOrder: row.int(11),
                    createdAt: row.date(12), updatedAt: row.date(13)
                )
            }
            return includeSyncedSources ? summaries : summaries.filter { !$0.isSyncedSource }
        }
    }
}
