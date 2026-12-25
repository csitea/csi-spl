#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9344, SPL-9435: each leg of wf 20's `test` job restores the Go
#          build cache the wf 10 job of the same HUB_SUITE_PART saves (pg:
#          hub-pg, plain: hub-suite), so it does not compile cold. The times
#          are beside the step in wf 20.
#   1. wf 20 `test` has one cache restore step: it runs for every leg, before
#      the suite, and with matrix.gocache filled in its path, key and
#      restore-keys are those of the wf 10 job's own restore step (the steps
#      they read from exist in the job, with the same script or action).
#   2. read only: `test` saves no cache; hub-pg and hub-suite still save one.
#   3. the wf 10 job really runs the leg's HUB_SUITE_PART.
#   CONTROL: a copy without the restore step (wf 20 before SPL-9344), one with
#   the restore for the pg leg only (before SPL-9435), one with the two legs'
#   caches swapped, one with another key, one that saves a cache and one that
#   restores after the suite are each caught.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
WF20="$APP_ROOT/.github/workflows/20_hub-build-deploy.yml"
WF10="$APP_ROOT/.github/workflows/10_ci-quality.yml"
tmp_dir

# cache_problems <wf20> -> one line per broken rule (empty = ok)
cache_problems() {
  python3 - "$1" "$WF10" <<'PY'
import sys, yaml
job, wf10 = yaml.safe_load(open(sys.argv[1]))["jobs"]["test"], yaml.safe_load(open(sys.argv[2]))["jobs"]
t, bad = job["steps"], []
JOBS = {"pg": "hub-pg", "plain": "hub-suite"}
NOT_REUSED = "steps.verdict.outputs.reuse != 'true'"
def idx(steps, uses): return [i for i, s in enumerate(steps) if str(s.get("uses", "")).startswith(uses + "@")]
def by_id(steps, i): return next((s for s in steps if s.get("id") == i), {})
def suite(steps): return next(i for i, s in enumerate(steps) if "run-all-tests.sh" in str(s.get("run", "")))
def leg_problems(leg, name, r):
    steps = wf10[name]["steps"]
    his = idx(steps, "actions/cache/restore")
    if len(his) != 1: return ["wf 10 %s has %d cache restore steps, not 1" % (name, len(his))]
    h, out = steps[his[0]], []
    row = next((x for x in job["strategy"]["matrix"]["include"] if x.get("part") == leg), {})
    if r["uses"] != h["uses"]: out.append("another restore action than %s's" % name)
    for k in ("path", "key", "restore-keys"):
        mine = str(r["with"].get(k)).replace("${{ matrix.gocache }}", str(row.get("gocache")))
        if mine != str(h["with"].get(k)): out.append("%s leg: %s differs from %s's" % (leg, k, name))
    if not by_id(t, "gocache").get("run") or by_id(t, "gocache").get("run") != by_id(steps, "gocache").get("run"): out.append("the gocache path step differs from %s's" % name)
    if len(idx(steps, "actions/cache/save")) != 1: out.append("wf 10 %s no longer saves the cache" % name)
    if str((steps[suite(steps)].get("env") or {}).get("HUB_SUITE_PART")) != leg: out.append("%s does not run HUB_SUITE_PART %s" % (name, leg))
    return out
if sorted(job["strategy"]["matrix"]["part"]) != sorted(JOBS): bad.append("the legs are no longer pg and plain")
mine = idx(t, "actions/cache/restore")
if len(mine) != 1: bad.append("wf 20 test has %d cache restore steps, not 1: the legs compile cold" % len(mine))
else:
    r = t[mine[0]]
    for what, s in (("restore", r), ("gocache path step", by_id(t, "gocache"))):
        if s.get("if") != NOT_REUSED: bad.append("the %s does not run for every leg that runs its suite" % what)
    if mine[0] > suite(t): bad.append("the restore runs after the suite")
    for leg, name in JOBS.items(): bad += leg_problems(leg, name, r)
if not str(by_id(t, "setup-go").get("uses", "")).startswith("actions/setup-go@"): bad.append("no setup-go step with id setup-go: the key has no go version")
if idx(t, "actions/cache/save") or idx(t, "actions/cache"): bad.append("wf 20 test saves a cache")
print("\n".join(bad))
PY
}

out=$(cache_problems "$WF20") && [[ -z "$out" ]] && pass "wf 20's pg and plain legs restore hub-pg's and hub-suite's Go build cache (same path and keys, before the suite, read only)" ||
  fail "wf 20 Go build cache: $out"

# CONTROL: broken copies, each named by its own rule.
python3 - "$WF20" "$T" <<'PY'
import sys, yaml, copy
w = yaml.safe_load(open(sys.argv[1]))
def cut(name, f):
    c = copy.deepcopy(w); j = c["jobs"]["test"]; s = j["steps"]
    f(s, next(i for i, x in enumerate(s) if str(x.get("uses", "")).startswith("actions/cache/restore@")), j["strategy"]["matrix"]["include"])
    yaml.safe_dump(c, open("%s/%s.yml" % (sys.argv[2], name), "w"))
def swap(s, i, inc):
    a, b = (x for x in inc if x.get("gocache")); a["gocache"], b["gocache"] = b["gocache"], a["gocache"]
cut("none", lambda s, i, inc: s.pop(i))
cut("pgonly", lambda s, i, inc: s[i].update({"if": s[i]["if"] + " && matrix.part == 'pg'"}))
cut("swap", swap)
cut("key", lambda s, i, inc: s[i]["with"].update(key=s[i]["with"]["key"].replace("runner.os", "runner.arch")))
cut("save", lambda s, i, inc: s.append({"uses": "actions/cache/save@x", "with": dict(s[i]["with"])}))
cut("late", lambda s, i, inc: s.append(s.pop(i)))
PY
control() { # <copy> <the rule that must name it>
  local got; got=$(cache_problems "$T/$1.yml")
  [[ "$got" == *"$2"* ]] && pass "control $1: caught ($2)" || fail "control $1: want '$2', got '$got'"
}
control none "the legs compile cold"
control pgonly "the restore does not run for every leg"
control swap "plain leg: key differs from hub-suite's"
control key "pg leg: key differs from hub-pg's"
control save "wf 20 test saves a cache"
control late "the restore runs after the suite"

echo
[[ $fails -eq 0 ]] && echo "ALL PASSED" || echo "$fails FAILED"
exit $((fails > 0))
