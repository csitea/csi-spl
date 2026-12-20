"""delivery_flow.dot: made from graph.get_graph(), styled per node class, no drift."""

from __future__ import annotations

import hashlib
import shutil
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

from delivery_graph import export_dot
from delivery_graph.graph import GRAPH_VERSION, build_graph
from delivery_graph.runners import unwired_runners

# The topology (nodes, edges, labels) of each GRAPH_VERSION. A change to the
# graph without a new GRAPH_VERSION fails here: raise GRAPH_VERSION in
# graph.py and add its line (spec 211 section 2, version scheme).
KNOWN_TOPOLOGIES = {
    "v1.0.0": "24562bfd38bbe3f2cf31dfa4109cef27132d804bd6cb7ec2fd67f7ebf6f59c1f",
}

CONDITIONAL_LABELS = {
    "pass",
    "pass & docs/tests only",
    "fail (ci_retries < max_retries)",
    "fail (ci_retries >= max_retries)",
    "blockers (review_retries < max_retries)",
    "blockers (review_retries >= max_retries)",
    "clean & risk == low",
    "clean & risk in (medium, high)",
    "approved",
    "rejected",
    "fail/ambiguous",
}


def topology() -> str:
    graph = build_graph(unwired_runners()).get_graph()
    nodes = sorted(
        f"{n.id}:{(n.metadata or {}).get('node_class')}" for n in graph.nodes.values()
    )
    edges = sorted(f"{e.source}->{e.target}:{e.data}" for e in graph.edges)
    return hashlib.sha256("\n".join(nodes + edges).encode()).hexdigest()


def test_committed_dot_is_the_fresh_export() -> None:
    committed = export_dot.DOT_PATH.read_text(encoding="utf-8")
    assert committed == export_dot.render_dot(), (
        "run: make do-delivery-graph-export-dot"
    )


def test_graph_version_is_raised_with_the_topology() -> None:
    assert KNOWN_TOPOLOGIES.get(GRAPH_VERSION) == topology()


def test_first_line_names_the_graph_version() -> None:
    assert (
        export_dot.render_dot().splitlines()[0] == f"// graph_version: {GRAPH_VERSION}"
    )


def test_render_is_deterministic() -> None:
    assert export_dot.render_dot() == export_dot.render_dot()


def test_every_node_is_styled_by_its_class() -> None:
    dot = export_dot.render_dot()
    det = 'shape=box, style=filled, fillcolor="#dbeafe"'
    llm = 'shape=box, style="rounded,filled", fillcolor="#fef3c7"'
    human = 'shape=diamond, style=filled, fillcolor="#fee2e2"'
    for node in (
        "validate_spec",
        "deterministic_gates",
        "classify_risk",
        "triage_review",
    ):
        assert f'"{node}" [{det}];' in dot
    assert f'"merge_queue" [{det}];' in dot
    for node in ("code_agent", "logic_review_agent", "security_contract_agent"):
        assert f'"{node}" [{llm}];' in dot
    assert f'"generate_pr_brief" [{llm}];' in dot
    for node in ("human_review", "escalate_human"):
        assert f'"{node}" [{human}];' in dot


def test_parallel_review_cluster_and_legend() -> None:
    lines = export_dot.render_dot().splitlines()
    start = lines.index('  subgraph "cluster_parallel_review" {')
    end = lines.index("  }", start)
    cluster = "\n".join(lines[start:end])
    for node in ("parallel_review", "logic_review_agent", "security_contract_agent"):
        assert f'"{node}"' in cluster
    assert '"classify_risk"' in cluster and 'label="parallel_review";' in cluster
    assert "  subgraph cluster_legend {" in lines
    for text in ("deterministic gate", "LLM agent", "human checkpoint"):
        assert f'label="{text}"];' in "\n".join(lines)


def test_conditional_edges_carry_their_labels_and_plain_edges_none() -> None:
    edges = [line for line in export_dot.render_dot().splitlines() if " -> " in line]
    labels = {
        line.split('label="', 1)[1].split('"', 1)[0]
        for line in edges
        if "label=" in line
    }
    assert labels == CONDITIONAL_LABELS
    assert '  "code_agent" -> "deterministic_gates";' in edges
    assert '  "merge_queue" -> "__end__";' in edges
    assert '  "parallel_review" -> "classify_risk";' in edges
    assert sum("label=" in line for line in edges) == 12


def test_an_unclassed_node_is_refused() -> None:
    node = SimpleNamespace(id="stray", metadata=None)
    graph = SimpleNamespace(nodes={"stray": node}, edges=[])
    with pytest.raises(ValueError, match="stray: no known node_class"):
        export_dot.render_dot(graph)


def test_quote_escapes() -> None:
    assert export_dot._q('a"b\\c') == '"a\\"b\\\\c"'


def test_main_writes_the_given_path(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    out = tmp_path / "flow.dot"
    assert export_dot.main([str(out)]) == 0
    assert out.read_text(encoding="utf-8") == export_dot.render_dot()
    assert f"wrote {out} ({GRAPH_VERSION})" in capsys.readouterr().out


def test_main_defaults_to_dot_path_and_reads_argv(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    out = tmp_path / "default.dot"
    monkeypatch.setattr(export_dot, "DOT_PATH", out)
    monkeypatch.setattr(sys, "argv", ["export_dot"])
    assert export_dot.main() == 0
    assert out.read_text(encoding="utf-8") == export_dot.render_dot()


def test_dot_renders_the_committed_file(tmp_path: Path) -> None:
    dot = shutil.which("dot")
    if dot is None:
        pytest.skip("graphviz is not installed (the container and the CI job have it)")
    svg = tmp_path / "flow.svg"
    subprocess.run([dot, "-Tsvg", str(export_dot.DOT_PATH), "-o", str(svg)], check=True)
    assert svg.read_text(encoding="utf-8").lstrip().startswith("<?xml")


def test_adhoc_dot_has_expected_nodes_and_renders(tmp_path: Path) -> None:
    adhoc_path = export_dot.DOT_PATH.with_name("adhoc_flow.dot")
    text = adhoc_path.read_text(encoding="utf-8")
    assert text.splitlines()[0] == f"// graph_version: {GRAPH_VERSION}"
    for token in (
        "digraph adhoc_flow {",
        '"owner_topic_post"',
        '"owner_order_bypass"',
        '"owner_prio_01"',
        '"owner_hand_go"',
        '"owner_hand_placement"',
        '"owner_poll_answer"',
        '"do_spl_take_auto"',
        '"do_spl_desk_reply"',
        '"do_spl_spawn_enqueue"',
        '"spl_spawn_place_band"',
        '"spl_spawn_place_p1_hold"',
        '"do_spl_spawn_claim"',
        '"do_spl_desk_poll_ack"',
        '"validate_spec"',
        '"code_agent"',
        '"human_review"',
        '"merge_queue"',
        "skipped",
        "style=dashed",
    ):
        assert token in text
    dot = shutil.which("dot")
    if dot is None:
        pytest.skip("graphviz is not installed (the container and the CI job have it)")
    svg = tmp_path / "adhoc.svg"
    subprocess.run([dot, "-Tsvg", str(adhoc_path), "-o", str(svg)], check=True)
    assert svg.read_text(encoding="utf-8").lstrip().startswith("<?xml")
