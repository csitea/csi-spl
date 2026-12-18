# Spec 208: Delivery Flow as a LangGraph State Machine

Status: **v0.2 draft** (2026-12-18). Lane `a-850` (`agy`, `specs_and_docs`). Docs only: this spec builds nothing ([specs README](../README.md) §2.4).
Epic: **SPL-2398**. Issue: **SPL-8446**. Class: `feature`. Kind: `specs_and_docs`. Priority: 2.
Discussion: `t1` topic `45fb0e6b-4c94-4de3-a844-9a0312198fb4` (task `dispatch-45fb0e6b-delivery-graph`).
Builds on: [206 delivery throughput](../206-delivery-throughput/spec.md), [120 Qto doc tree](../120-qto-doc-tree/spec.md), [137 Qto as the only doc editor](../137-qto-only-doc-editor/spec.md), [190 media in Qto docs](../190-qto-doc-media/spec.md), [205 Qto doc versions](../205-qto-doc-versions/spec.md), [pre-push gate](../../doc/md/pre-push-gate.md), [rounds rulebook](../../doc/md/rounds-rulebook.md).

**Numbering & collision note:** Checked on `origin/master` `173671e764` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3` -> `206-delivery-throughput`, `207-fleet-time`, `README.md`). `208-delivery-graph` is the next free slot.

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
| `risk_tier` | `Literal["low", "medium", "high"]` | `low` = docs/tests only; `medium` = standard code; `high` = matches `REVIEW_HIGH_RISK_RX` (`orc/run/spl-review-standing.func.sh:244`) or `Owner-go:` paths (`orc/run/spl-review-go.func.sh:1115`) |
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
| `validate_spec` | deterministic (`box`, `#dbeafe`) | `do_spl_brief_header_check` (`orc/run/spl-brief-header-check.func.sh:34-50`) and `do_spl_spawn_enqueue` (`orc/run/spl-spawn-enqueue.func.sh:16-50`): verifies `Issue`/`Issue-Note`, `Epic`, `Spec` on `origin/master`, `Kind` in `env.box.agent_split_by_kind`, and `Topic`/`Discussion` (not archived or paused). **Not mapped today:** checking explicit acceptance criteria and target modules is not enforced mechanically on `origin/master`; `validate_spec` adds that check and routes ambiguous tasks to `escalate_human`. | `label="pass"` -> `code_agent`; `label="fail/ambiguous"` -> `escalate_human`. |
| `code_agent` | LLM agent (`rounded`, `#fef3c7`) | Coding lane in `/opt/csi/csi-spl-wt/<id>` following `spawn-core.inc.sh` + `do_spl_review_ready` (`orc/run/spl-review-ready.func.sh:68-80`): implements change, runs fast pre-push checks (`PRE_PUSH_REF=review`) and brief C4 tests, emits `self-check: <sha> PASS\|FAIL ...`. **Diff cap:** `< 200` lines maps to spec 206 F15 R20 `spl-diff-cap` (planned, not yet built on `origin/master`). **Feature flag:** not mapped today (no mandatory per-PR feature-flag gate exists on `origin/master`; cnf switches are used selectively). | `label="candidate commit"` -> `deterministic_gates`. |
| `deterministic_gates` | deterministic (`box`, `#dbeafe`) | `do_check_pre_push` (`iac/run/check-pre-push.func.sh:7-42`) + `do_check_pre_push_lint` + `.github/workflows/10_ci-quality.yml` (`hub-suite`, `iac-suite`, `orc-suite`, `cnf-suite`, WUI unit/e2e). Includes `hygiene`, `stale-tree`, `owner-orders`, `commit-links`, and touched module parts. Routes failing gate output / exact stack trace back in `deterministic_errors`. **Parallel gate execution:** today `do_check_pre_push` runs touched parts sequentially; parallel execution is **not mapped today** (new in the state machine / CI matrix). | `label="pass"` -> `parallel_review` (or `label="low risk"` -> `merge_queue` only if §4.4 selects the unbuilt F15 R21 fast-path; pending owner). `label="fail (ci_retries < max_retries)"` -> increment `ci_retries` -> `code_agent` (with `deterministic_errors` / stack trace). `label="fail (ci_retries >= max_retries)"` -> `escalate_human`. |
| `parallel_review` | subgraph (`cluster_parallel_review`) | Fan-out in `spl_review_standing_take` (`orc/run/spl-review-standing.func.sh:13-35`) & `do_spl_lane_mix`: cross-vendor R7 assignment (no same-vendor unless agy-fallback, no mistral; `rounds-rulebook.md:112`). High-risk (`REVIEW_HIGH_RISK_RX` at `spl-review-standing.func.sh:244`) spawns two parallel reviewers (`<slug>` and `<slug>-p2`). | Concurrent fan-out (`label="fan-out"`) to `logic_review_agent`, `security_contract_agent`, `classify_risk`. |
| `logic_review_agent` | LLM agent (`rounded`, `#fef3c7`) | Primary cross-vendor R7 reviewer verifying business logic, edge cases, and test runs (`do_spl_review_line_check`, `orc/run/spl-review-line-check.func.sh:21-42`). | -> `triage_review`. |
| `security_contract_agent` | LLM agent (`rounded`, `#fef3c7`) | Second parallel reviewer on `REVIEW_HIGH_RISK_RX` paths (`csi-spl-rdb/`, `internal/store/`, `internal/auth/`, `spl-push-master`, `land-train`; `spl-review-standing.func.sh:244`), checking RLS, auth, contracts. | -> `triage_review`. |
| `classify_risk` | deterministic (`box`, `#dbeafe`) | Path classifier matching `REVIEW_HIGH_RISK_RX` (`spl-review-standing.func.sh:244`), `Owner-go:` paths (`spl-review-go.func.sh:1115`), and docs/tests-only paths (`ci-doc-only.sh`). | Sets `risk_tier` -> `triage_review`. |
| `triage_review` | deterministic (`box`, `#dbeafe`) | `do_spl_review_go` (`orc/run/spl-review-go.func.sh:249`) + `spl_review_pair_merge` (`spl-review-standing.func.sh:33-34`) + `do_spl_review_verify`: separates `W<n>` blockers from `N<n>` nitpicks; checks journal proof (`do_spl_review_line_check`). | `label="blockers (review_retries < max_retries)"` -> increment `review_retries` -> `code_agent`. `label="blockers (review_retries >= max_retries)"` -> `escalate_human`. `label="clean & risk == low"` -> `merge_queue` (if §4.4 fast-path chosen; else `generate_pr_brief`). `label="clean & risk in (medium, high)"` -> `generate_pr_brief`. |
| `generate_pr_brief` | LLM agent (`rounded`, `#fef3c7`) | Dispatch holder / lane formats the 5-line summary (what, why, blast radius, verification proof: `self-check:` + `review:`) and `poll` block (`csi-spl-doc/doc/help/how-to-post.md` §7) when owner input is needed. | -> `human_review`. |
| `human_review` | human interrupt (`diamond`, `#fee2e2`) | Dispatcher `GO` (`do_spl_review_go`) for standard `medium` changes, or owner `poll` / `Owner-go:` message (`spl-review-go.func.sh:1115`) via LangGraph `interrupt()` for `high` / GCP / `prd` / schema-breaking changes. | `label="approved"` -> `merge_queue`. `label="rejected"` -> `code_agent` with feedback. |
| `merge_queue` | deterministic (`box`, `#dbeafe`) | `do_spl_push_master` (`orc/run/spl-push-master.func.sh:98`) + land train (`:840-979`): rebase onto `origin/master`, land gate, push to `master`, CI `20_hub-build-deploy.yml` / `30_wui-build-deploy.yml`, `do_check_deploy_lag` (`orc/run/check-deploy-lag.func.sh:73`), and `do_spl_accepted_close` (`orc/run/spl-accepted-close.func.sh:85`). | `label="merged"` -> `status = "merged"` (`END`). |
| `escalate_human` | human interrupt (`diamond`, `#fee2e2`) | **New circuit breaker** at `max_retries` (default `3`) or ambiguous spec: posts `BLOCKED BY` to topic & orchestrator (`c-001`), parks issue (`onhold` / `blocked`), dumps last diff, gate logs, and retry history. (Today only vendor backup failover after 2 failed tries exists: `20-spawn-an-agent.md:24`.) | `label="escalated"` -> `status = "escalated"` (`END`). |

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
   - **Contents of `AGENTS_WORKFLOW.md`:** Instructs every agent on each node/role's exact **entry criteria** (required `DeliveryState` fields and preconditions), **exit criteria** (required artifacts, self-check/review outputs, and gates), and **allowed transitions** (next valid nodes and conditional edge labels), alongside the embedded ` ```dot ` block.
   - **Graph topology (`delivery_flow.dot` & `graph.py`):** `export_dot.py` inspects `graph.get_graph()` from `graph.py` and writes `delivery_flow.dot` deterministically with **color-coded nodes** (`style=filled`, deterministic `#dbeafe`, LLM agent `#fef3c7`, human checkpoint `#fee2e2`) and **labeled conditional edges** (`label="pass"`, `label="fail (ci_retries < max_retries)"`, `label="approved"`, etc.), plus a semantic `graph_version` header (`v<X.Y.Z>`, bumped per flow change). The `csi-spl-orc` action `do_delivery_graph_export` (wrapping `make do-delivery-graph-export-dot`) generates it, and a sync/drift test in `tests/test_graph_transitions.py` verifies that `delivery_flow.dot` matches the compiled `StateGraph` and the ` ```dot ` block in `AGENTS_WORKFLOW.md`.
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
- Dev/Quality: `pytest`, `pytest-cov` (for 100% branch coverage on conditional edges), `ruff` (lint + format), `mypy` (strict typecheck).
- Every `.py` function under `delivery_graph/` obeys the 75-line cap enforced by `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh:19` (`MAX_LINES=75`).

### 3.3 Docker Container & Compose Integration

- **Dockerfile:** `csi-spl-orc/src/docker/delivery-graph/Dockerfile` — `FROM python:3.10-slim-bookworm`, installs `graphviz` (for optional `dot -Tsvg` validation) + minimal OS utils, creates non-root `APPUSR:APPGRP` matching host `UID:GID`, installs `poetry==2.3.2`, pre-creates `.venv` mount point `csi-spl-orc/lib/python/delivery-graph/.venv` owned by `APPUSR:APPGRP` (same pattern as `orc/docker/conf-validator/Dockerfile:90-95`).
- **Init script:** `csi-spl-orc/src/bash/scripts/docker-init-delivery-graph.sh` — modeled on `docker-init-conf-validator.sh:1-39`; runs `poetry install --no-interaction` into the named volume `delivery-graph-venv` if `.venv/bin/activate` is absent, then `sleep infinity`.
- **Compose (Option A recommended, pending owner poll §4.2):** Add service `delivery-graph` and named volume `delivery-graph-venv` to `csi-spl-orc/src/docker/docker-compose-tf-infra.yaml` (or Option B: a dedicated `docker-compose-delivery-graph.yaml`).

### 3.4 Make Targets & Gate / CI Integration

- **Make targets (`csi-spl-orc/src/make/delivery-graph.func.mk`):**
  - `do-setup-delivery-graph`: build & start `con-$(ORG)-$(APP)-delivery-graph` and wait for `.venv/bin/activate`.
  - `do-delivery-graph-test`: `docker exec` running `poetry run pytest --cov=delivery_graph --cov-branch`, `poetry run ruff check .`, `poetry run ruff format --check .`, `poetry run mypy delivery_graph`.
  - `do-delivery-graph-export-dot`: `docker exec` running `poetry run python -m delivery_graph.export_dot` (and `dot -Tsvg ... -o /dev/null` check).
- **Pre-push gate (`do_check_pre_push`):** Touching `csi-spl-orc/lib/python/delivery-graph/**` triggers the `orc` part (`iac/run/check-pre-push.func.sh:40-41`, running mapped `orc` tests via `run-all-tests.sh --changed`) and the `iac-cross` part (`iac/run/check-pre-push-cross.func.sh:76`, running `"py-cleancode.tst.sh *.py"`). An `orc` test wrapper (e.g. `delivery-graph.tst.sh`) invokes the container target when Docker is available (or fails closed in CI).
- **CI (`.github/workflows/10_ci-quality.yml`):** Modeled on `cnf-suite` (`wf10:1724-1775`): uses runner `python3` + throwaway Poetry venv, runs `poetry install --no-root --no-interaction` from `poetry.lock`, then executes `pytest` (with branch coverage), `ruff`, `mypy`, and `export_dot.py` + `git diff --exit-code` on `delivery_flow.dot`.

---

## 4. Open Setup Points for the Owner

These decisions are surfaced as a `poll` form in the lane's result for the owner to settle before implementation starts:

1. **Qto doc UUID for `AGENTS_WORKFLOW.md`:** Create a new Qto doc in the `system` tenant (registered in `qto-docs.tsv` with column 3 = `repo`) or reuse an existing runbook/doc?
2. **Compose placement:** Add `delivery-graph` to `docker-compose-tf-infra.yaml` (alongside `conf-validator`) or a dedicated `docker-compose-delivery-graph.yaml`?
3. **Graphviz in CI:** Install `graphviz` (`dot`) in the CI job to validate `delivery_flow.dot` syntax with `dot -Tsvg`, or rely on Python DOT syntax/export tests only?
4. **Docs/tests-only fast path:** F15 ("docs and tests land on the deterministic gates alone with no R7", `spec 206` line 62 / R21 `env.box.review_depth.docs_tests_no_r7`, poll `b329b9dc` msg `9743150a`) is already owner-ruled but **not yet built** on `origin/master` (`git grep -c docs_tests_no_r7 origin/master -- csi-spl-cnf csi-spl-orc/src/bash/run` -> `0`; today every change runs R7). Should the v1 `delivery-graph` model that ruled F15 fast-path now, or match today's code (always require R7)?

<!-- version: 0.2.0 · updated: 2026-12-18 · last-edit: 2026-12-18T15:17:00Z -->
