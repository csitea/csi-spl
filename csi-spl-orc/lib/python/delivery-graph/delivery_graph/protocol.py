"""The fleet protocol of each node: who runs it, its entry and exit criteria.

Spec 211 section 2 item 3: AGENTS_WORKFLOW.md holds one row per node of
section 1.2. The node, its class and its allowed transitions come from the
graph (workflow_md.py reads graph.get_graph()); the three columns the graph
cannot know are held here, one entry per node. workflow_md.py refuses a node
without an entry and an entry without a node, so the two never drift apart.
"""

from __future__ import annotations

from typing import NamedTuple


class NodeProtocol(NamedTuple):
    """The columns of a node's row that are prose, not topology."""

    who: str
    entry: str
    exit: str


NODE_PROTOCOL: dict[str, NodeProtocol] = {
    "validate_spec": NodeProtocol(
        who="the spawn: `do_spl_spawn_enqueue`, `do_spl_brief_header_check`",
        entry="`task_id`, `spec` set; a lane brief with its header lines",
        exit="`Issue`, `Epic`, `Spec` (a folder on `origin/master`), `Kind` and "
        "`Topic` checked; each problem in `deterministic_errors`",
    ),
    "code_agent": NodeProtocol(
        who="the coding lane in its worktree (`spawn-core.inc.sh`, "
        "`do_spl_review_ready`)",
        entry="a valid brief; on a retry, `deterministic_errors` or "
        "`review_blockers` to fix",
        exit="`branch_name`, `touched_files`, `diff_lines` set; a pushed review "
        "branch with a `self-check:` line",
    ),
    "deterministic_gates": NodeProtocol(
        who="the push worker's land gate (`do_check_pre_push`), CI `wf10`",
        entry="`branch_name`, `touched_files` set; a candidate commit with a "
        "`self-check:` line",
        exit="every touched part's verdict; failures in `deterministic_errors`",
    ),
    "parallel_review": NodeProtocol(
        who="the review standing take (`spl_review_standing_take`, `do_spl_lane_mix`)",
        entry="the gates passed; the change is not docs/tests only",
        exit="cross-vendor reviewers assigned (never the author's vendor, never "
        "mistral)",
    ),
    "logic_review_agent": NodeProtocol(
        who="the primary cross-vendor R7 reviewer (`do_spl_review_line_check`)",
        entry="a review branch and its brief",
        exit="a PASS or FAIL line: `W<n>` blockers, `N<n>` nitpicks",
    ),
    "security_contract_agent": NodeProtocol(
        who="the second R7 reviewer on `high` and `pair` paths (`risk-tiers.yaml`)",
        entry="a review branch; its runner decides by path whether to review",
        exit="`W<n>` blockers and `N<n>` nitpicks on RLS, auth and contracts",
    ),
    "classify_risk": NodeProtocol(
        who="the path classifier (`do_spl_risk_tier`, `risk-tiers.yaml`)",
        entry="`touched_files` set",
        exit="`risk_tier` set: `high`, `medium` or `low`",
    ),
    "triage_review": NodeProtocol(
        who="the dispatch holder: `do_spl_review_go`, `do_spl_review_verify`",
        entry="every reviewer's verdict and `risk_tier`",
        exit="`review_blockers` separated from `review_nitpicks`; the journal "
        "proof checked",
    ),
    "generate_pr_brief": NodeProtocol(
        who="the dispatch holder or the lane",
        entry="a clean review of a `medium` or `high` change",
        exit="`pr_brief`: what, why, blast radius, verification proof; a `poll` "
        "when the owner must answer",
    ),
    "human_review": NodeProtocol(
        who="the dispatcher's GO (`medium`); the owner's poll or `Owner-go:` "
        "(`high`, GCP, prd, schema)",
        entry="`pr_brief` set, `status` `awaiting_human`",
        exit="approved, or rejected with feedback in `review_blockers`",
    ),
    "merge_queue": NodeProtocol(
        who="`do_spl_push_master` and the land train, CI deploy, `do_check_deploy_lag`",
        entry="gates passed and the review clean, or the human approved",
        exit="landed on `master`, deployed on dev and prd; `status` `merged`",
    ),
    "escalate_human": NodeProtocol(
        who="the lane and the orchestrator: a `BLOCKED BY` post, the issue parked",
        entry="an invalid brief, or `max_retries` reached on a loop",
        exit="the last diff, gate logs and retry history posted; `status` `escalated`",
    ),
}
