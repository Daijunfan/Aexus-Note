import AppKit
import AexusCore
import AexusEditor

/// Captures the native editor stage before the AppState/coalescer durability barrier.
/// No activation, focus change, forced IME completion, or run-loop pumping occurs here.
@MainActor
enum NativeEditorFlush {
    static func capturePendingDocumentChanges() -> String? {
        var editors: [AppleNotesTextView] = []
        var seen: Set<ObjectIdentifier> = []
        var pendingViews = (NSApp?.windows ?? []).compactMap(\.contentView)
        while let view = pendingViews.popLast() {
            guard seen.insert(ObjectIdentifier(view)).inserted else { continue }
            if let editor = view as? AppleNotesTextView { editors.append(editor) }
            pendingViews.append(contentsOf: view.subviews)
        }
        guard !editors.contains(where: { $0.hasMarkedText() }) else {
            return L10n.t(
                "输入法仍在编辑文字，请完成输入后重试保存。",
                "Text input is still composing. Complete it and retry saving."
            )
        }
        for editor in editors { editor.flushPendingDocumentChange() }
        guard !editors.contains(where: { $0.hasMarkedText() || $0.hasPendingDocumentChange }) else {
            return L10n.t(
                "编辑器仍有未提交的文字，请重试保存。",
                "The editor still has pending text. Retry saving."
            )
        }
        return nil
    }
}
