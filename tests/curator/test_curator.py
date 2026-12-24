"""Comprehensive offline Digital Twin test suite for tools/deyis-curator.

ZERO live network calls are made during tests. All HTTP endpoints use
deterministic local fixtures via PoliteHttpClient's injectable `fetcher`, and
PDF extraction is verified against a real generated PDF with a zlib-compressed
`/FlateDecode` stream.
"""

from __future__ import annotations

import contextlib
import io
import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
import urllib.parse
import zlib
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
CURATOR_DIR = REPO_ROOT / "tools" / "deyis-curator"
if str(CURATOR_DIR) not in sys.path:
    sys.path.insert(0, str(CURATOR_DIR))

import cli  # noqa: E402
import merger  # noqa: E402
import normalizer  # noqa: E402
import pdf_extractor  # noqa: E402
import scrapers  # noqa: E402


def _build_minimal_flate_pdf(
    literal_lines: list[str],
    tj_array_tokens: list[str | int] | None = None,
    hex_line: str | None = None,
) -> bytes:
    """Generate a real valid minimal PDF with a zlib-compressed /FlateDecode stream."""
    stream_cmds: list[bytes] = [b"BT\n/F1 12 Tf\n72 720 Td\n"]

    for idx, line in enumerate(literal_lines):
        if idx > 0:
            stream_cmds.append(b"0 -16 Td\n")
        escaped = (
            line.replace("\\", "\\\\")
            .replace("(", "\\(")
            .replace(")", "\\)")
            .encode("utf-8")
        )
        stream_cmds.append(b"(" + escaped + b") Tj\n")

    if tj_array_tokens:
        stream_cmds.append(b"0 -16 Td\n[")
        for tok in tj_array_tokens:
            if isinstance(tok, int):
                stream_cmds.append(f" {tok} ".encode("ascii"))
            else:
                esc = tok.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
                stream_cmds.append(b"(" + esc.encode("utf-8") + b")")
        stream_cmds.append(b"] TJ\n")

    if hex_line:
        stream_cmds.append(b"0 -16 Td\n")
        utf16 = (b"\xfe\xff" + hex_line.encode("utf-16-be")).hex().upper().encode("ascii")
        stream_cmds.append(b"<" + utf16 + b"> Tj\n")

    stream_cmds.append(b"ET\n")
    raw_content = b"".join(stream_cmds)
    compressed = zlib.compress(raw_content)

    objects: list[bytes] = [
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
        (
            b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            b"/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n"
        ),
        (
            f"4 0 obj\n<< /Length {len(compressed)} /Filter /FlateDecode >>\nstream\n".encode(
                "ascii"
            )
            + compressed
            + b"\nendstream\nendobj\n"
        ),
        b"5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n",
    ]

    pdf = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets: list[int] = [0]
    for obj in objects:
        offsets.append(len(pdf))
        pdf.extend(obj)

    xref_pos = len(pdf)
    pdf.extend(f"xref\n0 {len(objects) + 1}\n".encode("ascii"))
    pdf.extend(b"0000000000 65535 f \n")
    for off in offsets[1:]:
        pdf.extend(f"{off:010d} 00000 n \n".encode("ascii"))

    pdf.extend(
        (
            f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
            f"startxref\n{xref_pos}\n%%EOF\n"
        ).encode("ascii")
    )
    return bytes(pdf)


def _sample_corpus(sayings: list[dict[str, Any]] | None = None) -> dict[str, Any]:
    if sayings is not None:
        return {"schema_version": 1, "sayings": sayings}
    return {
        "schema_version": 1,
        "sayings": [
            {
                "id": 1,
                "slug": "damlaya-damlaya-gol-olur",
                "text_tr": "Damlaya damlaya göl olur.",
                "literal_en": "Drop by drop, a lake forms.",
                "meaning_tr": "Küçük birikimler sabırla bir araya geldiğinde büyük sonuçlar doğurur.",
                "meaning_en": "Small consistent efforts accumulate into great results over time.",
                "origin_tr": "Anadolu tarım ve su kültüründen gelen klasik bir sabır atasözüdür.",
                "origin_en": "A classic Anatolian proverb rooted in rural patience and water imagery.",
                "example_tr": "Her gün biraz kenara koyarsan damlaya damlaya göl olur.",
                "example_en": "If you save a little every day, drop by drop a lake forms.",
                "theme": "sabir",
                "kind": "atasozu",
                "moods": ["patience", "effort"],
                "related_ids": [2],
            },
            {
                "id": 2,
                "slug": "agac-yasken-egilir",
                "text_tr": "Ağaç yaşken eğilir.",
                "literal_en": "A tree bends while it is young.",
                "meaning_tr": "İnsanlar küçük yaşta kolayca eğitilir ve alışkanlık kazanır.",
                "meaning_en": "People learn and shape good habits most easily while young.",
                "origin_tr": "Bağcılık ve fidan yetiştiriciliğinden doğan köklü bir Anadolu sözüdür.",
                "origin_en": "Derived from Anatolian orchard cultivation and sapling training.",
                "example_tr": "Çocuklara okuma alışkanlığı erken verilmeli, ağaç yaşken eğilir.",
                "example_en": "Children should build reading habits early; a tree bends while young.",
                "theme": "bilgelik",
                "kind": "atasozu",
                "moods": ["wise_words", "fresh_start"],
                "related_ids": [1],
            },
        ],
    }


class TestNormalizer(unittest.TestCase):
    """Verify Turkish diacritic folding against contracts/golden_vectors.json."""

    def test_golden_vectors_exact_match(self) -> None:
        vectors_path = REPO_ROOT / "contracts" / "golden_vectors.json"
        data = json.loads(vectors_path.read_text(encoding="utf-8"))
        vectors = data["turkish_normalization_vectors"]
        self.assertGreaterEqual(len(vectors), 7)

        for vec in vectors:
            actual = normalizer.normalize_turkish(vec["input"])
            self.assertEqual(
                actual,
                vec["expected"],
                f"Failed golden vector for input={vec['input']!r}",
            )

    def test_slug_generation_and_collision_handling(self) -> None:
        self.assertEqual(
            normalizer.generate_slug("Ağaç yaşken eğilir."),
            "agac-yasken-egilir",
        )
        self.assertEqual(
            normalizer.generate_slug("Gözden ırak olan gönülden de ırak olur."),
            "gozden-irak-olan-gonulden-de-irak-olur",
        )
        # Collision resolution
        existing = {"agac-yasken-egilir", "agac-yasken-egilir-2"}
        self.assertEqual(
            normalizer.generate_slug("Ağaç yaşken eğilir.", existing_slugs=existing),
            "agac-yasken-egilir-3",
        )
        # Length bounds (3..96)
        long_text = " ".join(["sabırla"] * 30)
        long_slug = normalizer.generate_slug(long_text, max_length=96)
        self.assertLessEqual(len(long_slug), 96)
        self.assertGreaterEqual(len(long_slug), 3)
        self.assertRegex(long_slug, r"^[a-z0-9-]+$")

        short_slug = normalizer.generate_slug("Su")
        self.assertGreaterEqual(len(short_slug), 3)
        self.assertRegex(short_slug, r"^[a-z0-9-]+$")

    def test_similarity_ratio(self) -> None:
        self.assertEqual(
            normalizer.similarity_ratio("Ağaç yaşken eğilir.", "AGAC YASKEN EGILIR"),
            1.0,
        )
        fuzzy = normalizer.similarity_ratio(
            "Damlaya damlaya göl olur.",
            "Damlaya damlaya göl olurmuş.",
        )
        self.assertGreaterEqual(fuzzy, 0.85)
        self.assertLess(fuzzy, 1.0)
        distinct = normalizer.similarity_ratio(
            "Damlaya damlaya göl olur.",
            "Dost kara günde belli olur.",
        )
        self.assertLess(distinct, 0.5)


class TestPoliteHttpClient(unittest.TestCase):
    """Verify User-Agent, rate limiting, and exponential retry on 429/503."""

    def test_user_agent_and_retries_on_429_and_503(self) -> None:
        calls: list[tuple[str, dict[str, str]]] = []
        sleeps: list[float] = []
        responses = [
            (429, {"retry-after": "2"}, b"Too Many Requests"),
            (503, {}, b"Service Unavailable"),
            (200, {"content-type": "application/json"}, b'{"ok": true}'),
        ]

        def fake_fetcher(
            url: str, headers: dict[str, str], timeout: float
        ) -> tuple[int, dict[str, str], bytes]:
            calls.append((url, dict(headers)))
            return responses.pop(0)

        client = scrapers.PoliteHttpClient(
            delay=0.0,
            max_retries=3,
            backoff_base=0.5,
            fetcher=fake_fetcher,
            sleep_fn=sleeps.append,
        )
        result = client.get_json("https://example.org/api")
        self.assertEqual(result, {"ok": True})
        self.assertEqual(len(calls), 3)
        self.assertTrue(calls[0][1]["User-Agent"].startswith("DeyisCurator/1.0"))
        # Retry 1 honored Retry-After: 2; Retry 2 used backoff_base * 2^1 = 1.0
        self.assertEqual(sleeps, [2.0, 1.0])

    def test_per_host_rate_limit_and_non_retryable_404(self) -> None:
        sleeps: list[float] = []
        fake_now = [100.0]

        def fake_clock() -> float:
            return fake_now[0]

        def fake_sleep(seconds: float) -> None:
            sleeps.append(seconds)
            fake_now[0] += seconds

        def fake_fetcher(
            url: str, headers: dict[str, str], timeout: float
        ) -> tuple[int, dict[str, str], bytes]:
            if "missing" in url:
                return 404, {}, b"Not Found"
            return 200, {}, b"ok"

        client = scrapers.PoliteHttpClient(
            delay=0.5,
            max_retries=2,
            fetcher=fake_fetcher,
            sleep_fn=fake_sleep,
            clock_fn=fake_clock,
        )
        client.get_text("https://example.org/a")
        fake_now[0] += 0.2
        client.get_text("https://example.org/b")
        self.assertEqual(len(sleeps), 1)
        self.assertAlmostEqual(sleeps[0], 0.3, places=5)

        with self.assertRaises(scrapers.HttpError) as ctx:
            client.get_text("https://example.org/missing")
        self.assertEqual(ctx.exception.status, 404)


class TestScrapers(unittest.TestCase):
    """Test all 6 scraper/discoverer adapters with deterministic mocked payloads."""

    def _make_client(self, routes: dict[str, tuple[int, bytes]]) -> scrapers.PoliteHttpClient:
        def fake_fetcher(
            url: str, headers: dict[str, str], timeout: float
        ) -> tuple[int, dict[str, str], bytes]:
            for pattern, (status, body) in routes.items():
                if pattern in url:
                    return status, {}, body
            return 404, {}, f"No mock route for {url}".encode("utf-8")

        return scrapers.PoliteHttpClient(delay=0.0, fetcher=fake_fetcher, sleep_fn=lambda _: None)

    def test_wikiquote_en_scraper(self) -> None:
        wikitext = """
== Proverbs ==
* ''[[Sakla samanı]], gelir zamanı.''<ref>Ref 1</ref>
** Literal: Save the hay, its time will come.
** Meaning: Even modest things kept carefully become valuable when needed.
* {{lang|tr|Dost kara günde belli olur.}}
** Translation: A friend is revealed on a dark day.
** English equivalent: A friend in need is a friend indeed.
* Emeksiz yemek olmaz — No food without effort.

== See also ==
* [[Proverbs]]
"""
        payload = json.dumps({"parse": {"wikitext": {"*": wikitext}}}).encode("utf-8")
        client = self._make_client({"en.wikiquote.org/w/api.php": (200, payload)})
        cands = scrapers.WikiquoteEnScraper(client).scrape()

        self.assertEqual(len(cands), 3)
        self.assertEqual(cands[0].text_tr, "Sakla samanı, gelir zamanı.")
        self.assertEqual(cands[0].literal_en, "Save the hay, its time will come.")
        self.assertIn("modest things", cands[0].meaning_en)
        self.assertEqual(cands[0].license, "CC BY-SA 4.0")
        self.assertEqual(cands[1].text_tr, "Dost kara günde belli olur.")
        self.assertEqual(cands[1].meaning_en, "A friend in need is a friend indeed.")
        self.assertEqual(cands[2].text_tr, "Emeksiz yemek olmaz")

    def test_wikiquote_en_ignores_pop_culture_and_source_sub_bullets(self) -> None:
        wikitext = """
== A ==
* ''Al elmaya taş atan çok olur.''
** English equivalent: No enemies is a sign that fortune has forgotten you.
** "Heh, heh... Thanks... You're nice. Umm... Can I ask... a question?"
** Said by Child wearing Gyorg's mask in ''Majora's Mask'' (2000), directed by Eiji Aonuma
** Source: Yurtbaşı (1993)
* ''Demir tavında dövülür.''
** ''You should hammer your iron when it is glowing hot.''
** Figurative: Act at the right moment while conditions are favorable.
* ''İt ürür, kervan yürür.''
** Literally: The dog barks, the caravan walks on.
** Explanation: Critics may complain, yet steady work moves forward.
** "Unrelated commentary quote that must never overwrite literal or meaning."
* ''Gözden ırak olan gönülden de ırak olur.''
** "A quoted commentary line right below the proverb should not be treated as literal."
"""
        payload = json.dumps({"parse": {"wikitext": {"*": wikitext}}}).encode("utf-8")
        client = self._make_client({"en.wikiquote.org/w/api.php": (200, payload)})
        cands = scrapers.WikiquoteEnScraper(client).scrape()

        self.assertEqual(len(cands), 4)

        al_elma = cands[0]
        self.assertEqual(al_elma.text_tr, "Al elmaya taş atan çok olur.")
        self.assertEqual(al_elma.literal_en, "")
        self.assertEqual(
            al_elma.meaning_en,
            "No enemies is a sign that fortune has forgotten you.",
        )
        self.assertNotIn("Heh, heh", al_elma.literal_en)
        self.assertNotIn("Heh, heh", al_elma.meaning_en)
        self.assertNotIn("Majora", al_elma.literal_en)
        self.assertNotIn("Yurtbaşı", al_elma.literal_en)

        demir = cands[1]
        self.assertEqual(demir.literal_en, "You should hammer your iron when it is glowing hot.")
        self.assertEqual(
            demir.meaning_en,
            "Act at the right moment while conditions are favorable.",
        )

        it_urur = cands[2]
        self.assertEqual(it_urur.literal_en, "The dog barks, the caravan walks on.")
        self.assertEqual(
            it_urur.meaning_en,
            "Critics may complain, yet steady work moves forward.",
        )

        gozden = cands[3]
        self.assertEqual(gozden.literal_en, "")
        self.assertEqual(gozden.meaning_en, "")

    def test_wikiquote_tr_scraper(self) -> None:
        wikitext = """
== A ==
* '''Acele işe şeytan karışır.'''
** Anlamı: Düşünmeden, çabucak yapılan işlerde hata çıkar.
** Örnek: Yavaş git, acele işe şeytan karışır.
* [[Büyük lokma ye]], büyük söz söyleme: İnsanın yerine getiremeyeceği iddialarda bulunmaması gerekir.

== Ayrıca bakınız ==
* [[Deyimler]]
"""
        payload = json.dumps({"parse": {"wikitext": {"*": wikitext}}}).encode("utf-8")
        client = self._make_client({"tr.wikiquote.org/w/api.php": (200, payload)})
        cands = scrapers.WikiquoteTrScraper(client).scrape()

        self.assertEqual(len(cands), 2)
        self.assertEqual(cands[0].text_tr, "Acele işe şeytan karışır.")
        self.assertIn("hata çıkar", cands[0].meaning_tr)
        self.assertIn("Yavaş git", cands[0].example_tr)
        self.assertEqual(cands[1].text_tr, "Büyük lokma ye, büyük söz söyleme")
        self.assertIn("iddialarda", cands[1].meaning_tr)

    def test_wiktionary_tr_scraper(self) -> None:
        cat_payload = json.dumps(
            {
                "query": {
                    "categorymembers": [
                        {"title": "Gözden düşmek"},
                        {"title": "Etekleri zil çalmak"},
                    ]
                }
            }
        ).encode("utf-8")
        page1 = json.dumps(
            {
                "parse": {
                    "wikitext": {
                        "*": "== Türkçe ==\n=== Deyim ===\n# Eski değerini, güvenini yitirmek.\n#: Bu davranışıyla herkesin gözünden düştü."
                    }
                }
            }
        ).encode("utf-8")
        page2 = json.dumps(
            {
                "parse": {
                    "wikitext": {
                        "*": "== Türkçe ==\n=== Deyim ===\n# Çok sevinmek, heyecanlanmak.\n#: Haberi alınca etekleri zil çaldı."
                    }
                }
            }
        ).encode("utf-8")

        def fake_fetcher(
            url: str, headers: dict[str, str], timeout: float
        ) -> tuple[int, dict[str, str], bytes]:
            if "categorymembers" in url:
                return 200, {}, cat_payload
            if urllib.parse.quote("Gözden düşmek") in url or "G%C3%B6zden" in url:
                return 200, {}, page1
            if "Etekleri" in url:
                return 200, {}, page2
            return 404, {}, b""

        client = scrapers.PoliteHttpClient(delay=0.0, fetcher=fake_fetcher, sleep_fn=lambda _: None)
        cands = scrapers.WiktionaryTrScraper(client).scrape(kind="deyim", limit=5)

        self.assertEqual(len(cands), 2)
        self.assertEqual(cands[0].kind, "deyim")
        self.assertEqual(cands[0].text_tr, "Gözden düşmek")
        self.assertIn("güvenini yitirmek", cands[0].meaning_tr)
        self.assertIn("gözünden düştü", cands[0].example_tr)
        self.assertEqual(cands[1].text_tr, "Etekleri zil çalmak")

    def test_tdk_scraper(self) -> None:
        tdk_payload = json.dumps(
            [
                {
                    "soz_id": "101",
                    "sozum": "Sabreden derviş muradına ermiş",
                    "anlami": "<i>Sabırla</i> bekleyen ve çalışan kimse sonunda amacına ulaşır.",
                    "turu2": "Atasözü",
                },
                {
                    "soz_id": "102",
                    "sozum": "Sabrı taşmak",
                    "anlami": "Artık katlanamayacak duruma gelmek.",
                    "turu2": "Deyim",
                },
            ]
        ).encode("utf-8")
        client = self._make_client({"sozluk.gov.tr/atasozu": (200, tdk_payload)})
        cands = scrapers.TdkScraper(client).scrape(query="sabır")

        self.assertEqual(len(cands), 2)
        self.assertEqual(cands[0].kind, "atasozu")
        self.assertNotIn("<i>", cands[0].meaning_tr)
        self.assertIn("amacına ulaşır", cands[0].meaning_tr)
        self.assertEqual(cands[1].kind, "deyim")
        self.assertEqual(cands[1].text_tr, "Sabrı taşmak")

    def test_generic_html_scraper(self) -> None:
        html_doc = """
<!doctype html>
<html>
<head><script>var ignored = "Foo: Bar baz qux";</script></head>
<body>
  <dl>
    <dt>Komşu komşunun külüne muhtaçtır.</dt>
    <dd>Komşular en küçük işlerde bile birbirlerinin yardımına gereksinim duyarlar.</dd>
  </dl>
  <table>
    <tr><th>Proverb</th><th>Literal</th><th>Meaning</th></tr>
    <tr>
      <td>Tatlı dil yılanı deliğinden çıkarır.</td>
      <td>A sweet tongue draws the snake from its hole.</td>
      <td>Kind and gentle words can soften even the hardest heart.</td>
    </tr>
  </table>
  <ul>
    <li>1. İşleyen demir pas tutmaz — Working iron never gathers rust and stays sharp.</li>
    <li>Üzüm üzüme baka baka kararır: İnsanlar birlikte yaşadıkları kimselerin huylarını alırlar.</li>
  </ul>
</body>
</html>
"""
        client = self._make_client({"example.org/proverbs": (200, html_doc.encode("utf-8"))})
        cands = scrapers.GenericHtmlScraper(client).scrape("https://example.org/proverbs")

        self.assertEqual(len(cands), 4)
        by_norm = {normalizer.normalize_turkish(c.text_tr): c for c in cands}
        self.assertIn("komsu komsunun kulune muhtactir", by_norm)
        self.assertIn("yardımına gereksinim", by_norm["komsu komsunun kulune muhtactir"].meaning_tr)
        self.assertIn("tatli dil yilani deliginden cikarir", by_norm)
        self.assertIn(
            "sweet tongue",
            by_norm["tatli dil yilani deliginden cikarir"].literal_en.lower(),
        )
        self.assertIn("isleyen demir pas tutmaz", by_norm)
        self.assertIn("Working iron", by_norm["isleyen demir pas tutmaz"].meaning_en)
        self.assertIn("uzum uzume baka baka kararir", by_norm)

    def test_online_pdf_discoverer(self) -> None:
        archive_payload = json.dumps(
            {
                "response": {
                    "docs": [
                        {
                            "identifier": "turkishproverbs00unkngoog",
                            "title": "Turkish Proverbs Translated into English",
                            "year": "1880",
                            "format": ["Text PDF", "DjVuTXT"],
                            "licenseurl": "http://creativecommons.org/publicdomain/mark/1.0/",
                            "description": "Historical bilingual Turkish proverbs.",
                        }
                    ]
                }
            }
        ).encode("utf-8")
        commons_payload = json.dumps(
            {
                "query": {
                    "pages": {
                        "42": {
                            "title": "File:Turkish_Proverbs_1880.pdf",
                            "imageinfo": [
                                {
                                    "url": "https://upload.wikimedia.org/wikipedia/commons/a/ab/Turkish_Proverbs_1880.pdf",
                                    "descriptionurl": "https://commons.wikimedia.org/wiki/File:Turkish_Proverbs_1880.pdf",
                                    "extmetadata": {
                                        "LicenseShortName": {"value": "Public domain"},
                                        "DateTimeOriginal": {"value": "1880"},
                                        "ImageDescription": {"value": "Turkish proverbs scan."},
                                    },
                                }
                            ],
                        }
                    }
                }
            }
        ).encode("utf-8")

        client = self._make_client(
            {
                "archive.org/advancedsearch.php": (200, archive_payload),
                "commons.wikimedia.org/w/api.php": (200, commons_payload),
            }
        )
        docs = scrapers.OnlinePdfDiscoverer(client).discover(query="Turkish proverbs", limit=6)

        self.assertEqual(len(docs), 2)
        sources = {d.source for d in docs}
        self.assertEqual(sources, {"Internet Archive", "Wikimedia Commons"})
        ia_doc = next(d for d in docs if d.source == "Internet Archive")
        self.assertEqual(ia_doc.year, "1880")
        self.assertTrue(ia_doc.download_url.endswith("turkishproverbs00unkngoog.pdf"))
        self.assertTrue(ia_doc.text_url.endswith("turkishproverbs00unkngoog_djvu.txt"))


class TestPdfExtractor(unittest.TestCase):
    """Test real /FlateDecode PDF extraction (stdlib fallback) & Archive.org resolution."""

    def test_real_flate_pdf_stdlib_extraction_and_parsing(self) -> None:
        pdf_bytes = _build_minimal_flate_pdf(
            literal_lines=[
                "1. Gülü seven dikenine katlanır. — Whoever loves the rose endures its thorns.",
                "2. Ak akçe kara gün içindir. (Saved silver coin is for a dark day.)",
                "Save money during prosperous days so you are ready for hardship.",
            ],
            tj_array_tokens=[
                "3. Bir",
                -220,
                "elin nesi var, iki elin sesi var.",
                -240,
                "— Two hands working together achieve far more than one.",
            ],
            hex_line="4. Sabır acıdır, meyvesi tatlıdır. — Patience is bitter, yet its fruit is sweet.",
        )

        text, backend = pdf_extractor.extract_text_from_pdf_bytes(
            pdf_bytes, prefer_external=False
        )
        self.assertEqual(backend, "stdlib-flate")
        self.assertIn("Gülü seven dikenine katlanır.", text)
        self.assertIn("Ak akçe kara gün içindir.", text)
        self.assertIn("Bir elin nesi var", text)
        self.assertIn("Sabır acıdır, meyvesi tatlıdır.", text)

        cands = pdf_extractor.parse_proverbs_from_text(
            text, source_name="Test PDF", source_url="file://test.pdf", license_str="Public Domain"
        )
        self.assertEqual(len(cands), 4)
        norms = [normalizer.normalize_turkish(c.text_tr) for c in cands]
        self.assertIn("gulu seven dikenine katlanir", norms)
        self.assertIn("sabir acidir meyvesi tatlidir", norms)

    def test_extract_from_local_pdf_remote_url_and_archive_id(self) -> None:
        pdf_bytes = _build_minimal_flate_pdf(
            literal_lines=[
                "1. Balık baştan kokar. — A fish rots from the head down.",
                "2. Rüzgar eken fırtına biçer. — Whoever sows the wind reaps the whirlwind.",
            ]
        )

        with tempfile.TemporaryDirectory() as tmpdir:
            pdf_path = Path(tmpdir) / "proverbs.pdf"
            pdf_path.write_bytes(pdf_bytes)

            local_text, local_meta = pdf_extractor.extract_from_input(
                str(pdf_path), prefer_external=False
            )
            self.assertEqual(local_meta["backend"], "stdlib-flate")
            self.assertIn("Balık baştan kokar.", local_text)

        # Remote URL + Archive.org ID via mocked PoliteHttpClient
        ia_meta = json.dumps(
            {
                "metadata": {
                    "title": "Turkish Proverbs (1880)",
                    "licenseurl": "Public Domain",
                },
                "files": [
                    {"name": "turkishproverbs00unkngoog_djvu.txt"},
                    {"name": "turkishproverbs00unkngoog.pdf"},
                ],
            }
        ).encode("utf-8")
        ia_txt = (
            "1. Vakitsiz öten horozun başını keserler.\n"
            "The rooster that crows out of season loses its head.\n\n"
            "2. Ne ekersen onu biçersin. — You reap whatever you sow.\n"
        ).encode("utf-8")

        def fake_fetcher(
            url: str, headers: dict[str, str], timeout: float
        ) -> tuple[int, dict[str, str], bytes]:
            if url == "https://example.org/sample.pdf":
                return 200, {}, pdf_bytes
            if "archive.org/metadata/turkishproverbs00unkngoog" in url:
                return 200, {}, ia_meta
            if "turkishproverbs00unkngoog_djvu.txt" in url:
                return 200, {}, ia_txt
            return 404, {}, b""

        client = scrapers.PoliteHttpClient(delay=0.0, fetcher=fake_fetcher, sleep_fn=lambda _: None)

        remote_text, remote_meta = pdf_extractor.extract_from_input(
            "https://example.org/sample.pdf", client=client, prefer_external=False
        )
        self.assertEqual(remote_meta["backend"], "stdlib-flate")
        self.assertIn("Rüzgar eken fırtına biçer.", remote_text)

        ia_text, ia_meta_out = pdf_extractor.extract_from_input(
            "turkishproverbs00unkngoog", client=client, prefer_external=False
        )
        self.assertEqual(ia_meta_out["backend"], "archive-djvu-txt")
        self.assertEqual(
            ia_meta_out["source_url"], "https://archive.org/details/turkishproverbs00unkngoog"
        )
        ia_cands = pdf_extractor.parse_proverbs_from_text(ia_text)
        self.assertEqual(len(ia_cands), 2)


class TestMergerAndValidation(unittest.TestCase):
    """Test deduplication, auto-classification, provenance, validation, and rebuild."""

    def test_exact_fuzzy_and_batch_dedup_and_merge(self) -> None:
        corpus = _sample_corpus()
        candidates = [
            # Exact duplicate (different punctuation/diacritics)
            scrapers.Candidate(text_tr="Agac yasken egilir", meaning_en="Duplicate tree saying."),
            # Fuzzy near-duplicate (>= 0.85 against "Damlaya damlaya göl olur.")
            scrapers.Candidate(text_tr="Damlaya damlaya göl olurmuş.", meaning_en="Near dup."),
            # Brand new atasozu (only Turkish meaning provided -> verify English fallbacks)
            scrapers.Candidate(
                text_tr="Dost kara günde belli olur.",
                meaning_tr="Gerçek dostlar insanın zor ve sıkıntılı zamanlarında ortaya çıkar.",
                source_name="Vikisöz (Turkish Wikiquote)",
                source_url="https://tr.wikiquote.org/wiki/Atas%C3%B6zleri",
                license="CC BY-SA 4.0",
            ),
            # Internal duplicate of the candidate just above
            scrapers.Candidate(text_tr="Dost kara gunde belli olur"),
            # Brand new deyim (infinitive -mak -> auto-inferred as 'deyim')
            scrapers.Candidate(
                text_tr="Gözden düşmek",
                meaning_en="To lose favor, respect, or trust in someone's eyes.",
                source_name="Vikisözlük",
                source_url="https://tr.wiktionary.org/wiki/G%C3%B6zden_d%C3%BC%C5%9Fmek",
                license="CC BY-SA 4.0",
            ),
        ]

        updated, added, report = merger.merge_candidates_into_corpus(
            corpus, candidates, fuzzy_threshold=0.85
        )
        self.assertEqual(len(report.exact_duplicates), 1)
        self.assertEqual(len(report.fuzzy_duplicates), 1)
        self.assertEqual(len(report.internal_duplicates), 1)
        self.assertEqual(len(added), 2)
        self.assertEqual(len(updated["sayings"]), 4)

        dost_rec = added[0]
        self.assertEqual(dost_rec["id"], 3)
        self.assertEqual(dost_rec["slug"], "dost-kara-gunde-belli-olur")
        self.assertEqual(dost_rec["theme"], "dostluk")
        self.assertEqual(dost_rec["kind"], "atasozu")
        self.assertIn("friendship", dost_rec["moods"])
        self.assertEqual(dost_rec["source_name"], "Vikisöz (Turkish Wikiquote)")
        self.assertEqual(dost_rec["license"], "CC BY-SA 4.0")
        self.assertNotIn(3, dost_rec["related_ids"])

        deyim_rec = added[1]
        self.assertEqual(deyim_rec["id"], 4)
        self.assertEqual(deyim_rec["kind"], "deyim")

        # Validate per-item schema compliance
        errors = merger.validate_corpus(
            updated,
            schema_path=REPO_ROOT / "contracts" / "saying_schema_v1.json",
            enforce_min_items=False,
        )
        self.assertEqual(errors, [])

    def test_validate_corpus_catches_contract_violations(self) -> None:
        bad_corpus = _sample_corpus()
        # Self-referencing related_id + invalid theme + short meaning_tr
        bad_corpus["sayings"][0]["related_ids"] = [1]
        bad_corpus["sayings"][0]["theme"] = "invalid_theme"
        bad_corpus["sayings"][0]["meaning_tr"] = "kısa"
        bad_corpus["sayings"][1]["slug"] = "Invalid Slug!"

        errors = merger.validate_corpus(bad_corpus, enforce_min_items=True)
        joined = "\n".join(errors)
        self.assertIn("at least 120 sayings", joined)
        self.assertIn("cannot reference self", joined)
        self.assertIn("invalid value 'invalid_theme'", joined)
        self.assertIn("meaning_tr", joined)
        self.assertIn("does not match", joined)

    def test_rebuild_database_with_mock_scripts_and_missing_scripts(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp_root = Path(tmpdir)
            corpus_path = tmp_root / "data" / "sayings.json"
            merger.save_corpus(_sample_corpus(), corpus_path)

            # 1. Gracefully skips when scripts/build_db.py is absent
            res_missing = merger.rebuild_database(tmp_root, corpus_path)
            self.assertFalse(res_missing["rebuilt"])

            # 2. Invokes build_db.py & verify_db.py and reports size vs 256 KB budget
            scripts_dir = tmp_root / "scripts"
            scripts_dir.mkdir(parents=True)
            (scripts_dir / "build_db.py").write_text(
                "import argparse, pathlib\n"
                "p = argparse.ArgumentParser()\n"
                "p.add_argument('--input'); p.add_argument('--output')\n"
                "a = p.parse_args()\n"
                "out = pathlib.Path(a.output)\n"
                "out.parent.mkdir(parents=True, exist_ok=True)\n"
                "out.write_bytes(b'SQLite format 3\\x00' + b'0' * 4080)\n",
                encoding="utf-8",
            )
            (scripts_dir / "verify_db.py").write_text(
                "import sys; sys.exit(0)\n",
                encoding="utf-8",
            )
            res_ok = merger.rebuild_database(tmp_root, corpus_path)
            self.assertTrue(res_ok["rebuilt"])
            self.assertTrue(res_ok["verified"])
            self.assertEqual(res_ok["size_bytes"], 4096)
            self.assertTrue(res_ok["within_budget"])


class TestCliEndToEnd(unittest.TestCase):
    """Test CLI subcommands end-to-end (sources, extract-pdf, diff, add, add-manual)."""

    def test_cli_sources_subprocess_and_executable_wrapper(self) -> None:
        proc = subprocess.run(
            [sys.executable, str(CURATOR_DIR / "cli.py"), "sources", "--json"],
            capture_output=True,
            text=True,
            check=True,
        )
        catalog = json.loads(proc.stdout)
        ids = {s["id"] for s in catalog["sources"]}
        self.assertIn("wikiquote-en", ids)
        self.assertIn("wikiquote-tr", ids)
        self.assertIn("wiktionary-tr", ids)
        self.assertIn("tdk", ids)
        self.assertIn("archive-org-turkish-proverbs-1880", ids)
        self.assertIn("wikimedia-commons-pdfs", ids)

        wrapper = CURATOR_DIR / "deyis-curator"
        mode = wrapper.stat().st_mode
        self.assertTrue(bool(mode & stat.S_IXUSR), "deyis-curator wrapper must be executable")
        proc_wrap = subprocess.run(
            [str(wrapper), "sources"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertIn("Wikiquote (English)", proc_wrap.stdout)

    def test_cli_extract_pdf_diff_and_add_auto_accept(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            corpus_path = tmp / "sayings.json"
            merger.save_corpus(_sample_corpus(), corpus_path)

            pdf_path = tmp / "collection.pdf"
            pdf_path.write_bytes(
                _build_minimal_flate_pdf(
                    literal_lines=[
                        "1. Damlaya damlaya göl olur. — Drop by drop a lake forms.",
                        "2. Sakla samanı, gelir zamanı. — Save the hay, its time will come.",
                        "3. Emeksiz yemek olmaz. — There is no meal without effort.",
                    ]
                )
            )
            cands_path = tmp / "candidates.json"

            # extract-pdf
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = cli.main(
                    [
                        "extract-pdf",
                        "--input",
                        str(pdf_path),
                        "--no-external",
                        "--out",
                        str(cands_path),
                    ]
                )
            self.assertEqual(rc, 0)
            self.assertTrue(cands_path.exists())

            # diff --json
            diff_buf = io.StringIO()
            with contextlib.redirect_stdout(diff_buf):
                rc_diff = cli.main(
                    [
                        "diff",
                        "--candidates",
                        str(cands_path),
                        "--corpus",
                        str(corpus_path),
                        "--json",
                    ]
                )
            self.assertEqual(rc_diff, 0)
            diff_data = json.loads(diff_buf.getvalue())
            self.assertEqual(diff_data["new_count"], 2)
            self.assertEqual(diff_data["exact_duplicate_count"], 1)

            # add --auto-accept
            add_buf = io.StringIO()
            with contextlib.redirect_stdout(add_buf):
                rc_add = cli.main(
                    [
                        "add",
                        "--candidates",
                        str(cands_path),
                        "--corpus",
                        str(corpus_path),
                        "--auto-accept",
                    ]
                )
            self.assertEqual(rc_add, 0)
            merged_corpus = merger.load_corpus(corpus_path)
            self.assertEqual(len(merged_corpus["sayings"]), 4)
            self.assertEqual(
                merger.validate_corpus(merged_corpus, enforce_min_items=False), []
            )

    def test_cli_add_interactive_and_add_manual(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            corpus_path = tmp / "sayings.json"
            merger.save_corpus(_sample_corpus(), corpus_path)
            cands_path = tmp / "cands.json"
            cands_path.write_text(
                json.dumps(
                    {
                        "candidates": [
                            {
                                "text_tr": "Taşıma su ile değirmen dönmez.",
                                "meaning_en": "A mill cannot run forever on carried water.",
                                "source_name": "Fixture",
                                "license": "CC BY-SA 4.0",
                            },
                            {
                                "text_tr": "Lafla peynir gemisi yürümez.",
                                "meaning_en": "Talk alone will not move the cheese ship.",
                            },
                        ]
                    }
                ),
                encoding="utf-8",
            )

            # Interactive: accept first, skip second
            answers = iter(["a", "s"])
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = cli.main(
                    [
                        "add",
                        "--candidates",
                        str(cands_path),
                        "--corpus",
                        str(corpus_path),
                        "--interactive",
                    ],
                    input_fn=lambda _: next(answers),
                )
            self.assertEqual(rc, 0)
            self.assertEqual(len(merger.load_corpus(corpus_path)["sayings"]), 3)

            # add-manual
            manual_inputs = iter(
                [
                    "İyilik yap, denize at; balık bilmezse Halik bilir.",
                    "Do good and cast it to the sea; if the fish knows not, the Creator knows.",
                    "Karşılık beklemeden iyilik yap; insanlar bilmese bile değerini bulan olur.",
                    "Do good without expecting reward; kindness is never truly lost.",
                    "",
                    "",
                    "",
                    "",
                    "atasozu",
                    "gonul",
                    "gratitude,wise_words",
                ]
            )
            man_buf = io.StringIO()
            with contextlib.redirect_stdout(man_buf):
                rc_man = cli.main(
                    ["add-manual", "--corpus", str(corpus_path)],
                    input_fn=lambda _: next(manual_inputs),
                )
            self.assertEqual(rc_man, 0)
            final_corpus = merger.load_corpus(corpus_path)
            self.assertEqual(len(final_corpus["sayings"]), 4)
            self.assertEqual(final_corpus["sayings"][-1]["theme"], "gonul")
            self.assertEqual(
                merger.validate_corpus(final_corpus, enforce_min_items=False), []
            )


if __name__ == "__main__":
    unittest.main()
