#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-5641 (spec 175 task 5.10) -- the proof count of hub rollouts.
#   1. hub-deploy-coalesce.sh per-day turns revision creation times into
#      "<day> <count>" lines, oldest first, and refuses a non-timestamp
#   2. hold: the seconds left of the window since the newest revision; 0 once
#      it has passed, never more than one window (clock skew), off at 0 min,
#      refuses bad input
#   2b. the 30-min default and hold-version (a hub /version body's .built_at;
#      an unreadable one never holds); 2c. workflow 20 wires it, prd on dev's
#   2d. SPL-8320: the prd leg's REAL guard step (and the real carries) rolls
#      only what dev serves: dev on this commit, a later one or one with the
#      same hub inputs -> prd rolls (its own hold still applies); dev lacking
#      a hub input of this commit -> prd stands down, whatever the age of
#      dev's build (held, failed or past the window), and so does an unknown
#      or unreadable dev
#   3. do_hub_revisions_per_day lists the env's cnf service as the pinned
#      account, read-only (one `gcloud run revisions list`, no update), and
#      prints the per-day count; a failed list is a FATAL, not an empty count
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
S="$PROJ_ROOT/src/bash/scripts/hub-deploy-coalesce.sh"
A="$PROJ_ROOT/src/bash/run/hub-revisions-per-day.func.sh"
[[ -f "$S" ]] || { fail "no $S"; exit 1; }
[[ -f "$A" ]] || { fail "no $A"; exit 1; }
check() { if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3 (got '$1', want '$2')"; fi; }

# 1. per-day
out="$(printf '%s\n' 2026-11-15T19:40:20.267223Z 2026-11-14T23:46:46.344116Z 2026-11-15T01:03:38Z '' 2026-11-14T08:33:15Z | bash "$S" per-day)"
check "$out" $'2026-11-14 2\n2026-11-15 2' "per-day: counts revisions per UTC day, oldest first"
check "$(bash "$S" per-day </dev/null)" "" "per-day: no revisions, no lines"
printf 'not-a-time\n' | bash "$S" per-day >/dev/null 2>&1; check "$?" 2 "per-day: a non-timestamp is refused"

# 2. hold
now=1763236800
check "$(HUB_DEPLOY_COALESCE_MIN=15 bash "$S" hold $((now - 300)) "$now")" 600 "hold: 5 min after a roll, 10 min of a 15-min window left"
check "$(HUB_DEPLOY_COALESCE_MIN=15 bash "$S" hold $((now - 900)) "$now")" 0 "hold: the window has passed, roll now"
check "$(HUB_DEPLOY_COALESCE_MIN=15 bash "$S" hold $((now + 7200)) "$now")" 900 "hold: a future-stamped revision holds one window at most"
check "$(HUB_DEPLOY_COALESCE_MIN=0 bash "$S" hold $((now - 1)) "$now")" 0 "hold: window 0 turns it off"
bash "$S" hold "" "$now" >/dev/null 2>&1; check "$?" 2 "hold: no last epoch is refused"
HUB_DEPLOY_COALESCE_MIN=x bash "$S" hold "$now" "$now" >/dev/null 2>&1; check "$?" 2 "hold: a non-numeric window is refused"

# 2b. the owner's 30-min hold (SPL-8332, poll 2af2880c): the default window, and
# hold-version reading a hub GET /version body's .built_at
check "$(env -u HUB_DEPLOY_COALESCE_MIN bash "$S" hold $((now - 600)) "$now")" 1200 "hold: the default window is 30 min"
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
check "$(printf '{"commit":"abc","built_at":"%s"}' "$(iso $((now - 600)))" | env -u HUB_DEPLOY_COALESCE_MIN bash "$S" hold-version "$now")" 1200 \
  "hold-version: a build served for 10 min holds 20 more"
check "$(printf '{"commit":"abc","built_at":"%s"}' "$(iso $((now - 2400)))" | env -u HUB_DEPLOY_COALESCE_MIN bash "$S" hold-version "$now")" 0 \
  "hold-version: a build served for 40 min rolls now"
check "$(printf '{"commit":"abc"}' | bash "$S" hold-version "$now" 2>/dev/null)" 0 "hold-version: no .built_at never holds"
check "$(printf 'junk' | bash "$S" hold-version "$now" 2>/dev/null)" 0 "hold-version: a junk body never holds"
check "$(bash "$S" hold-version "$now" </dev/null 2>/dev/null)" 0 "hold-version: no body never holds"

# 2c. workflow 20 wires the hold into its forward guard, prd also waits on dev's
W="$PROJ_ROOT/../.github/workflows/20_hub-build-deploy.yml"
if [[ -f "$W" ]]; then
  # every leg of 20 (dev, prd) and 30's hub wait read the same default
  W30="$(dirname "$W")/30_wui-build-deploy.yml"
  windows() { grep -o 'HUB_DEPLOY_COALESCE_MIN: \${{ vars.*' "$1" | sort | uniq -c | sed 's/^ *//'; }
  check "$(windows "$W")" "2 HUB_DEPLOY_COALESCE_MIN: \${{ vars.HUB_DEPLOY_COALESCE_MIN || '30' }}" "workflow 20: both legs' hold window is the repo var, default 30"
  check "$(windows "$W30")" "1 HUB_DEPLOY_COALESCE_MIN: \${{ vars.HUB_DEPLOY_COALESCE_MIN || '30' }}" "workflow 30: the hub wait's hold window is the repo var, default 30"
  [[ "$(grep -c 'hub-deploy-coalesce.sh hold-version' "$W")" -ge 2 ]] \
    && pass "workflow 20: the guard reads its env's and (prd) dev's hold" || fail "workflow 20: hold-version not called for both envs"
  grep -q 'DEV_API_FQDN: \${{ steps.cfg.outputs.dev_api_fqdn }}' "$W" \
    && pass "workflow 20: the prd leg gets dev's /version host" || fail "workflow 20: no DEV_API_FQDN"
else
  echo "SKIP: section 2c, no $W"
fi

# 2d. the prd leg's real guard step, against a stub curl and a real git repo
# (the forward guard decide stubbed to "deploy"; carries is the real one):
# prd rolls only a commit whose hub inputs dev already serves
if [[ -f "$W" ]] && command -v yq >/dev/null; then
  G="$T/guard"; GS="$G/w/csi-spl-orc/src/bash/scripts"; mkdir -p "$GS" "$G/bin"
  yq -r '.jobs["deploy-prd"].steps[] | select(.id == "guard") | .run' "$W" >"$G/guard.sh"
  cp "$S" "$GS/hub-deploy-coalesce.sh"
  cp "$(dirname "$S")/hub-deploy-guard.sh" "$GS/hub-deploy-guard.real.sh"
  printf '#!/bin/sh
[ "$1" = decide ] && { echo "deploy: stub"; exit 0; }
exec bash "$(dirname "$0")/hub-deploy-guard.real.sh" "$@"
' >"$GS/hub-deploy-guard.sh"
  cat >"$G/bin/curl" <<'SH'
#!/bin/sh
for a; do u="$a"; done
case "$u" in *dev.example.com*) [ -n "$DEV_BODY" ] || exit 22; printf '%s' "$DEV_BODY" ;; *) printf '%s' "$PRD_BODY" ;; esac
SH
  chmod +x "$G/bin/curl"
  git init -q -b master "$G/o.git" --bare
  gc() { git -c user.name=t -c user.email=t@example.com "$@"; }
  ( cd "$G/w" && git init -q -b master && echo 1 >.version && git add .version && gc commit -q -m base &&
    echo a >notes.md && git add notes.md && gc commit -q -m parent-no-hub-input &&
    echo 2 >.version && gc commit -q -am this-hub-input &&
    echo b >notes.md && gc commit -q -am later-no-hub-input &&
    echo 3 >.version && gc commit -q -am later-hub-input &&
    git remote add origin "$G/o.git" && git push -q origin master )
  P="$(git -C "$G/w" rev-parse HEAD~3)" THIS="$(git -C "$G/w" rev-parse HEAD~2)" LATER="$(git -C "$G/w" rev-parse HEAD~1)"
  LATER_HUB="$(git -C "$G/w" rev-parse HEAD)"
  gnow="$(date -u +%s)"
  body() { printf '{"commit":"%s","built_at":"%s"}' "$1" "$(iso $((gnow - $2 * 60)))"; }
  guard_ok() { # <dev commit|""> <dev build age min> [<this sha>] [<prd build age min>] -> the step's ok=
    local devb=""
    [[ -n "$1" ]] && devb="$(body "$1" "$2")"
    : >"$G/out"
    (cd "$G/w" && APP_PATH="$G/w" PATH="$G/bin:$PATH" GITHUB_OUTPUT="$G/out" GITHUB_SHA="${3:-$THIS}" ENV=prd GUARD_EVENT=push \
      API_FQDN=prd.example.com DEV_API_FQDN="${DEV_FQDN-dev.example.com}" HUB_DEPLOY_COALESCE_MIN=30 \
      PRD_BODY="$(body "$P" "${4:-300}")" DEV_BODY="$devb" bash -eo pipefail "$G/guard.sh" >"$G/log" 2>&1)
    sed -n 's/^ok=//p' "$G/out"
  }
  check "$(guard_ok "$THIS" 10)" true "2d: dev rolled THIS commit 10 min ago -> prd rolls (dev's hold does not hold it)"
  check "$(guard_ok "$LATER" 10)" true "2d: dev serves a later commit, 10 min old -> prd rolls"
  check "$(guard_ok "$LATER_HUB" 10)" true "2d: dev serves a later commit with MORE hub inputs -> prd rolls (the ancestor test, SPL-8320 N2)"
  check "$(guard_ok "$THIS" 10 "$LATER")" true "2d: dev serves an older commit with the same hub inputs -> prd rolls"
  check "$(guard_ok "$THIS" 10 "$THIS" 10)" false "2d: dev serves this commit, prd's own build is 10 min old -> prd's own hold still holds"
  check "$(guard_ok "$P" 10)" false "2d CONTROL: dev's fresh build lacks a hub input of this commit -> prd stands down"
  check "$(guard_ok "$P" 300)" false "2d CONTROL (SPL-8320 W1): dev lacks it and its build is past the window (dev held to the end, or failed) -> prd stands down"
  check "$(guard_ok 0123456789abcdef0123456789abcdef01234567 10)" false "2d CONTROL: dev serves a commit this clone lacks -> prd stands down"
  check "$(guard_ok "" 0)" false "2d CONTROL: dev /version unreadable -> prd stands down"
  check "$(DEV_FQDN="" guard_ok "$THIS" 10)" false "2d CONTROL (SPL-8320 N1): no dev host in the cnf reads as unreadable -> prd stands down"
else
  echo "SKIP: section 2d, no $W or no yq"
fi

# 3. the action, its cloud helpers stubbed, gcloud a stub on PATH
mkdir -p "$T/bin"
cat >"$T/bin/gcloud" <<'SH'
#!/bin/sh
echo "gcloud $*" >>"$STUB_LOG"
[ -n "$STUB_FAIL" ] && { echo "PERMISSION_DENIED: no run.revisions.list" >&2; exit 1; }
printf '%s\n' 2026-11-15T19:40:20Z 2026-11-15T18:27:21Z 2026-11-14T08:33:15Z
SH
chmod +x "$T/bin/gcloud"
printf 'env:\n  hub:\n    service_name: hub-svc-x\n' >"$T/cnf.yaml"
run_action() {
  PATH="$T/bin:$PATH" STUB_LOG="$T/log" PROJ_PATH="$PROJ_ROOT" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    do_spl_cloud_cnf() { SPL_CNF="$CNF" SPL_PROJECT=proj-x SPL_REGION=region-x; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa-x@proj-x; }
    source "$1"; do_hub_revisions_per_day' _ "$A"
}
command -v yq >/dev/null || { echo "SKIP: section 3 needs yq"; }
if command -v yq >/dev/null; then
  : >"$T/log"
  out="$(CNF="$T/cnf.yaml" ENV=dev run_action 2>&1)"
  check "$out" $'2026-11-14 1\n2026-11-15 2' "action: prints revisions per day"
  check "$(wc -l <"$T/log")" 1 "action: exactly one gcloud call"
  grep -q -- 'run revisions list --service=hub-svc-x --project=proj-x --region=region-x --account=sa-x@proj-x --limit=200' "$T/log" \
    && pass "action: lists the cnf service as the pinned account, LIMIT 200" || fail "action: wrong call: $(cat "$T/log")"
  grep -qE 'update|delete|deploy' "$T/log" && fail "action: mutating call made" || pass "action: read-only"
  out="$(CNF="$T/cnf.yaml" ENV=dev STUB_FAIL=1 run_action 2>&1)"; rc=$?
  [[ $rc -ne 0 && "$out" == *"FATAL cannot list the revisions of hub-svc-x"* ]] \
    && pass "action: a failed list is a FATAL (rc $rc)" || fail "action: failed list rc=$rc out=$out"
  out="$(CNF="$T/cnf.yaml" ENV=dev LIMIT=0 run_action 2>&1)"; rc=$?
  [[ $rc -ne 0 && "$out" == *"FATAL LIMIT"* ]] && pass "action: LIMIT 0 is refused" || fail "action: LIMIT 0 rc=$rc"
fi

[[ $fails == 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
