"""The Postgres checkpointer of the delivery graph (SPL-9155, spec 157 section 4.16).

LangGraph's PostgresSaver, its tables in the schema SCHEMA of the hub's
Postgres, apart from the hub's own tables. Two logins use it:

  setup()  the schema OWNER creates the schema and the saver's tables and lets
           the runtime login read and write rows, nothing more
  opened() the RUNTIME login opens a saver; it refuses a schema that setup()
           has not brought to the version of the installed library

A run that must survive a kill passes durability=DURABILITY to invoke():
LangGraph's default writes a checkpoint while the next step already runs, so
a kill can lose it.

A DSN holds a password: the command line reads it from stdin, never from argv
or the environment, and prints no part of it.

  python -m delivery_graph.checkpointer setup <runtime role>  <owner DSN
  python -m delivery_graph.checkpointer check                 <runtime DSN
"""

from __future__ import annotations

import sys
import uuid
from collections.abc import Iterator, Sequence
from contextlib import contextmanager, suppress
from typing import Any, Literal

import psycopg
from langchain_core.runnables import RunnableConfig
from langgraph.checkpoint.base import empty_checkpoint
from langgraph.checkpoint.postgres import PostgresSaver
from psycopg import sql
from psycopg.rows import DictRow, dict_row

SCHEMA = "langgraph"
DURABILITY: Literal["sync"] = "sync"
CONNECT_TIMEOUT_S = 15
# the version setup() brings the tables to: the last of the library's migrations
SCHEMA_VERSION = len(PostgresSaver.MIGRATIONS) - 1
_SETUP_LOCK = "delivery_graph.checkpointer.setup"


class CheckpointerError(RuntimeError):
    """The checkpointer's schema is not usable; the text says what to run."""


@contextmanager
def _connected(dsn: str) -> Iterator[psycopg.Connection[DictRow]]:
    """A connection as PostgresSaver needs it, that sees SCHEMA only: a missing
    schema is an error, never a table in `public`."""
    with psycopg.connect(
        dsn,
        autocommit=True,
        prepare_threshold=0,
        row_factory=dict_row,
        connect_timeout=CONNECT_TIMEOUT_S,
        options=f"-c search_path={SCHEMA}",
    ) as conn:
        yield conn


def _version(conn: psycopg.Connection[DictRow]) -> int:
    """The version of the tables, -1 when there are none."""
    found = conn.execute("SELECT to_regclass('checkpoint_migrations') AS t").fetchone()
    if found is None or found["t"] is None:
        return -1
    row = conn.execute("SELECT max(v) AS v FROM checkpoint_migrations").fetchone()
    return -1 if row is None or row["v"] is None else int(row["v"])


def setup(owner_dsn: str, runtime_role: str) -> int:
    """Create or upgrade the tables as the owner; the version they are at.

    Safe to run again. A second setup at the same time is refused: the library
    reads its version, then writes, with no lock of its own.
    """
    schema, role = sql.Identifier(SCHEMA), sql.Identifier(runtime_role)
    with _connected(owner_dsn) as conn:
        lock = conn.execute(
            "SELECT pg_try_advisory_lock(hashtext(%s)) AS got", (_SETUP_LOCK,)
        ).fetchone()
        if lock is None or not lock["got"]:
            raise CheckpointerError("another setup is running: try again when it ended")
        conn.execute(sql.SQL("CREATE SCHEMA IF NOT EXISTS {}").format(schema))
        PostgresSaver(conn).setup()
        for grant in (
            "GRANT USAGE ON SCHEMA {schema} TO {role}",
            "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA {schema}"
            " TO {role}",
            "REVOKE INSERT, UPDATE, DELETE ON {schema}.checkpoint_migrations"
            " FROM {role}",
        ):
            conn.execute(sql.SQL(grant).format(schema=schema, role=role))
        return _version(conn)


@contextmanager
def opened(dsn: str) -> Iterator[PostgresSaver]:
    """A PostgresSaver on SCHEMA, for build_graph(checkpointer=...)."""
    with _connected(dsn) as conn:
        version = _version(conn)
        if version != SCHEMA_VERSION:
            raise CheckpointerError(
                f"schema {SCHEMA} is at version {version}, the library needs"
                f" {SCHEMA_VERSION}: run do_spl_langgraph_checkpointer LG_CMD=setup"
            )
        yield PostgresSaver(conn)


def check(dsn: str) -> None:
    """Write one checkpoint, read it back on a second connection, delete it.

    The probe is deleted on the first connection whether the read worked or
    not; only a database that can no longer be reached keeps it.
    """
    thread = f"check-{uuid.uuid4()}"
    config: RunnableConfig = {"configurable": {"thread_id": thread}}
    checkpoint = empty_checkpoint()
    namespaced: RunnableConfig = {
        "configurable": {"thread_id": thread, "checkpoint_ns": ""}
    }
    with opened(dsn) as writer:
        writer.put(namespaced, checkpoint, {"source": "input", "step": -1}, {})
        # the first connection stays open until the read is done, so the probe
        # is deleted also when the second open fails; the read's error is the
        # one reported, never one of this clean-up
        try:
            with opened(dsn) as reader:
                read = reader.get(config)
        except BaseException:
            with suppress(psycopg.Error):
                writer.delete_thread(thread)
            raise
        try:
            writer.delete_thread(thread)
        except psycopg.Error as error:
            raise CheckpointerError(
                f"a checkpoint was read back but not deleted: {error}"
            ) from error
    if read is None or read["id"] != checkpoint["id"]:
        raise CheckpointerError("a checkpoint written was not read back")


def main(argv: Sequence[str], dsn: str) -> int:
    """One result line on stdout; a failure names no part of the DSN."""
    try:
        match list(argv):
            case ["setup", role]:
                print(f"OK schema {SCHEMA} at version {setup(dsn, role)}")
            case ["check"]:
                check(dsn)
                print(f"OK schema {SCHEMA}: a checkpoint was written, read, deleted")
            case _:
                print("usage: checkpointer setup <runtime role> | check; DSN on stdin")
                return 2
    except (CheckpointerError, psycopg.Error) as error:
        print(f"FAIL {type(error).__name__}: {_redacted(error, dsn)}")
        return 1
    return 0


def _redacted(error: Exception, dsn: str) -> str:
    """The error's text without the password; a DSN that does not parse hides it all."""
    try:
        password: Any = psycopg.conninfo.conninfo_to_dict(dsn).get("password")
    except psycopg.Error:
        return "the DSN on stdin does not parse"
    text = str(error)
    return text.replace(str(password), "***") if password else text


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main(sys.argv[1:], sys.stdin.read().strip()))
