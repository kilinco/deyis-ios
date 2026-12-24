import Foundation

/// Curated thematic categories for classical Turkish sayings.
public enum SayingTheme: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {
    case sabir
    case bilgelik
    case dostluk
    case emek
    case tedbir
    case zaman
    case gonul
    case doga

    public var id: String { rawValue }

    /// Turkish display title.
    public var titleTR: String {
        switch self {
        case .sabir: return "Sabır"
        case .bilgelik: return "Bilgelik"
        case .dostluk: return "Dostluk"
        case .emek: return "Emek"
        case .tedbir: return "Tedbir"
        case .zaman: return "Zaman"
        case .gonul: return "Gönül"
        case .doga: return "Doğa"
        }
    }

    /// English display title.
    public var titleEN: String {
        switch self {
        case .sabir: return "Patience"
        case .bilgelik: return "Wisdom"
        case .dostluk: return "Friendship"
        case .emek: return "Effort"
        case .tedbir: return "Prudence"
        case .zaman: return "Time"
        case .gonul: return "Heart"
        case .doga: return "Nature"
        }
    }

    /// Short Turkish subtitle describing the theme's spirit.
    public var subtitleTR: String {
        switch self {
        case .sabir: return "Damla damla olgunlaşan direnç"
        case .bilgelik: return "Sözün özü ve yaşam görgüsü"
        case .dostluk: return "Kara günde sınanan vefa"
        case .emek: return "Alın teriyle kurulan bereket"
        case .tedbir: return "Yarını gözeten ince hesap"
        case .zaman: return "Geçen günün sessiz öğretisi"
        case .gonul: return "İncelik, sevgi ve içtenlik"
        case .doga: return "Topraktan suya kadim ahenk"
        }
    }

    /// Short English subtitle describing the theme's spirit.
    public var subtitleEN: String {
        switch self {
        case .sabir: return "Quiet endurance that shapes stone"
        case .bilgelik: return "Distilled insight and lived discernment"
        case .dostluk: return "Loyalty proven in dark days"
        case .emek: return "Abundance earned through steady work"
        case .tedbir: return "Foresight before the storm arrives"
        case .zaman: return "The quiet teacher of every season"
        case .gonul: return "Tenderness, grace, and inner warmth"
        case .doga: return "Timeless harmony of earth and water"
        }
    }

    /// Concise bilingual display title.
    public var bilingualTitle: String {
        "\(titleTR) · \(titleEN)"
    }

    /// SF Symbol name representing this theme.
    public var symbolName: String {
        switch self {
        case .sabir: return "hourglass"
        case .bilgelik: return "sparkles"
        case .dostluk: return "person.2.fill"
        case .emek: return "hammer.fill"
        case .tedbir: return "shield.lefthalf.filled"
        case .zaman: return "clock.fill"
        case .gonul: return "heart.fill"
        case .doga: return "leaf.fill"
        }
    }

    /// Tolerant decoding helper for additive schema evolution within v1.
    public static func decodeTolerant(rawValue: String) -> SayingTheme {
        SayingTheme(rawValue: rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .bilgelik
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = SayingTheme.decodeTolerant(rawValue: raw)
    }
}

/// Grammatical and cultural classification of a saying.
public enum SayingKind: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {
    case atasozu
    case deyim

    public var id: String { rawValue }

    public var titleTR: String {
        switch self {
        case .atasozu: return "Atasözü"
        case .deyim: return "Deyim"
        }
    }

    public var titleEN: String {
        switch self {
        case .atasozu: return "Proverb"
        case .deyim: return "Idiom"
        }
    }

    public var bilingualTitle: String {
        "\(titleTR) · \(titleEN)"
    }

    /// Tolerant decoding helper for additive schema evolution within v1.
    public static func decodeTolerant(rawValue: String) -> SayingKind {
        SayingKind(rawValue: rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .atasozu
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = SayingKind.decodeTolerant(rawValue: raw)
    }
}

/// Practical everyday mood or life-situation tags for discovery filtering.
public enum SayingMood: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {
    case patience
    case freshStart = "fresh_start"
    case friendship
    case hardship
    case wiseWords = "wise_words"
    case effort
    case caution
    case gratitude

    public var id: String { rawValue }

    public var titleTR: String {
        switch self {
        case .patience: return "Sabır Arıyorum"
        case .freshStart: return "Yeni Başlangıç"
        case .friendship: return "Dost Seçimi"
        case .hardship: return "Zor Günler"
        case .wiseWords: return "Sözün Gücü"
        case .effort: return "Emek & Azim"
        case .caution: return "Tedbir & Denge"
        case .gratitude: return "Şükür & Gönül"
        }
    }

    public var titleEN: String {
        switch self {
        case .patience: return "Need Patience"
        case .freshStart: return "Fresh Start"
        case .friendship: return "True Friends"
        case .hardship: return "Hard Times"
        case .wiseWords: return "Wise Words"
        case .effort: return "Effort & Grit"
        case .caution: return "Caution"
        case .gratitude: return "Gratitude"
        }
    }

    public var bilingualTitle: String {
        "\(titleTR) · \(titleEN)"
    }

    public var symbolName: String {
        switch self {
        case .patience: return "drop.fill"
        case .freshStart: return "sunrise.fill"
        case .friendship: return "hands.sparkles.fill"
        case .hardship: return "cloud.rain.fill"
        case .wiseWords: return "quote.bubble.fill"
        case .effort: return "flame.fill"
        case .caution: return "eye.fill"
        case .gratitude: return "sun.max.fill"
        }
    }
}

/// A curated classical Turkish saying (*Atasözü* or *Deyim*) with full bilingual commentary.
public struct Saying: Sendable, Hashable, Identifiable, Codable {
    public let id: Int
    public let slug: String
    public let textTR: String
    public let literalEN: String
    public let meaningTR: String
    public let meaningEN: String
    public let originTR: String
    public let originEN: String
    public let exampleTR: String
    public let exampleEN: String
    public let theme: SayingTheme
    public let kind: SayingKind
    public let moods: [SayingMood]
    public let relatedIDs: [Int]

    public init(
        id: Int,
        slug: String,
        textTR: String,
        literalEN: String,
        meaningTR: String,
        meaningEN: String,
        originTR: String,
        originEN: String,
        exampleTR: String,
        exampleEN: String,
        theme: SayingTheme,
        kind: SayingKind,
        moods: [SayingMood],
        relatedIDs: [Int]
    ) {
        self.id = id
        self.slug = slug
        self.textTR = textTR
        self.literalEN = literalEN
        self.meaningTR = meaningTR
        self.meaningEN = meaningEN
        self.originTR = originTR
        self.originEN = originEN
        self.exampleTR = exampleTR
        self.exampleEN = exampleEN
        self.theme = theme
        self.kind = kind
        self.moods = moods
        self.relatedIDs = relatedIDs
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case slug
        case textTR = "text_tr"
        case literalEN = "literal_en"
        case meaningTR = "meaning_tr"
        case meaningEN = "meaning_en"
        case originTR = "origin_tr"
        case originEN = "origin_en"
        case exampleTR = "example_tr"
        case exampleEN = "example_en"
        case theme
        case kind
        case moods
        case relatedIDs = "related_ids"
    }

    /// Forward-compatible decoder: ignores unknown JSON keys, defaults unknown enums and optional fields safely.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int.self, forKey: .id)
        self.slug = try container.decode(String.self, forKey: .slug)
        self.textTR = try container.decode(String.self, forKey: .textTR)
        self.literalEN = try container.decode(String.self, forKey: .literalEN)
        self.meaningTR = try container.decode(String.self, forKey: .meaningTR)
        self.meaningEN = try container.decode(String.self, forKey: .meaningEN)
        self.originTR = try container.decodeIfPresent(String.self, forKey: .originTR) ?? ""
        self.originEN = try container.decodeIfPresent(String.self, forKey: .originEN) ?? ""
        self.exampleTR = try container.decodeIfPresent(String.self, forKey: .exampleTR) ?? ""
        self.exampleEN = try container.decodeIfPresent(String.self, forKey: .exampleEN) ?? ""

        let rawTheme = try container.decodeIfPresent(String.self, forKey: .theme) ?? SayingTheme.bilgelik.rawValue
        self.theme = SayingTheme.decodeTolerant(rawValue: rawTheme)

        let rawKind = try container.decodeIfPresent(String.self, forKey: .kind) ?? SayingKind.atasozu.rawValue
        self.kind = SayingKind.decodeTolerant(rawValue: rawKind)

        let rawMoods = try container.decodeIfPresent([String].self, forKey: .moods) ?? []
        self.moods = rawMoods.compactMap {
            SayingMood(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }

        self.relatedIDs = try container.decodeIfPresent([Int].self, forKey: .relatedIDs) ?? []
    }
}

/// A 3-choice meaning-hunt quiz question generated from the sayings corpus.
public struct QuizQuestion: Sendable, Hashable, Identifiable, Codable {
    public struct QuizOption: Sendable, Hashable, Identifiable, Codable {
        public let id: Int
        public let meaningTR: String
        public let meaningEN: String

        public init(id: Int, meaningTR: String, meaningEN: String) {
            self.id = id
            self.meaningTR = meaningTR
            self.meaningEN = meaningEN
        }
    }

    public let id: String
    public let saying: Saying
    public let options: [QuizOption]
    public let correctOptionIndex: Int

    public init(id: String, saying: Saying, options: [QuizOption], correctOptionIndex: Int) {
        self.id = id
        self.saying = saying
        self.options = options
        self.correctOptionIndex = correctOptionIndex
    }

    public func isCorrect(optionIndex: Int) -> Bool {
        optionIndex == correctOptionIndex
    }

    public func isCorrect(optionID: Int) -> Bool {
        optionID == saying.id
    }
}

/// Persistent user quiz performance statistics.
public struct QuizStats: Sendable, Hashable, Codable {
    public let currentStreak: Int
    public let bestStreak: Int
    public let totalAnswered: Int
    public let totalCorrect: Int
    public let updatedAt: Date

    public static let empty = QuizStats(
        currentStreak: 0,
        bestStreak: 0,
        totalAnswered: 0,
        totalCorrect: 0,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    public var accuracy: Double {
        guard totalAnswered > 0 else { return 0.0 }
        return Double(totalCorrect) / Double(totalAnswered)
    }

    public init(
        currentStreak: Int,
        bestStreak: Int,
        totalAnswered: Int,
        totalCorrect: Int,
        updatedAt: Date
    ) {
        self.currentStreak = currentStreak
        self.bestStreak = bestStreak
        self.totalAnswered = totalAnswered
        self.totalCorrect = totalCorrect
        self.updatedAt = updatedAt
    }
}

/// A single reading history record for a saying explored by the user.
public struct UserHistoryEntry: Sendable, Hashable, Identifiable, Codable {
    public var id: Int { sayingID }
    public let sayingID: Int
    public let lastViewedAt: Date
    public let viewCount: Int

    public init(sayingID: Int, lastViewedAt: Date, viewCount: Int) {
        self.sayingID = sayingID
        self.lastViewedAt = lastViewedAt
        self.viewCount = viewCount
    }
}

/// Typed errors emitted by `DeyisCore` datastore engines.
public enum DeyisCoreError: Error, Sendable, Equatable, LocalizedError {
    case bundledDatabaseMissing
    case databaseOpenFailed(code: Int32, message: String)
    case statementPrepareFailed(code: Int32, message: String)
    case statementExecutionFailed(code: Int32, message: String)
    case migrationFailed(code: Int32, message: String)
    case emptyCorpus
    case insufficientQuizOptions(available: Int)
    case invalidState(String)

    public var sqliteErrorCode: Int32? {
        switch self {
        case .databaseOpenFailed(let code, _),
             .statementPrepareFailed(let code, _),
             .statementExecutionFailed(let code, _),
             .migrationFailed(let code, _):
            return code
        case .bundledDatabaseMissing, .emptyCorpus, .insufficientQuizOptions, .invalidState:
            return nil
        }
    }

    public var errorDescription: String? {
        switch self {
        case .bundledDatabaseMissing:
            return "Bundled sayings.sqlite resource could not be located."
        case .databaseOpenFailed(let code, let message):
            return "Failed to open SQLite database (code \(code)): \(message)"
        case .statementPrepareFailed(let code, let message):
            return "Failed to prepare SQLite statement (code \(code)): \(message)"
        case .statementExecutionFailed(let code, let message):
            return "Failed to execute SQLite statement (code \(code)): \(message)"
        case .migrationFailed(let code, let message):
            return "Failed to migrate user state database (code \(code)): \(message)"
        case .emptyCorpus:
            return "The sayings corpus contains zero entries."
        case .insufficientQuizOptions(let available):
            return "At least 3 sayings are required to generate a quiz question (available: \(available))."
        case .invalidState(let detail):
            return "Invalid DeyisCore datastore state: \(detail)"
        }
    }
}
