#!/usr/bin/env python3
"""model-audit.py: the model calls each seat made since an epoch, from the
CLI's own session logs (spec 184 section 11, SPL-7759). Read-only.

  model-audit.py --vendor agy|claude --home <agent home> --since <epoch>
                 [--allowed id,id,...]

Prints one line per seat and model, "<seat> TAB <model> TAB <calls>", for a
model not in --allowed (every model when --allowed is empty). A seat is the
agent id its log's seed line names (/<id>/lifetime/); a log with none is
skipped. Only calls at or after --since count. Exit 0 always on a readable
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

SEAT_RX = re.compile(rb"/([acgmoqu]-[0-9]{3})/lifetime/")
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


def seat_of(path):
    try:
        with open(path, "rb") as fh:
            m = SEAT_RX.search(fh.read(65536))
    except OSError:
        return None
    return m.group(1).decode() if m else None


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
        seat = seat_of(path)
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
