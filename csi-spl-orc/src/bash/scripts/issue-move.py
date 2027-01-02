#!/usr/bin/env python3
"""The JSON side of do_spl_issue_move (SPL-10083, the complete read and the copy;
csi-spl-orc/src/bash/run/spl-issue-move*.func.sh). SPL_RSP_AGENT: the responder's id.

  issue OUT KEY      stdin: a `spool issue get` answer -> the issue to OUT; rc 1: it is not KEY
  comments TAIL OUT  hub-tail NDJSON -> the posts, oldest first, to OUT
  field ISSUE NAME   one field ("" when absent)
  count FILE         how many posts
  agents FILE        how many posts the hub's agent_count counts
  humans FILE        the posts it does not count (human, guest, responder), named
  agent-count        stdin: `hub-tail --agent-count` -> its count; rc 1: no count in it
  target-epic KEY    stdin: a get answer -> rc 0 an open epic or feature; rc 1 prints why not
  plan ISSUE COMMENTS TO TO_EPIC   the dry run's lines: the issue, then one per post
  topics ISSUE       the topic ids the issue names, its own discussion left out
  desc ISSUE FROM OUT              the copy's description: where it came from, then the old text
  create-args ISSUE full|bare EPIC the create's flags, NUL-separated; bare: no people, no labels;
                     with its status, and the kind of an epic or a feature
  newkey             stdin: a create answer -> its key; rc 1: none
  copy-of FROM KEY   stdin: a list answer -> the key of KEY's copy, "" for none; rc 1: no whole list
  comment COMMENTS I KEY OUT       post I as the copy carries it
  noted TAIL LINE    hub-tail NDJSON of the old issue -> how many agent posts are LINE and nothing else
  open-keys          stdin: a list answer -> the keys not done or diss; rc 1: no whole list
  copied TAIL KEY    hub-tail NDJSON of the copy -> how many of KEY's comments it holds
"""

import collections
import json
import os
import re
import sys

DOD = ("dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy")
# not named in the copy's head: on the copy as they are, or the hub's own
CARRIED = "title description priority kind attrs level number channel".split()
LIMIT = 19500  # head + text; the hub takes 20000 (issueCommentMax, IssueDescriptionMax)
UNSET = "to be defined"  # the hub's IssueAttrDefault


def last_json(text):
    lines = [x for x in text.strip().splitlines() if x.strip()]
    return json.loads(lines[-1]) if lines else {}


def counted(f):
    # the hub's agent_count (ws.go onTailCount): isAgent (dispatch.go) and not
    # a responder (agentid.IsResponder)
    return (
        bool(f)
        and f not in ("ALL-0", os.environ["SPL_RSP_AGENT"])
        and not f.startswith(("HUM-", "GST-", "RSP-"))
    )


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def cmd_issue(out, key):
    i = ((last_json(sys.stdin.read()).get("result") or {}).get("issue")) or {}
    if i.get("key") != key:
        return 1
    with open(out, "w", encoding="utf-8") as f:
        json.dump(i, f)
    return 0


def cmd_comments(tail, out):
    rows = []
    with open(tail, encoding="utf-8") as f:
        for line in f:
            try:
                m = json.loads(line)
            except ValueError:
                continue
            if isinstance(m, dict) and m.get("msg_id"):
                rows.append(m)
    rows.sort(key=lambda m: m.get("ts") or "")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(rows, f)
    return 0


def cmd_field(path, name):
    v = load(path).get(name)
    print("" if v is None else v)
    return 0


def cmd_count(path):
    print(len(load(path)))
    return 0


def cmd_agents(path):
    print(sum(1 for m in load(path) if counted(m.get("from") or "")))
    return 0


def humans(path):
    c = collections.Counter(
        m.get("from") or "-" for m in load(path) if not counted(m.get("from") or "")
    )
    if not c:
        return "0 human posts"
    who = ", ".join("%s x%d" % kv for kv in sorted(c.items()))
    return (
        "%d human/guest/responder post(s) read, not in the hub's count, unproven: %s"
        % (sum(c.values()), who)
    )


def cmd_humans(path):
    print(humans(path))
    return 0


def cmd_agent_count():
    try:
        n = last_json(sys.stdin.read()).get("agents")
    except (ValueError, AttributeError):
        return 1
    if not isinstance(n, int) or isinstance(n, bool) or n < 0:
        return 1
    print(n)
    return 0


def cmd_target_epic(key):
    i = ((last_json(sys.stdin.read()).get("result") or {}).get("issue")) or {}
    why = ""
    if i.get("key") != key:
        why = "no such issue"
    elif i.get("kind") not in ("epic", "feature"):
        why = "a %s, not an epic or a feature" % (i.get("kind") or "issue")
    elif i.get("status") in ("done", "diss") or i.get("archived"):
        why = "closed (%s%s)" % (
            i.get("status"),
            ", archived" if i.get("archived") else "",
        )
    if why:
        print(why)
        return 1
    return 0


def cmd_plan(path, comments, to, to_epic):
    i, posts = load(path), load(comments)
    fields = sorted(k for k, v in i.items() if v not in (None, "", [], {}))
    dod = sum(1 for k in DOD if str(i.get(k) or "").strip())
    print(
        "%s\t%s%s\t%s\tepic %s\t%d posts (%s agent, the hub's count; %s)\tdod %d/6\tfields %s\t%s"
        % (
            i["key"],
            i.get("status") or "-",
            ", archived" if i.get("archived") else "",
            i.get("kind") or "issue",
            to_epic or i.get("epic") or "-",
            len(posts),
            sum(1 for m in posts if counted(m.get("from") or "")),
            humans(comments),
            dod,
            ",".join(fields),
            i.get("title") or "",
        )
    )
    for n, m in enumerate(posts, 1):
        print(
            "%s\tpost %d\t%s\t%s\t%d chars"
            % (
                i["key"],
                n,
                m.get("from") or "-",
                m.get("ts") or "-",
                len(m.get("body") or ""),
            )
        )
    sys.stderr.write(
        "OK DRY_RUN %s -> %s: read complete, nothing written\n" % (i["key"], to)
    )
    return 0


def put(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    return 0


def fit(head, text, key):
    room = LIMIT - len(head)
    cut = "\n\n[cut: the full text is on %s]" % key if len(text) > room else ""
    return head + text[:room] + cut


def moved_head(src, key):
    return "Moved from workspace %s as %s. " % (src, key)


def cmd_topics(path):
    i = load(path)
    u = r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
    found = dict.fromkeys(re.findall(u, json.dumps(i).lower()))
    found.pop(i["task_id"].lower(), None)
    print("\n".join(found))
    return 0


def cmd_desc(path, src, out):
    i, there = load(path), []
    for k, v in sorted(i.items()):
        if v and k not in CARRIED and not k.startswith(("attr_", "dod_")):
            vs = v if isinstance(v, list) else [v]
            vs = [x.get("task_id") or "-" if isinstance(x, dict) else x for x in vs]
            there.append(k + " " + ", ".join(map(str, vs)))
    head = moved_head(src, i["key"]) + "There: " + "; ".join(there)
    head += ". Posts in other discussions that name it stay there.\n\n"
    return put(out, fit(head, i.get("description") or "", i["key"]))


def cmd_create_args(path, mode, epic):
    i = load(path)
    i["labels"] = ",".join(i.get("labels") or [])
    names = ["title", "priority", "deadline"]
    names += ["assignee", "reviewer", "labels"] if mode == "full" else []
    args = {k: i.get(k) for k in names}
    args.update(status=i.get("status"), epic=epic)
    if i.get("kind") in ("epic", "feature"):
        args["kind"] = i["kind"]
    for k, v in i.items():
        if k.startswith(("attr_", "dod_")) and v.strip().lower() != UNSET:
            args[k.replace("attr_", "").replace("_", "-")] = v
    for k, v in args.items():
        if v:
            sys.stdout.write("--%s\0%s\0" % (k, v))
    return 0


def cmd_newkey():
    print(last_json(sys.stdin.read())["result"]["issue"]["key"])
    return 0


def whole_list():
    r = last_json(sys.stdin.read()).get("result")
    if not isinstance(r, dict) or "issues" not in r or r.get("next_cursor"):
        sys.exit(1)
    return r["issues"]


def cmd_open_keys():
    rows = whole_list()
    print(" ".join(i["key"] for i in rows if i.get("status") not in ("done", "diss")))
    return 0


def cmd_noted(tail, line):
    cmd_comments(tail, tail + ".json")
    posts = [m for m in load(tail + ".json") if counted(m.get("from") or "")]
    print(sum(1 for m in posts if (m.get("body") or "").strip() == line))
    return 0


def cmd_copy_of(src, key):
    rows = whole_list()
    head = moved_head(src, key)
    hit = [i for i in rows if (i.get("description") or "").startswith(head)]
    print(hit[0]["key"] if hit else "")
    return 0


def cmd_comment(path, idx, key, out):
    m, src = load(path)[int(idx)], key
    if m.get("files"):
        src += "; its %d file(s) stay there" % len(m["files"])
    head = "**%s** at %s " % (m.get("from") or "-", m.get("ts") or "-")
    head += "(comment %d, copied from %s):\n\n" % (int(idx) + 1, src)
    return put(out, fit(head, m.get("body") or "", key))


def cmd_copied(tail, key):
    rx = r"\*\*\S+\*\* at \S+ \(comment (\d+), copied from " + key + "[;)]"
    cmd_comments(tail, tail + ".json")
    hits = [re.match(rx, m.get("body") or "") for m in load(tail + ".json")]
    print(max([int(h.group(1)) for h in hits if h] or [0]))
    return 0


CMDS = {
    "issue": cmd_issue,
    "comments": cmd_comments,
    "field": cmd_field,
    "count": cmd_count,
    "agents": cmd_agents,
    "humans": cmd_humans,
    "agent-count": cmd_agent_count,
    "target-epic": cmd_target_epic,
    "plan": cmd_plan,
    "topics": cmd_topics,
    "desc": cmd_desc,
    "create-args": cmd_create_args,
    "newkey": cmd_newkey,
    "copy-of": cmd_copy_of,
    "comment": cmd_comment,
    "copied": cmd_copied,
    "noted": cmd_noted,
    "open-keys": cmd_open_keys,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in CMDS:
        sys.stderr.write(__doc__)
        sys.exit(2)
    sys.exit(CMDS[sys.argv[1]](*sys.argv[2:]))
