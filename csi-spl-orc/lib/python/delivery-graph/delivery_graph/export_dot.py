"""Write delivery_flow.dot from the compiled graph (spec 211 section 1.3).

Everything comes from graph.get_graph(): the nodes, their class (node
metadata), the clusters and the edges with their labels. No DOT is held per
node here, only the style of each node class. The output is deterministic:
nodes in the order the graph adds them, edges sorted, so the committed file
changes only when the graph does.

    python -m delivery_graph.export_dot [<output path>]
"""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Any

from delivery_graph.graph import (
    CLUSTER_KEY,
    DETERMINISTIC,
    FAN_OUT,
    GRAPH_VERSION,
    HUMAN,
    LLM_AGENT,
    NODE_CLASS_KEY,
    build_graph,
)
from delivery_graph.runners import unwired_runners

DOT_PATH = Path(__file__).with_name("delivery_flow.dot")

START_ID = "__start__"
END_ID = "__end__"

# The style of each node class (spec 211 section 1.3) and its legend text.
CLASS_STYLE: dict[str, str] = {
    DETERMINISTIC: 'shape=box, style=filled, fillcolor="#dbeafe"',
    LLM_AGENT: 'shape=box, style="rounded,filled", fillcolor="#fef3c7"',
    HUMAN: 'shape=diamond, style=filled, fillcolor="#fee2e2"',
    FAN_OUT: 'shape=point, width=0.15, xlabel="fan-out"',
}
LEGEND: dict[str, str] = {
    DETERMINISTIC: "deterministic gate",
    LLM_AGENT: "LLM agent",
    HUMAN: "human checkpoint",
}
TERMINAL_STYLE: dict[str, str] = {
    START_ID: 'shape=circle, label="start", style=filled, fillcolor="#e5e7eb"',
    END_ID: 'shape=doublecircle, label="end", style=filled, fillcolor="#e5e7eb"',
}


def _q(text: str) -> str:
    """A DOT double-quoted string."""
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _node_line(node_id: str, metadata: dict[str, Any] | None) -> str:
    if node_id in TERMINAL_STYLE:
        return f"{_q(node_id)} [{TERMINAL_STYLE[node_id]}];"
    node_class = (metadata or {}).get(NODE_CLASS_KEY)
    if node_class not in CLASS_STYLE:
        raise ValueError(f"node {node_id}: no known {NODE_CLASS_KEY} in its metadata")
    return f"{_q(node_id)} [{CLASS_STYLE[node_class]}];"


def _legend_lines() -> list[str]:
    lines = ["  subgraph cluster_legend {", '    label="legend";', "    style=dashed;"]
    for node_class, text in LEGEND.items():
        style = f"{CLASS_STYLE[node_class]}, label={_q(text)}"
        lines.append(f"    {_q('legend_' + node_class)} [{style}];")
    lines.append("  }")
    return lines


def _node_lines(graph: Any) -> list[str]:
    plain: list[str] = []
    clusters: dict[str, list[str]] = {}
    for node in graph.nodes.values():
        line = _node_line(node.id, node.metadata)
        cluster = (node.metadata or {}).get(CLUSTER_KEY)
        if cluster:
            clusters.setdefault(cluster, []).append(line)
        else:
            plain.append(line)
    lines = [f"  {line}" for line in plain]
    for name, members in clusters.items():
        lines.append(f"  subgraph {_q('cluster_' + name)} {{")
        lines.append(f"    label={_q(name)};")
        lines.extend(f"    {line}" for line in members)
        lines.append("  }")
    return lines


def _edge_lines(graph: Any) -> list[str]:
    """One line per edge. A conditional edge carries its label; a loop back to a
    node the graph added earlier (a retry) does not rank the layout
    (constraint=false), so the flow reads top to bottom."""
    order = {node_id: index for index, node_id in enumerate(graph.nodes)}
    lines = []
    for edge in sorted(
        graph.edges, key=lambda e: (e.source, e.target, str(e.data or ""))
    ):
        attrs = (
            [f"label={_q(str(edge.data))}"] if edge.conditional and edge.data else []
        )
        if order[edge.target] < order[edge.source]:
            attrs.append("constraint=false")
        tail = f" [{', '.join(attrs)}]" if attrs else ""
        lines.append(f"  {_q(edge.source)} -> {_q(edge.target)}{tail};")
    return lines


def render_dot(graph: Any | None = None) -> str:
    """The DOT text of the graph; by default of build_graph() with unwired runners."""
    drawable = (
        graph if graph is not None else build_graph(unwired_runners()).get_graph()
    )
    lines = [
        f"// graph_version: {GRAPH_VERSION}",
        "// Made by delivery_graph.export_dot from graph.py (spec 211); never edit.",
        "digraph delivery_flow {",
        "  rankdir=TB;",
        '  node [fontname="Helvetica"];',
        '  edge [fontname="Helvetica", fontsize=10];',
    ]
    lines += _node_lines(drawable) + _edge_lines(drawable) + _legend_lines()
    lines.append("}")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    """Write the DOT file (default: delivery_flow.dot next to this module)."""
    args = sys.argv[1:] if argv is None else argv
    path = Path(args[0]) if args else DOT_PATH
    path.write_text(render_dot(), encoding="utf-8")
    print(f"delivery-graph: wrote {path} ({GRAPH_VERSION})")
    return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
