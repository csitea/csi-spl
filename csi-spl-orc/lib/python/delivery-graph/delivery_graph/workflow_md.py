"""Write AGENTS_WORKFLOW.md, the fleet protocol, from the graph (spec 211 section 2).

Three parts of the file are generated, never typed: the graph version line,
the ```dot block (the text of delivery_flow.dot) and the node table, one row
per node with its class, who runs it, its entry and exit criteria and its
allowed transitions. The node, its class and its transitions come from
graph.get_graph(); the other columns from protocol.NODE_PROTOCOL. The prose
around them belongs to the file (its Qto doc) and is kept as it is: an export
rewrites the three parts in place, and writes the whole skeleton only when
the file does not exist yet.

    python -m delivery_graph.workflow_md [<output path>]
"""

from __future__ import annotations

import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

from delivery_graph.export_dot import END_ID, START_ID, render_dot
from delivery_graph.graph import (
    DETERMINISTIC,
    FAN_OUT,
    GRAPH_VERSION,
    HUMAN,
    LLM_AGENT,
    NODE_CLASS_KEY,
    build_graph,
)
from delivery_graph.protocol import NODE_PROTOCOL
from delivery_graph.runners import unwired_runners

# csi-spl-orc/lib/python/delivery-graph/delivery_graph/ -> the repo root
REPO_ROOT = Path(__file__).resolve().parents[5]
WORKFLOW_PATH = REPO_ROOT / "csi-spl-doc" / "doc" / "md" / "AGENTS_WORKFLOW.md"

VERSION_PREFIX = "Graph version: `"
DOT_FENCE = "```dot"
FENCE_END = "```"
TABLE_HEADER = (
    "| node | who runs it | entry criteria | exit criteria | allowed transitions |"
)
TABLE_RULE = "|---|---|---|---|---|"

CLASS_TEXT: dict[str, str] = {
    DETERMINISTIC: "deterministic gate",
    LLM_AGENT: "LLM agent",
    HUMAN: "human checkpoint",
    FAN_OUT: "fan-out",
}


def _cell(text: str) -> str:
    """A table cell: a pipe would end the cell."""
    return text.replace("|", "\\|")


def _target(node_id: str) -> str:
    return "`END`" if node_id == END_ID else f"`{node_id}`"


def _transitions(graph: Any, node_id: str, order: dict[str, int]) -> str:
    edges = sorted(
        (e for e in graph.edges if e.source == node_id),
        key=lambda e: (order[e.target], str(e.data or "")),
    )
    moves = [
        f"`{e.data}` -> {_target(e.target)}"
        if e.conditional and e.data
        else f"-> {_target(e.target)}"
        for e in edges
    ]
    return "; ".join(moves)


def version_line() -> str:
    """The version line: GRAPH_VERSION of graph.py."""
    return (
        f"{VERSION_PREFIX}{GRAPH_VERSION}` (`GRAPH_VERSION` in `graph.py`; the "
        "commit on `master` that carries this file is the version an agent adopts)."
    )


def table_lines(graph: Any) -> list[str]:
    """One row per node of the graph, in the order the graph adds them."""
    order = {node_id: index for index, node_id in enumerate(graph.nodes)}
    nodes = [n for n in graph.nodes.values() if n.id not in (START_ID, END_ID)]
    names = {n.id for n in nodes}
    if names != set(NODE_PROTOCOL):
        raise ValueError(
            "protocol.NODE_PROTOCOL and the graph disagree: "
            f"no entry for {sorted(names - set(NODE_PROTOCOL))}, "
            f"no node for {sorted(set(NODE_PROTOCOL) - names)}"
        )
    rows = [TABLE_HEADER, TABLE_RULE]
    for node in nodes:
        text = CLASS_TEXT[(node.metadata or {}).get(NODE_CLASS_KEY, "")]
        proto = NODE_PROTOCOL[node.id]
        cells = [
            f"`{node.id}` ({text})",
            proto.who,
            proto.entry,
            proto.exit,
            _transitions(graph, node.id, order),
        ]
        rows.append("| " + " | ".join(_cell(c) for c in cells) + " |")
    return rows


def skeleton(graph: Any) -> str:
    """The whole file, for its first export."""
    lines = [
        "# AGENTS_WORKFLOW: the delivery flow every lane follows",
        "",
        version_line(),
        "",
        "How a change goes from a lane brief to `master`, as a state machine: "
        "each node, who runs it, what must hold before it starts and before it "
        "ends, and the only moves out of it. Any other move is a protocol "
        "breach. The contract: "
        "[spec 211](../../specs/211-delivery-graph/spec.md).",
        "",
        "## 1. The flow",
        "",
        "Blue boxes are deterministic gates, amber rounded boxes LLM agents, "
        "red diamonds human checkpoints. A labeled edge is a conditional "
        "transition; its label is the condition.",
        "",
        DOT_FENCE,
        *render_dot(graph).splitlines(),
        FENCE_END,
        "",
        "## 2. The nodes",
        "",
        *table_lines(graph),
        "",
        "## 3. Changing the flow",
        "",
        "Never edit the version line, the dot block or the table by hand: they "
        "are generated from `csi-spl-orc/lib/python/delivery-graph/"
        "delivery_graph/graph.py` and `protocol.py`. A flow change is agreed in "
        "a discussion; a coding lane edits `graph.py`, raises `GRAPH_VERSION`, "
        "runs `cd csi-spl-orc && ./run -a do_delivery_graph_export` and commits "
        "the result. `./run -a do_delivery_graph_check` and CI (wf 10, job "
        "`delivery-graph`) fail when this file differs from the graph.",
    ]
    return "\n".join(lines) + "\n"


def _replace_block(
    lines: list[str], start: Callable[[str], bool], end: Callable[[str], bool]
) -> tuple[int, int]:
    """The [first, last) span of the block whose first line matches start and
    whose next lines run until end matches (exclusive); ValueError if none."""
    first = next((i for i, line in enumerate(lines) if start(line)), None)
    if first is None:
        raise ValueError("a generated part is missing")
    last = first + 1
    while last < len(lines) and not end(lines[last]):
        last += 1
    return first, last


def update(text: str, graph: Any) -> str:
    """The text with its three generated parts made fresh; ValueError names the
    part the file lacks."""
    lines = text.splitlines()
    for name, start, end, fresh in (
        (
            "the version line",
            lambda s: s.startswith(VERSION_PREFIX),
            lambda s: True,
            [version_line()],
        ),
        (
            "the ```dot block",
            lambda s: s == DOT_FENCE,
            lambda s: s == FENCE_END,
            [DOT_FENCE, *render_dot(graph).splitlines()],
        ),
        (
            "the node table",
            lambda s: s.startswith(TABLE_HEADER),
            lambda s: not s.startswith("|"),
            table_lines(graph),
        ),
    ):
        try:
            first, last = _replace_block(lines, start, end)
        except ValueError:
            raise ValueError(f"AGENTS_WORKFLOW.md has no {name}") from None
        lines[first:last] = fresh
    return "\n".join(lines) + "\n"


def render(current: str | None, graph: Any | None = None) -> str:
    """The fresh file: the skeleton when there is none, else current updated."""
    drawable = (
        graph if graph is not None else build_graph(unwired_runners()).get_graph()
    )
    return skeleton(drawable) if current is None else update(current, drawable)


def main(argv: list[str] | None = None) -> int:
    """Write the file (default: csi-spl-doc/doc/md/AGENTS_WORKFLOW.md)."""
    args = sys.argv[1:] if argv is None else argv
    path = Path(args[0]) if args else WORKFLOW_PATH
    current = path.read_text(encoding="utf-8") if path.exists() else None
    path.write_text(render(current), encoding="utf-8")
    print(f"delivery-graph: wrote {path} ({GRAPH_VERSION})")
    return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
