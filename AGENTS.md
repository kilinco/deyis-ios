# Deyiş — Software Factory Constitution (`AGENTS.md`)

**Deyiş** is an ultra-small, ultra-fast, offline-first native iOS application (Swift 6 + SwiftUI + C SQLite3 FTS5) serving classical Turkish sayings (*Atasözleri* & *Deyimler*) with rich bilingual (Turkish + English) explanations, literal-vs-figurative breakdowns, cultural origins, and usage examples.

## Non-Negotiable Engineering Invariants

1. **Zero Third-Party Dependencies:**
   - `Package.swift` MUST have `dependencies: []`.
   - Use only Apple system frameworks (`Foundation`, `SwiftUI`, `SQLite3`, `OSLog`).
   - Zero bundled raster images or custom font files; all Anatolian motifs (Seljuk geometric star tessellations, İznik medallions) are procedural SwiftUI `Shape` / `Canvas` vectors, and typography uses native Apple **New York** (`.serif`) and **SF Pro**.
2. **Strict Size & Speed Budgets (Hard CI Gates):**
   - Pre-compiled bundled SQLite database (`Sources/DeyisCore/Resources/sayings.sqlite`) MUST be **<= 256 KB** (`262144` bytes), vacuumed, `page_size = 4096`, containing **>= 120** authentic curated Turkish sayings with full FTS5 index.
   - Cold read-only DB open + daily saying lookup: **p99 <= 5 ms**.
   - FTS5 diacritic-insensitive search across all sayings: **p99 <= 3 ms**.
   - Random / mood-filtered draw: **p99 <= 2 ms**.
   - Bookmark toggle + read-back: **p99 <= 3 ms**.
3. **Two-Database Local Storage Split:**
   - `sayings.sqlite`: Immutable, pre-built, read-only (`SQLITE_OPEN_READONLY`), bundled in app resources. Zero first-launch seeding or migration overhead.
   - `user_state.sqlite`: Writable SQLite DB (`PRAGMA journal_mode=WAL`, `PRAGMA synchronous=NORMAL`, `PRAGMA user_version`) storing bookmarks, reading history, and quiz progress.
4. **Turkish Diacritic Folding Contract:**
   - All search indexing and query normalization MUST conform verbatim to `contracts/golden_vectors.json` (`İ/I/ı → i`, `ç → c`, `ğ → g`, `ö → o`, `ş → s`, `ü → u`, ASCII lowercase, punctuation collapsed to whitespace).
5. **Backward & Forward Compatibility:**
   - Schema changes to `contracts/saying_schema_v1.json` or `sayings.sqlite` MUST be additive-only within v1.
   - JSON/DTO decoders and SQLite readers MUST tolerate unknown extra fields and default missing optional fields safely.
6. **SRE Observability & Zero-PII Discipline:**
   - Every datastore operation MUST record monotonic-clock duration (`deyis_db_query_duration_seconds`, histogram with explicit `0.001, 0.002, 0.005, 0.01, 0.025, 0.05, 0.1` buckets) and count (`deyis_db_queries_total`) in `defer` across BOTH success and error paths.
   - Strict label allowlist: ONLY `operation` (closed enum) and `outcome` (`ok` | `error` | `not_found`). NEVER put raw search query text, saying IDs, user IDs, or free-form error messages in metric labels.
   - Structured JSON logs via `DeyisLogger` MUST scrub query text and PII; raw `print()` is banned in production sources.
7. **Software Factory Isolation & Verification:**
   - No builder edits `main` directly; every Work Order runs in a dedicated `git worktree` on `feat/<issue>-<slug>`.
   - Follow TDD (`test-driven-development`) and `verification-before-completion`: never claim green without fresh observed command output.
   - Every PR requires independent holdout verification, passing GitHub Actions CI, and 7-axis Steward diff audit before squash-merge.

## Build & Verification Commands

All commands run with `DEVELOPER_DIR=/Library/Developer/CommandLineTools` on macOS CommandLineTools (or full Xcode on CI):

```bash
make build-db             # Compile and vacuum Sources/DeyisCore/Resources/sayings.sqlite
make verify-size          # Enforce <= 256 KB DB budget and >= 120 sayings
make build                # swift build
make test                 # swift test
make verify-observability # Static telemetry & SLO parity audit
make verify-holdouts      # Independent holdout scenario suite
make ci                   # Full local CI gate
```
