import Foundation
import OSLog

/// Closed set of datastore operations allowed as bounded telemetry metric labels.
///
/// Matches `contracts/golden_vectors.json` `telemetry_contract.allowed_operations` verbatim.
public enum DeyisOperation: String, CaseIterable, Sendable, Hashable, Codable {
    case dbOpen = "db_open"
    case fetchAll = "fetch_all"
    case fetchByID = "fetch_by_id"
    case fetchDaily = "fetch_daily"
    case searchFTS = "search_fts"
    case fetchByTheme = "fetch_by_theme"
    case fetchByMood = "fetch_by_mood"
    case fetchRandom = "fetch_random"
    case fetchRelated = "fetch_related"
    case generateQuiz = "generate_quiz"
    case toggleBookmark = "toggle_bookmark"
    case listBookmarks = "list_bookmarks"
    case recordView = "record_view"
    case listHistory = "list_history"
    case recordQuizAnswer = "record_quiz_answer"
    case fetchQuizStats = "fetch_quiz_stats"
}

/// Closed set of datastore outcomes allowed as bounded telemetry metric labels.
///
/// Matches `contracts/golden_vectors.json` `telemetry_contract.allowed_outcomes` verbatim.
public enum DeyisOutcome: String, CaseIterable, Sendable, Hashable, Codable {
    case ok = "ok"
    case notFound = "not_found"
    case error = "error"
}

/// Bounded, zero-PII metric observation emitted for every datastore call.
public struct TelemetryEvent: Sendable, Hashable, Codable {
    public let counterMetric: String
    public let histogramMetric: String
    public let labels: [String: String]
    public let operation: DeyisOperation
    public let outcome: DeyisOutcome
    public let durationSeconds: Double
    public let resultCount: Int?
    public let errorCode: Int32?

    public init(
        operation: DeyisOperation,
        outcome: DeyisOutcome,
        durationSeconds: Double,
        resultCount: Int? = nil,
        errorCode: Int32? = nil
    ) {
        self.counterMetric = DeyisTelemetry.queriesTotalMetricName
        self.histogramMetric = DeyisTelemetry.queryDurationMetricName
        self.labels = [
            "operation": operation.rawValue,
            "outcome": outcome.rawValue,
        ]
        self.operation = operation
        self.outcome = outcome
        self.durationSeconds = durationSeconds
        self.resultCount = resultCount
        self.errorCode = errorCode
    }
}

/// Structured, zero-PII JSON log payload emitted per datastore operation.
///
/// Never includes raw search queries, saying IDs, user IDs, or free-form error strings.
public struct DeyisStructuredLog: Sendable, Hashable, Codable {
    public let service: String
    public let level: String
    public let operation: String
    public let outcome: String
    public let durationMS: Double
    public let resultCount: Int?
    public let sqliteCode: Int32?

    private enum CodingKeys: String, CodingKey {
        case service
        case level
        case operation
        case outcome
        case durationMS = "duration_ms"
        case resultCount = "result_count"
        case sqliteCode = "sqlite_code"
    }

    public init(event: TelemetryEvent) {
        self.service = "deyis-core"
        self.level = event.outcome == .error ? "error" : "info"
        self.operation = event.operation.rawValue
        self.outcome = event.outcome.rawValue
        self.durationMS = (event.durationSeconds * 1000.0 * 1000.0).rounded() / 1000.0
        self.resultCount = event.resultCount
        self.sqliteCode = event.errorCode
    }

    /// Encodes the log payload as a compact, deterministic single-line JSON string.
    public func jsonLine() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let string = String(data: data, encoding: .utf8)
        else {
            return "{\"service\":\"deyis-core\",\"operation\":\"\(operation)\",\"outcome\":\"\(outcome)\"}"
        }
        return string
    }
}

/// Zero-dependency structured JSON logger backed by Apple unified `OSLog`.
public struct DeyisLogger: Sendable {
    private let logger: Logger

    public init(subsystem: String = "com.deyis.core", category: String = "datastore") {
        self.logger = Logger(subsystem: subsystem, category: category)
    }

    public func log(event: TelemetryEvent) {
        let line = DeyisStructuredLog(event: event).jsonLine()
        if event.outcome == .error {
            logger.error("\(line, privacy: .public)")
        } else {
            logger.debug("\(line, privacy: .public)")
        }
    }
}

/// Pluggable sink receiving bounded telemetry observations from `DeyisTelemetry`.
public protocol TelemetrySink: Sendable {
    func record(event: TelemetryEvent)
}

/// Production zero-dependency telemetry sink emitting structured JSON logs via `OSLog`.
public final class OSLogTelemetrySink: TelemetrySink, Sendable {
    private let logger: DeyisLogger

    public init(subsystem: String = "com.deyis.core", category: String = "telemetry") {
        self.logger = DeyisLogger(subsystem: subsystem, category: category)
    }

    public func record(event: TelemetryEvent) {
        logger.log(event: event)
    }
}

/// Thread-safe in-memory telemetry sink for unit tests, SLO verification, and benchmarks.
///
/// Tracks `deyis_db_queries_total` counters, `deyis_db_query_duration_seconds` explicit
/// cumulative histogram buckets, and structured JSON log lines.
public final class InMemoryTelemetrySink: TelemetrySink, @unchecked Sendable {
    private struct SeriesKey: Hashable {
        let operation: DeyisOperation
        let outcome: DeyisOutcome
    }

    private let lock = NSLock()
    private var events: [TelemetryEvent] = []
    private var structuredLogs: [String] = []
    private var counterTotals: [SeriesKey: Int] = [:]
    private var histogramBuckets: [SeriesKey: [Double: Int]] = [:]

    public init() {}

    public func record(event: TelemetryEvent) {
        let logLine = DeyisStructuredLog(event: event).jsonLine()
        let key = SeriesKey(operation: event.operation, outcome: event.outcome)

        lock.lock()
        defer { lock.unlock() }

        events.append(event)
        structuredLogs.append(logLine)
        counterTotals[key, default: 0] += 1

        var seriesBuckets = histogramBuckets[key] ?? [:]
        for bound in DeyisTelemetry.latencyBucketsSeconds where event.durationSeconds <= bound {
            seriesBuckets[bound, default: 0] += 1
        }
        seriesBuckets[Double.infinity, default: 0] += 1
        histogramBuckets[key] = seriesBuckets
    }

    /// Returns total `deyis_db_queries_total` count filtered optionally by operation and/or outcome.
    public func queryCount(operation: DeyisOperation? = nil, outcome: DeyisOutcome? = nil) -> Int {
        lock.lock()
        defer { lock.unlock() }

        return counterTotals.reduce(0) { sum, entry in
            let (key, count) = entry
            if let operation, key.operation != operation { return sum }
            if let outcome, key.outcome != outcome { return sum }
            return sum + count
        }
    }

    /// Returns cumulative `deyis_db_query_duration_seconds_bucket{le=...}` count.
    ///
    /// Pass `Double.infinity` for the `+Inf` bucket.
    public func histogramBucketCount(
        le bound: Double,
        operation: DeyisOperation? = nil,
        outcome: DeyisOutcome? = nil
    ) -> Int {
        lock.lock()
        defer { lock.unlock() }

        return histogramBuckets.reduce(0) { sum, entry in
            let (key, buckets) = entry
            if let operation, key.operation != operation { return sum }
            if let outcome, key.outcome != outcome { return sum }
            return sum + (buckets[bound] ?? 0)
        }
    }

    /// Returns the union of all label keys emitted across recorded metric events.
    public func allLabelKeys() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }

        var keys = Set<String>()
        for event in events {
            keys.formUnion(event.labels.keys)
        }
        return keys
    }

    /// Returns a point-in-time copy of all recorded `TelemetryEvent` records.
    public func snapshotEvents() -> [TelemetryEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    /// Returns a point-in-time copy of all structured JSON log lines.
    public func snapshotLogs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return structuredLogs
    }

    /// Clears all recorded counters, histograms, events, and logs.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        events.removeAll()
        structuredLogs.removeAll()
        counterTotals.removeAll()
        histogramBuckets.removeAll()
    }
}

/// Unified instrumentation engine enforcing monotonic latency measurement and strict label bounds.
public final class DeyisTelemetry: Sendable {
    public static let queriesTotalMetricName = "deyis_db_queries_total"
    public static let queryDurationMetricName = "deyis_db_query_duration_seconds"
    public static let latencyBucketsSeconds: [Double] = [0.001, 0.002, 0.005, 0.01, 0.025, 0.05, 0.1]
    public static let allowedLabelKeys: Set<String> = ["operation", "outcome"]

    public static let production = DeyisTelemetry(sink: OSLogTelemetrySink())

    public let sink: any TelemetrySink

    public init(sink: any TelemetrySink = OSLogTelemetrySink()) {
        self.sink = sink
    }

    /// Measures any datastore operation using a monotonic `ContinuousClock` and emits
    /// `deyis_db_queries_total` and `deyis_db_query_duration_seconds` in `defer` across
    /// all outcomes (`ok`, `not_found`, `error`).
    public func measure<T>(
        operation: DeyisOperation,
        resultCount: ((T) -> Int)? = nil,
        isFound: ((T) -> Bool)? = nil,
        _ body: () throws -> T
    ) rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        var outcome: DeyisOutcome = .error
        var observedCount: Int?
        var sqliteCode: Int32?

        defer {
            let elapsed = start.duration(to: clock.now)
            let durationSeconds = max(
                0.0,
                Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            )
            let event = TelemetryEvent(
                operation: operation,
                outcome: outcome,
                durationSeconds: durationSeconds,
                resultCount: observedCount,
                errorCode: sqliteCode
            )
            sink.record(event: event)
        }

        do {
            let value = try body()
            if let isFound, !isFound(value) {
                outcome = .notFound
            } else {
                outcome = .ok
            }
            if let resultCount {
                observedCount = resultCount(value)
            }
            return value
        } catch let coreError as DeyisCoreError {
            outcome = .error
            sqliteCode = coreError.sqliteErrorCode
            throw coreError
        } catch {
            outcome = .error
            throw error
        }
    }
}
