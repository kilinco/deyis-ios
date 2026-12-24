# Deyiş — Technical Architecture & Product Specification

## 1. Product Vision

**Deyiş** (*"oral saying / poetic expression"*) brings centuries of Anatolian folk wisdom (*Atasözleri* & *Deyimler*) into a tactile, jewel-like native iOS app that launches instantaneously, works 100% offline, and weighs under ~2 MB total.

Every saying is presented with:
- **Turkish Original** (*Atasözü / Deyim*) in editorial serif typography
- **Literal Word-for-Word Translation** (revealing the vivid imagery behind Turkish idioms)
- **Turkish Explanation** (*Anlamı*) — clear, idiomatic Turkish explanation
- **English Explanation** — clear figurative meaning for English readers & learners
- **Cultural Origin & Context** (*Kökeni & Bağlamı*) — brief bilingual note on imagery/background
- **Usage Example** (*Örnek Kullanım*) — realistic Turkish sentence + English translation
- **Theme & Mood Tags** — curated into 8 classical themes & practical everyday moods
- **Related Sayings** — instant cross-linked graph exploration

## 2. Creative Visual Design System ("Anatolian Manuscript × İznik Ceramic")

Zero raster images. Zero custom font files. Zero external UI packages.

### Palette (Adaptive Light "Warm Parchment" & Dark "Ottoman Indigo Night")
| Token | Light Mode | Dark Mode | Role |
| :--- | :--- | :--- | :--- |
| `parchment` | `#F7F1E3` | `#12151E` | Primary canvas background |
| `cardSurface` | `#FFFDF7` | `#1B2030` | Elevated saying cards |
| `inkPrimary` | `#1C1917` | `#F4EFE4` | Primary serif sayings & headings |
| `inkSecondary` | `#575049` | `#B2ABA0` | Explanations & subtitles |
| `iznikTurquoise` | `#0D7C7A` | `#2FB3B0` | Primary accent, patience/wisdom motifs |
| `pomegranate` | `#B9322C` | `#E05A52` | Warm highlights, heart/courage motifs |
| `saffronGold` | `#C4841D` | `#E6AE4C` | Medallion ornaments, daily star badge |
| `ottomanLapis` | `#1E3A6E` | `#5C85D6` | Time/fate & deep accent motifs |
| `terracotta` | `#B8532F` | `#DF7A56` | Labor/nature warm motifs |
| `oliveLeaf` | `#4A6B41` | `#7DA671` | Nature/growth motifs |

### Procedural Vector Craftsmanship (`Sources/DeyisUI/Motifs/`)
- **`SeljukStarPattern`**: Procedural 8-pointed Seljuk star (*Selçuklu Yıldızı*) geometric lattice drawn on SwiftUI `Canvas` at subtle opacity (3–5%).
- **`IznikMedallion`**: Theme-specific procedural rosette/kilim medallion drawn with native SwiftUI `Path` (8 distinct geometric motifs for the 8 themes).
- **`AnatolianDivider`**: Minimal calligraphic hairline ornament between Literal and Figurative sections.

### Core Creative Experiences
1. **Keşfet (Discover / Today)**:
   - **Günün Sözü (Daily Wisdom Card)**: Deterministic date-seeded daily saying with an interactive **3D flip / "Veil Reveal"** toggle contrasting the *vivid literal translation* on the front with the *deep bilingual explanation* on the back.
   - **Mood / Situation Pills** (*"Sabır Arıyorum / Need Patience"*, *"Yeni Başlangıç / Fresh Start"*, *"Dost Seçimi / True Friends"*, *"Zor Günler / Hard Times"*, *"Sözün Gücü / Wise Words"*, *"Emek & Azim / Effort"*).
   - **Söz Çarkı (Wisdom Deck)**: Tactile swipeable card stack with spring physics and instant "Karıştır / Shuffle" draw.
2. **Ara (Instant Bilingual Search)**:
   - Live as-you-type FTS5 search (< 3 ms) supporting both Turkish (diacritic-insensitive: `agac` finds `Ağaç`, `goz` finds `Göz`, `isik` finds `Işık`) and English keywords (`patience`, `lake`, `tree`, `friend`).
   - Filterable by all 8 themes + saying kind (*Atasözü* vs. *Deyim*).
3. **Söz Detayı & Kartpostal (Detail + Shareable Postcard)**:
   - Complete bilingual breakdown, literal vs. figurative card, cultural origin, usage example, clickable related sayings, bookmark toggle.
   - **Postcard Studio**: Uses native SwiftUI `ImageRenderer` to render a crisp 1080×1350 framed İznik parchment postcard for native iOS Share Sheet export.
4. **Anlam Avı (Meaning Hunt Micro-Quiz)**:
   - Zero-bloat 3-choice meaning match game powered by deterministic/random SQLite distractor selection, tracking current streak, best streak, and total mastered sayings in `user_state.sqlite`.
5. **Defterim (My Notebook)**:
   - Saved bookmarks and recently explored sayings stored persistently in `user_state.sqlite`.

## 3. Datastore Architecture (Two-DB Split)

### 3.1 Immutable Content Database (`sayings.sqlite`)
Compiled offline by `scripts/build_db.py` from `data/sayings.json`, vacuumed (`PRAGMA page_size = 4096; VACUUM;`), bundled read-only inside `DeyisCore`.

```sql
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
    moods TEXT NOT NULL,          -- comma-separated canonical mood tags
    related_ids TEXT NOT NULL,    -- comma-separated integer saying IDs
    search_blob TEXT NOT NULL     -- Turkish-folded + English normalized search text
);

CREATE INDEX idx_sayings_theme ON sayings(theme);
CREATE INDEX idx_sayings_kind ON sayings(kind);

CREATE VIRTUAL TABLE sayings_fts USING fts5(
    search_blob,
    content='sayings',
    content_rowid='id',
    tokenize='unicode61 remove_diacritics 2'
);
```

### 3.2 Writable User State Database (`user_state.sqlite`)
Opened with `PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;`.

```sql
PRAGMA user_version = 1;

CREATE TABLE bookmarks (
    saying_id INTEGER PRIMARY KEY NOT NULL,
    created_at INTEGER NOT NULL
) WITHOUT ROWID;

CREATE TABLE reading_history (
    saying_id INTEGER PRIMARY KEY NOT NULL,
    last_viewed_at INTEGER NOT NULL,
    view_count INTEGER NOT NULL DEFAULT 1
) WITHOUT ROWID;

CREATE TABLE quiz_stats (
    id INTEGER PRIMARY KEY CHECK(id = 1),
    current_streak INTEGER NOT NULL DEFAULT 0,
    best_streak INTEGER NOT NULL DEFAULT 0,
    total_answered INTEGER NOT NULL DEFAULT 0,
    total_correct INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0
);
```

## 4. Turkish Diacritic Folding Specification

Used identically in `scripts/build_db.py` (Python) and `TurkishNormalizer.swift` (Swift), validated against `contracts/golden_vectors.json`:
1. Map Turkish special letters explicitly BEFORE generic lowercasing (critical because Unicode `I` lowercases to `i` in English locales, whereas Turkish `I` is dotless `ı` and `İ` is dotted `i` — folding both to ASCII `i` guarantees `isik` matches `Işık` AND `istanbul` matches `İstanbul`):
   - `İ`, `I`, `ı`, `î`, `Î` → `i`
   - `Ç`, `ç` → `c`
   - `Ğ`, `ğ` → `g`
   - `Ö`, `ö` → `o`
   - `Ş`, `ş` → `s`
   - `Ü`, `ü` → `u`
   - `Â`, `â` → `a`
   - `Û`, `û` → `u`
2. Lowercase remaining ASCII characters.
3. Replace any non-alphanumeric character (`[^a-z0-9]`) with a single space, trim leading/trailing spaces, and collapse consecutive spaces.

## 5. Performance, Size & Observability Budgets

- **Bundled DB size**: `<= 262,144` bytes (256 KB) for `>= 120` curated bilingual sayings.
- **Query latency SLO**: 99.9% of local SQLite operations complete in `<= 0.005s` (5 ms).
- **Telemetry**: Zero-dependency `DeyisTelemetry` records bounded-label counters (`deyis_db_queries_total`) and explicit-bucket histograms (`deyis_db_query_duration_seconds`) using `ContinuousClock` monotonic timestamps, plus structured JSON logs with automatic query/PII redaction.
