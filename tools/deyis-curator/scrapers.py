"""Polite multi-source web, MediaWiki API, TDK, and PDF archive scrapers.

Uses only Python 3 standard library (`urllib.request`, `urllib.parse`,
`urllib.error`, `html.parser`, `json`, `re`, `time`). Supports injectable
`fetcher` and `sleep_fn` callables for deterministic Digital Twin tests.
"""

from __future__ import annotations

import html
import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from html.parser import HTMLParser
from typing import Any, Callable

from normalizer import normalize_turkish

DEFAULT_USER_AGENT = (
    "DeyisCurator/1.0 (+https://github.com/deyis-app/deyis; "
    "polite Turkish proverb corpus curator)"
)

# Fetcher signature: (url, headers, timeout) -> (status_code, response_headers, body_bytes)
FetcherFn = Callable[[str, dict[str, str], float], tuple[int, dict[str, str], bytes]]


@dataclass
class Candidate:
    """Normalized raw saying candidate extracted from a web, API, or PDF source."""

    text_tr: str
    literal_en: str = ""
    meaning_tr: str = ""
    meaning_en: str = ""
    origin_tr: str = ""
    origin_en: str = ""
    example_tr: str = ""
    example_en: str = ""
    kind: str = ""
    source_name: str = ""
    source_url: str = ""
    license: str = ""
    extra: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "text_tr": self.text_tr,
            "literal_en": self.literal_en,
            "meaning_tr": self.meaning_tr,
            "meaning_en": self.meaning_en,
            "origin_tr": self.origin_tr,
            "origin_en": self.origin_en,
            "example_tr": self.example_tr,
            "example_en": self.example_en,
            "kind": self.kind,
            "source_name": self.source_name,
            "source_url": self.source_url,
            "license": self.license,
        }
        if self.extra:
            payload["extra"] = self.extra
        return payload

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "Candidate":
        known = {
            "text_tr",
            "literal_en",
            "meaning_tr",
            "meaning_en",
            "origin_tr",
            "origin_en",
            "example_tr",
            "example_en",
            "kind",
            "source_name",
            "source_url",
            "license",
            "extra",
        }
        extra = dict(data.get("extra") or {})
        for k, v in data.items():
            if k not in known:
                extra[k] = v
        return cls(
            text_tr=str(data.get("text_tr", "")).strip(),
            literal_en=str(data.get("literal_en", "")).strip(),
            meaning_tr=str(data.get("meaning_tr", "")).strip(),
            meaning_en=str(data.get("meaning_en", "")).strip(),
            origin_tr=str(data.get("origin_tr", "")).strip(),
            origin_en=str(data.get("origin_en", "")).strip(),
            example_tr=str(data.get("example_tr", "")).strip(),
            example_en=str(data.get("example_en", "")).strip(),
            kind=str(data.get("kind", "")).strip(),
            source_name=str(data.get("source_name", "")).strip(),
            source_url=str(data.get("source_url", "")).strip(),
            license=str(data.get("license", "")).strip(),
            extra=extra,
        )


@dataclass
class DiscoveredDocument:
    """Online historical PDF or text collection discovered via Archive.org / Commons."""

    title: str
    year: str
    source: str
    identifier: str
    item_url: str
    download_url: str
    text_url: str = ""
    format: str = "PDF"
    license: str = ""
    description: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "title": self.title,
            "year": self.year,
            "source": self.source,
            "identifier": self.identifier,
            "item_url": self.item_url,
            "download_url": self.download_url,
            "text_url": self.text_url,
            "format": self.format,
            "license": self.license,
            "description": self.description,
        }


class HttpError(RuntimeError):
    """Raised when an HTTP request fails after configured retries."""

    def __init__(self, url: str, status: int | None, message: str) -> None:
        super().__init__(f"HTTP error for {url} (status={status}): {message}")
        self.url = url
        self.status = status


def _default_urllib_fetcher(
    url: str, headers: dict[str, str], timeout: float
) -> tuple[int, dict[str, str], bytes]:
    req = urllib.request.Request(url, headers=headers, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status = int(getattr(resp, "status", 200))
            resp_headers = {k.lower(): v for k, v in resp.headers.items()}
            body = resp.read()
            return status, resp_headers, body
    except urllib.error.HTTPError as exc:
        resp_headers = {k.lower(): v for k, v in exc.headers.items()} if exc.headers else {}
        body = b""
        try:
            body = exc.read()
        except Exception:
            pass
        return int(exc.code), resp_headers, body


class PoliteHttpClient:
    """Rate-limited, retrying HTTP client with descriptive User-Agent."""

    RETRYABLE_STATUSES = {429, 500, 502, 503, 504}

    def __init__(
        self,
        user_agent: str = DEFAULT_USER_AGENT,
        delay: float = 0.5,
        timeout: float = 15.0,
        max_retries: int = 3,
        backoff_base: float = 1.0,
        fetcher: FetcherFn | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
        clock_fn: Callable[[], float] = time.monotonic,
    ) -> None:
        self.user_agent = user_agent
        self.delay = max(0.0, delay)
        self.timeout = timeout
        self.max_retries = max(0, max_retries)
        self.backoff_base = max(0.0, backoff_base)
        self._fetcher = fetcher or _default_urllib_fetcher
        self._sleep = sleep_fn
        self._clock = clock_fn
        self._last_request_by_host: dict[str, float] = {}

    def _respect_rate_limit(self, url: str) -> None:
        if self.delay <= 0:
            return
        host = urllib.parse.urlparse(url).netloc.lower()
        last_ts = self._last_request_by_host.get(host)
        now = self._clock()
        if last_ts is not None:
            elapsed = now - last_ts
            if elapsed < self.delay:
                self._sleep(self.delay - elapsed)
        self._last_request_by_host[host] = self._clock()

    def get_bytes(self, url: str, headers: dict[str, str] | None = None) -> bytes:
        req_headers = {
            "User-Agent": self.user_agent,
            "Accept": "*/*",
        }
        if headers:
            req_headers.update(headers)

        attempt = 0
        while True:
            self._respect_rate_limit(url)
            try:
                status, resp_headers, body = self._fetcher(url, req_headers, self.timeout)
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                if attempt >= self.max_retries:
                    raise HttpError(url, None, str(exc)) from exc
                wait_s = self.backoff_base * (2**attempt)
                self._sleep(wait_s)
                attempt += 1
                continue

            if 200 <= status < 300:
                return body

            if status in self.RETRYABLE_STATUSES and attempt < self.max_retries:
                retry_after = resp_headers.get("retry-after") or resp_headers.get("Retry-After")
                if retry_after and retry_after.strip().isdigit():
                    wait_s = float(retry_after.strip())
                else:
                    wait_s = self.backoff_base * (2**attempt)
                self._sleep(wait_s)
                attempt += 1
                continue

            snippet = body[:200].decode("utf-8", errors="replace").strip()
            raise HttpError(url, status, snippet or f"HTTP {status}")

    def get_text(
        self, url: str, headers: dict[str, str] | None = None, encoding: str = "utf-8"
    ) -> str:
        raw = self.get_bytes(url, headers=headers)
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            return raw.decode("utf-8", errors="replace")

    def get_json(self, url: str, headers: dict[str, str] | None = None) -> Any:
        merged = {"Accept": "application/json"}
        if headers:
            merged.update(headers)
        text = self.get_text(url, headers=merged)
        return json.loads(text)


# ---------------------------------------------------------------------------
# Wikitext & HTML Cleaning Helpers
# ---------------------------------------------------------------------------

_REF_TAG_RE = re.compile(r"<ref\b[^>]*>.*?</ref>|<ref\b[^>]*/\s*>", re.IGNORECASE | re.DOTALL)
_HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
_HTML_TAG_RE = re.compile(r"<[^>]+>")
_WIKI_LINK_PIPE_RE = re.compile(r"\[\[[^\[\]|]+\|([^\[\]]+)\]\]")
_WIKI_LINK_SIMPLE_RE = re.compile(r"\[\[([^\[\]|]+)\]\]")
_EXT_LINK_RE = re.compile(r"\[https?://\S+\s+([^\]]+)\]")
_LANG_TEMPLATE_RE = re.compile(r"\{\{(?:lang|tr|çeviri|dil)\|[^|{}]+\|([^{}]+)\}\}", re.IGNORECASE)
_TEMPLATE_RE = re.compile(r"\{\{[^{}]*\}\}")
_WHITESPACE_RE = re.compile(r"\s+")


def clean_wikitext(text: str) -> str:
    """Strip MediaWiki markup, references, templates, and HTML tags cleanly."""
    if not text:
        return ""
    s = _HTML_COMMENT_RE.sub("", text)
    s = _REF_TAG_RE.sub("", s)
    s = _LANG_TEMPLATE_RE.sub(r"\1", s)
    # Iteratively peel nested templates up to 3 levels
    for _ in range(3):
        new_s = _TEMPLATE_RE.sub("", s)
        if new_s == s:
            break
        s = new_s
    s = _WIKI_LINK_PIPE_RE.sub(r"\1", s)
    s = _WIKI_LINK_SIMPLE_RE.sub(r"\1", s)
    s = _EXT_LINK_RE.sub(r"\1", s)
    s = s.replace("'''", "").replace("''", "")
    s = _HTML_TAG_RE.sub("", s)
    s = html.unescape(s)
    s = _WHITESPACE_RE.sub(" ", s).strip()
    return s


def clean_html_inline(text: str) -> str:
    """Remove HTML tags and unescape entities from an inline string."""
    if not text:
        return ""
    s = _HTML_TAG_RE.sub(" ", text)
    s = html.unescape(s)
    return _WHITESPACE_RE.sub(" ", s).strip()


def _dedupe_candidates(candidates: list[Candidate], limit: int | None = None) -> list[Candidate]:
    seen: set[str] = set()
    result: list[Candidate] = []
    for cand in candidates:
        cand.text_tr = _WHITESPACE_RE.sub(" ", cand.text_tr).strip(" \t\r\n\"'“”")
        norm = normalize_turkish(cand.text_tr)
        if len(norm) < 4 or norm in seen:
            continue
        seen.add(norm)
        result.append(cand)
        if limit is not None and len(result) >= limit:
            break
    return result


# ---------------------------------------------------------------------------
# 1. WikiquoteEnScraper
# ---------------------------------------------------------------------------


class WikiquoteEnScraper:
    """Scrapes Turkish proverbs from English Wikiquote MediaWiki API."""

    API_URL = (
        "https://en.wikiquote.org/w/api.php"
        "?action=parse&page=Turkish_proverbs&prop=wikitext&format=json"
    )
    SOURCE_NAME = "Wikiquote (English)"
    SOURCE_URL = "https://en.wikiquote.org/wiki/Turkish_proverbs"
    LICENSE = "CC BY-SA 4.0"

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def scrape(self, limit: int | None = None) -> list[Candidate]:
        data = self.client.get_json(self.API_URL)
        wikitext = self._extract_wikitext(data)
        return self.parse_wikitext(wikitext, limit=limit)

    @staticmethod
    def _extract_wikitext(payload: dict[str, Any]) -> str:
        parse_obj = payload.get("parse") or {}
        wt = parse_obj.get("wikitext")
        if isinstance(wt, dict):
            return str(wt.get("*", ""))
        return str(wt or "")

    LITERAL_LABELS = (
        "literal:",
        "literally:",
        "lit.:",
        "lit:",
        "translation:",
        "trans.:",
        "english translation:",
    )
    MEANING_LABELS = (
        "meaning:",
        "figurative:",
        "english equivalent:",
        "equivalent:",
        "explanation:",
        "interpretation:",
    )
    ORIGIN_LABELS = ("origin:", "note:", "notes:", "context:")
    IGNORED_LABELS = (
        "source:",
        "sources:",
        "reference:",
        "references:",
        "citation:",
        "cited in:",
        "see also:",
    )
    COMMENTARY_MARKERS = (
        "said by ",
        "directed by ",
        "quoted in ",
        "attributed to ",
        "written by ",
    )
    _YEAR_ATTRIB_RE = re.compile(r"\((?:1[5-9]\d{2}|20\d{2})\)")

    @classmethod
    def _is_immediate_translation_candidate(cls, raw_sub: str, cleaned_sub: str) -> bool:
        """Accept an unlabeled immediate first sub-bullet only if clearly a translation."""
        if not cleaned_sub or len(cleaned_sub) > 180:
            return False
        # Ignore quoted pop-culture excerpts or commentary lines
        if raw_sub.startswith(('"', "“", "‘")) or cleaned_sub.startswith(('"', "“", "'", "‘")):
            return False
        lower = cleaned_sub.lower()
        if any(marker in lower for marker in cls.COMMENTARY_MARKERS):
            return False
        if "..." in cleaned_sub or "…" in cleaned_sub or cls._YEAR_ATTRIB_RE.search(cleaned_sub):
            return False
        # Explicitly italicized translation bullet (''...'', not '''...''')
        if (
            raw_sub.startswith("''")
            and not raw_sub.startswith("'''")
            and raw_sub.endswith("''")
        ):
            return True
        # Clean concise single-sentence unquoted gloss immediately after the proverb
        return ":" not in cleaned_sub

    def parse_wikitext(self, wikitext: str, limit: int | None = None) -> list[Candidate]:
        candidates: list[Candidate] = []
        current: Candidate | None = None
        seen_sub_bullet = False
        skip_section = False

        skip_headings = {"see also", "external links", "references", "sources", "notes"}

        for raw_line in wikitext.splitlines():
            line = raw_line.strip()
            if not line:
                continue

            if line.startswith("=="):
                heading = line.strip("= ").lower()
                skip_section = heading in skip_headings
                if current is not None:
                    candidates.append(current)
                    current = None
                    seen_sub_bullet = False
                continue

            if skip_section:
                continue

            # Top-level proverb bullet: single '*' followed by text (not '**')
            if line.startswith("*") and not line.startswith("**"):
                if current is not None:
                    candidates.append(current)
                    current = None
                seen_sub_bullet = False

                cleaned = clean_wikitext(line.lstrip("* ").strip())
                if not cleaned or len(cleaned) < 5:
                    continue

                # Check inline separator like "Damlaya damlaya göl olur — Drop by drop a lake forms."
                inline_match = re.match(r"^(.+?)\s+[—–]\s+(.+)$", cleaned)
                if inline_match:
                    text_tr = inline_match.group(1).strip()
                    rest = inline_match.group(2).strip()
                    current = Candidate(
                        text_tr=text_tr,
                        literal_en=rest,
                        meaning_en=rest,
                        kind="atasozu",
                        source_name=self.SOURCE_NAME,
                        source_url=self.SOURCE_URL,
                        license=self.LICENSE,
                    )
                else:
                    current = Candidate(
                        text_tr=cleaned,
                        kind="atasozu",
                        source_name=self.SOURCE_NAME,
                        source_url=self.SOURCE_URL,
                        license=self.LICENSE,
                    )
                continue

            # Sub-bullet annotations (** Translation:, ** Meaning:, ** Literal:, ** Equivalent:)
            if line.startswith("**") and current is not None:
                raw_sub = line.lstrip("* ").strip()
                sub = clean_wikitext(raw_sub)
                if not sub:
                    continue
                is_first = not seen_sub_bullet
                seen_sub_bullet = True
                lower = sub.lower()

                if lower.startswith(self.IGNORED_LABELS):
                    continue
                if lower.startswith(self.LITERAL_LABELS):
                    val = sub.split(":", 1)[1].strip()
                    if val and not current.literal_en:
                        current.literal_en = val
                elif lower.startswith(self.MEANING_LABELS):
                    val = sub.split(":", 1)[1].strip()
                    if val:
                        if current.meaning_en:
                            current.meaning_en = f"{current.meaning_en} {val}".strip()
                        else:
                            current.meaning_en = val
                elif lower.startswith(self.ORIGIN_LABELS):
                    val = sub.split(":", 1)[1].strip()
                    if val:
                        current.origin_en = val
                elif (
                    is_first
                    and not current.literal_en
                    and not current.meaning_en
                    and self._is_immediate_translation_candidate(raw_sub, sub)
                ):
                    current.literal_en = sub

        if current is not None:
            candidates.append(current)

        return _dedupe_candidates(candidates, limit=limit)


# ---------------------------------------------------------------------------
# 2. WikiquoteTrScraper
# ---------------------------------------------------------------------------


class WikiquoteTrScraper:
    """Scrapes Turkish proverbs from Turkish Wikiquote (Vikisoz)."""

    API_URL = (
        "https://tr.wikiquote.org/w/api.php"
        "?action=parse&page=Atas%C3%B6zleri&prop=wikitext&format=json"
    )
    SOURCE_NAME = "Vikisöz (Turkish Wikiquote)"
    SOURCE_URL = "https://tr.wikiquote.org/wiki/Atas%C3%B6zleri"
    LICENSE = "CC BY-SA 4.0"

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def scrape(self, limit: int | None = None) -> list[Candidate]:
        data = self.client.get_json(self.API_URL)
        parse_obj = data.get("parse") or {}
        wt = parse_obj.get("wikitext")
        wikitext = str(wt.get("*", "")) if isinstance(wt, dict) else str(wt or "")
        return self.parse_wikitext(wikitext, limit=limit)

    def parse_wikitext(self, wikitext: str, limit: int | None = None) -> list[Candidate]:
        candidates: list[Candidate] = []
        current: Candidate | None = None
        skip_section = False
        skip_headings = {"ayrıca bakınız", "dış bağlantılar", "kaynakça", "notlar"}

        for raw_line in wikitext.splitlines():
            line = raw_line.strip()
            if not line:
                continue

            if line.startswith("=="):
                heading = line.strip("= ").lower()
                skip_section = heading in skip_headings
                if current is not None:
                    candidates.append(current)
                    current = None
                continue

            if skip_section:
                continue

            if line.startswith("*") and not line.startswith("**"):
                if current is not None:
                    candidates.append(current)
                    current = None

                cleaned = clean_wikitext(line.lstrip("* ").strip())
                if not cleaned or len(cleaned) < 5:
                    continue

                # Inline "Atasözü — Anlamı" or "Atasözü: Anlamı"
                sep_match = re.match(r"^(.+?)\s*(?:[—–]|:)\s+(.+)$", cleaned)
                if sep_match and len(sep_match.group(1).strip()) >= 5:
                    text_tr = sep_match.group(1).strip()
                    meaning_tr = sep_match.group(2).strip()
                else:
                    text_tr = cleaned
                    meaning_tr = ""

                current = Candidate(
                    text_tr=text_tr,
                    meaning_tr=meaning_tr,
                    kind="atasozu",
                    source_name=self.SOURCE_NAME,
                    source_url=self.SOURCE_URL,
                    license=self.LICENSE,
                )
                continue

            if line.startswith("**") and current is not None:
                sub = clean_wikitext(line.lstrip("* ").strip())
                if not sub:
                    continue
                lower = sub.lower()
                if lower.startswith(("anlamı:", "anlami:", "açıklama:", "aciklama:")):
                    val = sub.split(":", 1)[1].strip()
                    current.meaning_tr = val
                elif lower.startswith(("örnek:", "ornek:")):
                    val = sub.split(":", 1)[1].strip()
                    current.example_tr = val
                elif lower.startswith(("köken:", "koken:", "not:")):
                    val = sub.split(":", 1)[1].strip()
                    current.origin_tr = val
                elif not current.meaning_tr:
                    current.meaning_tr = sub

        if current is not None:
            candidates.append(current)

        return _dedupe_candidates(candidates, limit=limit)


# ---------------------------------------------------------------------------
# 3. WiktionaryTrScraper
# ---------------------------------------------------------------------------


class WiktionaryTrScraper:
    """Fetches category members & Turkish definitions from tr.wiktionary.org."""

    API_BASE = "https://tr.wiktionary.org/w/api.php"
    CATEGORIES = {
        "atasozu": "Kategori:Türkçe atasözleri",
        "deyim": "Kategori:Türkçe deyimler",
    }
    SOURCE_NAME = "Vikisözlük (Turkish Wiktionary)"
    LICENSE = "CC BY-SA 4.0"

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def scrape(self, kind: str = "atasozu", limit: int = 20) -> list[Candidate]:
        canonical_kind = "deyim" if kind == "deyim" else "atasozu"
        category = self.CATEGORIES[canonical_kind]
        params = urllib.parse.urlencode(
            {
                "action": "query",
                "list": "categorymembers",
                "cmtitle": category,
                "cmnamespace": "0",
                "cmlimit": str(max(1, min(limit, 100))),
                "format": "json",
            }
        )
        cat_data = self.client.get_json(f"{self.API_BASE}?{params}")
        members = (cat_data.get("query") or {}).get("categorymembers") or []

        candidates: list[Candidate] = []
        for member in members[:limit]:
            title = str(member.get("title", "")).strip()
            if not title or ":" in title:
                continue
            page_params = urllib.parse.urlencode(
                {
                    "action": "parse",
                    "page": title,
                    "prop": "wikitext",
                    "format": "json",
                }
            )
            try:
                page_data = self.client.get_json(f"{self.API_BASE}?{page_params}")
            except HttpError:
                continue
            parse_obj = page_data.get("parse") or {}
            wt = parse_obj.get("wikitext")
            wikitext = str(wt.get("*", "")) if isinstance(wt, dict) else str(wt or "")
            cand = self.parse_page_wikitext(title, wikitext, kind=canonical_kind)
            if cand is not None:
                candidates.append(cand)

        return _dedupe_candidates(candidates, limit=limit)

    def parse_page_wikitext(
        self, title: str, wikitext: str, kind: str = "atasozu"
    ) -> Candidate | None:
        definitions: list[str] = []
        example_tr = ""
        origin_tr = ""

        in_origin = False
        for raw_line in wikitext.splitlines():
            line = raw_line.strip()
            if not line:
                continue

            if line.startswith("=="):
                heading = line.strip("= ").lower()
                in_origin = "köken" in heading or "kökeni" in heading or "etimoloji" in heading
                continue

            if in_origin and not origin_tr and not line.startswith(("{", "[", "*", "#")):
                cleaned_origin = clean_wikitext(line)
                if len(cleaned_origin) >= 10:
                    origin_tr = cleaned_origin
                continue

            if line.startswith("#:") or line.startswith("#*"):
                if not example_tr:
                    ex = clean_wikitext(line.lstrip("#:* ").strip())
                    if len(ex) >= 10:
                        example_tr = ex
                continue

            if line.startswith("#") and not line.startswith(("##", "#:", "#*")):
                defn = clean_wikitext(line.lstrip("# ").strip())
                if defn:
                    definitions.append(defn)

        meaning_tr = " ".join(definitions[:2]).strip()
        encoded_title = urllib.parse.quote(title.replace(" ", "_"))
        return Candidate(
            text_tr=title,
            meaning_tr=meaning_tr,
            origin_tr=origin_tr,
            example_tr=example_tr,
            kind=kind,
            source_name=self.SOURCE_NAME,
            source_url=f"https://tr.wiktionary.org/wiki/{encoded_title}",
            license=self.LICENSE,
        )


# ---------------------------------------------------------------------------
# 4. TdkScraper
# ---------------------------------------------------------------------------


class TdkScraper:
    """Queries TDK Atasozleri ve Deyimler Sozlugu JSON endpoint."""

    API_BASE = "https://sozluk.gov.tr/atasozu"
    SOURCE_NAME = "TDK Atasözleri ve Deyimler Sözlüğü"
    SOURCE_URL = "https://sozluk.gov.tr/"
    LICENSE = "TDK Reference Lookup (verify redistribution terms)"

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def scrape(self, query: str, limit: int | None = None) -> list[Candidate]:
        if not query or not query.strip():
            raise ValueError("TdkScraper requires a non-empty query term.")
        encoded = urllib.parse.urlencode({"ara": query.strip()})
        url = f"{self.API_BASE}?{encoded}"
        payload = self.client.get_json(url)
        return self.parse_response(payload, query=query.strip(), limit=limit)

    def parse_response(
        self, payload: Any, query: str = "", limit: int | None = None
    ) -> list[Candidate]:
        if not isinstance(payload, list):
            return []

        candidates: list[Candidate] = []
        for entry in payload:
            if not isinstance(entry, dict):
                continue
            sozum = clean_html_inline(str(entry.get("sozum", "")))
            anlami = clean_html_inline(str(entry.get("anlami", "")))
            turu2 = str(entry.get("turu2", "")).strip().lower()
            if "deyim" in turu2:
                kind = "deyim"
            elif "atasöz" in turu2 or "atasoz" in turu2:
                kind = "atasozu"
            else:
                kind = ""

            if not sozum or len(sozum) < 5:
                continue

            source_url = (
                f"{self.API_BASE}?{urllib.parse.urlencode({'ara': query})}"
                if query
                else self.SOURCE_URL
            )
            candidates.append(
                Candidate(
                    text_tr=sozum,
                    meaning_tr=anlami,
                    kind=kind,
                    source_name=self.SOURCE_NAME,
                    source_url=source_url,
                    license=self.LICENSE,
                    extra={"tdk_soz_id": entry.get("soz_id")} if entry.get("soz_id") else {},
                )
            )

        return _dedupe_candidates(candidates, limit=limit)


# ---------------------------------------------------------------------------
# 5. GenericHtmlScraper
# ---------------------------------------------------------------------------


class _StructuredHtmlExtractor(HTMLParser):
    """Extracts definition pairs, table rows, and list/paragraph blocks."""

    SKIP_TAGS = {"script", "style", "noscript", "nav", "footer", "svg"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._skip_depth = 0
        self._current_tag: str | None = None
        self._buf: list[str] = []

        self._last_dt: str | None = None
        self.dl_pairs: list[tuple[str, str]] = []

        self._in_tr = False
        self._current_row: list[str] = []
        self._row_has_th = False
        self.table_rows: list[list[str]] = []

        self.list_items: list[str] = []
        self.paragraphs: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t in self.SKIP_TAGS:
            self._skip_depth += 1
            return
        if self._skip_depth > 0:
            return

        if t == "tr":
            self._in_tr = True
            self._current_row = []
            self._row_has_th = False
        elif t == "th" and self._in_tr:
            self._row_has_th = True
        elif t in {"dt", "dd", "td", "li", "p"}:
            self._current_tag = t
            self._buf = []
        elif t == "br" and self._current_tag:
            self._buf.append(" ")

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t in self.SKIP_TAGS:
            if self._skip_depth > 0:
                self._skip_depth -= 1
            return
        if self._skip_depth > 0:
            return

        if t == "tr" and self._in_tr:
            if not self._row_has_th and len(self._current_row) >= 2:
                self.table_rows.append(self._current_row)
            self._in_tr = False
            self._current_row = []
            self._row_has_th = False
            return

        if t == self._current_tag:
            text = _WHITESPACE_RE.sub(" ", "".join(self._buf)).strip()
            self._buf = []
            self._current_tag = None
            if not text:
                return
            if t == "dt":
                self._last_dt = text
            elif t == "dd" and self._last_dt:
                self.dl_pairs.append((self._last_dt, text))
                self._last_dt = None
            elif t == "td" and self._in_tr:
                self._current_row.append(text)
            elif t == "li":
                self.list_items.append(text)
            elif t == "p":
                self.paragraphs.append(text)

    def handle_data(self, data: str) -> None:
        if self._skip_depth == 0 and self._current_tag is not None:
            self._buf.append(data)


def _looks_english(text: str) -> bool:
    """Heuristic check whether an explanation string is primarily English vs. Turkish."""
    turkish_specific = set("çğıöşüÇĞİÖŞÜ")
    if any(ch in turkish_specific for ch in text):
        return False
    lower = f" {text.lower()} "
    en_markers = (" the ", " and ", " is ", " are ", " to ", " of ", " a ", " in ", " that ", " with ")
    tr_markers = (" bir ", " ve ", " için ", " olan ", " olur", " etmek", " anlamına ", " kimse ")
    en_score = sum(1 for m in en_markers if m in lower)
    tr_score = sum(1 for m in tr_markers if m in lower)
    return en_score > tr_score


class GenericHtmlScraper:
    """Extracts proverb/meaning pairs from arbitrary HTML pages."""

    PAIR_PATTERN = re.compile(r"^(?:\d+[\.\)]\s*)?(.{5,160}?)\s*(?:[—–]|:\s+|\s+-\s+)\s*(.{8,500})$")

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def scrape(self, url: str, limit: int | None = None, license_str: str = "") -> list[Candidate]:
        html_text = self.client.get_text(url)
        host = urllib.parse.urlparse(url).netloc or "web"
        return self.parse_html(
            html_text,
            source_name=f"Web ({host})",
            source_url=url,
            license_str=license_str or "Verify source license",
            limit=limit,
        )

    def parse_html(
        self,
        html_text: str,
        source_name: str = "Web",
        source_url: str = "",
        license_str: str = "Verify source license",
        limit: int | None = None,
    ) -> list[Candidate]:
        parser = _StructuredHtmlExtractor()
        parser.feed(html_text)
        parser.close()

        candidates: list[Candidate] = []

        def _add_pair(saying: str, explanation: str, third_col: str = "") -> None:
            saying = saying.strip(" \t\r\n\"'“”")
            explanation = explanation.strip()
            third_col = third_col.strip()
            if len(saying) < 5:
                return
            cand = Candidate(
                text_tr=saying,
                source_name=source_name,
                source_url=source_url,
                license=license_str,
            )
            if third_col:
                cand.literal_en = explanation
                cand.meaning_en = third_col
            elif _looks_english(explanation):
                cand.meaning_en = explanation
            else:
                cand.meaning_tr = explanation
            candidates.append(cand)

        for dt, dd in parser.dl_pairs:
            _add_pair(dt, dd)

        for row in parser.table_rows:
            if len(row) >= 3:
                _add_pair(row[0], row[1], row[2])
            elif len(row) == 2:
                _add_pair(row[0], row[1])

        for item in parser.list_items + parser.paragraphs:
            m = self.PAIR_PATTERN.match(item)
            if m:
                _add_pair(m.group(1), m.group(2))

        return _dedupe_candidates(candidates, limit=limit)


# ---------------------------------------------------------------------------
# 6. OnlinePdfDiscoverer (Internet Archive + Wikimedia Commons)
# ---------------------------------------------------------------------------


class OnlinePdfDiscoverer:
    """Discovers downloadable Turkish proverb PDFs & texts on Archive.org and Wikimedia Commons."""

    ARCHIVE_SEARCH_URL = "https://archive.org/advancedsearch.php"
    COMMONS_API_URL = "https://commons.wikimedia.org/w/api.php"

    def __init__(self, client: PoliteHttpClient | None = None) -> None:
        self.client = client or PoliteHttpClient()

    def discover(self, query: str = "Turkish proverbs", limit: int = 10) -> list[DiscoveredDocument]:
        results: list[DiscoveredDocument] = []
        half = max(1, (limit + 1) // 2)

        try:
            results.extend(self.search_archive_org(query=query, limit=half))
        except (HttpError, ValueError, json.JSONDecodeError):
            pass

        remaining = max(1, limit - len(results))
        try:
            results.extend(self.search_wikimedia_commons(query=query, limit=remaining))
        except (HttpError, ValueError, json.JSONDecodeError):
            pass

        # Deduplicate by item_url
        seen: set[str] = set()
        unique: list[DiscoveredDocument] = []
        for doc in results:
            if doc.item_url in seen:
                continue
            seen.add(doc.item_url)
            unique.append(doc)
            if len(unique) >= limit:
                break
        return unique

    def search_archive_org(
        self, query: str = "Turkish proverbs", limit: int = 5
    ) -> list[DiscoveredDocument]:
        q_expr = f"({query}) AND mediatype:(texts)"
        params = urllib.parse.urlencode(
            [
                ("q", q_expr),
                ("fl[]", "identifier"),
                ("fl[]", "title"),
                ("fl[]", "year"),
                ("fl[]", "format"),
                ("fl[]", "licenseurl"),
                ("fl[]", "description"),
                ("rows", str(max(1, limit))),
                ("output", "json"),
            ]
        )
        payload = self.client.get_json(f"{self.ARCHIVE_SEARCH_URL}?{params}")
        docs = ((payload.get("response") or {}).get("docs")) or []

        results: list[DiscoveredDocument] = []
        for doc in docs:
            ident = str(doc.get("identifier", "")).strip()
            if not ident:
                continue
            title = doc.get("title") or ident
            if isinstance(title, list):
                title = title[0]
            year = str(doc.get("year") or "")
            desc = doc.get("description") or ""
            if isinstance(desc, list):
                desc = " ".join(str(x) for x in desc)
            formats = doc.get("format") or []
            if isinstance(formats, str):
                formats = [formats]
            fmt_label = "PDF" if any("pdf" in str(f).lower() for f in formats) else "Text"
            license_url = str(doc.get("licenseurl") or "Public Domain / check item page")

            results.append(
                DiscoveredDocument(
                    title=str(title).strip(),
                    year=year,
                    source="Internet Archive",
                    identifier=ident,
                    item_url=f"https://archive.org/details/{ident}",
                    download_url=f"https://archive.org/download/{ident}/{ident}.pdf",
                    text_url=f"https://archive.org/download/{ident}/{ident}_djvu.txt",
                    format=fmt_label,
                    license=license_url,
                    description=clean_html_inline(str(desc))[:240],
                )
            )
        return results

    def search_wikimedia_commons(
        self, query: str = "Turkish proverbs", limit: int = 5
    ) -> list[DiscoveredDocument]:
        params = urllib.parse.urlencode(
            {
                "action": "query",
                "generator": "search",
                "gsrnamespace": "6",
                "gsrsearch": f"{query} filetype:pdf",
                "gsrlimit": str(max(1, limit)),
                "prop": "imageinfo",
                "iiprop": "url|mime|extmetadata",
                "format": "json",
            }
        )
        payload = self.client.get_json(f"{self.COMMONS_API_URL}?{params}")
        pages = ((payload.get("query") or {}).get("pages")) or {}

        results: list[DiscoveredDocument] = []
        for page in pages.values():
            title = str(page.get("title", "")).strip()
            if not title:
                continue
            info_list = page.get("imageinfo") or []
            info = info_list[0] if info_list else {}
            download_url = str(info.get("url") or "")
            item_url = str(
                info.get("descriptionurl")
                or f"https://commons.wikimedia.org/wiki/{urllib.parse.quote(title.replace(' ', '_'))}"
            )
            meta = info.get("extmetadata") or {}
            license_short = str(
                (meta.get("LicenseShortName") or {}).get("value") or "Wikimedia Commons"
            )
            date_val = str((meta.get("DateTimeOriginal") or {}).get("value") or "")
            year_match = re.search(r"\b(1[6-9]\d{2}|20\d{2})\b", date_val)
            year = year_match.group(1) if year_match else ""
            desc = clean_html_inline(
                str((meta.get("ImageDescription") or {}).get("value") or "")
            )[:240]

            results.append(
                DiscoveredDocument(
                    title=title.removeprefix("File:"),
                    year=year,
                    source="Wikimedia Commons",
                    identifier=title,
                    item_url=item_url,
                    download_url=download_url,
                    text_url="",
                    format="PDF",
                    license=clean_html_inline(license_short),
                    description=desc,
                )
            )
        return results
