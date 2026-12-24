import Foundation
import SQLite3

/// Internal C SQLite3 binding and hashing utilities shared across `DeyisCore`.
enum SQLiteHelpers {
    static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func errorMessage(_ db: OpaquePointer?) -> String {
        guard let db, let cString = sqlite3_errmsg(db) else {
            return "Unknown SQLite error"
        }
        return String(cString: cString)
    }

    static func executeSQL(_ db: OpaquePointer, sql: String) throws {
        var errorPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errorPtr)
        if rc != SQLITE_OK {
            let message: String
            if let errorPtr {
                message = String(cString: errorPtr)
                sqlite3_free(errorPtr)
            } else {
                message = errorMessage(db)
            }
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: message)
        }
    }

    static func prepare(_ db: OpaquePointer, sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard rc == SQLITE_OK, let statement else {
            throw DeyisCoreError.statementPrepareFailed(code: rc, message: errorMessage(db))
        }
        return statement
    }

    static func bindText(_ statement: OpaquePointer, index: Int32, value: String, db: OpaquePointer) throws {
        let rc = sqlite3_bind_text(statement, index, value, -1, transientDestructor)
        if rc != SQLITE_OK {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: errorMessage(db))
        }
    }

    static func bindInt(_ statement: OpaquePointer, index: Int32, value: Int, db: OpaquePointer) throws {
        let rc = sqlite3_bind_int64(statement, index, Int64(value))
        if rc != SQLITE_OK {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: errorMessage(db))
        }
    }

    static func bindInt64(_ statement: OpaquePointer, index: Int32, value: Int64, db: OpaquePointer) throws {
        let rc = sqlite3_bind_int64(statement, index, value)
        if rc != SQLITE_OK {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: errorMessage(db))
        }
    }

    static func columnText(_ statement: OpaquePointer, index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else {
            return ""
        }
        return String(cString: cString)
    }

    static func columnInt(_ statement: OpaquePointer, index: Int32) -> Int {
        Int(sqlite3_column_int64(statement, index))
    }

    static func columnInt64(_ statement: OpaquePointer, index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    static func querySingleInt(_ db: OpaquePointer, sql: String) throws -> Int {
        let statement = try prepare(db, sql: sql)
        defer { sqlite3_finalize(statement) }

        let rc = sqlite3_step(statement)
        guard rc == SQLITE_ROW else {
            throw DeyisCoreError.statementExecutionFailed(code: rc, message: errorMessage(db))
        }
        return columnInt(statement, index: 0)
    }

    /// Deterministic 64-bit FNV-1a hash used for date-seeded daily saying selection.
    static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}

/// Deterministic SplitMix64 PRNG for reproducible seeded quiz generation.
struct SplitMix64Generator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
