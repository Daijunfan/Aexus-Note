import Foundation

extension NoteRepository {
    /// Active and trash ordering jointly define the legacy last-row UUID lookup.
    public func fetchNoteCatalogSnapshot(
        plans: [UUID: SmartFolderEvaluationPlan],
        overlays: [UUID: SmartFolderDraftOverlay] = [:]
    ) throws -> NoteCatalogSnapshot {
        try Task.checkCancellation()
        return try database.readTransaction { conn in
            let activeRows = try Self.fetchNoteSummaryRows(
                whereClause: "n.is_deleted = 0", params: [], on: conn
            )
            let smartFolders = try Self.materializeSmartFolderSnapshot(
                plans: plans, overlays: overlays, storedRows: activeRows, on: conn
            )
            let deletedRows = try Self.fetchRecentlyDeletedNoteSummaryRows(on: conn)
            var references: [UUID: NoteRowReference] = [:]
            references.reserveCapacity(activeRows.count + deletedRows.count)
            for (index, row) in activeRows.enumerated() {
                if index.isMultiple(of: 64) { try Task.checkCancellation() }
                references[row.summary.id] = NoteRowReference(rawID: row.rawID, noteID: row.summary.id)
            }
            for (index, row) in deletedRows.enumerated() {
                if index.isMultiple(of: 64) { try Task.checkCancellation() }
                references[row.summary.id] = NoteRowReference(rawID: row.rawID, noteID: row.summary.id)
            }
            try Task.checkCancellation()
            return NoteCatalogSnapshot(
                smartFolders: smartFolders,
                recentlyDeletedSummaries: deletedRows.map(\.summary),
                referencesByID: references
            )
        }
    }

    /// Reads the referenced row's current body, including a referenced trash row.
    public func fetchNote(reference: NoteRowReference) throws -> Note? {
        try fetchNotes(references: [reference])[reference]
    }

    /// Missing exact keys are omitted; callers retain their requested order and duplicates.
    public func fetchNotes(references: [NoteRowReference]) throws -> [NoteRowReference: Note] {
        try Task.checkCancellation()
        guard !references.isEmpty else { return [:] }
        let notesByRawID = try fetchNotesByRawIDs(
            references.map(\.rawID), includeDeleted: true
        )
        var notes: [NoteRowReference: Note] = [:]
        notes.reserveCapacity(notesByRawID.count)
        for (index, reference) in references.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            if let note = notesByRawID[reference.rawID] {
                notes[reference] = note
            }
        }
        return notes
    }
}
