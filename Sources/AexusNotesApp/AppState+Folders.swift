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
    // MARK: - Folders & Smart Folders

    @discardableResult
    public func createFolder(name: String = "New Folder", parentId: UUID? = nil, icon: String = "folder", colorHex: String? = nil, showToast shouldShowToast: Bool = true) -> Folder? {
        do {
            markNoteCatalogMutation()
            let folder = try requireRepository().createFolder(name: name, parentId: parentId, icon: icon, colorHex: colorHex)
            reloadAll()
            let shouldPreserveCenter = sidebarStore.centerMode != .noteEditor
            if shouldPreserveCenter {
                preservingCenterMode {
                    selectedDestination = .folder(folder.id)
                }
            } else {
                selectedDestination = .folder(folder.id)
            }
            if shouldShowToast {
                showToast(L10n.t("已创建文件夹“\(folder.name)”", "Created folder \"\(folder.name)\""), icon: "folder.badge.plus")
            }
            return folder
        } catch {
            showToast(L10n.t("创建文件夹失败：\(error.localizedDescription)", "Create folder failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    /// Creates a folder in the sidebar tree (from menu shortcuts `⇧⌘N` or Omni-Search), reveals the
    /// Notes & Pages sidebar if needed, and triggers inline renaming on the newly created folder.
    /// Creates at top level unless an explicit `parentId` is provided, avoiding accidental nesting
    /// staircases when pressing `⇧⌘N` repeatedly or while editing a page inside a folder.
    @discardableResult
    public func createFolderAndBeginInlineRename(parentId: UUID? = nil) -> Folder? {
        let resolvedParentId: UUID? = {
            guard let parentId, parentId != defaultFolderId else { return nil }
            return parentId
        }()

        if isFocusMode {
            isFocusMode = false
        }
        if sidebarStore.activeSidebarTab != .explorer {
            sidebarStore.activeSidebarTab = .explorer
        }
        if sidebarStore.explorerScope != .tree {
            sidebarStore.explorerScope = .tree
        }
        if !sidebarStore.isSidebarPanelExpanded {
            sidebarStore.isSidebarPanelExpanded = true
        }
        if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
            sidebarStore.viewMode = .list
        }

        guard let folder = createFolder(
            name: L10n.t("未命名文件夹", "Untitled Folder"),
            parentId: resolvedParentId,
            showToast: false
        ) else {
            return nil
        }
        pageTreeCreationDestination = .folder(folder.id)
        sidebarStore.pendingFolderRenameId = folder.id
        return folder
    }

    public func updateFolder(_ folder: Folder) {
        do {
            markNoteCatalogMutation()
            try requireRepository().updateFolder(folder)
            reloadAll()
        } catch {
            showToast(L10n.t("更新文件夹失败：\(error.localizedDescription)", "Update folder failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func renameFolder(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var folder = foldersById[id], folder.name != trimmed else { return }
        folder.name = trimmed
        updateFolder(folder)
    }

    public func setFolderSortPreference(folderId: UUID, sort: NoteSortOption?) {
        guard var folder = foldersById[folderId] else { return }
        folder.sortPreference = sort
        updateFolder(folder)
    }

    public func isFolder(_ candidateId: UUID, descendantOf ancestorId: UUID) -> Bool {
        if candidateId == ancestorId { return true }
        let lookup = foldersById
        var visited = Set<UUID>()
        var cursor: UUID? = candidateId
        while let currentId = cursor, visited.insert(currentId).inserted {
            if currentId == ancestorId { return true }
            cursor = lookup[currentId]?.parentId
        }
        return false
    }

    public func moveFolder(id: UUID, newParentId: UUID?) {
        if let targetId = newParentId {
            guard targetId != id, !isFolder(targetId, descendantOf: id) else { return }
        }
        if let idx = folders.firstIndex(where: { $0.id == id }), folders[idx].parentId == newParentId {
            return
        }
        do {
            markNoteCatalogMutation()
            try requireRepository().moveFolder(id: id, newParentId: newParentId)
            let now = Date()
            if let idx = folders.firstIndex(where: { $0.id == id }) {
                folders[idx].parentId = newParentId
                folders[idx].updatedAt = now
                rebuildSidebarSnapshot()
            } else {
                reloadAll()
            }
            showToast(newParentId == nil ? L10n.t("已移至顶层目录", "Moved folder to Top Level") : L10n.t("已移动文件夹", "Moved folder"), icon: newParentId == nil ? "arrow.up.to.line" : "folder")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteFolder(id: UUID) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation()
                try requireRepository().deleteFolder(id: id)
                if pageLibraryStore.folderId == id {
                    pageLibraryStore.selectFolder(nil)
                }
                if case .folder(let creationFolderId) = pageTreeCreationDestination, creationFolderId == id {
                    pageTreeCreationDestination = nil
                }
                if case .folder(let currentId) = selectedDestination, currentId == id {
                    if sidebarStore.centerMode != .noteEditor {
                        preservingCenterMode {
                            selectedDestination = .allNotes
                        }
                    } else {
                        selectedDestination = .allNotes
                    }
                }
                reloadAll()
                blockWorkspaceStore.reloadAll()
                if selectedDestination != .recentlyDeleted,
                   let openNoteId = selectedNoteId,
                   noteSummary(for: openNoteId)?.isDeleted == true {
                    selectedNoteId = nil
                    selectedNoteIds.remove(openNoteId)
                }
                showToast(L10n.t("已删除文件夹（笔记已移至最近删除）", "Deleted folder (notes moved to Recently Deleted)"), icon: "trash")
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func openNewSmartFolderSheet() {
        editingSmartFolder = nil
        isSmartFolderEditorPresented = true
    }

    public func openEditSmartFolderSheet(_ folder: SmartFolder) {
        editingSmartFolder = folder
        isSmartFolderEditorPresented = true
    }

    public func saveSmartFolder(_ folder: SmartFolder) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            markNoteCatalogMutation()
            let repo = try requireRepository()
            try repo.saveSmartFolder(folder)
            smartFolders = try repo.fetchAllSmartFolders()
            isSmartFolderEditorPresented = false
            editingSmartFolder = nil
            performBatchedSidebarUpdate {
                selectedDestination = .smartFolder(folder.id)
            }
            showToast(L10n.t("已保存智能文件夹“\(folder.name)”", "Saved Smart Folder \"\(folder.name)\""), icon: "folder.badge.gearshape")
        } catch {
            showToast(L10n.t("保存智能文件夹失败：\(error.localizedDescription)", "Save Smart Folder failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteSmartFolder(id: UUID) {
        do {
            markNoteCatalogMutation()
            try requireRepository().deleteSmartFolder(id: id)
            if case .smartFolder(let currentId) = selectedDestination, currentId == id {
                selectedDestination = .allNotes
            }
            reloadAll()
            showToast(L10n.t("已删除智能文件夹", "Deleted Smart Folder"), icon: "trash")
        } catch {
            showToast(L10n.t("删除智能文件夹失败：\(error.localizedDescription)", "Delete Smart Folder failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createSmartFolderFromTag(_ tag: String) {
        let folder = SmartFolder(
            name: "#\(tag)",
            icon: "number",
            matchMode: .all,
            rules: [.tag(tag)]
        )
        saveSmartFolder(folder)
    }

}
