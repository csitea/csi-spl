"""AGENTS_WORKFLOW.md: made from graph.get_graph() and protocol.py, prose kept."""

from __future__ import annotations

import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

from delivery_graph import workflow_md
from delivery_graph.export_dot import render_dot
from delivery_graph.graph import GRAPH_VERSION, build_graph
from delivery_graph.protocol import NODE_PROTOCOL
from delivery_graph.runners import unwired_runners


def graph() -> object:
    return build_graph(unwired_runners()).get_graph()


def test_skeleton_holds_the_three_generated_parts() -> None:
    text = workflow_md.render(None)
    lines = text.splitlines()
    assert workflow_md.version_line() in lines
    assert f"`{GRAPH_VERSION}`" in workflow_md.version_line()
    start = lines.index("```dot")
    end = lines.index("```", start)
    assert "\n".join(lines[start + 1 : end]) + "\n" == render_dot()
    assert workflow_md.TABLE_HEADER in lines


def test_one_row_per_node_with_its_class_and_transitions() -> None:
    rows = workflow_md.table_lines(graph())[2:]
    assert [r.split("`", 2)[1] for r in rows] == list(NODE_PROTOCOL)
    gates = next(r for r in rows if r.startswith("| `deterministic_gates`"))
    assert "(deterministic gate)" in gates
    for move in (
        "`pass` -> `parallel_review`",
        "`pass & docs/tests only` -> `merge_queue`",
        "`fail (ci_retries < max_retries)` -> `code_agent`",
        "`fail (ci_retries >= max_retries)` -> `escalate_human`",
    ):
        assert move in gates
    code = next(r for r in rows if r.startswith("| `code_agent`"))
    assert code.endswith("| -> `deterministic_gates` |")
    merge = next(r for r in rows if r.startswith("| `merge_queue`"))
    assert merge.endswith("| -> `END` |")
    row = {r.split("`", 2)[1]: r for r in rows}
    assert "(fan-out)" in row["parallel_review"]
    assert "(human checkpoint)" in row["human_review"]


def test_update_keeps_the_prose_and_refreshes_the_generated_parts() -> None:
    fresh = workflow_md.render(None)
    edited = (
        fresh.replace("## 3. Changing the flow", "## 3. Changing the flow, by hand")
        .replace(workflow_md.version_line(), "Graph version: `v0.0.1` old")
        .replace("| -> `END` |", "| -> `code_agent` |")
        .replace('"validate_spec" -> "code_agent"', '"validate_spec" -> "x"')
    )
    assert edited != fresh
    updated = workflow_md.render(edited)
    assert "## 3. Changing the flow, by hand" in updated
    assert updated == fresh.replace(
        "## 3. Changing the flow", "## 3. Changing the flow, by hand"
    )


@pytest.mark.parametrize(
    ("drop", "name"),
    [
        ("Graph version: `", "the version line"),
        ("```dot", "the ```dot block"),
        ("| node | who runs it", "the node table"),
    ],
)
def test_a_file_without_a_generated_part_is_refused(drop: str, name: str) -> None:
    text = "\n".join(
        line
        for line in workflow_md.render(None).splitlines()
        if not line.startswith(drop)
    )
    with pytest.raises(ValueError, match=f"has no {name}"):
        workflow_md.render(text)


def test_a_node_without_protocol_or_a_protocol_without_node_is_refused() -> None:
    real = graph()
    stray = SimpleNamespace(id="stray", metadata={"node_class": "deterministic"})
    nodes = {**real.nodes, "stray": stray}  # type: ignore[attr-defined]
    widened = SimpleNamespace(nodes=nodes, edges=real.edges)  # type: ignore[attr-defined]
    with pytest.raises(ValueError, match=r"no entry for \['stray'\]"):
        workflow_md.table_lines(widened)
    narrowed = SimpleNamespace(
        nodes={k: v for k, v in nodes.items() if k not in ("stray", "code_agent")},
        edges=[],
    )
    with pytest.raises(ValueError, match=r"no node for \['code_agent'\]"):
        workflow_md.table_lines(narrowed)


def test_a_pipe_in_a_cell_is_escaped() -> None:
    assert workflow_md._cell("a | b") == "a \\| b"


def test_main_writes_the_skeleton_then_updates_in_place(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    out = tmp_path / "AGENTS_WORKFLOW.md"
    assert workflow_md.main([str(out)]) == 0
    assert out.read_text(encoding="utf-8") == workflow_md.render(None)
    assert f"wrote {out} ({GRAPH_VERSION})" in capsys.readouterr().out
    out.write_text(
        out.read_text(encoding="utf-8") + "\nA line of prose.\n", encoding="utf-8"
    )
    assert workflow_md.main([str(out)]) == 0
    assert out.read_text(encoding="utf-8").endswith("\nA line of prose.\n")


def test_main_defaults_to_workflow_path_and_reads_argv(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    out = tmp_path / "default.md"
    monkeypatch.setattr(workflow_md, "WORKFLOW_PATH", out)
    monkeypatch.setattr(sys, "argv", ["workflow_md"])
    assert workflow_md.main() == 0
    assert out.read_text(encoding="utf-8") == workflow_md.render(None)


def test_workflow_path_is_the_doc_tree_file() -> None:
    assert workflow_md.WORKFLOW_PATH.relative_to(workflow_md.REPO_ROOT).as_posix() == (
        "csi-spl-doc/doc/md/AGENTS_WORKFLOW.md"
    )
