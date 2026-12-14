#!/usr/bin/env python3
"""Find {n}, {n,} and {n,m} intervals in the regexes of awk programs.

Why (SPL-8000): mawk 1.3.4 20200120 (Debian 12's awk) has no interval
support: `/^[0-9]{6}$/` is read as a literal "{6}" and silently matches
nothing, so the script reads an empty value instead of failing. Newer mawk
builds and gawk do match, so a test on another box proves nothing. The
portable forms: spell the class out (`/^[0-9][0-9][0-9][0-9][0-9][0-9]$/`)
or test the length (`length($0) == 6 && /^[0-9]+$/`).

Usage: awk-regex-interval-scan.py <file>...
  A *.awk file is read as one awk program. Any other file is read as shell:
  every `awk`, `gawk`, `mawk` or `nawk` command word is followed to its
  program argument (one shell word: '...', "..." and bare parts, over any
  number of lines; `-F x`, `-v k=v` and `--` are skipped; with `-f` there is
  no inline program). Scanned in the program: every /regex/ literal and every
  "string" (a string can be a dynamic regex). A `-v k=v` whose k the program
  uses as a regex (`~ k`, `!~ k`, match / sub / gsub / split) is scanned too:
  its value, and the shell variable it names (`-v rx="$X_RX"`), resolved to
  the last X_RX='...' / "..." before the awk word in the same file, else, for
  an UPPER_CASE name, to its assignment in any scanned file. A shell variable
  spliced into the program ('"$X_RX"') is resolved the same way. Comment
  lines (first non-blank char `#`) are skipped. Not seen: a program or a
  regex that comes from a command substitution or ENVIRON at run time.
Output: one `<file>:<line>: <token>` per hit; exit 1 on a hit, 0 on none,
2 on a usage or read error.
grep -E, sed -E and bash [[ =~ ]] intervals are not awk and are not flagged.
"""

import re
import sys

INTERVAL = re.compile(r"(?<!\\)\{[0-9]+(,[0-9]*)?\}")
AWK_WORD = re.compile(r"(?<![\w./-])(?:[gmn]?awk)(?=[\s'\"]|$)")
# NAME='...' / NAME="..." (after local, export, ...: a blank before NAME)
ASSIGN = re.compile(r"(?<![\w.$/-])([A-Za-z_]\w*)=('[^'\n]*'|\"[^\"\n]*\")")
VAR_REF = re.compile(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)")
# awk names used as a regex: `~ k`, `!~ k`, match(s, k), sub(k, ..),
# gsub(k, ..), split(s, a, k).
REGEX_USE = re.compile(
    r"~\s*([A-Za-z_]\w*)\b(?!\s*\()"
    r"|\bmatch\s*\([^,()]*,\s*([A-Za-z_]\w*)\s*\)"
    r"|\bg?sub\s*\(\s*([A-Za-z_]\w*)\s*,"
    r"|\bsplit\s*\([^,()]*,[^,()]*,\s*([A-Za-z_]\w*)\s*\)"
)
# After one of these, a '/' in awk starts a regex, not a division.
REGEX_LEAD = set("(,~!&|{};:?=\n")


def line_of(text, pos, base):
    return base + text.count("\n", 0, pos)


def quoted_dq(src, i, out):
    """Copy a "..." word part at src[i] into out; return the index after it."""
    n, j = len(src), i + 1
    while j < n and src[j] != '"':
        if src[j] == "\\" and j + 1 < n and src[j + 1] in '"\\$`':
            out.append(src[j + 1])
            j += 2
            continue
        out.append(src[j])
        j += 1
    return j + 1


def cmd_subst_end(src, i):
    """Index of the ')' that closes the $( at src[i]."""
    depth, j, n = 0, i + 1, len(src)
    while j < n:
        if src[j] == "(":
            depth += 1
        elif src[j] == ")":
            depth -= 1
            if depth == 0:
                return j
        j += 1
    return n


def shell_word(src, i):
    """Read one shell word at src[i]; return (literal text, end index)."""
    out, n = [], len(src)
    while i < n and src[i] not in " \t\n;|&<>)":
        c = src[i]
        if c == "'":
            j = src.find("'", i + 1)
            j = n if j < 0 else j
            out.append(src[i + 1 : j])
            i = j + 1
        elif c == '"':
            i = quoted_dq(src, i, out)
        elif c == "\\" and i + 1 < n:
            if src[i + 1] != "\n":
                out.append(src[i + 1])
            i += 2
        elif src.startswith("$(", i):
            j = cmd_subst_end(src, i)
            out.append(src[i : j + 1])
            i = j + 1
        else:
            out.append(c)
            i += 1
    return "".join(out), i


def skip_blank(src, i):
    while i < len(src) and src[i] in " \t":
        i += 1
    if src.startswith("\\\n", i):
        return skip_blank(src, i + 2)
    return i


def regex_end(prog, i):
    """Index of the '/' that closes the regex literal opened at prog[i]."""
    j, n, cls = i + 1, len(prog), False
    while j < n and prog[j] != "\n":
        if prog[j] == "\\":
            j += 2
            continue
        if prog[j] == "[" and not cls:
            cls = True
            # a ']' right after '[' or '[^' is a member
            if prog.startswith("^]", j + 1):
                j += 2
            elif prog.startswith("]", j + 1):
                j += 1
        elif prog[j] == "]" and cls:
            cls = False
        elif prog[j] == "/" and not cls:
            break
        j += 1
    return j


def awk_tokens(prog):
    """Yield (offset, text) for every regex literal and string in prog."""
    i, n, prev = 0, len(prog), "\n"
    while i < n:
        c = prog[i]
        if c == "#":
            j = prog.find("\n", i)
            i = n if j < 0 else j
            continue
        if c == '"':
            j = i + 1
            while j < n and prog[j] != '"' and prog[j] != "\n":
                j += 2 if prog[j] == "\\" else 1
            yield i, prog[i : j + 1]
            i, prev = j + 1, '"'
            continue
        if c == "/" and prev in REGEX_LEAD:
            j = regex_end(prog, i)
            yield i, prog[i : j + 1]
            i, prev = j + 1, "/"
            continue
        if not c.isspace():
            prev = c
        elif c == "\n" and prev in REGEX_LEAD:
            prev = "\n"
        i += 1


def regex_names(prog):
    return {g for m in REGEX_USE.finditer(prog) for g in m.groups() if g}


class Shell:
    """One shell file: its assignments, to resolve $NAME at an offset."""

    def __init__(self, path, src, assigns, global_vars):
        self.path, self.src, self.global_vars = path, src, global_vars
        self.assigns = assigns

    def value(self, name, at):
        val = None
        for off, k, v in self.assigns:
            if off >= at:
                break
            if k == name:
                val = v
        if val is None:
            val = self.global_vars.get(name)
        return val

    def var_hits(self, text, at, line, hits):
        for m in VAR_REF.finditer(text):
            val = self.value(m.group(1), at)
            if val is not None and INTERVAL.search(val):
                hits.append(f"{self.path}:{line}: ${m.group(1)} = {val}")


def scan_program(path, prog, base_line, hits):
    for off, tok in awk_tokens(prog):
        if INTERVAL.search(tok):
            hits.append(f"{path}:{line_of(prog, off, base_line)}: {tok}")


def blank_comments(src):
    """Blank shell comment lines, keeping offsets and newlines."""
    return re.sub(r"(?m)^[ \t]*#.*$", lambda m: " " * len(m.group(0)), src)


def awk_args(src, i):
    """Read the args of the awk word ending at src[i].

    Returns (vars, prog, prog_at): vars is [(name, value, offset)] of the
    -v assignments; prog is None when there is no inline program.
    """
    vars_ = []
    while True:
        i = skip_blank(src, i)
        if i >= len(src) or src[i] in "\n;|&)":
            return vars_, None, i
        start = i
        word, i = shell_word(src, i)
        if word in ("-F", "-v"):
            i = skip_blank(src, i)
            at = i
            val, i = shell_word(src, i)
            if word == "-v":
                vars_.append((val.partition("=")[0], val.partition("=")[2], at))
            continue
        if word.startswith("-v") and len(word) > 2:
            kv = word[2:]
            vars_.append((kv.partition("=")[0], kv.partition("=")[2], start))
            continue
        if word in ("-f", "--file"):
            return vars_, None, i
        if word == "--" or (word.startswith("-") and len(word) > 1):
            continue
        return vars_, word, start


def scan_shell(sh, hits):
    src = sh.src
    for m in AWK_WORD.finditer(src):
        vars_, prog, prog_at = awk_args(src, m.end())
        if prog is None:
            continue
        line = line_of(src, prog_at, 1)
        sh.var_hits(prog, m.start(), line, hits)
        scan_program(sh.path, prog, line, hits)
        used = regex_names(prog)
        for name, val, at in vars_:
            if name not in used:
                continue
            vline = line_of(src, at, 1)
            if INTERVAL.search(val):
                hits.append(f"{sh.path}:{vline}: -v {name}={val}")
            sh.var_hits(val, m.start(), vline, hits)


def main(argv):
    if not argv:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        return 2
    hits, rc, srcs = [], 0, {}
    for path in argv:
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                srcs[path] = fh.read()
        except OSError as err:
            print(
                f"awk-regex-interval-scan: cannot read {path}: {err}", file=sys.stderr
            )
            rc = 2
    global_vars, assigns = {}, {}
    for path, src in srcs.items():
        if not path.endswith(".awk"):
            srcs[path] = src = blank_comments(src)
            assigns[path] = [
                (m.start(), m.group(1), m.group(2)[1:-1]) for m in ASSIGN.finditer(src)
            ]
            global_vars.update((k, v) for _, k, v in assigns[path] if k == k.upper())
    for path, src in srcs.items():
        if path.endswith(".awk"):
            scan_program(path, src, 1, hits)
        else:
            scan_shell(Shell(path, src, assigns[path], global_vars), hits)
    for h in hits:
        print(h)
    if rc:
        return rc
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
