import Foundation

/// Turkish diacritic folding and safe FTS5 query construction.
///
/// Conforms verbatim to `ARCHITECTURE.md` Section 4 and `contracts/golden_vectors.json`.
public enum TurkishNormalizer: Sendable {
    private static let ftsBooleanOperators: Set<String> = ["AND", "OR", "NOT", "NEAR"]

    /// Normalizes Turkish and English text for diacritic-insensitive FTS5 indexing and search.
    ///
    /// Rules:
    /// 1. Precompose canonical Unicode sequences (NFC) so decomposed diacritics fold identically.
    /// 2. Explicitly map Turkish special letters (`İ/I/ı/Î/î -> i`, `Ç/ç -> c`, `Ğ/ğ -> g`,
    ///    `Ö/ö -> o`, `Ş/ş -> s`, `Ü/ü -> u`, `Â/â -> a`, `Û/û -> u`) before generic lowercasing.
    /// 3. Lowercase ASCII `A-Z` and preserve ASCII `a-z` and `0-9`.
    /// 4. Replace any other character with whitespace, collapsing consecutive spaces and trimming ends.
    public static func normalize(_ input: String) -> String {
        guard !input.isEmpty else { return "" }

        let composed = input.precomposedStringWithCanonicalMapping
        var result = String()
        result.reserveCapacity(composed.utf8.count)
        var pendingSpace = false

        for scalar in composed.unicodeScalars {
            if let mapped = foldScalar(scalar) {
                if pendingSpace && !result.isEmpty {
                    result.append(" ")
                }
                pendingSpace = false
                result.append(mapped)
            } else if !result.isEmpty {
                pendingSpace = true
            }
        }

        return result
    }

    /// Converts a raw user search string into a safe FTS5 prefix MATCH expression (`"tok1"* "tok2"*`).
    ///
    /// Strips standalone uppercase FTS5 operators (`AND`, `OR`, `NOT`, `NEAR`, `NEAR/N`) and
    /// all unsafe syntax (`*`, `"`, `^`, `:`, `-`, `(`, `)`, etc.). Returns `nil` for empty,
    /// punctuation-only, or operator-only queries.
    public static func ftsMatchQuery(from rawQuery: String) -> String? {
        guard !rawQuery.isEmpty else { return nil }

        let sanitizedRaw = rawQuery
            .split(whereSeparator: { $0.isWhitespace })
            .filter { token in
                if token.hasPrefix("NEAR/") {
                    return false
                }
                let trimmed = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                return !ftsBooleanOperators.contains(trimmed)
            }
            .joined(separator: " ")

        let normalized = normalize(sanitizedRaw)
        guard !normalized.isEmpty else { return nil }

        let tokens = normalized.split(separator: " ")
        guard !tokens.isEmpty else { return nil }

        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    @inline(__always)
    private static func foldScalar(_ scalar: UnicodeScalar) -> Character? {
        switch scalar.value {
        // ASCII a-z, 0-9
        case 0x61...0x7A, 0x30...0x39:
            return Character(scalar)
        // ASCII A-Z (except I handled explicitly below, both map to 'i')
        case 0x41...0x5A:
            let lowered = UnicodeScalar(scalar.value + 32)!
            return Character(lowered)
        // Turkish dotted/dotless I & circumflex I: İ, ı, Î, î
        case 0x0130, 0x0131, 0x00CE, 0x00EE:
            return "i"
        // Ç, ç
        case 0x00C7, 0x00E7:
            return "c"
        // Ğ, ğ
        case 0x011E, 0x011F:
            return "g"
        // Ö, ö
        case 0x00D6, 0x00F6:
            return "o"
        // Ş, ş
        case 0x015E, 0x015F:
            return "s"
        // Ü, ü, Û, û
        case 0x00DC, 0x00FC, 0x00DB, 0x00FB:
            return "u"
        // Â, â
        case 0x00C2, 0x00E2:
            return "a"
        default:
            return nil
        }
    }
}
