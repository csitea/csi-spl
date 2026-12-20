"""DeliveryState: the state one lane carries through the delivery graph.

Spec 211 section 1.1."""

from __future__ import annotations

from typing import Annotated, Literal, TypedDict

RiskTier = Literal["low", "medium", "high"]
Status = Literal["in_progress", "awaiting_human", "merged", "escalated"]

DEFAULT_MAX_RETRIES = 3


def extend_or_reset(left: list[str] | None, right: list[str] | None) -> list[str]:
    """Reducer of the review lists: the parallel reviewers' findings add up;
    an update of None starts a new round with an empty list."""
    if right is None:
        return []
    return [*(left or []), *right]


class DeliveryState(TypedDict):
    """One field per row of spec 211 section 1.1."""

    task_id: str
    spec: str
    branch_name: str
    touched_files: list[str]
    diff_lines: int
    risk_tier: RiskTier
    deterministic_errors: list[str]
    review_blockers: Annotated[list[str], extend_or_reset]
    review_nitpicks: Annotated[list[str], extend_or_reset]
    ci_retries: int
    review_retries: int
    max_retries: int
    pr_brief: str
    status: Status


def new_state(
    task_id: str, spec: str, max_retries: int = DEFAULT_MAX_RETRIES
) -> DeliveryState:
    """The state a lane enters the graph with: nothing done, nothing counted."""
    return DeliveryState(
        task_id=task_id,
        spec=spec,
        branch_name="",
        touched_files=[],
        diff_lines=0,
        risk_tier="medium",
        deterministic_errors=[],
        review_blockers=[],
        review_nitpicks=[],
        ci_retries=0,
        review_retries=0,
        max_retries=max_retries,
        pr_brief="",
        status="in_progress",
    )
