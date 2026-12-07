import Foundation
import SwiftUI
import AexusCore
import AexusEditor

/// Target describing an open floating in-canvas Note mini-window on the Pad (Draw.io) canvas.
public struct DrawioFloatingNoteWindowTarget: Identifiable, Equatable {
    public var id: UUID { noteId }
    public let noteId: UUID
    public let cellId: String?
    public let shapeLabel: String

    public init(noteId: UUID, cellId: String? = nil, shapeLabel: String = "") {
        self.noteId = noteId
        self.cellId = cellId
        self.shapeLabel = shapeLabel
    }
}

@MainActor
extension DrawioStudioStore {
    // MARK: - Decoupled Pad-Owned Notes (Completely Separate from Notes Page)

    public func isDetachedPadNote(_ id: UUID) -> Bool {
        if detachedNotesCache[id] != nil { return true }
        if let loaded = try? repository?.fetchDetachedNote(id: id) {
            detachedNotesCache[id] = loaded
            return true
        }
        return false
    }

    public func detachedNote(for id: UUID) -> DrawioDetachedNote? {
        if let cached = detachedNotesCache[id] {
            return cached
        }
        if let loaded = try? repository?.fetchDetachedNote(id: id) {
            detachedNotesCache[id] = loaded
            return loaded
        }
        return nil
    }

    public func preloadDetachedNotesForActiveDiagram() {
        guard let diagramId = activeDiagramId,
              let fetched = try? repository?.fetchDetachedNotes(forDiagram: diagramId) else { return }
        for item in fetched where !dirtyDetachedNoteIds.contains(item.id) {
            detachedNotesCache[item.id] = item
        }
    }

    public func detachedDocumentBinding(for id: UUID) -> Binding<NoteDocument> {
        Binding(
            get: { [weak self] in
                self?.detachedNote(for: id)?.document ?? NoteDocument.fromPlainText("")
            },
            set: { [weak self] newDoc in
                self?.updateDetachedNoteDocument(id: id, document: newDoc)
            }
        )
    }

    public func updateDetachedNoteDocument(id: UUID, document: NoteDocument) {
        guard var note = detachedNote(for: id) else { return }
        note.document = document
        let extracted = document.extractedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extracted.isEmpty {
            note.title = extracted
        }
        note.updatedAt = Date()
        detachedNotesCache[id] = note
        dirtyDetachedNoteIds.insert(id)

        pendingDetachedSaveTasks[id]?.cancel()
        pendingDetachedSaveTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.flushDetachedNote(id: id)
        }
    }

    public func renameDetachedPadNote(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var note = detachedNote(for: id) else { return }
        guard note.title != trimmed else { return }
        note.title = trimmed
        note.updatedAt = Date()
        detachedNotesCache[id] = note
        _ = try? repository?.saveDetachedNote(note)
    }

    public func flushPendingDetachedNoteSaves() {
        let ids = Array(dirtyDetachedNoteIds)
        for id in ids {
            pendingDetachedSaveTasks[id]?.cancel()
            pendingDetachedSaveTasks.removeValue(forKey: id)
            flushDetachedNote(id: id)
        }
    }

    private func flushDetachedNote(id: UUID) {
        guard dirtyDetachedNoteIds.contains(id), let note = detachedNotesCache[id] else { return }
        dirtyDetachedNoteIds.remove(id)
        pendingDetachedSaveTasks.removeValue(forKey: id)
        _ = try? repository?.saveDetachedNote(note)
        pushAllNoteMetadataOverlays()
    }

    /// Creates a brand-new decoupled Pad-owned Note (never appears in Notes page) and binds it to the target Draw.io shape.
    @discardableResult
    public func createAndBindDecoupledPadNote(
        cellId: String?,
        customTitle: String? = nil,
        openFloatingWindow: Bool = true
    ) -> UUID? {
        guard let repository, let diagramId = activeDiagram?.id else { return nil }
        let targetCellId = cellId ?? canvasController.selectedCellId
        let trimmedCustom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedShape = canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = !trimmedCustom.isEmpty
            ? trimmedCustom
            : (!trimmedShape.isEmpty ? trimmedShape : L10n.t("Pad 独立笔记", "Pad Note"))

        do {
            let detached = try repository.createDetachedNote(diagramId: diagramId, title: title)
            detachedNotesCache[detached.id] = detached
            pushAllNoteMetadataOverlays()
            canvasController.bindCellToExistingNote(
                cellId: targetCellId,
                noteId: detached.id,
                noteTitle: title
            )
            splitStudioNoteId = detached.id
            if openFloatingWindow {
                openFloatingNoteWindow(noteId: detached.id, cellId: targetCellId, shapeLabel: title)
            }
            appState?.showToast(
                L10n.t("已创建独立 Pad 笔记「\(title)」", "Created decoupled Pad note \"\(title)\""),
                icon: "doc.plaintext"
            )
            return detached.id
        } catch {
            appState?.showToast(
                L10n.t("创建独立笔记失败：\(error.localizedDescription)", "Could not create Pad note: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    /// Overlay metadata for decoupled Pad-owned notes so Draw.io renders live badges & double-click hooks seamlessly.
    func detachedNoteOverlayMetadata() -> [DrawioNoteOverlayMetadata] {
        guard let diagramId = activeDiagramId else { return [] }
        preloadDetachedNotesForActiveDiagram()
        return detachedNotesCache.values
            .filter { $0.diagramId == diagramId }
            .map { note in
                let plain = note.document.segments.map(\.plainText).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let lines = plain.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let snippet = lines.dropFirst().prefix(2).joined(separator: " ")
                return DrawioNoteOverlayMetadata(
                    noteId: note.id,
                    title: note.title,
                    snippet: snippet,
                    folderName: L10n.t("Pad 独立笔记", "Pad Note"),
                    folderColorHex: "#AF52DE",
                    tags: [],
                    wordCount: plain.count,
                    checklistDone: 0,
                    checklistTotal: 0,
                    hasMath: false,
                    hasTables: false,
                    hasAttachments: false,
                    isPinned: false,
                    isLocked: false,
                    isRedacted: false,
                    isDeleted: false
                )
            }
    }

    // MARK: - Floating In-Canvas Note Mini-Window (Double-Click Any Bound Node)

    public func openFloatingNoteWindow(
        noteId: UUID,
        cellId: String? = nil,
        shapeLabel: String? = nil
    ) {
        guard containsActiveNote(id: noteId) else {
            appState?.showToast(
                L10n.t("未找到绑定的笔记", "Bound note not found"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return
        }
        flushPendingDetachedNoteSaves()
        let resolvedLabel: String = {
            let raw = (shapeLabel ?? canvasController.selectedCellTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { return raw }
            if let detached = detachedNote(for: noteId) { return detached.title }
            if let summary = appState?.referenceNoteSummary(for: noteId) {
                return appState?.liveNoteTitle(for: noteId) ?? summary.title
            }
            return L10n.t("节点笔记", "Node Note")
        }()
        splitStudioNoteId = noteId
        withAnimation(AexusMotion.snappySpring) {
            floatingNoteWindow = DrawioFloatingNoteWindowTarget(
                noteId: noteId,
                cellId: cellId ?? canvasController.selectedCellId,
                shapeLabel: resolvedLabel
            )
        }
    }

    public func closeFloatingNoteWindow() {
        flushPendingDetachedNoteSaves()
        appState?.flushPendingSaves(flushDrawioCanvas: false)
        withAnimation(AexusMotion.snappySpring) {
            floatingNoteWindow = nil
        }
    }

    public func dockFloatingNoteToSplitPane() {
        guard let target = floatingNoteWindow else { return }
        flushPendingDetachedNoteSaves()
        splitStudioNoteId = target.noteId
        withAnimation(AexusMotion.panelSpring) {
            floatingNoteWindow = nil
            isSplitStudioVisible = true
        }
    }

    // MARK: - Dedicated Pad Sidebar Folders CRUD

    public func reloadPadFolders() {
        padFolders = (try? repository?.fetchAllPadFolders()) ?? []
    }

    @discardableResult
    public func createPadFolder(name: String, parentId: UUID? = nil) -> DrawioFolder? {
        guard let repository else { return nil }
        do {
            let folder = try repository.createPadFolder(name: name, parentId: parentId)
            padFolders = try repository.fetchAllPadFolders()
            return folder
        } catch {
            appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func renamePadFolder(id: UUID, name: String) {
        guard let repository else { return }
        do {
            try repository.renamePadFolder(id: id, name: name)
            padFolders = try repository.fetchAllPadFolders()
        } catch {
            appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func movePadFolder(id: UUID, toParent parentId: UUID?) {
        guard let repository else { return }
        do {
            try repository.movePadFolder(id: id, toParent: parentId)
            padFolders = try repository.fetchAllPadFolders()
        } catch {
            appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deletePadFolder(id: UUID) {
        guard let repository else { return }
        do {
            try repository.deletePadFolder(id: id)
            padFolders = try repository.fetchAllPadFolders()
            reloadDiagramsAndBindings()
        } catch {
            appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveDiagram(id: UUID, toPadFolder padFolderId: UUID?) {
        guard let repository else { return }
        do {
            try repository.moveDiagram(id: id, toPadFolder: padFolderId)
            reloadDiagramsAndBindings()
        } catch {
            appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
