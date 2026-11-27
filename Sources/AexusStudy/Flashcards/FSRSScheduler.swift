import Foundation
import AexusCore

// MARK: - FSRS v4.5 / v5 Parameters & Scheduling Result

/// Configuration parameters for the Free Spaced Repetition Scheduler (FSRS v4.5 / v5).
public struct FSRSParameters: Codable, Equatable, Hashable, Sendable {
    /// Default empirically optimized 19-parameter FSRS-5 weight vector.
    public static let defaultWeights: [Double] = [
        0.40255,  // w0: initial stability for Again
        1.18385,  // w1: initial stability for Hard
        3.17300,  // w2: initial stability for Good
        15.69105, // w3: initial stability for Easy
        7.19490,  // w4: initial difficulty base
        0.53450,  // w5: initial difficulty exponent
        1.46040,  // w6: difficulty delta weight
        0.00460,  // w7: mean reversion weight
        1.54575,  // w8: recall stability growth exponent
        0.11920,  // w9: stability saturation power
        1.01925,  // w10: retrievability gain factor
        1.93950,  // w11: post-lapse stability base
        0.11000,  // w12: post-lapse difficulty power
        0.29605,  // w13: post-lapse stability power
        2.26980,  // w14: post-lapse retrievability factor
        0.23150,  // w15: Hard recall penalty (< 1)
        2.98980,  // w16: Easy recall bonus (> 1)
        0.51655,  // w17: short-term stability weight
        0.66210   // w18: short-term grade offset
    ]

    public var weights: [Double]
    public var requestRetention: Double
    public var maximumIntervalDays: Double

    public init(
        weights: [Double] = FSRSParameters.defaultWeights,
        requestRetention: Double = 0.90,
        maximumIntervalDays: Double = 36500.0
    ) {
        if weights.count >= 19 {
            self.weights = Array(weights.prefix(19))
        } else if weights.count >= 17 {
            self.weights = Array(weights.prefix(17)) + [0.51655, 0.66210]
        } else {
            self.weights = Self.defaultWeights
        }
        self.requestRetention = min(0.99, max(0.70, requestRetention.isFinite ? requestRetention : 0.90))
        self.maximumIntervalDays = max(1.0, maximumIntervalDays.isFinite ? maximumIntervalDays : 36500.0)
    }
}

/// Preview metadata for one rating option (`Again / Hard / Good / Easy`) shown on review buttons.
public struct FSRSReviewPreview: Equatable, Hashable, Sendable {
    public let rating: FlashcardRating
    public let updatedCard: StudyFlashcard
    public let intervalSeconds: TimeInterval
    public let formattedInterval: String

    public init(
        rating: FlashcardRating,
        updatedCard: StudyFlashcard,
        intervalSeconds: TimeInterval,
        formattedInterval: String
    ) {
        self.rating = rating
        self.updatedCard = updatedCard
        self.intervalSeconds = intervalSeconds
        self.formattedInterval = formattedInterval
    }
}

/// Review log record emitted whenever a card is graded.
public struct FSRSReviewLogEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let cardId: UUID
    public let rating: FlashcardRating
    public let previousState: FlashcardState
    public let newState: FlashcardState
    public let previousStability: Double
    public let newStability: Double
    public let previousDifficulty: Double
    public let newDifficulty: Double
    public let retrievabilityBeforeReview: Double
    public let elapsedDays: Double
    public let scheduledDays: Double
    public let reviewedAt: Date

    public init(
        id: UUID = UUID(),
        cardId: UUID,
        rating: FlashcardRating,
        previousState: FlashcardState,
        newState: FlashcardState,
        previousStability: Double,
        newStability: Double,
        previousDifficulty: Double,
        newDifficulty: Double,
        retrievabilityBeforeReview: Double,
        elapsedDays: Double,
        scheduledDays: Double,
        reviewedAt: Date
    ) {
        self.id = id
        self.cardId = cardId
        self.rating = rating
        self.previousState = previousState
        self.newState = newState
        self.previousStability = previousStability
        self.newStability = newStability
        self.previousDifficulty = previousDifficulty
        self.newDifficulty = newDifficulty
        self.retrievabilityBeforeReview = retrievabilityBeforeReview
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.reviewedAt = reviewedAt
    }
}

// MARK: - Pure Swift FSRS v4.5 / v5 Memory Scheduler

/// Pure value-type native Swift implementation of FSRS v4.5/v5 memory scheduling.
/// Computes Difficulty `D in [1, 10]`, Stability `S` (days for R=90%), Retrievability `R in (0, 1]`,
/// and four-grade interval previews (`<1m`, `10m`, `3d`, `1.4mo`, `1.2y`).
public struct FSRSScheduler: Equatable, Sendable {
    private static let decay: Double = -0.5
    private static let factor: Double = 19.0 / 81.0 // pow(0.9, 1 / -0.5) - 1

    public var parameters: FSRSParameters

    public static let standard = FSRSScheduler()

    public init(parameters: FSRSParameters = FSRSParameters()) {
        self.parameters = parameters
    }

    // MARK: Core Mathematical Curves

    /// Power-law forgetting curve `R(t, S) = (1 + FACTOR * t / S)^DECAY`.
    /// Returns `1.0` when `elapsedDays <= 0`, and `0.0` for brand-new unstudied cards (`stability <= 0`).
    public func retrievability(stability: Double, elapsedDays: Double) -> Double {
        guard stability > 0 else { return 0.0 }
        let t = max(0.0, elapsedDays)
        if t == 0 { return 1.0 }
        let r = pow(1.0 + Self.factor * (t / stability), Self.decay)
        return min(1.0, max(0.0, r.isFinite ? r : 0.0))
    }

    /// Computes current retrievability of `card` at `now`.
    public func retrievability(of card: StudyFlashcard, at now: Date = Date()) -> Double {
        guard card.state != .new, card.stability > 0 else { return 0.0 }
        let reference = card.lastReviewAt ?? card.createdAt
        let elapsedDays = max(0.0, now.timeIntervalSince(reference) / 86_400.0)
        return retrievability(stability: card.stability, elapsedDays: elapsedDays)
    }

    /// Initial stability `S_0(G)` on the very first review of a card.
    public func initialStability(for rating: FlashcardRating) -> Double {
        let w = parameters.weights
        return max(0.01, w[rating.gradeValue - 1])
    }

    /// FSRS-5 initial difficulty `D_0(G) = clamp(w4 - exp(w5 * (G - 1)) + 1, 1, 10)`.
    public func initialDifficulty(for rating: FlashcardRating) -> Double {
        let w = parameters.weights
        let g = Double(rating.gradeValue)
        let raw = w[4] - exp(w[5] * (g - 1.0)) + 1.0
        return Self.clampDifficulty(raw)
    }

    /// FSRS-5 damped difficulty update with mean reversion toward `D_0(Easy)`.
    public func nextDifficulty(current d: Double, rating: FlashcardRating) -> Double {
        let w = parameters.weights
        let g = Double(rating.gradeValue)
        let clampedD = Self.clampDifficulty(d)
        let deltaD = -w[6] * (g - 3.0)
        let linearDamped = clampedD + deltaD * ((10.0 - clampedD) / 9.0)
        let targetEasy = initialDifficulty(for: .easy)
        let reverted = w[7] * targetEasy + (1.0 - w[7]) * linearDamped
        return Self.clampDifficulty(reverted)
    }

    /// Same-day / short-term stability update `S'_short = S * exp(w17 * (G - 3 + w18))`.
    public func nextShortTermStability(current s: Double, rating: FlashcardRating) -> Double {
        let w = parameters.weights
        let g = Double(rating.gradeValue)
        let baseS = max(0.01, s)
        let next = baseS * exp(w[17] * (g - 3.0 + w[18]))
        return max(0.01, next.isFinite ? next : baseS)
    }

    /// Long-term recall stability `S'_r(D, S, R, G)` for successful recall (`Hard`, `Good`, `Easy`).
    public func nextRecallStability(
        difficulty d: Double,
        stability s: Double,
        retrievability r: Double,
        rating: FlashcardRating
    ) -> Double {
        let w = parameters.weights
        let baseS = max(0.01, s)
        let clampedD = Self.clampDifficulty(d)
        let clampedR = min(1.0, max(0.0, r))
        let hardPenalty = (rating == .hard) ? w[15] : 1.0
        let easyBonus = (rating == .easy) ? w[16] : 1.0

        let growth = exp(w[8])
            * (11.0 - clampedD)
            * pow(baseS, -w[9])
            * (exp(w[10] * (1.0 - clampedR)) - 1.0)
            * hardPenalty
            * easyBonus
        let next = baseS * (1.0 + max(0.0, growth))
        return max(0.01, next.isFinite ? next : baseS)
    }

    /// Post-lapse forgetting stability `S'_f(D, S, R)` when a `.review` card is graded `Again`.
    public func nextForgetStability(
        difficulty d: Double,
        stability s: Double,
        retrievability r: Double
    ) -> Double {
        let w = parameters.weights
        let baseS = max(0.01, s)
        let clampedD = Self.clampDifficulty(d)
        let clampedR = min(1.0, max(0.0, r))

        let raw = w[11]
            * pow(clampedD, -w[12])
            * (pow(baseS + 1.0, w[13]) - 1.0)
            * exp(w[14] * (1.0 - clampedR))
        let capped = min(baseS, max(0.01, raw))
        return capped.isFinite ? capped : max(0.01, baseS * 0.25)
    }

    /// Converts stability `S` into target interval in days under `parameters.requestRetention`.
    public func nextIntervalDays(forStability s: Double) -> Double {
        guard s > 0 else { return 1.0 }
        let raw = (s / Self.factor) * (pow(parameters.requestRetention, 1.0 / Self.decay) - 1.0)
        let clamped = min(parameters.maximumIntervalDays, max(1.0, raw.rounded()))
        return clamped
    }

    // MARK: Card Scheduling & Four-Grade Preview

    /// Schedules `card` according to `rating` at `now`, returning both the updated card and a structured log entry.
    public func scheduleWithLog(
        card: StudyFlashcard,
        rating: FlashcardRating,
        now: Date = Date()
    ) -> (card: StudyFlashcard, log: FSRSReviewLogEntry) {
        let prevState = card.state
        let prevStability = card.stability
        let prevDifficulty = card.difficulty
        let elapsedDays: Double = {
            guard let last = card.lastReviewAt else { return 0.0 }
            return max(0.0, now.timeIntervalSince(last) / 86_400.0)
        }()
        let currentR: Double = (prevState == .new || prevStability <= 0)
            ? 1.0
            : retrievability(stability: prevStability, elapsedDays: elapsedDays)

        var updated = card
        updated.elapsedDays = elapsedDays
        updated.reps = card.reps + 1
        updated.lastReviewAt = now
        updated.updatedAt = now

        switch prevState {
        case .new:
            let s0 = initialStability(for: rating)
            let d0 = initialDifficulty(for: rating)
            updated.stability = s0
            updated.difficulty = d0

            switch rating {
            case .again:
                updated.state = .learning
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(60.0) // 1m
            case .hard:
                updated.state = .learning
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(5.0 * 60.0) // 5m
            case .good:
                updated.state = .learning
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(10.0 * 60.0) // 10m
            case .easy:
                let easyDays = nextIntervalDays(forStability: s0)
                updated.state = .review
                updated.scheduledDays = easyDays
                updated.dueAt = now.addingTimeInterval(easyDays * 86_400.0)
            }

        case .learning, .relearning:
            let baseS = prevStability > 0 ? prevStability : initialStability(for: rating)
            let newD = nextDifficulty(current: prevDifficulty, rating: rating)
            let newS = nextShortTermStability(current: baseS, rating: rating)
            updated.difficulty = newD
            updated.stability = newS

            switch rating {
            case .again:
                updated.state = prevState
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(5.0 * 60.0) // 5m
            case .hard:
                updated.state = prevState
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(10.0 * 60.0) // 10m
            case .good:
                let goodDays = nextIntervalDays(forStability: newS)
                updated.state = .review
                updated.scheduledDays = goodDays
                updated.dueAt = now.addingTimeInterval(goodDays * 86_400.0)
            case .easy:
                let sGood = nextShortTermStability(current: baseS, rating: .good)
                let minEasyDays = nextIntervalDays(forStability: sGood) + 1.0
                let easyDays = min(parameters.maximumIntervalDays, max(minEasyDays, nextIntervalDays(forStability: newS)))
                updated.state = .review
                updated.scheduledDays = easyDays
                updated.dueAt = now.addingTimeInterval(easyDays * 86_400.0)
            }

        case .review:
            let baseS = max(0.1, prevStability)
            let effectiveR = retrievability(stability: baseS, elapsedDays: max(elapsedDays, 0.01))
            let newD = nextDifficulty(current: prevDifficulty, rating: rating)
            updated.difficulty = newD

            switch rating {
            case .again:
                let forgetS = nextForgetStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR)
                updated.stability = forgetS
                updated.state = .relearning
                updated.lapses = card.lapses + 1
                updated.scheduledDays = 0.0
                updated.dueAt = now.addingTimeInterval(10.0 * 60.0) // 10m

            case .hard:
                let sHard = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .hard)
                let hardDays = nextIntervalDays(forStability: sHard)
                updated.stability = sHard
                updated.state = .review
                updated.scheduledDays = hardDays
                updated.dueAt = now.addingTimeInterval(hardDays * 86_400.0)

            case .good:
                let sHard = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .hard)
                let hardDays = nextIntervalDays(forStability: sHard)
                let sGood = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .good)
                let goodDays = min(parameters.maximumIntervalDays, max(hardDays + 1.0, nextIntervalDays(forStability: sGood)))
                updated.stability = max(sHard, sGood)
                updated.state = .review
                updated.scheduledDays = goodDays
                updated.dueAt = now.addingTimeInterval(goodDays * 86_400.0)

            case .easy:
                let sHard = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .hard)
                let hardDays = nextIntervalDays(forStability: sHard)
                let sGood = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .good)
                let goodDays = min(parameters.maximumIntervalDays, max(hardDays + 1.0, nextIntervalDays(forStability: sGood)))
                let sEasy = nextRecallStability(difficulty: prevDifficulty, stability: baseS, retrievability: effectiveR, rating: .easy)
                let easyDays = min(parameters.maximumIntervalDays, max(goodDays + 1.0, nextIntervalDays(forStability: sEasy)))
                updated.stability = max(sGood, sEasy)
                updated.state = .review
                updated.scheduledDays = easyDays
                updated.dueAt = now.addingTimeInterval(easyDays * 86_400.0)
            }
        }

        let log = FSRSReviewLogEntry(
            cardId: card.id,
            rating: rating,
            previousState: prevState,
            newState: updated.state,
            previousStability: prevStability,
            newStability: updated.stability,
            previousDifficulty: prevDifficulty,
            newDifficulty: updated.difficulty,
            retrievabilityBeforeReview: currentR,
            elapsedDays: elapsedDays,
            scheduledDays: updated.scheduledDays,
            reviewedAt: now
        )
        return (updated, log)
    }

    /// Convenience method returning the scheduled `StudyFlashcard` for `rating`.
    public func schedule(
        card: StudyFlashcard,
        rating: FlashcardRating,
        now: Date = Date()
    ) -> StudyFlashcard {
        scheduleWithLog(card: card, rating: rating, now: now).card
    }

    /// Computes all four rating previews (`Again / Hard / Good / Easy`) with human-readable next-review labels.
    public func previewAllRatings(
        for card: StudyFlashcard,
        now: Date = Date()
    ) -> [FlashcardRating: FSRSReviewPreview] {
        var result: [FlashcardRating: FSRSReviewPreview] = [:]
        for rating in FlashcardRating.allCases {
            let nextCard = schedule(card: card, rating: rating, now: now)
            let seconds = max(0, nextCard.dueAt.timeIntervalSince(now))
            let label = Self.formatInterval(seconds: seconds)
            result[rating] = FSRSReviewPreview(
                rating: rating,
                updatedCard: nextCard,
                intervalSeconds: seconds,
                formattedInterval: label
            )
        }
        return result
    }

    /// Ordered array of previews matching `[.again, .hard, .good, .easy]`.
    public func orderedPreviews(
        for card: StudyFlashcard,
        now: Date = Date()
    ) -> [FSRSReviewPreview] {
        let map = previewAllRatings(for: card, now: now)
        return FlashcardRating.allCases.compactMap { map[$0] }
    }

    // MARK: Interval Formatting (`<1m`, `<10m`, `5m`, `3d`, `1.4mo`, `1.2y`)

    public static func formatInterval(from start: Date, to end: Date) -> String {
        formatInterval(seconds: end.timeIntervalSince(start))
    }

    public static func formatInterval(seconds rawSeconds: TimeInterval) -> String {
        let seconds = max(0.0, rawSeconds.isFinite ? rawSeconds : 0.0)
        if seconds < 90.0 {
            return "<1m"
        }
        let minutes = seconds / 60.0
        if minutes < 60.0 {
            let roundedMin = Int(minutes.rounded())
            if roundedMin <= 1 {
                return "<1m"
            }
            return "\(roundedMin)m"
        }
        let hours = seconds / 3_600.0
        if hours < 24.0 {
            return "\(max(1, Int(hours.rounded())))h"
        }
        let days = seconds / 86_400.0
        if days < 30.0 {
            return "\(max(1, Int(days.rounded())))d"
        }
        if days < 365.0 {
            let months = days / 30.0
            return formatCompactDecimal(months, suffix: "mo")
        }
        let years = days / 365.0
        return formatCompactDecimal(years, suffix: "y")
    }

    private static func formatCompactDecimal(_ value: Double, suffix: String) -> String {
        let roundedTenths = (value * 10.0).rounded() / 10.0
        if abs(roundedTenths.rounded() - roundedTenths) < 0.001 {
            return "\(Int(roundedTenths.rounded()))\(suffix)"
        }
        return String(format: "%.1f%@", roundedTenths, suffix)
    }

    private static func clampDifficulty(_ value: Double) -> Double {
        guard value.isFinite else { return 5.0 }
        return min(10.0, max(1.0, value))
    }
}

// MARK: - StudyRepository FSRS Convenience Extension

extension StudyRepository {
    /// Applies an FSRS rating to `card`, persists the updated flashcard to SQLite, and returns `(updatedCard, log)`.
    @discardableResult
    public func recordFlashcardReview(
        card: StudyFlashcard,
        rating: FlashcardRating,
        scheduler: FSRSScheduler = .standard,
        now: Date = Date()
    ) throws -> (card: StudyFlashcard, log: FSRSReviewLogEntry) {
        let outcome = scheduler.scheduleWithLog(card: card, rating: rating, now: now)
        let saved = try saveFlashcard(outcome.card, preserveUpdatedAt: true)
        return (saved, outcome.log)
    }
}
