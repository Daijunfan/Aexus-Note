import Foundation

extension CrossLinkRepository {
    struct ScalarMetadataRows {
        typealias NoteRow = (title: String, snippet: String, isLocked: Bool, isDeleted: Bool)
        typealias StudyDocumentRow = (title: String, format: String, pageCount: Int)
        typealias StudyExcerptRow = (cardTitle: String, quoteText: String, pageIndex: Int)
        typealias StudyFlashcardRow = (front: String, deck: String)
        typealias BlockPageRow = (title: String, icon: String, isDeleted: Bool)
        typealias TitleIconRow = (title: String, icon: String)

        var notes: [UUID: NoteRow] = [:]
        var studyDocuments: [UUID: StudyDocumentRow] = [:]
        var studyExcerpts: [UUID: StudyExcerptRow] = [:]
        var studyFlashcards: [UUID: StudyFlashcardRow] = [:]
        var blockPages: [UUID: BlockPageRow] = [:]
        var workspaceDatabases: [UUID: TitleIconRow] = [:]
        var workspaceItems: [UUID: String] = [:]
        var drawioDiagrams: [UUID: TitleIconRow] = [:]
    }

    static func prefetchScalarMetadata(
        for endpoints: Set<CrossLinkEndpoint>,
        on conn: DatabaseConnection
    ) throws -> ScalarMetadataRows {
        var idsByKind: [CrossLinkEntityKind: Set<UUID>] = [:]
        for endpoint in endpoints {
            idsByKind[endpoint.kind, default: []].insert(endpoint.entityId)
        }

        var rows = ScalarMetadataRows()
        rows.notes = try queryByPrimaryKeys(
            columns: "title, snippet, is_locked, is_deleted", columnCount: 4,
            table: "notes", ids: idsByKind[.note] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1), $0.bool(2), $0.bool(3)) }
        )
        rows.studyDocuments = try queryByPrimaryKeys(
            columns: "title, format, page_count", columnCount: 3,
            table: "study_documents", ids: idsByKind[.studyDocument] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1), $0.int(2)) }
        )
        rows.studyExcerpts = try queryByPrimaryKeys(
            columns: "card_title, quote_text, page_index", columnCount: 3,
            table: "study_excerpts", ids: idsByKind[.studyExcerpt] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1), $0.int(2)) }
        )
        rows.studyFlashcards = try queryByPrimaryKeys(
            columns: "front, deck_name", columnCount: 2,
            table: "study_flashcards", ids: idsByKind[.studyFlashcard] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1)) }
        )
        rows.blockPages = try queryByPrimaryKeys(
            columns: "title, icon, is_deleted", columnCount: 3,
            table: "block_pages", ids: idsByKind[.blockPage] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1), $0.bool(2)) }
        )
        rows.workspaceDatabases = try queryByPrimaryKeys(
            columns: "title, icon", columnCount: 2,
            table: "workspace_databases", ids: idsByKind[.workspaceDatabase] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1)) }
        )
        rows.workspaceItems = try queryByPrimaryKeys(
            columns: "title", columnCount: 1,
            table: "workspace_items", ids: idsByKind[.workspaceItem] ?? [], on: conn,
            map: { $0.string(0) }
        )
        rows.drawioDiagrams = try queryByPrimaryKeys(
            columns: "title, icon", columnCount: 2,
            table: "drawio_diagrams", ids: idsByKind[.drawioDiagram] ?? [], on: conn,
            map: { ($0.string(0), $0.string(1)) }
        )
        return rows
    }

    private static func queryByPrimaryKeys<Value>(
        columns: String,
        columnCount: Int32,
        table: String,
        ids: Set<UUID>,
        on conn: DatabaseConnection,
        map: (SQLiteRow) throws -> Value
    ) throws -> [UUID: Value] {
        guard !ids.isEmpty else { return [:] }
        let identifiers = Array(ids)
        var result: [UUID: Value] = [:]
        result.reserveCapacity(identifiers.count)
        for start in stride(from: 0, to: identifiers.count, by: 400) {
            let batch = identifiers[start..<min(start + 400, identifiers.count)]
            var params: [SQLiteValue] = []
            params.reserveCapacity(batch.count * 2)
            for id in batch {
                params.append(.uuid(id))
                params.append(.text(id.uuidString.lowercased()))
            }
            let placeholders = Array(repeating: "?", count: params.count).joined(separator: ",")
            let rows: [(rawID: String, value: Value)] = try conn.query(
                """
                SELECT \(columns), id FROM \(table)
                WHERE id IN (\(placeholders));
                """,
                params: params,
                map: { row in (rawID: row.string(columnCount), value: try map(row)) }
            )
            var valuesByRawID: [String: Value] = [:]
            valuesByRawID.reserveCapacity(rows.count)
            for row in rows { valuesByRawID.updateValue(row.value, forKey: row.rawID) }

            // Keep the original uppercase-first, lowercase-fallback PK semantics.
            // UUID-keying rows before this step would lose that precedence.
            for id in batch {
                if let exact = valuesByRawID[id.uuidString] {
                    result.updateValue(exact, forKey: id)
                } else if let lowercase = valuesByRawID[id.uuidString.lowercased()] {
                    result.updateValue(lowercase, forKey: id)
                }
            }
        }
        return result
    }
}
