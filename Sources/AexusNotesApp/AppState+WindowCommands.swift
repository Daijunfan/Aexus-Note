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
    // MARK: - View Chrome & Focus Mode

    public func toggleSidebar() {
        toggleSidebarPanel()
    }

    public var isNoteInspectorAvailableForCurrentView: Bool {
        guard sidebarStore.centerMode == .noteEditor else { return false }
        guard sidebarStore.activeSidebarTab != .trash,
              sidebarStore.selectedDestination != .recentlyDeleted else { return false }
        guard isFocusMode || (sidebarStore.viewMode != .attachments && sidebarStore.viewMode != .graph) else { return false }
        guard let id = sidebarStore.selectedNoteId,
              noteSummary(for: id)?.isDeleted != true,
              isNoteUnlocked(id) else {
            return false
        }
        return true
    }

    public func toggleInspector() {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.isSplitStudioVisible.toggle()
            return
        }
        guard isNoteInspectorAvailableForCurrentView || isInspectorVisible else { return }
        isInspectorVisible.toggle()
        if isInspectorVisible {
            refreshActiveNoteContext()
        }
    }

    public func toggleFocusMode() {
        if isFocusMode {
            exitFocusMode(restoreInspector: isNoteInspectorAvailableForCurrentView)
        } else {
            inspectorVisibleBeforeFocusMode = isInspectorVisible
            isInspectorVisible = false
            isFocusMode = true
        }
    }

    func exitFocusMode(restoreInspector: Bool) {
        guard isFocusMode else { return }
        isFocusMode = false
        if restoreInspector && inspectorVisibleBeforeFocusMode {
            isInspectorVisible = true
            refreshActiveNoteContext()
        }
        inspectorVisibleBeforeFocusMode = false
    }

    public func toggleFloatOnTop() {
        let isFloating = WindowManager.shared.toggleKeyWindowFloating()
        isMainWindowFloating = NSApp.mainWindow?.level == .floating
        showToast(
            isFloating ? L10n.t("窗口已置顶显示", "Window floating on top") : L10n.t("已取消窗口置顶", "Float on Top disabled"),
            icon: isFloating ? "pin.fill" : "pin.slash"
        )
    }

    // MARK: - Native ⌘⌫ Command-Delete & Display / Per-Selection Text Zoom (⌘+ / ⌘- / ⌘0)

    /// Returns the active editable `AppleNotesTextView` ONLY when the user currently has a non-empty text selection.
    private func activeEditableTextViewWithSelection() -> AppleNotesTextView? {
        guard let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView,
              tv.isEditable,
              tv.selectedRange().length > 0 else {
            return nil
        }
        return tv
    }

    public var hasBlockingModalOverlay: Bool {
        GlobalOmniSearchController.shared.isPresented
            || sidebarStore.isGlobalSearchPresented
            || sidebarStore.isShortcutCheatSheetPresented
            || sidebarStore.isOnboardingPresented
    }

    public func cancelSidebarFocusRetention() {
        sidebarStore.isRetainingSidebarFocus = false
        sidebarStore.sidebarFocusRetentionToken = UUID()
    }

    public func resignEditorFirstResponderNow(includeFieldEditors: Bool = false) {
        guard let keyWindow = NSApp.keyWindow ?? NSApp.mainWindow,
              keyWindow.attachedSheet == nil else { return }
        if let tv = keyWindow.firstResponder as? NSTextView {
            if includeFieldEditors || !tv.isFieldEditor {
                keyWindow.makeFirstResponder(nil)
            }
            return
        }
        if AexusDrawioWKWebView.focusedController != nil {
            keyWindow.makeFirstResponder(nil)
        }
    }

    /// Keeps focus out of newly mounted editor / WebView controls across asynchronous
    /// AppKit/SwiftUI view-teardown turns so consecutive `⌘⌫` deletions work without re-clicking.
    /// Immediately cancelled if the user clicks, types another key, or triggers explicit editor focus.
    public func retainSidebarFocusAfterAction(onRetain: (@MainActor @Sendable () -> Void)? = nil) {
        let token = UUID()
        sidebarStore.sidebarFocusRetentionToken = token
        sidebarStore.isRetainingSidebarFocus = true
        resignEditorFirstResponderNow(includeFieldEditors: true)
        onRetain?()
        for delay in [0.0, 0.06, 0.16] {
            let apply: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self, self.sidebarStore.sidebarFocusRetentionToken == token else { return }
                self.resignEditorFirstResponderNow(includeFieldEditors: true)
                onRetain?()
                if delay >= 0.16 {
                    self.sidebarStore.isRetainingSidebarFocus = false
                }
            }
            if delay == 0 {
                DispatchQueue.main.async(execute: apply)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: apply)
            }
        }
    }

    public var canHandleCommandDelete: Bool {
        if hasBlockingModalOverlay {
            return false
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            if drawio.isHtmlTextInputFocused { return false }
            if !AexusDrawioWKWebView.isResponderComposingMarkedText && drawio.selectionCount > 0 {
                return true
            }
        }
        if (sidebarStore.activeSidebarTab == .explorer || sidebarStore.activeSidebarTab == .workspace),
           sidebarStore.explorerScope == .tree,
           sidebarStore.canHandlePageLibraryCommandDelete?() == true {
            return true
        }
        if sidebarStore.activeSidebarTab == .drawio,
           sidebarStore.canHandlePadSidebarCommandDelete?() == true {
            return true
        }
        if sidebarStore.centerMode == .topologyStudio || (sidebarStore.centerMode == .noteEditor && sidebarStore.viewMode == .graph) {
            if topologyMapStore.selectedNodeId != nil || topologyMapStore.selectedEdgeId != nil {
                return true
            }
            if sidebarStore.activeSidebarTab == .graph,
               sidebarStore.canHandleMapSidebarCommandDelete?() == true {
                return true
            }
            return false
        }
        if sidebarStore.activeSidebarTab == .graph,
           sidebarStore.canHandleMapSidebarCommandDelete?() == true {
            return true
        }
        if sidebarStore.centerMode == .blockWorkspace, let activePage = blockWorkspaceStore.activePage {
            let ref = PageTreeReference(kind: .notion, id: activePage.id)
            return pageTreeEntry(for: ref)?.isDeleted != true
        }
        if sidebarStore.centerMode != .noteEditor {
            return false
        }
        if sidebarStore.viewMode == .attachments || sidebarStore.activeSidebarTab == .trash {
            return false
        }
        if !effectiveActionNoteIds().isEmpty {
            return true
        }
        if case .folder(let folderId) = sidebarStore.selectedDestination,
           foldersById[folderId] != nil,
           folderId != defaultFolderId {
            return true
        }
        return false
    }

    public func handleCommandDelete() {
        guard !hasBlockingModalOverlay else { return }
        if let drawio = AexusDrawioWKWebView.focusedController {
            guard !AexusDrawioWKWebView.isResponderComposingMarkedText, !drawio.isHtmlTextInputFocused else { return }
            if drawio.selectionCount > 0 {
                drawio.performCommand("deleteOrDeleteLine")
                return
            }
        }
        if (sidebarStore.activeSidebarTab == .explorer || sidebarStore.activeSidebarTab == .workspace),
           sidebarStore.explorerScope == .tree,
           sidebarStore.pageLibraryCommandDeleteHandler?() == true {
            return
        }
        if sidebarStore.activeSidebarTab == .drawio,
           sidebarStore.padSidebarCommandDeleteHandler?() == true {
            return
        }
        if sidebarStore.centerMode == .topologyStudio || (sidebarStore.centerMode == .noteEditor && sidebarStore.viewMode == .graph) {
            if let nodeId = topologyMapStore.selectedNodeId {
                topologyMapStore.deleteNode(nodeId: nodeId)
                return
            } else if let edgeId = topologyMapStore.selectedEdgeId {
                topologyMapStore.deleteEdge(edgeId: edgeId)
                return
            }
            if sidebarStore.activeSidebarTab == .graph,
               sidebarStore.mapSidebarCommandDeleteHandler?() == true {
                return
            }
            return
        }
        if sidebarStore.activeSidebarTab == .graph,
           sidebarStore.mapSidebarCommandDeleteHandler?() == true {
            return
        }
        if sidebarStore.centerMode == .blockWorkspace, let activePage = blockWorkspaceStore.activePage {
            let ref = PageTreeReference(kind: .notion, id: activePage.id)
            guard pageTreeEntry(for: ref)?.isDeleted != true else { return }
            let orderedPageIds = pageTreeEntries.filter { !$0.isDeleted && $0.kind == .notion }.map(\.reference.id)
            let nextPageId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: orderedPageIds, deleting: [activePage.id], anchorId: activePage.id)
            trashPage(ref)
            if let nextPageId, blockWorkspaceStore.pagesById[nextPageId] != nil {
                openBlockWorkspace(pageId: nextPageId, expandSidebar: sidebarStore.isSidebarPanelExpanded)
            }
            showToast(L10n.t("已移至最近删除", "Moved to Recently Deleted"), icon: "trash")
            retainSidebarFocusAfterAction()
            return
        }
        if sidebarStore.centerMode != .noteEditor || sidebarStore.viewMode == .attachments || sidebarStore.activeSidebarTab == .trash {
            return
        }
        if !effectiveActionNoteIds().isEmpty {
            guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
            deleteSelectedNotes()
            retainSidebarFocusAfterAction()
            return
        }
        if case .folder(let folderId) = sidebarStore.selectedDestination,
           foldersById[folderId] != nil,
           folderId != defaultFolderId {
            guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
            deleteFolder(id: folderId)
            retainSidebarFocusAfterAction()
        }
    }

    private var shouldRouteZoomToDiagramCanvas: Bool {
        guard sidebarStore.centerMode == .topologyStudio
            || (sidebarStore.centerMode == .noteEditor && sidebarStore.viewMode == .graph) else {
            return false
        }
        // Only route to the main window's diagram when a Quick/Detached note window isn't key.
        if let keyWindow = NSApp.keyWindow {
            if keyWindow.identifier?.rawValue == "aexus.secondaryNoteWindow"
                || keyWindow.title.hasPrefix("Quick Note")
                || keyWindow.title.hasPrefix("快速笔记")
                || keyWindow.title != "Aexus-Note" {
                return false
            }
        }
        return true
    }

    public func zoomIn() {
        // When text is selected inside any note editor, ⌘+ enlarges ONLY the selected text!
        if let tv = activeEditableTextViewWithSelection() {
            if let newPt = tv.adjustSelectionFontSize(delta: AppleNotesTextView.selectionFontSizeStep) {
                showToast(L10n.t("选中字号 \(Int(newPt.rounded())) pt", "Selection size \(Int(newPt.rounded())) pt"), icon: "plus.magnifyingglass")
            } else {
                showToast(L10n.t("已达最大字号", "Maximum font size reached"), icon: "plus.magnifyingglass")
            }
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("zoomIn")
            return
        }
        let current = settings.clampedZoomScale
        var proposed = AppSettings.clampedZoomScale(current + AppSettings.zoomStep)
        if current < 1.0 && proposed > 1.0 {
            proposed = 1.0
        }
        guard proposed != current else {
            showToast(L10n.t("已达最大缩放 (\(settings.zoomPercentage)%)", "Maximum zoom (\(settings.zoomPercentage)%)"), icon: "plus.magnifyingglass")
            return
        }
        settings.zoomScale = proposed
        sidebarStore.zoomScale = proposed
        try? repository?.saveSettings(settings)
        let pct = Int((proposed * 100.0).rounded())
        if pct == 100 {
            showToast(L10n.t("实际大小 (100%)", "Actual Size (100%)"), icon: "magnifyingglass")
        } else {
            showToast(L10n.t("缩放 \(pct)%（⌘0 重置）", "Zoom \(pct)% (⌘0 to reset)"), icon: "plus.magnifyingglass")
        }
    }

    public func zoomOut() {
        // When text is selected inside any note editor, ⌘- shrinks ONLY the selected text!
        if let tv = activeEditableTextViewWithSelection() {
            if let newPt = tv.adjustSelectionFontSize(delta: -AppleNotesTextView.selectionFontSizeStep) {
                showToast(L10n.t("选中字号 \(Int(newPt.rounded())) pt", "Selection size \(Int(newPt.rounded())) pt"), icon: "minus.magnifyingglass")
            } else {
                showToast(L10n.t("已达最小字号", "Minimum font size reached"), icon: "minus.magnifyingglass")
            }
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("zoomOut")
            return
        }
        let current = settings.clampedZoomScale
        var proposed = AppSettings.clampedZoomScale(current - AppSettings.zoomStep)
        if current > 1.0 && proposed < 1.0 {
            proposed = 1.0
        }
        guard proposed != current else {
            showToast(L10n.t("已达最小缩放 (\(settings.zoomPercentage)%)", "Minimum zoom (\(settings.zoomPercentage)%)"), icon: "minus.magnifyingglass")
            return
        }
        settings.zoomScale = proposed
        sidebarStore.zoomScale = proposed
        try? repository?.saveSettings(settings)
        let pct = Int((proposed * 100.0).rounded())
        if pct == 100 {
            showToast(L10n.t("实际大小 (100%)", "Actual Size (100%)"), icon: "magnifyingglass")
        } else {
            showToast(L10n.t("缩放 \(pct)%（⌘0 重置）", "Zoom \(pct)% (⌘0 to reset)"), icon: "minus.magnifyingglass")
        }
    }

    public func resetZoom() {
        // When selected text has a custom font size delta, ⌘0 resets that selection back to default first!
        if let tv = activeEditableTextViewWithSelection(),
           tv.adjustSelectionFontSize(delta: 0, reset: true) != nil {
            showToast(L10n.t("已重置选中字号", "Selection font size reset"), icon: "arrow.counterclockwise")
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("resetZoom")
            return
        }
        settings.zoomScale = 1.0
        sidebarStore.zoomScale = 1.0
        try? repository?.saveSettings(settings)
        showToast(L10n.t("实际大小 (100%)", "Actual Size (100%)"), icon: "magnifyingglass")
    }

    // MARK: - Toast HUD

    public func showToast(_ message: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        toastDismissTask?.cancel()
        toastItem = ToastItem(message: message, icon: icon, isError: isError)
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.toastItem = nil
            }
        }
    }

}
