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
    // MARK: - Task Categories & In-Page Tasks

    public func reloadTaskData() {
        guard let repository else { return }
        if let fetchedCategories = try? repository.fetchTaskCategories(), fetchedCategories != taskCategories {
            taskCategories = fetchedCategories
        }
        if let fetchedTasks = try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true),
           fetchedTasks != indexedTasks {
            indexedTasks = fetchedTasks
        }
        rebuildSidebarSnapshot()
    }

    @discardableResult
    public func createTaskCategory(
        name: String,
        icon: String = "folder.badge.gearshape",
        colorHex: String = "#007AFF"
    ) -> TaskCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let created = try requireRepository().createTaskCategory(
                name: trimmed,
                icon: icon.isEmpty ? "folder.badge.gearshape" : icon,
                colorHex: colorHex.isEmpty ? "#007AFF" : colorHex
            )
            reloadTaskData()
            showToast(L10n.t("已创建分类“\(created.name)”", "Created category \"\(created.name)\""), icon: created.icon)
            return created
        } catch {
            showToast(L10n.t("无法创建分类：\(error.localizedDescription)", "Could not create category: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func updateTaskCategory(_ category: TaskCategory) {
        do {
            try requireRepository().updateTaskCategory(category)
            reloadTaskData()
        } catch {
            showToast(L10n.t("无法更新分类：\(error.localizedDescription)", "Could not update category: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func reorderTaskCategories(_ orderedIds: [UUID]) {
        do {
            try requireRepository().reorderTaskCategories(orderedIds)
            reloadTaskData()
        } catch {
            showToast(L10n.t("无法调整分类排序：\(error.localizedDescription)", "Could not reorder categories: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteTaskCategory(id: UUID) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation()
                try requireRepository().deleteTaskCategory(id: id)
                let overlayIds = Set(liveDraftDocuments.keys)
                    .union(liveDraftMetadata.keys)
                    .union(nativePersistence.committedOverlays.keys)
                for id in overlayIds { retireDurableNativeNoteOverlay(noteId: id) }
            }
            if sidebarStore.selectedDestination == .taskCategory(id) {
                sidebarStore.selectedDestination = .allNotes
            }
            reloadAll()
            showToast(L10n.t("已删除分类", "Deleted category"), icon: "trash")
        } catch {
            reloadAll()
            showToast(L10n.t("无法删除分类：\(error.localizedDescription)", "Could not delete category: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func selectTaskCategory(_ categoryId: UUID) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            performBatchedSidebarUpdate {
                if sidebarStore.centerMode == .drawioStudio {
                    drawioStore.canvasController.flushSnapshotNow()
                }
                sidebarStore.centerMode = .noteEditor
                sidebarStore.activeSidebarTab = .explorer
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                if isSearchActive {
                    clearSearch()
                }
                selectedDestination = .taskCategory(categoryId)
            }
            if let activeId = selectedNoteId,
               !displayedNoteRows.contains(where: { $0.id == activeId }),
               let firstId = displayedNoteRows.first?.id {
                selectedNoteId = firstId
                selectedNoteIds = [firstId]
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func toggleIndexedTask(_ task: IndexedNoteTask) {
        do {
            let didChange = try withNativeWriteBarrier {
                guard let targetNote = try hydrateNoteForAction(id: task.noteId),
                      !targetNote.isDeleted else {
                    return false
                }
                guard !targetNote.isLocked || unlockedNoteCache[task.noteId] != nil else {
                    showToast(L10n.t("请先解锁笔记再更新此任务", "Unlock note to update this task"), icon: "lock.fill", isError: true)
                    return false
                }

                var doc = pendingDocumentSaves.latestDocument(for: task.noteId) ?? targetNote.document
                var didChange = false
                let nextChecked = !task.isChecked
                for segIdx in doc.segments.indices {
                    guard case .richText(let segId, var paragraphs) = doc.segments[segIdx] else { continue }
                    var segmentMutated = false
                    for pIdx in paragraphs.indices where paragraphs[pIdx].id == task.paragraphId {
                        paragraphs[pIdx].isChecked = nextChecked
                        var meta = paragraphs[pIdx].taskMeta ?? TaskMetadata()
                        meta.completedAt = nextChecked ? Date() : nil
                        paragraphs[pIdx].taskMeta = meta
                        segmentMutated = true
                        didChange = true
                    }
                    if segmentMutated {
                        doc.segments[segIdx] = .richText(id: segId, paragraphs: paragraphs)
                    }
                }

                guard didChange else { return false }
                updateNoteDocument(note: targetNote, document: doc)

                return true
            }
            if didChange && sidebarStore.selectedNoteId == task.noteId {
                objectWillChange.send()
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func openTaskInNote(_ task: IndexedNoteTask) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            guard try hydrateNoteForAction(id: task.noteId) != nil else {
                showToast(L10n.t("未找到任务所属笔记", "Task note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            if sidebarStore.centerMode == .drawioStudio {
                drawioStore.canvasController.flushSnapshotNow()
            }
            sidebarStore.centerMode = .noteEditor
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
            if activeSidebarTab == .attachments
                || activeSidebarTab == .graph
                || activeSidebarTab == .drawio
                || activeSidebarTab == .study
                || activeSidebarTab == .workspace
                || activeSidebarTab == .mindmap {
                activeSidebarTab = .explorer
            }
            selectedNoteId = task.noteId
            selectedNoteIds = [task.noteId]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                self?.editorCommandController.send(.scrollToParagraph(task.paragraphId))
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) {
        workspaceStore.moveDatabase(databaseId, toFolder: folderId)
    }

}
