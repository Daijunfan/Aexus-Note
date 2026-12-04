import Foundation
import AexusCore

/// Caches rule membership without retaining documents or stale display values.
@MainActor
final class SidebarSmartFolderCache {
    private struct Dependencies: Equatable {
        var tags = false
        var folder = false
        var pinned = false
        var quickNote = false
        var links = false
        var text = false
        var attachments = false
        var attachmentPresence = false
        var sketches = false
        var checklistPresence = false
        var checklistCompletion = false
        var audioSegments = false

        init(folders: [SmartFolder]) {
            for folder in folders {
                for rule in folder.rules {
                    switch rule {
                    case .tag:
                        tags = true
                    case .inFolder:
                        self.folder = true
                    case .isPinned:
                        pinned = true
                    case .isQuickNote:
                        quickNote = true
                    case .hasLinks:
                        links = true
                    case .textContains:
                        text = true
                    case .hasAttachments(let kind):
                        attachments = true
                        attachmentPresence = attachmentPresence || kind == nil
                        sketches = sketches || kind == .sketch
                        audioSegments = audioSegments || kind == .audio
                    case .checklist(let filter):
                        switch filter {
                        case .any:
                            checklistPresence = true
                        case .hasUnchecked, .allChecked:
                            checklistCompletion = true
                        }
                    case .isLocked, .createdWithinDays, .editedWithinDays:
                        break
                    }
                }
            }
        }
    }

    private struct BodyProjection: Equatable {
        let hasChecklist: Bool
        let hasUncheckedChecklist: Bool
        let hasAudio: Bool

        init(document: NoteDocument, checklist: Bool, completion: Bool, audio: Bool) {
            var foundChecklist = false
            var foundUnchecked = false
            var foundAudio = false
            for segment in document.segments {
                if checklist, !foundUnchecked,
                   case .richText(_, let paragraphs) = segment {
                    for paragraph in paragraphs where paragraph.style == .checklist {
                        foundChecklist = true
                        if completion && !paragraph.isChecked {
                            foundUnchecked = true
                        }
                        if foundUnchecked || !completion { break }
                    }
                }
                if audio, case .audio = segment {
                    foundAudio = true
                }
                let checklistResolved = !checklist
                    || (foundChecklist && (!completion || foundUnchecked))
                if checklistResolved && (!audio || foundAudio) { break }
            }
            hasChecklist = foundChecklist
            hasUncheckedChecklist = foundUnchecked
            hasAudio = foundAudio
        }
    }

    private struct NoteProjection: Equatable {
        let id: UUID
        let isDeleted: Bool
        let isLocked: Bool
        let folderId: UUID?
        let isPinned: Bool?
        let isQuickNote: Bool?
        let hasLinks: Bool?
        let tags: [String]?
        let title: String?
        let plainText: String?
        let hasAttachments: Bool?
        let hasSketches: Bool?
        let hasChecklist: Bool?
        let body: BodyProjection?

        init(note: Note, dependencies: Dependencies) {
            id = note.id
            isDeleted = note.isDeleted
            isLocked = note.isLocked
            let includesContent = !note.isDeleted && !note.isLocked
            folderId = includesContent && dependencies.folder ? note.folderId : nil
            isPinned = includesContent && dependencies.pinned ? note.isPinned : nil
            isQuickNote = includesContent && dependencies.quickNote ? note.isQuickNote : nil
            hasLinks = includesContent && dependencies.links ? note.hasLinks : nil
            tags = includesContent && dependencies.tags ? note.tags : nil
            title = includesContent && dependencies.text ? note.title : nil
            plainText = includesContent && dependencies.text ? note.plainText : nil
            hasAttachments = includesContent && dependencies.attachmentPresence ? note.hasAttachments : nil
            hasSketches = includesContent && dependencies.sketches ? note.hasSketches : nil
            hasChecklist = includesContent && dependencies.checklistPresence ? note.hasChecklist : nil

            let needsChecklist = includesContent && (dependencies.checklistCompletion
                || (dependencies.checklistPresence && !note.hasChecklist))
            let needsAudio = includesContent && dependencies.audioSegments
            if needsChecklist || needsAudio {
                body = BodyProjection(
                    document: note.document,
                    checklist: needsChecklist,
                    completion: dependencies.checklistCompletion,
                    audio: needsAudio
                )
            } else {
                body = nil
            }
        }
    }

    private struct StableSmartFolderInput: Equatable {
        let dependencies: Dependencies
        let notes: [NoteProjection]
        let attachmentKindsByNote: [UUID: Set<AttachmentKind>]
        let locale: String
    }

    private struct Entry {
        let folder: SmartFolder
        let matchedIds: Set<UUID>
    }

    private struct Snapshot {
        let input: StableSmartFolderInput
        let entries: [UUID: Entry]
    }

    private var previous: Snapshot?

    /// Relative-time rules remain with the caller so they use a fresh reference date.
    static func usesCurrentTime(_ folder: SmartFolder) -> Bool {
        folder.rules.contains { rule in
            switch rule {
            case .createdWithinDays, .editedWithinDays: return true
            default: return false
            }
        }
    }

    func evaluate(
        _ folders: [SmartFolder], notes: [Note], attachments: [Attachment]
    ) -> [UUID: [Note]] {
        let stableFolders = folders.filter { !Self.usesCurrentTime($0) }
        guard !stableFolders.isEmpty else {
            previous = nil
            return [:]
        }

        let dependencies = Dependencies(folders: stableFolders)
        var projections: [NoteProjection] = []
        projections.reserveCapacity(notes.count)
        var noteIds = Set<UUID>()
        noteIds.reserveCapacity(notes.count)
        for note in notes {
            guard noteIds.insert(note.id).inserted else {
                // Duplicate IDs may describe different values; preserve evaluator semantics.
                previous = nil
                var result: [UUID: [Note]] = [:]
                for folder in stableFolders {
                    result[folder.id] = SmartFolderEvaluator.evaluate(folder, notes: notes, attachments: attachments)
                }
                return result
            }
            projections.append(NoteProjection(note: note, dependencies: dependencies))
        }

        var attachmentKindsByNote: [UUID: Set<AttachmentKind>] = [:]
        if dependencies.attachments {
            for attachment in attachments where noteIds.contains(attachment.noteId) {
                attachmentKindsByNote[attachment.noteId, default: []].insert(attachment.kind)
            }
        }
        let input = StableSmartFolderInput(
            dependencies: dependencies,
            notes: projections,
            attachmentKindsByNote: attachmentKindsByNote,
            locale: "\(Locale.current.identifier)|\(L10n.effectiveLanguageCode)"
        )
        let canReuse = previous?.input == input
        var entries: [UUID: Entry] = [:]
        entries.reserveCapacity(stableFolders.count)
        var result: [UUID: [Note]] = [:]
        result.reserveCapacity(stableFolders.count)
        for folder in stableFolders {
            if canReuse, let cached = previous?.entries[folder.id], cached.folder == folder {
                entries[folder.id] = cached
                // Materialize current notes in their current order, including fresh documents.
                result[folder.id] = notes.filter { cached.matchedIds.contains($0.id) }
            } else {
                let matches = SmartFolderEvaluator.evaluate(folder, notes: notes, attachments: attachments)
                entries[folder.id] = Entry(folder: folder, matchedIds: Set(matches.map(\.id)))
                result[folder.id] = matches
            }
        }
        previous = Snapshot(input: input, entries: entries)
        return result
    }
}
