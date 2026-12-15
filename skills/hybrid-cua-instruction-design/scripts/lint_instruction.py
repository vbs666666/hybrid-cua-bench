#!/usr/bin/env python3
"""Methodological quality linter for Hybrid CUA benchmark instruction.md files (v2.0.0).

Grounded in 5-Bucket information separation & Criterion-Anchor co-design:
  Hard ERRORs (block delivery):
    - Missing leading Harbor canary HTML comment
    - Raw LaTeX ($...$) — evaluated agents read plain UTF-8 Markdown, never KaTeX
    - Legacy channel boilerplate or harness/audit-hook blacklist leakage
    - Benchmark-internal meta-jargon (自动化验收 / 程序化验收 / 反伪造红线 / 最小外部锚点 / 回归基线 / 优化 O1..O5)
    - Leaked verifier pixel/physics/CV formulas or synthetic test probes (R,G,B <, IoU >=, dt <= 0, etc.)
    - Extreme single-line prose walls of text (> 460 display units outside tables/code blocks)

  Methodological WARNs (5-Bucket & Co-Design diagnostics):
    - Explicit bug-list section headings (bugs should be discovered organically during engineering & testing)
    - Bucket-3 routine domain-craft spoon-feeding (textbook 3D/mesh/import checkboxes)
    - Bucket-5 tuning bounds & oracle reference tuning cheat-sheet tables
    - Cross-section filename repetition (same asset/config repeated >= 4 times)
    - Hardcoded container /workspace/ paths instead of benchmark environment variables
    - High semantic volume (> 900 word-equiv advisory)
"""

from __future__ import annotations

import argparse
import ast
import collections
import pathlib
import re
import sys
from dataclasses import dataclass
from typing import Any


@dataclass
class Finding:
    severity: str  # "ERROR" or "WARN"
    rule: str
    line: int
    message: str


INLINE_CODE_RE = re.compile(r"`[^`\n]+`")

# 1. Raw LaTeX patterns inside $...$ (applied AFTER stripping inline backtick spans)
LATEX_DOLLAR_RE = re.compile(
    r"(?<!\\)\$"
    r"(?:[^$\n]*?(?:\\(?:text|ge|le|times|circ|approx|pm|cdot|frac|mathrm|operatorname)|[\^_]\{?[0-9a-zA-Z])[^$\n]*?|"
    r"[0-9][0-9.\s–\-×x]*?(?:m|s|px|%|°)?)"
    r"(?<!\\)\$"
)

# 2. Harness / audit-hook blacklist & legacy channel boilerplate
FORBIDDEN_HOOK_PATTERNS = [
    (r"##\s*三、操作与通道约束", "legacy-channel-boilerplate", "Embeds legacy runtime channel boilerplate; inject via Harbor extra_instructions instead."),
    (r"audit_channel\.py|bridge_audit\.json", "leaked-audit-internals", "Leaks harness audit internals (`audit_channel.py` / `bridge_audit.json`); keep harness rules in extra_instructions."),
    (r"extra_instructions|channel_violation", "leaked-harness-internals", "Exposes internal harness terminology (`extra_instructions` / `channel_violation`) in task instructions."),
]

# 3. Benchmark/verifier meta-jargon & internal planning codes
META_JARGON_PATTERNS = [
    (r"自动化验收|程序化验收", "benchmark-meta-jargon", "Mentions grading mechanics ('自动化验收'/'程序化验收'); write as a natural engineering work order."),
    (r"反伪造红线", "benchmark-meta-jargon", "Uses benchmark meta-heading '反伪造红线'; state domain constraints naturally."),
    (r"最小外部锚点|Minimal External Anchors", "benchmark-meta-jargon", "Uses benchmark meta-heading '最小外部锚点'; state required paths inline once."),
    (r"回归基线", "benchmark-meta-jargon", "Uses test jargon '回归基线'; state naturally which existing behaviors must remain intact."),
    (r"(?:优化\s*O[1-9]|[\(（]O[1-9][\)）])", "internal-plan-id", "Exposes internal planning code (e.g. '优化 O1'); remove internal numbering."),
]

# 4. Leaked low-level verifier assertions / pixel inequalities / synthetic probes
LEAKED_VERIFIER_PATTERNS = [
    (r"R\s*,\s*G\s*,\s*B\s*[<>]=?|亮度对比度\s*[<>]=?", "leaked-verifier-threshold", "Leaks RGBA/luminance pixel assertion threshold; describe visual style naturally and keep thresholds in tests/ & rubrics/."),
    (r"(?:dt|delta_?t|timestep)\s*<=\s*0|零步长.{0,10}NaN|帧间隔为零", "leaked-test-probe", "Leaks synthetic zero-dt test probe; state general pause/step-size robustness or omit basic craft."),
    (r"(?:IoU|SSIM|Chamfer|CIELab|CIELAB|F1|RMS_[a-zA-Z]+)\s*[<>]=?", "leaked-verifier-threshold", "Leaks CV/geometry/physics grading metric threshold; keep verifier metrics strictly inside tests/ & rubrics/."),
]

# 5. Methodological WARNs (Explicit bug lists, Bucket-3 domain-craft, Bucket-5 tuning leaks, repetition)
DOMAIN_CRAFT_WARN_PATTERNS = [
    (r"^#+\s*.*(?:待排查缺陷|待修复缺陷|已知缺陷|缺陷清单|原生缺陷修复|Bug\s*清单)", "explicit-bug-list", "Dedicated bug-list heading detected; bugs should be discovered organically during task completion and testing rather than listed in instruction.md."),
    (r"(?:非\s*sRGB|禁用\s*sRGB|Linear\s*方式导入|关闭\s*Mipmap)", "bucket3-domain-craft", "Lists routine texture/image import checkboxes; verify whether this is a non-obvious contract or Bucket-3 craft."),
    (r"(?:法线朝外|无退化\s*UV|负缩放|退化缩放)", "bucket3-domain-craft", "Lists standard 3D mesh hygiene (outward normals / non-degenerate UVs / no negative scale); avoid textbook checklists."),
]

INSPECTOR_BOUND_WARN_RE = re.compile(
    r"`[A-Z][A-Za-z0-9_]{5,}`\s*(?:[<>]=?\s*\d|约\s*\d+(?:\.\d+)?\s*[–\-~]\s*\d)"
    r"|`[A-Z][A-Za-z0-9_]{5,}\s*[<>]=?\s*\d"
)

ORACLE_TUNING_TABLE_RE = re.compile(r"\|\s*(?:参考值|参考参数|调优参数|目标数值)\s*\|")
INTERNAL_MATH_TRANSCRIPTION_RE = re.compile(r"saturate\s*\(|Overlay\s*混合|通道含义")
HARDCODED_WORKSPACE_RE = re.compile(r"/workspace/(?:project|art_source|source_assets|artifacts|dcc_artifacts|dcc_scripts|pipeline_scripts|\.bridge_io)")
ASSET_FILENAME_RE = re.compile(
    r"\b[A-Za-z0-9_.-]+\.(?:step|stp|FCStd|blend|fbx|obj|stl|glb|gltf|dae|urdf|sdf|mjcf|xml|usd|usda|yaml|yml|json|toml|mat|cfg|png|jpg|jpeg|tga|tif|psd)\b"
)

# Display-width thresholds (CJK char = 2 units, ASCII = 1 unit):
#   300 units ≈ 150 Chinese chars or 300 English chars (~2 crisp sentences)
#   460 units ≈ 230 Chinese chars or 460 English chars (wall-of-text hard cap)
MAX_PROSE_LINE_WIDTH = 460
WARN_PROSE_LINE_WIDTH = 300

# Semantic volume diagnostic:
#   word_equiv = ascii_words + 0.65 * cjk_chars
WARN_WORD_EQUIV = 900
REPEAT_ASSET_WARN_THRESHOLD = 4


def display_width(s: str) -> int:
    return sum(2 if ord(ch) > 127 else 1 for ch in s)


def estimate_word_equiv(text: str) -> tuple[int, int, int]:
    """Return (word_equiv, cjk_chars, ascii_words) excluding leading HTML comments."""
    body = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    cjk_chars = sum(1 for c in body if "\u4e00" <= c <= "\u9fff")
    ascii_words = len(re.findall(r"[A-Za-z0-9_./$-]+", body))
    word_equiv = int(round(ascii_words + 0.65 * cjk_chars))
    return word_equiv, cjk_chars, ascii_words


def _discover_profile(start_path: pathlib.Path) -> pathlib.Path | None:
    cur = start_path.resolve()
    if cur.is_file():
        cur = cur.parent
    for parent in (cur, *cur.parents):
        cand = parent / ".hybrid-cua" / "profile.toml"
        if cand.is_file():
            return cand
    return None


def _strip_toml_comment(line: str) -> str:
    in_quote: str | None = None
    escaped = False
    for idx, ch in enumerate(line):
        if escaped:
            escaped = False
            continue
        if in_quote == '"' and ch == "\\":
            escaped = True
            continue
        if in_quote:
            if ch == in_quote:
                in_quote = None
        elif ch in ('"', "'"):
            in_quote = ch
        elif ch == "#":
            return line[:idx]
    return line


def _parse_simple_toml(text: str) -> dict[str, Any]:
    """Minimal stdlib TOML fallback for Python < 3.11 (supports tables, [[array-tables]], scalars & lists)."""
    root: dict[str, Any] = {}
    target: dict[str, Any] = root
    raw_lines = text.splitlines()
    i = 0
    while i < len(raw_lines):
        line = _strip_toml_comment(raw_lines[i]).strip()
        i += 1
        if not line:
            continue
        if line.startswith("[[") and line.endswith("]]"):
            parts = [p.strip() for p in line[2:-2].split(".")]
            cur = root
            for p in parts[:-1]:
                cur = cur.setdefault(p, {})
            arr = cur.setdefault(parts[-1], [])
            item: dict[str, Any] = {}
            arr.append(item)
            target = item
            continue
        if line.startswith("[") and line.endswith("]"):
            parts = [p.strip() for p in line[1:-1].split(".")]
            cur = root
            for p in parts:
                cur = cur.setdefault(p, {})
            target = cur
            continue
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip().strip('"').strip("'")
        v = v.strip()
        if v.startswith("["):
            while v.count("[") > v.count("]") and i < len(raw_lines):
                v += "\n" + _strip_toml_comment(raw_lines[i]).strip()
                i += 1
        if v == "true":
            target[k] = True
        elif v == "false":
            target[k] = False
        else:
            target[k] = ast.literal_eval(v)
    return root


def _load_profile(profile_path: pathlib.Path | None) -> dict[str, Any]:
    if not profile_path or not profile_path.is_file():
        return {}
    raw = profile_path.read_text(encoding="utf-8")
    try:
        import tomllib  # type: ignore[import-not-found]
        return tomllib.loads(raw)
    except ModuleNotFoundError:
        try:
            import tomli  # type: ignore[import-not-found]
            return tomli.loads(raw)
        except ModuleNotFoundError:
            return _parse_simple_toml(raw)


def lint_instruction(path: pathlib.Path, profile: dict[str, Any] | None = None) -> list[Finding]:
    prof = profile or {}
    lint_cfg = prof.get("lint") if isinstance(prof.get("lint"), dict) else {}
    proj_cfg = prof.get("project") if isinstance(prof.get("project"), dict) else {}

    max_prose_width = int(lint_cfg.get("max_prose_line_width", MAX_PROSE_LINE_WIDTH))
    warn_prose_width = int(lint_cfg.get("warn_prose_line_width", WARN_PROSE_LINE_WIDTH))
    warn_word_equiv = int(lint_cfg.get("warn_word_equiv", WARN_WORD_EQUIV))
    repeat_threshold = int(lint_cfg.get("repeat_asset_warn_threshold", REPEAT_ASSET_WARN_THRESHOLD))
    env_vars = proj_cfg.get("env_vars") or ["$PROJECT_PATH", "$SOURCE_ASSETS_PATH", "$ARTIFACTS_PATH"]
    env_hint = ", ".join(f"`{v}`" for v in env_vars)

    extra_errors = [
        (item["pattern"], item.get("rule", "project-forbidden"), item.get("message", "Matched project-forbidden pattern."))
        for item in (lint_cfg.get("extra_forbidden_patterns") or [])
        if isinstance(item, dict) and item.get("pattern")
    ]
    extra_warns = [
        (item["pattern"], item.get("rule", "project-warn"), item.get("message", "Matched project warning pattern."))
        for item in (lint_cfg.get("extra_warn_patterns") or [])
        if isinstance(item, dict) and item.get("pattern")
    ]

    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()
    findings: list[Finding] = []

    # Rule 1: Leading canary HTML comment
    head = text[:500].lower()
    if not (text.lstrip().startswith("<!--") and "canary" in head):
        findings.append(Finding("ERROR", "missing-canary", 1, "Missing leading Harbor canary HTML comment (`<!-- ... canary ... -->`)."))

    in_code_block = False
    seen_hook_rules: set[str] = set()
    asset_mentions: collections.Counter[str] = collections.Counter()

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("```"):
            in_code_block = not in_code_block
            continue
        if in_code_block:
            continue

        if stripped.startswith("<!--") or stripped.endswith("-->"):
            continue

        for fname in ASSET_FILENAME_RE.findall(line):
            asset_mentions[fname] += 1

        # Rule 2: Raw LaTeX math (strip inline backticks first so `$ENV_VAR` never triggers)
        prose_without_code = INLINE_CODE_RE.sub("", line)
        m_latex = LATEX_DOLLAR_RE.search(prose_without_code)
        if m_latex:
            findings.append(
                Finding(
                    "ERROR",
                    "raw-latex",
                    idx,
                    f"Raw LaTeX `{m_latex.group(0)}` found; agents read plain UTF-8 Markdown, use plain ASCII/Unicode units instead.",
                )
            )

        # Rule 3: Audit hook / legacy channel boilerplate
        for pat, rule_id, msg in FORBIDDEN_HOOK_PATTERNS:
            if re.search(pat, line):
                key = f"{rule_id}:{idx}"
                if key not in seen_hook_rules:
                    seen_hook_rules.add(key)
                    findings.append(Finding("ERROR", rule_id, idx, msg))

        # Rule 4: Benchmark meta-jargon & internal codes
        for pat, rule_id, msg in META_JARGON_PATTERNS:
            if re.search(pat, line):
                findings.append(Finding("ERROR", rule_id, idx, msg))

        # Rule 5: Leaked verifier formulas / probes
        for pat, rule_id, msg in LEAKED_VERIFIER_PATTERNS:
            if re.search(pat, line):
                findings.append(Finding("ERROR", rule_id, idx, msg))

        # Rule 5b: Project-specific forbidden patterns (from .hybrid-cua/profile.toml)
        for pat, rule_id, msg in extra_errors:
            if re.search(pat, line):
                findings.append(Finding("ERROR", rule_id, idx, msg))

        # Rule 6: Extreme single-line wall of text (skip Markdown tables)
        is_table = stripped.startswith("|") and stripped.endswith("|")
        if not is_table:
            w = display_width(line)
            if w > max_prose_width:
                findings.append(
                    Finding(
                        "ERROR",
                        "wall-of-text-line",
                        idx,
                        f"Prose line display width is {w} (> {max_prose_width}; {len(line)} chars); split into atomic bullets.",
                    )
                )
            elif w > warn_prose_width:
                findings.append(
                    Finding(
                        "WARN",
                        "long-prose-line",
                        idx,
                        f"Prose line display width is {w} (> {warn_prose_width}; {len(line)} chars); consider tightening.",
                    )
                )

        # Methodological WARN: Bucket-3 domain-craft spoon-feeding + project warnings
        for pat, rule_id, msg in (*DOMAIN_CRAFT_WARN_PATTERNS, *extra_warns):
            if re.search(pat, line):
                findings.append(Finding("WARN", rule_id, idx, msg))

        # Methodological WARN: Bucket-2 internal math/channel transcription
        if INTERNAL_MATH_TRANSCRIPTION_RE.search(line):
            findings.append(
                Finding(
                    "WARN",
                    "bucket2-repo-transcription",
                    idx,
                    "Transcribes internal math/channel details readable in the repo; point the agent to inspect the existing files instead.",
                )
            )

        # Methodological WARN: Bucket-5 oracle tuning table or bound leak
        if ORACLE_TUNING_TABLE_RE.search(line):
            findings.append(
                Finding(
                    "WARN",
                    "bucket5-oracle-tuning-table",
                    idx,
                    "Oracle/reference tuning table detected; prefer qualitative/spec goals + generous verifier envelopes (Criterion-Anchor rule).",
                )
            )
        m_insp = INSPECTOR_BOUND_WARN_RE.search(line)
        if m_insp:
            findings.append(
                Finding(
                    "WARN",
                    "bucket5-parameter-bound",
                    idx,
                    f"Possible parameter tuning inequality `{m_insp.group(0)}` — keep verifier bounds in tests/ & rubrics/.",
                )
            )

        # Advisory: Hardcoded container /workspace/ path
        m_ws = HARDCODED_WORKSPACE_RE.search(line)
        if m_ws:
            findings.append(
                Finding(
                    "WARN",
                    "hardcoded-workspace-path",
                    idx,
                    f"Hardcoded container path `{m_ws.group(0)}`; prefer task environment variables ({env_hint}).",
                )
            )

    # Methodological WARN: Cross-section filename repetition (violates single-mention principle)
    repeated = [(name, cnt) for name, cnt in asset_mentions.most_common() if cnt >= repeat_threshold]
    if repeated:
        top_str = ", ".join(f"`{n}` ({c}×)" for n, c in repeated[:6])
        findings.append(
            Finding(
                "WARN",
                "cross-section-repetition",
                0,
                f"Assets repeated >= {repeat_threshold}× ({top_str}); follow single-mention discipline instead of duplicating across sections.",
            )
        )

    # Methodological WARN: Semantic volume diagnostic
    word_equiv, cjk_chars, ascii_words = estimate_word_equiv(text)
    if word_equiv > warn_word_equiv:
        findings.append(
            Finding(
                "WARN",
                "high-instruction-volume",
                0,
                f"~{word_equiv} word-equiv ({cjk_chars} CJK + {ascii_words} ASCII tokens; > {warn_word_equiv} advisory). "
                "Audit for Bucket-2 repo/asset transcription, Bucket-3 craft spoon-feeding, repetition, or over-wide task scope.",
            )
        )

    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description="Lint a Hybrid CUA benchmark instruction.md file.")
    parser.add_argument("path", help="Path to instruction.md (or task directory containing instruction.md)")
    parser.add_argument("--strict", action="store_true", help="Treat WARN findings as errors as well.")
    parser.add_argument("--profile", type=pathlib.Path, default=None, help="Optional path to .hybrid-cua/profile.toml (auto-discovered if omitted).")
    args = parser.parse_args()

    target = pathlib.Path(args.path)
    if target.is_dir():
        target = target / "instruction.md"
    if not target.is_file():
        print(f"ERROR: instruction.md not found: {target}", file=sys.stderr)
        return 2

    profile_path = args.profile if args.profile else _discover_profile(target)
    if args.profile and not args.profile.is_file():
        print(f"ERROR: profile not found: {args.profile}", file=sys.stderr)
        return 2
    profile = _load_profile(profile_path)

    findings = lint_instruction(target, profile=profile)
    errors = [f for f in findings if f.severity == "ERROR"]
    warns = [f for f in findings if f.severity == "WARN"]

    text = target.read_text(encoding="utf-8")
    lines = text.splitlines()
    word_equiv, cjk_chars, ascii_words = estimate_word_equiv(text)
    max_line = max((display_width(l) for l in lines if not (l.strip().startswith("|") and l.strip().endswith("|"))), default=0)
    prof_line = f"\nProfile: {profile_path}" if profile_path else ""
    print(
        f"=== instruction.md lint (v2.0.0): {target} ==={prof_line}\n"
        f"Stats: {len(lines)} lines, ~{word_equiv} word-equiv ({cjk_chars} CJK, {ascii_words} ASCII), "
        f"{len(text.encode('utf-8'))} bytes, max prose width={max_line} units"
    )
    for f in findings:
        loc = f"L{f.line}" if f.line > 0 else "FILE"
        print(f"  [{f.severity}] ({f.rule}) {loc}: {f.message}")

    if errors or (args.strict and warns):
        print(f"FAIL: {len(errors)} error(s), {len(warns)} warning(s).")
        return 1
    print(f"PASS: 0 errors, {len(warns)} warning(s).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
