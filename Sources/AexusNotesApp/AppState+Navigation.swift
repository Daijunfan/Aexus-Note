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
    // MARK: - Links, Navigation, Deep Links & Versions

    func flushPendingSavesForTransition(flushDrawioCanvas: Bool = true) throws {
        let outcome = flushPendingSavesReportingOutcome(flushDrawioCanvas: flushDrawioCanvas)
        guard outcome.isDrained else { throw NativeWriteBarrierError(outcome: outcome) }
    }

    func openAttachmentSource(_ attachment: Attachment) {
        do {
            let note = try hydrateNoteForAction(id: attachment.noteId)
            let document = pendingDocumentSaves.latestDocument(for: attachment.noteId) ?? note?.document
            let segmentId = document?.segmentId(forAttachment: attachment.id)
            openEntityURI(AexusEntityURI(kind: .note, entityId: attachment.noteId, subId: segmentId?.uuidString))
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func navigateToNote(id: UUID) {
        _ = navigateToNoteReportingSuccess(id: id)
    }

    @discardableResult
    func navigateToNoteReportingSuccess(id: UUID) -> Bool {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            guard let target = try navigationTarget(id: id) else {
                showToast(L10n.t("未找到关联笔记", "Linked note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return false
            }
            applyNoteNavigation(target)
            return true
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return false
        }
    }

    private func navigationTarget(id: UUID) throws -> Note? {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        return try hydrateNoteForAction(id: id)
    }

    private func applyNoteNavigation(_ target: Note) {
        let id = target.id
        if target.isDeleted {
            if selectedDestination != .recentlyDeleted {
                selectedDestination = .recentlyDeleted
            }
        } else if sidebarStore.explorerScope != .tree && !displayedNoteRows.contains(where: { $0.id == id }) {
            selectedTags.removeAll()
            clearSearch()
            selectedDestination = .allNotes
        }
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
        lastPagesCenterMode = .noteEditor
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
        selectedNoteId = id
        if selectedNoteIds != [id] {
            selectedNoteIds = [id]
        }
    }

    public func toggleQuickSwitcher() {
        toggleGlobalSearch()
    }

    public func openQuickSwitcher() {
        presentGlobalSearch(allNotesScope: false)
    }

    public func toggleGlobalSearch() {
        if GlobalOmniSearchController.shared.isPresented || sidebarStore.isGlobalSearchPresented {
            dismissGlobalSearch()
        } else {
            presentGlobalSearch(allNotesScope: false)
        }
    }

    public func presentGlobalSearch(allNotesScope: Bool = false) {
        if allNotesScope {
            searchInCurrentFolderOnly = false
        }
        withAnimation(AexusMotion.panelSpring) {
            sidebarStore.isShortcutCheatSheetPresented = false
            sidebarStore.isGlobalSearchPresented = true
        }
        GlobalOmniSearchController.shared.present(appState: self)
        searchFocusToken = UUID()
        shouldFocusSearchField = true
    }

    public func dismissGlobalSearch() {
        withAnimation(AexusMotion.panelSpring) {
            sidebarStore.isGlobalSearchPresented = false
        }
        GlobalOmniSearchController.shared.dismiss()
    }

    public func toggleShortcutCheatSheet() {
        withAnimation(AexusMotion.panelSpring) {
            if !sidebarStore.isShortcutCheatSheetPresented {
                sidebarStore.isGlobalSearchPresented = false
                GlobalOmniSearchController.shared.dismiss()
            }
            sidebarStore.isShortcutCheatSheetPresented.toggle()
        }
    }

    public func presentOnboarding() {
        withAnimation(AexusMotion.showcaseSpring) {
            sidebarStore.isGlobalSearchPresented = false
            sidebarStore.isShortcutCheatSheetPresented = false
            GlobalOmniSearchController.shared.dismiss()
            sidebarStore.isOnboardingPresented = true
        }
    }

    public func completeOnboarding(seedShowcase: Bool = false) {
        UserDefaults.standard.set(true, forKey: "aexus.onboarding.completed.v2")
        withAnimation(AexusMotion.panelSpring) {
            sidebarStore.isOnboardingPresented = false
        }
        if seedShowcase {
            seedFullShowcaseWorkspace()
        }
    }

    public func seedFullShowcaseWorkspace() {
        var welcomeId: UUID? = nil
        if let repository {
            markNoteCatalogMutation()
            welcomeId = try? SampleDataSeeder.seedShowcaseWorkspaceIfNeeded(repository: repository)
        }
        studyStore.bootstrapIfNeeded()
        if studyStore.documents.isEmpty {
            _ = studyStore.createSampleStudyDocument()
        }
        mindMapStore.bootstrapIfNeeded()
        drawioStore.bootstrapIfNeeded()
        blockWorkspaceStore.bootstrapIfNeeded()
        reloadAll()
        if let welcomeId {
            navigateToNote(id: welcomeId)
        } else if selectedNoteId == nil, let firstId = displayedNoteRows.first?.id {
            selectedNoteId = firstId
            selectedNoteIds = [firstId]
        }
        showToast(L10n.t("全功能示例工作区已就绪", "Showcase sample workspace ready"), icon: "sparkles")
    }

    /// Convenience dark-appearance resolver shared across studios and return navigation.
    public var resolvedIsDarkAppearance: Bool {
        switch settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    /// Jumps from a bound shape in Node Flow (Draw.io) directly to its Note, pushing a return target
    /// so the user gets a prominent Back bar (`⌘[`) that restores the exact diagram and highlights the shape.
    public func jumpToNoteFromNodeFlow(
        noteId: UUID,
        diagramId: UUID,
        diagramTitle: String,
        cellId: String,
        shapeLabel: String
    ) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            guard let note = try navigationTarget(id: noteId) else {
                showToast(L10n.t("未找到关联笔记", "Bound note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            let resolvedPageId = drawioStore.activeDiagramBindings
                .first(where: { $0.diagramId == diagramId && $0.cellId == cellId })?.pageId
            let target = DiagramReturnTarget(
                diagramId: diagramId,
                diagramTitle: diagramTitle,
                cellId: cellId,
                shapeLabel: shapeLabel,
                pageId: resolvedPageId
            )
            returnStack.pushDiagram(target)
            isLandingFromNodeFlow = true
            applyNoteNavigation(note)
            isLandingFromNodeFlow = false
            syncNavigationHistoryFlags()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Pops straight back to the origin Node Flow diagram & shape from the Note Detail return bar.
    public func returnToNodeFlowOrigin() {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            var nextStack = returnStack
            guard let target = nextStack.popToNearestDiagram() else { return }
            returnStack = nextStack
            syncNavigationHistoryFlags()
            performReturnToDiagram(target)
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Dismisses the active Node Flow return bar without leaving the current Note.
    public func dismissNavigationReturnTarget() {
        guard !returnStack.isEmpty else { return }
        returnStack.clear()
        syncNavigationHistoryFlags()
    }

    private func performReturnToDiagram(_ target: DiagramReturnTarget) {
        if isFocusMode {
            isFocusMode = false
        }
        drawioStore.bootstrapIfNeeded()
        UserDefaults.standard.set(VisualCanvasSubMode.diagram.rawValue, forKey: Self.padPreferredSubModeStorageKey)
        sidebarStore.visualCanvasSubMode = .diagram
        sidebarStore.activeSidebarTab = .drawio
        sidebarStore.centerMode = .drawioStudio
        drawioStore.focusAndSelectCell(
            diagramId: target.diagramId,
            cellId: target.cellId,
            pageId: target.pageId,
            isDark: resolvedIsDarkAppearance
        )
    }

    public func navigateBack() {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            let validIds = Set(noteSummariesById.keys)
            var nextStack = returnStack
            if let returnTarget = nextStack.popValid(validNoteIds: validIds) {
                switch returnTarget {
                case .diagram(let diagramTarget):
                    returnStack = nextStack
                    syncNavigationHistoryFlags()
                    performReturnToDiagram(diagramTarget)
                case .note(let noteId, _):
                    guard let note = try navigationTarget(id: noteId) else {
                        showToast(L10n.t("未找到关联笔记", "Linked note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                        return
                    }
                    returnStack = nextStack
                    isNavigatingHistory = true
                    applyNoteNavigation(note)
                    isNavigatingHistory = false
                    syncNavigationHistoryFlags()
                }
                return
            }
            var nextHistory = navigationHistory
            guard let targetId = nextHistory.goBack(validIds: validIds) else { return }
            guard let note = try navigationTarget(id: targetId) else {
                showToast(L10n.t("未找到关联笔记", "Linked note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            returnStack = nextStack
            navigationHistory = nextHistory
            isNavigatingHistory = true
            applyNoteNavigation(note)
            isNavigatingHistory = false
            syncNavigationHistoryFlags()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func navigateForward() {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
            let validIds = Set(noteSummariesById.keys)
            var nextHistory = navigationHistory
            guard let targetId = nextHistory.goForward(validIds: validIds) else { return }
            guard let note = try navigationTarget(id: targetId) else {
                showToast(L10n.t("未找到关联笔记", "Linked note not found"), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            navigationHistory = nextHistory
            isNavigatingHistory = true
            applyNoteNavigation(note)
            isNavigatingHistory = false
            syncNavigationHistoryFlags()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func syncNavigationHistoryFlags() {
        let validIds = Set(noteSummariesById.keys)
        returnStack.prune(keepingNoteIds: validIds)
        let topReturn = returnStack.top
        let activeDiagram = returnStack.activeDiagramTarget
        let hops = returnStack.hopsSinceDiagram
        if sidebarStore.activeReturnTarget != topReturn {
            sidebarStore.activeReturnTarget = topReturn
        }
        if sidebarStore.activeDiagramReturnTarget != activeDiagram {
            sidebarStore.activeDiagramReturnTarget = activeDiagram
        }
        if sidebarStore.returnHopsSinceDiagram != hops {
            sidebarStore.returnHopsSinceDiagram = hops
        }
        let back = !returnStack.isEmpty || navigationHistory.canGoBack(validIds: validIds)
        let forward = navigationHistory.canGoForward(validIds: validIds)
        if sidebarStore.canNavigateBack != back {
            sidebarStore.canNavigateBack = back
        }
        if sidebarStore.canNavigateForward != forward {
            sidebarStore.canNavigateForward = forward
        }
    }

    public func openNoteInMainWindow(id: UUID) {
        guard navigateToNoteReportingSuccess(id: id) else { return }
        WindowManager.shared.bringMainWindowToFront()
    }

    public func openOrCreateNoteLink(title: String) -> UUID? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = activeNoteSummaries.first(where: { $0.title.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing.id
        }
        let folderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(inFolder: folderId, title: trimmed)
            recordCommittedNote(created)
            reloadAll()
            return created.id
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
        return nil
    }

    /// Connects two notes directly from the Draw.io Flow Diagram by inserting a clickable inline note link into `sourceId`.
    public func connectNotes(sourceId: UUID, targetId: UUID) {
        do {
            let result = try withNativeWriteBarrier { () throws -> (message: String, changed: Bool)? in
                guard sourceId != targetId else { return nil }
                guard let sourceNote = try hydrateNoteForAction(id: sourceId),
                      let targetNote = noteSummary(for: targetId),
                      !sourceNote.isDeleted,
                      !targetNote.isDeleted else { return nil }
                guard isNoteUnlocked(sourceId) else {
                    showToast(L10n.t("请先解锁“\(sourceNote.title)”再添加连接", "Unlock \"\(sourceNote.title)\" before adding connections"), icon: "lock.fill", isError: true)
                    return nil
                }
                let alreadyConnected = L10n.t("两篇笔记已建立连接", "Notes are already connected")
                if allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) {
                    return (alreadyConnected, false)
                }
                let sourceTitle = sourceNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? L10n.t("未命名笔记", "Untitled Note") : sourceNote.title
                let readableTitle = liveNoteTitle(for: targetId) ?? targetNote.title
                let targetTitle = readableTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? L10n.t("未命名笔记", "Untitled Note") : readableTitle
                let currentDoc = pendingDocumentSaves.latestDocument(for: sourceId) ?? sourceNote.document
                let updatedDoc = LinkAndTagParser.addingNoteLink(
                    to: currentDoc, targetId: targetId, targetTitle: targetTitle
                )
                guard updatedDoc != currentDoc else { return (alreadyConnected, false) }
                updateNoteDocument(note: sourceNote, document: updatedDoc)
                return (L10n.t("已连接 \(sourceTitle) → \(targetTitle)", "Connected \(sourceTitle) → \(targetTitle)"), true)
            }
            guard let result else { return }
            if result.changed && sidebarStore.selectedNoteId == sourceId {
                objectWillChange.send()
            }
            showToast(result.message, icon: "link")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Removes the directed connection from `sourceId` to `targetId` directly from the Draw.io Flow Diagram.
    public func disconnectNotes(sourceId: UUID, targetId: UUID) {
        do {
            let result = try withNativeWriteBarrier { () throws -> (changed: Bool, removedLegacy: Bool) in
                guard let sourceNote = try hydrateNoteForAction(id: sourceId), !sourceNote.isDeleted else {
                    return (false, false)
                }
                guard isNoteUnlocked(sourceId) else {
                    showToast(L10n.t("请先解锁笔记再移除连接", "Unlock note before removing connections"), icon: "lock.fill", isError: true)
                    return (false, false)
                }
                let targetTitle = liveNoteTitle(for: targetId)
                    ?? allLinks.first(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId })?.targetTitle
                    ?? ""
                let currentDoc = pendingDocumentSaves.latestDocument(for: sourceId) ?? sourceNote.document
                let updatedDoc = LinkAndTagParser.removingNoteLink(
                    from: currentDoc, targetId: targetId, targetTitle: targetTitle
                )
                markNoteCatalogMutation(for: sourceId)
                let removedLegacy = try requireRepository().removeLegacyNoteConnection(from: sourceId, to: targetId)
                if updatedDoc != currentDoc {
                    updateNoteDocument(note: sourceNote, document: updatedDoc)
                }
                return (updatedDoc != currentDoc || removedLegacy, removedLegacy)
            }
            guard result.changed else { return }
            if result.removedLegacy { reloadAll() }
            if sidebarStore.selectedNoteId == sourceId {
                objectWillChange.send()
            }
            showToast(L10n.t("已断开连接", "Disconnected link"), icon: "link.badge.plus")
        } catch {
            showToast(L10n.t("无法断开连接：\(error.localizedDescription)", "Could not disconnect link: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Applies link changes from Xmind drag-reparenting or link reversal after validating every source.
    public func applyDiagramLinkMutations(
        disconnect: [(UUID, UUID)],
        connect: [(UUID, UUID)],
        toastMessage: String? = nil,
        toastIcon: String = "arrow.triangle.branch"
    ) {
        do {
            let affectedSources = try withNativeWriteBarrier { () throws -> Set<UUID> in
                guard !disconnect.isEmpty || !connect.isEmpty else { return [] }

                var affectedSources = Set<UUID>()
                var mutatedDocs: [UUID: NoteDocument] = [:]

                // Validate source availability before staging any link changes.
                var sourceNotes: [UUID: Note] = [:]
                let allSourceIds = Set(disconnect.map(\.0) + connect.map(\.0))
                for srcId in allSourceIds {
                    guard let src = try hydrateNoteForAction(id: srcId), !src.isDeleted else { continue }
                    guard isNoteUnlocked(srcId) else {
                        showToast(L10n.t("请先解锁“\(src.title.isEmpty ? "未命名笔记" : src.title)”再更改连接", "Unlock \"\(src.title.isEmpty ? "Untitled Note" : src.title)\" before changing connections"), icon: "lock.fill", isError: true)
                        return []
                    }
                    sourceNotes[srcId] = src
                }

                for (srcId, dstId) in disconnect {
                    guard srcId != dstId, let srcNote = sourceNotes[srcId], !srcNote.isDeleted else { continue }
                    let targetTitle = liveNoteTitle(for: dstId)
                        ?? allLinks.first(where: { $0.sourceNoteId == srcId && $0.targetNoteId == dstId })?.targetTitle
                        ?? ""
                    let baseDoc = mutatedDocs[srcId] ?? pendingDocumentSaves.latestDocument(for: srcId) ?? srcNote.document
                    let updatedDoc = LinkAndTagParser.removingNoteLink(
                        from: baseDoc,
                        targetId: dstId,
                        targetTitle: targetTitle
                    )
                    if updatedDoc != baseDoc {
                        mutatedDocs[srcId] = updatedDoc
                        affectedSources.insert(srcId)
                    }
                }

                for (srcId, dstId) in connect {
                    guard srcId != dstId,
                          let srcNote = sourceNotes[srcId], !srcNote.isDeleted,
                          let dstNote = noteSummary(for: dstId), !dstNote.isDeleted else {
                        continue
                    }
                    let readableTitle = liveNoteTitle(for: dstId) ?? dstNote.title
                    let targetTitle = readableTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? L10n.t("未命名笔记", "Untitled Note")
                        : readableTitle
                    let baseDoc = mutatedDocs[srcId] ?? pendingDocumentSaves.latestDocument(for: srcId) ?? srcNote.document
                    let updatedDoc = LinkAndTagParser.addingNoteLink(
                        to: baseDoc,
                        targetId: dstId,
                        targetTitle: targetTitle
                    )
                    if updatedDoc != baseDoc {
                        mutatedDocs[srcId] = updatedDoc
                        affectedSources.insert(srcId)
                    }
                }

                guard !affectedSources.isEmpty else { return [] }
                for srcId in affectedSources {
                    if let doc = mutatedDocs[srcId], let source = sourceNotes[srcId] {
                        updateNoteDocument(note: source, document: doc)
                    }
                }
                return affectedSources
            }
            guard !affectedSources.isEmpty else { return }
            if let activeId = sidebarStore.selectedNoteId, affectedSources.contains(activeId) {
                objectWillChange.send()
            }
            if let toastMessage, !toastMessage.isEmpty {
                showToast(toastMessage, icon: toastIcon)
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Renames a note inline directly from the Xmind / Flow Diagram canvas without losing body paragraphs or links.
    public func renameNoteForDiagram(noteId: UUID, newTitle: String) {
        do {
            let didChange = try withNativeWriteBarrier {
                guard let target = try hydrateNoteForAction(id: noteId), !target.isDeleted else { return false }
                guard isNoteUnlocked(noteId) else {
                    showToast(L10n.t("请先解锁笔记再重命名", "Unlock note before renaming"), icon: "lock.fill", isError: true)
                    return false
                }
                let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                var doc = pendingDocumentSaves.latestDocument(for: noteId) ?? target.document
                if let firstRichIdx = doc.segments.firstIndex(where: {
                    if case .richText = $0 { return true }
                    return false
                }), case .richText(let segId, var paragraphs) = doc.segments[firstRichIdx] {
                    if paragraphs.isEmpty {
                        paragraphs = [
                            RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]),
                            RichParagraph(style: .body, runs: [TextRun(text: "")])
                        ]
                    } else {
                        let existingLinkOnly = paragraphs[0].runs.contains(where: { $0.link != nil })
                        if existingLinkOnly {
                            paragraphs.insert(RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]), at: 0)
                        } else {
                            paragraphs[0].runs = [TextRun(text: trimmed)]
                        }
                    }
                    doc.segments[firstRichIdx] = .richText(id: segId, paragraphs: paragraphs)
                } else {
                    doc.segments.insert(
                        .richText(id: UUID(), paragraphs: [RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)])]),
                        at: 0
                    )
                }
                updateNoteDocument(note: target, document: doc)

                return true
            }
            if didChange && sidebarStore.selectedNoteId == noteId {
                objectWillChange.send()
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Creates a brand-new note node while keeping the user inside the Draw.io Flow Diagram canvas.
    @discardableResult
    public func createNoteForDiagram(title: String? = nil) -> UUID? {
        do {
            try flushPendingSavesForTransition()
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var initialDoc = NoteDocument.empty(defaultParagraphStyle: settings.newNoteStartsWith)
        if !trimmed.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            if paragraphs.isEmpty {
                paragraphs = [
                    RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ]
            } else {
                paragraphs[0].runs = [TextRun(text: trimmed)]
                if paragraphs.count == 1 {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
                }
            }
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        do {
            markNoteCatalogMutation()
            let created = try requireRepository().createNote(
                inFolder: targetFolderId,
                document: initialDoc,
                isPinned: false,
                isQuickNote: false
            )
            recordCommittedNote(created)
            reloadAll()
            selectedNoteId = created.id
            selectedNoteIds = [created.id]
            showToast(L10n.t("已创建节点“\(created.title.isEmpty ? "未命名笔记" : created.title)”", "Created node \"\(created.title.isEmpty ? "Untitled Note" : created.title)\""), icon: "plus.rectangle.on.rectangle")
            return created.id
        } catch {
            showToast(L10n.t("无法创建笔记：\(error.localizedDescription)", "Could not create note: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func navigateToCrossLinkEntity(kind: CrossLinkEntityKind, id: UUID) {
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        switch kind {
        case .note:
            navigateToNote(id: id)
        case .studyDocument:
            openStudyStudio(documentId: id)
        case .studyExcerpt:
            openStudyStudio(excerptId: id)
        case .studyFlashcard:
            studyStore.bootstrapIfNeeded()
            guard let card = studyStore.allFlashcards.first(where: { $0.id == id }) else { return }
            openStudyStudio(documentId: card.documentId)
            studyStore.beginReview(allDocuments: card.documentId == nil)
            studyStore.linkedFlashcardId = id
        case .blockPage:
            openBlockWorkspace(pageId: id)
        case .workspaceDatabase:
            openBlockWorkspace(databaseId: id)
        case .workspaceItem:
            guard let item = try? workspaceStore.repository.fetchItem(id: id) else { return }
            openBlockWorkspace(databaseId: item.databaseId)
            workspaceStore.openItemDetail(item)
        case .mindMap, .mindMapNode:
            openEntityURI(AexusEntityURI(kind: kind, entityId: id))
        case .drawioDiagram:
            openDrawioStudio(diagramId: id)
        }
    }

    public func copyDeepLink(for noteId: UUID) {
        let urlString = "aexus-notes://note/\(noteId.uuidString)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        showToast(L10n.t("已复制链接到剪贴板", "Copied link to clipboard"), icon: "link")
    }

    public func handleOpenURL(_ url: URL) {
        let entityURI = AexusEntityURI.parse(url.absoluteString)
        let supportedFile = url.isFileURL
            && ["pdf", "epub", "xmind", "opml", "drawio"].contains(url.pathExtension.lowercased())
        let supportedURL = entityURI != nil || (url.scheme?.lowercased() == "aexus-notes"
            && ["drawio", "note", "new", "quick-note"].contains(url.host?.lowercased() ?? ""))
        guard supportedFile || supportedURL else { return }
        do {
            try flushPendingSavesForTransition(flushDrawioCanvas: false)
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "pdf" || ext == "epub" {
                studyStore.bootstrapIfNeeded()
                if let imported = try? studyStore.importDocument(from: url, copyToLibrary: true) {
                    openStudyStudio(documentId: imported.id)
                    WindowManager.shared.bringMainWindowToFront()
                    showToast(L10n.t("已将“\(imported.title)”导入超级阅读器", "Imported \"\(imported.title)\" into Super Reader"), icon: "book.pages")
                }
                return
            }
            if ext == "xmind" || ext == "opml" {
                mindMapStore.bootstrapIfNeeded()
                let baseName = url.deletingPathExtension().lastPathComponent
                if let data = try? Data(contentsOf: url) {
                    let parsed: MindMapDocument? = (ext == "xmind")
                        ? MindMapInteropCodec.importXmindData(data, fallbackTitle: baseName)
                        : MindMapInteropCodec.importOPML(String(data: data, encoding: .utf8) ?? "", fallbackTitle: baseName)
                    if let parsed,
                       let repo = mindMapStore.repository,
                       let saved = try? repo.saveDocument(parsed) {
                        mindMapStore.reloadDocuments()
                        openMindMapStudio(documentId: saved.id)
                        WindowManager.shared.bringMainWindowToFront()
                        showToast(L10n.t("已导入思维导图“\(saved.title)”", "Imported Mind Map \"\(saved.title)\""), icon: "arrow.triangle.branch")
                    }
                }
                return
            }
            if ext == "drawio" {
                let isDark = preferredColorScheme == .dark
                if let imported = drawioStore.importDrawioFile(
                    at: url,
                    autoBindVertices: false,
                    isDark: isDark,
                    selectImmediately: false
                ) {
                    drawioStore.reloadDiagramsAndBindings()
                    guard openDrawioStudioReportingSuccess(diagramId: imported.id) else { return }
                    WindowManager.shared.bringMainWindowToFront()
                    showToast(L10n.t("已导入“\(imported.title)”", "Imported \"\(imported.title)\""), icon: "square.and.arrow.down")
                }
            }
            return
        }
        if let entityURI {
            openEntityURI(entityURI)
            WindowManager.shared.bringMainWindowToFront()
            return
        }
        guard url.scheme?.lowercased() == "aexus-notes" else { return }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "drawio":
            let candidate = url.pathComponents.last ?? ""
            let diagId = UUID(uuidString: candidate)
            guard openDrawioStudioReportingSuccess(diagramId: diagId) else { return }
            WindowManager.shared.bringMainWindowToFront()
        case "note":
            let candidate = url.pathComponents.last ?? ""
            if let uuid = UUID(uuidString: candidate) {
                guard navigateToNoteReportingSuccess(id: uuid) else { return }
                WindowManager.shared.bringMainWindowToFront()
            }
        case "new":
            guard createNewNote() != nil else { return }
            WindowManager.shared.bringMainWindowToFront()
        case "quick-note":
            guard ensureQuickNoteReadyReportingSuccess() else { return }
            selectedDestination = .quickNotes
            if let qid = quickNoteId {
                selectedNoteId = qid
                selectedNoteIds = [qid]
            }
            WindowManager.shared.bringMainWindowToFront()
        default:
            break
        }
    }

    public func saveManualVersionSnapshot(for noteId: UUID) {
        guard let target = noteSummary(for: noteId), !target.isDeleted, !target.isLocked else { return }
        do {
            try withNativeWriteBarrier {
                _ = try requireRepository().createVersionSnapshot(for: noteId, reason: "Manual Snapshot")
            }
            refreshActiveNoteContext()
            showToast(L10n.t("已保存历史版本快照", "Saved version snapshot"), icon: "clock.arrow.circlepath")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreVersion(_ version: NoteVersion) {
        guard let target = noteSummary(for: version.noteId), !target.isDeleted, !target.isLocked else { return }
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: version.noteId)
                _ = try requireRepository().restoreVersion(version)
                let overlayIds = Set(liveDraftDocuments.keys)
                    .union(liveDraftMetadata.keys)
                    .union(nativePersistence.committedOverlays.keys)
                for id in overlayIds { retireDurableNativeNoteOverlay(noteId: id) }
            }
            reloadAll()
            showToast(L10n.t("已恢复版本（\(version.createdAt.formatted(date: .abbreviated, time: .shortened))）", "Restored version from \(version.createdAt.formatted(date: .abbreviated, time: .shortened))"), icon: "clock.arrow.circlepath")
        } catch {
            let overlayIds = Set(liveDraftDocuments.keys)
                .union(liveDraftMetadata.keys)
                .union(nativePersistence.committedOverlays.keys)
            for id in overlayIds { retireDurableNativeNoteOverlay(noteId: id) }
            reloadAll()
            showToast(L10n.t("恢复版本失败：\(error.localizedDescription)", "Restore version failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

}
