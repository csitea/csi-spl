#!/usr/bin/env python3
"""issue-lane-orphans.py: which wip / onhold issues every lane has left (SPL-6913).

Owner HUM-10, t1 642d6cc6 (msgs 3168096d, 8c4808fe): "why those lanes are
reported as ended, but the issues in there are marked as wip ... I would
expect that also the issues will be done". A lane's window close
(agent-id-retire.sh step 6) sets its hub lane row done and never looks at its
issue, and the exit gate passes a review or shared seat, or a lane whose key
a closing commit closed before a later placement reopened it, without moving
the issue. So the issue of the LAST lane stays wip with nobody to carry it.

  issue-lane-orphans.py ISSUES LANES QUEUE BRIEFS GIT_DIR REF NOW GRACE_MIN CLOSER LEDGER

ISSUES   the do_spl_issue_list JSON of the wip and onhold issues
LANES    the lane-map.sh list --all --json document (every row, done ones too)
QUEUE    the do_spl_spawn_queue JSON ({"queue": [...]})
BRIEFS   the dir of the queued asks' briefs (<placement slug>.md)
GIT_DIR, REF  where a landed closing commit is looked up
NOW      unix seconds; GRACE_MIN  minutes the last lane must have been done
CLOSER   issue-close-landed.py: its --keys is the one landing rule (1.4)
LEDGER   the closer's closed.tsv ("<key>\t<sha>\t..."): a closing commit it has
         already acted on closed the issue once, so a wip issue it names was
         reopened since and that commit never sets it done again (R7 W2);
         "-" or unreadable: an issue a commit closes is kept

Prints one TSV row per wip / onhold level-2 issue that at least one lane row
names (issue_key or origin_issue), and only those:
  <key>\t<status>\t<done|end|keep>\t<reason>
done: no lane live, none queued, a commit on REF the closer has not yet acted
      on closes the key.
end:  the same, wip, and no commit closes it, or only one that closed it
      before a reopen (the caller ends it with the reason).
keep: anything else, the reason says which guard held it.
"""

import json
import re
import subprocess
import sys
from datetime import datetime, timezone


def ts(s):
    """RFC 3339 -> unix seconds; 0 for nothing."""
    if not s:
        return 0
    s = re.sub(r"\.\d+", "", s).replace("Z", "+00:00")
    return int(datetime.fromisoformat(s).timestamp())


def utc(t):
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%MZ")


def issues_of(doc):
    res = doc.get("result") if isinstance(doc, dict) else None
    return (res or {}).get("issues") or []


def lanes_by_key(doc):
    out = {}
    for r in doc.get("lanes") or []:
        for k in {r.get("issue_key") or "", r.get("origin_issue") or ""} - {""}:
            out.setdefault(k, []).append(r)
    return out


def queue_carriers(queue, briefs):
    """[(ask8, summary, brief text or None, topic8)] per queued ask; the brief
    is None when its file is not on this box."""
    out = []
    for a in queue.get("queue") or []:
        slug = (a.get("placement") or "").split(":", 1)[-1]
        brief = None
        if slug:
            try:
                with open(f"{briefs}/{slug}.md", encoding="utf-8") as f:
                    brief = f.read()
            except OSError:
                brief = None
        topic = (a.get("discussion") or a.get("topic") or "").replace("dispatch-", "")[
            :8
        ]
        out.append(((a.get("ask_id") or "")[:8], a.get("summary") or "", brief, topic))
    return out


def queued_hold(key, topics, carriers):
    """Why a queued ask may carry KEY, or ''. An ask whose brief is not on
    this box holds every issue whose lanes worked on the ask's topic."""
    rx = re.compile(r"\b" + re.escape(key) + r"\b")
    for ask, summary, brief, topic in carriers:
        if rx.search(summary) or (brief is not None and rx.search(brief)):
            return f"queued ask {ask} names it"
        if brief is None and topic and topic in topics:
            return f"queued ask {ask} is on its topic {topic} and its brief is not on this box"
    return ""


def read_ledger(path):
    """{(key, sha)} the closer acted on, or None when it cannot be read."""
    try:
        with open(path, encoding="utf-8") as f:
            return {tuple(line.split("\t")[:2]) for line in f if "\t" in line}
    except OSError:
        return None


def landing(shas, key, ledger):
    """(kind, sha): none, fresh (a closing commit the closer has not acted
    on), used (only ones that closed it before a reopen), noledger."""
    if not shas:
        return "none", ""
    if ledger is None:
        return "noledger", shas[0]
    fresh = [s for s in shas if (key, s) not in ledger]
    return ("fresh", fresh[0]) if fresh else ("used", shas[0])


def closing_commits(key, git_dir, ref, closer):
    """The commits on REF that close KEY by the landing rule, newest first."""
    out = []
    shas = subprocess.run(
        ["git", "-C", git_dir, "log", ref, "-E", f"--grep={key}\\b", "--format=%H"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.split()
    for sha in shas:
        got = subprocess.run(
            [sys.executable, closer, "--keys", git_dir, sha],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.split()
        if key in got:
            out.append(sha)
    return out


def verdict(issue, rows, carriers, clock, land):
    """(action, reason) for one issue that lanes name; clock = (now, grace min)."""
    key, status = issue["key"], issue["status"]
    now, grace = clock
    busy = [r for r in rows if r.get("state") != "done"]
    if busy:
        r = busy[0]
        return (
            "keep",
            f"lane {r.get('agent_id')}@{r.get('agent_box')} is {r.get('state')}",
        )
    last = max(rows, key=lambda r: ts(r.get("updated_at")))
    end = ts(last.get("updated_at"))
    who = f"{last.get('agent_id')}@{last.get('agent_box')}"
    if now - end < grace * 60:
        return (
            "keep",
            f"its last lane {who} ended {utc(end)}, inside the {grace} min grace",
        )
    hold = queued_hold(key, {(r.get("topic") or "")[:8] for r in rows}, carriers)
    if hold:
        return "keep", hold
    upd = ts(issue.get("updated_at"))
    if (issue.get("updated_by") or "").startswith("HUM-") and upd > end:
        return (
            "keep",
            f"{issue['updated_by']} changed it {utc(upd)}, after its last lane {who} ended {utc(end)}",
        )
    gone = f"its last lane {who} ended {utc(end)}, no lane is live or queued"
    kind, sha = land(key)
    if kind == "fresh":
        return "done", f"{gone}, and {sha[:12]} on master closes it"
    if kind == "noledger":
        return (
            "keep",
            f"{sha[:12]} on master closes it, but the closer's ledger is not readable: a reopen cannot be told apart",
        )
    if kind == "used" and status == "wip":
        return (
            "end",
            f"{gone}; {sha[:12]} closed it once already (the closer's ledger) and it was reopened since: no newer commit closes it",
        )
    if status != "wip":
        return "keep", f"already {status}, no commit on master closes it"
    return "end", f"{gone}, and no commit on master closes it"


def main(argv):
    if len(argv) != 11:
        sys.stderr.write(__doc__)
        return 2
    issues_f, lanes_f, queue_f, briefs, git_dir, ref, now, grace, closer, ledger_f = (
        argv[1:]
    )
    ledger = None if ledger_f == "-" else read_ledger(ledger_f)
    with open(issues_f, encoding="utf-8") as f:
        issues = issues_of(json.load(f))
    with open(lanes_f, encoding="utf-8") as f:
        by_key = lanes_by_key(json.load(f))
    with open(queue_f, encoding="utf-8") as f:
        carriers = queue_carriers(json.load(f), briefs)

    def land(key):
        return landing(closing_commits(key, git_dir, ref, closer), key, ledger)

    for i in issues:
        if (
            i.get("status") not in ("wip", "onhold")
            or i.get("level") != 2
            or i.get("key") not in by_key
        ):
            continue
        act, why = verdict(i, by_key[i["key"]], carriers, (int(now), int(grace)), land)
        print(f"{i['key']}\t{i['status']}\t{act}\t{why}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
