#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: workflow 21's WUI decision while a hub is held (SPL-8114): which
#          commit to deploy the WUI at, so the 2-hour hub hold cannot starve it.
#
# The gap it closes (c-599, 2026-12-15 17:45Z, n=1): SPL-7851's WUI commits
# were not served on prd 219 min after landing. 21 dispatched 30 only once
# every hub was current (SPL-7520), and 30 at trunk head needs the hub to
# carry trunk head's hub inputs. Each new hub commit on master rolled dev,
# which restarted prd's 2-hour hold (SPL-5641, held_by=dev), so prd's hub
# never became current and neither did its WUI: b469a0e4 and b79f9b79 waited
# for 2 hub commits that landed after them and that they cannot need.
#
# The rule: the WUI waits only for the hub inputs of the commit it deploys.
# While a hub is lagging or pending, the commit to deploy is T, the newest
# commit on trunk head's line whose hub inputs EVERY env's hub already carries
# (hub-deploy-guard.sh carried, per held env, oldest wins). 30 is dispatched
# at T (environment=all, so forward-guarded and hub-waited as a push) when some
# env's WUI still lacks a WUI input up to T; a WUI commit after the first
# unserved hub input stays held until 20 rolls that hub (hub before WUI kept).
# Not dispatched when T's .github/workflows differs from trunk head's: 30
# could not mint T's tag (do_release_version rc 3).
#
# stdin: the verdict lines of do_check_deploy_lag for dev and prd (21's $all)
# stdout: "::notice::..." lines, then "wui=true|false" and "wui_sha=<40 hex>"
#         (empty when wui=false)
# Env:
#   TIP      - required: trunk head, the commit 21 checked (40 hex)
#   APP_PATH - optional: the repo root (default: the git top level of $PWD)
#   LAG_RUN  - optional: the deploy-lag command (default
#              "$APP_PATH/csi-spl-orc/run -a do_check_deploy_lag"); it is run
#              with ENV, SHA=T and COMPONENT=wui to ask whether a WUI lacks T
# Exit: 0 decided (either way), 2 bad input.
#------------------------------------------------------------------------------
set -uo pipefail

app="${APP_PATH:-$(git rev-parse --show-toplevel 2>/dev/null)}"
tip="${TIP:-}"
guard="$(dirname "$0")/hub-deploy-guard.sh"
[[ -n "$app" && -d "$app" ]] || { echo "::error::APP_PATH is not a repo"; exit 2; }
git -C "$app" cat-file -e "${tip}^{commit}" 2>/dev/null || { echo "::error::TIP '$tip' is not a commit"; exit 2; }
tip="$(git -C "$app" rev-parse "$tip^{commit}")"
read -r -a lag_cmd <<<"${LAG_RUN:-$app/csi-spl-orc/run -a do_check_deploy_lag}"
lines="$(cat)"

result() { echo "wui=$1"; echo "wui_sha=${2:-}"; exit 0; }
hold() { echo "::notice::wui lags, $1 -- 20 first; 30 is dispatched once the hubs carry what the WUI needs"; result false; }

mapfile -t lagging < <(sed -nE 's/^(dev|prd) wui lagging .*/\1/p' <<<"$lines")
((${#lagging[@]})) || result false
mapfile -t held < <(grep -E '^(dev|prd) hub (lagging|pending) ' <<<"$lines")
((${#held[@]})) || result true "$tip"

# T: the oldest of the per-env "carried" commits (one line, so the oldest is
# carried by every env's hub)
t="$tip"
for h in "${held[@]}"; do
  e="${h%% *}"
  abbr="$(sed -nE 's/.* served=([0-9a-f]{7,40})( .*|$)/\1/p' <<<"$h")"
  full="$(git -C "$app" rev-parse --verify -q "${abbr:-x}^{commit}" 2>/dev/null)" ||
    hold "but $e's hub serves '${abbr:-?}', a commit this checkout cannot name"
  t="$(APP_PATH="$app" bash "$guard" carried "$full" "$t" 2>/dev/null)" ||
    hold "but $e's hub serves ${abbr}, not on the line of ${tip:0:8}"
done
[[ "$t" == "$tip" ]] && result true "$tip"
git -C "$app" diff --quiet "$t" "$tip" -- .github/workflows ||
  hold "and ${t:0:8} (the newest commit the held hubs carry) has other workflows than ${tip:0:8} (no tag can be minted there)"

# does any lagging WUI still lack a WUI input up to T?
need=()
for e in "${lagging[@]}"; do
  out="$(ENV="$e" SHA="$t" COMPONENT=wui "${lag_cmd[@]}" 2>/dev/null)"
  grep -qE "^$e wui lagging " <<<"$out" && need+=("$e")
done
((${#need[@]})) || hold "but every WUI already serves the WUI inputs up to ${t:0:8}, the newest commit the held hubs carry"
echo "::notice::wui lags on ${need[*]} and a hub is held: deploying the WUI at ${t:0:8}, the newest commit whose hub inputs every hub carries (SPL-8114); the WUI commits after it wait for 20"
result true "$t"
