# delivery-graph

The csi-spl delivery flow as a LangGraph state machine, and its diagram.
The contract is [spec 211](../../../../csi-spl-doc/specs/211-delivery-graph/spec.md).
This is a model: no runner is wired to a real lane.

| file | holds |
|---|---|
| `delivery_graph/state.py` | `DeliveryState` (spec 211 section 1.1) and `new_state()` |
| `delivery_graph/graph.py` | `build_graph()`: the nodes, the labeled conditional edges, the retry breakers, the `interrupt()` of `human_review`; `GRAPH_VERSION` |
| `delivery_graph/risk.py` | the path rules of `classify_risk` and of the docs/tests-only fast path |
| `delivery_graph/runners.py` | `Runners`: the work behind each node; `unwired_runners()` refuse to run |
| `delivery_graph/export_dot.py` | writes `delivery_flow.dot` from `graph.get_graph()` |
| `delivery_graph/delivery_flow.dot` | the generated diagram; never edit it by hand |
| `tests/` | every path with mocked runners, the DOT export and its drift check |

Everything runs in the `delivery-graph` container (service of
`csi-spl-orc/src/docker/docker-compose-tf-infra.yaml`), nothing on the host:

```bash
cd csi-spl-orc
make do-setup-delivery-graph        # build and start the container
make do-delivery-graph-test         # pytest at 100% branch coverage, ruff, ruff format, mypy
make do-delivery-graph-export-dot   # rewrite delivery_flow.dot and render it with dot -Tsvg
```

A lane that runs its own copy from its worktree adds
`CON_PREFIX=<unique> COMPOSE_PROJECT_NAME=<unique>` to each make command and
removes its container and volume after.

Changing the flow: edit `graph.py`, raise `GRAPH_VERSION` (minor for a new
node or edge, patch for a label or style), add its line to
`KNOWN_TOPOLOGIES` in `tests/test_export_dot.py`, run the export and commit
`delivery_flow.dot` with the change. CI (wf 10, job `delivery-graph`) fails
when the committed file differs from a fresh export.
