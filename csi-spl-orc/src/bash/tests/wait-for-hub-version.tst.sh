#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: CLE-35057 guard - wait-for-hub-version.sh lets a WUI deploy through
#          only when the env's hub reports a version >= the repo's .version,
#          and the WUI workflow runs it before `firebase deploy`. The hub is
#          faked with a file:// base (curl reads <base>/version from disk).
#          CONTROL: a hub one patch behind must be REFUSED (exit 1).
#          CONTROL (c-316): past the 9.9.9 wrap (cycle 2) hub 1.0.8 against
#          the cycle-1 floor 1.1.3 must PASS, and the workflow must feed the
#          cycle in.
#          CONTROL (SPL-7414): with SHA, a hub whose served commit lacks the
#          hub inputs of SHA must be REFUSED, though the floor passes it.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
S="$PROJ_ROOT/src/bash/scripts/wait-for-hub-version.sh"
WF="$APP_ROOT/.github/workflows/30_wui-build-deploy.yml"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
hub_at() { printf '{"built_at":"2026-09-27T20:45:04Z","commit":"0000000","version":"%s"}\n' "$1" > "$tmp/version"; }
run() { HUB_URL="file://$tmp" WANT_VERSION="$1" TIMEOUT_S="${2:-0}" INTERVAL_S=1 bash "$S" >"$tmp/out" 2>&1; echo $?; }

hub_at 1.1.0
[[ $(run 1.1.0) == 0 ]] && pass "hub 1.1.0, WUI needs 1.1.0 -> deploy" || fail "equal version refused: $(cat "$tmp/out")"
[[ $(run 1.0.9) == 0 ]] && pass "hub 1.1.0, WUI needs 1.0.9 -> deploy (a newer hub serves an older WUI)" || fail "newer hub refused"
hub_at 1.10.0
[[ $(run 1.9.9) == 0 ]] && pass "numeric compare: 1.10.0 >= 1.9.9" || fail "1.10.0 read as older than 1.9.9 (string compare)"

# CONTROL - the incident: the WUI's roll is ahead of the hub
hub_at 1.0.1
[[ $(run 1.1.0) == 1 ]] && pass "CONTROL hub 1.0.1, WUI needs 1.1.0 -> refused (exit 1)" || fail "CONTROL: a WUI ahead of its hub was let through"
grep -q 'NOT deploying the WUI ahead of its hub' "$tmp/out" && pass "the refusal names the reason" || fail "refusal text: $(cat "$tmp/out")"
hub_at 1.1.0
[[ $(run 1.1.1) == 1 ]] && pass "CONTROL one patch behind -> refused" || fail "one patch behind let through"

rm -f "$tmp/version"
[[ $(run 1.1.0) == 1 ]] && pass "unreachable hub -> refused" || fail "unreachable hub let through"

# the hub catches up while the job waits
hub_at 1.0.1
( sleep 2; hub_at 1.1.0 ) &
[[ $(run 1.1.0 20) == 0 ]] && pass "hub rolls while waiting -> deploy" || fail "did not see the hub roll: $(cat "$tmp/out")"
wait

# The 9.9.9 wrap (c-316, runs 37272855171 / 37275178867): .version 1.1.3 is a
# cycle-1 floor; the hub at v1.0.8-c2 shows 1.0.8, which is LATER than it.
hub_at 1.0.8
[[ $(RELEASE_CYCLE=2 run 1.1.3) == 0 ]] && pass "CONTROL cycle 2: hub 1.0.8 is past the cycle-1 floor 1.1.3 -> deploy" || fail "CONTROL cycle 2: hub 1.0.8 refused against the cycle-1 floor: $(cat "$tmp/out")"
grep -q 'release cycle 2' "$tmp/out" && pass "the pass names the cycle" || fail "cycle pass text: $(cat "$tmp/out")"
[[ $(RELEASE_CYCLE=1 run 1.1.3) == 1 ]] && pass "same pair in cycle 1 -> still refused" || fail "cycle 1 lost the floor"
rm -f "$tmp/version"
[[ $(RELEASE_CYCLE=2 run 1.1.3) == 1 ]] && pass "cycle 2, unreachable hub -> refused" || fail "cycle 2 let an unreachable hub through"
[[ $(HUB_URL="file://$tmp" WANT_VERSION=1.1.3 RELEASE_CYCLE=c2 TIMEOUT_S=0 bash "$S" >/dev/null 2>&1; echo $?) == 2 ]] && pass "bad RELEASE_CYCLE -> exit 2" || fail "bad RELEASE_CYCLE accepted"

[[ $(HUB_URL="file://$tmp" WANT_VERSION=v1.1 bash "$S" >/dev/null 2>&1; echo $?) == 2 ]] && pass "bad WANT_VERSION -> exit 2" || fail "bad WANT_VERSION accepted"
[[ $(WANT_VERSION=1.1.0 bash "$S" >/dev/null 2>&1; echo $?) == 2 ]] && pass "no HUB_URL -> exit 2 (no default)" || fail "missing HUB_URL accepted"

# SPL-7414 (2026-12-05, f981904fd9): past the wrap the floor passes every hub,
# so a WUI that saves a new hub field went live on the old hub. With
# SHA the hub's served commit (/version .commit) must carry SHA's hub inputs.
repo="$tmp/repo"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com "$@"; }
commit() {  # <path> -> the new commit's sha
  mkdir -p "$repo/$(dirname "$1")"; echo "$RANDOM" >>"$repo/$1"
  g add -A >/dev/null && g commit -qm "$1" && g rev-parse HEAD
}
git init -q "$repo"
c0=$(commit csi-spl-wui/app.vue)
c1=$(commit csi-spl-api/src/go/spool-hub-api/internal/hub/field.go)
c2=$(commit csi-spl-wui/form.vue)
c3=$(commit csi-spl-api/src/go/spool-hub-api/internal/hub/field_test.go)
c4=$(commit csi-spl-rdb/src/sql/postgres/spool-hub/0001_x.sql)
hub_on() { printf '{"commit":"%s","version":"%s"}\n' "$2" "$1" >"$tmp/version"; }
runsha() { HUB_URL="file://$tmp" WANT_VERSION=1.1.3 RELEASE_CYCLE=2 SHA="$1" APP_PATH="$repo" TIMEOUT_S="${2:-0}" INTERVAL_S=1 bash "$S" >"$tmp/out" 2>&1; echo $?; }

hub_on 6.6.9 "$c0"
[[ $(RELEASE_CYCLE=2 run 1.1.3) == 0 ]] && pass "floor only (no SHA): hub on the older ${c0:0:7} passes, as before" || fail "floor-only path changed: $(cat "$tmp/out")"
[[ $(runsha "$c1") == 1 ]] && pass "CONTROL SPL-7414: hub on ${c0:0:7}, WUI ${c1:0:7} changed the hub -> refused" || fail "CONTROL SPL-7414: a WUI ahead of its hub's API was let through: $(cat "$tmp/out")"
grep -q 'NOT deploying the WUI ahead of its hub' "$tmp/out" && grep -q 'hub inputs' "$tmp/out" && pass "the refusal names the hub inputs" || fail "refusal text: $(cat "$tmp/out")"
[[ $(runsha "$c2") == 1 ]] && pass "hub on ${c0:0:7}, WUI-only ${c2:0:7} on top of an undeployed hub change -> refused" || fail "range c0..c2 holds a hub change, let through"
hub_on 6.6.9 "$c1"
[[ $(runsha "$c1") == 0 ]] && pass "hub on the WUI's own commit -> deploy" || fail "hub on the same commit refused: $(cat "$tmp/out")"
[[ $(runsha "$c2") == 0 ]] && pass "no hub input between hub ${c1:0:7} and WUI ${c2:0:7} -> deploy" || fail "WUI-only range refused: $(cat "$tmp/out")"
[[ $(runsha "$c3") == 0 ]] && pass "a Go test-only change is no hub input -> deploy" || fail "test-only range refused: $(cat "$tmp/out")"
[[ $(runsha "$c4") == 1 ]] && pass "a hub DDL change the hub does not serve -> refused" || fail "DDL range let through"
hub_on 6.6.9 "$c4"
[[ $(runsha "$c1") == 0 ]] && pass "a newer hub (${c4:0:7} contains ${c1:0:7}) -> deploy" || fail "newer hub refused: $(cat "$tmp/out")"
hub_on 6.6.9 "$(printf 'f%.0s' {1..40})"
[[ $(runsha "$c1") == 1 ]] && grep -q 'does not know' "$tmp/out" && pass "a served commit the repo does not know -> refused" || fail "unknown served commit: $(cat "$tmp/out")"
hub_on 6.6.9 ""
[[ $(runsha "$c1") == 1 ]] && pass "a /version with no commit -> refused" || fail "no commit let through"
g checkout -q -b side "$c0" && cs=$(commit csi-spl-wui/side.vue) && g checkout -q -
hub_on 6.6.9 "$cs"
[[ $(runsha "$c2") == 1 ]] && grep -q 'not on the line' "$tmp/out" && pass "a served commit off the WUI's line -> refused" || fail "off-line served commit: $(cat "$tmp/out")"
hub_on 6.6.9 "$c0"
( sleep 2; hub_on 6.6.9 "$c1" ) &
[[ $(runsha "$c1" 20) == 0 ]] && pass "the hub rolls to the WUI's commit while waiting -> deploy" || fail "did not see the hub roll: $(cat "$tmp/out")"
wait
[[ $(runsha abc) == 2 ]] && pass "bad SHA -> exit 2" || fail "bad SHA accepted"

# SPL-7520 (run 48069535682): workflow 20 holds the hub roll for
# 30 min (SPL-5641, SPL-8332), so a push-guarded WUI run whose hub is behind AND held skips the
# deploy green (held=true), instead of waiting 30 min and failing.
young=$(date -u -d '-10 min' +%FT%TZ); old=$(date -u -d '-40 min' +%FT%TZ)
hub_built() {  # <dir> <commit> <built_at>
  mkdir -p "$1"; printf '{"built_at":"%s","commit":"%s","version":"6.6.9"}\n' "$3" "$2" >"$1/version"
}
runhold() {  # [VAR=val ...] <sha> -> rc; the run's $GITHUB_OUTPUT in $tmp/gho
  : >"$tmp/gho"
  env HUB_URL="file://$tmp" WANT_VERSION=1.1.3 RELEASE_CYCLE=2 APP_PATH="$repo" TIMEOUT_S=0 INTERVAL_S=1 \
    GITHUB_OUTPUT="$tmp/gho" HUB_HOLD=1 "${@:1:$#-1}" SHA="${!#}" bash "$S" >"$tmp/out" 2>&1; echo $?
}
hub_built "$tmp" "$c0" "$young"
[[ $(runhold "$c1") == 0 ]] && grep -qx 'held=true' "$tmp/gho" \
  && pass "CONTROL SPL-7520: hub on ${c0:0:7} behind ${c1:0:7} and held -> skip, green, held=true" \
  || fail "CONTROL SPL-7520: a held hub behind the WUI failed the run: $(cat "$tmp/out") [$(cat "$tmp/gho")]"
grep -q 'holds its roll until' "$tmp/out" && grep -q 'NOT deploying the WUI ahead of its hub' "$tmp/out" \
  && pass "the skip notice names the hold and its end" || fail "skip text: $(cat "$tmp/out")"
[[ $(runhold HUB_HOLD=0 "$c1") == 1 ]] && pass "not a push-guarded run (HUB_HOLD=0): held hub behind -> still refused" || fail "HUB_HOLD=0 skipped: $(cat "$tmp/out")"
[[ $(runhold HUB_DEPLOY_COALESCE_MIN=0 "$c1") == 1 ]] && pass "hold off (HUB_DEPLOY_COALESCE_MIN=0): hub behind -> refused" || fail "hold 0 skipped: $(cat "$tmp/out")"
hub_built "$tmp" "$c0" "$old"
[[ $(runhold "$c1") == 1 ]] && ! grep -q 'held=true' "$tmp/gho" && pass "not held (served build 40 min old, default window 30), hub behind -> refused as SPL-7414" || fail "an unheld hub behind was skipped: $(cat "$tmp/out")"
hub_built "$tmp" "$c1" "$young"
[[ $(runhold "$c1") == 0 ]] && grep -qx 'held=false' "$tmp/gho" && pass "hub current, though young -> deploy (held=false)" || fail "a current hub did not deploy: $(cat "$tmp/out") [$(cat "$tmp/gho")]"
hub_built "$tmp" "$c0" "$old"; hub_built "$tmp/dev" "$c0" "$young"
[[ $(runhold DEV_HUB_URL="file://$tmp/dev" "$c1") == 0 ]] && grep -qx 'held=true' "$tmp/gho" && pass "prd leg: prd hub behind, dev held -> skip, as 20 holds prd" || fail "prd leg ignored dev's hold: $(cat "$tmp/out")"
hub_built "$tmp/dev" "$c1" "$young"
[[ $(runhold DEV_HUB_URL="file://$tmp/dev" "$c1") == 1 ]] && ! grep -q 'held=true' "$tmp/gho" && pass "SPL-8320: prd hub behind, dev young but already on SHA -> not held by dev, refused" || fail "SPL-8320: dev on SHA still held prd: $(cat "$tmp/out")"
hub_built "$tmp/dev" "$c0" "$young"
rm -f "$tmp/version"
[[ $(runhold DEV_HUB_URL="file://$tmp/dev" "$c1") == 1 ]] && pass "an unreachable hub is not 'held' -> refused" || fail "unreachable hub skipped: $(cat "$tmp/out")"
# R7 W1 (a-716): only a hub PROVABLY behind (a known ancestor of SHA without
# its hub inputs) may count as held; a broken or foreign /version never skips
nogho() { ! grep -q 'held=true' "$tmp/gho"; }
hub_built "$tmp" "" "$young"
[[ $(runhold "$c1") == 1 ]] && nogho && pass "held window, /version with no commit -> refused, not skipped" || fail "no-commit /version spoofed held: $(cat "$tmp/out")"
hub_built "$tmp" "$(printf 'f%.0s' {1..40})" "$young"
[[ $(runhold "$c1") == 1 ]] && nogho && pass "held window, unknown served commit -> refused, not skipped" || fail "unknown commit spoofed held: $(cat "$tmp/out")"
hub_built "$tmp" "$cs" "$young"
[[ $(runhold "$c2") == 1 ]] && nogho && pass "held window, off-line served commit -> refused, not skipped" || fail "off-line commit spoofed held: $(cat "$tmp/out")"
printf '{"commit":"%s","version":"6.6.9"}\n' "$cs" >"$tmp/version"; hub_built "$tmp/dev" "$c0" "$young"
[[ $(runhold DEV_HUB_URL="file://$tmp/dev" "$c2") == 1 ]] && nogho && pass "prd off-line, dev held -> refused, not skipped" || fail "prd off-line spoofed held by dev: $(cat "$tmp/out")"
mkdir -p "$tmp/badguard"; cp "$S" "$tmp/badguard/"; cp "$(dirname "$S")/hub-deploy-coalesce.sh" "$tmp/badguard/"
printf '#!/usr/bin/env bash\nexit 2\n' >"$tmp/badguard/hub-deploy-guard.sh"
hub_built "$tmp" "$c0" "$young"; : >"$tmp/gho"
rc=$(HUB_URL="file://$tmp" WANT_VERSION=1.1.3 RELEASE_CYCLE=2 APP_PATH="$repo" TIMEOUT_S=0 INTERVAL_S=1 GITHUB_OUTPUT="$tmp/gho" HUB_HOLD=1 SHA="$c1" bash "$tmp/badguard/wait-for-hub-version.sh" >"$tmp/out" 2>&1; echo $?)
[[ $rc == 1 ]] && nogho && pass "held window, guard cannot compare (rc 2) -> refused, not skipped" || fail "guard error spoofed held: $(cat "$tmp/out")"
hub_at_built() { printf '{"built_at":"%s","commit":"%s","version":"%s"}\n' "$young" "$2" "$1" >"$tmp/version"; }
hub_at_built 1.1.0 "$c0"; : >"$tmp/gho"
rc=$(HUB_URL="file://$tmp" WANT_VERSION=1.1.3 APP_PATH="$repo" TIMEOUT_S=0 INTERVAL_S=1 GITHUB_OUTPUT="$tmp/gho" HUB_HOLD=1 SHA="$c1" bash "$S" >"$tmp/out" 2>&1; echo $?)
[[ $rc == 0 ]] && grep -qx 'held=true' "$tmp/gho" && pass "cycle 1: hub 1.1.0 < 1.1.3 on an ancestor, held -> skip" || fail "cycle-1 floor miss on an ancestor not held: $(cat "$tmp/out")"
hub_at_built 1.1.0 "$cs"; : >"$tmp/gho"
rc=$(HUB_URL="file://$tmp" WANT_VERSION=1.1.3 APP_PATH="$repo" TIMEOUT_S=0 INTERVAL_S=1 GITHUB_OUTPUT="$tmp/gho" HUB_HOLD=1 SHA="$c2" bash "$S" >"$tmp/out" 2>&1; echo $?)
[[ $rc == 1 ]] && nogho && pass "cycle 1: floor miss on an off-line commit, held window -> refused" || fail "cycle-1 off-line spoofed held: $(cat "$tmp/out")"

# SPL-10378 (wf 30 run 53117020170): the hold ended 35 s before the prd leg
# read the hub, no roll ran (21 dispatches 20 only past its grace), so the
# leg waited 1800 s and failed. Behind, hold over, no 20 run queued or
# running (HUB_ROLLING=0) -> skip green as in the hold; a roll running (1) or
# unknown (unset) -> wait and refuse as before.
hub_built "$tmp" "$c0" "$old"
[[ $(runhold HUB_ROLLING=0 "$c1") == 0 ]] && grep -qx 'held=true' "$tmp/gho" && grep -q 'no hub roll is queued or running' "$tmp/out" \
  && pass "CONTROL SPL-10378: behind, hold over, no hub roll running -> skip, green, held=true" \
  || fail "CONTROL SPL-10378: the gap after the hold failed the run: $(cat "$tmp/out") [$(cat "$tmp/gho")]"
[[ $(runhold HUB_ROLLING=1 "$c1") == 1 ]] && nogho && pass "behind, hold over, a hub roll running -> wait and refuse as before" || fail "a running roll was skipped: $(cat "$tmp/out")"
[[ $(runhold HUB_ROLLING=0 HUB_HOLD=0 "$c1") == 1 ]] && nogho && pass "a dispatch naming one env (HUB_HOLD=0), no roll -> refused as before" || fail "HUB_HOLD=0 gap skipped: $(cat "$tmp/out")"
hub_built "$tmp" "$(printf 'f%.0s' {1..40})" "$old"
[[ $(runhold HUB_ROLLING=0 "$c1") == 1 ]] && nogho && pass "no roll, but a hub not provably behind (unknown commit) -> refused" || fail "unknown commit skipped in the gap: $(cat "$tmp/out")"
rm -f "$tmp/version"
[[ $(runhold HUB_ROLLING=0 "$c1") == 1 ]] && nogho && pass "no roll, unreachable hub -> refused" || fail "unreachable hub skipped in the gap: $(cat "$tmp/out")"

# the workflow runs the guard, with the repo .version, BEFORE firebase deploy
g=$(grep -n 'wait-for-hub-version.sh' "$WF" | sed -n 1p | cut -d: -f1)
d=$(grep -n 'firebase-tools@13 deploy' "$WF" | sed -n 1p | cut -d: -f1)
[[ -n "$g" && -n "$d" && "$g" -lt "$d" ]] && pass "30_wui-build-deploy.yml waits for the hub before firebase deploy" || fail "workflow 30 does not run the guard before the deploy"
grep -q 'WANT_VERSION: \${{ steps.cfg.outputs.want_version }}' "$WF" && pass "the guard reads the repo .version via cnf step" || fail "workflow 30 guard is not fed the repo .version"

# SPL-8114: the commit the leg deploys, 21's input sha or trunk head
grep -A1 'WANT_VERSION: \${{ steps.cfg.outputs.want_version }}' "$WF" | grep -F 'SHA: ${{ inputs.sha || github.sha }}' >/dev/null && pass "the guard is fed this commit (SHA)" || fail "workflow 30 guard is not fed the commit: the floor alone passes every hub"
grep -q 'RELEASE_CYCLE="$(spl_release_cycle_now .)" bash csi-spl-orc/src/bash/scripts/wait-for-hub-version.sh' "$WF" && pass "the guard is fed the release cycle of the v-tags" || fail "workflow 30 guard is not cycle-aware (every WUI deploy refused past the 9.9.9 wrap)"
# SPL-7520: the wait knows a push-guarded run and wf 20's window, and a held
# hub stops every later deploy step (they all need the forward guard's ok)
step() { python3 - "$WF" "$1" <<'PY2'
import sys, yaml
st = next(s for s in yaml.safe_load(open(sys.argv[1]))["jobs"]["deploy"]["steps"] if s.get("id") == sys.argv[2])
print(st.get("if", "")); print(yaml.safe_dump(st.get("env", {}))); print(st.get("run", ""))
PY2
}
w=$(step hubwait)
grep -q 'HUB_HOLD=1' <<<"$w" && grep -q 'HUB_DEPLOY_COALESCE_MIN: ${{ vars.HUB_DEPLOY_COALESCE_MIN' <<<"$w" && grep -q 'DEV_HUB_URL=' <<<"$w" \
  && pass "workflow 30's hub wait (id hubwait) reads the hold as 20 does" || fail "workflow 30's hub wait does not read 20's hold"
grep -q 'gh run list --workflow=20_hub-build-deploy.yml' <<<"$w" && grep -q 'export HUB_HOLD HUB_ROLLING' <<<"$w" && grep -q 'GH_TOKEN' <<<"$w" \
  && pass "SPL-10378: workflow 30's hub wait tells the script whether a 20 run is queued or running" || fail "workflow 30 does not feed HUB_ROLLING"
grep -q "steps.hubwait.outputs.held != 'true'" <<<"$(step fwd | sed -n 1p)" && pass "a held hub skips the forward guard, so firebase deploy and the probes skip" || fail "workflow 30 deploys though the hub is held"
[[ $(grep -c "steps.fwd.outputs.ok == 'true'" "$WF") -ge 1 ]] && grep -q "if: steps.ver.outputs.stale != 'true' && steps.fwd.outputs.ok == 'true'" "$WF" && pass "firebase deploy needs the forward guard's ok" || fail "firebase deploy is not gated on the forward guard"

echo "---"; (( fails == 0 )) && echo "wait-for-hub-version: all passed" || { echo "wait-for-hub-version: $fails failed"; exit 1; }
