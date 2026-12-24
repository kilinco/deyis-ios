import DeyisCore
import Foundation
import Testing
@testable import DeyisUI

@MainActor
@Suite("DeyisStore & PostcardRenderer")
struct DeyisStoreTests {
    /// Resolves the real compiled `Sources/DeyisCore/Resources/sayings.sqlite` in both SwiftPM and direct `swiftc` runs.
    private static func realSayingsDBURL() throws -> URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile
            .deletingLastPathComponent() // DeyisUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let candidate = repoRoot
            .appendingPathComponent("Sources")
            .appendingPathComponent("DeyisCore")
            .appendingPathComponent("Resources")
            .appendingPathComponent("sayings.sqlite")
        guard FileManager.default.fileExists(atPath: candidate.path) else {
            throw DeyisCoreError.bundledDatabaseMissing
        }
        return candidate
    }

    private static func makeTempUserStateURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("deyis-ui-tests-\(UUID().uuidString)")
            .appendingPathComponent("user_state.sqlite")
    }

    private static func makeStore(
        userStateURL: URL? = nil,
        fixedDate: Date = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
    ) throws -> (DeyisStore, URL, SayingsRepository) {
        let dbURL = try realSayingsDBURL()
        let stateURL = userStateURL ?? makeTempUserStateURL()
        try FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let sink = InMemoryTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)
        let repo = try SayingsRepository(databaseURL: dbURL, telemetry: telemetry)
        let userState = try UserStateStore(databaseURL: stateURL, telemetry: telemetry)
        let store = DeyisStore(
            repository: repo,
            userState: userState,
            clock: { fixedDate }
        )
        return (store, stateURL, repo)
    }

    @Test("Loads deterministic daily saying, corpus count >= 120, and populated swipe deck")
    func initialLoadAndDailyDeterminism() throws {
        let (storeA, stateURLA, _) = try Self.makeStore()
        let (storeB, stateURLB, _) = try Self.makeStore()
        defer {
            try? FileManager.default.removeItem(at: stateURLA.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: stateURLB.deletingLastPathComponent())
        }

        #expect(storeA.totalCorpusCount >= 120)
        #expect(storeA.dailySaying != nil)
        #expect(storeA.dailySaying?.id == storeB.dailySaying?.id)
        #expect(storeA.deck.count >= 5)
        #expect(Set(storeA.deck.map(\.id)).count == storeA.deck.count)
        #expect(storeA.currentQuiz != nil)
        #expect(storeA.currentQuiz?.options.count == 3)
        #expect(storeA.lastErrorMessage == nil)
    }

    @Test("Mood selection filters deck accurately and shuffle/advance never empties deck")
    func moodFilteringAndDeckAdvancement() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        store.selectMood(.patience)
        #expect(store.activeMood == .patience)
        #expect(!store.deck.isEmpty)
        #expect(store.deck.allSatisfy { $0.moods.contains(.patience) })

        // Advance deck repeatedly beyond initial stack size to verify seamless refill
        for _ in 0..<12 {
            let beforeTop = store.deck.first?.id
            store.advanceDeck()
            #expect(!store.deck.isEmpty)
            #expect(store.deck.allSatisfy { $0.moods.contains(.patience) })
            if store.deck.count > 1 {
                #expect(store.deck.first?.id != beforeTop)
            }
        }

        store.shuffleDeck()
        #expect(!store.deck.isEmpty)
        #expect(store.deck.allSatisfy { $0.moods.contains(.patience) })

        // Selecting active mood again toggles back to nil (All Moods)
        store.selectMood(.patience)
        #expect(store.activeMood == nil)
        #expect(store.deck.count >= 5)
    }

    @Test("Live diacritic-insensitive FTS5 search and theme/kind filtering work instantly")
    func liveSearchAndFilters() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        store.searchQuery = "agac"
        #expect(store.searchResults.contains(where: { $0.slug == "agac-yasken-egilir" }))

        store.searchQuery = "goz"
        #expect(!store.searchResults.isEmpty)
        #expect(store.searchResults.contains(where: { $0.textTR.localizedCaseInsensitiveContains("göz") }))

        store.searchQuery = "lake"
        #expect(store.searchResults.contains(where: { $0.slug == "damlaya-damlaya-gol-olur" }))

        store.clearSearchFilters()
        store.selectedTheme = .sabir
        #expect(!store.searchResults.isEmpty)
        #expect(store.searchResults.allSatisfy { $0.theme == .sabir })

        store.selectedKind = .deyim
        #expect(store.searchResults.allSatisfy { $0.theme == .sabir && $0.kind == .deyim })

        store.clearSearchFilters()
        #expect(store.searchQuery.isEmpty)
        #expect(store.selectedTheme == nil)
        #expect(store.selectedKind == nil)
        #expect(store.searchResults.count >= 120)
    }

    @Test("Bookmarks toggle cleanly and persist across DeyisStore re-initialization")
    func bookmarkToggleAndPersistence() throws {
        let sharedStateURL = Self.makeTempUserStateURL()
        defer { try? FileManager.default.removeItem(at: sharedStateURL.deletingLastPathComponent()) }

        let (store1, _, _) = try Self.makeStore(userStateURL: sharedStateURL)
        let target = try #require(store1.dailySaying)

        #expect(!store1.isBookmarked(target))
        let added = store1.toggleBookmark(target)
        #expect(added)
        #expect(store1.isBookmarked(target))
        #expect(store1.bookmarkedSayings.map(\.id).contains(target.id))

        // Re-open store against the same user_state.sqlite
        let (store2, _, _) = try Self.makeStore(userStateURL: sharedStateURL)
        #expect(store2.isBookmarked(target))
        #expect(store2.bookmarkedSayings.map(\.id) == [target.id])

        // Toggle off and verify persistence
        let removed = store2.toggleBookmark(target)
        #expect(!removed)
        #expect(!store2.isBookmarked(target))
        #expect(store2.bookmarkedSayings.isEmpty)
    }

    @Test("Reading history records opened sayings in most-recent-first order")
    func readingHistoryOrdering() throws {
        let stateURL = Self.makeTempUserStateURL()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let dbURL = try Self.realSayingsDBURL()
        let telemetry = DeyisTelemetry(sink: InMemoryTelemetrySink())
        let repo = try SayingsRepository(databaseURL: dbURL, telemetry: telemetry)
        let userState = try UserStateStore(databaseURL: stateURL, telemetry: telemetry)

        final class MutableClock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_767_225_600)
        }
        let clock = MutableClock()
        let store = DeyisStore(repository: repo, userState: userState, clock: { clock.now })

        let first = try #require(try repo.saying(id: 1))
        let second = try #require(try repo.saying(id: 2))

        store.markViewed(first)
        clock.now = clock.now.addingTimeInterval(120)
        store.markViewed(second)

        #expect(store.recentSayings.map(\.id) == [second.id, first.id])

        // Re-viewing first promotes it to top and increments viewCount
        clock.now = clock.now.addingTimeInterval(120)
        store.markViewed(first)
        #expect(store.recentSayings.map(\.id) == [first.id, second.id])
        #expect(store.recentHistory.first?.viewCount == 2)
    }

    @Test("Quiz scoring updates current streak, retains best streak after wrong answer, and loads next question")
    func quizScoringAndProgression() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        // Question 1: correct
        store.nextQuizQuestion(seed: 101)
        let q1 = try #require(store.currentQuiz)
        #expect(store.answerQuiz(optionIndex: q1.correctOptionIndex))
        #expect(store.quizStats.currentStreak == 1)
        #expect(store.quizStats.bestStreak == 1)
        #expect(store.quizStats.totalAnswered == 1)
        #expect(store.quizStats.totalCorrect == 1)

        // Question 2: correct -> streak 2
        store.nextQuizQuestion(seed: 202)
        let q2 = try #require(store.currentQuiz)
        #expect(q2.id != q1.id)
        #expect(store.answerQuiz(optionIndex: q2.correctOptionIndex))
        #expect(store.quizStats.currentStreak == 2)
        #expect(store.quizStats.bestStreak == 2)

        // Question 3: wrong -> currentStreak resets to 0, bestStreak stays 2
        store.nextQuizQuestion(seed: 303)
        let q3 = try #require(store.currentQuiz)
        let wrongIndex = (q3.correctOptionIndex + 1) % q3.options.count
        #expect(!store.answerQuiz(optionIndex: wrongIndex))
        #expect(store.quizStats.currentStreak == 0)
        #expect(store.quizStats.bestStreak == 2)
        #expect(store.quizStats.totalAnswered == 3)
        #expect(store.quizStats.totalCorrect == 2)
    }

    @Test("Language display mode cycles cleanly across bilingual, Turkish, and English")
    func languageDisplayModeCycling() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        #expect(store.languageMode == .bilingual)
        store.cycleLanguageMode()
        #expect(store.languageMode == .turkish)
        store.cycleLanguageMode()
        #expect(store.languageMode == .english)
        store.cycleLanguageMode()
        #expect(store.languageMode == .bilingual)
    }

    @Test("PostcardRenderer produces valid non-empty PNG data with standard PNG magic header")
    func postcardRendererProducesValidPNG() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        let saying = try #require(store.dailySaying)
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for style in PostcardStyle.allCases {
            let pngData = try #require(
                PostcardRenderer.renderPNG(
                    saying: saying,
                    style: style,
                    languageMode: .bilingual,
                    scale: 1.0
                )
            )
            #expect(pngData.count > 1024)
            #expect(Array(pngData.prefix(8)) == magic)
        }
    }

    @Test("PostcardRenderer CoreGraphics fallback produces valid framed PNGs for all styles and modes")
    func postcardRendererCoreGraphicsFallbackProducesValidPNG() throws {
        let (store, stateURL, _) = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: stateURL.deletingLastPathComponent()) }

        let saying = try #require(store.dailySaying)
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for style in PostcardStyle.allCases {
            for mode in LanguageDisplayMode.allCases {
                let pngData = try #require(
                    PostcardRenderer.renderCoreGraphicsPNG(
                        saying: saying,
                        style: style,
                        languageMode: mode,
                        scale: 1.0
                    )
                )
                #expect(pngData.count > 1024)
                #expect(Array(pngData.prefix(8)) == magic)
            }
        }
    }
}
