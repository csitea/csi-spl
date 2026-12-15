#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8114 - the 2-hour hub hold cannot starve a WUI that needs no
#          held hub input. Sandbox only: a git fixture, stub hubs (file://),
#          a stub do_check_deploy_lag; no deploy, no network.
#   The incident (c-599, 2026-12-15 17:45Z): prd hub serves H, master head M
#   carries 2 newer hub commits (F api, F2 rdb), and the WUI commits W1, W2
#   since the served WUI come before them. Before: 21 dispatched no 30 while
#   a hub was pending, and 30 at M skipped held (RED). After: 21 dispatches 30
#   at W2 = F^ (wui_sha), whose hub wait passes on H (GREEN).
#   CONTROL: a WUI commit after F (W3) still waits for 20 (hub before WUI).
#   CONTROL: hubs current -> trunk head, as before; no WUI lagging -> none;
#   a workflow change after T -> none; an unknown served commit -> none.
#   CONTROL: hub-deploy-guard.sh carried counts a cnf hub key as a hub input.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
SCRIPTS="$PROJ_ROOT/src/bash/scripts"
TGT="$SCRIPTS/wui-catchup-target.sh"
GUARD="$SCRIPTS/hub-deploy-guard.sh"
WAIT="$SCRIPTS/wait-for-hub-version.sh"
WF21="$APP_ROOT/.github/workflows/21_hub-deploy-catchup.yml"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

repo="$tmp/repo"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com "$@"; }
commit() {  # <path> -> the new commit's sha
  mkdir -p "$repo/$(dirname "$1")"; echo "$RANDOM" >>"$repo/$1"
  g add -A >/dev/null && g commit -qm "$1" && g rev-parse HEAD
}
git init -q "$repo"
mkdir -p "$repo/csi-spl-cnf/csi-spl"
printf 'env:\n  hub:\n    image:\n      tag: "1.0.0"\n' >"$repo/csi-spl-cnf/csi-spl/all.env.yaml"
H=$(commit csi-spl-api/src/go/spool-hub-api/internal/hub/a.go)
W1=$(commit csi-spl-wui/src/pages/my-computer.vue)
W2=$(commit csi-spl-wui/tests/e2e/my-computer.spec.ts)
F=$(commit csi-spl-api/src/go/spool-hub-api/internal/hub/pool.go)
F2=$(commit csi-spl-rdb/src/sql/postgres/spool-hub/0388_revoke.sql)
M=$(commit csi-spl-doc/doc/md/notes.md)

# --- hub-deploy-guard.sh carried ---------------------------------------------
carried() { APP_PATH="$repo" HUB_SQL_SRC=csi-spl-rdb/src/sql/postgres/spool-hub bash "$GUARD" carried "$@" 2>/dev/null; }
[[ "$(carried "$H" "$M")" == "$W2" ]] && pass "carried: hub on ${H:0:7}, head ${M:0:7} -> ${W2:0:7}, the parent of the first hub input ${F:0:7}" || fail "carried H M -> '$(carried "$H" "$M")', want $W2"
[[ "$(carried "$F2" "$M")" == "$M" ]] && pass "carried: no hub input after the served commit -> trunk head" || fail "carried F2 M -> '$(carried "$F2" "$M")'"
[[ "$(carried "$M" "$W1")" == "$W1" ]] && pass "carried: the hub is ahead of the commit -> the commit itself" || fail "carried M W1 -> '$(carried "$M" "$W1")'"
[[ "$(carried "$F" "$M")" == "$F" ]] && pass "carried: hub on ${F:0:7}, the rdb commit ${F2:0:7} still lacking -> ${F:0:7}" || fail "carried F M -> '$(carried "$F" "$M")'"
g checkout -q -b side "$H" && S=$(commit csi-spl-wui/side.vue) && g checkout -q -
carried "$S" "$M" >/dev/null; [[ $? == 1 ]] && pass "carried: a served commit off the line -> exit 1" || fail "carried: off-line served commit not refused"
carried "$H" nope >/dev/null; [[ $? == 2 ]] && pass "carried: a bad commit -> exit 2" || fail "carried: bad commit not exit 2"
if command -v yq >/dev/null; then
  c1=$(commit csi-spl-wui/x.vue)
  sed -i 's/1.0.0/1.0.1/' "$repo/csi-spl-cnf/csi-spl/all.env.yaml"; g add -A; g commit -qm cnf
  c3=$(commit csi-spl-wui/y.vue)
  [[ "$(carried "$M" "$c3")" == "$c1" ]] && pass "CONTROL carried: a cnf hub.image change is a hub input -> stops before it (${c1:0:7})" || fail "CONTROL carried: cnf key change missed: '$(carried "$M" "$c3")'"
  g reset -q --hard "$M"
else
  echo "SKIP: no yq, the cnf key control"
fi

# --- the stub deploy-lag (do_check_deploy_lag's verdict lines) ---------------
# served commits in $tmp/served-<env>-<comp>; a held hub reads pending
lagrun="$tmp/lagrun"
cat >"$lagrun" <<STUB
#!/usr/bin/env bash
one() {  # <comp> -> one verdict line for \$ENV at \$SHA
  local s; s="\$(cat "$tmp/served-\$ENV-\$1")"
  if [[ "\$s" == "\$SHA" ]] || git -C "$repo" merge-base --is-ancestor "\$SHA" "\$s"; then echo "\$ENV \$1 current served=\${s:0:8} sha=\${SHA:0:8}"; return; fi
  if [[ \$1 == hub ]]; then
    APP_PATH="$repo" HUB_SQL_SRC=csi-spl-rdb/src/sql/postgres/spool-hub bash "$GUARD" changed "\$s" "\$SHA" >/dev/null 2>&1 ||
      { echo "\$ENV hub current served=\${s:0:8} sha=\${SHA:0:8} n=0"; return; }
    echo "\$ENV hub pending served=\${s:0:8} sha=\${SHA:0:8} n=2 age=150m held=110m held_by=dev"; return
  fi
  [[ -n "\$(git -C "$repo" rev-list "\$s..\$SHA" -- csi-spl-wui .github/workflows)" ]] &&
    echo "\$ENV wui lagging served=\${s:0:8} sha=\${SHA:0:8} n=1 age=219m" || echo "\$ENV wui current served=\${s:0:8} sha=\${SHA:0:8} n=0"
}
case "\${COMPONENT:-all}" in hub) one hub ;; wui) one wui ;; *) one hub; one wui ;; esac
STUB
chmod +x "$lagrun"
at() { echo "$3" >"$tmp/served-$1-$2"; }
lines() { for e in dev prd; do ENV=$e SHA="$1" "$lagrun"; done; }
target() {  # <tip> -> "wui=<b> wui_sha=<sha>"
  lines "$1" | TIP="$1" APP_PATH="$repo" LAG_RUN="$lagrun" bash "$TGT" >"$tmp/out" 2>&1
  echo "$(sed -n 's/^wui=//p' "$tmp/out") $(sed -n 's/^wui_sha=//p' "$tmp/out")"
}

# the incident: dev hub + WUI on M, prd hub on H (held by dev), prd WUI on H
at dev hub "$M"; at dev wui "$M"; at prd hub "$H"; at prd wui "$H"
[[ "$(target "$M")" == "true $W2" ]] && pass "GREEN SPL-8114: prd hub held on ${H:0:7}, WUI ${W1:0:7}/${W2:0:7} need none of ${F:0:7}/${F2:0:7} -> 30 at ${W2:0:7}" || fail "the incident: '$(target "$M")', want 'true $W2': $(cat "$tmp/out")"
grep -q "deploying the WUI at ${W2:0:8}" "$tmp/out" && pass "it says which commit and why" || fail "notice: $(cat "$tmp/out")"

# 30's hub wait at that commit and at trunk head (push-guarded, prd hub young)
young=$(date -u -d '-10 min' +%FT%TZ)
mkdir -p "$tmp/hub"; printf '{"built_at":"%s","commit":"%s","version":"6.6.9"}\n' "$young" "$H" >"$tmp/hub/version"
hubwait() {  # <sha> -> "<rc> <held>"
  : >"$tmp/gho"
  HUB_URL="file://$tmp/hub" WANT_VERSION=1.1.3 RELEASE_CYCLE=2 APP_PATH="$repo" TIMEOUT_S=0 INTERVAL_S=1 \
    GITHUB_OUTPUT="$tmp/gho" HUB_HOLD=1 SHA="$1" bash "$WAIT" >"$tmp/wout" 2>&1
  echo "$? $(sed -n 's/^held=//p' "$tmp/gho")"
}
[[ "$(hubwait "$M")" == "0 true" ]] && pass "RED (before SPL-8114): 30 at trunk head ${M:0:7} on the held prd hub -> skipped (held=true)" || fail "30 at M: $(hubwait "$M"): $(cat "$tmp/wout")"
[[ "$(hubwait "$W2")" == "0 false" ]] && pass "GREEN: 30 at ${W2:0:7} on the same held hub -> the hub carries it, deploys (held=false)" || fail "30 at W2: $(hubwait "$W2"): $(cat "$tmp/wout")"

# 21's real lag step: before it dispatched nothing (the RED), now wui_sha=W2
if [[ -f "$WF21" ]] && command -v python3 >/dev/null; then
  step="$(python3 - "$WF21" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
print(next(s["run"] for s in wf["jobs"]["catchup"]["steps"] if s.get("id") == "lag"))
PY
)"
  wt="$tmp/wt"; git clone -q "$repo" "$wt"; mkdir -p "$wt/csi-spl-orc/src/bash/scripts"
  cp "$TGT" "$GUARD" "$wt/csi-spl-orc/src/bash/scripts/"
  printf '#!/usr/bin/env bash\nexec %s\n' "$lagrun" >"$wt/csi-spl-orc/run"; chmod +x "$wt/csi-spl-orc/run"
  : >"$tmp/o21"
  (cd "$wt" && HUB_SQL_SRC=csi-spl-rdb/src/sql/postgres/spool-hub GITHUB_OUTPUT="$tmp/o21" GITHUB_STEP_SUMMARY=/dev/null GRACE_MINUTES=30 bash -c "$step" >"$tmp/s21" 2>&1)
  grep -qx 'wui=true' "$tmp/o21" && grep -qx "wui_sha=$W2" "$tmp/o21" && grep -qx "sha=$M" "$tmp/o21" \
    && pass "21's lag step: wui=true wui_sha=${W2:0:7} sha=${M:0:7}" || fail "21's lag step: $(tr '\n' ' ' <"$tmp/o21") :: $(cat "$tmp/s21")"
else
  echo "SKIP: no $WF21 or python3"
fi

# CONTROL: a WUI commit after the first held hub input waits for 20
W3=$(commit csi-spl-wui/src/pages/revoke.vue)
at dev hub "$W3"; at dev wui "$W3"; at prd wui "$W2"
[[ "$(target "$W3")" == "false " ]] && pass "CONTROL: prd WUI already on ${W2:0:7}, ${W3:0:7} comes after hub ${F:0:7} -> no 30 (hub before WUI)" || fail "CONTROL: W3 let through: '$(target "$W3")': $(cat "$tmp/out")"
[[ "$(hubwait "$W3")" == "0 true" ]] && pass "CONTROL: 30 at ${W3:0:7} on the held hub still skips" || fail "CONTROL hub wait W3: $(hubwait "$W3")"
# ... and the same with a prd WUI behind: the deploy stops at W2, never W3
at prd wui "$H"
[[ "$(target "$W3")" == "true $W2" ]] && pass "CONTROL: prd WUI on ${H:0:7} -> 30 at ${W2:0:7}, not at ${W3:0:7}" || fail "CONTROL: '$(target "$W3")'"

# CONTROL: hubs current -> trunk head, as before
at prd hub "$W3"
[[ "$(target "$W3")" == "true $W3" ]] && pass "CONTROL: every hub current -> 30 at trunk head" || fail "CONTROL hubs current: '$(target "$W3")'"
# no WUI lagging -> nothing
at prd hub "$H"; at prd wui "$W3"
[[ "$(target "$W3")" == "false " ]] && pass "CONTROL: no WUI lagging -> no 30" || fail "CONTROL no lag: '$(target "$W3")'"
# a workflow change between T and trunk head -> nothing (30 cannot mint T)
at prd wui "$H"
Wf=$(commit .github/workflows/30_wui-build-deploy.yml)
at dev hub "$Wf"; at dev wui "$Wf"
[[ "$(target "$Wf")" == "false " ]] && grep -q 'other workflows' "$tmp/out" && pass "CONTROL: a workflow commit after ${W2:0:7} -> no 30 at it (no tag)" || fail "CONTROL workflows: '$(target "$Wf")': $(cat "$tmp/out")"
# a held hub whose served commit this checkout cannot name -> nothing
printf '%s\n' "prd hub pending served=eeeeeeee sha=${Wf:0:8} n=2 held=110m held_by=dev" "prd wui lagging served=${H:0:8} sha=${Wf:0:8} n=3" |
  TIP="$Wf" APP_PATH="$repo" LAG_RUN="$lagrun" bash "$TGT" >"$tmp/out" 2>&1
grep -qx 'wui=false' "$tmp/out" && grep -q 'cannot name' "$tmp/out" && pass "CONTROL: a held hub on a commit this checkout cannot name -> no 30" || fail "CONTROL unknown served: $(cat "$tmp/out")"
echo x | TIP=nope APP_PATH="$repo" bash "$TGT" >/dev/null 2>&1; [[ $? == 2 ]] && pass "bad TIP -> exit 2" || fail "bad TIP accepted"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
