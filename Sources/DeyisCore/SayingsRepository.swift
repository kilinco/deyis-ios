import Foundation
import SQLite3

/// Thread-safe, zero-dependency, read-only SQLite3 + FTS5 repository for curated Turkish sayings.
public final class SayingsRepository: @unchecked Sendable {
    public static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private static let selectColumns = """
        id, slug, text_tr, literal_en, meaning_tr, meaning_en,
        origin_tr, origin_en, example_tr, example_en,
        theme, kind, moods, related_ids
        """

    private static let aliasedSelectColumns = """
        s.id, s.slug, s.text_tr, s.literal_en, s.meaning_tr, s.meaning_en,
        s.origin_tr, s.origin_en, s.example_tr, s.example_en,
        s.theme, s.kind, s.moods, s.related_ids
        """

    private let lock = NSLock()
    private var db: OpaquePointer?
    private var selectByIDStmt: OpaquePointer?
    private let allIDs: [Int]
    private let idsByMood: [SayingMood: [Int]]
    public let telemetry: DeyisTelemetry

    /// Opens the pre-compiled read-only `sayings.sqlite` bundled inside `DeyisCore`.
    public static func bundled(telemetry: DeyisTelemetry = .production) throws -> SayingsRepository {
        guard let url = Bundle.module.url(forResource: "sayings", withExtension: "sqlite") else {
            return try telemetry.measure(operation: .dbOpen) {
                throw DeyisCoreError.bundledDatabaseMissing
            }
        }
        return try SayingsRepository(databasePath: url.path, telemetry: telemetry)
    }

    public convenience init(databaseURL: URL, telemetry: DeyisTelemetry = .production) throws {
        try self.init(databasePath: databaseURL.path, telemetry: telemetry)
    }

    /// Opens a read-only SQLite sayings database at `databasePath`.
    public init(databasePath: String, telemetry: DeyisTelemetry = .production) throws {
        self.telemetry = telemetry

        let initialized: (OpaquePointer, OpaquePointer, [Int], [SayingMood: [Int]]) = try telemetry.measure(operation: .dbOpen) {
            var connection: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
            let openRC = sqlite3_open_v2(databasePath, &connection, flags, nil)
            guard openRC == SQLITE_OK, let opened = connection else {
                let message = SQLiteHelpers.errorMessage(connection)
                if let connection {
                    sqlite3_close_v2(connection)
                }
                throw DeyisCoreError.databaseOpenFailed(code: openRC, message: message)
            }

            var preparedByID: OpaquePointer?
            do {
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA query_only = ON;")
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA mmap_size = 2097152;")
                // Validate the read-only schema and build immutable O(1) ID + mood indices once.
                let (ids, moodIndex) = try Self.loadImmutableIndices(db: opened)
                let byIDSQL = "SELECT \(Self.selectColumns) FROM sayings WHERE id = ?1 LIMIT 1;"
                preparedByID = try SQLiteHelpers.prepare(opened, sql: byIDSQL)
                guard let prepared = preparedByID else {
                    throw DeyisCoreError.databaseOpenFailed(code: SQLITE_ERROR, message: "Failed to prepare by-ID statement")
                }
                return (opened, prepared, ids, moodIndex)
            } catch {
                if let preparedByID {
                    sqlite3_finalize(preparedByID)
                }
                sqlite3_close_v2(opened)
                if let coreError = error as? DeyisCoreError {
                    throw coreError
                }
                throw DeyisCoreError.databaseOpenFailed(code: SQLITE_CORRUPT, message: String(describing: error))
            }
        }

        self.db = initialized.0
        self.selectByIDStmt = initialized.1
        self.allIDs = initialized.2
        self.idsByMood = initialized.3
    }

    deinit {
        if let selectByIDStmt {
            sqlite3_finalize(selectByIDStmt)
        }
        if let db {
            sqlite3_close_v2(db)
        }
    }

    /// Returns total number of sayings in the corpus.
    public func count() throws -> Int {
        try telemetry.measure(operation: .fetchAll, resultCount: { $0 }) {
            try withLockedDB { db in
                try SQLiteHelpers.querySingleInt(db, sql: "SELECT COUNT(*) FROM sayings;")
            }
        }
    }

    /// Returns all sayings ordered by ascending `id`.
    public func allSayings() throws -> [Saying] {
        try telemetry.measure(operation: .fetchAll, resultCount: { $0.count }) {
            try withLockedDB { db in
                let sql = "SELECT \(Self.selectColumns) FROM sayings ORDER BY id ASC;"
                return try fetchSayings(db: db, sql: sql)
            }
        }
    }

    /// Returns a single saying by integer `id`, or `nil` when absent.
    public func saying(id: Int) throws -> Saying? {
        try telemetry.measure(operation: .fetchByID, resultCount: { $0 == nil ? 0 : 1 }, isFound: { $0 != nil }) {
            try withLockedDB { db in
                try fetchSayingByIDUnlocked(db: db, id: id)
            }
        }
    }

    /// Returns the deterministic daily saying for `date` using FNV-1a 64-bit hash of `YYYY-MM-DD`.
    public func dailySaying(for date: Date = Date(), calendar: Calendar = SayingsRepository.utcCalendar) throws -> Saying {
        try telemetry.measure(operation: .fetchDaily, resultCount: { _ in 1 }) {
            guard !allIDs.isEmpty else {
                throw DeyisCoreError.emptyCorpus
            }

            let components = calendar.dateComponents([.year, .month, .day], from: date)
            let year = components.year ?? 1970
            let month = components.month ?? 1
            let day = components.day ?? 1
            let dayKey = String(format: "%04d-%02d-%02d", year, month, day)

            let hash = SQLiteHelpers.fnv1a64(dayKey)
            let offset = Int(hash % UInt64(allIDs.count))
            let targetID = allIDs[offset]

            return try withLockedDB { db in
                guard let selected = try fetchSayingByIDUnlocked(db: db, id: targetID) else {
                    throw DeyisCoreError.emptyCorpus
                }
                return selected
            }
        }
    }

    /// Performs Turkish diacritic-insensitive and English FTS5 search with BM25 ranking.
    ///
    /// Empty or punctuation/operator-only queries fall back cleanly to a filtered corpus listing.
    public func search(
        query: String,
        theme: SayingTheme? = nil,
        kind: SayingKind? = nil,
        limit: Int = 50
    ) throws -> [Saying] {
        let clampedLimit = max(1, limit)
        let ftsQuery = TurkishNormalizer.ftsMatchQuery(from: query)

        return try telemetry.measure(operation: .searchFTS, resultCount: { $0.count }) {
            try withLockedDB { db in
                if let ftsQuery {
                    var clauses = ["sayings_fts MATCH ?1"]
                    var nextIndex: Int32 = 2
                    var themeIndex: Int32?
                    var kindIndex: Int32?

                    if theme != nil {
                        clauses.append("s.theme = ?\(nextIndex)")
                        themeIndex = nextIndex
                        nextIndex += 1
                    }
                    if kind != nil {
                        clauses.append("s.kind = ?\(nextIndex)")
                        kindIndex = nextIndex
                        nextIndex += 1
                    }

                    let limitIndex = nextIndex
                    let sql = """
                        SELECT \(Self.aliasedSelectColumns)
                        FROM sayings_fts
                        JOIN sayings s ON s.id = sayings_fts.rowid
                        WHERE \(clauses.joined(separator: " AND "))
                        ORDER BY bm25(sayings_fts), s.id ASC
                        LIMIT ?\(limitIndex);
                        """

                    return try fetchSayings(db: db, sql: sql) { stmt in
                        try SQLiteHelpers.bindText(stmt, index: 1, value: ftsQuery, db: db)
                        if let theme, let themeIndex {
                            try SQLiteHelpers.bindText(stmt, index: themeIndex, value: theme.rawValue, db: db)
                        }
                        if let kind, let kindIndex {
                            try SQLiteHelpers.bindText(stmt, index: kindIndex, value: kind.rawValue, db: db)
                        }
                        try SQLiteHelpers.bindInt(stmt, index: limitIndex, value: clampedLimit, db: db)
                    }
                } else {
                    var clauses: [String] = []
                    var nextIndex: Int32 = 1
                    var themeIndex: Int32?
                    var kindIndex: Int32?

                    if theme != nil {
                        clauses.append("theme = ?\(nextIndex)")
                        themeIndex = nextIndex
                        nextIndex += 1
                    }
                    if kind != nil {
                        clauses.append("kind = ?\(nextIndex)")
                        kindIndex = nextIndex
                        nextIndex += 1
                    }

                    let whereClause = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
                    let limitIndex = nextIndex
                    let sql = """
                        SELECT \(Self.selectColumns)
                        FROM sayings
                        \(whereClause)
                        ORDER BY id ASC
                        LIMIT ?\(limitIndex);
                        """

                    return try fetchSayings(db: db, sql: sql) { stmt in
                        if let theme, let themeIndex {
                            try SQLiteHelpers.bindText(stmt, index: themeIndex, value: theme.rawValue, db: db)
                        }
                        if let kind, let kindIndex {
                            try SQLiteHelpers.bindText(stmt, index: kindIndex, value: kind.rawValue, db: db)
                        }
                        try SQLiteHelpers.bindInt(stmt, index: limitIndex, value: clampedLimit, db: db)
                    }
                }
            }
        }
    }

    /// Returns all sayings belonging to a specific `SayingTheme`.
    public func sayings(theme: SayingTheme) throws -> [Saying] {
        try telemetry.measure(operation: .fetchByTheme, resultCount: { $0.count }) {
            try withLockedDB { db in
                let sql = "SELECT \(Self.selectColumns) FROM sayings WHERE theme = ?1 ORDER BY id ASC;"
                return try fetchSayings(db: db, sql: sql) { stmt in
                    try SQLiteHelpers.bindText(stmt, index: 1, value: theme.rawValue, db: db)
                }
            }
        }
    }

    /// Returns all sayings tagged with a specific `SayingMood` (exact CSV token match).
    public func sayings(mood: SayingMood) throws -> [Saying] {
        try telemetry.measure(operation: .fetchByMood, resultCount: { $0.count }) {
            try withLockedDB { db in
                let sql = """
                    SELECT \(Self.selectColumns)
                    FROM sayings
                    WHERE (',' || REPLACE(moods, ' ', '') || ',') LIKE ?1
                    ORDER BY id ASC;
                    """
                let pattern = "%," + mood.rawValue + ",%"
                return try fetchSayings(db: db, sql: sql) { stmt in
                    try SQLiteHelpers.bindText(stmt, index: 1, value: pattern, db: db)
                }
            }
        }
    }

    /// Draws a random saying, optionally filtered by `mood` and excluding `excludingIDs`.
    ///
    /// Uses the immutable in-memory ID/mood index for O(1) candidate selection followed by
    /// a direct primary-key SQLite lookup, avoiding full-table `ORDER BY RANDOM()` scans.
    public func randomSaying(excludingIDs: Set<Int> = [], mood: SayingMood? = nil) throws -> Saying? {
        try telemetry.measure(operation: .fetchRandom, resultCount: { $0 == nil ? 0 : 1 }, isFound: { $0 != nil }) {
            let pool: [Int] = if let mood {
                idsByMood[mood] ?? []
            } else {
                allIDs
            }

            let targetID: Int
            if excludingIDs.isEmpty {
                guard !pool.isEmpty else { return nil }
                targetID = pool[Int.random(in: 0..<pool.count)]
            } else {
                let eligible = pool.filter { !excludingIDs.contains($0) }
                guard !eligible.isEmpty else { return nil }
                targetID = eligible[Int.random(in: 0..<eligible.count)]
            }

            return try withLockedDB { db in
                try fetchSayingByIDUnlocked(db: db, id: targetID)
            }
        }
    }

    /// Returns related sayings linked by `saying.relatedIDs`, preserving curated order and never self-referencing.
    public func relatedSayings(for saying: Saying) throws -> [Saying] {
        try telemetry.measure(operation: .fetchRelated, resultCount: { $0.count }) {
            var seen = Set<Int>([saying.id])
            let orderedIDs = saying.relatedIDs.filter { seen.insert($0).inserted }
            guard !orderedIDs.isEmpty else { return [] }

            return try withLockedDB { db in
                let placeholders = (1...orderedIDs.count).map { "?\($0)" }.joined(separator: ", ")
                let sql = "SELECT \(Self.selectColumns) FROM sayings WHERE id IN (\(placeholders));"
                let fetched = try fetchSayings(db: db, sql: sql) { stmt in
                    for (offset, id) in orderedIDs.enumerated() {
                        try SQLiteHelpers.bindInt(stmt, index: Int32(offset + 1), value: id, db: db)
                    }
                }

                let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.id, $0) })
                return orderedIDs.compactMap { byID[$0] }
            }
        }
    }

    /// Generates a 3-choice meaning-hunt quiz question with 1 correct option and 2 distinct distractors.
    ///
    /// Pass `seed` for deterministic question and option ordering.
    public func generateQuizQuestion(excludingIDs: Set<Int> = [], seed: UInt64? = nil) throws -> QuizQuestion {
        try telemetry.measure(operation: .generateQuiz, resultCount: { _ in 1 }) {
            try withLockedDB { db in
                guard allIDs.count >= 3 else {
                    throw DeyisCoreError.insufficientQuizOptions(available: allIDs.count)
                }

                let eligibleTargets = allIDs.filter { !excludingIDs.contains($0) }
                let targetPool = eligibleTargets.isEmpty ? allIDs : eligibleTargets

                let targetID: Int
                let distractorIDs: [Int]
                let shuffledOrder: [Int]

                if let seed {
                    var rng = SplitMix64Generator(seed: seed)
                    targetID = targetPool[Int(rng.next() % UInt64(targetPool.count))]
                    let distractorsPool = allIDs.filter { $0 != targetID }
                    distractorIDs = Self.pickTwoDistinct(from: distractorsPool, using: &rng)
                    var selectedIDs = [targetID, distractorIDs[0], distractorIDs[1]]
                    selectedIDs.shuffle(using: &rng)
                    shuffledOrder = selectedIDs
                } else {
                    var rng = SystemRandomNumberGenerator()
                    targetID = targetPool[Int(rng.next() % UInt64(targetPool.count))]
                    let distractorsPool = allIDs.filter { $0 != targetID }
                    distractorIDs = Self.pickTwoDistinct(from: distractorsPool, using: &rng)
                    var selectedIDs = [targetID, distractorIDs[0], distractorIDs[1]]
                    selectedIDs.shuffle(using: &rng)
                    shuffledOrder = selectedIDs
                }

                let sql = "SELECT \(Self.selectColumns) FROM sayings WHERE id IN (?1, ?2, ?3);"
                let fetched = try fetchSayings(db: db, sql: sql) { stmt in
                    try SQLiteHelpers.bindInt(stmt, index: 1, value: targetID, db: db)
                    try SQLiteHelpers.bindInt(stmt, index: 2, value: distractorIDs[0], db: db)
                    try SQLiteHelpers.bindInt(stmt, index: 3, value: distractorIDs[1], db: db)
                }

                let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.id, $0) })
                guard let targetSaying = byID[targetID] else {
                    throw DeyisCoreError.invalidState("Selected quiz saying could not be loaded.")
                }

                let options: [QuizQuestion.QuizOption] = try shuffledOrder.map { optionID in
                    guard let row = byID[optionID] else {
                        throw DeyisCoreError.invalidState("Quiz option saying missing.")
                    }
                    return QuizQuestion.QuizOption(
                        id: row.id,
                        meaningTR: row.meaningTR,
                        meaningEN: row.meaningEN
                    )
                }

                guard let correctIndex = options.firstIndex(where: { $0.id == targetSaying.id }) else {
                    throw DeyisCoreError.invalidState("Correct quiz option missing from shuffled options.")
                }

                let questionID = seed.map { "quiz-\(targetSaying.id)-\($0)" } ?? "quiz-\(targetSaying.id)-\(UUID().uuidString)"
                return QuizQuestion(
                    id: questionID,
                    saying: targetSaying,
                    options: options,
                    correctOptionIndex: correctIndex
                )
            }
        }
    }

    // MARK: - Private Helpers

    private func withLockedDB<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard let db else {
            throw DeyisCoreError.invalidState("SayingsRepository database handle is closed.")
        }
        return try body(db)
    }

    private static func loadImmutableIndices(db: OpaquePointer) throws -> ([Int], [SayingMood: [Int]]) {
        let statement = try SQLiteHelpers.prepare(db, sql: "SELECT id, moods FROM sayings ORDER BY id ASC;")
        defer { sqlite3_finalize(statement) }

        var ids: [Int] = []
        var moodMap: [SayingMood: [Int]] = [:]
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                let id = SQLiteHelpers.columnInt(statement, index: 0)
                let rawMoods = SQLiteHelpers.columnText(statement, index: 1)
                ids.append(id)
                for token in rawMoods.split(separator: ",") {
                    let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if let mood = SayingMood(rawValue: normalized) {
                        moodMap[mood, default: []].append(id)
                    }
                }
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
            }
        }
        return (ids, moodMap)
    }

    private func fetchSayingByIDUnlocked(db: OpaquePointer, id: Int) throws -> Saying? {
        guard let stmt = selectByIDStmt else {
            throw DeyisCoreError.invalidState("Prepared by-ID statement is unavailable.")
        }
        defer {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        try SQLiteHelpers.bindInt(stmt, index: 1, value: id, db: db)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            return decodeSayingRow(stmt)
        } else if rc == SQLITE_DONE {
            return nil
        } else {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
        }
    }

    private func fetchSayings(
        db: OpaquePointer,
        sql: String,
        bind: ((OpaquePointer) throws -> Void)? = nil
    ) throws -> [Saying] {
        let statement = try SQLiteHelpers.prepare(db, sql: sql)
        defer { sqlite3_finalize(statement) }

        if let bind {
            try bind(statement)
        }

        var results: [Saying] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                results.append(decodeSayingRow(statement))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
            }
        }
        return results
    }

    private func decodeSayingRow(_ statement: OpaquePointer) -> Saying {
        let id = SQLiteHelpers.columnInt(statement, index: 0)
        let slug = SQLiteHelpers.columnText(statement, index: 1)
        let textTR = SQLiteHelpers.columnText(statement, index: 2)
        let literalEN = SQLiteHelpers.columnText(statement, index: 3)
        let meaningTR = SQLiteHelpers.columnText(statement, index: 4)
        let meaningEN = SQLiteHelpers.columnText(statement, index: 5)
        let originTR = SQLiteHelpers.columnText(statement, index: 6)
        let originEN = SQLiteHelpers.columnText(statement, index: 7)
        let exampleTR = SQLiteHelpers.columnText(statement, index: 8)
        let exampleEN = SQLiteHelpers.columnText(statement, index: 9)
        let rawTheme = SQLiteHelpers.columnText(statement, index: 10)
        let rawKind = SQLiteHelpers.columnText(statement, index: 11)
        let rawMoods = SQLiteHelpers.columnText(statement, index: 12)
        let rawRelated = SQLiteHelpers.columnText(statement, index: 13)

        let moods = rawMoods
            .split(separator: ",")
            .compactMap { SayingMood(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }

        let relatedIDs = rawRelated
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

        return Saying(
            id: id,
            slug: slug,
            textTR: textTR,
            literalEN: literalEN,
            meaningTR: meaningTR,
            meaningEN: meaningEN,
            originTR: originTR,
            originEN: originEN,
            exampleTR: exampleTR,
            exampleEN: exampleEN,
            theme: SayingTheme.decodeTolerant(rawValue: rawTheme),
            kind: SayingKind.decodeTolerant(rawValue: rawKind),
            moods: moods,
            relatedIDs: relatedIDs
        )
    }

    private static func pickTwoDistinct<G: RandomNumberGenerator>(from pool: [Int], using rng: inout G) -> [Int] {
        let firstIndex = Int(rng.next() % UInt64(pool.count))
        var secondIndex = Int(rng.next() % UInt64(pool.count - 1))
        if secondIndex >= firstIndex {
            secondIndex += 1
        }
        return [pool[firstIndex], pool[secondIndex]]
    }
}
