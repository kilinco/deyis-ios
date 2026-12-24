#!/usr/bin/env python3
"""Verify sayings.json corpus and compiled sayings.sqlite against Deyis v1 contracts."""

from __future__ import annotations

import argparse
import json
import re
import sqlite3
import sys
from collections import Counter
from pathlib import Path
from typing import Any

# Allow importing fold_turkish directly from sibling build_db.py without external packages.
SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from build_db import fold_turkish  # noqa: E402


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def validate_against_schema(corpus: Any, schema: dict[str, Any]) -> list[str]:
    """Validate corpus JSON against contracts/saying_schema_v1.json using stdlib only."""
    errors: list[str] = []

    if not isinstance(corpus, dict):
        return ["Corpus root must be a JSON object"]

    for req_key in schema.get("required", []):
        if req_key not in corpus:
            errors.append(f"Missing required root property: {req_key}")

    props = schema.get("properties", {})
    version_schema = props.get("schema_version", {})
    if "schema_version" in corpus:
        if not _is_int(corpus["schema_version"]):
            errors.append("schema_version must be an integer")
        elif "const" in version_schema and corpus["schema_version"] != version_schema["const"]:
            errors.append(
                f"schema_version={corpus['schema_version']} != {version_schema['const']}"
            )

    sayings_schema = props.get("sayings", {})
    sayings = corpus.get("sayings")
    if not isinstance(sayings, list):
        errors.append("'sayings' must be an array")
        return errors

    min_items = sayings_schema.get("minItems", 0)
    if len(sayings) < min_items:
        errors.append(f"sayings count {len(sayings)} < minItems {min_items}")

    item_schema = sayings_schema.get("items", {})
    item_required = item_schema.get("required", [])
    item_props = item_schema.get("properties", {})

    for idx, item in enumerate(sayings):
        label = f"sayings[{idx}]"
        if not isinstance(item, dict):
            errors.append(f"{label} must be an object")
            continue

        item_id = item.get("id", f"idx={idx}")
        label = f"saying(id={item_id})"

        for key in item_required:
            if key not in item:
                errors.append(f"{label}: missing required field '{key}'")

        for field, spec in item_props.items():
            if field not in item:
                continue
            val = item[field]
            expected_type = spec.get("type")

            if expected_type == "integer":
                if not _is_int(val):
                    errors.append(f"{label}.{field}: expected integer, got {type(val).__name__}")
                    continue
                if "minimum" in spec and val < spec["minimum"]:
                    errors.append(f"{label}.{field}: {val} < minimum {spec['minimum']}")

            elif expected_type == "string":
                if not isinstance(val, str):
                    errors.append(f"{label}.{field}: expected string, got {type(val).__name__}")
                    continue
                if "minLength" in spec and len(val) < spec["minLength"]:
                    errors.append(
                        f"{label}.{field}: length {len(val)} < minLength {spec['minLength']}"
                    )
                if "maxLength" in spec and len(val) > spec["maxLength"]:
                    errors.append(
                        f"{label}.{field}: length {len(val)} > maxLength {spec['maxLength']}"
                    )
                if "pattern" in spec and not re.match(spec["pattern"], val):
                    errors.append(
                        f"{label}.{field}: {val!r} does not match pattern {spec['pattern']!r}"
                    )
                if "enum" in spec and val not in spec["enum"]:
                    errors.append(f"{label}.{field}: {val!r} not in {spec['enum']}")

            elif expected_type == "array":
                if not isinstance(val, list):
                    errors.append(f"{label}.{field}: expected array, got {type(val).__name__}")
                    continue
                if "minItems" in spec and len(val) < spec["minItems"]:
                    errors.append(
                        f"{label}.{field}: length {len(val)} < minItems {spec['minItems']}"
                    )
                if "maxItems" in spec and len(val) > spec["maxItems"]:
                    errors.append(
                        f"{label}.{field}: length {len(val)} > maxItems {spec['maxItems']}"
                    )
                sub = spec.get("items", {})
                sub_type = sub.get("type")
                for sub_idx, elem in enumerate(val):
                    if sub_type == "string":
                        if not isinstance(elem, str):
                            errors.append(f"{label}.{field}[{sub_idx}]: expected string")
                        elif "enum" in sub and elem not in sub["enum"]:
                            errors.append(
                                f"{label}.{field}[{sub_idx}]: {elem!r} not in {sub['enum']}"
                            )
                    elif sub_type == "integer":
                        if not _is_int(elem):
                            errors.append(f"{label}.{field}[{sub_idx}]: expected integer")
                        elif "minimum" in sub and elem < sub["minimum"]:
                            errors.append(
                                f"{label}.{field}[{sub_idx}]: {elem} < minimum {sub['minimum']}"
                            )

    return errors


def validate_referential_integrity(sayings: list[dict[str, Any]]) -> list[str]:
    """Validate unique IDs/slugs/text_tr, valid non-self related_ids, and deduplicated lists."""
    errors: list[str] = []
    seen_ids: set[int] = set()
    seen_slugs: set[str] = set()
    seen_texts: set[str] = set()

    for s in sayings:
        sid = s["id"]
        slug = s["slug"]
        text_tr = s["text_tr"].strip()
        if sid in seen_ids:
            errors.append(f"Duplicate saying id: {sid}")
        seen_ids.add(sid)

        if slug in seen_slugs:
            errors.append(f"Duplicate saying slug: {slug}")
        seen_slugs.add(slug)

        if text_tr in seen_texts:
            errors.append(f"Duplicate text_tr: {text_tr!r}")
        seen_texts.add(text_tr)

    for s in sayings:
        sid = s["id"]
        moods = s["moods"]
        if len(moods) != len(set(moods)):
            errors.append(f"saying(id={sid}): duplicate entries in moods {moods}")

        rel = s["related_ids"]
        if len(rel) != len(set(rel)):
            errors.append(f"saying(id={sid}): duplicate entries in related_ids {rel}")
        for rid in rel:
            if rid == sid:
                errors.append(f"saying(id={sid}): self-referencing related_id {rid}")
            elif rid not in seen_ids:
                errors.append(f"saying(id={sid}): related_id {rid} does not exist")

    return errors


def validate_normalization_vectors(vectors: dict[str, Any]) -> list[str]:
    """Verify Turkish diacritic folding against contracts/golden_vectors.json."""
    errors: list[str] = []
    for idx, vec in enumerate(vectors.get("turkish_normalization_vectors", [])):
        actual = fold_turkish(vec["input"])
        expected = vec["expected"]
        if actual != expected:
            errors.append(
                f"turkish_normalization_vectors[{idx}]: "
                f"fold_turkish({vec['input']!r}) == {actual!r}, expected {expected!r}"
            )
    return errors


def validate_sqlite_database(
    db_path: Path,
    sayings: list[dict[str, Any]],
    vectors: dict[str, Any],
) -> tuple[list[str], dict[str, Any]]:
    """Validate SQLite integrity, schema, budgets, metadata, and FTS5 golden queries."""
    errors: list[str] = []
    stats: dict[str, Any] = {}

    if not db_path.exists():
        return [f"SQLite database not found: {db_path}"], stats

    size_bytes = db_path.stat().st_size
    budgets = vectors.get("budgets", {})
    max_bytes = int(budgets.get("max_sqlite_bytes", 262144))
    min_count = int(budgets.get("min_sayings_count", 120))
    stats["size_bytes"] = size_bytes
    stats["max_bytes"] = max_bytes

    if size_bytes > max_bytes:
        errors.append(
            f"SQLite size {size_bytes:,} bytes exceeds budget of {max_bytes:,} bytes"
        )

    uri = f"file:{db_path.resolve()}?mode=ro"
    conn = sqlite3.connect(uri, uri=True)
    try:
        integrity = conn.execute("PRAGMA integrity_check;").fetchall()
        if integrity != [("ok",)]:
            errors.append(f"PRAGMA integrity_check failed: {integrity!r}")

        user_version = conn.execute("PRAGMA user_version;").fetchone()[0]
        if user_version != 1:
            errors.append(f"PRAGMA user_version={user_version}, expected 1")

        page_size = conn.execute("PRAGMA page_size;").fetchone()[0]
        if page_size != 4096:
            errors.append(f"PRAGMA page_size={page_size}, expected 4096")

        # Validate meta table contents.
        meta = dict(conn.execute("SELECT key, value FROM meta;").fetchall())
        expected_meta = {
            "schema_version": "1",
            "saying_count": str(len(sayings)),
            "built_by": "build_db.py",
        }
        for key, expected_val in expected_meta.items():
            if meta.get(key) != expected_val:
                errors.append(
                    f"meta[{key!r}] == {meta.get(key)!r}, expected {expected_val!r}"
                )

        # Validate required indexes exist.
        indexes = {
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='index';"
            ).fetchall()
        }
        for required_idx in ("idx_sayings_theme", "idx_sayings_kind"):
            if required_idx not in indexes:
                errors.append(f"Missing required index: {required_idx}")

        # Validate row counts.
        sayings_count = conn.execute("SELECT COUNT(*) FROM sayings;").fetchone()[0]
        fts_count = conn.execute("SELECT COUNT(*) FROM sayings_fts;").fetchone()[0]
        stats["sayings_count"] = sayings_count
        stats["fts_count"] = fts_count

        if sayings_count != len(sayings):
            errors.append(
                f"sayings table count ({sayings_count}) != JSON count ({len(sayings)})"
            )
        if sayings_count < min_count:
            errors.append(
                f"sayings table count ({sayings_count}) < minimum ({min_count})"
            )
        if fts_count != sayings_count:
            errors.append(
                f"sayings_fts count ({fts_count}) != sayings count ({sayings_count})"
            )

        # Validate required classic sayings & FTS5 queries from golden_vectors.json.
        for req in vectors.get("required_classic_sayings", []):
            slug = req["slug"]
            expected_theme = req["expected_theme"]
            row = conn.execute(
                "SELECT id, theme, text_tr FROM sayings WHERE slug = ?;", (slug,)
            ).fetchone()
            if row is None:
                errors.append(f"Required classic saying missing from DB: {slug}")
                continue
            if row[1] != expected_theme:
                errors.append(
                    f"Required saying {slug!r} has theme {row[1]!r}, expected {expected_theme!r}"
                )

            for query in req.get("search_queries", []):
                folded = fold_turkish(query)
                tokens = folded.split()
                if not tokens:
                    errors.append(f"Empty folded query for {slug!r}: {query!r}")
                    continue

                exact_fts = " ".join(tokens)
                prefix_fts = " ".join(f"{tok}*" for tok in tokens)

                for mode, fts_expr in (("exact", exact_fts), ("prefix", prefix_fts)):
                    matches = {
                        r[0]
                        for r in conn.execute(
                            """
                            SELECT s.slug
                            FROM sayings_fts f
                            JOIN sayings s ON s.id = f.rowid
                            WHERE sayings_fts MATCH ?;
                            """,
                            (fts_expr,),
                        ).fetchall()
                    }
                    if slug not in matches:
                        errors.append(
                            f"FTS5 {mode} search for {query!r} (MATCH {fts_expr!r}) "
                            f"did not return required saying {slug!r}"
                        )
    finally:
        conn.close()

    return errors, stats


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Validate sayings.json and sayings.sqlite against Deyis contracts."
    )
    parser.add_argument("--input", type=Path, default=Path("data/sayings.json"))
    parser.add_argument(
        "--db", type=Path, default=Path("Sources/DeyisCore/Resources/sayings.sqlite")
    )
    parser.add_argument(
        "--schema", type=Path, default=Path("contracts/saying_schema_v1.json")
    )
    parser.add_argument(
        "--vectors", type=Path, default=Path("contracts/golden_vectors.json")
    )
    args = parser.parse_args(argv)

    corpus = json.loads(args.input.read_text(encoding="utf-8"))
    schema = json.loads(args.schema.read_text(encoding="utf-8"))
    vectors = json.loads(args.vectors.read_text(encoding="utf-8"))

    all_errors: list[str] = []
    all_errors.extend(validate_against_schema(corpus, schema))

    sayings = corpus.get("sayings", []) if isinstance(corpus, dict) else []
    if isinstance(sayings, list) and not all_errors:
        all_errors.extend(validate_referential_integrity(sayings))

    all_errors.extend(validate_normalization_vectors(vectors))
    db_errors, stats = validate_sqlite_database(args.db, sayings, vectors)
    all_errors.extend(db_errors)

    if all_errors:
        print(f"VERIFICATION FAILED ({len(all_errors)} error(s)):", file=sys.stderr)
        for err in all_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    theme_counts = dict(sorted(Counter(s["theme"] for s in sayings).items()))
    kind_counts = dict(sorted(Counter(s["kind"] for s in sayings).items()))
    pct = (stats["size_bytes"] / stats["max_bytes"]) * 100.0
    print(
        f"VERIFICATION PASSED: {stats['sayings_count']} sayings, "
        f"FTS5={stats['fts_count']}, "
        f"DB={stats['size_bytes']:,} / {stats['max_bytes']:,} bytes ({pct:.1f}% of budget)"
    )
    print(f"Kinds:  {kind_counts}")
    print(f"Themes: {theme_counts}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
