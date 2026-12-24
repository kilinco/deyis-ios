#!/usr/bin/env python3
"""Compile curated Turkish sayings JSON into a compact, deterministic SQLite3 FTS5 database."""

from __future__ import annotations

import argparse
import json
import os
import re
import sqlite3
import sys
import unicodedata
from collections import Counter
from pathlib import Path
from typing import Any

# Explicit Turkish diacritic folding map per docs/specs/ARCHITECTURE.md Section 4.
# Applied BEFORE generic lowercasing so Turkish 'I' and 'İ' both fold to ASCII 'i'.
_TURKISH_CHAR_MAP = str.maketrans(
    {
        "İ": "i",
        "I": "i",
        "ı": "i",
        "î": "i",
        "Î": "i",
        "Ç": "c",
        "ç": "c",
        "Ğ": "g",
        "ğ": "g",
        "Ö": "o",
        "ö": "o",
        "Ş": "s",
        "ş": "s",
        "Ü": "u",
        "ü": "u",
        "Â": "a",
        "â": "a",
        "Û": "u",
        "û": "u",
    }
)

_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")

SCHEMA_SQL = """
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
"""


def fold_turkish(text: str) -> str:
    """Fold Turkish diacritics and normalize to ASCII lowercase whitespace-separated tokens."""
    if not text:
        return ""
    normalized = unicodedata.normalize("NFC", text)
    mapped = normalized.translate(_TURKISH_CHAR_MAP).lower()
    return _NON_ALNUM_RE.sub(" ", mapped).strip()


def build_search_blob(saying: dict[str, Any]) -> str:
    """Construct the bilingual Turkish-folded FTS5 search blob for a saying."""
    parts = [
        fold_turkish(saying["text_tr"]),
        fold_turkish(saying["literal_en"]),
        fold_turkish(saying["meaning_tr"]),
        fold_turkish(saying["meaning_en"]),
        fold_turkish(saying["theme"]),
        fold_turkish(saying["kind"]),
        " ".join(fold_turkish(mood) for mood in saying["moods"]),
    ]
    return " ".join(part for part in parts if part)


def compile_database(input_path: Path, output_path: Path) -> dict[str, Any]:
    """Compile input JSON corpus into a deterministic, vacuumed SQLite3 FTS5 database."""
    raw = json.loads(input_path.read_text(encoding="utf-8"))
    schema_version = raw.get("schema_version")
    if schema_version != 1:
        raise ValueError(f"Unsupported schema_version: {schema_version!r} (expected 1)")

    sayings = raw.get("sayings")
    if not isinstance(sayings, list) or not sayings:
        raise ValueError("Input JSON must contain a non-empty 'sayings' array")

    # Sort deterministically by integer ID.
    ordered_sayings = sorted(sayings, key=lambda item: int(item["id"]))

    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = output_path.with_name(output_path.name + ".tmp")
    for candidate in (tmp_path, Path(f"{tmp_path}-wal"), Path(f"{tmp_path}-shm")):
        if candidate.exists():
            candidate.unlink()

    conn = sqlite3.connect(str(tmp_path))
    try:
        conn.execute("PRAGMA page_size = 4096;")
        conn.execute("PRAGMA journal_mode = DELETE;")
        conn.execute("PRAGMA synchronous = FULL;")
        conn.execute("PRAGMA user_version = 1;")
        conn.executescript(SCHEMA_SQL)

        meta_rows = [
            ("built_by", "build_db.py"),
            ("saying_count", str(len(ordered_sayings))),
            ("schema_version", str(schema_version)),
        ]
        conn.executemany("INSERT INTO meta(key, value) VALUES (?, ?);", meta_rows)

        saying_rows = []
        for s in ordered_sayings:
            moods_csv = ",".join(str(m) for m in s["moods"])
            related_csv = ",".join(str(int(rid)) for rid in s["related_ids"])
            search_blob = build_search_blob(s)
            saying_rows.append(
                (
                    int(s["id"]),
                    s["slug"],
                    s["text_tr"],
                    s["literal_en"],
                    s["meaning_tr"],
                    s["meaning_en"],
                    s["origin_tr"],
                    s["origin_en"],
                    s["example_tr"],
                    s["example_en"],
                    s["theme"],
                    s["kind"],
                    moods_csv,
                    related_csv,
                    search_blob,
                )
            )

        conn.executemany(
            """
            INSERT INTO sayings(
                id, slug, text_tr, literal_en, meaning_tr, meaning_en,
                origin_tr, origin_en, example_tr, example_en,
                theme, kind, moods, related_ids, search_blob
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            saying_rows,
        )

        # Populate and merge FTS5 inverted index segments for minimal size and latency.
        conn.execute("INSERT INTO sayings_fts(sayings_fts) VALUES('rebuild');")
        conn.execute("INSERT INTO sayings_fts(sayings_fts) VALUES('optimize');")
        conn.execute("ANALYZE;")
        conn.commit()

        # VACUUM must run outside an open transaction.
        conn.isolation_level = None
        conn.execute("VACUUM;")
    finally:
        conn.close()

    os.replace(tmp_path, output_path)
    for leftover in (Path(f"{output_path}-wal"), Path(f"{output_path}-shm")):
        if leftover.exists():
            leftover.unlink()

    size_bytes = output_path.stat().st_size
    theme_counts = Counter(s["theme"] for s in ordered_sayings)
    kind_counts = Counter(s["kind"] for s in ordered_sayings)
    return {
        "count": len(ordered_sayings),
        "size_bytes": size_bytes,
        "themes": dict(sorted(theme_counts.items())),
        "kinds": dict(sorted(kind_counts.items())),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Compile curated Turkish sayings JSON into sayings.sqlite."
    )
    parser.add_argument(
        "--input",
        type=Path,
        default=Path("data/sayings.json"),
        help="Path to sayings.json corpus",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("Sources/DeyisCore/Resources/sayings.sqlite"),
        help="Output path for compiled SQLite database",
    )
    args = parser.parse_args(argv)

    summary = compile_database(args.input, args.output)
    print(
        f"Built {args.output} ({summary['size_bytes']:,} bytes, "
        f"{summary['count']} sayings)"
    )
    print(f"Kinds:  {summary['kinds']}")
    print(f"Themes: {summary['themes']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
