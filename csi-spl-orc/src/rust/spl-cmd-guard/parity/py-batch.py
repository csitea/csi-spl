#!/usr/bin/env python3
"""The Python side of the spl-cmd-guard differential (SPL-5392), in one
process, so a corpus of 10^5 commands takes seconds, not hours.

  py-batch.py verdicts <force-push-guard.inc.sh>       NUL-separated commands
      on stdin; one line each, as `spl-cmd-guard batch` prints it: "0", or
      "2<TAB><reason>". The matcher source is the library's own
      _FORCE_PUSH_GUARD_PY, loaded the way spool-agent-hook.sh loads it.
  py-batch.py heredoc <heredoc-collision-guard.inc.sh>   the same, `batch heredoc`
  py-batch.py kill <kill-target-guard.inc.sh>   the same, `batch kill`; "3" = Left
  py-batch.py payloads <force-push-guard-hook.sh> <file>...
      "<file>|<answer>" per payload file: the hook's own extractor, with the
      hook's bash around it ($(cat) and $( ) drop NULs and trailing newlines):
      NONE, CMD:<command>, or unreadable. Newlines in an answer print as \\n.
  py-batch.py classes <binary>
      this Python's \\w, \\s and isdigit() against the binary's, one probe command
      per code point but NUL and the surrogates; rc 1 on a difference.
"""

import contextlib
import io
import re
import subprocess
import sys
import unicodedata


class Left(Exception):
    """Python's walk came to a part that kill.rs leaves to Python."""


class Wrap(set):
    def __contains__(self, word):  # segment() asks WRAP before it judges a word
        if word in "tmux send-keys send ssh eval screen su runuser".split():
            raise Left
        return super().__contains__(word)

    def text(self, cmd):  # in place of the two send-keys regexes over the whole text
        if "tmux" in cmd and "send" in cmd:
            raise Left
        return ()

    search = finditer = text


def ascii_only(names):  # ps prints any other character by the locale
    def judged(args):
        if re.search("[^ -~]", " ".join([w for w in args.split(" ") if w][:2])):
            raise Left
        return names(args)

    return judged


class Patterns:  # pkill() searches "tmux" first, with the pattern it was given
    error, match, split = re.error, re.match, re.split

    def search(pat, text):
        if text == "tmux" and re.search(r"[\\.*+?{}\[\]()]|[^|]\^", pat):
            raise Left
        return re.search(pat, text)


def verdicts(lib, var="_FORCE_PUSH_GUARD_PY"):
    src = subprocess.run(
        ["bash", "-c", '. "$1"; printf %s "${!2}"', "_", lib, var],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    g = {"__name__": "spl-cmd-guard-parity"}
    exec(compile(src, lib, "exec"), g)  # noqa: S102 -- the guard library itself, from the tree
    if var == "_KILL_TARGET_GUARD_PY":
        g["WRAP"] = g["RAW_EXIT"] = g["TMUX_WORD"] = Wrap(g["WRAP"])
        g.update(names=ascii_only(g["names"]), re=Patterns)
    data = sys.stdin.buffer.read().decode("utf-8", "replace")
    cmds = data.split("\0")
    if cmds and cmds[-1] == "":
        cmds.pop()
    out = sys.stdout
    for cmd in cmds:
        try:
            why = g["check"](cmd)  # the heredoc check returns its reason
            out.write("2\t%s\n" % why.replace("\n", "\\n") if why else "0\n")
        except g.get("Refuse", ()) as e:
            out.write("2\t%s\n" % str(e).replace("\n", "\\n"))
        except Left:
            out.write("3\n")
        except Exception as e:  # the library's main() answers the same
            out.write("2\tguard error %s (fail closed)\n" % type(e).__name__)


def extractor(hook):
    text = open(hook, encoding="utf-8").read()
    code = (
        text.split("py_extract() {", 1)[1]
        .split("python3 -c '", 1)[1]
        .split("' 2>/dev/null", 1)[0]
    )
    if "SHELL = {" not in code:
        raise SystemExit("py-batch: the extractor was not found in " + hook)
    return compile(code, hook, "exec")


def payloads(hook, files):
    code = extractor(hook)
    for f in files:
        with open(f, "rb") as fh:
            raw = fh.read().replace(b"\0", b"").rstrip(b"\n")
        out = io.StringIO()
        try:
            sys.stdin = io.TextIOWrapper(
                io.BytesIO(raw), encoding="utf-8", errors="strict"
            )
            with contextlib.redirect_stdout(out):
                exec(code, {"__name__": "__main__"})  # noqa: S102 -- the hook's own extractor
            res = out.getvalue()
        except SystemExit as e:
            res = out.getvalue() if e.code in (None, 0) else None
        except Exception:
            res = None
        if res is not None:
            try:
                res = (
                    res.encode("utf-8", "strict")
                    .replace(b"\0", b"")
                    .rstrip(b"\n")
                    .decode("utf-8")
                )
            except UnicodeEncodeError:
                res = None
        sys.stdout.write(
            "%s|%s\n" % (f, "unreadable" if res is None else res.replace("\n", "\\n"))
        )


# By Unicode version, what a newer Python adds to 3.11's \w and isdigit() and the
# binary refuses to follow. An unlisted version is red: measure it, add its row.
ADDED = {"14.0": (0, 0), "15.0": (4388, 20), "15.1": (5010, 20), "16.0": (9392, 100)}


def classes(binary):
    word, digit = ADDED.get(unicodedata.unidata_version[:4], (-1, -1))
    chars = [chr(i) for i in range(1, 0x110000) if not 0xD800 <= i < 0xE000]
    bad = 0
    for name, probe, refused, extra in (
        ("word", "\"git push%s '", re.compile(r"\W").match, word),
        ("space", "x%sSPL_PREPUSH_OVERRIDE=1 '", re.compile(r"[\s;&|(`]").match, 0),
        ("digit", "git -C '1%s' >x push -f", lambda c: not c.isdigit(), digit),
    ):
        cmds = "".join(probe % c + "\0" for c in chars).encode()
        out = subprocess.check_output([binary, "batch"], input=cmds)
        got = [ln[:1] == b"2" for ln in out.splitlines()]
        pairs = [(bool(refused(c)), g) for c, g in zip(chars, got)]
        n = (len(got), pairs.count((True, False)), pairs.count((False, True)))
        ok = n == (len(chars), 0, extra)
        bad += not ok
        print("ok" if ok else "DIFFERS", name, "(asked, wrongly allowed, extra)", n)
    return bad > 0


def main():
    if sys.argv[1] == "verdicts":
        verdicts(sys.argv[2])
    elif sys.argv[1] == "heredoc":
        verdicts(sys.argv[2], "_HEREDOC_COLLISION_PY")
    elif sys.argv[1] == "classes":
        sys.exit(classes(sys.argv[2]))
    elif sys.argv[1] == "kill":
        verdicts(sys.argv[2], "_KILL_TARGET_GUARD_PY")
    else:
        payloads(sys.argv[2], sys.argv[3:])


if __name__ == "__main__":
    main()
