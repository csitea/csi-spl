#!/usr/bin/env python3
"""Flag a test line that asserts a fixed wall-clock bound of 10 s or less.

The lint-test-timing part of do_check_pre_push_lint (SPL-8395 row 2). A
fixed short bound holds on an idle box and fails on a loaded one: the
spawn-window test's `[ "$took" -lt 10 ]` refused two pushes at load 23.
A test waits on its event instead (wait_event, developer guide 2.12.6), or
scales its bound by the box load.

A hit, in a *.tst.sh / test-*.sh:

  elapsed   an elapsed time compared with a literal upper bound of <= 10 s:
            `$((SECONDS - t0)) -le 3`, `(( el < 5 ))`, `[ "$took" -lt 10 ]`,
            where the variable was set from SECONDS, EPOCHSECONDS or
            `date +%s` in the same file (`date +%s%3N` -> milliseconds)
  timeout   `timeout [-k N] [-s SIG] N cmd` with a literal N <= 10 s
  sleep     `sleep N; <check>` / `sleep N && <check>`, or a `sleep N` line
            followed by a check line, N <= 10 s; a poll loop (`break` on
            the line) is a wait, not a hit

and in a *_test.go:

  elapsed   time.Since(..), or a variable set from it, compared with a
            literal duration <= 10 s (`d > 5*time.Second`)
  after     `time.After(<literal duration <= 10 s>)`

A bound that is not a literal (`$((5 * scale))`, `refreshWait + time.Second`)
is not a hit: it can scale. A comment line is not code.

Only ADDED lines are reported with --diff-base <rev>: the lines of
`git diff -U0 -M <rev>...HEAD` (run in the current directory) of the files
named. Without it, every line of every file is reported (the count mode).
--ok "<file:line> ..." allows those hits: each is printed as ALLOWED.

Exit 0 clean (allowed hits included), 1 hits, 2 usage or git error.
"""

import re
import subprocess
import sys

MAX_S = 10.0

# shell: variables that hold an elapsed time, and their unit
SH_CLOCK = (
    r"(?:\$?\{?SECONDS\}?|\$?\{?EPOCHSECONDS\}?|\$\(\s*date\s+\+%s(%3N|%N)?\s*\))"
)
SH_ASSIGN = re.compile(
    r"(?:^|[\s;(])(?:local\s+|declare\s+(?:-i\s+)?)?([A-Za-z_]\w*)=\$\(\(\s*"
    + SH_CLOCK
    + r"\s*-"
)
SH_ARITH_ASSIGN = re.compile(r"\(\(\s*([A-Za-z_]\w*)\s*=\s*" + SH_CLOCK + r"\s*-")
SH_TIMEOUT = re.compile(
    r"(?:^|[\s;&|(!{`'\"])timeout\s+"
    r"((?:(?:-k|-s|--kill-after|--signal)\s+\S+\s+|--\S+\s+|-v\s+|--(?:kill-after|signal)=\S+\s+)*)"
    r"[\"']?(\d+(?:\.\d+)?)(s?)[\"']?(?=[\s;)|&]|$)"
)
SH_SLEEP = re.compile(
    r"(?:^|[\s;&|(])sleep\s+[\"']?(\d+(?:\.\d+)?)(s?)[\"']?(?=[\s;)|&]|$)"
)
SH_CHECK = re.compile(
    r"^(?:\[\[?\s|test\s|!\s|grep\s|kill\s+-0\b|check\w*\s|assert\w*\s|pass\b|fail\b|eq\s|has\s|if\s)"
)

# go: a literal duration, and time.Since
GO_UNIT = {"Second": 1.0, "Millisecond": 0.001, "Microsecond": 1e-6, "Nanosecond": 1e-9}
GO_DUR = (
    r"(?:(\d+(?:\.\d+)?)\s*\*\s*)?time\.(Second|Millisecond|Microsecond|Nanosecond)"
)
GO_ASSIGN = re.compile(r"\b([A-Za-z_]\w*)\s*:?=\s*time\.Since\(")
GO_AFTER = re.compile(r"\btime\.After\(\s*" + GO_DUR + r"\s*\)")


def _go_secs(num, unit):
    return float(num or 1) * GO_UNIT[unit]


def _is_comment(line):
    return line.lstrip().startswith(("#", "//"))


def sh_clock_vars(lines):
    """{name: scale}: scale 1 for seconds, 1000 for ms, 1e9 for ns."""
    out = {}
    for line in lines:
        if _is_comment(line):
            continue
        for rx in (SH_ASSIGN, SH_ARITH_ASSIGN):
            for m in rx.finditer(line):
                fmt = m.group(2) or ""
                out[m.group(1)] = (
                    1000.0 if fmt == "%3N" else (1e9 if fmt == "%N" else 1.0)
                )
    return out


def _sh_elapsed(line, clock):
    names = "|".join(sorted(map(re.escape, clock), key=len, reverse=True))
    terms = [r"\$\(\(\s*\$?SECONDS\s*-\s*\$?\{?\w+\}?\s*\)\)"]
    if names:
        terms.append(r"\"?\$\{?(?:" + names + r")\}?\"?")
    left = "(" + "|".join(terms) + ")"
    rx_test = re.compile(left + r"\s+-(lt|le)\s+\"?(\d+(?:\.\d+)?)\"?(?![\w.])")
    rx_rev = re.compile(r"(?<![\w.$])\"?(\d+(?:\.\d+)?)\"?\s+-(gt|ge)\s+" + left)
    for m in rx_test.finditer(line):
        yield m.group(1), float(m.group(3))
    for m in rx_rev.finditer(line):
        yield m.group(3), float(m.group(1))
    # (( ... )): SECONDS - x < N, or a clock var < N
    for body in re.findall(r"\(\(([^()]*(?:\([^()]*\)[^()]*)*)\)\)", line):
        aterms = [r"\$?SECONDS\s*-\s*\$?\w+"]
        if names:
            aterms.append(r"\$?(?:" + names + r")\b")
        rx = re.compile(
            r"(?<![\w$])("
            + "|".join(aterms)
            + r")\s*<=?\s*(\d+(?:\.\d+)?)(?![\w.])(?!\s*[-+*/%])"
        )
        for m in rx.finditer(body):
            yield m.group(1), float(m.group(2))


def _scale_of(term, clock):
    name = re.sub(r"[\"${}]", "", term).strip()
    if "SECONDS" in name:
        return 1.0
    return clock.get(name, 1.0)


def sh_hits(lines):
    clock = sh_clock_vars(lines)
    for i, line in enumerate(lines):
        if _is_comment(line):
            continue
        for term, bound in _sh_elapsed(line, clock):
            if bound / _scale_of(term, clock) <= MAX_S:
                yield i, "elapsed"
                break
        if any(float(m.group(2)) <= MAX_S for m in SH_TIMEOUT.finditer(line)):
            yield i, "timeout"
        if "break" not in line and any(
            _sleep_checks(line, m, lines[i + 1 :]) for m in SH_SLEEP.finditer(line)
        ):
            yield i, "sleep"


def _sleep_checks(line, m, after):
    """A `sleep N` (N <= MAX_S) that a check follows: on the line, or next."""
    if float(m.group(1)) > MAX_S:
        return False
    rest = line[m.end() :].lstrip()
    if rest.startswith((";", "&&")):
        return SH_CHECK.match(rest.lstrip(";&").lstrip()) is not None
    if not rest or rest.startswith("#"):
        nxt = next((ln.strip() for ln in after if ln.strip()), "")
        return SH_CHECK.match(nxt) is not None
    return False


def go_hits(lines):
    since = {
        m.group(1)
        for ln in lines
        for m in GO_ASSIGN.finditer(ln)
        if not _is_comment(ln)
    }
    names = "|".join(sorted(map(re.escape, since), key=len, reverse=True))
    left = (
        r"(?:time\.Since\([^()]*\)"
        + (r"|\b(?:" + names + r")\b" if names else "")
        + ")"
    )
    # an upper bound: elapsed > D / >= D, or D < elapsed / D <= elapsed;
    # D must be the whole operand (no + - after it)
    fwd = re.compile(left + r"\s*>=?\s*" + GO_DUR + r"(?!\s*[-+*/])")
    rev = re.compile(r"(?<![\w.])" + GO_DUR + r"\s*<=?\s*" + left)
    for i, line in enumerate(lines):
        if _is_comment(line):
            continue
        hit = None
        for rx in (fwd, rev):
            for m in rx.finditer(line):
                if _go_secs(m.group(1), m.group(2)) <= MAX_S:
                    hit = "elapsed"
        if hit:
            yield i, hit
        for m in GO_AFTER.finditer(line):
            if _go_secs(m.group(1), m.group(2)) <= MAX_S:
                yield i, "after"
                break


def hits_of(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().split("\n")
    except OSError as exc:
        print("timing-assert-lint: cannot read %s: %s" % (path, exc), file=sys.stderr)
        return None, []
    fn = go_hits if path.endswith("_test.go") else sh_hits
    return lines, list(fn(lines))


def added_lines(base, files):
    """{file: set(line numbers)} of the lines base...HEAD adds to <files>.

    No pathspec: a pathspec of the new paths hides a renamed file's old
    path from -M, and the moved file would read as all added (R7 a-371 W1).
    The whole diff is read and only <files> are kept.
    """
    cmd = ["git", "diff", "-U0", "-M", "--no-color", base + "...HEAD"]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        print(
            "timing-assert-lint: %s failed: %s" % (" ".join(cmd), res.stderr.strip()),
            file=sys.stderr,
        )
        return None
    out, cur = {}, None
    for ln in res.stdout.split("\n"):
        if ln.startswith("+++ "):
            cur = ln[6:] if ln.startswith("+++ b/") else None
            if cur is not None:
                out.setdefault(cur, set())
        elif ln.startswith("@@") and cur is not None:
            m = re.match(r"@@ -\S+ \+(\d+)(?:,(\d+))? @@", ln)
            start, cnt = (
                int(m.group(1)),
                int(m.group(2) if m.group(2) is not None else 1),
            )
            out[cur].update(range(start, start + cnt))
    return out


def main(argv):
    base, ok, files = None, set(), []
    it = iter(argv)
    for a in it:
        if a == "--diff-base":
            base = next(it, None)
        elif a == "--ok":
            ok.update(next(it, "").split())
        else:
            files.append(a)
    if not files or (base is not None and not base):
        print(
            "usage: timing-assert-lint.py [--diff-base REV] [--ok 'file:line ...'] <file>...",
            file=sys.stderr,
        )
        return 2
    added = added_lines(base, files) if base else None
    if base and added is None:
        return 2
    bad = 0
    for f in files:
        lines, hits = hits_of(f)
        if lines is None:
            bad += 1
            continue
        seen = set()
        for i, kind in hits:
            n = i + 1
            if (n, kind) in seen or (added is not None and n not in added.get(f, ())):
                continue
            seen.add((n, kind))
            loc = "%s:%d" % (f, n)
            text = lines[i].strip()
            if loc in ok:
                print("ALLOWED %s: %s: %s" % (loc, kind, text))
                continue
            bad += 1
            print("TIMING %s: %s: %s" % (loc, kind, text))
    if bad:
        print(
            "timing-assert-lint: %d fixed wall-clock bound(s) of <= %g s in a test -- wait on the event "
            "(wait_event in csi-spl-orc/src/bash/tests/wait-event.inc.sh) or scale the bound by load; "
            "a reviewed one: SPL_TIMING_ASSERT_OK='<file:line> ...' (logged)"
            % (bad, MAX_S)
        )
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
