import Foundation

/// Evaluates smart-folder rules using the same predicates as metadata projection plans.
public enum SmartFolderEvaluator {
    /// Filters notes in their original order, excluding soft-deleted notes.
    public static func evaluate(
        _ smartFolder: SmartFolder,
        notes: [Note],
        attachments: [Attachment],
        referenceDate: Date = Date()
    ) -> [Note] {
        guard !smartFolder.rules.isEmpty, !notes.isEmpty else { return [] }
        return AexusPerfMetrics.shared.measure(.smartFolderEval) {
            let plan = SmartFolderEvaluationPlan(smartFolder: smartFolder, referenceDate: referenceDate)
            let needsAttachments = plan.requiredInputs.contains(.attachmentKinds)
            let attachmentsByNote: [UUID: [Attachment]] = needsAttachments && !attachments.isEmpty
                ? Dictionary(grouping: attachments, by: \.noteId)
                : [:]
            var matched: [Note] = []
            matched.reserveCapacity(min(notes.count, 64))
            for note in notes where !note.isDeleted {
                let noteAttachments = needsAttachments ? (attachmentsByNote[note.id] ?? []) : []
                if plan.matchesLoaded(note: note, attachments: noteAttachments) {
                    matched.append(note)
                }
            }
            return matched
        }
    }

    public static func matches(
        _ note: Note,
        smartFolder: SmartFolder,
        attachments: [Attachment] = [],
        referenceDate: Date = Date()
    ) -> Bool {
        guard !note.isDeleted, !smartFolder.rules.isEmpty else { return false }
        let needsAttachments = smartFolder.rules.contains {
            if case .hasAttachments = $0 { return true }
            return false
        }
        let noteAttachments = needsAttachments ? attachments.filter { $0.noteId == note.id } : []
        return SmartFolderEvaluationPlan.matchesLoaded(
            note: note, smartFolder: smartFolder,
            attachments: noteAttachments, referenceDate: referenceDate
        )
    }

    /// As before, callers of an individual rule supply its attachment slice and deletion policy.
    public static func matchesRule(
        _ rule: SmartFolderRule,
        note: Note,
        noteAttachments: [Attachment],
        referenceDate: Date = Date()
    ) -> Bool {
        SmartFolderEvaluationPlan.matchesLoadedRule(
            rule, note: note, attachments: noteAttachments, referenceDate: referenceDate
        )
    }
}
