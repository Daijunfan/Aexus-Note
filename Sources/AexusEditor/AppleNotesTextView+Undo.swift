import Foundation
import AppKit
import AexusCore

extension AppleNotesTextView {
    internal struct EditorDocumentSnapshot {
        let paragraphs: [RichParagraph]
        let selectedRange: NSRange
    }

    internal func registerUndoSnapshot(_ snapshot: EditorDocumentSnapshot, actionName: String?) {
        guard let undoManager = self.undoManager else { return }
        breakUndoCoalescing()
        let needsManualGroup = !undoManager.groupsByEvent && undoManager.groupingLevel == 0
        if needsManualGroup {
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshotForUndo(snapshot, actionName: actionName)
        }
        if let actionName, !undoManager.isUndoing && !undoManager.isRedoing {
            undoManager.setActionName(actionName)
        }
        if needsManualGroup {
            undoManager.endUndoGrouping()
        }
    }

    private func restoreSnapshotForUndo(_ snapshot: EditorDocumentSnapshot, actionName: String?) {
        let current = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        replaceStorageWithParagraphs(snapshot.paragraphs, preservingSelection: false, registerUndo: false)
        if let storage = textStorage {
            let maxLen = storage.length
            let loc = max(0, min(snapshot.selectedRange.location, maxLen))
            let len = max(0, min(snapshot.selectedRange.length, maxLen - loc))
            setSelectedRange(NSRange(location: loc, length: len))
            if !snapshot.paragraphs.isEmpty {
                let idx = min(max(0, currentParagraphIndex()), snapshot.paragraphs.count - 1)
                let target = snapshot.paragraphs[idx]
                typingAttributes = RichNoteConverter.baseAttributes(
                    for: target.style,
                    settings: settings,
                    paragraphId: target.id,
                    isChecked: target.isChecked,
                    indentLevel: target.indentLevel,
                    isCollapsed: target.isCollapsed,
                    codeLanguage: target.codeLanguage,
                    alignment: target.alignment,
                    taskMeta: target.style == .checklist ? target.taskMeta : nil
                )
            }
        }
        registerUndoSnapshot(current, actionName: actionName)
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    internal func replaceStorageWithParagraphs(
        _ paragraphs: [RichParagraph],
        preservingSelection: Bool,
        targetParagraphIndex: Int? = nil,
        registerUndo: Bool = false,
        actionName: String? = nil
    ) {
        guard let storage = textStorage else { return }
        let beforeSnapshot = registerUndo
            ? EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
            : nil
        let savedSel = selectedRange()
        let attributed = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)

        isUpdatingInternally = true
        storage.beginEditing()
        storage.setAttributedString(attributed)
        storage.endEditing()
        isUpdatingInternally = false

        // CRITICAL: Always synchronize trailingEmptyParagraphAttributes with the new paragraphs!
        // Without this, converting/deleting a trailing empty list item (e.g. `7.`) left stale `.numberedList`
        // attributes drawn in the gutter while typingAttributes moved the caret left (`| 7.`).
        syncTrailingEmptyParagraphAttributes(from: paragraphs)

        if preservingSelection {
            let maxLen = storage.length
            let loc = min(savedSel.location, maxLen)
            let len = min(savedSel.length, max(0, maxLen - loc))
            setSelectedRange(NSRange(location: loc, length: len))
        }

        if !paragraphs.isEmpty {
            let idx = min(max(0, targetParagraphIndex ?? currentParagraphIndex()), paragraphs.count - 1)
            let target = paragraphs[idx]
            typingAttributes = RichNoteConverter.baseAttributes(
                for: target.style,
                settings: settings,
                paragraphId: target.id,
                isChecked: target.isChecked,
                indentLevel: target.indentLevel,
                isCollapsed: target.isCollapsed,
                codeLanguage: target.codeLanguage,
                alignment: target.alignment,
                taskMeta: target.style == .checklist ? target.taskMeta : nil
            )
        }

        if let beforeSnapshot {
            registerUndoSnapshot(beforeSnapshot, actionName: actionName)
        }

        refreshFoldingState(notifyLayout: true)
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
    }

}
