"""Every path of the delivery graph (spec 211 sections 1.2 and 4), with mocked runners.

The paths the owner named (msg 65a7713f): the happy path, the retry loop,
the circuit-breaker escalation, the low-risk auto-merge and the high-risk
human interrupt; plus the spec check, the docs/tests-only fast path, the
review send-back loop and its breaker, and a human rejection.
"""

from __future__ import annotations

from collections.abc import Callable

import pytest

from delivery_graph.runners import ReviewResult
from tests.conftest import Mock, Script

MockFactory = Callable[..., Mock]
DOCS = [
    "csi-spl-doc/specs/211-delivery-graph/spec.md",
    "csi-spl-orc/src/bash/tests/x.tst.sh",
]
HIGH = ["csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql"]
REVIEWERS = {"logic_review", "security_contract_review"}


def interrupt_value(result: dict[str, object]) -> object:
    interrupts = result["__interrupt__"]
    assert isinstance(interrupts, (list, tuple)) and len(interrupts) == 1
    return interrupts[0].value


def test_happy_path_medium_risk_goes_to_the_human_and_merges(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script())
    paused = mock.start()
    assert interrupt_value(paused) == {
        "task_id": "task-1",
        "risk_tier": "medium",
        "pr_brief": "what: task-1; risk: medium",
    }
    assert paused["status"] == "awaiting_human"
    done = mock.resume({"approved": True, "feedback": ""})
    assert done["status"] == "merged"
    assert mock.calls[:3] == ["validate_spec", "code_agent", "deterministic_gates"]
    assert set(mock.calls[3:5]) == REVIEWERS
    assert mock.calls[5:] == ["generate_pr_brief", "merge_queue"]
    assert (done["ci_retries"], done["review_retries"]) == (0, 0)
    assert done["branch_name"] == "c-999-1" and done["diff_lines"] == 40


def test_spec_failing_or_ambiguous_escalates_before_any_code(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script(spec_problems=[["no acceptance criteria"]]))
    done = mock.start()
    assert done["status"] == "escalated"
    assert done["deterministic_errors"] == ["no acceptance criteria"]
    assert mock.calls == ["validate_spec", "escalate"]


def test_ci_retry_loop_hands_the_errors_back_and_counts(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script(gate_errors=[["hub: TestX red"], ["lint: sc2086"], []]))
    paused = mock.start()
    assert interrupt_value(paused) is not None
    code_states = mock.seen["code_agent"]
    assert [s["deterministic_errors"] for s in code_states] == [
        [],
        ["hub: TestX red"],
        ["lint: sc2086"],
    ]
    assert paused["ci_retries"] == 2
    assert paused["deterministic_errors"] == []


def test_ci_circuit_breaker_escalates_at_max_retries(mock_factory: MockFactory) -> None:
    mock = mock_factory(Script(gate_errors=[["iac: red"]]))
    done = mock.start(max_retries=3)
    assert done["status"] == "escalated"
    assert done["ci_retries"] == 3
    assert mock.calls.count("code_agent") == 4
    assert mock.calls.count("deterministic_gates") == 4
    assert mock.calls[-1] == "escalate"
    assert not REVIEWERS & set(mock.calls)


def test_low_risk_docs_tests_only_skips_the_review(mock_factory: MockFactory) -> None:
    mock = mock_factory(Script(touched_files=[DOCS]))
    done = mock.start()
    assert done["status"] == "merged"
    assert mock.calls == [
        "validate_spec",
        "code_agent",
        "deterministic_gates",
        "merge_queue",
    ]


def test_low_risk_without_the_fast_path_is_reviewed_and_auto_merged(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script(touched_files=[DOCS]), docs_tests_fast_path=False)
    done = mock.start()
    assert done["status"] == "merged"
    assert done["risk_tier"] == "low"
    assert set(mock.calls) >= REVIEWERS
    assert "generate_pr_brief" not in mock.calls
    assert mock.calls[-1] == "merge_queue"


def test_high_risk_pauses_on_the_human_interrupt(mock_factory: MockFactory) -> None:
    mock = mock_factory(Script(touched_files=[HIGH]))
    paused = mock.start()
    assert interrupt_value(paused) == {
        "task_id": "task-1",
        "risk_tier": "high",
        "pr_brief": "what: task-1; risk: high",
    }
    assert "merge_queue" not in mock.calls
    assert mock.graph.get_state(mock.config).next == ("human_review",)
    done = mock.resume({"approved": True, "feedback": "go"})
    assert done["status"] == "merged"


def test_human_rejection_sends_the_feedback_back_to_code(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script(touched_files=[HIGH]))
    mock.start()
    paused = mock.resume({"approved": False, "feedback": "split the migration"})
    assert interrupt_value(paused) is not None
    assert mock.seen["code_agent"][1]["review_blockers"] == [
        "human: split the migration"
    ]
    assert paused["review_retries"] == 1
    assert paused["review_blockers"] == []
    done = mock.resume({"approved": True, "feedback": ""})
    assert done["status"] == "merged"


def test_human_rejection_without_feedback_says_so(mock_factory: MockFactory) -> None:
    mock = mock_factory(Script())
    mock.start()
    mock.resume({"approved": False})
    assert mock.seen["code_agent"][1]["review_blockers"] == [
        "human: rejected without feedback"
    ]


@pytest.mark.parametrize(
    "decision", ["yes", {"approved": "yes"}, {"feedback": "no approved key"}]
)
def test_human_review_refuses_a_malformed_decision(
    mock_factory: MockFactory, decision: object
) -> None:
    mock = mock_factory(Script())
    mock.start()
    with pytest.raises(ValueError, match="resume with"):
        mock.resume(decision)


def test_review_blockers_loop_back_and_both_reviewers_findings_count(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(
        Script(
            logic=[ReviewResult(["W1 logic"], ["N1 name"]), ReviewResult()],
            security=[ReviewResult(["W2 rls"]), ReviewResult()],
        )
    )
    paused = mock.start()
    second = mock.seen["code_agent"][1]
    assert sorted(second["review_blockers"]) == ["W1 logic", "W2 rls"]
    assert second["review_nitpicks"] == ["N1 name"]
    assert paused["review_retries"] == 1
    assert (paused["review_blockers"], paused["review_nitpicks"]) == ([], [])
    assert interrupt_value(paused) is not None


def test_review_circuit_breaker_escalates_at_max_retries(
    mock_factory: MockFactory,
) -> None:
    mock = mock_factory(Script(logic=[ReviewResult(["W1 still wrong"])]))
    done = mock.start(max_retries=2)
    assert done["status"] == "escalated"
    assert done["review_retries"] == 2
    assert mock.calls.count("code_agent") == 3
    assert mock.calls[-1] == "escalate"


def test_nitpicks_alone_never_block(mock_factory: MockFactory) -> None:
    mock = mock_factory(Script(logic=[ReviewResult([], ["N1 wording"])]))
    paused = mock.start()
    assert paused["review_nitpicks"] == ["N1 wording"]
    assert paused["review_retries"] == 0
    assert mock.resume({"approved": True, "feedback": ""})["status"] == "merged"


def test_committed_agents_workflow_md_is_the_fresh_export() -> None:
    """Spec 211 section 2: AGENTS_WORKFLOW.md (its version line, dot block and
    node table) is generated from the graph; a hand edit there is drift."""
    from delivery_graph import workflow_md

    committed = workflow_md.WORKFLOW_PATH.read_text(encoding="utf-8")
    assert committed == workflow_md.render(committed), (
        "run: cd csi-spl-orc && ./run -a do_delivery_graph_export"
    )
