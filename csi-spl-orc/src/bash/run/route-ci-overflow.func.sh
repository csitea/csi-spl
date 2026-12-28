#!/bin/bash
#------------------------------------------------------------------------------
# @description Route wf 10 to the local self-hosted runners only while the
# @description GitHub-hosted ones are overwhelmed, and back (owner HUM-10, t1
# @description f67e3656 msg d4ba4b17: "If the GitHub runners are overwhelmed,
# @description then we should spawn local runners"). Overwhelmed, measured:
# @description a job of this repo bound for a hosted runner (no "self-hosted"
# @description label) has been QUEUED enter_queue_min minutes or longer (the
# @description runs queued or in progress and started in the last 24 h, their
# @description jobs, gh api; an older run holds no queued job). Then the repo
# @description variable SPOOL_CI_RUNNER (wf 10's runs-on, via
# @description do_gh_set_ci_vars, never a hand `gh variable set`) goes to
# @description ["self-hosted","spool-ci"]; the runner budget
# @description (do_apply_gh_runner_cpu_budget) brings the parked runners up
# @description to the box cap. SPL-9709: before it writes the local target
# @description it reads the runners labelled spool-ci (repo, then org when
# @description the token may): none REGISTERED = it stays hosted (a job asking
# @description for self-hosted with no runner never starts); a parked runner
# @description is registered but offline and still counts. While local and
# @description none is ONLINE for no_runner_min minutes, back to hosted at
# @description once (no hold_min), logging the runs whose queued jobs still
# @description ask for self-hosted (they need a rerun; it cancels and
# @description restarts nothing). After that return it does not go local again
# @description for hold_min minutes while still none is online.
# @description A runners query that fails: no switch to
# @description local, no change when local. Back to "ubuntu-latest" once it held hold_min
# @description AND no hosted job (other workflows still run there) has waited
# @description exit_queue_min: the hysteresis. Switched off (the workspace
# @description admin's fleet-load ci_overflow, else cnf enabled), the variable
# @description goes to hosted at once. A query that fails changes nothing.
# @description Settings and their order: lib/bash/funcs/spl-ci-overflow.func.sh
# @description (cnf env.box.ci_overflow). The trade-off: a variable switches
# @description NEW runs only (a queued job stays where it queued), and every
# @description wf 10 job follows it, not just the excess; GitHub has no
# @description "hosted, else local" runs-on. Ticks every 5 minutes from ONE
# @description box (do_setup_ci_overflow_cron). Dry run unless DRY_RUN=0.
# @param CI_OVERFLOW_CNF (optional) - default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param CI_OVERFLOW_<KEY> (optional) - overrides a setting (spl-ci-overflow.func.sh)
# @param CI_OVERFLOW_STATE_DIR (optional) - default /var/tmp/ci-overflow (since: when it went local; no-runner-since: when local first saw no runner online; no-runner-return: when it went back for that)
# @param CI_OVERFLOW_MAX_RUNS (optional) - runs whose jobs are read, default 30
# @param CI_OVERFLOW_GH (optional, tests) - default gh
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_route_ci_overflow
# @example DRY_RUN=0 ./run -a do_route_ci_overflow
#------------------------------------------------------------------------------
declare -F spl_ci_overflow_settings >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-ci-overflow.func.sh"

# _rco_gh <args...> - gh in this checkout (gh resolves {owner}/{repo} from it)
_rco_gh() { (cd "$(dirname "${BASH_SOURCE[0]}")" && timeout 30 ${CI_OVERFLOW_GH:-gh} "$@"); }

# _rco_hosted_wait - sets RCO_WAIT, the longest a hosted-bound job of this
# repo has been queued, whole minutes (0 = none queued), and RCO_SELF_RUNS,
# the ids of the runs with a queued job asking for self-hosted; 1 when a
# query fails
_rco_hosted_wait() {
  local ids id st now oldest="" t s max="${CI_OVERFLOW_MAX_RUNS:-30}" n=0
  ids="" RCO_WAIT=0 RCO_SELF_RUNS=""
  # SPL-5734: a run (re)started more than a day ago is skipped: GitHub cancels
  # a job queued 24 h, so it holds no queued job. Ghost runs stuck "queued"
  # with 0 jobs (15 since 11-11) cost one jobs call each, every tick.
  for st in queued in_progress; do
    t="$(TZ=UTC _rco_gh api "repos/{owner}/{repo}/actions/runs?status=$st&per_page=100" --jq '.workflow_runs[]
      | select((.run_started_at // .created_at // "") as $s | $s == "" or ($s | sub("\\.[0-9]+Z$";"Z") | fromdate) > (now - 86400)) | .id' 2>/dev/null)" || return 1 # TZ=UTC jq
    ids+="$t"$'\n'
  done
  while read -r id; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    ((n++ >= max)) && break
    t="$(TZ=UTC _rco_gh api "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" --jq '[.jobs[] | select(.status == "queued")]
      | ([.[] | select((.labels // []) | index("self-hosted") | not)
        | (.created_at // .started_at) | sub("\\.[0-9]+Z$";"Z") | fromdate] | min // "") as $m # TZ=UTC jq
      | ([.[] | select((.labels // []) | index("self-hosted"))] | length) as $s
      | "\($m)|\($s)"' 2>/dev/null)" || return 1
    IFS='|' read -r t s <<<"$t"
    [[ "$t" =~ ^[0-9]+$ ]] && { [[ -z "$oldest" ]] || ((t < oldest)); } && oldest="$t"
    [[ "$s" =~ ^[1-9] ]] && RCO_SELF_RUNS+="${RCO_SELF_RUNS:+ }$id"
  done <<<"$ids"
  now="$(date +%s)"
  [[ -n "$oldest" ]] && RCO_WAIT=$(((now - oldest) / 60))
  return 0
}

# _rco_runners - sets RCO_REG and RCO_ONLINE, the runners labelled spool-ci
# registered and online (SPL-9709): the repo's, plus the org's when the repo
# has none online (an org 403/404 = the token may not, counted 0); 1 when a
# query fails
_rco_runners() {
  local q out rc r o
  q='[.runners[] | select(any((.labels // [])[]; .name == "spool-ci"))]
    | "\(length) \(map(select(.status == "online")) | length)"'
  out="$(_rco_gh api "repos/{owner}/{repo}/actions/runners?per_page=100" --jq "$q" 2>/dev/null)" || return 1
  read -r RCO_REG RCO_ONLINE <<<"$out"
  [[ "$RCO_REG" =~ ^[0-9]+$ && "$RCO_ONLINE" =~ ^[0-9]+$ ]] || return 1
  ((RCO_ONLINE > 0)) && return 0
  out="$(_rco_gh api "orgs/{owner}/actions/runners?per_page=100" --jq "$q" 2>&1)"; rc=$?
  if ((rc != 0)); then
    [[ "$out" == *"HTTP 403"* || "$out" == *"HTTP 404"* ]] && return 0
    return 1
  fi
  read -r r o <<<"$out"
  [[ "$r" =~ ^[0-9]+$ && "$o" =~ ^[0-9]+$ ]] || return 1
  RCO_REG=$((RCO_REG + r)) RCO_ONLINE=$((RCO_ONLINE + o))
}

# _rco_no_runner_min <state dir> <now> <dry> - minutes no runner labelled
# spool-ci has been online (0 while one is), from <state>/no-runner-since:
# started on the first tick that sees none, cleared when one is online
# (written only when dry is 0); 1 + a FATAL when it cannot be written
_rco_no_runner_min() {
  local state="$1" now="$2" dry="$3" noon f="$1/no-runner-since"
  if ((RCO_ONLINE > 0)); then
    [[ "$dry" == 0 ]] && rm -f "$f"
    echo 0; return 0
  fi
  noon="$(head -1 "$f" 2>/dev/null)"
  if ! [[ "$noon" =~ ^[0-9]+$ ]]; then
    noon="$now"
    [[ "$dry" == 0 ]] && { echo "$now" >"$f" || { do_log "FATAL cannot write $f" >&2; return 1; }; }
  fi
  echo $(((now - noon) / 60))
}

# _rco_return_left <state dir> <now> - minutes left of the hold_min after a
# return to hosted because no runner was online (<state>/no-runner-return);
# 0 = over, no such return, or a stamp that is unreadable, no epoch or ahead
# of now
_rco_return_left() {
  local at left=0
  at="$(head -1 "$1/no-runner-return" 2>/dev/null)"
  [[ "$at" =~ ^[1-9][0-9]{0,11}$ ]] && ((at <= $2)) && left=$((CIO_HOLD - ($2 - at) / 60))
  echo $((left > 0 ? left : 0))
}

do_route_ci_overflow() {
  command -v jq >/dev/null 2>&1 || { do_log "FATAL jq not found"; return 1; }
  local dry="${DRY_RUN:-1}" state="${CI_OVERFLOW_STATE_DIR:-/var/tmp/ci-overflow}" orc oa cnf hub="" cur rc
  local wait since now held=0 want why off=0 back_no_runner=0 left
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  [[ "${CI_OVERFLOW_MAX_RUNS:-30}" =~ ^[1-9][0-9]{0,2}$ ]] || { do_log "FATAL CI_OVERFLOW_MAX_RUNS must be 1..999"; return 1; }
  orc="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" oa="$(basename "$orc")" oa="${oa%-orc}"
  cnf="${CI_OVERFLOW_CNF:-$(dirname "$orc")/$oa-cnf/$oa/all.env.yaml}"
  declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
  if spl_lane_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]]; then
    hub="$(LANE_TIMEOUT="${LANE_TIMEOUT:-15}" spl_lane_spool fleet-load get 2>/dev/null)"
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$hub" || { echo "WARN the hub did not answer fleet-load get: cnf settings"; hub=""; }
  fi
  spl_ci_overflow_settings "$cnf" "$hub" "${LANE_BOX:-}" || return 1
  cur="$(spl_ci_overflow_var "${CI_OVERFLOW_GH:-gh}")"; rc=$?
  ((rc == 1)) && { do_log "FATAL SPOOL_CI_RUNNER does not read: nothing changed"; return 1; }
  ((rc == 2)) && cur=""
  now="$(date +%s)"
  if ((CIO_ENABLED == 0)); then
    want="$CI_OVERFLOW_HOSTED_RUNNER" why="overflow switched off ($CIO_SRC)"
  else
    _rco_hosted_wait || { do_log "FATAL the runs or jobs query failed: nothing changed"; return 1; }
    wait="$RCO_WAIT"
    if [[ -n "$cur" ]] && ! spl_ci_overflow_is_local "$cur"; then
      if ((wait < CIO_ENTER)); then want="$cur" why="hosted wait ${wait} min (< $CIO_ENTER): stay hosted"
      elif ! _rco_runners; then want="$cur" why="a hosted job queued ${wait} min (>= $CIO_ENTER) but the runners query failed: stay hosted"
      elif ((RCO_REG == 0)); then want="$cur" why="a hosted job queued ${wait} min (>= $CIO_ENTER) but 0 runners labelled spool-ci are registered: stay hosted"
      elif left="$(_rco_return_left "$state" "$now")"; ((RCO_ONLINE == 0 && left > 0)); then
        want="$cur" why="a hosted job queued ${wait} min (>= $CIO_ENTER) but it went back to hosted because no runner labelled spool-ci was online, and still none is ($RCO_REG registered): stay hosted, ${left} of $CIO_HOLD min left"
      else want="$CI_OVERFLOW_LOCAL_RUNNER" why="a hosted job queued ${wait} min (>= $CIO_ENTER): overflow ($RCO_REG runner(s) labelled spool-ci registered, $RCO_ONLINE online)"; fi
    elif ! _rco_runners; then
      want="$cur" why="local, the runners query failed: no change"
    else
      since="$(head -1 "$state/since" 2>/dev/null)"
      if ! [[ "$since" =~ ^[0-9]+$ ]]; then
        since="$now"
        [[ "$dry" == 0 ]] && { mkdir -p "$state" && echo "$now" >"$state/since" || { do_log "FATAL cannot write $state/since"; return 1; }; }
      fi
      held=$(((now - since) / 60))
      off="$(_rco_no_runner_min "$state" "$now" "$dry")" || return 1
      if ((RCO_ONLINE == 0 && off >= CIO_NO_RUNNER)); then
        want="$CI_OVERFLOW_HOSTED_RUNNER" back_no_runner=1
        why="local but no runner labelled spool-ci online for ${off} min (>= $CIO_NO_RUNNER, $RCO_REG registered): back to hosted at once"
      elif ((held >= CIO_HOLD && wait < CIO_EXIT)); then
        want="$CI_OVERFLOW_HOSTED_RUNNER" why="local for ${held} min (>= $CIO_HOLD) and hosted wait ${wait} min (< $CIO_EXIT): back to hosted"
      else
        want="${cur:-$CI_OVERFLOW_LOCAL_RUNNER}" why="local for ${held} min of $CIO_HOLD, hosted wait ${wait} min (exit < $CIO_EXIT): stay local ($RCO_ONLINE of $RCO_REG runner(s) labelled spool-ci online)"
      fi
    fi
  fi
  echo "ROUTE SPOOL_CI_RUNNER ${cur:-<unset>} -> ${want:-<unset>}: $why"
  # a queued job keeps the runs-on it queued with: it never starts without a
  # runner; only a rerun reads the variable again (nothing is cancelled here)
  ((back_no_runner)) && echo "WARN runs with a queued job still asking for self-hosted (rerun them): ${RCO_SELF_RUNS:-none}"
  [[ "$want" == "$cur" ]] && { do_log "OK no change"; return 0; }
  # shellcheck source=/dev/null
  declare -F do_gh_set_ci_vars >/dev/null ||
    source "$(dirname "$orc")/$oa-iac/src/bash/run/gh-set-ci-vars.func.sh" ||
    { do_log "FATAL no do_gh_set_ci_vars"; return 1; }
  SPOOL_CI_RUNNER="$want" DRY_RUN="$dry" do_gh_set_ci_vars || return 1
  [[ "$dry" == 1 ]] && return 0
  if spl_ci_overflow_is_local "$want"; then
    mkdir -p "$state" && echo "$now" >"$state/since" || { do_log "FATAL cannot write $state/since"; return 1; }
    rm -f "$state/no-runner-return"
  else
    rm -f "$state/since"
  fi
  rm -f "$state/no-runner-since"
  ((back_no_runner == 0)) || echo "$now" >"$state/no-runner-return" || { do_log "FATAL cannot write $state/no-runner-return"; return 1; }
  do_log "OK SPOOL_CI_RUNNER is $want"
}
