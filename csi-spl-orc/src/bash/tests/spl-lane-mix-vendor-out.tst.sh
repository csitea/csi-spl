#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an out vendor's work goes to the next one, for every task kind
#          (SPL-9530; owner HUM-10, 2026-12-17, t1 45c362c9, msgs 27448ba2 and
#          257dda42: "the ordre of presedence is as follows: agy-grok-claude",
#          "USE THE NEXT ONE"): the main, the row's backup, then agy, grok,
#          claude. Never against the bans: qwen and codex take no secret-class
#          work, mistral no coding, UI or review work.
#          Own rows, a stub hub that switches vendors off, a fake agent home.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "FAIL: no yq"; exit 1; }

CNF="$T/all.env.yaml"
yq '.env.box.agent_split.mistral_coding_allowed = false
  | .env.box.agent_split.mistral_review_allowed = false
  | .env.box.agent_split.mistral_ui_allowed = false
  | .env.box.agent_split_by_kind = {
      "specs_and_docs": {"agy": 80, "mistral": 15, "claude": 5, "backup": "claude"},
      "tests": {"claude": 70, "agy": 15, "codex": 15, "backup": "agy"},
      "simple_coding": {"claude": 44, "agy": 41, "codex": 15, "backup": "agy"},
      "complex_coding": {"claude": 90, "agy": 10, "backup": "agy"},
      "i18n": {"agy": 100, "backup": "claude"},
      "secret": {"claude": 100, "backup": "grok"},
      "orchestration": {"claude": 100, "backup": "grok"}}' \
  "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" >"$CNF"
# every vendor installed and signed in, so only the hub switch puts one out
H="$T/home"
mkdir -p "$H/.local/bin"
for c in claude grok agy vibe qwen codex; do printf '#!/bin/sh\n' >"$H/.local/bin/$c"; chmod +x "$H/.local/bin/$c"; done
for v in grok agy mistral qwen codex; do
  m="$(yq -r ".env.box.agent_split.auth_marker.$v // \"\"" "$CNF")"
  [[ -z "$m" || "$m" == */ ]] && { mkdir -p "$H/$m"; continue; }
  mkdir -p "$H/$(dirname "$m")"; [[ -d "$H/$m" ]] || : >"$H/$m"
done
: >"$T/registry.tsv"
printf '#!/bin/bash\n[[ "$1 $2" == "fleet-load get" ]] && exec cat "%s/hub.json"\nexit 2\n' "$T" >"$T/hub"
chmod +x "$T/hub"

# mix <vendors off, spaced> VAR=value...: one pick with those switched off
mix() {
  local off
  off="$(printf '"%s",' $1)"; [[ -n "$1" ]] || off=""; shift
  printf '{"agent_kinds_off":[%s],"agent_kinds_paused":{}}\n' "${off%,}" >"$T/hub.json"
  env -i PATH="$PATH" HOME="$H" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$T" \
    LANE_MIX_REGISTRY="$T/registry.tsv" LANE_MIX_AGENT_HOME="$H" LANE_MIX_CNF="$CNF" \
    LANE_FLEET=f1 LANE_HUB_CMD="$T/hub" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-lane-m{ix*,ap}.func.sh; do source "$f"; done
    do_spl_lane_mix' >"$T/out" 2>&1 </dev/null
}
pick() { sed -n 's/^pick=\([a-z]*\) .*/\1/p' "$T/out"; }
# want <pick> <what> <off> VAR=value...
want() {
  local w="$1" what="$2"; shift 2
  mix "$@"
  [[ "$(pick)" == "$w" ]] && pass "$what -> $w" || fail "$what: want $w, got '$(pick)': $(cat "$T/out")"
}

want claude "0. control: every vendor in, complex_coding" "" LANE_MIX_KIND=complex_coding
grep -v "^mistral" "$T/out" | grep " skip " >/dev/null \
  && fail "0. a vendor other than mistral is out in the fixture: $(cat "$T/out")" \
  || pass "0. control: the fixture has every vendor but the banned mistral in"

# --- 1. main and backup out: the next of agy, grok, claude ------------------
want agy "1a. complex_coding, claude out: the backup" "claude" LANE_MIX_KIND=complex_coding
want grok "1a. complex_coding, claude and the backup agy out" "claude agy" LANE_MIX_KIND=complex_coding
want grok "1b. specs_and_docs, agy and the backup claude out" "agy claude" LANE_MIX_KIND=specs_and_docs
grep -qE '^agy .* skip .*; share to grok$' "$T/out" \
  && pass "1b. agy's weight goes to grok, so mistral keeps its own 15 only" || fail "1b. share: $(cat "$T/out")"
want agy "1c. secret, claude and the backup grok out" "claude grok" LANE_MIX_KIND=secret
want agy "1c. orchestration, claude and the backup grok out" "claude grok" LANE_MIX_KIND=orchestration
want grok "1. i18n, agy and the backup claude out" "agy claude" LANE_MIX_KIND=i18n
grep -q '^pick=grok .* flag=needs_gct_lang_review ' "$T/out" \
  && pass "1. i18n on grok keeps the language check flag" || fail "1. i18n flag: $(cat "$T/out")"
want grok "1. UI work, claude and the backup agy out" "claude agy" LANE_MIX_KIND=simple_coding LANE_MIX_PATHS=csi-spl-wui/src/x.vue

# --- 2. a banned backup is passed over, never picked ------------------------
row='claude=100 grok=0 agy=0 qwen=0 mistral=0 backup=mistral'
for k in tests simple_coding complex_coding secret orchestration; do
  want agy "2. $k, claude out, backup mistral banned" "claude" LANE_MIX_KIND=$k LANE_MIX_SPLIT_KIND="$row"
  want grok "2. $k, claude and agy out, backup mistral banned" "claude agy" LANE_MIX_KIND=$k LANE_MIX_SPLIT_KIND="$row"
done
want grok "2. a review, agy and claude out: not mistral" "agy claude" LANE_MIX_KIND=review

# --- 3. the bans under every set of vendors out -------------------------------
# COUNTING: 7 kinds x 8 sets of {agy, grok, claude} out, mistral, qwen and
# codex in. hold only with all three out; the never-list never picked.
bad="" n=0
for k in tests simple_coding complex_coding secret orchestration i18n review; do
  for m in 0 1 2 3 4 5 6 7; do
    off=""; (( m & 1 )) && off+=" agy"; (( m & 2 )) && off+=" grok"; (( m & 4 )) && off+=" claude"
    mix "${off# }" LANE_MIX_KIND=$k; n=$((n + 1)); p="$(pick)"
    [[ "$p" =~ ^(agy|grok|claude|codex|hold)$ && " $off " != *" $p "* ]] || bad+=" ${k}[$off]:$p"
    [[ "$p" == codex && "$k" != tests && "$k" != simple_coding ]] && bad+=" ${k}[$off]:codex"
    [[ "$p" == hold && $m != 7 ]] && bad+=" ${k}[$off]:hold"
  done
done
[[ -z "$bad" && $n == 56 ]] && pass "3. $n picks: never mistral or qwen, codex only on its own rows, no hold while agy, grok or claude is in" \
  || fail "3. bans ($n picks):$bad"
for k in complex_coding secret orchestration i18n; do
  want hold "3. $k, agy, grok and claude all out" "agy grok claude" LANE_MIX_KIND=$k
done
want hold "3. specs_and_docs, every vendor out" "agy grok claude mistral qwen codex" LANE_MIX_KIND=specs_and_docs

echo "--- $fails failure(s)"
exit $(( fails > 0 ))
