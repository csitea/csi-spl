#!/usr/bin/env python3
"""What an agy review session was shown of the changed code (SPL-9576).

usage: git diff -U<all lines> <base> <sha> | spl-review-line-shown.py lines
       <lines> | spl-review-line-shown.py log <transcript, or the session dir>
       <one log row per session> | spl-review-line-shown.py judge <sha>
lines  the added code lines as one JSON row: [[file, line number, text], ...];
       the diff carries each changed file whole, so a comment that spans lines
       is known by where it begins, never guessed from an added line
log    one JSON row: which of them (by index) a tool output of the session
       holds, which stand only in the part cut from an output, the review half
       its brief names, and a warning when the session cannot be judged
judge  prints the verdict; exit 3 when a cut line was never shown

The harness cuts the middle of a command output over about 10 KB and names the
file with all of it. The session keeps two logs: transcript.jsonl shortens
every long record for itself, transcript_full.jsonl holds what the model got.
Only the full one is read here.
"""

import json
import os
import re
import sys

FULL = "transcript_full.jsonl"
CUT = re.compile(r"^<truncated \d+ of \d+ bytes from the middle of the output>$", re.M)
CUT_FILE = re.compile(r"file://\S*/steps/(\d+)/output\.txt")
TASK = re.compile(r"sender=\S+/task-(\d+) .*finished with result", re.S)
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
# mail, briefs and seeds: what others told the reviewer, no look at the code
TOLD = re.compile(
    r"/(dispatch/(briefs|handoff)|spawn-remote/briefs|[a-z]-\d{3,}/(lifetime|inbox|outbox|archive))/"
    r"|\bspool\b[^|;&]*\s(recv|tail)\b"
)
HALF = re.compile(r"^Review-Half:\s*(CODE|TESTS)\b", re.M)
NOT_CODE = re.compile(
    r"(^|/)(tests?|testdata|fixtures|locales|node_modules|lang-review)/"
    r"|(_test\.go|\.(tst|test|spec)\.\w+|(^|/)test[-_][^/]*\.(sh|py))$"
    r"|\.(md|golden|snap|lock|sum|svg|tsv|txt|tfvars)$|(^|/)pnpm-lock\.yaml$"
    r"|^csi-spl-doc/|^csi-spl-cnf/.*\.json$"
)
HASH = re.compile(
    r"\.(sh|bash|inc|py|ya?ml|tf|toml|rb|conf|env)$|(^|/)(Makefile|Dockerfile)[^/]*$"
)
# the line comments and the block comments of a file, by its name
SYNTAX = (
    (HASH, "#", ()),
    (re.compile(r"\.sql$"), "--", ()),
    (re.compile(r"\.css$"), None, (("/*", "*/"),)),
    (re.compile(r"\.html$"), None, (("<!--", "-->"),)),
    (re.compile(r"\.vue$"), "//", (("/*", "*/"), ("<!--", "-->"))),
    (re.compile(r"\.(go|rs|ts|js|mjs|cjs|scss|proto)$"), "//", (("/*", "*/"),)),
)


def code_lines(path, lines):
    """The indexes of the lines that hold code: a word outside a comment. A
    comment over several lines counts as one only when it begins its line and
    ends in the file: in doubt a line is code."""
    line, blocks = next((s[1:] for s in SYNTAX if s[0].search(path)), (None, ()))
    code, end = set(), None
    for i, text in enumerate(lines):
        if end:
            if end not in text:
                continue
            text, end = text.split(end, 1)[1], None
        for a, b in blocks:
            text = re.sub(re.escape(a) + ".*?" + re.escape(b), " ", text).strip()
            if text.startswith(a) and any(b in t for t in lines[i + 1 :]):
                text, end = "", b
        if re.search(r"\w", text) and not (line and text.strip().startswith(line)):
            code.add(i)
    return code


def added(diff):
    rows, path, num, left, hunk = [], "", 0, 0, []
    for raw in diff.split("\n"):
        head = re.match(r"@@ -\S+ \+(\d+)(?:,(\d+))? @@", raw) if not left else None
        if head:
            num, left, hunk = int(head.group(1)), int(head.group(2) or 1), []
        elif left and raw[:1] in ("+", " "):
            hunk.append((raw[0], raw[1:].strip()))
            left -= 1
            if not left and path and not NOT_CODE.search(path):
                code = code_lines(path, [t for _, t in hunk])
                rows += [
                    [path, num + i, t]
                    for i, (sign, t) in enumerate(hunk)
                    if sign == "+" and i in code
                ]
        elif not left and raw.startswith("+++ "):
            path = raw[6:].rstrip("\t") if raw.startswith("+++ b/") else ""
    return rows


def full_log(path):
    if os.path.isdir(path):
        for sub in ("", "logs", ".system_generated/logs"):
            f = os.path.join(path, sub, FULL)
            if os.path.isfile(f):
                return f
    return os.path.join(path if os.path.isdir(path) else os.path.dirname(path), FULL)


def records(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            try:
                rec = json.loads(raw)
            except ValueError:
                continue
            if isinstance(rec, dict) and isinstance(rec.get("step_index"), int):
                yield rec


def outputs(path):
    """(call, text) per tool output: a direct one, or a background task's end."""
    calls = {}
    for rec in records(path):
        step, kind, text = rec["step_index"], rec.get("type"), rec.get("content")
        if kind == "PLANNER_RESPONSE":
            for i, call in enumerate(rec.get("tool_calls") or []):
                args = call.get("args") if isinstance(call, dict) else None
                args = args if isinstance(args, dict) else {}
                calls[step + 1 + i] = "%s %s" % (
                    args.get("CommandLine", ""),
                    args.get("Path", ""),
                )
        elif isinstance(text, str) and kind == "GENERIC":
            yield calls.get(step, ""), ANSI.sub("", text)
        elif isinstance(text, str) and kind == "SYSTEM_MESSAGE":
            task = TASK.search(text)
            if task:
                yield calls.get(int(task.group(1)), ""), ANSI.sub("", text)


def cut_text(path, text):
    """All of an output that was cut; None when its file cannot be read."""
    name = CUT_FILE.search(text)
    if not name:
        return None
    root = os.path.dirname(os.path.dirname(path))
    try:
        with open(
            os.path.join(root, "steps", name.group(1), "output.txt"),
            encoding="utf-8",
            errors="replace",
        ) as fh:
            return ANSI.sub("", fh.read())
    except OSError:
        return None


def is_of(path, call, text):
    """An output shows a file: it, or its command, names it. A line that a cut
    test log happens to hold too is no look at the code."""
    return path in text or os.path.basename(path) in call


def log(path, rows):
    path = full_log(path)
    out = {"rows": rows, "shown": [], "cut": [], "half": "", "warn": ""}
    shown, cut, gone, seen = [], [], 0, 0
    try:
        for call, text in outputs(path):
            seen += 1
            if TOLD.search(call) and not re.search(r"\bgit\b", call):
                half = HALF.search(text)
                out["half"] = out["half"] or (half.group(1) if half else "")
                continue
            shown.append(text)
            if CUT.search(text):
                whole = cut_text(path, text)
                gone += whole is None
                cut.append((call, whole or ""))
    except OSError as e:
        out["warn"] = "%s cannot be read (%s)" % (path, e.strerror)
        return out
    if not seen:
        out["warn"] = "%s holds no tool output in a form this check knows" % path
        return out
    shown = "\n".join(shown)
    out["shown"] = [i for i, r in enumerate(rows) if r[2] in shown]
    left = set(range(len(rows))) - set(out["shown"])
    out["cut"] = [
        i
        for i in sorted(left)
        if any(rows[i][2] in t and is_of(rows[i][0], c, t) for c, t in cut)
    ]
    if gone and len(left) > len(out["cut"]):
        out["warn"] = "the full text of %d cut output(s) of %s is gone" % (gone, path)
    return out


def spans(nums):
    runs = []
    for n in sorted(nums):
        if runs and n == runs[-1][1] + 1:
            runs[-1][1] = n
        else:
            runs.append([n, n])
    more = ", ..." if len(runs) > 5 else ""
    return ", ".join(str(a) if a == b else "%d-%d" % (a, b) for a, b in runs[:5]) + more


def by_file(rows, idx):
    files = {}
    for i in sorted(idx):
        files.setdefault(rows[i][0], []).append(rows[i][1])
    return files


def judge(sha, logs):
    rows = logs[0]["rows"]
    shown = {i for g in logs for i in g["shown"]}
    cut = {i for g in logs for i in g["cut"]} - shown
    never = set(range(len(rows))) - shown - cut
    warns = [g["warn"] for g in logs if g["warn"]]
    for w in warns:
        print(
            "WARN SHOWN not checked in full, a cut of the changed code may be missed: %s"
            % w
        )
    if never and not warns:
        files = by_file(rows, never)
        print(
            "NOTE SHOWN %d of %d changed code lines were never printed in this session (no cut, not refused): %s"
            % (
                len(never),
                len(rows),
                "; ".join("%s %s" % (f, spans(n)) for f, n in list(files.items())[:5]),
            )
        )
    for f, nums in by_file(rows, cut).items():
        print(
            "MISSING SHOWN %s lines %s: cut from the middle of a tool output and never opened. Read them "
            "(git show %s:%s | sed -n %d,%dp), then run this check again"
            % (f, spans(nums), sha[:12], f, nums[0], nums[0] + 59)
        )
    if not cut and not warns:
        print(
            "SHOWN OK no changed code line is left in a cut output (%d of %d printed)"
            % (len(shown), len(rows))
        )
    return 3 if cut else 0


def main(argv):
    if argv[1:] == ["lines"]:
        print(json.dumps(added(sys.stdin.read())))
    elif argv[1:2] == ["log"] and len(argv) == 3:
        print(json.dumps(log(argv[2], json.load(sys.stdin))))
    elif argv[1:2] == ["judge"] and len(argv) == 3:
        logs = [json.loads(raw) for raw in sys.stdin if raw.strip()]
        halves = [g["half"] for g in logs if g["half"]]
        return 0 if halves[:1] == ["TESTS"] else judge(argv[2], logs)
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
