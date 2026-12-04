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
    // MARK: - Note CRUD & Organization

    @discardableResult
    public func createNewNote(
        inFolder explicitFolderId: UUID? = nil,
        isQuickNote: Bool = false,
        initialTitle: String? = nil,
        placement: PageTreeDestination? = nil
    ) -> Note? {
        do {
            try flushPendingSavesForTransition()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
        let targetFolderId: UUID?
        if let explicitFolderId {
            targetFolderId = explicitFolderId
        } else if case .folder(let folderId) = selectedDestination {
            targetFolderId = folderId
        } else {
            targetFolderId = defaultFolderId
        }

        let trimmedTitle = initialTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstStyle: ParagraphStyle = placement != nil && trimmedTitle?.isEmpty == false
            ? .title : settings.newNoteStartsWith
        var initialDoc = NoteDocument.empty(defaultParagraphStyle: firstStyle)
        if let trimmedTitle,
           !trimmedTitle.isEmpty,
           case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            if paragraphs.isEmpty {
                paragraphs = [
                    RichParagraph(style: firstStyle, runs: [TextRun(text: trimmedTitle)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ]
            } else {
                paragraphs[0].runs = [TextRun(text: trimmedTitle)]
                if paragraphs.count == 1 {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
                }
            }
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        if !selectedTags.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            let tagLine = selectedTags.sorted().map { "#\($0)" }.joined(separator: " ")
            paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: tagLine)]))
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }

        let effectiveIsQuickNote = isQuickNote || (placement == nil && explicitFolderId == nil && selectedDestination == .quickNotes)

        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(
                inFolder: targetFolderId,
                document: initialDoc,
                isPinned: false,
                isQuickNote: effectiveIsQuickNote,
                placement: placement
            )
            recordCommittedNote(created)
            reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked {
                selectedDestination = effectiveIsQuickNote ? .quickNotes : .allNotes
            }
            if !isQuickNote && activeSidebarTab == .trash {
                activeSidebarTab = .explorer
            }
            if effectiveIsQuickNote {
                quickNoteId = created.id
            }
            if !isQuickNote || selectedDestination == .quickNotes {
                lastPagesCenterMode = .noteEditor
                sidebarStore.centerMode = .noteEditor
                selectedNoteId = created.id
                selectedNoteIds = [created.id]
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                DispatchQueue.main.async { [weak self] in
                    self?.editorCommandController.send(.focusEditor)
                }
            }
            return created
        } catch {
            showToast(L10n.t("无法创建笔记：\(error.localizedDescription)", "Could not create note: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func ensureQuickNoteReady() {
        _ = ensureQuickNoteReadyReportingSuccess()
    }

    @discardableResult
    func ensureQuickNoteReadyReportingSuccess() -> Bool {
        if let existingId = quickNoteId,
           let existing = noteSummary(for: existingId),
           !existing.isDeleted,
           !existing.isLocked {
            return true
        }
        if let firstQuick = activeNoteSummaries.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) {
            do {
                try flushPendingSavesForTransition(flushDrawioCanvas: false)
                quickNoteId = firstQuick.id
                return true
            } catch {
                showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
                return false
            }
        }
        return createNewQuickNoteReportingSuccess()
    }

    public func createNewQuickNote() {
        _ = createNewQuickNoteReportingSuccess()
    }

    @discardableResult
    func createNewQuickNoteReportingSuccess() -> Bool {
        guard createNewNote(inFolder: defaultFolderId, isQuickNote: true) != nil else { return false }
        DispatchQueue.main.async { [weak self] in
            self?.quickNoteCommandController.send(.focusEditor)
        }
        return true
    }

    public func createNoteFromTemplate(_ template: NoteTemplate) {
        do {
            try flushPendingSavesForTransition()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        let targetFolderId: UUID? = {
            if sidebarStore.centerMode == .blockWorkspace, blockWorkspaceStore.activeSurface == .home,
               let pageLibraryFolderId {
                return pageLibraryFolderId
            }
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(fromTemplate: template, inFolder: targetFolderId)
            recordCommittedNote(created)
            isTemplatePickerPresented = false
            reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked {
                selectedDestination = .allNotes
            }
            openPage(.init(kind: .notes, id: created.id))
            showToast(L10n.t("已从“\(template.name)”创建笔记", "Created note from \"\(template.name)\""))
        } catch {
            showToast(L10n.t("模板错误：\(error.localizedDescription)", "Template error: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createCustomTemplate(arg1: String, arg2: String, arg3: String) {
        let trimmedName = arg1.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? L10n.t("自定义模板", "Custom Template") : trimmedName

        // Gracefully tolerate either (name, icon, description) or (name, description, icon).
        let arg2IsSymbol = !arg2.isEmpty && NSImage(systemSymbolName: arg2, accessibilityDescription: nil) != nil
        let arg3IsSymbol = !arg3.isEmpty && NSImage(systemSymbolName: arg3, accessibilityDescription: nil) != nil
        let icon: String
        let description: String
        if arg3IsSymbol && !arg2IsSymbol {
            icon = arg3
            description = arg2
        } else {
            icon = arg2.isEmpty ? "doc.text" : arg2
            description = arg3
        }

        do {
            try withNativeWriteBarrier {
                let sourceDoc: NoteDocument
                if let activeId = selectedNoteId, isNoteUnlocked(activeId),
                   let active = try hydrateNoteForAction(id: activeId) {
                    sourceDoc = pendingDocumentSaves.latestDocument(for: activeId) ?? active.document
                } else {
                    sourceDoc = NoteDocument(segments: [
                        .richText(id: UUID(), paragraphs: [
                            RichParagraph(style: .body, runs: [TextRun(text: name)]),
                            RichParagraph(style: .body, runs: [TextRun(text: "")])
                        ])
                    ])
                }
                let template = NoteTemplate(
                    name: name,
                    icon: icon,
                    description: description,
                    document: sourceDoc,
                    isBuiltIn: false
                )
                try requireRepository().saveTemplate(template)
            }
            reloadAll()
            showToast(L10n.t("已保存模板“\(name)”", "Saved template \"\(name)\""))
        } catch {
            showToast(L10n.t("无法保存模板：\(error.localizedDescription)", "Could not save template: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func togglePin(noteId: UUID) {
        do {
            markNoteCatalogMutation(for: noteId)
            let updated = try requireRepository().togglePin(id: noteId)
            reloadAll()
            showToast(updated.isPinned ? L10n.t("已置顶笔记", "Note pinned") : L10n.t("已取消置顶", "Note unpinned"), icon: updated.isPinned ? "pin.fill" : "pin.slash")
        } catch {
            showToast(L10n.t("置顶失败：\(error.localizedDescription)", "Pin failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func duplicateNote(noteId: UUID) {
        do {
            let copy = try withNativeWriteBarrier {
                markNoteCatalogMutation()
                return try requireRepository().duplicateNote(id: noteId)
            }
            recordCommittedNote(copy)
            reloadAll()
            selectedNoteId = copy.id
            selectedNoteIds = [copy.id]
            showToast(L10n.t("已复制笔记副本", "Duplicated note"), icon: "doc.on.doc")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveNote(noteId: UUID, toFolder folderId: UUID) {
        if noteSummary(for: noteId)?.folderId == folderId { return }
        do {
            markNoteCatalogMutation(for: noteId)
            _ = try requireRepository().moveNote(id: noteId, toFolder: folderId)
            reloadAll()
            let isRoot = (folderId == defaultFolderId)
            let folderName = isRoot ? L10n.t("顶层目录", "Top Level") : (foldersById[folderId]?.name ?? L10n.t("文件夹", "Folder"))
            showToast(L10n.t("已移动笔记到 \(folderName)", "Moved note to \(folderName)"), icon: isRoot ? "arrow.up.to.line" : "folder")
        } catch {
            reloadAll()
            showToast(L10n.t("移动失败：\(error.localizedDescription)", "Move failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
    /// Reorders notes within `folderId` (and optionally moves `movingNoteIds` into `folderId` at exact positions)
    /// atomically in SQLite, persisting `.manual` sort preference on `folderId`.
    public func reorderNotes(
        inFolder folderId: UUID,
        orderedNoteIds: [UUID],
        movingNoteIds: Set<UUID> = []
    ) {
        guard !orderedNoteIds.isEmpty else { return }
        do {
            markNoteCatalogMutation()
            let assignedOrders = try requireRepository().reorderNotes(
                inFolder: folderId,
                orderedNoteIds: orderedNoteIds,
                movingNoteIds: movingNoteIds,
                setManualSortPreference: true
            )
            let movedCount = assignedOrders.keys.reduce(into: 0) { count, noteId in
                if let summary = noteSummary(for: noteId), summary.folderId != folderId {
                    count += 1
                }
            }
            reloadAll()
            if movedCount > 0 {
                let isRoot = (folderId == defaultFolderId)
                let folderName = isRoot ? L10n.t("顶层目录", "Top Level") : (foldersById[folderId]?.name ?? L10n.t("文件夹", "Folder"))
                showToast(
                    movedCount == 1 ? L10n.t("已移动笔记到 \(folderName)", "Moved note to \(folderName)") : L10n.t("已移动 \(movedCount) 篇笔记到 \(folderName)", "Moved \(movedCount) notes to \(folderName)"),
                    icon: isRoot ? "arrow.up.to.line" : "folder"
                )
            }
        } catch {
            reloadAll()
            showToast(L10n.t("排序失败：\(error.localizedDescription)", "Reorder failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveSelectedNotes(toFolder folderId: UUID) {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        do {
            let repo = try requireRepository()
            var movedCount = 0
            markNoteCatalogMutation()
            for id in targets {
                if noteSummary(for: id)?.folderId == folderId { continue }
                _ = try repo.moveNote(id: id, toFolder: folderId)
                movedCount += 1
            }
            guard movedCount > 0 else { return }
            reloadAll()
            let isRoot = (folderId == defaultFolderId)
            let folderName = isRoot ? L10n.t("顶层目录", "Top Level") : (foldersById[folderId]?.name ?? L10n.t("文件夹", "Folder"))
            showToast(L10n.t("已移动 \(movedCount) 篇笔记到 \(folderName)", "Moved \(movedCount) note\(movedCount == 1 ? "" : "s") to \(folderName)"), icon: isRoot ? "arrow.up.to.line" : "folder")
        } catch {
            reloadAll()
            showToast(L10n.t("移动失败：\(error.localizedDescription)", "Move failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteNote(noteId: UUID) {
        let isAlreadyDeleted = noteSummary(for: noteId)?.isDeleted == true
        do {
            let repo = try requireRepository()
            if isAlreadyDeleted {
                markNoteCatalogMutation(for: noteId)
                try permanentlyDeleteNoteAndDiscardDraft(id: noteId, repository: repo)
                unlockedNoteCache.removeValue(forKey: noteId)
                drawioStore.handleNotesPermanentlyDeleted([noteId])
                showToast(L10n.t("已永久删除笔记", "Permanently deleted note"), icon: "trash.fill")
            } else {
                try withNativeWriteBarrier {
                    markNoteCatalogMutation(for: noteId)
                    try repo.softDeleteNote(id: noteId)
                    unlockedNoteCache.removeValue(forKey: noteId)
                }
                showToast(L10n.t("已移至最近删除", "Moved to Recently Deleted"), icon: "trash")
            }
            let orderedBeforeDelete = displayedNoteRows.map(\.id)
            let nextNoteId = SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: orderedBeforeDelete,
                deleting: [noteId],
                anchorId: selectedNoteId == noteId ? noteId : nil
            )
            if selectedNoteId == noteId {
                selectedNoteId = nil
            }
            selectedNoteIds.remove(noteId)
            reloadAll()
            if selectedNoteId == nil {
                selectedNoteId = nextNoteId.flatMap { id in displayedNoteRows.contains(where: { $0.id == id }) ? id : nil }
                    ?? displayedNoteRows.first?.id
                if let resolved = selectedNoteId { selectedNoteIds = [resolved] }
            }
        } catch {
            reloadAll()
            showToast(L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteSelectedNotes() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        let orderedBeforeDelete = displayedNoteRows.map(\.id)
        let nextNoteId = SidebarDeletionSelection.nextItemAfterDeleting(
            orderedIds: orderedBeforeDelete,
            deleting: Set(targets),
            anchorId: selectedNoteId ?? targets.first
        )
        let deletedIds = Set(recentlyDeletedNoteSummaries.map(\.id))
        var permanentlyDeletedCount = 0
        var permanentlyDeletedIds: [UUID] = []
        var softDeletedCount = 0
        do {
            let repo = try requireRepository()
            let permanentlyDeletingIds = Set(targets).intersection(deletedIds)
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: permanentlyDeletingIds) {
                markNoteCatalogMutation()
                for id in targets {
                    if deletedIds.contains(id) {
                        try permanentlyDeleteNoteAndDiscardDraft(id: id, repository: repo)
                        permanentlyDeletedCount += 1
                        permanentlyDeletedIds.append(id)
                    } else {
                        try repo.softDeleteNote(id: id)
                        softDeletedCount += 1
                    }
                    unlockedNoteCache.removeValue(forKey: id)
                }
            }
            if !permanentlyDeletedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(permanentlyDeletedIds)
            }
            selectedNoteIds.removeAll()
            selectedNoteId = nil
            reloadAll()
            selectedNoteId = nextNoteId.flatMap { id in displayedNoteRows.contains(where: { $0.id == id }) ? id : nil }
                ?? displayedNoteRows.first?.id
            if let resolved = selectedNoteId { selectedNoteIds = [resolved] }
            if permanentlyDeletedCount > 0 && softDeletedCount == 0 {
                showToast(
                    L10n.t("已永久删除 \(permanentlyDeletedCount) 篇笔记", "Permanently deleted \(permanentlyDeletedCount) note\(permanentlyDeletedCount == 1 ? "" : "s")"),
                    icon: "trash.fill"
                )
            } else if softDeletedCount > 0 && permanentlyDeletedCount == 0 {
                showToast(
                    L10n.t("已将 \(softDeletedCount) 篇笔记移至最近删除", "Moved \(softDeletedCount) note\(softDeletedCount == 1 ? "" : "s") to Recently Deleted"),
                    icon: "trash"
                )
            } else {
                showToast(
                    L10n.t("已删除 \(targets.count) 篇笔记（永久删除 \(permanentlyDeletedCount) 篇）", "Deleted \(targets.count) notes (\(permanentlyDeletedCount) permanently)"),
                    icon: "trash"
                )
            }
        } catch {
            if !permanentlyDeletedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(permanentlyDeletedIds)
            }
            reloadAll()
            showToast(L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreNote(noteId: UUID) {
        do {
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: [noteId]) {
                markNoteCatalogMutation(for: noteId)
                try requireRepository().restoreNote(id: noteId)
            }
            reloadAll()
            try withNativeWriteBarrier {}
            showToast(L10n.t("已恢复笔记", "Note restored"), icon: "arrow.uturn.backward.circle.fill")
        } catch {
            showToast(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreSelectedNotes() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        var restoredIds: [UUID] = []
        var attemptedFinalDrain = false
        do {
            let repo = try requireRepository()
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: Set(targets)) {
                markNoteCatalogMutation()
                for id in targets {
                    try repo.restoreNote(id: id)
                    restoredIds.append(id)
                }
            }
            reloadAll()
            attemptedFinalDrain = true
            try withNativeWriteBarrier {}
            selectedNoteIds.removeAll()
            selectedNoteId = nil
            selectedNoteId = displayedNoteRows.first?.id
            showToast(L10n.t("已恢复 \(targets.count) 篇笔记", "Restored \(targets.count) note\(targets.count == 1 ? "" : "s")"), icon: "arrow.uturn.backward.circle.fill")
        } catch {
            reloadAll()
            if !attemptedFinalDrain && !restoredIds.isEmpty {
                try? withNativeWriteBarrier {}
            }
            showToast(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func emptyRecentlyDeleted() {
        var confirmedDeletedIds: [UUID] = []
        do {
            let repo = try requireRepository()
            let purgedIds = recentlyDeletedNoteSummaries.map(\.id)
            let count = purgedIds.count
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: Set(purgedIds)) {
                markNoteCatalogMutation()
                for id in purgedIds {
                    try permanentlyDeleteNoteAndDiscardDraft(id: id, repository: repo)
                    unlockedNoteCache.removeValue(forKey: id)
                    confirmedDeletedIds.append(id)
                }
            }
            if !purgedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(purgedIds)
            }
            if selectedDestination == .recentlyDeleted {
                selectedNoteId = nil
                selectedNoteIds.removeAll()
            }
            reloadAll()
            showToast(L10n.t("已永久删除 \(count) 篇笔记", "Permanently deleted \(count) note\(count == 1 ? "" : "s")"), icon: "trash.fill")
        } catch {
            if !confirmedDeletedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(confirmedDeletedIds)
            }
            reloadAll()
            showToast(L10n.t("清空最近删除失败：\(error.localizedDescription)", "Failed to empty Recently Deleted: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func batchTogglePinSelected() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        let selectedObjects = targets.compactMap { noteSummary(for: $0) }
        let shouldPin = selectedObjects.contains { !$0.isPinned }
        do {
            let repo = try requireRepository()
            markNoteCatalogMutation()
            for item in selectedObjects where item.isPinned != shouldPin {
                _ = try repo.togglePin(id: item.id)
            }
            reloadAll()
            showToast(shouldPin ? L10n.t("已置顶 \(targets.count) 篇笔记", "Pinned \(targets.count) notes") : L10n.t("已取消置顶 \(targets.count) 篇笔记", "Unpinned \(targets.count) notes"), icon: "pin.fill")
        } catch {
            reloadAll()
            showToast(L10n.t("置顶失败：\(error.localizedDescription)", "Pin failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func effectiveActionNoteIds() -> [UUID] {
        if !selectedNoteIds.isEmpty {
            return Array(selectedNoteIds)
        }
        if let selectedNoteId {
            return [selectedNoteId]
        }
        return []
    }

    // MARK: - Tags

    public func toggleTagFilter(_ tag: String) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if selectedTags.contains(tag) {
                selectedTags.remove(tag)
            } else {
                selectedTags.insert(tag)
            }
            if isSearchActive {
                clearSearch()
            }
            if case .smartFolder = selectedDestination {
                // Preserve active Smart Folder when refining with tag filters.
            } else if selectedDestination != .allNotes {
                selectedDestination = .allNotes
            }
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func selectSingleTag(_ tag: String) {
        _ = selectSingleTagReportingSuccess(tag)
    }

    private func selectSingleTagReportingSuccess(_ tag: String) -> Bool {
        let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !clean.isEmpty else { return false }
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if isSearchActive {
                clearSearch()
            }
            selectedTags = [clean]
            selectedDestination = .allNotes
            if isFocusMode {
                isFocusMode = false
            }
            viewMode = .list
            sidebarStore.centerMode = .noteEditor
            activeSidebarTab = .tagsAndSmart
            isSidebarPanelExpanded = true
            return true
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return false
        }
    }

    public func selectTagFromEditor(_ tag: String) {
        guard selectSingleTagReportingSuccess(tag) else { return }
        activeSidebarTab = .tagsAndSmart
        isSidebarPanelExpanded = true
        WindowManager.shared.bringMainWindowToFront()
    }

    public func clearTagFilters(includingSmartFolder: Bool = false) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if includingSmartFolder, case .smartFolder = selectedDestination {
                performBatchedSidebarUpdate {
                    selectedTags.removeAll()
                    selectedDestination = .allNotes
                }
            } else {
                selectedTags.removeAll()
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func renameTag(from oldTag: String, to newTag: String) {
        do {
            let count = try withNativeWriteBarrier {
                markNoteCatalogMutation()
                let count = try requireRepository().renameTag(from: oldTag, to: newTag)
                let overlayIds = Set(liveDraftDocuments.keys)
                    .union(liveDraftMetadata.keys)
                    .union(nativePersistence.committedOverlays.keys)
                for id in overlayIds { retireDurableNativeNoteOverlay(noteId: id) }
                return count
            }
            if selectedTags.remove(oldTag) != nil {
                selectedTags.insert(newTag.trimmingCharacters(in: CharacterSet(charactersIn: "#")))
            }
            reloadAll()
            showToast(L10n.t("已在 \(count) 篇笔记中重命名 #\(oldTag)", "Renamed #\(oldTag) in \(count) note\(count == 1 ? "" : "s")"), icon: "tag.fill")
        } catch {
            reloadAll()
            showToast(L10n.t("重命名标签失败：\(error.localizedDescription)", "Rename tag failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteTag(_ tag: String) {
        do {
            let count = try withNativeWriteBarrier {
                markNoteCatalogMutation()
                let count = try requireRepository().deleteTag(tag)
                let overlayIds = Set(liveDraftDocuments.keys)
                    .union(liveDraftMetadata.keys)
                    .union(nativePersistence.committedOverlays.keys)
                for id in overlayIds { retireDurableNativeNoteOverlay(noteId: id) }
                return count
            }
            selectedTags.remove(tag)
            reloadAll()
            showToast(L10n.t("已从 \(count) 篇笔记中移除 #\(tag)", "Removed #\(tag) from \(count) note\(count == 1 ? "" : "s")"), icon: "tag.slash")
        } catch {
            reloadAll()
            showToast(L10n.t("删除标签失败：\(error.localizedDescription)", "Delete tag failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func addTagToNote(noteId: UUID, rawTag: String) {
        do {
            try withNativeWriteBarrier {
                let clean = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                guard !clean.isEmpty, var target = try hydrateNoteForAction(id: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
                target.document = pendingDocumentSaves.latestDocument(for: noteId) ?? target.document
                if target.tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
                    return
                }
                let token = "#\(clean)"
                if let lastRichIdx = target.document.segments.lastIndex(where: {
                    if case .richText = $0 { return true }
                    return false
                }), case .richText(let segId, var paragraphs) = target.document.segments[lastRichIdx] {
                    if var lastPara = paragraphs.last {
                        let prefix = lastPara.plainText.isEmpty || lastPara.plainText.hasSuffix(" ") ? "" : " "
                        lastPara.runs.append(TextRun(text: prefix + token, tagName: clean))
                        paragraphs[paragraphs.count - 1] = lastPara
                    } else {
                        paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)]))
                    }
                    target.document.segments[lastRichIdx] = .richText(id: segId, paragraphs: paragraphs)
                } else {
                    target.document.segments.append(
                        .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)])])
                    )
                }
                updateNoteDocument(note: target, document: target.document)

            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func removeTagFromNote(noteId: UUID, tag: String) {
        do {
            try withNativeWriteBarrier {
                let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                guard !clean.isEmpty, var target = try hydrateNoteForAction(id: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
                target.document = pendingDocumentSaves.latestDocument(for: noteId) ?? target.document
                let escaped = NSRegularExpression.escapedPattern(for: clean)
                let pattern = "(?<=^|[\\s(\\[{\"'“‘])#\(escaped)(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])"
                let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])

                target.document.segments = target.document.segments.map { segment in
                    guard case .richText(let segId, let paragraphs) = segment else { return segment }
                    let updated = paragraphs.map { paragraph -> RichParagraph in
                        var p = paragraph
                        p.runs = paragraph.runs.map { run in
                            var r = run
                            if let tn = r.tagName, tn.caseInsensitiveCompare(clean) == .orderedSame {
                                r.tagName = nil
                            }
                            if let regex {
                                let ns = r.text as NSString
                                r.text = regex.stringByReplacingMatches(
                                    in: r.text,
                                    options: [],
                                    range: NSRange(location: 0, length: ns.length),
                                    withTemplate: ""
                                ).replacingOccurrences(of: "  ", with: " ")
                            }
                            return r
                        }
                        return p
                    }
                    return .richText(id: segId, paragraphs: updated)
                }
                updateNoteDocument(note: target, document: target.document)

            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

}
