#!/usr/bin/env python3
"""Flag a code line that decides by a box name (SPL-9201, spec 058 section 11).

What differs from box to box is a key of the box's configuration, never a
test on its name. In every tracked .sh, .jq, .awk, .go and .py file outside a
test, a hit is a line of code, not a comment, that holds a box name as

  - one side of a comparison or an assigned value  == <box>, BOX=<box>
  - a case pattern                                 <box>), case "<box>":
  - the default of a variable                      ${BOX:-<box>}

A name in prose, in a comment or as another word's part is not a hit. A line
whose word is no box (a package type) says so: "box-name-ok: <why>".

The names: the "names" row of the baseline, plus the boxes: section of the
private overlay (csi-spl-doc/doc/md/private-overlay.md) when this box has one;
a hit on one of those is printed without the name.

Ratchet: <tree>/.box-name-baseline.txt rows are <file>|<hits>. A file with
more hits than its row (none = 0) fails; with fewer, the row is too high and
fails too, so the list only shrinks.

Usage: box-name-lint.py [<tree>]   (default: the current dir)
Exit 0 clean, 1 findings, 2 usage or no baseline.
"""

import os
import re
import sys

BASELINE = ".box-name-baseline.txt"
CODE = (".sh", ".jq", ".awk", ".go", ".py")
SKIP_DIRS = {".git", "node_modules", "tests", "testdata", "tpl-gen"}
OK_MARK = "box-name-ok:"


def overlay_names():
    """The box ids of the private overlay's boxes: section."""
    path = os.environ.get("SPL_PRIVATE_CNF") or os.path.expanduser(
        "~/.gcp/.csi/csi-spl-private.yaml"
    )
    names, inside = set(), False
    try:
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                if re.match(r"[^\s#]", line):
                    inside = line.startswith("boxes:")
                    continue
                row = re.match(r"\s+box-hidden-\d+:\s*([a-z0-9][a-z0-9-]*)", line)
                if inside and row:
                    names.add(row.group(1))
    except OSError:
        pass
    return names


def load_baseline(path):
    """The names row and the {file: hits} rows; exits 2 on a bad file."""
    names, rows = [], {}
    try:
        with open(path, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except OSError as exc:
        sys.exit(f"box-name: no baseline, the scan proved nothing: {exc}")
    for line in lines:
        if not line.strip() or line.startswith("#"):
            continue
        key, _, value = line.partition("|")
        if key == "names":
            names = value.split()
        elif value.isdigit():
            rows[key] = int(value)
        else:
            sys.exit(f"box-name: bad baseline row: {line}")
    if not names:
        sys.exit("box-name: the baseline has no names row")
    return names, rows


def hit_regex(names):
    """One regex for the three shapes."""
    name = "(?:" + "|".join(re.escape(n) for n in sorted(names, key=len)[::-1]) + ")"
    word = rf"[\"']?{name}[\"']?(?![\w.@/-])"
    quoted = rf"(?:\"{name}\"|'{name}')"
    return re.compile(
        rf"(?:==?|!=|=~|\s-eq|\s-ne)\s*\^?{word}"
        rf"|{quoted}\s*(?:==|!=)"
        rf"|(?:^\s*|;;\s*|\sin\s+|\|\s*)\(?{word}\s*(?:\)|\|(?!\|))"
        rf"|\bcase\s[^:]*{quoted}[^:]*:"
        rf"|:[-=]{name}\}}"
    )


def code_part(line, mark):
    """The line without its comment; a mark inside quotes is no comment."""
    quote, i = "", 0
    while i < len(line):
        char = line[i]
        if quote:
            if char == "\\" and quote == '"':
                i += 1
            elif char == quote:
                quote = ""
        elif char in "\"'`":
            quote = char
        elif line.startswith(mark, i) and (i == 0 or line[i - 1] in " \t;"):
            return line[:i]
        i += 1
    return line


def scan(path, regex, names):
    """The 1-based numbers of the lines of one file that hit."""
    with open(path, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    if not any(name in text for name in names):
        return []
    mark = "//" if path.endswith(".go") else "#"
    hits = []
    for number, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith(mark) or OK_MARK in line:
            continue
        if regex.search(code_part(line, mark)):
            hits.append(number)
    return hits


def code_files(tree):
    """Every code file of the tree outside the tests, relative to it."""
    for base, dirs, files in os.walk(tree):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for name in sorted(files):
            if name.endswith(CODE) and not name.endswith((".tst.sh", "_test.go")):
                yield os.path.relpath(os.path.join(base, name), tree)


def main(argv):
    if len(argv) > 2:
        print("usage: box-name-lint.py [<tree>]", file=sys.stderr)
        return 2
    tree = argv[1] if len(argv) == 2 else "."
    names, rows = load_baseline(os.path.join(tree, BASELINE))
    names = set(names) | overlay_names()
    regex = hit_regex(names)
    bad = 0
    for path in code_files(tree):
        allowed = rows.pop(path, 0)
        hits = scan(os.path.join(tree, path), regex, names)
        if len(hits) > allowed:
            bad += 1
            where = ", ".join(f"{path}:{n}" for n in hits)
            print(
                f"box-name: {where} ({len(hits)} found, {allowed} in the baseline)"
                " -- code decides by a key of the box config, never by a box name"
                " (spec 058 section 11)"
            )
        elif len(hits) < allowed:
            bad += 1
            print(f"box-name: {path}: lower its {BASELINE} row to {len(hits)}")
    for path in rows:
        bad += 1
        print(f"box-name: {path}: no such file, delete its {BASELINE} row")
    return 1 if bad else 0


if __name__ == "__main__":
    # sys.exit(<text>) is status 1; a broken setup is 2, apart from a finding
    try:
        sys.exit(main(sys.argv))
    except SystemExit as stop:
        if isinstance(stop.code, str):
            print(stop.code, file=sys.stderr)
            sys.exit(2)
        raise
