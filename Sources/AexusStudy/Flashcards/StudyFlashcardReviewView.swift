import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Review Queue Scope, Presentation Mode & Undo Snapshot

public enum StudyReviewQueueMode: String, CaseIterable, Identifiable, Sendable {
    case dueOnly
    case practiceAll

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dueOnly: return "今日待复习"
        case .practiceAll: return "练习全部"
        }
    }
}

private enum FlashcardCabinDisplayMode: String, CaseIterable, Identifiable {
    case stage
    case browser

    var id: String { rawValue }
}

private struct ReviewUndoRecord: Equatable {
    let previousCard: StudyFlashcard
    let updatedCard: StudyFlashcard
    let rating: FlashcardRating
    let previousStreak: Int
}

// MARK: - StudyFlashcardReviewView (MarginNote + Apple Notes Native FSRS Cabin)

/// Native macOS FSRS v4.5/v5 Spaced-Repetition Flashcard Review Cabin aligned with `AppleNotesTheme` / `StudyDesignTokens`.
/// Supports interactive multi-group `{{c1::answer::hint}}` Cloze masks, 3D spring card flipping,
/// `Space`/`Return` flip + `1/2/3/4` rating shortcuts + `←/→` card navigation + `⌘Z` undo,
/// deck filtering, searchable card browser list, inline card editing, and 1-click excerpt batch generation.
public struct StudyFlashcardReviewView: View {
    private let repository: StudyRepository?
    private let documentId: UUID?
    private let documentTitle: String?
    private let reviewScopeAllDocuments: Bool
    private let openingCardId: UUID?
    private let externalCards: [StudyFlashcard]?
    private let excerpts: [StudyExcerpt]
    private let deckFilter: String?
    private let accentColor: Color
    private let accentHex: String
    private let scheduler: FSRSScheduler

    private let onGradeCardCallback: ((_ card: StudyFlashcard, _ rating: FlashcardRating, _ updatedCard: StudyFlashcard) -> Void)?
    private let onUndoGradeCallback: ((_ restoredCard: StudyFlashcard) -> Void)?
    private let onGenerateFromExcerptsCallback: (() -> Void)?
    private let onCreateCardCallback: ((_ front: String, _ back: String, _ clozeSource: String?) -> Void)?
    private let onDeleteCardCallback: ((_ cardId: UUID) -> Void)?
    private let onJumpToExcerptCallback: ((_ excerptId: UUID) -> Void)?
    private let onStatsChangedCallback: (() -> Void)?

    @State private var internalCards: [StudyFlashcard] = []
    @State private var queueMode: StudyReviewQueueMode = .dueOnly
    @State private var displayMode: FlashcardCabinDisplayMode = .stage
    @State private var selectedDeckName: String? = nil
    @State private var browserSearchQuery: String = ""
    @State private var currentCardId: UUID? = nil
    @State private var isAnswerRevealed: Bool = false
    @State private var peekedClozeGroups: Set<String> = []
    @State private var completedInSessionIds: Set<UUID> = []
    @State private var sessionCountsByRating: [FlashcardRating: Int] = [:]
    @State private var reviewStreak: Int = 0
    @State private var undoStack: [ReviewUndoRecord] = []
    @State private var cardFlipDegrees: Double = 0

    @State private var isNewCardPopoverPresented: Bool = false
    @State private var newFrontDraft: String = ""
    @State private var newBackDraft: String = ""
    @State private var newClozeDraft: String = ""

    @State private var isEditCardPopoverPresented: Bool = false
    @State private var editFrontDraft: String = ""
    @State private var editBackDraft: String = ""
    @State private var editClozeDraft: String = ""

    @State private var statusBannerMessage: String? = nil
    @State private var keyMonitor: Any? = nil

    // MARK: Initializer A — Controlled / Store-Driven (Zero-Friction for StudyStudioWorkspaceView)

    public init(
        flashcards: [StudyFlashcard],
        reviewRepository: StudyRepository? = nil,
        excerpts: [StudyExcerpt] = [],
        documentTitle: String? = nil,
        reviewScopeAllDocuments: Bool = false,
        openingCardId: UUID? = nil,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        scheduler: FSRSScheduler = .standard,
        onGradeCard: @escaping (_ card: StudyFlashcard, _ rating: FlashcardRating, _ updatedCard: StudyFlashcard) -> Void,
        onUndoGrade: ((_ restoredCard: StudyFlashcard) -> Void)? = nil,
        onGenerateFromExcerpts: (() -> Void)? = nil,
        onCreateCard: ((_ front: String, _ back: String, _ clozeSource: String?) -> Void)? = nil,
        onDeleteCard: ((_ cardId: UUID) -> Void)? = nil,
        onJumpToExcerpt: ((_ excerptId: UUID) -> Void)? = nil
    ) {
        self.repository = reviewRepository
        self.documentId = excerpts.first?.documentId ?? flashcards.first?.documentId
        self.documentTitle = documentTitle
        self.reviewScopeAllDocuments = reviewScopeAllDocuments
        self.openingCardId = openingCardId
        self.externalCards = flashcards
        self.excerpts = excerpts
        self.deckFilter = nil
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.scheduler = scheduler
        self.onGradeCardCallback = onGradeCard
        self.onUndoGradeCallback = onUndoGrade
        self.onGenerateFromExcerptsCallback = onGenerateFromExcerpts
        self.onCreateCardCallback = onCreateCard
        self.onDeleteCardCallback = onDeleteCard
        self.onJumpToExcerptCallback = onJumpToExcerpt
        self.onStatsChangedCallback = nil
    }

    // MARK: Initializer B — Self-Managed Repository-Driven

    public init(
        repository: StudyRepository,
        document: StudyDocument? = nil,
        excerpts: [StudyExcerpt] = [],
        deckName: String? = nil,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        scheduler: FSRSScheduler = .standard,
        onJumpToExcerpt: ((_ excerptId: UUID) -> Void)? = nil,
        onStatsChanged: (() -> Void)? = nil
    ) {
        self.repository = repository
        self.documentId = document?.id
        self.documentTitle = document?.title
        self.reviewScopeAllDocuments = document == nil
        self.openingCardId = nil
        self.externalCards = nil
        self.excerpts = excerpts
        self.deckFilter = deckName
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.scheduler = scheduler
        self.onGradeCardCallback = nil
        self.onUndoGradeCallback = nil
        self.onGenerateFromExcerptsCallback = nil
        self.onCreateCardCallback = nil
        self.onDeleteCardCallback = nil
        self.onJumpToExcerptCallback = onJumpToExcerpt
        self.onStatsChangedCallback = onStatsChanged
    }

    // MARK: Derived State

    private var rawCards: [StudyFlashcard] {
        externalCards ?? internalCards
    }

    private var availableDeckNames: [String] {
        Array(Set(rawCards.map(\.deckName))).sorted()
    }

    private var allCards: [StudyFlashcard] {
        guard let selectedDeckName else { return rawCards }
        return rawCards.filter { $0.deckName == selectedDeckName }
    }

    private var excerptsById: [UUID: StudyExcerpt] {
        Dictionary(uniqueKeysWithValues: excerpts.map { ($0.id, $0) })
    }

    private var activeQueue: [StudyFlashcard] {
        reviewQueue(from: allCards, asOf: Date())
    }

    private func reviewQueue(from cards: [StudyFlashcard], asOf now: Date) -> [StudyFlashcard] {
        let eligible: [StudyFlashcard]
        switch queueMode {
        case .dueOnly:
            eligible = cards.filter { $0.dueAt <= now }
        case .practiceAll:
            eligible = cards.filter { !completedInSessionIds.contains($0.id) }
        }
        return eligible.sorted { lhs, rhs in
            if lhs.dueAt != rhs.dueAt { return lhs.dueAt < rhs.dueAt }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private var filteredBrowserCards: [StudyFlashcard] {
        let trimmed = browserSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return allCards }
        return allCards.filter { card in
            card.front.lowercased().contains(trimmed)
                || card.back.lowercased().contains(trimmed)
                || (card.clozeSource?.lowercased().contains(trimmed) ?? false)
                || card.deckName.lowercased().contains(trimmed)
        }
    }

    private var currentCard: StudyFlashcard? {
        let queue = activeQueue
        guard !queue.isEmpty else { return nil }
        if let currentCardId, let matched = queue.first(where: { $0.id == currentCardId }) {
            return matched
        }
        return queue.first
    }

    private var unlinkedExcerptsCount: Int {
        guard !excerpts.isEmpty else { return 0 }
        let covered = Set(rawCards.compactMap(\.excerptId))
        return excerpts.filter { !covered.contains($0.id) }.count
    }

    private var sessionReviewedTotal: Int {
        sessionCountsByRating.values.reduce(0, +)
    }

    private var sessionRecallPercentage: Int {
        let total = sessionReviewedTotal
        guard total > 0 else { return 100 }
        let againCount = sessionCountsByRating[.again, default: 0]
        let passed = max(0, total - againCount)
        return Int((Double(passed) / Double(total) * 100.0).rounded())
    }

    private var canPersistDirectCardEdits: Bool {
        onUndoGradeCallback != nil || repository != nil
    }

    // MARK: Body

    public var body: some View {
        let cards = allCards
        let now = Date()
        let mastery = FlashcardMasteryBreakdown(cards: cards, asOf: now)
        let queue = displayMode == .stage ? reviewQueue(from: cards, asOf: now) : []
        let index = currentCardId.flatMap { id in queue.firstIndex { $0.id == id } } ?? 0
        let deckCounts = rawCards.reduce(into: [String: Int]()) { $0[$1.deckName, default: 0] += 1 }

        VStack(spacing: 0) {
            reviewTopBar(mastery: mastery)
            StudyHairlineDivider(axis: .horizontal)
            masteryDistributionStrip(mastery)
            if deckCounts.count > 1 {
                StudyHairlineDivider(axis: .horizontal)
                deckFilterStrip(counts: deckCounts)
            }
            StudyHairlineDivider(axis: .horizontal)

            ZStack(alignment: .bottom) {
                StudyDesignTokens.canvasBackground
                    .ignoresSafeArea()

                if displayMode == .browser {
                    cardBrowserListView
                } else if cards.isEmpty {
                    emptyDeckPlaceholder
                } else if queue.indices.contains(index) {
                    activeReviewCabin(for: queue[index], index: index, count: queue.count)
                } else {
                    allCaughtUpState
                }

                if let banner = statusBannerMessage {
                    Text(banner)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(StudyDesignTokens.cardBackground)
                                .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
                        )
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(StudyDesignTokens.canvasBackground)
        .onAppear {
            reloadRepositoryCardsIfNeeded()
            syncCurrentCardSelection()
            installKeyboardShortcuts()
        }
        .onDisappear {
            removeKeyboardShortcuts()
        }
        .onChange(of: openingCardId, initial: true) { _, id in
            guard let id, rawCards.contains(where: { $0.id == id }) else { return }
            displayMode = .stage
            queueMode = .practiceAll
            selectedDeckName = nil
            completedInSessionIds.remove(id)
            currentCardId = id
            resetCardFaceState()
        }
        .onChange(of: rawCards) { _, _ in
            if let selectedDeckName, !availableDeckNames.contains(selectedDeckName) {
                self.selectedDeckName = nil
            }
            syncCurrentCardSelection()
        }
        .onChange(of: documentId) { _, _ in
            completedInSessionIds.removeAll()
            selectedDeckName = nil
            resetCardFaceState()
            reloadRepositoryCardsIfNeeded()
            syncCurrentCardSelection()
        }
    }

    // MARK: - 1. Top Control Header

    private var reviewTitle: String? {
        selectedDeckName ?? deckFilter ?? (reviewScopeAllDocuments ? "全书架" : documentTitle)
    }

    private func reviewTopBar(mastery: FlashcardMasteryBreakdown) -> some View {
        ViewThatFits(in: .horizontal) {
            reviewTopBarContent(compact: false, mastery: mastery)
            reviewTopBarContent(compact: true, mastery: mastery)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(StudyDesignTokens.sidebarBackground)
    }

    private func reviewTopBarContent(compact: Bool, mastery: FlashcardMasteryBreakdown) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.stack.badge.play")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))

                if !compact {
                    Text("FSRS 记忆舱")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .lineLimit(1)
                        .fixedSize()

                    if let reviewTitle, !reviewTitle.isEmpty {
                        Text("· \(reviewTitle)")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            if !compact && reviewStreak >= 2 {
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("连胜 \(reviewStreak)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .fixedSize()
                }
                .foregroundStyle(Color(studyHex: "#FF9500"))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(studyHex: "#FF9500").opacity(0.14))
                )
            }

            Spacer(minLength: 4)

            // Queue Scope Switcher (Due Only vs Practice All)
            HStack(spacing: 2) {
                ForEach(StudyReviewQueueMode.allCases) { mode in
                    let isSelected = (queueMode == mode && displayMode == .stage)
                    let badgeCount = (mode == .dueOnly) ? mastery.dueCount : mastery.totalCount
                    Button {
                        withAnimation(StudyDesignTokens.microSpring) {
                            displayMode = .stage
                            queueMode = mode
                            if mode == .practiceAll {
                                completedInSessionIds.removeAll()
                            }
                            resetCardFaceState()
                            syncCurrentCardSelection()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(compact ? (mode == .dueOnly ? "待复习" : "全部") : mode.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .fixedSize()
                            Text("\(badgeCount)")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? accentColor.opacity(0.22) : StudyDesignTokens.hoverSurface)
                                )
                        }
                        .foregroundStyle(isSelected ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                        .padding(.horizontal, compact ? 6.5 : 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? StudyDesignTokens.cardBackground : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudyDesignTokens.secondarySurface)
            )

            // Card Deck Browser Toggle
            Button {
                withAnimation(StudyDesignTokens.microSpring) {
                    displayMode = (displayMode == .stage) ? .browser : .stage
                }
            } label: {
                Image(systemName: displayMode == .browser ? "rectangle.portrait.on.rectangle.portrait.fill" : "list.bullet.rectangle")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(displayMode == .browser ? StudyDesignTokens.accessibleAccentText(for: accentHex) : StudyDesignTokens.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(displayMode == .browser ? accentColor.opacity(0.15) : StudyDesignTokens.secondarySurface)
                    )
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help(displayMode == .browser ? "返回翻转复习台" : "浏览与检索全部闪卡")

            if !excerpts.isEmpty && (onGenerateFromExcerptsCallback != nil || repository != nil) {
                Button {
                    triggerBatchGenerateFromExcerpts()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 11.5, weight: .semibold))
                        if !compact {
                            Text(unlinkedExcerptsCount > 0 ? "摘录制卡 (\(unlinkedExcerptsCount))" : "同步摘录卡")
                                .font(.system(size: 11.5, weight: .medium))
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                    .padding(.horizontal, compact ? 7 : 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accentColor.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("从当前文献摘录一键批量生成 FSRS 挖空/问答闪卡")
            }

            if onCreateCardCallback != nil || repository != nil {
                Button {
                    isNewCardPopoverPresented.toggle()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(StudyDesignTokens.secondarySurface)
                        )
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("新建 FSRS 闪卡（支持 {{c1::答案::提示}} 多挖空拆卡）")
                .popover(isPresented: $isNewCardPopoverPresented, arrowEdge: .bottom) {
                    newFlashcardPopover
                }
            }

            if !undoStack.isEmpty {
                Button {
                    performUndoLastGrade()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(StudyDesignTokens.secondarySurface)
                        )
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("撤销上一次评分 (⌘Z)")
            }
        }
    }

    // MARK: - 2. Mastery Distribution & Multi-Deck Strips

    private func masteryDistributionStrip(_ m: FlashcardMasteryBreakdown) -> some View {
        let total = max(1, m.totalCount)

        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                masteryLegendItem(label: "新卡", count: m.newCount, hex: FlashcardState.new.badgeColorHex)
                masteryLegendItem(label: "学习中", count: m.learningCount, hex: FlashcardState.learning.badgeColorHex)
                masteryLegendItem(label: "重学", count: m.relearningCount, hex: FlashcardState.relearning.badgeColorHex)
                masteryLegendItem(label: "巩固中", count: m.reviewCount, hex: FlashcardState.review.badgeColorHex)

                Spacer(minLength: 6)

                if m.totalCount > 0 {
                    Text("稳定掌握 \(Int((m.masteryFraction * 100).rounded()))% · 成熟 \(m.matureCount)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
            }

            GeometryReader { geo in
                let w = max(0, geo.size.width)
                HStack(spacing: 1.5) {
                    if m.totalCount == 0 {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(StudyDesignTokens.secondarySurface)
                    } else {
                        if m.newCount > 0 {
                            Rectangle()
                                .fill(Color(studyHex: FlashcardState.new.badgeColorHex))
                                .frame(width: max(4, w * CGFloat(m.newCount) / CGFloat(total)))
                        }
                        if m.learningCount > 0 {
                            Rectangle()
                                .fill(Color(studyHex: FlashcardState.learning.badgeColorHex))
                                .frame(width: max(4, w * CGFloat(m.learningCount) / CGFloat(total)))
                        }
                        if m.relearningCount > 0 {
                            Rectangle()
                                .fill(Color(studyHex: FlashcardState.relearning.badgeColorHex))
                                .frame(width: max(4, w * CGFloat(m.relearningCount) / CGFloat(total)))
                        }
                        if m.reviewCount > 0 {
                            Rectangle()
                                .fill(Color(studyHex: FlashcardState.review.badgeColorHex))
                                .frame(width: max(4, w * CGFloat(m.reviewCount) / CGFloat(total)))
                        }
                    }
                }
                .clipShape(Capsule(style: .continuous))
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(StudyDesignTokens.listBackground)
    }

    private func deckFilterStrip(counts: [String: Int]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                deckPillButton(title: "全部卡组 (\(rawCards.count))", isSelected: selectedDeckName == nil) {
                    selectedDeckName = nil
                    resetCardFaceState()
                    syncCurrentCardSelection()
                }

                ForEach(counts.keys.sorted(), id: \.self) { deck in
                    let count = counts[deck, default: 0]
                    deckPillButton(title: "\(deck) (\(count))", isSelected: selectedDeckName == deck) {
                        selectedDeckName = deck
                        resetCardFaceState()
                        syncCurrentCardSelection()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(StudyDesignTokens.listBackground)
    }

    private func deckPillButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? StudyDesignTokens.accessibleAccentText(for: accentHex) : StudyDesignTokens.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? accentColor.opacity(0.15) : StudyDesignTokens.secondarySurface)
                )
        }
        .buttonStyle(.plain)
        .studyPointingHand()
    }

    private func masteryLegendItem(label: String, count: Int, hex: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color(studyHex: hex))
                .frame(width: 7, height: 7)
            Text("\(label) \(count)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudyDesignTokens.secondaryText)
        }
    }

    // MARK: - 3. Searchable Card Browser View

    private var cardBrowserListView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextField("搜索闪卡问题、答案或挖空内容…", text: $browserSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !browserSearchQuery.isEmpty {
                    Button {
                        browserSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
                Spacer()
                Text("共 \(filteredBrowserCards.count) 张")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(StudyDesignTokens.cardBackground)

            StudyHairlineDivider(axis: .horizontal)

            if filteredBrowserCards.isEmpty {
                Spacer()
                Text(allCards.isEmpty ? "当前卡组暂无闪卡" : "未找到匹配的闪卡")
                    .font(.system(size: 13))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredBrowserCards) { card in
                            browserCardRow(card)
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func browserCardRow(_ card: StudyFlashcard) -> some View {
        let now = Date()
        let isDue = card.dueAt <= now
        let dueText = isDue ? "已到期" : FSRSScheduler.formatInterval(from: now, to: card.dueAt)

        return HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(Color(studyHex: card.state.badgeColorHex))
                .frame(width: 8, height: 8)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 4) {
                Text(card.front)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .lineLimit(2)

                Text(card.back)
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(card.deckName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)

                    Text(String(format: "S %.1fd · D %.1f · 复习 %d 次", card.stability, card.difficulty, card.reps))
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                Text(dueText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isDue ? StudyDesignTokens.accessibleAccentText(for: accentHex) : StudyDesignTokens.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isDue ? accentColor.opacity(0.15) : StudyDesignTokens.secondarySurface)
                    )

                Button("立即练习") {
                    withAnimation(StudyDesignTokens.microSpring) {
                        if !isDue {
                            queueMode = .practiceAll
                            completedInSessionIds.remove(card.id)
                        } else {
                            queueMode = .dueOnly
                        }
                        currentCardId = card.id
                        resetCardFaceState()
                        displayMode = .stage
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                .studyPointingHand()
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - 4. Active Flashcard Stage & Rating Dock

    private func activeReviewCabin(for card: StudyFlashcard, index: Int, count: Int) -> some View {
        let linkedExcerpt = card.excerptId.flatMap { excerptsById[$0] }
        let previews = scheduler.orderedPreviews(for: card, now: Date())
        let parsedCloze: ParsedCloze? = {
            if let src = card.clozeSource, !src.isEmpty {
                let p = ClozeParser.parse(src)
                if p.hasCloze { return p }
            }
            let pFront = ClozeParser.parse(card.front)
            return pFront.hasCloze ? pFront : nil
        }()

        return VStack(spacing: 16) {
            // Queue progress + Previous/Next stepper
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Button {
                        stepQueueCard(delta: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(StudyDesignTokens.secondarySurface)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(count <= 1)
                    .studyPointingHand(count > 1)

                    Text("进度 \(index + 1) / \(count)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(StudyDesignTokens.secondaryText)

                    Button {
                        stepQueueCard(delta: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(StudyDesignTokens.secondarySurface)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(count <= 1)
                    .studyPointingHand(count > 1)
                }

                Spacer()

                HStack(spacing: 8) {
                    if card.state != .new && card.stability > 0 {
                        let rPct = Int((scheduler.retrievability(of: card) * 100.0).rounded())
                        Text(String(format: "S %.1fd · D %.1f · R %d%%", card.stability, card.difficulty, rPct))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }

                    Text(card.state.localizedLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(studyHex: card.state.badgeColorHex))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(studyHex: card.state.badgeColorHex).opacity(0.14))
                        )
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)

            // Main 3D Interactive Flashcard Surface
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Card Metadata Header
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color(studyHex: linkedExcerpt?.colorHex ?? accentHex))
                            .frame(width: 4, height: 18)

                        Text(card.deckName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StudyDesignTokens.secondaryText)

                        if parsedCloze != nil {
                            Text("CLOZE")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accentColor.opacity(0.14))
                                )
                        }

                        Spacer()

                        if let excerptId = card.excerptId, let onJumpToExcerptCallback {
                            Button {
                                onJumpToExcerptCallback(excerptId)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.text.magnifyingglass")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(linkedExcerpt?.pageBadgeText ?? "原文")
                                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accentColor.opacity(0.13))
                                )
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                            .help("定位到原文摘录")
                        }

                        if canPersistDirectCardEdits {
                            Button {
                                editFrontDraft = card.front
                                editBackDraft = card.back
                                editClozeDraft = card.clozeSource ?? ""
                                isEditCardPopoverPresented = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                            .help("编辑此闪卡内容")
                            .popover(isPresented: $isEditCardPopoverPresented, arrowEdge: .bottom) {
                                editFlashcardPopover(for: card)
                            }
                        }

                        if onDeleteCardCallback != nil || repository != nil {
                            Button {
                                deleteFlashcard(card)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                            .help("删除此闪卡")
                        }
                    }

                    // Question / Cloze Passage
                    if let parsed = parsedCloze {
                        clozePassageView(parsed: parsed)
                    } else {
                        Text(card.front)
                            .font(.system(size: 18.5, weight: .semibold))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Snapshot image preview when linked to a rectSnapshot excerpt
                    if let snapPath = linkedExcerpt?.snapshotImagePath,
                       !snapPath.isEmpty,
                       let nsImg = NSImage(contentsOfFile: snapPath) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 210)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
                            )
                    }

                    // Answer Backside (revealed smoothly)
                    if isAnswerRevealed {
                        StudyHairlineDivider(axis: .horizontal)
                            .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 10) {
                            Label("答案与解析", systemImage: "checkmark.seal.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(studyHex: "#34C759"))

                            Text(card.back)
                                .font(.system(size: 15.5, weight: .regular))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                                .lineSpacing(4.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if let excerpt = linkedExcerpt, !excerpt.tags.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(excerpt.tags, id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(StudyDesignTokens.secondaryText)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(StudyDesignTokens.secondarySurface)
                                            )
                                    }
                                }
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(StudyDesignTokens.cardBackground)
                        .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            isAnswerRevealed
                                ? StudyDesignTokens.selectedBorder(accent: accentColor)
                                : StudyDesignTokens.subtleBorder,
                            lineWidth: isAnswerRevealed ? 1.1 : 0.75
                        )
                )
                .rotation3DEffect(
                    .degrees(cardFlipDegrees),
                    axis: (x: 0.0, y: 1.0, z: 0.0),
                    perspective: 0.45
                )
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
            }

            // Bottom Action Bar: Either Reveal Button or 4-Grade FSRS Buttons
            VStack(spacing: 8) {
                if !isAnswerRevealed {
                    Button {
                        handleSpaceOrRevealAction(for: card, parsedCloze: parsedCloze)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "eye.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(nextRevealButtonTitle(parsedCloze: parsedCloze))
                                .font(.system(size: 14, weight: .semibold))
                            Text("Space")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.black.opacity(0.12))
                                )
                        }
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                        .frame(maxWidth: 360)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(accentColor)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                } else {
                    HStack(spacing: 10) {
                        ForEach(previews, id: \.rating) { preview in
                            ratingActionButton(preview: preview, card: card)
                        }
                    }
                    .padding(.horizontal, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                Text("快捷键：Space / ⏎ 翻面 · 1 重来 · 2 困难 · 3 良好 · 4 简单 · ←/→ 切卡 · ⌘Z 撤销")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
            }
            .padding(.bottom, 16)
        }
    }

    // MARK: - Interactive Cloze Passage Renderer

    private func clozePassageView(parsed: ParsedCloze) -> some View {
        let segs = ClozeParser.segments(
            for: parsed,
            activeGroup: nil,
            revealedGroups: peekedClozeGroups,
            revealAll: isAnswerRevealed
        )

        return VStack(alignment: .leading, spacing: 12) {
            clozeInlineAttributedText(segments: segs)
                .font(.system(size: 18, weight: .medium))
                .lineSpacing(6)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !isAnswerRevealed {
                let unrevealedBlanks = segs.compactMap { seg -> (group: String, hint: String?)? in
                    if case .blank(_, let grp, _, let hint, let revealed, true) = seg, !revealed {
                        return (grp, hint)
                    }
                    return nil
                }
                if !unrevealedBlanks.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(unrevealedBlanks.enumerated()), id: \.offset) { _, item in
                            Button {
                                withAnimation(StudyDesignTokens.microSpring) {
                                    _ = peekedClozeGroups.insert(item.group)
                                    if peekedClozeGroups.count >= parsed.groups.count {
                                        revealCardWithFlip()
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("揭晓 \(item.group.uppercased())\(item.hint.map { " (\($0))" } ?? "")")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accentColor.opacity(0.14))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(accentColor.opacity(0.35), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                        }
                    }
                }
            }
        }
    }

    private func clozeInlineAttributedText(segments: [ClozeSegment]) -> Text {
        var combined = Text("")
        for seg in segments {
            switch seg {
            case .text(_, let content):
                combined = combined + Text(content)
                    .foregroundColor(StudyDesignTokens.primaryText)
            case .blank(_, _, let answer, let hint, let isRevealed, _):
                if isRevealed {
                    combined = combined + Text(" \(answer) ")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(Color(studyHex: "#34C759"))
                        .underline(true, color: Color(studyHex: "#34C759").opacity(0.6))
                } else {
                    let placeholder = hint.map { "［ \($0) ］" } ?? "［  …  ］"
                    combined = combined + Text(placeholder)
                        .font(.system(size: 17.5, weight: .bold, design: .rounded))
                        .foregroundColor(StudyDesignTokens.accessibleAccentText(for: accentHex))
                }
            }
        }
        return combined
    }

    // MARK: - 4-Grade FSRS Button

    private func ratingActionButton(preview: FSRSReviewPreview, card: StudyFlashcard) -> some View {
        let color = Color(studyHex: preview.rating.accentHex)
        return Button {
            submitGrade(preview.rating, for: card)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Text(preview.rating.shortcutLabel)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(color.opacity(0.15))
                        )
                    Text(preview.rating.localizedSubtitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }

                Text(preview.formattedInterval)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(color)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudyDesignTokens.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(color.opacity(0.42), lineWidth: 1.0)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 10, showHoverBackground: false))
        .studyPointingHand()
        .help("\(preview.rating.displayName) (\(preview.rating.shortcutLabel)) — 下次复习：\(preview.formattedInterval)")
    }

    // MARK: - Empty & Caught-Up States

    private var emptyDeckPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.stack.badge.sparkles")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))

            Text("尚无 FSRS 记忆闪卡")
                .font(.system(size: 16.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Text("在左侧精读文献中划词摘录，或使用 {{c1::关键词::提示}} 标注挖空，即可一键生成遵循 FSRS v5 遗忘曲线的复习闪卡。")
                .font(.system(size: 13))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                if !excerpts.isEmpty && (onGenerateFromExcerptsCallback != nil || repository != nil) {
                    Button {
                        triggerBatchGenerateFromExcerpts()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles.rectangle.stack")
                            Text("从当前 \(excerpts.count) 条摘录一键制卡")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accentColor)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                if onCreateCardCallback != nil || repository != nil {
                    Button {
                        isNewCardPopoverPresented = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.circle")
                            Text("手动新建闪卡")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(StudyDesignTokens.cardBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.top, 4)
        }
        .padding(32)
    }

    private var allCaughtUpState: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color(studyHex: "#34C759"))

            Text(queueMode == .dueOnly ? "今日到期闪卡已全部完成" : "本轮全卡练习已完成")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            if sessionReviewedTotal > 0 {
                Text("本次共复习 \(sessionReviewedTotal) 张 · 记忆保持率 \(sessionRecallPercentage)%")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            } else {
                Text("所有卡片均处于最佳记忆稳定期内，无需重复刷题。")
                    .font(.system(size: 13))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        completedInSessionIds.removeAll()
                        queueMode = .practiceAll
                        resetCardFaceState()
                        syncCurrentCardSelection()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                        Text("自由练习全部卡片 (\(allCards.count))")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentColor)
                    )
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                if unlinkedExcerptsCount > 0 && (onGenerateFromExcerptsCallback != nil || repository != nil) {
                    Button {
                        triggerBatchGenerateFromExcerpts()
                    } label: {
                        Text("导入新增 \(unlinkedExcerptsCount) 条摘录卡")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(StudyDesignTokens.cardBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.top, 4)
        }
        .padding(32)
    }

    // MARK: - New & Edit Flashcard Popovers

    private var newFlashcardPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("新建 FSRS 记忆闪卡")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button("智能挖空示例") {
                    if newClozeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        newClozeDraft = "海马体通过 {{c1::长时程增强 (LTP)::突触机制}} 将短期工作记忆巩固为 {{c2::新皮层长期记忆::存储位置}}。"
                    } else {
                        newClozeDraft = ClozeParser.autoCloze(from: newClozeDraft)
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                .studyPointingHand()
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Cloze 挖空句子（可选，支持 {{c1::答案::提示}} 多挖空自动拆卡）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextEditor(text: $newClozeDraft)
                    .font(.system(size: 12.5))
                    .frame(height: 68)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudyDesignTokens.secondarySurface)
                    )
            }

            if newClozeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("正面问题 (Front)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    TextField("输入问题或概念名称…", text: $newFrontDraft)
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("背面补充解析 (Back)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextEditor(text: $newBackDraft)
                    .font(.system(size: 12.5))
                    .frame(height: 58)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudyDesignTokens.secondarySurface)
                    )
            }

            HStack(spacing: 8) {
                Spacer()
                Button(action: { isNewCardPopoverPresented = false }) {
                    Text("取消")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                .studyPointingHand()

                Button(action: { createNewFlashcardFromDraft() }) {
                    Text("创建闪卡")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5.5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                .disabled(
                    newClozeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && newFrontDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .studyPointingHand()
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private func editFlashcardPopover(for card: StudyFlashcard) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("编辑闪卡内容")
                .font(.system(size: 14, weight: .bold))

            VStack(alignment: .leading, spacing: 4) {
                Text("正面问题 (Front)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextField("问题…", text: $editFrontDraft)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Cloze 挖空源文本（可选）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextEditor(text: $editClozeDraft)
                    .font(.system(size: 12.5))
                    .frame(height: 56)
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudyDesignTokens.secondarySurface)
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("背面答案 (Back)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextEditor(text: $editBackDraft)
                    .font(.system(size: 12.5))
                    .frame(height: 64)
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudyDesignTokens.secondarySurface)
                    )
            }

            HStack(spacing: 8) {
                Spacer()
                Button(action: { isEditCardPopoverPresented = false }) {
                    Text("取消")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                .studyPointingHand()

                Button(action: { saveEditedCard(original: card) }) {
                    Text("保存修改")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5.5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                .studyPointingHand()
            }
        }
        .padding(16)
        .frame(width: 370)
    }

    // MARK: - Actions & Keyboard Shortcuts

    private func stepQueueCard(delta: Int) {
        let queue = activeQueue
        guard queue.count > 1 else { return }
        let idx = currentCardId.flatMap { id in queue.firstIndex { $0.id == id } } ?? 0
        let nextIdx = (idx + delta + queue.count) % queue.count
        withAnimation(StudyDesignTokens.microSpring) {
            currentCardId = queue[nextIdx].id
            resetCardFaceState()
        }
    }

    private func nextRevealButtonTitle(parsedCloze: ParsedCloze?) -> String {
        if let parsed = parsedCloze {
            let remaining = parsed.groups.filter { !peekedClozeGroups.contains($0) }
            if remaining.count > 1 {
                return "揭晓下一处挖空 (\(remaining[0].uppercased()))"
            }
        }
        return "显示答案"
    }

    private func handleSpaceOrRevealAction(for card: StudyFlashcard, parsedCloze: ParsedCloze?) {
        if let parsed = parsedCloze {
            let unrevealed = parsed.groups.filter { !peekedClozeGroups.contains($0) }
            if unrevealed.count > 1 {
                withAnimation(StudyDesignTokens.microSpring) {
                    _ = peekedClozeGroups.insert(unrevealed[0])
                }
                return
            }
        }
        revealCardWithFlip()
    }

    private func revealCardWithFlip() {
        guard !isAnswerRevealed else { return }
        withAnimation(.easeIn(duration: 0.11)) {
            cardFlipDegrees = 88.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            cardFlipDegrees = -88.0
            isAnswerRevealed = true
            withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                cardFlipDegrees = 0.0
            }
        }
    }

    private func submitGrade(_ rating: FlashcardRating, for card: StudyFlashcard) {
        let updated: StudyFlashcard
        if let repository {
            guard let saved = try? repository.recordFlashcardReview(card: card, rating: rating, scheduler: scheduler) else {
                flashBanner("未能保存评分")
                return
            }
            updated = saved.card
        } else {
            updated = scheduler.schedule(card: card, rating: rating)
        }
        let prevStreak = reviewStreak

        undoStack.append(
            ReviewUndoRecord(
                previousCard: card,
                updatedCard: updated,
                rating: rating,
                previousStreak: prevStreak
            )
        )

        if rating == .again {
            reviewStreak = 0
        } else {
            reviewStreak += 1
        }
        sessionCountsByRating[rating, default: 0] += 1
        if queueMode == .practiceAll && rating != .again {
            completedInSessionIds.insert(card.id)
        }

        if let onGradeCardCallback {
            onGradeCardCallback(card, rating, updated)
        } else {
            reloadRepositoryCardsIfNeeded()
            onStatsChangedCallback?()
        }

        withAnimation(StudyDesignTokens.panelSpring) {
            resetCardFaceState()
            let queue = activeQueue
            currentCardId = queue.first(where: { $0.id != card.id })?.id ?? queue.first?.id
        }
    }

    private func performUndoLastGrade() {
        guard let last = undoStack.last else { return }
        let restored: StudyFlashcard
        if let repository {
            guard let saved = try? repository.undoLastFlashcardReview(
                id: last.updatedCard.id, sessionReview: (last.updatedCard, last.previousCard)
            ) else {
                flashBanner("未能撤销这次评分")
                return
            }
            restored = saved
        } else {
            restored = last.previousCard
        }
        undoStack.removeLast()
        reviewStreak = last.previousStreak
        let prevCount = sessionCountsByRating[last.rating, default: 0]
        sessionCountsByRating[last.rating] = max(0, prevCount - 1)
        completedInSessionIds.remove(last.previousCard.id)

        if let onUndoGradeCallback {
            onUndoGradeCallback(restored)
        } else {
            reloadRepositoryCardsIfNeeded()
            onStatsChangedCallback?()
        }

        withAnimation(StudyDesignTokens.microSpring) {
            displayMode = .stage
            currentCardId = last.previousCard.id
            resetCardFaceState()
        }
        flashBanner("已撤销上一张评分")
    }

    private func saveEditedCard(original: StudyFlashcard) {
        var updated = original
        let cleanCloze = editClozeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.clozeSource = cleanCloze.isEmpty ? nil : cleanCloze
        if !cleanCloze.isEmpty && ClozeParser.parse(cleanCloze).hasCloze {
            updated.front = ClozeParser.renderMaskedFront(cleanCloze)
        } else {
            let cleanFront = editFrontDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanFront.isEmpty {
                updated.front = cleanFront
            }
        }
        let cleanBack = editBackDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBack.isEmpty {
            updated.back = cleanBack
        }
        updated.updatedAt = Date()

        if let repository {
            guard let saved = try? repository.updateFlashcardContent(updated) else {
                flashBanner("未能保存闪卡修改")
                return
            }
            updated = saved
        }
        if let onUndoGradeCallback {
            onUndoGradeCallback(updated)
        } else {
            reloadRepositoryCardsIfNeeded()
            onStatsChangedCallback?()
        }
        isEditCardPopoverPresented = false
        flashBanner("已更新闪卡内容")
    }

    private func triggerBatchGenerateFromExcerpts() {
        if let onGenerateFromExcerptsCallback {
            onGenerateFromExcerptsCallback()
            flashBanner("已从文献摘录同步生成 FSRS 闪卡")
            return
        }
        guard let repository else { return }
        let created = (try? repository.generateFlashcardsFromExcerpts(
            excerpts,
            deckName: deckFilter ?? documentTitle ?? "Default",
            autoClozePlainExcerpts: true
        )) ?? []
        reloadRepositoryCardsIfNeeded()
        onStatsChangedCallback?()
        flashBanner(created.isEmpty ? "当前摘录均已生成过闪卡" : "成功新增 \(created.count) 张 FSRS 闪卡")
    }

    private func createNewFlashcardFromDraft() {
        let cleanCloze = newClozeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFront = newFrontDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBack = newBackDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDeck = selectedDeckName ?? deckFilter ?? documentTitle ?? "Default"

        if !cleanCloze.isEmpty {
            let expanded = ClozeParser.expandToFlashcards(
                text: cleanCloze,
                extraBack: cleanBack,
                documentId: documentId,
                deckName: targetDeck
            )
            if let onCreateCardCallback {
                for item in expanded {
                    onCreateCardCallback(item.front, item.back, item.clozeSource)
                }
            } else if let repository {
                try? repository.saveFlashcardsBatch(expanded, preserveUpdatedAt: true)
                reloadRepositoryCardsIfNeeded()
                onStatsChangedCallback?()
            }
            flashBanner("已创建 \(expanded.count) 张挖空闪卡")
        } else if !cleanFront.isEmpty {
            let effectiveBack = cleanBack.isEmpty ? cleanFront : cleanBack
            if let onCreateCardCallback {
                onCreateCardCallback(cleanFront, effectiveBack, nil)
            } else if let repository {
                let card = StudyFlashcard(
                    documentId: documentId,
                    front: cleanFront,
                    back: effectiveBack,
                    deckName: targetDeck
                )
                _ = try? repository.saveFlashcard(card, preserveUpdatedAt: true)
                reloadRepositoryCardsIfNeeded()
                onStatsChangedCallback?()
            }
            flashBanner("已新建问答闪卡")
        }

        newClozeDraft = ""
        newFrontDraft = ""
        newBackDraft = ""
        isNewCardPopoverPresented = false
    }

    private func deleteFlashcard(_ card: StudyFlashcard) {
        if let onDeleteCardCallback {
            onDeleteCardCallback(card.id)
        } else if let repository {
            try? repository.deleteFlashcard(id: card.id)
            reloadRepositoryCardsIfNeeded()
            onStatsChangedCallback?()
        }
        resetCardFaceState()
        syncCurrentCardSelection()
    }

    private func reloadRepositoryCardsIfNeeded() {
        guard externalCards == nil, let repository else { return }
        internalCards = (try? repository.fetchAllFlashcards(
            documentId: documentId,
            deckName: deckFilter
        )) ?? []
    }

    private func syncCurrentCardSelection() {
        let queue = activeQueue
        if let currentCardId, queue.contains(where: { $0.id == currentCardId }) {
            return
        }
        currentCardId = queue.first?.id
    }

    private func resetCardFaceState() {
        isAnswerRevealed = false
        peekedClozeGroups.removeAll()
        cardFlipDegrees = 0
    }

    private func flashBanner(_ text: String) {
        withAnimation(StudyDesignTokens.microSpring) {
            statusBannerMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if statusBannerMessage == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    statusBannerMessage = nil
                }
            }
        }
    }

    // MARK: - Local AppKit Keyboard Monitor (`Space`/`Return`, `1`~`4`, `←`/`→`, `⌘Z`)

    private func installKeyboardShortcuts() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard displayMode == .stage,
                  !isNewCardPopoverPresented,
                  !isEditCardPopoverPresented else {
                return event
            }
            guard let keyWindow = NSApp.keyWindow, keyWindow.sheets.isEmpty else {
                return event
            }
            if let responder = keyWindow.firstResponder {
                if responder is NSText || responder is NSTextView || responder is NSTextField {
                    return event
                }
                let typeName = String(describing: type(of: responder))
                if typeName.contains("Web") || typeName.contains("Text") {
                    return event
                }
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
                if !undoStack.isEmpty {
                    performUndoLastGrade()
                    return nil
                }
                return event
            }

            let nonArrowFlags = flags.subtracting([.numericPad, .function])
            guard nonArrowFlags.isEmpty else { return event }
            guard let card = currentCard else { return event }

            // Left / Right arrow keys navigate active review queue
            if event.keyCode == 123 { // Left arrow
                stepQueueCard(delta: -1)
                return nil
            }
            if event.keyCode == 124 { // Right arrow
                stepQueueCard(delta: 1)
                return nil
            }

            let chars = event.charactersIgnoringModifiers ?? ""
            if event.keyCode == 49 || event.keyCode == 36 || chars == " " {
                let parsed: ParsedCloze? = {
                    if let src = card.clozeSource, !src.isEmpty {
                        let p = ClozeParser.parse(src)
                        if p.hasCloze { return p }
                    }
                    let pFront = ClozeParser.parse(card.front)
                    return pFront.hasCloze ? pFront : nil
                }()
                if !isAnswerRevealed {
                    handleSpaceOrRevealAction(for: card, parsedCloze: parsed)
                    return nil
                }
                return event
            }

            if isAnswerRevealed {
                switch chars {
                case "1":
                    submitGrade(.again, for: card)
                    return nil
                case "2":
                    submitGrade(.hard, for: card)
                    return nil
                case "3":
                    submitGrade(.good, for: card)
                    return nil
                case "4":
                    submitGrade(.easy, for: card)
                    return nil
                default:
                    break
                }
            }
            return event
        }
    }

    private func removeKeyboardShortcuts() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
