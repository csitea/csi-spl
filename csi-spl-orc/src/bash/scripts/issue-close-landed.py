#!/usr/bin/env python3
"""issue-close-landed.py: which open issues a commit landed on master closes
(owner HUM-10, t1 dee4081d msg ea519baa: "Done should be the automatic
target"). Reads only: the open-issue list document, the ledger and local git.

  issue-close-landed.py LIST GIT_DIR RANGE LEDGER [EVIDENCE] [--moves MOVED]
                       [--dst TENANT=LIST ...]
  issue-close-landed.py --keys GIT_DIR SHA...   (the exit gate: the keys those
                                                commits close, one per line)
  issue-close-landed.py --closes GIT_DIR RANGE  ("<key>\\t<sha>" of every key a
                                                commit of RANGE closes, newest
                                                first: the whole trunk in one
                                                pass, SPL-9496)

LIST    the do_spl_issue_list JSON line(s) of the OPEN issues (every status
        but done and diss); a key that is not in it is already closed or
        does not exist: a no-op
RANGE   the git revision range read, e.g. <cursor>..origin/master, or a bare
        ref for the whole history (the back-fill)
LEDGER  TSV "<key>\\t<sha>" of every (issue, commit) pair the rule has already
        acted on; a pair in it never acts again, so an issue the owner
        reopened is never closed again by the same sha (it may be by a newer)

EVIDENCE (optional) TSV "<key>\\t<sha>[,<sha>...]\\t<why>": a landing a review
        cited although no commit names the key by the rule (the back-fill of
        a triage); each sha must be an ancestor of the range's tip, and the
        reused-key check does not apply (an issue imported after its work)

Which commits count:
  - a fix / feat / perf / refactor commit whose subject scope carries the key,
    "fix(orc, SPL-12): ..." (a "!" before the colon is allowed)
  - any commit but a revert with a "Closes: SPL-12" trailer (comma list
    allowed), whatever its type: the trailer is the author's explicit word,
    so a docs(...) or chore(...) commit carrying it closes. git reads
    trailers in the last paragraph only; a "Closes:" line whose value is
    keys only counts in ANY paragraph made of trailer lines alone, so a
    "Closes:" block above the Lay-/Tech- block closes too (SPL-5783:
    a979d45d8 left SPL-4991 and SPL-4992 open for 6 days)
  A bare mention in the body, a "Refs: SPL-12" trailer, the key in the scope
  of a docs / test / chore subject and a revert (its scope or its trailer)
  never close.

Prints one TSV row per key the range names, its commits newest first:
  <key>\\tclose\\t<sha>[,<older sha>...]\\t<subject of the newest>
  <key>\\tnoop\\t<shas>\\talready done or diss (or no such issue), or in qas:
                        a review a human asked for (spec 135 Q7) closes it,
                        and these shas never act on it again
  <key>\\tskip\\t<shas>\\t<why>
  <key>\\treopen\\t<revert sha>\\t<reverted sha> <subject of the revert>
  <key>\\treverted\\t<revert sha>\\t<reverted sha> <subject of the revert>
A close or noop row's shas all go to the ledger once acted on.

Reverts (SPL-7896): a commit, whatever its subject, with a body line "This
reverts commit <sha>" (short or full, on the trunk read) takes <sha> back:
  - <sha> closed keys by the rule in an earlier run: a reopen row per key that
    is not open here; the caller reads the issue and reopens only a done one
  - <sha> is new in the same range: it closes nothing, a reverted row says so
  - a revert that is itself reverted in the range does nothing
  - a revert of a revert the ledger shows as "reopen" (it put the issue back)
    is a landing of the work again: it closes the key by the rules above
  - a commit at or after the revert that closes the key wins: no reopen

Moved issue keys (spec 169 W4, row T7g; owner Q2 = A, msg 333aea7b: 30 days of
redirect and old issue key map, then nothing):
MOVED   the `spool issue moved` answer of this workspace (old_key, dst,
        new_key, expires_at, live), or "-" when it could not be read
TENANT=LIST  the open-issue list of a workspace a live row moved keys to
  - a key in LIST closes as above, whatever the map says
  - a key not in LIST that a live row maps closes its new key in that row's
    workspace, judged on the --dst list of it: the row carries a fifth
    column, the tenant. The reused-key check does not apply (the new issue
    was created by the move, after the commits that cite the old key)
  - a key an expired row maps is a noop: an old key then closes nothing
  - a map that was not read ("-"), or a live row whose workspace has no
    --dst list, makes a "retry" row for each key not in LIST: never a noop on
    a guess, never in the ledger; the run fails, so its cursor stays. A
    retry row for a missing --dst list names that tenant in column five, so
    the caller fetches that list and plans again
  With no --moves at all no key is mapped (the old rule).
"""

import json
import re
import subprocess
import sys
from datetime import datetime

TYPES = ("fix", "feat", "perf", "refactor")
SUBJECT = re.compile(r"^(?P<type>[a-z]+)\((?P<scope>[^)]*)\)!?:")
REVERT = re.compile(r"^(Revert\b|revert(\([^)]*\))?!?:)")
REVERTS = re.compile(r"^This reverts commit ([0-9a-f]{7,40})\b", re.MULTILINE)
KEY = re.compile(r"\b([A-Z][A-Z0-9]{0,9}-[1-9][0-9]*)\b")
SEP = "\x1f"
END = "\x1e"
TRAILER = re.compile(r"^[A-Za-z][A-Za-z0-9-]*:[ \t]")
CLOSES_LINE = re.compile(
    r"^closes:[ \t]*(%s(?:[ \t]*,[ \t]*%s)*)[ \t]*$" % ((KEY.pattern[2:-2],) * 2),
    re.IGNORECASE,
)


def body_closes(body):
    """The values of the "Closes: KEY[, KEY]" lines of every paragraph of the
    body that holds trailer lines only (an indented line continues the one
    above it), not only of the last one, which is all git reads (SPL-5783).
    A Closes: line an indented line continues is not keys only: skipped."""
    vals = []
    for para in re.split(r"\n[ \t]*\n", body or ""):
        lines = [ln for ln in para.split("\n") if ln.strip()]
        if not lines or not TRAILER.match(lines[0]):
            continue
        if all(TRAILER.match(ln) or ln[:1] in (" ", "\t") for ln in lines):
            vals += [
                m.group(1)
                for i, m in enumerate(map(CLOSES_LINE.match, lines))
                if m and not (i + 1 < len(lines) and lines[i + 1][:1] in (" ", "\t"))
            ]
    return vals


def closes_of(trailers, body):
    """The Closes values git's trailer parse gave plus those of body_closes."""
    return [c for c in trailers.split(",") if c.strip()] + body_closes(body)


def open_issues(path):
    """key -> issue, from the last JSON line of the list document."""
    text = open(path, encoding="utf-8").read().strip()
    if not text:
        return {}
    doc = json.loads(text.splitlines()[-1])
    res = doc.get("result", doc)
    rows = res.get("issues") or [] if isinstance(res, dict) else res or []
    return {i["key"]: i for i in rows if isinstance(i, dict) and i.get("key")}


def ledger_pairs(path, verb=None):
    """{(key, sha)} of the ledger's rows, or only of its rows with that verb."""
    pairs = set()
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                p = line.rstrip("\n").split("\t")
                if len(p) >= 2 and p[0] and p[1] and verb in (None, *p[2:3]):
                    pairs.add((p[0], p[1]))
    except FileNotFoundError:
        pass
    return pairs


def commit_keys(subject, closes):
    """The keys one commit closes by the rule, in order, no repeats."""
    keys = []
    if REVERT.match(subject):
        return keys
    m = SUBJECT.match(subject)
    if m and m.group("type") in TYPES:
        keys += KEY.findall(m.group("scope"))
    for v in closes:
        keys += KEY.findall(v)
    seen = set()
    return [k for k in keys if not (k in seen or seen.add(k))]


def commits(gdir, rng):
    """(sha, unix time, subject, [Closes values], [shas its body says it
    reverts]) newest first, no merges."""
    fmt = (
        SEP.join(
            ["%H", "%ct", "%s", "%(trailers:key=Closes,valueonly,separator=%x2C)", "%b"]
        )
        + END
    )
    out = subprocess.run(
        ["git", "-C", gdir, "log", "--no-merges", "--format=" + fmt, rng],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    for rec in out.split(END):
        rec = rec.strip("\n")
        if not rec:
            continue
        sha, ct, subject, closes, body = (rec.split(SEP) + [""] * 5)[:5]
        yield (
            sha,
            int(ct or 0),
            subject,
            closes_of(closes, body),
            REVERTS.findall(body),
        )


def iso_epoch(s):
    """An RFC 3339 created_at as unix seconds, 0 when it does not parse."""
    try:
        return int(datetime.fromisoformat((s or "").replace("Z", "+00:00")).timestamp())
    except ValueError:
        return 0


def verdict(k, cs, issue, done, moved=False):
    """One key's row from the commits naming it (newest first). A moved key's
    issue was created by the move, so its created_at says nothing."""
    shas = ",".join(c[0] for c in cs)
    if issue is None:
        return (k, "noop", shas, "already done or diss (or no such issue)")
    fresh = [c for c in cs if (k, c[0]) not in done]
    if not fresh:
        return (
            k,
            "skip",
            shas,
            "every commit naming it acted once already (reopened by hand: stays open)",
        )
    if (issue.get("status") or "") == "qas":
        return (
            k,
            "noop",
            ",".join(c[0] for c in fresh),
            "in qas: a review a human asked for closes it, not a commit (spec 135 Q7)",
        )
    kind = issue.get("kind") or "issue"
    if kind in ("epic", "feature"):
        return (
            k,
            "skip",
            shas,
            "%s %s closes with its children, not by one commit"
            % ("an" if kind == "epic" else "a", kind),
        )
    created = 0 if moved else iso_epoch(issue.get("created_at"))
    fresh = [c for c in fresh if not created or c[1] < 0 or c[1] >= created]
    if not fresh:
        return (
            k,
            "skip",
            shas,
            "every commit naming it is older than the issue (a reused key)",
        )
    return (k, "close", ",".join(c[0] for c in fresh), fresh[0][2])


def landed_sha(gdir, short, tip):
    """The full sha of a commit that is an ancestor of tip, else None."""
    git = ["git", "-C", gdir]
    r = subprocess.run(
        git + ["rev-parse", "-q", "--verify", short + "^{commit}"],
        capture_output=True,
        text=True,
    )
    sha = r.stdout.strip()
    if r.returncode != 0:
        return None
    on_trunk = subprocess.run(git + ["merge-base", "--is-ancestor", sha, tip])
    return sha if on_trunk.returncode == 0 else None


def cited(gdir, tip, path):
    """key -> [(sha, -1, "cited: <why>")] from the evidence file; ct -1 marks a
    citation. A sha that is not an ancestor of tip makes a skip row instead."""
    out, bad = {}, []
    if not path:
        return out, bad
    with open(path, encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) < 2 or not KEY.fullmatch(p[0].strip()):
                continue
            key, why = (
                p[0].strip(),
                (p[2].strip() if len(p) > 2 else "") or "cited by a review",
            )
            for short in [x.strip() for x in p[1].split(",") if x.strip()]:
                sha = landed_sha(gdir, short, tip)
                if not sha:
                    bad.append(
                        (key, "skip", short, "the cited sha is not on the trunk read")
                    )
                    continue
                out.setdefault(key, []).append((sha, -1, "cited: " + why))
    return out, bad


def moved_keys(path):
    """old key -> its moved row, from the `spool issue moved` answer; None when
    the map was not read ("-", no file, not JSON, no moved list)."""
    if path == "-":
        return None
    try:
        text = open(path, encoding="utf-8").read().strip()
    except OSError:
        return None
    doc = None
    for cand in (text, text.splitlines()[-1] if text else ""):
        try:
            doc = json.loads(cand)
            break
        except ValueError:
            continue
    res = doc.get("result", doc) if isinstance(doc, dict) else None
    rows = res.get("moved") if isinstance(res, dict) else None
    if not isinstance(rows, list):
        return None
    return {
        m["old_key"]: m
        for m in rows
        if isinstance(m, dict)
        and m.get("old_key")
        and m.get("new_key")
        and m.get("dst")
    }


def moved_verdict(k, cs, moves, dsts, done):
    """The row of a key that is not open here: mapped, expired or a retry."""
    shas = ",".join(c[0] for c in cs)
    if moves is None:
        return (
            k,
            "retry",
            shas,
            "the moved issue key map was not read: not judged on a guess, the next run retries",
        )
    m = moves.get(k)
    if m is None:
        return None
    new, dst = m["new_key"], m["dst"]
    if m.get("live") is not True:
        return (
            k,
            "noop",
            shas,
            "moved to %s in %s; its redirect expired %s: an old key closes nothing"
            % (new, dst, m.get("expires_at") or "?"),
        )
    cs = [c for c in cs if (k, c[0]) not in done]
    if not cs:
        return (
            k,
            "skip",
            shas,
            "moved to %s in %s: every commit naming %s acted once already (reopened by hand: stays open)"
            % (new, dst, k),
        )
    if dst not in dsts:
        return (
            k,
            "retry",
            shas,
            "moved to %s: the open list of %s was not read" % (new, dst),
            dst,
        )
    if dsts[dst].get(new) is None:
        return (
            k,
            "noop",
            shas,
            "moved to %s in %s, not open there: done, diss or moved on (a second move is not followed)"
            % (new, dst),
        )
    row = verdict(new, cs, dsts[dst].get(new), done, moved=True)
    return row[:3] + ("%s (moved from %s)" % (row[3], k), dst)


def in_effect(gdir, tip, rows):
    """The rows no revert in the range takes back, and [(revert row, reverted
    sha)] of the reverts among them. Newest first, so a revert that a newer
    commit reverts is dropped before it is read."""
    undone, live, pairs = set(), [], []
    for row in rows:
        if row[0] in undone:
            continue
        live.append(row)
        for sha in filter(None, (landed_sha(gdir, s, tip) for s in row[4])):
            undone.add(sha)
            pairs.append((row, sha))
    return live, pairs


def revert_effect(gdir, tip, sha):
    """key -> (True: its work is gone | False: it is back, the closing commit)
    of reverting sha, down the chain when sha is a revert itself."""
    out, todo = {}, [(sha, True)]
    while todo:
        c, gone = todo.pop()
        subject, closes, body = message(gdir, c)
        for k in commit_keys(subject, closes):
            out[k] = (gone, c)
        older = (landed_sha(gdir, s, tip) for s in REVERTS.findall(body))
        todo += [(o, not gone) for o in older if o]
    return out


def reopen_row(k, r, x, issues, done, moves, mapped):
    """The row of a key whose closing commit x the landed revert r took back."""
    sha, _, subject = r[:3]
    m = (moves or {}).get(k) if mapped else None
    if (k, sha) in done or (m and (m["new_key"], sha) in done):
        return (k, "skip", sha, "the revert of %s acted once already" % x[:12])
    if k in issues:
        return (k, "noop", sha, "open already: the revert of %s" % x[:12])
    if mapped and moves is None:
        return (k, "retry", sha, "the moved issue key map was not read")
    if m and m.get("live") is not True:
        return (k, "noop", sha, "moved to %s; its redirect expired" % m["new_key"])
    detail = "%s %s" % (x, subject)
    if m:
        return (m["new_key"], "reopen", sha, detail, m["dst"])
    return (k, "reopen", sha, detail)


def revert_rows(gdir, tip, pairs, order, named, ledger, issues, moves, mapped):
    """The rows of the reverts in effect; a restored key goes into named."""
    done, reopened = ledger
    out = []
    for r, target in pairs:
        for k, (gone, x) in revert_effect(gdir, tip, target).items():
            new = ((moves or {}).get(k) or {}).get("new_key")
            unread = target in order and (k, target) not in done
            if not gone:
                if (k, target) in reopened or (new, target) in reopened:
                    named.setdefault(k, []).append(r[:3])
                    named[k].sort(key=lambda c: order[c[0]])
            elif any(order[c[0]] <= order[r[0]] for c in named.get(k, [])):
                continue  # a commit at or after the revert closes it
            elif not unread:
                out.append(reopen_row(k, r, x, issues, done, moves, mapped))
            elif x == target and k in issues and k not in named:
                out.append((k, "reverted", r[0], "%s %s" % (x, r[2])))
    return out


def plan(gdir, rng, issues, ledger, extra=None, moves=None, dsts=None, mapped=False):
    done, tip = ledger[0], rng.split("..")[-1]
    rows = list(commits(gdir, rng))
    order = {row[0]: i for i, row in enumerate(rows)}
    live, pairs = in_effect(gdir, tip, rows)
    named = {}
    for sha, ct, subject, closes, _ in live:
        for k in commit_keys(subject, closes):
            named.setdefault(k, []).append((sha, ct, subject))
    back = revert_rows(gdir, tip, pairs, order, named, ledger, issues, moves, mapped)
    for k, cs in (extra or {}).items():
        have = {c[0] for c in named.get(k, [])}
        named.setdefault(k, []).extend(c for c in cs if c[0] not in have)
    out = []
    for k, cs in named.items():
        row = None
        if mapped and k not in issues:
            row = moved_verdict(k, cs, moves, dsts or {}, done)
        out.append(row or verdict(k, cs, issues.get(k), done))
    return out + back


def options(argv):
    """argv without --moves / --dst, the map path (None: not given) and the
    tenant -> list path of each --dst."""
    rest, moves, dsts, i = [], None, {}, 0
    while i < len(argv):
        a = argv[i]
        if a in ("--moves", "--dst") and i + 1 < len(argv):
            if a == "--moves":
                moves = argv[i + 1]
            else:
                t, _, p = argv[i + 1].partition("=")
                dsts[t] = p
            i += 2
            continue
        rest.append(a)
        i += 1
    return rest, moves, dsts


def message(gdir, sha):
    """(subject, [Closes values], body) of one commit."""
    fmt = SEP.join(["%s", "%(trailers:key=Closes,valueonly,separator=%x2C)", "%b"])
    out = subprocess.run(
        ["git", "-C", gdir, "log", "-1", "--format=" + fmt, sha],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip("\n")
    subject, closes, body = (out.split(SEP) + ["", ""])[:3]
    return subject, closes_of(closes, body), body


def keys_of(gdir, shas):
    """The keys the given commits close by the rule, in order, no repeats."""
    keys = []
    for sha in shas:
        subject, closes, _ = message(gdir, sha)
        keys += [k for k in commit_keys(subject, closes) if k not in keys]
    return keys


def main(argv):
    if len(argv) >= 3 and argv[1] == "--keys":
        for k in keys_of(argv[2], argv[3:]):
            print(k)
        return 0
    if len(argv) == 4 and argv[1] == "--closes":
        for sha, _, subject, closes, _ in commits(argv[2], argv[3]):
            for k in commit_keys(subject, closes):
                print(f"{k}\t{sha}")
        return 0
    argv, mpath, dpaths = options(argv)
    if len(argv) not in (5, 6):
        print(__doc__, file=sys.stderr)
        return 2
    issues = open_issues(argv[1])
    ledger = ledger_pairs(argv[4]), ledger_pairs(argv[4], "reopen")
    tip = argv[3].split("..")[-1]
    extra, bad = cited(argv[2], tip, argv[5] if len(argv) == 6 else "")
    moves = moved_keys(mpath) if mpath is not None else None
    dsts = {t: open_issues(p) for t, p in dpaths.items()}
    rows = plan(argv[2], argv[3], issues, ledger, extra, moves, dsts, mpath is not None)
    for row in rows + bad:
        print("\t".join(x.replace("\t", " ") for x in row))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
