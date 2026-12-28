"""The land train whole (SPL-9156): do_spl_land_train on a temp git origin, the
real graph, a real Postgres. The cases are in the script."""

from __future__ import annotations

import os
import subprocess
import sys

from delivery_graph import checkpointer
from tests.test_checkpointer import MODULE_DIR, RUNTIME, Logins, db

__all__ = ["db"]

SCRIPT = MODULE_DIR.parents[2] / "src/bash/tests/land-train-graph-e2e.sh"


def test_a_train_killed_in_a_gate_resumes_and_a_doubled_one_leaves(db: Logins) -> None:
    checkpointer.setup(db.owner, RUNTIME)
    env = os.environ | {
        "PYTHONPATH": str(MODULE_DIR),
        "LAND_TRAIN_GRAPH_CMD": f"{sys.executable} -m delivery_graph.land_train",
        "LAND_TRAIN_GRAPH_DSN": db.runtime,
    }
    ran = subprocess.run(
        ["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=300
    )
    assert ran.returncode == 0, ran.stdout + ran.stderr
    assert ran.stdout.count("PASS: ") == 12, ran.stdout
