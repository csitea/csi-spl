"""Mocked node runners for the delivery graph: scripted answers and a call log."""

from __future__ import annotations

import itertools
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from typing import Any

import pytest
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.types import Command

from delivery_graph.graph import build_graph
from delivery_graph.runners import CodeResult, ReviewResult, Runners
from delivery_graph.state import DeliveryState, new_state

CODE_FILES = ["csi-spl-orc/src/bash/run/spl-example.func.sh"]


def _script(answers: list[Any]) -> Iterator[Any]:
    """The answers in order; the last one repeats for ever."""
    return itertools.chain(answers, itertools.repeat(answers[-1]))


@dataclass
class Script:
    """What each mocked runner answers, call by call."""

    spec_problems: list[list[str]] = field(default_factory=lambda: [[]])
    touched_files: list[list[str]] = field(default_factory=lambda: [CODE_FILES])
    gate_errors: list[list[str]] = field(default_factory=lambda: [[]])
    logic: list[ReviewResult] = field(default_factory=lambda: [ReviewResult()])
    security: list[ReviewResult] = field(default_factory=lambda: [ReviewResult()])


@dataclass
class Mock:
    """The mocked runners, the states each one saw, and the compiled graph."""

    runners: Runners
    calls: list[str]
    seen: dict[str, list[DeliveryState]]
    graph: Any
    config: dict[str, Any]

    def start(self, max_retries: int = 3) -> dict[str, Any]:
        state = new_state("task-1", "csi-spl-doc/specs/211-delivery-graph", max_retries)
        result: dict[str, Any] = self.graph.invoke(state, self.config)
        return result

    def resume(self, decision: Any) -> dict[str, Any]:
        result: dict[str, Any] = self.graph.invoke(
            Command(resume=decision), self.config
        )
        return result


def make_mock(script: Script, docs_tests_fast_path: bool = True) -> Mock:
    calls: list[str] = []
    seen: dict[str, list[DeliveryState]] = {}
    answers = {
        "validate_spec": _script(script.spec_problems),
        "code_agent": _script(script.touched_files),
        "deterministic_gates": _script(script.gate_errors),
        "logic_review": _script(script.logic),
        "security_contract_review": _script(script.security),
    }

    def record(name: str, state: DeliveryState) -> None:
        calls.append(name)
        seen.setdefault(name, []).append(state)

    def answer(name: str) -> Callable[[DeliveryState], Any]:
        def run(state: DeliveryState) -> Any:
            record(name, state)
            value = next(answers[name])
            if name == "code_agent":
                return CodeResult(f"c-999-{len(seen[name])}", list(value), 40)
            return value

        return run

    def brief(state: DeliveryState) -> str:
        record("generate_pr_brief", state)
        return f"what: {state['task_id']}; risk: {state['risk_tier']}"

    def noop(name: str) -> Callable[[DeliveryState], None]:
        def run(state: DeliveryState) -> None:
            record(name, state)

        return run

    runners = Runners(
        validate_spec=answer("validate_spec"),
        code_agent=answer("code_agent"),
        deterministic_gates=answer("deterministic_gates"),
        logic_review=answer("logic_review"),
        security_contract_review=answer("security_contract_review"),
        generate_pr_brief=brief,
        merge_queue=noop("merge_queue"),
        escalate=noop("escalate"),
    )
    graph = build_graph(
        runners, checkpointer=InMemorySaver(), docs_tests_fast_path=docs_tests_fast_path
    )
    return Mock(runners, calls, seen, graph, {"configurable": {"thread_id": "t-1"}})


@pytest.fixture
def mock_factory() -> Callable[..., Mock]:
    return make_mock
