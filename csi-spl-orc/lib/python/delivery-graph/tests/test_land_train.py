"""The land train's graph (SPL-9156): its flow on a played host, then real
processes on a real Postgres that are killed, resumed and doubled.

DELIVERY_GRAPH_TEST_DSN: as test_checkpointer.py. The same train on real git,
with the host side of do_spl_land_train, is test_land_train_e2e.py.
"""

from __future__ import annotations

import io
import subprocess
import sys
from collections.abc import Iterator
from dataclasses import dataclass, field

import psycopg
import pytest
from langgraph.checkpoint.memory import InMemorySaver
from psycopg.conninfo import make_conninfo

from delivery_graph import checkpointer, land_train
from tests.test_checkpointer import MODULE_DIR, RUNTIME, Logins, db

__all__ = ["db"]


@dataclass
class PlayedHost:
    """A box with a queue: gates are red when the stack holds a red entry."""

    queue: list[str]
    red: set[str] = field(default_factory=set)
    pushes: list[str] = field(default_factory=lambda: ["landed"])
    gone: int = 0
    calls: list[str] = field(default_factory=list)

    def __call__(self, step: str, *args: str) -> list[str]:
        self.calls.append(" ".join([step, *args]))
        answer: list[str] = getattr(self, step)(*args)
        return answer

    def names(self, step: str) -> list[str]:
        return [call for call in self.calls if call.split()[0] == step]

    def take(self) -> list[str]:
        return [f"{seq} lane sha-{seq} go" for seq in self.queue]

    def stack(self, *entries: str) -> list[str]:
        rows, top = ["master"], "top"
        for entry in entries:
            top += "-" + entry.split()[0]
            rows.append(f"{entry} {top} tree{top[3:]}")
        return rows

    def gate(self, top: str) -> list[str]:
        if self.gone:
            self.gone -= 1
            return ["gone"]
        return ["fail" if self.red & set(top.split("-")) else "pass"]

    def sendback(self, entry: str, before: str, top: str) -> list[str]:
        self.queue.remove(entry.split()[0])
        return ["ok"]

    def push(self, tree: str, base: str, *riders: str) -> list[str]:
        return [self.pushes.pop(0)]

    def release(self, top: str, *numbers: str) -> list[str]:
        self.queue = [seq for seq in self.queue if seq not in numbers]
        return ["ok"]


def play(host: land_train.Host, tries: int = 3) -> str:
    return land_train.run(host, InMemorySaver(), "run", tries)


def test_a_green_train_is_gated_once_pushed_and_released() -> None:
    host = PlayedHost(["1", "2"])
    assert play(host) == "landed"
    assert host.calls == [
        "take",
        "stack 1 lane sha-1 go 2 lane sha-2 go",
        "gate top-1-2",
        "push tree-1-2 master 1 lane sha-1 go top-1 2 lane sha-2 go top-1-2",
        "release top-1-2 1 2",
    ]


@pytest.mark.parametrize("culprit", ["1", "2", "3", "4", "5"])
def test_a_red_train_bisects_and_the_rest_is_gated_before_its_push(
    culprit: str,
) -> None:
    host = PlayedHost(["1", "2", "3", "4", "5"], red={culprit})
    assert play(host) == "landed"
    rest = [seq for seq in "12345" if seq != culprit]
    stacked = ["master", *(f"top-{'-'.join('12345'[:n])}" for n in range(1, 6))]
    at = int(culprit)
    assert host.names("sendback") == [
        f"sendback {culprit} lane sha-{culprit} go {stacked[at - 1]} {stacked[at]}"
    ]
    gates = host.names("gate")
    assert gates[-1] == f"gate top-{'-'.join(rest)}"
    # the whole stack, at most log2 5 halves, the rest
    assert len(gates) == len(set(gates)) <= 1 + 3 + 1
    assert host.names("push")[0].startswith(f"push tree-{'-'.join(rest)} master ")


def test_a_red_train_of_one_sends_it_back_and_ends() -> None:
    host = PlayedHost(["1"], red={"1"})
    assert play(host) == "empty"
    assert host.names("push") == [] and len(host.names("sendback")) == 1


def test_a_tree_already_gated_in_this_try_is_not_gated_again() -> None:
    # entry 1 is red: without it the stack is the tree the bisect passed
    host = PlayedHost(["2", "1"], red={"1"})
    assert play(host) == "landed"
    assert host.names("gate") == ["gate top-2-1", "gate top-2"]
    assert host.names("push") == ["push tree-2 master 2 lane sha-2 go top-2"]


def test_a_moved_master_takes_the_queue_again_until_the_tries_end() -> None:
    host = PlayedHost(["1"], pushes=["moved", "landed"])
    assert play(host) == "landed"
    assert len(host.names("take")) == len(host.names("gate")) == 2
    host = PlayedHost(["1"], pushes=["moved", "moved", "landed"])
    assert play(host, tries=2) == "moved"
    assert host.queue == ["1"] and len(host.names("push")) == 2


def test_a_stack_that_is_gone_is_built_again_never_judged_red() -> None:
    host = PlayedHost(["1"], gone=1)
    assert play(host) == "landed"
    assert host.names("sendback") == [] and len(host.names("take")) == 2
    assert play(PlayedHost(["1"], gone=2), tries=2) == "moved"


def test_a_refused_push_releases_nothing() -> None:
    host = PlayedHost(["1"], pushes=["refused"])
    assert play(host) == "refused"
    assert host.names("release") == []


def test_an_answer_that_is_none_stops_the_run() -> None:
    host = PlayedHost(["1"], pushes=["perhaps"])
    with pytest.raises(land_train.HostError, match="perhaps"):
        play(host)


def test_usage(capsys: pytest.CaptureFixture[str]) -> None:
    for argv in ([], ["run"], ["run", "three"]):
        assert land_train.main(argv, io.StringIO(), io.StringIO()) == 2
    assert "usage" in capsys.readouterr().err


ANSWERS = {
    "take": "1 lane sha-1 go\n2 lane sha-2 go\n",
    "stack": "master\n1 lane sha-1 go t1 tree1\n2 lane sha-2 go t2 tree2\n",
    "gate": "pass\n",
    "push": "landed\n",
    "release": "ok\n",
}


def test_main_ends_done_or_says_why_it_stopped(
    db: Logins, capsys: pytest.CaptureFixture[str]
) -> None:
    secret = "s3cretpw"
    dsn = make_conninfo(db.runtime, password=secret)
    assert land_train.main(["r", "3"], io.StringIO(dsn + "\n"), io.StringIO()) == 1
    checkpointer.setup(db.owner, RUNTIME)
    steps = ["take", "stack", "gate", "push", "release"]
    whole = dsn + "\n" + "".join(ANSWERS[step] + "END\n" for step in steps)
    cut = whole[: whole.index("pass\n") + 2]
    assert land_train.main(["r", "3"], io.StringIO(cut), io.StringIO()) == 1
    err = capsys.readouterr().err
    assert "the host did not finish the step gate" in err and secret not in err
    rest = dsn + "\n" + whole[whole.index("pass\n") :]
    out = io.StringIO()
    assert land_train.main(["r", "3"], io.StringIO(rest), out) == 0
    said = [line.split()[:2] for line in out.getvalue().splitlines()]
    assert said == [["STEP", s] for s in steps[2:]] + [["DONE", "landed"]]
    # killed after its last checkpoint, before the box heard: it only says so
    out = io.StringIO()
    assert land_train.main(["r", "3"], io.StringIO(dsn + "\n"), out) == 0
    assert out.getvalue() == "DONE landed\n"


class Train:
    """A real process of the module; the test is its host."""

    def __init__(self, dsn: str, run_id: str = "run") -> None:
        self.process = subprocess.Popen(
            [sys.executable, "-m", "delivery_graph.land_train", run_id, "3"],
            cwd=MODULE_DIR,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.write(dsn + "\n")

    def write(self, text: str) -> None:
        assert self.process.stdin is not None
        self.process.stdin.write(text)
        self.process.stdin.flush()

    def read(self) -> str:
        assert self.process.stdout is not None
        return " ".join(self.process.stdout.readline().split()[:2])

    def serve(self, until: str = "") -> list[str]:
        """Answer each step until the run ends or asks for the step `until`."""
        asked: list[str] = []
        while (line := self.read()).startswith("STEP "):
            asked.append(line[5:])
            if line[5:] == until:
                return asked
            self.write(ANSWERS[line[5:]] + "END\n")
        return [*asked, line]

    def end(self) -> int:
        self.process.communicate(timeout=30)
        return self.process.returncode


@pytest.fixture
def ready(db: Logins) -> Iterator[Logins]:
    checkpointer.setup(db.owner, RUNTIME)
    yield db


ALL = ["take", "stack", "gate", "push", "release"]


@pytest.mark.parametrize("step", ALL)
def test_a_killed_run_asks_again_for_the_step_it_was_killed_in(
    ready: Logins, step: str
) -> None:
    first = Train(ready.runtime)
    assert first.serve(until=step) == ALL[: ALL.index(step) + 1]
    first.process.kill()
    assert first.end() == -9
    second = Train(ready.runtime)
    assert second.serve() == [*ALL[ALL.index(step) :], "DONE landed"]
    assert second.end() == 0


def test_a_host_that_dies_ends_the_process_and_its_lock(ready: Logins) -> None:
    first = Train(ready.runtime)
    first.serve(until="gate")
    assert first.end() == 1  # its stdin is closed, nothing kills it
    second = Train(ready.runtime)
    assert second.serve() == ["gate", "push", "release", "DONE landed"]
    assert second.end() == 0


def test_two_processes_on_one_run_the_step_runs_once(ready: Logins) -> None:
    first = Train(ready.runtime)
    asked = first.serve(until="gate")
    second = Train(ready.runtime)
    assert second.serve() == ["LOCKED"]
    assert second.end() == 3
    # another run is another lock
    other = Train(ready.runtime, "other")
    assert other.serve()[-1] == "DONE landed" and other.end() == 0
    first.write(ANSWERS["gate"] + "END\n")
    assert [*asked, *first.serve()] == [*ALL, "DONE landed"]
    assert first.end() == 0


def test_a_run_that_is_held_is_left_alone(ready: Logins) -> None:
    with checkpointer.opened(ready.runtime) as holder:
        assert land_train.locked(holder, "r")
        out = io.StringIO()
        dsn = io.StringIO(ready.runtime + "\n")
        assert land_train.main(["r", "3"], dsn, out) == 3
        assert out.getvalue() == "LOCKED\n"


def test_a_process_that_lost_its_lock_does_not_reach_the_push(ready: Logins) -> None:
    first = Train(ready.runtime)
    first.serve(until="gate")
    with psycopg.connect(ready.admin, autocommit=True) as admin:
        ended = admin.execute(
            "SELECT count(pg_terminate_backend(pid)) FROM pg_locks"
            " WHERE locktype = 'advisory' AND database ="
            " (SELECT oid FROM pg_database WHERE datname = current_database())"
        ).fetchone()
    assert ended == (1,)
    second = Train(ready.runtime)
    assert second.serve(until="gate") == ["gate"]
    first.write(ANSWERS["gate"] + "END\n")
    assert first.serve() == [""]
    assert first.end() == 1
    second.write(ANSWERS["gate"] + "END\n")
    assert second.serve() == ["push", "release", "DONE landed"]
    assert second.end() == 0
