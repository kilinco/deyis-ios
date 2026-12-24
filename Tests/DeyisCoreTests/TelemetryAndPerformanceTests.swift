import Foundation
import Testing
@testable import DeyisCore

private struct TelemetryContractEnvelope: Decodable {
    struct Budgets: Decodable {
        let dailySayingP99MS: Double
        let searchP99MS: Double
        let randomDrawP99MS: Double
        let bookmarkToggleP99MS: Double

        private enum CodingKeys: String, CodingKey {
            case dailySayingP99MS = "daily_saying_p99_ms"
            case searchP99MS = "search_p99_ms"
            case randomDrawP99MS = "random_draw_p99_ms"
            case bookmarkToggleP99MS = "bookmark_toggle_p99_ms"
        }
    }

    struct TelemetryContract: Decodable {
        let requiredMetrics: [String]
        let requiredLatencyBucketsSeconds: [Double]
        let allowedLabelKeys: [String]
        let allowedOperations: [String]
        let allowedOutcomes: [String]
        let bannedLabelKeys: [String]

        private enum CodingKeys: String, CodingKey {
            case requiredMetrics = "required_metrics"
            case requiredLatencyBucketsSeconds = "required_latency_buckets_seconds"
            case allowedLabelKeys = "allowed_label_keys"
            case allowedOperations = "allowed_operations"
            case allowedOutcomes = "allowed_outcomes"
            case bannedLabelKeys = "banned_label_keys"
        }
    }

    let budgets: Budgets
    let telemetryContract: TelemetryContract

    private enum CodingKeys: String, CodingKey {
        case budgets
        case telemetryContract = "telemetry_contract"
    }
}

private func p99Milliseconds(_ samplesSeconds: [Double]) -> Double {
    guard !samplesSeconds.isEmpty else { return 0.0 }
    let sorted = samplesSeconds.sorted()
    let index = min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.99)) - 1)
    return sorted[max(0, index)] * 1000.0
}

@Suite("Telemetry & Latency Budgets", .serialized)
struct TelemetryAndPerformanceTests {
    @Test("Telemetry enums, metric names, and latency buckets match golden_vectors.json verbatim")
    func matchesTelemetryContract() throws {
        let data = try Data(contentsOf: DigitalTwinFixture.goldenVectorsURL())
        let contract = try JSONDecoder().decode(TelemetryContractEnvelope.self, from: data).telemetryContract

        #expect(Set(contract.requiredMetrics) == [
            DeyisTelemetry.queriesTotalMetricName,
            DeyisTelemetry.queryDurationMetricName,
        ])
        #expect(DeyisTelemetry.latencyBucketsSeconds == contract.requiredLatencyBucketsSeconds)
        #expect(DeyisTelemetry.latencyBucketsSeconds.contains(0.005))
        #expect(DeyisTelemetry.allowedLabelKeys == Set(contract.allowedLabelKeys))
        #expect(DeyisOperation.allCases.map(\.rawValue) == contract.allowedOperations)
        #expect(DeyisOutcome.allCases.map(\.rawValue) == contract.allowedOutcomes)
    }

    @Test("InMemoryTelemetrySink records happy, not_found, and error paths with bounded labels and zero PII")
    func telemetryPathsCardinalityAndPIIRedaction() throws {
        let data = try Data(contentsOf: DigitalTwinFixture.goldenVectorsURL())
        let contract = try JSONDecoder().decode(TelemetryContractEnvelope.self, from: data).telemetryContract
        let bannedKeys = Set(contract.bannedLabelKeys)

        let fixture = try DigitalTwinFixture()
        let sink = InMemoryTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)

        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: telemetry)
        let store = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)

        // Happy paths
        _ = try repo.allSayings()
        _ = try repo.dailySaying(for: Date(timeIntervalSince1970: 1_766_534_400))
        _ = try repo.sayings(theme: .sabir)
        _ = try repo.sayings(mood: .patience)
        _ = try repo.generateQuizQuestion(seed: 7)
        let fetchedFirst = try repo.saying(id: 1)
        let first = try #require(fetchedFirst)
        _ = try repo.relatedSayings(for: first)
        _ = try store.toggleBookmark(sayingID: 1)
        _ = try store.bookmarkedIDs()
        try store.recordView(sayingID: 1)
        _ = try store.recentHistory(limit: 5)
        _ = try store.recordQuizAnswer(isCorrect: true)
        _ = try store.quizStats()

        // Search with unique PII/query canary string
        let canaryQuery = "SECRET_CANARY_QUERY_98765_PII"
        _ = try repo.search(query: canaryQuery)

        // Not-found path
        _ = try repo.saying(id: 987_654_321)

        // Error path (corrupt DB)
        do {
            _ = try SayingsRepository(databaseURL: fixture.corruptDBURL, telemetry: telemetry)
        } catch {
            // Expected error
        }

        // Verify counter and histogram bucket alignment across all 3 outcomes
        #expect(sink.queryCount(outcome: .ok) >= 14)
        #expect(sink.queryCount(operation: .fetchByID, outcome: .notFound) == 1)
        #expect(sink.queryCount(operation: .dbOpen, outcome: .error) == 1)

        let totalOK = sink.queryCount(outcome: .ok)
        let okInf = sink.histogramBucketCount(le: Double.infinity, outcome: .ok)
        let okWithin5ms = sink.histogramBucketCount(le: 0.005, outcome: .ok)
        #expect(okInf == totalOK)
        #expect(okWithin5ms >= 1)

        // Verify strict label allowlist and zero banned keys
        #expect(sink.allLabelKeys() == Set(["operation", "outcome"]))
        #expect(sink.allLabelKeys().isDisjoint(with: bannedKeys))

        // Verify zero leaked query text in structured JSON logs and events
        let logs = sink.snapshotLogs()
        #expect(logs.count == sink.snapshotEvents().count)
        for line in logs {
            #expect(!line.localizedCaseInsensitiveContains("SECRET_CANARY"))
            #expect(!line.contains("98765"))
            let parsedJSON = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            let jsonObj = try #require(parsedJSON)
            #expect(jsonObj["service"] as? String == "deyis-core")
            #expect(jsonObj["operation"] is String)
            #expect(jsonObj["outcome"] is String)
            for banned in bannedKeys {
                #expect(jsonObj[banned] == nil, "Structured log must not contain banned key '\(banned)'")
            }
        }
    }

    @Test("Latency budgets pass p99 <= 5 ms across 100 iterations for daily, FTS5 search, random, and bookmark")
    func latencyBudgets() throws {
        let data = try Data(contentsOf: DigitalTwinFixture.goldenVectorsURL())
        let budgets = try JSONDecoder().decode(TelemetryContractEnvelope.self, from: data).budgets

        let fixture = try DigitalTwinFixture()
        let sink = InMemoryTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)

        let repo = try SayingsRepository(databaseURL: fixture.sayingsDBURL, telemetry: telemetry)
        let store = try UserStateStore(databaseURL: fixture.userStateDBURL, telemetry: telemetry)

        // Warm up SQLite page cache and prepared statements before micro-timing
        let baseDate = Date(timeIntervalSince1970: 1_766_534_400)
        for warmup in 0..<5 {
            _ = try repo.dailySaying(for: baseDate.addingTimeInterval(Double(warmup) * 86_400))
            _ = try repo.search(query: warmup.isMultiple(of: 2) ? "agac" : "lake")
            _ = try repo.randomSaying(mood: .patience)
            _ = try store.toggleBookmark(sayingID: (warmup % 10) + 1)
        }

        sink.reset()

        let iterations = 100
        for i in 0..<iterations {
            _ = try repo.dailySaying(for: baseDate.addingTimeInterval(Double(i) * 86_400))
            _ = try repo.search(query: i.isMultiple(of: 2) ? "agac" : "lake")
            _ = try repo.randomSaying(mood: .patience)
            _ = try store.toggleBookmark(sayingID: (i % 10) + 1)
        }

        let events = sink.snapshotEvents()
        let dailyDurations = events.filter { $0.operation == .fetchDaily }.map(\.durationSeconds)
        let searchDurations = events.filter { $0.operation == .searchFTS }.map(\.durationSeconds)
        let randomDurations = events.filter { $0.operation == .fetchRandom }.map(\.durationSeconds)
        let bookmarkDurations = events.filter { $0.operation == .toggleBookmark }.map(\.durationSeconds)

        #expect(dailyDurations.count == iterations)
        #expect(searchDurations.count == iterations)
        #expect(randomDurations.count == iterations)
        #expect(bookmarkDurations.count == iterations)

        let dailyP99 = p99Milliseconds(dailyDurations)
        let searchP99 = p99Milliseconds(searchDurations)
        let randomP99 = p99Milliseconds(randomDurations)
        let bookmarkP99 = p99Milliseconds(bookmarkDurations)

        #expect(dailyP99 <= budgets.dailySayingP99MS, "Daily p99 \(dailyP99)ms exceeded \(budgets.dailySayingP99MS)ms")
        #expect(searchP99 <= budgets.searchP99MS, "Search p99 \(searchP99)ms exceeded \(budgets.searchP99MS)ms")
        #expect(randomP99 <= budgets.randomDrawP99MS, "Random p99 \(randomP99)ms exceeded \(budgets.randomDrawP99MS)ms")
        #expect(bookmarkP99 <= budgets.bookmarkToggleP99MS, "Bookmark p99 \(bookmarkP99)ms exceeded \(budgets.bookmarkToggleP99MS)ms")

        // Verify 5ms SLO histogram bucket matches recorded durations
        #expect(sink.histogramBucketCount(le: 0.005, operation: .fetchDaily, outcome: .ok) >= 99)
        #expect(sink.histogramBucketCount(le: 0.005, operation: .searchFTS, outcome: .ok) >= 99)
    }

    @Test("OSLogTelemetrySink records structured JSON events without throwing")
    func osLogSinkSmoke() {
        let sink = OSLogTelemetrySink()
        let telemetry = DeyisTelemetry(sink: sink)
        let value = telemetry.measure(operation: .fetchAll) { 42 }
        #expect(value == 42)
    }
}
