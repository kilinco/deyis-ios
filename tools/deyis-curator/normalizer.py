"""Turkish diacritic folding, deterministic ASCII slugging, and fuzzy matching.

Implements the exact Turkish Diacritic Folding Specification from
docs/specs/ARCHITECTURE.md (Section 4) and contracts/golden_vectors.json.
"""

from __future__ import annotations

import difflib
import re
import unicodedata
from typing import Any, Iterable, Mapping

# Explicit Turkish & circumflex character map applied BEFORE ASCII lowercasing.
# Critical: Turkish uppercase 'I' (dotless) and 'İ' (dotted) both fold to ASCII 'i'
# so 'isik' matches 'Işık' and 'istanbul' matches 'İstanbul'.
TURKISH_FOLD_MAP: dict[str, str] = {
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

_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")


def normalize_turkish(text: str) -> str:
    """Fold Turkish diacritics and punctuation according to the Deyis v1 contract.

    1. Normalize composed Unicode (NFC) so combining dot-above (e.g. I + U+0307)
       folds cleanly alongside precomposed characters.
    2. Map Turkish special letters explicitly BEFORE generic lowercasing.
    3. Strip any residual combining diacritical marks (e.g. foreign accents).
    4. Lowercase remaining ASCII characters.
    5. Replace any non-alphanumeric sequence with a single space and trim.
    """
    if not text:
        return ""

    composed = unicodedata.normalize("NFC", text)
    mapped_chars = [TURKISH_FOLD_MAP.get(ch, ch) for ch in composed]
    mapped = "".join(mapped_chars)

    # Strip any residual Unicode combining marks (category 'Mn')
    decomposed = unicodedata.normalize("NFKD", mapped)
    stripped = "".join(ch for ch in decomposed if unicodedata.category(ch) != "Mn")

    lowered = stripped.lower()
    collapsed = _NON_ALNUM_RE.sub(" ", lowered).strip()
    return collapsed


def generate_slug(
    text_tr: str,
    max_length: int = 96,
    existing_slugs: set[str] | Iterable[str] | None = None,
) -> str:
    """Generate a deterministic ASCII slug matching ^[a-z0-9-]+$ (3..max_length)."""
    normalized = normalize_turkish(text_tr)
    base = normalized.replace(" ", "-")
    base = re.sub(r"-+", "-", base).strip("-")

    if len(base) < 3:
        base = f"deyis-{base}" if base else "deyis-soz"

    if len(base) > max_length:
        truncated = base[:max_length].rstrip("-")
        # Prefer trimming at a word boundary when it retains enough specificity
        if "-" in truncated and len(truncated) > 12:
            word_trimmed = truncated.rsplit("-", 1)[0].rstrip("-")
            if len(word_trimmed) >= 3:
                truncated = word_trimmed
        base = truncated if len(truncated) >= 3 else base[:max_length].rstrip("-")

    if existing_slugs is None:
        return base

    taken = set(existing_slugs)
    if base not in taken:
        return base

    suffix_num = 2
    while True:
        suffix = f"-{suffix_num}"
        head_limit = max_length - len(suffix)
        candidate = f"{base[:head_limit].rstrip('-')}{suffix}"
        if candidate not in taken:
            return candidate
        suffix_num += 1


def similarity_ratio(text_a: str, text_b: str) -> float:
    """Compute fuzzy similarity ratio [0.0, 1.0] over Turkish-folded text."""
    norm_a = normalize_turkish(text_a)
    norm_b = normalize_turkish(text_b)
    if not norm_a and not norm_b:
        return 1.0
    if not norm_a or not norm_b:
        return 0.0
    if norm_a == norm_b:
        return 1.0
    return difflib.SequenceMatcher(None, norm_a, norm_b).ratio()


def find_best_match(
    text_tr: str,
    corpus_index: Mapping[str, dict[str, Any]],
) -> tuple[str | None, float, dict[str, Any] | None]:
    """Find the closest match in a `{normalized_text: saying_dict}` index.

    Returns `(matched_normalized_key, ratio, saying_dict)`.
    """
    needle = normalize_turkish(text_tr)
    if not needle:
        return None, 0.0, None

    if needle in corpus_index:
        return needle, 1.0, corpus_index[needle]

    best_key: str | None = None
    best_ratio = 0.0
    best_item: dict[str, Any] | None = None

    for key, item in corpus_index.items():
        if not key:
            continue
        # Fast upper-bound filter before full SequenceMatcher ratio
        matcher = difflib.SequenceMatcher(None, needle, key)
        if matcher.real_quick_ratio() < best_ratio:
            continue
        ratio = matcher.ratio()
        if ratio > best_ratio:
            best_ratio = ratio
            best_key = key
            best_item = item

    return best_key, best_ratio, best_item
