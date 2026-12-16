#!/usr/bin/env python3
"""box-link-watch.py - the 7-min box link watcher (SPL-4816), the core of
do_spl_box_link_watch. It reads the hub's own logs, the received box logs,
the results dir and the process list. Its one write to the relay is the
SPL-5522 restart action (GW_RESTART_ACTION; unset = read-only on the relay).

For each box the hub serves (a dir under GW_ROOT with inbound/ and outbound/)
it raises ONE incident when one of these lasts longer than GW_LIMIT_MIN:
  a  a queued or sent bundle/command with no receipt (`delivered <name>`); a
     command also clears on its box START, its exit line or
     results/<id>/result.json; a bundle queued in outbound/launch/ with no
     `sent <name>` line and no file left there was withdrawn: no a (b19-01);
     one the relay moved to outbound/.archived-unsent/ is NOT withdrawn: it
     stays a, "archived unsent", until its receipt or a box log received
     after it was queued (SPL-8123)
  b  a box apply or command refused or timed out (a `box: deploy:` / `box:
     exec:` REFUSED / timed out line, or a command whose result exits non-zero
     with REFUSED / timed out in its output, or exit 124) with no later
     success of its kind (`box: deploy: APPLIED`, an exec `-> exit 0`); a
     request that `expired ...; nothing ran` is no refusal (the link
     delivered it and its result), so it is no b and plans no restart
  c  the box log not advancing: no <x>-log.box.* or <x>-log.*.rc<N>.log
     received for more than GW_QUIET_S, while a, b or d holds or a command
     runs on the box (a box quiet at night with nothing in flight is no
     incident); it counts from the later of the last box log received and the
     oldest of those
  d  the link down: no radiate process, or the hub log ended the session
ONE incident per box: one spool message (kind blocker) to the seat of the
topic that owns the box, listing every condition over the limit, and one more
(kind note) when none is left ("cleared after N min"). The state file keeps what
was sent, so a second run on the same state sends nothing.

Restart (SPL-5522): a box stuck longer than GW_RESTART_AFTER_S (600) has the
link's own restart action run, `<GW_RESTART_HOME>/run -a <GW_RESTART_ACTION>`
(box-local, never in this tree; no action = no restart), at most once per
GW_RESTART_EVERY_S (1800) per box, and ONE note "LINK RESTARTED" naming the
stuck conditions before it and those left after it. The STUCK and CLEARED
messages are unchanged. A dry run only plans it.

Workspace (SPL-4880): each topic names its workspace. A send to a seat or the
fallback on another machine goes through that workspace's desk only
(GW_RELAY <workspace>, as spool-send.sh's SPOOL_FLEET_RELAY_CMD), never
through lease.conf's LEASE_TENANT. A topic with no workspace, or a box with
no topic row, sends nothing cross-machine (SPOOL_FLEET_RELAY=0, a WARN): a
seat on this machine still gets it. The task is box-link-watch-<topic8>.

Environment (the action sets the defaults):
  GW_ROOT, GW_LOG_DIR, GW_LOG_GLOB, GW_RESULTS, GW_STATE, GW_LIMIT_MIN, GW_WINDOW_H,
  GW_QUIET_S, GW_TOPICS ("box=topic8/workspace,..."), GW_LANES_CMD,
  GW_FALLBACK, GW_SEND, GW_RELAY, GW_FROM, GW_PS_CMD, GW_RADIATE_RX,
  GW_RESTART_HOME, GW_RESTART_ACTION, GW_RESTART_AFTER_S, GW_RESTART_EVERY_S,
  GW_RESTART_TIMEOUT_S,
  GW_NOW (tests),
  DRY_RUN (1 = print the plan only)
A box with no topic row goes to GW_FALLBACK on task box-link-watch-<box>.
Exit: 0 ran, 1 a send failed (retried next run) or a box has no topic row,
2 usage.
"""

import calendar
import glob
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import time

ANSI = re.compile(r"\x1b\[[0-9;]*m")
LINE = re.compile(
    r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (\S+) \[[a-z][a-z0-9-]*\]\[@([^\]]+)\] \[\d+\] (.*)"
)
CMD_NAME = re.compile(r"^gr-cmd-(?:\d{8}T\d{6}Z-)?([0-9a-f]{12})\.zip$")
SECRETISH = re.compile(r"https?://\S+|\b(token|sig|signature|key)=\S+", re.I)
# A request that expired in the queue before the box took it: the link
# delivered it and returned its result, so it is no refusal (SPL-5896).
EXPIRED = re.compile(r"\bexpired\b.*\bnothing ran\b")


def env(name, default=""):
    return os.environ.get(name, default) or default


def ts_of(stamp, zone):
    """A hub log stamp: a UTC one is read as UTC whatever the cron's TZ."""
    t = time.strptime(stamp, "%Y-%m-%d %H:%M:%S")
    return (
        int(calendar.timegm(t)) if zone in ("UTC", "GMT", "Z") else int(time.mktime(t))
    )


def iso(epoch):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch))


def clean(text):
    """One evidence line: no colour, no URL or token, at most 300 chars."""
    return (
        SECRETISH.sub("<redacted>", ANSI.sub("", text)).replace("`", "'").strip()[:300]
    )


def boxes(root):
    out = []
    for d in sorted(glob.glob(os.path.join(root, "*"))):
        if os.path.isdir(os.path.join(d, "inbound")) and os.path.isdir(
            os.path.join(d, "outbound")
        ):
            out.append(os.path.basename(d))
    return out


def hub_lines(log_dir, root, box, since):
    """(epoch, text, raw) of the live hub log lines of BOX since SINCE, oldest
    first. Only logs that name <root>/<box>/ count: a relay test run logs
    into the same dir, but names its own temp queues."""
    mark = os.path.join(root, box) + "/"
    rows = []
    for f in sorted(glob.glob(os.path.join(log_dir, env("GW_LOG_GLOB", "*.out.log")))):
        try:
            if os.path.getmtime(f) < since:
                continue
            with open(f, encoding="utf-8", errors="replace") as fh:
                body = fh.read()
        except OSError:
            continue
        if mark not in body:
            continue
        for raw in ANSI.sub("", body).splitlines():
            m = LINE.search(raw)
            if m and m.group(3) == box:
                t = ts_of(m.group(1), m.group(2))
                if t >= since:
                    rows.append((t, m.group(4), raw))
    rows.sort(key=lambda r: r[0])
    return rows


def has_result(results, cid):
    return bool(results) and os.path.isfile(os.path.join(results, cid, "result.json"))


def result_refused(results, cid):
    text = ""
    for n in ("stdout.txt", "stderr.txt"):
        try:
            with open(
                os.path.join(results, cid, n), encoding="utf-8", errors="replace"
            ) as fh:
                text += fh.read()
        except OSError:
            pass
    for line in text.splitlines():
        if re.search(r"REFUSED|timed out|timeout", line) and not EXPIRED.search(line):
            return clean(line)
    return ""


# The relay's dir for bundles it gave up on unsent (its 10-min rule).
ARCHIVED_UNSENT = ".archived-unsent"


def pending_items(rows, results, launch=None, box_seen=0):
    """Condition a: key -> (since, what, evidence) of what is unreceipted.
    LAUNCH is the box's outbound/launch/ dir: a bundle queued there with no
    `sent` line and no file left there was withdrawn, never sent: no a. A
    `sent` line keeps it pending (the upload may run after the file left).
    A bundle in the sibling outbound/.archived-unsent/ was given up on, not
    withdrawn: it stays a ("archived unsent") until its receipt or until a
    box log is received after it was queued (BOX_SEEN > its since, SPL-8123)."""
    items, done, sent = {}, set(), set()
    for t, text, raw in rows:
        s = re.search(r"^sent (\S+) hub -> \S+ .*waiting for", text)
        if s:
            sent.add(s.group(1))
        m = (
            re.search(r"run-on-box: queued (gr-cmd-\S+\.zip)", text)
            or re.search(r"queued \S+/outbound/launch/(\S+\.zip)", text)
            or s
        )
        if m:
            if m.group(1) not in items:
                items[m.group(1)] = (t, clean(raw))
            continue
        m = re.search(r"^delivered (\S+) to ", text) or re.search(
            r"^outbound: (\S+) not sent: same content", text
        )
        if m:
            done.add(m.group(1))
            continue
        m = re.search(r"exec: request ([0-9a-f]{12}) (START|DONE|-> exit)", text)
        if m:
            done.add("cmd:" + m.group(1))
    out = {}
    for name, (t, ev) in items.items():
        cm = CMD_NAME.match(name)
        if name in done or (
            cm and ("cmd:" + cm.group(1) in done or has_result(results, cm.group(1)))
        ):
            continue
        unsent = not cm and name not in sent
        how = "queued, not sent" if unsent else "sent, no receipt"
        if unsent and launch and not os.path.exists(os.path.join(launch, name)):
            arch = os.path.join(os.path.dirname(launch), ARCHIVED_UNSENT, name)
            if not os.path.exists(arch) or box_seen > t:
                continue
            how = "archived unsent (outbound/%s/), no receipt" % ARCHIVED_UNSENT
        what = (
            ("command %s sent, no receipt and no result" % cm.group(1))
            if cm
            else ("bundle %s %s" % (name, how))
        )
        out["a:" + name] = (t, what, ev)
    return out


def running(rows, results):
    """Not an alert on its own: a command the box STARTed with no exit line and
    no result yet is work in flight, so a silent box log counts meanwhile."""
    started, ended = {}, set()
    for t, text, raw in rows:
        m = re.search(r"exec: request ([0-9a-f]{12}) (START|DONE|-> exit)", text)
        if m and m.group(2) == "START":
            started.setdefault(m.group(1), (t, clean(raw)))
        elif m:
            ended.add(m.group(1))
    return {
        "r:" + c: (t, "command %s running on the box" % c, ev)
        for c, (t, ev) in started.items()
        if c not in ended and not has_result(results, c)
    }


def refusal_kind(text, raw, results):
    """('deploy'|'exec'|'', evidence) for one hub line."""
    if re.search(r"^box: deploy: .*(REFUSED|refused|timed out)", text):
        return "deploy", raw
    if re.search(r"^box: exec: .*(REFUSED|refused|timed out)", text):
        return ("", raw) if EXPIRED.search(text) else ("exec", raw)
    m = re.search(r"^exec: request ([0-9a-f]{12}) -> exit ([1-9][0-9]*)", text)
    if m:
        why = result_refused(results, m.group(1)) or (
            "exit 124" if m.group(2) == "124" else ""
        )
        if why:
            return "exec", raw + " | " + why
    return "", raw


def refusals(rows, results):
    """Condition b: refusals with no later success of their kind."""
    out = {}
    for i, (t, text, raw) in enumerate(rows):
        kind, ev = refusal_kind(text, raw, results)
        if not kind:
            continue
        ok = (
            r"^box: deploy: APPLIED "
            if kind == "deploy"
            else r"^(box: )?exec: request \S+ (DONE .*)?-> exit 0\b"
        )
        if any(re.search(ok, later[1]) for later in rows[i + 1 :]):
            continue
        key = "b:%s:%s" % (kind, hashlib.sha1(raw.encode()).hexdigest()[:12])
        out[key] = (
            t,
            "box %s refused or timed out"
            % ("apply" if kind == "deploy" else "command"),
            clean(ev),
        )
    return out


# The box's logs, both name forms: <x>-log.box.* and the box's own
# <x>-log.<action>.<host>.<ts>.rc<N>.log (SPL-6490).
BOX_LOG_RX = r"\S+-log\.(box\.\S*|\S+\.rc\d+\.log)"


def box_log_seen(root, box, rows):
    """Condition c input: the newest received box log, (epoch, evidence)."""
    best, ev = 0, ""
    for f in glob.glob(os.path.join(root, box, "inbound", "*", "*-log.*")):
        if not re.fullmatch(BOX_LOG_RX, os.path.basename(f)):
            continue
        try:
            mt = int(os.path.getmtime(f))
        except OSError:
            continue
        if mt > best:
            best, ev = (
                mt,
                "newest box log file inbound/%s"
                % os.path.relpath(f, os.path.join(root, box, "inbound")),
            )
    for t, text, raw in rows:
        if t > best and re.match(r"received %s(\s|$)" % BOX_LOG_RX, text):
            best, ev = t, clean(raw)
    return best, ev


def link_down(rows, ps_out, radiate_rx):
    """Condition d: (True, evidence) when no radiate runs or the log ended it."""
    if not re.search(radiate_rx, ps_out, re.M):
        return True, "no process matches %s" % radiate_rx
    last_up = max(
        (t for t, x, _ in rows if x.startswith("radiating session ")), default=0
    )
    for t, text, raw in rows:
        if t >= last_up and re.search(
            r"^(interrupted: closing the session|session wiped:)", text
        ):
            return True, clean(raw)
    return False, ""


def conditions(box, now, inc=None):
    """INC is the open incident: while one is open the read reaches back to its
    start, so a line older than the window cannot clear it."""
    root, results = env("GW_ROOT"), env("GW_RESULTS")
    window = int(float(env("GW_WINDOW_H", "6")) * 3600)
    since = now - window
    if inc:
        since = min(since, int(inc["since"]) - 60)
    rows = hub_lines(env("GW_LOG_DIR"), root, box, since)
    seen, ev = box_log_seen(root, box, rows)
    cur = pending_items(
        rows, results, os.path.join(root, box, "outbound", "launch"), seen
    )
    cur.update(refusals(rows, results))
    cur.update(running(rows, results))
    if not seen:
        cur["c:box-log"] = (
            None,
            "no box log received in the last %s h" % env("GW_WINDOW_H", "6"),
            "no <x>-log.box.* or <x>-log.*.rc<N>.log under inbound/",
        )
    elif now - seen > int(env("GW_QUIET_S", "180")):
        cur["c:box-log"] = (
            seen,
            "the box log is not advancing (last received %s)" % iso(seen),
            ev,
        )
    ps_out = subprocess.run(
        shlex.split(env("GW_PS_CMD", "ps -eo args=")), capture_output=True, text=True
    ).stdout
    down, ev = link_down(rows, ps_out, env("GW_RADIATE_RX"))
    if down:
        cur["d:link"] = (None, "the relay link/session is down", ev)
    return cur


def seat_of(topic):
    """(to, why): the live seat of TOPIC from the lane map (the newest live row
    on that topic whose scope starts with `Seat`), else GW_FALLBACK."""
    try:
        out = subprocess.run(
            shlex.split(env("GW_LANES_CMD")),
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=120,
        ).stdout
        doc = json.loads(out or "{}")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        doc = {}
    rows = [
        r
        for r in doc.get("lanes", [])
        if r.get("state") == "live"
        and str(r.get("topic", "")).startswith(topic)
        and re.match(r"(?i)\W*seat\b", str(r.get("scope", "")))
    ]
    if rows:
        r = max(rows, key=lambda x: str(x.get("updated_at", "")))
        to = (
            "%s@%s" % (r["agent_id"], r["agent_box"])
            if r.get("agent_box")
            else r["agent_id"]
        )
        return to, "seat of topic %s" % topic
    return env(
        "GW_FALLBACK"
    ), "dispatch lease holder: no live seat row on topic %s" % topic


def send(to, kind, task, body, ws):
    """WS pins the cross-machine leg to that workspace's desk; empty = none."""
    run_env = dict(os.environ)
    run_env.pop("SPOOL_FLEET_RELAY_CMD", None)
    if ws:
        run_env["SPOOL_FLEET_RELAY_CMD"] = "bash %s %s" % (env("GW_RELAY"), ws)
    else:
        run_env["SPOOL_FLEET_RELAY"] = "0"
    cmd = [
        "bash",
        env("GW_SEND"),
        "--from",
        env("GW_FROM"),
        "--to",
        to,
        "--kind",
        kind,
        "--task",
        task,
        "--body",
        body,
    ]
    return (
        subprocess.run(cmd, capture_output=True, text=True, env=run_env).returncode == 0
    )


def restart_link(home, action):
    """(rc, last output line) of `<home>/run -a <action>`, run in HOME."""
    try:
        p = subprocess.run(
            [os.path.join(home, "run"), "-a", action],
            cwd=home,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=int(env("GW_RESTART_TIMEOUT_S", "300")),
        )
    except subprocess.TimeoutExpired:
        return 124, "timed out"
    except OSError as e:
        return 127, clean(str(e))
    lines = (p.stdout + p.stderr).strip().splitlines()
    return p.returncode, clean(lines[-1]) if lines else ""


def in_flight(conds):
    """(conds, quiet): the conditions an incident counts. A running command
    (r:*) has no condition of its own; a quiet box log (c:box-log) counts
    only while something is in flight, then since the oldest of those."""
    conds = dict(conds)
    quiet = conds.pop("c:box-log", None)
    busy = [conds.pop(k) for k in sorted(conds) if k.startswith("r:")]
    if quiet and (conds or busy):
        quiet["since"] = max(
            quiet["since"], min(c["since"] for c in list(conds.values()) + busy)
        )
        conds["c:box-log"] = quiet
    return conds, quiet


def write_state(path, state):
    """Atomic: a temp file, then os.replace. Raises OSError."""
    tmp = "%s.tmp.%d" % (path, os.getpid())
    try:
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(state, fh, indent=1, sort_keys=True)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


class Run:
    def __init__(self, path="", saved=None):
        self.path, self.saved = path, dict(saved or {})
        self.now = int(env("GW_NOW") or time.time())
        self.limit = int(float(env("GW_LIMIT_MIN", "7")) * 60)
        self.dry = env("DRY_RUN", "1") != "0"
        self.topics = {}
        for p in env("GW_TOPICS").split(","):
            if "=" in p:
                box, val = p.split("=", 1)
                topic, _, ws = val.partition("/")
                ok = re.match(r"^[a-z0-9][a-z0-9-]{0,31}$", ws) and env("GW_RELAY")
                self.topics[box] = (topic, ws if ok else "")
        self.seats, self.rc = {}, 0
        self.restart_after = int(env("GW_RESTART_AFTER_S", "600"))
        self.restart_every = int(env("GW_RESTART_EVERY_S", "1800"))

    def deliver(self, box, kind, body):
        """True when sent (never in a dry run)."""
        topic, ws = self.topics.get(box, ("", ""))
        if not topic:
            print("WARN box %s has no topic in GW_TOPICS: sent to the fallback" % box)
            self.rc = 1
            to = env("GW_FALLBACK")
            why = "dispatch lease holder: box %s has no topic row" % box
            task = "box-link-watch-" + box
        else:
            if topic not in self.seats:
                self.seats[topic] = seat_of(topic)
            (to, why), task = self.seats[topic], "box-link-watch-" + topic
        where = "workspace " + ws if ws else "this machine only"
        if not ws:
            print(
                "WARN box %s: no workspace for topic '%s' (topics.tsv column 3): "
                "nothing is sent to another machine, never through the lease's "
                "workspace" % (box, topic)
            )
            self.rc = 1
        if self.dry:
            print(
                "PLAN %s to %s (%s; %s) on %s: %s" % (kind, to, why, where, task, body)
            )
            return False
        if to and send(to, kind, task, body, ws):
            print("SENT %s to %s (%s; %s): %s" % (kind, to, why, where, body))
            return True
        print(
            "WARN the %s to '%s' did not send; retried next run: %s" % (kind, to, body)
        )
        self.rc = 1
        return False

    def box(self, box, old):
        """One incident per box: open (one blocker) when any condition is
        older than the limit, cleared (one note) when none is."""
        inc = old.get("incident")
        cur, conds = conditions(box, self.now, inc), {}
        for key, (since, what, ev) in sorted(cur.items()):
            prev = old.get("conds", {}).get(key, {})
            conds[key] = {
                "since": since or prev.get("since") or self.now,
                "what": what,
                "ev": ev,
            }
        conds, quiet = in_flight(conds)
        if quiet and "c:box-log" not in conds:
            print("INFO %s: %s, nothing in flight: no incident" % (box, quiet["what"]))
        for key in sorted(conds):
            print(
                "INFO %s %s: %s, %d min"
                % (
                    box,
                    key,
                    conds[key]["what"],
                    (self.now - conds[key]["since"]) // 60,
                )
            )
        stuck = [c for c in conds.values() if self.now - c["since"] > self.limit]
        if stuck and not inc:
            first = min(c["since"] for c in stuck)
            lines = "".join(
                "\n- %s, since %s (%d min). Evidence: `%s`"
                % (c["what"], iso(c["since"]), (self.now - c["since"]) // 60, c["ev"])
                for c in sorted(stuck, key=lambda c: c["since"])
            )
            body = (
                "LINK STUCK > %d min on box `%s` since %s:%s\nOwner order 7e8d02b4: alert the owner in the topic now. "
                "(do_spl_box_link_watch, SPL-4816: one message per incident, one more when it clears)"
                % (self.limit // 60, box, iso(first), lines)
            )
            if self.deliver(box, "blocker", body):
                inc = {
                    "since": first,
                    "alerted": self.now,
                    "what": "; ".join(c["what"] for c in stuck),
                }
        elif inc and not stuck:
            body = (
                "LINK CLEARED on box `%s` after %d min (stuck since %s: %s). (do_spl_box_link_watch, SPL-4816)"
                % (box, (self.now - inc["since"]) // 60, iso(inc["since"]), inc["what"])
            )
            if self.deliver(box, "note", body):
                inc = None
        if inc:
            print(
                "INFO %s: incident open since %s, alerted %s"
                % (box, iso(inc["since"]), iso(inc["alerted"]))
            )
        out = {"conds": conds, "incident": inc} if inc else {"conds": conds}
        last = self.restart(box, conds, inc, old.get("restarted"))
        if last:
            out["restarted"] = last
        return out

    def restart(self, box, conds, inc, last):
        """SPL-5522: run the link's restart action once the box is stuck
        longer than GW_RESTART_AFTER_S, at most once per GW_RESTART_EVERY_S.
        Returns the epoch of the last restart to keep (None = none yet)."""
        home, action = env("GW_RESTART_HOME"), env("GW_RESTART_ACTION")
        old = [c for c in conds.values() if self.now - c["since"] > self.restart_after]
        if not (old and home and action):
            return last
        if last and int(last) > self.now:
            last = self.now
        if last and self.now - int(last) < self.restart_every:
            print(
                "INFO %s: stuck, but the link was restarted at %s (< %d min ago): no restart"
                % (box, iso(int(last)), self.restart_every // 60)
            )
            return last
        first = min(c["since"] for c in old)
        before = "; ".join(c["what"] for c in sorted(old, key=lambda c: c["since"]))
        what = "`run -a %s` in the link checkout" % action
        if self.dry:
            print(
                "PLAN restart box %s: %s (stuck since %s: %s)"
                % (box, what, iso(first), before)
            )
            return last
        if not self.reserve(box):
            return last
        rc, tail = restart_link(home, action)
        left, _ = in_flight(
            {
                k: {"since": since or self.now, "what": w, "ev": ev}
                for k, (since, w, ev) in conditions(box, self.now, inc).items()
            }
        )
        after = "; ".join(left[k]["what"] for k in sorted(left)) or "no condition left"
        body = (
            "LINK RESTARTED on box `%s`: stuck %d min (since %s), ran %s -> exit %d%s.\n"
            "- before: %s\n- after: %s\n"
            "(do_spl_box_link_watch, SPL-5522: at most one restart per %d min)"
            % (
                box,
                (self.now - first) // 60,
                iso(first),
                what,
                rc,
                (": `%s`" % tail) if tail else "",
                before,
                after,
                self.restart_every // 60,
            )
        )
        print("INFO %s: restarted the link: exit %d" % (box, rc))
        self.deliver(box, "note", body)
        return self.now

    def reserve(self, box):
        """Record the restart in GW_STATE BEFORE it runs: a state dir that
        cannot be written (read-only, full) gives no restart, never one per
        run."""
        saved = dict(self.saved)
        saved[box] = dict(saved.get(box, {}), restarted=self.now)
        try:
            write_state(self.path, saved)
        except OSError as e:
            print(
                "WARN %s: stuck, but the restart could not be recorded in %s (%s): no restart"
                % (box, self.path, clean(str(e)))
            )
            self.rc = 1
            return False
        self.saved = saved
        return True


def main():
    path = env("GW_STATE")
    try:
        with open(path, encoding="utf-8") as fh:
            state = json.load(fh)
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict):
        state = {}
    run = Run(path, state)
    new_state = {b: run.box(b, state.get(b, {})) for b in boxes(env("GW_ROOT"))}
    if not new_state:
        print(
            "OK no relay box under %s: nothing to watch on this machine"
            % env("GW_ROOT")
        )
    if run.dry:
        print("OK DRY_RUN: nothing sent, no state written. Re-run with DRY_RUN=0.")
        return run.rc
    write_state(path, new_state)
    return run.rc


if __name__ == "__main__":
    for need in ("GW_ROOT", "GW_LOG_DIR", "GW_STATE", "GW_RADIATE_RX"):
        if not env(need):
            print("FATAL %s must be set" % need, file=sys.stderr)
            sys.exit(2)
    sys.exit(main())
