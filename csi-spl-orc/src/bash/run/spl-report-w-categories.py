#!/usr/bin/env python3
"""The parser of do_spl_report_w_categories (spec 208 section 2.3, SPL-9254).

usage: spl-report-w-categories.py <spool root> <since epoch> <until epoch>
                                  <categories yaml> <top n> <box name>
Read-only: prints the report on stdout. rc 2: the table cannot be used.
"""

import calendar
import json
import os
import re
import sys
import time

AGENT = re.compile(r"[A-Za-z]+-[0-9]+")
BOXES = ("inbox", "outbox", "archive")
ENFORCED = ("gate", "brief-rule", "none")
NONE = "uncategorized"

# A verdict opens its message (an optional from_agent: line and markup may come
# first), so a brief, a READY or a relay that quotes one is no verdict.
VERDICT = re.compile(
    r"\A\s*(?:from_agent:[^\n]*\n)?[\s*`>#-]*review: ([a-z]+-[0-9]{3,})(?:@([\w-]+))? [a-z]+ (PASS|FAIL) ([0-9a-f]{7,40})\b",
    re.I,
)
REF = r"[WN] ?[0-9]+[a-z]?"
START = re.compile(
    r"^[\s>*#|`(\[-]*(?:[0-9]+[.)] )?[*`(\[]*(" + REF + r")\b(?![-/]\d)(.*)$"
)
CLOSED = r"(?:closed|folded|fixed|resolved)\b"
SHUT = re.compile(
    r"[\s*:|.,)-]*(?:\([^)]*\)[\s:*]*)?(?:of r[0-9]+[: ]*)?(?:(?:is|are|now|all|verified|partly) )*(?:"
    + CLOSED
    + r"|partly\b)",
    re.I,
)
# What ends a finding's text: the way to fix it, or the next part of the message.
END = re.compile(r"\bfix(?:ed)?(?: means)?\s*[:=]|\bwhat fixed means\b", re.I)
PART = re.compile(
    r"^\W*(?:takeover brief|do_spl_review_line_check|line[- ]check|review-line check|scope notes?)\b|^#",
    re.I,
)
CLAUSE = re.compile(r";|\.(?: |$)")
NEG = re.compile(r"\b(?:not|no|never)\b|n't\b", re.I)
# On a PASS a W<n> is a finding only when its clause says so: the others name a
# finding of an earlier round, or the control that proved its fix.
OPEN = re.compile(r"\b(?:open|blocking)\b|(?:\bnot|n't) (?:yet )?" + CLOSED, re.I)
PLANT = re.compile(r"[\s:(]*(?:plants?|planted|mut(?:ant)?s?|revert|controls?)\b", re.I)
MAX_TEXT = 350  # the headline: a word deep in the details names no category


def spool_files(root, since):
    """Every message file under an agent's three boxes, live or retired,
    written at or after since; None for each file or folder it cannot read."""
    for top in (root, os.path.join(root, ".retired")):
        for agent in names(top) or []:
            if not AGENT.match(agent):
                continue
            boxes = names(os.path.join(top, agent))
            for box in [None] if boxes is None else [b for b in boxes if b in BOXES]:
                files = box and names(os.path.join(top, agent, box))
                if files is None:
                    yield None
                    continue
                for name in files:
                    path = os.path.join(top, agent, box, name)
                    try:
                        if name.endswith(".json") and os.stat(path).st_mtime >= since:
                            yield path
                    except OSError:
                        yield None


def names(folder):
    """The sorted names in a folder, [] when it is none, None when unreadable."""
    try:
        return sorted(os.listdir(folder))
    except (FileNotFoundError, NotADirectoryError):
        return []
    except OSError:
        return None


def epoch(ts):
    try:
        return calendar.timegm(
            time.strptime(re.sub(r"\.[0-9]+", "", ts), "%Y-%m-%dT%H:%M:%SZ")
        )
    except (TypeError, ValueError):
        return None


def read_messages(root, since, until):
    """(the window's messages, once per msg_id, oldest first; copies; skipped)"""
    seen, copies, skipped = {}, 0, 0
    for path in spool_files(root, since):
        if path is None:
            skipped += 1
            continue
        try:
            with open(path, encoding="utf-8") as fh:
                msg = json.load(fh)
        except (OSError, ValueError):  # ValueError: not JSON, or not UTF-8
            skipped += 1
            continue
        if (
            not isinstance(msg, dict)
            or not isinstance(msg.get("body"), str)
            or not msg.get("msg_id")
        ):
            skipped += 1
            continue
        at = epoch(msg.get("ts"))
        if at is None:
            skipped += 1
        elif since <= at < until:
            if msg["msg_id"] in seen:
                copies += 1
            else:
                seen[msg["msg_id"]] = (at, msg)
    order = sorted(seen.values(), key=lambda x: (x[0], x[1]["msg_id"]))
    return [m for _, m in order], copies, skipped


def body_findings(body):
    """{W ref: text} of the finding lines of a FAIL's body, closed ones out."""
    out, ref, lines = {}, None, body.split("\n")
    for line in lines[1:] + [""]:
        hit = START.match(line)
        if hit or PART.match(line):
            ref = None
        if hit and hit.group(1)[0] in "Ww":
            name = hit.group(1).replace(" ", "").upper()
            if name not in out and not SHUT.match(hit.group(2)):
                ref, out[name] = name, hit.group(2)
        elif ref and len(out[ref]) < MAX_TEXT:
            out[ref] += "\n" + line
    return out


def read_part_findings(body, passed):
    """{W ref: text} of the open W<n> clauses in the review line's read: part."""
    out = {}
    line = next((x for x in body.split("\n") if "review: " in x), "")
    if " | read: " not in line:
        return out
    for clause in CLAUSE.split(line.split(" | read: ", 1)[1].split(" | log: ", 1)[0]):
        lead = re.match(
            r"[\s*`>-]*((?:"
            + REF
            + r")(?:(?: ?(?:-|\.\.|/|&|\+|,) ?| and | )"
            + REF
            + r")*)\b(.*)",
            clause,
            re.I,
        )
        if not lead or (re.search(CLOSED, clause, re.I) and not NEG.search(clause)):
            continue
        if PLANT.match(lead.group(2)) or (passed and not OPEN.search(clause)):
            continue
        for ref in re.findall(r"\bW ?[0-9]+", lead.group(1), re.I):
            out.setdefault(ref.replace(" ", "").upper(), lead.group(2))
    return out


def verdicts(messages):
    """One verdict per (reviewer, sha, result): the same verdict sent again
    under another msg_id adds only the findings the first one did not carry."""
    out = {}
    for msg in messages:
        hit = VERDICT.match(msg["body"])
        if not hit:
            continue
        who, box, result, sha = hit.groups()
        passed = result.upper() == "PASS"
        found = {} if passed else body_findings(msg["body"])
        found = found or read_part_findings(msg["body"], passed)
        one = out.setdefault(
            (who.lower(), sha[:7].lower(), result.upper()), {"box": "", "found": {}}
        )
        one["box"] = one["box"] or (box or "")
        for ref, text in found.items():
            one["found"].setdefault(ref, (msg["msg_id"], text))
    return out


def load_table(path):
    import yaml

    with open(path, encoding="utf-8") as fh:
        table = yaml.safe_load(fh)
    ids = set()
    for cat in table["categories"]:
        cid = cat["id"]
        if cid in ids or cid == NONE or not re.fullmatch(r"[a-z0-9-]+", cid):
            raise ValueError(f"category id '{cid}' is doubled, reserved or no slug")
        ids.add(cid)
        if cat["enforced"] not in ENFORCED:
            raise ValueError(
                f"{cid}: enforced must be one of {', '.join(ENFORCED)}, got '{cat['enforced']}'"
            )
        if (cat["enforced"] == "none") == bool(cat.get("by")):
            raise ValueError(
                f"{cid}: by: names what enforces it; it goes with gate or brief-rule, never with none"
            )
        if not cat["title"] or not cat["patterns"]:
            raise ValueError(f"{cid}: title and patterns are required")
        cat["rx"] = [re.compile(p, re.I) for p in cat["patterns"]]
    return table


def categorize(text, cats):
    """The id of the category whose pattern matches earliest in the text."""
    end = END.search(text, 1)
    text = " ".join((text[: end.start()] if end else text)[:MAX_TEXT].split())
    best, at = NONE, len(text) + 1
    for cat in cats:
        for rx in cat["rx"]:
            hit = rx.search(text)
            if hit and hit.start() < at:
                best, at = cat["id"], hit.start()
    return best


def headline(text):
    return re.sub(r"[\s*`|]+", " ", text).strip(" .:-")[:140]


def task_text(cat, count, days, samples, head):
    return f"""TASK w-category-{cat["id"]}
Issue-Note: ("Turn the review-finding category {cat["id"]} into a check or a brief rule (spec 208 part 7)"); the spawn files it
Issue-Role: own
Epic: {head["epic"]}
Spec: {head["spec"]}
Class: feature
Kind: simple_coding
Priority: 2
Topic: {head["topic"]}

{count} W findings in {days:g} days: {cat["title"]}. Nothing enforces it today.
Read these verdicts: {", ".join(samples)}.
Build ONE of: a check in the push gate that refuses it (with a test and its
red control), or, when code cannot see it, one short rule in the lane skills.
In the same change set enforced: and by: of {cat["id"]} in
csi-spl-cnf/csi-spl/w-categories.yaml.
END TASK"""


def report(found, table, top, days):
    """Print the ranked table, the uncategorized findings and the task texts."""
    groups = {}
    for msg_id, text in found:
        groups.setdefault(categorize(text, table["categories"]), []).append(
            (msg_id, text)
        )
    loose = groups.pop(NONE, [])
    order = [c["id"] for c in table["categories"]]
    cats = {c["id"]: c for c in table["categories"]}
    ranked = sorted(groups, key=lambda c: (-len(groups[c]), order.index(c)))[:top]
    for rank, cid in enumerate(ranked, 1):
        cat = cats[cid]
        samples = list(dict.fromkeys(m for m, _ in groups[cid]))[:3]
        print(
            f"W{rank} {cid} count={len(groups[cid])} share={100 * len(groups[cid]) / len(found):.1f}% "
            f"enforced={cat['enforced']} by={cat.get('by') or '-'} samples={','.join(samples)}"
        )
        print(f"   {cat['title']}")
    print(
        f"W- {NONE} count={len(loose)}"
        + (f" share={100 * len(loose) / len(found):.1f}%" if found else "")
    )
    for msg_id, text in loose:
        print(f"   {msg_id} {headline(text)}")
    for cid in ranked:
        if cats[cid]["enforced"] == "none":
            samples = list(dict.fromkeys(m for m, _ in groups[cid]))[:3]
            print(task_text(cats[cid], len(groups[cid]), days, samples, table["task"]))


def main(argv):
    root, since, until, path, top, box = (
        argv[1],
        int(argv[2]),
        int(argv[3]),
        argv[4],
        int(argv[5]),
        argv[6],
    )
    try:
        table = load_table(path)
    except (OSError, ImportError, ValueError, KeyError, TypeError, re.error) as err:
        print(f"FATAL {path}: {type(err).__name__}: {err}", file=sys.stderr)
        return 2
    except Exception as err:  # yaml.YAMLError: yaml is imported in load_table
        print(f"FATAL {path} is not valid yaml: {err}", file=sys.stderr)
        return 2
    messages, copies, skipped = read_messages(root, since, until)
    seen = verdicts(messages)
    found = [f for one in seen.values() for f in one["found"].values()]
    fails = [one for key, one in seen.items() if key[2] == "FAIL"]
    homes = {}
    for one in seen.values():
        homes[one["box"] or "unnamed"] = homes.get(one["box"] or "unnamed", 0) + 1
    print(
        f"W_CATEGORIES messages={len(messages)} copies={copies} files_skipped={skipped} verdicts={len(seen)} "
        f"fail={len(fails)} fail_without_w={sum(not one['found'] for one in fails)} findings={len(found)}"
    )
    print(
        f"boxes read: {box}; reviewers' boxes: "
        + (" ".join(f"{b}={n}" for b, n in sorted(homes.items())) or "none")
    )
    report(found, table, top, (until - since) / 86400)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
