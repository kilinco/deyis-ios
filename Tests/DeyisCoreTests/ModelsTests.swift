import Foundation
import Testing
@testable import DeyisCore

@Suite("Models")
struct ModelsTests {
    @Test("All 8 themes have bilingual metadata and SF Symbols")
    func themesMetadata() {
        #expect(SayingTheme.allCases.count == 8)
        let expectedRaw: Set<String> = [
            "sabir", "bilgelik", "dostluk", "emek", "tedbir", "zaman", "gonul", "doga",
        ]
        #expect(Set(SayingTheme.allCases.map(\.rawValue)) == expectedRaw)

        for theme in SayingTheme.allCases {
            #expect(!theme.titleTR.isEmpty)
            #expect(!theme.titleEN.isEmpty)
            #expect(!theme.subtitleTR.isEmpty)
            #expect(!theme.subtitleEN.isEmpty)
            #expect(!theme.symbolName.isEmpty)
            #expect(theme.id == theme.rawValue)
        }
    }

    @Test("Both saying kinds have bilingual display names")
    func kindsMetadata() {
        #expect(SayingKind.allCases == [.atasozu, .deyim])
        #expect(SayingKind.atasozu.titleTR == "Atasözü")
        #expect(SayingKind.atasozu.titleEN == "Proverb")
        #expect(SayingKind.deyim.titleTR == "Deyim")
        #expect(SayingKind.deyim.titleEN == "Idiom")
    }

    @Test("All 8 moods have bilingual labels and SF Symbols")
    func moodsMetadata() {
        #expect(SayingMood.allCases.count == 8)
        let expectedRaw: Set<String> = [
            "patience", "fresh_start", "friendship", "hardship",
            "wise_words", "effort", "caution", "gratitude",
        ]
        #expect(Set(SayingMood.allCases.map(\.rawValue)) == expectedRaw)

        for mood in SayingMood.allCases {
            #expect(!mood.titleTR.isEmpty)
            #expect(!mood.titleEN.isEmpty)
            #expect(!mood.symbolName.isEmpty)
            #expect(mood.id == mood.rawValue)
        }
    }

    @Test("Saying Codable decoding tolerates unknown extra fields and future enum values")
    func tolerantSayingDecoding() throws {
        let json = """
        {
          "id": 42,
          "slug": "damlaya-damlaya-gol-olur",
          "text_tr": "Damlaya damlaya göl olur.",
          "literal_en": "Drop by drop, a lake forms.",
          "meaning_tr": "Küçük birikimler zamanla büyük sonuçlar doğurur.",
          "meaning_en": "Small, steady efforts accumulate into great results.",
          "theme": "future_unknown_theme_v2",
          "kind": "future_kind",
          "moods": ["patience", "brand_new_mood", "effort"],
          "extra_additive_field": "ignored_safely",
          "nested_unknown": { "version": 99 }
        }
        """

        let saying = try JSONDecoder().decode(Saying.self, from: Data(json.utf8))
        #expect(saying.id == 42)
        #expect(saying.slug == "damlaya-damlaya-gol-olur")
        #expect(saying.theme == .bilgelik)
        #expect(saying.kind == .atasozu)
        #expect(saying.moods == [.patience, .effort])
        #expect(saying.originTR == "")
        #expect(saying.relatedIDs == [])
    }

    @Test("QuizStats accuracy handles zero and non-zero totals")
    func quizStatsAccuracy() {
        #expect(QuizStats.empty.accuracy == 0.0)
        let stats = QuizStats(
            currentStreak: 2,
            bestStreak: 4,
            totalAnswered: 5,
            totalCorrect: 4,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        #expect(abs(stats.accuracy - 0.8) < 1e-9)
    }
}
