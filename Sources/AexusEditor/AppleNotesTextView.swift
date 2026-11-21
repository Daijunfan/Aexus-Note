import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AexusCore

// MARK: - Smart Trigger Types

public enum SmartTriggerKind: Equatable, Sendable {
    case noteLink(prefix: String, query: String)
    case tag(query: String)
    case slashCommand(query: String)
}

public struct SmartTriggerState: Equatable {
    public let segmentId: UUID
    public let kind: SmartTriggerKind
    public let triggerRange: NSRange
    public let caretRectInScreen: CGRect
    public let caretRectInTextView: CGRect

    public init(
        segmentId: UUID,
        kind: SmartTriggerKind,
        triggerRange: NSRange,
        caretRectInScreen: CGRect,
        caretRectInTextView: CGRect
    ) {
        self.segmentId = segmentId
        self.kind = kind
        self.triggerRange = triggerRange
        self.caretRectInScreen = caretRectInScreen
        self.caretRectInTextView = caretRectInTextView
    }
}

public enum SmartTriggerKeyAction: Equatable, Sendable {
    case moveUp
    case moveDown
    case confirm
    case dismiss
}

// MARK: - Markdown Smart Input Engine

public struct MarkdownParagraphMatch: Equatable, Sendable {
    public let style: ParagraphStyle
    public let isChecked: Bool
    public let codeLanguage: String?
}

/// Stateless parser for Apple Notes-style Markdown smart input (block prefixes & inline formatting).
public enum MarkdownSmartInput {
    private static let numberedPrefixRegex = try? NSRegularExpression(pattern: #"^\d+\.$"#)
    private static let boldRegex = try? NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*$"#)
    private static let strikeRegex = try? NSRegularExpression(pattern: #"~~([^~\n]+)~~$"#)
    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`([^`\n]+)`$"#)
    private static let italicRegex = try? NSRegularExpression(pattern: #"(?<!\*)\*([^*\n]+)\*$"#)

    /// Matches a paragraph-start Markdown token typed just before Space (or Return for code fences).
    public static func matchParagraphPrefix(_ rawPrefix: String) -> MarkdownParagraphMatch? {
        let trimmed = rawPrefix.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        switch trimmed {
        case "#":
            return MarkdownParagraphMatch(style: .title, isChecked: false, codeLanguage: nil)
        case "##":
            return MarkdownParagraphMatch(style: .heading, isChecked: false, codeLanguage: nil)
        case "###":
            return MarkdownParagraphMatch(style: .subheading, isChecked: false, codeLanguage: nil)
        case "-", "*":
            return MarkdownParagraphMatch(style: .bulletList, isChecked: false, codeLanguage: nil)
        case "--":
            return MarkdownParagraphMatch(style: .dashedList, isChecked: false, codeLanguage: nil)
        case "[]", "[ ]":
            return MarkdownParagraphMatch(style: .checklist, isChecked: false, codeLanguage: nil)
        case "[x]", "[X]":
            return MarkdownParagraphMatch(style: .checklist, isChecked: true, codeLanguage: nil)
        case ">":
            return MarkdownParagraphMatch(style: .blockQuote, isChecked: false, codeLanguage: nil)
        default:
            break
        }

        if trimmed.hasPrefix("```") {
            let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return MarkdownParagraphMatch(style: .monostyled, isChecked: false, codeLanguage: lang.isEmpty ? nil : lang)
        }

        if let regex = numberedPrefixRegex {
            let ns = trimmed as NSString
            let range = NSRange(location: 0, length: ns.length)
            if regex.firstMatch(in: trimmed, options: [], range: range) != nil {
                return MarkdownParagraphMatch(style: .numberedList, isChecked: false, codeLanguage: nil)
            }
        }

        return nil
    }

    /// Detects and converts trailing `**bold**`, `*italic*`, `` `code` ``, or `~~strike~~` ending at `caretLocation`.
    /// Returns the new caret UTF-16 offset if a conversion occurred, or `nil` otherwise.
    @discardableResult
    public static func applyInlineMarkdown(
        in textStorage: NSTextStorage,
        paragraphRange: NSRange,
        caretLocation: Int,
        settings: AppSettings = AppSettings()
    ) -> Int? {
        guard caretLocation > paragraphRange.location,
              caretLocation <= NSMaxRange(paragraphRange),
              NSMaxRange(paragraphRange) <= textStorage.length else {
            return nil
        }

        // Do not apply inline Markdown inside monostyled code blocks
        if paragraphRange.length > 0 {
            let styleRaw = textStorage.attribute(.aexusParagraphStyle, at: paragraphRange.location, effectiveRange: nil) as? String
            if styleRaw == ParagraphStyle.monostyled.rawValue {
                return nil
            }
        }

        let scanRange = NSRange(location: paragraphRange.location, length: caretLocation - paragraphRange.location)
        let fullText = textStorage.string
        let nsText = fullText as NSString

        enum InlineKind { case bold, italic, code, strike }
        let candidates: [(NSRegularExpression?, InlineKind)] = [
            (boldRegex, .bold),
            (strikeRegex, .strike),
            (inlineCodeRegex, .code),
            (italicRegex, .italic)
        ]

        for (regex, kind) in candidates {
            guard let regex,
                  let match = regex.firstMatch(in: fullText, options: [], range: scanRange),
                  match.numberOfRanges > 1 else {
                continue
            }
            let fullMatchRange = match.range(at: 0)
            let innerRange = match.range(at: 1)
            let innerText = nsText.substring(with: innerRange)
            guard !innerText.isEmpty else { continue }

            let baseAttrs = textStorage.attributes(at: fullMatchRange.location, effectiveRange: nil)
            let styleRaw = baseAttrs[.aexusParagraphStyle] as? String
            let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (baseAttrs[.aexusIsChecked] as? Bool) ?? false

            var run = TextRun(
                text: innerText,
                isBold: (baseAttrs[.aexusRunIsBold] as? Bool) ?? false,
                isItalic: (baseAttrs[.aexusRunIsItalic] as? Bool) ?? false,
                isUnderline: (baseAttrs[.aexusRunIsUnderline] as? Bool) ?? false,
                isStrikethrough: (baseAttrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
                isInlineCode: (baseAttrs[.aexusInlineCode] as? Bool) ?? false,
                highlight: (baseAttrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
                textColorHex: baseAttrs[.aexusTextColorHex] as? String,
                fontSizeDelta: CGFloat((baseAttrs[.aexusFontSizeDelta] as? Double) ?? 0),
                link: (baseAttrs[.aexusNoteLink] as? String).flatMap(RichNoteConverter.decodeInlineLink),
                tagName: baseAttrs[.aexusTagName] as? String,
                mathResult: baseAttrs[.aexusMathResult] as? String
            )

            switch kind {
            case .bold: run.isBold = true
            case .italic: run.isItalic = true
            case .code: run.isInlineCode = true
            case .strike: run.isStrikethrough = true
            }

            let newAttrs = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: baseAttrs,
                isChecked: isChecked,
                settings: settings
            )

            textStorage.beginEditing()
            textStorage.replaceCharacters(in: fullMatchRange, with: NSAttributedString(string: innerText, attributes: newAttrs))
            textStorage.endEditing()

            return fullMatchRange.location + (innerText as NSString).length
        }

        return nil
    }
}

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

// MARK: - AppleNotesTextView (TextKit 1 NSTextView Subclass)

public final class AppleNotesTextView: NSTextView, NSLayoutManagerDelegate {
    // MARK: Configuration
    public var segmentId: UUID = UUID()
    public var noteId: UUID = UUID()
    public var settings: AppSettings = AppSettings() {
        didSet {
            if oldValue.accentColorHex != settings.accentColorHex
                || oldValue.defaultFontSize != settings.defaultFontSize
                || oldValue.zoomScale != settings.zoomScale {
                needsDisplay = true
            }
        }
    }
    public var attachmentStore: AttachmentStore?
    public var availableNotes: [NoteSummary] = []
    public var isSmartTriggerActive: Bool = false

    /// Lines from sibling segments before & after this text view so Math Notes variables span the entire note.
    public var siblingLinesBefore: [String] = []
    public var siblingLinesAfter: [String] = []

    // MARK: Callbacks (caller always captures weakly)
    public var onParagraphsChange: (([RichParagraph]) -> Void)?
    public var onFormattingStateChange: ((ActiveFormattingState) -> Void)?
    public var onHeightChange: ((CGFloat) -> Void)?
    public var onFocusChange: ((Bool) -> Void)?
    public var onSmartTriggerChange: ((SmartTriggerState?) -> Void)?
    public var onTriggerKeyAction: ((SmartTriggerKeyAction) -> Bool)?
    public var onOpenNoteLink: ((UUID) -> Void)?
    public var onCreateNoteLink: ((String) -> UUID?)?
    public var onSelectTag: ((String) -> Void)?
    public var onAttachmentAdded: ((Attachment) -> Void)?
    public var onInsertDividerRequested: (() -> Void)?
    public var onInsertBlockCommand: ((EditorCommand) -> Void)?
    public var onOpenFindRequested: (() -> Void)?
    public var onOpenAddLinkRequested: (() -> Void)?
    public var onChecklistToggled: ((UUID, Bool) -> Void)?
    public var onSendChecklistToReminders: ((UUID, String, Bool) -> Void)?

    // MARK: Internal State
    public private(set) var hiddenCharacterRanges: [NSRange] = []
    internal private(set) var lastReportedHeight: CGFloat = 0
    private var lastLayoutWidth: CGFloat = 0
    private var isUpdatingInternally: Bool = false
    private var isInitializingColorPanel: Bool = false
    private var isCoalescingColorPanelDrag: Bool = false
    private var colorPanelDragSelectionRange: NSRange?
    private var lastColorPanelDragTimestamp: TimeInterval = 0
    internal private(set) var hoveredChevronParagraphIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    // MARK: Factory & Init

    /// Creates a TextKit 1 backed `AppleNotesTextView` ready for embedded hybrid scrolling.
    public static func makeTextKit1TextView(frame: NSRect = NSRect(x: 0, y: 0, width: 640, height: 120)) -> AppleNotesTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(containerSize: NSSize(width: max(200, frame.width), height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layoutManager.addTextContainer(container)

        let textView = AppleNotesTextView(frame: frame, textContainer: container)
        return textView
    }

    public override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureTextKit1AndDefaults()
    }

    public override convenience init(frame frameRect: NSRect) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(containerSize: NSSize(width: max(200, frameRect.width), height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layoutManager.addTextContainer(container)
        self.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureTextKit1AndDefaults()
    }

    private func configureTextKit1AndDefaults() {
        // CRITICAL: Explicitly touch layoutManager so TextKit 1 NSLayoutManager is guaranteed active!
        let _ = self.layoutManager
        self.layoutManager?.delegate = self

        drawsBackground = false
        backgroundColor = .clear
        isRichText = true
        allowsUndo = true
        importsGraphics = false
        usesFontPanel = false
        usesFindBar = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false

        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        minSize = NSSize(width: 0, height: 36)

        textContainerInset = NSSize(width: 28, height: 10)
        textContainer?.lineFragmentPadding = 4
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false

        insertionPointColor = RichNoteConverter.accentNSColor(from: settings)
        linkTextAttributes = [
            .foregroundColor: RichNoteConverter.accentNSColor(from: settings),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        registerForDraggedTypes([.fileURL, .URL, .png, .tiff])
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - lastLayoutWidth) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            lastLayoutWidth = newSize.width
            if let tc = textContainer {
                let targetWidth = max(120, newSize.width - textContainerInset.width * 2)
                if abs(tc.containerSize.width - targetWidth) > 0.5 {
                    tc.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
                }
            }
            recalculateIntrinsicHeight()
        }
    }

    public override var intrinsicContentSize: NSSize {
        let height = computeContentHeight()
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            onFocusChange?(true)
            publishActiveFormattingState()
        }
        return ok
    }

    public override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            onFocusChange?(false)
        }
        return ok
    }

    // MARK: - Loading & Exporting Structured Content

    /// Clears all note-scoped transient state before reusing this TextKit 1 `NSTextView` for another note.
    public func resetForReusedNote() {
        isUpdatingInternally = true
        unmarkText()
        isUpdatingInternally = false
        applyFindHighlights(matches: [], activeMatch: nil)
        undoManager?.removeAllActions()
        hoveredChevronParagraphIndex = nil
        isCoalescingColorPanelDrag = false
        colorPanelDragSelectionRange = nil
        lastReportedHeight = 0
        hiddenCharacterRanges = []
    }

    internal func resetLastReportedHeight() {
        lastReportedHeight = 0
    }

    public func loadParagraphs(_ paragraphs: [RichParagraph], settings: AppSettings, resetSelection: Bool = false) {
        self.settings = settings
        insertionPointColor = RichNoteConverter.accentNSColor(from: settings)
        linkTextAttributes = [
            .foregroundColor: RichNoteConverter.accentNSColor(from: settings),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        let attributed = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)
        let savedSelection = selectedRange()

        isUpdatingInternally = true
        textStorage?.beginEditing()
        textStorage?.setAttributedString(attributed)
        textStorage?.endEditing()
        isUpdatingInternally = false

        if resetSelection {
            setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            let maxLoc = textStorage?.length ?? 0
            let clampedLoc = min(savedSelection.location, maxLoc)
            let clampedLen = min(savedSelection.length, max(0, maxLoc - clampedLoc))
            setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
        }

        if let lastParagraph = paragraphs.last {
            typingAttributes = RichNoteConverter.baseAttributes(
                for: lastParagraph.style,
                settings: settings,
                paragraphId: lastParagraph.id,
                isChecked: lastParagraph.isChecked,
                indentLevel: lastParagraph.indentLevel,
                isCollapsed: lastParagraph.isCollapsed,
                codeLanguage: lastParagraph.codeLanguage,
                alignment: lastParagraph.alignment
            )
        } else {
            typingAttributes = RichNoteConverter.baseAttributes(for: settings.newNoteStartsWith, settings: settings)
        }

        refreshFoldingState(notifyLayout: true)
        publishActiveFormattingState()
        needsDisplay = true
    }

    public func currentParagraphs() -> [RichParagraph] {
        guard let storage = textStorage else {
            return [RichParagraph(style: .body, runs: [TextRun(text: "")])]
        }
        return RichNoteConverter.toParagraphs(from: storage, trailingParagraphAttributes: typingAttributes)
    }

    public func currentParagraphIndex() -> Int {
        guard let storage = textStorage else { return 0 }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        let loc = selectedRange().location
        for info in infos {
            if loc >= info.fullRange.location && loc <= NSMaxRange(info.contentRange) {
                return info.index
            }
        }
        return max(0, infos.count - 1)
    }

    // MARK: - Intrinsic Height Measurement (Safe Against SwiftUI Loops)

    public func computeContentHeight() -> CGFloat {
        guard let layoutManager, let textContainer else { return 48 }
        layoutManager.ensureLayout(for: textContainer)
        var used = layoutManager.usedRect(for: textContainer)
        if layoutManager.extraLineFragmentRect.height > 0 {
            used = used.union(layoutManager.extraLineFragmentRect)
        }
        return max(44, ceil(used.height + textContainerInset.height * 2 + 8))
    }

    public func recalculateIntrinsicHeight() {
        let newHeight = computeContentHeight()
        if abs(newHeight - lastReportedHeight) > 0.5 {
            lastReportedHeight = newHeight
            invalidateIntrinsicContentSize()
            let expectedSegmentId = self.segmentId
            DispatchQueue.main.async { [weak self] in
                guard let self, self.segmentId == expectedSegmentId else { return }
                self.onHeightChange?(newHeight)
            }
        }
    }

    // MARK: - NSLayoutManagerDelegate (Collapsible Headings Folding)

    public func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard !hiddenCharacterRanges.isEmpty else { return 0 }
        let count = glyphRange.length
        guard count > 0 else { return 0 }

        var anyHidden = false
        for i in 0..<count {
            if isCharacterIndexHidden(charIndexes[i]) {
                anyHidden = true
                break
            }
        }
        guard anyHidden else { return 0 }

        var mutableGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
        var mutableProps = Array(UnsafeBufferPointer(start: props, count: count))
        for i in 0..<count {
            if isCharacterIndexHidden(charIndexes[i]) {
                mutableGlyphs[i] = CGGlyph(0)
                mutableProps[i] = .null
            }
        }
        layoutManager.setGlyphs(
            mutableGlyphs,
            properties: mutableProps,
            characterIndexes: charIndexes,
            font: aFont,
            forGlyphRange: glyphRange
        )
        return count
    }

    private func isCharacterIndexHidden(_ charIndex: Int) -> Bool {
        for range in hiddenCharacterRanges {
            if charIndex >= range.location && charIndex < NSMaxRange(range) {
                return true
            }
        }
        return false
    }

    private func isParagraphHidden(_ info: ParagraphLayoutInfo) -> Bool {
        guard info.fullRange.length > 0 else { return false }
        return isCharacterIndexHidden(info.fullRange.location)
    }

    public func refreshFoldingState(notifyLayout: Bool = true) {
        guard let storage = textStorage else { return }
        let updatedHidden = RichNoteConverter.hiddenCharacterRanges(in: storage)
        let changed = updatedHidden != hiddenCharacterRanges
        hiddenCharacterRanges = updatedHidden

        if changed || notifyLayout {
            let fullRange = NSRange(location: 0, length: storage.length)
            if fullRange.length > 0 {
                layoutManager?.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
                layoutManager?.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            }
            if let tc = textContainer {
                layoutManager?.ensureLayout(for: tc)
            }
            needsDisplay = true
            recalculateIntrinsicHeight()
        }
    }

    /// Toggles collapsed state on a `.heading` or `.subheading` paragraph and smoothly hides/shows subordinate lines.
    @discardableResult
    public func toggleHeadingCollapse(atParagraphIndex paragraphIndex: Int) -> Bool {
        guard let storage = textStorage else { return false }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        guard infos.indices.contains(paragraphIndex) else { return false }
        let info = infos[paragraphIndex]
        guard info.style == .heading || info.style == .subheading else { return false }

        let newCollapsed = !info.isCollapsed
        if info.fullRange.length > 0 {
            isUpdatingInternally = true
            storage.beginEditing()
            storage.addAttribute(.aexusIsCollapsed, value: newCollapsed, range: info.fullRange)
            storage.endEditing()
            isUpdatingInternally = false
        }

        refreshFoldingState(notifyLayout: true)
        clampSelectionOutOfHiddenRanges()
        emitDocumentChange()
        return newCollapsed
    }

    public func setAllHeadingsCollapsed(_ collapsed: Bool) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        var changed = false

        isUpdatingInternally = true
        storage.beginEditing()
        for info in infos where info.style == .heading || info.style == .subheading {
            if info.isCollapsed != collapsed && info.fullRange.length > 0 {
                storage.addAttribute(.aexusIsCollapsed, value: collapsed, range: info.fullRange)
                changed = true
            }
        }
        storage.endEditing()
        isUpdatingInternally = false

        if changed {
            refreshFoldingState(notifyLayout: true)
            clampSelectionOutOfHiddenRanges()
            emitDocumentChange()
        }
    }

    private func clampSelectionOutOfHiddenRanges() {
        let sel = selectedRange()
        guard sel.length == 0, isCharacterIndexHidden(sel.location) else { return }
        for range in hiddenCharacterRanges where sel.location >= range.location && sel.location < NSMaxRange(range) {
            let safeLoc = max(0, range.location - 1)
            setSelectedRange(NSRange(location: safeLoc, length: 0))
            return
        }
    }

    // MARK: - Interactive Checklists & Auto-Sort

    /// Toggles checked state on a `.checklist` paragraph, applies dimmed strikethrough, and optionally auto-sorts checked items to bottom.
    @discardableResult
    public func toggleChecklistItem(atParagraphIndex paragraphIndex: Int) -> Bool {
        guard textStorage != nil else { return false }
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(paragraphIndex), paragraphs[paragraphIndex].style == .checklist else {
            return false
        }

        let itemId = paragraphs[paragraphIndex].id
        let newChecked = !paragraphs[paragraphIndex].isChecked
        paragraphs[paragraphIndex].isChecked = newChecked

        if settings.sortCheckedItemsToBottom {
            paragraphs = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: paragraphIndex)
        }

        replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
        emitDocumentChange()
        onChecklistToggled?(itemId, newChecked)
        return newChecked
    }

    public func setChecklistCheckedState(allChecked: Bool) {
        var paragraphs = currentParagraphs()
        let activeIdx = currentParagraphIndex()
        let targetIndices = checklistGroupIndices(in: paragraphs, around: activeIdx)
        guard !targetIndices.isEmpty else { return }

        var changedItems: [(UUID, Bool)] = []
        for i in targetIndices {
            if paragraphs[i].isChecked != allChecked {
                paragraphs[i].isChecked = allChecked
                changedItems.append((paragraphs[i].id, allChecked))
            }
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
        emitDocumentChange()
        for (itemId, checked) in changedItems {
            onChecklistToggled?(itemId, checked)
        }
    }

    /// Fires `onSendChecklistToReminders` for the targeted (or active/selected) checklist item(s).
    public func sendChecklistToReminders(preferredParagraphIndex: Int? = nil) {
        let paragraphs = currentParagraphs()
        if let preferred = preferredParagraphIndex,
           paragraphs.indices.contains(preferred),
           paragraphs[preferred].style == .checklist {
            let p = paragraphs[preferred]
            onSendChecklistToReminders?(p.id, p.plainText, p.isChecked)
            return
        }

        let selected = selectedParagraphIndices()
        let selectedChecklists = selected.filter { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }
        if !selectedChecklists.isEmpty {
            for idx in selectedChecklists {
                let p = paragraphs[idx]
                onSendChecklistToReminders?(p.id, p.plainText, p.isChecked)
            }
            return
        }

        if let anchor = preferredParagraphIndex ?? selected.first {
            for candidate in [anchor - 1, anchor + 1] where paragraphs.indices.contains(candidate) {
                if paragraphs[candidate].style == .checklist {
                    let p = paragraphs[candidate]
                    onSendChecklistToReminders?(p.id, p.plainText, p.isChecked)
                    return
                }
            }
        }
    }

    public func deleteCheckedChecklistItems() {
        let paragraphs = currentParagraphs()
        let activeIdx = currentParagraphIndex()
        let targetIndices = Set(checklistGroupIndices(in: paragraphs, around: activeIdx))
        guard !targetIndices.isEmpty else { return }

        let filtered = paragraphs.enumerated().compactMap { index, p -> RichParagraph? in
            if targetIndices.contains(index) && p.style == .checklist && p.isChecked {
                return nil
            }
            return p
        }
        let finalParagraphs = filtered.isEmpty ? [RichParagraph(style: .body, runs: [TextRun(text: "")])] : filtered
        replaceStorageWithParagraphs(finalParagraphs, preservingSelection: false)
        emitDocumentChange()
    }

    private func checklistGroupIndices(in paragraphs: [RichParagraph], around index: Int) -> [Int] {
        if paragraphs.indices.contains(index) && paragraphs[index].style == .checklist {
            var start = index
            while start > 0 && paragraphs[start - 1].style == .checklist { start -= 1 }
            var end = index
            while end + 1 < paragraphs.count && paragraphs[end + 1].style == .checklist { end += 1 }
            return Array(start...end)
        }
        return paragraphs.indices.filter { paragraphs[$0].style == .checklist }
    }

    // MARK: - Custom Drawing: Backgrounds (Code Cards, Block Quote Bars, Tag Pills)

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layoutManager, let textContainer else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        guard !infos.isEmpty else { return }

        let origin = textContainerOrigin
        let accent = RichNoteConverter.accentNSColor(from: settings)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // 1. Contiguous `.monostyled` code block cards
        var idx = 0
        while idx < infos.count {
            let info = infos[idx]
            if info.style == .monostyled && !isParagraphHidden(info) {
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < infos.count
                    && infos[endIdx + 1].style == .monostyled
                    && !isParagraphHidden(infos[endIdx + 1]) {
                    endIdx += 1
                }

                if let cardRect = boundingBlockRect(from: infos[startIdx], to: infos[endIdx]) {
                    let padded = NSRect(
                        x: origin.x + 2,
                        y: cardRect.minY - 6,
                        width: max(40, bounds.width - origin.x * 2 - 4),
                        height: cardRect.height + 12
                    )
                    if padded.intersects(rect) {
                        let path = NSBezierPath(roundedRect: padded, xRadius: 8, yRadius: 8)
                        let fillColor = isDark
                            ? NSColor(white: 1.0, alpha: 0.055)
                            : NSColor(white: 0.0, alpha: 0.038)
                        fillColor.setFill()
                        path.fill()

                        let borderColor = isDark
                            ? NSColor(white: 1.0, alpha: 0.12)
                            : NSColor(white: 0.0, alpha: 0.09)
                        borderColor.setStroke()
                        path.lineWidth = 1
                        path.stroke()

                        if let lang = infos[startIdx].codeLanguage, !lang.isEmpty {
                            let badgeText = lang.uppercased() as NSString
                            let badgeAttrs: [NSAttributedString.Key: Any] = [
                                .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
                                .foregroundColor: NSColor.tertiaryLabelColor
                            ]
                            let badgeSize = badgeText.size(withAttributes: badgeAttrs)
                            let badgePoint = NSPoint(
                                x: padded.maxX - badgeSize.width - 10,
                                y: padded.minY + 5
                            )
                            badgeText.draw(at: badgePoint, withAttributes: badgeAttrs)
                        }
                    }
                }
                idx = endIdx + 1
            } else if info.style == .blockQuote && !isParagraphHidden(info) {
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < infos.count
                    && infos[endIdx + 1].style == .blockQuote
                    && infos[endIdx + 1].indentLevel == info.indentLevel
                    && !isParagraphHidden(infos[endIdx + 1]) {
                    endIdx += 1
                }

                if let quoteRect = boundingBlockRect(from: infos[startIdx], to: infos[endIdx]) {
                    let indentX = origin.x + CGFloat(info.indentLevel) * 22
                    let bgRect = NSRect(
                        x: indentX + 4,
                        y: quoteRect.minY - 2,
                        width: max(20, bounds.width - indentX - origin.x - 6),
                        height: quoteRect.height + 4
                    )
                    if bgRect.intersects(rect) {
                        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 5, yRadius: 5)
                        accent.withAlphaComponent(isDark ? 0.07 : 0.055).setFill()
                        bgPath.fill()

                        let barRect = NSRect(
                            x: indentX + 4,
                            y: quoteRect.minY + 1,
                            width: 3,
                            height: max(12, quoteRect.height - 2)
                        )
                        let barPath = NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5)
                        accent.withAlphaComponent(0.85).setFill()
                        barPath.fill()
                    }
                }
                idx = endIdx + 1
            } else {
                idx += 1
            }
        }

        // 2. `#tag` golden rounded pills
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visibleCharRange = layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil)
        if visibleCharRange.length > 0 && NSMaxRange(visibleCharRange) <= storage.length {
            let pillColor = accent.withAlphaComponent(isDark ? 0.20 : 0.14)
            storage.enumerateAttributes(in: visibleCharRange, options: []) { attrs, spanRange, _ in
                guard attrs[.aexusTagName] != nil || attrs[.aexusDetectedTagName] != nil else { return }
                guard !isCharacterIndexHidden(spanRange.location) else { return }
                let glyphRange = layoutManager.glyphRange(forCharacterRange: spanRange, actualCharacterRange: nil)
                guard glyphRange.length > 0 else { return }
                var pillRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                pillRect = pillRect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -3, dy: -0.5)
                if pillRect.intersects(rect) {
                    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5)
                    pillColor.setFill()
                    pillPath.fill()
                }
            }
        }
    }

    // MARK: - Custom Drawing: Foreground (Checkboxes, Chevrons, List Markers)

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: typingAttributes)
        guard !infos.isEmpty else { return }

        let accent = RichNoteConverter.accentNSColor(from: settings)
        let origin = textContainerOrigin
        var numberedCounters: [Int: Int] = [:]

        for info in infos {
            if info.style != .numberedList {
                numberedCounters.removeAll()
            }
            guard !isParagraphHidden(info), let lineRect = firstLineRect(for: info) else { continue }
            guard lineRect.insetBy(dx: -32, dy: -8).intersects(dirtyRect) else {
                if info.style == .numberedList {
                    let next = (numberedCounters[info.indentLevel] ?? 0) + 1
                    numberedCounters[info.indentLevel] = next
                    numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }
                }
                continue
            }

            switch info.style {
            case .heading, .subheading:
                drawHeadingChevron(for: info, lineRect: lineRect, accent: accent)

            case .checklist:
                drawCheckbox(for: info, lineRect: lineRect, accent: accent)

            case .bulletList:
                let indentX = origin.x + CGFloat(info.indentLevel) * 22 + 8
                let bulletChar: String
                switch info.indentLevel % 3 {
                case 0: bulletChar = "•"
                case 1: bulletChar = "◦"
                default: bulletChar = "▪"
                }
                let scaledMarkerSize = max(10, settings.defaultFontSize * settings.clampedZoomScale)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaledMarkerSize, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = (bulletChar as NSString).size(withAttributes: attrs)
                (bulletChar as NSString).draw(
                    at: NSPoint(x: indentX, y: lineRect.midY - size.height / 2),
                    withAttributes: attrs
                )

            case .dashedList:
                let indentX = origin.x + CGFloat(info.indentLevel) * 22 + 7
                let dash = "–" as NSString
                let scaledMarkerSize = max(10, settings.defaultFontSize * settings.clampedZoomScale)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaledMarkerSize, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = dash.size(withAttributes: attrs)
                dash.draw(at: NSPoint(x: indentX, y: lineRect.midY - size.height / 2), withAttributes: attrs)

            case .numberedList:
                let nextNum = (numberedCounters[info.indentLevel] ?? 0) + 1
                numberedCounters[info.indentLevel] = nextNum
                numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }

                let label = "\(nextNum)." as NSString
                let scaledNumSize = max(9.5, (settings.defaultFontSize - 0.5) * settings.clampedZoomScale)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: scaledNumSize, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = label.size(withAttributes: attrs)
                let rightX = origin.x + CGFloat(info.indentLevel) * 22 + 22
                label.draw(
                    at: NSPoint(x: max(origin.x, rightX - size.width), y: lineRect.midY - size.height / 2),
                    withAttributes: attrs
                )

            default:
                break
            }
        }
    }

    private func checkboxRect(for info: ParagraphLayoutInfo, lineRect: NSRect) -> NSRect {
        let size: CGFloat = (16.0 * min(1.45, max(0.80, settings.clampedZoomScale))).rounded()
        let x = textContainerOrigin.x + CGFloat(info.indentLevel) * 22 + 4
        let y = lineRect.midY - size / 2
        return NSRect(x: x, y: y, width: size, height: size)
    }

    private func chevronRect(for info: ParagraphLayoutInfo, lineRect: NSRect) -> NSRect {
        let size: CGFloat = 16
        let x = max(4, textContainerOrigin.x - 20)
        let y = lineRect.midY - size / 2
        return NSRect(x: x, y: y, width: size, height: size)
    }

    private func drawCheckbox(for info: ParagraphLayoutInfo, lineRect: NSRect, accent: NSColor) {
        let rect = checkboxRect(for: info, lineRect: lineRect)
        let circle = NSBezierPath(ovalIn: rect)
        if info.isChecked {
            accent.setFill()
            circle.fill()

            let check = NSBezierPath()
            check.move(to: NSPoint(x: rect.minX + 4.2, y: rect.midY + 0.3))
            check.line(to: NSPoint(x: rect.minX + 6.9, y: rect.midY + 3.1))
            check.line(to: NSPoint(x: rect.maxX - 3.8, y: rect.minY + 4.8))
            check.lineWidth = 1.85
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            NSColor.tertiaryLabelColor.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
        }
    }

    private func drawHeadingChevron(for info: ParagraphLayoutInfo, lineRect: NSRect, accent: NSColor) {
        let rect = chevronRect(for: info, lineRect: lineRect)
        let isHovered = hoveredChevronParagraphIndex == info.index
        let color: NSColor = info.isCollapsed
            ? accent
            : (isHovered ? NSColor.labelColor : NSColor.tertiaryLabelColor)

        let path = NSBezierPath()
        let cx = rect.midX
        let cy = rect.midY
        if info.isCollapsed {
            // Right-pointing chevron `›`
            path.move(to: NSPoint(x: cx - 2.2, y: cy - 4.0))
            path.line(to: NSPoint(x: cx + 2.5, y: cy))
            path.line(to: NSPoint(x: cx - 2.2, y: cy + 4.0))
        } else {
            // Down-pointing chevron `⌄`
            path.move(to: NSPoint(x: cx - 4.0, y: cy - 2.0))
            path.line(to: NSPoint(x: cx, y: cy + 2.5))
            path.line(to: NSPoint(x: cx + 4.0, y: cy - 2.0))
        }
        path.lineWidth = 1.65
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()

        // Draw subtle `···` badge after collapsed heading line
        if info.isCollapsed, let layoutManager, let textContainer, info.contentRange.length > 0 {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: info.contentRange, actualCharacterRange: nil)
            if glyphRange.length > 0 {
                let textBounds = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                    .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                let badge = "•••" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                    .foregroundColor: accent
                ]
                let bSize = badge.size(withAttributes: attrs)
                let pillRect = NSRect(
                    x: textBounds.maxX + 8,
                    y: lineRect.midY - (bSize.height + 4) / 2,
                    width: bSize.width + 10,
                    height: bSize.height + 4
                )
                let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
                accent.withAlphaComponent(0.15).setFill()
                pillPath.fill()
                badge.draw(at: NSPoint(x: pillRect.minX + 5, y: pillRect.minY + 2), withAttributes: attrs)
            }
        }
    }

    private func firstLineRect(for info: ParagraphLayoutInfo) -> NSRect? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        guard !isParagraphHidden(info) else { return nil }
        let origin = textContainerOrigin
        if info.fullRange.length == 0 {
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 {
                return extra.offsetBy(dx: origin.x, dy: origin.y)
            }
            let h = RichNoteConverter.baseFont(for: info.style, settings: settings).pointSize * 1.35
            return NSRect(x: origin.x, y: origin.y, width: max(100, textContainer.containerSize.width), height: h)
        }
        guard info.fullRange.location < storage.length else { return nil }
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: info.fullRange.location)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        var effective = NSRange(location: 0, length: 0)
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
        guard rect.height > 0 else { return nil }
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func boundingBlockRect(from first: ParagraphLayoutInfo, to last: ParagraphLayoutInfo) -> NSRect? {
        guard let layoutManager, let storage = textStorage else { return nil }
        guard let startRect = firstLineRect(for: first) else { return nil }
        let endRect: NSRect
        if last.fullRange.length > 0 && last.fullRange.location < storage.length {
            let lastCharIdx = max(last.fullRange.location, min(NSMaxRange(last.contentRange) - 1, storage.length - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: max(0, lastCharIdx))
            if glyphIndex < layoutManager.numberOfGlyphs {
                var effective = NSRange(location: 0, length: 0)
                let lr = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
                endRect = lr.height > 0 ? lr.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) : startRect
            } else {
                endRect = startRect
            }
        } else {
            endRect = firstLineRect(for: last) ?? startRect
        }
        return startRect.union(endRect)
    }

    // MARK: - Mouse Interaction (Checkboxes, Chevrons, Tags, Links)

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let storage = textStorage else { return }

        var newHoveredChevron: Int?
        var hitInteractiveGutter = false

        // Fast-path: heading chevrons and checklist circles live in the left gutter (plus indented checklists up to ~180pt).
        if point.x <= 200 {
            let infos = RichNoteConverter.paragraphInfos(in: storage)
            for info in infos where !isParagraphHidden(info) {
                guard let lineRect = firstLineRect(for: info) else { continue }
                if lineRect.minY > point.y + 12 { break }
                if lineRect.maxY < point.y - 12 { continue }
                if info.style == .heading || info.style == .subheading {
                    if chevronRect(for: info, lineRect: lineRect).insetBy(dx: -4, dy: -4).contains(point) {
                        newHoveredChevron = info.index
                        hitInteractiveGutter = true
                        break
                    }
                } else if info.style == .checklist {
                    if checkboxRect(for: info, lineRect: lineRect).insetBy(dx: -5, dy: -5).contains(point) {
                        hitInteractiveGutter = true
                        break
                    }
                }
            }
        }

        if newHoveredChevron != hoveredChevronParagraphIndex {
            hoveredChevronParagraphIndex = newHoveredChevron
            needsDisplay = true
        }

        if hitInteractiveGutter {
            NSCursor.pointingHand.set()
            return
        }

        // Show pointing hand on Command-hover over #tags (or regular hover when read-only)
        if event.modifierFlags.contains(.command) || !isEditable {
            let charIdx = characterIndexForInsertion(at: point)
            if charIdx < storage.length,
               (storage.attribute(.aexusTagName, at: charIdx, effectiveRange: nil) != nil
                || storage.attribute(.aexusDetectedTagName, at: charIdx, effectiveRange: nil) != nil) {
                NSCursor.pointingHand.set()
                return
            }
        }
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredChevronParagraphIndex != nil {
            hoveredChevronParagraphIndex = nil
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let storage = textStorage {
            let infos = RichNoteConverter.paragraphInfos(in: storage)
            for info in infos where !isParagraphHidden(info) {
                guard let lineRect = firstLineRect(for: info) else { continue }

                // 1. Heading Collapse Chevron hit-test
                if info.style == .heading || info.style == .subheading {
                    let target = chevronRect(for: info, lineRect: lineRect).insetBy(dx: -5, dy: -5)
                    if target.contains(point) {
                        _ = toggleHeadingCollapse(atParagraphIndex: info.index)
                        return
                    }
                }

                // 2. Checklist Circular Checkbox hit-test
                if info.style == .checklist {
                    let target = checkboxRect(for: info, lineRect: lineRect).insetBy(dx: -6, dy: -6)
                    if target.contains(point) {
                        if isEditable {
                            _ = toggleChecklistItem(atParagraphIndex: info.index)
                        }
                        return
                    }
                }
            }

            // 3. Command-click (or single-click when read-only) on `#tag` pill
            if event.modifierFlags.contains(.command) || !isEditable {
                let charIdx = characterIndexForInsertion(at: point)
                if charIdx < storage.length {
                    if let tag = (storage.attribute(.aexusTagName, at: charIdx, effectiveRange: nil) as? String)
                        ?? (storage.attribute(.aexusDetectedTagName, at: charIdx, effectiveRange: nil) as? String) {
                        onSelectTag?(tag)
                        return
                    }
                }
            }
        }

        super.mouseDown(with: event)
        publishActiveFormattingState()
    }

    public override func clicked(onLink link: Any, at charIndex: Int) {
        if let storage = textStorage, charIndex >= 0 && charIndex < storage.length {
            if let encoded = storage.attribute(.aexusNoteLink, at: charIndex, effectiveRange: nil) as? String,
               let inlineLink = RichNoteConverter.decodeInlineLink(encoded) {
                switch inlineLink {
                case .note(let targetId, _):
                    onOpenNoteLink?(targetId)
                    return
                case .url(let urlString):
                    if let url = URL(string: urlString) {
                        NSWorkspace.shared.open(url)
                    }
                    return
                }
            }
            if let wikiTitle = storage.attribute(.aexusWikiLinkTitle, at: charIndex, effectiveRange: nil) as? String {
                openOrCreateNoteByTitle(wikiTitle)
                return
            }
        }

        if let url = link as? URL {
            if url.scheme == "aexus-note", let host = url.host, let uuid = UUID(uuidString: host) {
                onOpenNoteLink?(uuid)
                return
            }
            if url.scheme == "aexus-wiki" {
                let rawTitle = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let decoded = rawTitle.removingPercentEncoding ?? rawTitle
                if !decoded.isEmpty {
                    openOrCreateNoteByTitle(decoded)
                    return
                }
            }
            NSWorkspace.shared.open(url)
            return
        }

        super.clicked(onLink: link, at: charIndex)
    }

    private func openOrCreateNoteByTitle(_ title: String) {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let match = availableNotes.first(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }) {
            onOpenNoteLink?(match.id)
        } else if let createdId = onCreateNoteLink?(title) {
            onOpenNoteLink?(createdId)
        }
    }

    // MARK: - Keyboard, Smart Triggers, Markdown & Math Input

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == [.command] {
            switch chars {
            case "b": applyCommand(.bold); return true
            case "i": applyCommand(.italic); return true
            case "u": applyCommand(.underline); return true
            case "]": applyCommand(.indent); return true
            case "[": applyCommand(.outdent); return true
            case "f": onOpenFindRequested?(); return true
            case "k":
                if isEditable {
                    onOpenAddLinkRequested?()
                }
                return true
            default: break
            }
        }
        if flags == [.control, .command] {
            if event.keyCode == 126 { // Up Arrow
                applyCommand(.moveLineUp)
                return true
            }
            if event.keyCode == 125 { // Down Arrow
                applyCommand(.moveLineDown)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if isSmartTriggerActive {
            switch event.keyCode {
            case 126: // Up
                if onTriggerKeyAction?(.moveUp) == true { return }
            case 125: // Down
                if onTriggerKeyAction?(.moveDown) == true { return }
            case 36, 76, 48: // Return / Enter / Tab
                if onTriggerKeyAction?(.confirm) == true { return }
            case 53: // Escape
                if onTriggerKeyAction?(.dismiss) == true { return }
            default:
                break
            }
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains([.control, .command]) {
            if event.keyCode == 126 { applyCommand(.moveLineUp); return }
            if event.keyCode == 125 { applyCommand(.moveLineDown); return }
        }

        super.keyDown(with: event)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let inserted = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""

        // Strip transient math overlay / tag / link attributes from typingAttributes if typing normal text
        if typingAttributes[.aexusMathResultOverlay] != nil {
            typingAttributes.removeValue(forKey: .aexusMathResultOverlay)
            typingAttributes.removeValue(forKey: .aexusMathResult)
            typingAttributes[.foregroundColor] = NSColor.labelColor
        }

        // 1. Markdown paragraph-prefix conversion on Space
        if settings.enableMarkdownShortcuts && inserted == " " {
            if tryApplyMarkdownParagraphPrefix(triggerOnSpace: true) {
                onSmartTriggerChange?(nil)
                return
            }
        }

        super.insertText(string, replacementRange: replacementRange)

        // 2. Inline Markdown conversion on closing delimiter (`*`, `` ` ``, `~`)
        if settings.enableMarkdownShortcuts && (inserted == "*" || inserted == "`" || inserted == "~") {
            if let storage = textStorage {
                let caret = selectedRange().location
                let infos = RichNoteConverter.paragraphInfos(in: storage)
                if let info = infos.first(where: { caret >= $0.contentRange.location && caret <= NSMaxRange($0.contentRange) }) {
                    isUpdatingInternally = true
                    let newCaret = MarkdownSmartInput.applyInlineMarkdown(
                        in: storage,
                        paragraphRange: info.contentRange,
                        caretLocation: caret,
                        settings: settings
                    )
                    isUpdatingInternally = false
                    if let newCaret {
                        setSelectedRange(NSRange(location: newCaret, length: 0))
                        resetInlineTypingAttributes(matching: info)
                        redecorateParagraph(at: newCaret)
                        emitDocumentChange()
                    }
                }
            }
        }

        // 3. Live Math Notes evaluation when typing `=` or editing a line
        if settings.enableMathNotes && inserted == "=" {
            evaluateAndApplyMathNotes()
        }
    }

    public override func insertNewline(_ sender: Any?) {
        guard isEditable, let storage = textStorage else {
            super.insertNewline(sender)
            return
        }

        // Check Markdown code fence (```lang + Return) or horizontal rule (`---` + Return)
        if settings.enableMarkdownShortcuts {
            if let currentInfo = activeParagraphInfo() {
                let lineText = (storage.string as NSString).substring(with: currentInfo.contentRange)
                let trimmed = lineText.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    convertParagraph(currentInfo, to: .monostyled, isChecked: false, codeLanguage: lang.isEmpty ? nil : lang, clearContent: true)
                    onSmartTriggerChange?(nil)
                    return
                }
                if trimmed == "---" || trimmed == "***" {
                    isUpdatingInternally = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: currentInfo.contentRange)
                    storage.endEditing()
                    isUpdatingInternally = false
                    emitDocumentChange()
                    onInsertDividerRequested?()
                    return
                }
            }
        }

        guard let info = activeParagraphInfo() else {
            super.insertNewline(sender)
            return
        }

        let lineText = (storage.string as NSString).substring(with: info.contentRange)
        let isEmptyLine = lineText.trimmingCharacters(in: .whitespaces).isEmpty

        // Empty list / blockquote item -> exit list cleanly to `.body`
        if (info.style.isListStyle || info.style == .blockQuote) && isEmptyLine {
            convertParagraph(info, to: .body, isChecked: false, indentLevel: 0, codeLanguage: nil, clearContent: false)
            return
        }

        // Determine the style of the newly created paragraph
        let nextStyle: ParagraphStyle
        let nextIndent: Int
        let nextCodeLang: String?
        if info.style == .title || info.style == .heading || info.style == .subheading {
            let atEnd = selectedRange().location >= NSMaxRange(info.contentRange)
            nextStyle = atEnd ? .body : info.style
            nextIndent = 0
            nextCodeLang = nil
        } else if info.style.isListStyle {
            nextStyle = info.style
            nextIndent = info.indentLevel
            nextCodeLang = nil
        } else if info.style == .monostyled {
            nextStyle = .monostyled
            nextIndent = info.indentLevel
            nextCodeLang = info.codeLanguage
        } else if info.style == .blockQuote {
            nextStyle = .blockQuote
            nextIndent = info.indentLevel
            nextCodeLang = nil
        } else {
            nextStyle = .body
            nextIndent = info.indentLevel
            nextCodeLang = nil
        }

        let nextBase = RichNoteConverter.baseAttributes(
            for: nextStyle,
            settings: settings,
            paragraphId: UUID(),
            isChecked: false,
            indentLevel: nextIndent,
            isCollapsed: false,
            codeLanguage: nextCodeLang,
            alignment: info.alignment
        )

        // Ensure current paragraph's newline keeps current paragraph's attributes, while text after newline gets nextBase
        let insertionLoc = selectedRange().location
        isUpdatingInternally = true
        super.insertNewline(sender)

        let postLoc = selectedRange().location
        if postLoc > 0 && postLoc <= storage.length {
            let newlineIdx = postLoc - 1
            let currentBase = RichNoteConverter.baseAttributes(
                for: info.style,
                settings: settings,
                paragraphId: info.id,
                isChecked: info.isChecked,
                indentLevel: info.indentLevel,
                isCollapsed: info.isCollapsed,
                codeLanguage: info.codeLanguage,
                alignment: info.alignment
            )
            storage.beginEditing()
            storage.setAttributes(currentBase, range: NSRange(location: newlineIdx, length: 1))
            // Apply nextBase to any split tail on the new line
            let updatedInfos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: nextBase)
            if let newInfo = updatedInfos.first(where: { postLoc >= $0.fullRange.location && postLoc <= NSMaxRange($0.contentRange) }),
               newInfo.contentRange.length > 0 && insertionLoc < NSMaxRange(info.contentRange) {
                applyParagraphStyleAttributes(nextBase, to: newInfo.contentRange, in: storage, style: nextStyle)
            }
            storage.endEditing()
        }
        isUpdatingInternally = false

        typingAttributes = nextBase
        recalculateIntrinsicHeight()
        publishActiveFormattingState()
        needsDisplay = true
        emitDocumentChange()
    }

    public override func insertTab(_ sender: Any?) {
        guard isEditable else { return }
        if let info = activeParagraphInfo(), info.style == .monostyled {
            insertText("    ", replacementRange: selectedRange())
            return
        }
        applyCommand(.indent)
    }

    public override func insertBacktab(_ sender: Any?) {
        guard isEditable else { return }
        applyCommand(.outdent)
    }

    public override func deleteBackward(_ sender: Any?) {
        guard isEditable, let storage = textStorage else {
            super.deleteBackward(sender)
            return
        }

        let sel = selectedRange()
        if sel.length == 0 {
            // If deleting right after a Math Notes overlay, clear the whole overlay cleanly
            if sel.location > 0 && sel.location <= storage.length {
                if (storage.attribute(.aexusMathResultOverlay, at: sel.location - 1, effectiveRange: nil) as? Bool) == true {
                    var eff = NSRange(location: 0, length: 0)
                    _ = storage.attribute(.aexusMathResultOverlay, at: sel.location - 1, effectiveRange: &eff)
                    isUpdatingInternally = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: eff)
                    storage.endEditing()
                    isUpdatingInternally = false
                    setSelectedRange(NSRange(location: eff.location, length: 0))
                    emitDocumentChange()
                    return
                }
            }

            // Backspace at start of list or block quote outdents or reverts to body
            if let info = activeParagraphInfo(), sel.location == info.contentRange.location {
                if info.indentLevel > 0 {
                    applyCommand(.outdent)
                    return
                } else if info.style.isListStyle || info.style == .blockQuote {
                    convertParagraph(info, to: .body, isChecked: false, indentLevel: 0, codeLanguage: nil, clearContent: false)
                    return
                }
            }
        }

        super.deleteBackward(sender)
    }

    // MARK: - Post-Edit Hook (Decorations, Math Notes, Smart Triggers, Sync)

    public func handleTextDidChange() {
        guard !isUpdatingInternally else { return }
        redecorateActiveParagraph()
        if settings.enableMathNotes {
            evaluateAndApplyMathNotes()
        }
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        updateSmartTrigger()
        publishActiveFormattingState()
        emitDocumentChange()
    }

    public func handleSelectionDidChange() {
        guard !isUpdatingInternally else { return }
        isCoalescingColorPanelDrag = false
        colorPanelDragSelectionRange = nil
        clampSelectionOutOfHiddenRanges()
        publishActiveFormattingState()
        updateSmartTrigger()
    }

    // MARK: - Markdown Block Prefix Conversion

    @discardableResult
    public func tryApplyMarkdownParagraphPrefix(triggerOnSpace: Bool = true) -> Bool {
        guard let storage = textStorage, let info = activeParagraphInfo() else { return false }
        let caret = selectedRange().location
        guard selectedRange().length == 0, caret > info.contentRange.location else { return false }

        let prefixRange = NSRange(location: info.contentRange.location, length: caret - info.contentRange.location)
        let prefixText = (storage.string as NSString).substring(with: prefixRange)

        guard let match = MarkdownSmartInput.matchParagraphPrefix(prefixText) else {
            return false
        }

        // Remove the prefix characters and convert paragraph style
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: prefixRange)
        storage.endEditing()
        isUpdatingInternally = false

        let updatedInfos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: typingAttributes)
        if updatedInfos.indices.contains(info.index) {
            convertParagraph(
                updatedInfos[info.index],
                to: match.style,
                isChecked: match.isChecked,
                indentLevel: info.indentLevel,
                codeLanguage: match.codeLanguage,
                clearContent: false
            )
        }
        return true
    }

    // MARK: - Live Math Notes Evaluation

    public func evaluateAndApplyMathNotes() {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        guard !infos.isEmpty else { return }

        let segmentCleanLines = infos.map { cleanTextExcludingMathOverlay(for: $0, in: storage) }
        let allLines = siblingLinesBefore + segmentCleanLines + siblingLinesAfter
        let offset = siblingLinesBefore.count

        let engine = MathNotesEngine()
        let evaluations = engine.evaluateLines(allLines)

        let originalCaret = selectedRange().location
        var updatedCaret = originalCaret
        var didMutate = false

        isUpdatingInternally = true
        storage.beginEditing()

        for info in infos.reversed() {
            let lineIdx = offset + info.index
            guard evaluations.indices.contains(lineIdx) else { continue }
            let cleanLine = segmentCleanLines[info.index].trimmingCharacters(in: .whitespaces)
            let existingOverlay = findMathOverlayRange(in: info.contentRange, storage: storage)

            if cleanLine.hasSuffix("="), let eval = evaluations[lineIdx].evaluation {
                let desiredText = " \(eval.formattedResult)"
                let base = RichNoteConverter.baseAttributes(
                    for: info.style,
                    settings: settings,
                    paragraphId: info.id,
                    isChecked: info.isChecked,
                    indentLevel: info.indentLevel,
                    isCollapsed: info.isCollapsed,
                    codeLanguage: info.codeLanguage,
                    alignment: info.alignment
                )
                let overlayAttrs = RichNoteConverter.mathOverlayAttributes(
                    result: eval.formattedResult,
                    paragraphBase: base,
                    paragraphStyle: info.style,
                    settings: settings
                )

                if let existingOverlay {
                    let currentOverlayStr = (storage.string as NSString).substring(with: existingOverlay)
                    if currentOverlayStr != desiredText {
                        let delta = (desiredText as NSString).length - existingOverlay.length
                        storage.replaceCharacters(in: existingOverlay, with: NSAttributedString(string: desiredText, attributes: overlayAttrs))
                        if updatedCaret >= NSMaxRange(existingOverlay) {
                            updatedCaret += delta
                        }
                        didMutate = true
                    }
                } else {
                    let insertLoc = NSMaxRange(info.contentRange)
                    let attr = NSAttributedString(string: desiredText, attributes: overlayAttrs)
                    storage.insert(attr, at: insertLoc)
                    if updatedCaret >= insertLoc {
                        updatedCaret += attr.length
                    }
                    didMutate = true
                }
            } else if let existingOverlay {
                let delta = -existingOverlay.length
                storage.deleteCharacters(in: existingOverlay)
                if updatedCaret >= NSMaxRange(existingOverlay) {
                    updatedCaret += delta
                } else if updatedCaret > existingOverlay.location {
                    updatedCaret = existingOverlay.location
                }
                didMutate = true
            }
        }

        storage.endEditing()
        isUpdatingInternally = false

        if didMutate {
            let clamped = max(0, min(updatedCaret, storage.length))
            setSelectedRange(NSRange(location: clamped, length: 0))
            if typingAttributes[.aexusMathResultOverlay] != nil {
                typingAttributes.removeValue(forKey: .aexusMathResultOverlay)
                typingAttributes.removeValue(forKey: .aexusMathResult)
                typingAttributes[.foregroundColor] = NSColor.labelColor
            }
            recalculateIntrinsicHeight()
            emitDocumentChange()
        }
    }

    private func cleanTextExcludingMathOverlay(for info: ParagraphLayoutInfo, in storage: NSAttributedString) -> String {
        guard info.contentRange.length > 0 else { return "" }
        let nsStr = storage.string as NSString
        var clean = ""
        storage.enumerateAttributes(in: info.contentRange, options: []) { attrs, spanRange, _ in
            if (attrs[.aexusMathResultOverlay] as? Bool) == true { return }
            clean += nsStr.substring(with: spanRange)
        }
        return clean
    }

    private func findMathOverlayRange(in contentRange: NSRange, storage: NSAttributedString) -> NSRange? {
        guard contentRange.length > 0 else { return nil }
        var found: NSRange?
        storage.enumerateAttribute(.aexusMathResultOverlay, in: contentRange, options: []) { value, range, stop in
            if (value as? Bool) == true {
                found = range
                stop.pointee = true
            }
        }
        return found
    }

    // MARK: - Smart Trigger Detection (`>>`, `[[`, `#`, `/`)

    public func updateSmartTrigger() {
        guard isEditable, let storage = textStorage, selectedRange().length == 0 else {
            onSmartTriggerChange?(nil)
            return
        }
        let caret = selectedRange().location
        guard let info = activeParagraphInfo(), info.style != .monostyled else {
            onSmartTriggerChange?(nil)
            return
        }
        let lineStart = info.contentRange.location
        guard caret >= lineStart && caret <= storage.length else {
            onSmartTriggerChange?(nil)
            return
        }

        let prefixLen = caret - lineStart
        guard prefixLen > 0 else {
            onSmartTriggerChange?(nil)
            return
        }
        let beforeCaret = (storage.string as NSString).substring(with: NSRange(location: lineStart, length: prefixLen))
        let caretRects = currentCaretRects()

        // 1. Slash Command Palette `/` at line start
        let trimmedLeading = beforeCaret.drop(while: { $0 == " " || $0 == "\t" })
        if trimmedLeading.hasPrefix("/") && !trimmedLeading.contains(" ") {
            let leadingSpaces = beforeCaret.count - trimmedLeading.count
            let triggerLoc = lineStart + (String(beforeCaret.prefix(leadingSpaces)) as NSString).length
            let query = String(trimmedLeading.dropFirst())
            onSmartTriggerChange?(SmartTriggerState(
                segmentId: segmentId,
                kind: .slashCommand(query: query),
                triggerRange: NSRange(location: triggerLoc, length: caret - triggerLoc),
                caretRectInScreen: caretRects.screen,
                caretRectInTextView: caretRects.view
            ))
            return
        }

        // 2. Note Link Trigger `[[`
        if let openRange = beforeCaret.range(of: "[[", options: .backwards) {
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if !afterOpen.contains("]]") && !afterOpen.contains("\n") {
                let utf16Offset = (String(beforeCaret[..<openRange.lowerBound]) as NSString).length
                let triggerLoc = lineStart + utf16Offset
                onSmartTriggerChange?(SmartTriggerState(
                    segmentId: segmentId,
                    kind: .noteLink(prefix: "[[", query: afterOpen),
                    triggerRange: NSRange(location: triggerLoc, length: caret - triggerLoc),
                    caretRectInScreen: caretRects.screen,
                    caretRectInTextView: caretRects.view
                ))
                return
            }
        }

        // 3. Quick Note Link Trigger `>>`
        if let openRange = beforeCaret.range(of: ">>", options: .backwards) {
            let beforeTrigger = beforeCaret[..<openRange.lowerBound]
            let validBoundary = beforeTrigger.isEmpty || beforeTrigger.last?.isWhitespace == true
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if validBoundary && !afterOpen.contains("\n") {
                let utf16Offset = (String(beforeTrigger) as NSString).length
                let triggerLoc = lineStart + utf16Offset
                onSmartTriggerChange?(SmartTriggerState(
                    segmentId: segmentId,
                    kind: .noteLink(prefix: ">>", query: afterOpen),
                    triggerRange: NSRange(location: triggerLoc, length: caret - triggerLoc),
                    caretRectInScreen: caretRects.screen,
                    caretRectInTextView: caretRects.view
                ))
                return
            }
        }

        // 4. Tag Autocomplete `#` (skip heading prefixes like `# ` or `##`)
        if let hashIdx = beforeCaret.lastIndex(of: "#") {
            let beforeHash = beforeCaret[..<hashIdx]
            let afterHash = String(beforeCaret[beforeCaret.index(after: hashIdx)...])
            let validBoundary = beforeHash.isEmpty || beforeHash.last?.isWhitespace == true
            let validBody = !afterHash.contains(" ") && !afterHash.contains("#") && !afterHash.contains("\n")
            // At column 0, wait for at least 1 char (or allow `#` mid-line) so `# ` Markdown Title doesn't flash tag menu
            let shouldOpen = validBoundary && validBody && (!beforeHash.isEmpty || !afterHash.isEmpty)
            if shouldOpen {
                let utf16Offset = (String(beforeHash) as NSString).length
                let triggerLoc = lineStart + utf16Offset
                onSmartTriggerChange?(SmartTriggerState(
                    segmentId: segmentId,
                    kind: .tag(query: afterHash),
                    triggerRange: NSRange(location: triggerLoc, length: caret - triggerLoc),
                    caretRectInScreen: caretRects.screen,
                    caretRectInTextView: caretRects.view
                ))
                return
            }
        }

        onSmartTriggerChange?(nil)
    }

    private func currentCaretRects() -> (screen: CGRect, view: CGRect) {
        let sel = selectedRange()
        let screenRect = firstRect(forCharacterRange: sel, actualRange: nil)
        var viewRect = CGRect(x: textContainerOrigin.x, y: textContainerOrigin.y + 20, width: 2, height: 18)
        if let layoutManager, let textContainer {
            let storageLen = textStorage?.length ?? 0
            if storageLen > 0 {
                let charIdx = min(sel.location, storageLen - 1)
                let glyphIdx = layoutManager.glyphIndexForCharacter(at: charIdx)
                if glyphIdx < layoutManager.numberOfGlyphs {
                    let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: textContainer)
                    viewRect = glyphRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                }
            } else if layoutManager.extraLineFragmentRect.height > 0 {
                viewRect = layoutManager.extraLineFragmentRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            }
        }
        return (screenRect, viewRect)
    }

    // MARK: - Trigger Insertion Helpers

    public func insertNoteLink(_ link: InlineLink, replacing triggerRange: NSRange? = nil) {
        guard isEditable, let storage = textStorage else { return }
        let replaceRange = validReplaceRange(triggerRange)
        let displayTitle: String
        switch link {
        case .note(_, let title): displayTitle = title
        case .url(let urlString): displayTitle = urlString
        }

        let info = activeParagraphInfo()
        let style = info?.style ?? .body
        let base = RichNoteConverter.baseAttributes(
            for: style,
            settings: settings,
            paragraphId: info?.id ?? UUID(),
            isChecked: info?.isChecked ?? false,
            indentLevel: info?.indentLevel ?? 0,
            isCollapsed: info?.isCollapsed ?? false,
            codeLanguage: info?.codeLanguage,
            alignment: info?.alignment ?? .leading
        )

        let linkRun = TextRun(text: displayTitle, link: link)
        let linkAttrs = RichNoteConverter.runAttributes(
            for: linkRun,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: info?.isChecked ?? false,
            settings: settings
        )

        let composite = NSMutableAttributedString(string: displayTitle, attributes: linkAttrs)
        composite.append(NSAttributedString(string: " ", attributes: base))

        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func insertTag(_ rawTagName: String, replacing triggerRange: NSRange? = nil) {
        guard isEditable, let storage = textStorage else { return }
        let cleaned = rawTagName.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        let replaceRange = validReplaceRange(triggerRange)

        let info = activeParagraphInfo()
        let style = info?.style ?? .body
        let base = RichNoteConverter.baseAttributes(
            for: style,
            settings: settings,
            paragraphId: info?.id ?? UUID(),
            isChecked: info?.isChecked ?? false,
            indentLevel: info?.indentLevel ?? 0,
            isCollapsed: info?.isCollapsed ?? false,
            codeLanguage: info?.codeLanguage,
            alignment: info?.alignment ?? .leading
        )

        let tagRun = TextRun(text: "#\(cleaned)", tagName: cleaned)
        let tagAttrs = RichNoteConverter.runAttributes(
            for: tagRun,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: info?.isChecked ?? false,
            settings: settings
        )

        let composite = NSMutableAttributedString(string: "#\(cleaned)", attributes: tagAttrs)
        composite.append(NSAttributedString(string: " ", attributes: base))

        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func removeTriggerRange(_ triggerRange: NSRange) {
        guard isEditable,
              let storage = textStorage,
              triggerRange.location >= 0,
              NSMaxRange(triggerRange) <= storage.length else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: triggerRange)
        storage.endEditing()
        isUpdatingInternally = false
        setSelectedRange(NSRange(location: triggerRange.location, length: 0))
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    private func validReplaceRange(_ range: NSRange?) -> NSRange {
        guard let storage = textStorage else { return NSRange(location: 0, length: 0) }
        if let range, range.location >= 0, NSMaxRange(range) <= storage.length {
            return range
        }
        let sel = selectedRange()
        return NSRange(location: min(sel.location, storage.length), length: min(sel.length, max(0, storage.length - sel.location)))
    }

    // MARK: - Command Dispatching

    public func applyCommand(_ command: EditorCommand) {
        guard isEditable || command == .collapseAllHeadings || command == .expandAllHeadings || command == .openFind else {
            return
        }

        switch command {
        case .setParagraphStyle(let style):
            applyParagraphStyleToSelection(style)
        case .setAlignment(let alignment):
            applyAlignmentToSelection(alignment)
        case .bold:
            toggleInlineTrait(.bold)
        case .italic:
            toggleInlineTrait(.italic)
        case .underline:
            toggleInlineTrait(.underline)
        case .strikethrough:
            toggleInlineTrait(.strikethrough)
        case .inlineCode:
            toggleInlineTrait(.inlineCode)
        case .highlight(let color):
            applyHighlightToSelection(color)
        case .setTextColor(let hex):
            applyTextColorToSelection(hex, registerUndo: true)
        case .showCustomColorPanel:
            openCustomColorPanel()
        case .clearFormatting:
            clearFormattingInSelection()
        case .toggleChecklist:
            handleToggleChecklistCommand()
        case .checkAll:
            setChecklistCheckedState(allChecked: true)
        case .uncheckAll:
            setChecklistCheckedState(allChecked: false)
        case .deleteChecked:
            deleteCheckedChecklistItems()
        case .sendChecklistToReminders:
            sendChecklistToReminders()
        case .moveLineUp:
            moveSelectedLines(direction: -1)
        case .moveLineDown:
            moveSelectedLines(direction: 1)
        case .indent:
            adjustIndent(delta: 1)
        case .outdent:
            adjustIndent(delta: -1)
        case .collapseAllHeadings:
            setAllHeadingsCollapsed(true)
        case .expandAllHeadings:
            setAllHeadingsCollapsed(false)
        case .insertInlineLink(let inlineLink):
            insertNoteLink(inlineLink)
        case .insertLink(let targetTitle):
            let trimmed = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let lower = trimmed.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
                    insertNoteLink(.url(trimmed))
                } else if let existing = availableNotes.first(where: { $0.title.lowercased() == lower }) {
                    insertNoteLink(.note(noteId: existing.id, title: existing.title))
                } else if let createdId = onCreateNoteLink?(trimmed) {
                    insertNoteLink(.note(noteId: createdId, title: trimmed))
                } else {
                    insertNoteLink(.url(trimmed))
                }
            } else {
                onOpenAddLinkRequested?()
            }
        case .focusEditor:
            window?.makeFirstResponder(self)
        case .openFind:
            onOpenFindRequested?()
        case .insertTable, .insertSketch, .insertAudio, .insertAttachment, .insertDivider, .insertDatabase:
            onInsertBlockCommand?(command)
        }
    }

    private enum InlineTrait {
        case bold, italic, underline, strikethrough, inlineCode
    }

    private func toggleInlineTrait(_ trait: InlineTrait) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()

        if sel.length == 0 {
            let attrs = typingAttributes
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            switch trait {
            case .bold: run.isBold.toggle()
            case .italic: run.isItalic.toggle()
            case .underline: run.isUnderline.toggle()
            case .strikethrough: run.isStrikethrough.toggle()
            case .inlineCode: run.isInlineCode.toggle()
            }
            typingAttributes = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            publishActiveFormattingState()
            return
        }

        // Determine if entire selection already has the trait
        var allHaveTrait = true
        storage.enumerateAttributes(in: sel, options: []) { attrs, _, stop in
            let hasIt: Bool
            switch trait {
            case .bold: hasIt = (attrs[.aexusRunIsBold] as? Bool) ?? false
            case .italic: hasIt = (attrs[.aexusRunIsItalic] as? Bool) ?? false
            case .underline: hasIt = (attrs[.aexusRunIsUnderline] as? Bool) ?? false
            case .strikethrough: hasIt = (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false
            case .inlineCode: hasIt = (attrs[.aexusInlineCode] as? Bool) ?? false
            }
            if !hasIt {
                allHaveTrait = false
                stop.pointee = true
            }
        }
        let targetValue = !allHaveTrait

        isUpdatingInternally = true
        storage.beginEditing()
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            switch trait {
            case .bold: run.isBold = targetValue
            case .italic: run.isItalic = targetValue
            case .underline: run.isUnderline = targetValue
            case .strikethrough: run.isStrikethrough = targetValue
            case .inlineCode: run.isInlineCode = targetValue
            }
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            storage.setAttributes(updated, range: spanRange)
        }
        storage.endEditing()
        isUpdatingInternally = false

        publishActiveFormattingState()
        emitDocumentChange()
    }

    private func applyHighlightToSelection(_ color: HighlightColor?) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()

        if sel.length == 0 {
            var attrs = typingAttributes
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            run.highlight = color
            attrs.removeValue(forKey: .backgroundColor)
            attrs[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            typingAttributes = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            publishActiveFormattingState()
            return
        }

        isUpdatingInternally = true
        storage.beginEditing()
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            var base = attrs
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            base.removeValue(forKey: .backgroundColor)
            base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            var run = extractRunForFormatting(from: attrs)
            run.highlight = color
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            storage.setAttributes(updated, range: spanRange)
        }
        storage.endEditing()
        isUpdatingInternally = false

        publishActiveFormattingState()
        emitDocumentChange()
    }

    // MARK: - Text Color & NSColorPanel Support

    /// Responds to macOS `NSColorPanel` updates by converting the chosen color to sRGB `#RRGGBB` and applying it in one undoable edit.
    public override func changeColor(_ sender: Any?) {
        guard isEditable, !isInitializingColorPanel else { return }
        let panel = (sender as? NSColorPanel) ?? NSColorPanel.shared
        guard let hex = RichNoteConverter.hexString(from: panel.color) else { return }

        let sel = selectedRange()
        let isDragging = NSApp?.currentEvent?.type == .leftMouseDragged
        let now = ProcessInfo.processInfo.systemUptime
        let shouldRegisterUndo: Bool

        if isDragging {
            let continuingSameDrag = isCoalescingColorPanelDrag
                && colorPanelDragSelectionRange == sel
                && (now - lastColorPanelDragTimestamp) <= 0.4
            shouldRegisterUndo = !continuingSameDrag
        } else {
            isCoalescingColorPanelDrag = false
            colorPanelDragSelectionRange = nil
            shouldRegisterUndo = true
        }

        let didMutate = applyTextColorToSelection(hex, registerUndo: shouldRegisterUndo)
        if isDragging && didMutate {
            isCoalescingColorPanelDrag = true
            colorPanelDragSelectionRange = sel
            lastColorPanelDragTimestamp = now
        }
    }

    /// Makes this editor first responder and displays the shared macOS `NSColorPanel`.
    public func openCustomColorPanel() {
        guard isEditable else { return }
        let panel = NSColorPanel.shared
        isInitializingColorPanel = true
        defer { isInitializingColorPanel = false }

        isCoalescingColorPanelDrag = false
        colorPanelDragSelectionRange = nil
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.isContinuous = true
        if let activeHex = currentActiveTextColorHex(), let nsColor = RichNoteConverter.nsColor(fromHex: activeHex) {
            panel.color = nsColor
        }
        window?.makeKey()
        window?.makeFirstResponder(self)
        panel.orderFront(nil)
    }

    @discardableResult
    private func applyTextColorToSelection(_ rawHex: String?, registerUndo: Bool = true) -> Bool {
        guard let storage = textStorage else { return false }
        let normalizedHex: String?
        if let rawHex, !rawHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let valid = RichNoteConverter.normalizeHex(rawHex) else { return false }
            normalizedHex = valid
        } else {
            normalizedHex = nil
        }

        let actionName = normalizedHex == nil ? "Reset Text Color" : "Change Text Color"
        let sel = selectedRange()

        if sel.length == 0 {
            let currentTypingHex = (typingAttributes[.aexusTextColorHex] as? String)
                .flatMap(RichNoteConverter.normalizeHex)
            if currentTypingHex == normalizedHex {
                return false
            }

            let previousTypingAttrs = typingAttributes
            typingAttributes = updatedTextColorAttributes(from: typingAttributes, hex: normalizedHex)
            if registerUndo, let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return true
        }

        guard NSMaxRange(sel) <= storage.length else { return false }
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            previousSlices.append((spanRange, attrs))
        }

        let allSlicesAlreadyMatch = !previousSlices.isEmpty && previousSlices.allSatisfy { _, attrs in
            let existingHex = (attrs[.aexusTextColorHex] as? String)
                .flatMap(RichNoteConverter.normalizeHex)
            return existingHex == normalizedHex
        }
        if allSlicesAlreadyMatch {
            return false
        }

        let newSlices: [(NSRange, [NSAttributedString.Key: Any])] = previousSlices.map { spanRange, attrs in
            (spanRange, updatedTextColorAttributes(from: attrs, hex: normalizedHex))
        }

        applyAttributeSlices(
            newSlices,
            actionName: actionName,
            registerUndo: registerUndo
        )
        return true
    }

    private func applyAttributeSlices(
        _ slices: [(NSRange, [NSAttributedString.Key: Any])],
        actionName: String,
        registerUndo: Bool
    ) {
        guard let storage = textStorage else { return }

        var undoSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        if registerUndo {
            for (spanRange, _) in slices where spanRange.location >= 0 && NSMaxRange(spanRange) <= storage.length {
                storage.enumerateAttributes(in: spanRange, options: []) { attrs, subRange, _ in
                    undoSlices.append((subRange, attrs))
                }
            }
        }

        isUpdatingInternally = true
        storage.beginEditing()
        for (spanRange, attrs) in slices where spanRange.location >= 0 && NSMaxRange(spanRange) <= storage.length {
            storage.setAttributes(attrs, range: spanRange)
        }
        storage.endEditing()
        // Suppress re-entrant handleTextDidChange() so delegates forwarding textDidChange(_:)
        // do not publish formatting state or emit document changes twice.
        didChangeText()
        isUpdatingInternally = false

        if registerUndo, let undoManager = self.undoManager, !undoSlices.isEmpty {
            undoManager.registerUndo(withTarget: self) { target in
                target.applyAttributeSlices(undoSlices, actionName: actionName, registerUndo: true)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(actionName)
            }
        }

        let sel = selectedRange()
        if sel.length > 0 && sel.location < storage.length {
            typingAttributes = storage.attributes(at: sel.location, effectiveRange: nil)
        }

        publishActiveFormattingState()
        emitDocumentChange()
        needsDisplay = true
    }

    private func restoreTypingAttributesForUndo(_ restored: [NSAttributedString.Key: Any], actionName: String) {
        let current = typingAttributes
        typingAttributes = restored
        if let undoManager = self.undoManager {
            undoManager.registerUndo(withTarget: self) { target in
                target.restoreTypingAttributesForUndo(current, actionName: actionName)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(actionName)
            }
        }
        publishActiveFormattingState()
    }

    private func updatedTextColorAttributes(
        from attrs: [NSAttributedString.Key: Any],
        hex: String?
    ) -> [NSAttributedString.Key: Any] {
        let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
        var base = attrs
        if base[.paragraphStyle] == nil {
            let defaults = RichNoteConverter.baseAttributes(for: style, settings: settings, isChecked: isChecked)
            for (k, v) in defaults where base[k] == nil {
                base[k] = v
            }
        }
        var run = extractRunForFormatting(from: base)
        run.textColorHex = hex
        if hex == nil {
            base.removeValue(forKey: .aexusTextColorHex)
        }
        base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote
            ? NSColor.secondaryLabelColor
            : NSColor.labelColor
        return RichNoteConverter.runAttributes(
            for: run,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: isChecked,
            settings: settings
        )
    }

    private func clearFormattingInSelection() {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        if sel.length == 0 {
            if let info = activeParagraphInfo() {
                var paragraphs = currentParagraphs()
                guard paragraphs.indices.contains(info.index) else { return }
                paragraphs[info.index].style = .body
                paragraphs[info.index].isChecked = false
                paragraphs[info.index].indentLevel = 0
                paragraphs[info.index].codeLanguage = nil
                paragraphs[info.index].isCollapsed = false
                paragraphs[info.index].runs = paragraphs[info.index].runs.map { run in
                    var cleanRun = run
                    cleanRun.isBold = false
                    cleanRun.isItalic = false
                    cleanRun.isUnderline = false
                    cleanRun.isStrikethrough = false
                    cleanRun.isInlineCode = false
                    cleanRun.highlight = nil
                    cleanRun.textColorHex = nil
                    cleanRun.fontSizeDelta = 0
                    return cleanRun
                }
                replaceStorageWithParagraphs(paragraphs, preservingSelection: true, targetParagraphIndex: info.index)
                emitDocumentChange()
            } else {
                typingAttributes = RichNoteConverter.baseAttributes(for: .body, settings: settings)
                publishActiveFormattingState()
            }
            return
        }

        isUpdatingInternally = true
        storage.beginEditing()
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            let indent = (attrs[.aexusIndentLevel] as? Int) ?? 0
            let collapsed = (attrs[.aexusIsCollapsed] as? Bool) ?? false
            let lang = attrs[.aexusCodeLanguage] as? String
            let pid = (attrs[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            let align = (attrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
            let clean = RichNoteConverter.baseAttributes(
                for: style,
                settings: settings,
                paragraphId: pid,
                isChecked: isChecked,
                indentLevel: indent,
                isCollapsed: collapsed,
                codeLanguage: lang,
                alignment: align
            )
            storage.setAttributes(clean, range: spanRange)
        }
        storage.endEditing()
        isUpdatingInternally = false

        publishActiveFormattingState()
        emitDocumentChange()
    }

    private func applyParagraphStyleToSelection(_ style: ParagraphStyle) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].style = style
            if style != .checklist {
                paragraphs[i].isChecked = false
            }
            if style != .heading && style != .subheading {
                paragraphs[i].isCollapsed = false
            }
            if style != .monostyled {
                paragraphs[i].codeLanguage = nil
            }
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
        emitDocumentChange()
    }

    private func applyAlignmentToSelection(_ alignment: ParagraphAlignment) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].alignment = alignment
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
        emitDocumentChange()
    }

    private func handleToggleChecklistCommand() {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        var toggledItems: [(UUID, Bool)] = []
        let allAlreadyChecklist = selectedIndices.allSatisfy { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }
        if allAlreadyChecklist {
            let allChecked = selectedIndices.allSatisfy { paragraphs[$0].isChecked }
            let newState = !allChecked
            for i in selectedIndices {
                paragraphs[i].isChecked = newState
                toggledItems.append((paragraphs[i].id, newState))
            }
            if settings.sortCheckedItemsToBottom, let first = selectedIndices.first {
                paragraphs = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: first)
            }
        } else {
            for i in selectedIndices where paragraphs.indices.contains(i) {
                paragraphs[i].style = .checklist
                paragraphs[i].isChecked = false
            }
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
        emitDocumentChange()
        for (itemId, checked) in toggledItems {
            onChecklistToggled?(itemId, checked)
        }
    }

    private func adjustIndent(delta: Int) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        var changed = false
        for i in selectedIndices where paragraphs.indices.contains(i) {
            let next = max(0, min(6, paragraphs[i].indentLevel + delta))
            if next != paragraphs[i].indentLevel {
                paragraphs[i].indentLevel = next
                changed = true
            }
        }
        if changed {
            replaceStorageWithParagraphs(paragraphs, preservingSelection: true)
            emitDocumentChange()
        }
    }

    public func moveSelectedLines(direction: Int) {
        var paragraphs = currentParagraphs()
        let indices = selectedParagraphIndices().sorted()
        guard let first = indices.first, let last = indices.last else { return }

        if direction < 0 {
            guard first > 0 else { return }
            let moved = paragraphs.remove(at: first - 1)
            paragraphs.insert(moved, at: last)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false)
            selectParagraph(at: first - 1)
        } else if direction > 0 {
            guard last + 1 < paragraphs.count else { return }
            let moved = paragraphs.remove(at: last + 1)
            paragraphs.insert(moved, at: first)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false)
            selectParagraph(at: first + 1)
        }
        emitDocumentChange()
    }

    private func selectParagraph(at index: Int, preservingTypingAttributes: [NSAttributedString.Key: Any]? = nil) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: preservingTypingAttributes ?? typingAttributes)
        guard infos.indices.contains(index) else { return }
        setSelectedRange(NSRange(location: NSMaxRange(infos[index].contentRange), length: 0))
        if let preservingTypingAttributes {
            typingAttributes = preservingTypingAttributes
        }
        publishActiveFormattingState()
    }

    private func convertParagraph(
        _ info: ParagraphLayoutInfo,
        to style: ParagraphStyle,
        isChecked: Bool,
        indentLevel: Int? = nil,
        codeLanguage: String?,
        clearContent: Bool
    ) {
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(info.index) else { return }
        paragraphs[info.index].style = style
        paragraphs[info.index].isChecked = style == .checklist ? isChecked : false
        if let indentLevel {
            paragraphs[info.index].indentLevel = indentLevel
        }
        paragraphs[info.index].codeLanguage = style == .monostyled ? codeLanguage : nil
        if style != .heading && style != .subheading {
            paragraphs[info.index].isCollapsed = false
        }
        if clearContent {
            paragraphs[info.index].runs = [TextRun(text: "")]
        }
        let targetParagraph = paragraphs[info.index]
        let targetBase = RichNoteConverter.baseAttributes(
            for: targetParagraph.style,
            settings: settings,
            paragraphId: targetParagraph.id,
            isChecked: targetParagraph.isChecked,
            indentLevel: targetParagraph.indentLevel,
            isCollapsed: targetParagraph.isCollapsed,
            codeLanguage: targetParagraph.codeLanguage,
            alignment: targetParagraph.alignment
        )
        replaceStorageWithParagraphs(paragraphs, preservingSelection: false, targetParagraphIndex: info.index)
        selectParagraph(at: info.index, preservingTypingAttributes: targetBase)
        emitDocumentChange()
    }

    private func replaceStorageWithParagraphs(
        _ paragraphs: [RichParagraph],
        preservingSelection: Bool,
        targetParagraphIndex: Int? = nil
    ) {
        guard let storage = textStorage else { return }
        let savedSel = selectedRange()
        let attributed = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)

        isUpdatingInternally = true
        storage.beginEditing()
        storage.setAttributedString(attributed)
        storage.endEditing()
        isUpdatingInternally = false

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
                alignment: target.alignment
            )
        }
        refreshFoldingState(notifyLayout: true)
        publishActiveFormattingState()
        needsDisplay = true
    }

    private func applyParagraphStyleAttributes(
        _ base: [NSAttributedString.Key: Any],
        to range: NSRange,
        in storage: NSTextStorage,
        style: ParagraphStyle
    ) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        storage.addAttribute(.aexusParagraphStyle, value: style.rawValue, range: range)
        if let pid = base[.aexusParagraphId] { storage.addAttribute(.aexusParagraphId, value: pid, range: range) }
        if style == .checklist, let cid = base[.aexusChecklistItemId] ?? base[.aexusParagraphId] {
            storage.addAttribute(.aexusChecklistItemId, value: cid, range: range)
        } else {
            storage.removeAttribute(.aexusChecklistItemId, range: range)
        }
        if let pStyle = base[.paragraphStyle] { storage.addAttribute(.paragraphStyle, value: pStyle, range: range) }
        if let checked = base[.aexusIsChecked] { storage.addAttribute(.aexusIsChecked, value: checked, range: range) }
        if let indent = base[.aexusIndentLevel] { storage.addAttribute(.aexusIndentLevel, value: indent, range: range) }
        if let collapsed = base[.aexusIsCollapsed] { storage.addAttribute(.aexusIsCollapsed, value: collapsed, range: range) }
        if let font = base[.font] { storage.addAttribute(.font, value: font, range: range) }
        if let color = base[.foregroundColor] { storage.addAttribute(.foregroundColor, value: color, range: range) }
    }

    // MARK: - Active Formatting State Publishing

    private func activeFormattingAttributes() -> [NSAttributedString.Key: Any] {
        if let storage = textStorage, storage.length > 0 {
            let sel = selectedRange()
            if sel.length > 0 && sel.location < storage.length {
                return storage.attributes(at: sel.location, effectiveRange: nil)
            } else if !typingAttributes.isEmpty {
                return typingAttributes
            } else {
                let idx = max(0, min(sel.location - 1, storage.length - 1))
                return storage.attributes(at: idx, effectiveRange: nil)
            }
        }
        return typingAttributes
    }

    private func currentActiveTextColorHex() -> String? {
        let raw = activeFormattingAttributes()[.aexusTextColorHex] as? String
        return (raw?.isEmpty == false) ? raw : nil
    }

    private func currentActiveHighlight() -> HighlightColor? {
        (activeFormattingAttributes()[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:))
    }

    public func publishActiveFormattingState() {
        let attrs = activeFormattingAttributes()
        let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let align = (attrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
        let rawTextColorHex = attrs[.aexusTextColorHex] as? String
        let textColorHex = (rawTextColorHex?.isEmpty == false) ? rawTextColorHex : nil
        let state = ActiveFormattingState(
            paragraphStyle: style,
            isBold: (attrs[.aexusRunIsBold] as? Bool) ?? false,
            isItalic: (attrs[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (attrs[.aexusRunIsUnderline] as? Bool) ?? false,
            isStrikethrough: (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (attrs[.aexusInlineCode] as? Bool) ?? false,
            highlight: (attrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            alignment: align,
            textColorHex: textColorHex
        )
        onFormattingStateChange?(state)
    }

    // MARK: - Find Highlighting & Scroll-to-Paragraph

    public func applyFindHighlights(matches: [NSRange], activeMatch: NSRange?) {
        guard let layoutManager, let storage = textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        if fullRange.length > 0 {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
        }
        let matchColor = NSColor.systemYellow.withAlphaComponent(0.32)
        let activeColor = NSColor.systemOrange.withAlphaComponent(0.65)
        for range in matches where NSMaxRange(range) <= storage.length {
            let isCurrent = (activeMatch == range)
            layoutManager.addTemporaryAttribute(.backgroundColor, value: isCurrent ? activeColor : matchColor, forCharacterRange: range)
        }
        if let activeMatch, NSMaxRange(activeMatch) <= storage.length {
            scrollRangeToVisible(activeMatch)
        }
        needsDisplay = true
    }

    public func replaceFindRange(_ range: NSRange, with replacement: String) {
        guard let storage = textStorage, range.location >= 0, NSMaxRange(range) <= storage.length else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: replacement)
        storage.endEditing()
        isUpdatingInternally = false
        setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func focusParagraph(id: UUID) -> Bool {
        guard let storage = textStorage else { return false }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        guard let target = infos.first(where: { $0.id == id }) else { return false }
        // Auto-expand any collapsed ancestor heading hiding this paragraph
        if isParagraphHidden(target) {
            setAllHeadingsCollapsed(false)
        }
        setSelectedRange(NSRange(location: target.contentRange.location, length: 0))
        scrollRangeToVisible(target.contentRange)
        window?.makeFirstResponder(self)
        return true
    }

    // MARK: - Drag & Drop Files / Images / PDFs

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isEditable else { return [] }
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pb.data(forType: .png) != nil
            || pb.data(forType: .tiff) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        let pb = sender.draggingPasteboard

        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty,
           let store = attachmentStore {
            var importedAny = false
            for url in urls {
                if let attachment = try? store.importFile(from: url, noteId: noteId) {
                    onAttachmentAdded?(attachment)
                    importedAny = true
                }
            }
            if importedAny { return true }
        }

        if let store = attachmentStore {
            if let pngData = pb.data(forType: .png),
               let attachment = try? store.saveData(pngData, noteId: noteId, filename: "Image.png", kind: .image) {
                onAttachmentAdded?(attachment)
                return true
            }
            if let tiffData = pb.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiffData),
               let pngData = rep.representation(using: .png, properties: [:]),
               let attachment = try? store.saveData(pngData, noteId: noteId, filename: "Image.png", kind: .image) {
                onAttachmentAdded?(attachment)
                return true
            }
        }

        return super.performDragOperation(sender)
    }

    // MARK: - Context Menu

    public override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event) ?? NSMenu()
        guard isEditable else { return baseMenu }

        let activeHex = currentActiveTextColorHex()
        let activeHighlight = currentActiveHighlight()
        let checklistIdx = contextualChecklistParagraphIndex(for: event)

        var customItems: [NSMenuItem] = []

        // 1. Text Color Submenu
        let textColorItem = NSMenuItem(title: "Text Color", action: nil, keyEquivalent: "")
        let textColorSubmenu = NSMenu(title: "Text Color")
        let defaultColorItem = makeActionItem("Default (Reset)", #selector(ctxClearTextColor))
        defaultColorItem.state = (activeHex == nil) ? .on : .off
        textColorSubmenu.addItem(defaultColorItem)
        textColorSubmenu.addItem(NSMenuItem.separator())

        let activePresetId = activeHex.flatMap { TextColorPreset.preset(matchingHex: $0)?.id }
        for preset in TextColorPreset.colorPresets {
            let item = makeActionItem(preset.name, #selector(ctxApplyPresetTextColor(_:)))
            item.representedObject = preset.lightHex
            item.image = Self.makeColorSwatchImage(hex: preset.swatchHex)
            if activePresetId == preset.id {
                item.state = .on
            }
            textColorSubmenu.addItem(item)
        }

        textColorSubmenu.addItem(NSMenuItem.separator())
        textColorSubmenu.addItem(makeActionItem("Custom Color…", #selector(ctxOpenCustomColorPanel)))
        textColorItem.submenu = textColorSubmenu
        customItems.append(textColorItem)

        // 2. Highlight Submenu
        let highlightItem = NSMenuItem(title: "Highlight", action: nil, keyEquivalent: "")
        let highlightSubmenu = NSMenu(title: "Highlight")
        for color in HighlightColor.allCases {
            let item = makeActionItem(color.displayName, #selector(ctxApplyHighlight(_:)))
            item.representedObject = color.rawValue
            item.image = Self.makeColorSwatchImage(color: color.nsColor)
            if activeHighlight == color {
                item.state = .on
            }
            highlightSubmenu.addItem(item)
        }
        highlightSubmenu.addItem(NSMenuItem.separator())
        highlightSubmenu.addItem(makeActionItem("Remove Highlight", #selector(ctxRemoveHighlight)))
        highlightItem.submenu = highlightSubmenu
        customItems.append(highlightItem)

        // 3. Top-level contextual action when on or near a checklist line
        if let checklistIdx {
            let sendTopItem = makeActionItem("Send to Reminders & Board", #selector(ctxSendChecklistToReminders(_:)))
            sendTopItem.representedObject = checklistIdx
            customItems.append(sendTopItem)
        }

        // 4. Checklist Submenu
        let checklistItem = NSMenuItem(title: "Checklist", action: nil, keyEquivalent: "")
        let checklistSubmenu = NSMenu(title: "Checklist")
        checklistSubmenu.addItem(makeActionItem("Toggle Checklist", #selector(ctxToggleChecklist)))
        checklistSubmenu.addItem(makeActionItem("Check All", #selector(ctxCheckAll)))
        checklistSubmenu.addItem(makeActionItem("Uncheck All", #selector(ctxUncheckAll)))
        checklistSubmenu.addItem(makeActionItem("Delete Checked Items", #selector(ctxDeleteChecked)))
        checklistSubmenu.addItem(NSMenuItem.separator())
        let sendSubItem = makeActionItem("Send to Reminders & Board", #selector(ctxSendChecklistToReminders(_:)))
        sendSubItem.representedObject = checklistIdx
        checklistSubmenu.addItem(sendSubItem)
        checklistItem.submenu = checklistSubmenu
        customItems.append(checklistItem)

        // 5. Insert Submenu
        let insertItem = NSMenuItem(title: "Insert", action: nil, keyEquivalent: "")
        let insertSubmenu = NSMenu(title: "Insert")
        insertSubmenu.addItem(makeActionItem("Table", #selector(ctxInsertTable)))
        insertSubmenu.addItem(makeActionItem("Sketch", #selector(ctxInsertSketch)))
        insertSubmenu.addItem(makeActionItem("Audio Recording", #selector(ctxInsertAudio)))
        insertSubmenu.addItem(makeActionItem("Attachment…", #selector(ctxInsertAttachment)))
        insertSubmenu.addItem(makeActionItem("Divider", #selector(ctxInsertDivider)))
        insertSubmenu.addItem(makeActionItem("Add Link…", #selector(ctxAddLink)))
        insertSubmenu.addItem(NSMenuItem.separator())
        insertSubmenu.addItem(makeActionItem("Database", #selector(ctxInsertDatabase)))
        insertSubmenu.addItem(makeActionItem("Kanban Board", #selector(ctxInsertBoard)))
        insertSubmenu.addItem(makeActionItem("Reminders List", #selector(ctxInsertReminders)))
        insertItem.submenu = insertSubmenu
        customItems.append(insertItem)

        customItems.append(NSMenuItem.separator())

        for (offset, item) in customItems.enumerated() {
            baseMenu.insertItem(item, at: offset)
        }

        return baseMenu
    }

    /// Renders a crisp circular swatch `NSImage` with a subtle hairline border for color menu items.
    public static func makeColorSwatchImage(color: NSColor, size: CGFloat = 12) -> NSImage {
        let imageSize = NSSize(width: size, height: size)
        let image = NSImage(size: imageSize, flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1.0, dy: 1.0)
            let circle = NSBezierPath(ovalIn: insetRect)
            color.setFill()
            circle.fill()

            NSColor.black.withAlphaComponent(0.18).setStroke()
            circle.lineWidth = 0.75
            circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Renders a circular swatch `NSImage` from a hex color string.
    public static func makeColorSwatchImage(hex: String, size: CGFloat = 12) -> NSImage {
        let color = RichNoteConverter.nsColor(fromHex: hex) ?? .labelColor
        return makeColorSwatchImage(color: color, size: size)
    }

    private func contextualChecklistParagraphIndex(for event: NSEvent) -> Int? {
        let paragraphs = currentParagraphs()
        if let window, event.window === window {
            let point = convert(event.locationInWindow, from: nil)
            if bounds.contains(point), let storage = textStorage, storage.length > 0 {
                let charIdx = characterIndexForInsertion(at: point)
                let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: typingAttributes)
                if let hit = infos.first(where: { charIdx >= $0.fullRange.location && charIdx <= NSMaxRange($0.contentRange) }),
                   paragraphs.indices.contains(hit.index),
                   paragraphs[hit.index].style == .checklist {
                    return hit.index
                }
            }
        }
        let selected = selectedParagraphIndices()
        if let match = selected.first(where: { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }) {
            return match
        }
        if let anchor = selected.first {
            for candidate in [anchor - 1, anchor + 1] where paragraphs.indices.contains(candidate) {
                if paragraphs[candidate].style == .checklist {
                    return candidate
                }
            }
        }
        return nil
    }

    private func makeActionItem(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func ctxClearTextColor() { applyCommand(.setTextColor(nil)) }
    @objc private func ctxApplyPresetTextColor(_ sender: NSMenuItem) {
        applyCommand(.setTextColor(sender.representedObject as? String))
    }
    @objc private func ctxOpenCustomColorPanel() { applyCommand(.showCustomColorPanel) }
    @objc private func ctxApplyHighlight(_ sender: NSMenuItem) {
        let color = (sender.representedObject as? String).flatMap(HighlightColor.init(rawValue:))
        applyCommand(.highlight(color))
    }
    @objc private func ctxRemoveHighlight() { applyCommand(.highlight(nil)) }
    @objc private func ctxSendChecklistToReminders(_ sender: Any?) {
        let preferredIdx = (sender as? NSMenuItem)?.representedObject as? Int
        sendChecklistToReminders(preferredParagraphIndex: preferredIdx)
    }
    @objc private func ctxInsertTable() { applyCommand(.insertTable) }
    @objc private func ctxInsertSketch() { applyCommand(.insertSketch) }
    @objc private func ctxInsertAudio() { applyCommand(.insertAudio) }
    @objc private func ctxInsertAttachment() { applyCommand(.insertAttachment) }
    @objc private func ctxInsertDivider() { applyCommand(.insertDivider) }
    @objc private func ctxInsertDatabase() { applyCommand(.insertDatabase(nil)) }
    @objc private func ctxInsertBoard() { applyCommand(.insertDatabase(.board)) }
    @objc private func ctxInsertReminders() { applyCommand(.insertDatabase(.reminders)) }
    @objc private func ctxAddLink() { onOpenAddLinkRequested?() }
    @objc private func ctxToggleChecklist() { applyCommand(.toggleChecklist) }
    @objc private func ctxCheckAll() { applyCommand(.checkAll) }
    @objc private func ctxUncheckAll() { applyCommand(.uncheckAll) }
    @objc private func ctxDeleteChecked() { applyCommand(.deleteChecked) }

    // MARK: - Private Utilities

    private func activeParagraphInfo() -> ParagraphLayoutInfo? {
        guard let storage = textStorage else { return nil }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: typingAttributes)
        let loc = selectedRange().location
        return infos.first(where: { loc >= $0.fullRange.location && loc <= NSMaxRange($0.contentRange) }) ?? infos.last
    }

    private func selectedParagraphIndices() -> [Int] {
        guard let storage = textStorage else { return [0] }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: typingAttributes)
        let sel = selectedRange()
        if sel.length == 0 {
            if let info = infos.first(where: { sel.location >= $0.fullRange.location && sel.location <= NSMaxRange($0.contentRange) }) {
                return [info.index]
            }
            return [max(0, infos.count - 1)]
        }
        let selEnd = NSMaxRange(sel)
        var result: [Int] = []
        for info in infos {
            let pStart = info.fullRange.location
            let pEnd = max(NSMaxRange(info.contentRange), pStart)
            if sel.location <= pEnd && selEnd >= pStart {
                result.append(info.index)
            }
        }
        return result.isEmpty ? [max(0, infos.count - 1)] : result
    }

    private func redecorateActiveParagraph() {
        guard let storage = textStorage, let info = activeParagraphInfo(), info.contentRange.length > 0 else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        RichNoteConverter.applyLiveInlineDecorations(to: storage, range: info.contentRange, settings: settings)
        storage.endEditing()
        isUpdatingInternally = false
    }

    private func redecorateParagraph(at location: Int) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage)
        guard let info = infos.first(where: { location >= $0.contentRange.location && location <= NSMaxRange($0.contentRange) }),
              info.contentRange.length > 0 else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        RichNoteConverter.applyLiveInlineDecorations(to: storage, range: info.contentRange, settings: settings)
        storage.endEditing()
        isUpdatingInternally = false
    }

    private func resetInlineTypingAttributes(matching info: ParagraphLayoutInfo) {
        typingAttributes = RichNoteConverter.baseAttributes(
            for: info.style,
            settings: settings,
            paragraphId: info.id,
            isChecked: info.isChecked,
            indentLevel: info.indentLevel,
            isCollapsed: info.isCollapsed,
            codeLanguage: info.codeLanguage,
            alignment: info.alignment
        )
    }

    private func extractRunForFormatting(from attrs: [NSAttributedString.Key: Any]) -> TextRun {
        TextRun(
            text: "",
            isBold: (attrs[.aexusRunIsBold] as? Bool) ?? false,
            isItalic: (attrs[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (attrs[.aexusRunIsUnderline] as? Bool) ?? false,
            isStrikethrough: (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (attrs[.aexusInlineCode] as? Bool) ?? false,
            highlight: (attrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            textColorHex: attrs[.aexusTextColorHex] as? String,
            fontSizeDelta: CGFloat((attrs[.aexusFontSizeDelta] as? Double) ?? 0),
            link: (attrs[.aexusNoteLink] as? String).flatMap(RichNoteConverter.decodeInlineLink),
            tagName: attrs[.aexusTagName] as? String,
            mathResult: attrs[.aexusMathResult] as? String
        )
    }

    private func emitDocumentChange() {
        let updated = currentParagraphs()
        onParagraphsChange?(updated)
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
    let onSendChecklistToReminders: ((UUID, String, Bool) -> Void)?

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

    func updateNSView(_ textView: AppleNotesTextView, context: Context) {
        context.coordinator.parent = self
        let noteChanged = context.coordinator.lastSyncedNoteId != noteId

        Self.syncSegmentRegistration(for: textView, newSegmentId: segmentId, in: registry)
        textView.noteId = noteId
        textView.attachmentStore = attachmentStore
        textView.availableNotes = availableNotes
        textView.isEditable = !isReadOnly
        textView.isSmartTriggerActive = isSmartTriggerActive
        textView.siblingLinesBefore = siblingLinesBefore
        textView.siblingLinesAfter = siblingLinesAfter

        wireCallbacks(on: textView, coordinator: context.coordinator)

        let settingsChanged = context.coordinator.lastSyncedSettings != settings
        let contentChanged = context.coordinator.lastSyncedParagraphs != paragraphs

        if noteChanged {
            textView.resetForReusedNote()
        }

        if noteChanged || settingsChanged || contentChanged {
            context.coordinator.lastSyncedNoteId = noteId
            context.coordinator.lastSyncedSettings = settings
            context.coordinator.lastSyncedParagraphs = paragraphs
            textView.loadParagraphs(paragraphs, settings: settings, resetSelection: noteChanged)
            if noteChanged {
                textView.undoManager?.removeAllActions()
            }
        }
    }

    static func dismantleNSView(_ textView: AppleNotesTextView, coordinator: Coordinator) {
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
        textView.onSendChecklistToReminders = nil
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
        textView.onSendChecklistToReminders = { [weak coordinator] itemId, lineText, isChecked in
            coordinator?.parent.onSendChecklistToReminders?(itemId, lineText, isChecked)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AppleNotesTextViewRepresentable
        var lastSyncedParagraphs: [RichParagraph] = []
        var lastSyncedSettings: AppSettings = AppSettings()
        var lastSyncedNoteId: UUID = UUID()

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
