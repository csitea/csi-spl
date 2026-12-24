#!/usr/bin/env python3
"""The overruled W findings of the R7 reviewers (spec 208 section 3.4, SPL-9255).

usage: spl-review-false-w.py record <spool root> <msg_id> <W n> <vendor> <by> <reason>
       spl-review-false-w.py report <spool root> <since epoch> <until epoch>
record adds one row to <spool root>/dispatch/false-w.tsv; report only reads.
The verdicts and their findings come from the reader of part 7
(spl-report-w-categories.py beside this file), so both reports count the same.
"""

import fcntl
import importlib.util
import os
import sys
import time

MIN_FINDINGS = 10  # fewer W findings than this say nothing about a vendor
MAX_PERCENT = 15  # above it the vendor's review prompt is tightened (owner)
FIELDS = 8  # ts msg_id ref vendor reviewer sha by reason


def load_reader():
    path = os.path.join(
        os.path.dirname(os.path.realpath(__file__)), "spl-report-w-categories.py"
    )
    spec = importlib.util.spec_from_file_location("w_reader", path)
    mod = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(mod)
    return mod


def head_of(reader, body):
    """(verdict key, vendor) of a verdict's body, None when it is no verdict."""
    hit = reader.VERDICT.match(body)
    if not hit:
        return None
    who, _, result, sha = hit.groups()
    vendor = (
        hit.group(0).split()[-3].lower()
    )  # the match ends `<vendor> PASS|FAIL <sha>`
    return (who.lower(), sha[:7].lower(), result.upper()), vendor


def refuse(why):
    print(f"FATAL {why}", file=sys.stderr)
    return 1


def record(reader, root, msg_id, ref, vendor, by, reason):
    """Add the ruling, once per message and W number."""
    messages, _, _ = reader.read_messages(root, 0, int(time.time()) + 86400)
    msg = next((m for m in messages if m["msg_id"] == msg_id), None)
    if msg is None:
        return refuse(
            f"no message {msg_id} in {root}: record the ruling on a box that holds the review"
        )
    head = head_of(reader, msg["body"])
    if head is None:
        return refuse(f"message {msg_id} is no review verdict")
    (who, sha, _), wrote = head
    if vendor != wrote:
        return refuse(f"message {msg_id} is a {wrote} review, not {vendor}")
    found = reader.verdicts([msg])[head[0]]["found"]
    if ref not in found:
        return refuse(
            f"message {msg_id} has no open finding {ref} (it has: {' '.join(found) or 'none'})"
        )
    path = os.path.join(root, "dispatch", "false-w.tsv")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "a+", encoding="utf-8") as fh:
        fcntl.flock(fh, fcntl.LOCK_EX)
        fh.seek(0)
        if any(line.split("\t")[1:3] == [msg_id, ref] for line in fh):
            print(f"KEPT {msg_id} {ref}: its ruling is recorded already")
            return 0
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        fh.write("\t".join([now, msg_id, ref, vendor, who, sha, by, reason]) + "\n")
    print(f"RECORDED {msg_id} {ref} {vendor}: {reason}")
    return 0


def read_rulings(root):
    """(the rows of false-w.tsv, how many lines are no row)"""
    try:
        with open(
            os.path.join(root, "dispatch", "false-w.tsv"), encoding="utf-8"
        ) as fh:
            rows = [line.rstrip("\n").split("\t") for line in fh]
    except FileNotFoundError:
        return [], 0
    good = [r for r in rows if len(r) == FIELDS]
    return good, len(rows) - len(good)


def task_text(vendor, wrong, total, days):
    rows = "\n".join(f"- {msg_id} {ref}: {reason}" for msg_id, ref, reason in wrong)
    return f"""TASK tighten-review-prompt-{vendor}
Issue-Note: ("Tighten the review prompt of {vendor}: {len(wrong)} of its {total} findings in {days:g} days were wrong (spec 208 part 11)"); the spawn files it
Issue-Role: own
Epic: SPL-2398
Spec: csi-spl-doc/specs/208-agent-error-review-time
Class: feature
Kind: simple_coding
Priority: 2
Topic: 5749eb85-a69f-4306-a643-49fed15a2273

{len(wrong)} of {total} W findings of the {vendor} reviewers were overruled in {days:g} days; the limit is {MAX_PERCENT}%.
The overruled findings (review message, W number, reason):
{rows}
Read those reviews. Name what the wrong findings have in common and add one
short rule against it to the review prompt that {vendor} seats get, for that
vendor only. Take no check away and do not lower what counts as a W.
END TASK"""


def report(reader, root, since, until):
    messages, copies, skipped = reader.read_messages(root, since, until)
    heads = {m["msg_id"]: head_of(reader, m["body"]) for m in messages}
    seen = reader.verdicts(messages)
    vendor_of = {key: vendor for key, vendor in filter(None, heads.values())}
    total, wrong = dict.fromkeys(vendor_of.values(), 0), {}
    for key, one in seen.items():
        total[vendor_of[key]] += len(one["found"])
    rows, broken = read_rulings(root)
    outside, ruled = 0, set()
    for _, msg_id, ref, _, _, _, _, reason in rows:
        head = heads.get(msg_id)
        if head is None or ref not in seen[head[0]]["found"]:
            outside += 1
        elif (head[0], ref) not in ruled:
            ruled.add((head[0], ref))
            wrong.setdefault(head[1], []).append((msg_id, ref, reason))
    print(
        f"REVIEWER_FALSE_W messages={len(messages)} copies={copies} files_skipped={skipped} verdicts={len(seen)} "
        f"findings={sum(total.values())} overruled={len(ruled)} rulings_outside={outside} rulings_broken={broken}"
    )
    if not rows:
        print(
            "NOTE no ruling is recorded on this box (do_spl_review_false_w): a rate of 0 says nobody ruled, not that all were right"
        )
    tasks = []
    for vendor in sorted(total):
        n, bad = total[vendor], wrong.get(vendor, [])
        if n < MIN_FINDINGS:
            print(f"{vendor} findings={n} overruled={len(bad)} too few to judge")
            continue
        over = 100 * len(bad) > MAX_PERCENT * n
        print(
            f"{vendor} findings={n} overruled={len(bad)} rate={100 * len(bad) / n:.1f}% {'ALERT tighten-prompt' if over else 'OK'}"
        )
        if over:
            tasks.append(task_text(vendor, bad, n, (until - since) / 86400))
    print("\n".join(tasks), end="\n" if tasks else "")
    return 0


def main(argv):
    reader = load_reader()
    if argv[1] == "record":
        return record(reader, *argv[2:8])
    return report(reader, argv[2], int(argv[3]), int(argv[4]))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
