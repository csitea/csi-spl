#!/usr/bin/env python3
"""The approved changes that are not on origin/master (spec 206 section 2.18,
SPL-9514), read by _spl_review_go_lost (spl-review-go-lost.func.sh).

usage: spl-review-go-lost.py <automation.log> <repo> <spool root> <now epoch> <hours> <days>

Reads only: the log, the role seats' outboxes and git (a sha that is not in
the repo is fetched). One TSV row per change: GO ts, msg, task, author[@box],
reviewer, sha, issue, origin branch, lost|failed:<sha 12>|subject|issue|gone
(see how), a LOST row before (0|1), a FAIL line after the GO (0|1). Exit 1 and
no row when origin or a git log could not be read.
"""

import glob, json, os, re, subprocess, sys, time

log, repo, root, now, hours, days = (
    sys.argv[1],
    sys.argv[2],
    sys.argv[3],
    *map(int, sys.argv[4:7]),
)


def iso(t):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))


def git(*a, data=None):
    p = subprocess.run(["git", "-C", repo, *a], input=data, capture_output=True)
    return p.returncode, p.stdout.decode("utf-8", "replace")


def must(*a, data=None):
    """git's output; no answer from git is never read as an empty one"""
    rc, out = git(*a, data=data)
    if rc:
        sys.exit("git %s failed (rc %d)" % (a[0], rc))
    return out


cut, ripe, day = iso(now - days * 86400), iso(now - hours * 3600), iso(now - 86400)
SHA = re.compile(r"[0-9a-f]{40}")
go, lost, fail = {}, {}, {}


def add(ts, mid, task, author, rid, sha):
    if ts >= cut and SHA.fullmatch(sha) and (sha not in go or ts > go[sha][0]):
        go[sha] = (ts, mid, task, author, rid)


def failed(sha12, ts, task):
    if ts >= cut and ts > fail.get(sha12, ("",))[0]:
        fail[sha12] = (ts, task)


def records():
    with open(log, errors="replace") as fh:
        for l in fh:
            w = l.split()
            if len(w) == 7 and w[0] == "PASS":
                add(*w[1:7])
            elif len(w) == 8 and w[0] == "LOST":
                lost[w[5]] = w[1]
            elif (
                len(w) > 5
                and w[1] == "review-go"
                and w[3:5] == ["action=refused", "rc=1"]
            ):
                for s in re.findall(r"\bREVIEW FAIL from \S+ for ([0-9a-f]{12})\b", l):
                    failed(s, w[0], w[5][len("task=") :])
    verdicts = os.path.join(os.path.dirname(log), "verdicts.log")
    if os.path.exists(verdicts):
        with open(verdicts, errors="replace") as fh:
            for w in map(str.split, fh):
                if len(w) == 8 and w[0] == "VERDICT" and w[5] == "FAIL":
                    failed(w[6][:12], w[1], w[3])


def messages():
    low = cut.replace("-", "").replace(":", "")
    for f in glob.glob(os.path.join(root, "[acgmq]-00[1-3]", "outbox", "*-go-*.json")):
        if os.path.basename(f)[:16] < low:
            continue
        try:
            m = json.load(open(f))
        except (OSError, ValueError):
            continue
        s = re.match(r"(?:HAND )?GO\b[^\n]*?\b([0-9a-f]{40})\b", str(m.get("body", "")))
        if s and s.group(1) not in go:
            add(
                str(m.get("ts")),
                str(m.get("msg_id")),
                str(m.get("task_id")),
                str(m.get("to")),
                "-",
                s.group(1),
            )


def commits(*rev):
    res = []
    for blk in must(
        "log",
        "--no-merges",
        "--no-renames",
        "--format=%x01%H%x02%s",
        "--name-only",
        *rev,
    ).split("\x01")[1:]:
        head, _, rest = blk.partition("\n")
        h, _, subj = head.partition("\x02")
        res.append((h, subj, tuple(sorted(x for x in rest.splitlines() if x))))
    return res


def pids(*rev):
    out = git(
        "patch-id",
        "--stable",
        data=git("log", "-p", "--full-diff", "--no-merges", *rev)[1].encode(
            "utf-8", "surrogateescape"
        ),
    )[1]
    return {l.split()[0] for l in out.splitlines()}


M = "refs/remotes/origin/master"
since = "--since=" + iso(now - (days + 1) * 86400)


def unlanded(mine, have):
    """sha -> its commits that master has by neither subject and files nor patch-id"""
    left = {s: [c for c in cs if (c[1], c[2]) not in have] for s, cs in mine.items()}
    files = sorted({f for cs in left.values() for c in cs for f in c[2]})
    theirs = pids(since, M, "--", *files) if files else set()
    return {
        s: [c for c in cs if not pids("-1", c[0]) <= theirs] for s, cs in left.items()
    }


def how(ts, sha, left, key, subjects):
    """gone: git has no such commit; subject, issue: master may carry it reworked; lost: it does not"""
    if left is None:
        return "gone"
    if all(c[1] in subjects for c in left):
        return "subject"
    later = (
        key != "-"
        and git(
            "log",
            "-1",
            "--format=%h",
            "-E",
            "--grep=" + key + "([^0-9]|$)",
            "--since=" + ts,
            M,
        )[1]
    )
    return "issue" if later else "lost"


def origin_tips():
    """sha -> its branch on origin; a review/ branch wins over another name"""
    tips = {}
    for l in sorted(
        must("ls-remote", "origin", "refs/heads/*").splitlines(),
        key=lambda x: "refs/heads/review/" not in x,
    ):
        h, r = l.split("\t")
        tips.setdefault(h, r[len("refs/heads/") :])
    return tips


def absent(shas):
    out = git(
        "cat-file",
        "--batch-check=%(objecttype) %(objectname)",
        data="".join(s + "\n" for s in shas).encode(),
    )[1]
    return {l.split()[0] for l in out.splitlines() if l.endswith(" missing")}


def issue_of(text):
    key = re.search(r"SPL-[0-9]+", text)
    return key.group(0) if key else "-"


def fail_after(sha, key, keys):
    """the newest other sha of the same issue with a FAIL after this GO and no GO
    of its own since; one whose commit git no longer has: of the same task"""
    ts, _, task = go[sha][:3]
    gos = {s[:12]: g[0] for s, g in go.items()}
    hit = [
        (t, s)
        for s, (t, k) in fail.items()
        if t > max(ts, gos.get(s, ""))
        and s != sha[:12]
        and (keys[s] == key != "-" if s in keys else k == task != "-")
    ]
    return max(hit)[1] if hit else ""


def main():
    records()
    messages()
    mine, tips = {}, origin_tips() if go else {}
    want = absent(go) | absent({t for t in tips if t[:12] in fail})
    want = sorted(s for s in want if s in tips)
    if want:  # one fetch for all: one per sha took over 100 s for 247 GOs
        must("fetch", "--quiet", "--no-tags", "origin", *want)
    none, subj = absent(go), {}
    for sha in go:
        if sha in none or git("merge-base", "--is-ancestor", sha, M)[0] == 0:
            continue
        rc, b = git("merge-base", M, sha)
        mine[sha] = commits(b.strip() + ".." + sha) if rc == 0 else []
        subj[sha] = {c[1] for c in mine[sha]}

    def newer(s):
        return subj[s] and any(go[o][0] > go[s][0] and subj[s] <= subj[o] for o in subj)

    due = {
        s: cs
        for s, cs in mine.items()
        if go[s][0] <= ripe and lost.get(s, "") <= day and not newer(s)
    }
    master = commits(since, M) if due else []
    left = {
        s: cs for s, cs in unlanded(due, {(s, f) for _, s, f in master}).items() if cs
    }
    left.update({s: None for s in none if go[s][0] <= ripe and s not in lost})
    subjects = {s for _, s, _ in master}
    heads = "".join(s + "\n" for s in fail).encode()
    heads = must("cat-file", "--batch-check=%(objectname)", data=heads).split("\n")
    heads = [h for h in heads if SHA.fullmatch(h)]
    keys = must("log", "--no-walk", "--format=%H %s", *heads) if heads else ""
    keys = {l[:12]: issue_of(l[41:]) for l in keys.splitlines()}
    for sha, cs in sorted(left.items(), key=lambda x: go[x[0]][0]):
        # the head commit first: a stacked branch carries another issue's commits too
        key = issue_of(" ".join(c[1] for c in mine.get(sha, ())))
        state = how(go[sha][0], sha, cs, key, subjects)
        bad = fail_after(sha, key, keys) if state == "lost" else ""
        print(
            "\t".join(
                (
                    *go[sha],
                    sha,
                    key,
                    tips.get(sha, "-"),
                    "failed:" + bad if bad else state,
                    "1" if sha in lost else "0",
                    "1" if fail.get(sha[:12], ("",))[0] > go[sha][0] else "0",
                )
            )
        )


main()
