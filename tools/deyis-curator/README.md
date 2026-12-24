# Deyiş Curator (`tools/deyis-curator/`)

A **zero-dependency** Python 3 standard-library toolkit for discovering online Turkish proverb collections & historical PDFs, scraping verified websites/APIs, extracting PDF text, deduplicating with exact Turkish diacritic folding + fuzzy matching, validating against `contracts/saying_schema_v1.json`, and merging new sayings into `data/sayings.json` (and rebuilding `sayings.sqlite`).

> **Zero mandatory `pip install`s.** Uses only Python 3 standard library (`urllib`, `html.parser`, `json`, `re`, `zlib`, `difflib`, `argparse`, `pathlib`, `subprocess`). Optional `pdftotext` or `pypdf` are automatically used for complex PDFs when installed, with a built-in pure-stdlib `/FlateDecode` + `BT...ET` text stream extractor fallback.

---

## Architecture

| Module | Responsibility |
| :--- | :--- |
| `sources.json` | Curated registry of verified online Turkish proverb sources, APIs, licenses, and historical Archive.org / Wikimedia Commons PDF collections. |
| `normalizer.py` | Exact Turkish diacritic folding (`İ/I/ı → i`, `ç → c`, `ğ → g`, `ö → o`, `ş → s`, `ü → u`, `Â/â → a`, `Î/î → i`, `Û/û → u`) matching `contracts/golden_vectors.json`, deterministic ASCII slugging, and `difflib` fuzzy matching. |
| `scrapers.py` | Polite rate-limited HTTP client (descriptive `User-Agent`, exponential retry on HTTP 429/5xx, injectable `fetcher` for offline tests) + adapters for `WikiquoteEnScraper`, `WikiquoteTrScraper`, `WiktionaryTrScraper`, `TdkScraper`, `GenericHtmlScraper`, and `OnlinePdfDiscoverer`. |
| `pdf_extractor.py` | Extracts text from local PDFs, remote PDF URLs, or Internet Archive item IDs (`pdftotext` → `pypdf` → pure-stdlib `/FlateDecode` + `BT/ET` fallback) and parses proverb/meaning candidate pairs. |
| `merger.py` | Exact + fuzzy (`>= 0.85`) deduplication against `data/sayings.json`, theme/kind/mood auto-classification, safe schema-v1 enrichment with additive provenance (`source_name`, `source_url`, `license`), full schema validation, and `--rebuild-db` integration. |
| `cli.py` / `deyis-curator` | Scriptable and interactive CLI entrypoint. |

---

## Quick Start & Commands

Run either via `./tools/deyis-curator/deyis-curator` or `python3 tools/deyis-curator/cli.py`.

### 1. List Curated Online Sources & Historical PDF Archives
```bash
./tools/deyis-curator/deyis-curator sources
./tools/deyis-curator/deyis-curator sources --json
```

### 2. Discover Turkish Proverb PDFs Online (Internet Archive + Wikimedia Commons)
```bash
./tools/deyis-curator/deyis-curator discover-pdfs --query "Turkish proverbs" --limit 10
./tools/deyis-curator/deyis-curator discover-pdfs --query "atasözleri" --limit 6 --json
```

### 3. Scrape Websites & APIs into Candidate JSON
```bash
# English Wikiquote (bilingual Turkish + literal + figurative English)
./tools/deyis-curator/deyis-curator scrape --source wikiquote-en --limit 50 --out candidates.json

# Turkish Wikiquote (Vikisöz)
./tools/deyis-curator/deyis-curator scrape --source wikiquote-tr --limit 50 --out tr_candidates.json

# Turkish Wiktionary (Vikisözlük) proverbs or idioms
./tools/deyis-curator/deyis-curator scrape --source wiktionary-tr --kind atasozu --limit 25 --out wikt_proverbs.json
./tools/deyis-curator/deyis-curator scrape --source wiktionary-tr --kind deyim --limit 25 --out wikt_idioms.json

# TDK Atasözleri ve Deyimler Sözlüğü lookup by keyword
./tools/deyis-curator/deyis-curator scrape --source tdk --query sabır --limit 20 --out tdk_sabir.json

# Any arbitrary webpage containing <dt>/<dd>, <table>, <li>, or "Saying — Meaning" pairs
./tools/deyis-curator/deyis-curator scrape --source url --url https://example.org/turkish-proverbs.html --out web_candidates.json
```

### 4. Extract Proverbs from Local PDFs, Remote PDF URLs, or Archive.org IDs
```bash
# Local PDF file
./tools/deyis-curator/deyis-curator extract-pdf --input ./turkish_proverbs.pdf --out pdf_candidates.json

# Remote PDF URL
./tools/deyis-curator/deyis-curator extract-pdf --input https://example.org/proverbs.pdf --out pdf_candidates.json

# Internet Archive historical public-domain collection (1880)
./tools/deyis-curator/deyis-curator extract-pdf --input turkishproverbs00unkngoog --out archive_1880.json

# Force pure-stdlib PDF parser (no external pdftotext/pypdf)
./tools/deyis-curator/deyis-curator extract-pdf --input ./turkish_proverbs.pdf --no-external --out pdf_candidates.json
```

### 5. Diff Candidates Against Existing Corpus (Exact + Fuzzy Deduplication)
```bash
./tools/deyis-curator/deyis-curator diff --candidates candidates.json --corpus data/sayings.json
./tools/deyis-curator/deyis-curator diff --candidates candidates.json --corpus data/sayings.json --threshold 0.85 --json
```

### 6. Review & Merge New Sayings into `data/sayings.json` (+ Rebuild SQLite DB)
```bash
# Interactive review (accept, edit, skip, or quit per candidate)
./tools/deyis-curator/deyis-curator add --candidates candidates.json --corpus data/sayings.json --interactive --rebuild-db

# Batch auto-accept all strictly new sayings
./tools/deyis-curator/deyis-curator add --candidates candidates.json --corpus data/sayings.json --auto-accept --rebuild-db
```

### 7. Manually Add a Single Saying
```bash
./tools/deyis-curator/deyis-curator add-manual --corpus data/sayings.json --rebuild-db
```

---

## Running the Offline Digital Twin Test Suite

All tests run 100% offline using deterministic local fixtures and a generated real `/FlateDecode` PDF:

```bash
python3 -m unittest discover -s tests/curator -v
```
