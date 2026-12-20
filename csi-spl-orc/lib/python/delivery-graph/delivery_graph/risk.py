"""The deterministic path rules of classify_risk and of the docs/tests-only fast path
(spec 211 sections 1.1, 1.2 and 4 item 4)."""

from __future__ import annotations

import re
from collections.abc import Iterable

from delivery_graph.state import RiskTier

# The default of REVIEW_HIGH_RISK_RX in
# csi-spl-orc/src/bash/run/spl-review-standing.func.sh
# (spl_review_standing_take); keep the two in step.
HIGH_RISK_RX = re.compile(
    r"^csi-spl-rdb/|^csi-spl-api/src/go/spool-hub-api/internal/(store|auth)/"
    r"|spl-push-master|spl-land-|lane-rebase-tick|land-train"
)

# A docs path: anything under csi-spl-doc/ or a markdown file.
DOCS_RX = re.compile(r"^csi-spl-doc/|\.md$")

# A test path: a tests/ dir, or a test file by its name (*.tst.sh, test-*.sh,
# *_test.go, *.test.*, *.spec.*, test_*.py).
TESTS_RX = re.compile(
    r"(^|/)tests?/|\.tst\.sh$|(^|/)test-[^/]*\.sh$|_test\.go$"
    r"|\.test\.[^/]+$|\.spec\.[^/]+$|(^|/)test_[^/]*\.py$"
)


def is_docs_or_test(path: str) -> bool:
    """True when the path is a doc or a test, never code."""
    return bool(DOCS_RX.search(path) or TESTS_RX.search(path))


def is_docs_tests_only(touched_files: Iterable[str]) -> bool:
    """True when the change touches a file and every file is a doc or a test."""
    files = list(touched_files)
    return bool(files) and all(is_docs_or_test(f) for f in files)


def classify(touched_files: Iterable[str]) -> RiskTier:
    """high: a path matches HIGH_RISK_RX; low: docs and tests only; medium: the rest."""
    files = list(touched_files)
    if any(HIGH_RISK_RX.search(f) for f in files):
        return "high"
    if is_docs_tests_only(files):
        return "low"
    return "medium"
