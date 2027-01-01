#!/usr/bin/env python3
"""agent-identity.py - the one identity map of the box's agents.

One record per agent, $SPOOL_ROOT/agents/<ID>.json, and an index.json whose
hash changes exactly when a record does. Every value comes from the agent's
PROCESS - its environment (SPOOL_AGENT_ID), its own session file or resume
argument, its cwd, its place in a tmux pane's process tree - never from a
window name or a registry row: those are what drifted (2026-10-01: windows
shifted names after every spawn; a reboot resumed seven neighbours' sessions).

Usage: agent-identity.py --dir DIR [--proc-root ROOT] CMD [ARGS]
  facts           the live facts, one JSON object per agent process; its
                  model is --model, grok's -m, or mistral's VIBE_ACTIVE_MODEL
  record [--apply] merge the live facts into the records; without --apply only
                  print what would change (PLAN), with it write (WRITE) and
                  refresh index.json. Idempotent: an unchanged record is not
                  rewritten and keeps its updated_at.
  check           the map vs the live box as one table; exit 1 on any drift
  reconcile [--tag T] [--apply]
                  record (written with --apply), then print one
                  RENAME<TAB>pane<TAB>old<TAB>new per agent window whose name
                  is not the one derived from its record; the caller renames
  set-title ID T  set ID's title (what riname does); reconcile then renames
  adopt ID PID    record ID from that ONE live pid, even while another live
                  process carries the same id (the hourly rotation's overlap,
                  spec 060 FR-006): pokes then reach the new session at once;
                  `record` keeps a conflicting id's record, so this one holds
  restore-plan [--since UTC] [--until UTC] [--ids "ID ..."] [--agent-user U]
                  the records a reboot restore starts again (RESTORE rows) and
                  the ones it refuses (REFUSE + reason); see the action.
                  Session '-': mistral continues its worktree's last session;
                  a role seat (c-001..g-003) starts fresh from its handoff.md
  hash            the hash of the records as they are on disk
  rename OLD NEW  move OLD's record to NEW.json with id NEW and re-hash
                  index.json (specs/061 FR-011); exit 1 no record, 3 NEW has one
  retire ID GEN   move ID's record to retired/<ID>.<GEN>.json, stamp its
                  retired_at, and re-hash index.json (specs/061 3.6); exit 1
                  when there is no record
  alive ID        print the pid and exit 0 when ID's record names a live process
                  that still IS that agent: the pid exists with the recorded start
                  time, is that agent's CLI (argv, else comm), and carries
                  SPOOL_AGENT_ID=ID (or the legacy id renamed to ID). A reader that cannot wait for the next record
                  (the dispatch lease) falls back to its own /proc walk.

stdin (facts, record, check): the tmux panes, one per line,
  session<TAB>window_id<TAB>pane_id<TAB>pane_pid<TAB>window_name

A renamed agent (specs/061 FR-011: $SPOOL_ROOT/<old> is a link to <new> and
agent-id-aliases.tsv maps old to new) is read as its NEW id although its
environment still carries the old one.

A record outlives its process: alive turns false and session_id / worktree
stay, so a restore can start that session again under its own id.
"""

import argparse
import calendar
import glob
import hashlib
import subprocess
import json
import os
import pwd
import re
import sys
import tempfile
import time
import urllib.parse

KINDS = ("claude", "grok", "agy", "qwen", "mistral")
# A CLI whose binary is not named after its kind (specs/110: mistral runs vibe).
# vibe renames itself "Vibe CLI" with setproctitle (cmdline AND comm): read
# by that name only, a live m- seat was never recorded nor adopted (drill 6).
BIN_KIND = {"vibe": "mistral", "Vibe CLI": "mistral"}
LOADERS = ("node", "nodejs", "bun", "deno")
# A python entry-point script (pipx / uv tool, as vibe is) runs as
# `python3.13 <bin dir>/vibe ...`: its argv[1] names the CLI.
PY_LOADER = re.compile(r"^python[0-9.]*$")
# The agent id grammar of lib/spool-env.inc.sh (specs/061): c-004, and the
# legacy CLE-07 that readers keep accepting (history keeps it).
AGENT_ID = r"(?:[acgmq]-[0-9]{3}|(?:CLE|GRK|AGY|QWN)-[0-9]+)"
ID_RE = re.compile(r"^" + AGENT_ID + r"$")
NAME_ID_RE = re.compile(r"(?<![A-Za-z0-9])(" + AGENT_ID + r")(?![0-9])")
# A role seat (spool-env.inc.sh SPL_ROLE_SEAT_RX, and its legacy form).
ROLE_SEAT_RE = re.compile(r"^(?:[acgmq]-00[1-3]|(?:CLE|GRK|AGY|QWN)-00[1-3])$")
BADGES = (">", "?", "!")
VOLATILE = ("updated_at",)  # never part of the hash, never a reason to rewrite
FIELDS = (
    "v",
    "id",
    "kind",
    "session_id",
    "session_name",
    "worktree",
    "title",
    "model",
    "permission_mode",
    "user",
    "pid",
    "proc_start",
    "tmux_session",
    "window_id",
    "pane_id",
    "alive",
    "updated_at",
)


# specs/061 FR-011: a renamed agent keeps its legacy id in its process
# environment (SPOOL_AGENT_ID=CLE-77975) until it restarts. Its record, window
# name and liveness follow the NEW id once the rename has run, which leaves
# $SPOOL_ROOT/<old> as a link to <new>: the alias table's row counts only
# then, so a mapped but not yet renamed agent keeps its old id everywhere.
RENAMED = {}

# The spool root this map belongs to (the parent of --dir), set by main().
# facts() walks ALL of /proc, so the box's per-minute record also met the CI
# runner's fake agents (argv[0] claude, SPOOL_AGENT_ID=CLE-72, read through the
# owner hop) and filed them into the live map (sat, 2026-10-09: CLE-10..72).
# A process belongs here only when its own SPOOL_ROOT is unset or this root,
# and a test's process (SPOOL_TEST=1) only in a map written under SPOOL_TEST.
MAP_ROOT = ""


def load_renamed(agents_dir):
    root = os.path.dirname(os.path.abspath(agents_dir))
    out = {}
    try:
        with open(os.path.join(root, "agent-id-aliases.tsv")) as fh:
            for line in fh:
                cols = line.rstrip("\n").split("\t")
                if (
                    len(cols) >= 2
                    and ID_RE.match(cols[0])
                    and ID_RE.match(cols[1])
                    and os.path.islink(os.path.join(root, cols[0]))
                ):
                    out[cols[0]] = cols[1]
    except OSError:
        pass
    return out


def renamed(aid):
    return RENAMED.get(aid, aid)


class Proc:
    def __init__(self, root):
        self.root = root
        # A process of ANOTHER user keeps its environ, cwd and home unreadable
        # to us. Ask that user for that one file (sudo -n -u <owner>, least
        # privilege, never root), only on a permission error, only on the real
        # /proc. AI_OWNER_HOP=0 turns it off.
        self.hop = (
            os.environ.get("AI_OWNER_HOP", "1") != "0"
            and os.path.realpath(root) == "/proc"
        )

    def as_owner(self, pid, argv):
        """stdout of ARGV run as the user PID runs as (b"" on any failure)."""
        if not self.hop:
            return b""
        uid = self.uid(pid)
        if uid is None or uid == os.getuid():
            return b""
        try:
            r = subprocess.run(
                ["sudo", "-n", "-u", user_of(uid)] + argv,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
            return r.stdout if r.returncode == 0 else b""
        except (OSError, subprocess.SubprocessError):
            return b""

    def read(self, pid, name, binary=False):
        path = os.path.join(self.root, str(pid), name)
        try:
            with open(path, "rb" if binary else "r") as fh:
                return fh.read()
        except PermissionError:
            out = self.as_owner(pid, ["cat", path])
            return out if binary else out.decode("utf-8", "replace")
        except OSError:
            return b"" if binary else ""

    def read_file(self, pid, path):
        """A file in the process owner's space (its home's session file)."""
        try:
            with open(path) as fh:
                return fh.read()
        except PermissionError:
            return self.as_owner(pid, ["cat", path]).decode("utf-8", "replace")
        except OSError:
            return ""

    def first_line(self, pid, path):
        """Line 1 of a file in the process owner's space, never the rest."""
        try:
            with open(path) as fh:
                return fh.readline()
        except PermissionError:
            return self.as_owner(pid, ["head", "-n", "1", path]).decode(
                "utf-8", "replace"
            )
        except (OSError, ValueError):
            return ""

    def argv(self, pid):
        return [
            a.decode("utf-8", "replace")
            for a in self.read(pid, "cmdline", True).split(b"\0")
            if a
        ]

    def environ(self, pid):
        env = {}
        for kv in self.read(pid, "environ", True).split(b"\0"):
            k, sep, v = kv.decode("utf-8", "replace").partition("=")
            if sep:
                env[k] = v
        return env

    def stat(self, pid):
        """(ppid, start) from /proc/<pid>/stat, parsed past the comm."""
        s = self.read(pid, "stat")
        try:
            rest = s[s.rindex(")") + 2 :].split()
            return rest[1], rest[19]
        except (ValueError, IndexError):
            return "", ""

    def uid(self, pid):
        for line in self.read(pid, "status").splitlines():
            if line.startswith("Uid:"):
                try:
                    return int(line.split()[1])
                except (IndexError, ValueError):
                    return None
        return None

    def cwd(self, pid):
        path = os.path.join(self.root, str(pid), "cwd")
        try:
            return os.readlink(path)
        except PermissionError:
            return (
                self.as_owner(pid, ["readlink", path])
                .decode("utf-8", "replace")
                .strip()
            )
        except OSError:
            return ""

    def pids(self):
        try:
            return sorted((d for d in os.listdir(self.root) if d.isdigit()), key=int)
        except OSError:
            return []

    def boot_time(self):
        """The boot time (btime of <root>/stat, epoch seconds), or None."""
        try:
            with open(os.path.join(self.root, "stat")) as fh:
                for line in fh:
                    if line.startswith("btime "):
                        return int(line.split()[1])
        except (OSError, ValueError, IndexError):
            pass
        return None

    def started(self, start):
        """The epoch second a process with stat start START (clock ticks since
        boot) started, or None."""
        bt = self.boot_time()
        try:
            return (
                bt + int(start) / os.sysconf("SC_CLK_TCK") if bt is not None else None
            )
        except (ValueError, OSError):
            return None

    def summaries(self, pid, d):
        """Every <d>/<sid>/summary.json, as the process owner when D is closed to us."""
        try:
            return [
                os.path.join(d, n, "summary.json")
                for n in sorted(os.listdir(d))
                if os.path.isfile(os.path.join(d, n, "summary.json"))
            ]
        except PermissionError:
            out = self.as_owner(
                pid,
                [
                    "find",
                    d,
                    "-mindepth",
                    "2",
                    "-maxdepth",
                    "2",
                    "-name",
                    "summary.json",
                ],
            )
            return sorted(x for x in out.decode("utf-8", "replace").splitlines() if x)
        except OSError:
            return []


def kind_of(argv):
    if not argv:
        return ""
    base = os.path.basename(argv[0]).rstrip()
    if base in LOADERS or base.startswith("ld-linux") or PY_LOADER.match(base):
        base = os.path.basename(argv[1]) if len(argv) > 1 else ""
    base = BIN_KIND.get(base, base)
    return base if base in KINDS else ""


def flag(argv, name):
    for i, a in enumerate(argv[:-1]):
        if a == name:
            return argv[i + 1]
        if a.startswith(name + "="):
            return a.split("=", 1)[1]
    if argv and argv[-1].startswith(name + "="):
        return argv[-1].split("=", 1)[1]
    return ""


def model_of(kind, argv, env):
    """The model an agent CLI runs (spec 184 row I1). Usage: model_of(kind,
    argv, env) -> the model or "". `--model` first (claude, grok, and what the
    spawn passes); then grok's short `-m`; then, for mistral, the process env
    VIBE_ACTIVE_MODEL (vibe has no model flag, spec 184 7.1.3)."""
    m = flag(argv, "--model")
    if not m and kind == "grok":
        m = flag(argv, "-m")
    if not m and kind == "mistral":
        m = env.get("VIBE_ACTIVE_MODEL", "")
    return m


def user_of(uid):
    try:
        return pwd.getpwuid(uid).pw_name if uid is not None else ""
    except KeyError:
        return str(uid)


def homes(proc, pid, env):
    out = []
    if env.get("HOME"):
        out.append(env["HOME"])
    uid = proc.uid(pid)
    if uid is not None:
        try:
            h = pwd.getpwuid(uid).pw_dir
            if h not in out:
                out.append(h)
        except KeyError:
            pass
    return out


def claude_session(proc, pid, env, start):
    """(session_id, cwd, name) from the process's own ~/.claude/sessions/<pid>.json,
    refusing a file a recycled pid inherited (procStart must match). name is
    the session's title (--name, /rename)."""
    for h in homes(proc, pid, env):
        try:
            d = json.loads(
                proc.read_file(
                    pid, os.path.join(h, ".claude", "sessions", "%s.json" % pid)
                )
                or "null"
            )
        except ValueError:
            continue
        if not isinstance(d, dict):
            continue
        want = str(d.get("procStart", "") or "")
        if want and want != start:
            continue
        if d.get("sessionId"):
            return (
                str(d["sessionId"]),
                str(d.get("cwd", "") or ""),
                str(d.get("name", "") or ""),
            )
    return "", "", ""


def iso_epoch(v):
    """'2026-10-18T03:20:51.645327664Z' -> epoch seconds, or None."""
    try:
        return calendar.timegm(time.strptime(str(v)[:19], "%Y-%m-%dT%H:%M:%S"))
    except (TypeError, ValueError):
        return None


def grok_session(proc, pid, env, start, cwd, argv):
    """The session a grok process runs, from grok's own store,
    <GROK_HOME or ~/.grok>/sessions/<cwd, url-encoded>/<sid>/summary.json:
    a fresh `grok` carries no session flag, so its argv names none (sat
    2026-10-18: every g- record had session_id null and the boot restore
    refused g-002 and g-003). Of the sessions of ITS cwd, the newest one
    created since the process started; with --continue / -c (it resumed the
    directory's latest) the newest of all. Nothing else is a guess: ''."""
    if not cwd or cwd.endswith(" (deleted)"):
        return ""
    t0 = proc.started(start)
    cont = "--continue" in argv or "-c" in argv
    if t0 is None and not cont:
        return ""
    enc = urllib.parse.quote(cwd, safe="")
    bases = [env["GROK_HOME"]] if env.get("GROK_HOME") else []
    bases += [os.path.join(h, ".grok") for h in homes(proc, pid, env)]
    for base in bases:
        best = None
        for path in proc.summaries(pid, os.path.join(base, "sessions", enc)):
            try:
                d = json.loads(proc.read_file(pid, path) or "null")
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            info = d.get("info") or {}
            sid = str(info.get("id") or "")
            if not sid or sid != os.path.basename(os.path.dirname(path)):
                continue
            if info.get("cwd") and os.path.normpath(
                str(info["cwd"])
            ) != os.path.normpath(cwd):
                continue
            made = iso_epoch(d.get("created_at"))
            # 5 s: grok's clock and the stat tick are rounded differently.
            if not cont and (made is None or made < t0 - 5):
                continue
            key = (str(d.get("updated_at") or d.get("created_at") or ""), sid)
            if best is None or key > best:
                best = key
        if best:
            return best[1]
    return ""


def agy_session(proc, pid, env, start, cwd):
    """The conversation a fresh agy process runs (no --conversation in its
    argv; SPL-10376: three reviewers stayed down after a boot, session_id
    null). Two facts of agy's own store, ~/.gemini/antigravity-cli, must
    agree: cache/last_conversations.json names it for the process's cwd, and
    line 1 of its transcript is THIS id's seed prompt, created since the
    process started (ids and worktrees are used again). Else a guess: ''."""
    t0 = proc.started(start)
    aid = env.get("SPOOL_AGENT_ID", "") or env.get("MCP_BOT_AGENT_ID", "")
    if t0 is None or not aid or not cwd or cwd.endswith(" (deleted)"):
        return ""
    seed = os.path.join(env.get("SPOOL_ROOT") or MAP_ROOT, aid, "lifetime/prompt.txt")
    for h in homes(proc, pid, env):
        base = os.path.join(h, ".gemini", "antigravity-cli")
        logs = ".system_generated/logs/transcript_full.jsonl"
        try:
            rows = json.loads(
                proc.read_file(pid, os.path.join(base, "cache/last_conversations.json"))
                or "{}"
            )
            conv = str(rows.get(cwd) or "")
            if not re.match(r"^[A-Za-z0-9_-]+\Z", conv):
                continue
            d = json.loads(
                proc.first_line(pid, os.path.join(base, "brain", conv, logs)) or "{}"
            )
            made, text = iso_epoch(d.get("created_at")), str(d.get("content") or "")
        except (AttributeError, ValueError):
            continue
        # 5 s: as grok_session, the two clocks are rounded differently.
        if (
            d.get("type") == "USER_INPUT"
            and seed in text.split()
            and made is not None
            and made >= t0 - 5
        ):
            return conv
    return ""


# "<ID>@<box>" at the head of a name: the box is display (specs/058).
AT_BOX = re.compile(
    r"^((?:[acgmq]-[0-9]{3}|[A-Z]{2,4}-[0-9]+))@[a-z0-9][a-z0-9-]{0,31}(?= |$)"
)


def strip_name(name):
    """'tag: CLE-07 > some title' -> ('CLE-07', 'some title'); no id -> ('', name)."""
    n = name
    m = re.match(r"^[A-Za-z0-9][A-Za-z0-9._-]*: (.*)$", n)  # the box tag (display only)
    if m:
        n = m.group(1)
    if n[:2] in ("> ", "? ", "! "):  # a badge an older writer put first
        n = n[2:]
    n = AT_BOX.sub(r"\1", n)  # "CLE-07@sat" (specs/058)
    m = re.match(r"^(" + AGENT_ID + r")(?: (.*))?$", n)
    if not m:
        return "", name
    rest = m.group(2) or ""
    if rest in BADGES:
        rest = ""
    elif rest[:2] in ("> ", "? ", "! "):
        rest = rest[2:]
    return m.group(1), rest.strip()


def read_panes(stream):
    panes = []
    for line in stream:
        f = line.rstrip("\n").split("\t")
        if len(f) >= 5 and f[3].isdigit():
            panes.append(
                {
                    "session": f[0],
                    "window_id": f[1],
                    "pane_id": f[2],
                    "pane_pid": f[3],
                    "name": f[4],
                }
            )
    return panes


def walk_up(p, parents, members):
    """The first of p and its ancestors that is in members, else None."""
    seen = set()
    while p and p not in seen and p != "0":
        seen.add(p)
        if p in members:
            return p
        p = parents.get(p, "")
    return None


def hosted_lane(aid, kind, proot, user, pane):
    """An agy lane of a workspace hosted on this box works in its own OS
    user's spool root, <home>/spool (spec 159 5.3). It is ours only when its
    pane on the box's tmux is named for the id: that user cannot set that."""
    return (
        kind == "agy"
        and pane is not None
        and strip_name(pane["name"])[0] == aid
        and bool(user_home(user))
        and os.path.realpath(proot)
        == os.path.realpath(os.path.join(user_home(user), "spool"))
    )


def skip_reason(aid, env, kind="", user="", pane=None):
    """Why an outermost agent process is left out of the facts; '' = kept."""
    if not ID_RE.match(aid):
        return "its environment carries no agent id (unreadable, or not a fleet agent)"
    proot = env.get("SPOOL_ROOT", "")
    if (
        MAP_ROOT
        and proot
        and os.path.realpath(proot) != os.path.realpath(MAP_ROOT)
        and not hosted_lane(aid, kind, proot, user, pane)
    ):
        return "%s belongs to spool root %s, not %s" % (aid, proot, MAP_ROOT)
    if env.get("SPOOL_TEST") == "1" and os.environ.get("SPOOL_TEST") != "1":
        return "%s is a test's process (SPOOL_TEST=1)" % aid
    return ""


def session_of(proc, pid, kind, env, start, argv):
    """(session id, cwd, session name) of one agent process."""
    sid, cwd, sname = "", "", ""
    if kind == "claude":
        sid, cwd, sname = claude_session(proc, pid, env, start)
    if not sid:
        sid = (
            flag(argv, "--session-id")
            or flag(argv, "--resume")
            or flag(argv, "--conversation")
        )
    cwd = cwd or proc.cwd(pid)
    if not sid and kind == "grok":
        sid = grok_session(proc, pid, env, start, cwd, argv)
    if not sid and kind == "agy":
        sid = agy_session(proc, pid, env, start, cwd)
    return sid, cwd, sname


def facts(proc, panes):
    """One dict per live agent process whose id the process itself carries.
    Returns (facts, skipped) - skipped names each agent process left out and why."""
    by_pid = {p["pane_pid"]: p for p in panes}
    agents, parents = {}, {}
    for pid in proc.pids():
        k = kind_of(proc.argv(pid))
        ppid, start = proc.stat(pid)
        parents[pid] = ppid
        if k:
            agents[pid] = (k, start)
    out, skipped = [], []
    for pid, (kind, start) in agents.items():
        # Only the outermost agent process of a tree (a CLI may run helpers
        # under the same argv[0]).
        if walk_up(parents.get(pid, ""), parents, agents) is not None:
            continue
        argv, env = proc.argv(pid), proc.environ(pid)
        aid = renamed(env.get("SPOOL_AGENT_ID", "") or env.get("MCP_BOT_AGENT_ID", ""))
        p = walk_up(pid, parents, by_pid)
        pane = by_pid[p] if p is not None else None
        user = user_of(proc.uid(pid))
        why = skip_reason(aid, env, kind, user, pane)
        if why:
            skipped.append((pid, kind, why))
            continue
        sid, cwd, sname = session_of(proc, pid, kind, env, start, argv)
        perm = flag(argv, "--permission-mode") or (
            "bypassPermissions" if "--dangerously-skip-permissions" in argv else ""
        )
        out.append(
            {
                "id": aid,
                "kind": kind,
                "session_id": sid or None,
                "worktree": cwd or None,
                "model": model_of(kind, argv, env) or None,
                "permission_mode": perm or None,
                "user": user,
                "pid": int(pid),
                "proc_start": start,
                "tmux_session": pane["session"] if pane else None,
                "window_id": pane["window_id"] if pane else None,
                "pane_id": pane["pane_id"] if pane else None,
                "window_name": pane["name"] if pane else None,
                "session_name": sname or None,
            }
        )
    return out, skipped


def load(d):
    recs = {}
    try:
        names = os.listdir(d)
    except OSError:
        return recs
    for n in names:
        if not n.endswith(".json") or n == "index.json":
            continue
        try:
            with open(os.path.join(d, n)) as fh:
                r = json.load(fh)
        except (OSError, ValueError):
            continue
        if (
            isinstance(r, dict)
            and ID_RE.match(str(r.get("id", "")))
            and n == r["id"] + ".json"
        ):
            recs[r["id"]] = r
    return recs


def retired_procs(d):
    """({(id, pid, proc_start)}, {id: newest retired_at epoch}) of the records
    retire moved to retired/."""
    out, when = set(), {}
    rdir = os.path.join(d, "retired")
    try:
        names = os.listdir(rdir)
    except OSError:
        return out, when
    for n in names:
        try:
            with open(os.path.join(rdir, n)) as fh:
                r = json.load(fh)
        except (OSError, ValueError):
            continue
        if not isinstance(r, dict):
            continue
        aid = str(r.get("id"))
        if r.get("pid") and r.get("proc_start"):
            out.add((aid, str(r["pid"]), str(r["proc_start"])))
        at = iso_epoch(r.get("retired_at"))
        if at is not None and at > when.get(aid, -1):
            when[aid] = at
    return out, when


def retired_old(f, gone, when, proc):
    """True when live fact f is a retired id's old process: the very pid and
    start time of its retired record (SPL-7931), or any process carrying the
    id that started before the id's latest retire (SPL-8882: the record named
    the outer CLI, a helper under it with the same id outlived the close and,
    now outermost, came back alive=true under its own pid)."""
    if (f["id"], str(f["pid"]), str(f["proc_start"])) in gone:
        return True
    at = when.get(f["id"])
    began = proc.started(f["proc_start"]) if at is not None else None
    return began is not None and began < at


def drop_retired(live, skipped, d, proc):
    """A retired id's old process, still running, is never recorded again
    (SPL-7931, SPL-8882): c-018 was retired at 01:37Z, its process outlived
    the window, and the next pass wrote it back alive=true at 01:38Z for the
    boot restore to start again. A seat that started on the id after its
    retire (the id reused) is recorded as ever."""
    gone, when = retired_procs(d)
    kept = []
    for f in live:
        if retired_old(f, gone, when, proc):
            skipped.append(
                (
                    f["pid"],
                    f["kind"],
                    "%s is retired; this is its old process" % f["id"],
                )
            )
            continue
        kept.append(f)
    return kept


# The kind an id belongs to, by its letter (new) or prefix (legacy): the rule
# of spl_kind_of_agent_id in lib/spool-env.inc.sh.
ID_KIND = {
    "c": "claude",
    "g": "grok",
    "a": "agy",
    "q": "qwen",
    "m": "mistral",
    "CLE": "claude",
    "GRK": "grok",
    "AGY": "agy",
    "QWN": "qwen",
}


def id_kind(aid):
    return ID_KIND.get(aid.split("-", 1)[0], "")


def old_running(old, proc):
    """True when OLD's own process still runs: its pid with its start time."""
    if not old or not old.get("pid"):
        return False
    _, start = proc.stat(str(old["pid"]))
    return bool(start) and start == str(old.get("proc_start") or "")


def held_by_other(old, f, proc, seen):
    """True when OLD's own process still runs and is not f's: the record's
    seat is alive, f only carries its id. A seat process this pass read itself
    (SEEN, its pids) is merge()'s CONFLICT instead."""
    if not old or str(old.get("pid")) in seen or str(old.get("pid")) == str(f["pid"]):
        return False
    return old_running(old, proc)


def intruder_reason(f, old, proc, seen, adopt=False):
    """Why fact f may not write its id's record; '' = it may (SPL-8464)."""
    want = id_kind(f["id"])
    if want and f["kind"] != want:
        return "%s is a %s id, this process is %s: an inherited SPOOL_AGENT_ID" % (
            f["id"],
            want,
            f["kind"],
        )
    if not adopt and held_by_other(old, f, proc, seen):
        return (
            "%s's record names live pid %s (%s); this process only carries its id"
            % (
                f["id"],
                old["pid"],
                old.get("kind") or "?",
            )
        )
    return ""


def drop_intruders(live, skipped, recs, proc, d, adopt=False):
    """A process that merely carries another seat's id never writes its record
    (SPL-8464, deb 2026-12-17/18): a bare agy started by hand in c-001's scratch
    tmux session inherited SPOOL_AGENT_ID=c-001 and the pass wrote
    agents/c-001.json as kind=agy, so the boot restore could not resume the
    seat. Refused: a kind that is not its id's vendor letter, and (outside
    adopt) any pid while the record's own process still runs. Returns (kept,
    held ids): a refused id whose seat process still runs keeps its record as
    it is (a dead seat's turns alive=false, as ever); each refusal is logged
    to <d>/refused.log (once per id and pid; not by a dry run, d=None), since
    the tmux hooks drop the pass's output."""
    kept, held = [], set()
    seen = {str(f["pid"]) for f in live}
    for f in live:
        why = intruder_reason(f, recs.get(f["id"]), proc, seen, adopt)
        if not why:
            kept.append(f)
            continue
        if old_running(recs.get(f["id"]), proc):
            held.add(f["id"])
        skipped.append((f["pid"], f["kind"], "REFUSED write: " + why))
        if d:
            log_refusal(d, f, why)
    return kept, held


def log_refusal(d, f, why):
    """One line per id and pid in <d>/refused.log: the per-minute pass would
    repeat it for as long as the process lives."""
    path, key = (
        os.path.join(d, "refused.log"),
        " REFUSED %s pid %s " % (f["id"], f["pid"]),
    )
    try:
        with open(path) as fh:
            if any(key in line for line in fh):
                return
    except OSError:
        pass
    try:
        os.makedirs(d, exist_ok=True)
        with open(path, "a") as fh:
            fh.write(
                "%s%s(%s, cwd %s): %s\n"
                % (now_utc(), key, f["kind"], f.get("worktree"), why)
            )
    except OSError:
        pass


def canon(r):
    return json.dumps(
        {k: r.get(k) for k in FIELDS if k not in VOLATILE},
        sort_keys=True,
        separators=(",", ":"),
    )


def map_hash(recs):
    h = hashlib.sha256()
    for i in sorted(recs):
        h.update(canon(recs[i]).encode())
        h.update(b"\n")
    return "sha256:" + h.hexdigest()


def write_json(path, obj):
    d = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(prefix=".tmp.", dir=d)
    try:
        with os.fdopen(fd, "w") as fh:
            json.dump(obj, fh, indent=1, sort_keys=True)
            fh.write("\n")
        os.chmod(tmp, 0o664)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def now_utc():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def merged_title(i, old, f):
    """The title is what a human named the work: the session's own name
    (/rename, --name) with any tag and id stripped - the id in it is ignored,
    the record's id comes from the environment. Else the record's title; else,
    once, the window name when it carries this same id."""
    title = (old or {}).get("title")
    # ... only when that session name CHANGED since the last record:
    # a title set by riname (set-title) is not undone on every pass by
    # a session name nobody touched since.
    if f.get("session_name") and f["session_name"] != (old or {}).get("session_name"):
        nid, t = strip_name(f["session_name"])
        t = (
            t
            if nid
            else re.sub(r"^[A-Za-z0-9][A-Za-z0-9._-]*: ", "", f["session_name"]).strip()
        )
        if t:
            title = t
    if title is None:
        nid, t = strip_name(f.get("window_name") or "")
        title = t if nid == i else ""
    return title


def live_record(i, old, f):
    """The record of id i, carried by the one live process f."""
    r = dict(old or {})
    title = merged_title(i, old, f)
    r.update(
        {
            k: f[k]
            for k in (
                "id",
                "kind",
                "session_id",
                "session_name",
                "worktree",
                "model",
                "permission_mode",
                "user",
                "pid",
                "proc_start",
                "tmux_session",
                "window_id",
                "pane_id",
            )
        }
    )
    # A pass that could not read the session store this time (the
    # owner hop timed out) keeps what an earlier pass read from the
    # SAME process: the session of a live process does not change.
    if (
        not r.get("session_id")
        and (old or {}).get("session_id")
        and old.get("pid") == f["pid"]
        and old.get("proc_start") == f["proc_start"]
    ):
        r["session_id"] = old["session_id"]
    r["title"] = title
    r["alive"] = True
    return r


def merge(recs, live, held=()):
    """The records as they should be: (new_records, changes, conflicts).
    changes: [(id, [changed fields])]; conflicts: {id: [pids]} - an id two live
    processes carry is never recorded (which one is the agent is unknowable).
    A held id (drop_intruders) with no other live process keeps its record
    exactly as it is."""
    per_id = {}
    for f in live:
        per_id.setdefault(f["id"], []).append(f)
    conflicts = {
        i: sorted(x["pid"] for x in fs) for i, fs in per_id.items() if len(fs) > 1
    }
    new, changes = {}, []
    for i in sorted(set(recs) | set(per_id)):
        old = recs.get(i)
        if i in conflicts or (i in held and i not in per_id):
            if old:
                new[i] = old
            continue
        if i in per_id:
            r = live_record(i, old, per_id[i][0])
        else:
            r = dict(old)
            r["alive"] = False
        r["v"] = 1
        if old is None or canon(old) != canon(r):
            diff = [
                k
                for k in FIELDS
                if k not in VOLATILE and (old or {}).get(k) != r.get(k)
            ]
            r["updated_at"] = now_utc()
            changes.append((i, diff))
        new[i] = r
    return new, changes, conflicts


def cmd_record(args, proc):
    live, skipped = facts(proc, read_panes(sys.stdin))
    live = drop_retired(live, skipped, args.dir, proc)
    recs = load(args.dir)
    live, held = drop_intruders(
        live, skipped, recs, proc, args.dir if args.apply else None
    )
    new, changes, conflicts = merge(recs, live, held)
    verb = "WRITE" if args.apply else "PLAN"
    for pid, kind, why in skipped:
        print("SKIP pid %s (%s): %s" % (pid, kind, why))
    for i, pids in sorted(conflicts.items()):
        print(
            "CONFLICT %s: carried by %d live processes (pids %s) - not recorded"
            % (i, len(pids), " ".join(map(str, pids)))
        )
    for i, diff in changes:
        print("%s %s: %s" % (verb, i, ", ".join(diff) if diff else "new"))
    if args.apply:
        os.makedirs(args.dir, exist_ok=True)
        for i, _ in changes:
            write_json(
                os.path.join(args.dir, i + ".json"), {k: new[i].get(k) for k in FIELDS}
            )
        write_json(
            os.path.join(args.dir, "index.json"),
            {
                "v": 1,
                "hash": map_hash(load(args.dir)),
                "records": len(new),
                "reconciled_at": now_utc(),
            },
        )
    print(
        "%s: %d live agent(s), %d record(s), %d change(s), %d conflict(s), %d skipped"
        % (
            "record" if args.apply else "record (dry run)",
            len(live),
            len(new),
            len(changes),
            len(conflicts),
            len(skipped),
        )
    )
    return 0


def cmd_check(args, proc):
    panes = read_panes(sys.stdin)
    live, skipped = facts(proc, panes)
    recs = load(args.dir)
    per_id = {}
    for f in live:
        per_id.setdefault(f["id"], []).append(f)
    drift = 0
    rows = []
    for i in sorted(set(recs) | set(per_id)):
        r, fs = recs.get(i), per_id.get(i, [])
        why = []
        if len(fs) > 1:
            why.append("carried by %d live processes" % len(fs))
        f = fs[0] if fs else None
        if f and not r:
            why.append("live but not in the map")
        if r and r.get("alive") and not f:
            why.append("map says alive, no live process")
        if r and f:
            for k in ("pid", "session_id", "pane_id", "window_id"):
                if r.get(k) != f.get(k):
                    why.append("%s map=%s live=%s" % (k, r.get(k), f.get(k)))
        if f and f.get("window_name") is not None:
            nid, _ = strip_name(f["window_name"])
            if nid != i:
                why.append("window named %s" % (nid or repr(f["window_name"])))
        if f and not f.get("pane_id"):
            why.append("in no tmux pane")
        drift += 1 if why else 0
        rows.append(
            (
                i,
                str((f or r or {}).get("pid") or "-"),
                (f or {}).get("pane_id") or (r or {}).get("pane_id") or "-",
                ((f or {}).get("session_id") or (r or {}).get("session_id") or "-")[:8],
                "alive" if f else ("gone" if r else "-"),
                "DRIFT: " + "; ".join(why) if why else "ok",
            )
        )
    print(
        "%-10s %-8s %-6s %-9s %-6s %s"
        % ("ID", "PID", "PANE", "SESSION", "STATE", "VERDICT")
    )
    for row in rows:
        print("%-10s %-8s %-6s %-9s %-6s %s" % row)
    for pid, kind, why in skipped:
        print("note: pid %s (%s) not mapped: %s" % (pid, kind, why))
    idx = {}
    try:
        with open(os.path.join(args.dir, "index.json")) as fh:
            idx = json.load(fh)
    except (OSError, ValueError):
        pass
    if recs and idx.get("hash") != map_hash(recs):
        print(
            "DRIFT: index.json hash %s != records %s (a record changed outside record)"
            % (idx.get("hash"), map_hash(recs))
        )
        drift += 1
    print(
        "check: %d agent(s), %d drift(s), map %s, last record %s"
        % (len(rows), drift, map_hash(recs), idx.get("reconciled_at", "never"))
    )
    return 1 if drift else 0


def badge_of(name):
    """The state badge a window name carries right after its id ('' if none)."""
    n = AT_BOX.sub(r"\1", re.sub(r"^[A-Za-z0-9][A-Za-z0-9._-]*: ", "", name))
    if n[:2] in ("> ", "? ", "! "):
        return n[0]
    m = re.match(AGENT_ID + r" ([>?!])(?: |$)", n)
    return m.group(1) if m else ""


def want_name(tag, aid, badge, title):
    if tag and aid:
        return " ".join(x for x in ("%s@%s" % (aid, tag), badge, title) if x)
    out = " ".join(x for x in (aid, badge, title) if x)
    return "%s: %s" % (tag, out) if tag else out


def cmd_reconcile(args, proc):
    """Every agent window's name, derived from its record: '<tag>: <ID>
    [badge] <title>'. Only windows holding a recorded agent are touched; the
    badge is kept when the window already carries that id (the badge loop
    owns it). Prints one RENAME<TAB>pane<TAB>old<TAB>new per window to fix;
    the caller performs it (compare-and-set)."""
    live, skipped = facts(proc, read_panes(sys.stdin))
    live = drop_retired(live, skipped, args.dir, proc)
    recs = load(args.dir)
    live, held = drop_intruders(
        live, skipped, recs, proc, args.dir if args.apply else None
    )
    new, changes, conflicts = merge(recs, live, held)
    if args.apply:
        os.makedirs(args.dir, exist_ok=True)
        for i, _ in changes:
            write_json(
                os.path.join(args.dir, i + ".json"), {k: new[i].get(k) for k in FIELDS}
            )
        if changes or not os.path.exists(os.path.join(args.dir, "index.json")):
            write_json(
                os.path.join(args.dir, "index.json"),
                {
                    "v": 1,
                    "hash": map_hash(load(args.dir)),
                    "records": len(new),
                    "reconciled_at": now_utc(),
                },
            )
    renames = 0
    for f in sorted(live, key=lambda x: x["id"]):
        if f["id"] in conflicts or not f.get("pane_id") or f.get("window_name") is None:
            continue
        r = new.get(f["id"]) or {}
        cur = f["window_name"]
        # A rotation's old window (spl_rotate_retiring_name) keeps its name:
        # renamed back to the id, it takes the live session's pokes (SPL-3266).
        if cur.endswith("-retiring"):
            continue
        nid, _ = strip_name(cur)
        want = want_name(
            args.tag,
            f["id"],
            badge_of(cur) if nid == f["id"] else "",
            r.get("title") or "",
        )
        if cur != want:
            print("RENAME\t%s\t%s\t%s" % (f["pane_id"], cur, want))
            renames += 1
    for i, pids in sorted(conflicts.items()):
        print(
            "CONFLICT %s: carried by %d live processes (pids %s) - its windows left alone"
            % (i, len(pids), " ".join(map(str, pids)))
        )
    print(
        "reconcile: %d live agent(s), %d record change(s), %d window(s) to rename, %d conflict(s), %d skipped"
        % (len(live), len(changes), renames, len(conflicts), len(skipped))
    )
    return 0


def transcript_owner(path, read):
    """The agent a claude transcript belongs to: the id in its project dir (the
    LAUNCH cwd, which no restore or rename can move); for a project dir with
    no id, the one id its agent-name / custom-title records ever carried (two
    different ids -> unknown, never guessed)."""
    m = NAME_ID_RE.findall(os.path.basename(os.path.dirname(path)))
    if m:
        return m[-1]
    ids = set()
    for line in read(path).splitlines():
        if '"agent-name"' not in line and '"custom-title"' not in line:
            continue
        try:
            d = json.loads(line)
        except ValueError:
            continue
        n = NAME_ID_RE.findall(str(d.get("agentName") or d.get("customTitle") or ""))
        if n:
            ids.add(n[-1])
            if len(ids) > 1:
                return ""
    return ids.pop() if ids else ""


def user_home(user):
    for kv in os.environ.get(
        "AI_TRANSCRIPT_HOME_MAP", ""
    ).split():  # test seam: "user:dir ..."
        u, _, d = kv.partition(":")
        if u == user:
            return d
    if os.environ.get("AI_TRANSCRIPT_HOME"):  # test seam
        return os.environ["AI_TRANSCRIPT_HOME"]
    try:
        return pwd.getpwnam(user).pw_dir
    except KeyError:
        return ""


def read_as(user):
    """A reader for files in USER's home (0700): directly, else as that user."""

    def rd(path):
        try:
            with open(path) as fh:
                return fh.read()
        except PermissionError:
            if os.environ.get("AI_OWNER_HOP", "1") == "0":
                return ""
            try:
                r = subprocess.run(
                    ["sudo", "-n", "-u", user, "cat", path],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    timeout=5,
                )
                return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else ""
            except (OSError, subprocess.SubprocessError):
                return ""
        except OSError:
            return ""

    return rd


def isdir_as(user, path):
    """Is PATH a dir to us, else to USER (its home may be closed to us)?"""
    return os.path.isdir(path) or exists_as(user, path, "-d")


def exists_as(user, path, test="-e"):
    if test == "-e" and os.path.exists(path):
        return True
    if os.environ.get("AI_OWNER_HOP", "1") == "0":
        return False
    try:
        return (
            subprocess.run(
                ["sudo", "-n", "-u", user, "test", test, path],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
            ).returncode
            == 0
        )
    except (OSError, subprocess.SubprocessError):
        return False


def cmd_restore_plan(args, proc):
    """Which records a reboot restore starts again, and which it refuses.
    RESTORE<TAB>id<TAB>kind<TAB>user<TAB>session_id<TAB>worktree<TAB>tmux_session<TAB>title<TAB>copy_from
    REFUSE<TAB>id<TAB>reason        SKIP<TAB>id<TAB>reason (not a candidate)

    user is the user the restore starts the agent as: --agent-user (the box's
    agent user) when given, never the user the record says the agent ran as -
    every programmatic start runs as the agent user. A claude transcript that
    is only in the recorded user's home is resumable all the same: copy_from
    names that user and the caller copies it across first; '-' = no copy."""
    live, _ = facts(proc, read_panes(sys.stdin))
    live_ids = {f["id"]: f.get("pid") for f in live}
    running = running_sessions(proc, live)
    recs = load(args.dir)
    want = set(args.ids.split()) if args.ids else None
    cands = restore_candidates(args, recs, live_ids, want)
    # A restore by id names every id it was asked for: one this box has no
    # record of is said, not dropped (SPL-3378: "0 started" and nothing about
    # c-001 on a box whose map never held it).
    for i in sorted((want or set()) - set(recs)):
        print(
            "SKIP\t%s\tno record on this box (%s)"
            % (i, os.path.join(args.dir, i + ".json"))
        )
    sid_n = {}
    for r in cands:
        if r.get("session_id"):
            sid_n[r["session_id"]] = sid_n.get(r["session_id"], 0) + 1
    for r in cands:
        print_restore_line(args, r, sid_n, running)
    return 0


def running_sessions(proc, live):
    """Every session id a live CLI holds."""
    running = set()
    for f in live:
        if f.get("session_id"):
            running.add(f["session_id"])
    for pid in proc.pids():
        argv = proc.argv(pid)
        if kind_of(argv):
            for fl in ("--resume", "--session-id", "--conversation"):
                v = flag(argv, fl)
                if v:
                    running.add(v)
    return running


def restore_candidates(args, recs, live_ids, want):
    """The records a restore considers; prints a SKIP line for each other one."""
    cands = []
    for i in sorted(recs):
        r = recs[i]
        if want is not None and i not in want:
            continue
        if i in live_ids:
            print("SKIP\t%s\talready running (pid %s)" % (i, live_ids[i] or "?"))
            continue
        # Closed by its work window (spec 166 B10, do_spl_work_window_lanes):
        # the window's open edge restores it from its handoff, never a reboot.
        held = os.path.join(
            os.path.dirname(os.path.abspath(args.dir)),
            i,
            "lifetime",
            "work-window-held",
        )
        if os.path.isfile(held):
            print("SKIP\t%s\theld by its work window (%s)" % (i, held))
            continue
        # Paused for a priority 1 ask (spec 150 3.4.1, row B16b): its resume
        # (row B16c) restores it from paused.json, never a reboot.
        paused = os.path.join(os.path.dirname(held), "paused.json")
        if os.path.isfile(paused):
            print("SKIP\t%s\tpaused for a priority 1 ask (%s)" % (i, paused))
            continue
        # Killed by the restart: the record still says alive (no pass ran since
        # the process vanished), or the first pass after the restart flipped it
        # - inside [since, until]. An agent that exited on its own before the
        # restart, or long after it, is not brought back.
        went = r.get("updated_at") or ""
        if want is None and not (
            r.get("alive")
            or (args.since <= went and (not args.until or went <= args.until))
        ):
            print(
                "SKIP\t%s\tnot killed by the restart (went dead at %s, outside %s .. %s)"
                % (i, went or "?", args.since, args.until or "now")
            )
            continue
        cands.append(r)
    return cands


def fresh_start_refusal(kind, wt, handoff, user):
    """Why a record with no session id cannot start fresh; '' = it can."""
    if kind != "mistral":
        # A role seat holds a role, not a task: with no recorded session
        # it starts FRESH ('-') from its role handoff, as an m- lane does
        # (sat reboot 2026-10-18: g-002 and g-003 were refused, and with
        # the <pc box> off the roles had nowhere to fall).
        if not os.path.isfile(handoff):
            return (
                "its session is unknown and it has no role handoff %s; not guessing one"
                % handoff
            )
        if not wt or not isdir_as(user, wt):
            return "its worktree %s is gone (a fresh start needs it)" % wt
        return ""
    # A fresh m- lane has no session id yet: its adapter takes '-'
    # (restore-mistral.sh plans `vibe --continue` in the worktree).
    if not wt or not isdir_as(user, wt):
        return (
            "its worktree %s is gone (a resume elsewhere would start a fresh conversation)"
            % wt
        )
    return ""


def claude_transcript_refusal(i, sid, wt, user, ran):
    """(why, copy_from) for a claude resume: '' why = the transcript is there."""
    rel = os.path.join(
        ".claude", "projects", re.sub(r"[^A-Za-z0-9]", "-", wt), sid + ".jsonl"
    )
    at = ""  # the user whose home holds the transcript
    for u in [user] + ([ran] if ran and ran != user else []):
        home = user_home(u)
        if home and exists_as(u, os.path.join(home, rel)):
            at = u
            break
    if not at:
        return (
            "the transcript of %s is not under the project dir of %s" % (sid, wt),
            "",
        )
    copy_from = at if at != user else ""
    own = transcript_owner(os.path.join(user_home(at), rel), read_as(at))
    if own and own != i:
        return "session %s belongs to %s, not to %s" % (sid, own, i), copy_from
    return "", copy_from


def grok_session_refusal(sid, wt, user):
    """Why a grok resume has no session to resume; '' = it has."""
    rel = os.path.join(
        ".grok",
        "sessions",
        urllib.parse.quote(wt, safe=""),
        sid,
        "summary.json",
    )
    home = user_home(user)
    if not home or not exists_as(user, os.path.join(home, rel)):
        return "the grok session %s of %s is not under %s's ~/.grok/sessions" % (
            sid,
            wt,
            user,
        )
    return ""


def resume_refusal(i, sid, wt, kind, ctx):
    """(why, copy_from) for a record that names its session id."""
    user, ran, sid_n, running = ctx
    if sid_n.get(sid, 0) > 1:
        return "session %s is on %d records" % (sid, sid_n[sid]), ""
    if sid in running:
        return "session %s is already running in another process" % sid, ""
    if not wt or not isdir_as(user, wt):
        return (
            "its worktree %s is gone (a resume elsewhere would start a fresh conversation)"
            % wt,
            "",
        )
    if kind == "claude":
        return claude_transcript_refusal(i, sid, wt, user, ran)
    if kind == "grok":
        return grok_session_refusal(sid, wt, user), ""
    return "", ""


def shared_checkout(user, wt):
    """The top of the repository whose MAIN worktree holds WT (.git is a dir
    there, a file in a linked worktree); '' for a linked worktree or no repo.
    USER is asked only where WT is closed to us."""
    hop = not os.path.isdir(wt)
    d = os.path.realpath(wt)
    while d != "/":
        g = os.path.join(d, ".git")
        if os.path.isdir(g) or (hop and exists_as(user, g, "-d")):
            return d
        if os.path.exists(g) or (hop and exists_as(user, g)):
            return ""
        d = os.path.dirname(d)
    return ""


def own_worktree(i, main):
    """The linked worktree of MAIN named for id i, '' when there is none."""
    for f in sorted(glob.glob(os.path.join(main, ".git", "worktrees", "*", "gitdir"))):
        try:
            with open(f) as fh:
                d = os.path.dirname(fh.read().strip())
        except OSError:
            continue
        if os.path.basename(d) == i and os.path.isdir(d):
            return d
    return ""


def print_restore_line(args, r, sid_n, running):
    """The RESTORE or REFUSE line of one candidate record."""
    i, sid, wt, kind, ran = (
        r["id"],
        r.get("session_id"),
        r.get("worktree"),
        r.get("kind") or "claude",
        r.get("user") or "",
    )
    # an agy lane of a workspace hosted here: that workspace's user (SPL-10383)
    lane_users = dict(kv.split("=", 1) for kv in args.lane_users.split())
    user = lane_users.get(i) or args.agent_user or ran
    why, copy_from = "", ""
    # A lane never starts in the checkout every seat reads (SPL-7936: c-006
    # did, box reboot 2026-12-14). A role seat may: spl_rotate_workdir.
    main = "" if not wt or ROLE_SEAT_RE.match(i) else shared_checkout(user, wt)
    if main:
        own = own_worktree(i, main)
        if not own:
            print(
                "REFUSE\t%s\tits recorded worktree %s is in the shared checkout %s, and it has no worktree of its own"
                % (i, wt, main)
            )
            return
        wt = own
    handoff = os.path.join(os.path.dirname(os.path.abspath(args.dir)), i, "handoff.md")
    if not sid and (kind == "mistral" or ROLE_SEAT_RE.match(i)):
        sid = "-"
        why = fresh_start_refusal(kind, wt, handoff, user)
    elif not sid:
        why = "its session is unknown; not guessing one"
    else:
        why, copy_from = resume_refusal(i, sid, wt, kind, (user, ran, sid_n, running))
    if why:
        print("REFUSE\t%s\t%s" % (i, why))
    else:
        print(
            "RESTORE\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s"
            % (
                i,
                kind,
                user or "-",
                sid,
                wt,
                r.get("tmux_session") or "-",
                r.get("title") or "-",
                copy_from or "-",
            )
        )


def cmd_set_title(args, proc):
    """Set ID's title (riname): the next reconcile names its window from it."""
    recs = load(args.dir)
    r = recs.get(args.id)
    if not r:
        print("set-title: %s is not in the map (run record first)" % args.id)
        return 4
    title = re.sub(r"[\x00-\x1f#]", "", args.title).strip()[:60]
    if r.get("title") != title:
        r["title"] = title
        r["updated_at"] = now_utc()
        write_json(
            os.path.join(args.dir, args.id + ".json"), {k: r.get(k) for k in FIELDS}
        )
        recs[args.id] = r
        write_json(
            os.path.join(args.dir, "index.json"),
            {
                "v": 1,
                "hash": map_hash(recs),
                "records": len(recs),
                "reconciled_at": now_utc(),
            },
        )
    print("set-title: %s -> %s" % (args.id, title))
    return 0


def cmd_adopt(args, proc):
    """Record ID from pid PID only (spec 060 FR-006). With two live processes
    on one id, merge() keeps the old record (a conflict); the rotation names
    which one is the agent now, so the map routes pokes to it."""
    live, _ = facts(proc, read_panes(sys.stdin))
    mine = [f for f in live if f["id"] == args.id and str(f["pid"]) == str(args.pid)]
    if not mine:
        print("adopt: pid %s is not a live agent carrying %s" % (args.pid, args.id))
        return 4
    recs = load(args.dir)
    skipped = []
    mine, _ = drop_intruders(mine, skipped, recs, proc, args.dir, adopt=True)
    if not mine:
        print("adopt: pid %s: %s" % (args.pid, skipped[0][2]))
        return 4
    new, changes, _ = merge({args.id: recs[args.id]} if args.id in recs else {}, mine)
    if changes:
        os.makedirs(args.dir, exist_ok=True)
        write_json(
            os.path.join(args.dir, args.id + ".json"),
            {k: new[args.id].get(k) for k in FIELDS},
        )
        recs[args.id] = new[args.id]
        write_json(
            os.path.join(args.dir, "index.json"),
            {
                "v": 1,
                "hash": map_hash(recs),
                "records": len(recs),
                "reconciled_at": now_utc(),
            },
        )
    print("adopt: %s -> pid %s pane %s" % (args.id, args.pid, mine[0].get("pane_id")))
    return 0


def cmd_retire(args, proc):
    src = os.path.join(args.dir, args.id + ".json")
    if not os.path.exists(src):
        return 1
    rdir = os.path.join(args.dir, "retired")
    os.makedirs(rdir, exist_ok=True)
    dst = os.path.join(rdir, "%s.%s.json" % (args.id, args.gen))
    n = 1
    while os.path.exists(dst):
        n += 1
        dst = os.path.join(rdir, "%s.%s.%d.json" % (args.id, args.gen, n))
    os.replace(src, dst)
    # When the id was retired: any process carrying it that started before
    # this is the old seat's, never recorded again (drop_retired).
    try:
        with open(dst) as fh:
            r = json.load(fh)
        if isinstance(r, dict):
            r["retired_at"] = now_utc()
            write_json(dst, r)
    except (OSError, ValueError):
        pass
    recs = load(args.dir)
    write_json(
        os.path.join(args.dir, "index.json"),
        {
            "v": 1,
            "hash": map_hash(recs),
            "records": len(recs),
            "reconciled_at": now_utc(),
        },
    )
    print("retire: %s -> %s" % (args.id, dst))
    return 0


def cmd_rename(args, proc):
    """agents/<old>.json -> agents/<new>.json with id = new (specs/061
    FR-011); index.json re-hashed. 1 when there is no record of old, 3 when
    new already has one."""
    src = os.path.join(args.dir, args.old + ".json")
    dst = os.path.join(args.dir, args.new + ".json")
    if not os.path.exists(src):
        return 1
    if os.path.exists(dst):
        print("rename: %s already has a record (%s)" % (args.new, dst), file=sys.stderr)
        return 3
    r = load(args.dir).get(args.old) or {}
    r["id"] = args.new
    r["updated_at"] = now_utc()
    write_json(dst, {k: r.get(k) for k in FIELDS})
    os.remove(src)
    recs = load(args.dir)
    write_json(
        os.path.join(args.dir, "index.json"),
        {
            "v": 1,
            "hash": map_hash(recs),
            "records": len(recs),
            "reconciled_at": now_utc(),
        },
    )
    print("rename: %s -> %s" % (args.old, args.new))
    return 0


def cmd_alive(args, proc):
    r = load(args.dir).get(args.id)
    if not r or not r.get("alive") or not r.get("pid"):
        return 1
    pid = str(r["pid"])
    _, start = proc.stat(pid)
    if not start or start != r.get("proc_start"):
        return 1
    # The process must still BE that agent's CLI: the same kind by argv (or by
    # comm, the rule the dispatch lease's /proc walk uses), so a shell that
    # merely inherited the env id never counts as alive.
    kind = r.get("kind") or "claude"
    if kind not in (kind_of(proc.argv(pid)), kind_of([proc.read(pid, "comm").strip()])):
        return 1
    env = proc.environ(pid)
    if (
        renamed(env.get("SPOOL_AGENT_ID") or env.get("MCP_BOT_AGENT_ID") or "")
        != args.id
    ):
        return 1
    print(pid)
    return 0


def arg_parser():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--dir", required=True)
    ap.add_argument("--proc-root", default=os.environ.get("AI_PROC_ROOT", "/proc"))
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("facts")
    r = sub.add_parser("record")
    r.add_argument("--apply", action="store_true")
    sub.add_parser("check")
    rc = sub.add_parser("reconcile")
    rc.add_argument("--tag", default="")
    rc.add_argument("--apply", action="store_true")
    sub.add_parser("hash")
    rp = sub.add_parser("restore-plan")
    rp.add_argument("--since", default="")
    rp.add_argument("--until", default="")
    rp.add_argument("--ids", default="")
    rp.add_argument("--agent-user", default="")
    rp.add_argument("--lane-users", default="")
    st = sub.add_parser("set-title")
    st.add_argument("id")
    st.add_argument("title")
    a = sub.add_parser("alive")
    a.add_argument("id")
    ad = sub.add_parser("adopt")
    ad.add_argument("id")
    ad.add_argument("pid")
    rn = sub.add_parser("rename")
    rn.add_argument("old")
    rn.add_argument("new")
    rt = sub.add_parser("retire")
    rt.add_argument("id")
    rt.add_argument("gen")
    return ap


def main():
    args = arg_parser().parse_args()
    global MAP_ROOT
    MAP_ROOT = os.path.dirname(os.path.abspath(args.dir))
    # The fleet's test guard (CLE-77923, spool_test_guard): under SPOOL_TEST=1
    # nothing writes the live root's map. SPOOL_LIVE_ROOT is for the guard's
    # own test, which cannot aim at the real root to prove the refusal.
    writes = args.cmd in ("set-title", "adopt", "rename", "retire") or getattr(
        args, "apply", False
    )
    live = os.environ.get("SPOOL_LIVE_ROOT") or "/var/spool-hub"
    if (
        writes
        and os.environ.get("SPOOL_TEST") == "1"
        and os.path.realpath(MAP_ROOT) == os.path.realpath(live)
    ):
        sys.stderr.write(
            "agent-identity: REFUSED: SPOOL_TEST=1 and %s is the live spool root's map; "
            "a test must give its own SPOOL_ROOT\n" % args.dir
        )
        return 96
    proc = Proc(args.proc_root)
    RENAMED.update(load_renamed(args.dir))
    if args.cmd == "facts":
        live, skipped = facts(proc, read_panes(sys.stdin))
        for f in live:
            print(json.dumps(f, sort_keys=True))
        return 0
    if args.cmd == "record":
        return cmd_record(args, proc)
    if args.cmd == "check":
        return cmd_check(args, proc)
    if args.cmd == "reconcile":
        return cmd_reconcile(args, proc)
    if args.cmd == "set-title":
        return cmd_set_title(args, proc)
    if args.cmd == "restore-plan":
        return cmd_restore_plan(args, proc)
    if args.cmd == "adopt":
        return cmd_adopt(args, proc)
    if args.cmd == "rename":
        return cmd_rename(args, proc)
    if args.cmd == "retire":
        return cmd_retire(args, proc)
    if args.cmd == "hash":
        print(map_hash(load(args.dir)))
        return 0
    return cmd_alive(args, proc)


if __name__ == "__main__":
    sys.exit(main())
