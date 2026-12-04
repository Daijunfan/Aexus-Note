import Foundation

private struct SmartFolderMaterializationRow {
    let rawID: String
    let summary: NoteSummary
    let hasOverlay: Bool
    let usesStoredPlainText: Bool
    var plainText: String?
    var checklist: SmartFolderChecklistState?
    var hasAudioSegment: Bool?
    var attachmentKinds: Set<AttachmentKind>?

    var input: SmartFolderRuleInput {
        SmartFolderRuleInput(
            summary: summary, plainText: plainText, checklist: checklist,
            hasAudioSegment: hasAudioSegment, attachmentKinds: attachmentKinds
        )
    }
}

extension NoteRepository {
    /// Evaluates every plan against one read snapshot, sharing only the facts actually requested.
    public func fetchSmartFolderSnapshot(
        plans: [UUID: SmartFolderEvaluationPlan],
        overlays: [UUID: SmartFolderDraftOverlay] = [:]
    ) throws -> SmartFolderCatalogSnapshot {
        try Task.checkCancellation()
        return try database.readTransaction { conn in
            let storedRows = try Self.fetchNoteSummaryRows(
                whereClause: "n.is_deleted = 0", params: [], on: conn
            )
            return try Self.materializeSmartFolderSnapshot(
                plans: plans, overlays: overlays, storedRows: storedRows, on: conn
            )
        }
    }

    internal static func materializeSmartFolderSnapshot(
        plans: [UUID: SmartFolderEvaluationPlan],
        overlays: [UUID: SmartFolderDraftOverlay],
        storedRows: [(rawID: String, summary: NoteSummary)],
        on conn: DatabaseConnection
    ) throws -> SmartFolderCatalogSnapshot {
        try Task.checkCancellation()
        let persistedSummaries = storedRows.map(\.summary)
        var rows = try storedRows.map { stored -> SmartFolderMaterializationRow in
            let overlay = overlays[stored.summary.id]
            if let overlay, overlay.input.summary.id != stored.summary.id {
                throw SmartFolderMaterializationError.overlayIdentityMismatch(
                    key: stored.summary.id, inputID: overlay.input.summary.id
                )
            }
            let replacesMetadata = overlay?.replacesMetadata == true
            let summary: NoteSummary
            if let overlay, overlay.replacesMetadata {
                summary = Self.mergeSmartFolderMetadata(stored.summary, overlay: overlay.input.summary)
            } else {
                summary = stored.summary
            }
            return SmartFolderMaterializationRow(
                rawID: stored.rawID,
                summary: summary,
                hasOverlay: overlay != nil,
                usesStoredPlainText: !replacesMetadata,
                plainText: replacesMetadata ? overlay?.input.plainText : nil,
                checklist: overlay?.input.checklist,
                hasAudioSegment: overlay?.input.hasAudioSegment,
                attachmentKinds: overlay?.input.attachmentKinds
            )
        }
        let allPlans = Array(plans.values)
        guard !allPlans.isEmpty else {
            try Task.checkCancellation()
            return SmartFolderCatalogSnapshot(
                persistedSummaries: persistedSummaries,
                summaries: rows.map(\.summary), matchingIndicesByFolder: [:]
            )
        }
        var needs = try Self.smartFolderNeeds(rows: rows, plans: allPlans)
        if allPlans.allSatisfy({ $0.requiredInputs.subtracting(.plainText).isEmpty }),
           needs.contains(where: { $0.contains(.plainText) }) {
            return try Self.materializeTextOnlySmartFolderSnapshot(
                plans: plans, rows: rows, needs: needs,
                persistedSummaries: persistedSummaries, on: conn
            )
        }
        if needs.contains(where: { $0.contains(.plainText) }) {
            try Self.materializeSmartFolderPlainText(rows: &rows, needs: needs, on: conn)
            needs = try Self.smartFolderNeeds(rows: rows, plans: allPlans)
        }
        if needs.contains(where: { $0.contains(.attachmentKinds) }) {
            try Self.materializeSmartFolderAttachmentKinds(rows: &rows, needs: needs, on: conn)
            needs = try Self.smartFolderNeeds(rows: rows, plans: allPlans)
        }
        if needs.contains(where: { !$0.intersection([.checklist, .audioSegment]).isEmpty }) {
            try Self.materializeSmartFolderBodies(rows: &rows, needs: needs, on: conn)
        }

        var matches: [UUID: [Int]] = [:]
        matches.reserveCapacity(plans.count)
        for (folderID, plan) in plans {
            var indices: [Int] = []
            for index in rows.indices {
                if index.isMultiple(of: 64) { try Task.checkCancellation() }
                switch plan.decision(for: rows[index].input) {
                case .matches:
                    indices.append(index)
                case .doesNotMatch:
                    break
                case .needsInput(let required):
                    if rows[index].hasOverlay {
                        throw SmartFolderMaterializationError.unresolvedOverlay(
                            noteID: rows[index].summary.id, requirements: required
                        )
                    }
                    throw SmartFolderMaterializationError.unresolvedStoredInput(
                        rawID: rows[index].rawID, requirements: required
                    )
                }
            }
            matches[folderID] = indices
        }
        try Task.checkCancellation()
        return SmartFolderCatalogSnapshot(
            persistedSummaries: persistedSummaries,
            summaries: rows.map(\.summary), matchingIndicesByFolder: matches
        )
    }

    /// Preserve the original raw-ID SQL batches while releasing each batch's text
    /// before reading the next one. Only summaries and ordered positions escape.
    private static func materializeTextOnlySmartFolderSnapshot(
        plans: [UUID: SmartFolderEvaluationPlan],
        rows: [SmartFolderMaterializationRow],
        needs: [SmartFolderInputRequirements],
        persistedSummaries: [NoteSummary],
        on conn: DatabaseConnection
    ) throws -> SmartFolderCatalogSnapshot {
        let orderedPlans = Array(plans)
        var matches = Dictionary(uniqueKeysWithValues: orderedPlans.map { ($0.key, [Int]()) })
        var failures: [UUID: SmartFolderMaterializationError] = [:]
        let candidates = rows.indices.filter {
            needs[$0].contains(.plainText) && rows[$0].plainText == nil && rows[$0].usesStoredPlainText
        }
        var lower = 0
        var candidateOffset = 0
        while lower < rows.count {
            try Task.checkCancellation()
            let candidateEnd = min(candidateOffset + 450, candidates.count)
            let upper = candidateEnd > candidateOffset ? candidates[candidateEnd - 1] + 1 : rows.count
            try autoreleasepool {
                var batchRows = Array(rows[lower..<upper])
                try Self.materializeSmartFolderPlainText(
                    rows: &batchRows, needs: Array(needs[lower..<upper]), on: conn
                )
                for (folderID, plan) in orderedPlans where failures[folderID] == nil {
                    rowLoop: for index in batchRows.indices {
                        if index.isMultiple(of: 64) { try Task.checkCancellation() }
                        switch plan.decision(for: batchRows[index].input) {
                        case .matches:
                            matches[folderID, default: []].append(lower + index)
                        case .doesNotMatch:
                            break
                        case .needsInput(let required):
                            failures[folderID] = batchRows[index].hasOverlay
                                ? .unresolvedOverlay(
                                    noteID: batchRows[index].summary.id, requirements: required
                                )
                                : .unresolvedStoredInput(
                                    rawID: batchRows[index].rawID, requirements: required
                                )
                            break rowLoop
                        }
                    }
                }
            }
            lower = upper
            candidateOffset = candidateEnd
        }
        // The old path completes all text SQL before its plan-first matching pass.
        // Do not let an early row in a later plan change its selected error, or
        // hide a subsequent SQL failure behind a previously observed input error.
        for (folderID, _) in orderedPlans {
            if let failure = failures[folderID] { throw failure }
        }
        try Task.checkCancellation()
        return SmartFolderCatalogSnapshot(
            persistedSummaries: persistedSummaries,
            summaries: rows.map(\.summary), matchingIndicesByFolder: matches
        )
    }

    private static func smartFolderNeeds(
        rows: [SmartFolderMaterializationRow], plans: [SmartFolderEvaluationPlan]
    ) throws -> [SmartFolderInputRequirements] {
        var needs = Array(repeating: SmartFolderInputRequirements(), count: rows.count)
        for index in rows.indices {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            let input = rows[index].input
            for plan in plans {
                if case .needsInput(let required) = plan.decision(for: input) {
                    needs[index].formUnion(required)
                }
            }
        }
        return needs
    }

    private static func materializeSmartFolderPlainText(
        rows: inout [SmartFolderMaterializationRow],
        needs: [SmartFolderInputRequirements],
        on conn: DatabaseConnection
    ) throws {
        let candidates = rows.indices.filter {
            needs[$0].contains(.plainText) && rows[$0].plainText == nil && rows[$0].usesStoredPlainText
        }
        for start in stride(from: 0, to: candidates.count, by: 450) {
            try Task.checkCancellation()
            let batch = candidates[start..<min(start + 450, candidates.count)]
            let indices = Dictionary(uniqueKeysWithValues: batch.map { (rows[$0].rawID, $0) })
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            _ = try conn.query(
                "SELECT id, plain_text FROM notes WHERE id IN (\(placeholders));",
                params: batch.map { .text(rows[$0].rawID) }
            ) { row -> Void in
                if let index = indices[row.string(0)] {
                    rows[index].plainText = row.string(1)
                }
            }
        }
    }

    private static func materializeSmartFolderAttachmentKinds(
        rows: inout [SmartFolderMaterializationRow],
        needs: [SmartFolderInputRequirements],
        on conn: DatabaseConnection
    ) throws {
        let candidates = rows.indices.filter {
            needs[$0].contains(.attachmentKinds) && rows[$0].attachmentKinds == nil && !rows[$0].hasOverlay
        }
        guard !candidates.isEmpty else { return }
        let requestedOwners = Set(candidates.map { rows[$0].summary.id })
        var kindsByOwner: [UUID: Set<AttachmentKind>] = [:]
        var afterRawID: String?

        // The legacy evaluator groups every attachment owner by decoded UUID, including
        // deleted/case-variant owners. Scan thin bounded batches once, retaining requested groups.
        while true {
            try Task.checkCancellation()
            var sql = "SELECT id, note_id, kind FROM attachments"
            var params: [SQLiteValue] = []
            if let afterRawID {
                sql += " WHERE id > ?"
                params.append(.text(afterRawID))
            }
            sql += " ORDER BY id ASC LIMIT 450;"
            let rawIDs = try conn.query(sql, params: params) { row -> String in
                try Task.checkCancellation()
                _ = try row.uuid(0)
                let owner = try row.uuid(1)
                if requestedOwners.contains(owner) {
                    kindsByOwner[owner, default: []].insert(
                        AttachmentKind(rawValue: row.string(2)) ?? .file
                    )
                }
                return row.string(0)
            }
            guard let last = rawIDs.last else { break }
            afterRawID = last
        }
        for index in candidates {
            rows[index].attachmentKinds = kindsByOwner[rows[index].summary.id] ?? []
        }
    }

    private static func materializeSmartFolderBodies(
        rows: inout [SmartFolderMaterializationRow],
        needs: [SmartFolderInputRequirements],
        on conn: DatabaseConnection
    ) throws {
        let candidates = rows.indices.filter {
            !rows[$0].hasOverlay && !needs[$0].intersection([.checklist, .audioSegment]).isEmpty
        }
        let decoder = makeDecoder()
        for start in stride(from: 0, to: candidates.count, by: 450) {
            try Task.checkCancellation()
            let batch = candidates[start..<min(start + 450, candidates.count)]
            let indices = Dictionary(uniqueKeysWithValues: batch.map { (rows[$0].rawID, $0) })
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            _ = try conn.query(
                "SELECT id, document_json FROM notes WHERE id IN (\(placeholders));",
                params: batch.map { .text(rows[$0].rawID) }
            ) { row -> Void in
                try Task.checkCancellation()
                guard let index = indices[row.string(0)] else { return }
                let requiresChecklist = needs[index].contains(.checklist)
                let requiresAudio = needs[index].contains(.audioSegment)
                let document = row.blob(1).flatMap { try? decoder.decode(NoteDocument.self, from: $0) }
                var hasAny = false
                var hasUnchecked = false
                var hasAudio = false
                if let document {
                    for segment in document.segments {
                        if requiresChecklist, case .richText(_, let paragraphs) = segment {
                            for paragraph in paragraphs where paragraph.style == .checklist {
                                hasAny = true
                                if !paragraph.isChecked {
                                    hasUnchecked = true
                                    break
                                }
                            }
                        }
                        if requiresAudio, case .audio = segment { hasAudio = true }
                        if (!requiresChecklist || hasUnchecked) && (!requiresAudio || hasAudio) { break }
                    }
                }
                // The full-note mapper treats absent or corrupt persisted bodies as empty.
                if requiresChecklist {
                    rows[index].checklist = SmartFolderChecklistState(
                        hasAny: hasAny, hasUnchecked: hasUnchecked
                    )
                }
                if requiresAudio { rows[index].hasAudioSegment = hasAudio }
            }
        }
    }

    private static func mergeSmartFolderMetadata(
        _ stored: NoteSummary, overlay: NoteSummary
    ) -> NoteSummary {
        NoteSummary(
            id: stored.id, folderId: stored.folderId, title: overlay.title, snippet: overlay.snippet,
            isPinned: stored.isPinned, isLocked: stored.isLocked, isQuickNote: stored.isQuickNote,
            isDeleted: stored.isDeleted, deletedAt: stored.deletedAt, createdAt: stored.createdAt,
            updatedAt: overlay.updatedAt, tags: overlay.tags, hasChecklist: overlay.hasChecklist,
            hasAttachments: overlay.hasAttachments, hasTables: overlay.hasTables,
            hasSketches: overlay.hasSketches, hasLinks: overlay.hasLinks, hasMath: overlay.hasMath,
            wordCount: overlay.wordCount, characterCount: overlay.characterCount,
            thumbnailAttachmentId: stored.thumbnailAttachmentId ?? overlay.thumbnailAttachmentId,
            sortOrder: stored.sortOrder
        )
    }
}
