#!/usr/bin/env python3
"""Deyis Corpus Discovery, Web/PDF Scraper & Curation CLI.

Zero-dependency Python 3 standard-library CLI for discovering Turkish proverb
sources, scraping websites & APIs, extracting PDFs, deduplicating against
`data/sayings.json`, and rebuilding `sayings.sqlite`.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Callable, Sequence

# Ensure sibling modules in tools/deyis-curator/ are importable when executed directly
CURATOR_DIR = Path(__file__).resolve().parent
if str(CURATOR_DIR) not in sys.path:
    sys.path.insert(0, str(CURATOR_DIR))

from merger import (  # noqa: E402
    BUDGET_MAX_SQLITE_BYTES,
    VALID_KINDS,
    VALID_MOODS,
    VALID_THEMES,
    diff_candidates,
    enrich_candidate,
    load_corpus,
    merge_candidates_into_corpus,
    rebuild_database,
    save_corpus,
    validate_corpus,
)
from pdf_extractor import extract_from_input, parse_proverbs_from_text  # noqa: E402
from scrapers import (  # noqa: E402
    Candidate,
    GenericHtmlScraper,
    OnlinePdfDiscoverer,
    PoliteHttpClient,
    TdkScraper,
    WikiquoteEnScraper,
    WikiquoteTrScraper,
    WiktionaryTrScraper,
)

REPO_ROOT = CURATOR_DIR.parent.parent
SOURCES_CATALOG_PATH = CURATOR_DIR / "sources.json"
DEFAULT_CORPUS_PATH = REPO_ROOT / "data" / "sayings.json"
DEFAULT_SCHEMA_PATH = REPO_ROOT / "contracts" / "saying_schema_v1.json"


def _load_candidates_file(path: Path) -> list[Candidate]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(raw, dict):
        items = raw.get("candidates") or raw.get("sayings") or []
    elif isinstance(raw, list):
        items = raw
    else:
        raise ValueError(f"Unsupported candidates JSON structure in {path}")
    return [Candidate.from_dict(item) for item in items if isinstance(item, dict)]


def _save_candidates_file(candidates: list[Candidate], out_path: Path, meta: dict[str, Any]) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "curator_version": "1.0.0",
        "meta": meta,
        "count": len(candidates),
        "candidates": [c.to_dict() for c in candidates],
    }
    out_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


# ---------------------------------------------------------------------------
# Subcommand Handlers
# ---------------------------------------------------------------------------


def cmd_sources(args: argparse.Namespace) -> int:
    catalog = json.loads(SOURCES_CATALOG_PATH.read_text(encoding="utf-8"))
    if args.json:
        print(json.dumps(catalog, ensure_ascii=False, indent=2))
        return 0

    print("Deyis Curated Online Sources & Historical PDF Archives")
    print("=" * 68)
    for src in catalog.get("sources", []):
        print(f"[{src['id']}] {src['name']}")
        print(f"  Kind:     {src['kind']} ({src['content_type']})")
        print(f"  URL:      {src['url']}")
        print(f"  API:      {src.get('api_endpoint', '-')}")
        print(f"  License:  {src['license']}")
        print(f"  Usage:    {src['usage_hint']}")
        print()
    return 0


def cmd_discover_pdfs(args: argparse.Namespace, client: PoliteHttpClient | None = None) -> int:
    http = client or PoliteHttpClient(delay=args.delay)
    discoverer = OnlinePdfDiscoverer(client=http)
    docs = discoverer.discover(query=args.query, limit=args.limit)

    if args.json:
        print(json.dumps([d.to_dict() for d in docs], ensure_ascii=False, indent=2))
        return 0

    if not docs:
        print(f"No PDF/text collections found for query: {args.query!r}")
        return 0

    print(f"Discovered {len(docs)} online PDF/text collections for {args.query!r}:")
    print("-" * 68)
    for idx, doc in enumerate(docs, 1):
        year_tag = f" ({doc.year})" if doc.year else ""
        print(f"{idx}. {doc.title}{year_tag} [{doc.source} / {doc.format}]")
        print(f"   ID:       {doc.identifier}")
        print(f"   Page:     {doc.item_url}")
        if doc.download_url:
            print(f"   PDF URL:  {doc.download_url}")
        if doc.text_url:
            print(f"   Text URL: {doc.text_url}")
        print(f"   License:  {doc.license}")
    return 0


def cmd_scrape(args: argparse.Namespace, client: PoliteHttpClient | None = None) -> int:
    http = client or PoliteHttpClient(delay=args.delay)
    source = args.source

    if source == "wikiquote-en":
        candidates = WikiquoteEnScraper(http).scrape(limit=args.limit)
    elif source == "wikiquote-tr":
        candidates = WikiquoteTrScraper(http).scrape(limit=args.limit)
    elif source == "wiktionary-tr":
        candidates = WiktionaryTrScraper(http).scrape(kind=args.kind, limit=args.limit or 20)
    elif source == "tdk":
        if not args.query:
            print("Error: --query is required for --source tdk", file=sys.stderr)
            return 2
        candidates = TdkScraper(http).scrape(query=args.query, limit=args.limit)
    elif source == "url":
        if not args.url:
            print("Error: --url is required for --source url", file=sys.stderr)
            return 2
        candidates = GenericHtmlScraper(http).scrape(url=args.url, limit=args.limit)
    else:
        print(f"Error: unsupported source '{source}'", file=sys.stderr)
        return 2

    if args.out:
        out_path = Path(args.out)
        _save_candidates_file(
            candidates,
            out_path,
            meta={"source": source, "query": args.query, "url": args.url, "kind": args.kind},
        )
        print(f"Scraped {len(candidates)} candidate(s) from '{source}' -> {out_path}")
    else:
        print(json.dumps([c.to_dict() for c in candidates], ensure_ascii=False, indent=2))
    return 0


def cmd_extract_pdf(args: argparse.Namespace, client: PoliteHttpClient | None = None) -> int:
    http = client or PoliteHttpClient(delay=args.delay)
    text, meta = extract_from_input(
        args.input,
        client=http,
        prefer_external=not args.no_external,
    )
    candidates = parse_proverbs_from_text(
        text,
        source_name=meta["source_name"],
        source_url=meta["source_url"],
        license_str=meta["license"],
        limit=args.limit,
    )

    if args.out:
        out_path = Path(args.out)
        _save_candidates_file(candidates, out_path, meta=meta)
        print(
            f"Extracted {len(candidates)} candidate(s) via {meta['backend']} "
            f"from '{args.input}' -> {out_path}"
        )
    else:
        print(json.dumps([c.to_dict() for c in candidates], ensure_ascii=False, indent=2))
    return 0


def cmd_diff(args: argparse.Namespace) -> int:
    candidates = _load_candidates_file(Path(args.candidates))
    corpus = load_corpus(Path(args.corpus))
    report = diff_candidates(
        candidates,
        corpus.get("sayings", []),
        fuzzy_threshold=args.threshold,
    )

    if args.json:
        payload = {
            "total_candidates": len(candidates),
            "new_count": len(report.new_candidates),
            "exact_duplicate_count": len(report.exact_duplicates),
            "fuzzy_duplicate_count": len(report.fuzzy_duplicates),
            "internal_duplicate_count": len(report.internal_duplicates),
            "new": [c.to_dict() for c in report.new_candidates],
            "exact_duplicates": [
                {"candidate": c.text_tr, "existing": e.get("text_tr"), "existing_id": e.get("id")}
                for c, e in report.exact_duplicates
            ],
            "fuzzy_duplicates": [
                {
                    "candidate": c.text_tr,
                    "existing": e.get("text_tr"),
                    "existing_id": e.get("id"),
                    "similarity": round(r, 4),
                }
                for c, e, r in report.fuzzy_duplicates
            ],
        }
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0

    print(
        f"Diff against {args.corpus}: "
        f"{len(report.new_candidates)} NEW, "
        f"{len(report.exact_duplicates)} exact dup(s), "
        f"{len(report.fuzzy_duplicates)} fuzzy dup(s), "
        f"{len(report.internal_duplicates)} batch dup(s)."
    )
    if report.new_candidates:
        print("\nNEW candidates:")
        for idx, cand in enumerate(report.new_candidates, 1):
            hint = cand.meaning_en or cand.meaning_tr or cand.literal_en
            print(f"  {idx}. {cand.text_tr}" + (f" — {hint[:80]}" if hint else ""))
    if report.exact_duplicates:
        print("\nEXACT duplicates (skipped):")
        for cand, existing in report.exact_duplicates:
            print(f"  = {cand.text_tr} (matches #{existing.get('id')}: {existing.get('text_tr')})")
    if report.fuzzy_duplicates:
        print("\nFUZZY near-duplicates (skipped):")
        for cand, existing, ratio in report.fuzzy_duplicates:
            print(
                f"  ~ {cand.text_tr} ({ratio:.2f} ~ #{existing.get('id')}: {existing.get('text_tr')})"
            )
    return 0


def _maybe_rebuild_db(corpus_path: Path, should_rebuild: bool) -> None:
    if not should_rebuild:
        return
    result = rebuild_database(REPO_ROOT, corpus_path)
    if not result.get("rebuilt"):
        print(f"[rebuild-db] {result.get('reason')}")
        return
    size_bytes = result["size_bytes"]
    budget = result["budget_bytes"]
    pct = (size_bytes / budget * 100.0) if budget else 0.0
    status = "OK" if result["within_budget"] else "OVER BUDGET"
    print(
        f"[rebuild-db] Rebuilt {result['db_path']} -> {size_bytes:,} bytes / "
        f"{budget:,} bytes ({pct:.1f}%) [{status}]"
    )


def cmd_add(
    args: argparse.Namespace,
    input_fn: Callable[[str], str] = input,
) -> int:
    candidates_path = Path(args.candidates)
    corpus_path = Path(args.corpus)
    candidates = _load_candidates_file(candidates_path)
    corpus = load_corpus(corpus_path)

    report = diff_candidates(
        candidates,
        corpus.get("sayings", []),
        fuzzy_threshold=args.threshold,
    )

    if not report.new_candidates:
        print(
            f"No new sayings to add ({len(report.exact_duplicates)} exact, "
            f"{len(report.fuzzy_duplicates)} fuzzy duplicate(s) skipped)."
        )
        return 0

    selected: list[Candidate] = []
    if args.auto_accept:
        selected = list(report.new_candidates)
    else:
        print(f"Reviewing {len(report.new_candidates)} new candidate(s):")
        for idx, cand in enumerate(report.new_candidates, 1):
            print(f"\n[{idx}/{len(report.new_candidates)}] {cand.text_tr}")
            if cand.literal_en:
                print(f"  Literal EN: {cand.literal_en}")
            if cand.meaning_tr:
                print(f"  Meaning TR: {cand.meaning_tr}")
            if cand.meaning_en:
                print(f"  Meaning EN: {cand.meaning_en}")
            if cand.source_name:
                print(f"  Source:     {cand.source_name} ({cand.license})")

            choice = input_fn("Action [a=accept, e=edit, s=skip, q=quit]: ").strip().lower()
            if choice == "q":
                break
            if choice == "s" or not choice:
                continue
            if choice == "e":
                new_tr = input_fn(f"  text_tr [{cand.text_tr}]: ").strip()
                new_lit = input_fn(f"  literal_en [{cand.literal_en}]: ").strip()
                new_mtr = input_fn(f"  meaning_tr [{cand.meaning_tr}]: ").strip()
                new_men = input_fn(f"  meaning_en [{cand.meaning_en}]: ").strip()
                if new_tr:
                    cand.text_tr = new_tr
                if new_lit:
                    cand.literal_en = new_lit
                if new_mtr:
                    cand.meaning_tr = new_mtr
                if new_men:
                    cand.meaning_en = new_men
                selected.append(cand)
            elif choice in ("a", "y", "yes"):
                selected.append(cand)

    if not selected:
        print("No candidates approved. Corpus unchanged.")
        return 0

    updated_corpus, added, _ = merge_candidates_into_corpus(
        corpus,
        selected,
        fuzzy_threshold=args.threshold,
    )

    # Validate per-item schema compliance (enforce >=120 only when corpus already >=120)
    enforce_min = len(corpus.get("sayings", [])) >= 120
    errors = validate_corpus(
        updated_corpus,
        schema_path=DEFAULT_SCHEMA_PATH,
        enforce_min_items=enforce_min,
    )
    if errors:
        print("Schema validation failed; corpus NOT modified:", file=sys.stderr)
        for err in errors[:20]:
            print(f"  - {err}", file=sys.stderr)
        return 1

    save_corpus(updated_corpus, corpus_path)
    print(
        f"Added {len(added)} saying(s) to {corpus_path} "
        f"(total: {len(updated_corpus['sayings'])}; skipped "
        f"{len(report.exact_duplicates)} exact, {len(report.fuzzy_duplicates)} fuzzy dup(s))."
    )
    _maybe_rebuild_db(corpus_path, args.rebuild_db)
    return 0


def cmd_add_manual(
    args: argparse.Namespace,
    input_fn: Callable[[str], str] = input,
) -> int:
    corpus_path = Path(args.corpus)
    corpus = load_corpus(corpus_path)

    print("Add a new Turkish saying manually to Deyis:")
    text_tr = input_fn("Turkish saying (text_tr): ").strip()
    if not text_tr:
        print("Aborted: empty Turkish saying.")
        return 1

    preview_cand = Candidate(text_tr=text_tr, source_name="Manual curation", license="Curated")
    report = diff_candidates(
        [preview_cand],
        corpus.get("sayings", []),
        fuzzy_threshold=args.threshold,
    )
    if report.exact_duplicates:
        existing = report.exact_duplicates[0][1]
        print(f"Duplicate detected (exact match with #{existing.get('id')}: {existing.get('text_tr')}).")
        return 1
    if report.fuzzy_duplicates:
        existing, ratio = report.fuzzy_duplicates[0][1], report.fuzzy_duplicates[0][2]
        print(
            f"Near-duplicate detected ({ratio:.2f} similarity with "
            f"#{existing.get('id')}: {existing.get('text_tr')})."
        )
        confirm = input_fn("Continue anyway? [y/N]: ").strip().lower()
        if confirm not in ("y", "yes"):
            print("Aborted.")
            return 0

    literal_en = input_fn("Literal English translation (literal_en): ").strip()
    meaning_tr = input_fn("Turkish explanation (meaning_tr): ").strip()
    meaning_en = input_fn("English explanation (meaning_en): ").strip()
    origin_tr = input_fn("Origin TR (optional): ").strip()
    origin_en = input_fn("Origin EN (optional): ").strip()
    example_tr = input_fn("Example TR (optional): ").strip()
    example_en = input_fn("Example EN (optional): ").strip()
    kind_in = input_fn(f"Kind {VALID_KINDS} [auto]: ").strip()
    theme_in = input_fn(f"Theme {VALID_THEMES} [auto]: ").strip()
    moods_in = input_fn(f"Moods comma-separated {VALID_MOODS} [auto]: ").strip()

    cand = Candidate(
        text_tr=text_tr,
        literal_en=literal_en,
        meaning_tr=meaning_tr,
        meaning_en=meaning_en,
        origin_tr=origin_tr,
        origin_en=origin_en,
        example_tr=example_tr,
        example_en=example_en,
        kind=kind_in if kind_in in VALID_KINDS else "",
        source_name="Manual curation",
        license="Curated",
    )

    existing_sayings = [dict(s) for s in corpus.get("sayings", [])]
    next_id = max((int(s["id"]) for s in existing_sayings), default=0) + 1
    used_slugs = {str(s["slug"]) for s in existing_sayings if "slug" in s}
    moods_list = [m.strip() for m in moods_in.split(",") if m.strip()] if moods_in else None

    record = enrich_candidate(
        cand,
        next_id=next_id,
        existing_sayings=existing_sayings,
        used_slugs=used_slugs,
        theme_override=theme_in if theme_in in VALID_THEMES else None,
        kind_override=kind_in if kind_in in VALID_KINDS else None,
        moods_override=moods_list,
    )
    existing_sayings.append(record)
    updated_corpus = dict(corpus)
    updated_corpus["schema_version"] = 1
    updated_corpus["sayings"] = existing_sayings

    enforce_min = len(corpus.get("sayings", [])) >= 120
    errors = validate_corpus(
        updated_corpus,
        schema_path=DEFAULT_SCHEMA_PATH,
        enforce_min_items=enforce_min,
    )
    if errors:
        print("Schema validation failed; corpus NOT modified:", file=sys.stderr)
        for err in errors[:10]:
            print(f"  - {err}", file=sys.stderr)
        return 1

    save_corpus(updated_corpus, corpus_path)
    print(f"Added #{record['id']} ({record['slug']}) to {corpus_path}.")
    _maybe_rebuild_db(corpus_path, args.rebuild_db)
    return 0


# ---------------------------------------------------------------------------
# Argument Parser
# ---------------------------------------------------------------------------


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="deyis-curator",
        description=(
            "Deyis Corpus Discovery, Web/PDF Scraper & Curation CLI "
            "(pure Python 3 standard library)."
        ),
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # sources
    p_sources = sub.add_parser(
        "sources",
        help="List curated online websites, MediaWiki/TDK APIs, and historical PDF archives.",
    )
    p_sources.add_argument("--json", action="store_true", help="Output raw catalog JSON.")

    # discover-pdfs
    p_disc = sub.add_parser(
        "discover-pdfs",
        help="Search Internet Archive & Wikimedia Commons for Turkish proverb PDFs & texts.",
    )
    p_disc.add_argument(
        "--query", default="Turkish proverbs", help='Search query (default: "Turkish proverbs").'
    )
    p_disc.add_argument("--limit", type=int, default=10, help="Maximum results to return.")
    p_disc.add_argument("--delay", type=float, default=0.5, help="Polite per-host delay (seconds).")
    p_disc.add_argument("--json", action="store_true", help="Output discovered documents as JSON.")

    # scrape
    p_scrape = sub.add_parser(
        "scrape",
        help="Scrape Turkish saying candidates from a configured API or arbitrary webpage.",
    )
    p_scrape.add_argument(
        "--source",
        required=True,
        choices=["wikiquote-en", "wikiquote-tr", "wiktionary-tr", "tdk", "url"],
        help="Scraper adapter to use.",
    )
    p_scrape.add_argument("--query", default="", help="Search term (required for --source tdk).")
    p_scrape.add_argument("--url", default="", help="Target webpage URL (required for --source url).")
    p_scrape.add_argument(
        "--kind",
        default="atasozu",
        choices=["atasozu", "deyim"],
        help="Category for wiktionary-tr (default: atasozu).",
    )
    p_scrape.add_argument("--limit", type=int, default=None, help="Maximum candidates to extract.")
    p_scrape.add_argument("--delay", type=float, default=0.5, help="Polite per-host delay (seconds).")
    p_scrape.add_argument("--out", default="", help="Write normalized candidates JSON to file.")

    # extract-pdf
    p_pdf = sub.add_parser(
        "extract-pdf",
        help="Extract Turkish proverbs from a local PDF, remote PDF URL, or Archive.org ID.",
    )
    p_pdf.add_argument(
        "--input",
        required=True,
        help="Local file path, https://...pdf URL, or Internet Archive item ID.",
    )
    p_pdf.add_argument("--limit", type=int, default=None, help="Maximum candidates to extract.")
    p_pdf.add_argument("--delay", type=float, default=0.5, help="Polite per-host delay (seconds).")
    p_pdf.add_argument(
        "--no-external",
        action="store_true",
        help="Force built-in pure-stdlib PDF FlateDecode extractor.",
    )
    p_pdf.add_argument("--out", default="", help="Write extracted candidates JSON to file.")

    # diff
    p_diff = sub.add_parser(
        "diff",
        help="Compare candidate JSON against data/sayings.json (exact + fuzzy Turkish matching).",
    )
    p_diff.add_argument("--candidates", required=True, help="Path to candidates JSON file.")
    p_diff.add_argument(
        "--corpus", default=str(DEFAULT_CORPUS_PATH), help="Path to sayings.json corpus."
    )
    p_diff.add_argument(
        "--threshold", type=float, default=0.85, help="Fuzzy duplicate threshold (default: 0.85)."
    )
    p_diff.add_argument("--json", action="store_true", help="Output diff report as JSON.")

    # add
    p_add = sub.add_parser(
        "add",
        help="Review (or auto-accept) new candidates, validate schema v1, and merge into corpus.",
    )
    p_add.add_argument("--candidates", required=True, help="Path to candidates JSON file.")
    p_add.add_argument(
        "--corpus", default=str(DEFAULT_CORPUS_PATH), help="Path to sayings.json corpus."
    )
    mode = p_add.add_mutually_exclusive_group()
    mode.add_argument(
        "--interactive",
        action="store_true",
        help="Interactively approve, edit, or skip each new candidate (default).",
    )
    mode.add_argument(
        "--auto-accept",
        action="store_true",
        help="Batch-approve all strictly new candidates without prompting.",
    )
    p_add.add_argument(
        "--threshold", type=float, default=0.85, help="Fuzzy duplicate threshold (default: 0.85)."
    )
    p_add.add_argument(
        "--rebuild-db",
        action="store_true",
        help=f"Rebuild & verify sayings.sqlite and report size vs {BUDGET_MAX_SQLITE_BYTES} B budget.",
    )

    # add-manual
    p_man = sub.add_parser(
        "add-manual",
        help="Interactively enter a single new saying, check duplicates, and merge into corpus.",
    )
    p_man.add_argument(
        "--corpus", default=str(DEFAULT_CORPUS_PATH), help="Path to sayings.json corpus."
    )
    p_man.add_argument(
        "--threshold", type=float, default=0.85, help="Fuzzy duplicate threshold (default: 0.85)."
    )
    p_man.add_argument(
        "--rebuild-db",
        action="store_true",
        help="Rebuild & verify sayings.sqlite after adding.",
    )

    return parser


def main(
    argv: Sequence[str] | None = None,
    client: PoliteHttpClient | None = None,
    input_fn: Callable[[str], str] = input,
) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.command == "sources":
        return cmd_sources(args)
    if args.command == "discover-pdfs":
        return cmd_discover_pdfs(args, client=client)
    if args.command == "scrape":
        return cmd_scrape(args, client=client)
    if args.command == "extract-pdf":
        return cmd_extract_pdf(args, client=client)
    if args.command == "diff":
        return cmd_diff(args)
    if args.command == "add":
        return cmd_add(args, input_fn=input_fn)
    if args.command == "add-manual":
        return cmd_add_manual(args, input_fn=input_fn)

    parser.print_help()
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
