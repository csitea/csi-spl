# delivery-graph

The csi-spl delivery flow as a LangGraph state machine, and its diagram.
The contract is [spec 211](../../../../csi-spl-doc/specs/211-delivery-graph/spec.md).
`graph.py` is a model: no runner is wired to a real lane. `land_train.py` is the
land train and lands for real when its switch is on.

| file | holds |
|---|---|
| `delivery_graph/state.py` | `DeliveryState` (spec 211 section 1.1) and `new_state()` |
| `delivery_graph/graph.py` | `build_graph()`: the nodes, the labeled conditional edges, the retry breakers, the `interrupt()` of `human_review`; `GRAPH_VERSION` |
| `delivery_graph/risk.py` | the path rules of `classify_risk` and of the docs/tests-only fast path |
| `delivery_graph/runners.py` | `Runners`: the work behind each node; `unwired_runners()` refuse to run |
| `delivery_graph/export_dot.py` | writes `delivery_flow.dot` from `graph.get_graph()` |
| `delivery_graph/delivery_flow.dot` | the generated diagram; never edit it by hand |
| `delivery_graph/protocol.py` | who runs each node, its entry and exit criteria (the prose columns of AGENTS_WORKFLOW.md) |
| `delivery_graph/workflow_md.py` | writes the version line, dot block and node table of `csi-spl-doc/doc/md/AGENTS_WORKFLOW.md` |
| `delivery_graph/checkpointer.py` | the Postgres checkpointer (spec 157 section 4.16): `setup()` as the schema owner, `opened()` for `build_graph(checkpointer=...)`; pass `durability=DURABILITY` to `invoke()` |
| `delivery_graph/land_train.py` | the land train's graph (spec 157 section 4.23): the flow, the checkpoints and the lock per run id; `spl-land-train-graph.func.sh` starts it and does its steps on the box |
| `tests/` | every path with mocked runners, the DOT export and its drift check; `risk_tier_paths.tsv`: the paths and tiers that `risk.py` and the bash classifier must both give (a new glob needs a row) |

Everything runs in the `delivery-graph` container (service of
`csi-spl-orc/src/docker/docker-compose-tf-infra.yaml`), nothing on the host:

```bash
cd csi-spl-orc
make do-setup-delivery-graph        # build and start the container
make do-delivery-graph-test         # pytest at 100% branch coverage, ruff, ruff format, mypy; starts a throwaway Postgres
make do-delivery-graph-export-dot   # rewrite delivery_flow.dot and AGENTS_WORKFLOW.md, render the DOT
./run -a do_delivery_graph_export   # the same, as a ./run action; lists the changed files
./run -a do_delivery_graph_check    # the test target: fails when a generated file drifts; with the container down it starts its own and removes it after
ENV=dev DRY_RUN=0 ./run -a do_spl_langgraph_checkpointer   # write, read and delete one checkpoint in dev
```

A lane that runs its own copy from its worktree adds
`CON_PREFIX=<unique> COMPOSE_PROJECT_NAME=<unique>` to each make command and
removes its container and volume after.

Changing the flow: edit `graph.py`, raise `GRAPH_VERSION` (minor for a new
node or edge, patch for a label or style), add its line to
`KNOWN_TOPOLOGIES` in `tests/test_export_dot.py`, add or change the node's
entry in `protocol.py`, run the export and commit `delivery_flow.dot` and
`AGENTS_WORKFLOW.md` with the change. CI (wf 10, job `delivery-graph`) fails
when a committed file differs from a fresh export.
