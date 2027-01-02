#!/usr/bin/env python3
"""model-audit.py: the model calls each seat made since an epoch, from the
CLI's own session logs (spec 184 section 11, SPL-7759). Read-only.

  model-audit.py --vendor agy|claude --home <agent home> --since <epoch>
                 [--allowed id,id,...]

Prints one line per seat and model, "<seat> TAB <model> TAB <calls>", for a
model not in --allowed (every model when --allowed is empty). A seat is the
agent id the log's FIRST user input names, never one from a file the session
read (SPL-8303): the id of its "Read and follow your seed|restore note:
.../<id>/lifetime/..." line, or of the "Read .../<id>.md, then continue the
task" it starts with (a lane restart), else the only /<id>/lifetime/ id in it.
A garbage collector pass is gc@<box>. Any other log is skipped. Only calls at or after --since count. Exit 0 always on a readable
home; 2 on a bad argument.

Logs (agy 1.5.29, claude 2.1.3xx, 2026-12-11): agy
<home>/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl
(steps with "source":"MODEL", "model", "created_at"); claude
<home>/.claude/projects/*/*.jsonl ("type":"assistant", .message.model,
"timestamp"). A claude alias in --allowed (no dash) allows every id that
holds it.
"""

import argparse
import collections
import datetime
import glob
import json
import os
import re
import sys

SEAT_RX = re.compile(r"/([acgmoqu]-[0-9]{3})/lifetime/")
SEED_RX = re.compile(
    r"Read and follow your (?:seed|restore note): \S*/([acgmoqu]-[0-9]{3})/lifetime/"
)
# A lane restart's (spl_lane_restart_seed): the input STARTS with it, the rule
# of _mg_seeded in lib/model-guard.inc.sh (SPL-10389). Both are tested on
# tests/fixtures/model-guard/first-inputs.inc.sh. The path may hold a blank,
# never a line break, nor run past the end of the first seed on the line.
RESTART_RX = re.compile(
    r"(?:<USER_REQUEST>\s*)?Read (?:(?!\.md, then continue)[^\n])*/([acgmoqu]-[0-9]{3})\.md, then continue the task"
)
# The prompt of gc-session.sh; a box with no tag writes "this box" there.
GC_RX = re.compile(
    r"\s*(?:<USER_REQUEST>\s*)?You are the GC \(garbage collector\) agent of box ([^,\n]+),"
)
GLOBS = {
    "agy": ".gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl",
    "claude": ".claude/projects/*/*.jsonl",
}


def call_of(vendor, row):
    """(model, time) of a model call row, else None."""
    if vendor == "agy":
        if (
            row.get("source") == "MODEL"
            and isinstance(row.get("model"), str)
            and row["model"]
        ):
            return row["model"], row.get("created_at") or ""
        return None
    msg = row.get("message") if isinstance(row.get("message"), dict) else {}
    model = msg.get("model")
    if (
        row.get("type") == "assistant"
        and isinstance(model, str)
        and model
        and model != "<synthetic>"
    ):
        return model, row.get("timestamp") or ""
    return None


def allowed_model(vendor, model, allowed):
    if not allowed or model in allowed:
        return True
    return vendor == "claude" and any("-" not in a and a in model for a in allowed)


def first_input(vendor, path):
    """The text of the log's first user input, "" when it has none."""
    with open(path, "rb") as fh:
        for raw in fh:
            try:
                row = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(row, dict):
                continue
            if vendor == "agy" and row.get("type") == "USER_INPUT":
                text = row.get("content")
            elif vendor == "claude" and row.get("type") == "user":
                msg = row.get("message")
                text = msg.get("content") if isinstance(msg, dict) else ""
            else:
                continue
            if isinstance(text, list):  # typed text only, never a tool's result
                text = "\n".join(
                    str(b.get("text") or "")
                    for b in text
                    if isinstance(b, dict) and b.get("type") == "text"
                )
            return text if isinstance(text, str) else ""
    return ""


def seat_of(vendor, path):
    try:
        text = first_input(vendor, path)
    except OSError:
        return None
    gc = GC_RX.match(text)
    if gc:
        return "gc@" + ("box" if gc.group(1) == "this box" else gc.group(1))
    seed = RESTART_RX.match(text) or SEED_RX.search(text)
    ids = {seed.group(1)} if seed else set(SEAT_RX.findall(text))
    return ids.pop() if len(ids) == 1 else None


def count(vendor, home, since, allowed):
    since_iso = datetime.datetime.fromtimestamp(since, datetime.timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%S"
    )
    out = collections.Counter()
    for path in glob.glob(os.path.join(home, GLOBS[vendor])):
        try:
            if os.path.getmtime(path) < since:
                continue
        except OSError:
            continue
        seat = seat_of(vendor, path)
        if not seat:
            continue
        with open(path, "rb") as fh:
            for raw in fh:
                try:
                    row = json.loads(raw)
                except ValueError:
                    continue
                call = call_of(vendor, row) if isinstance(row, dict) else None
                if (
                    call
                    and call[1] >= since_iso
                    and not allowed_model(vendor, call[0], allowed)
                ):
                    out[(seat, call[0])] += 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vendor", required=True, choices=sorted(GLOBS))
    ap.add_argument("--home", required=True)
    ap.add_argument("--since", required=True, type=int)
    ap.add_argument("--allowed", default="")
    a = ap.parse_args()
    allowed = {x for x in a.allowed.split(",") if x}
    for (seat, model), n in sorted(count(a.vendor, a.home, a.since, allowed).items()):
        print(f"{seat}\t{model}\t{n}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
