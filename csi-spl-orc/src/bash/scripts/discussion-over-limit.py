#!/usr/bin/env python3
"""The judging of do_spl_discussion_over_limit (spec 034 FR-RI-005, SPL-9726).

  pick <cnf json> <rows> <state> <ledger> <work dir>
      Reads the discussions of the hub, says which ones a new issue took over
      the limit since the recorded state. Writes <work>/cand.tsv (workspace,
      discussion, uuid of its dispatch task), <work>/pick.json and prints the
      report. Exit 3: the rows are not a whole read, nothing may start.
  start <evidence> <work dir>
      Picks at most one candidate: writes <work>/start.json (none: no file)
      and <work>/state.new.

rows: `W ws links`, `D ws topic state count open n:epoch,...`, a last `END`.
state: `V1`, then `W ws` (a recorded workspace) and `D ws topic n,n,...`.
"""

import json
import os
import re
import sys
import uuid

UUID = re.compile(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")


def fail(msg, code=1):
    print("FATAL discussion-over-limit: " + msg, file=sys.stderr)
    sys.exit(code)


def read_rows(path):
    """({ws: links}, {(ws, topic): row}); exits 3 unless the read is whole."""
    links, discs, ended = {}, {}, False
    for line in open(path, encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if f[0] == "W" and len(f) == 3:
            links[f[1]] = int(f[2])
        elif f[0] == "D" and len(f) == 7:
            nums = {int(n): int(t) for n, t in (p.split(":") for p in f[6].split(","))}
            discs[(f[1], f[2])] = {
                "state": f[3],
                "count": int(f[4]),
                "open": int(f[5]),
                "nums": nums,
            }
        elif f == ["END"]:
            ended = True
        else:
            fail("a row of the hub read is malformed: nothing starts", 3)
    if not ended:
        fail("the hub read is cut short: nothing starts", 3)
    return links, discs


def read_state(path):
    """(recorded workspaces, {(ws, topic): numbers}); a damaged file is a lost one."""
    if not os.path.exists(path):
        return set(), {}
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
        if lines[0] != "V1" or lines[-1] != "END":
            raise ValueError
        spaces, seen = set(), {}
        for line in lines[1:-1]:
            f = line.split("\t")
            if f[0] == "W" and len(f) == 2:
                spaces.add(f[1])
            elif f[0] == "D" and len(f) == 4 and UUID.fullmatch(f[2]):
                seen[(f[1], f[2])] = {int(n) for n in f[3].split(",")}
            else:
                raise ValueError
        return spaces, seen
    except (ValueError, IndexError):
        print("WARN the state file is damaged: recorded again, nothing starts")
        return set(), {}


def read_ledger(path):
    if not os.path.exists(path):
        return set()
    rows = (line.rstrip("\n").split("\t") for line in open(path, encoding="utf-8"))
    return {(f[0], f[1]) for f in rows if len(f) >= 2}


def left_out(cnf, key, row, started):
    """Why this discussion never starts one, or ''."""
    if key[1] in (cnf.get("excluded") or []):
        return "excluded in the cnf"
    if row["state"] != "ok":
        return row["state"]
    return "started before" if key in started else ""


def kind_of(row, limit):
    return "split" if row["open"] > limit else "reincarnate"


def report(cnf, links, discs, cands, recorded, started):
    limit = cnf["limit"]
    for ws in sorted(cnf["workspaces"]):
        on = "on" if cnf["workspaces"][ws] else "OFF"
        if not links.get(ws):
            print(
                f"WORKSPACE {ws} ({on}): the hub shows no issue link, nothing is recorded"
            )
        elif ws not in recorded:
            print(
                f"WORKSPACE {ws} ({on}): no recorded state, the first live run records it and starts nothing"
            )
        else:
            print(f"WORKSPACE {ws} ({on}): state recorded")
    over = [(k, r) for k, r in sorted(discs.items()) if r["count"] > limit]
    print(
        "\n| workspace | discussion | issues | open | what a run does |\n|---|---|---|---|---|"
    )
    for key, row in over:
        why = left_out(cnf, key, row, started)
        if why:
            what = "nothing: " + why
        elif key in cands:
            new = ", ".join(str(n) for n in cands[key]["new"][:5])
            what = f"{kind_of(row, limit)}: new issue {new}"
        else:
            what = f"nothing new; the next new issue starts: {kind_of(row, limit)}"
        print(f"| {key[0]} | {key[1]} | {row['count']} | {row['open']} | {what} |")
    print(
        f"\nOVER {len(over)} discussion(s) have more than {limit} issues; {len(cands)} would start now, at most one per run"
    )


def pick(cnf_path, rows_path, state_path, ledger_path, work):
    cnf = json.load(open(cnf_path, encoding="utf-8"))
    links, discs = read_rows(rows_path)
    recorded, seen = read_state(state_path)
    started = read_ledger(ledger_path)
    cands = {}
    for key, row in discs.items():
        new = sorted(set(row["nums"]) - seen.get(key, set()))
        if (
            row["count"] > cnf["limit"]
            and new
            and key[0] in recorded
            and not left_out(cnf, key, row, started)
        ):
            cands[key] = {"new": new, "at": min(row["nums"][n] for n in new)}
    report(cnf, links, discs, cands, recorded, started)
    order = sorted(cands, key=lambda k: (cands[k]["at"], k))
    with open(work + "/cand.tsv", "w", encoding="utf-8") as out:
        for ws, topic in order:
            # the uuid spool-fleet-relay.sh gives the task name dispatch-<topic8>
            task = uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:dispatch-" + topic[:8])
            out.write(f"{ws}\t{topic}\t{task}\n")
    # every number ever seen stays: an issue that comes back is not a new one.
    # A workspace that is off keeps no record, so turning it on starts nothing.
    now = {k: sorted(set(r["nums"]) | seen.get(k, set())) for k, r in discs.items()}
    now.update({k: sorted(v) for k, v in seen.items() if k not in now})
    on = {
        w for w, v in cnf["workspaces"].items() if v and (links.get(w) or w in recorded)
    }
    json.dump(
        {
            "limit": cnf["limit"],
            "on": sorted(on),
            "state": [[k[0], k[1], v] for k, v in sorted(now.items()) if k[0] in on],
            "old": [[k[0], k[1], sorted(v)] for k, v in sorted(seen.items())],
            "cands": [
                {
                    "ws": k[0],
                    "topic": k[1],
                    "new": cands[k]["new"],
                    "count": discs[k]["count"],
                    "open": discs[k]["open"],
                    "kind": kind_of(discs[k], cnf["limit"]),
                }
                for k in order
            ],
        },
        open(work + "/pick.json", "w", encoding="utf-8"),
    )


def start(evidence_path, work):
    """evidence: `ws topic why opening-post-json-base64` per candidate."""
    doc = json.load(open(work + "/pick.json", encoding="utf-8"))
    found, ended = {}, False
    for line in open(evidence_path, encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if f == ["END"]:
            ended = True
        elif len(f) == 4:
            found[(f[0], f[1])] = (f[2], f[3])
    if not ended or any((c["ws"], c["topic"]) not in found for c in doc["cands"]):
        fail("the read of the candidates is cut short: nothing starts", 3)
    chosen, waiting = None, set()
    for c in doc["cands"]:
        key = (c["ws"], c["topic"])
        why, opening = found[key]
        if why:
            print(f"SKIP {key[0]} {key[1]}: {why}")
        elif chosen is None:
            chosen = dict(c, limit=doc["limit"], opening=opening)
            print(
                f"PLAN {c['kind']} {key[0]} {key[1]}: {c['count']} issues, {c['open']} open"
            )
        else:
            waiting.add(key)
            print(f"WAIT {key[0]} {key[1]}: the next run")
    if chosen:
        json.dump(chosen, open(work + "/start.json", "w", encoding="utf-8"))
    old = {(w, t): n for w, t, n in doc["old"]}
    with open(work + "/state.new", "w", encoding="utf-8") as out:
        out.write("V1\n" + "".join(f"W\t{w}\n" for w in doc["on"]))
        for ws, topic, nums in doc["state"]:
            nums = old.get((ws, topic), []) if (ws, topic) in waiting else nums
            if nums:
                out.write(f"D\t{ws}\t{topic}\t{','.join(map(str, nums))}\n")
        out.write("END\n")


if __name__ == "__main__":
    {"pick": pick, "start": start}[sys.argv[1]](*sys.argv[2:])
