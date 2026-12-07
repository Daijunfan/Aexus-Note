import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AexusCore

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
    internal private(set) var taskCategoryById: [UUID: TaskCategory] = [:]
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
    internal var isUpdatingInternally: Bool = false
    private var isInitializingColorPanel: Bool = false
    internal var isCoalescingColorPanelDrag: Bool = false
    internal var colorPanelDragSelectionRange: NSRange?
    private var lastColorPanelDragTimestamp: TimeInterval = 0
    internal private(set) var hoveredChevronParagraphIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    /// Remembers the intended attributes of a trailing empty paragraph (when text ends with `\n`)
    /// so navigating up and back down with arrow keys never mutates a trailing `.body` line into `.title`.
    internal private(set) var trailingEmptyParagraphAttributes: [NSAttributedString.Key: Any]?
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

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLanguageDidChange(_:)),
            name: .aexusLanguageDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .aexusLanguageDidChange, object: nil)
    }

    @objc private func handleLanguageDidChange(_ notification: Notification) {
        needsDisplay = true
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
        flushPendingDocumentChange()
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
    internal var effectiveTrailingParagraphAttributes: [NSAttributedString.Key: Any]? {
        if let trailingEmptyParagraphAttributes {
            return trailingEmptyParagraphAttributes
        }
        return typingAttributes.isEmpty ? nil : typingAttributes
    }

    /// Keeps `trailingEmptyParagraphAttributes` strictly synchronized with the last paragraph whenever
    /// storage is empty or ends with `\n`, eliminating stale ghost list markers (`| 7.`).
    internal func syncTrailingEmptyParagraphAttributes(from paragraphs: [RichParagraph]) {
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
    internal func syncTrailingEmptyParagraphAttributesAfterDirectEdit() {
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
        activeParagraphInfo()?.index ?? 0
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
            let expectedSegmentId = self.segmentId
            DispatchQueue.main.async { [weak self] in
                guard let self, self.segmentId == expectedSegmentId else { return }
                self.invalidateIntrinsicContentSize()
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

    internal func isParagraphHidden(_ info: ParagraphLayoutInfo) -> Bool {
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

    internal func clampSelectionOutOfHiddenRanges() {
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

        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: L10n.t("切换清单", "Toggle Checklist"))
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
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: allChecked ? L10n.t("全部勾选", "Check All") : L10n.t("全部取消勾选", "Uncheck All")
        )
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
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: L10n.t("更新任务", "Update Task"))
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
        replaceStorageWithParagraphs(finalParagraphs, preservingSelection: false, registerUndo: true, actionName: L10n.t("删除已勾选项", "Delete Checked Items"))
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


    private var pendingDocumentEmitWorkItem: DispatchWorkItem?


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
                if caret >= 0, caret <= storage.length {
                    let info = RichNoteConverter.paragraphInfo(
                        in: storage,
                        at: caret,
                        trailingParagraphAttributes: effectiveTrailingParagraphAttributes
                    )
                    if let match = MarkdownSmartInput.prepareInlineMarkdown(
                        in: storage,
                        paragraphRange: info.contentRange,
                        caretLocation: caret
                    ) {
                        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                        isUpdatingInternally = true
                        let newCaret = MarkdownSmartInput.applyInlineMarkdown(
                            match, in: storage, settings: settings
                        )
                        isUpdatingInternally = false
                        breakUndoCoalescing()
                        if let um = undoManager, um.groupsByEvent && um.groupingLevel > 0 {
                            um.endUndoGrouping()
                            um.beginUndoGrouping()
                        }
                        registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("格式化文本", "Format Text"))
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
                if caret >= 0, caret <= storage.length {
                    let info = RichNoteConverter.paragraphInfo(
                        in: storage,
                        at: caret,
                        trailingParagraphAttributes: effectiveTrailingParagraphAttributes
                    )
                    if let match = MarkdownSmartInput.prepareInlineLaTeX(
                        in: storage,
                        paragraphRange: info.contentRange,
                        caretLocation: caret
                    ) {
                        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
                        isUpdatingInternally = true
                        let newCaret = MarkdownSmartInput.applyInlineLaTeX(
                            match, in: storage, settings: settings
                        )
                        isUpdatingInternally = false
                        breakUndoCoalescing()
                        if let um = undoManager, um.groupsByEvent && um.groupingLevel > 0 {
                            um.endUndoGrouping()
                            um.beginUndoGrouping()
                        }
                        registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("插入公式", "Insert Equation"))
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
                        actionName: L10n.t("代码块", "Code Block")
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
                    registerUndoSnapshot(before, actionName: L10n.t("插入公式", "Insert Equation"))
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
                        registerUndoSnapshot(before, actionName: L10n.t("插入公式", "Insert Equation"))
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
                        registerUndoSnapshot(before, actionName: L10n.t("插入公式", "Insert Equation"))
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
                    registerUndoSnapshot(before, actionName: L10n.t("插入分割线", "Insert Divider"))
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
                    actionName: L10n.t("退出列表", "Exit List")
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
            let newInfo = RichNoteConverter.paragraphInfo(
                in: storage,
                at: postLoc,
                trailingParagraphAttributes: nextBase
            )
            if postLoc >= newInfo.fullRange.location && postLoc <= NSMaxRange(newInfo.contentRange) {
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
                actionName: delta > 0 ? L10n.t("缩进代码", "Indent Code") : L10n.t("取消代码缩进", "Outdent Code")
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
                    registerUndoSnapshot(before, actionName: L10n.t("删除计算结果", "Delete Math Result"))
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
                        actionName: L10n.t("移除列表样式", "Remove List Style")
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
                        actionName: L10n.t("正文", "Body")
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
                registerUndoSnapshot(before, actionName: L10n.t("删除计算结果", "Delete Math Result"))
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

    internal func validReplaceRange(_ range: NSRange?) -> NSRange {
        guard let storage = textStorage else { return NSRange(location: 0, length: 0) }
        if let range, range.location >= 0, NSMaxRange(range) <= storage.length {
            return range
        }
        let sel = selectedRange()
        return NSRange(location: min(sel.location, storage.length), length: min(sel.length, max(0, storage.length - sel.location)))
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

        if !isDragging {
            SmartColorPaletteStore.shared.recordUsage(hex: hex, for: .textColor)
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

    // MARK: - Per-Selection Font Size Adjustment (⌘+ / ⌘- / ⌘0 on Selected Text)

    public static let selectionFontSizeStep: CGFloat = 2.0
    public static let minSelectionFontPointSize: CGFloat = 8.0
    public static let maxSelectionFontPointSize: CGFloat = 96.0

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



    public override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length else {
            super.copy(sender)
            return
        }
        writeSelectionToPasteboard(.general, range: sel)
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

        // 1. Inline 1-Click Formatting Bar (B / I / U / S / </> / Tx)
        let activeFormats = currentActiveInlineFormatActions()
        let formatItem = NSMenuItem()
        formatItem.view = AexusInlineFormatMenuView(activeActions: activeFormats, width: 296) { [weak self] action in
            guard let self else { return }
            switch action {
            case .bold: self.applyCommand(.bold)
            case .italic: self.applyCommand(.italic)
            case .underline: self.applyCommand(.underline)
            case .strikethrough: self.applyCommand(.strikethrough)
            case .inlineCode: self.applyCommand(.inlineCode)
            case .clearFormatting: self.applyCommand(.clearFormatting)
            }
        }
        customItems.append(formatItem)

        // 2. Inline Horizontal Text Color Swatch Strip (Reset + Pinned + Frecency + Drag Reorder + Universal Rainbow Wheel)
        let textColorItem = NSMenuItem()
        textColorItem.view = AexusInlineColorStripMenuView(
            title: L10n.t("文字颜色", "Text Color"),
            kind: .textColor,
            activeHex: activeHex,
            width: 296,
            onPickColor: { [weak self] hex in
                self?.applyCommand(.setTextColor(hex))
            },
            onOpenUniversalPicker: { [weak self] in
                self?.applyCommand(.showCustomColorPanel)
            }
        )
        customItems.append(textColorItem)

        // 3. Inline Horizontal Highlight Swatch Strip
        let activeHighlightHex: String? = activeHighlight.flatMap { Self.highlightHex(for: $0) }
        let highlightItem = NSMenuItem()
        highlightItem.view = AexusInlineColorStripMenuView(
            title: L10n.t("高亮", "Highlight"),
            kind: .highlight,
            activeHex: activeHighlightHex,
            width: 296,
            onPickColor: { [weak self] hex in
                guard let self else { return }
                if let hex {
                    self.applyCommand(.highlight(Self.closestHighlightColor(forHex: hex)))
                } else {
                    self.applyCommand(.highlight(nil))
                }
            },
            onOpenUniversalPicker: { [weak self] in
                self?.applyCommand(.showCustomColorPanel)
            }
        )
        customItems.append(highlightItem)
        customItems.append(NSMenuItem.separator())

        // 3. Top-level contextual action when on or near a checklist line
        if let checklistIdx {
            let editTaskTopItem = makeActionItem(L10n.t("设置分类与截止日期…", "Set Category & Due Date…"), #selector(ctxEditTaskMetadata(_:)))
            editTaskTopItem.representedObject = checklistIdx
            customItems.append(editTaskTopItem)
        }

        // 4. Checklist Submenu
        let checklistTitle = L10n.t("清单", "Checklist")
        let checklistItem = NSMenuItem(title: checklistTitle, action: nil, keyEquivalent: "")
        let checklistSubmenu = NSMenu(title: checklistTitle)
        checklistSubmenu.addItem(makeActionItem(L10n.t("切换清单", "Toggle Checklist"), #selector(ctxToggleChecklist)))
        checklistSubmenu.addItem(makeActionItem(L10n.t("全部勾选", "Check All"), #selector(ctxCheckAll)))
        checklistSubmenu.addItem(makeActionItem(L10n.t("全部取消勾选", "Uncheck All"), #selector(ctxUncheckAll)))
        checklistSubmenu.addItem(makeActionItem(L10n.t("删除已勾选项", "Delete Checked Items"), #selector(ctxDeleteChecked)))
        checklistSubmenu.addItem(NSMenuItem.separator())
        let editTaskSubItem = makeActionItem(L10n.t("设置分类与截止日期…", "Set Category & Due Date…"), #selector(ctxEditTaskMetadata(_:)))
        editTaskSubItem.representedObject = checklistIdx
        checklistSubmenu.addItem(editTaskSubItem)
        checklistItem.submenu = checklistSubmenu
        customItems.append(checklistItem)

        // 5. Insert Submenu
        let insertTitle = L10n.t("插入", "Insert")
        let insertItem = NSMenuItem(title: insertTitle, action: nil, keyEquivalent: "")
        let insertSubmenu = NSMenu(title: insertTitle)
        insertSubmenu.addItem(makeActionItem(L10n.t("表格", "Table"), #selector(ctxInsertTable)))
        insertSubmenu.addItem(makeActionItem(L10n.t("手绘涂鸦", "Sketch"), #selector(ctxInsertSketch)))
        insertSubmenu.addItem(makeActionItem(L10n.t("语音录音", "Audio Recording"), #selector(ctxInsertAudio)))
        insertSubmenu.addItem(makeActionItem(L10n.t("LaTeX 公式", "LaTeX Equation"), #selector(ctxInsertLaTeX)))
        insertSubmenu.addItem(makeActionItem(L10n.t("附件…", "Attachment…"), #selector(ctxInsertAttachment)))
        insertSubmenu.addItem(makeActionItem(L10n.t("分割线", "Divider"), #selector(ctxInsertDivider)))
        insertSubmenu.addItem(makeActionItem(L10n.t("添加链接…", "Add Link…"), #selector(ctxAddLink)))
        insertSubmenu.addItem(NSMenuItem.separator())
        insertSubmenu.addItem(makeActionItem(L10n.t("数据库", "Database"), #selector(ctxInsertDatabase)))
        insertSubmenu.addItem(makeActionItem(L10n.t("看板", "Kanban Board"), #selector(ctxInsertBoard)))
        insertItem.submenu = insertSubmenu
        customItems.append(insertItem)

        customItems.append(NSMenuItem.separator())

        // Ensure "Paste and Match Style" is always easily reachable right beside standard Paste
        let hasPastePlain = baseMenu.items.contains { $0.action == #selector(pasteAsPlainText(_:)) }
        if !hasPastePlain, Self.extractPlainText(from: .general) != nil {
            let pastePlainItem = NSMenuItem(title: L10n.t("粘贴并匹配样式", "Paste and Match Style"), action: #selector(pasteAsPlainText(_:)), keyEquivalent: "")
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

    private func currentActiveInlineFormatActions() -> Set<InlineTextFormatAction> {
        var result: Set<InlineTextFormatAction> = []
        let attrs: [NSAttributedString.Key: Any]
        let sel = selectedRange()
        if let storage = textStorage, storage.length > 0 {
            let idx = min(max(0, sel.location), storage.length - 1)
            attrs = storage.attributes(at: idx, effectiveRange: nil)
        } else {
            attrs = typingAttributes
        }
        if let font = attrs[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            if traits.contains(.boldFontMask) { result.insert(.bold) }
            if traits.contains(.italicFontMask) { result.insert(.italic) }
            if font.isFixedPitch { result.insert(.inlineCode) }
        }
        if let u = attrs[.underlineStyle] as? Int, u != 0 { result.insert(.underline) }
        if let s = attrs[.strikethroughStyle] as? Int, s != 0 { result.insert(.strikethrough) }
        return result
    }

    private static func highlightHex(for color: HighlightColor) -> String {
        switch color {
        case .purple: return "#E9D5FF"
        case .pink: return "#FBCFE8"
        case .orange: return "#FED7AA"
        case .mint: return "#BBF7D0"
        case .blue: return "#BFDBFE"
        }
    }

    private static func closestHighlightColor(forHex hex: String) -> HighlightColor {
        let target = AexusInlineColorStripMenuView.nsColor(fromHex: hex).usingColorSpace(.sRGB) ?? .orange
        var best: HighlightColor = .orange
        var bestDist = CGFloat.greatestFiniteMagnitude
        for candidate in HighlightColor.allCases {
            let c = AexusInlineColorStripMenuView.nsColor(fromHex: highlightHex(for: candidate)).usingColorSpace(.sRGB) ?? .yellow
            let dr = target.redComponent - c.redComponent
            let dg = target.greenComponent - c.greenComponent
            let db = target.blueComponent - c.blueComponent
            let dist = dr * dr + dg * dg + db * db
            if dist < bestDist {
                bestDist = dist
                best = candidate
            }
        }
        return best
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

    internal func activeParagraphInfo() -> ParagraphLayoutInfo? {
        guard let storage = textStorage else { return nil }
        return RichNoteConverter.paragraphInfo(
            in: storage,
            at: selectedRange().location,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
    }

    internal func selectedParagraphIndices() -> [Int] {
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


    private func redecorateParagraph(at location: Int) {
        guard let storage = textStorage, location >= 0, location <= storage.length else { return }
        let info = RichNoteConverter.paragraphInfo(
            in: storage,
            at: location,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard location >= info.contentRange.location, location <= NSMaxRange(info.contentRange),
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

    internal func scheduleCoalescedDocumentChange() {
        // Headless unit tests (no attached window) expect immediate synchronous emission.
        guard window != nil else {
            emitDocumentChange()
            return
        }
        pendingDocumentEmitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDocumentEmitWorkItem = nil
            self.emitDocumentChange()
        }
        pendingDocumentEmitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
    }

    /// Pending ordinary edits awaiting their synchronous document callback.
    /// Marked text must be settled separately before a persistence barrier.
    public var hasPendingDocumentChange: Bool {
        pendingDocumentEmitWorkItem != nil
    }

    public func flushPendingDocumentChange() {
        guard let pending = pendingDocumentEmitWorkItem else { return }
        pending.cancel()
        pendingDocumentEmitWorkItem = nil
        emitDocumentChange()
    }

    internal func emitDocumentChange() {
        pendingDocumentEmitWorkItem?.cancel()
        pendingDocumentEmitWorkItem = nil
        let updated = currentParagraphs()
        onParagraphsChange?(updated)
    }
}

