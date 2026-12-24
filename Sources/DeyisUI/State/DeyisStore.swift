import DeyisCore
import Foundation
import Observation
import OSLog

/// Display language preference controlling how bilingual commentary is presented.
public enum LanguageDisplayMode: String, CaseIterable, Sendable, Hashable, Identifiable {
    case bilingual
    case turkish
    case english

    public var id: String { rawValue }

    /// Compact badge label shown in navigation toolbars.
    public var shortLabel: String {
        switch self {
        case .bilingual: return "TR+EN"
        case .turkish: return "TR"
        case .english: return "EN"
        }
    }

    /// Descriptive label for segmented controls and VoiceOver.
    public var fullLabel: String {
        switch self {
        case .bilingual: return "Türkçe + English"
        case .turkish: return "Sadece Türkçe"
        case .english: return "English Focus"
        }
    }

    /// Cycles cleanly through bilingual -> Turkish -> English -> bilingual.
    public func next() -> LanguageDisplayMode {
        switch self {
        case .bilingual: return .turkish
        case .turkish: return .english
        case .english: return .bilingual
        }
    }
}

/// Primary navigation tabs in `DeyisRootView`.
public enum DeyisTab: String, CaseIterable, Sendable, Hashable, Identifiable {
    case discover
    case search
    case quiz
    case notebook

    public var id: String { rawValue }
}

/// Observable application state coordinating offline `SayingsRepository` and `UserStateStore`.
@MainActor
@Observable
public final class DeyisStore {
    private static let logger = Logger(subsystem: "com.deyis.ui", category: "store")
    private static let targetDeckSize = 8

    private let repository: SayingsRepository?
    private let userState: UserStateStore?
    private let clock: @Sendable () -> Date
    private let calendar: Calendar

    private var seenDeckIDs: Set<Int> = []
    private var seenQuizIDs: Set<Int> = []

    // MARK: - Observable UI State

    public var selectedTab: DeyisTab = .discover
    public var languageMode: LanguageDisplayMode = .bilingual

    public private(set) var dailySaying: Saying?
    public private(set) var deck: [Saying] = []
    public private(set) var activeMood: SayingMood? = nil

    public var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
                performSearch()
            }
        }
    }

    public var selectedTheme: SayingTheme? = nil {
        didSet {
            if selectedTheme != oldValue {
                performSearch()
            }
        }
    }

    public var selectedKind: SayingKind? = nil {
        didSet {
            if selectedKind != oldValue {
                performSearch()
            }
        }
    }

    public private(set) var searchResults: [Saying] = []
    public private(set) var totalCorpusCount: Int = 0

    public private(set) var bookmarkedIDs: Set<Int> = []
    public private(set) var bookmarkedSayings: [Saying] = []
    public private(set) var recentHistory: [UserHistoryEntry] = []
    public private(set) var recentSayings: [Saying] = []

    public private(set) var currentQuiz: QuizQuestion?
    public private(set) var selectedQuizOptionIndex: Int?
    public private(set) var quizStats: QuizStats = .empty

    public private(set) var lastErrorMessage: String?

    // MARK: - Initialization

    /// Creates a production store wired to bundled `sayings.sqlite` and persistent `user_state.sqlite`.
    public static func live() -> DeyisStore {
        do {
            let repo = try SayingsRepository.bundled()
            let userStore: UserStateStore
            do {
                userStore = try UserStateStore()
            } catch {
                let fallbackURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("deyis-fallback-user-state.sqlite")
                userStore = try UserStateStore(databaseURL: fallbackURL)
            }
            return DeyisStore(repository: repo, userState: userStore)
        } catch {
            logger.error("Failed to initialize live DeyisStore")
            return DeyisStore(startupError: error.localizedDescription)
        }
    }

    /// Injectable initializer for deterministic unit tests and SwiftUI previews.
    public init(
        repository: SayingsRepository,
        userState: UserStateStore,
        clock: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = SayingsRepository.utcCalendar
    ) {
        self.repository = repository
        self.userState = userState
        self.clock = clock
        self.calendar = calendar
        refreshAll()
    }

    private init(startupError: String) {
        self.repository = nil
        self.userState = nil
        self.clock = { Date() }
        self.calendar = SayingsRepository.utcCalendar
        self.lastErrorMessage = startupError
    }

    // MARK: - Refresh & Discovery

    /// Reloads daily wisdom, swipe deck, search results, bookmarks, history, and quiz state.
    public func refreshAll() {
        guard let repository else { return }

        do {
            totalCorpusCount = try repository.count()
            dailySaying = try repository.dailySaying(for: clock(), calendar: calendar)
            lastErrorMessage = nil
        } catch {
            recordFailure(error)
        }

        reloadDeck(resetSeen: true)
        performSearch()
        reloadBookmarks()
        reloadHistory()
        reloadQuizStats()

        if currentQuiz == nil {
            nextQuizQuestion()
        }
    }

    /// Switches the active mood filter for the Söz Çarkı swipe deck (`nil` = all moods).
    public func selectMood(_ mood: SayingMood?) {
        activeMood = (activeMood == mood) ? nil : mood
        reloadDeck(resetSeen: true)
    }

    /// Advances the swipe deck by one card and replenishes the tail smoothly.
    public func advanceDeck() {
        guard !deck.isEmpty else {
            reloadDeck(resetSeen: true)
            return
        }
        let popped = deck.removeFirst()
        seenDeckIDs.insert(popped.id)
        topUpDeck()
    }

    /// Deals a fresh randomized stack of wisdom cards respecting `activeMood`.
    public func shuffleDeck() {
        reloadDeck(resetSeen: true)
    }

    // MARK: - Instant FTS5 Search

    /// Runs live diacritic-insensitive FTS5 search combined with active theme & kind filters.
    public func performSearch() {
        guard let repository else { return }
        do {
            searchResults = try repository.search(
                query: searchQuery,
                theme: selectedTheme,
                kind: selectedKind,
                limit: 160
            )
            lastErrorMessage = nil
        } catch {
            recordFailure(error)
        }
    }

    /// Resets search text and all theme/kind filters back to default browse mode.
    public func clearSearchFilters() {
        searchQuery = ""
        selectedTheme = nil
        selectedKind = nil
        performSearch()
    }

    // MARK: - Bookmarks & Reading History

    public func isBookmarked(_ saying: Saying) -> Bool {
        bookmarkedIDs.contains(saying.id)
    }

    public func isBookmarked(id: Int) -> Bool {
        bookmarkedIDs.contains(id)
    }

    /// Toggles persistent bookmark status for `saying` and refreshes the Notebook list.
    @discardableResult
    public func toggleBookmark(_ saying: Saying) -> Bool {
        guard let userState else { return false }
        do {
            let nowBookmarked = try userState.toggleBookmark(sayingID: saying.id, now: clock())
            reloadBookmarks()
            lastErrorMessage = nil
            return nowBookmarked
        } catch {
            recordFailure(error)
            return isBookmarked(saying)
        }
    }

    /// Records that the user opened `saying` in detail view.
    public func markViewed(_ saying: Saying) {
        guard let userState else { return }
        do {
            try userState.recordView(sayingID: saying.id, now: clock())
            reloadHistory()
            lastErrorMessage = nil
        } catch {
            recordFailure(error)
        }
    }

    /// Resolves related sayings linked from `saying.relatedIDs`.
    public func relatedSayings(for saying: Saying) -> [Saying] {
        guard let repository else { return [] }
        do {
            return try repository.relatedSayings(for: saying)
        } catch {
            recordFailure(error)
            return []
        }
    }

    // MARK: - Anlam Avı (Quiz Engine)

    /// Evaluates the chosen option index (`0...2`), persists updated streak/stats, and locks the round.
    @discardableResult
    public func answerQuiz(optionIndex: Int) -> Bool {
        guard let currentQuiz,
              selectedQuizOptionIndex == nil,
              currentQuiz.options.indices.contains(optionIndex)
        else {
            return false
        }

        selectedQuizOptionIndex = optionIndex
        let isCorrect = currentQuiz.isCorrect(optionIndex: optionIndex)
        seenQuizIDs.insert(currentQuiz.saying.id)

        if let userState {
            do {
                quizStats = try userState.recordQuizAnswer(isCorrect: isCorrect, now: clock())
                lastErrorMessage = nil
            } catch {
                recordFailure(error)
            }
        }
        return isCorrect
    }

    /// Loads the next 3-choice quiz question, avoiding recently quizzed sayings until the cycle wraps.
    public func nextQuizQuestion(seed: UInt64? = nil) {
        guard let repository else { return }
        selectedQuizOptionIndex = nil
        do {
            let next = try repository.generateQuizQuestion(excludingIDs: seenQuizIDs, seed: seed)
            currentQuiz = next
            if seenQuizIDs.count >= max(1, totalCorpusCount - 2) {
                seenQuizIDs.removeAll()
            }
            lastErrorMessage = nil
        } catch {
            recordFailure(error)
        }
    }

    // MARK: - Language Mode

    public func cycleLanguageMode() {
        languageMode = languageMode.next()
    }

    // MARK: - Private Helpers

    private func reloadDeck(resetSeen: Bool) {
        if resetSeen {
            seenDeckIDs.removeAll()
            if let dailyID = dailySaying?.id, activeMood == nil {
                seenDeckIDs.insert(dailyID)
            }
        }
        deck.removeAll()
        topUpDeck()
    }

    private func topUpDeck() {
        guard let repository else { return }
        var inDeck = Set(deck.map(\.id))

        while deck.count < Self.targetDeckSize {
            let excluded = seenDeckIDs.union(inDeck)
            do {
                if let drawn = try repository.randomSaying(excludingIDs: excluded, mood: activeMood) {
                    deck.append(drawn)
                    inDeck.insert(drawn.id)
                } else if !seenDeckIDs.isEmpty {
                    // Pool exhausted: recycle previously seen cards while preserving current stack uniqueness.
                    seenDeckIDs.removeAll()
                    if let recycled = try repository.randomSaying(excludingIDs: inDeck, mood: activeMood) {
                        deck.append(recycled)
                        inDeck.insert(recycled.id)
                    } else {
                        break
                    }
                } else {
                    break
                }
            } catch {
                recordFailure(error)
                break
            }
        }
    }

    private func reloadBookmarks() {
        guard let repository, let userState else { return }
        do {
            let orderedIDs = try userState.bookmarkedIDs()
            bookmarkedIDs = Set(orderedIDs)
            var resolved: [Saying] = []
            resolved.reserveCapacity(orderedIDs.count)
            for id in orderedIDs {
                if let item = try repository.saying(id: id) {
                    resolved.append(item)
                }
            }
            bookmarkedSayings = resolved
        } catch {
            recordFailure(error)
        }
    }

    private func reloadHistory() {
        guard let repository, let userState else { return }
        do {
            let entries = try userState.recentHistory(limit: 40)
            recentHistory = entries
            var resolved: [Saying] = []
            resolved.reserveCapacity(entries.count)
            for entry in entries {
                if let item = try repository.saying(id: entry.sayingID) {
                    resolved.append(item)
                }
            }
            recentSayings = resolved
        } catch {
            recordFailure(error)
        }
    }

    private func reloadQuizStats() {
        guard let userState else { return }
        do {
            quizStats = try userState.quizStats()
        } catch {
            recordFailure(error)
        }
    }

    private func recordFailure(_ error: any Error) {
        lastErrorMessage = error.localizedDescription
        Self.logger.error("DeyisStore operation failed")
    }
}
