#!/usr/bin/env python3
"""blocked-tick.py - the open BLOCKED reports and who should clear each (spec 157 4.20, SPL-9994).

Reads the orchestrator seat's messages and the lane map (JSON on stdin). argv: dir of
the seat, this box, the dispatch holder, now (epoch), the hours, the max hours. Prints
one line per open report, the oldest first.
"""

import datetime as dt
import glob
import json
import re
import sys

BLOCK = re.compile(
    r"BLOCKED BY[*\s:]+(.+?)[*\s]+IN\b[*\s]+(.+?)(?:[,*\s]+BECAUSE\b[*\s]+(.+))?$", re.S
)
NOT_YET = re.compile(
    r"\b(not|until|once|when|if|unless)\b[^.;\n]*", re.I
)  # "until it is cleared" clears nothing
CLEAR = re.compile(
    r"\b(unblocked|no longer blocked|(is|now) (resolved|cleared|gone)|block(er)? (resolved|cleared))\b",
    re.I,
)
CLEAR_ANY = re.compile(
    r"[*_\s]*(RESOLVED|UNBLOCKED|ACCEPTED)\b"
)  # from anybody: the body's first word
HUMAN = re.compile(r"\bHUM-\d+|\bowner(?!s? of\b)", re.I)


def epoch(ts):
    return dt.datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()


def messages(seat):
    seen, bad = {}, 0
    for path in glob.glob(f"{seat}/inbox/*.json") + glob.glob(f"{seat}/archive/*.json"):
        try:
            with open(path, encoding="utf-8") as f:
                m = json.load(f)
            seen[m["msg_id"]] = dict(
                m,
                at=epoch(m["ts"]),
                body=m.get("body") or "",
                task=m.get("task_id") or "",
            )
        except FileNotFoundError:
            continue  # acked meanwhile: moved to the archive
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            bad += 1
    if bad:
        print(
            f"WARN blocked-tick: {bad} message file(s) not readable, left out",
            file=sys.stderr,
        )
    return sorted(seen.values(), key=lambda m: m["at"])


def report(m):
    """(X, the line) of a blocked report, else None. A broadcast reached every box already."""
    at_start = re.match(r"[\W_]*BLOCKED BY\b", m["body"])
    if m.get("to") == "ALL-0" or not (at_start or m.get("kind") == "blocker"):
        return None
    hit = BLOCK.search(m["body"])
    x = hit[1] if hit else m["body"].strip().split("\n")[0]
    line = " ".join((m["body"][hit.start() :] if hit else x).split())
    return None if x.startswith("<") else (" ".join(x.split())[:200], line[:400])


def open_reports(msgs):
    """Per reporter, task and X: the first and last report since it was last cleared."""
    out = {}
    for m in msgs:
        rep = report(m)
        if rep:
            key = (
                f"{m['from']}|{m['task']}|{re.sub(r'[0-9]+', '#', rep[0]).lower()[:80]}"
            )
            row = out.setdefault(
                key,
                {"from": m["from"], "task": m["task"], "x": rep[0], "since": m["at"]},
            )
            row.update(line=rep[1], last=m["at"])
            continue
        done = m.get("kind") == "result" or CLEAR.search(NOT_YET.sub("", m["body"]))
        for key in [k for k, r in out.items() if r["task"] == m["task"]]:
            if CLEAR_ANY.match(m["body"]) or (done and out[key]["from"] == m["from"]):
                del out[key]
    return out


def owner(row, live, box, holder):
    """(who should clear it, why)."""
    me = row["from"] if "@" in row["from"] else f"{row['from']}@{box}"
    if me not in live:
        return holder, f"{me} has ended: queue its work again or end its issue"
    if HUMAN.search(row["x"]):
        return holder, "it waits for a human: put it in the next question to them"
    for agent, at in re.findall(r"\b([acgmoqu]-\d{3})\b(?:@([a-z0-9-]+))?", row["x"]):
        who = f"{agent}@{at or me.split('@')[1]}"
        if who in live and who != me:
            return who, "the report names it"
    for key in re.findall(r"\b[A-Z]{2,}-\d+\b", row["x"]):
        for who, issue in live.items():
            if issue == key and who != me:
                return who, f"it holds {key}"
    return holder, "no live owner found: name one"


def main():
    seat, box, holder = sys.argv[1:4]
    now, hours, most = (int(v) for v in sys.argv[4:7])
    lanes = json.load(sys.stdin)
    if lanes.get("hub") != "ok":
        sys.exit("the hub did not answer the lane map")
    live = {
        f"{r['agent_id']}@{r['agent_box']}": r.get("issue_key")
        for r in lanes["lanes"]
        if r.get("state") == "live"
    }
    for r in sorted(open_reports(messages(seat)).values(), key=lambda r: r["since"]):
        age = now - r["since"]
        if now - r["last"] > most * 3600:
            continue  # nobody repeated it for days: not a list of old history
        to, why = owner(r, live, box, holder)
        mark = f"OVER {hours} h" if age >= hours * 3600 else "open"
        print(
            f"- {mark}: {int(age // 3600)} h, for {to} ({why}): {r['from']} on task {r['task'] or 'none'}: {r['line']}"
        )


try:
    main()
except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
    sys.exit(f"{type(e).__name__}: {e}")
