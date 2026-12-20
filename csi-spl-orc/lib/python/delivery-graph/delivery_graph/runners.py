"""The node runners: what does the work behind each node of the graph.

The graph (graph.py) holds the flow; a runner holds the work. Spec 211 builds
the model and its diagram only, so no runner is wired to a real lane: the
tests pass mocked runners, export_dot passes unwired_runners(), whose every
call raises NotWiredError.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from typing import NoReturn

from delivery_graph.state import DeliveryState


class NotWiredError(RuntimeError):
    """A node ran with no runner wired to it."""


@dataclass(frozen=True)
class CodeResult:
    """What the coding lane hands on: its branch and its diff."""

    branch_name: str
    touched_files: list[str]
    diff_lines: int


@dataclass(frozen=True)
class ReviewResult:
    """One reviewer's findings: W<n> blockers and N<n> nitpicks."""

    blockers: list[str] = field(default_factory=list)
    nitpicks: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class Runners:
    """One callable per node that does work; deterministic routing stays in graph.py."""

    validate_spec: Callable[[DeliveryState], list[str]]
    code_agent: Callable[[DeliveryState], CodeResult]
    deterministic_gates: Callable[[DeliveryState], list[str]]
    logic_review: Callable[[DeliveryState], ReviewResult]
    security_contract_review: Callable[[DeliveryState], ReviewResult]
    generate_pr_brief: Callable[[DeliveryState], str]
    merge_queue: Callable[[DeliveryState], None]
    escalate: Callable[[DeliveryState], None]


def _unwired(name: str) -> Callable[[DeliveryState], NoReturn]:
    def run(state: DeliveryState) -> NoReturn:
        raise NotWiredError(
            f"{name}: no runner is wired (spec 211 models the flow only)"
        )

    return run


def unwired_runners() -> Runners:
    """Runners that refuse to run: enough to build and draw the graph."""
    return Runners(
        validate_spec=_unwired("validate_spec"),
        code_agent=_unwired("code_agent"),
        deterministic_gates=_unwired("deterministic_gates"),
        logic_review=_unwired("logic_review"),
        security_contract_review=_unwired("security_contract_review"),
        generate_pr_brief=_unwired("generate_pr_brief"),
        merge_queue=_unwired("merge_queue"),
        escalate=_unwired("escalate"),
    )
