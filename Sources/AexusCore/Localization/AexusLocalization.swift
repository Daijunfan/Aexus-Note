import Foundation
import SwiftUI
import Combine
import os

// MARK: - Language Change Notification

public extension Notification.Name {
    /// Posted on the main actor whenever the effective application language changes.
    /// `userInfo` keys: `"language"` (`String` rawValue), `"isEnglish"` (`Bool`), `"languageCode"` (`String`).
    static let aexusLanguageDidChange = Notification.Name("com.aexus.notes.languageDidChange")
}

// MARK: - AppLanguage

/// Supported application UI language preferences.
public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case system
    case zhHans
    case en

    public var id: String { rawValue }

    /// Full human-readable label for language pickers and menus.
    public var displayName: String {
        switch self {
        case .system: return L10n.t("跟随系统", "System")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    /// Compact label for segmented controls, pills, or narrow menus.
    public var shortDisplayName: String {
        switch self {
        case .system: return L10n.t("自动", "Auto")
        case .zhHans: return "中文"
        case .en: return "EN"
        }
    }

    /// Resolves whether this language preference renders English (`true`) or Simplified Chinese (`false`).
    public var resolvedIsEnglish: Bool {
        switch self {
        case .en:
            return true
        case .zhHans:
            return false
        case .system:
            return Self.systemPrefersEnglish()
        }
    }

    /// Effective BCP-47 language code (`"en"` or `"zh-Hans"`).
    public var effectiveLanguageCode: String {
        resolvedIsEnglish ? "en" : "zh-Hans"
    }

    /// Effective `Locale` matching `effectiveLanguageCode`.
    public var effectiveLocale: Locale {
        Locale(identifier: effectiveLanguageCode)
    }

    /// Inspects macOS preferred languages to determine whether system locale prefers English over Chinese.
    public static func systemPrefersEnglish() -> Bool {
        if let first = Locale.preferredLanguages.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !first.isEmpty {
            return !first.hasPrefix("zh")
        }
        if let langCode = Locale.current.language.languageCode?.identifier.lowercased(),
           !langCode.isEmpty {
            return !langCode.hasPrefix("zh")
        }
        return false
    }

    /// Tolerant parser for UserDefaults / SQLite / JSON values.
    public static func fromStorageString(_ raw: String) -> AppLanguage {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "zhhans", "zh-hans", "zh_hans", "zh", "zh-cn", "zh_cn", "zh-hant", "zh_hant", "chinese", "cn":
            return .zhHans
        case "en", "en-us", "en_us", "en-gb", "en_gb", "english":
            return .en
        case "system", "auto", "default", "":
            return .system
        default:
            return .system
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStorageString(raw)
    }
}

// MARK: - Lock-Protected Non-Isolated Mirror

private struct LocalizationSnapshot: Sendable {
    var language: AppLanguage
    var isEnglish: Bool
}

private enum LocalizationStateStore {
    static let defaultsKey = "aexus.appLanguage"

    private static let lock: OSAllocatedUnfairLock<LocalizationSnapshot> = {
        let initialLanguage: AppLanguage
        if let stored = UserDefaults.standard.string(forKey: defaultsKey) {
            initialLanguage = AppLanguage.fromStorageString(stored)
        } else {
            initialLanguage = .system
        }
        let snapshot = LocalizationSnapshot(
            language: initialLanguage,
            isEnglish: initialLanguage.resolvedIsEnglish
        )
        return OSAllocatedUnfairLock(initialState: snapshot)
    }()

    static func read() -> LocalizationSnapshot {
        lock.withLock { $0 }
    }

    @discardableResult
    static func write(_ language: AppLanguage) -> (previous: LocalizationSnapshot, current: LocalizationSnapshot) {
        let resolvedEnglish = language.resolvedIsEnglish
        return lock.withLock { state in
            let prev = state
            state = LocalizationSnapshot(language: language, isEnglish: resolvedEnglish)
            return (prev, state)
        }
    }

    static func refreshSystemLocaleIfNeeded() -> (changed: Bool, current: LocalizationSnapshot) {
        lock.withLock { state in
            guard state.language == .system else {
                return (false, state)
            }
            let resolved = AppLanguage.systemPrefersEnglish()
            let changed = (state.isEnglish != resolved)
            state.isEnglish = resolved
            return (changed, state)
        }
    }
}

// MARK: - MainActor Observable Localization Engine

/// Central `@MainActor` localization controller persisted via `UserDefaults` (`"aexus.appLanguage"`)
/// and synchronized with `AppSettings` and the thread-safe `L10n` mirror.
@MainActor
public final class AexusLocalization: ObservableObject {
    public nonisolated static let userDefaultsKey = "aexus.appLanguage"
    public static let shared = AexusLocalization()

    @Published public var language: AppLanguage {
        didSet {
            guard !isSyncingInternal else { return }
            applyLanguageChange(oldValue: oldValue)
        }
    }

    @Published public private(set) var isEnglish: Bool

    /// Effective BCP-47 language code: `"en"` or `"zh-Hans"`.
    public var effectiveLanguageCode: String {
        isEnglish ? "en" : "zh-Hans"
    }

    /// Effective `Locale` for SwiftUI `.environment(\.locale, ...)` and formatters.
    public var effectiveLocale: Locale {
        Locale(identifier: effectiveLanguageCode)
    }

    private var isSyncingInternal = false
    private var defaultsObserver: NSObjectProtocol?
    private var localeObserver: NSObjectProtocol?

    private init() {
        let initial = LocalizationStateStore.read()
        self.language = initial.language
        self.isEnglish = initial.isEnglish

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncFromUserDefaultsIfNeeded()
            }
        }

        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemLocaleChange()
            }
        }
    }

    deinit {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
        if let localeObserver {
            NotificationCenter.default.removeObserver(localeObserver)
        }
    }

    /// Switches the active application language immediately, updating `UserDefaults`, `L10n`,
    /// SwiftUI publishers, and posting `.aexusLanguageDidChange`.
    public func setLanguage(_ newLanguage: AppLanguage) {
        if language != newLanguage {
            language = newLanguage
        } else {
            // Ensure backing store and UserDefaults stay synchronized even if value matched.
            let (_, current) = LocalizationStateStore.write(newLanguage)
            if UserDefaults.standard.string(forKey: Self.userDefaultsKey) != newLanguage.rawValue {
                UserDefaults.standard.set(newLanguage.rawValue, forKey: Self.userDefaultsKey)
            }
            if isEnglish != current.isEnglish {
                isEnglish = current.isEnglish
                postChangeNotification(language: newLanguage, isEnglish: current.isEnglish)
            }
        }
    }

    /// Toggles directly between Simplified Chinese and English.
    public func toggleLanguage() {
        setLanguage(isEnglish ? .zhHans : .en)
    }

    /// Applies the language stored in `AppSettings` to the live localization controller.
    public func apply(from settings: AppSettings) {
        setLanguage(settings.language)
    }

    /// Writes the currently active language back into `AppSettings`.
    public func apply(to settings: inout AppSettings) {
        settings.language = language
    }

    fileprivate func syncFromBacking(
        _ newLanguage: AppLanguage,
        resolvedIsEnglish: Bool,
        didChange: Bool
    ) {
        let localChanged = (language != newLanguage) || (isEnglish != resolvedIsEnglish)
        isSyncingInternal = true
        language = newLanguage
        isEnglish = resolvedIsEnglish
        isSyncingInternal = false
        if didChange || localChanged {
            postChangeNotification(language: newLanguage, isEnglish: resolvedIsEnglish)
        }
    }

    private func applyLanguageChange(oldValue: AppLanguage) {
        let oldIsEnglish = isEnglish
        let (_, current) = LocalizationStateStore.write(language)
        if UserDefaults.standard.string(forKey: Self.userDefaultsKey) != language.rawValue {
            UserDefaults.standard.set(language.rawValue, forKey: Self.userDefaultsKey)
        }
        isEnglish = current.isEnglish
        if oldValue != language || oldIsEnglish != current.isEnglish {
            postChangeNotification(language: language, isEnglish: current.isEnglish)
        }
    }

    private func syncFromUserDefaultsIfNeeded() {
        guard let raw = UserDefaults.standard.string(forKey: Self.userDefaultsKey) else { return }
        let parsed = AppLanguage.fromStorageString(raw)
        guard parsed != language else { return }
        let (_, current) = LocalizationStateStore.write(parsed)
        isSyncingInternal = true
        language = parsed
        isEnglish = current.isEnglish
        isSyncingInternal = false
        postChangeNotification(language: parsed, isEnglish: current.isEnglish)
    }

    private func handleSystemLocaleChange() {
        let (changed, current) = LocalizationStateStore.refreshSystemLocaleIfNeeded()
        guard changed else { return }
        isEnglish = current.isEnglish
        objectWillChange.send()
        postChangeNotification(language: current.language, isEnglish: current.isEnglish)
    }

    private func postChangeNotification(language: AppLanguage, isEnglish: Bool) {
        let code = isEnglish ? "en" : "zh-Hans"
        NotificationCenter.default.post(
            name: .aexusLanguageDidChange,
            object: self,
            userInfo: [
                "language": language.rawValue,
                "isEnglish": isEnglish,
                "languageCode": code
            ]
        )
    }
}

// MARK: - Zero-Overhead Thread-Safe L10n Helper

/// Thread-safe, actor-independent bilingual localization helper usable from SwiftUI views,
/// AppKit menus/toolbars, background tasks, Core engines, and CLI commands without `await`.
public enum L10n {
    public static let userDefaultsKey = AexusLocalization.userDefaultsKey

    /// Whether the active resolved UI language is English (`true`) or Simplified Chinese (`false`).
    @inline(__always)
    public static var isEnglish: Bool {
        LocalizationStateStore.read().isEnglish
    }

    /// Current persisted `AppLanguage` preference.
    @inline(__always)
    public static var currentLanguage: AppLanguage {
        LocalizationStateStore.read().language
    }

    /// Effective BCP-47 language code (`"en"` or `"zh-Hans"`).
    @inline(__always)
    public static var effectiveLanguageCode: String {
        isEnglish ? "en" : "zh-Hans"
    }

    /// Returns `en` when active language resolves to English, otherwise `zh`.
    @inline(__always)
    public static func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    /// Explicit language overload for views reading `@Environment(\.aexusLanguage)`.
    @inline(__always)
    public static func t(_ zh: String, _ en: String, language: AppLanguage) -> String {
        language.resolvedIsEnglish ? en : zh
    }

    /// Sets the active language synchronously on the lock-protected mirror and `UserDefaults`,
    /// and synchronizes `AexusLocalization.shared` (synchronously if already on the main thread).
    public static func setLanguage(_ lang: AppLanguage) {
        let (prev, curr) = LocalizationStateStore.write(lang)
        if UserDefaults.standard.string(forKey: userDefaultsKey) != lang.rawValue {
            UserDefaults.standard.set(lang.rawValue, forKey: userDefaultsKey)
        }
        let changed = (prev.language != curr.language) || (prev.isEnglish != curr.isEnglish)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                AexusLocalization.shared.syncFromBacking(lang, resolvedIsEnglish: curr.isEnglish, didChange: changed)
            }
        } else {
            Task { @MainActor in
                AexusLocalization.shared.syncFromBacking(lang, resolvedIsEnglish: curr.isEnglish, didChange: changed)
            }
        }
    }
}

// MARK: - SwiftUI Environment Integration

private struct AexusLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppLanguage = .system
}

public extension EnvironmentValues {
    /// Active `AppLanguage` injected into the SwiftUI environment via `.observeAexusLanguage()`.
    var aexusLanguage: AppLanguage {
        get { self[AexusLanguageEnvironmentKey.self] }
        set { self[AexusLanguageEnvironmentKey.self] = newValue }
    }
}

/// Observes `AexusLocalization.shared` and propagates `\.aexusLanguage` and `\.locale`
/// down the SwiftUI hierarchy so views re-render live on language toggle without losing `@State`.
public struct AexusLanguageObserverModifier: ViewModifier {
    @ObservedObject private var localization = AexusLocalization.shared

    public init() {}

    public func body(content: Content) -> some View {
        content
            .environment(\.aexusLanguage, localization.language)
            .environment(\.locale, localization.effectiveLocale)
    }
}

public extension View {
    /// Attaches live bilingual localization observation and injects `\.aexusLanguage` and `\.locale`.
    func observeAexusLanguage() -> some View {
        modifier(AexusLanguageObserverModifier())
    }
}
