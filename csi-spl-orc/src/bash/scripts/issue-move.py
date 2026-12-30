#!/usr/bin/env python3
"""The JSON side of do_spl_issue_move (SPL-10083; csi-spl-orc/src/bash/run/
spl-issue-move.func.sh): one subcommand per read or text it builds, so the
shell stays thin glue (csi-spl-doc/doc/md/bash-thin-glue-analysis.md).

  issue OUT          stdin: a `spool issue get` line -> the issue to OUT; rc 1: none
  comments TAIL OUT  hub-tail NDJSON -> the posts, oldest first, to OUT
  field ISSUE NAME   one field ("" when absent; a list comma-joined)
  count FILE         the length of a JSON list
  marker COMMENTS TO the key a "Moved to workspace TO as KEY" post names; rc 1: none
  desc ISSUE COMMENTS FROM NOTE   the new description: where it came from, then the old text
  create-args ISSUE  the create flags, NUL-separated
  comment COMMENTS I KEY          comment I as posted on the new issue
  newkey             stdin: a create answer -> its key; rc 1: none
  children EPIC      stdin: a list answer -> its open children other than EPIC, comma list
  agents COMMENTS    how many of the posts an agent sent (the hub's agent_count rule)
  copy FROM KEY      stdin: a list answer -> the key of the issue a move of FROM's KEY created; rc 1: none
  target-epic KEY    stdin: a get answer of TO_EPIC -> rc 0 an open epic or feature; rc 1 prints why not
"""

import datetime
import json
import re
import sys

KEY_RE = r"[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]*"
COMMENT_ROOM = 19500  # under the hub's issueCommentMax (20000)
DOD = ("dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy")


def last_json(text):
    lines = text.strip().splitlines()
    return json.loads(lines[-1]) if lines else {}


def result(text):
    return last_json(text).get("result") or {}


def cmd_issue(out):
    i = result(sys.stdin.read()).get("issue") or {}
    if not i.get("key"):
        return 1
    json.dump(i, open(out, "w"))
    return 0


def cmd_comments(tail, out):
    rows = []
    for line in open(tail, encoding="utf-8"):
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if isinstance(m, dict) and m.get("msg_id"):
            rows.append(m)
    rows.sort(key=lambda m: m.get("ts") or "")
    json.dump(rows, open(out, "w"))
    return 0


def cmd_field(path, name):
    v = json.load(open(path)).get(name)
    if isinstance(v, list):
        v = ",".join(str(x) for x in v)
    print("" if v is None else v)
    return 0


def cmd_count(path):
    print(len(json.load(open(path))))
    return 0


def cmd_marker(path, to):
    rx = re.compile(r"Moved to workspace " + re.escape(to) + r" as (" + KEY_RE + ")")
    for m in json.load(open(path)):
        r = rx.search(m.get("body") or "")
        if r:
            print(r.group(1))
            return 0
    return 1


def cmd_desc(path, comments, src, note):
    i = json.load(open(path))
    n = len(json.load(open(comments)))
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(
        "Moved from workspace %s as %s on %s (do_spl_issue_move, SPL-10083). Created %s by %s; "
        "assignee %s; reviewer %s; status there %s; epic there %s. Its %d comments follow in order, each with "
        "its author and time.%s"
        % (
            src,
            i.get("key"),
            now,
            i.get("created_at") or "-",
            i.get("created_by") or "-",
            i.get("assignee") or "none",
            i.get("reviewer") or "none",
            i.get("status") or "-",
            i.get("epic") or "none",
            n,
            note,
        )
    )
    print()
    print(i.get("description") or "")
    return 0


def cmd_create_args(path):
    i = json.load(open(path))
    a = i.get("attrs") or {}
    out = [
        "--title",
        i.get("title") or i.get("key"),
        "--status",
        "todo",
        "--priority",
        str(i.get("priority") or 3),
    ]
    if i.get("kind") in ("epic", "feature"):
        out += ["--kind", i["kind"]]
    if i.get("deadline"):
        out += ["--deadline", i["deadline"]]
    for flag, name in (
        ("context", "Context / Why"),
        ("scope", "Scope & Non-Goals"),
        ("acceptance", "Acceptance Criteria"),
        ("anchor", "Traceability anchor"),
    ):
        v = (a.get(name) or "").strip()
        if v and v != "to be defined":
            out += ["--" + flag, v]
    t = (i.get("attr_type") or "").strip()
    if t in ("Feature", "Bug", "Chore"):
        out += ["--type", t]
    # on the create, so before the status: done needs them (the hub's dodGate)
    for name in DOD:
        if (i.get(name) or "").strip():
            out += ["--" + name.replace("_", "-"), i[name]]
    sys.stdout.write("".join(x + "\0" for x in out))
    return 0


def cmd_comment(path, idx, key):
    idx = int(idx)
    m = json.load(open(path))[idx]
    body = m.get("body") or ""
    files = len(m.get("files") or [])
    head = "**%s** at %s (comment %d, copied from %s):\n\n" % (
        m.get("from") or "-",
        m.get("ts") or "-",
        idx + 1,
        key,
    )
    tail = "\n\n(%d file(s) attached there, on %s)" % (files, key) if files else ""
    room = COMMENT_ROOM - len(head) - len(tail)
    if len(body) > room:
        body = body[:room] + "\n\n[cut: the full text is on %s]" % key
    sys.stdout.write(head + body + tail)
    return 0


def cmd_newkey():
    r = result(sys.stdin.read())
    k = r.get("key") or (r.get("issue") or {}).get("key") or ""
    if not re.fullmatch(KEY_RE, k):
        return 1
    print(k)
    return 0


def cmd_children(epic):
    rows = result(sys.stdin.read()).get("issues") or []
    print(",".join(i.get("key") for i in rows if i.get("key") and i.get("key") != epic))
    return 0


def cmd_agents(path):
    # isAgent and no responder (hub dispatch.go, agentid.IsResponder): what
    # `spool hub-tail --agent-count` counts, from any box.
    def agent(f):
        return (
            f
            and f not in ("ALL-0", "c-684")
            and not f.startswith(("HUM-", "GST-", "RSP-"))
        )

    print(sum(1 for m in json.load(open(path)) if agent(m.get("from") or "")))
    return 0


def cmd_copy(src, key):
    head = "Moved from workspace %s as %s on " % (src, key)
    for i in result(sys.stdin.read()).get("issues") or []:
        if (i.get("description") or "").startswith(head) and i.get("key"):
            print(i["key"])
            return 0
    return 1


def cmd_target_epic(key):
    i = result(sys.stdin.read()).get("issue") or {}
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


CMDS = {
    "issue": cmd_issue,
    "comments": cmd_comments,
    "field": cmd_field,
    "count": cmd_count,
    "marker": cmd_marker,
    "desc": cmd_desc,
    "create-args": cmd_create_args,
    "comment": cmd_comment,
    "newkey": cmd_newkey,
    "children": cmd_children,
    "agents": cmd_agents,
    "copy": cmd_copy,
    "target-epic": cmd_target_epic,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in CMDS:
        sys.stderr.write(__doc__)
        sys.exit(2)
    sys.exit(CMDS[sys.argv[1]](*sys.argv[2:]))
