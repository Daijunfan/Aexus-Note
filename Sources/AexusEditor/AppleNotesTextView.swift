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
    public var siblingLinesBefore: [String] = []
    public var siblingLinesAfter: [String] = []

    // MARK: Callbacks
    public var onParagraphsChange: (([RichParagraph]) -> Void)?; public var onFormattingStateChange: ((ActiveFormattingState) -> Void)?
    public var onHeightChange: ((CGFloat) -> Void)?; public var onFocusChange: ((Bool) -> Void)?
    public var onSmartTriggerChange: ((SmartTriggerState?) -> Void)?; public var onTriggerKeyAction: ((SmartTriggerKeyAction) -> Bool)?
    public var onOpenNoteLink: ((UUID) -> Void)?; public var onCreateNoteLink: ((String) -> UUID?)?
    public var onSelectTag: ((String) -> Void)?; public var onAttachmentAdded: ((Attachment) -> Void)?
    public var onInsertDividerRequested: (() -> Void)?; public var onInsertBlockCommand: ((EditorCommand) -> Void)?
    public var onOpenFindRequested: (() -> Void)?; public var onOpenAddLinkRequested: (() -> Void)?
    public var onChecklistToggled: ((UUID, Bool) -> Void)?; public var onRequestTaskInspector: ((UUID, NSRect) -> Void)?
    public var onPasteParsedDocument: ((NoteDocument) -> Void)?; public var onInsertLaTeXBlockRequested: ((String) -> Void)?

    // MARK: Task Chip Hit-Testing Types
    public enum TaskChipKind: Equatable, Sendable { case category, dueDate, priority, flag, inspectorTrigger }
    public struct TaskChipHitRect: Equatable, Sendable { public let paragraphId: UUID; public let kind: TaskChipKind; public let rect: NSRect }

    // MARK: Internal State
    public private(set) var hiddenCharacterRanges: [NSRange] = []; public private(set) var taskChipHitRects: [TaskChipHitRect] = []
    internal private(set) var hoveredChecklistParagraphId: UUID?; private var highlightedParagraphId: UUID?
    private var highlightFadeTimer: Timer?; internal private(set) var lastReportedHeight: CGFloat = 0
    private var lastLayoutWidth: CGFloat = 0; internal var isUpdatingInternally: Bool = false
    private var isInitializingColorPanel: Bool = false; internal var isCoalescingColorPanelDrag: Bool = false
    internal var colorPanelDragSelectionRange: NSRange?; private var lastColorPanelDragTimestamp: TimeInterval = 0
    internal private(set) var hoveredChevronParagraphIndex: Int?; private var trackingAreaRef: NSTrackingArea?
    internal private(set) var trailingEmptyParagraphAttributes: [NSAttributedString.Key: Any]?
    private let dedicatedUndoManager = UndoManager(); private var pendingDocumentEmitWorkItem: DispatchWorkItem?

    public override var undoManager: UndoManager? { delegate?.undoManager?(for: self) ?? dedicatedUndoManager }

    @objc public func undo(_ sender: Any?) { performUndoRedo(isUndo: true) }
    @objc public func redo(_ sender: Any?) { performUndoRedo(isUndo: false) }

    private func performUndoRedo(isUndo: Bool) {
        guard isEditable, !hasMarkedText(), let um = undoManager, (isUndo ? um.canUndo : um.canRedo) else { return }
        if isUndo { um.undo() } else { um.redo() }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        refreshFoldingState(notifyLayout: false)
        recalculateIntrinsicHeight()
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    // MARK: Factory & Init

    public static func makeTextKit1TextView(frame: NSRect = NSRect(x: 0, y: 0, width: 640, height: 120)) -> AppleNotesTextView {
        AppleNotesTextView(frame: frame)
    }

    public override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container); configureTextKit1AndDefaults()
    }
    public override convenience init(frame frameRect: NSRect) {
        let storage = NSTextStorage(), lm = NSLayoutManager(); storage.addLayoutManager(lm)
        let container = NSTextContainer(containerSize: NSSize(width: max(200, frameRect.width), height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.heightTracksTextView = false; lm.addTextContainer(container)
        self.init(frame: frameRect, textContainer: container)
    }
    required init?(coder: NSCoder) { super.init(coder: coder); configureTextKit1AndDefaults() }

    private func configureAccentAppearance() {
        let accent = RichNoteConverter.accentNSColor(from: settings)
        insertionPointColor = accent
        linkTextAttributes = [.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
    }

    private func configureTextKit1AndDefaults() {
        let _ = self.layoutManager
        self.layoutManager?.delegate = self
        clipsToBounds = true; drawsBackground = false; backgroundColor = .clear
        isRichText = true; allowsUndo = true; importsGraphics = false; usesFontPanel = false; usesFindBar = false
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false; isContinuousSpellCheckingEnabled = false; isAutomaticLinkDetectionEnabled = false
        isVerticallyResizable = false; isHorizontallyResizable = false; autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        minSize = NSSize(width: 0, height: 36)
        textContainerInset = NSSize(width: 22, height: 8)
        textContainer?.lineFragmentPadding = 4; textContainer?.widthTracksTextView = true; textContainer?.heightTracksTextView = false
        configureAccentAppearance()
        registerForDraggedTypes([.fileURL, .URL, .png, .tiff, Self.jpegPasteboardType, Self.heicPasteboardType, Self.webpPasteboardType, Self.gifPasteboardType])
        NotificationCenter.default.addObserver(self, selector: #selector(handleLanguageDidChange(_:)), name: .aexusLanguageDidChange, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self, name: .aexusLanguageDidChange, object: nil) }
    @objc private func handleLanguageDidChange(_ notification: Notification) { needsDisplay = true }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshInlineLaTeXAttachmentsForCurrentAppearance()
    }

    private func refreshInlineLaTeXAttachmentsForCurrentAppearance() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var replacements: [(NSRange, LaTeXInlineAttachment)] = []
        storage.enumerateAttribute(.aexusLatexExpression, in: NSRange(location: 0, length: storage.length), options: []) { val, range, _ in
            guard let expr = val as? String, !expr.isEmpty else { return }
            let style = (storage.attribute(.aexusParagraphStyle, at: range.location, effectiveRange: nil) as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let fontSize = max(9.5, RichNoteConverter.baseFont(for: style, settings: settings).pointSize * 1.08)
            replacements.append((range, LaTeXInlineAttachment(expression: expr, fontSize: fontSize, isDark: isDark)))
        }
        guard !replacements.isEmpty else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        for (r, att) in replacements { storage.addAttribute(.attachment, value: att, range: r) }
        storage.endEditing()
        isUpdatingInternally = false
        needsDisplay = true
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - lastLayoutWidth) > 0.5
        super.setFrameSize(newSize)
        if bounds.origin != .zero { setBoundsOrigin(.zero) }
        if widthChanged {
            lastLayoutWidth = newSize.width
            if let tc = textContainer {
                let targetW = max(120, newSize.width - textContainerInset.width * 2)
                if abs(tc.containerSize.width - targetW) > 0.5 { tc.containerSize = NSSize(width: targetW, height: .greatestFiniteMagnitude) }
            }
            recalculateIntrinsicHeight()
        }
    }

    public override func scrollRangeToVisible(_ range: NSRange) {
        super.scrollRangeToVisible(range)
        if bounds.origin != .zero { setBoundsOrigin(.zero) }
        guard let docView = enclosingScrollView?.documentView, let layoutManager, let textContainer, let storage = textStorage else { return }
        layoutManager.ensureLayout(for: textContainer)
        var targetRect: NSRect = .zero
        if storage.length == 0 || (range.location >= storage.length && storage.string.hasSuffix("\n")) {
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 { targetRect = extra.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) }
        } else {
            let safeLoc = max(0, min(range.location, storage.length - 1))
            let safeLen = max(1, min(max(1, range.length), storage.length - safeLoc))
            let gr = layoutManager.glyphRange(forCharacterRange: NSRange(location: safeLoc, length: safeLen), actualCharacterRange: nil)
            if gr.length > 0 { targetRect = layoutManager.boundingRect(forGlyphRange: gr, in: textContainer).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) }
        }
        if targetRect.height > 0 { docView.scrollToVisible(convert(targetRect.insetBy(dx: 0, dy: -24), to: docView)) }
    }

    public override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: computeContentHeight()) }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true); publishActiveFormattingState() }
        return ok
    }

    public override func resignFirstResponder() -> Bool {
        flushPendingDocumentChange()
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false) }
        return ok
    }

    // MARK: - Loading & Exporting Structured Content

    private func baseAttrs(for p: RichParagraph, includeTaskMeta: Bool = false) -> [NSAttributedString.Key: Any] {
        RichNoteConverter.baseAttributes(
            for: p.style, settings: settings, paragraphId: p.id, isChecked: p.isChecked,
            indentLevel: p.indentLevel, isCollapsed: p.isCollapsed, codeLanguage: p.codeLanguage,
            alignment: p.alignment, taskMeta: (includeTaskMeta && p.style == .checklist) ? p.taskMeta : nil
        )
    }

    private func baseAttrs(for info: ParagraphLayoutInfo, includeTaskMeta: Bool = true) -> [NSAttributedString.Key: Any] {
        RichNoteConverter.baseAttributes(
            for: info.style, settings: settings, paragraphId: info.id, isChecked: info.isChecked,
            indentLevel: info.indentLevel, isCollapsed: info.isCollapsed, codeLanguage: info.codeLanguage,
            alignment: info.alignment, taskMeta: (includeTaskMeta && info.style == .checklist) ? info.taskMeta : nil
        )
    }

    public func resetForReusedNote() {
        pendingDocumentEmitWorkItem?.cancel(); pendingDocumentEmitWorkItem = nil
        isUpdatingInternally = true; unmarkText(); isUpdatingInternally = false
        applyFindHighlights(matches: [], activeMatch: nil)
        undoManager?.removeAllActions()
        hoveredChevronParagraphIndex = nil; isCoalescingColorPanelDrag = false; colorPanelDragSelectionRange = nil
        trailingEmptyParagraphAttributes = nil; lastReportedHeight = 0; hiddenCharacterRanges = []
        if bounds.origin != .zero { setBoundsOrigin(.zero) }
    }

    internal func resetLastReportedHeight() { lastReportedHeight = 0 }

    public func loadParagraphs(_ paragraphs: [RichParagraph], settings: AppSettings, resetSelection: Bool = false) {
        self.settings = settings
        configureAccentAppearance()
        if let tc = textContainer, bounds.width > 120 {
            let targetW = max(120, bounds.width - textContainerInset.width * 2)
            if abs(tc.containerSize.width - targetW) > 0.5 { tc.containerSize = NSSize(width: targetW, height: .greatestFiniteMagnitude) }
        }
        let attributed = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)
        let savedSel = selectedRange()

        isUpdatingInternally = true
        textStorage?.beginEditing(); textStorage?.setAttributedString(attributed); textStorage?.endEditing()
        isUpdatingInternally = false

        if resetSelection {
            setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            let maxLoc = textStorage?.length ?? 0
            let loc = min(savedSel.location, maxLoc)
            setSelectedRange(NSRange(location: loc, length: min(savedSel.length, max(0, maxLoc - loc))))
        }

        syncTrailingEmptyParagraphAttributes(from: paragraphs)
        if paragraphs.isEmpty {
            typingAttributes = RichNoteConverter.baseAttributes(for: settings.newNoteStartsWith, settings: settings)
        } else {
            typingAttributes = baseAttrs(for: paragraphs[min(max(0, currentParagraphIndex()), paragraphs.count - 1)])
        }
        if bounds.origin != .zero { setBoundsOrigin(.zero) }
        refreshFoldingState(notifyLayout: true)
        publishActiveFormattingState()
        needsDisplay = true
    }

    internal var effectiveTrailingParagraphAttributes: [NSAttributedString.Key: Any]? {
        trailingEmptyParagraphAttributes ?? (typingAttributes.isEmpty ? nil : typingAttributes)
    }

    internal func syncTrailingEmptyParagraphAttributes(from paragraphs: [RichParagraph]) {
        guard let storage = textStorage, (storage.length == 0 || storage.string.hasSuffix("\n")),
              let last = paragraphs.last, last.plainText.isEmpty else {
            trailingEmptyParagraphAttributes = nil; return
        }
        trailingEmptyParagraphAttributes = baseAttrs(for: last, includeTaskMeta: true)
    }

    internal func syncTrailingEmptyParagraphAttributesAfterDirectEdit() {
        guard let storage = textStorage else { trailingEmptyParagraphAttributes = nil; return }
        if storage.length == 0 {
            guard !typingAttributes.isEmpty else { trailingEmptyParagraphAttributes = nil; return }
            let rawStyle = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? settings.newNoteStartsWith
            let isHeading = rawStyle == .title || rawStyle == .heading || rawStyle == .subheading
            let style = (isHeading && settings.newNoteStartsWith != rawStyle) ? settings.newNoteStartsWith : rawStyle
            let reset = style != rawStyle
            let base = RichNoteConverter.baseAttributes(
                for: style, settings: settings,
                paragraphId: (typingAttributes[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:)) ?? UUID(),
                isChecked: reset ? false : ((typingAttributes[.aexusIsChecked] as? Bool) ?? false),
                indentLevel: reset ? 0 : ((typingAttributes[.aexusIndentLevel] as? Int) ?? 0),
                isCollapsed: reset ? false : ((typingAttributes[.aexusIsCollapsed] as? Bool) ?? false),
                codeLanguage: reset ? nil : (typingAttributes[.aexusCodeLanguage] as? String),
                alignment: (typingAttributes[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading,
                taskMeta: (style == .checklist && !reset) ? RichNoteConverter.decodeTaskMetadata(typingAttributes[.aexusTaskMetadataJSON] as? String) : nil
            )
            trailingEmptyParagraphAttributes = base
            if reset { typingAttributes = base }
            return
        }
        guard storage.string.hasSuffix("\n") else { trailingEmptyParagraphAttributes = nil; return }
        let sel = selectedRange()
        guard sel.length == 0 && sel.location == storage.length && !typingAttributes.isEmpty else { return }

        let prevAttrs = storage.attributes(at: storage.length - 1, effectiveRange: nil)
        let prevId = prevAttrs[.aexusParagraphId] as? String
        let typingId = typingAttributes[.aexusParagraphId] as? String
        if prevId != nil && typingId == prevId {
            if let existing = trailingEmptyParagraphAttributes { typingAttributes = existing; return }
            let prevStyle = (prevAttrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let safeStyle: ParagraphStyle = (prevStyle == .title || prevStyle == .heading || prevStyle == .subheading) ? .body : prevStyle
            let safeBase = RichNoteConverter.baseAttributes(
                for: safeStyle, settings: settings, paragraphId: UUID(), isChecked: false,
                indentLevel: safeStyle == .body ? 0 : ((prevAttrs[.aexusIndentLevel] as? Int) ?? 0),
                isCollapsed: false,
                codeLanguage: safeStyle == .monostyled ? (prevAttrs[.aexusCodeLanguage] as? String) : nil,
                alignment: (prevAttrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
            )
            trailingEmptyParagraphAttributes = safeBase; typingAttributes = safeBase
            return
        }
        let trailingStyle = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let trailingTaskMeta = trailingStyle == .checklist ? RichNoteConverter.decodeTaskMetadata(typingAttributes[.aexusTaskMetadataJSON] as? String) : nil
        trailingEmptyParagraphAttributes = RichNoteConverter.baseAttributes(
            for: trailingStyle,
            settings: settings, paragraphId: typingId.flatMap(UUID.init(uuidString:)) ?? UUID(),
            isChecked: (typingAttributes[.aexusIsChecked] as? Bool) ?? false,
            indentLevel: (typingAttributes[.aexusIndentLevel] as? Int) ?? 0,
            isCollapsed: (typingAttributes[.aexusIsCollapsed] as? Bool) ?? false,
            codeLanguage: typingAttributes[.aexusCodeLanguage] as? String,
            alignment: (typingAttributes[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading,
            taskMeta: trailingTaskMeta
        )
    }

    public func currentParagraphs() -> [RichParagraph] {
        guard let storage = textStorage else { return [RichParagraph(style: .body, runs: [TextRun(text: "")])] }
        return RichNoteConverter.toParagraphs(from: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
    }

    public func currentParagraphIndex() -> Int { activeParagraphInfo()?.index ?? 0 }

    // MARK: - Intrinsic Height Measurement

    public func computeContentHeight() -> CGFloat {
        guard let layoutManager, let textContainer else { return 48 }
        layoutManager.ensureLayout(for: textContainer)
        var bottomY = layoutManager.usedRect(for: textContainer).maxY
        if layoutManager.extraLineFragmentRect.height > 0 { bottomY = max(bottomY, layoutManager.extraLineFragmentRect.maxY) }
        let fallbackStyle: ParagraphStyle = (textStorage?.length ?? 0) == 0 ? settings.newNoteStartsWith : .body
        let minH = max(38, ceil(RichNoteConverter.baseFont(for: fallbackStyle, settings: settings).pointSize * 1.35 + textContainerInset.height * 2 + 2))
        return max(minH, ceil(bottomY + textContainerInset.height * 2 + 2))
    }

    public func recalculateIntrinsicHeight() {
        let newH = computeContentHeight()
        if superview == nil && abs(frame.height - newH) > 0.5 { setFrameSize(NSSize(width: frame.width, height: newH)) }
        if abs(newH - lastReportedHeight) > 0.5 {
            lastReportedHeight = newH
            let expectedSegId = segmentId
            DispatchQueue.main.async { [weak self] in
                guard let self, self.segmentId == expectedSegId else { return }
                self.invalidateIntrinsicContentSize()
                self.onHeightChange?(newH)
            }
        }
    }

    // MARK: - NSLayoutManagerDelegate (Collapsible Headings Folding)

    public func layoutManager(
        _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont, forGlyphRange glyphRange: NSRange
    ) -> Int {
        let count = glyphRange.length
        guard !hiddenCharacterRanges.isEmpty, count > 0 else { return 0 }
        guard (0..<count).contains(where: { isCharacterIndexHidden(charIndexes[$0]) }) else { return 0 }
        var mGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
        var mProps = Array(UnsafeBufferPointer(start: props, count: count))
        for i in 0..<count where isCharacterIndexHidden(charIndexes[i]) { mGlyphs[i] = CGGlyph(0); mProps[i] = .null }
        layoutManager.setGlyphs(mGlyphs, properties: mProps, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        return count
    }

    private func isCharacterIndexHidden(_ idx: Int) -> Bool {
        hiddenCharacterRanges.contains { idx >= $0.location && idx < NSMaxRange($0) }
    }

    internal func isParagraphHidden(_ info: ParagraphLayoutInfo) -> Bool {
        info.fullRange.length > 0 && isCharacterIndexHidden(info.fullRange.location)
    }

    public func refreshFoldingState(notifyLayout: Bool = true) {
        guard let storage = textStorage else { return }
        let updated = RichNoteConverter.hiddenCharacterRanges(in: storage)
        let changed = updated != hiddenCharacterRanges
        hiddenCharacterRanges = updated
        guard changed || notifyLayout else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        if fullRange.length > 0 {
            layoutManager?.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
            layoutManager?.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        }
        if let tc = textContainer { layoutManager?.ensureLayout(for: tc) }
        needsDisplay = true
        recalculateIntrinsicHeight()
    }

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
            storage.beginEditing(); storage.addAttribute(.aexusIsCollapsed, value: newCollapsed, range: info.fullRange); storage.endEditing()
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
        for info in infos where (info.style == .heading || info.style == .subheading) && info.isCollapsed != collapsed && info.fullRange.length > 0 {
            storage.addAttribute(.aexusIsCollapsed, value: collapsed, range: info.fullRange)
            changed = true
        }
        storage.endEditing()
        isUpdatingInternally = false
        if changed { refreshFoldingState(notifyLayout: true); clampSelectionOutOfHiddenRanges(); emitDocumentChange() }
    }

    internal func clampSelectionOutOfHiddenRanges() {
        let sel = selectedRange()
        guard sel.length == 0, isCharacterIndexHidden(sel.location),
              let range = hiddenCharacterRanges.first(where: { sel.location >= $0.location && sel.location < NSMaxRange($0) }) else { return }
        setSelectedRange(NSRange(location: max(0, range.location - 1), length: 0))
    }

    // MARK: - Interactive Checklists & Auto-Sort

    @discardableResult
    public func toggleChecklistItem(atParagraphIndex paragraphIndex: Int) -> Bool {
        guard textStorage != nil else { return false }
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(paragraphIndex), paragraphs[paragraphIndex].style == .checklist else { return false }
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
        let targetIndices = checklistGroupIndices(in: paragraphs, around: currentParagraphIndex())
        guard !targetIndices.isEmpty else { return }
        let now = Date()
        var changedItems: [(UUID, Bool)] = []
        for i in targetIndices where paragraphs[i].isChecked != allChecked {
            paragraphs[i].isChecked = allChecked
            var meta = paragraphs[i].taskMeta ?? TaskMetadata()
            meta.completedAt = allChecked ? now : nil
            paragraphs[i].taskMeta = meta
            changedItems.append((paragraphs[i].id, allChecked))
        }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: allChecked ? L10n.t("全部勾选", "Check All") : L10n.t("全部取消勾选", "Uncheck All"))
        emitDocumentChange()
        for (itemId, checked) in changedItems { onChecklistToggled?(itemId, checked) }
    }

    public func updateTaskMetadata(for paragraphId: UUID, mutate: (inout TaskMetadata) -> Void) {
        guard textStorage != nil else { return }
        var paragraphs = currentParagraphs()
        guard let idx = paragraphs.firstIndex(where: { $0.id == paragraphId && $0.style == .checklist }) else { return }
        var meta = paragraphs[idx].taskMeta ?? TaskMetadata()
        mutate(&meta)
        guard paragraphs[idx].taskMeta != meta else { return }
        paragraphs[idx].taskMeta = meta
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: L10n.t("更新任务", "Update Task"))
        emitDocumentChange()
    }

    public func openTaskInspectorForActiveChecklist(preferredParagraphIndex: Int? = nil) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
        let targetInfo: ParagraphLayoutInfo?
        if let p = preferredParagraphIndex, infos.indices.contains(p), infos[p].style == .checklist {
            targetInfo = infos[p]
        } else {
            let sel = selectedParagraphIndices()
            if let m = sel.first(where: { infos.indices.contains($0) && infos[$0].style == .checklist }) { targetInfo = infos[m] }
            else if let anchor = preferredParagraphIndex ?? sel.first {
                targetInfo = [anchor - 1, anchor + 1].first(where: { infos.indices.contains($0) && infos[$0].style == .checklist }).map { infos[$0] }
            } else { targetInfo = nil }
        }
        guard let info = targetInfo else { return }
        if let hit = taskChipHitRects.first(where: { $0.paragraphId == info.id }) { onRequestTaskInspector?(info.id, hit.rect); return }
        let anchorRect: NSRect = firstLineMetrics(for: info).map {
            NSRect(x: max(textContainerOrigin.x, textContainerOrigin.x + (textContainer?.containerSize.width ?? bounds.width) - 26), y: $0.capMidY - 9, width: 22, height: 18)
        } ?? NSRect(x: bounds.midX, y: bounds.midY, width: 22, height: 18)
        onRequestTaskInspector?(info.id, anchorRect)
    }

    public func scrollToParagraph(_ paragraphId: UUID) {
        guard let storage = textStorage,
              let info = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes).first(where: { $0.id == paragraphId }) else { return }
        let loc = min(info.contentRange.location, storage.length)
        setSelectedRange(NSRange(location: loc, length: 0))
        scrollRangeToVisible(info.fullRange.length > 0 ? info.fullRange : NSRange(location: loc, length: 0))
        highlightedParagraphId = paragraphId
        needsDisplay = true
        highlightFadeTimer?.invalidate()
        highlightFadeTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.highlightedParagraphId == paragraphId else { return }
                self.highlightedParagraphId = nil; self.needsDisplay = true
            }
        }
    }

    public func deleteCheckedChecklistItems() {
        let paragraphs = currentParagraphs()
        let targetIndices = Set(checklistGroupIndices(in: paragraphs, around: currentParagraphIndex()))
        guard !targetIndices.isEmpty else { return }
        let filtered = paragraphs.enumerated().compactMap { (targetIndices.contains($0) && $1.style == .checklist && $1.isChecked) ? nil : $1 }
        replaceStorageWithParagraphs(filtered.isEmpty ? [RichParagraph(style: .body, runs: [TextRun(text: "")])] : filtered, preservingSelection: false, registerUndo: true, actionName: L10n.t("删除已勾选项", "Delete Checked Items"))
        emitDocumentChange()
    }

    private func checklistGroupIndices(in paragraphs: [RichParagraph], around index: Int) -> [Int] {
        if paragraphs.indices.contains(index) && paragraphs[index].style == .checklist {
            var s = index, e = index
            while s > 0 && paragraphs[s - 1].style == .checklist { s -= 1 }
            while e + 1 < paragraphs.count && paragraphs[e + 1].style == .checklist { e += 1 }
            return Array(s...e)
        }
        return paragraphs.indices.filter { paragraphs[$0].style == .checklist }
    }

    // MARK: - Custom Drawing: Backgrounds & Foreground

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layoutManager, let textContainer else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
        guard !infos.isEmpty else { return }

        let origin = textContainerOrigin, accent = RichNoteConverter.accentNSColor(from: settings)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let metrics = RichNoteConverter.gutterMetrics(for: settings)

        var idx = 0
        while idx < infos.count {
            let info = infos[idx]
            if info.style == .monostyled && !isParagraphHidden(info) {
                let startIdx = idx; var endIdx = idx
                while endIdx + 1 < infos.count && infos[endIdx + 1].style == .monostyled && !isParagraphHidden(infos[endIdx + 1]) { endIdx += 1 }
                if let cardRect = boundingBlockRect(from: infos[startIdx], to: infos[endIdx]) {
                    let vPad = max(4, (6.0 * metrics.scale).rounded())
                    let padded = NSRect(x: origin.x + 2, y: cardRect.minY - vPad, width: max(40, bounds.width - origin.x * 2 - 4), height: cardRect.height + vPad * 2)
                    if padded.intersects(rect) {
                        let r = max(6, (8.0 * min(1.3, metrics.scale)).rounded())
                        let path = NSBezierPath(roundedRect: padded, xRadius: r, yRadius: r)
                        NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.055 : 0.038).setFill(); path.fill()
                        NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.12 : 0.09).setStroke(); path.lineWidth = 1; path.stroke()
                        if let lang = infos[startIdx].codeLanguage, !lang.isEmpty {
                            let badge = lang.uppercased() as NSString
                            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(8.5, (9.5 * min(1.4, metrics.scale)).rounded()), weight: .semibold), .foregroundColor: NSColor.tertiaryLabelColor]
                            badge.draw(at: NSPoint(x: padded.maxX - badge.size(withAttributes: attrs).width - 10, y: padded.minY + 5), withAttributes: attrs)
                        }
                    }
                }
                idx = endIdx + 1
            } else if info.style == .blockQuote && !isParagraphHidden(info) {
                let startIdx = idx; var endIdx = idx
                while endIdx + 1 < infos.count && infos[endIdx + 1].style == .blockQuote && infos[endIdx + 1].indentLevel == info.indentLevel && !isParagraphHidden(infos[endIdx + 1]) { endIdx += 1 }
                if let qRect = boundingBlockRect(from: infos[startIdx], to: infos[endIdx]) {
                    let indentX = origin.x + CGFloat(info.indentLevel) * metrics.indentStep
                    let barW = max(2.5, (3.0 * min(1.5, metrics.scale)).rounded())
                    let bgRect = NSRect(x: indentX + 4, y: qRect.minY - 2, width: max(20, bounds.width - indentX - origin.x - 6), height: qRect.height + 4)
                    if bgRect.intersects(rect) {
                        accent.withAlphaComponent(isDark ? 0.07 : 0.055).setFill()
                        NSBezierPath(roundedRect: bgRect, xRadius: 5, yRadius: 5).fill()
                        accent.withAlphaComponent(0.85).setFill()
                        NSBezierPath(roundedRect: NSRect(x: indentX + 4, y: qRect.minY + 1, width: barW, height: max(12, qRect.height - 2)), xRadius: barW / 2, yRadius: barW / 2).fill()
                    }
                }
                idx = endIdx + 1
            } else { idx += 1 }
        }

        let visGlyph = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visChar = layoutManager.characterRange(forGlyphRange: visGlyph, actualGlyphRange: nil)
        if visChar.length > 0 && NSMaxRange(visChar) <= storage.length {
            let pillColor = accent.withAlphaComponent(isDark ? 0.20 : 0.14)
            storage.enumerateAttributes(in: visChar, options: []) { attrs, spanRange, _ in
                guard (attrs[.aexusTagName] != nil || attrs[.aexusDetectedTagName] != nil), !isCharacterIndexHidden(spanRange.location) else { return }
                let gr = layoutManager.glyphRange(forCharacterRange: spanRange, actualCharacterRange: nil)
                guard gr.length > 0 else { return }
                let pillRect = layoutManager.boundingRect(forGlyphRange: gr, in: textContainer).offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -3, dy: -0.5)
                if pillRect.intersects(rect) { pillColor.setFill(); NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5).fill() }
            }
        }
    }

    public override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        super.drawInsertionPoint(in: tightCaretRect(forProposedRect: rect), color: color, turnedOn: flag)
    }

    public override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(rect.width <= 6.0 && rect.height > 0 ? rect.insetBy(dx: -4.0, dy: -3.0) : rect, avoidAdditionalLayout: flag)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
        guard !infos.isEmpty else { taskChipHitRects = []; return }

        let accent = RichNoteConverter.accentNSColor(from: settings), origin = textContainerOrigin
        let metrics = RichNoteConverter.gutterMetrics(for: settings), gutterPad = max(48, 48 * metrics.scale)
        var numberedCounters: [Int: Int] = [:]
        let validIds = Set(infos.map(\.id))
        var updatedChipHits = taskChipHitRects.filter { validIds.contains($0.paragraphId) }
        let activeCaretId = activeParagraphInfo()?.id

        for info in infos {
            if info.style != .numberedList {
                if info.style.isListStyle { numberedCounters = numberedCounters.filter { $0.key < info.indentLevel } }
                else { numberedCounters.removeAll() }
            }
            guard !isParagraphHidden(info), let line = firstLineMetrics(for: info) else { continue }
            guard line.lineRect.insetBy(dx: -gutterPad, dy: -10).intersects(dirtyRect) else {
                if info.style == .numberedList {
                    numberedCounters[info.indentLevel] = (numberedCounters[info.indentLevel] ?? 0) + 1
                    numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }
                }
                continue
            }

            if highlightedParagraphId == info.id {
                let flashRect = NSRect(x: origin.x - 4, y: line.lineRect.minY - 2, width: (textContainer?.containerSize.width ?? bounds.width) + 8, height: line.lineRect.height + 4)
                accent.withAlphaComponent(0.14).setFill(); NSBezierPath(roundedRect: flashRect, xRadius: 6, yRadius: 6).fill()
            }

            switch info.style {
            case .heading, .subheading:
                drawHeadingChevron(for: info, line: line, accent: accent, metrics: metrics)
            case .checklist:
                drawCheckbox(for: info, line: line, accent: accent, metrics: metrics)
                updatedChipHits.removeAll { $0.paragraphId == info.id }
                updatedChipHits.append(contentsOf: drawTaskChips(for: info, line: line, accent: accent, showInspectorTrigger: isEditable && (hoveredChecklistParagraphId == info.id || activeCaretId == info.id)))
            case .bulletList, .dashedList:
                let marker = (info.style == .dashedList ? "–" : ["•", "◦", "▪"][info.indentLevel % 3]) as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(9.0, line.font.pointSize), weight: info.style == .dashedList ? .medium : .semibold), .foregroundColor: NSColor.secondaryLabelColor]
                let size = marker.size(withAttributes: attrs)
                let gL = origin.x + CGFloat(info.indentLevel) * metrics.indentStep, gR = gL + metrics.bulletIndent - metrics.markerGap * 0.5
                marker.draw(at: NSPoint(x: max(gL, gL + (gR - gL - size.width) * 0.5), y: line.capMidY - size.height * 0.5), withAttributes: attrs)
            case .numberedList:
                let nextNum = (numberedCounters[info.indentLevel] ?? 0) + 1
                numberedCounters[info.indentLevel] = nextNum
                numberedCounters = numberedCounters.filter { $0.key <= info.indentLevel }
                let label = "\(nextNum)." as NSString
                let numFont = NSFont.monospacedDigitSystemFont(ofSize: max(8.5, line.font.pointSize * 0.96), weight: .regular)
                let attrs: [NSAttributedString.Key: Any] = [.font: numFont, .foregroundColor: NSColor.secondaryLabelColor]
                let rightX = origin.x + CGFloat(info.indentLevel) * metrics.indentStep + metrics.numberedIndent - metrics.markerGap
                label.draw(at: NSPoint(x: max(origin.x - 16, rightX - label.size(withAttributes: attrs).width), y: line.baselineY - numFont.ascender), withAttributes: attrs)
            default: break
            }
        }
        taskChipHitRects = updatedChipHits
    }

    // MARK: - Mouse Interaction

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let storage = textStorage else { return }

        var newChevron: Int?, newChecklistId: UUID?
        var hitInteractive = taskChipHitRects.contains { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }
        let metrics = RichNoteConverter.gutterMetrics(for: settings)
        let maxGutterX = max(220, textContainerOrigin.x + 6 * metrics.indentStep + metrics.checklistIndent + 24)
        for info in RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes) where !isParagraphHidden(info) {
            guard let line = firstLineMetrics(for: info) else { continue }
            if line.lineRect.minY > point.y + 16 { break }
            if line.lineRect.maxY < point.y - 16 { continue }
            if info.style == .checklist && point.y >= line.lineRect.minY - 4 && point.y <= line.lineRect.maxY + 4 { newChecklistId = info.id }
            if point.x <= maxGutterX {
                if (info.style == .heading || info.style == .subheading), chevronRect(for: info, line: line, metrics: metrics).insetBy(dx: -4, dy: -4).contains(point) {
                    newChevron = info.index; hitInteractive = true; break
                } else if info.style == .checklist, checkboxRect(for: info, line: line, metrics: metrics).insetBy(dx: -5, dy: -5).contains(point) {
                    hitInteractive = true; break
                }
            }
        }
        if newChevron != hoveredChevronParagraphIndex || newChecklistId != hoveredChecklistParagraphId {
            hoveredChevronParagraphIndex = newChevron; hoveredChecklistParagraphId = newChecklistId; needsDisplay = true
        }
        if hitInteractive || ((event.modifierFlags.contains(.command) || !isEditable) && exactTagAtPoint(point, in: storage) != nil) {
            NSCursor.pointingHand.set()
        }
    }

    private func exactTagAtPoint(_ point: NSPoint, in storage: NSTextStorage) -> String? {
        guard storage.length > 0, let layoutManager, let textContainer else { return nil }
        var fraction: CGFloat = 0
        let gIdx = layoutManager.glyphIndex(for: NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y), in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard gIdx < layoutManager.numberOfGlyphs else { return nil }
        let gRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: gIdx, length: 1), in: textContainer).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard gRect.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        let cIdx = layoutManager.characterIndexForGlyph(at: gIdx)
        guard cIdx < storage.length else { return nil }
        return (storage.attribute(.aexusTagName, at: cIdx, effectiveRange: nil) as? String) ?? (storage.attribute(.aexusDetectedTagName, at: cIdx, effectiveRange: nil) as? String)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredChevronParagraphIndex != nil || hoveredChecklistParagraphId != nil {
            hoveredChevronParagraphIndex = nil; hoveredChecklistParagraphId = nil; needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isEditable, let hit = taskChipHitRects.first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
            if hit.kind == .flag { updateTaskMetadata(for: hit.paragraphId) { $0.isFlagged.toggle() } }
            else { onRequestTaskInspector?(hit.paragraphId, hit.rect) }
            return
        }

        if let storage = textStorage {
            let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
            let metrics = RichNoteConverter.gutterMetrics(for: settings)
            for info in infos where !isParagraphHidden(info) {
                guard let line = firstLineMetrics(for: info) else { continue }
                if (info.style == .heading || info.style == .subheading), chevronRect(for: info, line: line, metrics: metrics).insetBy(dx: -5, dy: -5).contains(point) {
                    _ = toggleHeadingCollapse(atParagraphIndex: info.index); return
                }
                if info.style == .checklist, checkboxRect(for: info, line: line, metrics: metrics).insetBy(dx: -6, dy: -6).contains(point) {
                    if isEditable { _ = toggleChecklistItem(atParagraphIndex: info.index) }; return
                }
            }

            if event.clickCount == 2 && isEditable && storage.length > 0 {
                let charIdx = characterIndexForInsertion(at: point)
                for idx in [charIdx, max(0, charIdx - 1)] where idx < storage.length {
                    if let latexExpr = storage.attribute(.aexusLatexExpression, at: idx, effectiveRange: nil) as? String, !latexExpr.isEmpty {
                        let base = RichNoteConverter.baseAttributes(
                            for: (storage.attribute(.aexusParagraphStyle, at: idx, effectiveRange: nil) as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body,
                            settings: settings,
                            paragraphId: (storage.attribute(.aexusParagraphId, at: idx, effectiveRange: nil) as? String).flatMap(UUID.init(uuidString:)) ?? UUID(),
                            isChecked: (storage.attribute(.aexusIsChecked, at: idx, effectiveRange: nil) as? Bool) ?? false,
                            indentLevel: (storage.attribute(.aexusIndentLevel, at: idx, effectiveRange: nil) as? Int) ?? 0,
                            isCollapsed: (storage.attribute(.aexusIsCollapsed, at: idx, effectiveRange: nil) as? Bool) ?? false,
                            codeLanguage: storage.attribute(.aexusCodeLanguage, at: idx, effectiveRange: nil) as? String,
                            alignment: (storage.attribute(.aexusParagraphAlignment, at: idx, effectiveRange: nil) as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
                        )
                        let rawLatex = "$\(latexExpr)$"
                        isUpdatingInternally = true
                        storage.beginEditing(); storage.replaceCharacters(in: NSRange(location: idx, length: 1), with: NSAttributedString(string: rawLatex, attributes: base)); storage.endEditing()
                        isUpdatingInternally = false
                        setSelectedRange(NSRange(location: idx + (rawLatex as NSString).length - 1, length: 0))
                        typingAttributes = base; recalculateIntrinsicHeight(); emitDocumentChange()
                        return
                    }
                }
            }

            if (event.modifierFlags.contains(.command) || !isEditable), let tag = exactTagAtPoint(point, in: storage) {
                onSelectTag?(tag); return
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
                case .note(let id, _): onOpenNoteLink?(id); return
                case .url(let s): if let url = URL(string: s) { NSWorkspace.shared.open(url) }; return
                }
            }
            if let wikiTitle = storage.attribute(.aexusWikiLinkTitle, at: charIndex, effectiveRange: nil) as? String {
                openOrCreateNoteByTitle(wikiTitle); return
            }
        }
        if let url = link as? URL {
            if url.scheme == "aexus-note", let host = url.host, let uuid = UUID(uuidString: host) { onOpenNoteLink?(uuid); return }
            if url.scheme == "aexus-wiki" {
                let raw = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let decoded = raw.removingPercentEncoding ?? raw
                if !decoded.isEmpty { openOrCreateNoteByTitle(decoded); return }
            }
            NSWorkspace.shared.open(url); return
        }
        super.clicked(onLink: link, at: charIndex)
    }

    private func openOrCreateNoteByTitle(_ title: String) {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let m = availableNotes.first(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }) { onOpenNoteLink?(m.id) }
        else if let createdId = onCreateNoteLink?(title) { onOpenNoteLink?(createdId) }
    }

    // MARK: - Keyboard, Smart Triggers, Markdown & Math Input

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if hasMarkedText() {
            return super.performKeyEquivalent(with: event)
        }
        if flags == [.command] && (chars == "z" || (chars.isEmpty && event.keyCode == 6)) { undo(nil); return true }
        if (flags == [.command, .shift] && (chars == "z" || (chars.isEmpty && event.keyCode == 6)))
            || (flags == [.command] && (chars == "y" || (chars.isEmpty && event.keyCode == 16))) { redo(nil); return true }
        if flags == [.command] {
            switch chars {
            case "b": applyCommand(.bold); return true
            case "i": applyCommand(.italic); return true
            case "u": applyCommand(.underline); return true
            case "]": applyCommand(.indent); return true
            case "[": applyCommand(.outdent); return true
            case "f": onOpenFindRequested?(); return true
            case "k": if isEditable { onOpenAddLinkRequested?() }; return true
            default: break
            }
        }
        if flags == [.control, .command] {
            if event.keyCode == 126 { applyCommand(.moveLineUp); return true }
            if event.keyCode == 125 { applyCommand(.moveLineDown); return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if hasMarkedText() { super.keyDown(with: event); return }
        if isSmartTriggerActive {
            switch event.keyCode {
            case 126: if onTriggerKeyAction?(.moveUp) == true { return }
            case 125: if onTriggerKeyAction?(.moveDown) == true { return }
            case 36, 76, 48: if onTriggerKeyAction?(.confirm) == true { return }
            case 53: if onTriggerKeyAction?(.dismiss) == true { return }
            default: break
            }
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.isEmpty && event.keyCode == 53 {
            if selectedRange().length > 0 { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
            else { window?.makeFirstResponder(nil) }
            return
        }
        if flags.contains([.control, .command]) {
            if event.keyCode == 126 { applyCommand(.moveLineUp); return }
            if event.keyCode == 125 { applyCommand(.moveLineDown); return }
        }
        super.keyDown(with: event)
    }

    private func restoreTrailingEmptyTypingAttributesIfNeeded() {
        guard let storage = textStorage, !hasMarkedText(), selectedRange().length == 0,
              selectedRange().location == storage.length, storage.string.hasSuffix("\n"),
              let trailing = trailingEmptyParagraphAttributes else { return }
        if (typingAttributes[.aexusParagraphStyle] as? String) != (trailing[.aexusParagraphStyle] as? String) || typingAttributes.isEmpty {
            typingAttributes = trailing
        }
    }

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
        guard !isUpdatingInternally, !flag, let storage = textStorage, selectedRange().length == 0,
              selectedRange().location == storage.length, storage.string.hasSuffix("\n"),
              let trailing = trailingEmptyParagraphAttributes else { return }
        typingAttributes = trailing
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        restoreTrailingEmptyTypingAttributesIfNeeded()
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let inserted = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        restoreTrailingEmptyTypingAttributesIfNeeded()

        let transientKeys: [NSAttributedString.Key] = [.aexusMathResultOverlay, .aexusMathResult, .aexusTagName, .aexusDetectedTagName, .aexusNoteLink, .aexusWikiLinkTitle, .link, .cursor]
        if transientKeys.contains(where: { typingAttributes[$0] != nil }) {
            for k in transientKeys { typingAttributes.removeValue(forKey: k) }
            if (typingAttributes[.aexusRunIsUnderline] as? Bool) != true {
                typingAttributes.removeValue(forKey: .underlineStyle); typingAttributes.removeValue(forKey: .underlineColor)
            }
            if typingAttributes[.aexusTextColorHex] == nil && typingAttributes[.aexusHighlightColor] == nil {
                let style = (typingAttributes[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
                let checked = (typingAttributes[.aexusIsChecked] as? Bool) ?? false
                typingAttributes[.foregroundColor] = (style == .checklist && checked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            }
        }

        let isDirectSpace = inserted == " " && !hasMarkedText() && (replacementRange.location == NSNotFound || replacementRange.length == 0)
        if settings.enableMarkdownShortcuts && isDirectSpace {
            if tryApplyMarkdownParagraphPrefix(triggerOnSpace: true) || tryApplyInlineTaskShortcutOnSpace() {
                onSmartTriggerChange?(nil); return
            }
        }

        super.insertText(string, replacementRange: replacementRange)
        guard !hasMarkedText() else { return }

        if settings.enableMarkdownShortcuts, let storage = textStorage {
            let caret = selectedRange().location
            if caret >= 0, caret <= storage.length {
                let info = RichNoteConverter.paragraphInfo(in: storage, at: caret, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
                if ["*", "`", "~", "=", "_"].contains(inserted),
                   let match = MarkdownSmartInput.prepareInlineMarkdown(in: storage, paragraphRange: info.contentRange, caretLocation: caret) {
                    applySmartInlineTransform(info: info, actionName: L10n.t("格式化文本", "Format Text"), redecorate: true) {
                        MarkdownSmartInput.applyInlineMarkdown(match, in: storage, settings: settings)
                    }
                } else if (inserted == "$" || inserted == ")"),
                          let match = MarkdownSmartInput.prepareInlineLaTeX(in: storage, paragraphRange: info.contentRange, caretLocation: caret) {
                    applySmartInlineTransform(info: info, actionName: L10n.t("插入公式", "Insert Equation"), redecorate: false) {
                        MarkdownSmartInput.applyInlineLaTeX(match, in: storage, settings: settings)
                    }
                }
            }
        }

        if settings.enableMathNotes && inserted == "=" { evaluateAndApplyMathNotes() }
    }

    private func applySmartInlineTransform(info: ParagraphLayoutInfo, actionName: String, redecorate: Bool, apply: () -> Int) {
        let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        let newCaret = apply()
        isUpdatingInternally = false
        breakUndoCoalescing()
        if let um = undoManager, um.groupsByEvent && um.groupingLevel > 0 { um.endUndoGrouping(); um.beginUndoGrouping() }
        registerUndoSnapshot(before, actionName: actionName)
        setSelectedRange(NSRange(location: newCaret, length: 0))
        resetInlineTypingAttributes(matching: info)
        if redecorate { redecorateParagraph(at: newCaret) } else { recalculateIntrinsicHeight() }
        emitDocumentChange()
    }

    private func deleteBlockTrigger(in storage: NSTextStorage, range: NSRange, actionName: String, clearSmartTrigger: Bool = true, notify: () -> Void) {
        let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing(); storage.deleteCharacters(in: range); storage.endEditing()
        isUpdatingInternally = false
        registerUndoSnapshot(before, actionName: actionName)
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        if clearSmartTrigger { onSmartTriggerChange?(nil) }
        emitDocumentChange()
        notify()
    }

    public override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText(), isEditable, let storage = textStorage else { super.insertNewline(sender); return }

        if settings.enableMarkdownShortcuts, selectedRange().length == 0, let cur = activeParagraphInfo(), cur.style != .monostyled {
            let trimmed = (storage.string as NSString).substring(with: cur.contentRange).trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                convertParagraph(cur, to: .monostyled, isChecked: false, codeLanguage: lang.isEmpty ? nil : lang, clearContent: true, caretPlacement: .start, actionName: L10n.t("代码块", "Code Block"))
                onSmartTriggerChange?(nil); return
            }
            if trimmed == "$$" {
                deleteBlockTrigger(in: storage, range: cur.contentRange, actionName: L10n.t("插入公式", "Insert Equation")) { onInsertLaTeXBlockRequested?("") }; return
            }
            if ((trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$")) || (trimmed.hasPrefix(#"\["#) && trimmed.hasSuffix(#"\]"#))) && trimmed.count > 4 {
                let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !expr.isEmpty {
                    deleteBlockTrigger(in: storage, range: cur.contentRange, actionName: L10n.t("插入公式", "Insert Equation")) { onInsertLaTeXBlockRequested?(expr) }; return
                }
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                deleteBlockTrigger(in: storage, range: cur.contentRange, actionName: L10n.t("插入分割线", "Insert Divider"), clearSmartTrigger: false) { onInsertDividerRequested?() }; return
            }
        }

        guard let info = activeParagraphInfo() else { super.insertNewline(sender); return }
        let isEmptyLine = (storage.string as NSString).substring(with: info.contentRange).trimmingCharacters(in: .whitespaces).isEmpty
        if (info.style.isListStyle || info.style == .blockQuote) && isEmptyLine && selectedRange().length == 0 {
            if info.indentLevel > 0 { adjustIndent(delta: -1) }
            else { convertParagraph(info, to: .body, isChecked: false, indentLevel: 0, codeLanguage: nil, clearContent: false, caretPlacement: .start, actionName: L10n.t("退出列表", "Exit List")) }
            return
        }

        let originalSel = selectedRange()
        let (nextStyle, nextIndent, nextCodeLang): (ParagraphStyle, Int, String?) = {
            if info.style == .title || info.style == .heading || info.style == .subheading {
                let selEnd = NSMaxRange(originalSel), contentEnd = NSMaxRange(info.contentRange)
                let tail = (selEnd < contentEnd && contentEnd <= storage.length) ? (storage.string as NSString).substring(with: NSRange(location: selEnd, length: contentEnd - selEnd)) : ""
                return ((selEnd >= contentEnd || tail.trimmingCharacters(in: .whitespaces).isEmpty) ? .body : info.style, 0, nil)
            }
            if info.style.isListStyle || info.style == .blockQuote { return (info.style, info.indentLevel, nil) }
            if info.style == .monostyled { return (.monostyled, info.indentLevel, info.codeLanguage) }
            return (.body, info.indentLevel, nil)
        }()

        let nextBase = RichNoteConverter.baseAttributes(
            for: nextStyle, settings: settings, paragraphId: UUID(), isChecked: false, indentLevel: nextIndent,
            isCollapsed: false, codeLanguage: nextCodeLang, alignment: info.alignment,
            taskMeta: (nextStyle == .checklist ? info.taskMeta?.categoryId.map { TaskMetadata(categoryId: $0) } : nil)
        )

        isUpdatingInternally = true
        super.insertNewline(sender)
        let postLoc = selectedRange().location
        if postLoc > 0 && postLoc <= storage.length {
            storage.beginEditing()
            storage.setAttributes(baseAttrs(for: info), range: NSRange(location: postLoc - 1, length: 1))
            let newInfo = RichNoteConverter.paragraphInfo(in: storage, at: postLoc, trailingParagraphAttributes: nextBase)
            if postLoc >= newInfo.fullRange.location && postLoc <= NSMaxRange(newInfo.contentRange) {
                if newInfo.contentRange.length > 0 { applyParagraphStyleAttributes(nextBase, to: newInfo.contentRange, in: storage, style: nextStyle) }
                if NSMaxRange(newInfo.fullRange) > NSMaxRange(newInfo.contentRange) {
                    storage.setAttributes(nextBase, range: NSRange(location: NSMaxRange(newInfo.contentRange), length: NSMaxRange(newInfo.fullRange) - NSMaxRange(newInfo.contentRange)))
                }
            }
            storage.endEditing()
        }
        isUpdatingInternally = false

        typingAttributes = nextBase
        if selectedRange().location == storage.length && storage.string.hasSuffix("\n") { trailingEmptyParagraphAttributes = nextBase }
        else if !storage.string.hasSuffix("\n") { trailingEmptyParagraphAttributes = nil }
        refreshFoldingState(notifyLayout: false); recalculateIntrinsicHeight(); publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true); needsDisplay = true; emitDocumentChange()
    }

    public override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { insertNewline(sender) }
    public override func insertParagraphSeparator(_ sender: Any?) { insertNewline(sender) }

    public override func insertTab(_ sender: Any?) {
        if hasMarkedText() { super.insertTab(sender); return }
        guard isEditable else { return }
        if activeParagraphInfo()?.style == .monostyled {
            let sel = selectedRange()
            if sel.length == 0 { insertText("    ", replacementRange: sel) } else { adjustMonostyledLineSpaces(delta: 4) }
            return
        }
        applyCommand(.indent)
    }

    public override func insertBacktab(_ sender: Any?) {
        if hasMarkedText() { super.insertBacktab(sender); return }
        guard isEditable else { return }
        if activeParagraphInfo()?.style == .monostyled { adjustMonostyledLineSpaces(delta: -4); return }
        applyCommand(.outdent)
    }

    private func adjustMonostyledLineSpaces(delta: Int) {
        guard textStorage != nil else { return }
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }
        var paragraphs = currentParagraphs(), changed = false
        for idx in selectedIndices where paragraphs.indices.contains(idx) && paragraphs[idx].style == .monostyled {
            let raw = paragraphs[idx].plainText
            let updated: String
            if delta > 0 { updated = String(repeating: " ", count: delta) + raw }
            else if raw.hasPrefix("\t") { updated = String(raw.dropFirst()) }
            else { updated = String(raw.dropFirst(raw.prefix(abs(delta)).prefix(while: { $0 == " " }).count)) }
            if updated != raw { paragraphs[idx].runs = [TextRun(text: updated)]; changed = true }
        }
        if changed {
            replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: delta > 0 ? L10n.t("缩进代码", "Indent Code") : L10n.t("取消代码缩进", "Outdent Code"))
            emitDocumentChange()
        }
    }

    private func deleteMathOverlayIfPresent(at index: Int, in storage: NSTextStorage, sel: NSRange) -> Bool {
        guard (storage.attribute(.aexusMathResultOverlay, at: index, effectiveRange: nil) as? Bool) == true else { return false }
        var eff = NSRange(location: 0, length: 0)
        _ = storage.attribute(.aexusMathResultOverlay, at: index, effectiveRange: &eff)
        let before = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: sel)
        isUpdatingInternally = true
        storage.beginEditing(); storage.deleteCharacters(in: eff); storage.endEditing()
        isUpdatingInternally = false
        registerUndoSnapshot(before, actionName: L10n.t("删除计算结果", "Delete Math Result"))
        setSelectedRange(NSRange(location: eff.location, length: 0))
        syncTrailingEmptyParagraphAttributesAfterDirectEdit(); recalculateIntrinsicHeight(); needsDisplay = true; emitDocumentChange()
        return true
    }

    public override func deleteBackward(_ sender: Any?) {
        guard !hasMarkedText(), isEditable, let storage = textStorage else { super.deleteBackward(sender); return }
        let sel = selectedRange()
        if sel.length == 0 {
            if sel.location > 0 && sel.location <= storage.length && deleteMathOverlayIfPresent(at: sel.location - 1, in: storage, sel: sel) { return }
            if sel.location > 0 && sel.location <= storage.length && (storage.string as NSString).character(at: sel.location - 1) == 10 && isCharacterIndexHidden(sel.location - 1) { return }
            if let info = activeParagraphInfo(), sel.location == info.contentRange.location {
                if info.indentLevel > 0 { adjustIndent(delta: -1); return }
                if info.style.isListStyle || info.style == .blockQuote || info.style == .monostyled {
                    convertParagraph(info, to: .body, isChecked: false, indentLevel: 0, codeLanguage: nil, clearContent: false, caretPlacement: .start, actionName: L10n.t("移除列表样式", "Remove List Style")); return
                }
                if (info.style == .title || info.style == .heading || info.style == .subheading) && (sel.location == 0 || info.contentRange.length == 0) {
                    convertParagraph(info, to: .body, isChecked: false, indentLevel: 0, codeLanguage: nil, clearContent: false, caretPlacement: .start, actionName: L10n.t("正文", "Body")); return
                }
            }
        }

        let preInfo = activeParagraphInfo()
        let hadSel = sel.length > 0
        let delNL = sel.length == 0 && sel.location > 0 && sel.location <= storage.length && (storage.string as NSString).character(at: sel.location - 1) == 10
        super.deleteBackward(sender)

        if !delNL, let preInfo, preInfo.contentRange.length > 0, storage.length > 0, storage.string.hasSuffix("\n"),
           selectedRange().length == 0, selectedRange().location == storage.length, selectedRange().location == preInfo.contentRange.location {
            let preserved = baseAttrs(for: preInfo, includeTaskMeta: true)
            trailingEmptyParagraphAttributes = preserved; typingAttributes = preserved
            publishActiveFormattingState(); emitDocumentChange()
        } else {
            if hadSel || delNL { normalizeActiveParagraphAfterMergeIfNeeded() }
            syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        }
        needsDisplay = true
    }

    public override func deleteForward(_ sender: Any?) {
        guard !hasMarkedText(), isEditable, let storage = textStorage else { super.deleteForward(sender); return }
        let sel = selectedRange()
        if sel.length == 0 && sel.location < storage.length {
            if deleteMathOverlayIfPresent(at: sel.location, in: storage, sel: sel) { return }
            if (storage.string as NSString).character(at: sel.location) == 10 && sel.location + 1 < storage.length && isCharacterIndexHidden(sel.location + 1) { return }
        }
        let hadSel = sel.length > 0
        let delNL = sel.length == 0 && sel.location < storage.length && (storage.string as NSString).character(at: sel.location) == 10
        super.deleteForward(sender)
        if hadSel || delNL { normalizeActiveParagraphAfterMergeIfNeeded() }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit(); needsDisplay = true
    }

    public override func deleteToEndOfParagraph(_ sender: Any?) {
        guard !hasMarkedText(), isEditable, let storage = textStorage else { super.deleteToEndOfParagraph(sender); return }
        let sel = selectedRange()
        if sel.length == 0 && sel.location < storage.length && (storage.string as NSString).character(at: sel.location) == 10 && sel.location + 1 < storage.length && isCharacterIndexHidden(sel.location + 1) { return }
        let hadSel = sel.length > 0
        let delNL = sel.length == 0 && sel.location < storage.length && (storage.string as NSString).character(at: sel.location) == 10
        super.deleteToEndOfParagraph(sender)
        if hadSel || delNL { normalizeActiveParagraphAfterMergeIfNeeded() }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit(); needsDisplay = true
    }

    public override func deleteToBeginningOfLine(_ sender: Any?) {
        guard !hasMarkedText(), isEditable, let storage = textStorage, selectedRange().length == 0, let info = activeParagraphInfo() else {
            super.deleteToBeginningOfLine(sender); return
        }
        let sel = selectedRange()
        if sel.location == info.contentRange.location {
            if info.indentLevel > 0 || info.style.isListStyle || info.style == .blockQuote || info.style == .monostyled { deleteBackward(sender) }
            return
        }
        if sel.location > info.contentRange.location {
            let delRange = NSRange(location: info.contentRange.location, length: sel.location - info.contentRange.location)
            if shouldChangeText(in: delRange, replacementString: "") {
                storage.beginEditing(); storage.deleteCharacters(in: delRange); storage.endEditing()
                let preserved = baseAttrs(for: info, includeTaskMeta: true)
                setSelectedRange(NSRange(location: delRange.location, length: 0))
                typingAttributes = preserved
                if storage.string.hasSuffix("\n") && delRange.location == storage.length { trailingEmptyParagraphAttributes = preserved }
                didChangeText(); syncTrailingEmptyParagraphAttributesAfterDirectEdit(); needsDisplay = true
            }
            return
        }
        super.deleteToBeginningOfLine(sender)
    }

    internal func validReplaceRange(_ range: NSRange?) -> NSRange {
        guard let storage = textStorage else { return NSRange(location: 0, length: 0) }
        if let range, range.location >= 0, NSMaxRange(range) <= storage.length { return range }
        let sel = selectedRange()
        return NSRange(location: min(sel.location, storage.length), length: min(sel.length, max(0, storage.length - sel.location)))
    }

    // MARK: - Text Color, Font Size & Find

    public override func changeColor(_ sender: Any?) {
        guard isEditable, !isInitializingColorPanel else { return }
        let panel = (sender as? NSColorPanel) ?? NSColorPanel.shared
        guard let hex = RichNoteConverter.hexString(from: panel.color) else { return }
        let sel = selectedRange(), isDragging = NSApp?.currentEvent?.type == .leftMouseDragged
        let now = ProcessInfo.processInfo.systemUptime
        let shouldRegisterUndo: Bool
        if isDragging {
            shouldRegisterUndo = !(isCoalescingColorPanelDrag && colorPanelDragSelectionRange == sel && (now - lastColorPanelDragTimestamp) <= 0.4)
        } else {
            isCoalescingColorPanelDrag = false; colorPanelDragSelectionRange = nil; shouldRegisterUndo = true
            SmartColorPaletteStore.shared.recordUsage(hex: hex, for: .textColor)
        }
        if applyTextColorToSelection(hex, registerUndo: shouldRegisterUndo) && isDragging {
            isCoalescingColorPanelDrag = true; colorPanelDragSelectionRange = sel; lastColorPanelDragTimestamp = now
        }
    }

    public func openCustomColorPanel() {
        guard isEditable else { return }
        let panel = NSColorPanel.shared
        isInitializingColorPanel = true; defer { isInitializingColorPanel = false }
        isCoalescingColorPanelDrag = false; colorPanelDragSelectionRange = nil
        panel.setTarget(nil); panel.setAction(nil); panel.isContinuous = true
        if let hex = currentActiveTextColorHex(), let c = RichNoteConverter.nsColor(fromHex: hex) { panel.color = c }
        window?.makeKey(); window?.makeFirstResponder(self); panel.orderFront(nil)
    }

    public static let selectionFontSizeStep: CGFloat = 2.0
    public static let minSelectionFontPointSize: CGFloat = 8.0
    public static let maxSelectionFontPointSize: CGFloat = 96.0

    public func applyFindHighlights(matches: [NSRange], activeMatch: NSRange?) {
        guard let layoutManager, let storage = textStorage else { return }
        if storage.length > 0 { layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length)) }
        let matchColor = NSColor.systemYellow.withAlphaComponent(0.32), activeColor = NSColor.systemOrange.withAlphaComponent(0.65)
        for r in matches where NSMaxRange(r) <= storage.length {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: activeMatch == r ? activeColor : matchColor, forCharacterRange: r)
        }
        if let activeMatch, NSMaxRange(activeMatch) <= storage.length { scrollRangeToVisible(activeMatch) }
        needsDisplay = true
    }

    public func replaceFindRange(_ range: NSRange, with replacement: String) {
        guard let storage = textStorage, range.location >= 0, NSMaxRange(range) <= storage.length else { return }
        isUpdatingInternally = true
        storage.beginEditing(); storage.replaceCharacters(in: range, with: replacement); storage.endEditing()
        isUpdatingInternally = false
        setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
        recalculateIntrinsicHeight(); emitDocumentChange()
    }

    public func focusParagraph(id: UUID) -> Bool {
        guard let storage = textStorage, let target = RichNoteConverter.paragraphInfos(in: storage).first(where: { $0.id == id }) else { return false }
        if isParagraphHidden(target) { setAllHeadingsCollapsed(false) }
        setSelectedRange(NSRange(location: target.contentRange.location, length: 0))
        scrollRangeToVisible(target.contentRange); window?.makeFirstResponder(self)
        return true
    }

    // MARK: - Clipboard & Drag-and-Drop

    public static let aexusParagraphsPasteboardType = NSPasteboard.PasteboardType("com.aexus.notes.paragraphs")
    private static let jpegPasteboardType = NSPasteboard.PasteboardType("public.jpeg")
    private static let heicPasteboardType = NSPasteboard.PasteboardType("public.heic")
    private static let webpPasteboardType = NSPasteboard.PasteboardType("org.webmproject.webp")
    private static let gifPasteboardType = NSPasteboard.PasteboardType("com.compuserve.gif")

    public struct ExtractedPasteboardImage: Sendable {
        public let data: Data; public let fileExtension: String; public let mimeType: String; public let utTypeIdentifier: String
    }

    public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return isEditable && (undoManager?.canUndo == true) }
        if item.action == #selector(redo(_:)) { return isEditable && (undoManager?.canRedo == true) }
        if item.action == #selector(paste(_:)) { return isEditable && Self.pasteboardHasImportableContent(.general) }
        if item.action == #selector(pasteAsPlainText(_:)) { return isEditable && Self.extractPlainText(from: .general) != nil }
        return super.validateUserInterfaceItem(item)
    }

    public static func pasteboardHasImportableContent(_ pb: NSPasteboard) -> Bool {
        pb.data(forType: aexusParagraphsPasteboardType) != nil
            || pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || extractImageData(from: pb) != nil
            || pb.string(forType: .string) != nil
            || pb.data(forType: .rtf) != nil || pb.data(forType: .rtfd) != nil || pb.data(forType: .html) != nil
    }

    private static func looksLikeSingleImageReference(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains("\n") else { return false }
        let lower = text.lowercased()
        if lower.hasPrefix("data:image/") { return true }
        let pathPortion = (URL(string: text).flatMap { $0.path.isEmpty ? nil : $0.path.lowercased() }) ?? (lower.split(separator: "?").first.map(String.init) ?? lower)
        return [".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".heif", ".tiff", ".tif", ".bmp", ".svg"].contains { pathPortion.hasSuffix($0) }
    }

    public static func extractImageData(from pb: NSPasteboard, ignoreTextGuard: Bool = false) -> ExtractedPasteboardImage? {
        let bitmapTypes: [(NSPasteboard.PasteboardType, String, String, String)] = [
            (.png, "png", "image/png", UTType.png.identifier),
            (jpegPasteboardType, "jpg", "image/jpeg", UTType.jpeg.identifier),
            (heicPasteboardType, "heic", "image/heic", "public.heic"),
            (webpPasteboardType, "webp", "image/webp", "org.webmproject.webp"),
            (gifPasteboardType, "gif", "image/gif", UTType.gif.identifier)
        ]
        if !ignoreTextGuard {
            if pb.data(forType: aexusParagraphsPasteboardType) != nil { return nil }
            let hasImage = bitmapTypes.contains(where: { pb.data(forType: $0.0) != nil }) || pb.data(forType: .tiff) != nil || pb.canReadObject(forClasses: [NSImage.self], options: nil)
            guard hasImage else { return nil }
            let plain = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasRich = pb.data(forType: .rtf) != nil || pb.data(forType: .rtfd) != nil || pb.data(forType: .html) != nil
            guard !hasRich && (plain.isEmpty || looksLikeSingleImageReference(plain)) else { return nil }
        }
        for (type, ext, mime, uti) in bitmapTypes {
            if let data = pb.data(forType: type), !data.isEmpty { return ExtractedPasteboardImage(data: data, fileExtension: ext, mimeType: mime, utTypeIdentifier: uti) }
        }
        let tiffData = pb.data(forType: .tiff) ?? NSImage(pasteboard: pb)?.tiffRepresentation
        if let tiffData, let png = NSBitmapImageRep(data: tiffData)?.representation(using: .png, properties: [:]), !png.isEmpty {
            return ExtractedPasteboardImage(data: png, fileExtension: "png", mimeType: "image/png", utTypeIdentifier: UTType.png.identifier)
        }
        return nil
    }

    public override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length else { super.copy(sender); return }
        writeSelectionToPasteboard(.general, range: sel)
    }
    public override func cut(_ sender: Any?) { guard isEditable, selectedRange().length > 0 else { return }; copy(sender); deleteBackward(sender) }
    public override func paste(_ sender: Any?) { if isEditable { _ = pasteFromPasteboard(.general) } }
    public override func pasteAsPlainText(_ sender: Any?) { if isEditable, let text = Self.extractPlainText(from: .general) { insertPlainTextMatchingParagraphStyle(text) } }
    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [Self.aexusParagraphsPasteboardType, .string, .rtf] }
    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let sel = selectedRange(); guard sel.length > 0 else { return false }
        writeSelectionToPasteboard(pboard, range: sel)
        return pboard.data(forType: type) != nil || pboard.string(forType: type) != nil
    }
    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [Self.aexusParagraphsPasteboardType, .string, .rtf, .rtfd, .html] }
    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { isEditable && pasteFromPasteboard(pboard) }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isEditable else { return [] }
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || Self.extractImageData(from: pb, ignoreTextGuard: true) != nil { return .copy }
        return super.draggingEntered(sender)
    }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isEditable && (importPasteboardMedia(from: sender.draggingPasteboard, ignoreTextGuard: true) || super.performDragOperation(sender))
    }

    // MARK: - Context Menu

    public override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event) ?? NSMenu()
        guard isEditable else { return baseMenu }
        let checklistIdx = contextualChecklistParagraphIndex(for: event)
        var customItems: [NSMenuItem] = []
        let formatItem = NSMenuItem()
        formatItem.view = AexusInlineFormatMenuView(activeActions: currentActiveInlineFormatActions(), width: 296) { [weak self] in
            switch $0 {
            case .bold: self?.applyCommand(.bold); case .italic: self?.applyCommand(.italic); case .underline: self?.applyCommand(.underline)
            case .strikethrough: self?.applyCommand(.strikethrough); case .inlineCode: self?.applyCommand(.inlineCode); case .clearFormatting: self?.applyCommand(.clearFormatting)
            }
        }
        let textColorItem = NSMenuItem()
        textColorItem.view = AexusInlineColorStripMenuView(title: L10n.t("文字颜色", "Text Color"), kind: .textColor, activeHex: currentActiveTextColorHex(), width: 296, onPickColor: { [weak self] in self?.applyCommand(.setTextColor($0)) }, onOpenUniversalPicker: { [weak self] in self?.applyCommand(.showCustomColorPanel) })
        let highlightItem = NSMenuItem()
        highlightItem.view = AexusInlineColorStripMenuView(title: L10n.t("高亮", "Highlight"), kind: .highlight, activeHex: currentActiveHighlight().map { Self.highlightHex(for: $0) }, width: 296, onPickColor: { [weak self] h in self?.applyCommand(.highlight(h.map { Self.closestHighlightColor(forHex: $0) })) }, onOpenUniversalPicker: { [weak self] in self?.applyCommand(.showCustomColorPanel) })
        customItems.append(contentsOf: [formatItem, textColorItem, highlightItem, NSMenuItem.separator()])

        if let checklistIdx {
            let topTask = makeActionItem(L10n.t("设置分类与截止日期…", "Set Category & Due Date…"), #selector(ctxEditTaskMetadata(_:)))
            topTask.representedObject = checklistIdx
            customItems.append(topTask)
        }

        let checklistMenu = NSMenu(title: L10n.t("清单", "Checklist"))
        for (t, sel) in [(L10n.t("切换清单", "Toggle Checklist"), #selector(ctxToggleChecklist)), (L10n.t("全部勾选", "Check All"), #selector(ctxCheckAll)), (L10n.t("全部取消勾选", "Uncheck All"), #selector(ctxUncheckAll)), (L10n.t("删除已勾选项", "Delete Checked Items"), #selector(ctxDeleteChecked))] {
            checklistMenu.addItem(makeActionItem(t, sel))
        }
        checklistMenu.addItem(NSMenuItem.separator())
        let editTaskSub = makeActionItem(L10n.t("设置分类与截止日期…", "Set Category & Due Date…"), #selector(ctxEditTaskMetadata(_:)))
        editTaskSub.representedObject = checklistIdx; checklistMenu.addItem(editTaskSub)
        let checklistItem = NSMenuItem(title: checklistMenu.title, action: nil, keyEquivalent: ""); checklistItem.submenu = checklistMenu
        customItems.append(checklistItem)

        let insertMenu = NSMenu(title: L10n.t("插入", "Insert"))
        for (t, sel) in [(L10n.t("表格", "Table"), #selector(ctxInsertTable)), (L10n.t("手绘涂鸦", "Sketch"), #selector(ctxInsertSketch)), (L10n.t("语音录音", "Audio Recording"), #selector(ctxInsertAudio)), (L10n.t("LaTeX 公式", "LaTeX Equation"), #selector(ctxInsertLaTeX)), (L10n.t("附件…", "Attachment…"), #selector(ctxInsertAttachment)), (L10n.t("分割线", "Divider"), #selector(ctxInsertDivider)), (L10n.t("添加链接…", "Add Link…"), #selector(ctxAddLink))] {
            insertMenu.addItem(makeActionItem(t, sel))
        }
        insertMenu.addItem(NSMenuItem.separator())
        insertMenu.addItem(makeActionItem(L10n.t("数据库", "Database"), #selector(ctxInsertDatabase)))
        insertMenu.addItem(makeActionItem(L10n.t("看板", "Kanban Board"), #selector(ctxInsertBoard)))
        let insertItem = NSMenuItem(title: insertMenu.title, action: nil, keyEquivalent: ""); insertItem.submenu = insertMenu
        customItems.append(insertItem); customItems.append(NSMenuItem.separator())

        if !baseMenu.items.contains(where: { $0.action == #selector(pasteAsPlainText(_:)) }), Self.extractPlainText(from: .general) != nil {
            let pastePlain = makeActionItem(L10n.t("粘贴并匹配样式", "Paste and Match Style"), #selector(pasteAsPlainText(_:)))
            if let idx = baseMenu.items.firstIndex(where: { $0.action == #selector(paste(_:)) }) { baseMenu.insertItem(pastePlain, at: idx + 1) }
            else { customItems.insert(pastePlain, at: max(0, customItems.count - 1)) }
        }
        for (offset, item) in customItems.enumerated() { baseMenu.insertItem(item, at: offset) }
        return baseMenu
    }

    public static func makeColorSwatchImage(color: NSColor, size: CGFloat = 12) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            color.setFill(); circle.fill()
            NSColor.black.withAlphaComponent(0.18).setStroke(); circle.lineWidth = 0.75; circle.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    public static func makeColorSwatchImage(hex: String, size: CGFloat = 12) -> NSImage {
        makeColorSwatchImage(color: RichNoteConverter.nsColor(fromHex: hex) ?? .labelColor, size: size)
    }

    private func contextualChecklistParagraphIndex(for event: NSEvent) -> Int? {
        let paragraphs = currentParagraphs()
        if let window, event.window === window {
            let pt = convert(event.locationInWindow, from: nil)
            if bounds.contains(pt), let storage = textStorage, storage.length > 0 {
                let cIdx = characterIndexForInsertion(at: pt)
                if let hit = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
                    .first(where: { cIdx >= $0.fullRange.location && cIdx <= NSMaxRange($0.contentRange) }),
                   paragraphs.indices.contains(hit.index), paragraphs[hit.index].style == .checklist { return hit.index }
            }
        }
        let sel = selectedParagraphIndices()
        if let m = sel.first(where: { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }) { return m }
        if let anchor = sel.first { return [anchor - 1, anchor + 1].first { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist } }
        return nil
    }

    private func currentActiveInlineFormatActions() -> Set<InlineTextFormatAction> {
        var result: Set<InlineTextFormatAction> = []
        let attrs: [NSAttributedString.Key: Any] = (textStorage.flatMap { $0.length > 0 ? $0.attributes(at: min(max(0, selectedRange().location), $0.length - 1), effectiveRange: nil) : nil }) ?? typingAttributes
        if let font = attrs[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            if traits.contains(.boldFontMask) { result.insert(.bold) }
            if traits.contains(.italicFontMask) { result.insert(.italic) }
            if font.isFixedPitch { result.insert(.inlineCode) }
        }
        if ((attrs[.underlineStyle] as? Int) ?? 0) != 0 { result.insert(.underline) }
        if ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0 { result.insert(.strikethrough) }
        return result
    }

    private static func highlightHex(for color: HighlightColor) -> String {
        switch color {
        case .purple: return "#E9D5FF"; case .pink: return "#FBCFE8"; case .orange: return "#FED7AA"
        case .mint: return "#BBF7D0"; case .blue: return "#BFDBFE"
        }
    }

    private static func closestHighlightColor(forHex hex: String) -> HighlightColor {
        let target = AexusInlineColorStripMenuView.nsColor(fromHex: hex).usingColorSpace(.sRGB) ?? .orange
        return HighlightColor.allCases.min { a, b in
            func dist(_ h: HighlightColor) -> CGFloat {
                let c = AexusInlineColorStripMenuView.nsColor(fromHex: highlightHex(for: h)).usingColorSpace(.sRGB) ?? .yellow
                let dr = target.redComponent - c.redComponent, dg = target.greenComponent - c.greenComponent, db = target.blueComponent - c.blueComponent
                return dr * dr + dg * dg + db * db
            }
            return dist(a) < dist(b)
        } ?? .orange
    }

    private func makeActionItem(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: ""); item.target = self; return item
    }

    @objc private func ctxClearTextColor() { applyCommand(.setTextColor(nil)) }
    @objc private func ctxApplyPresetTextColor(_ s: NSMenuItem) { applyCommand(.setTextColor(s.representedObject as? String)) }
    @objc private func ctxOpenCustomColorPanel() { applyCommand(.showCustomColorPanel) }
    @objc private func ctxApplyHighlight(_ s: NSMenuItem) { applyCommand(.highlight((s.representedObject as? String).flatMap(HighlightColor.init(rawValue:)))) }
    @objc private func ctxRemoveHighlight() { applyCommand(.highlight(nil)) }
    @objc private func ctxEditTaskMetadata(_ s: Any?) { openTaskInspectorForActiveChecklist(preferredParagraphIndex: (s as? NSMenuItem)?.representedObject as? Int) }
    @objc private func ctxInsertTable() { applyCommand(.insertTable) }; @objc private func ctxInsertSketch() { applyCommand(.insertSketch) }
    @objc private func ctxInsertAudio() { applyCommand(.insertAudio) }; @objc private func ctxInsertLaTeX() { applyCommand(.insertLaTeX(nil)) }
    @objc private func ctxInsertAttachment() { applyCommand(.insertAttachment) }; @objc private func ctxInsertDivider() { applyCommand(.insertDivider) }
    @objc private func ctxInsertDatabase() { applyCommand(.insertDatabase(nil)) }; @objc private func ctxInsertBoard() { applyCommand(.insertDatabase(.board)) }
    @objc private func ctxAddLink() { onOpenAddLinkRequested?() }; @objc private func ctxToggleChecklist() { applyCommand(.toggleChecklist) }
    @objc private func ctxCheckAll() { applyCommand(.checkAll) }; @objc private func ctxUncheckAll() { applyCommand(.uncheckAll) }
    @objc private func ctxDeleteChecked() { applyCommand(.deleteChecked) }

    // MARK: - Private Utilities

    internal func activeParagraphInfo() -> ParagraphLayoutInfo? {
        textStorage.map { RichNoteConverter.paragraphInfo(in: $0, at: selectedRange().location, trailingParagraphAttributes: effectiveTrailingParagraphAttributes) }
    }

    internal func selectedParagraphIndices() -> [Int] {
        guard let storage = textStorage else { return [0] }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
        let sel = selectedRange()
        if sel.length == 0 {
            return [infos.first(where: { sel.location >= $0.fullRange.location && sel.location <= NSMaxRange($0.contentRange) })?.index ?? max(0, infos.count - 1)]
        }
        let selEnd = NSMaxRange(sel)
        let result = infos.compactMap { info -> Int? in
            let pStart = info.fullRange.location, pEnd = NSMaxRange(info.fullRange)
            if info.fullRange.length == 0 { return (sel.location == pStart && selEnd == pStart) ? info.index : nil }
            return (sel.location < pEnd && selEnd > pStart) ? info.index : nil
        }
        return result.isEmpty ? [max(0, infos.count - 1)] : result
    }

    private func redecorateParagraph(at location: Int) {
        guard let storage = textStorage, location >= 0, location <= storage.length else { return }
        let info = RichNoteConverter.paragraphInfo(in: storage, at: location, trailingParagraphAttributes: effectiveTrailingParagraphAttributes)
        guard location >= info.contentRange.location, location <= NSMaxRange(info.contentRange), info.contentRange.length > 0 else { return }
        isUpdatingInternally = true
        storage.beginEditing(); RichNoteConverter.applyLiveInlineDecorations(to: storage, range: info.contentRange, settings: settings); storage.endEditing()
        isUpdatingInternally = false
    }

    private func resetInlineTypingAttributes(matching info: ParagraphLayoutInfo) { typingAttributes = baseAttrs(for: info) }

    internal func scheduleCoalescedDocumentChange() {
        guard window != nil else { emitDocumentChange(); return }
        pendingDocumentEmitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDocumentEmitWorkItem = nil
            self.emitDocumentChange()
        }
        pendingDocumentEmitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    public var hasPendingDocumentChange: Bool { pendingDocumentEmitWorkItem != nil }

    public func flushPendingDocumentChange() {
        guard let pending = pendingDocumentEmitWorkItem else { return }
        pending.cancel(); pendingDocumentEmitWorkItem = nil; emitDocumentChange()
    }

    internal func emitDocumentChange() {
        pendingDocumentEmitWorkItem?.cancel(); pendingDocumentEmitWorkItem = nil
        onParagraphsChange?(currentParagraphs())
    }
}
