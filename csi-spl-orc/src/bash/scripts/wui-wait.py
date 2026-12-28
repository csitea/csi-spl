#!/usr/bin/env python3
"""Judge a WUI release by the time people waited (spec 066 section 14).

Reads one JSON document (the action do_spl_wui_wait builds it from
wui_perf_samples and estate_deploys):

  {"kind": "wui-wait", "days": 14,
   "releases": [[version, deployed epoch, files, kb, first gzip kb, home gzip kb], ...],
   "samples":  [[epoch, session, metric, ms, device, visit, build], ...]}

  compare  a release with the one before, per (metric, device, visit), p75 and
           n. A side under the minimum n of the limits file is "too few visits
           to judge", never a verdict; the second table then takes the
           neighbouring releases together until both sides have enough.
  propose  the limits and the minimum n, worked out from the spread of the
           samples (section 14.2). Prints the JSON; decides nothing.
  lab      a build against the one before it, timed on one machine (section
           14.4), from the file perf-wait-lab.timing.mjs writes. The base ran
           twice: what two random halves of ITS rounds differ by is the noise,
           and a difference inside the noise is never called one.

--alerts FILE gets one line per NEW slowdown, --state FILE holds the ones
already told; --state-out FILE is the state to keep once the post went out.
"""

import argparse
import json
import math
import random
import re
import sys

GROUPS = tuple(
    (metric, device, visit)
    for metric, visits in (
        ("load_messages", ("first", "repeat", "all")),
        ("switch_view", ("",)),
        ("send_ack", ("",)),
        ("type_next_paint", ("",)),
    )
    for visit in visits
    for device in ("phone", "desktop")
)
FACTORS = (1.5, 2.0)  # "clearly slower": the smallest one the noise allows
SIZES = (20, 30, 50, 80, 120, 200, 300, 500, 800)
DRAWS = 1000
SURE = 0.99  # two draws of the SAME visits differ by less than the factor this often
RECORD_LAG_S = 1800  # the deploy is recorded after the site already serves it
PKG_GROWTH_PCT = 5.0  # the whole package, against the release before
JS_GROWTH_KB = 2.0  # the first download, against the release before


def p75(values):
    """Postgres's percentile_cont(0.75)."""
    vals = sorted(values)
    pos = (len(vals) - 1) * 0.75
    lo = int(pos)
    return vals[lo] + (vals[min(lo + 1, len(vals) - 1)] - vals[lo]) * (pos - lo)


def plain(version):
    """v2.0.7-c5 (the tag) is 2.0.7 in build.json and in a sample."""
    return re.sub(r"^v|-c\d+$", "", version or "")


def group_name(key):
    metric, device, visit = key
    return f"{metric} {device}" + (f", {visit} visits" if visit else "")


def read_doc(path):
    """The document's line; the action's log lines around it are skipped."""
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if '"wui-wait"' in line and line.strip().startswith("{"):
                doc = json.loads(line)
                if isinstance(doc.get("samples"), list) and isinstance(
                    doc.get("releases"), list
                ):
                    return doc
    raise ValueError("no wui-wait document in the input")


def load_releases(doc):
    """Oldest first, one entry per served version in a row."""
    out = []
    for row in sorted(doc["releases"], key=lambda r: r[1]):
        rel = {
            "version": plain(row[0]),
            "at": row[1],
            "pkg": row[2:6],
            "groups": {},
        }
        if out and out[-1]["version"] == rel["version"]:
            continue
        out.append(rel)
    return out


def assign(doc, releases):
    """Put each sample in its release; the count of those with none.

    A version number comes back after about 1000 releases, so a sample belongs
    to the newest deploy of that number that was out when it arrived.
    """
    by_version = {}
    for rel in releases:
        by_version.setdefault(rel["version"], []).append(rel)
    lost = 0
    for at, session, metric, ms, device, visit, build in doc["samples"]:
        hits = [r for r in by_version.get(build, ()) if r["at"] <= at + RECORD_LAG_S]
        if not hits:
            lost += 1
            continue
        for key in keys_of(metric, device, visit):
            hits[-1]["groups"].setdefault(key, []).append((session, ms))
    return lost


def keys_of(metric, device, visit):
    """The groups a sample counts in: an opening in its visit and in "all"."""
    if metric != "load_messages":
        return [(metric, device, "")]
    return [(metric, device, v) for v in (visit, "all") if v]


def side(releases, key):
    rows = [row for rel in releases for row in rel["groups"].get(key, ())]
    names = [rel["version"] for rel in releases]
    return {
        "n": len(rows),
        "sessions": len({session for session, _ms in rows}),
        "p75": p75([ms for _session, ms in rows]) if rows else None,
        "span": names[0]
        if len(names) == 1
        else f"{names[0]}..{names[-1]} ({len(names)})"
        if names
        else "-",
    }


def enough(part, rule):
    return bool(
        rule.get("min_n")
        and part["n"] >= rule["min_n"]
        and part["sessions"] >= rule.get("min_sessions", 1)
    )


def judge(head, base, rule):
    """(verdict, reasons). No verdict unless BOTH sides have enough visits."""
    if not rule.get("min_n"):
        return "no minimum n yet", []
    if not enough(head, rule) or not enough(base, rule):
        need = f"{rule['min_n']} in {rule.get('min_sessions', 1)} tabs"
        return f"too few visits to judge (needs {need} on each side)", []
    why = []
    if head["p75"] >= base["p75"] * rule["slower_factor"]:
        why.append("before")
    if rule.get("limit_ms") and head["p75"] > rule["limit_ms"]:
        why.append("limit")
    text = {
        "before": "SLOWER than before",
        "limit": f"OVER the limit {rule.get('limit_ms')} ms",
    }
    return " and ".join(text[w] for w in why) or "ok", why


def widen(releases, end, key, rule):
    """The releases ending at index `end`, as few as give enough visits."""
    start = end
    while start > 0 and not enough(side(releases[start : end + 1], key), rule):
        start -= 1
    return start


def compare(releases, at, limits):
    """Per group: this release against the one before, and both sides widened."""
    out = []
    for key in GROUPS:
        rule = limits.get(group_name(key), {})
        head = side(releases[at : at + 1], key)
        base = side(releases[at - 1 : at] if at else [], key)
        verdict, why = judge(head, base, rule)
        row = {"key": key, "rule": rule, "one": (head, base, verdict, why)}
        if rule.get("min_n") and not (enough(head, rule) and enough(base, rule)):
            start = widen(releases, at, key, rule)
            first = widen(releases, start - 1, key, rule) if start else 0
            head = side(releases[start : at + 1], key)
            base = side(releases[first:start], key)
            row["wide"] = (head, base, *judge(head, base, rule))
        out.append(row)
    return out


def ms_text(value):
    return "-" if value is None else f"{value:.0f}"


def table(title, rows, which):
    out = [
        "",
        f"## {title}",
        "",
        "| what | device | visit | release | n | p75 ms | before | n | p75 ms | verdict |",
        "|---|---|---|---|---|---|---|---|---|---|",
    ]
    for row in rows:
        if which not in row:
            continue
        head, base, verdict, _why = row[which]
        metric, device, visit = row["key"]
        cells = [
            metric,
            device,
            visit or "-",
            head["span"],
            head["n"],
            ms_text(head["p75"]),
        ]
        cells += [base["span"], base["n"], ms_text(base["p75"]), verdict]
        out.append("| " + " | ".join(str(c) for c in cells) + " |")
    return out


def wait_alerts(rows, approved):
    """{state key: line} of what is slow now, and the keys that are fine again."""
    slow, fine = {}, set()
    for row in rows:
        head, base, verdict, why = row.get("wide") or row["one"]
        name = group_name(row["key"])
        judged = verdict == "ok" or bool(why)
        for kind in ("before", "limit"):
            key = f"{name}: {kind}"
            if kind in why and (kind == "before" or approved):
                against = (
                    f"{base['p75']:.0f} ms before (n {base['n']}, {base['span']})"
                    if kind == "before"
                    else f"the limit {row['rule']['limit_ms']} ms;"
                    f" before: {base['p75']:.0f} ms (n {base['n']}, {base['span']})"
                )
                slow[key] = (
                    f"Slower for people: {name}, p75 {head['p75']:.0f} ms"
                    f" (n {head['n']}, release {head['span']}) against {against}"
                )
            elif judged:
                fine.add(key)
    return slow, fine


def package_alerts(releases, at, ceilings):
    """The size of the package of this release: over a ceiling, or sudden growth."""
    slow, fine = {}, set()
    now = releases[at]
    if now["pkg"][1] is None:
        return slow, fine, "whole package: not recorded for this release"
    files, size, first, home = now["pkg"]
    past = [r for r in releases[:at] if r["pkg"][1] is not None]
    old = past[-1] if past else None
    text = f"whole package of {now['version']}: {files} files, {size} KB"
    if old:
        grown = size - old["pkg"][1]
        text += f" ({grown:+d} KB against {old['version']})"
        if grown * 100.0 / old["pkg"][1] >= PKG_GROWTH_PCT:
            slow[f"package {now['version']}"] = f"Package size jump: {text}"
    for name, got, key, col in (
        ("first download", first, "ci_initial_gzip_kb", 2),
        ("home page download", home, "ci_home_gzip_kb", 3),
    ):
        if got is None:
            continue
        text += f", {name} {got:g} KB"
        cap = ceilings.get(key)
        state = f"package: {key}"
        if cap is not None and got > cap:
            slow[state] = (
                f"Package size warning: {name} {got:g} KB over {cap:g} KB,"
                f" release {now['version']}"
            )
        else:
            fine.add(state)
        if (
            old
            and old["pkg"][col] is not None
            and got - old["pkg"][col] >= JS_GROWTH_KB
        ):
            slow[f"package {key} {now['version']}"] = (
                f"Package size jump: {name} {old['pkg'][col]:g} -> {got:g} KB,"
                f" release {old['version']} -> {now['version']}"
            )
    return slow, fine, text


def write_alerts(args, slow, fine):
    """Each slowdown is told once, until a later verdict says it is over."""
    told = {}
    if args.state:
        try:
            with open(args.state, encoding="utf-8") as handle:
                told = json.load(handle)
        except FileNotFoundError:
            pass
    fresh = [line for key, line in sorted(slow.items()) if key not in told]
    keep = {k: v for k, v in told.items() if k not in fine}
    keep.update(slow)
    with open(args.alerts, "w", encoding="utf-8") as handle:
        handle.write("".join(line + "\n" for line in fresh))
    if args.state_out:
        with open(args.state_out, "w", encoding="utf-8") as handle:
            json.dump(keep, handle, sort_keys=True)


def cmd_compare(args):
    doc = read_doc(args.input)
    with open(args.limits, encoding="utf-8") as handle:
        limits = json.load(handle)
    with open(args.budgets, encoding="utf-8") as handle:
        ceilings = json.load(handle)["ceilings"]
    releases = load_releases(doc)
    lost = assign(doc, releases)
    if not releases:
        raise ValueError("no release in this window")
    at = len(releases) - 1
    if args.release:
        hits = [
            i for i, r in enumerate(releases) if r["version"] == plain(args.release)
        ]
        if not hits:
            raise ValueError(
                f"release {args.release} is not in the last {doc['days']} days"
            )
        at = hits[-1]
    rows = compare(releases, at, limits["limits"])
    approved = limits.get("approved_by") or ""
    used = len(doc["samples"]) - lost
    print(
        f"release {releases[at]['version']}, {len(releases)} releases and {used} samples of"
        f" people in {doc['days']} days ({lost} of no known release)"
    )
    print(
        f"limits: {'approved, ' + approved if approved else 'PROPOSED, not approved: they alert nobody'}"
    )
    print("\n".join(table("this release against the one before", rows, "one")))
    if any("wide" in row for row in rows):
        title = (
            "neighbouring releases taken together, where one alone has too few visits"
        )
        print("\n".join(table(title, rows, "wide")))
    slow, fine = wait_alerts(rows, approved)
    pkg_slow, pkg_fine, text = package_alerts(releases, at, ceilings)
    print("\n" + text)
    if args.alerts:
        write_alerts(args, {**slow, **pkg_slow}, fine | pkg_fine)
    return 0


def draw(tabs, size, rng):
    """`size` samples, whole tabs at a time: one tab's timings are alike."""
    out, count = [], 0
    while len(out) < size:
        out += rng.choice(tabs)
        count += 1
    return p75(out), count


def noise_at(tabs, size, rng):
    """(noise factor, p75s, tab counts) of draws of `size` from the same visits."""
    got = [draw(tabs, size, rng) for _ in range(DRAWS * 2)]
    p75s = [max(value, 1.0) for value, _count in got]
    gaps = sorted(abs(math.log(a / b)) for a, b in zip(p75s[::2], p75s[1::2]))
    return (
        math.exp(gaps[int(SURE * len(gaps))]),
        sorted(p75s),
        sorted(c for _v, c in got),
    )


def worst_stretch(rows, size):
    """The highest p75 of `size` visits in a row, newest first: days differ more
    than random draws do, and a limit must not be tighter than production is."""
    vals = [ms for _session, ms in reversed(rows)]
    return max(
        p75(vals[i : i + size])
        for i in range(0, len(vals) - size + 1, max(1, size // 10))
    )


def propose_one(rows, rng):
    """The smallest n whose noise stays under a factor, and the limit it gives."""
    tabs = {}
    for session, ms in rows:
        tabs.setdefault(session, []).append(ms)
    tabs = list(tabs.values())
    out = {"limit_ms": None, "min_n": None, "seen": {"n": len(rows), "tabs": len(tabs)}}
    if not rows:
        return out
    out["seen"]["p75_ms"] = round(p75([ms for _s, ms in rows]))
    sizes = [size for size in SIZES if size * 2 <= len(rows)]
    tried = [(size, *noise_at(tabs, size, rng)) for size in sizes]
    for factor in FACTORS:
        for at, (size, noise, p75s, counts) in enumerate(tried):
            if any(more[1] > factor for more in tried[at:]):
                continue
            worst = worst_stretch(rows, size)
            top = max(p75s[int(SURE * len(p75s))], worst)
            step = 10 ** max(0, int(math.log10(top)) - 1)
            out["limit_ms"] = int(math.ceil(top / step) * step)
            out["min_n"], out["min_sessions"] = size, counts[len(counts) // 10]
            out["slower_factor"], out["noise"] = factor, round(noise, 2)
            out["seen"]["worst_p75_ms"] = round(worst)
            return out
    return out


def cmd_propose(args):
    doc = read_doc(args.input)
    rows = {key: [] for key in GROUPS}
    for _at, session, metric, ms, device, visit, _build in sorted(
        doc["samples"], key=lambda r: r[0]
    ):
        for key in keys_of(metric, device, visit):
            if key in rows:
                rows[key].append((session, ms))
    out = {}
    for key in GROUPS:
        out[group_name(key)] = propose_one(rows[key], random.Random(group_name(key)))
    print(
        json.dumps({"approved_by": "", "source": args.source, "limits": out}, indent=2)
    )
    return 0


LAB_GROUPS = (
    ("load_messages", "first"),
    ("load_messages", "repeat"),
    ("switch_view", ""),
    ("send_ack", ""),
    ("type_next_paint", ""),
)


def median(values):
    vals = sorted(values)
    mid = len(vals) // 2
    return vals[mid] if len(vals) % 2 else (vals[mid - 1] + vals[mid]) / 2.0


def lab_rounds(doc, arm, metric, visit):
    """One value per round of an arm: the median of what the round timed."""
    rounds = {}
    for got_arm, num, got_metric, ms, got_visit in doc["samples"]:
        if (got_arm, got_metric) == (arm, metric) and (not visit or got_visit == visit):
            rounds.setdefault(num, []).append(ms)
    return [median(v) for _num, v in sorted(rounds.items())]


def lab_noise(same, size, rng):
    """How far medians of `size` rounds of ONE build lie apart, 99 times of 100."""
    gaps = []
    for _ in range(DRAWS * 2):
        one, two = (median(rng.choices(same, k=size)) for _side in range(2))
        gaps.append(abs(math.log(max(two, 1.0) / max(one, 1.0))))
    return math.exp(sorted(gaps)[int(SURE * len(gaps))]) - 1.0


def cmd_lab(args):
    with open(args.input, encoding="utf-8") as handle:
        doc = json.load(handle)
    if doc.get("kind") != "wui-wait-lab":
        raise ValueError("no wui-wait-lab document in the input")
    must = args.must_see / 100.0
    print(
        f"lab: phone, CPU 4x, slow 4G, {doc['rounds']} rounds; it must see a change of {args.must_see:g} %"
    )
    print(
        "\n| what | visit | base ms | base again | head ms | change | noise | verdict |\n|---|---|---|---|---|---|---|---|"
    )
    for metric, visit in LAB_GROUPS:
        one, two, head = (
            lab_rounds(doc, arm, metric, visit) for arm in ("base", "base2", "head")
        )
        if min(len(one), len(two), len(head)) < 5:
            print(
                f"| {metric} | {visit or '-'} | - | - | - | - | - | too few rounds to judge ({len(head)}, needs 5) |"
            )
            continue
        noise = lab_noise(one + two, len(head), random.Random(f"{metric} {visit}"))
        change = median(head) / max(median(one + two), 1.0) - 1.0
        verdict = "no difference beyond the noise"
        if abs(change) > noise:
            verdict = "SLOWER" if change > 0 else "faster"
        if noise > must:
            verdict += (
                "; information only, the noise is larger than the change it must see"
            )
        cells = [
            metric,
            visit or "-",
            ms_text(median(one)),
            ms_text(median(two)),
            ms_text(median(head)),
        ]
        cells += [f"{change:+.1%}", f"{noise:.1%}", verdict]
        print("| " + " | ".join(cells) + " |")
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="wui-wait.py")
    sub = parser.add_subparsers(dest="cmd", required=True)
    cmp_p = sub.add_parser("compare")
    for name in ("--input", "--limits", "--budgets"):
        cmp_p.add_argument(name, required=True)
    for name in ("--release", "--alerts", "--state", "--state-out"):
        cmp_p.add_argument(name)
    cmp_p.set_defaults(fn=cmd_compare)
    prop = sub.add_parser("propose")
    prop.add_argument("--input", required=True)
    prop.add_argument("--source", default="")
    prop.set_defaults(fn=cmd_propose)
    lab = sub.add_parser("lab")
    lab.add_argument("--input", required=True)
    lab.add_argument("--must-see", type=float, default=10.0)
    lab.set_defaults(fn=cmd_lab)
    args = parser.parse_args(argv)
    try:
        return args.fn(args)
    except (OSError, ValueError, KeyError, TypeError, IndexError) as err:
        print(f"FAIL {type(err).__name__}: {err}")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
