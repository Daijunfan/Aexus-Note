import Foundation

/// Evaluates `SmartFolder` rule predicates against notes and their attachments.
public enum SmartFolderEvaluator {
    /// Filters `notes` matching `smartFolder` rules (excluding soft-deleted notes).
    public static func evaluate(
        _ smartFolder: SmartFolder,
        notes: [Note],
        attachments: [Attachment],
        referenceDate: Date = Date()
    ) -> [Note] {
        let attachmentsByNote = Dictionary(grouping: attachments, by: \.noteId)
        return notes.filter { note in
            matches(
                note,
                smartFolder: smartFolder,
                noteAttachments: attachmentsByNote[note.id] ?? [],
                referenceDate: referenceDate
            )
        }
    }

    /// Evaluates whether a single note matches `smartFolder`.
    public static func matches(
        _ note: Note,
        smartFolder: SmartFolder,
        attachments: [Attachment] = [],
        referenceDate: Date = Date()
    ) -> Bool {
        let noteAttachments = attachments.filter { $0.noteId == note.id }
        return matches(note, smartFolder: smartFolder, noteAttachments: noteAttachments, referenceDate: referenceDate)
    }

    private static func matches(
        _ note: Note,
        smartFolder: SmartFolder,
        noteAttachments: [Attachment],
        referenceDate: Date
    ) -> Bool {
        guard !note.isDeleted else { return false }
        guard !smartFolder.rules.isEmpty else { return false }

        switch smartFolder.matchMode {
        case .all:
            return smartFolder.rules.allSatisfy {
                matchesRule($0, note: note, noteAttachments: noteAttachments, referenceDate: referenceDate)
            }
        case .any:
            return smartFolder.rules.contains {
                matchesRule($0, note: note, noteAttachments: noteAttachments, referenceDate: referenceDate)
            }
        }
    }

    public static func matchesRule(
        _ rule: SmartFolderRule,
        note: Note,
        noteAttachments: [Attachment],
        referenceDate: Date = Date()
    ) -> Bool {
        if case .isLocked(let expected) = rule {
            return note.isLocked == expected
        }
        // Never allow locked notes to match non-`.isLocked` smart folder predicates to prevent metadata leaks.
        if note.isLocked {
            return false
        }

        switch rule {
        case .tag(let rawTag):
            let normalized = rawTag
                .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                .lowercased()
            guard !normalized.isEmpty else { return false }
            return note.tags.contains { tag in
                let lower = tag.lowercased()
                return lower == normalized || lower.hasPrefix(normalized + "/")
            }

        case .createdWithinDays(let days):
            let cutoff = referenceDate.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400)
            return note.createdAt >= cutoff

        case .editedWithinDays(let days):
            let cutoff = referenceDate.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400)
            return note.updatedAt >= cutoff

        case .checklist(let filter):
            let checklistParagraphs = note.document.segments.flatMap { segment -> [RichParagraph] in
                guard case .richText(_, let paragraphs) = segment else { return [] }
                return paragraphs.filter { $0.style == .checklist }
            }
            switch filter {
            case .any:
                return note.hasChecklist || !checklistParagraphs.isEmpty
            case .hasUnchecked:
                return !checklistParagraphs.isEmpty && checklistParagraphs.contains { !$0.isChecked }
            case .allChecked:
                return !checklistParagraphs.isEmpty && checklistParagraphs.allSatisfy { $0.isChecked }
            }

        case .hasAttachments(let expectedKind):
            guard let expectedKind else {
                return note.hasAttachments || !noteAttachments.isEmpty
            }
            if noteAttachments.contains(where: { $0.kind == expectedKind }) {
                return true
            }
            if expectedKind == .sketch && note.hasSketches {
                return true
            }
            if expectedKind == .audio {
                return note.document.segments.contains {
                    if case .audio = $0 { return true }
                    return false
                }
            }
            return false

        case .inFolder(let folderId):
            return note.folderId == folderId

        case .isPinned(let expected):
            return note.isPinned == expected

        case .isLocked(let expected):
            return note.isLocked == expected

        case .isQuickNote(let expected):
            return note.isQuickNote == expected

        case .hasLinks(let expected):
            return note.hasLinks == expected

        case .textContains(let needle):
            let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            return note.title.localizedCaseInsensitiveContains(trimmed)
                || note.plainText.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
