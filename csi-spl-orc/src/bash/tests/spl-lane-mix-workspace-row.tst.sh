#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the picker follows the vendor row the workspace saved on its
#          settings page (SPL-10420; owner HUM-10, 2027-01-02, t1 d51bae23,
#          msg 3a58f6c2: "make sure they are taken into effect"). Order:
#          LANE_MIX_SPLIT_KIND, the saved row, cnf. Whatever keeps the saved
#          row out is said in one `row:` line and never loses the pick, and
#          the bans stay above every row.
#          Own cnf rows, a fake agent home, a stub hub: `agent-split get`
#          prints $T/split and exits $T/split.rc, its calls go to $T/calls.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1: $(cat "$T/out")"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "FAIL: no yq"; exit 1; }

CNF="$T/all.env.yaml"
yq '.env.box.agent_split.mistral_coding_allowed = false
  | .env.box.agent_split.mistral_review_allowed = false
  | .env.box.agent_split_by_kind = {
      "specs_and_docs": {"agy": 80, "claude": 20, "backup": "claude"},
      "tests": {"claude": 70, "agy": 30, "backup": "agy"},
      "complex_coding": {"claude": 90, "agy": 10, "backup": "agy"},
      "simple_coding": {"claude": 44, "agy": 41, "codex": 15, "backup": "agy"},
      "secret": {"claude": 100, "backup": "grok"},
      "orchestration": {"claude": 100, "backup": "grok"}}' \
  "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" >"$CNF"
H="$T/home"
mkdir -p "$H/.local/bin"
for c in claude grok agy vibe qwen codex; do printf '#!/bin/sh\n' >"$H/.local/bin/$c"; chmod +x "$H/.local/bin/$c"; done
for v in grok agy mistral qwen codex; do
  m="$(yq -r ".env.box.agent_split.auth_marker.$v // \"\"" "$CNF")"
  [[ -z "$m" || "$m" == */ ]] && { mkdir -p "$H/$m"; continue; }
  mkdir -p "$H/$(dirname "$m")"; [[ -d "$H/$m" ]] || : >"$H/$m"
done
: >"$T/registry.tsv"
cat >"$T/hub" <<'EOF'
#!/bin/bash
d="$(dirname "$0")"
echo "$*" >>"$d/calls"
[[ -e "$d/down" ]] && { echo "dial: connection refused" >&2; exit 1; }
case "$1 $2" in
  "fleet-load get") cat "$d/hub.json" ;;
  "agent-split get") cat "$d/split"; exit "$(cat "$d/split.rc")" ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$T/hub"
off() { printf '{"agent_kinds_off":[%s],"agent_kinds_paused":{}}\n' "$1" >"$T/hub.json"; }
off ''
saved() { printf '%s\n' "$1" >"$T/split"; echo "${2:-0}" >"$T/split.rc"; }  # saved <line> [<exit>]

# mix VAR=value...: one pick on a box whose own workspace is w1 (lease.conf)
printf 'LEASE_TENANT=w1\n' >"$T/lease.w1"
mkdir -p "$T/dispatch"; cp "$T/lease.w1" "$T/dispatch/lease.conf"
mix() {
  : >"$T/calls"
  env -i PATH="$PATH" HOME="$H" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$T" \
    LANE_MIX_REGISTRY="$T/registry.tsv" LANE_MIX_AGENT_HOME="$H" LANE_MIX_CNF="$CNF" \
    LANE_FLEET=f1 LANE_HUB_CMD="$T/hub" LANE_MIX_KIND=simple_coding "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-lane-m{ix*,ap}.func.sh; do source "$f"; done
    do_spl_lane_mix' >"$T/out" 2>&1 </dev/null
}
pick() { sed -n 's/^pick=\([a-z]*\) .*/\1/p' "$T/out"; }
tgt() { [[ "$(awk -v v="$1" '$1 == v {print $2; exit}' "$T/out")" == "$2%" ]]; }  # tgt <vendor> <target>
has() { grep -qF -- "$1" "$T/out"; }
# on_cnf <what> <why>: the pick stands on the cnf row, and one line says why
on_cnf() {
  local l; l="$(grep '^row: ' "$T/out")"  # one line, or the match below fails
  [[ -n "$(pick)" ]] && has "row=cnf env.box.agent_split_by_kind." && ! tgt grok 20 && ! has FATAL \
    && [[ "$l" == "row: cnf, not the saved row of workspace "* && "$l" == *"$2"* && "$l" != *$'\n'* ]] \
    && pass "$1: the cnf row, and why" || fail "$1"
}
ROW='claude=60 grok=20 agy=20 qwen=0 mistral=0 codex=0 backup=agy'

# --- 1. the saved row is used, and the output names whose it is -------------
saved "$ROW"
mix
tgt grok 20 && tgt claude 60 && tgt codex 0 && has 'row=workspace w1 (the default, no TENANT_ID given)' && ! has 'row: ' \
  && pass "1. the saved row with grok 20: grok target 20, workspace w1 as the default" || fail "1. saved row"
grep -qx 'agent-split get --kind simple_coding' "$T/calls" && pass "1. one read, of the pick's kind" || fail "1. call: $(cat "$T/calls")"
mix TENANT_ID=w1
tgt grok 20 && has "row=workspace w1 (the caller's TENANT_ID)" && pass "1. TENANT_ID=w1 given: named as the caller's" || fail "1. TENANT_ID"
mix LANE_TENANT=w3 TENANT_ID=w3
tgt grok 20 && has "row=workspace w3 (the caller's TENANT_ID)" && pass "1. LANE_TENANT beats LEASE_TENANT" || fail "1. LANE_TENANT"

# --- 2. the caller's row beats the saved one ----------------------------------
mix LANE_MIX_SPLIT_KIND='claude=70 grok=5 agy=25 qwen=0 mistral=0 codex=0 backup=agy'
tgt grok 5 && has 'row=LANE_MIX_SPLIT_KIND' && ! grep -q agent-split "$T/calls" \
  && pass "2. LANE_MIX_SPLIT_KIND given too: it is used, the saved row is not read" || fail "2. caller row"

# --- 3. cnf, never silently ---------------------------------------------------
mix TENANT_ID=w2
on_cnf "3. TENANT_ID of another workspace" "workspace w2 (the caller's TENANT_ID): another workspace than w1"
grep -q agent-split "$T/calls" && fail "3. w1's row was read for w2" || pass "3. w1's row is not read for w2"
rm "$T/dispatch/lease.conf"; mix
on_cnf "3. no workspace set at all" "LANE_TENANT and LEASE_TENANT unset"
cp "$T/lease.w1" "$T/dispatch/lease.conf"
saved default 4; mix
on_cnf "3. no saved row" "no saved row for simple_coding"
saved 'spool: agent-split get: off, the hub has no agent-split route (404)' 3; mix
on_cnf "3. a hub without the route" "exit 3: spool: agent-split get: off"
tgt claude 44 && tgt agy 41 && tgt codex 15 && pass "3. no route: today's cnf shares, never an empty split" || fail "3. no route, shares"
saved "$ROW" 1; mix
on_cnf "3. a read that fails is not trusted" "exit 1"
saved "$ROW"; touch "$T/down"; mix
on_cnf "3. a silent hub" "connection refused"
[[ "$(wc -l <"$T/calls")" == 1 ]] && pass "3. a silent hub is asked once, not twice" || fail "3. calls: $(cat "$T/calls")"
rm "$T/down"
mix LANE_MIX_INSTANCE=0
on_cnf "3. LANE_MIX_INSTANCE=0" "LANE_MIX_INSTANCE=0"
while IFS='|' read -r line why; do
  saved "$line"; mix
  on_cnf "3. broken saved row '$line'" "$why"
done <<'EOF'
claude=60 grok=20 agy=30 qwen=0 mistral=0 codex=0 backup=agy|sums to 110, not 100
claude=40 grok=40 agy=20 qwen=0 mistral=0 codex=0 backup=agy|tied main
claude=60 grok=20 agy=20 qwen=0 mistral=0 codex=0 backup=claude|backup must be a vendor other than the main
claude=60 grok=20 agy=20 qwen=0 mistral=0 codex=0 backup=agy x|the hub's answer is no row
xclaude=60 grok=20 agy=20 qwen=0 mistral=0 codex=0 backup=agy|the hub's answer is no row
|the hub's answer is no row
EOF

# --- 4. the bans stay above the saved row -------------------------------------
saved 'claude=20 grok=20 agy=0 qwen=0 mistral=60 codex=0 backup=claude'; mix
[[ "$(pick)" =~ ^(claude|grok)$ ]] && has 'row=workspace w1' && grep -qE '^mistral +60% +0% ' "$T/out" \
  && pass "4. a saved row with mistral main in a coding kind: never mistral" || fail "4. mistral coding"
# mistral as the main, a small share or the backup of a saved row, every other
# vendor of the row off: never picked in a coding kind or on a review seat.
# The same rows in docs-writing do go to mistral, so the bar is what holds it.
for k in tests simple_coding complex_coding secret orchestration review code_review specs_and_docs; do
  bad=""
  for line in 'claude=40 grok=0 agy=0 qwen=0 mistral=60 codex=0 backup=claude' \
    'claude=95 grok=0 agy=0 qwen=0 mistral=5 codex=0 backup=mistral' \
    'claude=100 grok=0 agy=0 qwen=0 mistral=0 codex=0 backup=mistral'; do
    saved "$line"; off '"claude","grok"'; mix LANE_MIX_KIND=$k; off ''
    p="$(pick)"; has 'row=workspace w1' || bad+=" [$line: not the saved row]"
    if [[ "$k" == specs_and_docs ]]; then [[ "$p" == mistral ]] || bad+=" [$line: $p]"
    else [[ "$p" == agy ]] || bad+=" [$line: $p]"; fi
  done
  [[ -z "$bad" ]] && pass "4. $k, mistral saved as main, share and backup, claude and grok off: $p" || fail "4. $k mistral:$bad"
done
saved 'claude=20 grok=80 agy=0 qwen=0 mistral=0 codex=0 backup=claude'; mix
[[ "$(pick)" == grok ]] && pass "4. control: the saved row moves the pick to grok" || fail "4. control grok"
off '"grok"'; mix
[[ "$(pick)" == claude ]] && has 'row=workspace w1' && pass "4. a saved main that is switched off is not picked" || fail "4. off"
off ''
for k in secret orchestration; do
  saved 'claude=20 grok=80 agy=0 qwen=0 mistral=0 codex=0 backup=claude'; mix LANE_MIX_KIND=$k
  [[ "$(pick)" == grok ]] && has 'row=workspace w1' && pass "4. $k follows the saved row" || fail "4. $k saved"
  for v in qwen codex; do
    line='claude=20 grok=0 agy=0 qwen=0 mistral=0 codex=0 backup=claude'
    saved "${line/$v=0/$v=80}"; mix LANE_MIX_KIND=$k
    on_cnf "4. $k with $v in the saved row" "the data rule allows"
    [[ "$(pick)" == claude ]] && pass "4. $k with $v saved as main -> claude" || fail "4. $k $v"
    saved "claude=100 grok=0 agy=0 qwen=0 mistral=0 codex=0 backup=$v"; off '"claude"'; mix LANE_MIX_KIND=$k; off ''
    [[ "$(pick)" == grok ]] && pass "4. $k with $v saved as backup, claude off -> grok" || fail "4. $k backup $v"
  done
done

echo "--- $fails failure(s)"
exit $(( fails > 0 ))
