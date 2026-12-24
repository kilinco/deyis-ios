import Foundation
import Testing
@testable import DeyisCore

@Suite("UserStateStore")
struct UserStateStoreTests {
    @Test("Bookmarks toggle, order by recency, and persist across store reopen")
    func bookmarkPersistence() throws {
        let fixture = try DigitalTwinFixture()
        let sink = InMemoryTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)

        do {
            let store = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
            let initiallyBookmarked = try store.isBookmarked(sayingID: 1)
            let initialIDs = try store.bookmarkedIDs()
            #expect(!initiallyBookmarked)
            #expect(initialIDs.isEmpty)

            let added1 = try store.toggleBookmark(sayingID: 1, now: Date(timeIntervalSince1970: 1_000))
            let added2 = try store.toggleBookmark(sayingID: 4, now: Date(timeIntervalSince1970: 2_000))
            #expect(added1 == true)
            #expect(added2 == true)
            let bookmarked1 = try store.isBookmarked(sayingID: 1)
            let afterAdds = try store.bookmarkedIDs()
            #expect(bookmarked1)
            #expect(afterAdds == [4, 1])

            let removed1 = try store.toggleBookmark(sayingID: 1, now: Date(timeIntervalSince1970: 3_000))
            #expect(removed1 == false)
            let bookmarked1AfterRemove = try store.isBookmarked(sayingID: 1)
            let afterRemove = try store.bookmarkedIDs()
            #expect(!bookmarked1AfterRemove)
            #expect(afterRemove == [4])
        }

        // Reopen same SQLite file to verify WAL durability & idempotent migration
        let reopened = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
        let persisted4 = try reopened.isBookmarked(sayingID: 4)
        let persisted1 = try reopened.isBookmarked(sayingID: 1)
        let persistedIDs = try reopened.bookmarkedIDs()
        #expect(persisted4)
        #expect(!persisted1)
        #expect(persistedIDs == [4])
    }

    @Test("Reading history tracks view counts, ordering, limit, and persists across reopen")
    func readingHistoryPersistence() throws {
        let fixture = try DigitalTwinFixture()
        let telemetry = DeyisTelemetry(sink: InMemoryTelemetrySink())

        do {
            let store = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
            try store.recordView(sayingID: 2, now: Date(timeIntervalSince1970: 100))
            try store.recordView(sayingID: 5, now: Date(timeIntervalSince1970: 200))
            try store.recordView(sayingID: 2, now: Date(timeIntervalSince1970: 300))
            try store.recordView(sayingID: 7, now: Date(timeIntervalSince1970: 250))

            let topTwo = try store.recentHistory(limit: 2)
            #expect(topTwo.map(\.sayingID) == [2, 7])
            #expect(topTwo.first?.viewCount == 2)
            #expect(topTwo.first?.lastViewedAt == Date(timeIntervalSince1970: 300))
        }

        let reopened = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
        let fullHistory = try reopened.recentHistory(limit: 10)
        #expect(fullHistory.map(\.sayingID) == [2, 7, 5])
        #expect(fullHistory[0].viewCount == 2)
        #expect(fullHistory[1].viewCount == 1)
        #expect(fullHistory[2].viewCount == 1)
    }

    @Test("Quiz stats increment streaks, retain best streak on wrong answer, and persist across reopen")
    func quizStatsStreaksAndPersistence() throws {
        let fixture = try DigitalTwinFixture()
        let telemetry = DeyisTelemetry(sink: InMemoryTelemetrySink())

        do {
            let store = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
            let initial = try store.quizStats()
            #expect(initial.currentStreak == 0)
            #expect(initial.bestStreak == 0)
            #expect(initial.totalAnswered == 0)
            #expect(initial.totalCorrect == 0)

            _ = try store.recordQuizAnswer(isCorrect: true, now: Date(timeIntervalSince1970: 10))
            _ = try store.recordQuizAnswer(isCorrect: true, now: Date(timeIntervalSince1970: 20))
            let streakThree = try store.recordQuizAnswer(isCorrect: true, now: Date(timeIntervalSince1970: 30))
            #expect(streakThree.currentStreak == 3)
            #expect(streakThree.bestStreak == 3)
            #expect(streakThree.totalAnswered == 3)
            #expect(streakThree.totalCorrect == 3)

            let afterMiss = try store.recordQuizAnswer(isCorrect: false, now: Date(timeIntervalSince1970: 40))
            #expect(afterMiss.currentStreak == 0)
            #expect(afterMiss.bestStreak == 3)
            #expect(afterMiss.totalAnswered == 4)
            #expect(afterMiss.totalCorrect == 3)

            let recovered = try store.recordQuizAnswer(isCorrect: true, now: Date(timeIntervalSince1970: 50))
            #expect(recovered.currentStreak == 1)
            #expect(recovered.bestStreak == 3)
            #expect(recovered.totalAnswered == 5)
            #expect(recovered.totalCorrect == 4)
        }

        let reopened = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)
        let persisted = try reopened.quizStats()
        #expect(persisted.currentStreak == 1)
        #expect(persisted.bestStreak == 3)
        #expect(persisted.totalAnswered == 5)
        #expect(persisted.totalCorrect == 4)
        #expect(abs(persisted.accuracy - 0.8) < 1e-9)
    }

    @Test("defaultURL resolves to Deyis/user_state.sqlite inside Application Support")
    func defaultURLPath() throws {
        let url = try UserStateStore.defaultURL()
        #expect(url.lastPathComponent == "user_state.sqlite")
        #expect(url.deletingLastPathComponent().lastPathComponent == "Deyis")
    }
}
