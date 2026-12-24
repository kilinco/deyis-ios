import Foundation
import SQLite3
@testable import DeyisCore

/// Ephemeral Digital Twin SQLite3 fixture matching the exact v1 schema from `ARCHITECTURE.md`.
///
/// Each instance writes into an isolated temporary directory so parallel test execution
/// (`swift test --parallel`) has zero shared mutable state.
final class DigitalTwinFixture {
    let directoryURL: URL
    let sayingsDBURL: URL
    let userStateDBURL: URL
    let corruptDBURL: URL
    let missingDBURL: URL
    let seededSayings: [Saying]

    init(sayings: [Saying] = DigitalTwinFixture.defaultSayings) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("deyis-core-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        self.directoryURL = root
        self.sayingsDBURL = root.appendingPathComponent("sayings.sqlite")
        self.userStateDBURL = root.appendingPathComponent("user_state.sqlite")
        self.corruptDBURL = root.appendingPathComponent("corrupt.sqlite")
        self.missingDBURL = root.appendingPathComponent("does_not_exist.sqlite")
        self.seededSayings = sayings

        try Self.buildSayingsDatabase(at: sayingsDBURL, sayings: sayings)
        try Data("NOT A VALID SQLITE DATABASE HEADER !!!".utf8).write(to: corruptDBURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: directoryURL)
    }

    static func repoRoot(from filePath: String = #filePath) -> URL {
        URL(fileURLWithPath: filePath)
            .deletingLastPathComponent() // DeyisCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    static func goldenVectorsURL(from filePath: String = #filePath) -> URL {
        repoRoot(from: filePath)
            .appendingPathComponent("contracts")
            .appendingPathComponent("golden_vectors.json")
    }

    static let defaultSayings: [Saying] = [
        Saying(
            id: 1,
            slug: "damlaya-damlaya-gol-olur",
            textTR: "Damlaya damlaya göl olur.",
            literalEN: "Drop by drop, a lake forms.",
            meaningTR: "Küçük ama sürekli birikimler zamanla büyük bir varlığa veya sonuca dönüşür.",
            meaningEN: "Small, steady efforts and savings accumulate over time into something great.",
            originTR: "Anadolu'nun kurak yaylalarında her su damlasının kıymetinden doğmuştur.",
            originEN: "Rooted in the Anatolian highlands where every drop of water was treasured.",
            exampleTR: "Her gün on dakika çalışsan bile yıl sonunda çok yol alırsın; damlaya damlaya göl olur.",
            exampleEN: "Even ten minutes of study a day goes far over a year; drop by drop, a lake forms.",
            theme: .sabir,
            kind: .atasozu,
            moods: [.patience, .effort],
            relatedIDs: [3, 5]
        ),
        Saying(
            id: 2,
            slug: "agac-yasken-egilir",
            textTR: "Ağaç yaşken eğilir.",
            literalEN: "A tree bends while it is green and young.",
            meaningTR: "İnsanlar küçük yaşta ve esnekken daha kolay eğitilir, alışkanlık kazanır.",
            meaningEN: "Character and good habits are shaped most easily in youth while one is still flexible.",
            originTR: "Bağcılık ve meyvecilik geleneğinde genç fidanların yönlendirilmesinden gelir.",
            originEN: "Drawn from traditional orchard tending where young saplings are guided before hardening.",
            exampleTR: "Okuma alışkanlığını çocuklara erken kazandırmalıyız; ağaç yaşken eğilir.",
            exampleEN: "We should nurture reading habits early in children; a tree bends while it is young.",
            theme: .bilgelik,
            kind: .atasozu,
            moods: [.wiseWords, .freshStart],
            relatedIDs: [7, 1]
        ),
        Saying(
            id: 3,
            slug: "sakla-samani-gelir-zamani",
            textTR: "Sakla samanı, gelir zamanı.",
            literalEN: "Save the hay, its time will come.",
            meaningTR: "Bugün önemsiz görünen bir şey ileride büyük bir ihtiyacı karşılayabilir.",
            meaningEN: "Preserve modest resources carefully, for a day will come when they prove indispensable.",
            originTR: "Kışa hazırlanan Anadolu çiftçilerinin ambar tedbirinden doğmuştur.",
            originEN: "Born from Anatolian farmers storing humble straw for harsh winter months.",
            exampleTR: "Eski notlarını atma, sakla samanı gelir zamanı.",
            exampleEN: "Do not discard your old notes; save the hay, its time will come.",
            theme: .tedbir,
            kind: .atasozu,
            moods: [.caution, .patience],
            relatedIDs: [1, 8]
        ),
        Saying(
            id: 4,
            slug: "dost-kara-gunde-belli-olur",
            textTR: "Dost kara günde belli olur.",
            literalEN: "A friend is revealed on a dark day.",
            meaningTR: "Gerçek dostluk bollukta değil, zor ve sıkıntılı zamanlarda ortaya çıkar.",
            meaningEN: "True friendship is proven not in easy times, but during hardship and adversity.",
            originTR: "Kervan ve köy dayanışması kültüründe zor zamanlarda uzanan elin değerini anlatır.",
            originEN: "Reflects Anatolian solidarity where steadfast help during crisis reveals real loyalty.",
            exampleTR: "Zor günümde ilk sen koştun; gerçekten dost kara günde belli olur.",
            exampleEN: "You were the first to stand by me in trouble; a friend is revealed on a dark day.",
            theme: .dostluk,
            kind: .atasozu,
            moods: [.friendship, .hardship],
            relatedIDs: [6, 9]
        ),
        Saying(
            id: 5,
            slug: "emeksiz-yemek-olmaz",
            textTR: "Emeksiz yemek olmaz.",
            literalEN: "Without labor, there is no meal.",
            meaningTR: "Çaba göstermeden, alın teri dökmeden kalıcı bir kazanç elde edilemez.",
            meaningEN: "No worthwhile harvest or reward arrives without honest effort and perseverance.",
            originTR: "Toprağı sürmeden ekmeğe kavuşulamayacağını hatırlatan kadim tarım sözüdür.",
            originEN: "An agrarian proverb recalling that bread only reaches the table after tilling the soil.",
            exampleTR: "Usta olmak için her gün çalışmalısın; emeksiz yemek olmaz.",
            exampleEN: "To become a craftsperson you must practice daily; without labor, there is no meal.",
            theme: .emek,
            kind: .atasozu,
            moods: [.effort, .patience],
            relatedIDs: [1, 3]
        ),
        Saying(
            id: 6,
            slug: "gozden-irak-olan-gonulden-de-irak-olur",
            textTR: "Gözden ırak olan gönülden de ırak olur.",
            literalEN: "What is far from sight grows far from the heart.",
            meaningTR: "Uzun süre görüşülmeyen kişilere duyulan bağlılık zamanla zayıflayabilir.",
            meaningEN: "Distance and prolonged absence can gradually cool affection if ties are not tended.",
            originTR: "Uzak diyarlara göç ve mektup çağının özlemini dile getirir.",
            originEN: "Captures the ache of long separation across distant towns and journeys.",
            exampleTR: "Arayı soğutmayalım, gözden ırak olan gönülden de ırak olur.",
            exampleEN: "Let us stay in touch; out of sight can easily become out of heart.",
            theme: .gonul,
            kind: .atasozu,
            moods: [.friendship, .gratitude],
            relatedIDs: [4, 9]
        ),
        Saying(
            id: 7,
            slug: "isik-tutmak",
            textTR: "Işık tutmak",
            literalEN: "To hold a light over something.",
            meaningTR: "Karmaşık bir konuyu açıklığa kavuşturmak, yol göstermek.",
            meaningEN: "To illuminate a confusing subject and offer clear guidance.",
            originTR: "Karanlık sokaklarda fenerle önünü aydınlatma imgesinden gelir.",
            originEN: "Comes from carrying a lantern to light the path ahead in the dark.",
            exampleTR: "Bu araştırma tarihimizin karanlık bir dönemine ışık tuttu.",
            exampleEN: "This study held a light over an obscure chapter of our history.",
            theme: .bilgelik,
            kind: .deyim,
            moods: [.wiseWords, .freshStart],
            relatedIDs: [2, 10]
        ),
        Saying(
            id: 8,
            slug: "vakit-nakittir",
            textTR: "Vakit nakittir.",
            literalEN: "Time is ready coin.",
            meaningTR: "Zaman en kıymetli sermayedir, boşa harcanmamalıdır.",
            meaningEN: "Time is precious currency and should be spent with mindfulness and care.",
            originTR: "Çarşı ve zanaat geleneğinde emeğin zamanla ölçülmesini vurgular.",
            originEN: "Highlights the bazaar artisan ethic where every hour holds tangible value.",
            exampleTR: "Planımızı hemen yapalım, vakit nakittir.",
            exampleEN: "Let us organize our plan right away; time is ready coin.",
            theme: .zaman,
            kind: .atasozu,
            moods: [.caution, .effort],
            relatedIDs: [3, 5]
        ),
        Saying(
            id: 9,
            slug: "gonul-almak",
            textTR: "Gönül almak",
            literalEN: "To win back the heart.",
            meaningTR: "Kırılmış bir kimseyi ince bir davranışla yeniden sevindirmek ve barışmak.",
            meaningEN: "To mend a hurt feeling through gentle kindness and thoughtful reconciliation.",
            originTR: "Anadolu irfanında kalp onarmanın her şeyden üstün tutulmasından gelir.",
            originEN: "Grounded in Anatolian ethics where healing a wounded heart is prized above all.",
            exampleTR: "Küçük bir çiçekle bile olsa gidip onun gönlünü aldı.",
            exampleEN: "Even with a modest flower, she went and won back his heart.",
            theme: .gonul,
            kind: .deyim,
            moods: [.gratitude, .friendship],
            relatedIDs: [6, 4]
        ),
        Saying(
            id: 10,
            slug: "su-akar-yolunu-bulur",
            textTR: "Su akar, yolunu bulur.",
            literalEN: "Water flows and finds its own channel.",
            meaningTR: "Olaylar sabırla izlendiğinde doğal akışında en doğru dengeye ulaşır.",
            meaningEN: "Given time, circumstances settle naturally into their rightful course.",
            originTR: "Dağ derelerinin kayaları aşarak vadiye kavuşmasından esinlenmiştir.",
            originEN: "Inspired by mountain streams patiently carving their way down to the valley.",
            exampleTR: "Endişelenme, elimizden geleni yaptık; su akar yolunu bulur.",
            exampleEN: "Do not worry, we did our best; water flows and finds its own channel.",
            theme: .doga,
            kind: .atasozu,
            moods: [.patience, .hardship],
            relatedIDs: [1, 7]
        ),
    ]

    private static func buildSayingsDatabase(at url: URL, sayings: [Saying]) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let rc = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let db = handle else {
            let msg = SQLiteHelpers.errorMessage(handle)
            if let handle { sqlite3_close_v2(handle) }
            throw DeyisCoreError.databaseOpenFailed(code: rc, message: msg)
        }
        defer { sqlite3_close_v2(db) }

        let ddl = """
            PRAGMA page_size = 4096;
            PRAGMA user_version = 1;

            CREATE TABLE meta (
                key TEXT PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            ) WITHOUT ROWID;

            CREATE TABLE sayings (
                id INTEGER PRIMARY KEY NOT NULL,
                slug TEXT UNIQUE NOT NULL,
                text_tr TEXT NOT NULL,
                literal_en TEXT NOT NULL,
                meaning_tr TEXT NOT NULL,
                meaning_en TEXT NOT NULL,
                origin_tr TEXT NOT NULL,
                origin_en TEXT NOT NULL,
                example_tr TEXT NOT NULL,
                example_en TEXT NOT NULL,
                theme TEXT NOT NULL,
                kind TEXT NOT NULL CHECK(kind IN ('atasozu', 'deyim')),
                moods TEXT NOT NULL,
                related_ids TEXT NOT NULL,
                search_blob TEXT NOT NULL
            );

            CREATE INDEX idx_sayings_theme ON sayings(theme);
            CREATE INDEX idx_sayings_kind ON sayings(kind);

            CREATE VIRTUAL TABLE sayings_fts USING fts5(
                search_blob,
                content='sayings',
                content_rowid='id',
                tokenize='unicode61 remove_diacritics 2'
            );

            INSERT INTO meta (key, value) VALUES ('schema_version', '1');
            """
        try SQLiteHelpers.executeSQL(db, sql: ddl)

        let insertSQL = """
            INSERT INTO sayings (
                id, slug, text_tr, literal_en, meaning_tr, meaning_en,
                origin_tr, origin_en, example_tr, example_en,
                theme, kind, moods, related_ids, search_blob
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15);
            """
        let stmt = try SQLiteHelpers.prepare(db, sql: insertSQL)
        defer { sqlite3_finalize(stmt) }

        for saying in sayings {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)

            let moodsCSV = saying.moods.map(\.rawValue).joined(separator: ",")
            let relatedCSV = saying.relatedIDs.map(String.init).joined(separator: ",")
            let rawBlob = [
                saying.textTR,
                saying.literalEN,
                saying.meaningTR,
                saying.meaningEN,
                saying.originTR,
                saying.originEN,
                saying.exampleTR,
                saying.exampleEN,
                saying.theme.titleTR,
                saying.theme.titleEN,
            ].joined(separator: " ")
            let searchBlob = TurkishNormalizer.normalize(rawBlob)

            try SQLiteHelpers.bindInt(stmt, index: 1, value: saying.id, db: db)
            try SQLiteHelpers.bindText(stmt, index: 2, value: saying.slug, db: db)
            try SQLiteHelpers.bindText(stmt, index: 3, value: saying.textTR, db: db)
            try SQLiteHelpers.bindText(stmt, index: 4, value: saying.literalEN, db: db)
            try SQLiteHelpers.bindText(stmt, index: 5, value: saying.meaningTR, db: db)
            try SQLiteHelpers.bindText(stmt, index: 6, value: saying.meaningEN, db: db)
            try SQLiteHelpers.bindText(stmt, index: 7, value: saying.originTR, db: db)
            try SQLiteHelpers.bindText(stmt, index: 8, value: saying.originEN, db: db)
            try SQLiteHelpers.bindText(stmt, index: 9, value: saying.exampleTR, db: db)
            try SQLiteHelpers.bindText(stmt, index: 10, value: saying.exampleEN, db: db)
            try SQLiteHelpers.bindText(stmt, index: 11, value: saying.theme.rawValue, db: db)
            try SQLiteHelpers.bindText(stmt, index: 12, value: saying.kind.rawValue, db: db)
            try SQLiteHelpers.bindText(stmt, index: 13, value: moodsCSV, db: db)
            try SQLiteHelpers.bindText(stmt, index: 14, value: relatedCSV, db: db)
            try SQLiteHelpers.bindText(stmt, index: 15, value: searchBlob, db: db)

            let stepRC = sqlite3_step(stmt)
            guard stepRC == SQLITE_DONE else {
                throw DeyisCoreError.statementExecutionFailed(code: stepRC, message: SQLiteHelpers.errorMessage(db))
            }
        }

        try SQLiteHelpers.executeSQL(db, sql: "INSERT INTO sayings_fts(sayings_fts) VALUES('rebuild');")
        try SQLiteHelpers.executeSQL(db, sql: "VACUUM;")
    }
}
