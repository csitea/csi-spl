"""The parts under the graph: the state reducer, the risk rules, the unwired runners."""

from __future__ import annotations

from pathlib import Path

import pytest

from delivery_graph import risk
from delivery_graph.runners import NotWiredError, unwired_runners
from delivery_graph.state import DEFAULT_MAX_RETRIES, extend_or_reset, new_state


def test_extend_or_reset_adds_up_and_resets_on_none() -> None:
    assert extend_or_reset(["W1"], ["W2"]) == ["W1", "W2"]
    assert extend_or_reset(None, ["W1"]) == ["W1"]
    assert extend_or_reset(["W1"], None) == []


def test_new_state_starts_clean() -> None:
    state = new_state("t", "csi-spl-doc/specs/211-delivery-graph")
    assert state["max_retries"] == DEFAULT_MAX_RETRIES == 3
    assert (state["ci_retries"], state["review_retries"], state["status"]) == (
        0,
        0,
        "in_progress",
    )


@pytest.mark.parametrize(
    ("files", "tier"),
    [
        (["csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql"], "high"),
        (["csi-spl-api/src/go/spool-hub-api/internal/auth/x.go"], "high"),
        (["csi-spl-api/src/go/spool-hub-api/internal/keyd/x.go"], "high"),
        (["csi-spl-api/src/go/spool-hub-api/internal/billing/x.go"], "high"),
        (["csi-spl-iac/src/terraform/030-cloud-run-hub/main.tf"], "high"),
        ([".github/workflows/10_ci-quality.yml"], "high"),
        (["csi-spl-orc/src/bash/run/spl-push-master.func.sh"], "medium"),
        (["csi-spl-doc/doc/md/x.md", "csi-spl-rdb/x.sql"], "high"),
        (["csi-spl-doc/doc/md/x.md"], "low"),
        (["README.md", "csi-spl-orc/src/bash/tests/x.tst.sh"], "low"),
        (["csi-spl-api/src/go/spool-hub-api/internal/x/y_test.go"], "low"),
        (["csi-spl-wui/tests/unit/x.test.mjs", "a/b/x.spec.ts"], "low"),
        (["csi-spl-orc/lib/python/delivery-graph/tests/test_x.py"], "low"),
        (["csi-spl-orc/src/bash/features/f/tests/test-x.sh"], "low"),
        (["csi-spl-orc/src/bash/run/spl-x.func.sh"], "medium"),
        (["csi-spl-doc/doc/md/x.md", "csi-spl-wui/src/x.vue"], "medium"),
        (["csi-spl-api/src/go/spool-hub-api/internal/storex/x.go"], "medium"),
        ([], "medium"),
    ],
)
def test_classify(files: list[str], tier: str) -> None:
    assert risk.classify(files) == tier


def test_docs_tests_only_needs_at_least_one_file() -> None:
    assert not risk.is_docs_tests_only([])
    assert risk.is_docs_tests_only(iter(["csi-spl-doc/x.md"]))


def _tier_rows() -> list[tuple[str, str]]:
    text = (Path(__file__).parent / "risk_tier_paths.tsv").read_text(encoding="utf-8")
    rows = [ln.split("\t") for ln in text.splitlines() if not ln.startswith("#")]
    return [(tier, path) for tier, path in rows]


def test_python_and_bash_read_the_same_tier() -> None:
    """spl-risk-tier.tst.sh holds the bash classifier to the same rows."""
    rows = _tier_rows()
    assert [(risk.classify([path]), path) for _, path in rows] == rows


def test_the_shared_rows_name_every_glob() -> None:
    paths = [path for _, path in _tier_rows()]
    tiers = risk.read_tiers(risk.TIERS_FILE.read_text(encoding="utf-8"))
    unnamed = [
        glob
        for globs in tiers.values()
        for glob in globs
        if not any(risk._regex([glob]).fullmatch(path) for path in paths)
    ]
    assert unnamed == []


def test_read_tiers_reads_the_lists_and_refuses_any_other_line() -> None:
    assert risk.read_tiers('# c\n\nhigh:\n  # d\n  - "a/**"\nlow:\n') == {
        "high": ["a/**"],
        "low": [],
    }
    for bad in ('  - "a/**"', "high:\n  - a/**", 'high:\n  - "a|b"', "high: []"):
        with pytest.raises(ValueError, match="cannot read the line"):
            risk.read_tiers(bad)


@pytest.mark.parametrize(
    "name",
    [
        "validate_spec",
        "code_agent",
        "deterministic_gates",
        "logic_review",
        "security_contract_review",
        "generate_pr_brief",
        "merge_queue",
        "escalate",
    ],
)
def test_unwired_runners_refuse_to_run(name: str) -> None:
    runner = getattr(unwired_runners(), name)
    with pytest.raises(NotWiredError, match=name):
        runner(new_state("t", "s"))
