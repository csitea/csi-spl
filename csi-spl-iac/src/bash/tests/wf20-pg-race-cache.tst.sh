#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9344: the pg leg of wf 20's `test` job restores the Go build
#          cache wf 10's hub-pg job saves, so it does not compile its -race
#          test binaries cold (374..570 s of a 30-min cap, 20 legs measured
#          2026-12-22..24; hub-pg with the cache: 7..95 s, 11 jobs).
#   1. wf 20 `test` has one cache restore step: pg leg only, before the suite,
#      with the path, key and restore-keys of hub-pg's own restore step (the
#      steps they read from exist in the job, with the same script or action).
#   2. read only: `test` saves no cache; hub-pg still saves one.
#   3. hub-pg.tst.sh is what both jobs run (HUB_SUITE_PART pg).
#   CONTROL: a copy without the restore step (wf 20 before SPL-9344), one with
#   another key and one that restores after the suite are each caught.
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
t, pg = yaml.safe_load(open(sys.argv[1]))["jobs"]["test"]["steps"], yaml.safe_load(open(sys.argv[2]))["jobs"]["hub-pg"]["steps"]
bad = []
def idx(steps, uses): return [i for i, s in enumerate(steps) if str(s.get("uses", "")).startswith(uses + "@")]
def by_id(steps, i): return next((s for s in steps if s.get("id") == i), {})
def suite(steps): return next(i for i, s in enumerate(steps) if "run-all-tests.sh" in str(s.get("run", "")))
mine, his = idx(t, "actions/cache/restore"), idx(pg, "actions/cache/restore")
if len(his) != 1: bad.append("wf 10 hub-pg has %d cache restore steps, not 1" % len(his))
if len(mine) != 1: bad.append("wf 20 test has %d cache restore steps, not 1: the pg leg compiles cold" % len(mine))
if not bad:
    r, h = t[mine[0]], pg[his[0]]
    if "matrix.part == 'pg'" not in str(r.get("if", "")): bad.append("the restore is not for the pg leg only")
    if mine[0] > suite(t): bad.append("the restore runs after the suite")
    if r["uses"] != h["uses"]: bad.append("another restore action than hub-pg's")
    for k in ("path", "key", "restore-keys"):
        if r["with"].get(k) != h["with"].get(k): bad.append("%s differs from hub-pg's" % k)
    if not by_id(t, "gocache").get("run") or by_id(t, "gocache").get("run") != by_id(pg, "gocache").get("run"): bad.append("the gocache path step differs from hub-pg's")
    if not str(by_id(t, "setup-go").get("uses", "")).startswith("actions/setup-go@"): bad.append("no setup-go step with id setup-go: the key has no go version")
if idx(t, "actions/cache/save") or idx(t, "actions/cache"): bad.append("wf 20 test saves a cache")
if len(idx(pg, "actions/cache/save")) != 1: bad.append("wf 10 hub-pg no longer saves the cache")
if str((pg[suite(pg)].get("env") or {}).get("HUB_SUITE_PART")) != "pg": bad.append("hub-pg does not run HUB_SUITE_PART pg")
print("\n".join(bad))
PY
}

out=$(cache_problems "$WF20") && [[ -z "$out" ]] && pass "wf 20's pg leg restores hub-pg's Go build cache (same path and keys, before the suite, read only)" ||
  fail "wf 20 pg cache: $out"

# CONTROL: three broken copies, each named by its own rule.
python3 - "$WF20" "$T" <<'PY'
import sys, yaml, copy
w = yaml.safe_load(open(sys.argv[1]))
def cut(name, f):
    c = copy.deepcopy(w); s = c["jobs"]["test"]["steps"]
    f(s, next(i for i, x in enumerate(s) if str(x.get("uses", "")).startswith("actions/cache/restore@")))
    yaml.safe_dump(c, open("%s/%s.yml" % (sys.argv[2], name), "w"))
cut("none", lambda s, i: s.pop(i))
cut("key", lambda s, i: s[i]["with"].update(key=s[i]["with"]["key"].replace("race-pg", "race")))
cut("late", lambda s, i: s.append(s.pop(i)))
PY
control() { # <copy> <the rule that must name it>
  local got; got=$(cache_problems "$T/$1.yml")
  [[ "$got" == *"$2"* ]] && pass "control $1: caught ($2)" || fail "control $1: want '$2', got '$got'"
}
control none "the pg leg compiles cold"
control key "key differs from hub-pg's"
control late "the restore runs after the suite"

echo
[[ $fails -eq 0 ]] && echo "ALL PASSED" || echo "$fails FAILED"
exit $((fails > 0))
