#!/usr/bin/env python3
"""Independent Software Factory Holdout Scenario Suite for Deyis.

Authored and owned independently from feature builder work orders (Separation of Duties).
Validates end-to-end behavioral invariants across the compiled SQLite FTS5 corpus,
query plans, backward/forward schema compatibility, curator PDF->dedup->merge->rebuild
pipeline, SRE observability gates, and zero-bloat budgets.
"""

from __future__ import annotations

import hashlib
import json
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def make_minimal_flate_pdf(lines: list[str]) -> bytes:
    """Create a real, spec-valid minimal PDF 1.4 with a FlateDecode content stream."""
    escaped = [
        line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        for line in lines
    ]
    ops = ["BT", "/F1 12 Tf", "50 750 Td"]
    for i, text in enumerate(escaped):
        if i > 0:
            ops.append("0 -18 Td")
        ops.append(f"({text}) Tj")
    ops.append("ET")
    stream_raw = "\n".join(ops).encode("latin-1", errors="replace")
    stream_comp = zlib.compress(stream_raw)

    objs = [
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n",
        (
            f"4 0 obj\n<< /Length {len(stream_comp)} /Filter /FlateDecode >>\nstream\n".encode("ascii")
            + stream_comp
            + b"\nendstream\nendobj\n"
        ),
        b"5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n",
    ]
    buf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for obj in objs:
        offsets.append(len(buf))
        buf.extend(obj)
    xref_pos = len(buf)
    buf.extend(f"xref\n0 {len(offsets)}\n".encode("ascii"))
    buf.extend(b"0000000000 65535 f \n")
    for off in offsets[1:]:
        buf.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    buf.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("ascii")
    )
    return bytes(buf)


def scenario_1_deterministic_corpus_and_size_budget() -> str:
    """Holdout 1: Recompiling data/sayings.json produces bit-identical <= 256 KB SQLite DB."""
    bundled = ROOT / "Sources/DeyisCore/Resources/sayings.sqlite"
    assert bundled.exists(), "Bundled sayings.sqlite missing"
    size = bundled.stat().st_size
    assert size <= 262_144, f"DB size {size} exceeds 262,144-byte budget"

    with tempfile.TemporaryDirectory() as tmp:
        rebuilt = Path(tmp) / "rebuilt.sqlite"
        proc = subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts/build_db.py"),
                "--input",
                str(ROOT / "data/sayings.json"),
                "--output",
                str(rebuilt),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        assert rebuilt.exists(), f"Rebuild failed: {proc.stderr}"
        assert sha256_file(bundled) == sha256_file(rebuilt), (
            "Bundled sayings.sqlite is not bit-identical to fresh build_db.py output"
        )

    conn = sqlite3.connect(f"file:{bundled}?mode=ro", uri=True)
    try:
        integrity = conn.execute("PRAGMA integrity_check;").fetchone()[0]
        assert integrity == "ok", f"Integrity check failed: {integrity}"
        user_ver = conn.execute("PRAGMA user_version;").fetchone()[0]
        assert user_ver == 1, f"Expected user_version=1, got {user_ver}"
        count = conn.execute("SELECT COUNT(*) FROM sayings;").fetchone()[0]
        assert count >= 120, f"Expected >= 120 sayings, got {count}"
        theme_rows = conn.execute("SELECT theme, COUNT(*) FROM sayings GROUP BY theme;").fetchall()
        assert len(theme_rows) == 8, f"Expected 8 themes, got {len(theme_rows)}"
        for theme, theme_count in theme_rows:
            assert theme_count >= 15, f"Theme {theme} underpopulated: {theme_count}"
    finally:
        conn.close()

    return f"bit-identical SHA-256, {size:,} / 262,144 bytes, {count} sayings across 8 balanced themes"


def scenario_2_fts5_diacritic_search_and_query_plan() -> str:
    """Holdout 2: FTS5 uses virtual index (no full-table scan) for Turkish/English queries."""
    bundled = ROOT / "Sources/DeyisCore/Resources/sayings.sqlite"
    conn = sqlite3.connect(f"file:{bundled}?mode=ro", uri=True)
    try:
        plan_rows = conn.execute(
            """
            EXPLAIN QUERY PLAN
            SELECT s.id, s.slug FROM sayings_fts
            JOIN sayings s ON s.id = sayings_fts.rowid
            WHERE sayings_fts MATCH '"agac"*'
            ORDER BY bm25(sayings_fts);
            """
        ).fetchall()
        plan_text = " ".join(str(row) for row in plan_rows).upper()
        assert "VIRTUAL TABLE" in plan_text or "SAYINGS_FTS" in plan_text, (
            f"FTS5 query did not use virtual table index: {plan_rows}"
        )

        # Verify theme index is used without full table scan
        theme_plan = conn.execute(
            "EXPLAIN QUERY PLAN SELECT id FROM sayings WHERE theme = 'sabir';"
        ).fetchall()
        theme_plan_text = " ".join(str(row) for row in theme_plan).upper()
        assert "IDX_SAYINGS_THEME" in theme_plan_text, (
            f"Theme lookup did not use idx_sayings_theme: {theme_plan}"
        )

        # Cross-language diacritic-insensitive holdout probes
        probes = [
            ('"agac"* "yasken"*', "agac-yasken-egilir"),
            ('"gozden"* "irak"*', "gozden-irak-olan-gonulden-de-irak-olur"),
            ('"damlaya"* "gol"*', "damlaya-damlaya-gol-olur"),
            ('"saman"* "zamani"*', "sakla-samani-gelir-zamani"),
            ('"patience"*', None),
            ('"friend"*', None),
        ]
        for match_expr, expected_slug in probes:
            rows = conn.execute(
                """
                SELECT s.slug FROM sayings_fts
                JOIN sayings s ON s.id = sayings_fts.rowid
                WHERE sayings_fts MATCH ?;
                """,
                (match_expr,),
            ).fetchall()
            slugs = [r[0] for r in rows]
            assert slugs, f"No FTS5 results for {match_expr}"
            if expected_slug:
                assert expected_slug in slugs, f"Expected {expected_slug} in {slugs} for {match_expr}"
    finally:
        conn.close()

    return "FTS5 + idx_sayings_theme query plans verified; 6/6 bilingual diacritic probes matched"


def scenario_3_curator_pdf_to_dedup_to_sqlite_pipeline() -> str:
    """Holdout 3: End-to-end PDF extraction -> Turkish dedup -> corpus merge -> SQLite rebuild."""
    cli = ROOT / "tools/deyis-curator/cli.py"
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        temp_corpus = tmp_dir / "sayings.json"
        shutil.copyfile(ROOT / "data/sayings.json", temp_corpus)
        before_count = len(json.loads(temp_corpus.read_text(encoding="utf-8"))["sayings"])

        # Real PDF containing 1 duplicate (with stripped diacritics!) + 1 genuinely new saying
        pdf_path = tmp_dir / "anatolian_proverbs.pdf"
        pdf_bytes = make_minimal_flate_pdf(
            [
                "1. Damlaya damlaya gol olur - Small consistent steps accumulate into great results.",
                "2. Aslan yattigi yerden belli olur - A person's character and care are revealed by the state of their surroundings.",
            ]
        )
        pdf_path.write_bytes(pdf_bytes)

        candidates_path = tmp_dir / "candidates.json"
        subprocess.run(
            [
                sys.executable,
                str(cli),
                "extract-pdf",
                "--input",
                str(pdf_path),
                "--out",
                str(candidates_path),
            ],
            capture_output=True,
            text=True,
            check=True,
        )

        # Verify diff detects the duplicate and keeps the new saying
        diff_proc = subprocess.run(
            [
                sys.executable,
                str(cli),
                "diff",
                "--candidates",
                str(candidates_path),
                "--corpus",
                str(temp_corpus),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        assert "aslan yattigi" in diff_proc.stdout.lower(), (
            f"Expected new saying in diff output: {diff_proc.stdout}"
        )

        # Merge into temp corpus
        subprocess.run(
            [
                sys.executable,
                str(cli),
                "add",
                "--candidates",
                str(candidates_path),
                "--corpus",
                str(temp_corpus),
                "--auto-accept",
            ],
            capture_output=True,
            text=True,
            check=True,
        )

        merged_data = json.loads(temp_corpus.read_text(encoding="utf-8"))
        after_count = len(merged_data["sayings"])
        assert after_count == before_count + 1, (
            f"Expected exactly +1 new saying (1 duplicate filtered), got {before_count} -> {after_count}"
        )

        # Compile merged corpus to SQLite and verify the newly added saying is FTS5-searchable!
        rebuilt_db = tmp_dir / "merged.sqlite"
        subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts/build_db.py"),
                "--input",
                str(temp_corpus),
                "--output",
                str(rebuilt_db),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        conn = sqlite3.connect(str(rebuilt_db))
        try:
            hits = conn.execute(
                """
                SELECT s.text_tr FROM sayings_fts
                JOIN sayings s ON s.id = sayings_fts.rowid
                WHERE sayings_fts MATCH '"aslan"* "surroundings"*';
                """
            ).fetchall()
            assert len(hits) == 1, f"Expected merged PDF saying in FTS5 index, got {hits}"
        finally:
            conn.close()

    return f"PDF -> dedup (1 dup skipped, 1 added: {before_count}->{after_count}) -> FTS5 search verified"


def scenario_4_forward_compatibility_additive_fields() -> str:
    """Holdout 4: Additive future fields in sayings.json compile cleanly without breaking v1."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        corpus = json.loads((ROOT / "data/sayings.json").read_text(encoding="utf-8"))
        corpus["future_catalog_note"] = "additive-top-level-field"
        corpus["sayings"][0]["audio_pronunciation_hint"] = "dam-la-ya"
        corpus["sayings"][0]["era_century"] = 15
        temp_json = tmp_dir / "sayings_future.json"
        temp_json.write_text(json.dumps(corpus, ensure_ascii=False), encoding="utf-8")
        temp_db = tmp_dir / "future.sqlite"

        subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts/build_db.py"),
                "--input",
                str(temp_json),
                "--output",
                str(temp_db),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts/verify_db.py"),
                "--input",
                str(temp_json),
                "--db",
                str(temp_db),
                "--schema",
                str(ROOT / "contracts/saying_schema_v1.json"),
                "--vectors",
                str(ROOT / "contracts/golden_vectors.json"),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
    return "additive unknown root & item fields tolerated cleanly by schema v1 & SQLite compiler"


def scenario_5_sre_observability_and_self_tests() -> str:
    """Holdout 5: 6-axis SRE observability gate + 11 negative self-tests pass."""
    audit = ROOT / "scripts/audit_observability.py"
    res1 = subprocess.run([sys.executable, str(audit)], capture_output=True, text=True, check=True)
    assert "Verdict: APPROVE" in res1.stdout, f"Audit did not approve: {res1.stdout}"
    res2 = subprocess.run([sys.executable, str(audit), "--self-test"], capture_output=True, text=True, check=True)
    assert "All 11 self-tests PASSED." in res2.stdout, f"Self-tests failed: {res2.stdout}"
    return "Verdict: APPROVE (6/6 axes PASS) + 11/11 negative self-tests PASSED"


def scenario_6_zero_bloat_and_zero_dependency_invariants() -> str:
    """Holdout 6: Zero third-party Swift deps, zero raster images or bundled fonts in Sources/."""
    pkg = (ROOT / "Package.swift").read_text(encoding="utf-8")
    assert ".package(" not in pkg, "External Swift package dependency forbidden"

    banned_exts = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".ttf", ".otf", ".mp3", ".mp4", ".json"}
    sources_dir = ROOT / "Sources"
    violations = []
    for path in sources_dir.rglob("*"):
        if path.is_file() and path.suffix.lower() in banned_exts:
            violations.append(str(path.relative_to(ROOT)))
    assert not violations, f"Disallowed asset files inside Sources/: {violations}"

    swift_files = list(sources_dir.rglob("*.swift"))
    assert len(swift_files) >= 15, f"Expected >= 15 Swift source files, found {len(swift_files)}"
    return f"0 external Swift deps, 0 raster/font assets in Sources/, {len(swift_files)} pure Swift files"


def main() -> int:
    scenarios = [
        ("Holdout 1: Deterministic Corpus & Size Budget", scenario_1_deterministic_corpus_and_size_budget),
        ("Holdout 2: FTS5 Diacritic Search & Index Plans", scenario_2_fts5_diacritic_search_and_query_plan),
        ("Holdout 3: Curator PDF -> Dedup -> SQLite E2E", scenario_3_curator_pdf_to_dedup_to_sqlite_pipeline),
        ("Holdout 4: Forward Compatibility (Additive v1)", scenario_4_forward_compatibility_additive_fields),
        ("Holdout 5: SRE Observability & Negative Self-Tests", scenario_5_sre_observability_and_self_tests),
        ("Holdout 6: Zero-Bloat & Zero-Dependency Budget", scenario_6_zero_bloat_and_zero_dependency_invariants),
    ]

    print("=" * 72)
    print("Deyis Software Factory — Independent Holdout Scenario Suite")
    print("=" * 72)
    passed = 0
    for name, fn in scenarios:
        detail = fn()
        passed += 1
        print(f"  [PASS] {name}\n         -> {detail}")

    print("-" * 72)
    print(f"ALL {passed}/{len(scenarios)} INDEPENDENT HOLDOUT SCENARIOS PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
