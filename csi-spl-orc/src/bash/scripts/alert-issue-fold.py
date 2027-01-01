#!/usr/bin/env python3
"""alert-issue-fold.py: fold the fleet's alerts into issues, in code
with no model (SPL-4828, spec 146 "An alert files its issue"; owner HUM-10, t1 6c9aa54b msg
84726fdc "BUILD", on the c-002 proposal f520f8bb). Pure: it reads files and
prints JSON, it calls nothing. do_spl_alert_issue_tick does the I/O.

  alert-issue-fold.py topics SRC_DIR STATE
  alert-issue-fold.py keys SRC_DIR STATE
  alert-issue-fold.py plan SRC_DIR STATE NOW ISSUES

SRC_DIR  the sources one tick read, each file optional:
         alerts.json  `spool topics --channel alerts --json`: {"topics": [
                      {"task_id", "subject", "last_ts"}]}; a recovery notice
                      (ALERT_ISSUE_IGNORE_RX, default RECOVERY) and the
                      tick's own fresh-topic post (OWN_POST), a post
                      whose subject opens with an issue key (ISSUE_POST)
                      and a relay whose subject is its "from_agent: "
                      header (RELAY) are skipped
         opener/<task_id>.ndjson  `spool hub-tail --task <id> --json` of
                      each topic `topics` printed: a topic is an alert only
                      when its opening post (the one whose first line is the
                      subject) is there and an agent's, never a member's
                      (HUM-*): the topics page carries no sender (SPL-7365);
                      the alert is dated by that post's ts, never by the
                      topic's last_ts, which any reply moves (SPL-7699)
         disk.ndjson  `spool tail --task disk-headroom --json`: v:1 notes
         gcp.txt      `do_gcp_list_alert_incidents` output ("== <env> (..)",
                      then "<start> .. <end>  <policy>  peak=<v>  <res>")
         since        the window start, epoch s: older alerts are ignored
STATE    the fold state (JSON; missing or empty = a first tick)
NOW      epoch seconds
ISSUES   {"<key>": {"status": "<hub status>", "fixed_at": <epoch|null>},
          "hub": {"<fp hash>": "<key>"},
          "hub_lanes": {"<fp hash>": <epoch of its last lane>},
          "cut": true when the hub's list was cut or not read}: what the
         tick read for the lines `keys` printed

topics prints the task id of each #alerts topic this state has not seen, in
the window, one per line: the topics whose opener the tick reads.

keys prints one "key <SPL-n>" line per issue whose status the plan needs,
and "hub 1" when an alert has no issue in the state, or has a known priority
(a GCP or disk alert, whose issue a worse one may raise): the tick then reads the
hub's issues of EVERY priority and status for a "fp:<hash>" title (the tick also
reads them whenever its state is missing or stale, a holder that moved to
this box). A done one goes the done path and a lane recorded in an issue's
description ("alert-lane-at: <epoch>") counts toward both caps, so the
fleet files once and keeps one lane budget over a lease move.

plan prints {"actions": [...], "skipped": [...], "state": {...}}, one action
per fingerprint. "skipped" ({"topic", "why"}) names each fresh #alerts topic
that is no alert: its opener is a member's (HUM-*; then seen, never read
again) or was not read (read again next tick). "cut" names the fingerprints
with no known issue while the hub's list is "cut": not filed (a second issue
could be), left unseen for the next tick. An action's "prio" is the issue's
priority (SPL-10195): a GCP or disk alert's own, the highest of its alerts; 0 for
an #alerts alert, which takes the priority of its "topics" on the hub. Per
fingerprint:
  comment  its issue is open: one comment with the count, no lane; its
           issue is dismissed (diss): the same, it stays muted (SPL-8128).
           "raise" {from, to} when the issue is open, its priority is
           lower than the alert's known one, and ISSUES "prio" says no
           person set it (m false; null or absent = nobody is raised)
  file     no issue: file it; "lane" says whether one lane is enqueued
  reopen   its issue is done and an alert came after the fix landed
  hold     its issue is done and every alert came before the fix landed
Caps (env): ALERT_ISSUE_LANES_PER_DAY (default 3, rolling 24 h, fleet-wide)
and ALERT_ISSUE_LANE_GAP_S (default 86400, per fingerprint). Over a cap the
issue is still filed or reopened, with no lane.
"""

import hashlib
import json
import os
import re
import sys
from datetime import datetime, timezone

# a seen #alerts topic is kept 14 d: twice the hub's 168 h #alerts retention
# (SPOOL_HUB_RETENTION_ALERTS), so a topic whose opener the hub dropped is
# still known when a reply comes (SPL-7699)
SEEN_KEEP_S = 14 * 86400
DAY_S = 86400
OPEN = {"eval", "todo", "wip", "blocked", "onhold", "qas"}

UUID = re.compile(r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b")
HEX = re.compile(r"\b[0-9a-f]{7,40}\b")
TIME = re.compile(
    r"\b\d{4}-\d{2}-\d{2}(t\d{2}:\d{2}(:\d{2})?(\.\d+)?z?)?\b|\b\d{1,2}:\d{2}(:\d{2})?z?\b"
)
SEVERITY = re.compile(r"\b(warn|warning|critical|crit|alert|cleared|error|fatal)\b")
DISK = re.compile(
    r"^DISK HEADROOM (\S+) \([^)]*\): (?:CRITICAL )?(\S+) \(.*?\) (blocks|inodes)\b"
)
# a notice that something recovered is not an alert (ALERT_ISSUE_IGNORE_RX)
RECOVERY = r"\b(back after|is back|recovered|cleared|resolved)\b"
# the tick's own post that opens a fresh topic for a lane whose discussion is
# archived (SPL-6720) is no alert either, whatever ALERT_ISSUE_IGNORE_RX says
OWN_POST = re.compile(r"^alert investigation [A-Z]+-\d+: ", re.I)
MEMBER = re.compile(r"^HUM-")
# a post about an issue ("SPL-6707: ...", a dispatcher's relink, SPL-7218) is
# no alert either: a real alert subject never opens with an issue key; the
# key may be bold, alone or with the subject ("**SPL-6707**: ...",
# "**SPL-6707:** ...", "**SPL-6707: ...**")
ISSUE_POST = re.compile(r"^\**[A-Z]+-\d+\**:\** ")
# a relayed post opens with its "from_agent: <id>@<box>" header line, which
# the hub takes as the subject once the topic's older posts are gone: never an
# alert (SPL-7699, the e4cc37b8 shape of 2026-12-10)
RELAY = re.compile(r"^from_agent: ")
GCP_ENV = re.compile(r"^== (\S+) \((\S+)\)$")
GCP_ROW = re.compile(
    r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}Z) \.\. \S+\s+(.+?)\s+peak=\S+\s*(.*)$"
)
# an issue's priority by its source (spec 175 section 3.5, SPL-10195): the
# Cloud Monitoring policies of step 070 by name; one not named, and a disk
# note, stay at 1
UNNAMED_PRIO = 1
GCP_PRIO = (
    ("health check failing", 1),
    ("cloud sql down", 1),
    ("sign-in 5xx", 1),
    ("every box of a fleet silent", 1),
    ("5xx rate", 2),
    ("at max instances", 2),
    ("views slow", 2),
    ("429 streak", 3),
    ("error log rate", 3),
    ("memory high", 3),
)


def gcp_prio(policy):
    return next((p for n, p in GCP_PRIO if n in policy.lower()), UNNAMED_PRIO)


def norm(text):
    """The alert text with its times, ids, digits, severity words and
    (parenthesised detail) stripped: one alert names other seats or counts in
    its brackets each time it fires."""
    t = text.lower().replace("**", " ").replace("`", " ")
    for _ in range(3):
        t = re.sub(r"\([^()]*\)", " ", t)
    t = re.sub(r"\(.*$", " ", t)
    for rx in (UUID, TIME, HEX, SEVERITY):
        t = rx.sub(" ", t)
    t = re.sub(r"\d+", "", t)
    t = re.sub(r"[^a-z/_.:@ -]+", " ", t)
    return re.sub(r"\s+", " ", t).strip()[:120]


def epoch(ts):
    for fmt in ("%Y-%m-%dT%H:%M:%SZ", "%Y-%m-%dT%H:%MZ"):
        try:
            return int(
                datetime.strptime(re.sub(r"\.\d+Z$", "Z", ts), fmt)
                .replace(tzinfo=timezone.utc)
                .timestamp()
            )
        except ValueError:
            continue
    # an RFC 3339 offset ("+02:00", the hub checks only that a ts is set)
    d = datetime.fromisoformat(ts)
    if d.tzinfo is None:
        raise ValueError("no zone: %r" % ts)
    return int(d.timestamp())


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def squash(text):
    return re.sub(r"\s+", " ", text).strip()


def opener(src_dir, task_id, subject):
    """The sender and ts of the topic's opening post in its hub-tail read
    (SRC_DIR/opener/<task_id>.ndjson): the first post whose first line is the
    subject (the hub's subject is that line, cut at 140 characters). ("", "")
    when the read is missing or holds no such post (one the hub no longer
    serves to this box)."""
    if not UUID.fullmatch(task_id or ""):
        return "", ""
    want = squash(subject)[:60]
    posts = []
    for line in read(os.path.join(src_dir, "opener", task_id + ".ndjson")).splitlines():
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if isinstance(m, dict):
            posts.append(m)
    # a post with no ts sorts last: it never masks a dated opener
    for m in sorted(posts, key=lambda m: (not m.get("ts"), str(m.get("ts") or ""))):
        first = squash(str(m.get("body") or "").split("\n")[0])
        if want and first.startswith(want):
            return str(m.get("from") or ""), str(m.get("ts") or "")
    return "", ""


def alerts_topics(raw, src_dir=None):
    """The #alerts topics that are alerts. With SRC_DIR, each carries its
    opener's verdict in "no": "" for an agent's post; a member's post in
    #alerts (HUM-*), or one whose opener was not read, is no alert (SPL-7365).
    The opener's post dates the alert ("at"), not the topic's last_ts: a
    reply in an old topic is no new alert (SPL-7699)."""
    try:
        page = json.loads(raw) if raw.strip() else {}
    except ValueError:
        return []
    out = []
    skip = re.compile(os.environ.get("ALERT_ISSUE_IGNORE_RX") or RECOVERY, re.I)
    for t in page.get("topics") or []:
        subj = t.get("subject") or ""
        if any(rx.search(subj) for rx in (skip, OWN_POST, ISSUE_POST, RELAY)):
            continue
        a = {
            "src": "alerts",
            "ref": "alerts:" + t["task_id"],
            "at": epoch(t["last_ts"]),
            "text": subj,
            "fp": "alerts|" + norm(subj),
            "topic": t["task_id"],
            "prio": 0,
            "no": "",
        }
        if src_dir is not None:
            who, ts = opener(src_dir, t["task_id"], subj)
            try:
                a["at"] = epoch(ts)
            except ValueError:
                # no opener, or one with no usable ts: never dated by last_ts,
                # which a reply moved (fails closed, read again next tick)
                who = ""
            if not who:
                a["no"] = "unread"
            elif MEMBER.match(who):
                a["no"] = "member " + who
        out.append(a)
    return out


def disk_notes(raw):
    out = []
    for line in raw.splitlines():
        try:
            m = json.loads(line)
        except ValueError:
            continue
        body = m.get("body") or ""
        d = DISK.match(body)
        fp = "disk|%s|%s|%s" % d.groups() if d else "disk|" + norm(body)
        out.append(
            {
                "src": "disk",
                "ref": "disk:" + m.get("msg_id", ""),
                "at": epoch(m["ts"]),
                "text": body.split("; top growers")[0],
                "fp": fp,
                "topic": "",
                "prio": UNNAMED_PRIO,
            }
        )
    return out


def gcp_incidents(raw):
    out, env = [], ""
    for line in raw.splitlines():
        e = GCP_ENV.match(line)
        if e:
            env = e.group(1)
            continue
        r = GCP_ROW.match(line)
        if r and env:
            start, policy, res = r.groups()
            out.append(
                {
                    "src": "gcp",
                    "ref": "gcp:%s:%s:%s" % (env, policy, start),
                    "at": epoch(start),
                    "text": ("GCP alert %s in %s %s" % (policy, env, res)).rstrip(),
                    "fp": "gcp|%s|%s" % (env, policy),
                    "topic": "",
                    "prio": gcp_prio(policy),
                }
            )
    return out


def collect(src_dir):
    """Every source's alerts; an #alerts topic that is no alert (its "no")
    stays in, for plan to skip and name."""

    def j(name):
        return read(os.path.join(src_dir, name))

    return (
        alerts_topics(j("alerts.json"), src_dir)
        + disk_notes(j("disk.ndjson"))
        + gcp_incidents(j("gcp.txt"))
    )


def fp_hash(fp):
    return hashlib.sha1(fp.encode()).hexdigest()[:8]


def load_state(path):
    raw = read(path)
    st = json.loads(raw) if raw.strip() else {}
    for k, v in (("v", 1), ("seen", {}), ("fps", {}), ("lanes", [])):
        st.setdefault(k, v)
    return st


def since(src_dir):
    """The tick's window start (SRC_DIR/since, epoch s), 0 = none."""
    try:
        return int(read(os.path.join(src_dir, "since")).strip() or 0)
    except ValueError:
        return 0


def fresh(alerts, st, start=0, skipped=None):
    """The alerts this state has not seen, from START on, per fingerprint
    hash. A fresh #alerts topic that is no alert goes to SKIPPED instead."""
    groups = {}
    for a in sorted(alerts, key=lambda a: a["at"]):
        if a["ref"] in st["seen"] or a["at"] < start:
            continue
        if a.get("no"):
            if skipped is not None:
                skipped.append(a)
            continue
        groups.setdefault(fp_hash(a["fp"]), []).append(a)
    return groups


def lane_ok(st, rec, now, why):
    per_day = int(os.environ.get("ALERT_ISSUE_LANES_PER_DAY", "3"))
    gap = int(os.environ.get("ALERT_ISSUE_LANE_GAP_S", str(DAY_S)))
    last = rec.get("last_lane_at") or 0
    if last and now - last < gap:
        why.append(
            "one lane per fingerprint per %d h: the last ran %d h ago"
            % (gap // 3600, (now - last) // 3600)
        )
        return False
    if len([t for t in st["lanes"] if now - t < DAY_S]) >= per_day:
        why.append(
            "the %d lanes a day are used (ALERT_ISSUE_LANES_PER_DAY): issue only"
            % per_day
        )
        return False
    return True


def closed_op(act, rec, group, info, st, now):
    fixed = info.get("fixed_at") or rec.setdefault("closed_seen_at", now)
    if not [a for a in group if a["at"] > fixed]:
        act["op"] = "hold"
        act["why"].append("every alert is older than the fix (landed %s)" % fixed)
        return
    act["op"] = "reopen"
    rec.pop("closed_seen_at", None)
    act["lane"] = lane_ok(st, rec, now, act["why"])


def group_prio(group):
    """The highest known priority of a fingerprint's alerts (the smallest
    number); 0, unknown, never wins over a known one."""
    return min((a["prio"] for a in group if a["prio"] > 0), default=0)


def raise_of(act, status, issues):
    """{from, to} when an open issue of no person's priority is milder than
    its alert's known priority (SPL-10195 part 6), else None."""
    info = (issues.get("prio") or {}).get(act["key"]) or {}
    p = info.get("p") or 0
    if (
        status in OPEN
        and not issues.get("cut")
        and info.get("m") is False
        and 0 < act["prio"] < p
    ):
        return {"from": p, "to": act["prio"]}
    return None


def decide(h, group, st, issues, now):
    first = group[0]
    rec = st["fps"].get(h) or {
        "fp": first["fp"],
        "key": "",
        "count": 0,
        "first_at": first["at"],
    }
    hub_at = (st.get("hub_lane_at") or {}).get(h, 0)
    if hub_at > (rec.get("last_lane_at") or 0):
        rec["last_lane_at"] = hub_at
    rec["count"] = rec.get("count", 0) + len(group)
    rec["last_at"] = group[-1]["at"]
    rec["key"] = rec.get("key") or (issues.get("hub") or {}).get(h, "")
    status = (issues.get(rec["key"]) or {}).get("status", "")
    act = {
        "fp": rec["fp"],
        "hash": h,
        "n": len(group),
        "count": rec["count"],
        "key": rec["key"],
        "src": first["src"],
        "text": group[-1]["text"],
        "topic": first["topic"],
        "topics": list(dict.fromkeys(a["topic"] for a in group if a["topic"])),
        "prio": group_prio(group),
        "refs": [a["ref"] for a in group],
        "lane": False,
        "why": [],
    }
    if rec["key"] and (status in OPEN or not status):
        # an unknown status (a hub read that failed) comments, never files twice
        act["op"] = "comment"
        act["raise"] = raise_of(act, status, issues)
    elif rec["key"] and status == "diss":
        # a dismissed issue mutes its fingerprint: a comment, never a new
        # issue or a lane (SPL-8128: SPL-8092 diss'd, re-filed prio 1)
        act["op"] = "comment"
        act["why"].append(
            "its issue %s is dismissed (diss): muted, no issue, no lane" % rec["key"]
        )
    elif rec["key"] and status == "done":
        closed_op(act, rec, group, issues[rec["key"]], st, now)
    else:
        # no issue: a new issue
        act["op"], act["key"], rec["key"] = "file", "", ""
        act["lane"] = lane_ok(st, rec, now, act["why"])
    if act["lane"]:
        rec["last_lane_at"] = now
        st["lanes"].append(now)
    st["fps"][h] = rec
    return act


def seed_lanes(st, issues, now):
    """The lanes the hub's issues record (another box's holder placed them):
    into the day's count and each fingerprint's last lane, once per
    fingerprint and lane (one tick places several lanes at the same NOW).
    hub_lane_at keeps the seeded lane of a fingerprint this state has no
    record of, for a day, so a second stale read does not count it again."""
    known = st.setdefault("hub_lane_at", {})
    for h, at in (issues.get("hub_lanes") or {}).items():
        if not isinstance(at, int) or now - at >= DAY_S:
            continue
        rec = st["fps"].get(h)
        if (rec and (rec.get("last_lane_at") or 0) >= at) or known.get(h, 0) >= at:
            continue
        st["lanes"].append(at)
        known[h] = at
        if rec:
            rec["last_lane_at"] = at
    st["hub_lane_at"] = {h: t for h, t in known.items() if now - t < DAY_S}


def plan(src_dir, state_path, now, issues_path):
    st = load_state(state_path)
    issues = json.loads(read(issues_path) or "{}")
    st["lanes"] = [t for t in st["lanes"] if now - t < DAY_S]
    seed_lanes(st, issues, now)
    actions, no, cut = [], [], []
    for h, group in fresh(collect(src_dir), st, since(src_dir), no).items():
        known = (st["fps"].get(h) or {}).get("key") or (issues.get("hub") or {}).get(h)
        if issues.get("cut") and not known:
            cut.append(h)
            continue
        actions.append(decide(h, group, st, issues, now))
        for a in group:
            st["seen"][a["ref"]] = a["at"]
    skipped = []
    for a in no:
        if a["no"] == "unread":
            why = "its opening post was not read: no sender or ts, read again next tick"
        else:
            # a member's post never turns into an alert: seen, not read again
            st["seen"][a["ref"]] = a["at"]
            why = "a %s post, not an alert" % a["no"]
        skipped.append({"topic": a["topic"], "why": why})
    st["seen"] = {r: t for r, t in st["seen"].items() if now - t < SEEN_KEEP_S}
    st["last_tick"] = now
    # the next window starts here; the tick moves it back when an action failed
    st["window_from"] = now
    return {"actions": actions, "skipped": skipped, "cut": cut, "state": st}


def topics(src_dir, state_path):
    """The fresh #alerts topics, before the opener check: the tick reads each
    one's posts into SRC_DIR/opener/ before keys and plan."""
    st = load_state(state_path)
    found = alerts_topics(read(os.path.join(src_dir, "alerts.json")))
    for group in fresh(found, st, since(src_dir)).values():
        for a in group:
            print(a["topic"])


def keys(src_dir, state_path):
    st = load_state(state_path)
    out, hub = set(), False
    for h, group in fresh(collect(src_dir), st, since(src_dir)).items():
        k = (st["fps"].get(h) or {}).get("key", "")
        if k:
            out.add(k)
        # no issue, or a known priority that may raise one: the hub's list
        if not k or group_prio(group) > 0:
            hub = True
    for k in sorted(out):
        print("key " + k)
    if hub:
        print("hub 1")


def main(argv):
    if len(argv) == 3 and argv[0] == "topics":
        topics(argv[1], argv[2])
        return 0
    if len(argv) == 3 and argv[0] == "keys":
        keys(argv[1], argv[2])
        return 0
    if len(argv) == 5 and argv[0] == "plan":
        print(json.dumps(plan(argv[1], argv[2], int(argv[3]), argv[4]), sort_keys=True))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
