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
    case taskCategory(query: String)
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

/// Stateless parser for Apple Notes-style Markdown smart input (block prefixes, inline formatting, & inline LaTeX).
public enum MarkdownSmartInput {
    private static let numberedPrefixRegex = try? NSRegularExpression(pattern: #"^\d+\.$"#)
    private static let boldRegex = try? NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*$"#)
    private static let boldUnderscoreRegex = try? NSRegularExpression(pattern: #"__([^_\n]+)__$"#)
    private static let strikeRegex = try? NSRegularExpression(pattern: #"~~([^~\n]+)~~$"#)
    private static let highlightRegex = try? NSRegularExpression(pattern: #"==([^=\n]+)==$"#)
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
        case "###", "####", "#####", "######":
            return MarkdownParagraphMatch(style: .subheading, isChecked: false, codeLanguage: nil)
        case "-", "*", "+":
            return MarkdownParagraphMatch(style: .bulletList, isChecked: false, codeLanguage: nil)
        case "--":
            return MarkdownParagraphMatch(style: .dashedList, isChecked: false, codeLanguage: nil)
        case "[]", "[ ]", "- []", "- [ ]":
            return MarkdownParagraphMatch(style: .checklist, isChecked: false, codeLanguage: nil)
        case "[x]", "[X]", "- [x]", "- [X]":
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

    /// Detects and converts trailing `**bold**`, `__bold__`, `*italic*`, `` `code` ``, `~~strike~~`, or `==highlight==`
    /// ending at `caretLocation`. Returns the new caret UTF-16 offset if a conversion occurred, or `nil` otherwise.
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

        enum InlineKind { case bold, italic, code, strike, highlight }
        let candidates: [(NSRegularExpression?, InlineKind)] = [
            (boldRegex, .bold),
            (boldUnderscoreRegex, .bold),
            (strikeRegex, .strike),
            (highlightRegex, .highlight),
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
            case .highlight: run.highlight = .orange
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

    /// Detects and renders trailing inline LaTeX (`$...$` or `\(...\)`) ending at `caretLocation`,
    /// replacing the source delimiter span with a crisp baseline-aligned `LaTeXInlineAttachment`.
    /// Ignores display `$$`, escaped `\$`, and currency amounts such as `$100 and $200`.
    @discardableResult
    public static func applyInlineLaTeX(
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

        if paragraphRange.length > 0 {
            let styleRaw = textStorage.attribute(.aexusParagraphStyle, at: paragraphRange.location, effectiveRange: nil) as? String
            if styleRaw == ParagraphStyle.monostyled.rawValue {
                return nil
            }
        }

        let scanRange = NSRange(location: paragraphRange.location, length: caretLocation - paragraphRange.location)
        let nsText = textStorage.string as NSString
        let prefix = nsText.substring(with: scanRange)

        var fullMatchRange: NSRange?
        var expression: String?

        // Pattern A: `\(...\)`
        if prefix.hasSuffix(#"\)"#), prefix.count >= 5 {
            let searchArea = String(prefix.dropLast(2))
            if let openRange = searchArea.range(of: #"\("#, options: .backwards) {
                let candidate = String(searchArea[openRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && !candidate.contains("\n") {
                    let utf16PrefixLen = (String(searchArea[..<openRange.lowerBound]) as NSString).length
                    let matchLoc = paragraphRange.location + utf16PrefixLen
                    fullMatchRange = NSRange(location: matchLoc, length: caretLocation - matchLoc)
                    expression = candidate
                }
            }
        }

        // Pattern B: `$...$` (strict Pandoc/KaTeX rule: no space right after opening `$` or right before closing `$`)
        if fullMatchRange == nil, prefix.hasSuffix("$"), !prefix.hasSuffix("\\$"), !prefix.hasSuffix("$$") {
            let bodyBeforeClose = String(prefix.dropLast())
            guard let lastChar = bodyBeforeClose.last, !lastChar.isWhitespace else { return nil }

            // Walk backward to find an unescaped single `$`
            var idx = bodyBeforeClose.endIndex
            while idx > bodyBeforeClose.startIndex {
                idx = bodyBeforeClose.index(before: idx)
                if bodyBeforeClose[idx] == "$" {
                    // Reject escaped `\$` or `$$`
                    let prevChar: Character? = idx > bodyBeforeClose.startIndex ? bodyBeforeClose[bodyBeforeClose.index(before: idx)] : nil
                    if prevChar == "\\" || prevChar == "$" {
                        return nil
                    }
                    let nextIdx = bodyBeforeClose.index(after: idx)
                    guard nextIdx < bodyBeforeClose.endIndex else { return nil }
                    if bodyBeforeClose[nextIdx].isWhitespace {
                        return nil
                    }
                    let expr = String(bodyBeforeClose[nextIdx...])
                    if !expr.isEmpty && !expr.contains("\n") && !expr.contains("\u{FFFC}") {
                        let utf16Offset = (String(bodyBeforeClose[..<idx]) as NSString).length
                        let matchLoc = paragraphRange.location + utf16Offset
                        fullMatchRange = NSRange(location: matchLoc, length: caretLocation - matchLoc)
                        expression = expr
                    }
                    break
                }
            }
        }

        guard let matchRange = fullMatchRange, let expr = expression, !expr.isEmpty else {
            return nil
        }

        let baseAttrs = textStorage.attributes(at: matchRange.location, effectiveRange: nil)
        let styleRaw = baseAttrs[.aexusParagraphStyle] as? String
        let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let latexAttr = RichNoteConverter.makeInlineLaTeXAttributedString(
            expression: expr,
            paragraphStyle: style,
            paragraphBase: baseAttrs,
            settings: settings
        )

        textStorage.beginEditing()
        textStorage.replaceCharacters(in: matchRange, with: latexAttr)
        textStorage.endEditing()

        return matchRange.location + latexAttr.length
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
    public var taskCategories: [TaskCategory] = [] {
        didSet {
            taskCategoryById = Dictionary(uniqueKeysWithValues: taskCategories.map { ($0.id, $0) })
            needsDisplay = true
        }
    }
    private var taskCategoryById: [UUID: TaskCategory] = [:]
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
    public var onRequestTaskInspector: ((UUID, NSRect) -> Void)?
    public var onPasteParsedDocument: ((NoteDocument) -> Void)?
    public var onInsertLaTeXBlockRequested: ((String) -> Void)?

    // MARK: Task Chip Hit-Testing Types
    public enum TaskChipKind: Equatable, Sendable {
        case category
        case dueDate
        case priority
        case flag
        case inspectorTrigger
    }

    public struct TaskChipHitRect: Equatable, Sendable {
        public let paragraphId: UUID
        public let kind: TaskChipKind
        public let rect: NSRect
    }

    // MARK: Internal State
    public private(set) var hiddenCharacterRanges: [NSRange] = []
    public private(set) var taskChipHitRects: [TaskChipHitRect] = []
    internal private(set) var hoveredChecklistParagraphId: UUID?
    private var highlightedParagraphId: UUID?
    private var highlightFadeTimer: Timer?
    internal private(set) var lastReportedHeight: CGFloat = 0
    private var lastLayoutWidth: CGFloat = 0
    private var isUpdatingInternally: Bool = false
    private var isInitializingColorPanel: Bool = false
    private var isCoalescingColorPanelDrag: Bool = false
    private var colorPanelDragSelectionRange: NSRange?
    private var lastColorPanelDragTimestamp: TimeInterval = 0
    internal private(set) var hoveredChevronParagraphIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    /// Remembers the intended attributes of a trailing empty paragraph (when text ends with `\n`)
    /// so navigating up and back down with arrow keys never mutates a trailing `.body` line into `.title`.
    private var trailingEmptyParagraphAttributes: [NSAttributedString.Key: Any]?
    /// Dedicated per-editor `UndoManager` so Undo/Redo (`⌘Z`, `⇧⌘Z`, `⌘Y`) ALWAYS works inside SwiftUI
    /// `WindowGroup` windows even when no `NSDocument` or SwiftUI `@Environment(\.undoManager)` is wired.
    private let dedicatedUndoManager = UndoManager()

    public override var undoManager: UndoManager? {
        if let custom = delegate?.undoManager?(for: self) {
            return custom
        }
        return dedicatedUndoManager
    }

    @objc public func undo(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), let um = undoManager, um.canUndo else { return }
        um.undo()
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    @objc public func redo(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), let um = undoManager, um.canRedo else { return }
        um.redo()
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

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

        clipsToBounds = true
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

        // SwiftUI owns the view's frame height via `sizeThatFits` + `intrinsicContentSize`;
        // keeping `isVerticallyResizable = false` prevents AppKit from spontaneously resizing
        // `frame.height` behind SwiftUI's back and painting over sibling segments below.
        isVerticallyResizable = false
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        minSize = NSSize(width: 0, height: 36)

        textContainerInset = NSSize(width: 22, height: 8)
        textContainer?.lineFragmentPadding = 4
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false

        insertionPointColor = RichNoteConverter.accentNSColor(from: settings)
        linkTextAttributes = [
            .foregroundColor: RichNoteConverter.accentNSColor(from: settings),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        registerForDraggedTypes([
            .fileURL,
            .URL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("org.webmproject.webp"),
            NSPasteboard.PasteboardType("com.compuserve.gif")
        ])
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshInlineLaTeXAttachmentsForCurrentAppearance()
    }

    private func refreshInlineLaTeXAttachmentsForCurrentAppearance() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var replacements: [(NSRange, LaTeXInlineAttachment)] = []
        storage.enumerateAttribute(.aexusLatexExpression, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let expr = value as? String, !expr.isEmpty else { return }
            let styleRaw = storage.attribute(.aexusParagraphStyle, at: range.location, effectiveRange: nil) as? String
            let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let fontSize = max(9.5, RichNoteConverter.baseFont(for: style, settings: settings).pointSize * 1.08)
            let updated = LaTeXInlineAttachment(expression: expr, fontSize: fontSize, isDark: isDark)
            replacements.append((range, updated))
        }
        guard !replacements.isEmpty else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        for (range, attachment) in replacements {
            storage.addAttribute(.attachment, value: attachment, range: range)
        }
        storage.endEditing()
        isUpdatingInternally = false
        needsDisplay = true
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
        if bounds.origin != .zero {
            setBoundsOrigin(.zero)
        }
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

    public override func scrollRangeToVisible(_ range: NSRange) {
        super.scrollRangeToVisible(range)
        if bounds.origin != .zero {
            setBoundsOrigin(.zero)
        }
        // Propagate caret/find scrolling to the hosting SwiftUI ScrollView's NSScrollView
        guard let enclosing = enclosingScrollView,
              let docView = enclosing.documentView,
              let layoutManager,
              let textContainer,
              let storage = textStorage else { return }
        layoutManager.ensureLayout(for: textContainer)
        var targetRect: NSRect = .zero
        if storage.length == 0 || (range.location >= storage.length && storage.string.hasSuffix("\n")) {
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 {
                targetRect = extra.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            }
        } else {
            let safeLoc = max(0, min(range.location, storage.length - 1))
            let safeLen = max(1, min(max(1, range.length), storage.length - safeLoc))
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: NSRange(location: safeLoc, length: safeLen),
                actualCharacterRange: nil
            )
            if glyphRange.length > 0 {
                targetRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                    .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            }
        }
        if targetRect.height > 0 {
            let padded = targetRect.insetBy(dx: 0, dy: -24)
            let rectInDoc = convert(padded, to: docView)
            docView.scrollToVisible(rectInDoc)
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
        trailingEmptyParagraphAttributes = nil
        lastReportedHeight = 0
        hiddenCharacterRanges = []
        if bounds.origin != .zero {
            setBoundsOrigin(.zero)
        }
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

        if let tc = textContainer, bounds.width > 120 {
            let targetWidth = max(120, bounds.width - textContainerInset.width * 2)
            if abs(tc.containerSize.width - targetWidth) > 0.5 {
                tc.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
            }
        }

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

        syncTrailingEmptyParagraphAttributes(from: paragraphs)

        // Sync typingAttributes to the paragraph AT THE CURRENT CARET (never blindly to paragraphs.last!)
        if paragraphs.isEmpty {
            typingAttributes = RichNoteConverter.baseAttributes(for: settings.newNoteStartsWith, settings: settings)
        } else {
            let activeIdx = min(max(0, currentParagraphIndex()), paragraphs.count - 1)
            let activePara = paragraphs[activeIdx]
            typingAttributes = RichNoteConverter.baseAttributes(
                for: activePara.style,
                settings: settings,
                paragraphId: activePara.id,
                isChecked: activePara.isChecked,
                indentLevel: activePara.indentLevel,
                isCollapsed: activePara.isCollapsed,
                codeLanguage: activePara.codeLanguage,
                alignment: activePara.alignment
            )
        }

        if bounds.origin != .zero {
            setBoundsOrigin(.zero)
        }

        refreshFoldingState(notifyLayout: true)
        publishActiveFormattingState()
        needsDisplay = true
    }

    /// Canonical attributes for an empty trailing paragraph (either empty storage or storage ending in `\n`).
    private var effectiveTrailingParagraphAttributes: [NSAttributedString.Key: Any]? {
        if let trailingEmptyParagraphAttributes {
            return trailingEmptyParagraphAttributes
        }
        return typingAttributes.isEmpty ? nil : typingAttributes
    }

    /// Keeps `trailingEmptyParagraphAttributes` strictly synchronized with the last paragraph whenever
    /// storage is empty or ends with `\n`, eliminating stale ghost list markers (`| 7.`).
    private func syncTrailingEmptyParagraphAttributes(from paragraphs: [RichParagraph]) {
        guard let storage = textStorage else {
            trailingEmptyParagraphAttributes = nil
            return
        }
        if (storage.length == 0 || storage.string.hasSuffix("\n")),
           let lastParagraph = paragraphs.last,
           lastParagraph.plainText.isEmpty {
            trailingEmptyParagraphAttributes = RichNoteConverter.baseAttributes(
                for: lastParagraph.style,
                settings: settings,
                paragraphId: lastParagraph.id,
                isChecked: lastParagraph.isChecked,
                indentLevel: lastParagraph.indentLevel,
                isCollapsed: lastParagraph.isCollapsed,
                codeLanguage: lastParagraph.codeLanguage,
                alignment: lastParagraph.alignment,
                taskMeta: lastParagraph.style == .checklist ? lastParagraph.taskMeta : nil
            )
        } else {
            trailingEmptyParagraphAttributes = nil
        }
    }

    /// Synchronizes `trailingEmptyParagraphAttributes` after native AppKit direct edits (typing, backspace, delete).
    private func syncTrailingEmptyParagraphAttributesAfterDirectEdit() {
        guard let storage = textStorage else {
            trailingEmptyParagraphAttributes = nil
            return
        }
        if storage.length == 0 {
            if !typingAttributes.isEmpty {
                let rawStyle = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? settings.newNoteStartsWith
                let isHeadingStyle = (rawStyle == .title || rawStyle == .heading || rawStyle == .subheading)
                let style: ParagraphStyle = (isHeadingStyle && settings.newNoteStartsWith != rawStyle) ? settings.newNoteStartsWith : rawStyle
                let resetToDefault = (style != rawStyle)
                let isChecked = resetToDefault ? false : ((typingAttributes[.aexusIsChecked] as? Bool) ?? false)
                let indent = resetToDefault ? 0 : ((typingAttributes[.aexusIndentLevel] as? Int) ?? 0)
                let isCollapsed = resetToDefault ? false : ((typingAttributes[.aexusIsCollapsed] as? Bool) ?? false)
                let lang = resetToDefault ? nil : (typingAttributes[.aexusCodeLanguage] as? String)
                let align = (typingAttributes[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
                let pid = (typingAttributes[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
                let taskMeta: TaskMetadata? = (style == .checklist && !resetToDefault)
                    ? RichNoteConverter.decodeTaskMetadata(typingAttributes[.aexusTaskMetadataJSON] as? String)
                    : nil
                let base = RichNoteConverter.baseAttributes(
                    for: style,
                    settings: settings,
                    paragraphId: pid,
                    isChecked: isChecked,
                    indentLevel: indent,
                    isCollapsed: isCollapsed,
                    codeLanguage: lang,
                    alignment: align,
                    taskMeta: taskMeta
                )
                trailingEmptyParagraphAttributes = base
                if resetToDefault {
                    typingAttributes = base
                }
            } else {
                trailingEmptyParagraphAttributes = nil
            }
            return
        }

        if !storage.string.hasSuffix("\n") {
            trailingEmptyParagraphAttributes = nil
            return
        }

        // Storage ends with `\n` (there is a trailing empty paragraph).
        // If caret is currently at the trailing empty line, guard against AppKit snapping `typingAttributes`
        // to the preceding `\n`'s attributes (e.g. `.title` / `.heading` / `.subheading` after ⌘Z undo,
        // Chinese IME Esc/backspace cancel, ⌥⌫, Fn+Delete, or ^K)!
        let sel = selectedRange()
        if sel.length == 0 && sel.location == storage.length && !typingAttributes.isEmpty {
            let prevAttrs = storage.attributes(at: storage.length - 1, effectiveRange: nil)
            let prevId = prevAttrs[.aexusParagraphId] as? String
            let typingId = typingAttributes[.aexusParagraphId] as? String
            let appKitSnappedFromPrevNewline = (prevId != nil && typingId == prevId)

            if appKitSnappedFromPrevNewline {
                if let existingTrailing = trailingEmptyParagraphAttributes {
                    // Preserve the trailing empty line's known intended style (e.g. `.body` after IME cancel)
                    typingAttributes = existingTrailing
                    return
                }
                let prevStyle = (prevAttrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
                let safeStyle: ParagraphStyle = (prevStyle == .title || prevStyle == .heading || prevStyle == .subheading) ? .body : prevStyle
                let safeBase = RichNoteConverter.baseAttributes(
                    for: safeStyle,
                    settings: settings,
                    paragraphId: UUID(),
                    isChecked: false,
                    indentLevel: safeStyle == .body ? 0 : ((prevAttrs[.aexusIndentLevel] as? Int) ?? 0),
                    isCollapsed: false,
                    codeLanguage: safeStyle == .monostyled ? (prevAttrs[.aexusCodeLanguage] as? String) : nil,
                    alignment: (prevAttrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
                )
                trailingEmptyParagraphAttributes = safeBase
                typingAttributes = safeBase
                return
            }

            let pid = typingId.flatMap(UUID.init(uuidString:)) ?? UUID()
            let style = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (typingAttributes[.aexusIsChecked] as? Bool) ?? false
            let indent = (typingAttributes[.aexusIndentLevel] as? Int) ?? 0
            let isCollapsed = (typingAttributes[.aexusIsCollapsed] as? Bool) ?? false
            let lang = typingAttributes[.aexusCodeLanguage] as? String
            let align = (typingAttributes[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
            trailingEmptyParagraphAttributes = RichNoteConverter.baseAttributes(
                for: style,
                settings: settings,
                paragraphId: pid,
                isChecked: isChecked,
                indentLevel: indent,
                isCollapsed: isCollapsed,
                codeLanguage: lang,
                alignment: align
            )
        }
    }

    public func currentParagraphs() -> [RichParagraph] {
        guard let storage = textStorage else {
            return [RichParagraph(style: .body, runs: [TextRun(text: "")])]
        }
        return RichNoteConverter.toParagraphs(
            from: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
    }

    public func currentParagraphIndex() -> Int {
        guard let storage = textStorage else { return 0 }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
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
        let used = layoutManager.usedRect(for: textContainer)
        var bottomY = used.maxY
        if layoutManager.extraLineFragmentRect.height > 0 {
            bottomY = max(bottomY, layoutManager.extraLineFragmentRect.maxY)
        }
        let isEmpty = (textStorage?.length ?? 0) == 0
        let fallbackStyle: ParagraphStyle = isEmpty ? settings.newNoteStartsWith : .body
        let minFontH = RichNoteConverter.baseFont(for: fallbackStyle, settings: settings).pointSize * 1.35
        let minHeight = max(38, ceil(minFontH + textContainerInset.height * 2 + 2))
        return max(minHeight, ceil(bottomY + textContainerInset.height * 2 + 2))
    }

    public func recalculateIntrinsicHeight() {
        let newHeight = computeContentHeight()
        if superview == nil && abs(frame.height - newHeight) > 0.5 {
            setFrameSize(NSSize(width: frame.width, height: newHeight))
        }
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
        var meta = paragraphs[paragraphIndex].taskMeta ?? TaskMetadata()
        meta.completedAt = newChecked ? Date() : nil
        paragraphs[paragraphIndex].taskMeta = meta

        if settings.sortCheckedItemsToBottom {
            paragraphs = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: paragraphIndex)
        }

        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: "Toggle Checklist")
        emitDocumentChange()
        onChecklistToggled?(itemId, newChecked)
        return newChecked
    }

    public func setChecklistCheckedState(allChecked: Bool) {
        var paragraphs = currentParagraphs()
        let activeIdx = currentParagraphIndex()
        let targetIndices = checklistGroupIndices(in: paragraphs, around: activeIdx)
        guard !targetIndices.isEmpty else { return }

        let now = Date()
        var changedItems: [(UUID, Bool)] = []
        for i in targetIndices {
            if paragraphs[i].isChecked != allChecked {
                paragraphs[i].isChecked = allChecked
                var meta = paragraphs[i].taskMeta ?? TaskMetadata()
                meta.completedAt = allChecked ? now : nil
                paragraphs[i].taskMeta = meta
                changedItems.append((paragraphs[i].id, allChecked))
            }
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: allChecked ? "Check All" : "Uncheck All")
        emitDocumentChange()
        for (itemId, checked) in changedItems {
            onChecklistToggled?(itemId, checked)
        }
    }

    /// Updates `TaskMetadata` for a checklist paragraph in a single undoable transaction on the editor's undo stack.
    public func updateTaskMetadata(for paragraphId: UUID, mutate: (inout TaskMetadata) -> Void) {
        guard textStorage != nil else { return }
        var paragraphs = currentParagraphs()
        guard let idx = paragraphs.firstIndex(where: { $0.id == paragraphId && $0.style == .checklist }) else {
            return
        }
        var meta = paragraphs[idx].taskMeta ?? TaskMetadata()
        mutate(&meta)
        guard paragraphs[idx].taskMeta != meta else { return }
        paragraphs[idx].taskMeta = meta
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: "Update Task")
        emitDocumentChange()
    }

    /// Opens the in-page task inspector popover anchored to the targeted (or active) checklist paragraph.
    public func openTaskInspectorForActiveChecklist(preferredParagraphIndex: Int? = nil) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        let targetInfo: ParagraphLayoutInfo?
        if let preferred = preferredParagraphIndex,
           infos.indices.contains(preferred),
           infos[preferred].style == .checklist {
            targetInfo = infos[preferred]
        } else {
            let selected = selectedParagraphIndices()
            if let matchIdx = selected.first(where: { infos.indices.contains($0) && infos[$0].style == .checklist }) {
                targetInfo = infos[matchIdx]
            } else if let anchor = preferredParagraphIndex ?? selected.first {
                targetInfo = [anchor - 1, anchor + 1]
                    .first(where: { infos.indices.contains($0) && infos[$0].style == .checklist })
                    .map { infos[$0] }
            } else {
                targetInfo = nil
            }
        }

        guard let info = targetInfo else { return }
        if let chipHit = taskChipHitRects.first(where: { $0.paragraphId == info.id }) {
            onRequestTaskInspector?(info.id, chipHit.rect)
            return
        }
        let anchorRect: NSRect
        if let line = firstLineMetrics(for: info) {
            let rightX = textContainerOrigin.x + (textContainer?.containerSize.width ?? bounds.width) - 26
            anchorRect = NSRect(x: max(textContainerOrigin.x, rightX), y: line.capMidY - 9, width: 22, height: 18)
        } else {
            anchorRect = NSRect(x: bounds.midX, y: bounds.midY, width: 22, height: 18)
        }
        onRequestTaskInspector?(info.id, anchorRect)
    }

    /// Scrolls a paragraph into view and briefly flashes a subtle accent highlight.
    public func scrollToParagraph(_ paragraphId: UUID) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard let info = infos.first(where: { $0.id == paragraphId }) else { return }
        let loc = min(info.contentRange.location, storage.length)
        setSelectedRange(NSRange(location: loc, length: 0))
        scrollRangeToVisible(info.fullRange.length > 0 ? info.fullRange : NSRange(location: loc, length: 0))
        highlightedParagraphId = paragraphId
        needsDisplay = true

        highlightFadeTimer?.invalidate()
        highlightFadeTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.highlightedParagraphId == paragraphId {
                    self.highlightedParagraphId = nil
                    self.needsDisplay = true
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
        replaceStorageWithParagraphs(finalParagraphs, preservingSelection: false, registerUndo: true, actionName: "Delete Checked Items")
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
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard !infos.isEmpty else { return }

        let origin = textContainerOrigin
        let accent = RichNoteConverter.accentNSColor(from: settings)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let metrics = RichNoteConverter.gutterMetrics(for: settings)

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
                    let vPad = max(4, (6.0 * metrics.scale).rounded())
                    let padded = NSRect(
                        x: origin.x + 2,
                        y: cardRect.minY - vPad,
                        width: max(40, bounds.width - origin.x * 2 - 4),
                        height: cardRect.height + vPad * 2
                    )
                    if padded.intersects(rect) {
                        let radius = max(6, (8.0 * min(1.3, metrics.scale)).rounded())
                        let path = NSBezierPath(roundedRect: padded, xRadius: radius, yRadius: radius)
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
                            let badgeFontSize = max(8.5, (9.5 * min(1.4, metrics.scale)).rounded())
                            let badgeAttrs: [NSAttributedString.Key: Any] = [
                                .font: NSFont.systemFont(ofSize: badgeFontSize, weight: .semibold),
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
                    let indentX = origin.x + CGFloat(info.indentLevel) * metrics.indentStep
                    let barWidth = max(2.5, (3.0 * min(1.5, metrics.scale)).rounded())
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
                            width: barWidth,
                            height: max(12, quoteRect.height - 2)
                        )
                        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2)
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

    // MARK: - Crisp Glyph-Tight Caret Drawing (Zero Overlap Across Lines)

    /// Computes a crisp insertion point rect tightly aligned to the active font's ascender/descender
    /// so `lineHeightMultiple` and `paragraphSpacing` never cause the caret to poke into or cover lines above/below.
    public func tightCaretRect(forProposedRect rect: NSRect) -> NSRect {
        let sel = selectedRange()
        let activeFont: NSFont
        let pStyle: NSParagraphStyle?
        if let storage = textStorage, storage.length > 0 {
            let sampleIdx = min(sel.location, storage.length - 1)
            if sel.location == storage.length && storage.string.hasSuffix("\n") {
                let trailingAttrs = effectiveTrailingParagraphAttributes
                activeFont = (trailingAttrs?[.font] as? NSFont)
                    ?? (typingAttributes[.font] as? NSFont)
                    ?? (storage.attribute(.font, at: sampleIdx, effectiveRange: nil) as? NSFont)
                    ?? RichNoteConverter.baseFont(for: .body, settings: settings)
                // TextKit 1 sizes extraLineFragmentRect using the trailing `\n`'s paragraphStyle
                pStyle = (storage.attribute(.paragraphStyle, at: sampleIdx, effectiveRange: nil) as? NSParagraphStyle)
                    ?? (trailingAttrs?[.paragraphStyle] as? NSParagraphStyle)
                    ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            } else {
                activeFont = (storage.attribute(.font, at: sampleIdx, effectiveRange: nil) as? NSFont)
                    ?? (typingAttributes[.font] as? NSFont)
                    ?? RichNoteConverter.baseFont(for: .body, settings: settings)
                pStyle = (storage.attribute(.paragraphStyle, at: sampleIdx, effectiveRange: nil) as? NSParagraphStyle)
                    ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            }
        } else {
            let trailingAttrs = effectiveTrailingParagraphAttributes
            activeFont = (trailingAttrs?[.font] as? NSFont)
                ?? (typingAttributes[.font] as? NSFont)
                ?? RichNoteConverter.baseFont(for: settings.newNoteStartsWith, settings: settings)
            pStyle = (trailingAttrs?[.paragraphStyle] as? NSParagraphStyle)
                ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
        }

        let ascender = abs(activeFont.ascender)
        let descender = abs(activeFont.descender)
        let desiredHeight = min(rect.height, ceil(ascender + descender + 3.0))

        // Determine exact baseline inside the proposed line fragment rect
        var baselineY: CGFloat? = nil
        if let layoutManager, let storage = textStorage, storage.length > 0, sel.location < storage.length {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: sel.location)
            if glyphIndex < layoutManager.numberOfGlyphs {
                let loc = layoutManager.location(forGlyphAt: glyphIndex)
                if loc.y > 0 {
                    var eff = NSRange(location: 0, length: 0)
                    let frag = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &eff)
                    baselineY = textContainerOrigin.y + frag.minY + loc.y
                }
            }
        }

        let caretY: CGFloat
        if let baselineY {
            let rawTop = baselineY - ascender - 1.5
            caretY = max(rect.minY, min(rawTop, rect.maxY - desiredHeight))
        } else {
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            let spacingAfter = pStyle?.paragraphSpacing ?? 0
            let usableHeight = max(desiredHeight, rect.height - spacingBefore - spacingAfter)
            let centeredTop = rect.minY + spacingBefore + max(0, (usableHeight - desiredHeight) * 0.5)
            caretY = max(rect.minY, min(centeredTop, rect.maxY - desiredHeight))
        }

        let caretWidth = max(rect.width, min(2.2, 1.8 * max(1.0, settings.clampedZoomScale * 0.8)))
        return NSRect(x: rect.minX, y: floor(caretY), width: caretWidth, height: max(10, ceil(desiredHeight)))
    }

    public override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        let tight = tightCaretRect(forProposedRect: rect)
        super.drawInsertionPoint(in: tight, color: color, turnedOn: flag)
    }

    public override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        // Expand thin caret blink/move invalidation strips slightly so moving ↑/↓ never leaves
        // stray caret pixels or fails to erase our 2pt rounded caret cleanly.
        if rect.width <= 6.0 && rect.height > 0 {
            super.setNeedsDisplay(rect.insetBy(dx: -4.0, dy: -3.0), avoidAdditionalLayout: flag)
        } else {
            super.setNeedsDisplay(rect, avoidAdditionalLayout: flag)
        }
    }

    // MARK: - Custom Drawing: Foreground (Checkboxes, Chevrons, List Markers)

    private struct FirstLineMetrics {
        let lineRect: NSRect
        let baselineY: CGFloat
        let capMidY: CGFloat
        let font: NSFont
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard !infos.isEmpty else {
            taskChipHitRects = []
            return
        }

        let accent = RichNoteConverter.accentNSColor(from: settings)
        let origin = textContainerOrigin
        let metrics = RichNoteConverter.gutterMetrics(for: settings)
        let gutterPad = max(48, 48 * metrics.scale)
        var numberedCounters: [Int: Int] = [:]

        // Prune stale chip hit rects for paragraphs no longer present, and refresh rects for drawn checklist rows
        let validIds = Set(infos.map(\.id))
        var updatedChipHits = taskChipHitRects.filter { validIds.contains($0.paragraphId) }
        let activeCaretParagraphId = activeParagraphInfo()?.id

        for info in infos {
            if info.style != .numberedList {
                if info.style.isListStyle {
                    // Preserve outer numbered counters when a deeper sub-list (e.g. indented bullet) sits inside a numbered list
                    numberedCounters = numberedCounters.filter { $0.key < info.indentLevel }
                } else {
                    numberedCounters.removeAll()
                }
            }
            guard !isParagraphHidden(info), let line = firstLineMetrics(for: info) else { continue }
            guard line.lineRect.insetBy(dx: -gutterPad, dy: -10).intersects(dirtyRect) else {
                if info.style == .numberedList {
                    let next = (numberedCounters[info.indentLevel] ?? 0) + 1
                    numberedCounters[info.indentLevel] = next
                    numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }
                }
                continue
            }

            // Draw transient highlight flash when scrolled to via `scrollToParagraph(_:)`
            if highlightedParagraphId == info.id {
                let flashRect = NSRect(
                    x: origin.x - 4,
                    y: line.lineRect.minY - 2,
                    width: (textContainer?.containerSize.width ?? bounds.width) + 8,
                    height: line.lineRect.height + 4
                )
                let flashPath = NSBezierPath(roundedRect: flashRect, xRadius: 6, yRadius: 6)
                accent.withAlphaComponent(0.14).setFill()
                flashPath.fill()
            }

            switch info.style {
            case .heading, .subheading:
                drawHeadingChevron(for: info, line: line, accent: accent, metrics: metrics)

            case .checklist:
                drawCheckbox(for: info, line: line, accent: accent, metrics: metrics)
                updatedChipHits.removeAll { $0.paragraphId == info.id }
                let rowHits = drawTaskChips(
                    for: info,
                    line: line,
                    accent: accent,
                    showInspectorTrigger: isEditable && (hoveredChecklistParagraphId == info.id || activeCaretParagraphId == info.id)
                )
                updatedChipHits.append(contentsOf: rowHits)

            case .bulletList:
                let bulletChar: String
                switch info.indentLevel % 3 {
                case 0: bulletChar = "•"
                case 1: bulletChar = "◦"
                default: bulletChar = "▪"
                }
                let scaledMarkerSize = max(9.0, line.font.pointSize)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaledMarkerSize, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = (bulletChar as NSString).size(withAttributes: attrs)
                let gutterLeft = origin.x + CGFloat(info.indentLevel) * metrics.indentStep
                let gutterRight = gutterLeft + metrics.bulletIndent - metrics.markerGap * 0.5
                let x = max(gutterLeft, gutterLeft + (gutterRight - gutterLeft - size.width) * 0.5)
                let y = line.capMidY - size.height * 0.5
                (bulletChar as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)

            case .dashedList:
                let dash = "–" as NSString
                let scaledMarkerSize = max(9.0, line.font.pointSize)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaledMarkerSize, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = dash.size(withAttributes: attrs)
                let gutterLeft = origin.x + CGFloat(info.indentLevel) * metrics.indentStep
                let gutterRight = gutterLeft + metrics.bulletIndent - metrics.markerGap * 0.5
                let x = max(gutterLeft, gutterLeft + (gutterRight - gutterLeft - size.width) * 0.5)
                let y = line.capMidY - size.height * 0.5
                dash.draw(at: NSPoint(x: x, y: y), withAttributes: attrs)

            case .numberedList:
                let nextNum = (numberedCounters[info.indentLevel] ?? 0) + 1
                numberedCounters[info.indentLevel] = nextNum
                numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }

                let label = "\(nextNum)." as NSString
                let scaledNumSize = max(8.5, line.font.pointSize * 0.96)
                let numFont = NSFont.monospacedDigitSystemFont(ofSize: scaledNumSize, weight: .regular)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: numFont,
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = label.size(withAttributes: attrs)
                let indentStart = origin.x + CGFloat(info.indentLevel) * metrics.indentStep
                let rightX = indentStart + metrics.numberedIndent - metrics.markerGap
                let drawX = max(origin.x - 16, rightX - size.width)
                let drawY = line.baselineY - numFont.ascender
                label.draw(at: NSPoint(x: drawX, y: drawY), withAttributes: attrs)

            default:
                break
            }
        }
        taskChipHitRects = updatedChipHits
    }

    private func checkboxRect(for info: ParagraphLayoutInfo, line: FirstLineMetrics, metrics: RichNoteConverter.ParagraphGutterMetrics) -> NSRect {
        let size = metrics.checkboxSize
        let x = textContainerOrigin.x + CGFloat(info.indentLevel) * metrics.indentStep + metrics.checklistLeading
        let y = line.capMidY - size * 0.5
        return NSRect(x: x, y: y, width: size, height: size)
    }

    private func chevronRect(for info: ParagraphLayoutInfo, line: FirstLineMetrics, metrics: RichNoteConverter.ParagraphGutterMetrics) -> NSRect {
        let size = max(12.0, min(18.0, (15.0 * metrics.scale).rounded()))
        let x = max(2, textContainerOrigin.x - size - 3)
        let y = line.capMidY - size * 0.5
        return NSRect(x: x, y: y, width: size, height: size)
    }

    private func drawCheckbox(for info: ParagraphLayoutInfo, line: FirstLineMetrics, accent: NSColor, metrics: RichNoteConverter.ParagraphGutterMetrics) {
        let rect = checkboxRect(for: info, line: line, metrics: metrics)
        let circle = NSBezierPath(ovalIn: rect)
        let meta = info.taskMeta
        let boundCategoryColor: NSColor? = meta?.categoryId
            .flatMap { taskCategoryById[$0] }
            .flatMap { RichNoteConverter.nsColor(fromHex: $0.colorHex) }

        if info.isChecked {
            (boundCategoryColor ?? accent).setFill()
            circle.fill()

            let s = rect.width / 16.0
            let check = NSBezierPath()
            check.move(to: NSPoint(x: rect.minX + 4.2 * s, y: rect.midY + 0.3 * s))
            check.line(to: NSPoint(x: rect.minX + 6.9 * s, y: rect.midY + 3.1 * s))
            check.line(to: NSPoint(x: rect.maxX - 3.8 * s, y: rect.minY + 4.8 * s))
            check.lineWidth = max(1.4, 1.85 * s)
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            let ringColor: NSColor
            switch meta?.priority ?? .none {
            case .high:
                ringColor = RichNoteConverter.nsColor(fromHex: "#FF3B30") ?? .systemRed
            case .medium:
                ringColor = RichNoteConverter.nsColor(fromHex: "#FF9500") ?? .systemOrange
            case .low:
                ringColor = RichNoteConverter.nsColor(fromHex: "#007AFF") ?? .systemBlue
            case .none:
                if let boundCategoryColor {
                    ringColor = boundCategoryColor.withAlphaComponent(0.75)
                } else {
                    ringColor = NSColor.secondaryLabelColor.withAlphaComponent(0.65)
                }
            }
            ringColor.setStroke()
            circle.lineWidth = max(1.2, 1.5 * (rect.width / 16.0))
            circle.stroke()
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private func formatTaskDueDate(_ date: Date, hasTime: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            if hasTime {
                let tf = DateFormatter()
                tf.dateStyle = .none
                tf.timeStyle = .short
                return "Today \(tf.string(from: date))"
            }
            return "Today"
        }
        if cal.isDateInTomorrow(date) {
            if hasTime {
                let tf = DateFormatter()
                tf.dateStyle = .none
                tf.timeStyle = .short
                return "Tomorrow \(tf.string(from: date))"
            }
            return "Tomorrow"
        }
        return hasTime
            ? Self.shortDateTimeFormatter.string(from: date)
            : Self.shortDateFormatter.string(from: date)
    }

    private func drawTaskChips(
        for info: ParagraphLayoutInfo,
        line: FirstLineMetrics,
        accent: NSColor,
        showInspectorTrigger: Bool
    ) -> [TaskChipHitRect] {
        let meta = info.taskMeta
        let hasChips = meta?.hasVisibleChips ?? false
        guard hasChips || showInspectorTrigger else { return [] }

        var hits: [TaskChipHitRect] = []
        let containerWidth = textContainer?.containerSize.width ?? bounds.width
        var cursorRightX = textContainerOrigin.x + containerWidth - 4
        let minLeftX = textContainerOrigin.x + 120
        let chipHeight: CGFloat = 18
        let chipY = line.capMidY - chipHeight * 0.5
        let chipRadius: CGFloat = 5
        let chipGap: CGFloat = 5
        let chipFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)

        // 1. Subtle `⋯` inspector trigger button (rightmost) when hovered or caret is on row
        if showInspectorTrigger {
            let btnWidth: CGFloat = 22
            let btnRect = NSRect(x: cursorRightX - btnWidth, y: chipY, width: btnWidth, height: chipHeight)
            if btnRect.minX >= minLeftX {
                let bgPath = NSBezierPath(roundedRect: btnRect, xRadius: chipRadius, yRadius: chipRadius)
                NSColor.quaternaryLabelColor.withAlphaComponent(0.35).setFill()
                bgPath.fill()
                let dots = "⋯" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = dots.size(withAttributes: attrs)
                dots.draw(
                    at: NSPoint(x: btnRect.midX - size.width * 0.5, y: btnRect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .inspectorTrigger, rect: btnRect))
                cursorRightX = btnRect.minX - chipGap
            }
        }

        guard let meta else { return hits }

        // 2. Flag chip (orange `🚩`)
        if meta.isFlagged {
            let flagText = "🚩" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: chipFont]
            let size = flagText.size(withAttributes: attrs)
            let width = max(22, ceil(size.width + 8))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let orange = NSColor.systemOrange
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                orange.withAlphaComponent(0.16).setFill()
                path.fill()
                flagText.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .flag, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 3. Priority badge (`!`, `!!`, `!!!`)
        if let symbol = meta.priority.badgeSymbol {
            let tint = RichNoteConverter.nsColor(fromHex: meta.priority.colorHex) ?? .systemBlue
            let label = symbol as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: tint
            ]
            let size = label.size(withAttributes: attrs)
            let width = max(20, ceil(size.width + 10))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                tint.withAlphaComponent(0.15).setFill()
                path.fill()
                label.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .priority, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 4. Due date chip (red tint if overdue & unchecked)
        if let dueDate = meta.dueDate {
            let now = Date()
            let isOverdue: Bool
            if info.isChecked {
                isOverdue = false
            } else if meta.hasTime {
                isOverdue = dueDate < now
            } else {
                isOverdue = Calendar.current.startOfDay(for: dueDate) < Calendar.current.startOfDay(for: now)
            }
            let tint: NSColor = isOverdue ? (RichNoteConverter.nsColor(fromHex: "#FF3B30") ?? .systemRed) : .secondaryLabelColor
            let text = formatTaskDueDate(dueDate, hasTime: meta.hasTime) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: chipFont,
                .foregroundColor: tint
            ]
            let size = text.size(withAttributes: attrs)
            let width = ceil(size.width + 12)
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                (isOverdue ? tint.withAlphaComponent(0.14) : NSColor.quaternaryLabelColor.withAlphaComponent(0.35)).setFill()
                path.fill()
                text.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .dueDate, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 5. Category chip (`[● Name]` in category color)
        if let catId = meta.categoryId, let category = taskCategoryById[catId] {
            let tint = RichNoteConverter.nsColor(fromHex: category.colorHex) ?? accent
            let nameStr = category.name as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: chipFont,
                .foregroundColor: tint
            ]
            let textSize = nameStr.size(withAttributes: attrs)
            let dotSize: CGFloat = 6
            let width = min(140, ceil(dotSize + 5 + textSize.width + 12))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                tint.withAlphaComponent(0.14).setFill()
                path.fill()

                let dotRect = NSRect(x: rect.minX + 6, y: rect.midY - dotSize * 0.5, width: dotSize, height: dotSize)
                tint.setFill()
                NSBezierPath(ovalIn: dotRect).fill()

                let maxTextWidth = rect.width - (dotSize + 15)
                let drawRect = NSRect(
                    x: dotRect.maxX + 4,
                    y: rect.midY - textSize.height * 0.5,
                    width: max(8, maxTextWidth),
                    height: textSize.height
                )
                nameStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .category, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        return hits
    }

    private func drawHeadingChevron(for info: ParagraphLayoutInfo, line: FirstLineMetrics, accent: NSColor, metrics: RichNoteConverter.ParagraphGutterMetrics) {
        let rect = chevronRect(for: info, line: line, metrics: metrics)
        let isHovered = hoveredChevronParagraphIndex == info.index
        let color: NSColor = info.isCollapsed
            ? accent
            : (isHovered ? NSColor.labelColor : NSColor.tertiaryLabelColor)

        let s = rect.width / 16.0
        let path = NSBezierPath()
        let cx = rect.midX
        let cy = rect.midY
        if info.isCollapsed {
            // Right-pointing chevron `›`
            path.move(to: NSPoint(x: cx - 2.2 * s, y: cy - 4.0 * s))
            path.line(to: NSPoint(x: cx + 2.5 * s, y: cy))
            path.line(to: NSPoint(x: cx - 2.2 * s, y: cy + 4.0 * s))
        } else {
            // Down-pointing chevron `⌄`
            path.move(to: NSPoint(x: cx - 4.0 * s, y: cy - 2.0 * s))
            path.line(to: NSPoint(x: cx, y: cy + 2.5 * s))
            path.line(to: NSPoint(x: cx + 4.0 * s, y: cy - 2.0 * s))
        }
        path.lineWidth = max(1.3, 1.65 * s)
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
                    .font: NSFont.systemFont(ofSize: max(9, 10 * min(1.4, metrics.scale)), weight: .bold),
                    .foregroundColor: accent
                ]
                let bSize = badge.size(withAttributes: attrs)
                let pillRect = NSRect(
                    x: textBounds.maxX + 8,
                    y: line.capMidY - (bSize.height + 4) / 2,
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

    private func firstLineMetrics(for info: ParagraphLayoutInfo) -> FirstLineMetrics? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        guard !isParagraphHidden(info) else { return nil }
        let origin = textContainerOrigin
        let font = RichNoteConverter.baseFont(for: info.style, settings: settings)

        if info.fullRange.length == 0 {
            let extra = layoutManager.extraLineFragmentRect
            let rect: NSRect
            if extra.height > 0 {
                rect = extra.offsetBy(dx: origin.x, dy: origin.y)
            } else {
                let h = font.pointSize * 1.35
                rect = NSRect(x: origin.x, y: origin.y, width: max(100, textContainer.containerSize.width), height: h)
            }
            let pStyle = (effectiveTrailingParagraphAttributes?[.paragraphStyle] as? NSParagraphStyle)
                ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            let baselineY = rect.minY + spacingBefore + font.ascender
            return FirstLineMetrics(
                lineRect: rect,
                baselineY: baselineY,
                capMidY: baselineY - font.capHeight * 0.5,
                font: font
            )
        }

        guard info.fullRange.location < storage.length else { return nil }
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: info.fullRange.location)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        var effective = NSRange(location: 0, length: 0)
        let rawRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
        guard rawRect.height > 0 else { return nil }
        let rect = rawRect.offsetBy(dx: origin.x, dy: origin.y)

        let glyphLoc = layoutManager.location(forGlyphAt: glyphIndex)
        let baselineY: CGFloat
        if glyphLoc.y > 0 {
            baselineY = rect.minY + glyphLoc.y
        } else {
            let pStyle = storage.attribute(.paragraphStyle, at: info.fullRange.location, effectiveRange: nil) as? NSParagraphStyle
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            baselineY = rect.minY + spacingBefore + font.ascender
        }
        return FirstLineMetrics(
            lineRect: rect,
            baselineY: baselineY,
            capMidY: baselineY - font.capHeight * 0.5,
            font: font
        )
    }

    private func firstLineRect(for info: ParagraphLayoutInfo) -> NSRect? {
        firstLineMetrics(for: info)?.lineRect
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
        var newHoveredChecklistId: UUID?
        var hitInteractive = false

        // 1. Check trailing task chips hit rects
        if taskChipHitRects.contains(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
            hitInteractive = true
        }

        // 2. Scan visible paragraphs for heading chevrons, checklist checkboxes, and hovered checklist rows
        let metrics = RichNoteConverter.gutterMetrics(for: settings)
        let maxGutterX = max(220, textContainerOrigin.x + 6 * metrics.indentStep + metrics.checklistIndent + 24)
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        for info in infos where !isParagraphHidden(info) {
            guard let line = firstLineMetrics(for: info) else { continue }
            if line.lineRect.minY > point.y + 16 { break }
            if line.lineRect.maxY < point.y - 16 { continue }
            if info.style == .checklist && point.y >= line.lineRect.minY - 4 && point.y <= line.lineRect.maxY + 4 {
                newHoveredChecklistId = info.id
            }
            if point.x <= maxGutterX {
                if info.style == .heading || info.style == .subheading {
                    if chevronRect(for: info, line: line, metrics: metrics).insetBy(dx: -4, dy: -4).contains(point) {
                        newHoveredChevron = info.index
                        hitInteractive = true
                        break
                    }
                } else if info.style == .checklist {
                    if checkboxRect(for: info, line: line, metrics: metrics).insetBy(dx: -5, dy: -5).contains(point) {
                        hitInteractive = true
                        break
                    }
                }
            }
        }

        if newHoveredChevron != hoveredChevronParagraphIndex || newHoveredChecklistId != hoveredChecklistParagraphId {
            hoveredChevronParagraphIndex = newHoveredChevron
            hoveredChecklistParagraphId = newHoveredChecklistId
            needsDisplay = true
        }

        if hitInteractive {
            NSCursor.pointingHand.set()
            return
        }

        // Show pointing hand on Command-hover over `#tags` (or regular hover when read-only),
        // verifying the pointer actually sits over the tag glyph bounds (never empty whitespace to the right).
        if event.modifierFlags.contains(.command) || !isEditable {
            if exactTagAtPoint(point, in: storage) != nil {
                NSCursor.pointingHand.set()
                return
            }
        }
    }

    private func exactTagAtPoint(_ point: NSPoint, in storage: NSTextStorage) -> String? {
        guard storage.length > 0, let layoutManager, let textContainer else { return nil }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard glyphRect.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        let charIdx = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIdx < storage.length else { return nil }
        return (storage.attribute(.aexusTagName, at: charIdx, effectiveRange: nil) as? String)
            ?? (storage.attribute(.aexusDetectedTagName, at: charIdx, effectiveRange: nil) as? String)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredChevronParagraphIndex != nil || hoveredChecklistParagraphId != nil {
            hoveredChevronParagraphIndex = nil
            hoveredChecklistParagraphId = nil
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        // 0. Task trailing chips hit-test (`.flag` toggles inline; others open task inspector)
        if isEditable, let hit = taskChipHitRects.first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
            if hit.kind == .flag {
                updateTaskMetadata(for: hit.paragraphId) { meta in
                    meta.isFlagged.toggle()
                }
            } else {
                onRequestTaskInspector?(hit.paragraphId, hit.rect)
            }
            return
        }

        if let storage = textStorage {
            let infos = RichNoteConverter.paragraphInfos(
                in: storage,
                trailingParagraphAttributes: effectiveTrailingParagraphAttributes
            )
            let metrics = RichNoteConverter.gutterMetrics(for: settings)
            for info in infos where !isParagraphHidden(info) {
                guard let line = firstLineMetrics(for: info) else { continue }

                // 1. Heading Collapse Chevron hit-test
                if info.style == .heading || info.style == .subheading {
                    let target = chevronRect(for: info, line: line, metrics: metrics).insetBy(dx: -5, dy: -5)
                    if target.contains(point) {
                        _ = toggleHeadingCollapse(atParagraphIndex: info.index)
                        return
                    }
                }

                // 2. Checklist Circular Checkbox hit-test
                if info.style == .checklist {
                    let target = checkboxRect(for: info, line: line, metrics: metrics).insetBy(dx: -6, dy: -6)
                    if target.contains(point) {
                        if isEditable {
                            _ = toggleChecklistItem(atParagraphIndex: info.index)
                        }
                        return
                    }
                }
            }

            // 3. Double-click on an inline LaTeX equation expands it back to `$...$` for direct editing
            if event.clickCount == 2 && isEditable && storage.length > 0 {
                let charIdx = characterIndexForInsertion(at: point)
                let candidates = [charIdx, max(0, charIdx - 1)]
                for idx in candidates where idx < storage.length {
                    if let latexExpr = storage.attribute(.aexusLatexExpression, at: idx, effectiveRange: nil) as? String,
                       !latexExpr.isEmpty {
                        let styleRaw = storage.attribute(.aexusParagraphStyle, at: idx, effectiveRange: nil) as? String
                        let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
                        let pId = (storage.attribute(.aexusParagraphId, at: idx, effectiveRange: nil) as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
                        let isChecked = (storage.attribute(.aexusIsChecked, at: idx, effectiveRange: nil) as? Bool) ?? false
                        let indent = (storage.attribute(.aexusIndentLevel, at: idx, effectiveRange: nil) as? Int) ?? 0
                        let isCollapsed = (storage.attribute(.aexusIsCollapsed, at: idx, effectiveRange: nil) as? Bool) ?? false
                        let codeLang = storage.attribute(.aexusCodeLanguage, at: idx, effectiveRange: nil) as? String
                        let alignRaw = storage.attribute(.aexusParagraphAlignment, at: idx, effectiveRange: nil) as? String
                        let alignment = alignRaw.flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading

                        let base = RichNoteConverter.baseAttributes(
                            for: style,
                            settings: settings,
                            paragraphId: pId,
                            isChecked: isChecked,
                            indentLevel: indent,
                            isCollapsed: isCollapsed,
                            codeLanguage: codeLang,
                            alignment: alignment
                        )
                        let rawLatex = "$\(latexExpr)$"
                        let attr = NSAttributedString(string: rawLatex, attributes: base)
                        let replaceRange = NSRange(location: idx, length: 1)
                        isUpdatingInternally = true
                        storage.beginEditing()
                        storage.replaceCharacters(in: replaceRange, with: attr)
                        storage.endEditing()
                        isUpdatingInternally = false
                        let caretInside = idx + (rawLatex as NSString).length - 1
                        setSelectedRange(NSRange(location: caretInside, length: 0))
                        typingAttributes = base
                        recalculateIntrinsicHeight()
                        emitDocumentChange()
                        return
                    }
                }
            }

            // 4. Command-click (or single-click when read-only) on `#tag` pill (strictly within tag glyph bounds)
            if event.modifierFlags.contains(.command) || !isEditable {
                if let tag = exactTagAtPoint(point, in: storage) {
                    onSelectTag?(tag)
                    return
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
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if !hasMarkedText() {
            // Undo (`⌘Z`) and Redo (`⇧⌘Z` or `⌘Y`), respecting non-QWERTY layouts while still falling back if chars is empty
            if flags == [.command] && (chars == "z" || (chars.isEmpty && event.keyCode == 6)) {
                undo(nil)
                return true
            }
            if (flags == [.command, .shift] && (chars == "z" || (chars.isEmpty && event.keyCode == 6)))
                || (flags == [.command] && (chars == "y" || (chars.isEmpty && event.keyCode == 16))) {
                redo(nil)
                return true
            }
        }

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
        // Never intercept Return/Tab/Arrows/Escape while an IME (Chinese/Japanese/Korean) is composing marked text!
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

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
        if flags.isEmpty && event.keyCode == 53 { // Escape exits text editing so ⌘⌫ / tree navigation work immediately
            if selectedRange().length > 0 {
                setSelectedRange(NSRange(location: selectedRange().location, length: 0))
            } else {
                window?.makeFirstResponder(nil)
            }
            return
        }
        if flags.contains([.control, .command]) {
            if event.keyCode == 126 { applyCommand(.moveLineUp); return }
            if event.keyCode == 125 { applyCommand(.moveLineDown); return }
        }

        super.keyDown(with: event)
    }

    public override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        guard !isUpdatingInternally, !stillSelectingFlag, let storage = textStorage else { return }
        let sel = selectedRange()
        if sel.length == 0,
           sel.location == storage.length,
           storage.string.hasSuffix("\n"),
           let trailingAttrs = trailingEmptyParagraphAttributes {
            typingAttributes = trailingAttrs
        }
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if let storage = textStorage,
           !hasMarkedText(),
           self.selectedRange().length == 0,
           self.selectedRange().location == storage.length,
           storage.string.hasSuffix("\n"),
           let trailingAttrs = trailingEmptyParagraphAttributes {
            let currentStyle = typingAttributes[.aexusParagraphStyle] as? String
            let expectedStyle = trailingAttrs[.aexusParagraphStyle] as? String
            if currentStyle != expectedStyle || typingAttributes.isEmpty {
                typingAttributes = trailingAttrs
            }
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let inserted = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""

        // When typing the first character on an empty trailing line (e.g. `.body` right below `.title`),
        // guarantee AppKit never inherits `.title`/`.heading` attributes from the preceding `\n`.
        if let storage = textStorage,
           !hasMarkedText(),
           selectedRange().length == 0,
           selectedRange().location == storage.length,
           storage.string.hasSuffix("\n"),
           let trailingAttrs = trailingEmptyParagraphAttributes {
            let currentStyle = typingAttributes[.aexusParagraphStyle] as? String
            let expectedStyle = trailingAttrs[.aexusParagraphStyle] as? String
            if currentStyle != expectedStyle || typingAttributes.isEmpty {
                typingAttributes = trailingAttrs
            }
        }

        // Strip transient math overlay, tag, and link attributes from typingAttributes so newly typed text
        // after a #tag, [[link]], or math answer never inherits link/tag/golden styling.
        let hadTransientTagOrLink = typingAttributes[.aexusTagName] != nil
            || typingAttributes[.aexusDetectedTagName] != nil
            || typingAttributes[.aexusNoteLink] != nil
            || typingAttributes[.aexusWikiLinkTitle] != nil
            || typingAttributes[.link] != nil
        if typingAttributes[.aexusMathResultOverlay] != nil || hadTransientTagOrLink {
            typingAttributes.removeValue(forKey: .aexusMathResultOverlay)
            typingAttributes.removeValue(forKey: .aexusMathResult)
            typingAttributes.removeValue(forKey: .aexusTagName)
            typingAttributes.removeValue(forKey: .aexusDetectedTagName)
            typingAttributes.removeValue(forKey: .aexusNoteLink)
            typingAttributes.removeValue(forKey: .aexusWikiLinkTitle)
            typingAttributes.removeValue(forKey: .link)
            typingAttributes.removeValue(forKey: .cursor)
            if (typingAttributes[.aexusRunIsUnderline] as? Bool) != true {
                typingAttributes.removeValue(forKey: .underlineStyle)
                typingAttributes.removeValue(forKey: .underlineColor)
            }
            if typingAttributes[.aexusTextColorHex] == nil && typingAttributes[.aexusHighlightColor] == nil {
                let style = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
                let isChecked = (typingAttributes[.aexusIsChecked] as? Bool) ?? false
                typingAttributes[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote
                    ? NSColor.secondaryLabelColor
                    : NSColor.labelColor
            }
        }

        // 1. Markdown paragraph-prefix conversion on Space (only for direct non-IME typing)
        let isDirectSpace = inserted == " "
            && !hasMarkedText()
            && (replacementRange.location == NSNotFound || replacementRange.length == 0)
        if settings.enableMarkdownShortcuts && isDirectSpace {
            if tryApplyMarkdownParagraphPrefix(triggerOnSpace: true) {
                onSmartTriggerChange?(nil)
                return
            }
            if tryApplyInlineTaskShortcutOnSpace() {
                onSmartTriggerChange?(nil)
                return
            }
        }

        super.insertText(string, replacementRange: replacementRange)

        // Never run Markdown/LaTeX/Math mutations while IME still has active marked text
        guard !hasMarkedText() else { return }

        // 2. Inline Markdown conversion on closing delimiter (`*`, `` ` ``, `~`, `=`, `_`)
        if settings.enableMarkdownShortcuts && (inserted == "*" || inserted == "`" || inserted == "~" || inserted == "=" || inserted == "_") {
            if let storage = textStorage {
                let caret = selectedRange().location
                let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
                if let info = infos.first(where: { caret >= $0.contentRange.location && caret <= NSMaxRange($0.contentRange) }) {
                    let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                    isUpdatingInternally = true
                    let newCaret = MarkdownSmartInput.applyInlineMarkdown(
                        in: storage,
                        paragraphRange: info.contentRange,
                        caretLocation: caret,
                        settings: settings
                    )
                    isUpdatingInternally = false
                    if let newCaret {
                        breakUndoCoalescing()
                        if let um = undoManager, um.groupsByEvent && um.groupingLevel > 0 {
                            um.endUndoGrouping()
                            um.beginUndoGrouping()
                        }
                        registerUndoSnapshot(beforeSnapshot, actionName: "Format Text")
                        setSelectedRange(NSRange(location: newCaret, length: 0))
                        resetInlineTypingAttributes(matching: info)
                        redecorateParagraph(at: newCaret)
                        emitDocumentChange()
                    }
                }
            }
        }

        // 2b. Inline LaTeX rendering on closing `$` (`$E = mc^2$`) or `)` (`\(E = mc^2\)`)
        if settings.enableMarkdownShortcuts && (inserted == "$" || inserted == ")") {
            if let storage = textStorage {
                let caret = selectedRange().location
                let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
                if let info = infos.first(where: { caret >= $0.contentRange.location && caret <= NSMaxRange($0.contentRange) }) {
                    let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                    isUpdatingInternally = true
                    let newCaret = MarkdownSmartInput.applyInlineLaTeX(
                        in: storage,
                        paragraphRange: info.contentRange,
                        caretLocation: caret,
                        settings: settings
                    )
                    isUpdatingInternally = false
                    if let newCaret {
                        breakUndoCoalescing()
                        if let um = undoManager, um.groupsByEvent && um.groupingLevel > 0 {
                            um.endUndoGrouping()
                            um.beginUndoGrouping()
                        }
                        registerUndoSnapshot(beforeSnapshot, actionName: "Insert Equation")
                        setSelectedRange(NSRange(location: newCaret, length: 0))
                        resetInlineTypingAttributes(matching: info)
                        recalculateIntrinsicHeight()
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
        if hasMarkedText() {
            super.insertNewline(sender)
            return
        }
        guard isEditable, let storage = textStorage else {
            super.insertNewline(sender)
            return
        }

        // Check Markdown code fence (```lang + Return), display LaTeX ($$ / $$expr$$ / \[expr\] + Return), or horizontal rule (--- / *** / ___ + Return)
        // Never trigger block Markdown rules inside an existing `.monostyled` code block.
        if settings.enableMarkdownShortcuts {
            if let currentInfo = activeParagraphInfo(), currentInfo.style != .monostyled {
                let lineText = (storage.string as NSString).substring(with: currentInfo.contentRange)
                let trimmed = lineText.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    convertParagraph(
                        currentInfo,
                        to: .monostyled,
                        isChecked: false,
                        codeLanguage: lang.isEmpty ? nil : lang,
                        clearContent: true,
                        caretPlacement: .start,
                        actionName: "Code Block"
                    )
                    onSmartTriggerChange?(nil)
                    return
                }
                if trimmed == "$$" {
                    let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                    isUpdatingInternally = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: currentInfo.contentRange)
                    storage.endEditing()
                    isUpdatingInternally = false
                    registerUndoSnapshot(before, actionName: "Insert Equation")
                    syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                    onSmartTriggerChange?(nil)
                    emitDocumentChange()
                    onInsertLaTeXBlockRequested?("")
                    return
                }
                if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                    let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                        isUpdatingInternally = true
                        storage.beginEditing()
                        storage.deleteCharacters(in: currentInfo.contentRange)
                        storage.endEditing()
                        isUpdatingInternally = false
                        registerUndoSnapshot(before, actionName: "Insert Equation")
                        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                        onSmartTriggerChange?(nil)
                        emitDocumentChange()
                        onInsertLaTeXBlockRequested?(expr)
                        return
                    }
                }
                if trimmed.hasPrefix(#"\["#) && trimmed.hasSuffix(#"\]"#) && trimmed.count > 4 {
                    let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                        isUpdatingInternally = true
                        storage.beginEditing()
                        storage.deleteCharacters(in: currentInfo.contentRange)
                        storage.endEditing()
                        isUpdatingInternally = false
                        registerUndoSnapshot(before, actionName: "Insert Equation")
                        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                        onSmartTriggerChange?(nil)
                        emitDocumentChange()
                        onInsertLaTeXBlockRequested?(expr)
                        return
                    }
                }
                if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                    let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                    isUpdatingInternally = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: currentInfo.contentRange)
                    storage.endEditing()
                    isUpdatingInternally = false
                    registerUndoSnapshot(before, actionName: "Insert Divider")
                    syncTrailingEmptyParagraphAttributesAfterDirectEdit()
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

        // Empty list / blockquote item -> outdent if nested, otherwise exit list cleanly to `.body`
        if (info.style.isListStyle || info.style == .blockQuote) && isEmptyLine && selectedRange().length == 0 {
            if info.indentLevel > 0 {
                adjustIndent(delta: -1)
            } else {
                convertParagraph(
                    info,
                    to: .body,
                    isChecked: false,
                    indentLevel: 0,
                    codeLanguage: nil,
                    clearContent: false,
                    caretPlacement: .start,
                    actionName: "Exit List"
                )
            }
            return
        }

        let originalSel = selectedRange()

        // Determine the style of the newly created paragraph
        let nextStyle: ParagraphStyle
        let nextIndent: Int
        let nextCodeLang: String?
        if info.style == .title || info.style == .heading || info.style == .subheading {
            let selEnd = NSMaxRange(originalSel)
            let contentEnd = NSMaxRange(info.contentRange)
            let tailAfterSel: String
            if selEnd < contentEnd && contentEnd <= storage.length {
                tailAfterSel = (storage.string as NSString).substring(with: NSRange(location: selEnd, length: contentEnd - selEnd))
            } else {
                tailAfterSel = ""
            }
            // Pressing Return at the end of a Title/Heading/Subheading (including before trailing spaces)
            // ALWAYS transitions cleanly to `.body`.
            let atEffectiveEnd = selEnd >= contentEnd || tailAfterSel.trimmingCharacters(in: .whitespaces).isEmpty
            nextStyle = atEffectiveEnd ? .body : info.style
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

        // For non-empty `.checklist` lines, inherit ONLY `categoryId` (clearing checked, due date, priority, flag, completedAt)
        let nextTaskMeta: TaskMetadata?
        if nextStyle == .checklist, let catId = info.taskMeta?.categoryId {
            nextTaskMeta = TaskMetadata(categoryId: catId)
        } else {
            nextTaskMeta = nil
        }

        let nextBase = RichNoteConverter.baseAttributes(
            for: nextStyle,
            settings: settings,
            paragraphId: UUID(),
            isChecked: false,
            indentLevel: nextIndent,
            isCollapsed: false,
            codeLanguage: nextCodeLang,
            alignment: info.alignment,
            taskMeta: nextTaskMeta
        )

        // Ensure current paragraph's newline keeps current paragraph's attributes, while BOTH any split tail
        // (including cross-paragraph selections) AND the new paragraph's own trailing `\n` receive `nextBase`
        // so pressing Return after a Title NEVER turns the new line into `.title`!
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
                alignment: info.alignment,
                taskMeta: info.style == .checklist ? info.taskMeta : nil
            )
            storage.beginEditing()
            storage.setAttributes(currentBase, range: NSRange(location: newlineIdx, length: 1))
            let updatedInfos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: nextBase)
            if let newInfo = updatedInfos.first(where: { postLoc >= $0.fullRange.location && postLoc <= NSMaxRange($0.contentRange) }) {
                if newInfo.contentRange.length > 0 {
                    applyParagraphStyleAttributes(nextBase, to: newInfo.contentRange, in: storage, style: nextStyle)
                }
                if NSMaxRange(newInfo.fullRange) > NSMaxRange(newInfo.contentRange) {
                    let trailingNLRange = NSRange(
                        location: NSMaxRange(newInfo.contentRange),
                        length: NSMaxRange(newInfo.fullRange) - NSMaxRange(newInfo.contentRange)
                    )
                    storage.setAttributes(nextBase, range: trailingNLRange)
                }
            }
            storage.endEditing()
        }
        isUpdatingInternally = false

        typingAttributes = nextBase
        if selectedRange().location == storage.length && storage.string.hasSuffix("\n") {
            trailingEmptyParagraphAttributes = nextBase
        } else if !storage.string.hasSuffix("\n") {
            trailingEmptyParagraphAttributes = nil
        }
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    public override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        insertNewline(sender)
    }

    public override func insertParagraphSeparator(_ sender: Any?) {
        insertNewline(sender)
    }

    public override func insertTab(_ sender: Any?) {
        if hasMarkedText() {
            super.insertTab(sender)
            return
        }
        guard isEditable else { return }
        if let info = activeParagraphInfo(), info.style == .monostyled {
            let sel = selectedRange()
            if sel.length == 0 {
                insertText("    ", replacementRange: sel)
            } else {
                adjustMonostyledLineSpaces(delta: 4)
            }
            return
        }
        applyCommand(.indent)
    }

    public override func insertBacktab(_ sender: Any?) {
        if hasMarkedText() {
            super.insertBacktab(sender)
            return
        }
        guard isEditable else { return }
        if let info = activeParagraphInfo(), info.style == .monostyled {
            adjustMonostyledLineSpaces(delta: -4)
            return
        }
        applyCommand(.outdent)
    }

    private func adjustMonostyledLineSpaces(delta: Int) {
        guard textStorage != nil else { return }
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }
        var paragraphs = currentParagraphs()
        var changed = false
        for idx in selectedIndices where paragraphs.indices.contains(idx) && paragraphs[idx].style == .monostyled {
            let raw = paragraphs[idx].plainText
            let updated: String
            if delta > 0 {
                updated = String(repeating: " ", count: delta) + raw
            } else {
                let toDrop = abs(delta)
                if raw.hasPrefix("\t") {
                    updated = String(raw.dropFirst())
                } else {
                    var spaces = 0
                    for ch in raw.prefix(toDrop) {
                        if ch == " " { spaces += 1 } else { break }
                    }
                    updated = String(raw.dropFirst(spaces))
                }
            }
            if updated != raw {
                paragraphs[idx].runs = [TextRun(text: updated)]
                changed = true
            }
        }
        if changed {
            replaceStorageWithParagraphs(
                paragraphs,
                preservingSelection: true,
                registerUndo: true,
                actionName: delta > 0 ? "Indent Code" : "Outdent Code"
            )
            emitDocumentChange()
        }
    }

    public override func deleteBackward(_ sender: Any?) {
        if hasMarkedText() {
            super.deleteBackward(sender)
            return
        }
        guard isEditable, let storage = textStorage else {
            super.deleteBackward(sender)
            return
        }

        let sel = selectedRange()
        if sel.length == 0 {
            // 1. If deleting right after a Math Notes overlay, clear the whole overlay cleanly
            if sel.location > 0 && sel.location <= storage.length {
                if (storage.attribute(.aexusMathResultOverlay, at: sel.location - 1, effectiveRange: nil) as? Bool) == true {
                    var eff = NSRange(location: 0, length: 0)
                    _ = storage.attribute(.aexusMathResultOverlay, at: sel.location - 1, effectiveRange: &eff)
                    let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: sel)
                    isUpdatingInternally = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: eff)
                    storage.endEditing()
                    isUpdatingInternally = false
                    registerUndoSnapshot(before, actionName: "Delete Math Result")
                    setSelectedRange(NSRange(location: eff.location, length: 0))
                    syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                    recalculateIntrinsicHeight()
                    needsDisplay = true
                    emitDocumentChange()
                    return
                }
            }

            // 2. Backspace at start of list, block quote, code block, or heading outdents or reverts to body
            // keeping the caret cleanly at the START of the line (never jumping to the end or leaving ghost `7.`!).
            if let info = activeParagraphInfo(), sel.location == info.contentRange.location {
                if info.indentLevel > 0 {
                    adjustIndent(delta: -1)
                    return
                } else if info.style.isListStyle || info.style == .blockQuote || info.style == .monostyled {
                    convertParagraph(
                        info,
                        to: .body,
                        isChecked: false,
                        indentLevel: 0,
                        codeLanguage: nil,
                        clearContent: false,
                        caretPlacement: .start,
                        actionName: "Remove List Style"
                    )
                    return
                } else if (info.style == .title || info.style == .heading || info.style == .subheading)
                            && (sel.location == 0 || info.contentRange.length == 0) {
                    convertParagraph(
                        info,
                        to: .body,
                        isChecked: false,
                        indentLevel: 0,
                        codeLanguage: nil,
                        clearContent: false,
                        caretPlacement: .start,
                        actionName: "Body"
                    )
                    return
                }
            }
        }

        let preDeleteInfo = activeParagraphInfo()
        let hadSelection = sel.length > 0
        let deletingNewline = sel.length == 0
            && sel.location > 0
            && sel.location <= storage.length
            && (storage.string as NSString).character(at: sel.location - 1) == 10

        super.deleteBackward(sender)

        // If Backspace just emptied the last paragraph (e.g. deleted the last typed char on a `.body` line below `.title`),
        // AppKit snaps `typingAttributes` to the preceding `\n`'s `.title` attributes! Restore the emptied line's own style!
        if !deletingNewline,
           let preDeleteInfo,
           preDeleteInfo.contentRange.length > 0,
           storage.length > 0,
           storage.string.hasSuffix("\n"),
           selectedRange().length == 0,
           selectedRange().location == storage.length,
           selectedRange().location == preDeleteInfo.contentRange.location {
            let preservedBase = RichNoteConverter.baseAttributes(
                for: preDeleteInfo.style,
                settings: settings,
                paragraphId: preDeleteInfo.id,
                isChecked: preDeleteInfo.isChecked,
                indentLevel: preDeleteInfo.indentLevel,
                isCollapsed: preDeleteInfo.isCollapsed,
                codeLanguage: preDeleteInfo.codeLanguage,
                alignment: preDeleteInfo.alignment,
                taskMeta: preDeleteInfo.style == .checklist ? preDeleteInfo.taskMeta : nil
            )
            trailingEmptyParagraphAttributes = preservedBase
            typingAttributes = preservedBase
            publishActiveFormattingState()
            emitDocumentChange()
        } else {
            if hadSelection || deletingNewline {
                normalizeActiveParagraphAfterMergeIfNeeded()
            }
            syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        }
        needsDisplay = true
    }

    public override func deleteForward(_ sender: Any?) {
        if hasMarkedText() {
            super.deleteForward(sender)
            return
        }
        guard isEditable, let storage = textStorage else {
            super.deleteForward(sender)
            return
        }

        let sel = selectedRange()
        if sel.length == 0 && sel.location < storage.length {
            // 1. Delete whole Math Notes overlay atomically on forward delete
            if (storage.attribute(.aexusMathResultOverlay, at: sel.location, effectiveRange: nil) as? Bool) == true {
                var eff = NSRange(location: 0, length: 0)
                _ = storage.attribute(.aexusMathResultOverlay, at: sel.location, effectiveRange: &eff)
                let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: sel)
                isUpdatingInternally = true
                storage.beginEditing()
                storage.deleteCharacters(in: eff)
                storage.endEditing()
                isUpdatingInternally = false
                registerUndoSnapshot(before, actionName: "Delete Math Result")
                setSelectedRange(NSRange(location: eff.location, length: 0))
                syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                recalculateIntrinsicHeight()
                needsDisplay = true
                emitDocumentChange()
                return
            }

            // 2. Guard against forward-deleting the newline right before a collapsed hidden heading section
            let ch = (storage.string as NSString).character(at: sel.location)
            if ch == 10 && sel.location + 1 < storage.length && isCharacterIndexHidden(sel.location + 1) {
                return
            }
        }

        let hadSelection = sel.length > 0
        let deletingNewline = sel.length == 0
            && sel.location < storage.length
            && (storage.string as NSString).character(at: sel.location) == 10

        super.deleteForward(sender)

        if hadSelection || deletingNewline {
            normalizeActiveParagraphAfterMergeIfNeeded()
        }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        needsDisplay = true
    }

    public override func deleteToBeginningOfLine(_ sender: Any?) {
        if hasMarkedText() {
            super.deleteToBeginningOfLine(sender)
            return
        }
        guard isEditable, let storage = textStorage else {
            super.deleteToBeginningOfLine(sender)
            return
        }
        let sel = selectedRange()
        guard sel.length == 0, let info = activeParagraphInfo() else {
            super.deleteToBeginningOfLine(sender)
            return
        }
        if sel.location == info.contentRange.location {
            if info.indentLevel > 0 || info.style.isListStyle || info.style == .blockQuote || info.style == .monostyled {
                deleteBackward(sender)
            }
            return
        }
        if sel.location > info.contentRange.location {
            let deleteRange = NSRange(location: info.contentRange.location, length: sel.location - info.contentRange.location)
            if shouldChangeText(in: deleteRange, replacementString: "") {
                storage.beginEditing()
                storage.deleteCharacters(in: deleteRange)
                storage.endEditing()
                let preservedBase = RichNoteConverter.baseAttributes(
                    for: info.style,
                    settings: settings,
                    paragraphId: info.id,
                    isChecked: info.isChecked,
                    indentLevel: info.indentLevel,
                    isCollapsed: info.isCollapsed,
                    codeLanguage: info.codeLanguage,
                    alignment: info.alignment
                )
                setSelectedRange(NSRange(location: deleteRange.location, length: 0))
                typingAttributes = preservedBase
                if storage.string.hasSuffix("\n") && deleteRange.location == storage.length {
                    trailingEmptyParagraphAttributes = preservedBase
                }
                didChangeText()
                syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                needsDisplay = true
            }
            return
        }
        super.deleteToBeginningOfLine(sender)
    }

    // MARK: - Post-Edit Hook (Decorations, Math Notes, Smart Triggers, Sync)

    public func handleTextDidChange() {
        guard !isUpdatingInternally else { return }
        // Never mutate storage, open smart triggers, or emit SwiftUI document updates mid-IME composition!
        if hasMarkedText() {
            recalculateIntrinsicHeight()
            return
        }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        normalizeActiveParagraphAfterMergeIfNeeded()
        redecorateActiveParagraph()
        if settings.enableMathNotes {
            evaluateAndApplyMathNotes()
        }
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        updateSmartTrigger()
        publishActiveFormattingState()
        needsDisplay = true
        emitDocumentChange()
    }

    public func handleSelectionDidChange() {
        guard !isUpdatingInternally else { return }
        isCoalescingColorPanelDrag = false
        colorPanelDragSelectionRange = nil
        clampSelectionOutOfHiddenRanges()
        // If caret navigated back down onto an empty trailing paragraph after `\n`, keep its intended paragraph attributes
        if let storage = textStorage,
           selectedRange().length == 0,
           selectedRange().location == storage.length,
           storage.string.hasSuffix("\n"),
           let trailingAttrs = trailingEmptyParagraphAttributes {
            typingAttributes = trailingAttrs
        }
        publishActiveFormattingState()
        // Never spontaneously open a floating autocomplete popover on pure ↑/↓ caret navigation
        // (which would pop over and cover lines below); only update/dismiss an already-open trigger.
        if isSmartTriggerActive {
            updateSmartTrigger()
        } else {
            onSmartTriggerChange?(nil)
        }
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

        // Capture complete pre-conversion snapshot so ⌘Z cleanly restores the typed Markdown prefix (`1.`, `-`, `##`)
        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())

        // Remove the prefix characters and convert paragraph style
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: prefixRange)
        storage.endEditing()
        isUpdatingInternally = false

        let updatedInfos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        if updatedInfos.indices.contains(info.index) {
            convertParagraph(
                updatedInfos[info.index],
                to: match.style,
                isChecked: match.isChecked,
                indentLevel: info.indentLevel,
                codeLanguage: match.codeLanguage,
                clearContent: false,
                caretPlacement: .start,
                registerUndo: false
            )
        registerUndoSnapshot(beforeSnapshot, actionName: "Format Paragraph")
        }
        return true
    }

    // MARK: - Inline Task Metadata Shortcuts (`@today`, `@tomorrow`, `@YYYY-MM-DD`, `!1/!2/!3`, `!low/!med/!high`, `!flag`)

    private static let isoDateShortcutRegex = try? NSRegularExpression(
        pattern: #"(?:^|\s)(@(\d{4})-(\d{2})-(\d{2})(?:\s+(\d{1,2}):(\d{2}))?)$"#
    )

    @discardableResult
    public func tryApplyInlineTaskShortcutOnSpace() -> Bool {
        guard let storage = textStorage,
              let info = activeParagraphInfo(),
              info.style == .checklist else { return false }
        let sel = selectedRange()
        guard sel.length == 0, sel.location > info.contentRange.location else { return false }

        let beforeRange = NSRange(location: info.contentRange.location, length: sel.location - info.contentRange.location)
        let beforeText = (storage.string as NSString).substring(with: beforeRange)

        var tokenLengthUTF16: Int = 0
        var mutation: ((inout TaskMetadata) -> Void)?

        // 1. Check `@YYYY-MM-DD` or `@YYYY-MM-DD HH:mm`
        if let regex = Self.isoDateShortcutRegex {
            let nsBefore = beforeText as NSString
            let fullRange = NSRange(location: 0, length: nsBefore.length)
            if let match = regex.firstMatch(in: beforeText, options: [], range: fullRange),
               match.numberOfRanges >= 5 {
                let tokenRange = match.range(at: 1)
                let year = Int(nsBefore.substring(with: match.range(at: 2))) ?? 0
                let month = Int(nsBefore.substring(with: match.range(at: 3))) ?? 0
                let day = Int(nsBefore.substring(with: match.range(at: 4))) ?? 0
                var hasTime = false
                var hour = 0
                var minute = 0
                if match.numberOfRanges >= 7,
                   match.range(at: 5).location != NSNotFound,
                   match.range(at: 6).location != NSNotFound {
                    hour = Int(nsBefore.substring(with: match.range(at: 5))) ?? 0
                    minute = Int(nsBefore.substring(with: match.range(at: 6))) ?? 0
                    hasTime = (0...23).contains(hour) && (0...59).contains(minute)
                }
                var comps = DateComponents()
                comps.year = year
                comps.month = month
                comps.day = day
                comps.hour = hasTime ? hour : 0
                comps.minute = hasTime ? minute : 0
                comps.second = 0
                if (1...12).contains(month), (1...31).contains(day),
                   let parsedDate = Calendar.current.date(from: comps) {
                    tokenLengthUTF16 = tokenRange.length
                    mutation = { meta in
                        meta.dueDate = parsedDate
                        meta.hasTime = hasTime
                    }
                }
            }
        }

        // 2. Single-word tokens (`@today`, `@tomorrow`, `!1`/`!low`, `!2`/`!med`, `!3`/`!high`, `!flag`)
        if mutation == nil {
            let token: String
            if let lastSpace = beforeText.lastIndex(where: { $0 == " " || $0 == "\t" }) {
                token = String(beforeText[beforeText.index(after: lastSpace)...])
            } else {
                token = beforeText
            }
            let lower = token.lowercased()
            let cal = Calendar.current
            switch lower {
            case "@today":
                let today = cal.startOfDay(for: Date())
                tokenLengthUTF16 = (token as NSString).length
                mutation = { meta in
                    meta.dueDate = today
                    meta.hasTime = false
                }
            case "@tomorrow":
                let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
                tokenLengthUTF16 = (token as NSString).length
                mutation = { meta in
                    meta.dueDate = tomorrow
                    meta.hasTime = false
                }
            case "!1", "!low":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .low }
            case "!2", "!med", "!medium":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .medium }
            case "!3", "!high":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .high }
            case "!flag":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.isFlagged = true }
            default:
                break
            }
        }

        guard let mutateMeta = mutation, tokenLengthUTF16 > 0 else { return false }

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: sel)
        var deleteStart = sel.location - tokenLengthUTF16
        var deleteLen = tokenLengthUTF16
        // Also eat one preceding space if there was one right before the token (so we don't leave trailing double space)
        if deleteStart > info.contentRange.location && (storage.string as NSString).character(at: deleteStart - 1) == 32 {
            deleteStart -= 1
            deleteLen += 1
        }

        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: NSRange(location: deleteStart, length: deleteLen))
        storage.endEditing()
        isUpdatingInternally = false

        var paragraphs = currentParagraphs()
        if let idx = paragraphs.firstIndex(where: { $0.id == info.id }) {
            var meta = paragraphs[idx].taskMeta ?? TaskMetadata()
            mutateMeta(&meta)
            paragraphs[idx].taskMeta = meta
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: false)
            let safeCaret = min(deleteStart, textStorage?.length ?? 0)
            setSelectedRange(NSRange(location: safeCaret, length: 0))
            registerUndoSnapshot(beforeSnapshot, actionName: "Update Task")
            emitDocumentChange()
        }
        return true
    }

    // MARK: - Live Math Notes Evaluation

    public func evaluateAndApplyMathNotes() {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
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

        // 5. Task Category Trigger `::` on `.checklist` paragraphs
        if info.style == .checklist, let openRange = beforeCaret.range(of: "::", options: .backwards) {
            let beforeTrigger = beforeCaret[..<openRange.lowerBound]
            let validBoundary = beforeTrigger.isEmpty || beforeTrigger.last?.isWhitespace == true
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if validBoundary && !afterOpen.contains("\n") && !afterOpen.contains(" ") {
                let utf16Offset = (String(beforeTrigger) as NSString).length
                let triggerLoc = lineStart + utf16Offset
                onSmartTriggerChange?(SmartTriggerState(
                    segmentId: segmentId,
                    kind: .taskCategory(query: afterOpen),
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

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: "Insert Link")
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

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: "Insert Tag")
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func removeTriggerRange(_ triggerRange: NSRange) {
        guard isEditable,
              let storage = textStorage,
              triggerRange.location >= 0,
              NSMaxRange(triggerRange) <= storage.length else { return }
        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: triggerRange)
        storage.endEditing()
        isUpdatingInternally = false
        setSelectedRange(NSRange(location: triggerRange.location, length: 0))
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: "Remove Trigger")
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
        case .increaseFontSize:
            _ = adjustSelectionFontSize(delta: Self.selectionFontSizeStep)
        case .decreaseFontSize:
            _ = adjustSelectionFontSize(delta: -Self.selectionFontSizeStep)
        case .resetFontSize:
            _ = adjustSelectionFontSize(delta: 0, reset: true)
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
        case .editActiveTaskMetadata:
            openTaskInspectorForActiveChecklist()
        case .scrollToParagraph(let paragraphId):
            scrollToParagraph(paragraphId)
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
        case .insertTable, .insertSketch, .insertAudio, .insertAttachment, .insertDivider, .insertDatabase, .insertDrawioDiagram, .insertLaTeX:
            onInsertBlockCommand?(command)
        }
    }

    private enum InlineTrait {
        case bold, italic, underline, strikethrough, inlineCode
    }

    private func toggleInlineTrait(_ trait: InlineTrait) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let actionName: String
        switch trait {
        case .bold: actionName = "Bold"
        case .italic: actionName = "Italic"
        case .underline: actionName = "Underline"
        case .strikethrough: actionName = "Strikethrough"
        case .inlineCode: actionName = "Inline Code"
        }

        if sel.length == 0 {
            let previousTypingAttrs = typingAttributes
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
            if let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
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

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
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
            newSlices.append((spanRange, updated))
        }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: true)
    }

    private func applyHighlightToSelection(_ color: HighlightColor?) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let actionName = color == nil ? "Remove Highlight" : "Highlight"

        if sel.length == 0 {
            let previousTypingAttrs = typingAttributes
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
            if let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return
        }

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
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
            newSlices.append((spanRange, updated))
        }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: true)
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
        recalculateIntrinsicHeight()
        emitDocumentChange()
        needsDisplay = true
    }

    // MARK: - Per-Selection Font Size Adjustment (⌘+ / ⌘- / ⌘0 on Selected Text)

    public static let selectionFontSizeStep: CGFloat = 2.0
    public static let minSelectionFontPointSize: CGFloat = 8.0
    public static let maxSelectionFontPointSize: CGFloat = 96.0

    /// Adjusts (or resets) the font size of the currently selected text range (or `typingAttributes` if caret-only),
    /// persisting cleanly via `TextRun.fontSizeDelta` with full Undo/Redo and live intrinsic height reflow.
    /// Returns the resulting unzoomed point size of the first adjusted span, or `nil` if nothing changed.
    @discardableResult
    public func adjustSelectionFontSize(delta: CGFloat, reset: Bool = false, registerUndo: Bool = true) -> CGFloat? {
        guard isEditable, let storage = textStorage else { return nil }
        let unzoomedSettings = AppSettings(defaultFontSize: settings.defaultFontSize, zoomScale: 1.0)
        let actionName: String = reset ? "Reset Font Size" : (delta > 0 ? "Increase Font Size" : "Decrease Font Size")
        let sel = selectedRange()

        func updatedFontSizeAttributes(from attrs: [NSAttributedString.Key: Any]) -> (attrs: [NSAttributedString.Key: Any], changed: Bool, pointSize: CGFloat) {
            if attrs[.aexusLatexExpression] != nil {
                return (attrs, false, RichNoteConverter.baseFont(for: .body, settings: unzoomedSettings).pointSize)
            }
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
            let basePt = RichNoteConverter.baseFont(for: style, settings: unzoomedSettings).pointSize
            let minDelta = Self.minSelectionFontPointSize - basePt
            let maxDelta = Self.maxSelectionFontPointSize - basePt
            let rawNext: CGFloat = reset ? 0 : max(minDelta, min(maxDelta, run.fontSizeDelta + delta))
            let snappedNext: CGFloat = abs(rawNext) < 0.01 ? 0 : ((rawNext * 2.0).rounded() / 2.0)
            let changed = abs(snappedNext - run.fontSizeDelta) > 0.001
            run.fontSizeDelta = snappedNext
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            return (updated, changed, basePt + snappedNext)
        }

        if sel.length == 0 {
            let result = updatedFontSizeAttributes(from: typingAttributes)
            guard result.changed else { return nil }
            let previousTypingAttrs = typingAttributes
            typingAttributes = result.attrs
            if registerUndo, let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return result.pointSize
        }

        guard NSMaxRange(sel) <= storage.length else { return nil }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        var anyChanged = false
        var reportedPointSize: CGFloat?

        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let res = updatedFontSizeAttributes(from: attrs)
            newSlices.append((spanRange, res.attrs))
            if res.changed {
                anyChanged = true
                if reportedPointSize == nil {
                    reportedPointSize = res.pointSize
                }
            }
        }

        guard anyChanged else { return nil }

        applyAttributeSlices(
            newSlices,
            actionName: actionName,
            registerUndo: registerUndo
        )
        return reportedPointSize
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
                replaceStorageWithParagraphs(
                    paragraphs,
                    preservingSelection: true,
                    targetParagraphIndex: info.index,
                    registerUndo: true,
                    actionName: "Clear Formatting"
                )
                emitDocumentChange()
            } else {
                typingAttributes = RichNoteConverter.baseAttributes(for: .body, settings: settings)
                publishActiveFormattingState()
            }
            return
        }

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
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
            newSlices.append((spanRange, clean))
        }
        applyAttributeSlices(newSlices, actionName: "Clear Formatting", registerUndo: true)
    }

    private func applyParagraphStyleToSelection(_ style: ParagraphStyle) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].style = style
            if style != .checklist {
                paragraphs[i].isChecked = false
                paragraphs[i].taskMeta = nil
            }
            if style != .heading && style != .subheading {
                paragraphs[i].isCollapsed = false
            }
            if style != .monostyled {
                paragraphs[i].codeLanguage = nil
            }
        }
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: "Paragraph Style"
        )
        emitDocumentChange()
    }

    private func applyAlignmentToSelection(_ alignment: ParagraphAlignment) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].alignment = alignment
        }
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: "Text Alignment"
        )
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
            let now = Date()
            for i in selectedIndices {
                paragraphs[i].isChecked = newState
                var meta = paragraphs[i].taskMeta ?? TaskMetadata()
                meta.completedAt = newState ? now : nil
                paragraphs[i].taskMeta = meta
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
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: "Toggle Checklist"
        )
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
            replaceStorageWithParagraphs(
                paragraphs,
                preservingSelection: true,
                registerUndo: true,
                actionName: delta > 0 ? "Indent" : "Outdent"
            )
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
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: "Move Line Up")
            selectParagraph(at: first - 1)
        } else if direction > 0 {
            guard last + 1 < paragraphs.count else { return }
            let moved = paragraphs.remove(at: last + 1)
            paragraphs.insert(moved, at: first)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: "Move Line Down")
            selectParagraph(at: first + 1)
        }
        emitDocumentChange()
    }

    private enum ParagraphCaretPlacement {
        case start
        case end
    }

    private struct EditorDocumentSnapshot {
        let paragraphs: [RichParagraph]
        let selectedRange: NSRange
    }

    private func registerUndoSnapshot(_ snapshot: EditorDocumentSnapshot, actionName: String?) {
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

    private func selectParagraph(
        at index: Int,
        placement: ParagraphCaretPlacement = .end,
        preservingTypingAttributes: [NSAttributedString.Key: Any]? = nil
    ) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: preservingTypingAttributes ?? effectiveTrailingParagraphAttributes
        )
        guard infos.indices.contains(index) else { return }
        let targetLoc: Int
        switch placement {
        case .start:
            targetLoc = infos[index].contentRange.location
        case .end:
            targetLoc = NSMaxRange(infos[index].contentRange)
        }
        setSelectedRange(NSRange(location: targetLoc, length: 0))
        if let preservingTypingAttributes {
            typingAttributes = preservingTypingAttributes
        }
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
    }

    private func convertParagraph(
        _ info: ParagraphLayoutInfo,
        to style: ParagraphStyle,
        isChecked: Bool,
        indentLevel: Int? = nil,
        codeLanguage: String?,
        clearContent: Bool,
        caretPlacement: ParagraphCaretPlacement = .end,
        registerUndo: Bool = true,
        actionName: String? = "Format Paragraph"
    ) {
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(info.index) else { return }
        paragraphs[info.index].style = style
        paragraphs[info.index].isChecked = style == .checklist ? isChecked : false
        if style != .checklist {
            paragraphs[info.index].taskMeta = nil
        }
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
            alignment: targetParagraph.alignment,
            taskMeta: targetParagraph.style == .checklist ? targetParagraph.taskMeta : nil
        )
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: false,
            targetParagraphIndex: info.index,
            registerUndo: registerUndo,
            actionName: actionName
        )
        selectParagraph(at: info.index, placement: caretPlacement, preservingTypingAttributes: targetBase)
        emitDocumentChange()
    }

    private func replaceStorageWithParagraphs(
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

    /// Re-applies paragraph-level metadata (`style`, `indent`, `isChecked`, `paragraphStyle`, etc.) to `range`
    /// while preserving intentional inline run traits (`isBold`, `isItalic`, `textColorHex`, `highlight`, `link`,
    /// `tagName`, `fontSizeDelta`, `latexExpression`) and cleanly removing stale checked-checklist strikethrough.
    private func applyParagraphStyleAttributes(
        _ base: [NSAttributedString.Key: Any],
        to range: NSRange,
        in storage: NSTextStorage,
        style: ParagraphStyle
    ) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let isChecked = (base[.aexusIsChecked] as? Bool) ?? false
        var updatedSlices: [(NSRange, [NSAttributedString.Key: Any])] = []

        storage.enumerateAttributes(in: range, options: []) { spanAttrs, spanRange, _ in
            if (spanAttrs[.aexusMathResultOverlay] as? Bool) == true {
                var overlay = spanAttrs
                for key: NSAttributedString.Key in [
                    .aexusParagraphStyle, .aexusParagraphId, .aexusIsChecked,
                    .aexusIndentLevel, .aexusIsCollapsed, .aexusParagraphAlignment, .paragraphStyle
                ] {
                    if let val = base[key] { overlay[key] = val }
                }
                updatedSlices.append((spanRange, overlay))
                return
            }
            if let expr = spanAttrs[.aexusLatexExpression] as? String, !expr.isEmpty {
                let rebuilt = RichNoteConverter.makeInlineLaTeXAttributedString(
                    expression: expr,
                    paragraphStyle: style,
                    paragraphBase: base,
                    settings: settings
                )
                updatedSlices.append((spanRange, rebuilt.attributes(at: 0, effectiveRange: nil)))
                return
            }
            let run = extractRunForFormatting(from: spanAttrs)
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            updatedSlices.append((spanRange, updated))
        }

        for (spanRange, attrs) in updatedSlices {
            storage.setAttributes(attrs, range: spanRange)
        }
    }

    /// When Backspace / Forward Delete / Cut merges two paragraphs of different styles (e.g. `.body` + `.title`,
    /// or `.body` + checked `.checklist`), harmonizes paragraph-level attributes across the merged line while
    /// preserving each span's inline formatting.
    private func normalizeActiveParagraphAfterMergeIfNeeded() {
        guard let storage = textStorage, storage.length > 0, let info = activeParagraphInfo() else { return }
        guard info.fullRange.length > 0, NSMaxRange(info.fullRange) <= storage.length else { return }

        var needsNormalization = false
        let expectedStyle = info.style.rawValue
        let expectedId = info.id.uuidString
        let expectedIndent = info.indentLevel
        let expectedChecked = info.isChecked

        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, _, stop in
            let s = (attrs[.aexusParagraphStyle] as? String) ?? ParagraphStyle.body.rawValue
            let pid = attrs[.aexusParagraphId] as? String
            let ind = (attrs[.aexusIndentLevel] as? Int) ?? 0
            let chk = (attrs[.aexusIsChecked] as? Bool) ?? false
            if s != expectedStyle || pid != expectedId || ind != expectedIndent || chk != expectedChecked {
                needsNormalization = true
                stop.pointee = true
            }
        }
        guard needsNormalization else { return }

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
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, spanRange, _ in
            previousSlices.append((spanRange, attrs))
        }
        isUpdatingInternally = true
        storage.beginEditing()
        if info.contentRange.length > 0 {
            applyParagraphStyleAttributes(base, to: info.contentRange, in: storage, style: info.style)
        }
        if NSMaxRange(info.fullRange) > NSMaxRange(info.contentRange) {
            let nlRange = NSRange(location: NSMaxRange(info.contentRange), length: NSMaxRange(info.fullRange) - NSMaxRange(info.contentRange))
            storage.setAttributes(base, range: nlRange)
        }
        storage.endEditing()
        isUpdatingInternally = false
        if let undoManager = self.undoManager, !undoManager.isUndoing && !undoManager.isRedoing && !previousSlices.isEmpty {
            undoManager.registerUndo(withTarget: self) { target in
                target.applyAttributeSlices(previousSlices, actionName: "Delete", registerUndo: true)
            }
        }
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

    // MARK: - Clipboard (Images, Files, Markdown, LaTeX, Lossless Rich Copy/Paste) & Drag-and-Drop

    public static let aexusParagraphsPasteboardType = NSPasteboard.PasteboardType("com.aexus.notes.paragraphs")
    private static let jpegPasteboardType = NSPasteboard.PasteboardType("public.jpeg")
    private static let heicPasteboardType = NSPasteboard.PasteboardType("public.heic")
    private static let webpPasteboardType = NSPasteboard.PasteboardType("org.webmproject.webp")
    private static let gifPasteboardType = NSPasteboard.PasteboardType("com.compuserve.gif")

    private struct AexusClipboardPayload: Codable {
        let paragraphs: [RichParagraph]
        let isInlineFragment: Bool
        let endsWithNewline: Bool
    }

    public struct ExtractedPasteboardImage: Sendable {
        public let data: Data
        public let fileExtension: String
        public let mimeType: String
        public let utTypeIdentifier: String
    }

    public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) {
            return isEditable && (undoManager?.canUndo == true)
        }
        if item.action == #selector(redo(_:)) {
            return isEditable && (undoManager?.canRedo == true)
        }
        if item.action == #selector(paste(_:)) {
            return isEditable && Self.pasteboardHasImportableContent(.general)
        }
        if item.action == #selector(pasteAsPlainText(_:)) {
            return isEditable && Self.extractPlainText(from: .general) != nil
        }
        return super.validateUserInterfaceItem(item)
    }

    public static func pasteboardHasImportableContent(_ pb: NSPasteboard) -> Bool {
        if pb.data(forType: aexusParagraphsPasteboardType) != nil { return true }
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return true }
        if extractImageData(from: pb) != nil { return true }
        if pb.string(forType: .string) != nil { return true }
        if pb.data(forType: .rtf) != nil || pb.data(forType: .rtfd) != nil || pb.data(forType: .html) != nil { return true }
        return false
    }

    private static func looksLikeSingleImageReference(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains("\n") else { return false }
        let lower = text.lowercased()
        if lower.hasPrefix("data:image/") {
            return true
        }
        let pathPortion: String
        if let url = URL(string: text), !url.path.isEmpty {
            pathPortion = url.path.lowercased()
        } else {
            pathPortion = lower.split(separator: "?").first.map(String.init) ?? lower
        }
        let imageExtensions = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".heif", ".tiff", ".tif", ".bmp", ".svg"]
        return imageExtensions.contains(where: { pathPortion.hasSuffix($0) })
    }

    /// Extracts raw image bytes from a pasteboard (screenshots, copied browser/WeChat/Preview/Figma images),
    /// while safely avoiding hijacking rich multi-line text copies or normal webpage URLs that carry incidental preview TIFFs.
    public static func extractImageData(from pb: NSPasteboard, ignoreTextGuard: Bool = false) -> ExtractedPasteboardImage? {
        if !ignoreTextGuard {
            if pb.data(forType: aexusParagraphsPasteboardType) != nil {
                return nil
            }
            let hasExplicitBitmap = pb.data(forType: .png) != nil
                || pb.data(forType: jpegPasteboardType) != nil
                || pb.data(forType: heicPasteboardType) != nil
                || pb.data(forType: webpPasteboardType) != nil
                || pb.data(forType: gifPasteboardType) != nil
            let hasTiffOrNSImage = hasExplicitBitmap
                || pb.data(forType: .tiff) != nil
                || pb.canReadObject(forClasses: [NSImage.self], options: nil)
            guard hasTiffOrNSImage else { return nil }

            let plainText = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasRTFOrHTML = pb.data(forType: .rtf) != nil || pb.data(forType: .rtfd) != nil || pb.data(forType: .html) != nil

            let treatAsImage: Bool
            if plainText.isEmpty && !hasRTFOrHTML {
                treatAsImage = true
            } else if !hasRTFOrHTML && looksLikeSingleImageReference(plainText) {
                treatAsImage = true
            } else {
                treatAsImage = false
            }
            guard treatAsImage else { return nil }
        }

        if let png = pb.data(forType: .png), !png.isEmpty {
            return ExtractedPasteboardImage(data: png, fileExtension: "png", mimeType: "image/png", utTypeIdentifier: UTType.png.identifier)
        }
        if let jpg = pb.data(forType: jpegPasteboardType), !jpg.isEmpty {
            return ExtractedPasteboardImage(data: jpg, fileExtension: "jpg", mimeType: "image/jpeg", utTypeIdentifier: UTType.jpeg.identifier)
        }
        if let heic = pb.data(forType: heicPasteboardType), !heic.isEmpty {
            return ExtractedPasteboardImage(data: heic, fileExtension: "heic", mimeType: "image/heic", utTypeIdentifier: "public.heic")
        }
        if let webp = pb.data(forType: webpPasteboardType), !webp.isEmpty {
            return ExtractedPasteboardImage(data: webp, fileExtension: "webp", mimeType: "image/webp", utTypeIdentifier: "org.webmproject.webp")
        }
        if let gif = pb.data(forType: gifPasteboardType), !gif.isEmpty {
            return ExtractedPasteboardImage(data: gif, fileExtension: "gif", mimeType: "image/gif", utTypeIdentifier: UTType.gif.identifier)
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           !png.isEmpty {
            return ExtractedPasteboardImage(data: png, fileExtension: "png", mimeType: "image/png", utTypeIdentifier: UTType.png.identifier)
        }
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           !png.isEmpty {
            return ExtractedPasteboardImage(data: png, fileExtension: "png", mimeType: "image/png", utTypeIdentifier: UTType.png.identifier)
        }
        return nil
    }

    /// Extracts clean normalized plain text from `.string`, or falls back to sanitized `.rtfd` / `.rtf` / `.html`
    /// so external rich formats NEVER inject foreign fonts, hardcoded black/white colors, or broken indents.
    private static func extractPlainText(from pb: NSPasteboard) -> String? {
        let raw: String?
        if let str = pb.string(forType: .string) {
            raw = str
        } else if let rtfd = pb.data(forType: .rtfd),
                  let attr = NSAttributedString(rtfd: rtfd, documentAttributes: nil) {
            raw = attr.string
        } else if let rtf = pb.data(forType: .rtf),
                  let attr = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            raw = attr.string
        } else if let html = pb.data(forType: .html),
                  let attr = try? NSAttributedString(
                    data: html,
                    options: [
                        .documentType: NSAttributedString.DocumentType.html,
                        .characterEncoding: String.Encoding.utf8.rawValue
                    ],
                    documentAttributes: nil
                  ) {
            raw = attr.string
        } else {
            raw = nil
        }
        guard let raw else { return nil }
        return raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    private func writeSelectionToPasteboard(_ pb: NSPasteboard, range sel: NSRange) {
        guard sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length else { return }
        let sub = storage.attributedSubstring(from: sel)
        let rawStr = sub.string
        let containsNewline = rawStr.contains("\n")
        let endsWithNewline = rawStr.hasSuffix("\n")

        // Avoid inventing a phantom styled trailing paragraph when a selection ends with `\n` (e.g. triple-click)
        let paragraphs: [RichParagraph]
        if rawStr == "\n" {
            paragraphs = [RichParagraph(style: .body, runs: [TextRun(text: "")])]
        } else if endsWithNewline {
            let trimmedSub = sub.attributedSubstring(from: NSRange(location: 0, length: sub.length - 1))
            paragraphs = RichNoteConverter.toParagraphs(from: trimmedSub)
        } else {
            paragraphs = RichNoteConverter.toParagraphs(from: sub)
        }

        // Single-line selection (even if user dragged past line end or triple-clicked including the single trailing `\n`)
        // is an inline fragment: pasting it MUST insert inline at the caret adopting the destination paragraph's style,
        // NEVER cloning `.numberedList` / `.title` / `.heading` block styles or spawning an unwanted new list item!
        let isSingleLineWithOptionalTrailingNewline = paragraphs.count == 1
            && !(rawStr == "\n")
            && (!containsNewline || (endsWithNewline && !paragraphs[0].plainText.isEmpty))
        let isInlineFragment = isSingleLineWithOptionalTrailingNewline
        let effectiveEndsWithNewline = isInlineFragment ? false : endsWithNewline
        let payload = AexusClipboardPayload(
            paragraphs: paragraphs,
            isInlineFragment: isInlineFragment,
            endsWithNewline: effectiveEndsWithNewline
        )

        // Build clean plain text preserving inline LaTeX (`$...$`) and Math Notes answers (`= 4`)
        var plainText = paragraphs.map { p in
            p.runs.map { run in
                if let latex = run.latexExpression, !latex.isEmpty {
                    return "$\(latex)$"
                }
                if let mathResult = run.mathResult, !mathResult.isEmpty,
                   run.text.trimmingCharacters(in: .whitespaces).hasSuffix("=") {
                    return "\(run.text) \(mathResult)"
                }
                return run.text
            }.joined()
        }.joined(separator: "\n")
        if endsWithNewline {
            plainText += "\n"
        }

        let hasInlineLaTeX = paragraphs.contains { p in
            p.runs.contains { ($0.latexExpression?.isEmpty == false) }
        }

        pb.clearContents()
        pb.setString(plainText, forType: .string)
        if let encoded = try? JSONEncoder().encode(payload) {
            pb.setData(encoded, forType: Self.aexusParagraphsPasteboardType)
        }
        if !hasInlineLaTeX,
           let rtf = try? sub.data(from: NSRange(location: 0, length: sub.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
    }

    public override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length else {
            super.copy(sender)
            return
        }
        writeSelectionToPasteboard(.general, range: sel)
    }

    /// Public helper so tests can copy the active selection into an isolated `NSPasteboard`.
    public func copySelection(to pb: NSPasteboard) {
        let sel = selectedRange()
        guard sel.length > 0 else { return }
        writeSelectionToPasteboard(pb, range: sel)
    }

    public override func cut(_ sender: Any?) {
        guard isEditable else { return }
        let sel = selectedRange()
        guard sel.length > 0 else { return }
        copy(sender)
        deleteBackward(sender)
    }

    public override func paste(_ sender: Any?) {
        guard isEditable else { return }
        _ = pasteFromPasteboard(.general)
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable else { return }
        if let normalized = Self.extractPlainText(from: .general) {
            insertPlainTextMatchingParagraphStyle(normalized)
        }
    }

    /// Processes a pasteboard through the native media / lossless-rich / Markdown / LaTeX / clean plain-text pipeline.
    /// Guarantees inline fragments ALWAYS paste at the exact caret adopting the destination block style, multi-line
    /// rich text splits cleanly at the caret with Undo support, and external RTF/HTML never injects foreign styles.
    @discardableResult
    public func pasteFromPasteboard(_ pb: NSPasteboard) -> Bool {
        guard isEditable else { return false }

        let activeInfo = activeParagraphInfo()
        let isInCodeBlock = (activeInfo?.style == .monostyled)

        // 1. Internal Aexus clipboard payload (lossless inline runs + clean multi-paragraph insertion at caret)
        if let data = pb.data(forType: Self.aexusParagraphsPasteboardType) {
            let payload: AexusClipboardPayload?
            if let decoded = try? JSONDecoder().decode(AexusClipboardPayload.self, from: data) {
                payload = decoded
            } else if let legacyParagraphs = try? JSONDecoder().decode([RichParagraph].self, from: data),
                      !legacyParagraphs.isEmpty {
                payload = AexusClipboardPayload(
                    paragraphs: legacyParagraphs,
                    isInlineFragment: legacyParagraphs.count == 1,
                    endsWithNewline: false
                )
            } else {
                payload = nil
            }

            if let payload, !payload.paragraphs.isEmpty {
                if isInCodeBlock {
                    var plain = payload.paragraphs.map(\.plainText).joined(separator: "\n")
                    if payload.endsWithNewline { plain += "\n" }
                    insertPlainTextMatchingParagraphStyle(plain)
                    return true
                }
                insertRichParagraphsAtSelection(
                    payload.paragraphs,
                    isInlineFragment: payload.isInlineFragment,
                    endsWithNewline: payload.endsWithNewline,
                    forcePlainStyle: false,
                    actionName: "Paste"
                )
                return true
            }
        }

        // 2. Finder files (images, PDFs, documents) & raw clipboard images (screenshots, browser/WeChat/Figma images)
        if importPasteboardMedia(from: pb, ignoreTextGuard: false) {
            return true
        }

        // 3. External Text (`.string` or sanitized `.rtfd`/`.rtf`/`.html`) + Intelligent Markdown/LaTeX paste
        if let rawNormalized = Self.extractPlainText(from: pb) {
            if isInCodeBlock {
                insertPlainTextMatchingParagraphStyle(rawNormalized)
                return true
            }

            // If user copied a single external line with an incidental trailing `\n` (e.g. `"hello\n"` or `"**bold**\n"`),
            // trim that trailing newline so pasting never spawns an unwanted empty 3rd paragraph.
            let isSingleLineWithTrailingNewline = rawNormalized.hasSuffix("\n")
                && rawNormalized != "\n"
                && !String(rawNormalized.dropLast()).contains("\n")
                && !String(rawNormalized.dropLast()).isEmpty
            let normalized = isSingleLineWithTrailingNewline ? String(rawNormalized.dropLast()) : rawNormalized

            if ImportExportService.looksLikeMarkdownOrLaTeX(normalized) {
                let isSingleLine = !normalized.contains("\n")
                let currentLineText: String = {
                    guard let storage = textStorage, let info = activeInfo else { return "" }
                    return (storage.string as NSString).substring(with: info.contentRange)
                }()
                let sel = selectedRange()
                let replacingEntireLine = (activeInfo != nil && sel.location == activeInfo!.contentRange.location && NSMaxRange(sel) == NSMaxRange(activeInfo!.contentRange))
                let targetLineEmpty = currentLineText.trimmingCharacters(in: .whitespaces).isEmpty || replacingEntireLine

                let parsed = ImportExportService().parseMarkdown(normalized)
                let hasNonRichBlockSegments = parsed.segments.contains { seg in
                    if case .richText = seg { return false }
                    return true
                }

                // Single-line block-only prefix pasted mid-sentence (e.g. `# comment`, `> foo`, `---`) MUST stay plain text!
                if isSingleLine && !targetLineEmpty {
                    let hasOnlyRichBodyWithInline = !hasNonRichBlockSegments && {
                        if case .richText(_, let paras) = parsed.segments.first,
                           paras.count == 1,
                           paras[0].style == .body {
                            return true
                        }
                        return false
                    }()
                    if hasOnlyRichBodyWithInline,
                       case .richText(_, let paras) = parsed.segments.first {
                        insertRichParagraphsAtSelection(
                            paras,
                            isInlineFragment: true,
                            endsWithNewline: false,
                            forcePlainStyle: false,
                            actionName: "Paste"
                        )
                        return true
                    } else {
                        insertPlainTextMatchingParagraphStyle(normalized)
                        return true
                    }
                }

                if hasNonRichBlockSegments {
                    // Genuine multi-block document (contains GFM Table, Display LaTeX `$$...$$`, or Divider):
                    // delete any active selection first so it never stays orphaned, then splice cleanly!
                    if sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length {
                        isUpdatingInternally = true
                        storage.beginEditing()
                        storage.deleteCharacters(in: sel)
                        storage.endEditing()
                        isUpdatingInternally = false
                        setSelectedRange(NSRange(location: sel.location, length: 0))
                        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                    }
                    emitDocumentChange()
                    onPasteParsedDocument?(parsed)
                    return true
                }

                // Pure rich-text Markdown (headings, lists, bold, links, inline LaTeX):
                // ALWAYS insert directly at the exact caret with full Undo — never scramble via spliceDocument!
                let allParas: [RichParagraph] = parsed.segments.flatMap { seg -> [RichParagraph] in
                    if case .richText(_, let paras) = seg { return paras }
                    return []
                }
                if !allParas.isEmpty {
                    let treatInline = isSingleLine && allParas.count == 1 && allParas[0].style == .body
                    insertRichParagraphsAtSelection(
                        allParas,
                        isInlineFragment: treatInline,
                        endsWithNewline: normalized.hasSuffix("\n"),
                        forcePlainStyle: false,
                        actionName: "Paste"
                    )
                    return true
                }
            }

            // 4. Clean plain text matching active paragraph typography (with unique IDs & smart multi-line styles)
            insertPlainTextMatchingParagraphStyle(normalized)
            return true
        }

        return false
    }

    @discardableResult
    private func importPasteboardMedia(from pb: NSPasteboard, ignoreTextGuard: Bool) -> Bool {
        guard let store = attachmentStore else { return false }

        // Check Finder file URLs first (Finder puts both fileURL AND an icon TIFF on the pasteboard)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            var importedAny = false
            for url in existingURLs {
                if let attachment = try? store.importFile(from: url, noteId: noteId) {
                    onAttachmentAdded?(attachment)
                    importedAny = true
                }
            }
            if importedAny {
                return true
            }
        }

        // Check raw clipboard image data (PNG, JPEG, HEIC, WebP, GIF, TIFF, NSImage)
        if let extracted = Self.extractImageData(from: pb, ignoreTextGuard: ignoreTextGuard) {
            let stamp = Int(Date().timeIntervalSince1970)
            let filename = "Image-\(stamp).\(extracted.fileExtension)"
            if let attachment = try? store.saveData(
                extracted.data,
                noteId: noteId,
                filename: filename,
                kind: .image,
                mimeType: extracted.mimeType,
                utTypeIdentifier: extracted.utTypeIdentifier
            ) {
                onAttachmentAdded?(attachment)
                return true
            }
        }

        return false
    }

    /// Sanitizes copied inline runs when pasting into a destination paragraph:
    /// strips transient math results and (for plain/code paste) all inline traits.
    private func sanitizedRunsForPaste(_ runs: [TextRun], stripInlineFormatting: Bool, targetStyle: ParagraphStyle) -> [TextRun] {
        var result: [TextRun] = []
        for run in runs {
            if stripInlineFormatting || targetStyle == .monostyled {
                let text: String
                if let latex = run.latexExpression, !latex.isEmpty {
                    text = "$\(latex)$"
                } else {
                    text = run.text
                }
                if !text.isEmpty {
                    result.append(TextRun(text: text))
                }
            } else {
                var clean = run
                // Never carry transient fontSizeDelta from a resized snippet unless explicitly desired;
                // preserve semantic inline emphasis, highlight, color, link, tag, and inline LaTeX.
                clean.mathResult = nil
                if clean.latexExpression != nil || !clean.text.isEmpty {
                    result.append(clean)
                }
            }
        }
        return result
    }

    /// Unified, caret-exact, Undo-safe insertion of single- or multi-paragraph content directly into `textStorage`.
    /// - Replaces any active selection `selectedRange()` cleanly.
    /// - Splits the current paragraph at the exact caret position (`prefixRuns` + pasted + `suffixRuns`).
    /// - Inline fragments ALWAYS adopt the destination paragraph's block style (never spawning orphan `.numberedList`/`.title` lines).
    /// - Multi-line pastes assign unique `UUID()`s, place the caret at the exact end of pasted text, synchronize
    ///   `trailingEmptyParagraphAttributes`, redecorate all affected paragraphs, and support full `⌘Z` / `⇧⌘Z`.
    private func insertRichParagraphsAtSelection(
        _ pastedParagraphs: [RichParagraph],
        isInlineFragment: Bool,
        endsWithNewline: Bool,
        forcePlainStyle: Bool,
        actionName: String = "Paste"
    ) {
        guard let storage = textStorage, !pastedParagraphs.isEmpty else { return }

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        let replaceRange = validReplaceRange(nil)
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard !infos.isEmpty else { return }

        let startParaIdx = infos.first(where: {
            replaceRange.location >= $0.fullRange.location && replaceRange.location <= NSMaxRange($0.contentRange)
        })?.index ?? max(0, infos.count - 1)

        let selEnd = NSMaxRange(replaceRange)
        let endParaIdx = infos.first(where: {
            selEnd >= $0.fullRange.location && selEnd <= NSMaxRange($0.contentRange)
        })?.index ?? max(startParaIdx, infos.count - 1)

        let startInfo = infos[startParaIdx]
        let endInfo = infos[endParaIdx]

        // Extract exact prefix runs before `replaceRange.location` and suffix runs after `NSMaxRange(replaceRange)`
        let prefixLen = max(0, replaceRange.location - startInfo.contentRange.location)
        let prefixRuns: [TextRun]
        if prefixLen > 0 && startInfo.contentRange.location + prefixLen <= storage.length {
            let prefixSub = storage.attributedSubstring(from: NSRange(location: startInfo.contentRange.location, length: prefixLen))
            prefixRuns = RichNoteConverter.toParagraphs(from: prefixSub).first?.runs.filter { !$0.text.isEmpty || $0.latexExpression != nil } ?? []
        } else {
            prefixRuns = []
        }

        let suffixLen = max(0, NSMaxRange(endInfo.contentRange) - selEnd)
        let suffixRuns: [TextRun]
        if suffixLen > 0 && selEnd + suffixLen <= storage.length {
            let suffixSub = storage.attributedSubstring(from: NSRange(location: selEnd, length: suffixLen))
            suffixRuns = RichNoteConverter.toParagraphs(from: suffixSub).first?.runs.filter { !$0.text.isEmpty || $0.latexExpression != nil } ?? []
        } else {
            suffixRuns = []
        }

        let hasPrefix = !prefixRuns.isEmpty
        let hasSuffix = !suffixRuns.isEmpty
        let destStyle = startInfo.style
        let destIndent = startInfo.indentLevel
        let destAlign = startInfo.alignment
        let destCodeLang = startInfo.codeLanguage
        let destChecked = startInfo.isChecked
        let targetLineCompletelyEmpty = !hasPrefix && !hasSuffix && startParaIdx == endParaIdx

        var items = pastedParagraphs
        if endsWithNewline {
            if hasSuffix {
                // Preserve the surviving tail paragraph's original style/id when pasting newline-terminated text
                // (e.g. triple-click copy `"LineX\n"` pasted over `"Line0\n"` keeps Line 1's style intact!)
                items.append(RichParagraph(
                    id: endInfo.id,
                    style: endInfo.style,
                    runs: [TextRun(text: "")],
                    isChecked: endInfo.isChecked,
                    indentLevel: endInfo.indentLevel,
                    isCollapsed: endInfo.isCollapsed,
                    codeLanguage: endInfo.codeLanguage,
                    alignment: endInfo.alignment
                ))
            } else {
                let trailingStyle: ParagraphStyle = (destStyle == .monostyled) ? .monostyled : .body
                items.append(RichParagraph(style: trailingStyle, runs: [TextRun(text: "")], codeLanguage: destStyle == .monostyled ? destCodeLang : nil))
            }
        }

        var spliced: [RichParagraph] = []
        var caretOffsetInLastPastedPara = 0

        if isInlineFragment && items.count == 1 {
            // Single-line inline paste: ALWAYS stays inside destination paragraph adopting its block style!
            let pastedRuns = sanitizedRunsForPaste(items[0].runs, stripInlineFormatting: forcePlainStyle, targetStyle: destStyle)
            let beforeCaretRuns = prefixRuns + pastedRuns
            let combinedRuns = beforeCaretRuns + suffixRuns
            let finalRuns = combinedRuns.isEmpty ? [TextRun(text: "")] : combinedRuns

            let para = RichParagraph(
                id: startInfo.id,
                style: destStyle,
                runs: finalRuns,
                isChecked: destStyle == .checklist ? destChecked : false,
                indentLevel: destIndent,
                isCollapsed: (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false,
                codeLanguage: destStyle == .monostyled ? destCodeLang : nil,
                alignment: destAlign
            )
            spliced = [para]

            let prefixAndPastePara = RichParagraph(
                id: startInfo.id,
                style: destStyle,
                runs: beforeCaretRuns.isEmpty ? [TextRun(text: "")] : beforeCaretRuns,
                isChecked: para.isChecked,
                indentLevel: para.indentLevel,
                isCollapsed: para.isCollapsed,
                codeLanguage: para.codeLanguage,
                alignment: para.alignment
            )
            caretOffsetInLastPastedPara = RichNoteConverter.toAttributedString(from: [prefixAndPastePara], settings: settings).length
        } else {
            for (idx, item) in items.enumerated() {
                let isFirst = (idx == 0)
                let isLast = (idx == items.count - 1)

                let paraStyle: ParagraphStyle
                let paraIndent: Int
                let paraChecked: Bool
                let paraCollapsed: Bool
                let paraCodeLang: String?
                let paraAlign: ParagraphAlignment
                let paraId: UUID

                if destStyle == .monostyled {
                    paraStyle = .monostyled
                    paraIndent = destIndent
                    paraChecked = false
                    paraCollapsed = false
                    paraCodeLang = destCodeLang
                    paraAlign = destAlign
                    paraId = isFirst ? startInfo.id : UUID()
                } else if forcePlainStyle {
                    if isFirst {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = destStyle == .checklist ? destChecked : false
                        paraCollapsed = (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false
                        paraCodeLang = destStyle == .monostyled ? destCodeLang : nil
                        paraAlign = destAlign
                        paraId = startInfo.id
                    } else {
                        // Headings/Titles continue as `.body` on subsequent plain lines; lists continue as unchecked same-list!
                        if destStyle == .title || destStyle == .heading || destStyle == .subheading {
                            paraStyle = .body
                            paraIndent = 0
                        } else {
                            paraStyle = destStyle
                            paraIndent = destIndent
                        }
                        paraChecked = false
                        paraCollapsed = false
                        paraCodeLang = nil
                        paraAlign = destAlign
                        paraId = UUID()
                    }
                } else {
                    if isFirst && (hasPrefix || (targetLineCompletelyEmpty && destStyle.isListStyle && item.style == .body)) {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = destStyle == .checklist ? destChecked : false
                        paraCollapsed = (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false
                        paraCodeLang = destStyle == .monostyled ? destCodeLang : nil
                        paraAlign = destAlign
                        paraId = startInfo.id
                    } else if !isFirst && targetLineCompletelyEmpty && destStyle.isListStyle && item.style == .body {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = false
                        paraCollapsed = false
                        paraCodeLang = nil
                        paraAlign = destAlign
                        paraId = UUID()
                    } else {
                        paraStyle = item.style
                        paraIndent = item.indentLevel
                        paraChecked = item.style == .checklist ? item.isChecked : false
                        paraCollapsed = (item.style == .heading || item.style == .subheading) ? item.isCollapsed : false
                        paraCodeLang = item.style == .monostyled ? item.codeLanguage : nil
                        paraAlign = item.alignment
                        paraId = isFirst ? startInfo.id : UUID()
                    }
                }

                let sanitized = sanitizedRunsForPaste(item.runs, stripInlineFormatting: forcePlainStyle, targetStyle: paraStyle)
                let beforeCaretRuns: [TextRun] = isFirst ? (prefixRuns + sanitized) : sanitized
                if isLast {
                    let measurePara = RichParagraph(
                        id: paraId,
                        style: paraStyle,
                        runs: beforeCaretRuns.isEmpty ? [TextRun(text: "")] : beforeCaretRuns,
                        isChecked: paraChecked,
                        indentLevel: paraIndent,
                        isCollapsed: paraCollapsed,
                        codeLanguage: paraCodeLang,
                        alignment: paraAlign
                    )
                    caretOffsetInLastPastedPara = RichNoteConverter.toAttributedString(from: [measurePara], settings: settings).length
                }

                let finalRuns = isLast ? (beforeCaretRuns + suffixRuns) : beforeCaretRuns
                spliced.append(RichParagraph(
                    id: paraId,
                    style: paraStyle,
                    runs: finalRuns.isEmpty ? [TextRun(text: "")] : finalRuns,
                    isChecked: paraChecked,
                    indentLevel: paraIndent,
                    isCollapsed: paraCollapsed,
                    codeLanguage: paraCodeLang,
                    alignment: paraAlign
                ))
            }
        }

        var allParagraphs = beforeSnapshot.paragraphs
        let clampedStart = min(max(0, startParaIdx), max(0, allParagraphs.count - 1))
        let clampedEnd = min(max(clampedStart, endParaIdx), max(0, allParagraphs.count - 1))
        if allParagraphs.isEmpty {
            allParagraphs = spliced
        } else {
            allParagraphs.replaceSubrange(clampedStart...clampedEnd, with: spliced)
        }

        let targetLastParaIdx = clampedStart + spliced.count - 1
        replaceStorageWithParagraphs(
            allParagraphs,
            preservingSelection: false,
            targetParagraphIndex: targetLastParaIdx,
            registerUndo: false
        )

        let updatedInfos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        let newCaret: Int
        if updatedInfos.indices.contains(targetLastParaIdx) {
            let paraStart = updatedInfos[targetLastParaIdx].contentRange.location
            let paraEnd = NSMaxRange(updatedInfos[targetLastParaIdx].contentRange)
            newCaret = min(paraEnd, paraStart + caretOffsetInLastPastedPara)
        } else {
            newCaret = storage.length
        }

        setSelectedRange(NSRange(location: newCaret, length: 0))
        clampSelectionOutOfHiddenRanges()
        if allParagraphs.indices.contains(targetLastParaIdx) {
            let p = allParagraphs[targetLastParaIdx]
            typingAttributes = RichNoteConverter.baseAttributes(
                for: p.style,
                settings: settings,
                paragraphId: p.id,
                isChecked: p.isChecked,
                indentLevel: p.indentLevel,
                isCollapsed: p.isCollapsed,
                codeLanguage: p.codeLanguage,
                alignment: p.alignment
            )
        }

        registerUndoSnapshot(beforeSnapshot, actionName: actionName)
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    private func insertPlainTextMatchingParagraphStyle(_ text: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawEndsWithNewline = normalized.hasSuffix("\n")
        let body = rawEndsWithNewline ? String(normalized.dropLast()) : normalized
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let paragraphs = (lines.isEmpty ? [""] : lines).map { line in
            RichParagraph(style: .body, runs: [TextRun(text: line)])
        }
        // If user copied a single line with an incidental trailing `\n` (e.g. dragged past line end in another app),
        // keep it inline instead of spawning an unwanted extra empty paragraph/list item.
        let suppressSingleTrailingNewline = rawEndsWithNewline
            && normalized != "\n"
            && lines.count == 1
            && !lines[0].isEmpty
        let effectiveEndsWithNewline = suppressSingleTrailingNewline ? false : rawEndsWithNewline
        let isInline = !effectiveEndsWithNewline && paragraphs.count == 1
        insertRichParagraphsAtSelection(
            paragraphs,
            isInlineFragment: isInline,
            endsWithNewline: effectiveEndsWithNewline,
            forcePlainStyle: true,
            actionName: "Paste"
        )
    }

    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [Self.aexusParagraphsPasteboardType, .string, .rtf]
    }

    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let sel = selectedRange()
        guard sel.length > 0 else { return false }
        writeSelectionToPasteboard(pboard, range: sel)
        return pboard.data(forType: type) != nil || pboard.string(forType: type) != nil
    }

    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [Self.aexusParagraphsPasteboardType, .string, .rtf, .rtfd, .html]
    }

    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard isEditable else { return false }
        return pasteFromPasteboard(pboard)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isEditable else { return [] }
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || Self.extractImageData(from: pb, ignoreTextGuard: true) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        if importPasteboardMedia(from: sender.draggingPasteboard, ignoreTextGuard: true) {
            return true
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
            let editTaskTopItem = makeActionItem("Set Category & Due Date…", #selector(ctxEditTaskMetadata(_:)))
            editTaskTopItem.representedObject = checklistIdx
            customItems.append(editTaskTopItem)
        }

        // 4. Checklist Submenu
        let checklistItem = NSMenuItem(title: "Checklist", action: nil, keyEquivalent: "")
        let checklistSubmenu = NSMenu(title: "Checklist")
        checklistSubmenu.addItem(makeActionItem("Toggle Checklist", #selector(ctxToggleChecklist)))
        checklistSubmenu.addItem(makeActionItem("Check All", #selector(ctxCheckAll)))
        checklistSubmenu.addItem(makeActionItem("Uncheck All", #selector(ctxUncheckAll)))
        checklistSubmenu.addItem(makeActionItem("Delete Checked Items", #selector(ctxDeleteChecked)))
        checklistSubmenu.addItem(NSMenuItem.separator())
        let editTaskSubItem = makeActionItem("Set Category & Due Date…", #selector(ctxEditTaskMetadata(_:)))
        editTaskSubItem.representedObject = checklistIdx
        checklistSubmenu.addItem(editTaskSubItem)
        checklistItem.submenu = checklistSubmenu
        customItems.append(checklistItem)

        // 5. Insert Submenu
        let insertItem = NSMenuItem(title: "Insert", action: nil, keyEquivalent: "")
        let insertSubmenu = NSMenu(title: "Insert")
        insertSubmenu.addItem(makeActionItem("Table", #selector(ctxInsertTable)))
        insertSubmenu.addItem(makeActionItem("Sketch", #selector(ctxInsertSketch)))
        insertSubmenu.addItem(makeActionItem("Audio Recording", #selector(ctxInsertAudio)))
        insertSubmenu.addItem(makeActionItem("LaTeX Equation", #selector(ctxInsertLaTeX)))
        insertSubmenu.addItem(makeActionItem("Attachment…", #selector(ctxInsertAttachment)))
        insertSubmenu.addItem(makeActionItem("Divider", #selector(ctxInsertDivider)))
        insertSubmenu.addItem(makeActionItem("Add Link…", #selector(ctxAddLink)))
        insertSubmenu.addItem(NSMenuItem.separator())
        insertSubmenu.addItem(makeActionItem("Database", #selector(ctxInsertDatabase)))
        insertSubmenu.addItem(makeActionItem("Kanban Board", #selector(ctxInsertBoard)))
        insertItem.submenu = insertSubmenu
        customItems.append(insertItem)

        customItems.append(NSMenuItem.separator())

        // Ensure "Paste and Match Style" is always easily reachable right beside standard Paste
        let hasPastePlain = baseMenu.items.contains { $0.action == #selector(pasteAsPlainText(_:)) }
        if !hasPastePlain, Self.extractPlainText(from: .general) != nil {
            let pastePlainItem = NSMenuItem(title: "Paste and Match Style", action: #selector(pasteAsPlainText(_:)), keyEquivalent: "")
            pastePlainItem.target = self
            if let pasteIdx = baseMenu.items.firstIndex(where: { $0.action == #selector(paste(_:)) }) {
                baseMenu.insertItem(pastePlainItem, at: pasteIdx + 1)
            } else {
                customItems.insert(pastePlainItem, at: max(0, customItems.count - 1))
            }
        }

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
                let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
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
    @objc private func ctxEditTaskMetadata(_ sender: Any?) {
        let preferredIdx = (sender as? NSMenuItem)?.representedObject as? Int
        openTaskInspectorForActiveChecklist(preferredParagraphIndex: preferredIdx)
    }
    @objc private func ctxInsertTable() { applyCommand(.insertTable) }
    @objc private func ctxInsertSketch() { applyCommand(.insertSketch) }
    @objc private func ctxInsertAudio() { applyCommand(.insertAudio) }
    @objc private func ctxInsertLaTeX() { applyCommand(.insertLaTeX(nil)) }
    @objc private func ctxInsertAttachment() { applyCommand(.insertAttachment) }
    @objc private func ctxInsertDivider() { applyCommand(.insertDivider) }
    @objc private func ctxInsertDatabase() { applyCommand(.insertDatabase(nil)) }
    @objc private func ctxInsertBoard() { applyCommand(.insertDatabase(.board)) }
    @objc private func ctxAddLink() { onOpenAddLinkRequested?() }
    @objc private func ctxToggleChecklist() { applyCommand(.toggleChecklist) }
    @objc private func ctxCheckAll() { applyCommand(.checkAll) }
    @objc private func ctxUncheckAll() { applyCommand(.uncheckAll) }
    @objc private func ctxDeleteChecked() { applyCommand(.deleteChecked) }

    // MARK: - Private Utilities

    private func activeParagraphInfo() -> ParagraphLayoutInfo? {
        guard let storage = textStorage else { return nil }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        let loc = selectedRange().location
        return infos.first(where: { loc >= $0.fullRange.location && loc <= NSMaxRange($0.contentRange) }) ?? infos.last
    }

    private func selectedParagraphIndices() -> [Int] {
        guard let storage = textStorage else { return [0] }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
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
            let pFullEnd = NSMaxRange(info.fullRange)
            if info.fullRange.length == 0 {
                if sel.location == pStart && selEnd == pStart {
                    result.append(info.index)
                }
            } else if sel.location < pFullEnd && selEnd > pStart {
                // Strictly intersects this paragraph (fixes triple-click / `⇧↓` off-by-one where selEnd == nextLine.pStart)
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
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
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
            alignment: info.alignment,
            taskMeta: info.style == .checklist ? info.taskMeta : nil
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
        context.coordinator.parent = self
        let noteChanged = context.coordinator.lastSyncedNoteId != noteId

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

        wireCallbacks(on: textView, coordinator: context.coordinator)

        let settingsChanged = context.coordinator.lastSyncedSettings != settings
        let contentChanged = context.coordinator.lastSyncedParagraphs != paragraphs

        if noteChanged {
            textView.resetForReusedNote()
        }

        if noteChanged || ((settingsChanged || contentChanged) && !textView.hasMarkedText()) {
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
