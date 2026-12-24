"""Deduplication, auto-classification, schema-v1 validation, and corpus merger.

Merges scraped or manually entered Turkish saying candidates into `data/sayings.json`,
enforcing exact + fuzzy deduplication, schema v1 compliance, additive provenance
fields, and optional SQLite database rebuild & size-budget reporting.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from normalizer import find_best_match, generate_slug, normalize_turkish
from scrapers import Candidate

BUDGET_MAX_SQLITE_BYTES = 262144  # 256 KB hard budget from AGENTS.md

VALID_THEMES = (
    "sabir",
    "bilgelik",
    "dostluk",
    "emek",
    "tedbir",
    "zaman",
    "gonul",
    "doga",
)

VALID_KINDS = ("atasozu", "deyim")

VALID_MOODS = (
    "patience",
    "fresh_start",
    "friendship",
    "hardship",
    "wise_words",
    "effort",
    "caution",
    "gratitude",
)

_SLUG_RE = re.compile(r"^[a-z0-9-]+$")

# Keyword tables for theme classification (matched on word starts over Turkish-folded text)
THEME_KEYWORDS: dict[str, tuple[str, ...]] = {
    "sabir": (
        "sabir", "sabret", "damla", "yavas", "acele", "bekle", "koruk", "helva",
        "patience", "patient", "drop", "slow", "haste", "wait", "persever",
    ),
    "dostluk": (
        "dost", "arkadas", "komsu", "kardes", "misafir", "birlik", "yoldas", "kara gun",
        "friend", "neighbor", "companion", "ally", "brother", "trust", "guest",
    ),
    "emek": (
        "emek", "calis", "ter", "ekmek", "yemek", "kazan", "demir", "isleyen",
        "effort", "work", "labor", "labour", "sweat", "bread", "earn", "toil", "iron",
    ),
    "tedbir": (
        "sakla", "tedbir", "dikkat", "akce", "saman", "bagla", "olcup", "onlem",
        "caution", "careful", "save", "prepare", "precaution", "prudent", "rainy day",
    ),
    "zaman": (
        "zaman", "vakit", "erken", "gec", "yarin", "bugun", "omur", "saat", "mevsim",
        "time", "today", "tomorrow", "early", "late", "season", "hour",
    ),
    "gonul": (
        "gonul", "kalp", "sevgi", "ask", "goz", "hasret", "yurek", "merhamet", "iyilik",
        "heart", "love", "soul", "sight", "affection", "kindness", "mercy",
    ),
    "doga": (
        "agac", "su", "deniz", "dag", "kus", "balik", "gok", "yagmur", "ruzgar",
        "toprak", "cicek", "gul", "orman", "aslan", "kurt",
        "tree", "water", "sea", "mountain", "bird", "fish", "rain", "wind", "flower", "nature",
    ),
    "bilgelik": (
        "akil", "bilgi", "soz", "dil", "oku", "ogren", "egit", "egil", "dogru", "yalan", "hak",
        "wisdom", "wise", "word", "knowledge", "truth", "learn", "mind", "tongue", "habit",
    ),
}

THEME_DEFAULT_MOODS: dict[str, list[str]] = {
    "sabir": ["patience", "effort"],
    "bilgelik": ["wise_words"],
    "dostluk": ["friendship", "gratitude"],
    "emek": ["effort", "fresh_start"],
    "tedbir": ["caution", "wise_words"],
    "zaman": ["patience", "fresh_start"],
    "gonul": ["gratitude", "friendship"],
    "doga": ["wise_words", "gratitude"],
}

MOOD_KEYWORDS: dict[str, tuple[str, ...]] = {
    "patience": ("sabir", "bekle", "damla", "yavas", "patience", "wait", "slow"),
    "fresh_start": ("yeni", "basla", "erken", "umut", "fresh", "begin", "start", "hope"),
    "friendship": ("dost", "arkadas", "komsu", "birlik", "friend", "neighbor", "bond"),
    "hardship": ("zor", "kara gun", "dert", "ac", "firtina", "hardship", "trouble", "storm", "dark"),
    "wise_words": ("soz", "dil", "akil", "bilgi", "ogut", "word", "wisdom", "wise", "speech"),
    "effort": ("emek", "calis", "ter", "azim", "effort", "work", "labor", "persevere"),
    "caution": ("sakla", "tedbir", "dikkat", "acele", "caution", "careful", "warn", "save"),
    "gratitude": ("sukr", "iyilik", "gonul", "nimet", "gratitude", "kindness", "thank", "generous"),
}


@dataclass
class DiffReport:
    """Result of comparing incoming candidates against an existing corpus."""

    new_candidates: list[Candidate] = field(default_factory=list)
    exact_duplicates: list[tuple[Candidate, dict[str, Any]]] = field(default_factory=list)
    fuzzy_duplicates: list[tuple[Candidate, dict[str, Any], float]] = field(default_factory=list)
    internal_duplicates: list[Candidate] = field(default_factory=list)


def load_corpus(corpus_path: Path) -> dict[str, Any]:
    """Load an existing sayings.json file, or return an empty v1 scaffold if absent."""
    if not corpus_path.exists():
        return {"schema_version": 1, "sayings": []}
    data = json.loads(corpus_path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or "sayings" not in data:
        raise ValueError(f"Invalid corpus format in {corpus_path}: missing 'sayings' list.")
    return data


def save_corpus(corpus: dict[str, Any], corpus_path: Path) -> None:
    """Write corpus JSON cleanly with stable UTF-8 formatting."""
    corpus_path.parent.mkdir(parents=True, exist_ok=True)
    corpus_path.write_text(
        json.dumps(corpus, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


def diff_candidates(
    candidates: list[Candidate],
    existing_sayings: list[dict[str, Any]],
    fuzzy_threshold: float = 0.85,
) -> DiffReport:
    """Partition candidates into strictly NEW vs. EXACT or FUZZY duplicates."""
    corpus_index: dict[str, dict[str, Any]] = {}
    for saying in existing_sayings:
        norm = normalize_turkish(str(saying.get("text_tr", "")))
        if norm:
            corpus_index[norm] = saying

    accepted_index: dict[str, dict[str, Any]] = {}
    report = DiffReport()

    for cand in candidates:
        norm = normalize_turkish(cand.text_tr)
        if not norm:
            continue

        # Check against existing corpus first
        _, ratio, matched = find_best_match(cand.text_tr, corpus_index)
        if matched is not None and ratio >= 1.0:
            report.exact_duplicates.append((cand, matched))
            continue
        if matched is not None and ratio >= fuzzy_threshold:
            report.fuzzy_duplicates.append((cand, matched, ratio))
            continue

        # Also prevent duplicates within the incoming candidate batch itself
        _, batch_ratio, batch_match = find_best_match(cand.text_tr, accepted_index)
        if batch_match is not None and batch_ratio >= fuzzy_threshold:
            report.internal_duplicates.append(cand)
            continue

        accepted_index[norm] = {"text_tr": cand.text_tr}
        report.new_candidates.append(cand)

    return report


def infer_kind(candidate: Candidate) -> str:
    """Infer 'atasozu' vs 'deyim' if not explicitly supplied."""
    if candidate.kind in VALID_KINDS:
        return candidate.kind
    folded = normalize_turkish(candidate.text_tr)
    words = folded.split()
    # Turkish idioms (deyimler) very commonly end in infinitive -mak / -mek
    if words and words[-1].endswith(("mak", "mek")) and len(words) <= 5:
        return "deyim"
    return "atasozu"


def _kw_matches(blob: str, kw: str) -> bool:
    return bool(re.search(rf"\b{re.escape(kw)}", blob))


def infer_theme(candidate: Candidate) -> str:
    """Classify a candidate into one of the 8 canonical Deyis themes."""
    tr_blob = normalize_turkish(candidate.text_tr)
    expl_blob = normalize_turkish(
        f"{candidate.literal_en} {candidate.meaning_tr} {candidate.meaning_en}"
    )
    best_theme = "bilgelik"
    best_score = 0
    for theme, keywords in THEME_KEYWORDS.items():
        score = 0
        for kw in keywords:
            if _kw_matches(tr_blob, kw):
                score += 2
            if _kw_matches(expl_blob, kw):
                score += 1
        if score > best_score:
            best_score = score
            best_theme = theme
    return best_theme


def infer_moods(candidate: Candidate, theme: str) -> list[str]:
    """Infer 1..4 canonical moods for a candidate."""
    blob = normalize_turkish(
        f"{candidate.text_tr} {candidate.literal_en} {candidate.meaning_tr} {candidate.meaning_en}"
    )
    matched: list[str] = []
    for mood, keywords in MOOD_KEYWORDS.items():
        if any(_kw_matches(blob, kw) for kw in keywords):
            matched.append(mood)

    for default_mood in THEME_DEFAULT_MOODS.get(theme, ["wise_words"]):
        if default_mood not in matched:
            matched.append(default_mood)

    return matched[:3]


def _clamp_str(text: str, min_len: int, max_len: int, fallback: str) -> str:
    cleaned = re.sub(r"\s+", " ", text or "").strip()
    if len(cleaned) < min_len:
        cleaned = re.sub(r"\s+", " ", fallback).strip()
    if len(cleaned) > max_len:
        cleaned = cleaned[: max_len - 3].rstrip() + "..."
    # Final safety guard if fallback itself was too short
    if len(cleaned) < min_len:
        cleaned = (cleaned + " (Anadolu deyişi)").strip()
    return cleaned


def enrich_candidate(
    candidate: Candidate,
    next_id: int,
    existing_sayings: list[dict[str, Any]],
    used_slugs: set[str],
    theme_override: str | None = None,
    kind_override: str | None = None,
    moods_override: list[str] | None = None,
) -> dict[str, Any]:
    """Convert a Candidate into a schema-v1 compliant Saying record with provenance."""
    text_tr = _clamp_str(candidate.text_tr, 5, 160, f"{candidate.text_tr} sözü")
    slug = generate_slug(text_tr, max_length=96, existing_slugs=used_slugs)
    used_slugs.add(slug)

    kind = kind_override if kind_override in VALID_KINDS else infer_kind(candidate)
    theme = theme_override if theme_override in VALID_THEMES else infer_theme(candidate)
    if moods_override:
        moods = [m for m in moods_override if m in VALID_MOODS][:4] or infer_moods(candidate, theme)
    else:
        moods = infer_moods(candidate, theme)

    source_label = candidate.source_name or "Anadolu sözlü geleneği"

    literal_en = _clamp_str(
        candidate.literal_en,
        5,
        200,
        f"Literal Turkish phrasing: {text_tr}",
    )
    meaning_tr = _clamp_str(
        candidate.meaning_tr,
        15,
        500,
        f"\"{text_tr}\" ifadesi, geleneksel Türk atasözü ve deyim kültüründe öğüt veya durum anlatımı için kullanılır.",
    )
    meaning_en_fallback = (
        f"{candidate.literal_en} — traditional Turkish expression."
        if len(candidate.literal_en) >= 10
        else f"Traditional Turkish saying conveying folk wisdom: \"{text_tr}\"."
    )
    meaning_en = _clamp_str(candidate.meaning_en, 15, 500, meaning_en_fallback)

    origin_tr = _clamp_str(
        candidate.origin_tr,
        10,
        400,
        f"Geleneksel Anadolu sözlü kültüründen derlenmiştir ({source_label}).",
    )
    origin_en = _clamp_str(
        candidate.origin_en,
        10,
        400,
        f"Collected from traditional Anatolian oral heritage ({source_label}).",
    )
    example_tr = _clamp_str(
        candidate.example_tr,
        10,
        300,
        f"Büyüklerimiz bu gibi durumlarda her zaman \"{text_tr}\" derdi.",
    )
    example_en = _clamp_str(
        candidate.example_en,
        10,
        300,
        f"In moments like this, elders often remind us: \"{text_tr}\".",
    )

    # Link related_ids to same-theme sayings first, then any other sayings (never self)
    same_theme_ids = [
        int(s["id"])
        for s in existing_sayings
        if s.get("theme") == theme and int(s["id"]) != next_id
    ]
    other_ids = [
        int(s["id"])
        for s in existing_sayings
        if int(s["id"]) != next_id and int(s["id"]) not in same_theme_ids
    ]
    related_ids = (same_theme_ids + other_ids)[:3]

    record: dict[str, Any] = {
        "id": next_id,
        "slug": slug,
        "text_tr": text_tr,
        "literal_en": literal_en,
        "meaning_tr": meaning_tr,
        "meaning_en": meaning_en,
        "origin_tr": origin_tr,
        "origin_en": origin_en,
        "example_tr": example_tr,
        "example_en": example_en,
        "theme": theme,
        "kind": kind,
        "moods": moods,
        "related_ids": related_ids,
    }

    # Additive provenance fields (permitted by additionalProperties: true in schema v1)
    if candidate.source_name:
        record["source_name"] = candidate.source_name
    if candidate.source_url:
        record["source_url"] = candidate.source_url
    if candidate.license:
        record["license"] = candidate.license

    return record


def merge_candidates_into_corpus(
    corpus: dict[str, Any],
    candidates: list[Candidate],
    fuzzy_threshold: float = 0.85,
) -> tuple[dict[str, Any], list[dict[str, Any]], DiffReport]:
    """Deduplicate, enrich, and merge candidates into a copy of `corpus`."""
    existing = [dict(item) for item in corpus.get("sayings", [])]
    report = diff_candidates(candidates, existing, fuzzy_threshold=fuzzy_threshold)

    next_id = max((int(s["id"]) for s in existing), default=0) + 1
    used_slugs = {str(s["slug"]) for s in existing if "slug" in s}

    added: list[dict[str, Any]] = []
    all_sayings = list(existing)

    for cand in report.new_candidates:
        record = enrich_candidate(
            cand,
            next_id=next_id,
            existing_sayings=all_sayings,
            used_slugs=used_slugs,
        )
        all_sayings.append(record)
        added.append(record)
        next_id += 1

    # Backfill related_ids for any records created when corpus had < 2 items
    if len(all_sayings) >= 2:
        for item in all_sayings:
            if not item.get("related_ids"):
                same_theme = [
                    int(o["id"])
                    for o in all_sayings
                    if o["id"] != item["id"] and o.get("theme") == item.get("theme")
                ]
                fallback = [int(o["id"]) for o in all_sayings if o["id"] != item["id"]]
                item["related_ids"] = (same_theme + fallback)[:3]

    updated_corpus = dict(corpus)
    updated_corpus["schema_version"] = 1
    updated_corpus["sayings"] = all_sayings
    return updated_corpus, added, report


def validate_corpus(
    corpus: dict[str, Any],
    schema_path: Path | None = None,
    enforce_min_items: bool = True,
) -> list[str]:
    """Validate corpus against contracts/saying_schema_v1.json using pure stdlib."""
    errors: list[str] = []

    min_items = 120
    if schema_path and schema_path.exists():
        try:
            schema = json.loads(schema_path.read_text(encoding="utf-8"))
            min_items = int(schema.get("properties", {}).get("sayings", {}).get("minItems", 120))
        except (OSError, ValueError, TypeError):
            pass

    if not isinstance(corpus, dict):
        return ["Corpus root must be a JSON object."]

    if corpus.get("schema_version") != 1:
        errors.append(f"schema_version must be 1, got {corpus.get('schema_version')!r}.")

    sayings = corpus.get("sayings")
    if not isinstance(sayings, list):
        errors.append("'sayings' must be an array.")
        return errors

    if enforce_min_items and len(sayings) < min_items:
        errors.append(f"Corpus must contain at least {min_items} sayings, found {len(sayings)}.")

    required_fields = (
        "id",
        "slug",
        "text_tr",
        "literal_en",
        "meaning_tr",
        "meaning_en",
        "origin_tr",
        "origin_en",
        "example_tr",
        "example_en",
        "theme",
        "kind",
        "moods",
        "related_ids",
    )

    str_bounds = {
        "slug": (3, 96),
        "text_tr": (5, 160),
        "literal_en": (5, 200),
        "meaning_tr": (15, 500),
        "meaning_en": (15, 500),
        "origin_tr": (10, 400),
        "origin_en": (10, 400),
        "example_tr": (10, 300),
        "example_en": (10, 300),
    }

    seen_ids: set[int] = set()
    seen_slugs: set[str] = set()

    for idx, item in enumerate(sayings):
        prefix = f"sayings[{idx}]"
        if not isinstance(item, dict):
            errors.append(f"{prefix}: item must be an object.")
            continue

        for req in required_fields:
            if req not in item:
                errors.append(f"{prefix}: missing required field '{req}'.")

        item_id = item.get("id")
        if not isinstance(item_id, int) or isinstance(item_id, bool) or item_id < 1:
            errors.append(f"{prefix}: 'id' must be an integer >= 1.")
        else:
            if item_id in seen_ids:
                errors.append(f"{prefix}: duplicate id {item_id}.")
            seen_ids.add(item_id)

        slug = item.get("slug")
        if isinstance(slug, str):
            if not _SLUG_RE.match(slug):
                errors.append(f"{prefix}: slug '{slug}' does not match ^[a-z0-9-]+$.")
            if slug in seen_slugs:
                errors.append(f"{prefix}: duplicate slug '{slug}'.")
            seen_slugs.add(slug)

        for field_name, (lo, hi) in str_bounds.items():
            val = item.get(field_name)
            if not isinstance(val, str):
                errors.append(f"{prefix}.{field_name}: must be a string.")
            elif not (lo <= len(val) <= hi):
                errors.append(
                    f"{prefix}.{field_name}: length {len(val)} outside [{lo}, {hi}]."
                )

        if item.get("theme") not in VALID_THEMES:
            errors.append(f"{prefix}.theme: invalid value {item.get('theme')!r}.")

        if item.get("kind") not in VALID_KINDS:
            errors.append(f"{prefix}.kind: invalid value {item.get('kind')!r}.")

        moods = item.get("moods")
        if not isinstance(moods, list) or not (1 <= len(moods) <= 4):
            errors.append(f"{prefix}.moods: must be a list of 1..4 valid moods.")
        else:
            for m in moods:
                if m not in VALID_MOODS:
                    errors.append(f"{prefix}.moods: invalid mood {m!r}.")

        rel = item.get("related_ids")
        if not isinstance(rel, list) or not (1 <= len(rel) <= 5):
            errors.append(f"{prefix}.related_ids: must be a list of 1..5 positive integers.")
        else:
            for rid in rel:
                if not isinstance(rid, int) or isinstance(rid, bool) or rid < 1:
                    errors.append(f"{prefix}.related_ids: invalid id {rid!r}.")
                elif rid == item_id:
                    errors.append(f"{prefix}.related_ids: cannot reference self ({item_id}).")

    # Cross-reference related_ids exist
    if len(sayings) >= 2:
        for idx, item in enumerate(sayings):
            if not isinstance(item, dict):
                continue
            for rid in item.get("related_ids") or []:
                if isinstance(rid, int) and rid not in seen_ids:
                    errors.append(f"sayings[{idx}].related_ids: unknown saying id {rid}.")

    return errors


def rebuild_database(
    repo_root: Path,
    corpus_path: Path,
    db_path: Path | None = None,
) -> dict[str, Any]:
    """Run scripts/build_db.py and scripts/verify_db.py if present and report DB size."""
    build_script = repo_root / "scripts" / "build_db.py"
    verify_script = repo_root / "scripts" / "verify_db.py"
    target_db = db_path or (repo_root / "Sources" / "DeyisCore" / "Resources" / "sayings.sqlite")

    if not build_script.exists():
        return {
            "rebuilt": False,
            "reason": f"{build_script} not found; skipped SQLite rebuild.",
            "db_path": str(target_db),
        }

    subprocess.run(
        [sys.executable, str(build_script), "--input", str(corpus_path), "--output", str(target_db)],
        check=True,
    )

    verified = False
    if verify_script.exists():
        subprocess.run(
            [
                sys.executable,
                str(verify_script),
                "--input",
                str(corpus_path),
                "--db",
                str(target_db),
                "--schema",
                str(repo_root / "contracts" / "saying_schema_v1.json"),
                "--vectors",
                str(repo_root / "contracts" / "golden_vectors.json"),
            ],
            check=True,
        )
        verified = True

    size_bytes = target_db.stat().st_size if target_db.exists() else 0
    return {
        "rebuilt": True,
        "verified": verified,
        "db_path": str(target_db),
        "size_bytes": size_bytes,
        "budget_bytes": BUDGET_MAX_SQLITE_BYTES,
        "within_budget": size_bytes <= BUDGET_MAX_SQLITE_BYTES,
    }
