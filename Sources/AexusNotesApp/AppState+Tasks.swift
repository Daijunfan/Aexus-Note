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

    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) {
        workspaceStore.moveDatabase(databaseId, toFolder: folderId)
    }

}
