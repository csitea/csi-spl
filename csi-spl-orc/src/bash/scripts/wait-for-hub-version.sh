#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: refuse to put a WUI live ahead of the hub it was rolled with.
#
# CLE-35057 (prd, 2026-09-27): the WUI workflow deploys on every push in ~4
# min; the hub workflow deploys only on a hub.image.tag bump and after a
# ~6.5 min suite. So a roll's WUI went live 4-6 min before its hub, and a
# hub job that failed or was skipped left the new WUI on the old hub for
# good. The hub bakes the repo's .version into GET /version, so "the hub
# this WUI needs" is: that env's hub reports a version >= this commit's
# .version.
#
# Polls <HUB_URL>/version every INTERVAL_S seconds until the hub's version is
# >= WANT_VERSION, then exits 0. After TIMEOUT_S seconds it exits 1 and the
# WUI is NOT deployed (a red run says why). A newer hub passes: a later roll
# carries everything an earlier WUI needs.
#
# SPL-7414 (2026-12-05, f981904fd9): past the 9.9.9 wrap the version floor
# passes every hub, so a WUI whose form saves a new hub field went live on the
# old hub (WUI 19:24Z; its hub run failed 19:51Z). With SHA set the wait needs the
# hub to carry THIS commit's hub inputs: it passes when the commit the hub
# serves (/version .commit) contains SHA, or when nothing between them is a
# hub input (hub-deploy-guard.sh changed, the definition workflow 20 deploys
# on). A served commit off SHA's line, or unknown, keeps it waiting.
#
# SPL-7520 (2026-12-08, run 48069535682): when workflow 20 HOLDS the hub roll
# (the 30-min hold, SPL-5641) its roll comes only after the hold, so a
# push-guarded run (HUB_HOLD=1) that finds the hub behind and held does not
# wait 30 min and fail: it prints one notice, writes held=true to
# $GITHUB_OUTPUT and exits 0, and workflow 30 skips the WUI deploy. Workflow
# 21's catch-up rolls the hub once the window has passed, then this WUI. The
# hold is workflow 20's own math (hub-deploy-coalesce.sh hold-version on the
# served /version; on prd also dev's). Not held -> wait and refuse as before.
#
# SPL-10378 (2027-01-01, wf 30 run 53117020170): the hold had ended 35 s
# before a prd leg read the hub, and no roll came for 20 more minutes (21
# dispatches 20 only past its 30-min grace), so the leg waited 1800 s and
# failed red. The same skip now covers that gap: behind, hold over, and no
# workflow 20 run queued or running (HUB_ROLLING=0, read by workflow 30) ->
# held=true, green; 21 rolls the hub, then this WUI. A roll running, or
# HUB_ROLLING unknown, waits as before.
#
# Env:
#   HUB_URL      - required: the env's hub base (https://<api_fqdn>); any
#                  scheme curl reads, so the test serves file://
#   WANT_VERSION - required: MAJOR.MINOR.PATCH (the repo's .version)
#   RELEASE_CYCLE - optional, default 1: the release cycle of the newest
#                  v-tag (spl_release_cycle_now). WANT_VERSION (.version) is a
#                  cycle-1 floor; past 9.9.9 the odometer restarts at 1.0.1 of
#                  cycle 2 (spl-release-version.func.sh, CYCLES), so a hub
#                  showing 1.0.8 there is LATER than the floor 1.1.3. From
#                  cycle 2 on every hub version is past the floor: any
#                  well-formed /version passes (an unreachable hub still not).
#   SHA          - optional: the commit this WUI deploys (40 hex); unset =
#                  the version floor only
#   APP_PATH     - optional: the repo root (default: git top level of $PWD)
#   TIMEOUT_S    - optional, default 1800
#   INTERVAL_S   - optional, default 20
#   HUB_HOLD     - optional, default 0: 1 = a push-guarded run (a push, or a
#                  dispatch of "all"), which workflow 20's hold applies to
#   DEV_HUB_URL  - optional: dev's hub base, read on the prd leg (workflow 20
#                  holds prd while dev lacks SHA's hub inputs, SPL-8320)
#   HUB_DEPLOY_COALESCE_MIN - optional, default 30: the hold window in
#                  minutes, as workflow 20 reads it (0 = no hold)
#   HUB_ROLLING  - optional: 0 = no workflow 20 run is queued or running on
#                  master, 1 = one is; anything else = unknown (wait)
#   GITHUB_OUTPUT - optional: held=true|false is appended to it
# Exit: 0 hub is new enough, or behind and held (held=true: do not deploy),
#       1 timed out (hub behind or unreachable), 2 bad input.
#------------------------------------------------------------------------------
set -uo pipefail

hub="${HUB_URL:-}"
want="${WANT_VERSION:-}"
timeout_s="${TIMEOUT_S:-1800}"
interval_s="${INTERVAL_S:-20}"
cycle="${RELEASE_CYCLE:-1}"
sha="${SHA:-}"
app="${APP_PATH:-$(git rev-parse --show-toplevel 2>/dev/null)}"
hold_on="${HUB_HOLD:-0}"
dev_hub="${DEV_HUB_URL:-}"
rolling="${HUB_ROLLING:-}"
guard="$(dirname "$0")/hub-deploy-guard.sh"
coalesce="$(dirname "$0")/hub-deploy-coalesce.sh"
semver='^[0-9]+\.[0-9]+\.[0-9]+$'

[[ -n "$hub" ]] || { echo "::error::HUB_URL must be set (no default)"; exit 2; }
[[ "$want" =~ $semver ]] || { echo "::error::WANT_VERSION must be MAJOR.MINOR.PATCH, got '$want'"; exit 2; }
[[ "$cycle" =~ ^[1-9][0-9]*$ ]] || { echo "::error::RELEASE_CYCLE must be a cycle number >= 1, got '$cycle'"; exit 2; }
[[ -z "$sha" || ( "$sha" =~ ^[0-9a-f]{40}$ && -n "$app" ) ]] || { echo "::error::SHA must be a 40-hex commit in a repo (APP_PATH), got '$sha'"; exit 2; }
[[ "$timeout_s" =~ ^[0-9]+$ && "$interval_s" =~ ^[0-9]+$ ]] || { echo "::error::TIMEOUT_S and INTERVAL_S must be whole seconds"; exit 2; }

# version_ge A B: A >= B, numerically per field. Past cycle 1 the floor B is
# behind every version (see RELEASE_CYCLE), so any A passes.
version_ge() {
  ((cycle > 1)) && return 0
  local a b i
  IFS=. read -r -a a <<<"$1"
  IFS=. read -r -a b <<<"$2"
  for i in 0 1 2; do
    (( 10#${a[$i]} > 10#${b[$i]} )) && return 0
    (( 10#${a[$i]} < 10#${b[$i]} )) && return 1
  done
  return 0
}

hub_body() { curl -fsS --max-time 10 -H 'Cache-Control: no-cache' "${1%/}/version" 2>/dev/null; }

hub_fields() {  # stdin: a /version body -> "<version> <commit>", either may be empty
  python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("version",""), d.get("commit",""))' 2>/dev/null
}

is_commit() { git -C "$app" cat-file -e "$1^{commit}" 2>/dev/null; }

# hub_carries <served>: 0 the hub serves every hub input SHA has, else 1 with
# the reason in $why. A served commit pushed after this checkout is fetched.
# behind=1 only when the hub is provably BEHIND: it serves an ancestor of SHA
# that lacks SHA's hub inputs. A missing, unknown or off-line commit, or a
# guard that cannot compare, is not "behind" and never counts as held.
why=""
behind=0
hub_carries() {
  local served="$1" rc
  [[ -z "$sha" ]] && return 0
  [[ "$served" =~ ^[0-9a-f]{40}$ ]] || { why="its /version names no commit"; return 1; }
  is_commit "$served" || git -C "$app" fetch --quiet origin "$served" >/dev/null 2>&1
  is_commit "$served" || { why="it serves ${served:0:8}, a commit this checkout does not know"; return 1; }
  [[ "$served" == "$sha" ]] && return 0
  git -C "$app" merge-base --is-ancestor "$sha" "$served" && return 0
  if ! git -C "$app" merge-base --is-ancestor "$served" "$sha"; then
    why="it serves ${served:0:8}, not on the line of ${sha:0:8}"; return 1
  fi
  APP_PATH="$app" bash "$guard" changed "$served" "$sha" >/dev/null 2>&1; rc=$?
  ((rc == 1)) && return 0
  ((rc == 0)) && behind=1
  why="it serves ${served:0:8}, without the hub inputs ${served:0:8}..${sha:0:8} changed"
  ((rc == 2)) && why="hub-deploy-guard.sh could not compare ${served:0:8}..${sha:0:8}"
  return 1
}

# hub_held: 0 when workflow 20 holds this env's hub roll (SPL-5641), with
# the seconds left in $held_s. Only a push-guarded run is held, as in 20.
held_s=0
hub_held() {
  local h d devbody devserved
  [[ "$hold_on" == 1 ]] || return 1
  h="$(bash "$coalesce" hold-version <<<"$body" 2>/dev/null)" || h=0
  [[ "$h" =~ ^[0-9]+$ ]] || h=0
  if [[ -n "$dev_hub" ]]; then
    # dev's hold counts only while dev lacks SHA's hub inputs: a dev that
    # already carries them does not hold prd in workflow 20 (SPL-8320)
    devbody="$(hub_body "$dev_hub")"
    read -r _ devserved <<<"$(hub_fields <<<"$devbody")"
    if [[ -z "$sha" || -z "${devserved:-}" ]] ||
      ! APP_PATH="$app" bash "$guard" carries "$devserved" "$sha" >/dev/null 2>&1; then
      d="$(bash "$coalesce" hold-version <<<"$devbody" 2>/dev/null)" || d=0
      [[ "$d" =~ ^[0-9]+$ ]] && ((d > h)) && h=$d
    fi
  fi
  held_s=$h
  ((h > 0))
}

output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "held=$1" >>"$GITHUB_OUTPUT"; return 0; }

start=$(date +%s)
got=""
while :; do
  body="$(hub_body "$hub")"
  read -r got served <<<"$(hub_fields <<<"$body")"
  why="need >= ${want}"; behind=0
  if [[ "$got" =~ $semver ]] && ! version_ge "$got" "$want"; then
    # below the floor: behind when there is no SHA to place, or the served
    # commit is a known ancestor of SHA
    if [[ -z "$sha" ]] || { [[ "${served:-}" =~ ^[0-9a-f]{40}$ ]] && is_commit "$served" &&
         git -C "$app" merge-base --is-ancestor "$served" "$sha"; }; then
      behind=1
    fi
  fi
  if [[ "$got" =~ $semver ]] && version_ge "$got" "$want" && hub_carries "${served:-}"; then
    [[ -n "$sha" ]] && echo "ok - hub ${hub%/} serves ${served:0:8}, which carries the hub inputs of ${sha:0:8}"
    if ((cycle > 1)); then
      echo "ok - hub ${hub%/} runs ${got} in release cycle ${cycle}, past the cycle-1 floor ${want}: the WUI may go live"
    else
      echo "ok - hub ${hub%/} runs ${got} >= ${want}: the WUI may go live"
    fi
    output false
    exit 0
  fi
  # a hub that is provably behind and held cannot roll inside this wait
  if ((behind)) && hub_held; then
    until_ts="$(date -u -d "@$(( $(date +%s) + held_s ))" +%FT%TZ)"
    echo "::notice::hub ${hub%/} runs '${got}' (${why}) and workflow 20 holds its roll until ${until_ts} (SPL-5641): NOT deploying the WUI ahead of its hub; skipped, green. Workflow 21's catch-up rolls the hub after the hold, then this WUI."
    output true
    exit 0
  fi
  # SPL-10378: hold over, but no roll is coming inside this wait either
  if ((behind)) && [[ "$hold_on" == 1 && "$rolling" == 0 ]]; then
    echo "::notice::hub ${hub%/} runs '${got}' (${why}), workflow 20's hold is over and no hub roll is queued or running (SPL-10378): NOT deploying the WUI ahead of its hub; skipped, green. Workflow 21's catch-up rolls the hub, then this WUI."
    output true
    exit 0
  fi
  elapsed=$(( $(date +%s) - start ))
  if (( elapsed >= timeout_s )); then
    echo "::error::hub ${hub%/} runs '${got:-unreachable}', this WUI needs >= ${want}${sha:+ and the hub inputs of ${sha:0:8}} (${why}); waited ${elapsed}s. NOT deploying the WUI ahead of its hub - roll the hub (workflow 20), then re-run this job."
    exit 1
  fi
  echo "waiting - hub ${hub%/} runs '${got:-unreachable}', ${why} (${elapsed}s of ${timeout_s}s)"
  sleep "$interval_s"
done
