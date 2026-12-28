"""The land train as a LangGraph graph (SPL-9156, spec 157 section 4.17).

take -> rebase -> gate -> push -> release, with send_back on a red gate. Each
gate run is one step, so a bisect of a red train is several steps, and a run
that is killed goes on from its last finished one.

The graph holds the flow and the checkpoints only. The work (git, the gate, the
spool) needs the box, so the host does it: do_spl_land_train starts this module
in the delivery-graph container and talks to it on stdin and stdout.

  python -m delivery_graph.land_train <run id> <tries>

  in    the first line is the checkpointer's DSN
  out   STEP <name> <args>      in   the answer's lines, then END
  out   DONE <outcome>          landed, empty, refused or moved; the run is over
  out   LOCKED                  another process holds this run: no step ran

A host that cannot do a step closes stdin: the step has no checkpoint, and the
next process with the same run id asks for it again.

One process per run id: a session advisory lock in Postgres, on the connection
that also writes the checkpoints. It ends with its process, however that ends,
and a process that lost it cannot finish another step.
"""

from __future__ import annotations

import sys
from collections.abc import Callable, Sequence
from typing import Any, TextIO, TypedDict, cast

import psycopg
from langchain_core.runnables import RunnableConfig
from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.postgres import PostgresSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from psycopg.rows import DictRow

from delivery_graph.checkpointer import (
    DURABILITY,
    CheckpointerError,
    _redacted,
    opened,
)

LOCK_PREFIX = "delivery_graph.land_train:"
# more steps than a train can take: LangGraph's default of 25 is one bisect
RECURSION_LIMIT = 1000

Host = Callable[..., list[str]]
Update = dict[str, Any]


class HostError(RuntimeError):
    """The host went away, or gave an answer that is none."""


class TrainState(TypedDict):
    """Numbers, shas and lane ids only: no text of a workspace, a commit or a log."""

    entries: list[str]  # `<seq> <lane> <sha> <go>`, in the train's order
    base: str  # the master the stack stands on
    riders: list[str]  # `<seq> <lane> <sha> <go> <rebased top> <its tree>`
    gated: dict[str, bool]  # tree -> its gate was green
    low: int  # the highest prefix known green (0 = master)
    high: int  # the lowest prefix known red (riders + 1 = none yet)
    tries: int
    max_tries: int
    outcome: str


def new_state(max_tries: int) -> TrainState:
    return TrainState(
        entries=[],
        base="",
        riders=[],
        gated={},
        low=0,
        high=0,
        tries=0,
        max_tries=max_tries,
        outcome="",
    )


def _one_of(answer: list[str], *known: str) -> str:
    if len(answer) != 1 or answer[0] not in known:
        raise HostError(f"expected one of {', '.join(known)}, got {answer}")
    return answer[0]


def _probe(state: TrainState) -> int:
    """The prefix to gate next: the whole stack first, then by halves."""
    count = len(state["riders"])
    if state["high"] > count:
        return count
    return (state["low"] + state["high"]) // 2


def _top(state: TrainState, prefix: int) -> str:
    return state["riders"][prefix - 1].split()[4] if prefix else state["base"]


def _tree(state: TrainState, prefix: int) -> str:
    return state["riders"][prefix - 1].split()[5]


def _nodes(host: Host) -> dict[str, Callable[[TrainState], Update]]:
    def take(state: TrainState) -> Update:
        return {
            "entries": host("take"),
            "gated": {},
            "tries": state["tries"] + 1,
            "outcome": "",
        }

    def rebase(state: TrainState) -> Update:
        base, *riders = host("stack", *state["entries"])
        return {
            "base": base,
            "riders": riders,
            "low": 0,
            "high": len(riders) + 1,
            "outcome": "" if riders else "empty",
        }

    def gate(state: TrainState) -> Update:
        probe = _probe(state)
        tree = _tree(state, probe)
        green = state["gated"].get(tree)
        if green is None:
            verdict = _one_of(host("gate", _top(state, probe)), "pass", "fail", "gone")
            if verdict == "gone":
                return {"outcome": "moved"}
            green = verdict == "pass"
        return {
            "gated": state["gated"] | {tree: green},
            "low" if green else "high": probe,
        }

    def send_back(state: TrainState) -> Update:
        culprit = state["high"]
        entry = " ".join(state["riders"][culprit - 1].split()[:4])
        before = _top(state, culprit - 1)
        _one_of(host("sendback", entry, before, _top(state, culprit)), "ok")
        riding = [" ".join(rider.split()[:4]) for rider in state["riders"]]
        return {"entries": [other for other in riding if other != entry]}

    def push(state: TrainState) -> Update:
        tree = _tree(state, len(state["riders"]))
        riders = [" ".join(rider.split()[:5]) for rider in state["riders"]]
        answer = host("push", tree, state["base"], *riders)
        return {"outcome": _one_of(answer, "landed", "moved", "refused")}

    def release(state: TrainState) -> Update:
        numbers = [rider.split()[0] for rider in state["riders"]]
        _one_of(host("release", _top(state, len(numbers)), *numbers), "ok")
        return {}

    nodes = (take, rebase, gate, send_back, push, release)
    return {node.__name__: node for node in nodes}


def _again(state: TrainState) -> str:
    """After a moved master: the whole train again, or the end of its tries."""
    return "take" if state["tries"] < state["max_tries"] else END


def _after_gate(state: TrainState) -> str:
    if state["outcome"]:
        return _again(state)
    if state["high"] - state["low"] > 1:
        return "gate"
    return "push" if state["low"] == len(state["riders"]) else "send_back"


def _after_push(state: TrainState) -> str:
    if state["outcome"] == "moved":
        return _again(state)
    return "release" if state["outcome"] == "landed" else END


def build_train(
    host: Host, checkpointer: BaseCheckpointSaver[Any]
) -> CompiledStateGraph[Any, Any, Any, Any]:
    builder: StateGraph[TrainState, None, TrainState, TrainState]
    builder = StateGraph(TrainState)
    for name, node in _nodes(host).items():
        builder.add_node(name, cast(Any, node))
    builder.add_edge(START, "take")
    builder.add_edge("take", "rebase")
    builder.add_conditional_edges(
        "rebase", lambda state: END if state["outcome"] else "gate", ["gate", END]
    )
    builder.add_conditional_edges(
        "gate", _after_gate, ["gate", "push", "send_back", "take", END]
    )
    builder.add_edge("send_back", "rebase")
    builder.add_conditional_edges("push", _after_push, ["release", "take", END])
    builder.add_edge("release", END)
    return builder.compile(checkpointer=checkpointer)


def run(
    host: Host, saver: BaseCheckpointSaver[Any], run_id: str, max_tries: int
) -> str:
    """Start the run, or go on after its last finished step; its outcome."""
    graph = build_train(host, saver)
    config: RunnableConfig = {
        "configurable": {"thread_id": run_id},
        "recursion_limit": RECURSION_LIMIT,
    }
    begun = bool(graph.get_state(config).values)
    first = None if begun else new_state(max_tries)
    graph.invoke(first, config, durability=DURABILITY)
    return str(graph.get_state(config).values["outcome"])


def locked(saver: PostgresSaver, run_id: str) -> bool:
    """Take the run's lock for as long as the saver's connection lives.

    The keepalives let the server notice a box that went away without a word.
    """
    conn = cast("psycopg.Connection[DictRow]", saver.conn)
    for setting in ("idle = 60", "interval = 10", "count = 3"):
        conn.execute(cast(Any, f"SET tcp_keepalives_{setting}"))
    row = conn.execute(
        "SELECT pg_try_advisory_lock(hashtextextended(%s, 0)) AS got",
        (LOCK_PREFIX + run_id,),
    ).fetchone()
    return row is not None and bool(row["got"])


def pipe_host(source: TextIO, sink: TextIO) -> Host:
    """The host at the other end of stdin and stdout."""

    def ask(step: str, *args: str) -> list[str]:
        print("STEP", step, *args, file=sink, flush=True)
        answer: list[str] = []
        while (line := source.readline()) != "END\n":
            if not line.endswith("\n"):
                raise HostError(f"the host did not finish the step {step}")
            answer.append(line.rstrip("\n"))
        return answer

    return ask


def main(argv: Sequence[str], source: TextIO, sink: TextIO) -> int:
    """0 the run is over, 1 it stopped and can go on, 2 usage, 3 locked."""
    if len(argv) != 2 or not argv[1].isdecimal():
        print("usage: land_train <run id> <tries>; DSN on stdin", file=sys.stderr)
        return 2
    dsn = source.readline().strip()
    try:
        with opened(dsn) as saver:
            if not locked(saver, argv[0]):
                print("LOCKED", file=sink, flush=True)
                return 3
            outcome = run(pipe_host(source, sink), saver, argv[0], int(argv[1]))
            print("DONE", outcome, file=sink, flush=True)
    except (CheckpointerError, HostError, OSError, psycopg.Error) as error:
        text = _redacted(error, dsn)
        print(f"FAIL {type(error).__name__}: {text}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main(sys.argv[1:], sys.stdin, sys.stdout))
