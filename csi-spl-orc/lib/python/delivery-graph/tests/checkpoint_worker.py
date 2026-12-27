"""A lane process for the kill-and-resume test: runs the delivery graph on the
Postgres checkpointer until it ends, or blocks inside one node to be killed.

  python -m tests.checkpoint_worker <thread> <call log> <block at|-> <postgres|memory>
      <the runtime login's DSN on stdin

It starts the thread when it has no checkpoint and resumes it when it has one,
approves at human_review, and prints the final status.
"""

from __future__ import annotations

import sys
import threading
from collections.abc import Callable
from contextlib import AbstractContextManager, nullcontext
from typing import Any

from langchain_core.runnables import RunnableConfig
from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.types import Command

from delivery_graph.checkpointer import DURABILITY, opened
from delivery_graph.graph import build_graph
from delivery_graph.runners import CodeResult, ReviewResult, Runners
from delivery_graph.state import DeliveryState, new_state


def logged_runners(log: str, block_at: str) -> Runners:
    def node(name: str, answer: Any) -> Callable[[DeliveryState], Any]:
        def run(state: DeliveryState) -> Any:
            with open(log, "a", encoding="utf-8") as file:
                file.write(f"{name}\n")
            if name == block_at:
                print(f"reached {name}", flush=True)
                threading.Event().wait()
            return answer

        return run

    return Runners(
        validate_spec=node("validate_spec", []),
        code_agent=node("code_agent", CodeResult("c-999-x", ["a/b.func.sh"], 40)),
        deterministic_gates=node("deterministic_gates", []),
        logic_review=node("logic_review", ReviewResult()),
        security_contract_review=node("security_contract_review", ReviewResult()),
        generate_pr_brief=node("generate_pr_brief", "brief"),
        merge_queue=node("merge_queue", None),
        escalate=node("escalate", None),
    )


def run(saver: BaseCheckpointSaver[Any], thread: str, runners: Runners) -> str:
    graph = build_graph(runners, checkpointer=saver)
    config: RunnableConfig = {"configurable": {"thread_id": thread}}
    begun = bool(graph.get_state(config).values)
    first = None if begun else new_state(thread, "csi-spl-doc/specs/211-delivery-graph")
    result = graph.invoke(first, config, durability=DURABILITY)
    if "__interrupt__" in result:
        approved: Command[Any] = Command(resume={"approved": True, "feedback": ""})
        result = graph.invoke(approved, config, durability=DURABILITY)
    return str(result["status"])


def main(thread: str, log: str, block_at: str, store: str) -> None:
    dsn = sys.stdin.read().strip()
    memory: AbstractContextManager[BaseCheckpointSaver[Any]]
    memory = nullcontext(InMemorySaver())
    with memory if store == "memory" else opened(dsn) as saver:
        print(run(saver, thread, logged_runners(log, block_at)), flush=True)


if __name__ == "__main__":
    main(*sys.argv[1:])
