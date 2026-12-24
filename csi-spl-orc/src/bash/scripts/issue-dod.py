#!/usr/bin/env python3
"""The Definition of Done block of an issue description (SPL-8208).

The block, as the hub reads it (internal/hub/issue_dod.go, the same parse):

    Definition of Done:
    - AC verified: <evidence>
    - Review passed: <evidence>
    - GO given: <evidence>
    - Checks green: <evidence>
    - Traceability complete: <evidence>
    - Deployed: <evidence>

A line with no evidence holds `pending`. The doc:
csi-spl-doc/doc/md/issue-definition-of-done.md.

Usage:
  issue-dod.py skeleton                      the block, every line pending
  issue-dod.py show DESC_FILE                the block only; exit 2 when none
  issue-dod.py missing DESC_FILE             the lines with no evidence, one
                                             per line; exit 2 when no block
  issue-dod.py fill DESC_FILE [--if-block] NAME=EVIDENCE...
                                             the description with those lines
                                             set; no block: one is appended
                                             (--if-block: printed unchanged)
NAME is a line name or its short form: ac, review, go, checks, trace, deploy.
"""

import re
import sys

LINES = [
    "AC verified",
    "Review passed",
    "GO given",
    "Checks green",
    "Traceability complete",
    "Deployed",
]
SHORT = {"ac": 0, "review": 1, "go": 2, "checks": 3, "trace": 4, "deploy": 5}
NO_EVIDENCE = {"", "pending", "-", "—", "tbd", "todo", "none", "n/a"}
PLACEHOLDER = {"pending", "tbd", "todo", "none"}
UNSET = "to be defined"  # the hub's IssueAttrDefault


def no_evidence(value):
    """The hub's dodNoEvidenceValue: a placeholder, a value that starts with a
    placeholder word or with UNSET, or an n/a with no (why)."""
    v = value.strip().lower()
    if v in NO_EVIDENCE:
        return True
    words = v.split()
    if words and words[0].strip(".,:;!?()") in PLACEHOLDER:
        return True
    if " ".join(words[:3]).strip(".,:;!?()") == UNSET:
        return True
    return v.startswith("n/a") and "(" not in v


HEAD_RX = re.compile(
    r"^\s*(?:#{1,6}\s*)?\**\s*definition of done\s*\**\s*:?\s*\**\s*$", re.I
)
ITEM_RX = re.compile(r"^\s*[-*]\s+(?:\[[ xX]\]\s+)?\**([^:*]+?)\**\s*:\s*(.*?)\s*$")


def block(rows):
    """(head index, {lower name: (row index, evidence)}, end index) or None."""
    for n, row in enumerate(rows):
        if not HEAD_RX.match(row):
            continue
        items, end = {}, n + 1
        for k in range(n + 1, len(rows)):
            if not rows[k].strip():
                if items:
                    break
                end = k + 1
                continue
            m = ITEM_RX.match(rows[k])
            if not m:
                break
            items[m.group(1).strip().lower()] = (k, m.group(2))
            end = k + 1
        return n, items, end
    return None


def missing(items):
    return [l for l in LINES if no_evidence(items.get(l.lower(), (0, ""))[1])]


def skeleton(ev=None):
    ev = ev or {}
    return ["Definition of Done:"] + [
        "- %s: %s" % (l, ev.get(l, "pending")) for l in LINES
    ]


def parse_sets(args):
    sets = {}
    for a in args:
        name, sep, val = a.partition("=")
        if not sep:
            raise ValueError("not NAME=EVIDENCE: %r" % a)
        key = name.strip().lower()
        idx = SHORT.get(key)
        if idx is None:
            idx = next((i for i, l in enumerate(LINES) if l.lower() == key), None)
        if idx is None:
            raise ValueError("no such Definition of Done line: %r" % name)
        sets[LINES[idx]] = " ".join(val.split())
    return sets


def fill(text, sets, if_block):
    rows = text.split("\n")
    b = block(rows)
    if b is None:
        if if_block:
            return text
        return (
            text.rstrip("\n")
            + ("\n\n" if text.strip() else "")
            + "\n".join(skeleton(sets))
            + "\n"
        )
    _, items, end = b
    add = []
    for l in LINES:
        if l not in sets:
            if l.lower() not in items:
                add.append("- %s: pending" % l)
            continue
        if l.lower() in items:
            rows[items[l.lower()][0]] = "- %s: %s" % (l, sets[l])
        else:
            add.append("- %s: %s" % (l, sets[l]))
    rows[end:end] = add
    return "\n".join(rows)


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 1
    op = argv[1]
    if op == "skeleton":
        print("\n".join(skeleton()))
        return 0
    if op not in ("missing", "fill", "show") or len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 1
    with open(argv[2], encoding="utf-8") as f:
        text = f.read()
    if op in ("missing", "show"):
        rows = text.split("\n")
        b = block(rows)
        if b is None:
            return 2
        if op == "show":
            print("\n".join(r for r in rows[b[0] : b[2]] if r.strip()))
            return 0
        for l in missing(b[1]):
            print(l)
        return 0
    rest = argv[3:]
    if_block = "--if-block" in rest
    rest = [a for a in rest if a != "--if-block"]
    try:
        sets = parse_sets(rest)
    except ValueError as e:
        print("issue-dod.py: %s" % e, file=sys.stderr)
        return 1
    sys.stdout.write(fill(text, sets, if_block))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
