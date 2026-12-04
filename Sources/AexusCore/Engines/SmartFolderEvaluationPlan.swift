import Foundation

/// Compiles one immutable rule set and captures relative-time cutoffs once.
public struct SmartFolderEvaluationPlan: Sendable {
    private let rules: [CompiledSmartFolderRule]
    private let matchMode: SmartMatchMode
    /// Conservative upper bound; decision(for:) reports only the currently unresolved fields.
    public let requiredInputs: SmartFolderInputRequirements

    public init(smartFolder: SmartFolder, referenceDate: Date = Date()) {
        let compiled = smartFolder.rules.map { CompiledSmartFolderRule($0, referenceDate: referenceDate) }
        rules = compiled
        matchMode = smartFolder.matchMode
        requiredInputs = compiled.reduce(into: SmartFolderInputRequirements()) {
            $0.formUnion($1.requiredInputs)
        }
    }

    public func decision(for input: SmartFolderRuleInput) -> SmartFolderDecision {
        var candidate = ProjectedSmartFolderCandidate(input: input)
        return Self.decision(for: &candidate, rules: rules, matchMode: matchMode)
    }

    /// One decision per input, preserving input order and duplicate IDs.
    public func decisions(for inputs: [SmartFolderRuleInput]) -> [SmartFolderDecision] {
        inputs.map { decision(for: $0) }
    }

    func matchesLoaded(note: Note, attachments: [Attachment]) -> Bool {
        var candidate = LoadedSmartFolderCandidate(note: note, attachments: attachments)
        return Self.decision(for: &candidate, rules: rules, matchMode: matchMode) == .matches
    }

    /// The legacy single-note path compiles only rules reached before short-circuiting.
    static func matchesLoaded(
        note: Note, smartFolder: SmartFolder, attachments: [Attachment], referenceDate: Date
    ) -> Bool {
        var candidate = LoadedSmartFolderCandidate(note: note, attachments: attachments)
        let rules = smartFolder.rules.lazy.map {
            CompiledSmartFolderRule($0, referenceDate: referenceDate)
        }
        return decision(for: &candidate, rules: rules, matchMode: smartFolder.matchMode) == .matches
    }

    static func matchesLoadedRule(
        _ rule: SmartFolderRule, note: Note, attachments: [Attachment], referenceDate: Date
    ) -> Bool {
        var candidate = LoadedSmartFolderCandidate(note: note, attachments: attachments)
        return CompiledSmartFolderRule(rule, referenceDate: referenceDate).decision(for: &candidate) == .matches
    }

    private static func decision<Candidate: SmartFolderCandidate, Rules: Collection>(
        for candidate: inout Candidate, rules: Rules, matchMode: SmartMatchMode
    ) -> SmartFolderDecision where Rules.Element == CompiledSmartFolderRule {
        guard !rules.isEmpty, !candidate.summary.isDeleted else { return .doesNotMatch }
        var missing: SmartFolderInputRequirements = []
        for rule in rules {
            switch rule.decision(for: &candidate) {
            case .matches:
                if matchMode == .any { return .matches }
            case .doesNotMatch:
                if matchMode == .all { return .doesNotMatch }
            case .needsInput(let requirements):
                missing.formUnion(requirements)
            }
        }
        if !missing.isEmpty { return .needsInput(missing) }
        return matchMode == .all ? .matches : .doesNotMatch
    }
}

private protocol SmartFolderCandidate {
    var summary: NoteSummary { get }
    mutating func plainText() -> String?
    mutating func checklistPresence() -> Bool?
    mutating func uncheckedChecklistPresence() -> Bool?
    mutating func audioSegmentPresence() -> Bool?
    mutating func attachmentPresence(of kind: AttachmentKind?) -> Bool?
}

private struct ProjectedSmartFolderCandidate: SmartFolderCandidate {
    let input: SmartFolderRuleInput
    var summary: NoteSummary { input.summary }
    func plainText() -> String? { input.plainText }
    func checklistPresence() -> Bool? { input.checklist?.hasAny }
    func uncheckedChecklistPresence() -> Bool? { input.checklist?.hasUnchecked }
    func audioSegmentPresence() -> Bool? { input.hasAudioSegment }
    func attachmentPresence(of kind: AttachmentKind?) -> Bool? {
        guard let kinds = input.attachmentKinds else { return nil }
        return kind.map { kinds.contains($0) } ?? !kinds.isEmpty
    }
}

/// Body facts are computed only when the unchanged full-Note API actually needs them.
private struct LoadedSmartFolderCandidate: SmartFolderCandidate {
    let summary: NoteSummary
    private let note: Note
    private let attachments: [Attachment]
    private var cachedChecklistPresence: Bool?
    private var cachedUncheckedChecklist: Bool?
    private var cachedAudio: Bool?

    init(note: Note, attachments: [Attachment]) {
        self.summary = NoteSummary(note)
        self.note = note
        self.attachments = attachments
    }

    func plainText() -> String? { note.plainText }

    mutating func checklistPresence() -> Bool? {
        if let cachedChecklistPresence { return cachedChecklistPresence }
        for segment in note.document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs where paragraph.style == .checklist {
                cachedChecklistPresence = true
                if !paragraph.isChecked { cachedUncheckedChecklist = true }
                return true
            }
        }
        cachedChecklistPresence = false
        cachedUncheckedChecklist = false
        return false
    }

    mutating func uncheckedChecklistPresence() -> Bool? {
        if let cachedUncheckedChecklist { return cachedUncheckedChecklist }
        var hasAny = false
        for segment in note.document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs where paragraph.style == .checklist {
                hasAny = true
                if !paragraph.isChecked {
                    cachedChecklistPresence = true
                    cachedUncheckedChecklist = true
                    return true
                }
            }
        }
        cachedChecklistPresence = hasAny
        cachedUncheckedChecklist = false
        return false
    }

    mutating func audioSegmentPresence() -> Bool? {
        if let cachedAudio { return cachedAudio }
        let present = note.document.segments.contains {
            if case .audio = $0 { return true }
            return false
        }
        cachedAudio = present
        return present
    }

    func attachmentPresence(of kind: AttachmentKind?) -> Bool? {
        guard let kind else { return !attachments.isEmpty }
        return attachments.contains { $0.kind == kind }
    }
}

private enum CompiledSmartFolderRule: Sendable {
    case tag(exact: String, prefixWithSlash: String)
    case tagInvalid
    case createdSince(Date)
    case editedSince(Date)
    case checklist(ChecklistFilter)
    case hasAttachments(AttachmentKind?)
    case inFolder(UUID)
    case isPinned(Bool)
    case isLocked(Bool)
    case isQuickNote(Bool)
    case hasLinks(Bool)
    case textContains(String)

    private static let tagTrimCharacters = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)

    init(_ rule: SmartFolderRule, referenceDate: Date) {
        switch rule {
        case .tag(let rawTag):
            let normalized = rawTag.trimmingCharacters(in: Self.tagTrimCharacters).lowercased()
            self = normalized.isEmpty ? .tagInvalid : .tag(exact: normalized, prefixWithSlash: normalized + "/")
        case .createdWithinDays(let days):
            self = .createdSince(referenceDate.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400))
        case .editedWithinDays(let days):
            self = .editedSince(referenceDate.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400))
        case .checklist(let filter): self = .checklist(filter)
        case .hasAttachments(let kind): self = .hasAttachments(kind)
        case .inFolder(let folderId): self = .inFolder(folderId)
        case .isPinned(let expected): self = .isPinned(expected)
        case .isLocked(let expected): self = .isLocked(expected)
        case .isQuickNote(let expected): self = .isQuickNote(expected)
        case .hasLinks(let expected): self = .hasLinks(expected)
        case .textContains(let needle):
            self = .textContains(needle.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    var requiredInputs: SmartFolderInputRequirements {
        switch self {
        case .checklist: return .checklist
        case .hasAttachments(let kind):
            return kind == AttachmentKind.audio ? [.attachmentKinds, .audioSegment] : .attachmentKinds
        case .textContains(let text): return text.isEmpty ? [] : .plainText
        default: return []
        }
    }

    func decision<Candidate: SmartFolderCandidate>(
        for candidate: inout Candidate
    ) -> SmartFolderDecision {
        let note = candidate.summary
        if case .isLocked(let expected) = self { return result(note.isLocked == expected) }
        guard !note.isLocked else { return .doesNotMatch }

        switch self {
        case .tag(let exact, let prefixWithSlash):
            return result(note.tags.contains {
                let lower = $0.lowercased()
                return lower == exact || lower.hasPrefix(prefixWithSlash)
            })
        case .tagInvalid:
            return .doesNotMatch
        case .createdSince(let cutoff):
            return result(note.createdAt >= cutoff)
        case .editedSince(let cutoff):
            return result(note.updatedAt >= cutoff)
        case .checklist(let filter):
            switch filter {
            case .any:
                if note.hasChecklist { return .matches }
                guard let hasAny = candidate.checklistPresence() else { return .needsInput(.checklist) }
                return result(hasAny)
            case .hasUnchecked:
                guard let hasUnchecked = candidate.uncheckedChecklistPresence() else { return .needsInput(.checklist) }
                return result(hasUnchecked)
            case .allChecked:
                guard let hasUnchecked = candidate.uncheckedChecklistPresence() else { return .needsInput(.checklist) }
                if hasUnchecked { return .doesNotMatch }
                guard let hasAny = candidate.checklistPresence() else { return .needsInput(.checklist) }
                return result(hasAny)
            }
        case .hasAttachments(let expectedKind):
            guard let expectedKind else {
                if note.hasAttachments { return .matches }
                guard let present = candidate.attachmentPresence(of: nil) else { return .needsInput(.attachmentKinds) }
                return result(present)
            }
            if expectedKind == .sketch && note.hasSketches { return .matches }
            let recorded = candidate.attachmentPresence(of: expectedKind)
            if recorded == true { return .matches }
            if expectedKind == .audio {
                let hasAudio = candidate.audioSegmentPresence()
                if hasAudio == true { return .matches }
                var missing: SmartFolderInputRequirements = []
                if recorded == nil { missing.insert(.attachmentKinds) }
                if hasAudio == nil { missing.insert(.audioSegment) }
                return missing.isEmpty ? .doesNotMatch : .needsInput(missing)
            }
            return recorded == nil ? .needsInput(.attachmentKinds) : .doesNotMatch
        case .inFolder(let folderId):
            return result(note.folderId == folderId)
        case .isPinned(let expected):
            return result(note.isPinned == expected)
        case .isLocked(let expected):
            return result(note.isLocked == expected)
        case .isQuickNote(let expected):
            return result(note.isQuickNote == expected)
        case .hasLinks(let expected):
            return result(note.hasLinks == expected)
        case .textContains(let trimmed):
            if trimmed.isEmpty || note.title.localizedCaseInsensitiveContains(trimmed) { return .matches }
            guard let text = candidate.plainText() else { return .needsInput(.plainText) }
            return result(text.localizedCaseInsensitiveContains(trimmed))
        }
    }

    private func result(_ matches: Bool) -> SmartFolderDecision {
        matches ? .matches : .doesNotMatch
    }
}
