import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace
import AexusStudy

@MainActor
extension AppState {
    // MARK: - Native Draw.io Studio & 1:1 Node-Note Organic Fusion Helpers

    public func resolvedCreationFolderId() -> UUID? {
        if case .folder(let folderId) = selectedDestination, foldersById[folderId] != nil {
            return folderId
        }
        return defaultFolderId
    }

    public func openDrawioStudio(
        diagramId: UUID? = nil,
        pageId: String? = nil,
        cellId: String? = nil,
        spotlightNoteId: UUID? = nil
    ) {
        _ = openDrawioStudioReportingSuccess(
            diagramId: diagramId, pageId: pageId, cellId: cellId, spotlightNoteId: spotlightNoteId
        )
    }

    @discardableResult
    func openDrawioStudioReportingSuccess(
        diagramId: UUID? = nil,
        pageId: String? = nil,
        cellId: String? = nil,
        spotlightNoteId: UUID? = nil
    ) -> Bool {
        do {
            try flushPendingSavesForTransition()
            if isFocusMode {
                isFocusMode = false
            }
            drawioStore.bootstrapIfNeeded()
            UserDefaults.standard.set(VisualCanvasSubMode.diagram.rawValue, forKey: Self.padPreferredSubModeStorageKey)
            sidebarStore.visualCanvasSubMode = .diagram
            sidebarStore.activeSidebarTab = .drawio
            sidebarStore.centerMode = .drawioStudio
            sidebarStore.isSidebarPanelExpanded = true

            let targetDiagramId = diagramId ?? drawioStore.activeDiagram?.id
            if let targetDiagramId {
                let spotlight: DrawioSpotlightTarget?
                if pageId != nil || cellId != nil || spotlightNoteId != nil {
                    spotlight = DrawioSpotlightTarget(
                        diagramId: targetDiagramId,
                        pageId: pageId,
                        cellId: cellId,
                        noteId: spotlightNoteId
                    )
                } else {
                    spotlight = nil
                }
                let isDark = preferredColorScheme == .dark
                    || (preferredColorScheme == nil && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
                drawioStore.selectDiagram(id: targetDiagramId, isDark: isDark, spotlight: spotlight)
            }
            return true
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return false
        }
    }

    @discardableResult
    public func createNoteWithExplicitId(
        id: UUID,
        title: String,
        bodyText: String = "",
        inFolder explicitFolderId: UUID? = nil
    ) -> UUID? {
        do {
            return try withNativeWriteBarrier { () throws -> UUID? in
                guard let repository, pendingDocumentSaves.currentIdentity(for: id) == nil else { return nil }
                let folderId = explicitFolderId ?? resolvedCreationFolderId() ?? (try? repository.defaultNotesFolder().id)
                guard let resolvedFolder = folderId else { return nil }

                let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let effectiveTitle = trimmedTitle.isEmpty ? L10n.t("未命名节点", "Untitled Node") : trimmedTitle
                var paragraphs: [RichParagraph] = [
                    RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: effectiveTitle)])
                ]
                let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedBody.isEmpty {
                    for line in trimmedBody.components(separatedBy: .newlines) {
                        paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: line)]))
                    }
                } else {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
                }

                let doc = NoteDocument(
                    schemaVersion: NoteDocument.currentSchemaVersion,
                    segments: [.richText(id: UUID(), paragraphs: paragraphs)]
                )
                let now = Date()
                let note = Note(
                    id: id,
                    folderId: resolvedFolder,
                    title: effectiveTitle,
                    document: doc,
                    createdAt: now,
                    updatedAt: now
                )
                markNoteCatalogMutation(for: id)
                guard let saved = try? repository.saveNote(note, preserveUpdatedAt: true) else {
                    return nil
                }
                recordCommittedNote(saved)
                return saved.id
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    @discardableResult
    public func createSynthesisNote(document: NoteDocument, inFolder explicitFolderId: UUID? = nil) -> Note? {
        do {
            try flushPendingSavesForTransition()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
        let targetFolder = explicitFolderId ?? resolvedCreationFolderId()
        markNoteCatalogMutation()
        guard let created = try? requireRepository().createNote(
            inFolder: targetFolder,
            document: document,
            isPinned: false,
            isQuickNote: false
        ) else {
            return nil
        }
        recordCommittedNote(created)
        reloadAll()
        return created
    }

    public func connectNotesSilently(sourceId: UUID, targetId: UUID) {
        do {
            try withNativeWriteBarrier {
                guard sourceId != targetId,
                      let sourceNote = try hydrateNoteForAction(id: sourceId),
                      let targetNote = noteSummary(for: targetId),
                      !sourceNote.isDeleted,
                      !targetNote.isDeleted,
                      isNoteUnlocked(sourceId) else {
                    return
                }
                if allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) {
                    return
                }
                let readableTitle = liveNoteTitle(for: targetId) ?? targetNote.title
                let targetTitle = readableTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? L10n.t("未命名笔记", "Untitled Note")
                    : readableTitle
                let currentDoc = pendingDocumentSaves.latestDocument(for: sourceId) ?? sourceNote.document
                let updatedDoc = LinkAndTagParser.addingNoteLink(
                    to: currentDoc,
                    targetId: targetId,
                    targetTitle: targetTitle
                )
                guard updatedDoc != currentDoc else { return }
                updateNoteDocument(note: sourceNote, document: updatedDoc)

            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func disconnectNotesSilently(sourceId: UUID, targetId: UUID) {
        do {
            try withNativeWriteBarrier {
                guard sourceId != targetId,
                      let sourceNote = try hydrateNoteForAction(id: sourceId),
                      !sourceNote.isDeleted,
                      isNoteUnlocked(sourceId) else {
                    return
                }
                guard allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) else {
                    return
                }
                let targetTitle = liveNoteTitle(for: targetId) ?? ""
                let currentDoc = pendingDocumentSaves.latestDocument(for: sourceId) ?? sourceNote.document
                let updatedDoc = LinkAndTagParser.removingNoteLink(
                    from: currentDoc,
                    targetId: targetId,
                    targetTitle: targetTitle
                )
                guard updatedDoc != currentDoc else { return }
                updateNoteDocument(note: sourceNote, document: updatedDoc)

            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func softDeleteNoteSilently(noteId: UUID) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: noteId)
                try requireRepository().softDeleteNote(id: noteId)
                unlockedNoteCache.removeValue(forKey: noteId)
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreNoteSilently(noteId: UUID) {
        do {
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: [noteId]) {
                markNoteCatalogMutation(for: noteId)
                try requireRepository().restoreNote(id: noteId)
            }
            if pendingDocumentSaves.currentIdentity(for: noteId) != nil {
                reloadAll()
                try withNativeWriteBarrier {}
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func insertInlineDrawioBlock(
        into noteId: UUID,
        diagramId: UUID? = nil,
        commandController: EditorCommandController? = nil
    ) {
        do {
            let didChange = try withNativeWriteBarrier {
                guard let targetNote = try hydrateNoteForAction(id: noteId), !targetNote.isDeleted, isNoteUnlocked(noteId) else { return false }
                drawioStore.bootstrapIfNeeded()
                let defaultDiagramTitle = targetNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? L10n.t("笔记节点流图", "Note Diagram")
                    : L10n.t("\(targetNote.title) 节点流图", "\(targetNote.title) Diagram")
                let resolvedDiagId = diagramId
                    ?? drawioStore.activeDiagram?.id
                    ?? drawioStore.diagrams.first?.id
                    ?? drawioStore.createBlankDiagram(title: defaultDiagramTitle)?.id
                guard let finalDiagramId = resolvedDiagId else { return false }

                var doc = pendingDocumentSaves.latestDocument(for: noteId) ?? targetNote.document
                let diagTitle = drawioStore.diagrams.first(where: { $0.id == finalDiagramId })?.title
                let block = DocumentSegment.drawioDiagram(id: UUID(), diagramId: finalDiagramId, caption: diagTitle)

                let activeController = commandController ?? editorCommandController
                if let targetSegId = activeController.activeSegmentId,
                   let segIdx = doc.segments.firstIndex(where: { $0.id == targetSegId }),
                   case .richText(let existingId, let paragraphs) = doc.segments[segIdx] {
                    let splitIndex = activeController.activeParagraphIndex ?? max(0, paragraphs.count - 1)
                    let clamped = min(max(0, splitIndex), max(0, paragraphs.count - 1))
                    let before = paragraphs.isEmpty ? [] : Array(paragraphs.prefix(clamped + 1))
                    let after = (clamped + 1 < paragraphs.count) ? Array(paragraphs.suffix(from: clamped + 1)) : []
                    var replacement: [DocumentSegment] = []
                    if !before.isEmpty {
                        replacement.append(.richText(id: existingId, paragraphs: before))
                    }
                    replacement.append(block)
                    if !after.isEmpty {
                        replacement.append(.richText(id: UUID(), paragraphs: after))
                    } else {
                        replacement.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
                    }
                    doc.segments.replaceSubrange(segIdx...segIdx, with: replacement)
                } else {
                    doc.segments.append(block)
                    doc.segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
                }

                updateNoteDocument(note: targetNote, document: doc)

                return true
            }
            if didChange && sidebarStore.selectedNoteId == noteId {
                objectWillChange.send()
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
