import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

@MainActor
extension AppState {
    private func showActionError(_ message: String) { showToast(message, icon: "exclamationmark.triangle.fill", isError: true) }

    private func folderDestinationMeta(_ folderId: UUID) -> (name: String, icon: String) {
        let isRoot = folderId == defaultFolderId
        return (isRoot ? L10n.t("顶层目录", "Top Level") : (foldersById[folderId]?.name ?? L10n.t("文件夹", "Folder")), isRoot ? "arrow.up.to.line" : "folder")
    }

    private func retireAllNoteActionOverlays() {
        for id in Set(liveDraftDocuments.keys).union(liveDraftMetadata.keys).union(nativePersistence.committedOverlays.keys) { retireDurableNativeNoteOverlay(noteId: id) }
    }

    private func applyNextSelectionAfterDelete(_ nextNoteId: UUID?) {
        selectedNoteId = nextNoteId.flatMap { id in displayedNoteRows.contains(where: { $0.id == id }) ? id : nil } ?? displayedNoteRows.first?.id
        if let resolved = selectedNoteId { selectedNoteIds = [resolved] }
    }

    @discardableResult
    public func createNewNote(inFolder explicitFolderId: UUID? = nil, isQuickNote: Bool = false, initialTitle: String? = nil, placement: PageTreeDestination? = nil) -> Note? {
        do { try flushPendingSavesForTransition() } catch { showActionError(error.localizedDescription); return nil }
        let targetFolderId: UUID? = explicitFolderId ?? { if case .folder(let id) = selectedDestination { return id }; return defaultFolderId }()
        let trimmedTitle = initialTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstStyle: ParagraphStyle = placement != nil && trimmedTitle?.isEmpty == false ? .title : settings.newNoteStartsWith
        var initialDoc = NoteDocument.empty(defaultParagraphStyle: firstStyle)
        if let trimmedTitle, !trimmedTitle.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            if paragraphs.isEmpty { paragraphs = [RichParagraph(style: firstStyle, runs: [TextRun(text: trimmedTitle)]), RichParagraph(style: .body, runs: [TextRun(text: "")])] }
            else { paragraphs[0].runs = [TextRun(text: trimmedTitle)]; if paragraphs.count == 1 { paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")])) } }
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        if !selectedTags.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: selectedTags.sorted().map { "#\($0)" }.joined(separator: " "))]))
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        let effectiveIsQuickNote = isQuickNote || (placement == nil && explicitFolderId == nil && selectedDestination == .quickNotes)
        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(inFolder: targetFolderId, document: initialDoc, isPinned: false, isQuickNote: effectiveIsQuickNote, placement: placement)
            recordCommittedNote(created); reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked { selectedDestination = effectiveIsQuickNote ? .quickNotes : .allNotes }
            if !isQuickNote && activeSidebarTab == .trash { activeSidebarTab = .explorer }
            if effectiveIsQuickNote { quickNoteId = created.id }
            if !isQuickNote || selectedDestination == .quickNotes {
                lastPagesCenterMode = .noteEditor; sidebarStore.centerMode = .noteEditor
                selectedNoteId = created.id; selectedNoteIds = [created.id]
                if viewMode == .attachments || viewMode == .graph { viewMode = .list }
                cancelSidebarFocusRetention()
                DispatchQueue.main.async { [weak self] in self?.editorCommandController.send(.focusEditor) }
            }
            return created
        } catch { showActionError(L10n.t("无法创建笔记：\(error.localizedDescription)", "Could not create note: \(error.localizedDescription)")); return nil }
    }

    public func ensureQuickNoteReady() { _ = ensureQuickNoteReadyReportingSuccess() }
    public func createNewQuickNote() { _ = createNewQuickNoteReportingSuccess() }

    @discardableResult
    func ensureQuickNoteReadyReportingSuccess() -> Bool {
        if let existingId = quickNoteId, let existing = noteSummary(for: existingId), !existing.isDeleted, !existing.isLocked { return true }
        if let firstQuick = activeNoteSummaries.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) {
            do { try flushPendingSavesForTransition(flushDrawioCanvas: false); quickNoteId = firstQuick.id; return true }
            catch { showActionError(error.localizedDescription); return false }
        }
        return createNewQuickNoteReportingSuccess()
    }

    @discardableResult
    func createNewQuickNoteReportingSuccess() -> Bool {
        guard createNewNote(inFolder: defaultFolderId, isQuickNote: true) != nil else { return false }
        DispatchQueue.main.async { [weak self] in self?.quickNoteCommandController.send(.focusEditor) }
        return true
    }

    public func createNoteFromTemplate(_ template: NoteTemplate) {
        do { try flushPendingSavesForTransition() } catch { showActionError(error.localizedDescription); return }
        let targetFolderId: UUID? = {
            if sidebarStore.centerMode == .blockWorkspace, blockWorkspaceStore.activeSurface == .home, let pageLibraryFolderId { return pageLibraryFolderId }
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(fromTemplate: template, inFolder: targetFolderId)
            recordCommittedNote(created); isTemplatePickerPresented = false; reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked { selectedDestination = .allNotes }
            openPage(.init(kind: .notes, id: created.id))
            showToast(L10n.t("已从“\(template.name)”创建笔记", "Created note from \"\(template.name)\""))
        } catch { showActionError(L10n.t("模板错误：\(error.localizedDescription)", "Template error: \(error.localizedDescription)")) }
    }

    public func createCustomTemplate(arg1: String, arg2: String, arg3: String) {
        let trimmedName = arg1.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? L10n.t("自定义模板", "Custom Template") : trimmedName
        let arg2Sym = !arg2.isEmpty && NSImage(systemSymbolName: arg2, accessibilityDescription: nil) != nil
        let arg3Sym = !arg3.isEmpty && NSImage(systemSymbolName: arg3, accessibilityDescription: nil) != nil
        let (icon, description) = (arg3Sym && !arg2Sym) ? (arg3, arg2) : (arg2.isEmpty ? "doc.text" : arg2, arg3)
        do {
            try withNativeWriteBarrier {
                let sourceDoc: NoteDocument
                if let activeId = selectedNoteId, isNoteUnlocked(activeId), let active = try hydrateNoteForAction(id: activeId) {
                    sourceDoc = pendingDocumentSaves.latestDocument(for: activeId) ?? active.document
                } else {
                    sourceDoc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: name)]), RichParagraph(style: .body, runs: [TextRun(text: "")])])])
                }
                try requireRepository().saveTemplate(NoteTemplate(name: name, icon: icon, description: description, document: sourceDoc, isBuiltIn: false))
            }
            reloadAll(); showToast(L10n.t("已保存模板“\(name)”", "Saved template \"\(name)\""))
        } catch { showActionError(L10n.t("无法保存模板：\(error.localizedDescription)", "Could not save template: \(error.localizedDescription)")) }
    }

    public func togglePin(noteId: UUID) {
        do {
            markNoteCatalogMutation(for: noteId)
            let updated = try requireRepository().togglePin(id: noteId); reloadAll()
            showToast(updated.isPinned ? L10n.t("已置顶笔记", "Note pinned") : L10n.t("已取消置顶", "Note unpinned"), icon: updated.isPinned ? "pin.fill" : "pin.slash")
        } catch { showActionError(L10n.t("置顶失败：\(error.localizedDescription)", "Pin failed: \(error.localizedDescription)")) }
    }

    public func duplicateNote(noteId: UUID) {
        do {
            let copy = try withNativeWriteBarrier { markNoteCatalogMutation(); return try requireRepository().duplicateNote(id: noteId) }
            recordCommittedNote(copy); reloadAll(); selectedNoteId = copy.id; selectedNoteIds = [copy.id]
            showToast(L10n.t("已复制笔记副本", "Duplicated note"), icon: "doc.on.doc")
        } catch { showActionError(error.localizedDescription) }
    }

    public func moveNote(noteId: UUID, toFolder folderId: UUID) {
        if noteSummary(for: noteId)?.folderId == folderId { return }
        do {
            markNoteCatalogMutation(for: noteId); _ = try requireRepository().moveNote(id: noteId, toFolder: folderId); reloadAll()
            let dest = folderDestinationMeta(folderId)
            showToast(L10n.t("已移动笔记到 \(dest.name)", "Moved note to \(dest.name)"), icon: dest.icon)
        } catch { reloadAll(); showActionError(L10n.t("移动失败：\(error.localizedDescription)", "Move failed: \(error.localizedDescription)")) }
    }

    public func reorderNotes(inFolder folderId: UUID, orderedNoteIds: [UUID], movingNoteIds: Set<UUID> = []) {
        guard !orderedNoteIds.isEmpty else { return }
        do {
            markNoteCatalogMutation()
            let assigned = try requireRepository().reorderNotes(inFolder: folderId, orderedNoteIds: orderedNoteIds, movingNoteIds: movingNoteIds, setManualSortPreference: true)
            let movedCount = assigned.keys.reduce(into: 0) { if let s = noteSummary(for: $1), s.folderId != folderId { $0 += 1 } }
            reloadAll()
            if movedCount > 0 {
                let dest = folderDestinationMeta(folderId)
                showToast(movedCount == 1 ? L10n.t("已移动笔记到 \(dest.name)", "Moved note to \(dest.name)") : L10n.t("已移动 \(movedCount) 篇笔记到 \(dest.name)", "Moved \(movedCount) notes to \(dest.name)"), icon: dest.icon)
            }
        } catch { reloadAll(); showActionError(L10n.t("排序失败：\(error.localizedDescription)", "Reorder failed: \(error.localizedDescription)")) }
    }

    public func moveSelectedNotes(toFolder folderId: UUID) {
        let targets = effectiveActionNoteIds(); guard !targets.isEmpty else { return }
        do {
            let repo = try requireRepository(); var movedCount = 0; markNoteCatalogMutation()
            for id in targets where noteSummary(for: id)?.folderId != folderId { _ = try repo.moveNote(id: id, toFolder: folderId); movedCount += 1 }
            guard movedCount > 0 else { return }; reloadAll()
            let dest = folderDestinationMeta(folderId)
            showToast(L10n.t("已移动 \(movedCount) 篇笔记到 \(dest.name)", "Moved \(movedCount) note\(movedCount == 1 ? "" : "s") to \(dest.name)"), icon: dest.icon)
        } catch { reloadAll(); showActionError(L10n.t("移动失败：\(error.localizedDescription)", "Move failed: \(error.localizedDescription)")) }
    }

    public func deleteNote(noteId: UUID) {
        let isAlreadyDeleted = noteSummary(for: noteId)?.isDeleted == true
        do {
            let repo = try requireRepository()
            if isAlreadyDeleted {
                markNoteCatalogMutation(for: noteId); try permanentlyDeleteNoteAndDiscardDraft(id: noteId, repository: repo)
                unlockedNoteCache.removeValue(forKey: noteId); drawioStore.handleNotesPermanentlyDeleted([noteId])
                showToast(L10n.t("已永久删除笔记", "Permanently deleted note"), icon: "trash.fill")
            } else {
                try withNativeWriteBarrier { markNoteCatalogMutation(for: noteId); try repo.softDeleteNote(id: noteId); unlockedNoteCache.removeValue(forKey: noteId) }
                showToast(L10n.t("已移至最近删除", "Moved to Recently Deleted"), icon: "trash")
            }
            let orderedIds = (sidebarStore.explorerScope != .tree ? sidebarStore.notesListVisibleOrderedIds?() : nil) ?? displayedNoteRows.map(\.id)
            let nextNoteId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: [noteId], anchorId: selectedNoteId == noteId ? noteId : nil)
            topologyMapStore.handleNotesChanged(trashedIds: isAlreadyDeleted ? [] : [noteId], permanentlyDeletedIds: isAlreadyDeleted ? [noteId] : [])
            if selectedNoteId == noteId { selectedNoteId = nil }
            selectedNoteIds.remove(noteId); reloadAll()
            if selectedNoteId == nil {
                let remaining = (sidebarStore.explorerScope != .tree ? sidebarStore.notesListVisibleOrderedIds?() : nil) ?? displayedNoteRows.map(\.id)
                let resolved = nextNoteId.flatMap { remaining.contains($0) ? $0 : nil } ?? remaining.first
                selectedNoteId = resolved
                if let resolved { selectedNoteIds = [resolved] }
            }
        } catch { reloadAll(); showActionError(L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)")) }
    }

    public func deleteSelectedNotes() {
        let targets = effectiveActionNoteIds(); guard !targets.isEmpty else { return }
        let orderedIds = (sidebarStore.explorerScope != .tree ? sidebarStore.notesListVisibleOrderedIds?() : nil) ?? displayedNoteRows.map(\.id)
        let nextNoteId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedIds, deleting: Set(targets), anchorId: selectedNoteId ?? targets.first)
        let deletedIds = Set(recentlyDeletedNoteSummaries.map(\.id))
        var permanentlyDeletedIds: [UUID] = [], softDeletedCount = 0
        do {
            let repo = try requireRepository()
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: Set(targets).intersection(deletedIds)) {
                markNoteCatalogMutation()
                for id in targets {
                    if deletedIds.contains(id) { try permanentlyDeleteNoteAndDiscardDraft(id: id, repository: repo); permanentlyDeletedIds.append(id) }
                    else { try repo.softDeleteNote(id: id); softDeletedCount += 1 }
                    unlockedNoteCache.removeValue(forKey: id)
                }
            }
            if !permanentlyDeletedIds.isEmpty { drawioStore.handleNotesPermanentlyDeleted(permanentlyDeletedIds) }
            let trashedIds = targets.filter { !deletedIds.contains($0) }
            topologyMapStore.handleNotesChanged(trashedIds: trashedIds, permanentlyDeletedIds: permanentlyDeletedIds)
            selectedNoteIds.removeAll(); selectedNoteId = nil; reloadAll()
            let remaining = (sidebarStore.explorerScope != .tree ? sidebarStore.notesListVisibleOrderedIds?() : nil) ?? displayedNoteRows.map(\.id)
            if let resolved = nextNoteId.flatMap({ remaining.contains($0) ? $0 : nil }) ?? remaining.first {
                selectedNoteId = resolved; selectedNoteIds = [resolved]
            }
            let perm = permanentlyDeletedIds.count
            if perm > 0 && softDeletedCount == 0 { showToast(L10n.t("已永久删除 \(perm) 篇笔记", "Permanently deleted \(perm) note\(perm == 1 ? "" : "s")"), icon: "trash.fill") }
            else if softDeletedCount > 0 && perm == 0 { showToast(L10n.t("已将 \(softDeletedCount) 篇笔记移至最近删除", "Moved \(softDeletedCount) note\(softDeletedCount == 1 ? "" : "s") to Recently Deleted"), icon: "trash") }
            else { showToast(L10n.t("已删除 \(targets.count) 篇笔记（永久删除 \(perm) 篇）", "Deleted \(targets.count) notes (\(perm) permanently)"), icon: "trash") }
        } catch {
            if !permanentlyDeletedIds.isEmpty { drawioStore.handleNotesPermanentlyDeleted(permanentlyDeletedIds) }
            reloadAll(); showActionError(L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)"))
        }
    }

    public func restoreNote(noteId: UUID) {
        do {
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: [noteId]) { markNoteCatalogMutation(for: noteId); try requireRepository().restoreNote(id: noteId) }
            reloadAll(); try withNativeWriteBarrier {}
            showToast(L10n.t("已恢复笔记", "Note restored"), icon: "arrow.uturn.backward.circle.fill")
        } catch { showActionError(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)")) }
    }

    public func restoreSelectedNotes() {
        let targets = effectiveActionNoteIds(); guard !targets.isEmpty else { return }
        var restoredIds: [UUID] = [], attemptedFinalDrain = false
        do {
            let repo = try requireRepository()
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: Set(targets)) {
                markNoteCatalogMutation(); for id in targets { try repo.restoreNote(id: id); restoredIds.append(id) }
            }
            reloadAll(); attemptedFinalDrain = true; try withNativeWriteBarrier {}
            selectedNoteIds.removeAll(); selectedNoteId = nil; selectedNoteId = displayedNoteRows.first?.id
            showToast(L10n.t("已恢复 \(targets.count) 篇笔记", "Restored \(targets.count) note\(targets.count == 1 ? "" : "s")"), icon: "arrow.uturn.backward.circle.fill")
        } catch {
            reloadAll(); if !attemptedFinalDrain && !restoredIds.isEmpty { try? withNativeWriteBarrier {} }
            showActionError(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"))
        }
    }

    public func emptyRecentlyDeleted() {
        var confirmedDeletedIds: [UUID] = []
        do {
            let repo = try requireRepository(), purgedIds = recentlyDeletedNoteSummaries.map(\.id)
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: Set(purgedIds)) {
                markNoteCatalogMutation()
                for id in purgedIds { try permanentlyDeleteNoteAndDiscardDraft(id: id, repository: repo); unlockedNoteCache.removeValue(forKey: id); confirmedDeletedIds.append(id) }
            }
            if !purgedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(purgedIds)
                topologyMapStore.handleNotesChanged(permanentlyDeletedIds: purgedIds)
            }
            if selectedDestination == .recentlyDeleted { selectedNoteId = nil; selectedNoteIds.removeAll() }
            reloadAll()
            showToast(L10n.t("已永久删除 \(purgedIds.count) 篇笔记", "Permanently deleted \(purgedIds.count) note\(purgedIds.count == 1 ? "" : "s")"), icon: "trash.fill")
        } catch {
            if !confirmedDeletedIds.isEmpty { drawioStore.handleNotesPermanentlyDeleted(confirmedDeletedIds) }
            reloadAll(); showActionError(L10n.t("清空最近删除失败：\(error.localizedDescription)", "Failed to empty Recently Deleted: \(error.localizedDescription)"))
        }
    }

    public func batchTogglePinSelected() {
        let targets = effectiveActionNoteIds(); guard !targets.isEmpty else { return }
        let selectedObjects = targets.compactMap { noteSummary(for: $0) }, shouldPin = selectedObjects.contains { !$0.isPinned }
        do {
            let repo = try requireRepository(); markNoteCatalogMutation()
            for item in selectedObjects where item.isPinned != shouldPin { _ = try repo.togglePin(id: item.id) }
            reloadAll()
            showToast(shouldPin ? L10n.t("已置顶 \(targets.count) 篇笔记", "Pinned \(targets.count) notes") : L10n.t("已取消置顶 \(targets.count) 篇笔记", "Unpinned \(targets.count) notes"), icon: "pin.fill")
        } catch { reloadAll(); showActionError(L10n.t("置顶失败：\(error.localizedDescription)", "Pin failed: \(error.localizedDescription)")) }
    }

    func effectiveActionNoteIds() -> [UUID] { selectedNoteIds.isEmpty ? (selectedNoteId.map { [$0] } ?? []) : Array(selectedNoteIds) }

    public func toggleTagFilter(_ tag: String) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
            if isSearchActive { clearSearch() }
            if case .smartFolder = selectedDestination {} else if selectedDestination != .allNotes { selectedDestination = .allNotes }
            if viewMode == .attachments || viewMode == .graph { viewMode = .list }
        } catch { showActionError(error.localizedDescription) }
    }

    public func selectSingleTag(_ tag: String) { _ = selectSingleTagReportingSuccess(tag) }

    private func selectSingleTagReportingSuccess(_ tag: String) -> Bool {
        let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !clean.isEmpty else { return false }
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if isSearchActive { clearSearch() }
            selectedTags = [clean]; selectedDestination = .allNotes; if isFocusMode { isFocusMode = false }
            viewMode = .list; sidebarStore.centerMode = .noteEditor; activeSidebarTab = .tagsAndSmart; isSidebarPanelExpanded = true
            return true
        } catch { showActionError(error.localizedDescription); return false }
    }

    public func selectTagFromEditor(_ tag: String) {
        guard selectSingleTagReportingSuccess(tag) else { return }
        activeSidebarTab = .tagsAndSmart; isSidebarPanelExpanded = true; WindowManager.shared.bringMainWindowToFront()
    }

    public func clearTagFilters(includingSmartFolder: Bool = false) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            if includingSmartFolder, case .smartFolder = selectedDestination { performBatchedSidebarUpdate { selectedTags.removeAll(); selectedDestination = .allNotes } }
            else { selectedTags.removeAll() }
        } catch { showActionError(error.localizedDescription) }
    }

    public func renameTag(from oldTag: String, to newTag: String) {
        do {
            let count = try withNativeWriteBarrier { markNoteCatalogMutation(); let c = try requireRepository().renameTag(from: oldTag, to: newTag); retireAllNoteActionOverlays(); return c }
            if selectedTags.remove(oldTag) != nil { selectedTags.insert(newTag.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) }
            reloadAll(); showToast(L10n.t("已在 \(count) 篇笔记中重命名 #\(oldTag)", "Renamed #\(oldTag) in \(count) note\(count == 1 ? "" : "s")"), icon: "tag.fill")
        } catch { reloadAll(); showActionError(L10n.t("重命名标签失败：\(error.localizedDescription)", "Rename tag failed: \(error.localizedDescription)")) }
    }

    public func deleteTag(_ tag: String) {
        do {
            let count = try withNativeWriteBarrier { markNoteCatalogMutation(); let c = try requireRepository().deleteTag(tag); retireAllNoteActionOverlays(); return c }
            selectedTags.remove(tag); reloadAll()
            showToast(L10n.t("已从 \(count) 篇笔记中移除 #\(tag)", "Removed #\(tag) from \(count) note\(count == 1 ? "" : "s")"), icon: "tag.slash")
        } catch { reloadAll(); showActionError(L10n.t("删除标签失败：\(error.localizedDescription)", "Delete tag failed: \(error.localizedDescription)")) }
    }

    public func addTagToNote(noteId: UUID, rawTag: String) {
        do {
            try withNativeWriteBarrier {
                let clean = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                guard !clean.isEmpty, var target = try hydrateNoteForAction(id: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
                target.document = pendingDocumentSaves.latestDocument(for: noteId) ?? target.document
                guard !target.tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { return }
                let token = "#\(clean)"
                if let idx = target.document.segments.lastIndex(where: { if case .richText = $0 { return true }; return false }),
                   case .richText(let segId, var paragraphs) = target.document.segments[idx] {
                    if var lastPara = paragraphs.last {
                        lastPara.runs.append(TextRun(text: (lastPara.plainText.isEmpty || lastPara.plainText.hasSuffix(" ") ? "" : " ") + token, tagName: clean))
                        paragraphs[paragraphs.count - 1] = lastPara
                    } else { paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)])) }
                    target.document.segments[idx] = .richText(id: segId, paragraphs: paragraphs)
                } else {
                    target.document.segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)])]))
                }
                updateNoteDocument(note: target, document: target.document)
            }
        } catch { showActionError(error.localizedDescription) }
    }

    public func removeTagFromNote(noteId: UUID, tag: String) {
        do {
            try withNativeWriteBarrier {
                let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                guard !clean.isEmpty, var target = try hydrateNoteForAction(id: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
                target.document = pendingDocumentSaves.latestDocument(for: noteId) ?? target.document
                let regex = try? NSRegularExpression(
                    pattern: "(?<=^|[\\s(\\[{\"'“‘])#\(NSRegularExpression.escapedPattern(for: clean))(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])",
                    options: [.caseInsensitive]
                )
                target.document.segments = target.document.segments.map { segment in
                    guard case .richText(let segId, let paragraphs) = segment else { return segment }
                    return .richText(id: segId, paragraphs: paragraphs.map { p in
                        var p = p
                        p.runs = p.runs.map { r in
                            var r = r
                            if let tn = r.tagName, tn.caseInsensitiveCompare(clean) == .orderedSame { r.tagName = nil }
                            if let regex {
                                r.text = regex.stringByReplacingMatches(in: r.text, options: [], range: NSRange(location: 0, length: (r.text as NSString).length), withTemplate: "").replacingOccurrences(of: "  ", with: " ")
                            }
                            return r
                        }
                        return p
                    })
                }
                updateNoteDocument(note: target, document: target.document)
            }
        } catch { showActionError(error.localizedDescription) }
    }
}
