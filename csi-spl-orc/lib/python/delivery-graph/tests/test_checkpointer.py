"""The Postgres checkpointer on a real Postgres (SPL-9155).

DELIVERY_GRAPH_TEST_DSN names a throwaway server, as its superuser:
`make do-delivery-graph-test` and the wf 10 job start one with
src/bash/scripts/delivery-graph-test-pg.sh. Unset is an error, not a skip.
Each test gets its own database, with an owner and a runtime login shaped as
the hub's: the runtime login owns nothing.
"""

from __future__ import annotations

import os
import subprocess
import sys
import uuid
from collections.abc import Iterator
from pathlib import Path
from typing import Any, NamedTuple

import psycopg
import pytest
from langgraph.checkpoint.postgres import PostgresSaver
from psycopg import sql
from psycopg.conninfo import make_conninfo

from delivery_graph import checkpointer
from delivery_graph.checkpointer import CheckpointerError

MODULE_DIR = Path(__file__).resolve().parent.parent
RUNTIME = "graph_runtime"
OWNER = "graph_owner"


class Logins(NamedTuple):
    admin: str
    owner: str
    runtime: str


@pytest.fixture
def db() -> Iterator[Logins]:
    server = os.environ["DELIVERY_GRAPH_TEST_DSN"]
    name = f"lg_{uuid.uuid4().hex}"
    with psycopg.connect(server, autocommit=True) as admin:
        for role in (OWNER, RUNTIME):
            known = "SELECT 1 FROM pg_roles WHERE rolname = %s"
            if admin.execute(known, (role,)).fetchone() is None:
                admin.execute(sql.SQL("CREATE ROLE {} LOGIN").format(_id(role)))
        admin.execute(
            sql.SQL("CREATE DATABASE {} OWNER {}").format(_id(name), _id(OWNER))
        )
        yield Logins(
            make_conninfo(server, dbname=name),
            make_conninfo(server, dbname=name, user=OWNER),
            make_conninfo(server, dbname=name, user=RUNTIME),
        )
        admin.execute(sql.SQL("DROP DATABASE {} WITH (FORCE)").format(_id(name)))


def _id(name: str) -> sql.Identifier:
    return sql.Identifier(name)


def _rows(dsn: str, query: str) -> list[tuple[object, ...]]:
    with psycopg.connect(dsn, autocommit=True) as conn:
        return conn.execute(query.encode()).fetchall()


def test_setup_creates_the_tables_in_their_own_schema_and_runs_twice(
    db: Logins,
) -> None:
    assert checkpointer.setup(db.owner, RUNTIME) == checkpointer.SCHEMA_VERSION
    assert checkpointer.setup(db.owner, RUNTIME) == checkpointer.SCHEMA_VERSION
    tables = _rows(
        db.admin,
        "SELECT schemaname, tablename, tableowner FROM pg_tables"
        " WHERE schemaname NOT IN ('pg_catalog', 'information_schema') ORDER BY 2",
    )
    assert tables == [
        ("langgraph", "checkpoint_blobs", OWNER),
        ("langgraph", "checkpoint_migrations", OWNER),
        ("langgraph", "checkpoint_writes", OWNER),
        ("langgraph", "checkpoints", OWNER),
    ]


def test_the_runtime_login_writes_rows_and_nothing_else(db: Logins) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    checkpointer.check(db.runtime)
    assert _rows(db.admin, "SELECT count(*) FROM langgraph.checkpoints") == [(0,)]
    for refused in (
        "CREATE TABLE langgraph.x (a int)",
        "DROP TABLE langgraph.checkpoints",
        "TRUNCATE langgraph.checkpoints",
        "DELETE FROM langgraph.checkpoint_migrations",
    ):
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            _rows(db.runtime, refused)


def test_a_second_setup_at_the_same_time_is_refused(db: Logins) -> None:
    with psycopg.connect(db.owner, autocommit=True) as first:
        first.execute(
            "SELECT pg_advisory_lock(hashtext(%s))", (checkpointer._SETUP_LOCK,)
        )
        with pytest.raises(CheckpointerError, match="another setup is running"):
            checkpointer.setup(db.owner, RUNTIME)
    assert checkpointer.setup(db.owner, RUNTIME) == checkpointer.SCHEMA_VERSION


def test_open_refuses_a_schema_that_is_missing_empty_or_behind(db: Logins) -> None:
    def refused(version: int) -> None:
        with (
            pytest.raises(
                CheckpointerError, match=f"version {version}, .*LG_CMD=setup"
            ),
            checkpointer.opened(db.runtime),
        ):
            pass

    refused(-1)
    checkpointer.setup(db.owner, RUNTIME)
    last = checkpointer.SCHEMA_VERSION
    _rows(
        db.owner,
        f"DELETE FROM langgraph.checkpoint_migrations WHERE v = {last} RETURNING v",
    )
    refused(last - 1)
    _rows(db.owner, "DELETE FROM langgraph.checkpoint_migrations RETURNING v")
    refused(-1)


def test_check_fails_when_the_checkpoint_is_not_read_back(
    db: Logins, monkeypatch: pytest.MonkeyPatch
) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    monkeypatch.setattr(PostgresSaver, "get", lambda self, config: None)
    with pytest.raises(CheckpointerError, match="not read back"):
        checkpointer.check(db.runtime)


def _probe_rows(db: Logins) -> list[tuple[object, ...]]:
    return _rows(
        db.admin,
        "SELECT count(*) FROM langgraph.checkpoints WHERE thread_id LIKE 'check-%'",
    )


def test_check_deletes_its_probe_when_the_second_connection_fails(
    db: Logins, monkeypatch: pytest.MonkeyPatch
) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    real = checkpointer._connected
    opens: list[str] = []

    def second_refused(dsn: str) -> Any:
        opens.append(dsn)
        if len(opens) == 2:
            return real(make_conninfo(dsn, dbname=f"gone_{uuid.uuid4().hex}"))
        return real(dsn)

    monkeypatch.setattr(checkpointer, "_connected", second_refused)
    with pytest.raises(psycopg.OperationalError, match="does not exist"):
        checkpointer.check(db.runtime)
    assert len(opens) == 2
    assert _probe_rows(db) == [(0,)]


def test_check_deletes_its_probe_when_the_second_open_sees_another_version(
    db: Logins, monkeypatch: pytest.MonkeyPatch
) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    last = checkpointer.SCHEMA_VERSION
    put = PostgresSaver.put

    def put_then_downgrade(self: PostgresSaver, *args: Any) -> Any:
        written = put(self, *args)
        _rows(
            db.owner,
            f"DELETE FROM langgraph.checkpoint_migrations WHERE v = {last} RETURNING v",
        )
        return written

    monkeypatch.setattr(PostgresSaver, "put", put_then_downgrade)
    with pytest.raises(CheckpointerError, match=f"version {last - 1}, "):
        checkpointer.check(db.runtime)
    assert _probe_rows(db) == [(0,)]


def test_check_reports_the_read_error_not_a_failed_clean_up(
    db: Logins, monkeypatch: pytest.MonkeyPatch
) -> None:
    checkpointer.setup(db.owner, RUNTIME)

    def read_fails(self: PostgresSaver, config: Any) -> None:
        raise psycopg.OperationalError("the read failed")

    def delete_fails(self: PostgresSaver, thread: str) -> None:
        raise psycopg.OperationalError("the delete failed")

    monkeypatch.setattr(PostgresSaver, "get", read_fails)
    monkeypatch.setattr(PostgresSaver, "delete_thread", delete_fails)
    with pytest.raises(psycopg.OperationalError, match="the read failed"):
        checkpointer.check(db.runtime)


def test_check_fails_when_the_delete_fails_after_a_good_read(
    db: Logins, monkeypatch: pytest.MonkeyPatch
) -> None:
    checkpointer.setup(db.owner, RUNTIME)

    def delete_fails(self: PostgresSaver, thread: str) -> None:
        raise psycopg.OperationalError("the delete failed")

    monkeypatch.setattr(PostgresSaver, "delete_thread", delete_fails)
    with pytest.raises(CheckpointerError, match="not deleted: the delete"):
        checkpointer.check(db.runtime)
    assert _probe_rows(db) == [(1,)]


def test_command_line_results_and_exit_codes(
    db: Logins, capsys: pytest.CaptureFixture[str]
) -> None:
    assert checkpointer.main(["check"], db.runtime) == 1
    assert "FAIL CheckpointerError: schema langgraph" in capsys.readouterr().out
    assert checkpointer.main(["setup", RUNTIME], db.owner) == 0
    assert checkpointer.main(["check"], db.runtime) == 0
    out = capsys.readouterr().out.splitlines()
    assert [line[:19] for line in out] == ["OK schema langgraph"] * 2
    assert checkpointer.main([], db.runtime) == 2


def test_a_failure_never_prints_the_password(
    capsys: pytest.CaptureFixture[str],
) -> None:
    secret = "s3cretpw"
    refused = f"postgres://u:{secret}@127.0.0.1:1/x"
    assert checkpointer.main(["check"], refused) == 1
    # a DSN that does not parse: the parser may quote it, so none of it is shown
    assert checkpointer.main(["check"], f"postgres://u:{secret}@[h/x") == 1
    error = psycopg.OperationalError(f"no login with {secret}")
    assert checkpointer._redacted(error, refused) == "no login with ***"
    out = capsys.readouterr().out
    assert secret not in out and out.count("FAIL ") == 2


ORDER = ["validate_spec", "code_agent", "deterministic_gates"]
REVIEWS = ["logic_review", "security_contract_review"]
AFTER = ["generate_pr_brief", "merge_queue"]


def _worker(
    thread: str, log: Path, block_at: str, store: str, dsn: str
) -> subprocess.Popen[str]:
    args = [thread, str(log), block_at, store]
    process = subprocess.Popen(
        [sys.executable, "-m", "tests.checkpoint_worker", *args],
        cwd=MODULE_DIR,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
    )
    assert process.stdin is not None
    process.stdin.write(dsn)
    process.stdin.close()
    return process


def _kill_inside(process: subprocess.Popen[str], node: str) -> None:
    """SIGKILL the worker once it is inside the node: no cleanup runs."""
    assert process.stdout is not None
    assert process.stdout.readline() == f"reached {node}\n"
    process.kill()
    assert process.wait(timeout=30) == -9
    process.stdout.close()


def _finish(process: subprocess.Popen[str]) -> str:
    assert process.stdout is not None
    with process.stdout as out:
        text = out.read()
    assert process.wait(timeout=30) == 0
    return text.strip()


@pytest.mark.parametrize("node", [*ORDER[1:], "logic_review", *AFTER])
def test_a_killed_run_resumes_where_it_was_killed(
    db: Logins, tmp_path: Path, node: str
) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    log = tmp_path / "calls"
    _kill_inside(_worker("lane", log, node, "postgres", db.runtime), node)
    assert _finish(_worker("lane", log, "-", "postgres", db.runtime)) == "merged"
    calls = log.read_text().split()
    expected = {name: 1 for name in [*ORDER, *REVIEWS, *AFTER]} | {node: 2}
    if node == "logic_review":
        # the other reviewer ran beside the kill: its result was saved or not
        assert calls.count("security_contract_review") in (1, 2)
        expected["security_contract_review"] = calls.count("security_contract_review")
    assert {name: calls.count(name) for name in expected} == expected


def test_control_without_postgres_a_killed_run_starts_over(tmp_path: Path) -> None:
    log = tmp_path / "calls"
    _kill_inside(_worker("lane", log, "merge_queue", "memory", ""), "merge_queue")
    assert _finish(_worker("lane", log, "-", "memory", "")) == "merged"
    calls = log.read_text().split()
    assert all(calls.count(name) == 2 for name in [*ORDER, *REVIEWS, *AFTER])
