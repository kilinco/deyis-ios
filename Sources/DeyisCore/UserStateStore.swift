import Foundation
import SQLite3

/// Thread-safe, zero-dependency, WAL-mode SQLite3 store for user bookmarks, reading history, and quiz progress.
public final class UserStateStore: @unchecked Sendable {
    private static let currentSchemaVersion = 1

    private let lock = NSLock()
    private var db: OpaquePointer?
    public let telemetry: DeyisTelemetry

    /// Resolves and prepares the default writable Application Support URL for `user_state.sqlite`.
    public static func defaultURL() throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw DeyisCoreError.invalidState("Application Support directory could not be resolved.")
        }
        let directory = appSupport.appendingPathComponent("Deyis", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("user_state.sqlite", isDirectory: false)
    }

    /// Opens the default `user_state.sqlite` store inside Application Support.
    public convenience init(telemetry: DeyisTelemetry = .production) throws {
        let url = try Self.defaultURL()
        try self.init(databasePath: url.path, telemetry: telemetry)
    }

    public convenience init(databaseURL: URL, telemetry: DeyisTelemetry = .production) throws {
        try self.init(databasePath: databaseURL.path, telemetry: telemetry)
    }

    /// Opens or creates a writable WAL-mode SQLite user-state database at `databasePath`.
    public init(databasePath: String, telemetry: DeyisTelemetry = .production) throws {
        self.telemetry = telemetry

        let handle: OpaquePointer = try telemetry.measure(operation: .dbOpen) {
            var connection: OpaquePointer?
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
            let openRC = sqlite3_open_v2(databasePath, &connection, flags, nil)
            guard openRC == SQLITE_OK, let opened = connection else {
                let message = SQLiteHelpers.errorMessage(connection)
                if let connection {
                    sqlite3_close_v2(connection)
                }
                throw DeyisCoreError.databaseOpenFailed(code: openRC, message: message)
            }

            do {
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA journal_mode = WAL;")
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA synchronous = NORMAL;")
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA busy_timeout = 2000;")
                try SQLiteHelpers.executeSQL(opened, sql: "PRAGMA foreign_keys = ON;")
                try Self.migrateIfNeeded(opened)
                return opened
            } catch {
                sqlite3_close_v2(opened)
                if let coreError = error as? DeyisCoreError {
                    throw coreError
                }
                throw DeyisCoreError.migrationFailed(code: SQLITE_ERROR, message: String(describing: error))
            }
        }

        self.db = handle
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    /// Toggles bookmark state for `sayingID`. Returns `true` if now bookmarked, `false` if removed.
    @discardableResult
    public func toggleBookmark(sayingID: Int, now: Date = Date()) throws -> Bool {
        try telemetry.measure(operation: .toggleBookmark, resultCount: { $0 ? 1 : 0 }) {
            try withLockedDB { db in
                try inTransaction(db) {
                    let exists = try isBookmarkedUnlocked(db: db, sayingID: sayingID)
                    if exists {
                        let stmt = try SQLiteHelpers.prepare(db, sql: "DELETE FROM bookmarks WHERE saying_id = ?1;")
                        defer { sqlite3_finalize(stmt) }
                        try SQLiteHelpers.bindInt(stmt, index: 1, value: sayingID, db: db)
                        let rc = sqlite3_step(stmt)
                        guard rc == SQLITE_DONE else {
                            throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                        }
                        return false
                    } else {
                        let stmt = try SQLiteHelpers.prepare(
                            db,
                            sql: "INSERT INTO bookmarks (saying_id, created_at) VALUES (?1, ?2);"
                        )
                        defer { sqlite3_finalize(stmt) }
                        try SQLiteHelpers.bindInt(stmt, index: 1, value: sayingID, db: db)
                        try SQLiteHelpers.bindInt64(stmt, index: 2, value: Int64(now.timeIntervalSince1970), db: db)
                        let rc = sqlite3_step(stmt)
                        guard rc == SQLITE_DONE else {
                            throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                        }
                        return true
                    }
                }
            }
        }
    }

    /// Returns whether `sayingID` is currently bookmarked.
    public func isBookmarked(sayingID: Int) throws -> Bool {
        try telemetry.measure(operation: .listBookmarks, resultCount: { $0 ? 1 : 0 }) {
            try withLockedDB { db in
                try isBookmarkedUnlocked(db: db, sayingID: sayingID)
            }
        }
    }

    /// Returns all bookmarked saying IDs ordered by most recently bookmarked first.
    public func bookmarkedIDs() throws -> [Int] {
        try telemetry.measure(operation: .listBookmarks, resultCount: { $0.count }) {
            try withLockedDB { db in
                let stmt = try SQLiteHelpers.prepare(
                    db,
                    sql: "SELECT saying_id FROM bookmarks ORDER BY created_at DESC, saying_id ASC;"
                )
                defer { sqlite3_finalize(stmt) }

                var ids: [Int] = []
                while true {
                    let rc = sqlite3_step(stmt)
                    if rc == SQLITE_ROW {
                        ids.append(SQLiteHelpers.columnInt(stmt, index: 0))
                    } else if rc == SQLITE_DONE {
                        break
                    } else {
                        throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                    }
                }
                return ids
            }
        }
    }

    /// Records a view of `sayingID`, updating `last_viewed_at` and incrementing `view_count`.
    public func recordView(sayingID: Int, now: Date = Date()) throws {
        try telemetry.measure(operation: .recordView, resultCount: { _ in 1 }) {
            try withLockedDB { db in
                let sql = """
                    INSERT INTO reading_history (saying_id, last_viewed_at, view_count)
                    VALUES (?1, ?2, 1)
                    ON CONFLICT(saying_id) DO UPDATE SET
                        last_viewed_at = excluded.last_viewed_at,
                        view_count = reading_history.view_count + 1;
                    """
                let stmt = try SQLiteHelpers.prepare(db, sql: sql)
                defer { sqlite3_finalize(stmt) }
                try SQLiteHelpers.bindInt(stmt, index: 1, value: sayingID, db: db)
                try SQLiteHelpers.bindInt64(stmt, index: 2, value: Int64(now.timeIntervalSince1970), db: db)
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                }
            }
        }
    }

    /// Returns up to `limit` recently viewed sayings ordered by `last_viewed_at DESC`.
    public func recentHistory(limit: Int = 20) throws -> [UserHistoryEntry] {
        let clampedLimit = max(1, limit)
        return try telemetry.measure(operation: .listHistory, resultCount: { $0.count }) {
            try withLockedDB { db in
                let sql = """
                    SELECT saying_id, last_viewed_at, view_count
                    FROM reading_history
                    ORDER BY last_viewed_at DESC, saying_id ASC
                    LIMIT ?1;
                    """
                let stmt = try SQLiteHelpers.prepare(db, sql: sql)
                defer { sqlite3_finalize(stmt) }
                try SQLiteHelpers.bindInt(stmt, index: 1, value: clampedLimit, db: db)

                var entries: [UserHistoryEntry] = []
                while true {
                    let rc = sqlite3_step(stmt)
                    if rc == SQLITE_ROW {
                        let sayingID = SQLiteHelpers.columnInt(stmt, index: 0)
                        let timestamp = SQLiteHelpers.columnInt64(stmt, index: 1)
                        let viewCount = SQLiteHelpers.columnInt(stmt, index: 2)
                        entries.append(
                            UserHistoryEntry(
                                sayingID: sayingID,
                                lastViewedAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
                                viewCount: viewCount
                            )
                        )
                    } else if rc == SQLITE_DONE {
                        break
                    } else {
                        throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                    }
                }
                return entries
            }
        }
    }

    /// Records a quiz answer, updating streak, best streak, and totals atomically.
    @discardableResult
    public func recordQuizAnswer(isCorrect: Bool, now: Date = Date()) throws -> QuizStats {
        try telemetry.measure(operation: .recordQuizAnswer, resultCount: { _ in 1 }) {
            try withLockedDB { db in
                try inTransaction(db) {
                    let current = try fetchQuizStatsUnlocked(db: db)
                    let newStreak = isCorrect ? (current.currentStreak + 1) : 0
                    let newBest = max(current.bestStreak, newStreak)
                    let newAnswered = current.totalAnswered + 1
                    let newCorrect = current.totalCorrect + (isCorrect ? 1 : 0)
                    let updatedSeconds = Int64(now.timeIntervalSince1970)

                    let sql = """
                        INSERT INTO quiz_stats (
                            id, current_streak, best_streak, total_answered, total_correct, updated_at
                        ) VALUES (1, ?1, ?2, ?3, ?4, ?5)
                        ON CONFLICT(id) DO UPDATE SET
                            current_streak = excluded.current_streak,
                            best_streak = excluded.best_streak,
                            total_answered = excluded.total_answered,
                            total_correct = excluded.total_correct,
                            updated_at = excluded.updated_at;
                        """
                    let stmt = try SQLiteHelpers.prepare(db, sql: sql)
                    defer { sqlite3_finalize(stmt) }
                    try SQLiteHelpers.bindInt(stmt, index: 1, value: newStreak, db: db)
                    try SQLiteHelpers.bindInt(stmt, index: 2, value: newBest, db: db)
                    try SQLiteHelpers.bindInt(stmt, index: 3, value: newAnswered, db: db)
                    try SQLiteHelpers.bindInt(stmt, index: 4, value: newCorrect, db: db)
                    try SQLiteHelpers.bindInt64(stmt, index: 5, value: updatedSeconds, db: db)

                    let rc = sqlite3_step(stmt)
                    guard rc == SQLITE_DONE else {
                        throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
                    }

                    return QuizStats(
                        currentStreak: newStreak,
                        bestStreak: newBest,
                        totalAnswered: newAnswered,
                        totalCorrect: newCorrect,
                        updatedAt: Date(timeIntervalSince1970: TimeInterval(updatedSeconds))
                    )
                }
            }
        }
    }

    /// Returns the persisted `QuizStats`.
    public func quizStats() throws -> QuizStats {
        try telemetry.measure(operation: .fetchQuizStats, resultCount: { _ in 1 }) {
            try withLockedDB { db in
                try fetchQuizStatsUnlocked(db: db)
            }
        }
    }

    // MARK: - Private Helpers

    private func withLockedDB<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard let db else {
            throw DeyisCoreError.invalidState("UserStateStore database handle is closed.")
        }
        return try body(db)
    }

    private func inTransaction<T>(_ db: OpaquePointer, _ body: () throws -> T) throws -> T {
        try SQLiteHelpers.executeSQL(db, sql: "BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try SQLiteHelpers.executeSQL(db, sql: "COMMIT;")
            return result
        } catch {
            try? SQLiteHelpers.executeSQL(db, sql: "ROLLBACK;")
            throw error
        }
    }

    private func isBookmarkedUnlocked(db: OpaquePointer, sayingID: Int) throws -> Bool {
        let stmt = try SQLiteHelpers.prepare(db, sql: "SELECT 1 FROM bookmarks WHERE saying_id = ?1 LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        try SQLiteHelpers.bindInt(stmt, index: 1, value: sayingID, db: db)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            return true
        } else if rc == SQLITE_DONE {
            return false
        } else {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
        }
    }

    private func fetchQuizStatsUnlocked(db: OpaquePointer) throws -> QuizStats {
        let sql = """
            SELECT current_streak, best_streak, total_answered, total_correct, updated_at
            FROM quiz_stats
            WHERE id = 1
            LIMIT 1;
            """
        let stmt = try SQLiteHelpers.prepare(db, sql: sql)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
            let updatedSeconds = SQLiteHelpers.columnInt64(stmt, index: 4)
            return QuizStats(
                currentStreak: SQLiteHelpers.columnInt(stmt, index: 0),
                bestStreak: SQLiteHelpers.columnInt(stmt, index: 1),
                totalAnswered: SQLiteHelpers.columnInt(stmt, index: 2),
                totalCorrect: SQLiteHelpers.columnInt(stmt, index: 3),
                updatedAt: Date(timeIntervalSince1970: TimeInterval(updatedSeconds))
            )
        } else if rc == SQLITE_DONE {
            return .empty
        } else {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: SQLiteHelpers.errorMessage(db))
        }
    }

    private static func migrateIfNeeded(_ db: OpaquePointer) throws {
        let version = try SQLiteHelpers.querySingleInt(db, sql: "PRAGMA user_version;")
        guard version < currentSchemaVersion else { return }

        try SQLiteHelpers.executeSQL(db, sql: "BEGIN IMMEDIATE;")
        do {
            let ddl = """
                CREATE TABLE IF NOT EXISTS bookmarks (
                    saying_id INTEGER PRIMARY KEY NOT NULL,
                    created_at INTEGER NOT NULL
                ) WITHOUT ROWID;

                CREATE TABLE IF NOT EXISTS reading_history (
                    saying_id INTEGER PRIMARY KEY NOT NULL,
                    last_viewed_at INTEGER NOT NULL,
                    view_count INTEGER NOT NULL DEFAULT 1
                ) WITHOUT ROWID;

                CREATE TABLE IF NOT EXISTS quiz_stats (
                    id INTEGER PRIMARY KEY CHECK(id = 1),
                    current_streak INTEGER NOT NULL DEFAULT 0,
                    best_streak INTEGER NOT NULL DEFAULT 0,
                    total_answered INTEGER NOT NULL DEFAULT 0,
                    total_correct INTEGER NOT NULL DEFAULT 0,
                    updated_at INTEGER NOT NULL DEFAULT 0
                );

                INSERT OR IGNORE INTO quiz_stats (
                    id, current_streak, best_streak, total_answered, total_correct, updated_at
                ) VALUES (1, 0, 0, 0, 0, 0);

                PRAGMA user_version = \(currentSchemaVersion);
                """
            try SQLiteHelpers.executeSQL(db, sql: ddl)
            try SQLiteHelpers.executeSQL(db, sql: "COMMIT;")
        } catch {
            try? SQLiteHelpers.executeSQL(db, sql: "ROLLBACK;")
            if let coreError = error as? DeyisCoreError {
                throw DeyisCoreError.migrationFailed(
                    code: coreError.sqliteErrorCode ?? SQLITE_ERROR,
                    message: coreError.localizedDescription
                )
            }
            throw DeyisCoreError.migrationFailed(code: SQLITE_ERROR, message: String(describing: error))
        }
    }
}
