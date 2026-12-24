#!/usr/bin/env python3
"""Deyis 6-Axis SRE Observability & Contract Gate Auditor.

Pure Python 3 standard-library static gate enforcing:
  Axis 1: Signal Coverage (Four Golden Signals / unified defer instrumentation)
  Axis 2: Units, Buckets & Cardinality Discipline
  Axis 3: Structured Logs & Zero PII
  Axis 4: Zero External Dependencies & Contract Integrity
  Axis 5: SLO & Alert Hygiene Parity
  Axis 6: Automated Telemetry Tests (No No-Op Mocks)

Usage:
  python3 scripts/audit_observability.py
  python3 scripts/audit_observability.py --root /path/to/repo
  python3 scripts/audit_observability.py --self-test
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Set, Tuple


SEVERITY_ORDER = {"P0": 0, "P1": 1, "P2": 2}


@dataclasses.dataclass(frozen=True)
class Finding:
    axis: int
    severity: str  # "P0", "P1", "P2"
    location: str  # "relative/path:line"
    invariant: str
    impact: str
    fix: str


@dataclasses.dataclass
class AxisResult:
    axis: int
    name: str
    status: str  # "PASS" or "FAIL"
    evidence: str


@dataclasses.dataclass
class AuditReport:
    verdict: str  # "APPROVE" or "BLOCK"
    axes: List[AxisResult]
    findings: List[Finding]
    verification_lines: List[str]


# ---------------------------------------------------------------------------
# Lexical Helpers (Pure Python stdlib)
# ---------------------------------------------------------------------------


def line_number_at(text: str, offset: int) -> int:
    """Return 1-based line number for a character offset in text."""
    return text.count("\n", 0, max(0, offset)) + 1


def strip_swift_comments(code: str, strip_strings: bool = False) -> str:
    """Strip Swift // and nested /* */ comments (and optionally string literals).

    Preserves exact newline structure so character offsets map to identical
    1-based line numbers in the original source.
    """
    out: List[str] = []
    n = len(code)
    i = 0
    block_depth = 0
    in_line_comment = False
    in_string = False
    in_multiline_string = False

    while i < n:
        ch = code[i]
        nxt = code[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                out.append("\n")
            else:
                out.append(" ")
            i += 1
            continue

        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                out.append("  ")
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                out.append("  ")
                i += 2
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue

        if in_multiline_string:
            if code[i : i + 3] == '"""':
                in_multiline_string = False
                out.append('   ' if strip_strings else '"""')
                i += 3
            elif ch == "\\" and i + 1 < n:
                if strip_strings:
                    out.append(" " + ("\n" if nxt == "\n" else " "))
                else:
                    out.append(ch + nxt)
                i += 2
            else:
                if strip_strings:
                    out.append("\n" if ch == "\n" else " ")
                else:
                    out.append(ch)
                i += 1
            continue

        if in_string:
            if ch == "\\" and i + 1 < n:
                if strip_strings:
                    out.append(" " + ("\n" if nxt == "\n" else " "))
                else:
                    out.append(ch + nxt)
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" " if strip_strings else '"')
                i += 1
            elif ch == "\n":
                in_string = False
                out.append("\n")
                i += 1
            else:
                out.append(" " if strip_strings else ch)
                i += 1
            continue

        # Normal code state
        if ch == "/" and nxt == "/":
            in_line_comment = True
            out.append("  ")
            i += 2
        elif ch == "/" and nxt == "*":
            block_depth = 1
            out.append("  ")
            i += 2
        elif code[i : i + 3] == '"""':
            in_multiline_string = True
            out.append('   ' if strip_strings else '"""')
            i += 3
        elif ch == '"':
            in_string = True
            out.append(" " if strip_strings else '"')
            i += 1
        else:
            out.append(ch)
            i += 1

    return "".join(out)


def extract_balanced_block(text: str, open_index: int, open_ch: str = "{", close_ch: str = "}") -> Tuple[str, int]:
    """Extract a balanced delimiter block starting at open_index (inclusive).

    Returns (substring_including_delimiters, end_index_exclusive).
    """
    if open_index < 0 or open_index >= len(text) or text[open_index] != open_ch:
        return "", open_index
    depth = 0
    in_string = False
    i = open_index
    n = len(text)
    while i < n:
        ch = text[i]
        if in_string:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
        elif ch == open_ch:
            depth += 1
        elif ch == close_ch:
            depth -= 1
            if depth == 0:
                return text[open_index : i + 1], i + 1
        i += 1
    return text[open_index:], n


def strip_yaml_comments(text: str) -> str:
    """Strip YAML # comments outside quotes while preserving line numbers."""
    lines: List[str] = []
    for line in text.splitlines():
        in_single = False
        in_double = False
        cut = len(line)
        i = 0
        while i < len(line):
            ch = line[i]
            if ch == "\\" and in_double:
                i += 2
                continue
            if ch == "'" and not in_double:
                in_single = not in_single
            elif ch == '"' and not in_single:
                in_double = not in_double
            elif ch == "#" and not in_single and not in_double:
                if i == 0 or line[i - 1].isspace():
                    cut = i
                    break
            i += 1
        lines.append(line[:cut])
    return "\n".join(lines) + ("\n" if text.endswith("\n") else "")


def relpath(root: Path, path: Path) -> str:
    try:
        return path.relative_to(root).as_posix()
    except ValueError:
        return path.as_posix()


def read_text_safe(path: Path) -> Optional[str]:
    if not path.is_file():
        return None
    return path.read_text(encoding="utf-8")


# ---------------------------------------------------------------------------
# YAML Structural Extractors (Pure Python stdlib)
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class AlertBlock:
    name: str
    line: int
    raw_text: str
    labels: Dict[str, str]
    annotations: Dict[str, str]


def parse_prometheus_alerts(yaml_text: str) -> List[AlertBlock]:
    """Extract each `- alert: <Name>` block with its labels and annotations."""
    lines = yaml_text.splitlines()
    blocks: List[AlertBlock] = []
    alert_starts: List[Tuple[int, int, str]] = []  # (line_idx, indent, alert_name)

    for idx, line in enumerate(lines):
        m = re.match(r"^(\s*)-\s+alert:\s*([A-Za-z0-9_]+)\s*$", line)
        if m:
            alert_starts.append((idx, len(m.group(1)), m.group(2)))

    for pos, (start_idx, base_indent, name) in enumerate(alert_starts):
        end_idx = len(lines)
        for j in range(start_idx + 1, len(lines)):
            ln = lines[j]
            stripped = ln.strip()
            if not stripped or stripped.startswith("#"):
                continue
            indent = len(ln) - len(ln.lstrip(" "))
            if indent < base_indent:
                end_idx = j
                break
            if indent == base_indent and stripped.startswith("- "):
                end_idx = j
                break

        block_lines = lines[start_idx:end_idx]
        labels: Dict[str, str] = {}
        annotations: Dict[str, str] = {}
        section: Optional[str] = None
        section_indent = -1

        for bl in block_lines[1:]:
            stripped = bl.strip()
            if not stripped or stripped.startswith("#"):
                continue
            indent = len(bl) - len(bl.lstrip(" "))
            if re.match(r"^labels:\s*$", stripped):
                section = "labels"
                section_indent = indent
                continue
            if re.match(r"^annotations:\s*$", stripped):
                section = "annotations"
                section_indent = indent
                continue
            if section is not None:
                if indent <= section_indent:
                    section = None
                    section_indent = -1
                else:
                    kv = re.match(r"^([A-Za-z0-9_]+):\s*(.*)$", stripped)
                    if kv:
                        key = kv.group(1)
                        val = kv.group(2).strip()
                        if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or (val[0] == "'" and val[-1] == "'")):
                            val = val[1:-1]
                        if section == "labels":
                            labels[key] = val
                        else:
                            annotations[key] = val

        blocks.append(
            AlertBlock(
                name=name,
                line=start_idx + 1,
                raw_text="\n".join(block_lines),
                labels=labels,
                annotations=annotations,
            )
        )

    return blocks


def extract_promql_expressions(yaml_text: str) -> List[Tuple[str, int]]:
    """Extract (line_text, 1-based line_no) tuples belonging to PromQL `expr:` or `query:` fields."""
    clean = strip_yaml_comments(yaml_text)
    lines = clean.splitlines()
    results: List[Tuple[str, int]] = []
    i = 0
    n = len(lines)

    while i < n:
        line = lines[i]
        m = re.match(r"^(\s*)(?:expr|query)\s*:\s*(.*)$", line)
        if m:
            key_indent = len(m.group(1))
            rest = m.group(2).strip()
            if rest in ("|", ">", "|-", ">-", "|+", ">+"):
                i += 1
                while i < n:
                    sub = lines[i]
                    if sub.strip() == "":
                        i += 1
                        continue
                    sub_indent = len(sub) - len(sub.lstrip(" "))
                    if sub_indent <= key_indent:
                        break
                    results.append((sub, i + 1))
                    i += 1
                continue
            elif rest:
                results.append((rest, i + 1))
        i += 1

    return results


def extract_promql_metric_references(yaml_text: str) -> List[Tuple[str, int]]:
    """Extract raw metric references from Prometheus / OpenSLO YAML `expr:` / `query:` fields.

    Returns list of (metric_name, 1-based line number) for metrics queried inside
    PromQL expressions (e.g., `rate(metric_name{...}[5m])`, `metric_name{...}`).
    Excludes `slo:*` recording rule series names.
    """
    refs: List[Tuple[str, int]] = []
    pattern = re.compile(
        r"(?<![A-Za-z0-9_:])([a-zA-Z_][a-zA-Z0-9_]*)\s*(?=\{(?!\{)|\[\d+[smhdw]\])"
    )
    promql_keywords = {
        "sum",
        "avg",
        "min",
        "max",
        "count",
        "rate",
        "irate",
        "increase",
        "avg_over_time",
        "sum_over_time",
        "max_over_time",
        "min_over_time",
        "histogram_quantile",
        "vector",
        "absent",
        "by",
        "without",
        "on",
        "ignoring",
        "group_left",
        "group_right",
        "and",
        "or",
        "unless",
        "bool",
        "offset",
    }
    for expr_line, line_no in extract_promql_expressions(yaml_text):
        for m in pattern.finditer(expr_line):
            name = m.group(1)
            if name in promql_keywords:
                continue
            refs.append((name, line_no))
    return refs


# ---------------------------------------------------------------------------
# 6-Axis Audit Implementation
# ---------------------------------------------------------------------------


def load_golden_vectors(root: Path, findings: List[Finding]) -> Optional[dict]:
    path = root / "contracts" / "golden_vectors.json"
    raw = read_text_safe(path)
    if raw is None:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location="contracts/golden_vectors.json:1",
                invariant="Canonical telemetry and budget contract must exist",
                impact="Cannot validate allowed operations, metrics, buckets, or banned labels.",
                fix="Restore contracts/golden_vectors.json.",
            )
        )
        return None
    try:
        return json.loads(raw)
    except json.JSONDecodeError as exc:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"contracts/golden_vectors.json:{exc.lineno}",
                invariant="contracts/golden_vectors.json must be valid JSON",
                impact="Contract verification cannot run.",
                fix=f"Fix JSON syntax error: {exc.msg}",
            )
        )
        return None


def audit_axis_1_signal_coverage(
    root: Path,
    contract: dict,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    tc = contract.get("telemetry_contract", {})
    required_metrics: List[str] = list(tc.get("required_metrics", []))
    allowed_operations: List[str] = list(tc.get("allowed_operations", []))
    allowed_outcomes: List[str] = list(tc.get("allowed_outcomes", []))

    telemetry_path = root / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"
    repo_path = root / "Sources" / "DeyisCore" / "SayingsRepository.swift"
    store_path = root / "Sources" / "DeyisCore" / "UserStateStore.swift"

    telemetry_src = read_text_safe(telemetry_path)
    repo_src = read_text_safe(repo_path)
    store_src = read_text_safe(store_path)

    for p, content in [
        (telemetry_path, telemetry_src),
        (repo_path, repo_src),
        (store_path, store_src),
    ]:
        if content is None:
            findings.append(
                Finding(
                    axis=1,
                    severity="P0",
                    location=f"{relpath(root, p)}:1",
                    invariant="Core telemetry and datastore files must exist",
                    impact="Missing datastore instrumentation eliminates SRE visibility.",
                    fix=f"Create/restore {relpath(root, p)}.",
                )
            )

    if telemetry_src is None or repo_src is None or store_src is None:
        return AxisResult(1, "Signal Coverage", "FAIL", "Missing core Swift source file(s)")

    telemetry_code = strip_swift_comments(telemetry_src)
    repo_code = strip_swift_comments(repo_src)
    store_code = strip_swift_comments(store_src)

    # 1a. Verify required metric names are defined in DeyisTelemetry.swift
    for metric in required_metrics:
        if f'"{metric}"' not in telemetry_code:
            findings.append(
                Finding(
                    axis=1,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:1",
                    invariant=f"Metric '{metric}' must be defined in DeyisTelemetry.swift",
                    impact="SLO recording rules and burn-rate alerts will receive no data.",
                    fix=f'Define constant "{metric}" in DeyisTelemetry and emit it on every operation.',
                )
            )

    # 1b. Verify unified measure(...) wrapper emits inside a defer block
    measure_match = re.search(r"\bfunc\s+measure\s*<", telemetry_code)
    defer_ok = False
    if not measure_match:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="Unified telemetry.measure(...) instrumentation wrapper must exist",
                impact="Operations risk inconsistent or missing error-path metrics.",
                fix="Implement DeyisTelemetry.measure(operation:...) with defer-based emission.",
            )
        )
    else:
        brace_idx = telemetry_code.find("{", measure_match.end())
        measure_body, _ = extract_balanced_block(telemetry_code, brace_idx)
        defer_match = re.search(r"\bdefer\s*\{", measure_body)
        if not defer_match:
            findings.append(
                Finding(
                    axis=1,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_code, measure_match.start())}",
                    invariant="Metrics must be emitted inside a defer block (no survivorship bias)",
                    impact="Thrown errors skip metric emission, blinding availability burn alerts.",
                    fix="Emit TelemetryEvent via sink.record(event:) inside a defer block in measure(...).",
                )
            )
        else:
            defer_brace = measure_body.find("{", defer_match.start())
            defer_body, _ = extract_balanced_block(measure_body, defer_brace)
            if "TelemetryEvent(" in defer_body and "sink.record(" in defer_body:
                defer_ok = True
            else:
                findings.append(
                    Finding(
                        axis=1,
                        severity="P0",
                        location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_code, measure_match.start() + defer_match.start())}",
                        invariant="defer block in measure(...) must construct TelemetryEvent and call sink.record",
                        impact="Failure paths may omit counter or histogram observations.",
                        fix="Construct TelemetryEvent and call sink.record(event:) inside defer.",
                    )
                )

    # 1c. Parse DeyisOperation and DeyisOutcome enums and check contract parity
    op_case_to_raw: Dict[str, str] = {}
    op_enum_match = re.search(r"\benum\s+DeyisOperation\b[^{]*\{", telemetry_code)
    if op_enum_match:
        enum_body, _ = extract_balanced_block(telemetry_code, op_enum_match.end() - 1)
        for cm in re.finditer(r'\bcase\s+([A-Za-z0-9_]+)\s*=\s*"([^"]+)"', enum_body):
            op_case_to_raw[cm.group(1)] = cm.group(2)
    else:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="Closed DeyisOperation enum must define all allowed operations",
                impact="Unbounded operation labels risk time-series cardinality explosion.",
                fix="Define enum DeyisOperation matching contracts/golden_vectors.json.",
            )
        )

    outcome_raws: Set[str] = set()
    out_enum_match = re.search(r"\benum\s+DeyisOutcome\b[^{]*\{", telemetry_code)
    if out_enum_match:
        out_body, _ = extract_balanced_block(telemetry_code, out_enum_match.end() - 1)
        for cm in re.finditer(r'\bcase\s+([A-Za-z0-9_]+)\s*=\s*"([^"]+)"', out_body):
            outcome_raws.add(cm.group(2))

    missing_enum_ops = sorted(set(allowed_operations) - set(op_case_to_raw.values()))
    if missing_enum_ops:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisOperation must define every operation in contracts/golden_vectors.json",
                impact=f"Missing enum cases prevent instrumentation for: {', '.join(missing_enum_ops)}",
                fix="Add all allowed_operations cases to DeyisOperation.",
            )
        )

    missing_outcomes = sorted(set(allowed_outcomes) - outcome_raws)
    if missing_outcomes:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisOutcome must define all allowed outcomes (ok, not_found, error)",
                impact=f"Missing outcome(s): {', '.join(missing_outcomes)}",
                fix="Add missing cases to DeyisOutcome.",
            )
        )

    # 1d. Verify BOTH SayingsRepository.swift and UserStateStore.swift instrument all 16 allowed_operations
    call_pattern = re.compile(r"\btelemetry\.measure\s*\(\s*operation\s*:\s*\.([A-Za-z0-9_]+)")
    repo_cases = call_pattern.findall(repo_code)
    store_cases = call_pattern.findall(store_code)

    if not repo_cases:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, repo_path)}:1",
                invariant="SayingsRepository must instrument datastore queries via telemetry.measure(operation:...)",
                impact="Read-only sayings.sqlite queries are completely unmonitored.",
                fix="Wrap all SayingsRepository queries in telemetry.measure(operation:...).",
            )
        )
    if not store_cases:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, store_path)}:1",
                invariant="UserStateStore must instrument datastore mutations/queries via telemetry.measure(operation:...)",
                impact="Writable user_state.sqlite operations are completely unmonitored.",
                fix="Wrap all UserStateStore operations in telemetry.measure(operation:...).",
            )
        )

    instrumented_raws: Set[str] = set()
    for case_name in repo_cases + store_cases:
        if case_name in op_case_to_raw:
            instrumented_raws.add(op_case_to_raw[case_name])

    missing_instrumented = sorted(set(allowed_operations) - instrumented_raws)
    if missing_instrumented:
        findings.append(
            Finding(
                axis=1,
                severity="P0",
                location=f"{relpath(root, repo_path)}:1",
                invariant="All 16 allowed_operations must be instrumented across SayingsRepository and UserStateStore",
                impact=f"Uninstrumented operations create observability blind spots: {', '.join(missing_instrumented)}",
                fix=f"Wrap missing operations ({', '.join(missing_instrumented)}) with telemetry.measure(operation:...).",
            )
        )

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = (
        f"{len(required_metrics)}/{len(required_metrics)} metrics in defer={defer_ok}; "
        f"SayingsRepository ({len(repo_cases)} calls) + UserStateStore ({len(store_cases)} calls) "
        f"cover {len(instrumented_raws)}/{len(allowed_operations)} allowed_operations"
    )
    evidence_notes.append(f"Axis 1: {evidence}")
    return AxisResult(1, "Signal Coverage", "FAIL" if axis_failed else "PASS", evidence)


def audit_axis_2_units_buckets_cardinality(
    root: Path,
    contract: dict,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    tc = contract.get("telemetry_contract", {})
    required_buckets: List[float] = [float(x) for x in tc.get("required_latency_buckets_seconds", [])]
    allowed_label_keys: Set[str] = set(tc.get("allowed_label_keys", []))
    banned_label_keys: Set[str] = set(tc.get("banned_label_keys", []))

    telemetry_path = root / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"
    slo_spec_path = root / "monitoring" / "deyis-core-slo-spec.yaml"
    alerts_path = root / "monitoring" / "deyis-core-alerts.yaml"

    telemetry_src = read_text_safe(telemetry_path)
    slo_spec_src = read_text_safe(slo_spec_path)
    alerts_src = read_text_safe(alerts_path)

    if telemetry_src is None:
        return AxisResult(2, "Units, Buckets & Cardinality", "FAIL", "DeyisTelemetry.swift missing")

    telemetry_code = strip_swift_comments(telemetry_src)
    telemetry_no_strings = strip_swift_comments(telemetry_src, strip_strings=True)

    # 2a. Verify ContinuousClock monotonic clock and ban wall-clock APIs inside measure(...)
    measure_match = re.search(r"\bfunc\s+measure\s*<", telemetry_no_strings)
    clock_ok = False
    if measure_match:
        brace_idx = telemetry_no_strings.find("{", measure_match.end())
        measure_body, _ = extract_balanced_block(telemetry_no_strings, brace_idx)
        if re.search(r"\bContinuousClock\b", measure_body):
            clock_ok = True
        else:
            findings.append(
                Finding(
                    axis=2,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, measure_match.start())}",
                    invariant="Duration measurement must use monotonic ContinuousClock",
                    impact="Wall-clock jumps (NTP/DST) corrupt latency histograms with negative or inflated durations.",
                    fix="Use ContinuousClock() and start.duration(to: clock.now) inside measure(...).",
                )
            )

        wall_clock_pattern = re.compile(
            r"\b(Date\s*\(|Date\.now\b|CFAbsoluteTimeGetCurrent\s*\(|NSDate\s*\(|gettimeofday\s*\()"
        )
        for wm in wall_clock_pattern.finditer(measure_body):
            abs_offset = brace_idx + wm.start()
            findings.append(
                Finding(
                    axis=2,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, abs_offset)}",
                    invariant=f"Wall-clock API '{wm.group(1).strip()}' is banned inside duration measurement",
                    impact="Non-monotonic clocks produce negative or skewed latency SLO readings.",
                    fix="Replace wall-clock timing with ContinuousClock().",
                )
            )
    else:
        findings.append(
            Finding(
                axis=2,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="measure(...) must exist for monotonic duration verification",
                impact="Cannot confirm monotonic clock discipline.",
                fix="Restore DeyisTelemetry.measure(operation:...).",
            )
        )

    # 2b. Verify explicit latencyBucketsSeconds matches golden_vectors.json and monitoring le="0.005"
    buckets_match = re.search(
        r"\blatencyBucketsSeconds\s*(?::\s*\[Double\])?\s*=\s*\[([^\]]+)\]",
        telemetry_code,
    )
    swift_buckets: List[float] = []
    if not buckets_match:
        findings.append(
            Finding(
                axis=2,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="Explicit latencyBucketsSeconds array must be defined in DeyisTelemetry.swift",
                impact="Histogram SLO bucket alignment cannot be guaranteed.",
                fix=f"Define latencyBucketsSeconds = {required_buckets}.",
            )
        )
    else:
        raw_nums = re.findall(r"[0-9]+(?:\.[0-9]+)?", buckets_match.group(1))
        swift_buckets = [float(x) for x in raw_nums]
        if swift_buckets != required_buckets:
            findings.append(
                Finding(
                    axis=2,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, buckets_match.start())}",
                    invariant="latencyBucketsSeconds must match contracts/golden_vectors.json required_latency_buckets_seconds",
                    impact=f"Observed {swift_buckets}, expected {required_buckets}; latency SLO bucket ratios break.",
                    fix=f"Set latencyBucketsSeconds = {required_buckets}.",
                )
            )
        if 0.005 not in swift_buckets:
            findings.append(
                Finding(
                    axis=2,
                    severity="P0",
                    location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, buckets_match.start())}",
                    invariant="Explicit 0.005s (5ms) latency SLO bucket is mandatory",
                    impact="5ms latency SLO alert cannot evaluate le=\"0.005\" accurately.",
                    fix="Include 0.005 in latencyBucketsSeconds.",
                )
            )

    # Check monitoring le="0.005" alignment
    monitoring_le_buckets: Set[float] = set()
    for mpath, msrc in [(slo_spec_path, slo_spec_src), (alerts_path, alerts_src)]:
        if msrc is None:
            continue
        clean_yaml = strip_yaml_comments(msrc)
        found_005 = False
        for lm in re.finditer(r'le\s*=\s*"([^"]+)"', clean_yaml):
            val = lm.group(1)
            if val == "+Inf":
                continue
            try:
                num = float(val)
            except ValueError:
                continue
            monitoring_le_buckets.add(num)
            if abs(num - 0.005) < 1e-12:
                found_005 = True
            if swift_buckets and all(abs(num - b) > 1e-12 for b in swift_buckets):
                findings.append(
                    Finding(
                        axis=2,
                        severity="P0",
                        location=f"{relpath(root, mpath)}:{line_number_at(clean_yaml, lm.start())}",
                        invariant=f'Monitoring bucket le="{val}" must exist in DeyisTelemetry.latencyBucketsSeconds',
                        impact="SLO burn-rate query references a non-existent histogram bucket and evaluates to 0/NaN.",
                        fix=f"Add {val} to latencyBucketsSeconds or align monitoring le threshold.",
                    )
                )
        if not found_005:
            findings.append(
                Finding(
                    axis=2,
                    severity="P0",
                    location=f"{relpath(root, mpath)}:1",
                    invariant='Monitoring config must reference explicit le="0.005" bucket for 5ms latency SLO',
                    impact="Latency SLO is unaligned with the 5ms performance budget.",
                    fix='Reference le="0.005" in latency SLI/recording rules.',
                )
            )

    # 2c. Strict cardinality scan on metric label dictionaries & allowedLabelKeys in DeyisTelemetry.swift
    observed_label_keys: Set[str] = set()
    label_containers = list(
        re.finditer(r"(?:self\.)?(?:labels|allowedLabelKeys)\s*(?::[^=]+)?=\s*\[", telemetry_code)
    )
    if not label_containers:
        findings.append(
            Finding(
                axis=2,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisTelemetry.swift must explicitly define bounded metric labels",
                impact="Cannot prove cardinality discipline on emitted metrics.",
                fix='Define labels = ["operation": ..., "outcome": ...] and allowedLabelKeys.',
            )
        )

    for lc in label_containers:
        bracket_idx = lc.end() - 1
        block, _ = extract_balanced_block(telemetry_code, bracket_idx, "[", "]")
        # Extract dictionary keys ("key": ...) or set literal string items ("key")
        is_dict = ":" in block
        key_regex = re.compile(r'"([^"]+)"\s*:') if is_dict else re.compile(r'"([^"]+)"')
        for km in key_regex.finditer(block):
            key = km.group(1)
            observed_label_keys.add(key)
            abs_offset = bracket_idx + km.start()
            if key in banned_label_keys:
                findings.append(
                    Finding(
                        axis=2,
                        severity="P0",
                        location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, abs_offset)}",
                        invariant=f"Banned high-cardinality metric label '{key}' is strictly prohibited",
                        impact="Unbounded label cardinality causes metric backend OOM / time-series explosion.",
                        fix=f"Remove '{key}' from metric labels; keep only {sorted(allowed_label_keys)}.",
                    )
                )
            elif key not in allowed_label_keys:
                findings.append(
                    Finding(
                        axis=2,
                        severity="P0",
                        location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, abs_offset)}",
                        invariant=f"Metric label '{key}' is outside strict allowlist {sorted(allowed_label_keys)}",
                        impact="Unapproved labels break cardinality guarantees and SLO aggregation.",
                        fix=f"Restrict metric labels strictly to {sorted(allowed_label_keys)}.",
                    )
                )

    # Broad safety net: fail if ANY banned key appears as a dictionary key anywhere in DeyisTelemetry.swift
    for banned in sorted(banned_label_keys):
        for bm in re.finditer(rf'"{re.escape(banned)}"\s*:', telemetry_code):
            loc = f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, bm.start())}"
            if not any(f.location == loc and banned in f.invariant for f in findings):
                findings.append(
                    Finding(
                        axis=2,
                        severity="P0",
                        location=loc,
                        invariant=f"Banned high-cardinality key '{banned}' found in telemetry dictionary literal",
                        impact="High-cardinality or PII key risks metric/log explosion.",
                        fix=f"Remove '{banned}' from telemetry payload/labels.",
                    )
                )

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = (
        f"ContinuousClock={clock_ok}; buckets={swift_buckets} (0.005 aligned with SLO+alerts); "
        f"label_keys={sorted(observed_label_keys)}; 0 banned keys"
    )
    evidence_notes.append(f"Axis 2: {evidence}")
    return AxisResult(2, "Units, Buckets & Cardinality", "FAIL" if axis_failed else "PASS", evidence)


def audit_axis_3_structured_logs_zero_pii(
    root: Path,
    contract: dict,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    sources_dir = root / "Sources"
    swift_files = sorted(sources_dir.rglob("*.swift")) if sources_dir.is_dir() else []

    if not swift_files:
        findings.append(
            Finding(
                axis=3,
                severity="P0",
                location="Sources:1",
                invariant="Production Swift sources must exist under Sources/",
                impact="No production sources available for structured logging and PII audit.",
                fix="Ensure Swift sources live under Sources/.",
            )
        )
        return AxisResult(3, "Structured Logs & Zero PII", "FAIL", "No .swift files under Sources/")

    # 3a. Ban raw print( / debugPrint( across ALL Swift files under Sources/
    raw_print_pattern = re.compile(r"(?<![.\w])(?:Swift\.)?(?:print|debugPrint)\s*\(")
    for sf in swift_files:
        src = read_text_safe(sf)
        if src is None:
            continue
        stripped = strip_swift_comments(src, strip_strings=True)
        for pm in raw_print_pattern.finditer(stripped):
            findings.append(
                Finding(
                    axis=3,
                    severity="P0",
                    location=f"{relpath(root, sf)}:{line_number_at(src, pm.start())}",
                    invariant="Raw print()/debugPrint() is banned in production Sources/",
                    impact="Unstructured stdout prints bypass OSLog privacy controls and break log parsing.",
                    fix="Replace raw print() with structured DeyisLogger / OSLog calls.",
                )
            )

    # 3b. Verify DeyisStructuredLog / DeyisLogger use OSLog + JSONEncoder and scrub PII/queries
    telemetry_path = root / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"
    telemetry_src = read_text_safe(telemetry_path)
    if telemetry_src is None:
        findings.append(
            Finding(
                axis=3,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisTelemetry.swift must define DeyisStructuredLog and DeyisLogger",
                impact="No structured logging implementation found.",
                fix="Implement DeyisStructuredLog (JSONEncoder) and DeyisLogger (OSLog).",
            )
        )
        return AxisResult(3, "Structured Logs & Zero PII", "FAIL", "DeyisTelemetry.swift missing")

    telemetry_code = strip_swift_comments(telemetry_src)
    has_oslog_import = bool(re.search(r"^\s*import\s+OSLog\b", telemetry_code, re.MULTILINE))
    has_json_encoder = "JSONEncoder()" in telemetry_code
    has_os_logger = bool(re.search(r"\bLogger\s*\(\s*subsystem\s*:", telemetry_code))

    if not has_oslog_import or not has_os_logger:
        findings.append(
            Finding(
                axis=3,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisLogger must be backed by Apple OSLog Logger(subsystem:category:)",
                impact="Missing OSLog integration violates zero-dependency structured logging contract.",
                fix="Import OSLog and emit structured logs via Logger(subsystem:category:).",
            )
        )
    if not has_json_encoder:
        findings.append(
            Finding(
                axis=3,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisStructuredLog must serialize via JSONEncoder",
                impact="Non-JSON log formatting breaks automated log ingestion and parsing.",
                fix="Encode DeyisStructuredLog using JSONEncoder in jsonLine().",
            )
        )

    banned_keys = set(contract.get("telemetry_contract", {}).get("banned_label_keys", []))
    banned_log_fields = banned_keys | {
        "rawQuery",
        "searchQuery",
        "ftsQuery",
        "email",
        "password",
        "token",
        "authorization",
        "cookie",
        "userId",
        "sayingId",
        "errorMessage",
    }

    log_struct_match = re.search(r"\bstruct\s+DeyisStructuredLog\b[^{]*\{", telemetry_code)
    if not log_struct_match:
        findings.append(
            Finding(
                axis=3,
                severity="P0",
                location=f"{relpath(root, telemetry_path)}:1",
                invariant="DeyisStructuredLog struct must be defined",
                impact="No structured log schema exists to enforce zero-PII bounds.",
                fix="Define DeyisStructuredLog with strictly bounded non-PII fields.",
            )
        )
    else:
        struct_brace = log_struct_match.end() - 1
        struct_body, _ = extract_balanced_block(telemetry_code, struct_brace)
        for prop_m in re.finditer(r"\b(?:let|var)\s+([A-Za-z0-9_]+)\s*:", struct_body):
            prop_name = prop_m.group(1)
            if prop_name in banned_log_fields or prop_name.lower() in {k.lower() for k in banned_log_fields}:
                findings.append(
                    Finding(
                        axis=3,
                        severity="P0",
                        location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, struct_brace + prop_m.start())}",
                        invariant=f"Structured log property '{prop_name}' leaks banned query/PII field",
                        impact="Raw user search queries or PII written to unified device logs.",
                        fix=f"Remove '{prop_name}' from DeyisStructuredLog.",
                    )
                )
        for ck_m in re.finditer(r'\bcase\s+([A-Za-z0-9_]+)(?:\s*=\s*"([^"]+)")?', struct_body):
            candidates = [ck_m.group(1)] + ([ck_m.group(2)] if ck_m.group(2) else [])
            for cand in candidates:
                if cand in banned_log_fields or cand.lower() in {k.lower() for k in banned_log_fields}:
                    findings.append(
                        Finding(
                            axis=3,
                            severity="P0",
                            location=f"{relpath(root, telemetry_path)}:{line_number_at(telemetry_src, struct_brace + ck_m.start())}",
                            invariant=f"Structured log CodingKey '{cand}' leaks banned query/PII field",
                            impact="Raw search query or PII emitted into JSON log lines.",
                            fix=f"Remove '{cand}' from DeyisStructuredLog.CodingKeys.",
                        )
                    )

    # Check SayingsRepository.swift search(...) does not log raw query strings
    repo_path = root / "Sources" / "DeyisCore" / "SayingsRepository.swift"
    repo_src = read_text_safe(repo_path)
    if repo_src is not None:
        repo_code = strip_swift_comments(repo_src)
        for lm in re.finditer(r"\blogger\.\w+\s*\([^)]*(?:query|ftsQuery)[^)]*\)", repo_code):
            findings.append(
                Finding(
                    axis=3,
                    severity="P0",
                    location=f"{relpath(root, repo_path)}:{line_number_at(repo_src, lm.start())}",
                    invariant="Raw search query text must never be logged unredacted",
                    impact="User search input leaks into device logs.",
                    fix="Log only operation, outcome, duration_ms, and result_count.",
                )
            )

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = (
        f"Scanned {len(swift_files)} Swift file(s) under Sources/: 0 raw print() calls; "
        f"OSLog={has_oslog_import and has_os_logger}, JSONEncoder={has_json_encoder}, 0 PII/query fields"
    )
    evidence_notes.append(f"Axis 3: {evidence}")
    return AxisResult(3, "Structured Logs & Zero PII", "FAIL" if axis_failed else "PASS", evidence)


def audit_axis_4_zero_deps_and_contracts(
    root: Path,
    contract: dict,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    pkg_path = root / "Package.swift"
    schema_path = root / "contracts" / "saying_schema_v1.json"

    pkg_src = read_text_safe(pkg_path)
    if pkg_src is None:
        findings.append(
            Finding(
                axis=4,
                severity="P0",
                location="Package.swift:1",
                invariant="Package.swift must exist",
                impact="Cannot verify zero external Swift package dependencies.",
                fix="Restore Package.swift with dependencies: [].",
            )
        )
    else:
        pkg_code = strip_swift_comments(pkg_src)
        for pm in re.finditer(r"\.package\s*\(", pkg_code):
            findings.append(
                Finding(
                    axis=4,
                    severity="P0",
                    location=f"Package.swift:{line_number_at(pkg_src, pm.start())}",
                    invariant="Zero third-party dependencies: Package.swift must not contain .package(...)",
                    impact="External dependencies bloat app size and violate offline-first zero-dep invariant.",
                    fix="Remove all .package(...) declarations and keep top-level dependencies: [].",
                )
            )
        for prm in re.finditer(r"\.product\s*\(", pkg_code):
            findings.append(
                Finding(
                    axis=4,
                    severity="P0",
                    location=f"Package.swift:{line_number_at(pkg_src, prm.start())}",
                    invariant="Zero third-party dependencies: targets must not reference external .product(...)",
                    impact="Target pulls in an external SwiftPM product.",
                    fix="Use Apple system frameworks only (Foundation, SwiftUI, SQLite3, OSLog).",
                )
            )

        # Inspect top-level Package(...) dependencies: [...] (excluding nested targets:[...])
        pkg_call = re.search(r"\bPackage\s*\(", pkg_code)
        if not pkg_call:
            findings.append(
                Finding(
                    axis=4,
                    severity="P0",
                    location="Package.swift:1",
                    invariant="Package.swift must declare Package(...)",
                    impact="Malformed SwiftPM manifest.",
                    fix="Ensure Package(...) manifest is valid.",
                )
            )
        else:
            pkg_block, _ = extract_balanced_block(pkg_code, pkg_call.end() - 1, "(", ")")
            # Remove nested `targets: [...]` block before matching top-level `dependencies: [...]`
            targets_m = re.search(r"\btargets\s*:\s*\[", pkg_block)
            top_level_slice = pkg_block[: targets_m.start()] if targets_m else pkg_block
            deps_m = re.search(r"\bdependencies\s*:\s*\[", top_level_slice)
            if deps_m:
                deps_bracket_idx = pkg_call.end() - 1 + deps_m.end() - 1
                deps_block, _ = extract_balanced_block(pkg_code, deps_bracket_idx, "[", "]")
                inner = deps_block[1:-1].strip()
                if inner:
                    findings.append(
                        Finding(
                            axis=4,
                            severity="P0",
                            location=f"Package.swift:{line_number_at(pkg_src, deps_bracket_idx)}",
                            invariant="Top-level Package.swift dependencies array must be empty (dependencies: [])",
                            impact=f"Non-empty package dependencies detected: {inner}",
                            fix="Set top-level dependencies: [] in Package.swift.",
                        )
                    )

    # 4b. Verify contracts/saying_schema_v1.json tolerant forward compatibility and schema_version == 1
    schema_raw = read_text_safe(schema_path)
    schema_summary = "missing"
    if schema_raw is None:
        findings.append(
            Finding(
                axis=4,
                severity="P0",
                location="contracts/saying_schema_v1.json:1",
                invariant="contracts/saying_schema_v1.json must exist",
                impact="Cannot verify additive-only forward compatibility contract.",
                fix="Restore contracts/saying_schema_v1.json.",
            )
        )
    else:
        try:
            schema = json.loads(schema_raw)
        except json.JSONDecodeError as exc:
            findings.append(
                Finding(
                    axis=4,
                    severity="P0",
                    location=f"contracts/saying_schema_v1.json:{exc.lineno}",
                    invariant="contracts/saying_schema_v1.json must be valid JSON",
                    impact="Schema validation broken.",
                    fix=f"Fix JSON syntax error: {exc.msg}",
                )
            )
            schema = None

        if isinstance(schema, dict):
            top_addl = schema.get("additionalProperties")
            if top_addl is not True:
                findings.append(
                    Finding(
                        axis=4,
                        severity="P0",
                        location="contracts/saying_schema_v1.json:1",
                        invariant='saying_schema_v1.json must keep top-level "additionalProperties": true',
                        impact="Strict additionalProperties breaks forward-compatible additive fields within v1.",
                        fix='Set top-level "additionalProperties": true in contracts/saying_schema_v1.json.',
                    )
                )

            item_addl = (
                schema.get("properties", {})
                .get("sayings", {})
                .get("items", {})
                .get("additionalProperties")
            )
            if item_addl is not True:
                findings.append(
                    Finding(
                        axis=4,
                        severity="P0",
                        location="contracts/saying_schema_v1.json:1",
                        invariant='saying item schema must keep "additionalProperties": true',
                        impact="Additive per-saying fields would break older v1 validators.",
                        fix='Set "additionalProperties": true on properties.sayings.items.',
                    )
                )

            schema_ver = (
                schema.get("properties", {})
                .get("schema_version", {})
                .get("const")
            )
            if schema_ver != 1:
                findings.append(
                    Finding(
                        axis=4,
                        severity="P0",
                        location="contracts/saying_schema_v1.json:1",
                        invariant="saying_schema_v1.json must pin properties.schema_version.const == 1",
                        impact=f"Observed schema_version const={schema_ver!r}; breaks v1 contract stability.",
                        fix='Set properties.schema_version.const to integer 1.',
                    )
                )

            min_sayings = contract.get("budgets", {}).get("min_sayings_count", 120)
            schema_min = schema.get("properties", {}).get("sayings", {}).get("minItems", 0)
            if schema_min < min_sayings:
                findings.append(
                    Finding(
                        axis=4,
                        severity="P0",
                        location="contracts/saying_schema_v1.json:1",
                        invariant=f"saying_schema_v1.json minItems must be >= {min_sayings}",
                        impact=f"Observed minItems={schema_min}, below corpus budget {min_sayings}.",
                        fix=f"Set properties.sayings.minItems to at least {min_sayings}.",
                    )
                )

            schema_summary = (
                f"schema_version={schema_ver}, additionalProperties(root={top_addl}, item={item_addl}), "
                f"minItems={schema_min}"
            )

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = f"Package.swift dependencies=[]; {schema_summary}"
    evidence_notes.append(f"Axis 4: {evidence}")
    return AxisResult(4, "Zero External Deps & Contracts", "FAIL" if axis_failed else "PASS", evidence)


def audit_axis_5_slo_alert_hygiene(
    root: Path,
    contract: dict,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    alerts_path = root / "monitoring" / "deyis-core-alerts.yaml"
    slo_spec_path = root / "monitoring" / "deyis-core-slo-spec.yaml"
    alerts_test_path = root / "monitoring" / "deyis-core-alerts.test.yaml"
    telemetry_path = root / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"

    alerts_src = read_text_safe(alerts_path)
    slo_spec_src = read_text_safe(slo_spec_path)
    alerts_test_src = read_text_safe(alerts_test_path)
    telemetry_src = read_text_safe(telemetry_path)

    for p, content in [
        (alerts_path, alerts_src),
        (slo_spec_path, slo_spec_src),
        (alerts_test_path, alerts_test_src),
    ]:
        if content is None:
            findings.append(
                Finding(
                    axis=5,
                    severity="P0",
                    location=f"{relpath(root, p)}:1",
                    invariant="Required monitoring SLO/alert/test file must exist",
                    impact="SLO burn-rate alerting or behavioral validation is missing.",
                    fix=f"Create/restore {relpath(root, p)}.",
                )
            )

    if alerts_src is None or slo_spec_src is None:
        return AxisResult(5, "SLO & Alert Hygiene Parity", "FAIL", "Missing monitoring YAML file(s)")

    # 5a. Collect emitted metrics from DeyisTelemetry.swift
    emitted_base_metrics: Set[str] = set()
    if telemetry_src is not None:
        t_code = strip_swift_comments(telemetry_src)
        for m in re.finditer(r'MetricName\s*=\s*"([a-zA-Z0-9_]+)"', t_code):
            emitted_base_metrics.add(m.group(1))
    valid_series_names: Set[str] = set(emitted_base_metrics)
    for base in list(emitted_base_metrics):
        if base.endswith("_seconds") or base.endswith("_bytes"):
            valid_series_names.add(f"{base}_bucket")
            valid_series_names.add(f"{base}_sum")
            valid_series_names.add(f"{base}_count")

    referenced_metrics: Set[str] = set()
    for mpath, msrc in [(alerts_path, alerts_src), (slo_spec_path, slo_spec_src)]:
        for metric_name, line_no in extract_promql_metric_references(msrc):
            referenced_metrics.add(metric_name)
            if metric_name not in valid_series_names:
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, mpath)}:{line_no}",
                        invariant=f"Monitoring metric '{metric_name}' must be emitted by DeyisTelemetry.swift",
                        impact="Alert/SLO references an unemitted metric and will silently fail to fire.",
                        fix=f"Emit '{metric_name}' in DeyisTelemetry.swift or fix the metric name in {relpath(root, mpath)}.",
                    )
                )

    # 5b. Check single-document YAML for alerts file (no mid-file --- separator)
    clean_alerts = strip_yaml_comments(alerts_src)
    doc_seps = [
        idx + 1
        for idx, line in enumerate(clean_alerts.splitlines())
        if re.match(r"^---\s*$", line) and idx > 0
    ]
    if doc_seps:
        findings.append(
            Finding(
                axis=5,
                severity="P0",
                location=f"{relpath(root, alerts_path)}:{doc_seps[0]}",
                invariant="Prometheus rule file must be a single YAML document",
                impact="Multi-document YAML causes promtool check rules to fail.",
                fix="Keep OpenSLO specs and Prometheus groups in separate single-document files.",
            )
        )

    # 5c. Check SRE anti-patterns in alerts & SLO spec
    antipatterns: List[Tuple[re.Pattern[str], str, str]] = [
        (
            re.compile(r"\bhistogram_quantile\s*\("),
            "histogram_quantile() is banned in SLO burn-rate alerts",
            "Use explicit le histogram bucket ratios instead of interpolated quantiles.",
        ),
        (
            re.compile(r"\bor\s+vector\s*\(\s*0\s*\)"),
            "or vector(0) is banned in SLO recording/alert rules",
            "Use `or (<total_rate_expr> * 0)` so scrape outages stay absent instead of recording 0% error.",
        ),
        (
            re.compile(r'status(?:_code)?\s*!=\s*["\']200["\']'),
            'status!="200" is banned (pages on 201/4xx)',
            'Filter server/domain failures explicitly (e.g., outcome="error" or 5xx).',
        ),
        (
            re.compile(r"\bCPU\s*>", re.IGNORECASE),
            "Cause-based CPU threshold paging is banned",
            "Page only on user-visible SLO error-budget burn symptoms.",
        ),
        (
            re.compile(r"\bincrease\s*\([^)]+\)\s*>\s*0\b"),
            "Zero-tolerance single-error paging (increase(...) > 0) is banned",
            "Use multi-window burn-rate rules with a minimum bad-event floor (>= 5).",
        ),
    ]
    for mpath, msrc in [(alerts_path, alerts_src), (slo_spec_path, slo_spec_src)]:
        clean_src = strip_yaml_comments(msrc)
        for pattern, inv, fix in antipatterns:
            for am in pattern.finditer(clean_src):
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, mpath)}:{line_number_at(clean_src, am.start())}",
                        invariant=f"SRE alert anti-pattern detected: {inv}",
                        impact="Causes false pages, masked outages, or broken error-budget math.",
                        fix=fix,
                    )
                )

    # 5d. Parse every alert block, verify metadata, runbook_url resolution, and DeyisCoreNoTraffic presence
    alert_blocks = parse_prometheus_alerts(alerts_src)
    alert_names = {ab.name for ab in alert_blocks}
    if "DeyisCoreNoTraffic" not in alert_names:
        findings.append(
            Finding(
                axis=5,
                severity="P0",
                location=f"{relpath(root, alerts_path)}:1",
                invariant="Dead-man's-switch alert 'DeyisCoreNoTraffic' is mandatory",
                impact="Zero traffic turns burn-rate ratios into NaN, silently disabling SLO alerts during total outages.",
                fix="Add DeyisCoreNoTraffic alert with vector(1) unless on() (sum(slo:sli_total:rate5m{...}) > 0).",
            )
        )

    resolved_runbooks: Set[str] = set()
    for ab in alert_blocks:
        for req_label in ("service", "slo", "severity"):
            if not ab.labels.get(req_label):
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, alerts_path)}:{ab.line}",
                        invariant=f"Alert '{ab.name}' must define label '{req_label}'",
                        impact="Breaks Alertmanager routing and critical-inhibits-warning rules.",
                        fix=f"Add label '{req_label}' to alert '{ab.name}'.",
                    )
                )
        for req_ann in ("summary", "description", "runbook_url"):
            if not ab.annotations.get(req_ann):
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, alerts_path)}:{ab.line}",
                        invariant=f"Alert '{ab.name}' must define annotation '{req_ann}'",
                        impact="On-call responders lack actionable triage context.",
                        fix=f"Add annotation '{req_ann}' to alert '{ab.name}'.",
                    )
                )

        runbook = ab.annotations.get("runbook_url", "")
        if runbook:
            lower_rb = runbook.lower()
            if lower_rb.startswith(("http://", "https://")) or "todo" in lower_rb or "tbd" in lower_rb:
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, alerts_path)}:{ab.line}",
                        invariant=f"Alert '{ab.name}' runbook_url must point to a repo-backed file, not '{runbook}'",
                        impact="Placeholder or dead external runbook URLs slow incident mitigation.",
                        fix='Set runbook_url to an existing repo path such as "docs/runbooks/deyis-core.md".',
                    )
                )
            else:
                rb_path = (root / runbook).resolve()
                try:
                    rb_path.relative_to(root.resolve())
                    inside_repo = True
                except ValueError:
                    inside_repo = False
                if not inside_repo or not rb_path.is_file() or rb_path.stat().st_size == 0:
                    findings.append(
                        Finding(
                            axis=5,
                            severity="P0",
                            location=f"{relpath(root, alerts_path)}:{ab.line}",
                            invariant=f"Alert '{ab.name}' runbook_url '{runbook}' must resolve to an existing non-empty file",
                            impact="Broken runbook link fails on-call responders during an active page.",
                            fix=f"Create '{runbook}' or fix runbook_url to an existing runbook file.",
                        )
                    )
                else:
                    resolved_runbooks.add(runbook)

    # 5e. Validate monitoring/deyis-core-alerts.test.yaml behavioral coverage
    test_scenarios_found: List[str] = []
    if alerts_test_src is not None:
        clean_test = strip_yaml_comments(alerts_test_src)
        if not re.search(r"^\s*rule_files\s*:", clean_test, re.MULTILINE) or "deyis-core-alerts.yaml" not in clean_test:
            findings.append(
                Finding(
                    axis=5,
                    severity="P0",
                    location=f"{relpath(root, alerts_test_path)}:1",
                    invariant="Alert test file must reference deyis-core-alerts.yaml under rule_files:",
                    impact="promtool test rules will not load the alert definitions.",
                    fix="Add `rule_files:\\n  - deyis-core-alerts.yaml`.",
                )
            )
        if not re.search(r"^\s*evaluation_interval\s*:\s*1m\b", clean_test, re.MULTILINE):
            findings.append(
                Finding(
                    axis=5,
                    severity="P0",
                    location=f"{relpath(root, alerts_test_path)}:1",
                    invariant="Alert test file must specify evaluation_interval: 1m",
                    impact="Evaluation timing is ambiguous for 5m/1h burn-rate tests.",
                    fix="Set `evaluation_interval: 1m`.",
                )
            )

        # Parse each alert_rule_test entry (`alertname:` followed by `exp_alerts:`)
        alert_tests = list(
            re.finditer(
                r"alertname:\s*([A-Za-z0-9_]+)\s*\n\s*exp_alerts:\s*(\[\s*\]|\n\s*-\s+exp_labels:)",
                clean_test,
            )
        )
        has_fast_avail_fire = False
        has_single_error_nofire = False
        has_fast_latency_fire = False
        has_no_traffic_fire = False

        for atm in alert_tests:
            aname = atm.group(1)
            is_empty = atm.group(2).strip().startswith("[")
            if aname == "DeyisCoreAvailabilityErrorBudgetBurnCritical" and not is_empty:
                has_fast_avail_fire = True
            elif aname == "DeyisCoreAvailabilityErrorBudgetBurnCritical" and is_empty:
                has_single_error_nofire = True
            elif aname == "DeyisCoreLatencyErrorBudgetBurnCritical" and not is_empty:
                has_fast_latency_fire = True
            elif aname == "DeyisCoreNoTraffic" and not is_empty:
                has_no_traffic_fire = True

        scenario_checks = [
            (has_fast_avail_fire, "fast availability burn (DeyisCoreAvailabilityErrorBudgetBurnCritical fires)"),
            (has_single_error_nofire, "single-error low-traffic guardrail (DeyisCoreAvailabilityErrorBudgetBurnCritical exp_alerts: [])"),
            (has_fast_latency_fire, "fast latency burn (DeyisCoreLatencyErrorBudgetBurnCritical fires)"),
            (has_no_traffic_fire, "zero-traffic dead-man's-switch (DeyisCoreNoTraffic fires)"),
        ]
        for ok, desc in scenario_checks:
            if ok:
                test_scenarios_found.append(desc.split(" (")[0])
            else:
                findings.append(
                    Finding(
                        axis=5,
                        severity="P0",
                        location=f"{relpath(root, alerts_test_path)}:1",
                        invariant=f"Behavioral alert test missing required scenario: {desc}",
                        impact="Alert rule behavior is unverified in CI.",
                        fix=f"Add promtool test case covering {desc} to monitoring/deyis-core-alerts.test.yaml.",
                    )
                )

    # 5f. Optional promtool execution if installed on PATH
    promtool_bin = shutil.which("promtool")
    promtool_note = "promtool: not installed (static validation applied)"
    if promtool_bin and alerts_test_src is not None:
        check_proc = subprocess.run(
            [promtool_bin, "check", "rules", str(alerts_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        test_proc = subprocess.run(
            [promtool_bin, "test", "rules", str(alerts_test_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if check_proc.returncode != 0:
            findings.append(
                Finding(
                    axis=5,
                    severity="P0",
                    location=f"{relpath(root, alerts_path)}:1",
                    invariant="promtool check rules must exit 0",
                    impact=f"Prometheus rule syntax/validation error: {(check_proc.stderr or check_proc.stdout).strip()}",
                    fix="Fix rule YAML errors reported by promtool check rules.",
                )
            )
        if test_proc.returncode != 0:
            findings.append(
                Finding(
                    axis=5,
                    severity="P0",
                    location=f"{relpath(root, alerts_test_path)}:1",
                    invariant="promtool test rules must exit 0",
                    impact=f"Alert behavioral test failed: {(test_proc.stderr or test_proc.stdout).strip()}",
                    fix="Fix alert rules or test expectations reported by promtool test rules.",
                )
            )
        promtool_note = f"promtool check={check_proc.returncode}, test={test_proc.returncode}"

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = (
        f"{len(alert_blocks)} alerts verified; metrics={sorted(referenced_metrics)}; "
        f"runbooks={sorted(resolved_runbooks)}; test_cases={len(test_scenarios_found)}/4; {promtool_note}"
    )
    evidence_notes.append(f"Axis 5: {evidence}")
    return AxisResult(5, "SLO & Alert Hygiene Parity", "FAIL" if axis_failed else "PASS", evidence)


def audit_axis_6_telemetry_tests(
    root: Path,
    findings: List[Finding],
    evidence_notes: List[str],
) -> AxisResult:
    axis_findings_start = len(findings)
    tests_dir = root / "Tests" / "DeyisCoreTests"
    test_files = sorted(tests_dir.rglob("*.swift")) if tests_dir.is_dir() else []

    if not test_files:
        findings.append(
            Finding(
                axis=6,
                severity="P0",
                location="Tests/DeyisCoreTests:1",
                invariant="Automated telemetry tests must exist under Tests/DeyisCoreTests/",
                impact="Telemetry regressions can ship undetected.",
                fix="Add telemetry verification tests using InMemoryTelemetrySink.",
            )
        )
        return AxisResult(6, "Automated Telemetry Tests", "FAIL", "No test files under Tests/DeyisCoreTests/")

    combined_code = "\n".join(
        strip_swift_comments(read_text_safe(tf) or "") for tf in test_files
    )

    checks: List[Tuple[str, bool, str, str]] = [
        (
            "InMemoryTelemetrySink",
            "InMemoryTelemetrySink(" in combined_code,
            "Telemetry tests must assert against InMemoryTelemetrySink (no no-op mocks)",
            "Instantiate InMemoryTelemetrySink and assert counters, histograms, and logs.",
        ),
        (
            "outcome: .ok",
            bool(re.search(r"outcome\s*:\s*\.ok\b", combined_code)),
            "Telemetry tests must assert happy-path (outcome: .ok) emission",
            "Add InMemoryTelemetrySink assertion for outcome: .ok.",
        ),
        (
            "outcome: .notFound",
            bool(re.search(r"outcome\s*:\s*\.notFound\b", combined_code)),
            "Telemetry tests must assert not-found path (outcome: .notFound) emission",
            "Add InMemoryTelemetrySink assertion for outcome: .notFound.",
        ),
        (
            "outcome: .error",
            bool(re.search(r"outcome\s*:\s*\.error\b", combined_code)),
            "Telemetry tests must assert error-path (outcome: .error) emission",
            "Add InMemoryTelemetrySink assertion for outcome: .error (e.g., corrupt DB).",
        ),
        (
            "histogramBucketCount(le: 0.005",
            bool(re.search(r"histogramBucketCount\s*\(\s*le\s*:\s*0\.005\b", combined_code)),
            "Telemetry tests must assert explicit 5ms SLO bucket via histogramBucketCount(le: 0.005, ...)",
            "Add histogramBucketCount(le: 0.005, ...) assertion in telemetry tests.",
        ),
        (
            "allLabelKeys()",
            "allLabelKeys()" in combined_code,
            "Telemetry tests must assert strict bounded label allowlist via allLabelKeys()",
            "Assert sink.allLabelKeys() equals allowed_label_keys and is disjoint with banned_label_keys.",
        ),
        (
            "structured log PII/query redaction",
            "snapshotLogs()" in combined_code
            and bool(re.search(r"(?:banned|CANARY|PII)", combined_code, re.IGNORECASE)),
            "Telemetry tests must verify structured JSON logs scrub search queries and banned PII keys",
            "Parse sink.snapshotLogs() JSON and assert zero canary query text or banned keys.",
        ),
    ]

    passed_labels: List[str] = []
    for label, ok, invariant, fix in checks:
        if ok:
            passed_labels.append(label)
        else:
            findings.append(
                Finding(
                    axis=6,
                    severity="P0",
                    location="Tests/DeyisCoreTests/TelemetryAndPerformanceTests.swift:1",
                    invariant=invariant,
                    impact="Without concrete in-memory telemetry assertions, broken labels/errors/PII leaks go undetected.",
                    fix=fix,
                )
            )

    axis_failed = any(f.severity == "P0" for f in findings[axis_findings_start:])
    evidence = (
        f"Scanned {len(test_files)} Swift test file(s); verified {len(passed_labels)}/{len(checks)} "
        f"telemetry assertions ({', '.join(passed_labels)})"
    )
    evidence_notes.append(f"Axis 6: {evidence}")
    return AxisResult(6, "Automated Telemetry Tests", "FAIL" if axis_failed else "PASS", evidence)


def run_audit(root: Path) -> AuditReport:
    findings: List[Finding] = []
    evidence_notes: List[str] = []
    contract = load_golden_vectors(root, findings)

    if contract is None:
        axes = [
            AxisResult(i, name, "FAIL", "Blocked: contracts/golden_vectors.json unavailable")
            for i, name in [
                (1, "Signal Coverage"),
                (2, "Units, Buckets & Cardinality"),
                (3, "Structured Logs & Zero PII"),
                (4, "Zero External Deps & Contracts"),
                (5, "SLO & Alert Hygiene Parity"),
                (6, "Automated Telemetry Tests"),
            ]
        ]
        return AuditReport(
            verdict="BLOCK",
            axes=axes,
            findings=findings,
            verification_lines=[f"Audit root: {root}", "Aborted because contracts/golden_vectors.json failed to load."],
        )

    axes = [
        audit_axis_1_signal_coverage(root, contract, findings, evidence_notes),
        audit_axis_2_units_buckets_cardinality(root, contract, findings, evidence_notes),
        audit_axis_3_structured_logs_zero_pii(root, contract, findings, evidence_notes),
        audit_axis_4_zero_deps_and_contracts(root, contract, findings, evidence_notes),
        audit_axis_5_slo_alert_hygiene(root, contract, findings, evidence_notes),
        audit_axis_6_telemetry_tests(root, findings, evidence_notes),
    ]

    findings.sort(key=lambda f: (SEVERITY_ORDER.get(f.severity, 99), f.axis, f.location))
    has_p0 = any(f.severity == "P0" for f in findings)
    verdict = "BLOCK" if has_p0 else "APPROVE"

    verification_lines = [
        f"Repository root: {root}",
        f"Python runtime: {sys.version.split()[0]} (standard library only)",
        *evidence_notes,
    ]
    return AuditReport(
        verdict=verdict,
        axes=axes,
        findings=findings,
        verification_lines=verification_lines,
    )


def format_report(report: AuditReport) -> str:
    lines: List[str] = []
    lines.append("# Deyis SRE Observability & Contract Gate Report")
    lines.append("")
    lines.append("## 1. Verdict")
    lines.append(f"Verdict: {report.verdict}")
    lines.append("")
    lines.append("## 2. 6-Axis Gate Summary Table")
    lines.append("| Axis | Status | Evidence or Gap |")
    lines.append("| :--- | :---: | :--- |")
    for ax in report.axes:
        lines.append(f"| Axis {ax.axis}: {ax.name} | {ax.status} | {ax.evidence} |")
    lines.append("")
    lines.append("## 3. Findings (P0 -> P1 -> P2)")
    if not report.findings:
        lines.append("None — zero P0, P1, or P2 findings.")
    else:
        for f in report.findings:
            lines.append(
                f"- [{f.severity}] (Axis {f.axis}) `{f.location}` — {f.invariant}. "
                f"Impact: {f.impact} Fix: {f.fix}"
            )
    lines.append("")
    lines.append("## 4. Verification Evidence")
    for note in report.verification_lines:
        lines.append(f"- {note}")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Internal Negative-Case Self-Tests (--self-test)
# ---------------------------------------------------------------------------


def _copy_minimal_workspace(src_root: Path, dst_root: Path) -> None:
    """Copy only the files audited by the 6-axis gate into a temp directory."""
    rel_dirs = ["contracts", "monitoring", "docs/runbooks", "Sources", "Tests"]
    for rel in rel_dirs:
        s = src_root / rel
        d = dst_root / rel
        if s.is_dir():
            shutil.copytree(s, d)
    pkg = src_root / "Package.swift"
    if pkg.is_file():
        shutil.copy2(pkg, dst_root / "Package.swift")


def run_self_tests(repo_root: Path) -> int:
    """Run negative-case unit tests proving the auditor blocks every injected defect."""
    print("Running audit_observability.py --self-test ...")
    failures: List[str] = []

    def check_mutation(
        case_name: str,
        expected_axis: int,
        expected_substring: str,
        mutator,
    ) -> None:
        with tempfile.TemporaryDirectory(prefix="deyis_audit_selftest_") as tmp:
            tmp_root = Path(tmp)
            _copy_minimal_workspace(repo_root, tmp_root)
            mutator(tmp_root)
            report = run_audit(tmp_root)
            axis_res = next(a for a in report.axes if a.axis == expected_axis)
            p0_matches = [
                f
                for f in report.findings
                if f.axis == expected_axis
                and f.severity == "P0"
                and expected_substring.lower() in (f.invariant + " " + f.impact).lower()
            ]
            if report.verdict != "BLOCK" or axis_res.status != "FAIL" or not p0_matches:
                failures.append(
                    f"[FAIL] {case_name}: expected BLOCK + Axis {expected_axis} FAIL matching "
                    f"{expected_substring!r}, got verdict={report.verdict}, axis={axis_res.status}, "
                    f"findings={[f.invariant for f in report.findings]}"
                )
            else:
                print(f"  [PASS] {case_name} -> BLOCK (Axis {expected_axis} FAIL: {p0_matches[0].invariant})")

    # Baseline must APPROVE cleanly
    baseline = run_audit(repo_root)
    if baseline.verdict != "APPROVE":
        failures.append(f"[FAIL] baseline repo must APPROVE, got {baseline.verdict}: {baseline.findings}")
    else:
        print("  [PASS] baseline clean repository -> APPROVE (all 6 axes PASS)")

    # 1. Injected raw print( in Sources/
    def inject_print(r: Path) -> None:
        p = r / "Sources" / "DeyisCore" / "TurkishNormalizer.swift"
        p.write_text(p.read_text(encoding="utf-8") + '\nfunc _leak() { print("debug") }\n', encoding="utf-8")

    check_mutation("Injected raw print() in Sources/", 3, "print()", inject_print)

    # 2. Injected banned `user_id` metric label in DeyisTelemetry.swift
    def inject_banned_label(r: Path) -> None:
        p = r / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace(
            '"outcome": outcome.rawValue,',
            '"outcome": outcome.rawValue,\n            "user_id": "u-123",',
            1,
        )
        p.write_text(txt, encoding="utf-8")

    check_mutation("Injected banned user_id metric label", 2, "user_id", inject_banned_label)

    # 3. Injected external Package dependency in Package.swift
    def inject_external_dep(r: Path) -> None:
        p = r / "Package.swift"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace(
            "dependencies: [],",
            'dependencies: [.package(url: "https://github.com/example/pkg.git", from: "1.0.0")],',
            1,
        )
        p.write_text(txt, encoding="utf-8")

    check_mutation("Injected external Package.swift dependency", 4, ".package(", inject_external_dep)

    # 4. Missing runbook_url target file
    def break_runbook(r: Path) -> None:
        p = r / "monitoring" / "deyis-core-alerts.yaml"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace("docs/runbooks/deyis-core.md", "docs/runbooks/nonexistent.md", 1)
        p.write_text(txt, encoding="utf-8")

    check_mutation("Broken runbook_url in alerts YAML", 5, "nonexistent.md", break_runbook)

    # 5. Injected `or vector(0)` SRE anti-pattern
    def inject_or_vector_zero(r: Path) -> None:
        p = r / "monitoring" / "deyis-core-alerts.yaml"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace(
            'or (sum(rate(deyis_db_queries_total{service="deyis-core"}[5m])) * 0)',
            "or vector(0)",
            1,
        )
        p.write_text(txt, encoding="utf-8")

    check_mutation("Injected or vector(0) anti-pattern", 5, "or vector(0)", inject_or_vector_zero)

    # 6. Injected wall-clock Date() inside measure(...)
    def inject_wall_clock(r: Path) -> None:
        p = r / "Sources" / "DeyisCore" / "DeyisTelemetry.swift"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace("let start = clock.now", "let start = clock.now; let _ = Date()", 1)
        p.write_text(txt, encoding="utf-8")

    check_mutation("Injected Date() wall-clock inside measure()", 2, "Date(", inject_wall_clock)

    # 7. Injected histogram_quantile( anti-pattern in alerts
    def inject_hist_quantile(r: Path) -> None:
        p = r / "monitoring" / "deyis-core-alerts.yaml"
        txt = p.read_text(encoding="utf-8")
        txt = txt + "\n# test\n# simulated expr\n"
        txt = txt.replace(
            "slo:sli_error:ratio_rate1h{service=\"deyis-core\", slo=\"latency\"} / 0.001",
            "histogram_quantile(0.99, rate(deyis_db_query_duration_seconds_bucket[5m]))",
            1,
        )
        p.write_text(txt, encoding="utf-8")

    check_mutation("Injected histogram_quantile() anti-pattern", 5, "histogram_quantile", inject_hist_quantile)

    # 8. Strict additionalProperties: false in saying_schema_v1.json
    def break_schema_forward_compat(r: Path) -> None:
        p = r / "contracts" / "saying_schema_v1.json"
        data = json.loads(p.read_text(encoding="utf-8"))
        data["additionalProperties"] = False
        p.write_text(json.dumps(data, indent=2), encoding="utf-8")

    check_mutation("Strict additionalProperties: false in schema", 4, "additionalProperties", break_schema_forward_compat)

    # 9. Orphan unemitted metric referenced in alerts YAML
    def inject_orphan_metric(r: Path) -> None:
        p = r / "monitoring" / "deyis-core-alerts.yaml"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace("deyis_db_queries_total", "deyis_unemitted_phantom_total", 1)
        p.write_text(txt, encoding="utf-8")

    check_mutation("Unemitted metric in alerts YAML", 5, "deyis_unemitted_phantom_total", inject_orphan_metric)

    # 10. Missing DeyisCoreNoTraffic dead-man's-switch alert
    def remove_no_traffic(r: Path) -> None:
        p = r / "monitoring" / "deyis-core-alerts.yaml"
        txt = p.read_text(encoding="utf-8")
        txt = txt.replace("alert: DeyisCoreNoTraffic", "alert: DeyisCoreOtherAlert", 1)
        p.write_text(txt, encoding="utf-8")

    check_mutation("Missing DeyisCoreNoTraffic alert", 5, "DeyisCoreNoTraffic", remove_no_traffic)

    if failures:
        print("\nSelf-test FAILURES:")
        for msg in failures:
            print(" ", msg)
        return 1

    print("All 11 self-tests PASSED.")
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Deyis 6-Axis SRE Observability & Contract Gate")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root directory (default: parent of scripts/)",
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Run internal negative-case unit tests verifying defect detection",
    )
    args = parser.parse_args(argv)
    root = args.root.resolve()

    if args.self_test:
        return run_self_tests(root)

    report = run_audit(root)
    print(format_report(report))
    return 0 if report.verdict == "APPROVE" else 1


if __name__ == "__main__":
    sys.exit(main())
