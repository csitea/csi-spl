#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_route_ci_overflow points wf 10 (repo variable SPOOL_CI_RUNNER)
#   at the local runners only while the GitHub-hosted ones are overwhelmed,
#   and back with hysteresis (owner HUM-10, t1 f67e3656 msgs d4ba4b17,
#   70480eb3, 61cd35bc); do_setup_ci_overflow_cron installs its cron line.
#   1. bad settings are refused; a variable that does not read changes nothing
#   2. hosted: a hosted job queued >= enter_queue_min -> local (since kept);
#      under it, or only self-hosted jobs queued -> no change; DRY_RUN sets
#      nothing; a failing runs query changes nothing
#   3. local: held < hold_min -> stays; held >= hold_min and hosted wait <
#      exit_queue_min -> hosted (since removed); held but hosted still
#      waiting -> stays (the hysteresis)
#   4. switched off (env, hub fleet-load ci_overflow false, cnf): hosted at
#      once with no runs query; the hub's true beats cnf false
#   2b. budget (SPL-5734): runs started over 24 h ago cost no jobs call; the
#      23 h / 25 h edge in both lists and fractional-second timestamps (SPL-5776)
#   5. the cron script runs the action with DRY_RUN=0, refuses a worktree;
#      the installer writes ONE */5 tagged line, keeps the others, removes it
#   6. runners labelled spool-ci (SPL-9709): none registered (repo + org)
#      keeps hosted; registered but offline (parked) still switches; local
#      with none online for no_runner_min -> hosted at once, the runs whose
#      queued jobs ask for self-hosted (and only those) logged; an org 403
#      counts 0, not as a failed query; a failing runners query: no
#      switch to local, no change when local; the no-runner clock runs on
#      (its file keeps its bytes) while none is online, on a dry run and on
#      a failing query
#   7. no to and fro (SPL-9709): after a return because none was online it
#      stays hosted for hold_min while still none is, and no such tick
#      rewrites the stamp; then, or with one online, or on a stamp that does
#      not read, it goes local and the stamp goes; a dry run leaves every
#      stamp alone and the usual return writes none
#   No real gh, crontab or hub: stubs.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/route-ci-overflow.func.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
bash -n "$FUNC" || { echo "FAIL: bash -n"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/fx"
export T

# gh stub: fixtures under $T/fx, --jq applied with jq like gh does
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >>"$T/gh.calls"
url="$2" q=""
[[ "${3:-}" == --jq ]] && q="$4"
case "$url" in
  */actions/variables/SPOOL_CI_RUNNER)
    [[ "${GH_VAR_FAIL:-0}" == 1 ]] && { echo "gh: boom (HTTP 500)"; exit 1; }
    [[ -s "$T/var" ]] || { echo "gh: Not Found (HTTP 404)"; exit 1; }
    f="$T/fx/var.json"; printf '{"value":%s}\n' "$(jq -Rs 'rtrimstr("\n")' "$T/var")" >"$f" ;;
  *runs\?status=*)
    [[ "${GH_RUNS_FAIL:-0}" == 1 ]] && exit 1
    st="${url#*status=}"; st="${st%%&*}"; f="$T/fx/runs-$st.json"; [[ -s "$f" ]] || echo '{"workflow_runs":[]}' >"$f" ;;
  */jobs\?*)
    id="${url%/jobs*}"; id="${id##*/}"; f="$T/fx/jobs-$id.json" ;;
  repos/*/actions/runners*)
    [[ "${GH_RUNNERS_FAIL:-0}" == 1 ]] && { echo "gh: boom (HTTP 502)"; exit 1; }
    f="$T/fx/runners-repo.json"
    [[ -s "$f" ]] || echo '{"runners":[{"id":1,"status":"online","labels":[{"name":"self-hosted"},{"name":"spool-ci"}]}]}' >"$f" ;;
  orgs/*/actions/runners*)
    [[ "${GH_ORG_FAIL:-0}" == 1 ]] && { echo "gh: boom (HTTP 500)"; exit 1; }
    [[ "${GH_ORG_403:-0}" == 1 ]] && { echo "gh: Resource not accessible by personal access token (HTTP 403)" >&2; exit 1; }
    f="$T/fx/runners-org.json"; [[ -s "$f" ]] || { echo "gh: Not Found (HTTP 404)"; exit 1; } ;;
  *) exit 1 ;;
esac
if [[ -n "$q" ]]; then jq -r "$q" "$f"; else cat "$f"; fi
EOF
printf '#!/usr/bin/env bash\n[[ "$*" == "fleet-load get" ]] || exit 1\ncat "$T/hub.json"\n' >"$T/bin/hubstub"
chmod +x "$T/bin/"*
printf 'env:\n  box:\n    ci_overflow:\n      enabled: true\n      cap_pct: 25\n      cpus: 0\n      enter_queue_min: 10\n      exit_queue_min: 3\n      hold_min: 30\n' >"$T/cnf.yaml"

ago() { date -u -d "@$(($(date +%s) - $1 * 60))" +%Y-%m-%dT%H:%M:%SZ; }
# runs <queued ids> / <in_progress ids>; job <run id> <label> <status> <min ago>...
runs() {
  local st=$1 i ids=""; shift
  for i in "$@"; do ids+="{\"id\":$i},"; done
  echo "{\"workflow_runs\":[${ids%,}]}" >"$T/fx/runs-$st.json"
}
jobs() {
  local id=$1 j=""; shift
  while (($#)); do j+="{\"status\":\"$2\",\"labels\":[\"$1\"],\"created_at\":\"$(ago "$3")\"},"; shift 3; done
  echo "{\"jobs\":[${j%,}]}" >"$T/fx/jobs-$id.json"
}
clear_fx() { rm -f "$T/fx/"*; }
route() {
  rm -f "$T/gh.calls" "$T/set.log"
  env PATH="$T/bin:$PATH" CI_OVERFLOW_GH="$T/bin/gh" CI_OVERFLOW_CNF="$T/cnf.yaml" CI_OVERFLOW_STATE_DIR="$T/state" \
    SPOOL_ROOT="$T/spool" "$@" bash -c '
    set -uo pipefail
    do_log() { printf "%s\n" "$*"; }
    spl_desk_box_default() { echo sat; }
    do_gh_set_ci_vars() { echo "set $SPOOL_CI_RUNNER dry=$DRY_RUN" >>"$T/set.log"; [[ "$DRY_RUN" == 0 ]] && printf "%s\n" "$SPOOL_CI_RUNNER" >"$T/var"; return 0; }
    source "'"$FUNC"'"
    do_route_ci_overflow'
}
HOSTED='"ubuntu-latest"' LOCAL='["self-hosted","spool-ci"]'
setlog() { cat "$T/set.log" 2>/dev/null; }

# 1. refusals -------------------------------------------------------------------
for bad in DRY_RUN=2 CI_OVERFLOW_MAX_RUNS=0 CI_OVERFLOW_ENABLED=maybe CI_OVERFLOW_HOLD_MIN=x CI_OVERFLOW_CAP_PCT=40; do
  out="$(route "$bad")"; rc=$?
  [[ $rc -ne 0 && "$out" == *FATAL* && -z "$(setlog)" ]] && pass "$bad is refused" || fail "$bad (rc=$rc): $out"
done
echo "$HOSTED" >"$T/var"
out="$(route DRY_RUN=0 GH_VAR_FAIL=1)"; rc=$?
[[ $rc -ne 0 && "$out" == *'SPOOL_CI_RUNNER does not read: nothing changed'* && -z "$(setlog)" ]] &&
  pass "the variable does not read: exit 1, nothing set" || fail "var fail (rc=$rc): $out"

# 2. hosted -> local ------------------------------------------------------------------
clear_fx; runs queued 11; runs in_progress 12
jobs 11 ubuntu-latest queued 12
jobs 12 ubuntu-latest completed 40 ubuntu-latest queued 4
out="$(route)"; rc=$?
[[ $rc -eq 0 && "$out" == *"ROUTE SPOOL_CI_RUNNER $HOSTED -> $LOCAL: a hosted job queued 12 min (>= 10): overflow"* && "$(setlog)" == "set $LOCAL dry=1" && "$(cat "$T/var")" == "$HOSTED" && ! -e "$T/state/since" ]] &&
  pass "dry run: a hosted job queued 12 min -> plans local, sets nothing" || fail "dry enter (rc=$rc): $out / $(setlog)"
[[ "$(grep -c 'actions/runs?status=' "$T/gh.calls")" == 2 && "$(grep -c '/jobs?' "$T/gh.calls")" == 2 ]] &&
  pass "the measure: 2 runs queries (queued, in_progress) + 1 jobs query per run" || fail "calls: $(cat "$T/gh.calls")"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$LOCAL" && -s "$T/state/since" && "$out" == *"OK SPOOL_CI_RUNNER is $LOCAL"* ]] &&
  pass "apply: SPOOL_CI_RUNNER -> local runners, since kept" || fail "enter (rc=$rc): $out"
echo "$HOSTED" >"$T/var"; rm -rf "$T/state"
jobs 11 ubuntu-latest queued 9
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$out" == *'hosted wait 9 min (< 10): stay hosted'* ]] &&
  pass "hosted wait 9 min: stays hosted" || fail "under enter (rc=$rc): $out"
jobs 11 self-hosted queued 50
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$out" == *'hosted wait 4 min'* ]] &&
  pass "a self-hosted job queued 50 min does not count as hosted overwhelm" || fail "self-hosted (rc=$rc): $out"
jobs 11 ubuntu-latest queued 30
out="$(route DRY_RUN=0 GH_RUNS_FAIL=1)"; rc=$?
[[ $rc -ne 0 && -z "$(setlog)" && "$out" == *'query failed: nothing changed'* ]] &&
  pass "a failing runs query: exit 1, nothing changed" || fail "runs fail (rc=$rc): $out"
out="$(route DRY_RUN=0 CI_OVERFLOW_MAX_RUNS=1)"; rc=$?
[[ $rc -eq 0 && "$(grep -c '/jobs?' "$T/gh.calls")" == 1 ]] &&
  pass "CI_OVERFLOW_MAX_RUNS=1 bounds the jobs queries" || fail "max runs (rc=$rc): $(cat "$T/gh.calls")"

# SPL-5734 budget: ghost runs stuck "queued" since days (0 jobs) cost no jobs
# call; 15 such + 1 fresh run = 1 jobs call per tick (the old code made 16)
clear_fx; old="$(ago $((6 * 24 * 60)))"; ids=""
for i in $(seq 101 115); do ids+="{\"id\":$i,\"created_at\":\"$old\",\"run_started_at\":\"$old\"},"; jobs "$i"; done
echo "{\"workflow_runs\":[${ids}{\"id\":31,\"created_at\":\"$(ago 12)\",\"run_started_at\":\"$(ago 12)\"}]}" >"$T/fx/runs-queued.json"
jobs 31 ubuntu-latest queued 12
echo "$HOSTED" >"$T/var"; rm -rf "$T/state"
out="$(route)"; rc=$?; n="$(grep -c '/jobs?' "$T/gh.calls")"
[[ $rc -eq 0 && "$n" == 1 && "$(grep -v /runners "$T/gh.calls" | grep -c "^gh ")" -le 4 && "$out" == *'a hosted job queued 12 min'* ]] &&
  pass "budget: 15 runs started 6 days ago are skipped, 1 jobs call, <= 4 gh calls a tick (+ the runners query)" || fail "budget (rc=$rc, jobs calls $n): $out"
echo "$HOSTED" >"$T/var"; rm -rf "$T/state"

# SPL-5776: the 24 h edge, in both lists; runs_at <status> <id> <started> ...
runs_at() {
  local st=$1 r=""; shift
  while (($#)); do r+="{\"id\":$1,\"created_at\":\"$2\",\"run_started_at\":\"$2\"},"; shift 2; done
  echo "{\"workflow_runs\":[${r%,}]}" >"$T/fx/runs-$st.json"
}
for st in queued in_progress; do
  clear_fx; runs_at "$st" 41 "$(ago $((23 * 60)))" 42 "$(ago $((25 * 60)))"
  jobs 41 ubuntu-latest queued $((23 * 60)); jobs 42 ubuntu-latest queued $((25 * 60))
  out="$(route)"; rc=$?
  [[ $rc -eq 0 && "$(grep -c '/jobs?' "$T/gh.calls")" == 1 && "$(grep -c 'runs/41/jobs' "$T/gh.calls")" == 1 &&
    "$out" == *'a hosted job queued 1380 min'* ]] &&
    pass "24 h edge ($st): a run started 23 h ago is kept, one 25 h ago skipped" || fail "edge $st (rc=$rc): $out / $(cat "$T/gh.calls")"
done
# fractional seconds (GitHub may send ...:00.123Z): jq fromdate refuses them
frac() { ago "$1" | sed 's/Z$/.123Z/'; }
clear_fx; runs_at queued 61 "$(frac 12)"; jobs 61 ubuntu-latest queued 12
out="$(route)"; rc=$?
[[ $rc -eq 0 && "$out" == *'a hosted job queued 12 min'* ]] &&
  pass "a run started_at with fractional seconds does not fail the tick" || fail "frac run (rc=$rc): $out"
clear_fx; runs_at queued 62 "$(ago 12)"
echo "{\"jobs\":[{\"status\":\"queued\",\"labels\":[\"ubuntu-latest\"],\"created_at\":\"$(frac 12)\"}]}" >"$T/fx/jobs-62.json"
out="$(route)"; rc=$?
[[ $rc -eq 0 && "$out" == *'a hosted job queued 12 min'* ]] &&
  pass "a job created_at with fractional seconds does not fail the tick" || fail "frac job (rc=$rc): $out"
echo "$HOSTED" >"$T/var"; rm -rf "$T/state"

# 3. local -> hosted (hysteresis) ---------------------------------------------------------
clear_fx; echo "$LOCAL" >"$T/var"; mkdir -p "$T/state"
echo $(($(date +%s) - 10 * 60)) >"$T/state/since"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$out" == *'local for 10 min of 30'* ]] &&
  pass "local for 10 of 30 min, nothing waiting: stays local" || fail "hold (rc=$rc): $out"
echo $(($(date +%s) - 31 * 60)) >"$T/state/since"
runs in_progress 21; jobs 21 ubuntu-latest queued 5
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$out" == *'hosted wait 5 min (exit < 3): stay local'* ]] &&
  pass "held 31 min but a hosted job (another workflow) waits 5 min: stays local" || fail "hyst (rc=$rc): $out"
jobs 21 ubuntu-latest queued 1
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && ! -e "$T/state/since" && "$out" == *'back to hosted'* ]] &&
  pass "held 31 min, hosted wait 1 min: back to hosted, since removed" || fail "exit (rc=$rc): $out"
clear_fx; : >"$T/var"; rm -rf "$T/state"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$out" == *'SPOOL_CI_RUNNER <unset> -> '"$LOCAL"': local for 0 min of 30'* && -s "$T/state/since" ]] &&
  pass "variable unset (wf 10 runs local): counted as local, the hold starts now" || fail "unset (rc=$rc): $out"

# 4. switched off --------------------------------------------------------------------------
echo "$LOCAL" >"$T/var"
out="$(route DRY_RUN=0 CI_OVERFLOW_ENABLED=false)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && "$(grep -c 'actions/runs' "$T/gh.calls")" == 0 && "$out" == *'overflow switched off (enabled from env'* ]] &&
  pass "switched off: hosted at once, no runs query" || fail "off (rc=$rc): $out"
echo "$LOCAL" >"$T/var"; echo '{"ci_overflow":false}' >"$T/hub.json"
out="$(route DRY_RUN=0 LANE_FLEET=csi LANE_HUB_CMD="$T/bin/hubstub")"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && "$out" == *'enabled from hub'* ]] &&
  pass "the workspace admin's ci_overflow false (hub) switches it off" || fail "hub off (rc=$rc): $out"
sed 's/enabled: true/enabled: false/' "$T/cnf.yaml" >"$T/cnf-off.yaml"
echo "$LOCAL" >"$T/var"
out="$(route DRY_RUN=0 CI_OVERFLOW_CNF="$T/cnf-off.yaml")"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && "$out" == *'enabled from cnf'* ]] &&
  pass "cnf enabled: false switches it off" || fail "cnf off (rc=$rc): $out"
echo '{"ci_overflow":true}' >"$T/hub.json"; echo "$HOSTED" >"$T/var"
out="$(route DRY_RUN=0 CI_OVERFLOW_CNF="$T/cnf-off.yaml" LANE_FLEET=csi LANE_HUB_CMD="$T/bin/hubstub")"; rc=$?
[[ $rc -eq 0 && "$out" == *'stay hosted'* ]] && pass "the hub's ci_overflow true beats cnf false" || fail "hub on (rc=$rc): $out"

# 6. runners labelled spool-ci (SPL-9709) ----------------------------------------------
# runner <status> <label>... -> one runner json
runner() { local st=$1 l="" n; shift; for n in "$@"; do l+="{\"name\":\"$n\"},"; done; echo "{\"id\":7,\"status\":\"$st\",\"labels\":[${l%,}]}"; }
runners_fx() { local w=$1 r; shift; r="$(IFS=,; echo "$*")"; echo "{\"runners\":[$r]}" >"$T/fx/runners-$w.json"; }
enter_fx() { clear_fx; runs queued 81; jobs 81 ubuntu-latest queued 11; echo "$HOSTED" >"$T/var"; rm -rf "$T/state"; }
enter_fx; runners_fx repo "$(runner online self-hosted other-label)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$HOSTED" && ! -e "$T/state/since" &&
  "$out" == *"ROUTE SPOOL_CI_RUNNER $HOSTED -> $HOSTED: a hosted job queued 11 min (>= 10) but 0 runners labelled spool-ci are registered: stay hosted"* &&
  "$(grep -c 'orgs/{owner}/actions/runners' "$T/gh.calls")" == 1 ]] &&
  pass "0 runners labelled spool-ci registered (repo; org 404) + hosted wait 11: stays hosted, one line with the wait and the count" || fail "no runner (rc=$rc): $out / $(setlog)"
enter_fx; runners_fx repo "$(runner offline self-hosted spool-ci)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$LOCAL" && -s "$T/state/since" && "$out" == *'overflow (1 runner(s) labelled spool-ci registered, 0 online)'* ]] &&
  pass "a parked runner (registered, offline) + hosted wait 11: switches to local" || fail "parked (rc=$rc): $out"
enter_fx; runners_fx repo; runners_fx org "$(runner offline spool-ci)" "$(runner offline spool-ci)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$LOCAL" && "$out" == *'2 runner(s) labelled spool-ci registered'* ]] &&
  pass "none in the repo, 2 in the org: switches to local" || fail "org runners (rc=$rc): $out"
enter_fx; runners_fx repo
out="$(route DRY_RUN=0 GH_ORG_FAIL=1)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$out" == *'but the runners query failed: stay hosted'* ]] &&
  pass "the org runners query fails (HTTP 500, not 403/404): no switch to local" || fail "org fail (rc=$rc): $out"
enter_fx; runners_fx repo
out="$(route DRY_RUN=0 GH_ORG_403=1)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$HOSTED" && "$out" == *'but 0 runners labelled spool-ci are registered: stay hosted'* ]] &&
  pass "none in the repo, the org answers HTTP 403 (the token may not): counted 0, not a failed query, stays hosted" || fail "org 403 (rc=$rc): $out"
enter_fx
out="$(route DRY_RUN=0 GH_RUNNERS_FAIL=1)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$HOSTED" && "$out" == *'a hosted job queued 11 min (>= 10) but the runners query failed: stay hosted'* ]] &&
  pass "hosted, the runners query fails: no switch to local" || fail "runners fail hosted (rc=$rc): $out"
# local: since 5 min (hold 30 not reached), run 91 holds a queued self-hosted job
local_fx() {
  clear_fx; echo "$LOCAL" >"$T/var"; rm -rf "$T/state"; mkdir -p "$T/state"
  echo $(($(date +%s) - 5 * 60)) >"$T/state/since"
  runs queued 91 92; jobs 91 self-hosted queued 20; jobs 92 self-hosted completed 30 ubuntu-latest queued 1
}
local_fx; runners_fx repo "$(runner offline self-hosted spool-ci)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && -s "$T/state/no-runner-since" && "$out" == *'stay local (0 of 1 runner(s) labelled spool-ci online)'* ]] &&
  pass "local, none online seen first: the no-runner clock starts, stays local" || fail "noon start (rc=$rc): $out"
# a tick that must leave the state files alone: state_files = every name and byte
state_files() { (cd "$T/state" && grep -H '' ./*); }
echo $(($(date +%s) - 4 * 60)) >"$T/state/no-runner-since"; before="$(state_files)"
for dry in 0 1; do
  out="$(route DRY_RUN=$dry)"; rc=$?
  [[ $rc -eq 0 && -z "$(setlog)" && "$before" == *no-runner-since:* && "$(state_files)" == "$before" && "$out" == *'stay local (0 of 1 runner(s)'* ]] &&
    pass "local, still none online after 4 min (DRY_RUN=$dry): the no-runner clock runs on, both state files keep their bytes" || fail "noon runs on, dry $dry (rc=$rc): $out / before $before / after $(state_files)"
done
rm -f "$T/state/no-runner-since"; before="$(state_files)"
out="$(route DRY_RUN=1)"; rc=$?
[[ $rc -eq 0 && "$(state_files)" == "$before" && "$out" == *'stay local (0 of 1 runner(s)'* ]] &&
  pass "dry run, none online seen first: starts no clock" || fail "noon dry start (rc=$rc): $out / $(state_files)"
echo $(($(date +%s) - 10 * 60)) >"$T/state/no-runner-since"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && ! -e "$T/state/since" && ! -e "$T/state/no-runner-since" &&
  "$out" == *'local but no runner labelled spool-ci online for 10 min (>= 10, 1 registered): back to hosted at once'* &&
  "$(grep '^WARN runs ' <<<"$out")" == 'WARN runs with a queued job still asking for self-hosted (rerun them): 91' && "$(grep -c 'cancel\|rerun' "$T/gh.calls")" == 0 ]] &&
  pass "local, 0 online for 10 min (held 5 of 30): back to hosted at once, run 91 alone logged (92 queues only a hosted job), nothing cancelled" || fail "noon exit (rc=$rc): $out"
local_fx; runners_fx repo; echo $(($(date +%s) - 12 * 60)) >"$T/state/no-runner-since"; before="$(state_files)"
out="$(route DRY_RUN=1)"; rc=$?
[[ $rc -eq 0 && "$(setlog)" == "set $HOSTED dry=1" && "$(cat "$T/var")" == "$LOCAL" && "$(state_files)" == "$before" && "$out" == *'for 12 min (>= 10, 0 registered)'* ]] &&
  pass "dry run, 0 registered for 12 min: plans hosted, sets and removes nothing" || fail "noon dry (rc=$rc): $out"
local_fx; echo $(($(date +%s) - 12 * 60)) >"$T/state/no-runner-since"; before="$(state_files)"
out="$(route DRY_RUN=1)"; rc=$?
[[ $rc -eq 0 && "$(state_files)" == "$before" && "$out" == *'stay local (1 of 1 runner(s)'* ]] &&
  pass "dry run, a runner online: the no-runner clock is not cleared" || fail "noon dry clear (rc=$rc): $out / $(state_files)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && ! -e "$T/state/no-runner-since" && "$out" == *'stay local (1 of 1 runner(s)'* ]] &&
  pass "local, a runner online: the no-runner clock is cleared, stays local" || fail "noon clear (rc=$rc): $out"
local_fx; echo $(($(date +%s) - 31 * 60)) >"$T/state/since"; echo $(($(date +%s) - 12 * 60)) >"$T/state/no-runner-since"
jobs 92 ubuntu-latest completed 1; before="$(state_files)"
out="$(route DRY_RUN=0 GH_RUNNERS_FAIL=1)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$LOCAL" && "$(state_files)" == "$before" && "$out" == *'local, the runners query failed: no change'* ]] &&
  pass "local, the runners query fails: no change (even past hold_min and the no-runner time)" || fail "runners fail local (rc=$rc): $out"
out="$(route CI_OVERFLOW_NO_RUNNER_MIN=x)"; rc=$?
[[ $rc -ne 0 && "$out" == *'FATAL ci_overflow CIO_NO_RUNNER'* && -z "$(setlog)" ]] && pass "CI_OVERFLOW_NO_RUNNER_MIN=x is refused" || fail "no_runner_min bad (rc=$rc): $out"

# 7. no to and fro after a return because no runner was online (SPL-9709) ------------------
STAMP="$T/state/no-runner-return" parked="$(runner offline self-hosted spool-ci)"
local_fx; runners_fx repo "$parked"; echo $(($(date +%s) - 10 * 60)) >"$T/state/no-runner-since"; before="$(state_files)"
out="$(route DRY_RUN=1)"; rc=$?; after="$(state_files)"; t0="$(date +%s)"
out2="$(route DRY_RUN=0)"; rc2=$?; at="$(cat "$STAMP" 2>&1)"
[[ $rc -eq 0 && $rc2 -eq 0 && "$out" == *'back to hosted at once'* && "$out2" == *'back to hosted at once'* && "$after" == "$before" && "$at" =~ ^[0-9]+$ ]] && ((at >= t0 && at <= $(date +%s))) &&
  pass "the return because none is online: a dry run writes no stamp, the real one writes its time" || fail "return stamp (rc=$rc/$rc2, stamp $at): $out / $out2"
# the next tick on that very state: wait 11, the runner still parked
jobs 92 ubuntu-latest queued 11
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$HOSTED" && "$(cat "$STAMP")" == "$at" && "$(grep -c '^ROUTE ' <<<"$out")" == 1 &&
  "$out" == *'a hosted job queued 11 min (>= 10) but it went back to hosted because no runner labelled spool-ci was online, and still none is (1 registered): stay hosted, 30 of 30 min left'* ]] &&
  pass "the next tick, wait 11, the runner still parked: stays hosted, one line with the reason and the minutes left" || fail "to and fro (rc=$rc): $out"
# back_fx <min ago>: hosted, wait 11, one parked runner, returned that long ago
back_fx() { enter_fx; runners_fx repo "$parked"; mkdir -p "$T/state"; echo $(($(date +%s) - $1 * 60)) >"$STAMP"; }
# two real ticks, then a dry one, on ONE stamp: a tick that rewrites it would
# restart the hold every time, so it would never end
for ago in 12 29; do
  back_fx "$ago"; before="$(state_files)"
  for dry in 0 0 1; do
    out="$(route DRY_RUN=$dry)"; rc=$?
    [[ $rc -eq 0 && -z "$(setlog)" && "$(cat "$T/var")" == "$HOSTED" && "$before" == *no-runner-return:* && "$(state_files)" == "$before" && "$out" == *"stay hosted, $((30 - ago)) of 30 min left"* ]] &&
      pass "returned $ago min ago, still parked (DRY_RUN=$dry): stays hosted, $((30 - ago)) min left, the stamp keeps its bytes" || fail "return $ago, dry $dry (rc=$rc): $out / before $before / after $(state_files)"
  done
done
back_fx 30; before="$(state_files)"; out="$(route DRY_RUN=1)"; rc=$?; after="$(state_files)"
out2="$(route DRY_RUN=0)"; rc2=$?
[[ $rc -eq 0 && $rc2 -eq 0 && "$out" == *"-> $LOCAL: "* && "$after" == "$before" && "$(cat "$T/var")" == "$LOCAL" && ! -e "$STAMP" ]] &&
  pass "returned hold_min (30) min ago, still parked: goes local, the stamp removed (kept by a dry run)" || fail "return 30 (rc=$rc/$rc2): $out / $out2"
back_fx 5; runners_fx repo "$parked" "$(runner online self-hosted spool-ci)"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$LOCAL" && ! -e "$STAMP" && "$out" == *'2 runner(s) labelled spool-ci registered, 1 online'* ]] &&
  pass "returned 5 min ago but one runner is online: goes local at once, the stamp removed" || fail "return online (rc=$rc): $out"
# a symlink to a directory does not read, for root too; "<5 min ago>+0" is no
# number, but bash arithmetic would take it for one
for bad in unreadable '' x12 "12 34" 099 "$(($(date +%s) - 300))+0" "$(($(date +%s) + 3600))"; do
  back_fx 5; if [[ "$bad" == unreadable ]]; then ln -sfn "$T/fx" "$STAMP"; else echo "$bad" >"$STAMP"; fi
  out="$(route DRY_RUN=0 2>&1)"; rc=$?
  [[ $rc -eq 0 && "$(cat "$T/var")" == "$LOCAL" && ! -e "$STAMP" && ! -L "$STAMP" && "$out" != *': line '* ]] &&
    pass "a return stamp '$bad' counts as none: goes local, removed, no bash error" || fail "bad stamp '$bad' (rc=$rc): $out"
done
local_fx; echo $(($(date +%s) - 31 * 60)) >"$T/state/since"
out="$(route DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/var")" == "$HOSTED" && ! -e "$STAMP" && "$out" == *'local for 31 min'*'back to hosted'* ]] &&
  pass "the usual return (held 31 min, a runner online) writes no stamp" || fail "usual return (rc=$rc): $out"
local_fx; runners_fx repo "$parked"; echo $(($(date +%s) - 10 * 60)) >"$T/state/no-runner-since"; ln -sfn "$T/fx" "$STAMP"
out="$(route DRY_RUN=0 2>&1)"; rc=$?
[[ $rc -ne 0 && "$(cat "$T/var")" == "$HOSTED" && "$out" == *"FATAL cannot write $STAMP"* ]] &&
  pass "the return's stamp cannot be written: back to hosted all the same, a FATAL and exit 1" || fail "stamp write (rc=$rc): $out"
echo "$HOSTED" >"$T/var"; rm -rf "$T/state"; clear_fx

# 5. cron script + installer -----------------------------------------------------------
SH="$T/shared"
mkdir -p "$SH/csi-spl-orc/src/bash/scripts" "$SH/csi-spl-orc/lib/bash/funcs"
cp "$PROJ_ROOT/src/bash/scripts/ci-overflow-cron.sh" "$SH/csi-spl-orc/src/bash/scripts/"
cp "$PROJ_ROOT/lib/bash/funcs/gh-box-token.func.sh" "$SH/csi-spl-orc/lib/bash/funcs/"
# the box's GitHub credential file, a fake one (never the real $HOME/.github/.csi/crs)
printf 'GITHUB_TOKEN=tok-other\nALL_CSI_GITHUB_TOKEN=tok-from-file\n' >"$T/crs"; export GH_BOX_TOKEN_FILE="$T/crs"
printf '#!/usr/bin/env bash\nprintf "DRY_RUN=%%s args=%%s\\n" "${DRY_RUN:-}" "$*" >>"%s/calls"\nexit "${RUN_RC:-0}"\n' "$T" >"$SH/csi-spl-orc/run"
chmod +x "$SH/csi-spl-orc/run" "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh"
out="$(bash "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/calls")" == "DRY_RUN=0 args=-a do_route_ci_overflow" ]] &&
  pass "the cron script runs the action with DRY_RUN=0" || fail "cron run (rc=$rc): $out"
out="$(RUN_RC=1 bash "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *'FAIL CI overflow route rc=1'* ]] && pass "a failed route: exit 1" || fail "cron fail (rc=$rc): $out"
printf '#!/usr/bin/env bash\necho "token=${GH_TOKEN:-unset}" >"%s/tok"\n' "$T" >"$SH/csi-spl-orc/run"
out="$(env -u GH_TOKEN bash "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/tok")" == token=tok-from-file ]] &&
  pass "the cron script gives the action GH_TOKEN from ALL_CSI_GITHUB_TOKEN in the crs file" || fail "token file (rc=$rc): $out / $(cat "$T/tok" 2>&1)"
rm -f "$T/tok"; out="$(env -u GH_TOKEN GH_BOX_TOKEN_FILE="$T/no-crs" bash "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 2 && ! -e "$T/tok" && "$out" == *'FATAL no GitHub token for gh'* ]] &&
  pass "red control: no crs file -> exit 2 before the action, no fallback" || fail "no crs (rc=$rc): $out"
out="$(GH_TOKEN=set-before bash "$SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/tok")" == token=set-before ]] &&
  pass "a GH_TOKEN already set is kept" || fail "token kept (rc=$rc): $out / $(cat "$T/tok" 2>&1)"
WT="$T/csi-spl-wt/c-9"; mkdir -p "$WT"; cp -a "$SH/csi-spl-orc" "$WT/"
out="$(bash "$WT/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$out" == *'agent worktree'* ]] && pass "an agent worktree is refused" || fail "worktree (rc=$rc): $out"

printf '#!/usr/bin/env bash\nif [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi\ncp "$1" "$FAKE_CRONTAB"\n' >"$T/bin/crontab"
chmod +x "$T/bin/crontab"
printf '%s\n' '# keep me' '*/5 * * * * /x/box-stats-cron.sh >> /l/cron.out 2>&1 # csi-spl:box-stats' >"$T/crontab"
cp "$T/crontab" "$T/crontab.orig"
setup() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" SPL_ORG_APP=csi-spl \
    DESK_CRON_SRC="$SH" CI_OVERFLOW_CRON_LOG_DIR="$T/log" "$@" bash -c '
    set -uo pipefail
    do_log() { printf "%s\n" "$*"; }
    do_require_bin() { return 0; }
    source "'"$PROJ_ROOT"'/src/bash/run/setup-ci-overflow-cron.func.sh"
    do_setup_ci_overflow_cron'
}
want="*/5 * * * * $SH/csi-spl-orc/src/bash/scripts/cron-no-stack.sh $T/log/cron.lock $SH/csi-spl-orc/src/bash/scripts/ci-overflow-cron.sh >> $T/log/cron.out 2>&1 # csi-spl:ci-overflow"
out="$(setup)"; rc=$?
[[ $rc -eq 0 && "$out" == *'DRY_RUN nothing was touched'* && "$out" == *"+$want"* ]] && cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "dry run: prints the every-5-minutes line, writes nothing" || fail "install dry (rc=$rc): $out"
# no CI_OVERFLOW_CRON_LOG_DIR: the default dir is spl_var_app_subdir's $SPL_VAR_APP_DIR/ci-overflow ($T/var is the runner-var fixture here);
# the trailing `env -u` drops the override setup() sets. A dry run creates nothing there.
wantv="${want//"$T/log"/$T/var-app/ci-overflow}"
out="$(setup SPL_VAR_APP_DIR="$T/var-app" env -u CI_OVERFLOW_CRON_LOG_DIR)"; rc=$?
[[ $rc -eq 0 && "$out" == *"+$wantv"* && ! -e "$T/var-app" ]] && cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "no CI_OVERFLOW_CRON_LOG_DIR: its lock and cron.out under \$SPL_VAR_APP_DIR/ci-overflow, nothing created" || fail "default log dir (rc=$rc): $out"
out="$(setup DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(grep -F -x -c "$want" "$T/crontab")" -eq 1 && "$(head -2 "$T/crontab")" == "$(cat "$T/crontab.orig")" ]] &&
  pass "install: ONE tagged line, every other line kept" || fail "install (rc=$rc): $out / $(cat "$T/crontab")"
out="$(setup DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(grep -c 'csi-spl:ci-overflow$' "$T/crontab")" -eq 1 ]] && pass "install twice = one line" || fail "reinstall: $(cat "$T/crontab")"
out="$(setup CI_OVERFLOW_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 0 && "$out" == *'is installed'* ]] && pass "check: installed" || fail "check (rc=$rc): $out"
out="$(setup DRY_RUN=0 CI_OVERFLOW_CRON_ACTION=remove)"; rc=$?
cmp -s "$T/crontab" "$T/crontab.orig" && [[ $rc -eq 0 ]] && pass "remove takes only its own line" || fail "remove (rc=$rc): $(cat "$T/crontab")"

echo
if [ "$fails" -eq 0 ]; then echo "route-ci-overflow: all passed"; exit 0; fi
echo "route-ci-overflow: $fails FAILED"; exit 1
