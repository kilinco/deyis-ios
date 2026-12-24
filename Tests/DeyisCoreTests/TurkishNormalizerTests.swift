import Foundation
import Testing
@testable import DeyisCore

private struct GoldenVectorsFile: Decodable {
    struct NormalizationVector: Decodable {
        let input: String
        let expected: String
    }

    let turkishNormalizationVectors: [NormalizationVector]

    private enum CodingKeys: String, CodingKey {
        case turkishNormalizationVectors = "turkish_normalization_vectors"
    }
}

private func loadGoldenVectors() throws -> GoldenVectorsFile {
    let thisFile = URL(fileURLWithPath: #filePath)
    let repoRoot = thisFile
        .deletingLastPathComponent() // DeyisCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repo root
    let vectorsURL = repoRoot
        .appendingPathComponent("contracts")
        .appendingPathComponent("golden_vectors.json")
    let data = try Data(contentsOf: vectorsURL)
    return try JSONDecoder().decode(GoldenVectorsFile.self, from: data)
}

@Suite("TurkishNormalizer")
struct TurkishNormalizerTests {
    @Test("Matches every Turkish normalization vector in contracts/golden_vectors.json")
    func matchesAllGoldenVectors() throws {
        let vectors = try loadGoldenVectors().turkishNormalizationVectors
        #expect(!vectors.isEmpty)

        for vector in vectors {
            let actual = TurkishNormalizer.normalize(vector.input)
            #expect(
                actual == vector.expected,
                "Input '\(vector.input)' expected '\(vector.expected)' but got '\(actual)'"
            )
        }
    }

    @Test("Handles decomposed Unicode (NFD) Turkish diacritics identically")
    func handlesDecomposedUnicode() {
        let nfd = "Ağaç Işık İstanbul ÇÖŞÜ".decomposedStringWithCanonicalMapping
        #expect(TurkishNormalizer.normalize(nfd) == "agac isik istanbul cosu")
    }

    @Test("Builds safe FTS5 prefix queries and strips FTS5 injection syntax")
    func ftsMatchQuerySanitization() {
        #expect(TurkishNormalizer.ftsMatchQuery(from: "Ağaç yaşken") == "\"agac\"* \"yasken\"*")
        #expect(TurkishNormalizer.ftsMatchQuery(from: "Işık") == "\"isik\"*")
        #expect(TurkishNormalizer.ftsMatchQuery(from: "") == nil)
        #expect(TurkishNormalizer.ftsMatchQuery(from: "   !!! --- ???  ") == nil)
        #expect(TurkishNormalizer.ftsMatchQuery(from: "OR * ) : ^ --") == nil)
        #expect(TurkishNormalizer.ftsMatchQuery(from: "AND NOT NEAR") == nil)
        #expect(TurkishNormalizer.ftsMatchQuery(from: "\"damlaya\" OR (göl*)") == "\"damlaya\"* \"gol\"*")
        #expect(TurkishNormalizer.ftsMatchQuery(from: "NEAR/3 dost:kara^2") == "\"dost\"* \"kara\"* \"2\"*")
    }
}
