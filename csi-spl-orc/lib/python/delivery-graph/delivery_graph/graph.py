"""The delivery flow as a LangGraph state machine (spec 211 section 1.2).

build_graph() returns the compiled StateGraph. Each node carries its class in
its metadata (NODE_CLASS_KEY), which export_dot.py reads to style it; each
conditional edge is labeled by its path-map key, the label of section 1.2.

Counting (the circuit breaker): a gate failure or a review send-back is
checked against max_retries BEFORE the count goes up, as the edge labels say
(`fail (ci_retries < max_retries)` -> code_agent); code_agent then raises the
count of the loop it was sent back by. With max_retries = 3 a lane gets 3
retries per loop; the 4th failure escalates.
"""

from __future__ import annotations

from collections.abc import Callable, Hashable
from typing import Any, Protocol, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.types import interrupt

from delivery_graph import risk
from delivery_graph.runners import ReviewResult, Runners
from delivery_graph.state import DeliveryState

# Raised by the lane that changes nodes, edges or labels, in the same commit:
# minor for a new node or edge, patch for a label or style (spec 211 section 2).
GRAPH_VERSION = "v1.0.0"

NODE_CLASS_KEY = "node_class"
CLUSTER_KEY = "cluster"
DETERMINISTIC = "deterministic"
LLM_AGENT = "llm_agent"
HUMAN = "human"
FAN_OUT = "fan_out"
PARALLEL_REVIEW = "parallel_review"

# Edge labels: the path-map keys of the conditional edges (spec 211 section 1.3).
PASS = "pass"
FAIL_AMBIGUOUS = "fail/ambiguous"
PASS_DOCS_TESTS = "pass & docs/tests only"
CI_RETRY = "fail (ci_retries < max_retries)"
CI_BREAKER = "fail (ci_retries >= max_retries)"
REVIEW_RETRY = "blockers (review_retries < max_retries)"
REVIEW_BREAKER = "blockers (review_retries >= max_retries)"
CLEAN_LOW = "clean & risk == low"
CLEAN_MEDIUM_HIGH = "clean & risk in (medium, high)"
APPROVED = "approved"
REJECTED = "rejected"

Update = dict[str, Any]
Builder = StateGraph[DeliveryState, None, DeliveryState, DeliveryState]


class NodeFn(Protocol):
    """A node: the state in, a partial update out (its argument is named state)."""

    def __call__(self, state: DeliveryState) -> Update: ...


class HumanDecision(TypedDict):
    """The value a human resumes human_review with: Command(resume=HumanDecision)."""

    approved: bool
    feedback: str


def _code_agent(runners: Runners) -> NodeFn:
    def node(state: DeliveryState) -> Update:
        update: Update = {"status": "in_progress"}
        if state["deterministic_errors"]:
            update["ci_retries"] = state["ci_retries"] + 1
        if state["review_blockers"]:
            update["review_retries"] = state["review_retries"] + 1
        result = runners.code_agent(state)
        update.update(
            branch_name=result.branch_name,
            touched_files=list(result.touched_files),
            diff_lines=result.diff_lines,
            deterministic_errors=[],
            review_blockers=None,
            review_nitpicks=None,
        )
        return update

    return node


def _review(runner: Callable[[DeliveryState], ReviewResult]) -> NodeFn:
    def node(state: DeliveryState) -> Update:
        result = runner(state)
        return {
            "review_blockers": list(result.blockers),
            "review_nitpicks": list(result.nitpicks),
        }

    return node


def _human_review(state: DeliveryState) -> Update:
    decision = interrupt(
        {
            "task_id": state["task_id"],
            "risk_tier": state["risk_tier"],
            "pr_brief": state["pr_brief"],
        }
    )
    if not isinstance(decision, dict) or not isinstance(decision.get("approved"), bool):
        raise ValueError(
            "human_review: resume with {'approved': bool, 'feedback': str}"
        )
    if decision["approved"]:
        return {"status": "in_progress"}
    feedback = str(decision.get("feedback") or "rejected without feedback")
    return {"status": "in_progress", "review_blockers": [f"human: {feedback}"]}


def _route_spec(state: DeliveryState) -> str:
    return FAIL_AMBIGUOUS if state["deterministic_errors"] else PASS


def _route_gates(fast_path: bool) -> Callable[[DeliveryState], str]:
    def route(state: DeliveryState) -> str:
        if state["deterministic_errors"]:
            return (
                CI_RETRY if state["ci_retries"] < state["max_retries"] else CI_BREAKER
            )
        if fast_path and risk.is_docs_tests_only(state["touched_files"]):
            return PASS_DOCS_TESTS
        return PASS

    return route


def _route_triage(state: DeliveryState) -> str:
    if state["review_blockers"]:
        retry = state["review_retries"] < state["max_retries"]
        return REVIEW_RETRY if retry else REVIEW_BREAKER
    return CLEAN_LOW if state["risk_tier"] == "low" else CLEAN_MEDIUM_HIGH


def _route_human(state: DeliveryState) -> str:
    return REJECTED if state["review_blockers"] else APPROVED


def _meta(node_class: str, cluster: str | None = None) -> dict[str, Any]:
    meta: dict[str, Any] = {NODE_CLASS_KEY: node_class}
    if cluster:
        meta[CLUSTER_KEY] = cluster
    return meta


def _add_nodes(builder: Builder, runners: Runners) -> None:
    def validate_spec(state: DeliveryState) -> Update:
        return {"deterministic_errors": list(runners.validate_spec(state))}

    def deterministic_gates(state: DeliveryState) -> Update:
        return {"deterministic_errors": list(runners.deterministic_gates(state))}

    def classify_risk(state: DeliveryState) -> Update:
        return {"risk_tier": risk.classify(state["touched_files"])}

    def generate_pr_brief(state: DeliveryState) -> Update:
        return {
            "pr_brief": runners.generate_pr_brief(state),
            "status": "awaiting_human",
        }

    def merge_queue(state: DeliveryState) -> Update:
        runners.merge_queue(state)
        return {"status": "merged"}

    def escalate_human(state: DeliveryState) -> Update:
        runners.escalate(state)
        return {"status": "escalated"}

    def fan_out(state: DeliveryState) -> Update:
        return {}

    review = PARALLEL_REVIEW
    builder.add_node("validate_spec", validate_spec, metadata=_meta(DETERMINISTIC))
    builder.add_node("code_agent", _code_agent(runners), metadata=_meta(LLM_AGENT))
    builder.add_node(
        "deterministic_gates", deterministic_gates, metadata=_meta(DETERMINISTIC)
    )
    builder.add_node(PARALLEL_REVIEW, fan_out, metadata=_meta(FAN_OUT, review))
    logic = _review(runners.logic_review)
    builder.add_node("logic_review_agent", logic, metadata=_meta(LLM_AGENT, review))
    security = _review(runners.security_contract_review)
    builder.add_node(
        "security_contract_agent", security, metadata=_meta(LLM_AGENT, review)
    )
    builder.add_node(
        "classify_risk", classify_risk, metadata=_meta(DETERMINISTIC, review)
    )
    builder.add_node("triage_review", lambda state: {}, metadata=_meta(DETERMINISTIC))
    builder.add_node("generate_pr_brief", generate_pr_brief, metadata=_meta(LLM_AGENT))
    builder.add_node("human_review", _human_review, metadata=_meta(HUMAN))
    builder.add_node("merge_queue", merge_queue, metadata=_meta(DETERMINISTIC))
    builder.add_node("escalate_human", escalate_human, metadata=_meta(HUMAN))


def _add_edges(builder: Builder, fast_path: bool) -> None:
    builder.add_edge(START, "validate_spec")
    builder.add_conditional_edges(
        "validate_spec",
        _route_spec,
        {PASS: "code_agent", FAIL_AMBIGUOUS: "escalate_human"},
    )
    builder.add_edge("code_agent", "deterministic_gates")
    gates: dict[Hashable, str] = {
        PASS: PARALLEL_REVIEW,
        CI_RETRY: "code_agent",
        CI_BREAKER: "escalate_human",
    }
    if fast_path:
        gates[PASS_DOCS_TESTS] = "merge_queue"
    builder.add_conditional_edges("deterministic_gates", _route_gates(fast_path), gates)
    for reviewer in ("logic_review_agent", "security_contract_agent", "classify_risk"):
        builder.add_edge(PARALLEL_REVIEW, reviewer)
        builder.add_edge(reviewer, "triage_review")
    builder.add_conditional_edges(
        "triage_review",
        _route_triage,
        {
            REVIEW_RETRY: "code_agent",
            REVIEW_BREAKER: "escalate_human",
            CLEAN_LOW: "merge_queue",
            CLEAN_MEDIUM_HIGH: "generate_pr_brief",
        },
    )
    builder.add_edge("generate_pr_brief", "human_review")
    builder.add_conditional_edges(
        "human_review", _route_human, {APPROVED: "merge_queue", REJECTED: "code_agent"}
    )
    builder.add_edge("merge_queue", END)
    builder.add_edge("escalate_human", END)


def build_graph(
    runners: Runners,
    *,
    checkpointer: BaseCheckpointSaver[Any] | None = None,
    docs_tests_fast_path: bool = True,
) -> CompiledStateGraph[Any, Any, Any, Any]:
    """The compiled delivery graph.

    docs_tests_fast_path models the switch of spec 206 F15 R21 (owner, spec 211
    section 4 item 4): on, a docs/tests-only change goes from the gates straight
    to merge_queue; off, it is reviewed, and triage merges it as risk low.
    human_review calls interrupt(), so a run that reaches it needs a checkpointer.
    """
    builder: Builder = StateGraph(DeliveryState)
    _add_nodes(builder, runners)
    _add_edges(builder, docs_tests_fast_path)
    return builder.compile(checkpointer=checkpointer)
