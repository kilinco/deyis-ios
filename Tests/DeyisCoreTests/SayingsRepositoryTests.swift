import Foundation
import Testing
@testable import DeyisCore

private struct ClassicVectorsEnvelope: Decodable {
    struct ClassicSayingExpectation: Decodable {
        let slug: String
        let searchQueries: [String]
        let expectedTheme: String

        private enum CodingKeys: String, CodingKey {
            case slug
            case searchQueries = "search_queries"
            case expectedTheme = "expected_theme"
        }
    }

    let requiredClassicSayings: [ClassicSayingExpectation]
    let dailySayingDeterminismDates: [String]

    private enum CodingKeys: String, CodingKey {
        case requiredClassicSayings = "required_classic_sayings"
        case dailySayingDeterminismDates = "daily_saying_determinism_dates"
    }
}

@Suite("SayingsRepository")
struct SayingsRepositoryTests {
    @Test("Counts, lists all sayings, and fetches by ID including not_found")
    func basicReads() throws {
        let fixture = try DigitalTwinFixture()
        let sink = InMemoryTelemetrySink()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: sink))

        let totalCount = try repo.count()
        #expect(totalCount == fixture.seededSayings.count)
        let all = try repo.allSayings()
        #expect(all.count == fixture.seededSayings.count)
        #expect(all.first?.slug == "damlaya-damlaya-gol-olur")

        let found = try repo.saying(id: 2)
        #expect(found?.slug == "agac-yasken-egilir")

        let missing = try repo.saying(id: 999_999)
        #expect(missing == nil)
        #expect(sink.queryCount(operation: .fetchByID, outcome: .ok) == 1)
        #expect(sink.queryCount(operation: .fetchByID, outcome: .notFound) == 1)
    }

    @Test("FTS5 search handles Turkish diacritic folding, English keywords, and classic queries")
    func ftsDiacriticAndEnglishSearch() throws {
        let fixture = try DigitalTwinFixture()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))

        let data = try Data(contentsOf: DigitalTwinFixture.goldenVectorsURL())
        let envelope = try JSONDecoder().decode(ClassicVectorsEnvelope.self, from: data)

        for classic in envelope.requiredClassicSayings {
            for query in classic.searchQueries {
                let hits = try repo.search(query: query)
                #expect(
                    hits.contains(where: { $0.slug == classic.slug }),
                    "Expected query '\(query)' to find '\(classic.slug)'"
                )
            }
        }

        // Explicit Turkish diacritic-insensitive queries: agac, goz, isik
        let agacHits = try repo.search(query: "agac")
        let gozHits = try repo.search(query: "goz")
        let isikHits = try repo.search(query: "isik")
        #expect(agacHits.contains(where: { $0.slug == "agac-yasken-egilir" }))
        #expect(gozHits.contains(where: { $0.slug == "gozden-irak-olan-gonulden-de-irak-olur" }))
        #expect(isikHits.contains(where: { $0.slug == "isik-tutmak" }))
    }

    @Test("FTS5 search supports theme/kind filters, empty fallback, and resists FTS5 syntax injection")
    func searchFiltersAndInjectionSafety() throws {
        let fixture = try DigitalTwinFixture()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))

        // Theme + kind combined with FTS5
        let idiomWisdom = try repo.search(query: "isik", theme: .bilgelik, kind: .deyim)
        #expect(idiomWisdom.map(\.slug) == ["isik-tutmak"])

        let proverbWisdom = try repo.search(query: "isik", theme: .bilgelik, kind: .atasozu)
        #expect(proverbWisdom.isEmpty)

        // Empty query falls back cleanly to filtered list
        let allIdioms = try repo.search(query: "", kind: .deyim, limit: 10)
        #expect(allIdioms.count == 2)
        #expect(allIdioms.allSatisfy { $0.kind == .deyim })

        // FTS5 injection strings must NEVER throw or crash SQLite
        let hostileQueries = [
            "OR * ) : ^ --",
            "\"\"\" *** ^^^ ((( )))",
            "AND OR NOT NEAR/5",
            "agac OR (goz*):^3 --",
            "'; DROP TABLE sayings; --",
        ]
        for hostile in hostileQueries {
            let results = try repo.search(query: hostile, limit: 5)
            #expect(results.count <= 5)
        }
    }

    @Test("Daily saying is deterministic across repeated lookups for every contract date")
    func dailySayingDeterminism() throws {
        let fixture = try DigitalTwinFixture()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))

        let data = try Data(contentsOf: DigitalTwinFixture.goldenVectorsURL())
        let envelope = try JSONDecoder().decode(ClassicVectorsEnvelope.self, from: data)

        let formatter = DateFormatter()
        formatter.calendar = SayingsRepository.utcCalendar
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"

        var seenIDs = Set<Int>()
        for dateString in envelope.dailySayingDeterminismDates {
            let date = try #require(formatter.date(from: dateString))
            let first = try repo.dailySaying(for: date, calendar: SayingsRepository.utcCalendar)
            let second = try repo.dailySaying(for: date, calendar: SayingsRepository.utcCalendar)
            let third = try repo.dailySaying(for: date.addingTimeInterval(3600 * 12), calendar: SayingsRepository.utcCalendar)
            #expect(first == second)
            #expect(first == third)
            seenIDs.insert(first.id)
        }
        #expect(!seenIDs.isEmpty)
    }

    @Test("Filters by theme, mood, random exclusions, and ordered related sayings")
    func themeMoodRandomAndRelated() throws {
        let fixture = try DigitalTwinFixture()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))

        let gonulSayings = try repo.sayings(theme: .gonul)
        #expect(gonulSayings.count == 2)
        #expect(gonulSayings.allSatisfy { $0.theme == .gonul })

        let patienceSayings = try repo.sayings(mood: .patience)
        #expect(patienceSayings.count == 4)
        #expect(patienceSayings.allSatisfy { $0.moods.contains(.patience) })

        // Random draw excluding all patience IDs returns nil
        let allPatienceIDs = Set(patienceSayings.map(\.id))
        let exhausted = try repo.randomSaying(excludingIDs: allPatienceIDs, mood: .patience)
        #expect(exhausted == nil)

        // Random draw excluding all but one returns that exact remaining saying
        let singleRemaining = try #require(patienceSayings.first)
        let excludeRest = allPatienceIDs.subtracting([singleRemaining.id])
        let drawn = try repo.randomSaying(excludingIDs: excludeRest, mood: .patience)
        #expect(drawn?.id == singleRemaining.id)

        // Related sayings preserve curated order and never self-reference
        let fetchedFirst = try repo.saying(id: 1)
        let first = try #require(fetchedFirst)
        let related = try repo.relatedSayings(for: first)
        #expect(related.map(\.id) == [3, 5])
        #expect(!related.contains(where: { $0.id == first.id }))
    }

    @Test("Generates deterministic 3-choice quiz questions with unique options and 1 correct match")
    func quizGeneration() throws {
        let fixture = try DigitalTwinFixture()
        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))

        let q1 = try repo.generateQuizQuestion(excludingIDs: [1, 2], seed: 20261224)
        let q2 = try repo.generateQuizQuestion(excludingIDs: [1, 2], seed: 20261224)

        #expect(q1 == q2)
        #expect(q1.options.count == 3)
        #expect(Set(q1.options.map(\.id)).count == 3)
        #expect(q1.options[q1.correctOptionIndex].id == q1.saying.id)
        #expect(q1.isCorrect(optionIndex: q1.correctOptionIndex))
        #expect(q1.isCorrect(optionID: q1.saying.id))
        #expect(!Set([1, 2]).contains(q1.saying.id))

        // Excluding all IDs falls back cleanly instead of throwing
        let allIDs = Set(fixture.seededSayings.map(\.id))
        let fallbackQ = try repo.generateQuizQuestion(excludingIDs: allIDs, seed: 42)
        #expect(fallbackQ.options.count == 3)

        // Corpus with fewer than 3 sayings throws insufficientQuizOptions
        let tinyFixture = try DigitalTwinFixture(sayings: Array(DigitalTwinFixture.defaultSayings.prefix(2)))
        let tinyRepo = try SayingsRepository(databaseURL: tinyFixture.sayingsDBURL, telemetry: DeyisTelemetry(sink: InMemoryTelemetrySink()))
        #expect(throws: DeyisCoreError.insufficientQuizOptions(available: 2)) {
            _ = try tinyRepo.generateQuizQuestion(seed: 1)
        }
    }

    @Test("Opening missing or corrupt database throws cleanly and records error telemetry")
    func openErrorsRecorded() throws {
        let fixture = try DigitalTwinFixture()
        let sink = InMemoryTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)

        var missingThrew = false
        do {
            _ = try SayingsRepository(databaseURL: fixture.missingDBURL, telemetry: telemetry)
        } catch {
            missingThrew = true
        }
        #expect(missingThrew)

        var corruptThrew = false
        do {
            _ = try SayingsRepository(databaseURL: fixture.corruptDBURL, telemetry: telemetry)
        } catch {
            corruptThrew = true
        }
        #expect(corruptThrew)

        #expect(sink.queryCount(operation: .dbOpen, outcome: .error) == 2)
        #expect(sink.histogramBucketCount(le: Double.infinity, operation: .dbOpen, outcome: .error) == 2)
    }
}
