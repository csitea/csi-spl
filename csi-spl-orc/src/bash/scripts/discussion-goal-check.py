#!/usr/bin/env python3
"""do_spl_discussion_goal_check's table and counts, from <rows>
(spl_goal_rows names the columns)."""

import os, re, sys
from datetime import datetime

MAX = 9  # owner, t1 d51bae23 msg cdb83049: "during the first 9 msgs"
RULE_AT = datetime.fromisoformat("2026-12-26T05:13:29+00:00").timestamp()
STATES = ("no goal", "proposed", "agreed")


def is_test(tenant, name):
    rx = os.environ["SKIP_RE"]
    hit = rx and re.search(rx, tenant + "\n" + name, re.I | re.M)
    return bool(hit) or tenant in os.environ["SKIP_T"].split()


def judge(rows):
    """(requester, its messages, state) of one discussion."""
    who = rows[0][4] or rows[0][7]
    asks = [i for i, r in enumerate(rows) if r[7] == who]
    goal = next((i for i, r in enumerate(rows) if r[9] == "1"), None)
    state = "no goal" if goal is None else "proposed"
    if goal is not None and asks and asks[-1] > goal:
        state = "agreed"
    return who, len(asks), state


topics, left = {}, {}
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.rstrip("\n").split("\t")
    why = "test" if is_test(f[0], f[1]) else f[3]
    if why == "open":
        topics.setdefault((f[0], f[2]), []).append(f)
    else:
        left.setdefault(why, set()).add((f[0], f[2]))

counts = {(age, s): 0 for age in ("new", "older") for s in STATES}
print("| workspace | discussion | requester | messages | state |")
print("|---|---|---|---|---|")
for (tenant, task), rows in sorted(topics.items()):
    who, n, state = judge(rows)
    if n <= MAX:
        continue
    counts["older" if int(rows[0][5]) < RULE_AT else "new", state] += 1
    print(f"| {tenant} | {task} | {who} | {n} | {state} |")
parts = [
    age + ": " + ", ".join(f"{s} {counts[age, s]}" for s in STATES)
    for age in ("new", "older")
]
skipped = ", ".join(f"{k} {len(v)}" for k, v in sorted(left.items())) or "none"
print(f"\nGOALS {'; '.join(parts)} (left out: {skipped})")
