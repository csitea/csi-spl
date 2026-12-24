# AGENTS_WORKFLOW: the delivery flow every lane follows

Graph version: `v1.0.0` (`GRAPH_VERSION` in `graph.py`; the commit on `master` that carries this file is the version an agent adopts).

How a change goes from a lane brief to `master`, as a state machine: each node, who runs it, what must hold before it starts and before it ends, and the only moves out of it. Any other move is a protocol breach. The contract: [spec 211](../../specs/211-delivery-graph/spec.md).

## 1. The flow

Blue boxes are deterministic gates, amber rounded boxes LLM agents, red diamonds human checkpoints. A labeled edge is a conditional transition; its label is the condition.

```dot
// graph_version: v1.0.0
// Made by delivery_graph.export_dot from graph.py (spec 211); never edit.
digraph delivery_flow {
  rankdir=TB;
  node [fontname="Helvetica"];
  edge [fontname="Helvetica", fontsize=10];
  "__start__" [shape=circle, label="start", style=filled, fillcolor="#e5e7eb"];
  "validate_spec" [shape=box, style=filled, fillcolor="#dbeafe"];
  "code_agent" [shape=box, style="rounded,filled", fillcolor="#fef3c7"];
  "deterministic_gates" [shape=box, style=filled, fillcolor="#dbeafe"];
  "triage_review" [shape=box, style=filled, fillcolor="#dbeafe"];
  "generate_pr_brief" [shape=box, style="rounded,filled", fillcolor="#fef3c7"];
  "human_review" [shape=diamond, style=filled, fillcolor="#fee2e2"];
  "merge_queue" [shape=box, style=filled, fillcolor="#dbeafe"];
  "escalate_human" [shape=diamond, style=filled, fillcolor="#fee2e2"];
  "__end__" [shape=doublecircle, label="end", style=filled, fillcolor="#e5e7eb"];
  subgraph "cluster_parallel_review" {
    label="parallel_review";
    "parallel_review" [shape=point, width=0.15, xlabel="fan-out"];
    "logic_review_agent" [shape=box, style="rounded,filled", fillcolor="#fef3c7"];
    "security_contract_agent" [shape=box, style="rounded,filled", fillcolor="#fef3c7"];
    "classify_risk" [shape=box, style=filled, fillcolor="#dbeafe"];
  }
  "__start__" -> "validate_spec";
  "classify_risk" -> "triage_review";
  "code_agent" -> "deterministic_gates";
  "deterministic_gates" -> "code_agent" [label="fail (ci_retries < max_retries)", constraint=false];
  "deterministic_gates" -> "escalate_human" [label="fail (ci_retries >= max_retries)"];
  "deterministic_gates" -> "merge_queue" [label="pass & docs/tests only"];
  "deterministic_gates" -> "parallel_review" [label="pass"];
  "escalate_human" -> "__end__";
  "generate_pr_brief" -> "human_review";
  "human_review" -> "code_agent" [label="rejected", constraint=false];
  "human_review" -> "merge_queue" [label="approved"];
  "logic_review_agent" -> "triage_review";
  "merge_queue" -> "__end__";
  "parallel_review" -> "classify_risk";
  "parallel_review" -> "logic_review_agent";
  "parallel_review" -> "security_contract_agent";
  "security_contract_agent" -> "triage_review";
  "triage_review" -> "code_agent" [label="blockers (review_retries < max_retries)", constraint=false];
  "triage_review" -> "escalate_human" [label="blockers (review_retries >= max_retries)"];
  "triage_review" -> "generate_pr_brief" [label="clean & risk in (medium, high)"];
  "triage_review" -> "merge_queue" [label="clean & risk == low"];
  "validate_spec" -> "code_agent" [label="pass"];
  "validate_spec" -> "escalate_human" [label="fail/ambiguous"];
  subgraph cluster_legend {
    label="legend";
    style=dashed;
    "legend_deterministic" [shape=box, style=filled, fillcolor="#dbeafe", label="deterministic gate"];
    "legend_llm_agent" [shape=box, style="rounded,filled", fillcolor="#fef3c7", label="LLM agent"];
    "legend_human" [shape=diamond, style=filled, fillcolor="#fee2e2", label="human checkpoint"];
  }
}
```

## 2. The nodes

| node | who runs it | entry criteria | exit criteria | allowed transitions |
|---|---|---|---|---|
| `validate_spec` (deterministic gate) | the spawn: `do_spl_spawn_enqueue`, `do_spl_brief_header_check` | `task_id`, `spec` set; a lane brief with its header lines | `Issue`, `Epic`, `Spec` (a folder on `origin/master`), `Kind` and `Topic` checked; each problem in `deterministic_errors` | `pass` -> `code_agent`; `fail/ambiguous` -> `escalate_human` |
| `code_agent` (LLM agent) | the coding lane in its worktree (`spawn-core.inc.sh`, `do_spl_review_ready`) | a valid brief; on a retry, `deterministic_errors` or `review_blockers` to fix | `branch_name`, `touched_files`, `diff_lines` set; a pushed review branch with a `self-check:` line | -> `deterministic_gates` |
| `deterministic_gates` (deterministic gate) | the push worker's land gate (`do_check_pre_push`), CI `wf10` | `branch_name`, `touched_files` set; a candidate commit with a `self-check:` line | every touched part's verdict; failures in `deterministic_errors` | `fail (ci_retries < max_retries)` -> `code_agent`; `pass` -> `parallel_review`; `pass & docs/tests only` -> `merge_queue`; `fail (ci_retries >= max_retries)` -> `escalate_human` |
| `parallel_review` (fan-out) | the review standing take (`spl_review_standing_take`, `do_spl_lane_mix`) | the gates passed; the change is not docs/tests only | cross-vendor reviewers assigned (never the author's vendor, never mistral) | -> `logic_review_agent`; -> `security_contract_agent`; -> `classify_risk` |
| `logic_review_agent` (LLM agent) | the primary cross-vendor R7 reviewer (`do_spl_review_line_check`) | a review branch and its brief | a PASS or FAIL line: `W<n>` blockers, `N<n>` nitpicks | -> `triage_review` |
| `security_contract_agent` (LLM agent) | the second R7 reviewer on `high` and `pair` paths (`risk-tiers.yaml`) | a review branch; its runner decides by path whether to review | `W<n>` blockers and `N<n>` nitpicks on RLS, auth and contracts | -> `triage_review` |
| `classify_risk` (deterministic gate) | the path classifier (`do_spl_risk_tier`, `risk-tiers.yaml`) | `touched_files` set | `risk_tier` set: `high`, `medium` or `low` | -> `triage_review` |
| `triage_review` (deterministic gate) | the dispatch holder: `do_spl_review_go`, `do_spl_review_verify` | every reviewer's verdict and `risk_tier` | `review_blockers` separated from `review_nitpicks`; the journal proof checked | `blockers (review_retries < max_retries)` -> `code_agent`; `clean & risk in (medium, high)` -> `generate_pr_brief`; `clean & risk == low` -> `merge_queue`; `blockers (review_retries >= max_retries)` -> `escalate_human` |
| `generate_pr_brief` (LLM agent) | the dispatch holder or the lane | a clean review of a `medium` or `high` change | `pr_brief`: what, why, blast radius, verification proof; a `poll` when the owner must answer | -> `human_review` |
| `human_review` (human checkpoint) | the dispatcher's GO (`medium`); the owner's poll or `Owner-go:` (`high`, GCP, prd, schema) | `pr_brief` set, `status` `awaiting_human` | approved, or rejected with feedback in `review_blockers` | `rejected` -> `code_agent`; `approved` -> `merge_queue` |
| `merge_queue` (deterministic gate) | `do_spl_push_master` and the land train, CI deploy, `do_check_deploy_lag` | gates passed and the review clean, or the human approved | landed on `master`, deployed on dev and prd; `status` `merged` | -> `END` |
| `escalate_human` (human checkpoint) | the lane and the orchestrator: a `BLOCKED BY` post, the issue parked | an invalid brief, or `max_retries` reached on a loop | the last diff, gate logs and retry history posted; `status` `escalated` | -> `END` |

## 3. Changing the flow

Never edit the version line, the dot block or the table by hand: they are generated from `csi-spl-orc/lib/python/delivery-graph/delivery_graph/graph.py` and `protocol.py`. A flow change is agreed in a discussion; a coding lane edits `graph.py`, raises `GRAPH_VERSION`, runs `cd csi-spl-orc && ./run -a do_delivery_graph_export` and commits the result. `./run -a do_delivery_graph_check` and CI (wf 10, job `delivery-graph`) fail when this file differs from the graph.
