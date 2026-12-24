"""The deterministic path rules of classify_risk and of the docs/tests-only fast path
(spec 211 sections 1.1, 1.2 and 4 item 4). The paths are not listed here: the one
list is csi-spl-cnf/csi-spl/risk-tiers.yaml (spec 208 section 3.3), which the bash
classifier csi-spl-orc/src/bash/run/spl-risk-tier.func.sh reads too."""

from __future__ import annotations

import re
from collections.abc import Iterable
from functools import cache
from pathlib import Path

from delivery_graph.state import RiskTier

TIERS_FILE = Path(__file__).resolve().parents[5] / "csi-spl-cnf/csi-spl/risk-tiers.yaml"

_KEY_RX = re.compile(r"([a-z]+):")
_GLOB_RX = re.compile(r'  - "([A-Za-z0-9._/*-]+)"')
_WILDCARDS = {"**/": "(?:.*/)?", "**": ".*", "*": "[^/]*"}


def read_tiers(text: str) -> dict[str, list[str]]:
    """The globs of each list of the table; any line of another form is an error."""
    tiers: dict[str, list[str]] = {}
    globs: list[str] = []
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if key := _KEY_RX.fullmatch(line):
            globs = tiers.setdefault(key[1], [])
        elif tiers and (glob := _GLOB_RX.fullmatch(line)):
            globs.append(glob[1])
        else:
            raise ValueError(f"risk tiers: cannot read the line {line!r}")
    return tiers


def _regex(globs: Iterable[str]) -> re.Pattern[str]:
    parts = (re.split(r"(\*\*/|\*\*|\*)", glob) for glob in globs)
    return re.compile(
        "|".join("".join(_WILDCARDS.get(p, re.escape(p)) for p in ps) for ps in parts),
        re.DOTALL,
    )


@cache
def _tier_rx(tier: str) -> re.Pattern[str]:
    return _regex(read_tiers(TIERS_FILE.read_text(encoding="utf-8"))[tier])


def is_docs_tests_only(touched_files: Iterable[str]) -> bool:
    """True when the change touches a file and every file is a doc or a test."""
    files = list(touched_files)
    return bool(files) and all(_tier_rx("low").fullmatch(f) for f in files)


def classify(touched_files: Iterable[str]) -> RiskTier:
    """high: a path is on the high list; low: docs and tests only; medium: the rest."""
    files = list(touched_files)
    if any(_tier_rx("high").fullmatch(f) for f in files):
        return "high"
    if is_docs_tests_only(files):
        return "low"
    return "medium"
