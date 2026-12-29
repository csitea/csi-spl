# Spec 211: Delivery Flow as a LangGraph State Machine

Status: **v0.3 draft** (2026-12-18); section 3.6 added by the part 2 build (SPL-8661, 2026-12-20). Lanes `a-850` (`agy`, v0.1-v0.2) and `c-477` (`claude`, v0.3, R7 round 2 fixes and the owner's §4 answers), `specs_and_docs`. Docs only: this spec builds nothing ([specs README](../README.md) §2.4).
Epic: **SPL-2398**. Issue: **SPL-8446**. Class: `feature`. Kind: `specs_and_docs`. Priority: 2.
Discussion: `t1` topic `45fb0e6b-4c94-4de3-a844-9a0312198fb4` (task `dispatch-45fb0e6b-delivery-graph`).
Builds on: [206 delivery throughput](../206-delivery-throughput/spec.md), [120 Qto doc tree](../120-qto-doc-tree/spec.md), [137 Qto as the only doc editor](../137-qto-only-doc-editor/spec.md), [190 media in Qto docs](../190-qto-doc-media/spec.md), [205 Qto doc versions](../205-qto-doc-versions/spec.md), [pre-push gate](../../doc/md/pre-push-gate.md), [rounds rulebook](../../doc/md/rounds-rulebook.md).

**Numbering & collision note:** Checked on `origin/master` `173671e764` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3` -> `206-delivery-throughput`, `207-fleet-time`, `README.md`). `208-delivery-graph` is the next free slot. **Renumbered to 211** (SPL-8446 follow-up, on `origin/master` `389da1551c`): `208-agent-error-review-time` (SPL-8344) also took 208, `209-wui-views-section` is on master and `210-topic-default-dispatcher` (SPL-8488) is on a review branch, so 211 is the next free number.

Paths below: `orc/` = `csi-spl-orc/src/bash/`, `iac/` = `csi-spl-iac/src/bash/`, `wui/` = `csi-spl-wui/src/`, `wf10` = `.github/workflows/10_ci-quality.yml`. Every `file:line` citation was verified on `origin/master` `173671e764`.

---

## 0. Owner Requirements and Decisions (HUM-10, `t1` `45fb0e6b`, 2026-12-18)

| msg | summary / verbatim |
|---|---|
| `65a7713f` | Full objective: `state.py` (`DeliveryState`), `graph.py` (compiled `StateGraph` with nodes, parallel branches, conditional edges, retry circuit breakers, `interrupt()` checkpoints), `export_dot.py` (deterministic DOT export from `graph.get_graph()` into `delivery_flow.dot` with **color-coded nodes** and **labeled conditional edges**), `AGENTS_WORKFLOW.md` (fleet protocol: entry criteria, exit criteria, allowed transitions), `tests/test_graph_transitions.py` (100% branch coverage on conditional edges across happy path, retry loop, circuit-breaker escalation, low-risk auto-merge, high-risk human interrupt). |
| `30e44afa`, `fe678dfd` | Flow = **MAP**: map the owner's node names onto our real pipeline (pre-push gate, cross-vendor R7 review, dispatcher GO, `do_spl_push_master`, deploy); priority P2. |
| `038f8bc0` | Python module at `csi-spl-orc/lib/python/delivery-graph/`; Docker image at `csi-spl-orc/src/docker/delivery-graph/Dockerfile`. |
| `4e2c6797` | *"remember the full local dev - fiv docker"* — full local dev runs inside Docker, nothing installed on the host. |
| `9dd5b758` | *"each change of the flow will happen via a prompt in the discussion, which will update the graphs in a qto doc, to be displayable, which then will be generated into a versioned file to go onto the master and from there adopted by the fleet."* |
| `7b2c1be8` (poll `58f20b79`) | The four setup points of §4, all **A**: a new Qto doc registered in `qto-docs.tsv`; the `delivery-graph` service in `docker-compose-tf-infra.yaml` beside `conf-validator`; install `graphviz` and render `delivery_flow.dot`; docs/tests-only changes go straight to the merge queue, skipping the code review. |

---

## 1. Mapping the State Machine onto the Real `csi-spl` Pipeline

### 1.1 `DeliveryState` Schema Mapping

| `DeliveryState` field | type | real `csi-spl` source today |
|---|---|---|
| `task_id` | `str` | Spool topic/task UUID (`Task:` in lane brief) + issue key (`SPL-<n>`) |
| `spec` | `str` | `Spec: csi-spl-doc/specs/<NNN-slug>` header line (`orc/run/spl-brief-header-check.func.sh:9`) |
| `branch_name` | `str` | `<agent-id>-<slug>` in `/opt/csi/csi-spl-wt/<agent-id>` |
| `touched_files` | `list[str]` | `git diff --name-only origin/master...HEAD` |
| `diff_lines` | `int` | `git diff --numstat origin/master...HEAD` (target cap ~200 lines per spec 206 F15 R20, planned) |
| `risk_tier` | `Literal["low", "medium", "high"]` | `low` = docs/tests only; `medium` = standard code; `high` = a path on the `high` list of `csi-spl-cnf/csi-spl/risk-tiers.yaml` (`orc/run/spl-risk-tier.func.sh`, SPL-9257) |
| `deterministic_errors` | `list[str]` | Failed parts from `do_check_pre_push` (`iac/run/check-pre-push.func.sh:7-42`) / `do_spl_review_ready` (`orc/run/spl-review-ready.func.sh:72`) / CI `wf10` |
| `review_blockers` | `list[str]` | `W<n>` defects from R7 `FAIL` lines (`orc/run/spl-review-line-check.func.sh:19-20`) |
| `review_nitpicks` | `list[str]` | `N<n>` notes from R7 review (non-blocking; `orc/run/spl-review-go.func.sh`) |
| `ci_retries` | `int` | Count of deterministic gate / CI fix iterations |
| `review_retries` | `int` | Count of R7 send-back iterations |
| `max_retries` | `int` (default `3`) | **New in this state machine** (owner default `3` in `65a7713f`). Today's fleet has no `ci_retries`/`review_retries` circuit breaker; the closest existing rule is vendor failover after 2 failed tries (`orc/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md:24`). |
| `pr_brief` | `str` | 5-line summary (what, why, blast radius, verification proof) built from lane `result` + `self-check:` line (`orc/run/spl-review-ready.func.sh:30-31`) |
| `status` | `Literal["in_progress", "awaiting_human", "merged", "escalated"]` | Lane / issue lifecycle (`wip` -> `awaiting_human` / `onhold` -> `done` on land -> `ACCEPTED`) |

### 1.2 Node and Transition Mapping

| LangGraph node | node style | real `csi-spl` implementation (`file:line` on `173671e764`) | transitions |
|---|---|---|---|
| `validate_spec` | deterministic (`box`, `#dbeafe`) | `do_spl_brief_header_check` (`orc/run/spl-brief-header-check.func.sh:34-50`) and `do_spl_spawn_enqueue` (`orc/run/spl-spawn-enqueue.func.sh:16-50`): verify only the brief's header lines: `Issue`/`Issue-Note`, `Epic`, `Spec` (a folder on `origin/master`), `Kind` in `env.box.agent_split_by_kind`, and `Topic`/`Discussion` (not archived or paused). Neither reads acceptance criteria or target modules (`grep -ciE 'acceptance\|target module'` on both files -> `0`). **Not mapped today, new in the build:** `validate_spec` checks that the brief states explicit acceptance criteria and its target modules (paths), and routes a brief that lacks either, or is ambiguous, to `escalate_human`. | `label="pass"` -> `code_agent`; `label="fail/ambiguous"` -> `escalate_human`. |
| `code_agent` | LLM agent (`rounded`, `#fef3c7`) | Coding lane in `/opt/csi/csi-spl-wt/<id>` following `spawn-core.inc.sh` + `do_spl_review_ready` (`orc/run/spl-review-ready.func.sh:68-80`): implements change, runs fast pre-push checks (`PRE_PUSH_REF=review`) and brief C4 tests, emits `self-check: <sha> PASS\|FAIL ...`. **Diff cap:** `< 200` lines maps to spec 206 F15 R20 `spl-diff-cap` (planned, not yet built on `origin/master`). **Feature flag:** not mapped today (no mandatory per-PR feature-flag gate exists on `origin/master`; cnf switches are used selectively). | -> `deterministic_gates` (plain edge, no label). |
| `deterministic_gates` | deterministic (`box`, `#dbeafe`) | `do_check_pre_push` (`iac/run/check-pre-push.func.sh:7-42`) + `do_check_pre_push_lint` + `.github/workflows/10_ci-quality.yml` (`hub-suite`, `iac-suite`, `orc-suite`, `cnf-suite`, WUI unit/e2e). Includes `hygiene`, `stale-tree`, `owner-orders`, `commit-links`, and touched module parts. **Exact stack trace back to `code_agent`:** today the lane reads it itself: `PUSH_CMD=status do_spl_push_master` prints the land-gate verdict and the last 30 lines of the failing part's output (`orc/run/spl-push-master.func.sh:294-303`), and a CI red is read from the run log; nothing hands it to the lane as state. New in the build: the node puts that tail, per failing part, into `deterministic_errors`. **In parallel:** CI already runs the suites in parallel (`hub-suite`, `wui-suite`, `iac-suite`, `orc-suite`, `cnf-suite` each `needs: classify` only, `wf10:347,732,1102,1289,1724`); locally `do_check_pre_push` runs its parts one after another (`iac/run/check-pre-push.func.sh:2047-2050`), with only the hygiene part forking two checks (`:947-958`) and the heavy parts queued on box gate slots (`:776-786`). Running the local parts in parallel is **not mapped today, new in the build**. | `label="pass & docs/tests only"` -> `merge_queue` (owner §4.4 **A**: docs/tests-only skips the code review; F15 R21, not built today). `label="pass"` -> `parallel_review`. `label="fail (ci_retries < max_retries)"` -> increment `ci_retries` -> `code_agent` (with `deterministic_errors` / stack trace). `label="fail (ci_retries >= max_retries)"` -> `escalate_human`. |
| `parallel_review` | subgraph (`cluster_parallel_review`) | Fan-out in `spl_review_standing_take` (`orc/run/spl-review-standing.func.sh:13-35`) & `do_spl_lane_mix`: cross-vendor R7 assignment (no same-vendor unless agy-fallback, no mistral; `rounds-rulebook.md:112`). High-risk (a `high` or `pair` path of `csi-spl-cnf/csi-spl/risk-tiers.yaml`, `spl_review_high_risk`) spawns two parallel reviewers (`<slug>` and `<slug>-p2`). | Concurrent fan-out (plain edges, no label) to `logic_review_agent`, `security_contract_agent`, `classify_risk`. |
| `logic_review_agent` | LLM agent (`rounded`, `#fef3c7`) | Primary cross-vendor R7 reviewer verifying business logic, edge cases, and test runs (`do_spl_review_line_check`, `orc/run/spl-review-line-check.func.sh:21-42`). | -> `triage_review`. |
| `security_contract_agent` | LLM agent (`rounded`, `#fef3c7`) | Second parallel reviewer on the `high` and `pair` paths of `csi-spl-cnf/csi-spl/risk-tiers.yaml`, checking RLS, auth, contracts. | -> `triage_review`. |
| `classify_risk` | deterministic (`box`, `#dbeafe`) | Path classifier: the one path list `csi-spl-cnf/csi-spl/risk-tiers.yaml` (`do_spl_risk_tier`). | Sets `risk_tier` -> `triage_review`. |
| `triage_review` | deterministic (`box`, `#dbeafe`) | `do_spl_review_go` (`orc/run/spl-review-go.func.sh:249`) + `spl_review_pair_merge` (`spl-review-standing.func.sh:33-34`) + `do_spl_review_verify`: separates `W<n>` blockers from `N<n>` nitpicks; checks journal proof (`do_spl_review_line_check`). | `label="blockers (review_retries < max_retries)"` -> increment `review_retries` -> `code_agent`. `label="blockers (review_retries >= max_retries)"` -> `escalate_human`. `label="clean & risk == low"` -> `merge_queue`. `label="clean & risk in (medium, high)"` -> `generate_pr_brief`. |
| `generate_pr_brief` | LLM agent (`rounded`, `#fef3c7`) | Dispatch holder / lane formats the 5-line summary (what, why, blast radius, verification proof: `self-check:` + `review:`) and `poll` block (`csi-spl-doc/doc/help/how-to-post.md` §7) when owner input is needed. | -> `human_review`. |
| `human_review` | human interrupt (`diamond`, `#fee2e2`) | Dispatcher `GO` (`do_spl_review_go`) for standard `medium` changes, or owner `poll` / `Owner-go:` message (`spl-review-go.func.sh:1115`) via LangGraph `interrupt()` for `high` / GCP / `prd` / schema-breaking changes. | `label="approved"` -> `merge_queue`. `label="rejected"` -> `code_agent` with feedback. |
| `merge_queue` | deterministic (`box`, `#dbeafe`) | `do_spl_push_master` (`orc/run/spl-push-master.func.sh:98`) + land train (`:840-979`): rebase onto `origin/master`, land gate, push to `master`, CI `20_hub-build-deploy.yml` / `30_wui-build-deploy.yml`, `do_check_deploy_lag` (`orc/run/check-deploy-lag.func.sh:73`), and `do_spl_accepted_close` (`orc/run/spl-accepted-close.func.sh:85`). | Sets `status = "merged"` -> `END` (plain edge, no label). |
| `escalate_human` | human interrupt (`diamond`, `#fee2e2`) | **New circuit breaker** at `max_retries` (default `3`) or ambiguous spec: posts `BLOCKED BY` to topic & orchestrator (`c-001`), parks issue (`onhold` / `blocked`), dumps last diff, gate logs, and retry history. (Today only vendor backup failover after 2 failed tries exists: `20-spawn-an-agent.md:24`.) | Sets `status = "escalated"` -> `END` (plain edge, no label). |

### 1.3 DOT Styling: Node Colour per Class, Labeled Conditional Edges

Owner `65a7713f` §1 item 3 and §4. Not mapped today: no delivery graph exists on `origin/master`; all of this is new in the build. `graph.py` tags every node with its class (node metadata passed to `add_node`); `export_dot.py` reads the class from `graph.get_graph()` and never holds a DOT string per node.

| node class | nodes | shape | fill colour (`style=filled`) |
|---|---|---|---|
| deterministic gate | `validate_spec`, `deterministic_gates`, `classify_risk`, `triage_review`, `merge_queue` | `box` (rectangle) | `#dbeafe` (blue) |
| LLM agent | `code_agent`, `logic_review_agent`, `security_contract_agent`, `generate_pr_brief` | `box` + `style="rounded,filled"` | `#fef3c7` (amber) |
| human checkpoint | `human_review`, `escalate_human` | `diamond` | `#fee2e2` (red) |

- `logic_review_agent`, `security_contract_agent` and `classify_risk` sit inside `subgraph cluster_parallel_review`, labeled `parallel_review`.
- Every conditional edge carries `label="<condition>"`: the key of the `add_conditional_edges` path map, which is the label in the transitions column of §1.2 (`pass`, `pass & docs/tests only`, `fail (ci_retries < max_retries)`, `fail (ci_retries >= max_retries)`, `blockers (review_retries < max_retries)`, `blockers (review_retries >= max_retries)`, `clean & risk == low`, `clean & risk in (medium, high)`, `approved`, `rejected`, `fail/ambiguous`). Plain edges carry no label: `code_agent` -> `deterministic_gates`, the fan-out from `parallel_review` to its three nodes, their joins into `triage_review`, and `merge_queue` / `escalate_human` -> `END`; §1.2 writes them as `-> <node>` with no `label=`.
- A legend subgraph (`cluster_legend`) shows one sample node per class, so the colours read without this spec.

---

## 2. The Edit Loop: Discussion -> Qto Doc -> Versioned File on Master -> Fleet Adoption

Per owner message `9dd5b758`, flow changes never happen by hand-editing `graph.py` or markdown in isolation. The single-source-of-truth loop has four stages:

1. **Discussion prompt (`t1` topic):** A flow change is proposed in the `t1` discussion. Once agreed (or via `poll` approval), the coding lane spawned for the flow-change task updates `graph.py` (and `state.py` / `tests/` as needed), regenerates `delivery_flow.dot`, and updates the Qto document holding the delivery graph.
2. **Qto doc display (Graphviz ` ```dot `):**
   - Qto documents (`120-qto-doc-tree`, `137-qto-only-doc-editor`, `205-qto-doc-versions`) natively render fenced ` ```dot ` / ` ```graphviz ` blocks in the WUI.
   - Implementation on `origin/master`: `MarkdownBlock.vue:19,52,173` (when `diagrams: true` is passed by `-doc-md-run.ts:20`) lazily loads `DotDiagram.vue` (`wui/components/DotDiagram.vue:1-80`), which runs `@viz-js/viz` `3.31.0` inside a dedicated Web Worker (`wui/workers/graphviz-worker.ts:1-10`, `wui/workers/graphviz-client.ts:1-71`, cap `MAX_DOT_CHARS = 65536` in `wui/utils/dot-diagram.ts:122`) and sanitizes the resulting SVG (spec 190 §10, SPL-7596). Print/export (`WorkspaceDocPrint.vue`) also waits for all ` ```dot ` blocks to settle.
   - Therefore, storing the graph inside a ` ```dot ` fenced block in the Qto doc makes it immediately displayable and version-comparable (spec 205) in the WUI with zero new WUI dependencies.
3. **Generated versioned file on `master`:**
   - **Markdown protocol (`AGENTS_WORKFLOW.md`):** Registered in `csi-spl-doc/doc/md/qto-docs.tsv` (`<doc-uuid>\tcsi-spl-doc/doc/md/AGENTS_WORKFLOW.md\trepo`, where `repo` denotes the `system` tenant's repository docs) and exported to git via `do_spl_doctree_export_md` (`orc/run/spl-doctree-export-md.func.sh:62`). Drift between the Qto doc and `master` is caught by `do_check_qto_doc_drift` (`orc/run/check-qto-doc-drift.func.sh:57`, run in `do_check_pre_push` hygiene and CI `wf10:2180`, `"Qto doc map agrees with the exported md files"`).
   - **Contents of `AGENTS_WORKFLOW.md`** (owner `65a7713f` §1 item 4; new in the build): the `graph_version` line, the embedded ` ```dot ` block, and one table with **one row per node of §1.2**, generated from `graph.py`, never typed by hand:

     | column | holds | example (`deterministic_gates`) |
     |---|---|---|
     | node | the node name and its class (§1.3) | `deterministic_gates` (deterministic gate) |
     | who runs it | the role or action that acts as the node today (§1.2 column 3) | the push worker's land gate, CI `wf10` |
     | **entry criteria** | the `DeliveryState` fields that must be set and the preconditions | `branch_name`, `touched_files` set; a candidate commit with a `self-check:` line |
     | **exit criteria** | what must exist before the node leaves: artifacts, verdicts, gate results | every touched part's verdict; failures in `deterministic_errors` |
     | **allowed transitions** | each next node, with its edge label when the edge is conditional (§1.3); a plain edge is listed as `-> <node>` with no label (e.g. `code_agent`: `-> deterministic_gates`); any other move is a protocol breach | `pass` -> `parallel_review`; `pass & docs/tests only` -> `merge_queue`; `fail (ci_retries < max_retries)` -> `code_agent`; `fail (ci_retries >= max_retries)` -> `escalate_human` |

   - **Graph topology (`delivery_flow.dot` & `graph.py`):** `export_dot.py` inspects `graph.get_graph()` from `graph.py` and writes `delivery_flow.dot` deterministically, with the **colour per node class** and the **labeled conditional edges** of §1.3.
   - **Version scheme (new in the build):** `graph.py` holds `GRAPH_VERSION = "v<X.Y.Z>"`, raised by the lane in the same commit as any change to nodes, edges or labels (minor for a new node or edge, patch for a label or style). `export_dot.py` writes it as the first line of `delivery_flow.dot` (`// graph_version: v<X.Y.Z>`) and `AGENTS_WORKFLOW.md` repeats it; the commit sha on `master` that carries the file is the exact version an agent adopts. It is not the hub's `v<X.Y.Z>` release tag (`do_release_version`), which this file never mints.
   - **Actions (new in the build, in `csi-spl-orc`):** `./run -a do_delivery_graph_export` (wraps `make do-delivery-graph-export-dot`) rewrites `delivery_flow.dot`, the table and the dot block of `AGENTS_WORKFLOW.md`; `./run -a do_delivery_graph_check` (wraps `make do-delivery-graph-test`) fails when a fresh export differs from the committed `delivery_flow.dot` or from the dot block of `AGENTS_WORKFLOW.md`, or when `GRAPH_VERSION` is unchanged while the topology changed. `tests/test_graph_transitions.py` holds the same drift test, so CI and pre-push run it too.
   - **Who turns a changed dot block in the Qto doc into `graph.py`:** never the doc. The dispatch holder spawns a coding lane (`complex_coding`) from the agreed discussion prompt; that lane edits `graph.py` (and `state.py` / tests), raises `GRAPH_VERSION`, runs `do_delivery_graph_export`, and writes the exported dot block back into the Qto doc. A dot block edited by hand in the Qto doc alone makes the exported `AGENTS_WORKFLOW.md` differ from `graph.py`, and `do_delivery_graph_check` refuses it; the lane that sees the refusal reports it to the dispatch holder, and the change is either made in `graph.py` by a lane or reverted in the doc.
4. **Fleet adoption:**
   - Agents read `csi-spl-doc/doc/md/AGENTS_WORKFLOW.md` directly from `origin/master` (or via the Qto doc).
   - Root `CLAUDE.md` and `AGENTS.md` (and `spool-install` assets under `orc/features/spool-install/assets/claude/claude-md/`) will add a pointer to `AGENTS_WORKFLOW.md` **only after the build lands** (not in this spec-only lane, to avoid breaking `do_check_fleet_rules_drift`).

---

## 3. Local Dev Setup (Full Docker, Modeled on `conf-validator`)

Per owner messages `038f8bc0` and `4e2c6797`, all Python tooling runs inside Docker (`nothing on the host`), modeled directly on `csi-spl-cnf/src/python/conf-validator/` and `csi-spl-orc/src/docker/conf-validator/Dockerfile`.

### 3.1 Python Project Layout (`csi-spl-orc/lib/python/delivery-graph/`)

```text
csi-spl-orc/lib/python/delivery-graph/
├── pyproject.toml              # Poetry 2.x, Python ^3.10, pinned deps
├── poetry.lock                 # Committed lockfile for reproducible container & CI builds
├── poetry.toml                 # virtualenvs.in-project = true
├── README.md
├── delivery_graph/
│   ├── __init__.py
│   ├── state.py                # Typed DeliveryState schema
│   ├── graph.py                # Compiled StateGraph, nodes, edges, interrupt()
│   ├── export_dot.py           # Reads graph.get_graph() -> color-coded, edge-labeled delivery_flow.dot
│   └── delivery_flow.dot       # Generated artifact (verified drift-free by test)
└── tests/
    └── test_graph_transitions.py  # Happy path, retry loop, breaker escalation, low-risk auto-merge, high-risk interrupt
```

### 3.2 Pinned Dependencies (`pyproject.toml`)

- Runtime: `python = "^3.10"`, `langgraph` (pinned minor/patch in `poetry.lock`).
- Dev/Quality: `pytest`, `pytest-cov` (100% branch coverage on conditional edges, enforced: `[tool.coverage.report] fail_under = 100` in `pyproject.toml`, and `--cov-fail-under=100` on every `pytest` run of §3.4, so a run under 100% fails), `ruff` (lint + format), `mypy` (strict typecheck).
- Every `.py` function under `delivery_graph/` obeys the 75-line cap enforced by `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh:19` (`MAX_LINES=75`).

### 3.3 Docker Container & Compose Integration

- **Dockerfile:** `csi-spl-orc/src/docker/delivery-graph/Dockerfile` — `FROM python:3.10-slim-bookworm`, installs `graphviz` (owner §4.3 **A**: `dot -Tsvg` renders `delivery_flow.dot` on every export and test) + minimal OS utils, creates non-root `APPUSR:APPGRP` matching host `UID:GID`, installs `poetry==2.3.2`, pre-creates `.venv` mount point `csi-spl-orc/lib/python/delivery-graph/.venv` owned by `APPUSR:APPGRP` (same pattern as `orc/docker/conf-validator/Dockerfile:90-95`).
- **Init script:** `csi-spl-orc/src/bash/scripts/docker-init-delivery-graph.sh` — modeled on `docker-init-conf-validator.sh:1-39`; runs `poetry install --no-interaction` into the named volume `delivery-graph-venv` if `.venv/bin/activate` is absent, then `sleep infinity`.
- **Compose (owner §4.2 **A**):** Add service `delivery-graph` and named volume `delivery-graph-venv` to `csi-spl-orc/src/docker/docker-compose-tf-infra.yaml`, beside `conf-validator`. No dedicated compose file.

### 3.4 Make Targets & Gate / CI Integration

- **Make targets (`csi-spl-orc/src/make/delivery-graph.func.mk`):**
  - `do-setup-delivery-graph`: build & start `con-$(ORG)-$(APP)-delivery-graph` and wait for `.venv/bin/activate`.
  - `do-delivery-graph-test`: `docker exec` running `poetry run pytest --cov=delivery_graph --cov-branch --cov-fail-under=100` (exits non-zero under 100%), `poetry run ruff check .`, `poetry run ruff format --check .`, `poetry run mypy delivery_graph`.
  - `do-delivery-graph-export-dot`: `docker exec` running `poetry run python -m delivery_graph.export_dot`, then `dot -Tsvg delivery_flow.dot -o /dev/null` (fails on invalid DOT).
- **Pre-push gate (`do_check_pre_push`):** Touching `csi-spl-orc/lib/python/delivery-graph/**` triggers the `orc` part (`iac/run/check-pre-push.func.sh:40-41`, running mapped `orc` tests via `run-all-tests.sh --changed`) and the `iac-cross` part (`iac/run/check-pre-push-cross.func.sh:76`, running `"py-cleancode.tst.sh *.py"`). An `orc` test wrapper (e.g. `delivery-graph.tst.sh`) invokes the container target when Docker is available (or fails closed in CI).
- **CI (`.github/workflows/10_ci-quality.yml`):** Modeled on `cnf-suite` (`wf10:1724-1775`): uses runner `python3` + throwaway Poetry venv, runs `poetry install --no-root --no-interaction` from `poetry.lock`, then executes `pytest --cov=delivery_graph --cov-branch --cov-fail-under=100` (the step fails under 100%), `ruff`, `mypy`, and `export_dot.py` + `git diff --exit-code` on `delivery_flow.dot`; it installs `graphviz` (`apt-get install -y graphviz`) and renders the file with `dot -Tsvg delivery_flow.dot -o /dev/null` (owner §4.3 **A**).

### 3.5 Build notes: choices the spec left open (SPL-8628, part 1)

The build lane `c-565` took the narrowest reading where the spec makes no choice; one line each:

- **Retry count:** checked before it rises, as the labels say: `fail (ci_retries < max_retries)` -> `code_agent`, which then raises the count of the loop that sent it back; `max_retries = 3` gives 3 retries per loop, the 4th failure escalates.
- **Human rejection:** the feedback goes into `review_blockers` as `human: <feedback>` and counts as a review send-back (`review_retries`), so the review breaker also bounds reject loops.
- **`validate_spec` result:** its problems go into `deterministic_errors`; any problem routes `fail/ambiguous`.
- **`escalate_human`:** sets `status = "escalated"` and ends; it calls no `interrupt()` (only `human_review` does).
- **`parallel_review`:** a no-op fan-out node, drawn as a point inside `cluster_parallel_review`; `security_contract_agent` runs on every review, its runner decides by path.
- **`classify_risk`:** `risk.py` reads `csi-spl-cnf/csi-spl/risk-tiers.yaml`, the file the bash classifier reads (SPL-9257): a `high` path -> `high`; docs/tests only -> `low`; else `medium`. A `pair` path (the hub store, the land code) is `medium` with two reviewers. `Owner-go:` is a message, not a path, and is not modeled.
- **Docs/tests-only fast path:** `build_graph(docs_tests_fast_path=True)` models the F15 R21 switch; off, such a change is reviewed and triage merges it as `low`.
- **Layout:** `delivery_graph/risk.py` (path rules) and `delivery_graph/runners.py` (the node runners, none wired: `unwired_runners()` refuse to run) join the files of section 3.1; the tests are four files.
- **DOT:** `start`/`end` are grey circles; a loop back to `code_agent` carries `constraint=false`, so the flow reads top to bottom.
- **Version:** `GRAPH_VERSION = "v1.0.0"`; `tests/test_export_dot.py` holds the topology hash per version, so a topology change without a new version fails. The actions `do_delivery_graph_export` / `do_delivery_graph_check` and `AGENTS_WORKFLOW.md` are part 2 (section 2).
- **orc wrapper** (`csi-spl-orc/src/bash/tests/delivery-graph.tst.sh`): static checks always; the container part runs when the container runs, else a NOTE line (orc CI fails on a SKIP), and FAIL only with `DELIVERY_GRAPH_REQUIRE=1` (orc-suite has no container; the wf 10 job `delivery-graph` runs the module).
- **CI:** the job `delivery-graph` runs on `run_orc` (every `csi-spl-orc/**` path); it is not a required check of the ruleset.
- **Container:** built from its own Dockerfile dir (it copies nothing), mounts no credential dir and needs no `GITHUB_TOKEN`; `do-setup-delivery-graph` passes a placeholder only so compose can read the other services. The init installs again when `poetry.lock` changes (`.venv/.installed` holds its sha256).

### 3.6 Build notes, part 2 (SPL-8661)

The build lane `c-598` (`claude`, `complex_coding`) built section 2 items 3 and 4; one line each where the spec left a choice:

- **Where the prose columns live:** `delivery_graph/protocol.py` (`NODE_PROTOCOL`) holds who runs each node and its entry and exit criteria; the node, its class and its allowed transitions come from `graph.get_graph()`. `workflow_md.py` refuses a node with no protocol entry and an entry with no node. `graph.py` is unchanged (`GRAPH_VERSION` stays `v1.0.0`).
- **What is generated:** `delivery_graph/workflow_md.py` writes three parts of `csi-spl-doc/doc/md/AGENTS_WORKFLOW.md`: the `Graph version:` line, the ` ```dot ` block (the text of `delivery_flow.dot`, byte for byte) and the node table. An export rewrites them in place and keeps the prose around them (the Qto doc's), and writes the whole file only when it does not exist. A file that lacks one of the three parts is refused.
- **The actions** (`csi-spl-orc/src/bash/run/delivery-graph-{export,check}.func.sh`): `do_delivery_graph_export` wraps `make do-delivery-graph-export-dot` (which now also runs `workflow_md`) and lists the files that changed; `do_delivery_graph_check` wraps `make do-delivery-graph-test`. Both run in the container named by `CON_DELIVERY_GRAPH` and refuse, before `make`, a container that does not run. Since SPL-9425 the check needs nothing started first: with no `CON_DELIVERY_GRAPH` and the default container down, it starts its own from this tree (`make do-setup-delivery-graph` under the prefix `con-csi-csi-spl-dgcheck`), checks, and removes that container and its volumes; one such run at a time per box, a second one waits. Its own, because the image and the venv hold the path of the tree that made them. The export still refuses.
- **The drift test:** `tests/test_graph_transitions.py::test_committed_agents_workflow_md_is_the_fresh_export`. Red control, run on this lane's tree: one table cell edited by hand -> `do_delivery_graph_check` rc 1, that test FAILED; restored -> rc 0.
- **The gates:** wf 10 job `delivery-graph` exports both files and runs `git diff --exit-code` on each; `ci-doc-only.sh` maps `AGENTS_WORKFLOW.md` to the `orc` part (every other `*.md` selects no part), so a hand edit of the md alone still runs that job; the orc wrapper `delivery-graph.tst.sh` checks host side, with no container, that the md's version line and dot block are `delivery_flow.dot`'s, and the two actions with docker and make stubs.
- **The Qto doc (section 4 item 1):** the import `do_spl_doctree_import_md` (`QTO_FS=repo`, `DRY_RUN=0`, prd) needs a seat of a box desk, which a lane does not have; it runs after the land and adds the `qto-docs.tsv` row and the generated-from header. Its dry run on this tree: 3 sections. Until then the file has no map row, and `do_check_qto_doc_drift` does not read it.
- **The fleet pointer (section 2 item 4):** one line in the repo `CLAUDE.md` (the repo `AGENTS.md` only points to `CLAUDE.md`) and source row 1.12 of `fleet-rules-index.md`, landed with the file so `do_check_fleet_rules_drift` finds it on the tree. The spool-install parts are not changed: they render every box's global file, read in every repo, and this flow is this repo's.

---

## 4. Setup Points, Decided by the Owner

The owner answered all four in poll `58f20b79` (msg `7b2c1be8`, HUM-10, `t1` `45fb0e6b`, 2026-12-18, 16:0xZ), each **A**. Nothing here is pending the owner.

1. **Qto doc for `AGENTS_WORKFLOW.md` (A):** a new Qto doc in the `system` tenant, registered in `csi-spl-doc/doc/md/qto-docs.tsv` with column 3 = `repo` (§2 item 3); no existing doc is reused.
2. **Compose placement (A):** the `delivery-graph` service goes in `csi-spl-orc/src/docker/docker-compose-tf-infra.yaml`, beside `conf-validator` (§3.3).
3. **Graphviz (A):** `graphviz` is installed in the container and in the CI job, and `dot -Tsvg delivery_flow.dot -o /dev/null` renders the file on every export, test and CI run (§3.3, §3.4).
4. **Docs/tests-only fast path (A):** a change that touches only docs and tests goes straight from `deterministic_gates` to `merge_queue`, skipping the code review (`parallel_review` / R7). This is F15 / R21 of spec 206 (`env.box.review_depth.docs_tests_no_r7`, poll `b329b9dc` msg `9743150a`), **not built today** (`git grep -c docs_tests_no_r7 origin/master -- csi-spl-cnf csi-spl-orc/src/bash/run` -> no match; today every change runs R7). The v1 graph models it (§1.2 edge `pass & docs/tests only`); the build lands it in the graph and in the review code together.

---

## 5. Ad-hoc Change Flow (`adhoc_flow.dot`)

`csi-spl-orc/lib/python/delivery-graph/delivery_graph/adhoc_flow.dot` models the ad-hoc path alongside `delivery_flow.dot`: what happens when the owner types in a topic, bypasses the queue bands, raises a PRIO-01, issues a hand GO or hand placement, or answers a poll. Each entry node is drawn to the real `./run -a` action or function that carries it, with skipped gates marked explicitly (`style=dashed`, `skipped`), and joins the corresponding node in `delivery_flow.dot`.

### 5.1 Hand Steps Mapped to Code

| hand step | what the code really does | real action / function (`git grep` on `origin/master`) | joins `delivery_flow` at |
|---|---|---|---|
| a new post in a topic | `do_spl_take_auto` starts `do_spl_take` at once on a human post; `do_spl_take` defers the take line by `env.box.desk_ack_defer_s` (`300` s, 5 min) and drops it if an agent answers first. The dispatcher then replies directly (`do_spl_desk_reply`) or queues a lane (`do_spl_spawn_enqueue`). | `git grep -n "do_spl_take_auto(" origin/master -- csi-spl-orc/src/bash/run/` -> `spl-take-auto.func.sh:61`; `git grep -n "desk_ack_defer_s" origin/master -- csi-spl-cnf/` -> `all.env.yaml:1608` (`300`) | `__end__` (if answered directly) or `validate_spec` (via `do_spl_spawn_enqueue`) |
| an owner order in a discussion | `do_spl_spawn_enqueue` with `SPAWN_BYPASS=<owner msg uuid>` sets `flag=bypass` on a `feature` ask (recorded in `bypass.tsv`). The placer still calls `spl_spawn_place_band` (`:482`, `:511`), where a flagged head returns at `:943` before the class-share sort; `spl_spawn_place_p1_hold` (`:556`, called at `:458`) still runs first and holds lower rows. | `git grep -n "SPAWN_BYPASS" origin/master -- csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh` -> spl-spawn-enqueue.func.sh:89; `git grep -n "spl_spawn_place_band(" origin/master -- csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` -> spl-spawn-place.func.sh:929 | `validate_spec` |
| a PRIO-01 | `spl_spawn_place_p1_hold` (called at `:458` after enqueue) holds every lower-priority row (`priority > 1`) in the placer while any non-stuck PRIO-01 row waits to start (`spl_spawn_q_p1_r`); `spl_spawn_claim_p1` also refuses lower-priority hand placements at claim time. Under capacity pressure, `do_spl_lane_preempt` pauses a priority 3..5 lane so the placed priority-1 row can run. | `git grep -n "spl_spawn_place_p1_hold" origin/master -- csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` -> spl-spawn-place.func.sh:556; `git grep -n "spl_spawn_claim_p1" origin/master -- csi-spl-orc/src/bash/run/spl-spawn-claim.func.sh` -> spl-spawn-claim.func.sh:74 | `code_agent` (placed priority-1 row) |
| a hand GO | Acts as the `human_review` decision (`Owner-go:` / hand GO) rather than skipping `parallel_review` or `do_spl_review_go`; `do_spl_push_master` (`_spl_push_master_unreviewed` at `:356`, called at `:625` outside `review/*`) refuses a round-row master push (`REFUSED round row`) when its R7 review line is void. Approved joins `merge_queue` only after an R7 `PASS`. | `git grep -n "do_spl_review_go(" origin/master -- csi-spl-orc/src/bash/run/spl-review-go.func.sh` -> spl-review-go.func.sh:265; `git grep -n "_spl_push_master_unreviewed" origin/master -- csi-spl-orc/src/bash/run/spl-push-master.func.sh` -> spl-push-master.func.sh:356, spl-push-master.func.sh:625 | `human_review` (then `merge_queue` on `approved` after R7 `PASS`) |
| a hand placement | `spawn-window.sh` + `do_spl_spawn_claim` skips the automatic placer `do_spl_spawn_place` (which enforces class bands and placement gap), while `do_spl_spawn_claim` still enforces `spl_spawn_claim_p1` (PRIO-01 hold). | `git grep -n "do_spl_spawn_claim" origin/master -- csi-spl-orc/src/bash/run/ csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh` -> spl-spawn-claim.func.sh:45, spawn-window.sh:269 | `code_agent` |
| a poll answer | `do_spl_desk_poll_ack` acknowledges the poll answer after `desk_ack_defer_s` and wakes the dispatch holder (`_spl_poll_ack_wake`); a GO poll answer is the decision at `human_review` (exits: `merge_queue` on `approved` or `code_agent` on `rejected`). | `git grep -n "do_spl_desk_poll_ack(" origin/master -- csi-spl-orc/src/bash/run/` -> `spl-desk-poll-ack.func.sh:77` | `human_review` |

<!-- version: 0.3.2 · updated: 2026-12-20 · last-edit: 2026-12-20T12:30:00Z -->
