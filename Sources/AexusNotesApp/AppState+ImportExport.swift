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
    // MARK: - Import, Export & Backup

    public func exportNote(_ note: Note, format: NoteExportFormat) {
        guard isNoteUnlocked(note.id) else {
            showToast(L10n.t("请先解锁笔记再导出", "Unlock note before exporting"), icon: "lock.fill", isError: true)
            return
        }
        let safeTitle = note.title.isEmpty ? "Untitled" : note.title
        let defaultName = "\(safeTitle).\(format.fileExtension)"
        guard let url = WindowManager.shared.chooseSaveLocation(
            title: L10n.t("导出笔记为 \(format.displayName)", "Export Note as \(format.displayName)"),
            defaultFilename: defaultName,
            allowedContentTypes: [format.utType]
        ) else { return }

        do {
            switch format {
            case .markdown:
                try importExportService.exportMarkdown(note).write(to: url, atomically: true, encoding: .utf8)
            case .html:
                try importExportService.exportHTML(note).write(to: url, atomically: true, encoding: .utf8)
            case .plainText:
                try importExportService.exportPlainText(note).write(to: url, atomically: true, encoding: .utf8)
            case .rtf:
                try importExportService.exportRTF(note).write(to: url, options: .atomic)
            case .pdf:
                try importExportService.exportPDF(note).write(to: url, options: .atomic)
            }
            showToast(L10n.t("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"), icon: "square.and.arrow.up")
        } catch {
            showToast(L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func copyNoteAsMarkdown(_ note: Note) {
        guard isNoteUnlocked(note.id) else {
            showToast(L10n.t("请先解锁笔记再复制", "Unlock note before copying"), icon: "lock.fill", isError: true)
            return
        }
        let md = importExportService.exportMarkdown(note)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast(L10n.t("已复制 Markdown 到剪贴板", "Copied Markdown to clipboard"), icon: "doc.on.clipboard")
    }

    public func printActiveNote(explicitNote: Note? = nil) {
        guard let target = explicitNote ?? activeNote else { return }
        guard isNoteUnlocked(target.id) else {
            showToast(L10n.t("请先解锁笔记再打印", "Unlock note before printing"), icon: "lock.fill", isError: true)
            return
        }
        WindowManager.shared.printNote(target, importExportService: importExportService)
    }

    public func exportFolderAsMarkdown(_ folder: Folder) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: L10n.t("导出“\(folder.name)”为 Markdown", "Export \"\(folder.name)\" as Markdown"),
            message: L10n.t("请选择目标文件夹。", "Choose a destination folder."),
            prompt: L10n.t("导出", "Export")
        ) else { return }

        Task { [weak self] in
            guard let self else { return }
            do {
                let rawNotes = try await self.rawActiveNotesForExport()
                let folderNotes = rawNotes.filter { $0.folderId == folder.id && !$0.isLocked }
                let urls = try self.importExportService.exportFolder(folder, notes: folderNotes, to: destDir)
                self.showToast(L10n.t("已从 \(folder.name) 导出 \(urls.count) 篇笔记", "Exported \(urls.count) note\(urls.count == 1 ? "" : "s") from \(folder.name)"), icon: "folder.badge.gearshape")
            } catch {
                self.showToast(L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    public func exportAllMarkdown() {
        guard flushPendingSavesReportingOutcome().isDrained else { return }
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: L10n.t("导出全部笔记为 Markdown", "Export All Notes as Markdown"),
            message: L10n.t("将保留原有目录层级。", "Keeps the folder hierarchy."),
            prompt: L10n.t("全部导出", "Export All")
        ) else { return }

        let exportFolders = folders
        Task { [weak self] in
            guard let self else { return }
            do {
                let exportNotes = try await self.rawActiveNotesForExport()
                let total = try self.importExportService.exportLibraryMarkdown(
                    notes: exportNotes, folders: exportFolders, to: destDir
                ).count
                self.showToast(L10n.t("已导出 \(total) 篇笔记至 \(destDir.lastPathComponent)", "Exported \(total) note\(total == 1 ? "" : "s") to \(destDir.lastPathComponent)"), icon: "square.and.arrow.up")
            } catch {
                self.showToast(L10n.t("批量导出失败：\(error.localizedDescription)", "Bulk export failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    private func rawActiveNotesForExport() async throws -> [Note] {
        let repository = try requireRepository()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let notes = try repository.fetchAllNotes()
            try Task.checkCancellation()
            return notes
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    public func importFiles() {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        let urls = WindowManager.shared.chooseFilesToImport()
        guard !urls.isEmpty else { return }
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()

        markNoteCatalogMutation()
        var importedCount = 0
        var lastCreatedId: UUID?
        for url in urls {
            do {
                let parsed = try importExportService.importFile(at: url)
                let note = try requireRepository().createNote(inFolder: targetFolderId, title: parsed.title, document: parsed.document)
                importedCount += 1
                lastCreatedId = note.id
            } catch {
                showToast(L10n.t("导入 \(url.lastPathComponent) 失败：\(error.localizedDescription)", "Failed to import \(url.lastPathComponent): \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
        if importedCount > 0 {
            reloadAll()
            if let lastCreatedId {
                selectedNoteId = lastCreatedId
                selectedNoteIds = [lastCreatedId]
            }
            showToast(L10n.t("已导入 \(importedCount) 篇笔记", "Imported \(importedCount) note\(importedCount == 1 ? "" : "s")"), icon: "square.and.arrow.down")
        }
    }

    public func importFolder() {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let sourceDir = WindowManager.shared.chooseDirectory(
            title: L10n.t("导入文件夹至 Aexus-Note", "Import Folder into Aexus-Note"),
            message: L10n.t("将导入子文件夹及支持的 Markdown、纯文本、RTF 和 HTML 文件。", "Subfolders and supported Markdown, Text, RTF, and HTML files will be imported."),
            prompt: L10n.t("导入文件夹", "Import Folder")
        ) else { return }

        do {
            markNoteCatalogMutation()
            let result = try importExportService.importDirectory(at: sourceDir, into: try requireRepository())
            reloadAll()
            showToast(
                L10n.t("已导入 \(result.notesImported) 篇笔记与 \(result.foldersCreated) 个文件夹", "Imported \(result.notesImported) note\(result.notesImported == 1 ? "" : "s") in \(result.foldersCreated) folder\(result.foldersCreated == 1 ? "" : "s")"),
                icon: "folder.badge.plus"
            )
        } catch {
            showToast(L10n.t("导入文件夹失败：\(error.localizedDescription)", "Folder import failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createBackup() {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: L10n.t("创建 Aexus-Note 备份", "Create Aexus-Note Backup"),
            message: L10n.t("将创建包含全部笔记、文件夹与附件的便携式 .aexusbackup 备份包。", "Creates a portable .aexusbackup archive with all notes, folders, and attachments."),
            prompt: L10n.t("创建备份", "Create Backup")
        ) else { return }

        let stamp = Self.backupTimestampFormatter.string(from: Date())
        let targetURL = destDir.appendingPathComponent("AexusNotes-\(stamp).aexusbackup", isDirectory: true)
        drawioStore.canvasController.flushSnapshotNow { [weak self] in
            guard let self else { return }
            do {
                let bundle = try self.withNativeWriteBarrier {
                    try self.backupManager.exportBackup(from: try self.requireRepository(), to: targetURL)
                }
                self.showToast(L10n.t("备份已创建：\(bundle.lastPathComponent)", "Backup created: \(bundle.lastPathComponent)"), icon: "externaldrive.badge.checkmark")
            } catch {
                self.showToast(L10n.t("备份失败：\(error.localizedDescription)", "Backup failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    public func restoreBackup() {
        guard let bundleURL = WindowManager.shared.chooseBackupToRestore() else { return }
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation()
                let repo = try requireRepository()
                try backupManager.restoreBackup(from: bundleURL, into: repo)
                drawioStore.invalidateSnapshotsAfterStoreReplacement()
                try rotateNativePersistenceAfterSuccessfulStoreReplacement()
                discardAllDocumentDrafts()
                noteBodyCache.removeAll()
                unlockedNoteCache.removeAll()
                sessionMasterPassword = nil
                let restoredSettings = (try? repo.loadSettings()) ?? AppSettings()
                settings = restoredSettings
                sidebarStore.zoomScale = settings.clampedZoomScale
                reloadAll()
                workspaceStore.reloadAll()
                studyStore.reloadAll()
                blockWorkspaceStore.reloadAll()
                mindMapStore.reloadDocuments()
                drawioStore.resetAfterBackupRestore(isDark: preferredColorScheme == .dark)
                selectedDestination = .allNotes
                selectedNoteId = displayedNoteRows.first?.id
                showToast(L10n.t("已从 \(bundleURL.lastPathComponent) 恢复备份", "Restored backup from \(bundleURL.lastPathComponent)"), icon: "arrow.clockwise.circle.fill")
            }
        } catch {
            showToast(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private static let backupTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd-HHmm"
        return df
    }()

}
