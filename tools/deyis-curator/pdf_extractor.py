"""PDF and Internet Archive text extractor + proverb candidate parser.

Supports:
1. Local `.pdf` or `.txt` files
2. Remote `http://` or `https://` PDF or text URLs
3. Internet Archive identifiers (e.g., `turkishproverbs00unkngoog`), querying
   `https://archive.org/metadata/<id>` to locate downloadable `.pdf` or `_djvu.txt`

Extraction backends (in order of preference):
1. `pdftotext` CLI (if installed on PATH and `prefer_external=True`)
2. `pypdf` Python library (if installed and `prefer_external=True`)
3. Built-in pure-stdlib PDF `/FlateDecode` stream decompressor + `BT...ET`
   (`Tj`, `TJ`, `'`, `"`) text operator parser with optional `/ToUnicode` CMap support.
"""

from __future__ import annotations

import io
import re
import shutil
import subprocess
import urllib.parse
import zlib
from pathlib import Path
from typing import Any

from normalizer import normalize_turkish
from scrapers import Candidate, PoliteHttpClient, _dedupe_candidates, _looks_english

_ARCHIVE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{2,120}$")
_STREAM_RE = re.compile(
    rb"(<<.*?>>)\s*stream\r?\n(.*?)\r?\n?endstream",
    re.DOTALL,
)
_BT_ET_RE = re.compile(rb"BT\b(.*?)\bET\b", re.DOTALL)


def _parse_tounicode_cmap(stream_bytes: bytes) -> dict[int, str]:
    """Parse minimal PDF ToUnicode CMap bfchar / bfrange entries."""
    cmap: dict[int, str] = {}
    text = stream_bytes.decode("latin-1", errors="ignore")

    for block in re.findall(r"beginbfchar(.*?)endbfchar", text, re.DOTALL):
        for src_hex, dst_hex in re.findall(r"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>", block):
            try:
                src_code = int(src_hex, 16)
                dst_bytes = bytes.fromhex(dst_hex)
                dst_char = dst_bytes.decode("utf-16-be", errors="ignore")
                if dst_char:
                    cmap[src_code] = dst_char
            except ValueError:
                continue

    for block in re.findall(r"beginbfrange(.*?)endbfrange", text, re.DOTALL):
        for s_hex, e_hex, dst_hex in re.findall(
            r"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>", block
        ):
            try:
                start_code = int(s_hex, 16)
                end_code = int(e_hex, 16)
                dst_start = int(dst_hex, 16)
                for offset in range(min(end_code - start_code + 1, 512)):
                    cmap[start_code + offset] = chr(dst_start + offset)
            except (ValueError, OverflowError):
                continue

    return cmap


def _decode_pdf_bytes(raw: bytes, cmap: dict[int, str] | None = None) -> str:
    """Decode raw PDF string bytes (UTF-16BE BOM, UTF-8, CMap, or WinAnsi fallback)."""
    if not raw:
        return ""
    if raw.startswith(b"\xfe\xff"):
        return raw[2:].decode("utf-16-be", errors="replace")
    if raw.startswith(b"\xff\xfe"):
        return raw[2:].decode("utf-16-le", errors="replace")
    if cmap:
        mapped = []
        hit = False
        if len(raw) % 2 == 0:
            pairs = [int.from_bytes(raw[i : i + 2], "big") for i in range(0, len(raw), 2)]
            if any(code in cmap for code in pairs):
                hit = True
                for code in pairs:
                    mapped.append(cmap.get(code, chr(code) if 32 <= code <= 126 else ""))
        if not hit and any(b in cmap for b in raw):
            hit = True
            for b in raw:
                mapped.append(cmap.get(b, chr(b) if 32 <= b <= 126 else ""))
        if hit:
            return "".join(mapped)
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return raw.decode("cp1252", errors="replace")


def _parse_pdf_literal(data: bytes, start: int) -> tuple[bytes, int]:
    """Parse a PDF literal string starting at '(' and return (decoded_bytes, next_index)."""
    out = bytearray()
    i = start + 1
    depth = 1
    n = len(data)
    while i < n and depth > 0:
        b = data[i]
        if b == ord("\\"):
            i += 1
            if i >= n:
                break
            esc = data[i]
            if esc == ord("n"):
                out.append(ord("\n"))
            elif esc == ord("r"):
                out.append(ord("\r"))
            elif esc == ord("t"):
                out.append(ord("\t"))
            elif esc == ord("b"):
                out.append(0x08)
            elif esc == ord("f"):
                out.append(0x0C)
            elif esc in (ord("("), ord(")"), ord("\\")):
                out.append(esc)
            elif esc in (ord("\r"), ord("\n")):
                if esc == ord("\r") and i + 1 < n and data[i + 1] == ord("\n"):
                    i += 1
            elif ord("0") <= esc <= ord("7"):
                oct_digits = bytes([esc])
                for _ in range(2):
                    if i + 1 < n and ord("0") <= data[i + 1] <= ord("7"):
                        i += 1
                        oct_digits += bytes([data[i]])
                    else:
                        break
                out.append(int(oct_digits, 8) & 0xFF)
            else:
                out.append(esc)
            i += 1
        elif b == ord("("):
            depth += 1
            out.append(b)
            i += 1
        elif b == ord(")"):
            depth -= 1
            if depth > 0:
                out.append(b)
            i += 1
        else:
            out.append(b)
            i += 1
    return bytes(out), i


def _parse_pdf_hex(data: bytes, start: int) -> tuple[bytes, int]:
    """Parse a PDF hex string starting at '<' and return (decoded_bytes, next_index)."""
    end = data.find(b">", start + 1)
    if end == -1:
        return b"", len(data)
    hex_body = re.sub(rb"\s+", b"", data[start + 1 : end]).decode("ascii", errors="ignore")
    if len(hex_body) % 2 == 1:
        hex_body += "0"
    try:
        raw = bytes.fromhex(hex_body)
    except ValueError:
        raw = b""
    return raw, end + 1


def _extract_text_from_bt_block(block: bytes, cmap: dict[int, str] | None = None) -> str:
    """Parse PDF text-showing operators inside a single BT...ET block."""
    tokens: list[tuple[str, Any]] = []
    i = 0
    n = len(block)

    while i < n:
        ch = block[i]
        if ch in b" \t\r\n\x0c\x00":
            i += 1
            continue
        if ch == ord("%"):
            nl = block.find(b"\n", i)
            i = n if nl == -1 else nl + 1
            continue
        if ch == ord("("):
            val, i = _parse_pdf_literal(block, i)
            tokens.append(("str", val))
            continue
        if ch == ord("<"):
            if i + 1 < n and block[i + 1] == ord("<"):
                i += 2
                continue
            val, i = _parse_pdf_hex(block, i)
            tokens.append(("str", val))
            continue
        if ch == ord("["):
            # Parse TJ array of strings and kerning numbers
            i += 1
            arr_items: list[tuple[str, Any]] = []
            while i < n and block[i] != ord("]"):
                c = block[i]
                if c in b" \t\r\n\x0c\x00":
                    i += 1
                elif c == ord("("):
                    val, i = _parse_pdf_literal(block, i)
                    arr_items.append(("str", val))
                elif c == ord("<"):
                    val, i = _parse_pdf_hex(block, i)
                    arr_items.append(("str", val))
                else:
                    j = i
                    while j < n and block[j] not in b" \t\r\n[]()<>/":
                        j += 1
                    num_raw = block[i:j].decode("ascii", errors="ignore")
                    try:
                        arr_items.append(("num", float(num_raw)))
                    except ValueError:
                        pass
                    i = j if j > i else i + 1
            if i < n and block[i] == ord("]"):
                i += 1
            tokens.append(("arr", arr_items))
            continue
        if ch == ord("/"):
            j = i + 1
            while j < n and block[j] not in b" \t\r\n[]()<>/":
                j += 1
            tokens.append(("name", block[i:j].decode("ascii", errors="ignore")))
            i = j
            continue

        # Operator or number token
        j = i
        while j < n and block[j] not in b" \t\r\n[]()<>/%":
            j += 1
        word = block[i:j].decode("ascii", errors="ignore")
        if word:
            tokens.append(("op", word))
        i = j if j > i else i + 1

    lines: list[str] = []
    current_parts: list[str] = []

    def _flush_line() -> None:
        line = "".join(current_parts).strip()
        if line:
            lines.append(line)
        current_parts.clear()

    idx = 0
    while idx < len(tokens):
        kind, val = tokens[idx]
        if kind == "op":
            if val in ("Td", "TD", "T*", "Tm"):
                if current_parts:
                    _flush_line()
            elif val == "Tj":
                if idx > 0 and tokens[idx - 1][0] == "str":
                    current_parts.append(_decode_pdf_bytes(tokens[idx - 1][1], cmap))
            elif val in ("'", '"'):
                _flush_line()
                if idx > 0 and tokens[idx - 1][0] == "str":
                    current_parts.append(_decode_pdf_bytes(tokens[idx - 1][1], cmap))
            elif val == "TJ":
                if idx > 0 and tokens[idx - 1][0] == "arr":
                    for item_kind, item_val in tokens[idx - 1][1]:
                        if item_kind == "str":
                            current_parts.append(_decode_pdf_bytes(item_val, cmap))
                        elif item_kind == "num" and item_val <= -180.0:
                            current_parts.append(" ")
        idx += 1

    _flush_line()
    return "\n".join(lines)


def _decompress_stream(raw_stream: bytes, dict_bytes: bytes) -> bytes:
    """Decompress a PDF stream if /FlateDecode is declared; otherwise return raw bytes."""
    if b"/FlateDecode" in dict_bytes or b"/Fl" in dict_bytes:
        stripped = raw_stream.strip(b"\r\n")
        for candidate in (raw_stream, stripped):
            for wbits in (zlib.MAX_WBITS, -zlib.MAX_WBITS):
                try:
                    return zlib.decompress(candidate, wbits)
                except zlib.error:
                    continue
        return b""
    return raw_stream


def extract_text_stdlib(pdf_bytes: bytes) -> str:
    """Pure Python stdlib PDF text extractor using zlib FlateDecode + BT/ET parser."""
    streams: list[bytes] = []
    cmap: dict[int, str] = {}

    for match in _STREAM_RE.finditer(pdf_bytes):
        dict_bytes = match.group(1)
        raw_stream = match.group(2)
        decoded = _decompress_stream(raw_stream, dict_bytes)
        if not decoded:
            continue
        if b"beginbfchar" in decoded or b"beginbfrange" in decoded:
            cmap.update(_parse_tounicode_cmap(decoded))
        elif b"BT" in decoded and b"ET" in decoded:
            streams.append(decoded)

    # Fallback: check for uncompressed BT...ET outside matched stream dictionaries
    if not streams and b"BT" in pdf_bytes and b"ET" in pdf_bytes:
        streams.append(pdf_bytes)

    extracted_blocks: list[str] = []
    for content in streams:
        for bt_match in _BT_ET_RE.finditer(content):
            txt = _extract_text_from_bt_block(bt_match.group(1), cmap=cmap or None)
            if txt:
                extracted_blocks.append(txt)

    return "\n".join(extracted_blocks).strip()


def extract_text_from_pdf_bytes(
    pdf_bytes: bytes, prefer_external: bool = True
) -> tuple[str, str]:
    """Extract text from PDF bytes using best available backend.

    Returns `(extracted_text, backend_name)`.
    """
    if prefer_external:
        pdftotext_bin = shutil.which("pdftotext")
        if pdftotext_bin:
            try:
                proc = subprocess.run(
                    [pdftotext_bin, "-enc", "UTF-8", "-", "-"],
                    input=pdf_bytes,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    timeout=30,
                    check=True,
                )
                text = proc.stdout.decode("utf-8", errors="replace").strip()
                if text:
                    return text, "pdftotext"
            except (subprocess.SubprocessError, OSError):
                pass

        try:
            import pypdf  # type: ignore[import-not-found]

            reader = pypdf.PdfReader(io.BytesIO(pdf_bytes))
            pages = [(page.extract_text() or "") for page in reader.pages]
            text = "\n".join(p.strip() for p in pages if p.strip()).strip()
            if text:
                return text, "pypdf"
        except Exception:
            pass

    return extract_text_stdlib(pdf_bytes), "stdlib-flate"


def extract_from_input(
    input_spec: str,
    client: PoliteHttpClient | None = None,
    prefer_external: bool = True,
) -> tuple[str, dict[str, str]]:
    """Load & extract text from a local file path, remote URL, or Internet Archive ID."""
    spec = input_spec.strip()
    local_path = Path(spec)

    # 1. Local file path
    if local_path.exists() and local_path.is_file():
        raw = local_path.read_bytes()
        if raw.startswith(b"%PDF") or local_path.suffix.lower() == ".pdf":
            text, backend = extract_text_from_pdf_bytes(raw, prefer_external=prefer_external)
        else:
            text, backend = raw.decode("utf-8", errors="replace"), "plain-text"
        return text, {
            "source_name": f"Local PDF ({local_path.name})",
            "source_url": str(local_path.resolve()),
            "license": "Local document",
            "backend": backend,
        }

    http = client or PoliteHttpClient()

    # 2. Remote HTTP/HTTPS URL
    if spec.startswith(("http://", "https://")):
        raw = http.get_bytes(spec)
        parsed = urllib.parse.urlparse(spec)
        filename = Path(parsed.path).name or parsed.netloc
        if raw.startswith(b"%PDF") or parsed.path.lower().endswith(".pdf"):
            text, backend = extract_text_from_pdf_bytes(raw, prefer_external=prefer_external)
        else:
            text, backend = raw.decode("utf-8", errors="replace"), "remote-text"
        return text, {
            "source_name": f"Remote PDF ({filename})",
            "source_url": spec,
            "license": "Verify source document license",
            "backend": backend,
        }

    # 3. Internet Archive item identifier
    if _ARCHIVE_ID_RE.match(spec):
        meta_url = f"https://archive.org/metadata/{urllib.parse.quote(spec)}"
        meta = http.get_json(meta_url)
        files = meta.get("files") or []
        metadata = meta.get("metadata") or {}
        title = metadata.get("title") or spec
        if isinstance(title, list):
            title = title[0]
        license_url = str(metadata.get("licenseurl") or "Public Domain / Internet Archive")

        txt_file = None
        pdf_file = None
        for f in files:
            name = str(f.get("name", ""))
            lower = name.lower()
            if lower.endswith("_djvu.txt") and txt_file is None:
                txt_file = name
            elif lower.endswith(".pdf") and not lower.endswith("_text.pdf") and pdf_file is None:
                pdf_file = name
            elif lower.endswith(".pdf") and pdf_file is None:
                pdf_file = name

        chosen = txt_file or pdf_file
        if not chosen:
            raise ValueError(
                f"No downloadable _djvu.txt or .pdf file found in Internet Archive item '{spec}'."
            )

        dl_url = f"https://archive.org/download/{urllib.parse.quote(spec)}/{urllib.parse.quote(chosen)}"
        raw = http.get_bytes(dl_url)
        if chosen.lower().endswith(".pdf") or raw.startswith(b"%PDF"):
            text, backend = extract_text_from_pdf_bytes(raw, prefer_external=prefer_external)
        else:
            text, backend = raw.decode("utf-8", errors="replace"), "archive-djvu-txt"

        return text, {
            "source_name": f"Internet Archive — {title}",
            "source_url": f"https://archive.org/details/{spec}",
            "license": license_url,
            "backend": backend,
        }

    raise FileNotFoundError(
        f"Input '{input_spec}' is neither an existing file, an http(s) URL, "
        "nor a valid Internet Archive identifier."
    )


# ---------------------------------------------------------------------------
# Proverb Candidate Parsing from Extracted Text
# ---------------------------------------------------------------------------

_NUMBERED_INLINE_RE = re.compile(
    r"^\s*\d{1,4}[\.\)]\s+(.{5,160}?)\s*(?:[—–]|:\s+|\s+-\s+|\s+=\s+)\s*(.{6,500})\s*$"
)
_NUMBERED_ONLY_RE = re.compile(r"^\s*\d{1,4}[\.\)]\s+(.{5,160})\s*$")
_DELIMITED_LINE_RE = re.compile(
    r"^\s*(.{5,160}?)\s*(?:[—–]|:\s+|\s+-\s+|\s+=\s+)\s*(.{8,500})\s*$"
)
_PAGE_HEADER_RE = re.compile(r"^\s*(?:page\s*\d+|sayfa\s*\d+|\d{1,4})\s*$", re.IGNORECASE)
_TURKISH_CHARS_RE = re.compile(r"[çğıöşüÇĞİÖŞÜ]")


def parse_proverbs_from_text(
    text: str,
    source_name: str = "PDF Document",
    source_url: str = "",
    license_str: str = "Verify document license",
    limit: int | None = None,
) -> list[Candidate]:
    """Parse structured Turkish proverb/meaning candidates from raw extracted text.

    Recognizes:
    1. Numbered inline pairs: `1. Damlaya damlaya göl olur. — Drop by drop a lake forms.`
    2. Numbered multi-line pairs: `1. Turkish saying\\n   English or Turkish meaning`
    3. Delimited lines: `Saying — Meaning`, `Saying: Meaning`, `Saying - Meaning`
    4. Bilingual line pairs: Turkish line followed by English translation line
    """
    raw_lines = [
        re.sub(r"\s+", " ", ln.replace("\x0c", " ")).strip()
        for ln in text.splitlines()
    ]
    lines = [ln for ln in raw_lines if ln and not _PAGE_HEADER_RE.match(ln)]

    candidates: list[Candidate] = []
    i = 0
    n = len(lines)

    def _build_candidate(saying: str, explanation: str = "") -> Candidate:
        cand = Candidate(
            text_tr=saying.strip(" \t\"'“”"),
            source_name=source_name,
            source_url=source_url,
            license=license_str,
        )
        expl = explanation.strip()
        if expl:
            if _looks_english(expl):
                cand.literal_en = expl if len(expl) <= 180 else expl[:177] + "..."
                cand.meaning_en = expl
            else:
                cand.meaning_tr = expl
        return cand

    while i < n:
        line = lines[i]

        # Pattern 1: Numbered inline entry
        m_num_inline = _NUMBERED_INLINE_RE.match(line)
        if m_num_inline:
            candidates.append(_build_candidate(m_num_inline.group(1), m_num_inline.group(2)))
            i += 1
            continue

        # Pattern 2: Numbered multi-line entry (saying on line i, meaning on line i+1)
        m_num_only = _NUMBERED_ONLY_RE.match(line)
        if m_num_only:
            saying = m_num_only.group(1).strip()
            explanation = ""
            if i + 1 < n and not _NUMBERED_ONLY_RE.match(lines[i + 1]) and not _NUMBERED_INLINE_RE.match(lines[i + 1]):
                next_line = lines[i + 1]
                # Remove leading label like "Meaning:" / "Literal:" / "Anlamı:"
                next_clean = re.sub(
                    r"^(?:meaning|literal|translation|english|anlamı|anlami)\s*:\s*",
                    "",
                    next_line,
                    flags=re.IGNORECASE,
                )
                explanation = next_clean
                i += 2
            else:
                i += 1
            candidates.append(_build_candidate(saying, explanation))
            continue

        # Pattern 3: Unnumbered delimited line ("Saying — Meaning" or "Saying: Meaning")
        m_delim = _DELIMITED_LINE_RE.match(line)
        if m_delim:
            left = m_delim.group(1).strip()
            right = m_delim.group(2).strip()
            # Ignore label lines like "Title: Turkish Proverbs"
            if left.lower() not in {"title", "author", "page", "chapter", "section", "source"}:
                candidates.append(_build_candidate(left, right))
                i += 1
                continue

        # Pattern 4: Bilingual line pair (Turkish saying line followed by English explanation line)
        if (
            i + 1 < n
            and len(line) >= 8
            and len(line) <= 150
            and (_TURKISH_CHARS_RE.search(line) or not _looks_english(line))
            and _looks_english(lines[i + 1])
            and not _NUMBERED_ONLY_RE.match(lines[i + 1])
            and not _DELIMITED_LINE_RE.match(lines[i + 1])
        ):
            candidates.append(_build_candidate(line, lines[i + 1]))
            i += 2
            continue

        i += 1

    # Filter out obviously non-saying noise (too short normalized text)
    filtered = [c for c in candidates if len(normalize_turkish(c.text_tr)) >= 5]
    return _dedupe_candidates(filtered, limit=limit)
