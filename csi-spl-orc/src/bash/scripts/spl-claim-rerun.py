#!/usr/bin/env python3
"""spl-claim-rerun.py - parse and run one `command` of a doc claim, read-only.

The runner of do_spl_claim_reruns_check (spec 193 section 4.1 S1). It never
hands the claim to a shell: it splits the text into words with its own
POSIX-style tokenizer (quotes, backslashes), refuses every shell construct
but `|`, checks each pipeline stage's de-quoted argv against a per-reader
rule, and runs the stages with subprocess (shell=False).

  check <root> <cwd> <cmd>            exit 0, or 1 and the reason on stdout
                                      (the path rule waits for the run's cwd)
  run <root> <cwd> <secs> <out> <err> <cmd>
                                      exit 0 ran clean, 1 a stage failed,
                                      124 timed out, 2 refused (the reason in <err>)

Refused (never run): `;` `&` `&&` `||` `<` `>` `(` `)` a newline, `$` and a
backtick (unquoted or in double quotes), an unquoted `#` or `~` starting a
word, an unmatched quote; a redirect other than `2>/dev/null` (dropped: the
runner keeps stderr itself); a path that is absolute or resolves outside
<root> (an attached option value and a symlink included); any command that
is not an allow-listed reader (no awk, no jq: a language is not a reader), and
per reader the options and scripts that write or run (sort -o/-T, find -exec,
sed -i/w/e/r, git --output/--ext-diff/-O, --files0-from, ...); a long option
matches as getopt_long does, by any unambiguous prefix. sed always runs with
--sandbox, so GNU sed itself refuses e, r and w. A guard, not a sandbox.
"""

import glob
import os
import re
import signal
import subprocess
import sys

READERS = {
    "head",
    "tail",
    "grep",
    "egrep",
    "fgrep",
    "ls",
    "wc",
    "cat",
    "sort",
    "uniq",
    "cut",
    "tr",
    "comm",
    "nl",
    "tac",
    "paste",
    "basename",
    "dirname",
    "realpath",
    "readlink",
    "stat",
    "du",
    "find",
    "sed",
    "git",
}
OPS = set(";&|<>()\n")
GIT_SUBS = {
    "log",
    "show",
    "ls-tree",
    "ls-files",
    "rev-parse",
    "grep",
    "diff",
    "cat-file",
    "merge-base",
    "rev-list",
    "blame",
    "shortlog",
    "describe",
    "for-each-ref",
    "count-objects",
    "name-rev",
}
GIT_BAD = {
    "--output",
    "--ext-diff",
    "--open-files-in-pager",
    "--textconv",
    "--filters",
    "--exec",
    "--upload-pack",
    "--paginate",
}
GREP_LIKE = {"grep", "egrep", "fgrep"}


class Refused(Exception):
    """A claim the runner will not run; the message says why."""


class Words:
    """The tokenizer state: the words and operators so far, the word being built."""

    def __init__(self):
        self.out, self.word, self.pat, self.started = [], [], [], False

    def add(self, c, literal):
        self.word.append(c)
        self.pat.append(glob.escape(c) if literal else c)
        self.started = True

    def flush(self):
        if self.started:
            self.out.append(("".join(self.word), "".join(self.pat)))
        self.word, self.pat, self.started = [], [], False


def _in_double(cmd, i, w):
    """One char inside double quotes; the index of the last char read, or -1 at the closing quote."""
    c = cmd[i]
    if c == '"':
        return -1
    if c in "$`":
        raise Refused("an expansion ($ or a backtick) is not run")
    if c == "\\" and i + 1 < len(cmd) and cmd[i + 1] in '"\\$`':
        i += 1
    w.add(cmd[i], True)
    return i


def _unquoted(cmd, i, w):
    """One char outside quotes; the index of the last char read, or the new quote char."""
    c = cmd[i]
    if c == "\\":
        if i + 1 >= len(cmd):
            raise Refused("a trailing backslash")
        w.add(cmd[i + 1], True)
        return i + 1
    if c in " \t":
        w.flush()
    elif c in OPS:
        w.flush()
        j = i
        while j + 1 < len(cmd) and cmd[j + 1] in OPS:
            j += 1
        w.out.append((cmd[i : j + 1], None))
        return j
    elif c in "$`":
        raise Refused("an expansion ($ or a backtick) is not run")
    elif c in "#~" and not w.started:
        raise Refused(f"an unquoted '{c}' starting a word is not run")
    else:
        w.add(c, False)
    return i


def tokenize(cmd):
    """Words as (text, glob pattern) and operators as (op, None)."""
    w, quote, i = Words(), None, 0
    while i < len(cmd):
        c = cmd[i]
        if quote == "'":
            if c == "'":
                quote = None
            else:
                w.add(c, True)
        elif quote == '"':
            j = _in_double(cmd, i, w)
            if j < 0:
                quote = None
            else:
                i = j
        elif c in "'\"":
            quote, w.started = c, True
        else:
            i = _unquoted(cmd, i, w)
        i += 1
    if quote:
        raise Refused("an unmatched quote")
    w.flush()
    return w.out


def stages(tokens):
    """The pipeline as word lists; `2>/dev/null` dropped, every other operator refused."""
    res, cur, i = [], [], 0
    while i < len(tokens):
        text, pat = tokens[i]
        if pat is not None:
            cur.append((text, pat))
        elif (
            text == ">"
            and cur
            and cur[-1] == ("2", "2")
            and tokens[i + 1 : i + 2] == [("/dev/null", "/dev/null")]
        ):
            cur.pop()
            i += 1
        elif text != "|":
            raise Refused(
                f"'{text.strip() or 'newline'}': only | joins commands, no redirect but 2>/dev/null"
            )
        elif not cur:
            raise Refused("an empty pipeline segment")
        else:
            res.append(cur)
            cur = []
        i += 1
    if not cur:
        raise Refused("an empty pipeline segment")
    res.append(cur)
    return res


def expand(words, cwd):
    """De-quoted argv; an unquoted glob is expanded in cwd as a shell would (no match: kept)."""
    argv = []
    for n, (text, pat) in enumerate(words):
        hits = sorted(glob.glob(pat, root_dir=cwd)) if n and glob.has_magic(pat) else []
        argv.extend(hits or [text])
    return argv


def _values(arg):
    """The arg, an option's =value, and every tail of a short cluster (-f../x: f../x, ../x, ...)."""
    vals = [arg]
    if arg.startswith("-") and "=" in arg:
        vals.append(arg.split("=", 1)[1])
    if re.match(r"^-[A-Za-z0-9]", arg):
        k = 1
        while k < len(arg) and arg[k].isalnum():
            k += 1
            vals.append(arg[k:])
    return [v for v in vals if v]


def inside(root, cwd, arg):
    """False when an arg, an option's =value or an attached value is absolute, or resolves
    (.. or a symlink) outside root."""
    for v in _values(arg):
        if v.startswith("/"):
            return False
        full = os.path.join(cwd, v)
        if re.search(r"(^|/)\.\.(/|$)", v) or os.path.lexists(full):
            real = os.path.realpath(full)
            if real != root and not real.startswith(root + os.sep):
                return False
    return True


# git long options that exist under their own name and also prefix a refused one: an exact
# name wins in git's parse-options (git diff --text is not --textconv). Only names no
# opt_has reader lacks: sort, wc and du have no --file, so there --file= IS --files0-from
EXACT = {"--text", "--filter"}


def long_is(a, long_opts):
    """True when a long option names one of long_opts, whole or by a prefix (getopt_long)."""
    name = a.split("=", 1)[0]
    if name in long_opts:
        return True
    return (
        len(name) > 2
        and name not in EXACT
        and any(lo.startswith(name) for lo in long_opts)
    )


def opt_has(argv, letters, long_opts):
    """True when an option before `--` names one of long_opts (any prefix) or is a short
    cluster holding one of letters."""
    for a in argv[1:]:
        if a == "--":
            return False
        if a.startswith("--"):
            if long_is(a, long_opts):
                return True
        elif a.startswith("-") and len(a) > 1 and any(ch in letters for ch in a[1:]):
            return True
    return False


# a bracket expression is one unit: a delimiter inside [...] does not end the regex
_BRACKET = r"\[\^?\]?(?:\[:[a-z]+:\]|[^\]\n])*\]"
_RE = r"/(?:" + _BRACKET + r"|[^/\\\n\[]|\\.)*/I?"
_ADDR = r"(?:\d+|\$|" + _RE + r")"
_SUBST = (
    r"s(?P<d>[^\\\n\w\s\[])(?:" + _BRACKET + r"|(?!(?P=d))[^\\\n\[]|\\.)*(?P=d)"
    r"(?:(?!(?P=d))[^\\\n]|\\.)*(?P=d)[gpiIm0-9]*"
)
_Y = r"y(?P<e>[^\\\n\w\s])(?:(?!(?P=e))[^\\\n])*(?P=e)(?:(?!(?P=e))[^\\\n])*(?P=e)"
SED_CMD = re.compile(
    r"\s*(?:" + _ADDR + r"(?:\s*,\s*" + _ADDR + r")?)?\s*!?\s*"
    r"(?:[pdqQnNPDhHgGxlz=]|" + _SUBST + "|" + _Y + r")\s*(?:;|\n|$)"
)


def sed_ok(script):
    """True for a script of print/delete/quit/hold commands, s///[gpiIm N] and y/// only."""
    pos = 0
    while pos < len(script):
        m = SED_CMD.match(script, pos)
        if not m or m.end() == pos:
            return False
        pos = m.end()
    return True


def _sed_args(argv):
    """(scripts, files) of a sed argv; Refused on an option that writes, reads a script or is unknown."""
    scripts, files, i = [], [], 1
    while i < len(argv):
        a = argv[i]
        if a in ("-e", "--expression"):
            if i + 1 >= len(argv):
                raise Refused("sed -e with no script")
            scripts.append(argv[i + 1])
            i += 1
        elif a.startswith("--expression="):
            scripts.append(a.split("=", 1)[1])
        elif (
            a.startswith("-")
            and a != "-"
            and not (
                re.fullmatch(r"-[nErsuz]+", a)
                or a
                in (
                    "--quiet",
                    "--silent",
                    "--regexp-extended",
                    "--null-data",
                    "--posix",
                    "--separate",
                    "--sandbox",
                )
            )
        ):
            raise Refused(f"sed option '{a}' is not allowed (no -i, -f, ...)")
        elif not a.startswith("-") or a == "-":
            files.append(a)
        i += 1
    return scripts, files


def check_sed(argv):
    scripts, files = _sed_args(argv)
    if not scripts and files:
        scripts.append(files.pop(0))
    if not scripts:
        return "sed with no script"
    if not all(sed_ok(s) for s in scripts):
        return "sed script is not p/d/q/n/=/s///[gpiI]/y/// only (no w, W, e, r)"
    return None


def git_sub(argv):
    """The index of a git argv's subcommand, past -C <dir> and --no-pager."""
    i = 1
    while i < len(argv) and argv[i] in ("-C", "--no-pager"):
        i += 2 if argv[i] == "-C" else 1
    return i


def check_git(argv):
    i = git_sub(argv)
    if i >= len(argv):
        return "git with no subcommand"
    if argv[i] not in GIT_SUBS:
        return f"'git {argv[i]}' is not an allow-listed reader"
    if opt_has(argv[i:], "O", GIT_BAD):
        return "git may not write or run (--output, --ext-diff, -O, ...)"
    return None


def operands(argv):
    """The non-option args: `-` (stdin) is one, and every arg after `--`."""
    res, opts = [], True
    for a in argv[1:]:
        if opts and a == "--":
            opts = False
        elif not opts or a == "-" or not a.startswith("-"):
            res.append(a)
    return res


def check_stage(argv):
    name = argv[0]
    if name not in READERS:
        return f"'{name}' is not an allow-listed reader"
    if name in ("sort", "wc", "du") and opt_has(argv, "", {"--files0-from"}):
        return f"{name} --files0-from reads a list of paths the guard never sees"
    rules = {
        "sort": lambda: (
            opt_has(
                argv, "oT", {"--output", "--compress-program", "--temporary-directory"}
            )
            and "sort may not write (-o, -T) or run (--compress-program)"
        ),
        "tail": lambda: (
            opt_has(argv, "fF", {"--follow", "--retry"}) and "tail -f does not end"
        ),
        "uniq": lambda: len(operands(argv)) > 1 and "uniq with an output file writes",
        "find": lambda: (
            any(
                re.fullmatch(
                    r"-(delete|exec|execdir|ok|okdir|fprint0?|fprintf|fls|files0-from|L|H|follow)",
                    a,
                )
                for a in argv
            )
            and "find may not write, run or follow a symlink (-L, -H, -follow)"
        ),
        "sed": lambda: check_sed(argv),
        "git": lambda: check_git(argv),
    }
    return rules.get(name, lambda: None)() or None


def plan(root, cwd, cmd, paths=True):
    """The argv of every stage, or Refused; paths=False leaves the path rule to the run (its cwd)."""
    root, cwd = os.path.realpath(root), os.path.realpath(cwd)
    argvs = []
    for words in stages(tokenize(cmd)):
        bad = [t for t, _ in words[1:] if paths and not inside(root, cwd, t)]
        if bad:
            raise Refused(f"path '{bad[0]}' is absolute or outside the tree")
        argv = expand(words, cwd)
        if argv[0] == "sed":
            argv.insert(1, "--sandbox")
        why = check_stage(argv)
        if why:
            raise Refused(why)
        bad = [a for a in argv[1:] if paths and not inside(root, cwd, a)]
        if bad:
            raise Refused(f"path '{bad[0]}' is absolute or outside the tree")
        argvs.append(argv)
    return argvs


def ok_rc(argv, rc, last):
    """No failure: 0; 1 from a grep or a git grep/diff (no hit, a difference); SIGPIPE upstream."""
    if rc == 0 or (not last and rc == -signal.SIGPIPE):
        return True
    if rc != 1:
        return False
    if argv[0] in GREP_LIKE:
        return True
    i = git_sub(argv)
    return argv[0] == "git" and i < len(argv) and argv[i] in ("grep", "diff")


def _kill(procs):
    for p in procs:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        p.wait()


def run(cwd, secs, out_path, err_path, argvs):
    """Runs the pipeline with no shell; 0 clean, 1 a stage failed, 124 timed out."""
    env = dict(os.environ, GIT_PAGER="cat", PAGER="cat", GIT_OPTIONAL_LOCKS="0")
    env.pop("GIT_EXTERNAL_DIFF", None)
    procs, prev = [], subprocess.DEVNULL
    with open(out_path, "wb") as out, open(err_path, "wb") as err:
        for n, argv in enumerate(argvs):
            last = n == len(argvs) - 1
            p = subprocess.Popen(
                argv,
                cwd=cwd,
                env=env,
                stdin=prev,
                stderr=err,
                stdout=out if last else subprocess.PIPE,
                start_new_session=True,
            )
            if prev is not subprocess.DEVNULL:
                prev.close()
            prev = p.stdout
            procs.append(p)
        try:
            for p in procs:
                p.wait(timeout=secs)
        except subprocess.TimeoutExpired:
            _kill(procs)
            return 124
    last = len(procs) - 1
    return (
        0
        if all(
            ok_rc(a, p.returncode, n == last)
            for n, (a, p) in enumerate(zip(argvs, procs))
        )
        else 1
    )


def main(args):
    mode = args[0] if args else ""
    try:
        if mode == "check" and len(args) == 4:
            plan(args[1], args[2], args[3], paths=False)
            return 0
        if mode == "run" and len(args) == 7:
            return run(
                args[2], int(args[3]), args[4], args[5], plan(args[1], args[2], args[6])
            )
    except Refused as e:
        if mode == "check":
            print(e)
            return 1
        with open(args[5], "w", encoding="utf-8") as err:
            print(e, file=err)
        return 2
    except OSError as e:
        print(e, file=sys.stderr)
        return 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
