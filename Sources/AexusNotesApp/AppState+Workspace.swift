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
    // MARK: - Workspace Studio & Inline Databases

    public func openWorkspaceStudio(
        databaseId: UUID? = nil,
        viewType: DatabaseViewType? = nil
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        if isFocusMode {
            isFocusMode = false
        }
        if sidebarStore.explorerScope != .tree {
            setExplorerScope(.tree)
        }
        if case .folder = sidebarStore.selectedDestination {
            sidebarStore.selectedDestination = .allNotes
        }
        sidebarStore.activeSidebarTab = .explorer
        sidebarStore.centerMode = .databaseStudio
        sidebarStore.isSidebarPanelExpanded = true

        if let databaseId {
            workspaceStore.selectDatabase(databaseId, viewType: viewType)
        } else if let viewType {
            if let fallbackId = workspaceStore.selectedDatabase?.id
                ?? workspaceStore.databases.first?.id {
                workspaceStore.selectDatabase(fallbackId, viewType: viewType)
            }
        }
    }

    public func openNoteFromWorkspace(noteId: UUID) {
        do {
            guard try hydrateNoteForAction(id: noteId) != nil else {
                showToast(L10n.t("未找到关联笔记", "Linked note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            guard navigateToNoteReportingSuccess(id: noteId) else { return }
            sidebarStore.centerMode = .noteEditor
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func insertInlineDatabaseBlock(
        into noteId: UUID,
        preferredViewType: DatabaseViewType?,
        databaseId: UUID? = nil,
        commandController: EditorCommandController? = nil
    ) {
        do {
            try withNativeWriteBarrier {
                guard let targetNote = try hydrateNoteForAction(id: noteId), !targetNote.isDeleted, isNoteUnlocked(noteId) else { return }
                let resolvedDbId = databaseId
                    ?? workspaceStore.selectedDatabase?.id
                    ?? workspaceStore.databases.first?.id
                    ?? workspaceStore.createDatabase(
                        title: L10n.t("任务与数据库", "Tasks & Databases"),
                        icon: "tablecells",
                        colorHex: "#007AFF",
                        defaultView: preferredViewType ?? .board
                    )?.id
                guard let targetDbId = resolvedDbId else {
                    showToast(L10n.t("暂无可用数据库", "No workspace database available"), icon: "exclamationmark.triangle.fill", isError: true)
                    return
                }

                var doc = pendingDocumentSaves.latestDocument(for: noteId) ?? liveDraftDocuments[noteId] ?? targetNote.document
                let block = DocumentSegment.database(
                    id: UUID(),
                    databaseId: targetDbId,
                    preferredViewType: preferredViewType
                )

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
                        let hasFollowingRichText = (segIdx + 1 < doc.segments.count) && {
                            if case .richText = doc.segments[segIdx + 1] { return true }
                            return false
                        }()
                        if !hasFollowingRichText {
                            replacement.append(
                                .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])
                            )
                        }
                    }
                    doc.segments.replaceSubrange(segIdx...segIdx, with: replacement)
                } else {
                    let hasTrailingEmptyRichText: Bool = {
                        guard doc.segments.count > 1,
                              case .richText(_, let paragraphs)? = doc.segments.last else {
                            return false
                        }
                        return paragraphs.allSatisfy { $0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    }()

                    if hasTrailingEmptyRichText {
                        doc.segments.insert(block, at: doc.segments.count - 1)
                    } else {
                        doc.segments.append(block)
                        doc.segments.append(
                            .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])
                        )
                    }
                }

                updateNoteDocument(note: targetNote, document: doc)
            }
            if sidebarStore.selectedNoteId == noteId {
                objectWillChange.send()
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

}
