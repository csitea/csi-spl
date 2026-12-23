#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: wf 10 runs the hub Postgres gate (job hub-pg) on a push only when
#          the files since its last green run touch store, auth or rdb, or
#          the gate's own inputs (SPL-9085, ci-hub-pg-need.sh).
#   1. since the PG base: internal/hub alone -> false; internal/store,
#      internal/auth, csi-spl-rdb -> true; wf 10, go.mod, csi-spl-api/src/bash
#      (the gate's own inputs) -> true
#   2. the PG base is the newest run whose hub-pg job concluded success: a
#      skipped or failed one is no base; none listed or an unknown sha -> true
#   3. the rule is reused, not copied: the script names no store/auth/rdb
#      path, and a _PP_AUTO_FULL_PATHS that adds internal/hub flips (1)
#   4. wf 10: classify outputs run_hub_pg from `--select "$tsv"` on a push,
#      hub-pg's if: skips on run_hub_pg == 'false', and the script's job name
#      is hub-pg's name
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
SCRIPT="${HPG_SCRIPT:-$PROJ_ROOT/src/bash/scripts/ci-hub-pg-need.sh}"
W10="${W10:-$APP_ROOT/.github/workflows/10_ci-quality.yml}"
fails=0
require_action "$SCRIPT"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE 2>/dev/null || true
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

tmp_dir
R="$T/repo"; git init -q -b master "$R"
api=csi-spl-api/src/go/spool-hub-api
put() { mkdir -p "$R/$(dirname "$1")"; echo "$RANDOM" >>"$R/$1"; git -C "$R" add -A; git -C "$R" commit -qm "$1"; }
put README.md; B0=$(git -C "$R" rev-parse HEAD)
J="hub: Postgres gate, pg coverage floor"
tsv() { printf '%s\n' "$@" >"$T/jobs.tsv"; }   # rows "<run>\t<sha>\t<job>\t<concl>", newest first
row() { printf '%s\t%s\t%s\t%s' "$1" "$2" "$3" "$4"; }
sel() { ( cd "$R" && bash "${2:-$SCRIPT}" --select "$T/jobs.tsv" 2>"$T/err" ) | tail -1; }
# case <label> <want> <path>: a branch off B0 that changes <path>
case_path() {
  git -C "$R" checkout -q -B "c$RANDOM" "$B0"; put "$3"
  local got; got=$(sel)
  [[ "$got" == "run_hub_pg=$2" ]] && pass "$1" || fail "$1 -- want $2 got '$got' ($(cat "$T/err"))"
}
tsv "$(row 9 "$B0" "$J" success)"

# 1
case_path "1. internal/hub alone -> not needed" false "$api/internal/hub/h.go"
case_path "1. internal/store -> run" true "$api/internal/store/s.go"
case_path "1. internal/auth -> run" true "$api/internal/auth/a.go"
case_path "1. csi-spl-rdb -> run" true "csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql"
case_path "1. wf 10 (the gate's own input) -> run" true ".github/workflows/10_ci-quality.yml"
case_path "1. go.mod (the pgx driver) -> run" true "$api/go.mod"
case_path "1. csi-spl-api/src/bash (hub-pg.tst.sh) -> run" true "csi-spl-api/src/bash/tests/hub-pg.tst.sh"
case_path "1. a doc alone -> not needed" false "csi-spl-doc/x.md"

# 2
git -C "$R" checkout -q -B two "$B0"; put "$api/internal/store/s.go"; S1=$(git -C "$R" rev-parse HEAD); put "$api/internal/hub/h.go"
tsv "$(row 12 "$S1" "$J" skipped)" "$(row 11 "$S1" "$J" failure)" "$(row 10 "$B0" "$J" success)"
[[ "$(sel)" == run_hub_pg=true ]] && pass "2. a skipped or failed run on the store change is no base: run" || fail "2. skipped/failed base: $(sel)"
tsv "$(row 13 "$S1" "$J" success)" "$(row 10 "$B0" "$J" success)"
[[ "$(sel)" == run_hub_pg=false ]] && pass "2. the newest green run past the store change is the base: not needed" || fail "2. newest green base: $(sel)"
tsv "$(row 13 "$S1" "hub: gofmt, go vet, go test, smoke, GCS gate" success)"
[[ "$(sel)" == run_hub_pg=true ]] && pass "2. no green hub-pg row listed: run" || fail "2. no base: $(sel)"
tsv "$(row 13 0123456789abcdef0123456789abcdef01234567 "$J" success)"
[[ "$(sel)" == run_hub_pg=true ]] && pass "2. a base sha the repo lacks: run" || fail "2. unknown base: $(sel)"
: >"$T/jobs.tsv"; rm -f "$T/jobs.tsv"
[[ "$(sel)" == run_hub_pg=true ]] && pass "2. no jobs list: run" || fail "2. no list: $(sel)"

# 3
grep -qE 'internal/(store|auth)|csi-spl-rdb' <(grep -v '^#' "$SCRIPT") \
  && fail "3. the script spells a store/auth/rdb path itself (copy of _PP_AUTO_FULL_PATHS)" \
  || pass "3. the script names no store, auth or rdb path: the rule is check-pre-push.func.sh's"
C="$T/copy/src/bash"; mkdir -p "$C/scripts" "$C/run"
cp "$SCRIPT" "$C/scripts/"; cp "$PROJ_ROOT/src/bash/run/"check-pre-push*.func.sh "$C/run/"
python3 - "$C/run/check-pre-push.func.sh" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read()
old = '_PP_AUTO_FULL_PATHS="csi-spl-rdb '
assert old in s; open(p, "w").write(s.replace(old, old + 'csi-spl-api/src/go/spool-hub-api/internal/hub ', 1))
PY
git -C "$R" checkout -q -B three "$B0"; put "$api/internal/hub/h.go"
tsv "$(row 9 "$B0" "$J" success)"
[[ "$(sel x "$C/scripts/ci-hub-pg-need.sh")" == run_hub_pg=true ]] \
  && pass "3. CONTROL: _PP_AUTO_FULL_PATHS + internal/hub flips internal/hub to run" || fail "3. the local rule did not drive it: $(cat "$T/err")"

# 4
python3 - "$W10" "$J" <<'PY' >"$T/w10" 2>&1
import sys, yaml
w = yaml.safe_load(open(sys.argv[1])); j = w["jobs"]; bad = []
cls = j["classify"]
if "steps.cls.outputs.run_hub_pg" not in str(cls.get("outputs", {}).get("run_hub_pg", "")): bad.append("classify has no run_hub_pg output")
run = next(s["run"] for s in cls["steps"] if s.get("id") == "cls")
push = run.split('if [[ "$EVENT" == push ]]; then', 1)[-1].split("elif", 1)[0]
if 'ci-hub-pg-need.sh --select "$tsv"' not in push: bad.append("the push branch does not call ci-hub-pg-need.sh --select")
if "run_hub_pg=false" not in push: bad.append("the push branch writes no run_hub_pg=false")
if run.count("ci-hub-pg-need.sh") != 1: bad.append("ci-hub-pg-need.sh is not called exactly once (the push branch)")
pg = j["hub-pg"]
if pg.get("name") != sys.argv[2]: bad.append("hub-pg is named %r, the script reads %r" % (pg.get("name"), sys.argv[2]))
if "needs.classify.outputs.run_hub_pg != 'false'" not in str(pg.get("if", "")): bad.append("hub-pg's if: does not skip on run_hub_pg == 'false'")
print("\n".join(bad))
PY
[[ -z "$(tr -d '[:space:]' <"$T/w10")" ]] && pass "4. wf 10 wires run_hub_pg: classify (push only) -> hub-pg's if:, one job name" \
  || fail "4. wf 10: $(paste -sd'|' "$T/w10")"

[[ "$fails" -eq 0 ]] && echo "PASS: all ci-hub-pg-need.tst.sh assertions"
exit "$fails"
