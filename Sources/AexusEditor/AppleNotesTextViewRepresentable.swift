import Foundation
import AppKit
import SwiftUI
import AexusCore

// MARK: - Weak Registry for Hybrid Canvas Text Views

final class WeakTextViewBox {
    weak var textView: AppleNotesTextView?
    init(_ textView: AppleNotesTextView) {
        self.textView = textView
    }
}

final class SegmentTextViewRegistry {
    private var boxes: [UUID: WeakTextViewBox] = [:]

    func register(_ textView: AppleNotesTextView, for segmentId: UUID) {
        boxes[segmentId] = WeakTextViewBox(textView)
    }

    func unregister(segmentId: UUID, textView: AppleNotesTextView) {
        if boxes[segmentId]?.textView === textView || boxes[segmentId]?.textView == nil {
            boxes.removeValue(forKey: segmentId)
        }
    }

    func textView(for segmentId: UUID) -> AppleNotesTextView? {
        boxes[segmentId]?.textView
    }

    func allTextViews() -> [(UUID, AppleNotesTextView)] {
        boxes.compactMap { key, box in
            guard let tv = box.textView else { return nil }
            return (key, tv)
        }
    }
}

// MARK: - SwiftUI NSViewRepresentable Wrapper

struct AppleNotesTextViewRepresentable: NSViewRepresentable {
    let segmentId: UUID
    let noteId: UUID
    let paragraphs: [RichParagraph]
    let settings: AppSettings
    let attachmentStore: AttachmentStore
    let availableNotes: [NoteSummary]
    let taskCategories: [TaskCategory]
    let isReadOnly: Bool
    let isSmartTriggerActive: Bool
    let siblingLinesBefore: [String]
    let siblingLinesAfter: [String]
    let registry: SegmentTextViewRegistry

    let onParagraphsChange: ([RichParagraph]) -> Void
    let onFormattingStateChange: (ActiveFormattingState) -> Void
    let onHeightChange: (CGFloat) -> Void
    let onFocusChange: (Bool) -> Void
    let onSmartTriggerChange: (SmartTriggerState?) -> Void
    let onTriggerKeyAction: (SmartTriggerKeyAction) -> Bool
    let onOpenNoteLink: (UUID) -> Void
    let onCreateNoteLink: (String) -> UUID?
    let onSelectTag: (String) -> Void
    let onAttachmentAdded: (Attachment) -> Void
    let onInsertDividerRequested: () -> Void
    let onInsertBlockCommand: (EditorCommand) -> Void
    let onOpenFindRequested: () -> Void
    let onOpenAddLinkRequested: () -> Void
    let onChecklistToggled: ((UUID, Bool) -> Void)?
    let onRequestTaskInspector: ((UUID, NSRect) -> Void)?
    let onPasteParsedDocument: ((NoteDocument) -> Void)?
    let onInsertLaTeXBlockRequested: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> AppleNotesTextView {
        let textView = AppleNotesTextView.makeTextKit1TextView()
        textView.delegate = context.coordinator
        textView.segmentId = segmentId
        textView.noteId = noteId
        textView.settings = settings
        textView.attachmentStore = attachmentStore
        textView.availableNotes = availableNotes
        textView.taskCategories = taskCategories
        textView.isEditable = !isReadOnly
        textView.isSelectable = true
        textView.isSmartTriggerActive = isSmartTriggerActive
        textView.siblingLinesBefore = siblingLinesBefore
        textView.siblingLinesAfter = siblingLinesAfter

        wireCallbacks(on: textView, coordinator: context.coordinator)
        context.coordinator.lastSyncedParagraphs = paragraphs
        context.coordinator.lastSyncedSettings = settings
        context.coordinator.lastSyncedNoteId = noteId

        textView.loadParagraphs(paragraphs, settings: settings)
        registry.register(textView, for: segmentId)
        return textView
    }

    internal static func syncSegmentRegistration(
        for textView: AppleNotesTextView,
        newSegmentId: UUID,
        in registry: SegmentTextViewRegistry
    ) {
        let previousSegmentId = textView.segmentId
        if previousSegmentId != newSegmentId {
            registry.unregister(segmentId: previousSegmentId, textView: textView)
            textView.resetLastReportedHeight()
            textView.segmentId = newSegmentId
        }
        registry.register(textView, for: newSegmentId)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppleNotesTextView, context: Context) -> CGSize? {
        let proposedWidth = proposal.width ?? nsView.bounds.width
        let targetWidth = max(160, (proposedWidth.isFinite && proposedWidth > 0) ? proposedWidth : 640)
        let containerWidth = max(120, targetWidth - nsView.textContainerInset.width * 2)
        if let tc = nsView.textContainer, abs(tc.containerSize.width - containerWidth) > 0.5 {
            tc.containerSize = NSSize(width: containerWidth, height: .greatestFiniteMagnitude)
        }
        let height = nsView.computeContentHeight()
        return CGSize(width: targetWidth, height: height)
    }

    func updateNSView(_ textView: AppleNotesTextView, context: Context) {
        let noteChanged = context.coordinator.lastSyncedNoteId != noteId
        let segmentChanged = !noteChanged && context.coordinator.lastSyncedSegmentId != segmentId
        if noteChanged {
            textView.flushPendingDocumentChange()
        }
        context.coordinator.parent = self

        Self.syncSegmentRegistration(for: textView, newSegmentId: segmentId, in: registry)
        textView.noteId = noteId
        textView.attachmentStore = attachmentStore
        textView.availableNotes = availableNotes
        if textView.taskCategories != taskCategories {
            textView.taskCategories = taskCategories
        }
        textView.isEditable = !isReadOnly
        textView.isSmartTriggerActive = isSmartTriggerActive
        textView.siblingLinesBefore = siblingLinesBefore
        textView.siblingLinesAfter = siblingLinesAfter

        let settingsChanged = context.coordinator.lastSyncedSettings != settings
        let contentChanged = context.coordinator.lastSyncedParagraphs != paragraphs

        if noteChanged {
            textView.resetForReusedNote()
        }

        if noteChanged || ((settingsChanged || contentChanged) && !textView.hasMarkedText()) {
            context.coordinator.lastSyncedNoteId = noteId
            context.coordinator.lastSyncedSegmentId = segmentId
            context.coordinator.lastSyncedSettings = settings
            context.coordinator.lastSyncedParagraphs = paragraphs
            textView.loadParagraphs(paragraphs, settings: settings, resetSelection: noteChanged)
            if noteChanged || segmentChanged {
                textView.undoManager?.removeAllActions()
            }
        } else if segmentChanged {
            context.coordinator.lastSyncedSegmentId = segmentId
        }
    }

    static func dismantleNSView(_ textView: AppleNotesTextView, coordinator: Coordinator) {
        textView.flushPendingDocumentChange()
        coordinator.parent.registry.unregister(segmentId: textView.segmentId, textView: textView)
        textView.delegate = nil
        textView.onParagraphsChange = nil
        textView.onFormattingStateChange = nil
        textView.onHeightChange = nil
        textView.onFocusChange = nil
        textView.onSmartTriggerChange = nil
        textView.onTriggerKeyAction = nil
        textView.onOpenNoteLink = nil
        textView.onCreateNoteLink = nil
        textView.onSelectTag = nil
        textView.onAttachmentAdded = nil
        textView.onInsertDividerRequested = nil
        textView.onInsertBlockCommand = nil
        textView.onOpenFindRequested = nil
        textView.onOpenAddLinkRequested = nil
        textView.onChecklistToggled = nil
        textView.onRequestTaskInspector = nil
        textView.onPasteParsedDocument = nil
        textView.onInsertLaTeXBlockRequested = nil
    }

    private func wireCallbacks(on textView: AppleNotesTextView, coordinator: Coordinator) {
        textView.onParagraphsChange = { [weak coordinator] updated in
            guard let coordinator else { return }
            coordinator.lastSyncedParagraphs = updated
            coordinator.parent.onParagraphsChange(updated)
        }
        textView.onFormattingStateChange = { [weak coordinator] state in
            coordinator?.parent.onFormattingStateChange(state)
        }
        textView.onHeightChange = { [weak coordinator] height in
            coordinator?.parent.onHeightChange(height)
        }
        textView.onFocusChange = { [weak coordinator] focused in
            coordinator?.parent.onFocusChange(focused)
        }
        textView.onSmartTriggerChange = { [weak coordinator] trigger in
            coordinator?.parent.onSmartTriggerChange(trigger)
        }
        textView.onTriggerKeyAction = { [weak coordinator] action in
            coordinator?.parent.onTriggerKeyAction(action) ?? false
        }
        textView.onOpenNoteLink = { [weak coordinator] targetId in
            coordinator?.parent.onOpenNoteLink(targetId)
        }
        textView.onCreateNoteLink = { [weak coordinator] title in
            coordinator?.parent.onCreateNoteLink(title)
        }
        textView.onSelectTag = { [weak coordinator] tag in
            coordinator?.parent.onSelectTag(tag)
        }
        textView.onAttachmentAdded = { [weak coordinator] attachment in
            coordinator?.parent.onAttachmentAdded(attachment)
        }
        textView.onInsertDividerRequested = { [weak coordinator] in
            coordinator?.parent.onInsertDividerRequested()
        }
        textView.onInsertBlockCommand = { [weak coordinator] cmd in
            coordinator?.parent.onInsertBlockCommand(cmd)
        }
        textView.onOpenFindRequested = { [weak coordinator] in
            coordinator?.parent.onOpenFindRequested()
        }
        textView.onOpenAddLinkRequested = { [weak coordinator] in
            coordinator?.parent.onOpenAddLinkRequested()
        }
        textView.onChecklistToggled = { [weak coordinator] itemId, isChecked in
            coordinator?.parent.onChecklistToggled?(itemId, isChecked)
        }
        textView.onRequestTaskInspector = { [weak coordinator] paragraphId, anchorRect in
            coordinator?.parent.onRequestTaskInspector?(paragraphId, anchorRect)
        }
        textView.onPasteParsedDocument = { [weak coordinator] parsed in
            coordinator?.parent.onPasteParsedDocument?(parsed)
        }
        textView.onInsertLaTeXBlockRequested = { [weak coordinator] expr in
            coordinator?.parent.onInsertLaTeXBlockRequested?(expr)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AppleNotesTextViewRepresentable
        var lastSyncedParagraphs: [RichParagraph] = []
        var lastSyncedSettings: AppSettings = AppSettings()
        var lastSyncedNoteId: UUID = UUID()
        var lastSyncedSegmentId: UUID = UUID()

        init(parent: AppleNotesTextViewRepresentable) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? AppleNotesTextView else { return }
            textView.handleTextDidChange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? AppleNotesTextView else { return }
            textView.handleSelectionDidChange()
        }

        func textView(
            _ textView: NSTextView,
            willChangeSelectionFromCharacterRange oldSelectedCharRange: NSRange,
            toCharacterRange newSelectedCharRange: NSRange
        ) -> NSRange {
            guard let appleTV = textView as? AppleNotesTextView,
                  newSelectedCharRange.length == 0,
                  !appleTV.hiddenCharacterRanges.isEmpty else {
                return newSelectedCharRange
            }
            let target = newSelectedCharRange.location
            for hidden in appleTV.hiddenCharacterRanges where target >= hidden.location && target < NSMaxRange(hidden) {
                let movingDown = target >= oldSelectedCharRange.location
                let storageLen = appleTV.textStorage?.length ?? 0
                if movingDown {
                    let afterHidden = NSMaxRange(hidden)
                    if afterHidden <= storageLen {
                        return NSRange(location: afterHidden, length: 0)
                    }
                }
                return NSRange(location: max(0, hidden.location - 1), length: 0)
            }
            return newSelectedCharRange
        }
    }
}
