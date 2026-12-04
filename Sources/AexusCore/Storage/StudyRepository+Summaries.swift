import Foundation

extension StudyRepository {
    public func fetchDocumentSummaries() throws -> [StudyDocumentSummary] {
        try database.read { conn in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try conn.query(
                """
                SELECT id, title, file_path, format, page_count, current_page,
                       reading_progress, paper_tone, folder_id, linked_mindmap_id,
                       linked_note_id, created_at, updated_at, source_url,
                       file_extension, metadata_json
                FROM study_documents ORDER BY updated_at DESC, created_at DESC;
                """
            ) { row in
                let metadata = (try? decoder.decode(
                    StudyDocumentMetadata.self, from: Data(row.string(15).utf8)
                )) ?? StudyDocumentMetadata()
                let filePath = row.string(2)
                let source = row.optionalString(13)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let sourceURL = source.flatMap { $0.isEmpty ? nil : $0 } ?? metadata.sourceURL
                // The full model first infers fileExtension from the path, then
                // resolvedFileExtension consults metadata only if that is absent.
                let columnExtension = Self.normalizedSummaryExtension(row.optionalString(14))
                let pathExtension = (filePath as NSString).pathExtension.lowercased()
                let inferredExtension = pathExtension.isEmpty ? nil : pathExtension
                let initialExtension = columnExtension ?? inferredExtension
                let fileExtension = Self.normalizedSummaryExtension(initialExtension)
                    ?? Self.normalizedSummaryExtension(metadata.fileExtension) ?? inferredExtension
                let progress = row.double(6)
                return StudyDocumentSummary(
                    id: try row.uuid(0), title: row.string(1), filePath: filePath,
                    format: StudyDocumentFormat.fromStorageString(row.string(3)),
                    pageCount: max(1, row.int(4)), currentPage: max(0, row.int(5)),
                    readingProgress: min(1, max(0, progress.isFinite ? progress : 0)),
                    paperTone: StudyPaperTone.fromStorageString(row.string(7)),
                    folderId: row.optionalUUID(8), linkedMindmapId: row.optionalUUID(9),
                    linkedNoteId: row.optionalUUID(10), createdAt: row.date(11),
                    updatedAt: row.date(12), sourceURL: sourceURL,
                    resolvedFileExtension: fileExtension, tags: metadata.tags
                )
            }
        }
    }

    private static func normalizedSummaryExtension(_ value: String?) -> String? {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(),
              !normalized.isEmpty else { return nil }
        return normalized
    }
}
